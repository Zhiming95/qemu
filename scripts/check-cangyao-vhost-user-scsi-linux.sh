#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
set -euo pipefail

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
qemu_root=$(cd "$script_dir/.." && pwd)
workspace_root=$(cd "$qemu_root/.." && pwd)

qemu_bin=${CANGYAO_QEMU:-"$qemu_root/build/qemu-system-riscv64"}
opensbi_bin=${CANGYAO_OPENSBI:-"$workspace_root/opensbi/build/platform/generic/firmware/fw_dynamic.bin"}
uboot_bin=${CANGYAO_UBOOT:-"$workspace_root/u-boot/build/cangyao-p4/u-boot.bin"}
kernel_image=${CANGYAO_KERNEL:-"$workspace_root/linux/build/cangyao-p4/arch/riscv/boot/Image"}
base_initrd=${CANGYAO_INITRD:-"$workspace_root/buildroot/build/cangyao-p4/images/rootfs.cpio.gz"}
fixture=${CANGYAO_VHOST_USER_SCSI_INIT:-"$qemu_root/tests/data/cangyao-vhost-user-scsi-init"}
backend_bin=${CANGYAO_VHOST_USER_SCSI_BACKEND:-"$qemu_root/.omo/evidence/cangyao-vsock/backend/vhost-device/target/release/vhost-device-scsi"}
backend_patch=${CANGYAO_VHOST_USER_SCSI_BACKEND_PATCH:-"$qemu_root/scripts/cangyao-vhost-user-scsi-backend.patch"}
evidence_root=${CANGYAO_VHOST_USER_SCSI_EVIDENCE_DIR:-"$qemu_root/.omo/evidence/cangyao-vhost-user-scsi/linux-runs"}
case_timeout=${CANGYAO_VHOST_USER_SCSI_TIMEOUT:-60}

fail() { printf 'Cangyao vhost-user-scsi verification failed: %s\n' "$*" >&2; exit 1; }
require_file() { [[ -f $1 ]] || fail "$2 does not exist: $1"; }
require_executable() { [[ -x $1 ]] || fail "$2 is not executable: $1"; }

wait_for_socket()
{
    local path=$1 deadline=$((SECONDS + case_timeout))
    while ((SECONDS < deadline)); do
        [[ -S $path ]] && return 0
        sleep 0.1
    done
    return 1
}

wait_for_marker()
{
    local log=$1 marker=$2 deadline=$((SECONDS + case_timeout))
    while ((SECONDS < deadline)); do
        if [[ -f $log ]] && rg -q "^$marker\\r?$" "$log"; then return 0; fi
        sleep 0.2
    done
    return 1
}

require_file "$qemu_bin" QEMU
require_file "$opensbi_bin" OpenSBI
require_file "$uboot_bin" U-Boot
require_file "$kernel_image" 'Linux Image'
require_file "$base_initrd" 'Buildroot initramfs'
require_file "$fixture" 'vhost-user-scsi init fixture'
require_file "$backend_bin" 'vhost-device-scsi backend'
require_file "$backend_patch" 'vhost-device-scsi backend patch'
require_executable "$qemu_bin" QEMU
require_executable "$backend_bin" 'vhost-device-scsi backend'
command -v cpio >/dev/null 2>&1 || fail 'cpio is required'
command -v nc >/dev/null 2>&1 || fail 'nc with Unix socket support is required'

kernel_build_dir=$(cd "$(dirname "$kernel_image")/../../.." && pwd)
kernel_config=$kernel_build_dir/.config
require_file "$kernel_config" 'Linux build configuration'
for config in CONFIG_SCSI CONFIG_SCSI_VIRTIO CONFIG_BLK_DEV_SD CONFIG_VIRTIO CONFIG_VIRTIO_PCI CONFIG_PCI CONFIG_SYSFS; do
    rg -q "^$config=y$" "$kernel_config" || fail "Linux build lacks $config=y: $kernel_config"
done

