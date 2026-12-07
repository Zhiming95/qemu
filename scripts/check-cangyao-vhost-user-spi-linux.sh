#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
set -euo pipefail

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
qemu_root=$(cd "$script_dir/.." && pwd)
workspace_root=$(cd "$qemu_root/.." && pwd)
qemu_bin=${CANGYAO_QEMU:-"$qemu_root/build/qemu-system-riscv64"}
opensbi_bin=${CANGYAO_OPENSBI:-"$workspace_root/opensbi/build/platform/generic/firmware/fw_dynamic.bin"}
uboot_bin=${CANGYAO_UBOOT:-"$workspace_root/u-boot/build/cangyao-p4/u-boot.bin"}
kernel_image=${CANGYAO_KERNEL:-"$workspace_root/linux/build/cangyao-spi/arch/riscv/boot/Image"}
base_initrd=${CANGYAO_INITRD:-"$workspace_root/buildroot/build/cangyao-p4/images/rootfs.cpio.gz"}
fixture=${CANGYAO_VHOST_USER_SPI_INIT:-"$qemu_root/tests/data/cangyao-vhost-user-spi-init"}
guest_probe=${CANGYAO_VHOST_USER_SPI_GUEST:-"$qemu_root/.tmp/cangyao-vhost-user-spi-guest"}
backend_bin=${CANGYAO_VHOST_USER_SPI_BACKEND:-"$qemu_root/.omo/evidence/cangyao-vsock/backend/vhost-device/target/release/vhost-device-spi"}
backend_patch=${CANGYAO_VHOST_USER_SPI_BACKEND_PATCH:-"$qemu_root/scripts/cangyao-vhost-user-spi-mock-backend.patch"}
kernel_patch=${CANGYAO_VHOST_USER_SPI_KERNEL_PATCH:-"$qemu_root/scripts/cangyao-vhost-user-spi-kernel-test-child.patch"}
evidence_root=${CANGYAO_VHOST_USER_SPI_EVIDENCE_DIR:-"$qemu_root/.omo/evidence/cangyao-vhost-user-spi-linux"}
case_timeout=${CANGYAO_VHOST_USER_SPI_TIMEOUT:-60}

evidence_root=$(readlink -f -- "$evidence_root")
[[ $case_timeout =~ ^[1-9][0-9]*$ ]] || { printf 'invalid timeout: %s\n' "$case_timeout" >&2; exit 1; }
fail() { printf 'Cangyao vhost-user-spi verification failed: %s\n' "$*" >&2; exit 1; }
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
        [[ -f $log ]] && rg -q "^${marker}\r?$" "$log" && return 0
        sleep 0.2
    done
    return 1
}

require_file "$qemu_bin" QEMU
require_file "$opensbi_bin" OpenSBI
require_file "$uboot_bin" U-Boot
require_file "$kernel_image" 'Linux SPI-enabled Image'
require_file "$base_initrd" 'Buildroot initramfs'
require_file "$fixture" 'vhost-user-spi init fixture'
require_file "$guest_probe" 'guest SPI probe'
require_file "$backend_bin" 'vhost-device-spi backend'
require_file "$backend_patch" 'vhost-device-spi backend patch'
require_file "$kernel_patch" 'vhost-user-spi kernel patch'
require_executable "$qemu_bin" QEMU
require_executable "$backend_bin" 'vhost-device-spi backend'
require_executable "$guest_probe" 'guest SPI probe'
command -v cpio >/dev/null 2>&1 || fail 'cpio is required'
command -v nc >/dev/null 2>&1 || fail 'nc with Unix socket support is required'

kernel_build_dir=$(cd "$(dirname "$kernel_image")/../../.." && pwd)
kernel_config=$kernel_build_dir/.config
require_file "$kernel_config" 'Linux SPI build configuration'
for config in CONFIG_SPI_VIRTIO CONFIG_CANGYAO_VIRTIO_SPI_TEST CONFIG_SPI_SPIDEV \
              CONFIG_VIRTIO CONFIG_VIRTIO_PCI CONFIG_PCI CONFIG_SYSFS; do
    rg -q "^${config}=y$" "$kernel_config" || fail "Linux SPI build lacks ${config}=y: $kernel_config"
done

run_id=$(date -u +%Y%m%dT%H%M%SZ)-$$
run_root=$evidence_root/$run_id
mkdir -p "$run_root"
staging=$(mktemp -d "${TMPDIR:-/tmp}/cangyao-vhost-spi-initramfs.XXXXXX")
socket_root=$(mktemp -d "${TMPDIR:-/tmp}/cangyao-vhost-spi-sockets.XXXXXX")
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
install -m 0755 "$guest_probe" "$staging/usr/bin/cangyao-vhost-user-spi-guest"
[[ -x $staging/bin/sh && -x $staging/bin/mount ]] || fail 'base initramfs lacks required tools'
initrd_image=$run_root/vhost-user-spi-initrd.cpio.gz
(cd "$staging" && find . -print0 | cpio --null -o -H newc --owner=0:0 --quiet) | gzip -1 >"$initrd_image"
initrd_hex=$(printf '%x' "$(stat -c %s "$initrd_image")")

