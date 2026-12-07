#!/usr/bin/env bash
#
# Observe the PCI config-space identity of every runtime_optional model that the
# admission matrix routes through the "pcie" fixture.
#
# Unlike the SPI-NOR JEDEC matrix (which is derived statically from the model's
# part table), PCI ids are gathered by actually booting cangyao-rv64 with the
# device plugged into pcie.0 slot 0x06 and reading its config space through the
# real gpex ECAM window.  Class code and revision are recorded alongside
# vendor/device because several models share a vendor:device pair and can only
# be told apart by those fields.
#
# Row format:
#   device_name <TAB> vendor:device <TAB> class(6 hex) <TAB> revision(2 hex)
set -euo pipefail

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
root_dir=$(cd "$script_dir/.." && pwd)
qemu_bin=${CANGYAO_QEMU_BINARY:-"$root_dir/build/qemu-system-riscv64"}
admission=${1:-"$script_dir/cangyao-runtime-admission.tsv"}

[[ -x $qemu_bin ]] || { printf 'error: QEMU binary is not executable: %s\n' "$qemu_bin" >&2; exit 1; }
[[ -f $admission ]] || { printf 'error: admission matrix does not exist: %s\n' "$admission" >&2; exit 1; }

workdir=$(mktemp -d "${TMPDIR:-/tmp}/cangyao-pci-id.XXXXXX")
trap 'rm -rf -- "$workdir"' EXIT

# Slot 0x06 on bus 0: ECAM offset = slot << 15.
ecam_id=$((0x0a40000000 + (6 << 15) + 0x00))
ecam_class=$((0x0a40000000 + (6 << 15) + 0x08))

# Mirror the extra objects/backends each model needs, exactly as the qtest
# admission fixture does; without them QEMU refuses to construct the device.
extra_args()
{
    case $1 in
    ctucan_pci|mioe3680_pci|pcm3680_pci)
        printf -- '-object can-bus,id=can0 -device %s,bus=pcie.0,addr=0x6,canbus0=can0,canbus1=can0' "$1" ;;
    kvaser_pci)
        printf -- '-object can-bus,id=can0 -device kvaser_pci,bus=pcie.0,addr=0x6,canbus=can0' ;;
    ivshmem-plain)
        printf -- '-object memory-backend-ram,id=shmem,size=1M -device %s,bus=pcie.0,addr=0x6,memdev=shmem' "$1" ;;
    ivshmem-doorbell)
        # Needs a live socket peer; identity is not observable here.
        printf -- 'SKIP' ;;
    nvme)
        printf -- '-device nvme,bus=pcie.0,addr=0x6,serial=runtime' ;;
    virtio-blk-pci*)
        printf -- '-drive if=none,id=drv0,file=null-co://,format=raw -device %s,bus=pcie.0,addr=0x6,drive=drv0' "$1" ;;
    pcie-root-port|ioh3420)
        printf -- '-device %s,bus=pcie.0,addr=0x6,id=parent,chassis=1,slot=1' "$1" ;;
    x3130-upstream)
        printf -- '-device x3130-upstream,bus=pcie.0,addr=0x6,id=parent,port=1' ;;
    pci-bridge|pci-bridge-seat)
        printf -- '-device %s,bus=pcie.0,addr=0x6,chassis_nr=1' "$1" ;;
    xio3130-downstream)
        printf -- '-device xio3130-downstream,bus=pcie.0,addr=0x6,chassis=1,slot=1,port=1' ;;
    *)
        printf -- '-drive if=none,id=drv0,file=null-co://,format=raw -device %s,bus=pcie.0,addr=0x6' "$1" ;;
    esac
}

printf '# cangyao-pci-id-matrix-v1\n'
printf 'device_name\tvendor_device\tclass_code\trevision\n'

while IFS= read -r model; do
    args=$(extra_args "$model")
    if [[ $args == SKIP ]]; then
        continue
    fi

    # The qtest line protocol has no "quit" verb; closing stdin is how the
    # session ends, and QEMU's exit status after that is not meaningful here.
    # Only the config-space reads below decide pass or fail.
    #
    # args is a deliberately word-split argument list.
    # shellcheck disable=SC2086
    { printf 'readl %s\n' "$ecam_id"
      printf 'readl %s\n' "$ecam_class"; } |
        timeout 30 "$qemu_bin" -machine cangyao-rv64,accel=qtest -display none \
            -serial none -S -qtest stdio $args \
            >"$workdir/out" 2>"$workdir/err" || true

    mapfile -t words < <(grep -oE '^OK 0x[0-9a-f]+$' "$workdir/out" | sed 's/^OK //')
    if [[ ${#words[@]} -lt 2 ]]; then
        printf 'error: %s produced no config-space reads\n' "$model" >&2
        exit 1
    fi

    id_word=$((words[0]))
    class_word=$((words[1]))
    vendor=$((id_word & 0xffff))
    device=$(((id_word >> 16) & 0xffff))
    revision=$((class_word & 0xff))
    class_code=$(((class_word >> 8) & 0xffffff))

    if [[ $vendor -eq 0xffff || $vendor -eq 0 ]]; then
        printf 'error: %s reported no vendor id at slot 0x06\n' "$model" >&2
        exit 1
    fi

    printf '%s\t%04x:%04x\t%06x\t%02x\n' \
        "$model" "$vendor" "$device" "$class_code" "$revision"
done < <(awk -F '\t' 'NR > 2 && $2 == "pcie" { print $1 }' "$admission" | LC_ALL=C sort -u) |
    LC_ALL=C sort -t $'\t' -k1,1
