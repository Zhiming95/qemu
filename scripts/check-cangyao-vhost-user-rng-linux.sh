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
fixture=${CANGYAO_VHOST_USER_RNG_INIT:-"$qemu_root/tests/data/cangyao-vhost-user-rng-init"}
backend_bin=${CANGYAO_VHOST_USER_RNG_BACKEND:-"$qemu_root/.omo/evidence/cangyao-vsock/backend/vhost-device/target/release/vhost-device-rng"}
backend_patch=${CANGYAO_VHOST_USER_RNG_BACKEND_PATCH:-"$qemu_root/scripts/cangyao-vhost-user-rng-backend.patch"}
evidence_root=${CANGYAO_VHOST_USER_RNG_EVIDENCE_DIR:-"$qemu_root/.omo/evidence/cangyao-vhost-user-rng/linux-runs"}
case_timeout=${CANGYAO_VHOST_USER_RNG_TIMEOUT:-45}

[[ $case_timeout =~ ^[1-9][0-9]*$ ]] || {
    printf 'Cangyao vhost-user-rng verification failed: invalid timeout: %s\n' "$case_timeout" >&2
    exit 1
}

fail()
{
    printf 'Cangyao vhost-user-rng verification failed: %s\n' "$*" >&2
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
        if [[ -f $log ]] && rg -q "^${marker}\\r?$" "$log"; then
            return 0
        fi
        sleep 0.2
    done
    return 1
}

require_file "$qemu_bin" QEMU
require_file "$opensbi_bin" OpenSBI
require_file "$uboot_bin" U-Boot
require_file "$kernel_image" 'Linux Image'
require_file "$base_initrd" 'Buildroot initramfs'
require_file "$fixture" 'vhost-user-rng init fixture'
require_file "$backend_bin" 'vhost-device-rng backend'
require_file "$backend_patch" 'vhost-device-rng backend patch'
require_executable "$qemu_bin" QEMU
require_executable "$backend_bin" 'vhost-device-rng backend'
command -v cpio >/dev/null 2>&1 || fail 'cpio is required to build the test initramfs'
command -v nc >/dev/null 2>&1 || fail 'nc with Unix socket support is required'

kernel_build_dir=$(cd "$(dirname "$kernel_image")/../../.." && pwd)
kernel_config=$kernel_build_dir/.config
require_file "$kernel_config" 'Linux build configuration'
for config in CONFIG_HW_RANDOM CONFIG_HW_RANDOM_VIRTIO CONFIG_VIRTIO CONFIG_VIRTIO_PCI CONFIG_PCI CONFIG_SYSFS; do
    rg -q "^${config}=y$" "$kernel_config" ||
        fail "Linux build lacks ${config}=y: $kernel_config"
done

