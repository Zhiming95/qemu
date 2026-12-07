#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
set -euo pipefail

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
qemu_root=$(cd "$script_dir/.." && pwd)
workspace_root=$(cd "$qemu_root/.." && pwd)
qemu_bin=${CANGYAO_QEMU:-"$qemu_root/build/qemu-system-riscv64"}
opensbi_bin=${CANGYAO_OPENSBI:-"$workspace_root/opensbi/build/platform/generic/firmware/fw_dynamic.bin"}
uboot_bin=${CANGYAO_UBOOT:-"$workspace_root/u-boot/build/cangyao-p4/u-boot.bin"}
kernel_image=${CANGYAO_KERNEL:-"$workspace_root/linux/build/cangyao-i2c/arch/riscv/boot/Image"}
base_initrd=${CANGYAO_INITRD:-"$workspace_root/buildroot/build/cangyao-p4/images/rootfs.cpio.gz"}
fixture=${CANGYAO_VHOST_USER_I2C_INIT:-"$qemu_root/tests/data/cangyao-vhost-user-i2c-init"}
guest_probe=${CANGYAO_VHOST_USER_I2C_GUEST:-"$qemu_root/.tmp/cangyao-vhost-user-i2c-guest"}
backend_bin=${CANGYAO_VHOST_USER_I2C_BACKEND:-"$qemu_root/.omo/evidence/cangyao-vsock/backend/vhost-device/target/release/vhost-device-i2c"}
backend_patch=${CANGYAO_VHOST_USER_I2C_BACKEND_PATCH:-"$qemu_root/scripts/cangyao-vhost-user-i2c-mock-backend.patch"}
evidence_root=${CANGYAO_VHOST_USER_I2C_EVIDENCE_DIR:-"$qemu_root/.omo/evidence/cangyao-vhost-user-i2c-linux"}
case_timeout=${CANGYAO_VHOST_USER_I2C_TIMEOUT:-60}

[[ $case_timeout =~ ^[1-9][0-9]*$ ]] || { printf 'invalid timeout: %s\n' "$case_timeout" >&2; exit 1; }
fail() { printf 'Cangyao vhost-user-i2c verification failed: %s\n' "$*" >&2; exit 1; }
require_file() { [[ -f $1 ]] || fail "$2 does not exist: $1"; }
require_executable() { [[ -x $1 ]] || fail "$2 is not executable: $1"; }
wait_for_socket() {
    local path=$1 deadline=$((SECONDS + case_timeout))
    while ((SECONDS < deadline)); do
        [[ -S $path ]] && return 0
        sleep 0.1
    done
    return 1
}
wait_for_marker() {
    local log=$1 marker=$2 deadline=$((SECONDS + case_timeout))
    while ((SECONDS < deadline)); do
        [[ -f $log ]] && rg -q "^${marker}\\r?$" "$log" && return 0
        sleep 0.2
    done
    return 1
}
wait_for_qemu_shutdown() {
    local deadline=$((SECONDS + case_timeout)) state
    while kill -0 "$qemu_pid" 2>/dev/null; do
        state=$(ps -o stat= -p "$qemu_pid" 2>/dev/null | tr -d ' ')
        [[ $state == Z* ]] && break
        ((SECONDS < deadline)) || return 1
        sleep 0.1
    done
    wait "$qemu_pid"
}

require_file "$qemu_bin" QEMU
require_file "$opensbi_bin" OpenSBI
require_file "$uboot_bin" U-Boot
require_file "$kernel_image" 'Linux I2C-enabled Image'
require_file "$base_initrd" 'Buildroot initramfs'
require_file "$fixture" 'vhost-user-i2c init fixture'
require_file "$guest_probe" 'guest I2C probe'
require_file "$backend_bin" 'vhost-device-i2c backend'
require_file "$backend_patch" 'vhost-device-i2c backend patch'
require_executable "$qemu_bin" QEMU
require_executable "$backend_bin" 'vhost-device-i2c backend'
require_executable "$guest_probe" 'guest I2C probe'
command -v cpio >/dev/null 2>&1 || fail 'cpio is required'
command -v nc >/dev/null 2>&1 || fail 'nc with Unix socket support is required'
command -v ps >/dev/null 2>&1 || fail 'ps is required to observe QEMU shutdown'
command -v tr >/dev/null 2>&1 || fail 'tr is required to observe QEMU shutdown'

