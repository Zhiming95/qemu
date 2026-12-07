#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
set -euo pipefail

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
qemu_root=$(cd "$script_dir/.." && pwd)
workspace_root=$(cd "$qemu_root/.." && pwd)

qemu_bin=${CANGYAO_QEMU:-"$qemu_root/build/qemu-system-riscv64"}
opensbi_bin=${CANGYAO_OPENSBI:-"$workspace_root/opensbi/build/platform/generic/firmware/fw_dynamic.bin"}
uboot_bin=${CANGYAO_UBOOT:-"$workspace_root/u-boot/build/cangyao-p4/u-boot.bin"}
kernel_image=${CANGYAO_KERNEL:-"$workspace_root/linux/build/cangyao-pvpanic/arch/riscv/boot/Image"}
base_initrd=${CANGYAO_INITRD:-"$workspace_root/buildroot/build/cangyao-p4/images/rootfs.cpio.gz"}
fixture=${CANGYAO_PVPANIC_INIT:-"$qemu_root/tests/data/cangyao-pvpanic-init"}
evidence_root=${CANGYAO_PVPANIC_EVIDENCE_DIR:-"$qemu_root/.omo/evidence/cangyao-pvpanic/linux-runs"}
case_timeout=${CANGYAO_PVPANIC_TIMEOUT:-20}

if [[ ! $case_timeout =~ ^[1-9][0-9]*$ ]]; then
    printf 'Cangyao Linux pvpanic verification failed: timeout must be a positive integer: %s\n' \
        "$case_timeout" >&2
    exit 1
fi

active_pids=()

track_process()
{
    active_pids+=("$1")
}

cleanup_processes()
{
    local pid

    for pid in "${active_pids[@]}"; do
        kill "$pid" 2>/dev/null || true
    done
    for pid in "${active_pids[@]}"; do
        wait "$pid" 2>/dev/null || true
    done
    active_pids=()
}

fail()
{
    printf 'Cangyao Linux pvpanic verification failed: %s\n' "$*" >&2
    exit 1
}

require_file()
{
    [[ -f $1 ]] || fail "$2 does not exist: $1"
}

require_executable()
{
    [[ -x $1 ]] || fail "$2 is not executable: $1"
}

require_file "$qemu_bin" QEMU
require_file "$opensbi_bin" OpenSBI
require_file "$uboot_bin" U-Boot
require_file "$kernel_image" 'Linux Image'
require_file "$base_initrd" 'Buildroot initramfs'
require_file "$fixture" 'pvpanic init fixture'
require_executable "$qemu_bin" QEMU
command -v cpio >/dev/null 2>&1 || fail 'cpio is required to build the test initramfs'
command -v nc >/dev/null 2>&1 || fail 'nc with Unix socket support is required'

kernel_build_dir=$(cd "$(dirname "$kernel_image")/../../.." && pwd)
kernel_config=$kernel_build_dir/.config
require_file "$kernel_config" 'Linux build configuration'
rg -q '^CONFIG_PVPANIC=y$' "$kernel_config" ||
    fail "Linux build lacks CONFIG_PVPANIC=y: $kernel_config"
rg -q '^CONFIG_PVPANIC_PCI=y$' "$kernel_config" ||
    fail "Linux build lacks CONFIG_PVPANIC_PCI=y: $kernel_config"

run_id=$(date -u +%Y%m%dT%H%M%SZ)-$$
run_root=$evidence_root/$run_id
mkdir -p "$run_root"
staging=$(mktemp -d "${TMPDIR:-/tmp}/cangyao-pvpanic-initramfs.XXXXXX")
socket_root=$(mktemp -d "${TMPDIR:-/tmp}/cangyao-pvpanic-sockets.XXXXXX")
trap 'cleanup_processes; rm -rf "$staging" "$socket_root"' EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

gzip_extract_log=$run_root/gzip-extract.log
cpio_extract_log=$run_root/cpio-extract.log
set +e
gzip -dc "$base_initrd" 2>"$gzip_extract_log" |
    (cd "$staging" && cpio -idm --quiet --no-absolute-filenames \
        2>"$cpio_extract_log")