sha256sum "$qemu_bin" "$opensbi_bin" "$uboot_bin" "$kernel_image" "$kernel_config" \
    "$base_initrd" "$backend_bin" "$backend_patch" "$kernel_patch" "$fixture" \
    "$guest_probe" "$initrd_image" >"$run_root/artifacts.sha256"
printf 'qemu=%s\nopensbi=%s\nuboot=%s\nkernel=%s\nkernel_config=%s\nbase_initrd=%s\nbackend=%s\nbackend_patch=%s\nkernel_patch=%s\nfixture=%s\nguest_probe=%s\ninitrd=%s\n' \
    "$qemu_bin" "$opensbi_bin" "$uboot_bin" "$kernel_image" "$kernel_config" \
    "$base_initrd" "$backend_bin" "$backend_patch" "$kernel_patch" "$fixture" \
    "$guest_probe" "$initrd_image" >"$run_root/inputs.env"

case_root=$run_root/positive
mkdir -p "$case_root"
backend_socket_prefix=$socket_root/spi.sock
backend_socket=${backend_socket_prefix}0
serial_socket=$socket_root/serial.sock
serial_fifo=$socket_root/serial.in
RUST_LOG="${CANGYAO_VHOST_USER_SPI_RUST_LOG:-info}" \
    "$backend_bin" --socket-path "$backend_socket_prefix" --socket-count 1 \
    --device /dev/spidev0.0 >"$case_root/backend.log" 2>&1 &
backend_pid=$!
wait_for_socket "$backend_socket" || fail 'vhost-device-spi backend did not create its socket'

machine=${CANGYAO_VHOST_USER_SPI_MACHINE:-'cangyao-rv64,memory-backend=mem0,migration-safe=on'}
"$qemu_bin" -machine "$machine" -m 4G -nographic -monitor none \
    -object 'memory-backend-memfd,id=mem0,size=4G,share=on' \
    -serial "unix:$serial_socket,server=on,wait=off" -bios "$opensbi_bin" -kernel "$uboot_bin" \
    -device "loader,file=$kernel_image,addr=0x90400000,force-raw=on" \
    -device "loader,file=$initrd_image,addr=0x92200000,force-raw=on" \
    -chardev "socket,id=cangyao-spi,path=$backend_socket" \
    -device 'vhost-user-spi-pci,chardev=cangyao-spi,bus=pcie.0,addr=0x6' -action panic=none \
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
bootargs=${CANGYAO_VHOST_USER_SPI_BOOTARGS:-'earlycon=uart8250,mmio,0xfd890000,115200n8 keep_bootcon console=ttyS0,115200'}
send_uboot_command "setenv bootargs $bootargs"
send_uboot_command "booti 0x90400000 0x92200000:0x${initrd_hex} \${fdtcontroladdr}"
wait_for_marker "$case_root/serial.log" 'CANGYAO_VHOST_USER_SPI_READY=1' || fail 'guest did not reach the vhost-user-spi fixture'
for marker in \
    'CANGYAO_VHOST_USER_SPI_LINUX=1' \
    'CANGYAO_VHOST_USER_SPI_DEV=/dev/spidev[0-9]+\.[0-9]+' \
    'CANGYAO_VHOST_USER_SPI_CONTROLLER=spi[0-9]+' \
    'CANGYAO_VHOST_USER_SPI_CS=0' \
    'CANGYAO_VHOST_USER_SPI_WRITE=a55a' \
    'CANGYAO_VHOST_USER_SPI_READ=0102'; do
    rg -q "^${marker}\r?$" "$case_root/serial.log" || fail "missing marker: $marker"
done
rg -q 'mock spi transfer len=2 .*tx=a55a ' "$case_root/backend.log" ||
    fail 'backend did not receive the expected a55a SPI payload'
! rg -q 'CANGYAO_VHOST_USER_SPI_FAILURE=' "$case_root/backend.log" || fail 'backend reported SPI failure'

exec {serial_fd}>&-
kill "$qemu_pid" "$backend_pid" "$serial_pid" 2>/dev/null || true
wait "$qemu_pid" "$backend_pid" "$serial_pid" 2>/dev/null || true
qemu_pid=''; backend_pid=''; serial_pid=''
sha256sum "$case_root/backend.log" "$case_root/qemu.log" "$case_root/serial.log" >"$case_root/logs.sha256"
printf 'CANGYAO_VHOST_USER_SPI=1\nCANGYAO_VHOST_USER_SPI_READY=1\nCANGYAO_VHOST_USER_SPI_TRANSFER=1\nCANGYAO_VHOST_USER_SPI_READ=0102\n' >"$case_root/result.env"
"$script_dir/cangyao-evidence-provenance.sh" "$case_root/serial.log" "$qemu_bin" check-cangyao-vhost-user-spi-linux.sh >/dev/null
printf 'Cangyao Linux vhost-user-spi verification passed: %s\n' "$run_root"