kernel_build_dir=$(cd "$(dirname "$kernel_image")/../../.." && pwd)
kernel_config=$kernel_build_dir/.config
require_file "$kernel_config" 'Linux I2C build configuration'
for config in CONFIG_I2C_VIRTIO CONFIG_I2C_CHARDEV CONFIG_VIRTIO CONFIG_VIRTIO_PCI CONFIG_PCI CONFIG_SYSFS; do
    rg -q "^${config}=y$" "$kernel_config" || fail "Linux I2C build lacks ${config}=y: $kernel_config"
done

run_id=$(date -u +%Y%m%dT%H%M%SZ)-$$
run_root=$evidence_root/$run_id
mkdir -p "$run_root"
staging=$(mktemp -d "${TMPDIR:-/tmp}/cangyao-vhost-i2c-initramfs.XXXXXX")
socket_root=$(mktemp -d "${TMPDIR:-/tmp}/cangyao-vhost-i2c-sockets.XXXXXX")
backend_pid=''; qemu_pid=''; serial_pid=''; serial_fd=''
cleanup() {
    [[ -z $qemu_pid ]] || kill "$qemu_pid" 2>/dev/null || true
    [[ -z $backend_pid ]] || kill "$backend_pid" 2>/dev/null || true
    [[ -z $serial_pid ]] || kill "$serial_pid" 2>/dev/null || true
    [[ -z $qemu_pid ]] || wait "$qemu_pid" 2>/dev/null || true
    [[ -z $backend_pid ]] || wait "$backend_pid" 2>/dev/null || true
    [[ -z $serial_pid ]] || wait "$serial_pid" 2>/dev/null || true
    [[ -z $serial_fd ]] || exec {serial_fd}>&- || true
    rm -rf "$staging" "$socket_root"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

gzip -dc "$base_initrd" >"$run_root/base-initrd.cpio"
(cd "$staging" && cpio -idm --quiet --no-absolute-filenames <"$run_root/base-initrd.cpio" 2>"$run_root/cpio-extract.log") || {
    status=$?
    [[ $status == 2 && $(<"$run_root/cpio-extract.log") == 'cpio: dev/console: Cannot mknod: Operation not permitted' ]] || fail 'cannot extract Buildroot initramfs'
}
install -m 0755 "$fixture" "$staging/init"
install -m 0755 "$guest_probe" "$staging/usr/bin/cangyao-vhost-user-i2c-guest"
[[ -x $staging/bin/sh && -x $staging/bin/mount ]] || fail 'base initramfs lacks required tools'
initrd_image=$run_root/vhost-user-i2c-initrd.cpio.gz
(cd "$staging" && find . -print0 | cpio --null -o -H newc --owner=0:0 --quiet) | gzip -1 >"$initrd_image"
initrd_hex=$(printf '%x' "$(stat -c %s "$initrd_image")")

sha256sum "$qemu_bin" "$opensbi_bin" "$uboot_bin" "$kernel_image" "$base_initrd" "$backend_bin" "$backend_patch" "$fixture" "$guest_probe" "$initrd_image" >"$run_root/artifacts.sha256"
printf 'qemu=%s\nopensbi=%s\nuboot=%s\nkernel=%s\nbase_initrd=%s\nbackend=%s\nbackend_patch=%s\nfixture=%s\nguest_probe=%s\ninitrd=%s\n' \
    "$qemu_bin" "$opensbi_bin" "$uboot_bin" "$kernel_image" "$base_initrd" "$backend_bin" "$backend_patch" "$fixture" "$guest_probe" "$initrd_image" >"$run_root/inputs.env"

case_root=$run_root/positive
mkdir -p "$case_root"
backend_socket_prefix=$socket_root/i2c.sock
backend_socket=${backend_socket_prefix}0
serial_socket=$socket_root/serial.sock
serial_fifo=$socket_root/serial.in
RUST_LOG="${CANGYAO_VHOST_USER_I2C_RUST_LOG:-info}" \
    "$backend_bin" --socket-path "$backend_socket_prefix" --socket-count 1 --device-list '0:80' >"$case_root/backend.log" 2>&1 &
backend_pid=$!
wait_for_socket "$backend_socket" || fail 'vhost-device-i2c backend did not create its socket'

machine=${CANGYAO_VHOST_USER_I2C_MACHINE:-'cangyao-rv64,memory-backend=mem0,migration-safe=on'}
"$qemu_bin" -machine "$machine" -m 4G -nographic -monitor none \
    -object 'memory-backend-memfd,id=mem0,size=4G,share=on' \
    -serial "unix:$serial_socket,server=on,wait=off" -bios "$opensbi_bin" -kernel "$uboot_bin" \
    -device "loader,file=$kernel_image,addr=0x90400000,force-raw=on" \
    -device "loader,file=$initrd_image,addr=0x92200000,force-raw=on" \
    -chardev "socket,id=cangyao-i2c,path=$backend_socket" \
    -device 'vhost-user-i2c-pci,chardev=cangyao-i2c,bus=pcie.0,addr=0x6' -action panic=none \
    >"$case_root/qemu.log" 2>&1 &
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
send_uboot_command() {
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
bootargs=${CANGYAO_VHOST_USER_I2C_BOOTARGS:-'earlycon=uart8250,mmio,0xfd890000,115200n8 keep_bootcon console=ttyS0,115200'}
send_uboot_command "setenv bootargs $bootargs"
send_uboot_command "booti 0x90400000 0x92200000:0x${initrd_hex} \${fdtcontroladdr}"
wait_for_marker "$case_root/serial.log" 'CANGYAO_VHOST_USER_I2C_READY=1' || fail 'guest did not reach the vhost-user-i2c fixture'
for marker in \
    'CANGYAO_VHOST_USER_I2C_LINUX=1' \
    'CANGYAO_VHOST_USER_I2C_DEV=/dev/i2c-[0-9]+' \
    'CANGYAO_VHOST_USER_I2C_NAME=i2c_virtio at virtio bus [0-9]+' \
    'CANGYAO_VHOST_USER_I2C_ADDR=0x50' \
    'CANGYAO_VHOST_USER_I2C_WRITE=010203' \
    'CANGYAO_VHOST_USER_I2C_READ=01020304'; do
    rg -q "^${marker}\\r?$" "$case_root/serial.log" || fail "missing marker: $marker"
done
rg -q 'mock i2c select addr=0x50' "$case_root/backend.log" || fail 'backend did not receive I2C address selection'
rg -q 'mock i2c transfer addr=0x50 flags=0x0 len=3' "$case_root/backend.log" || fail 'backend did not receive I2C write'
rg -q 'mock i2c transfer addr=0x50 flags=0x1 len=4' "$case_root/backend.log" || fail 'backend did not receive I2C read'

printf 'CANGYAO_VHOST_USER_I2C_ACK=0\n' >&"$serial_fd"
wait_for_marker "$case_root/serial.log" \
    'CANGYAO_VHOST_USER_I2C_ACK_REJECTED=1' ||
    fail 'guest did not explicitly reject the wrong host acknowledgement'
printf 'CANGYAO_VHOST_USER_I2C_ACK=1\n' >&"$serial_fd"
wait_for_marker "$case_root/serial.log" 'CANGYAO_VHOST_USER_I2C_ACKED=1' ||
    fail 'guest did not acknowledge the valid host token'
printf 'CANGYAO_VHOST_USER_I2C_RELEASE=1\n' >&"$serial_fd"
wait_for_qemu_shutdown ||
    fail 'guest did not power off after the host released the captured proof'
qemu_pid=''
exec {serial_fd}>&-
kill "$backend_pid" "$serial_pid" 2>/dev/null || true
wait "$backend_pid" "$serial_pid" 2>/dev/null || true
backend_pid=''; serial_pid=''
sha256sum "$case_root/backend.log" "$case_root/qemu.log" "$case_root/serial.log" >"$case_root/logs.sha256"
printf 'CANGYAO_VHOST_USER_I2C=1\nCANGYAO_VHOST_USER_I2C_READY=1\nCANGYAO_VHOST_USER_I2C_TRANSFER=1\nCANGYAO_VHOST_USER_I2C_READ=01020304\n' >"$case_root/result.env"
"$script_dir/cangyao-evidence-provenance.sh" "$case_root/serial.log" "$qemu_bin" check-cangyao-vhost-user-i2c-linux.sh >/dev/null
printf 'Cangyao Linux vhost-user-i2c verification passed: %s\n' "$run_root"