pipeline_status=("${PIPESTATUS[@]}")
set -e
gzip_status=${pipeline_status[0]}
cpio_status=${pipeline_status[1]}
if ((gzip_status != 0)); then
    fail "cannot decompress Buildroot initramfs (gzip status $gzip_status); see $gzip_extract_log"
fi
if ((cpio_status != 0)); then
    cpio_mknod_error='cpio: dev/console: Cannot mknod: Operation not permitted'
    if ((cpio_status != 2)) ||
       [[ $(wc -l <"$cpio_extract_log") -ne 1 ]] ||
       [[ $(<"$cpio_extract_log") != "$cpio_mknod_error" ]]; then
        fail "cannot extract Buildroot initramfs (cpio status $cpio_status); see $cpio_extract_log"
    fi
fi
install -m 0755 "$fixture" "$staging/init"
[[ -x $staging/bin/sh ]] || fail 'base initramfs has no /bin/sh after extraction'
[[ -x $staging/bin/mount ]] || fail 'base initramfs has no /bin/mount after extraction'
initrd_image=$run_root/pvpanic-initrd.cpio.gz
(cd "$staging" && find . -print0 | cpio --null -o -H newc --owner=0:0 --quiet) |
    gzip -1 >"$initrd_image"

initrd_size=$(stat -c %s "$initrd_image")
initrd_hex=$(printf '%x' "$initrd_size")
sha256sum "$qemu_bin" "$opensbi_bin" "$uboot_bin" "$kernel_image" "$base_initrd" \
    "$fixture" "$initrd_image" >"$run_root/artifacts.sha256"
printf 'qemu=%s\nopensbi=%s\nuboot=%s\nkernel=%s\ninitrd=%s\n' \
    "$qemu_bin" "$opensbi_bin" "$uboot_bin" "$kernel_image" "$initrd_image" \
    >"$run_root/inputs.env"