run_id=$(date -u +%Y%m%dT%H%M%SZ)-$$
run_root=$evidence_root/$run_id
mkdir -p "$run_root"
staging=$(mktemp -d "${TMPDIR:-/tmp}/cangyao-vhost-scsi-initramfs.XXXXXX")
socket_root=$(mktemp -d "${TMPDIR:-/tmp}/cangyao-vhost-scsi-sockets.XXXXXX")
backend_pid=''
qemu_pid=''
serial_pid=''
serial_fd=''
cleanup()
{
    if [[ -n $qemu_pid ]]; then kill "$qemu_pid" 2>/dev/null || true; fi
    if [[ -n $backend_pid ]]; then kill "$backend_pid" 2>/dev/null || true; fi
    if [[ -n $serial_pid ]]; then kill "$serial_pid" 2>/dev/null || true; fi
    if [[ -n $qemu_pid ]]; then wait "$qemu_pid" 2>/dev/null || true; fi
    if [[ -n $backend_pid ]]; then wait "$backend_pid" 2>/dev/null || true; fi
    if [[ -n $serial_pid ]]; then wait "$serial_pid" 2>/dev/null || true; fi
    if [[ -n $serial_fd ]]; then exec {serial_fd}>&- || true; fi
    rm -rf "$staging" "$socket_root"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

gzip_extract_log=$run_root/gzip-extract.log
cpio_extract_log=$run_root/cpio-extract.log
gzip -dc "$base_initrd" >"$run_root/base-initrd.cpio" 2>"$gzip_extract_log" ||
    fail 'cannot decompress Buildroot initramfs'
set +e
(cd "$staging" && cpio -idm --quiet --no-absolute-filenames <"$run_root/base-initrd.cpio" 2>"$cpio_extract_log")
cpio_status=$?
set -e
if ((cpio_status != 0)); then
    [[ $cpio_status == 2 && $(<"$cpio_extract_log") == 'cpio: dev/console: Cannot mknod: Operation not permitted' ]] ||
        fail "cannot extract Buildroot initramfs; see $cpio_extract_log"
fi
install -m 0755 "$fixture" "$staging/init"
[[ -x $staging/bin/sh && -x $staging/bin/mount && -x $staging/bin/dd && -x $staging/usr/bin/od ]] ||
    fail 'base initramfs lacks required guest tools'
initrd_image=$run_root/vhost-user-scsi-initrd.cpio.gz
(cd "$staging" && find . -print0 | cpio --null -o -H newc --owner=0:0 --quiet) | gzip -1 >"$initrd_image"
initrd_hex=$(printf '%x' "$(stat -c %s "$initrd_image")")

disk_image=$run_root/scsi.raw
dd if=/dev/zero of="$disk_image" bs=512 count=128 status=none
printf 'CANGYAO-SCSI-OK!' | dd of="$disk_image" bs=1 conv=notrunc status=none
sha256sum "$qemu_bin" "$opensbi_bin" "$uboot_bin" "$kernel_image" "$base_initrd" \
    "$backend_bin" "$backend_patch" "$fixture" "$initrd_image" "$disk_image" >"$run_root/artifacts.sha256"
{
    printf 'qemu=%s\nopensbi=%s\nuboot=%s\nkernel=%s\nbase_initrd=%s\n' \
        "$qemu_bin" "$opensbi_bin" "$uboot_bin" "$kernel_image" "$base_initrd"
    printf 'backend=%s\nbackend_patch=%s\nfixture=%s\ninitrd=%s\ndisk=%s\n' \
        "$backend_bin" "$backend_patch" "$fixture" "$initrd_image" "$disk_image"
} >"$run_root/inputs.env"

case_root=$run_root/positive
mkdir -p "$case_root"
backend_socket=$socket_root/scsi.sock
serial_socket=$socket_root/serial.sock
serial_fifo=$socket_root/serial.in
"$backend_bin" --read-only --solid-state --socket-path "$backend_socket" "$disk_image" \
    >"$case_root/backend.log" 2>&1 &
backend_pid=$!
wait_for_socket "$backend_socket" || fail 'backend did not create its socket'

"$qemu_bin" -machine 'cangyao-rv64,memory-backend=mem0' -m 4G -nographic -monitor none \
    -object 'memory-backend-memfd,id=mem0,size=4G,share=on' \
    -serial "unix:$serial_socket,server=on,wait=off" \
    -bios "$opensbi_bin" -kernel "$uboot_bin" \
    -device "loader,file=$kernel_image,addr=0x90400000,force-raw=on" \
    -device "loader,file=$initrd_image,addr=0x92200000,force-raw=on" \
    -chardev "socket,id=cangyao-scsi,path=$backend_socket" \
    -device 'vhost-user-scsi-pci,chardev=cangyao-scsi,bus=pcie.0,addr=0x6,num_queues=1,param_change=off' \
    -action panic=none >"$case_root/qemu.log" 2>&1 &
qemu_pid=$!
wait_for_socket "$serial_socket" || fail 'QEMU did not create serial socket'
mkfifo "$serial_fifo"
exec {serial_fd}<>"$serial_fifo"
nc -U "$serial_socket" <"$serial_fifo" >"$case_root/serial.log" 2>&1 &
serial_pid=$!
printf '\n' >&"$serial_fd"

prompt_deadline=$((SECONDS + 15))
while ((SECONDS < prompt_deadline)); do
    rg -Fq -- '=> ' "$case_root/serial.log" && break
    sleep 0.1
done
rg -Fq -- '=> ' "$case_root/serial.log" || fail 'U-Boot prompt did not become ready'

send_uboot_command()
{
    local command=$1 attempt command_deadline
    for attempt in 1 2 3; do
        printf '%s\n' "$command" >&"$serial_fd"
        command_deadline=$((SECONDS + 5))
        while ((SECONDS < command_deadline)); do
            rg -Fq -- "=> $command" "$case_root/serial.log" && return 0
            sleep 0.1
        done
    done
    fail "U-Boot did not echo command after attempt $attempt: $command"
}
send_uboot_command 'setenv bootargs earlycon=uart8250,mmio,0xfd890000,115200n8 keep_bootcon console=ttyS0,115200 pci=nomsi'
send_uboot_command "booti 0x90400000 0x92200000:0x$initrd_hex \${fdtcontroladdr}"
wait_for_marker "$case_root/serial.log" 'CANGYAO_VHOST_USER_SCSI_READY=1' ||
    fail 'guest did not reach the vhost-user-scsi fixture'
for marker in \
    'CANGYAO_VHOST_USER_SCSI_LINUX=1' \
    'CANGYAO_VHOST_USER_SCSI_DISK=sd[a-z]+' \
    'CANGYAO_VHOST_USER_SCSI_BYTES=512' \
    'CANGYAO_VHOST_USER_SCSI_PAYLOAD=43414e4759414f2d534353492d4f4b21'; do
    rg -q "^$marker\\r?$" "$case_root/serial.log" || fail "missing marker: $marker"
done

exec {serial_fd}>&-
kill "$qemu_pid" "$backend_pid" "$serial_pid" 2>/dev/null || true
wait "$qemu_pid" "$backend_pid" "$serial_pid" 2>/dev/null || true
qemu_pid=''
backend_pid=''
serial_pid=''
sha256sum "$case_root/backend.log" "$case_root/qemu.log" "$case_root/serial.log" >"$case_root/logs.sha256"
printf 'CANGYAO_VHOST_USER_SCSI=1\nCANGYAO_VHOST_USER_SCSI_READY=1\nCANGYAO_VHOST_USER_SCSI_BYTES=512\n' \
    >"$case_root/result.env"
"$script_dir/cangyao-evidence-provenance.sh" \
    "$case_root/serial.log" "$qemu_bin" check-cangyao-vhost-user-scsi-linux.sh >/dev/null
printf 'Cangyao Linux vhost-user-scsi verification passed: %s\n' "$run_root"
