#!/usr/bin/env bash
set -euo pipefail

qemu_bin=build/qemu-system-riscv64
machine=cangyao-rv64
dtc_bin=${DTC:-dtc}
fdtget_bin=${FDTGET:-fdtget}
linux_tree=${CANGYAO_LINUX_TREE:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../linux" && pwd)}
output_dir=

usage() {
    cat <<'EOF'
Usage: scripts/check-cangyao-linux-dtb-contract.sh [options] [QEMU]

Generate a 4 GiB, 8-hart DTB, decompile it, and check the Linux-facing
Cangyao device contract.  --machine is intended for negative tests.

Options:
  --machine NAME       QEMU machine to inspect (default: cangyao-rv64)
  --output-dir DIR     Preserve cangyao.dtb, cangyao.dts, and dumpdtb.log
  -h, --help           Show this help
EOF
}

while (($#)); do
    case $1 in
    --machine)
        (($# >= 2)) || { echo "missing argument for --machine" >&2; exit 2; }
        machine=$2
        shift 2
        ;;
    --output-dir)
        (($# >= 2)) || { echo "missing argument for --output-dir" >&2; exit 2; }
        output_dir=$2
        shift 2
        ;;
    -h|--help)
        usage
        exit 0
        ;;
    -*)
        echo "unknown option: $1" >&2
        usage >&2
        exit 2
        ;;
    *)
        qemu_bin=$1
        shift
        ;;
    esac
done

fail() {
    echo "Cangyao Linux DTB contract failed: $*" >&2
    exit 1
}

require_tool() {
    command -v "$1" >/dev/null || fail "required tool not found: $1"
}

node_has_compatible() {
    local node=$1
    local compatible=$2
    local values

    values=$("$fdtget_bin" "$dtb" "$node" compatible 2>/dev/null) || return 1
    [[ " $values " == *" $compatible "* ]]
}

property_hex() {
    "$fdtget_bin" -t x "$dtb" "$1" "$2" 2>/dev/null
}

word_in() {
    local needle=$1
    shift
    local word
    for word in "$@"; do
        [[ $word == "$needle" ]] && return 0
    done
    return 1
}

[[ -x $qemu_bin ]] || fail "QEMU binary is not executable: $qemu_bin"
require_tool "$dtc_bin"
require_tool "$fdtget_bin"

if [[ -n $output_dir ]]; then
    mkdir -p "$output_dir"
    tmpdir=$output_dir
else
    tmpdir=$(mktemp -d "${TMPDIR:-/tmp}/cangyao-linux-dtb.XXXXXX")
fi

cleanup() {
    [[ -n $output_dir ]] || rm -rf "$tmpdir"
}
trap cleanup EXIT

dtb=$tmpdir/cangyao.dtb
dts=$tmpdir/cangyao.dts
dump_log=$tmpdir/dumpdtb.log
dtc_log=$tmpdir/dtc.log
schema_log=$tmpdir/dt-validate.log

"$qemu_bin" -machine "$machine",dumpdtb="$dtb" -m 4G -smp 11 \
    -S -nographic -serial none -monitor none >"$dump_log" 2>&1 ||
    fail "QEMU could not generate a DTB for machine '$machine' (see $dump_log)"
[[ -s $dtb ]] || fail "QEMU reported success but did not create $dtb"
"$dtc_bin" -I dtb -O dts "$dtb" >"$dts" 2>"$dtc_log" ||
    fail "dtc could not decompile generated DTB (see $dtc_log)"
[[ ! -s $dtc_log ]] || fail "dtc emitted warnings (see $dtc_log)"

mapfile -t root_nodes < <("$fdtget_bin" -l "$dtb" /)
memory_nodes=()
cpu_nodes=()
for node in "${root_nodes[@]}"; do
    if [[ $node == memory@* ]] && [[ $("$fdtget_bin" "$dtb" "/$node" device_type 2>/dev/null) == memory ]]; then
        memory_nodes+=("/$node")
    fi
done
[[ ${#memory_nodes[@]} == 2 ]] ||
    fail "expected exactly two RAM regions at -m 4G; found ${#memory_nodes[@]}"

mapfile -t cpu_children < <("$fdtget_bin" -l "$dtb" /cpus)
for node in "${cpu_children[@]}"; do
    [[ $node == cpu@* ]] && cpu_nodes+=("/cpus/$node")
done
[[ ${#cpu_nodes[@]} == 8 ]] ||
    fail "expected exactly eight application CPU nodes at -smp 11; found ${#cpu_nodes[@]}"

mapfile -t soc_nodes < <("$fdtget_bin" -l "$dtb" /soc)
imsic_nodes=()
aplic_nodes=()
gem_nodes=()
sdhci_nodes=()
ahci_nodes=()
pci_nodes=()
uart_nodes=()
for node in "${soc_nodes[@]}"; do
    path=/soc/$node
    node_has_compatible "$path" 'qemu,imsics' && imsic_nodes+=("$path")
    node_has_compatible "$path" 'qemu,aplic' && aplic_nodes+=("$path")
    node_has_compatible "$path" 'cdns,gem' && gem_nodes+=("$path")
    node_has_compatible "$path" 'arasan,sdhci-8.9a' && sdhci_nodes+=("$path")
    node_has_compatible "$path" 'generic-ahci' && ahci_nodes+=("$path")
    node_has_compatible "$path" 'pci-host-ecam-generic' && pci_nodes+=("$path")
    node_has_compatible "$path" 'ns16550a' && uart_nodes+=("$path")
done

[[ ${#imsic_nodes[@]} == 2 ]] || fail "expected M- and S-mode IMSIC nodes; found ${#imsic_nodes[@]}"
[[ ${#aplic_nodes[@]} == 2 ]] || fail "expected M- and S-mode APLIC nodes; found ${#aplic_nodes[@]}"
[[ ${#gem_nodes[@]} == 2 ]] || fail "expected two cdns,gem nodes; found ${#gem_nodes[@]}"
[[ ${#sdhci_nodes[@]} == 3 ]] || fail "expected three arasan,sdhci-8.9a nodes; found ${#sdhci_nodes[@]}"
[[ ${#ahci_nodes[@]} == 3 ]] || fail "expected three generic-ahci nodes; found ${#ahci_nodes[@]}"
[[ ${#pci_nodes[@]} == 1 ]] || fail "expected one pci-host-ecam-generic node; found ${#pci_nodes[@]}"
[[ ${#uart_nodes[@]} -ge 1 ]] || fail "missing ns16550a UART node"

s_imsic=
for node in "${imsic_nodes[@]}"; do
    read -r -a interrupts_extended <<<"$(property_hex "$node" interrupts-extended)"
    if (( ${#interrupts_extended[@]} == 16 )); then
        s_mode=yes
        for ((i = 1; i < ${#interrupts_extended[@]}; i += 2)); do
            [[ ${interrupts_extended[i]} == 9 ]] || s_mode=no
        done
        [[ $s_mode == yes ]] && s_imsic=$node
    fi
done
[[ -n $s_imsic ]] || fail "missing S-mode IMSIC interrupts-extended routing"
[[ $s_imsic == /soc/interrupt-controller@c080000 ]] ||
    fail "S-mode IMSIC is not at 0xc080000"
s_imsic_phandle=$(property_hex "$s_imsic" phandle) || fail "S-mode IMSIC has no phandle"

s_aplic=
for node in "${aplic_nodes[@]}"; do
    candidate_parent=$(property_hex "$node" msi-parent || true)
    [[ $candidate_parent == "$s_imsic_phandle" ]] && s_aplic=$node
done
[[ -n $s_aplic ]] || fail "missing S-mode APLIC with msi-parent routed to S-mode IMSIC"
[[ $s_aplic == /soc/interrupt-controller@d080000 ]] ||
    fail "S-mode APLIC is not at 0xd080000"
s_aplic_phandle=$(property_hex "$s_aplic" phandle) || fail "S-mode APLIC has no phandle"

[[ $(property_hex /soc/interrupt-controller@c080000 reg) == '0 c080000 0 40000' ]] ||
    fail "S-mode IMSIC reg is not 0xc080000/0x40000"
[[ $(property_hex /soc/interrupt-controller@d080000 reg) == '0 d080000 0 80000' ]] ||
    fail "S-mode APLIC reg is not 0xd080000/0x80000"
[[ $(property_hex /soc/ethernet@fe1b0000 reg) == '0 fe1b0000 0 4000' &&
   $(property_hex /soc/ethernet@fe1b0000 interrupts) == '12c 4' ]] ||
    fail "GEM0 reg/IRQ contract is not 0xfe1b0000/source 300"
for entry in \
    'fe210000 12e' \
    'fe220000 12f' \
    'fe230000 130'; do
    read -r address source <<<"$entry"
    [[ $(property_hex "/soc/ahci@$address" reg) == "0 $address 0 10000" &&
       $(property_hex "/soc/ahci@$address" interrupts) == "$source 4" ]] ||
        fail "AHCI reg/IRQ contract mismatch at 0x$address/source 0x$source"
done

for node in "${gem_nodes[@]}"; do
    clocks=$(property_hex "$node" clocks || true)
    [[ -n $clocks ]] || fail "cdns,gem node $node has no clocks property"
    "$fdtget_bin" "$dtb" "$node" clock-names >/dev/null 2>&1 ||
        fail "cdns,gem node $node has no clock-names property"
done

for node in "${sdhci_nodes[@]}"; do
    node_base=${node##*@}
    case $node_base in
    fe2b0000) expected_irq=131 ;;
    fe2c0000) expected_irq=132 ;;
    fe2d0000) expected_irq=133 ;;
    *) fail "unexpected Arasan SDHCI node address: $node" ;;
    esac

    read -r -a reg <<<"$(property_hex "$node" reg || true)"
    [[ ${#reg[@]} == 4 && ${reg[0]} == 0 && ${reg[1]} == "$node_base" &&
        ${reg[2]} == 0 && ${reg[3]} == 1000 ]] ||
        fail "Arasan SDHCI node $node has an invalid reg property"

    read -r -a interrupts <<<"$(property_hex "$node" interrupts || true)"
    [[ ${#interrupts[@]} == 2 && ${interrupts[0]} == "$expected_irq" &&
        ${interrupts[1]} == 4 ]] ||
        fail "Arasan SDHCI node $node has an invalid interrupts property"

    read -r -a clocks <<<"$(property_hex "$node" clocks || true)"
    [[ ${#clocks[@]} == 2 && ${clocks[0]} == "${clocks[1]}" ]] ||
        fail "Arasan SDHCI node $node must have two identical clock phandles"

    read -r -a clock_names <<<"$($fdtget_bin "$dtb" "$node" clock-names 2>/dev/null || true)"
    [[ ${#clock_names[@]} == 2 && ${clock_names[0]} == clk_xin &&
        ${clock_names[1]} == clk_ahb ]] ||
        fail "Arasan SDHCI node $node must name clocks clk_xin and clk_ahb"
done

if command -v dt-validate >/dev/null &&
    [[ -r $linux_tree/Documentation/devicetree/bindings/mmc/arasan,sdhci.yaml ]]; then
    dt-validate -s "$linux_tree/Documentation/devicetree/bindings" \
        -l arasan,sdhci -c "$dtb" >"$schema_log" 2>&1 ||
        fail "dt-validate rejected the Arasan SDHCI binding (see $schema_log)"
    [[ ! -s $schema_log ]] ||
        fail "dt-validate reported an Arasan SDHCI binding violation (see $schema_log)"
else
    printf '%s\n' 'dt-validate unavailable; deterministic Arasan property checks used.' \
        >"$schema_log"
fi

pci_node=${pci_nodes[0]}
pci_msi_parent=$(property_hex "$pci_node" msi-parent || true)
[[ $pci_msi_parent == "$s_imsic_phandle" ]] ||
    fail "PCI host MSI parent is not the S-mode IMSIC"
read -r -a pci_interrupt_map <<<"$(property_hex "$pci_node" interrupt-map || true)"
word_in "$s_aplic_phandle" "${pci_interrupt_map[@]}" ||
    fail "PCI host INTx interrupt-map does not target the S-mode APLIC"

echo "Cangyao Linux DTB contract passed (generated DTB only): $dts"
