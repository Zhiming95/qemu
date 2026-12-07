#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
set -euo pipefail

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
qemu_root=$(cd "$script_dir/.." && pwd)
workspace_root=$(cd "$qemu_root/.." && pwd)

default_qemu="$qemu_root/build/qemu-system-riscv64"
qemu_bin=${CANGYAO_QEMU:-"$default_qemu"}
opensbi_bin=${CANGYAO_OPENSBI:-"$workspace_root/opensbi/build/platform/generic/firmware/fw_dynamic.bin"}
uboot_bin=${CANGYAO_UBOOT:-"$workspace_root/u-boot/build/cangyao-p4/u-boot.bin"}
kernel_image=${CANGYAO_KERNEL:-"$workspace_root/linux/build/cangyao-p4/arch/riscv/boot/Image"}
initrd_image=${CANGYAO_INITRD:-"$workspace_root/buildroot/build/cangyao-p4/images/rootfs.cpio.gz"}
evidence_root=${CANGYAO_BSP_EVIDENCE_DIR:-"$qemu_root/.omo/evidence/cangyao-linux-port/p4-gate-runs"}
output_dir=
qemu_is_default=1

usage()
{
    cat <<'EOF'
Usage: scripts/check-cangyao-linux-bsp.sh [options]

Build the selected QEMU binary incrementally, check the required P4 artifacts,
validate the runtime-generated DTB, then run independent P4 extended-I/O
normal-MSI-X and pci=nomsi/INTx suites.  Each suite also validates the complete
base guest probe, so the unified gate starts exactly two QEMU guest boots.
All output is retained.

Options:
  --qemu PATH        QEMU binary (skips the default incremental QEMU build)
  --opensbi PATH     OpenSBI fw_dynamic.bin
  --uboot PATH       U-Boot cangyao-p4 u-boot.bin
  --kernel PATH      Linux Image
  --initrd PATH      Buildroot rootfs.cpio.gz
  --output-dir DIR   Directory in which to retain this run's logs
  -h, --help         Show this help

The artifact options also have CANGYAO_QEMU, CANGYAO_OPENSBI, CANGYAO_UBOOT,
CANGYAO_KERNEL, and CANGYAO_INITRD environment-variable equivalents.
EOF
}

while (($#)); do
    case $1 in
    --qemu|--opensbi|--uboot|--kernel|--initrd|--output-dir)
        (($# >= 2)) || { printf 'missing argument for %s\n' "$1" >&2; exit 2; }
        case $1 in
        --qemu) qemu_bin=$2; qemu_is_default=0 ;;
        --opensbi) opensbi_bin=$2 ;;
        --uboot) uboot_bin=$2 ;;
        --kernel) kernel_image=$2 ;;
        --initrd) initrd_image=$2 ;;
        --output-dir) output_dir=$2 ;;
        esac
        shift 2
        ;;
    -h|--help)
        usage
        exit 0
        ;;
    *)
        printf 'unknown option: %s\n' "$1" >&2
        usage >&2
        exit 2
        ;;
    esac
done

if [[ $qemu_bin != "$default_qemu" ]]; then
    qemu_is_default=0
fi

if [[ -n $output_dir ]]; then
    run_dir=$output_dir
    mkdir -p "$(dirname "$run_dir")"
    if ! mkdir -m 700 -- "$run_dir"; then
        printf 'refusing existing or uncreatable output directory: %s\n' \
            "$run_dir" >&2
        exit 2
    fi
else
    mkdir -p "$evidence_root"
    run_dir=$(mktemp -d \
        "$evidence_root/$(date -u +%Y%m%dT%H%M%SZ)-$$.XXXXXX")
fi
run_dir=$(cd "$run_dir" && pwd)
gate_log="$run_dir/cangyao-linux-bsp.log"
artifact_log="$run_dir/artifacts.sha256"

fail()
{
    printf 'Cangyao Linux BSP verification failed: %s\n' "$*" | tee -a "$gate_log" >&2
    printf 'retained log: %s\n' "$gate_log" >&2
    exit 1
}

require_file()
{
    local path=$1
    local description=$2

    [[ -f $path ]] || fail "$description does not exist: $path"
    [[ -r $path ]] || fail "$description is not readable: $path"
}

run_step()
{
    local description=$1
    shift
    local -a statuses

    {
        printf '\n==> %s\nCOMMAND:' "$description"
        printf ' %q' "$@"
        printf '\n'
    } | tee -a "$gate_log"
    set +e
    "$@" 2>&1 | tee -a "$gate_log"
    statuses=("${PIPESTATUS[@]}")
    set -e
    [[ ${statuses[0]} == 0 ]] || fail "$description exited with status ${statuses[0]}"
    [[ ${statuses[1]} == 0 ]] || fail "could not retain output for $description"
}