run_id=$(date -u +%Y%m%dT%H%M%SZ)-$$
run_root=$evidence_root/$run_id
mkdir -p "$run_root"
staging=$(mktemp -d "${TMPDIR:-/tmp}/cangyao-vhost-rng-initramfs.XXXXXX")
socket_root=$(mktemp -d "${TMPDIR:-/tmp}/cangyao-vhost-rng-sockets.XXXXXX")
active_pids=()
cleanup()
{
    local pid
    for pid in "${active_pids[@]}"; do kill "$pid" 2>/dev/null || true; done
    for pid in "${active_pids[@]}"; do wait "$pid" 2>/dev/null || true; done
    rm -rf "$staging" "$socket_root"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

gzip_extract_log=$run_root/gzip-extract.log
cpio_extract_log=$run_root/cpio-extract.log
set +e
gzip -dc "$base_initrd" 2>"$gzip_extract_log" |
    (cd "$staging" && cpio -idm --quiet --no-absolute-filenames 2>"$cpio_extract_log")
pipeline_status=("${PIPESTATUS[@]}")
set -e
((pipeline_status[0] == 0)) || fail "cannot decompress Buildroot initramfs"
if ((pipeline_status[1] != 0)); then
    [[ ${pipeline_status[1]} == 2 && $(<"$cpio_extract_log") == 'cpio: dev/console: Cannot mknod: Operation not permitted' ]] ||
        fail "cannot extract Buildroot initramfs; see $cpio_extract_log"
fi
install -m 0755 "$fixture" "$staging/init"
[[ -x $staging/bin/sh ]] || fail 'base initramfs has no /bin/sh'
[[ -x $staging/bin/mount ]] || fail 'base initramfs has no /bin/mount'
[[ -x $staging/bin/dd ]] || fail 'base initramfs has no /bin/dd'
[[ -x $staging/usr/bin/od ]] || fail 'base initramfs has no /usr/bin/od'
initrd_image=$run_root/vhost-user-rng-initrd.cpio.gz
(cd "$staging" && find . -print0 | cpio --null -o -H newc --owner=0:0 --quiet) | gzip -1 >"$initrd_image"
initrd_hex=$(printf '%x' "$(stat -c %s "$initrd_image")")

sha256sum "$qemu_bin" "$opensbi_bin" "$uboot_bin" "$kernel_image" "$base_initrd" \
    "$backend_bin" "$backend_patch" "$fixture" "$initrd_image" >"$run_root/artifacts.sha256"
printf 'qemu=%s\nopensbi=%s\nuboot=%s\nkernel=%s\nbase_initrd=%s\nbackend=%s\nfixture=%s\n' \
    "$qemu_bin" "$opensbi_bin" "$uboot_bin" "$kernel_image" "$base_initrd" "$backend_bin" "$fixture" >"$run_root/inputs.env"
printf 'backend_patch=%s\n' "$backend_patch" >>"$run_root/inputs.env"
if git -C "$(dirname "$backend_bin")/../.." rev-parse HEAD >"$run_root/backend-commit.txt" 2>/dev/null; then :; else
    printf 'backend-commit=unavailable\n' >"$run_root/backend-commit.txt"
fi

case_root=$run_root/positive
mkdir -p "$case_root"
backend_socket_base=$socket_root/rng.sock
backend_socket=${backend_socket_base}0
serial_socket=$socket_root/serial.sock
serial_fifo=$socket_root/serial.in

"$backend_bin" --socket-path "$backend_socket_base" --socket-count 1 \
    >"$case_root/backend.log" 2>&1 &
backend_pid=$!
active_pids+=("$backend_pid")
wait_for_socket "$backend_socket" || fail 'backend did not create its socket'

qemu_args=(
    "$qemu_bin" -machine 'cangyao-rv64,memory-backend=mem0' -m 4G -nographic -monitor none
    -object 'memory-backend-memfd,id=mem0,size=4G,share=on'
    -serial "unix:$serial_socket,server=on,wait=off"
    -bios "$opensbi_bin" -kernel "$uboot_bin"
    -device "loader,file=$kernel_image,addr=0x90400000,force-raw=on"
    -device "loader,file=$initrd_image,addr=0x92200000,force-raw=on"
    -chardev "socket,id=cangyao-rng,path=$backend_socket"
    -device 'vhost-user-rng-pci,chardev=cangyao-rng,bus=pcie.0,addr=0x6'
    -action panic=none
)
"${qemu_args[@]}" >"$case_root/qemu.log" 2>&1 &
qemu_pid=$!
active_pids+=("$qemu_pid")
wait_for_socket "$serial_socket" || fail 'QEMU did not create serial socket'
mkfifo "$serial_fifo"
exec {serial_fd}<>"$serial_fifo"
nc -U "$serial_socket" <"$serial_fifo" >"$case_root/serial.log" 2>&1 &
serial_pid=$!
active_pids+=("$serial_pid")
printf '\n' >&"$serial_fd"

prompt_deadline=$((SECONDS + 10))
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
send_uboot_command "booti 0x90400000 0x92200000:0x${initrd_hex} \${fdtcontroladdr}"
wait_for_marker "$case_root/serial.log" 'CANGYAO_VHOST_USER_RNG_READY=1' ||
    fail 'guest did not reach the vhost-user-rng fixture'

for marker in \
    'CANGYAO_VHOST_USER_RNG_LINUX=1' \
    'CANGYAO_VHOST_USER_RNG_CURRENT=virtio_rng.0' \
    'CANGYAO_VHOST_USER_RNG_VIRTIO=virtio[0-9]+' \
    'CANGYAO_VHOST_USER_RNG_DRIVER=virtio_rng' \
    'CANGYAO_VHOST_USER_RNG_BYTES=32' \
    'CANGYAO_VHOST_USER_RNG_NONZERO=1'; do
    rg -q "^${marker}\\r?$" "$case_root/serial.log" || fail "missing marker: $marker"
done

exec {serial_fd}>&-
kill "$qemu_pid" "$backend_pid" "$serial_pid" 2>/dev/null || true
wait "$qemu_pid" "$backend_pid" "$serial_pid" 2>/dev/null || true
active_pids=()
sha256sum "$case_root/backend.log" "$case_root/qemu.log" "$case_root/serial.log" >"$case_root/logs.sha256"
printf 'CANGYAO_VHOST_USER_RNG=1\nCANGYAO_VHOST_USER_RNG_READY=1\nCANGYAO_VHOST_USER_RNG_BYTES=32\nCANGYAO_VHOST_USER_RNG_NONZERO=1\n' >"$case_root/result.env"
"$script_dir/cangyao-evidence-provenance.sh" \
    "$case_root/serial.log" "$qemu_bin" check-cangyao-vhost-user-rng-linux.sh >/dev/null
printf 'Cangyao Linux vhost-user-rng verification passed: %s\n' "$run_root"
