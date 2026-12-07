#!/usr/bin/env bash
set -euo pipefail

qemu_bin=${1:-build/qemu-system-riscv64}
dtc_bin=${DTC:-dtc}
fdtget_bin=${FDTGET:-fdtget}
root_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
tmpdir=$(mktemp -d "${TMPDIR:-/tmp}/cangyao-p2.XXXXXX")
trap 'rm -rf "$tmpdir"' EXIT

fail() {
    echo "P2 check failed: $*" >&2
    exit 1
}

require_count() {
    local expected=$1
    local pattern=$2
    local file=$3
    local actual

    actual=$(rg -c -- "$pattern" "$file" || true)
    actual=${actual:-0}
    [[ $actual == "$expected" ]] ||
        fail "expected $expected matches for '$pattern' in $file, got $actual"
}

require_line() {
    local pattern=$1
    local file=$2

    rg -q -- "$pattern" "$file" || fail "missing '$pattern' in $file"
}

[[ -x $qemu_bin ]] || fail "QEMU binary is not executable: $qemu_bin"
command -v "$dtc_bin" >/dev/null || fail "dtc not found: $dtc_bin"
command -v "$fdtget_bin" >/dev/null || fail "fdtget not found: $fdtget_bin"
command -v rg >/dev/null || fail "rg not found"
"$root_dir/scripts/check-cangyao-p1.sh" "$qemu_bin"

"$qemu_bin" -machine cangyao-rv64,dumpdtb="$tmpdir/cangyao.dtb" \
    -S -nographic -serial none -monitor none >"$tmpdir/dumpdtb.log" 2>&1
"$dtc_bin" -I dtb -O dts "$tmpdir/cangyao.dtb" >"$tmpdir/cangyao.dts" \
    2>"$tmpdir/dtc.err"
[[ ! -s $tmpdir/dtc.err ]] || fail "dtc emitted warnings: $(<"$tmpdir/dtc.err")"

# dtc renders a two-string compatible with a literal \0 between the entries.
# Both strings must be asserted: arm,pl330 is what dma-pl330 matches on, while
# arm,primecell is what puts the node on the AMBA bus so it is probed at all
# (Documentation/devicetree/bindings/dma/arm,pl330.yaml requires the pair).
# Asserting only "arm,pl330" would pass on a node that never binds -- and did
# not fail when the second string was added, so it was checking nothing.
require_count 3 'compatible = "arm,pl330\\0arm,primecell";' "$tmpdir/cangyao.dts"
# Anchored on the closing quote and semicolon for the same reason: an
# unanchored prefix silently stops matching the moment a second compatible
# string is appended, which turns the assertion off instead of failing it.
require_count 3 'compatible = "arasan,sdhci-8.9a";' "$tmpdir/cangyao.dts"
require_count 3 'compatible = "generic-ahci";' "$tmpdir/cangyao.dts"
for entry in \
    'fe210000 12e' \
    'fe220000 12f' \
    'fe230000 130'; do
    read -r address source <<<"$entry"
    actual_interrupts=$("$fdtget_bin" -t x "$tmpdir/cangyao.dtb" \
        "/soc/ahci@$address" interrupts) ||
        fail "cannot read interrupts from /soc/ahci@$address"
    [[ $actual_interrupts == "$source 4" ]] ||
        fail "/soc/ahci@$address interrupts are '$actual_interrupts', want '$source 4'"
done
require_count 2 'compatible = "cdns,gem";' "$tmpdir/cangyao.dts"
require_count 1 'compatible = "pci-host-ecam-generic";' "$tmpdir/cangyao.dts"
require_count 3 '#dma-cells = <0x01>;' "$tmpdir/cangyao.dts"
require_line 'pci@a40000000' "$tmpdir/cangyao.dts"
require_line '80000000' "$tmpdir/cangyao.dts"
require_line 'msi-parent = <' "$tmpdir/cangyao.dts"
require_line 'interrupt-map =' "$tmpdir/cangyao.dts"

qtest_bin="$(dirname "$qemu_bin")/tests/qtest/cangyao-rv64-test"
[[ -x $qtest_bin ]] || fail "Cangyao QTest binary is not executable: $qtest_bin"
for qtest_case in p2_fabric_instances p2_dma_transfer_and_abort \
                  p2_dwc2_instances p2_gem_loopback_dma \
                  p2_gem_external_backend p2_virtio_crypto p2_ahci_disk \
                  p2_board_backends p2_pcie_topology pcie_ecam p2_usb_xhci \
                  p2_usb_xhci_cmd_evt p2_sdhci_data_irq \
                  p2_emmc_migration p2_emmc_rejects_gp_partitions \
                  p2_rk3588_count_parity; do
    QTEST_QEMU_BINARY="$qemu_bin" "$qtest_bin" \
        -p "/riscv64/machine/cangyao-rv64/$qtest_case"
done

echo "Cangyao P2 verification passed (QEMU only)."