verify_extended_io_contract()
{
    local records record count=0
    local original_status cleanup_status run_media_cleanup
    local media_dir media_cleanup media_basename
    local monitor_dir monitor_cleanup monitor_basename
    local stream_dir stream_cleanup stream_basename

    mapfile -t records < <(find "$run_dir/p4-runs" -mindepth 2 -maxdepth 2 \
        -type f -name resource-final-record.tsv -print | sort)
    ((${#records[@]} == 2)) ||
        fail "extended-I/O contract requires two final records, found ${#records[@]}"
    for record in "${records[@]}"; do
        count=$((count + 1))
        [[ -f $record && ! -L $record ]] ||
            fail "extended-I/O final record is not a regular file: $record"
        original_status=$(awk -F '\t' '$1 == "original_status" { print $2 }' "$record")
        cleanup_status=$(awk -F '\t' '$1 == "cleanup_status" { print $2 }' "$record")
        run_media_cleanup=$(awk -F '\t' '$1 == "run_media_cleanup" { print $2 }' "$record")
        [[ $original_status == 0 && $cleanup_status == 0 &&
           $run_media_cleanup == removed ]] ||
            fail "extended-I/O final status is not clean: $record"

        media_dir=$(awk -F '\t' '$1 == "extended_media_dir" { print $2 }' "$record")
        media_cleanup=$(awk -F '\t' '$1 == "extended_media_cleanup" { print $2 }' "$record")
        monitor_dir=$(awk -F '\t' '$1 == "qom_monitor_dir" { print $2 }' "$record")
        monitor_cleanup=$(awk -F '\t' '$1 == "qom_monitor_cleanup" { print $2 }' "$record")
        stream_dir=$(awk -F '\t' '$1 == "extended_stream_dir" { print $2 }' "$record")
        stream_cleanup=$(awk -F '\t' '$1 == "extended_stream_cleanup" { print $2 }' "$record")
        media_basename=${media_dir##*/}
        monitor_basename=${monitor_dir##*/}
        stream_basename=${stream_dir##*/}
        [[ $media_dir == /* && $media_basename == cangyao-p4-io-media.* &&
           $media_cleanup == removed && ! -e $media_dir && ! -L $media_dir ]] ||
            fail "extended media cleanup contract failed: $record"
        [[ $monitor_dir == /* && $monitor_basename == cyp4io-mon.* &&
           $monitor_cleanup == removed && ! -e $monitor_dir && ! -L $monitor_dir ]] ||
            fail "QOM monitor cleanup contract failed: $record"
        [[ $stream_dir == /* && $stream_basename == cangyao-p4-io-serial.* &&
           $stream_cleanup == removed && ! -e $stream_dir && ! -L $stream_dir ]] ||
            fail "extended stream cleanup contract failed: $record"
    done
    printf 'Extended-I/O resource contract verified: %d/2 final records, QEMU-only.\n' \
        "$count" | tee -a "$gate_log"
}

printf 'Cangyao Linux BSP QEMU-only gate\n' | tee "$gate_log"
printf 'run directory: %s\n' "$run_dir" | tee -a "$gate_log"

require_file "$opensbi_bin" 'OpenSBI firmware'
require_file "$uboot_bin" 'U-Boot image'
require_file "$kernel_image" 'Linux Image'
require_file "$initrd_image" 'Buildroot initrd'

if [[ $qemu_is_default == 1 ]]; then
    run_step 'incremental Cangyao RISC-V QEMU build' \
        ninja -C "$qemu_root/build" qemu-system-riscv64
else
    require_file "$qemu_bin" 'QEMU binary override'
fi
[[ -x $qemu_bin ]] || fail "QEMU binary is not executable: $qemu_bin"

{
    printf 'qemu=%s\n' "$(sha256sum "$qemu_bin")"
    printf 'opensbi=%s\n' "$(sha256sum "$opensbi_bin")"
    printf 'uboot=%s\n' "$(sha256sum "$uboot_bin")"
    printf 'kernel=%s\n' "$(sha256sum "$kernel_image")"
    printf 'initrd=%s\n' "$(sha256sum "$initrd_image")"
} | tee "$artifact_log" | tee -a "$gate_log"

run_step 'runtime-generated Linux DTB contract' \
    "$script_dir/check-cangyao-linux-dtb-contract.sh" \
    --output-dir "$run_dir/generated-dtb" "$qemu_bin"

common_env=(
    env
    "CANGYAO_OPENSBI=$opensbi_bin"
    "CANGYAO_UBOOT=$uboot_bin"
    "CANGYAO_KERNEL=$kernel_image"
    "CANGYAO_INITRD=$initrd_image"
    "CANGYAO_P4_EVIDENCE_DIR=$run_dir/p4-runs"
    "CANGYAO_P4_EXTENDED_IO_EVIDENCE_DIR=$run_dir/p4-extended-io-runs"
)
run_step 'Linux guest I/O suite (normal MSI-X)' \
    "${common_env[@]}" CANGYAO_P4_EXTENDED_IO=1 CANGYAO_P4_EXTENDED_IO_MODE=normal \
    "$script_dir/check-cangyao-p4.sh" "$qemu_bin"
run_step 'Linux guest I/O suite (pci=nomsi INTx)' \
    "${common_env[@]}" CANGYAO_P4_EXTENDED_IO=1 CANGYAO_P4_EXTENDED_IO_MODE=nomsi \
    "$script_dir/check-cangyao-p4.sh" "$qemu_bin"

verify_extended_io_contract

printf 'Cangyao Linux BSP verification passed (QEMU only).\n' | tee -a "$gate_log"