run_case()
{
    local case_name=$1
    local event_mode=$2
    local expected_event=$3
    local case_root=$run_root/$case_name
    local serial_socket=$socket_root/$case_name.serial.sock
    local qmp_socket=$socket_root/$case_name.qmp.sock
    local qmp_fifo=$socket_root/$case_name.qmp.in
    local serial_fifo=$socket_root/$case_name.serial.in
    local qemu_pid qmp_pid serial_pid qmp_fd serial_fd
    local deadline panic_seen=0 notification_seen=0
    local barrier_sent=0 barrier_seen=0 barrier_recheck=0

    mkdir -p "$case_root"
    "$qemu_bin" -machine cangyao-rv64 -m 4G -nographic -monitor none \
        -serial "unix:$serial_socket,server=on,wait=off" \
        -qmp "unix:$qmp_socket,server=on,wait=off" \
        -bios "$opensbi_bin" -kernel "$uboot_bin" \
        -device "loader,file=$kernel_image,addr=0x90400000,force-raw=on" \
        -device "loader,file=$initrd_image,addr=0x92200000,force-raw=on" \
        -device pvpanic-pci,bus=pcie.0,addr=0x6,events=0x7 \
        -action panic=none >"$case_root/qemu.log" 2>&1 &
    qemu_pid=$!
    track_process "$qemu_pid"

    for _ in $(seq 1 100); do
        [[ -S $serial_socket && -S $qmp_socket ]] && break
        sleep 0.1
    done
    [[ -S $serial_socket && -S $qmp_socket ]] ||
        fail "$case_name QEMU did not create serial/QMP sockets"

    mkfifo "$qmp_fifo" "$serial_fifo"
    nc -U "$qmp_socket" <"$qmp_fifo" >"$case_root/qmp.log" 2>&1 &
    qmp_pid=$!
    track_process "$qmp_pid"
    nc -U "$serial_socket" <"$serial_fifo" >"$case_root/serial.log" 2>&1 &
    serial_pid=$!
    track_process "$serial_pid"

    exec {qmp_fd}<>"$qmp_fifo"
    exec {serial_fd}<>"$serial_fifo"
    printf '%s\n' '{"execute":"qmp_capabilities"}' >&"$qmp_fd"
    sleep 1
    printf '\n' >&"$serial_fd"
    sleep 3
    printf '%s\n' "setenv bootargs earlycon=uart8250,mmio,0xfd890000,115200n8 keep_bootcon console=ttyS0,115200 pvpanic-events=$event_mode" >&"$serial_fd"
    sleep 1
    printf "booti 0x90400000 0x92200000:0x%s \${fdtcontroladdr}\n" "$initrd_hex" >&"$serial_fd"

    deadline=$((SECONDS + case_timeout))
    while ((SECONDS < deadline)); do
        if rg -q '^CANGYAO_PVPANIC_PANIC_TRIGGER=pid1-exit\r?$' "$case_root/serial.log" &&
            rg -q -- '---\[ end Kernel panic - not syncing: Attempted to kill init!.*\]---' \
                "$case_root/serial.log"; then
            panic_seen=1
        fi
        if rg -q '"event"[[:space:]]*:[[:space:]]*"GUEST_PANICKED"' "$case_root/qmp.log"; then
            notification_seen=1
        fi
        if ((panic_seen && !barrier_sent)); then
            printf '%s\n' '{"execute":"query-status","id":"pvpanic-panic-barrier"}' >&"$qmp_fd"
            barrier_sent=1
        fi
        if ((barrier_sent && !barrier_seen)) &&
           awk '
               /"id"[[:space:]]*:[[:space:]]*"pvpanic-panic-barrier"/ &&
               /"return"[[:space:]]*:/ &&
               /"status"[[:space:]]*:/ &&
               /"running"[[:space:]]*:/ &&
               !/"error"[[:space:]]*:/ { found=1 }
               END { exit !found }
           ' "$case_root/qmp.log"; then
            barrier_seen=1
        fi
        if ((barrier_seen && !barrier_recheck)); then
            sleep 1
            barrier_recheck=1
            continue
        fi
        if ((barrier_recheck)); then
            notification_seen=0
            if rg -q '"event"[[:space:]]*:[[:space:]]*"GUEST_PANICKED"' "$case_root/qmp.log"; then
                notification_seen=1
            fi
            ((expected_event == 0 || notification_seen)) && break
        fi
        sleep 1
    done

    exec {qmp_fd}>&-
    exec {serial_fd}>&-
    cleanup_processes
    [[ $panic_seen == 1 ]] || fail "$case_name did not show the real PID1-triggered Linux panic"
    [[ $barrier_seen == 1 && $barrier_recheck == 1 ]] ||
        fail "$case_name lacks a correlated QMP query-status response after the Linux panic"
    rg -q '"return": \{\}' "$case_root/qmp.log" ||
        fail "$case_name QMP capability handshake is missing"
    rg -q '^CANGYAO_PVPANIC_BOUND=1\r?$' "$case_root/serial.log" ||
        fail "$case_name Linux pvpanic-pci driver did not bind"
    rg -q '^CANGYAO_PVPANIC_CAPABILITY=7\r?$' "$case_root/serial.log" ||
        fail "$case_name capability readback is not 7"

    if ((expected_event)); then
        rg -q '^CANGYAO_PVPANIC_EVENTS=7\r?$' "$case_root/serial.log" ||
            fail "$case_name Linux events was not 7"
        [[ $notification_seen == 1 ]] || fail "$case_name lacks QMP GUEST_PANICKED"
    else
        rg -q '^CANGYAO_PVPANIC_EVENTS_BEFORE=7\r?$' "$case_root/serial.log" ||
            fail "$case_name did not start with events=7"
        rg -q '^CANGYAO_PVPANIC_EVENTS=0\r?$' "$case_root/serial.log" ||
            fail "$case_name did not disable events through Linux sysfs"
        [[ $notification_seen == 0 ]] || fail "$case_name emitted QMP GUEST_PANICKED with events=0"
    fi

    sha256sum "$case_root/serial.log" "$case_root/qmp.log" >"$case_root/logs.sha256"
    printf 'CANGYAO_PVPANIC_CASE=%s\nCANGYAO_PVPANIC_EVENTS=%s\nCANGYAO_PVPANIC_KERNEL_PANIC=1\nCANGYAO_PVPANIC_QMP_GUEST_PANICKED=%s\n' \
        "$case_name" "$event_mode" "$notification_seen" >"$case_root/result.env"
}

run_case positive 1 1
run_case negative 0 0
printf 'Cangyao Linux pvpanic-pci verification passed (QEMU only).\n'
printf 'Evidence: %s\n' "$run_root"
