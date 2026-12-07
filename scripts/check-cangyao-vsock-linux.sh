#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
set -euo pipefail

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
qemu_root=$(cd "$script_dir/.." && pwd)
workspace_root=$(cd "$qemu_root/.." && pwd)

qemu_bin=${CANGYAO_QEMU:-"$qemu_root/build/qemu-system-riscv64"}
opensbi_bin=${CANGYAO_OPENSBI:-"$workspace_root/opensbi/build/platform/generic/firmware/fw_dynamic.bin"}
uboot_bin=${CANGYAO_UBOOT:-"$workspace_root/u-boot/build/cangyao-p4/u-boot.bin"}
kernel_image=${CANGYAO_KERNEL:-"$workspace_root/linux/build/cangyao-vsock/arch/riscv/boot/Image"}
base_initrd=${CANGYAO_INITRD:-"$workspace_root/buildroot/build/cangyao-p4/images/rootfs.cpio.gz"}
probe_source=${CANGYAO_VSOCK_PROBE_SOURCE:-"$qemu_root/tests/data/cangyao-vsock-probe.c"}
host_source=${CANGYAO_VSOCK_HOST_SOURCE:-"$qemu_root/tests/data/cangyao-vsock-host.c"}
fixture=${CANGYAO_VSOCK_INIT:-"$qemu_root/tests/data/cangyao-vsock-init"}
backend_bin=${CANGYAO_VSOCK_BACKEND:-"$qemu_root/.omo/evidence/cangyao-vsock/backend/vhost-device/target/release/vhost-device-vsock"}
evidence_root=${CANGYAO_VSOCK_EVIDENCE_DIR:-"$qemu_root/.omo/evidence/cangyao-vsock/linux-runs"}
case_timeout=${CANGYAO_VSOCK_TIMEOUT:-45}
guest_cid=3
cross_compile=${CANGYAO_CROSS_COMPILE:-"$workspace_root/buildroot/output/host/bin/riscv64-linux-"}
probe_cc=${CANGYAO_VSOCK_CC:-"${cross_compile}gcc"}
host_cc=${CANGYAO_VSOCK_HOST_CC:-gcc}
payload=cangyao-vsock-payload

if [[ ! $case_timeout =~ ^[1-9][0-9]*$ ]]; then
    printf 'Cangyao Linux virtio-vsock verification failed: timeout must be positive: %s\n' \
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
    printf 'Cangyao Linux virtio-vsock verification failed: %s\n' "$*" >&2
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
    local socket_path=$1
    local deadline=$((SECONDS + case_timeout))

    while ((SECONDS < deadline)); do
        [[ -S $socket_path ]] && return 0
        sleep 0.1
    done
    return 1
}

wait_for_marker()
{
    local log_path=$1
    local marker=$2
    local deadline=$((SECONDS + case_timeout))

    while ((SECONDS < deadline)); do
        if [[ -f $log_path ]] && rg -q "^${marker}\r?$" "$log_path"; then
            return 0
        fi
        sleep 0.2
    done
    return 1
}

wait_for_prefix()
{
    local log_path=$1
    local prefix=$2
    local deadline=$((SECONDS + case_timeout))

    while ((SECONDS < deadline)); do
        if [[ -f $log_path ]] && rg -q "^${prefix}" "$log_path"; then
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
require_file "$probe_source" 'vsock probe source'
require_file "$host_source" 'vsock host source'
require_file "$fixture" 'vsock init fixture'
require_file "$backend_bin" 'vhost-user-vsock backend'
require_executable "$qemu_bin" QEMU
require_executable "$backend_bin" 'vhost-user-vsock backend'
require_executable "$probe_cc" 'RISC-V cross compiler'
command -v "$host_cc" >/dev/null 2>&1 || fail "host C compiler is unavailable: $host_cc"
command -v cpio >/dev/null 2>&1 || fail 'cpio is required to build the test initramfs'
command -v nc >/dev/null 2>&1 || fail 'nc with Unix socket support is required'

kernel_build_dir=$(cd "$(dirname "$kernel_image")/../../.." && pwd)
kernel_config=$kernel_build_dir/.config
require_file "$kernel_config" 'Linux build configuration'
for config in CONFIG_VSOCKETS CONFIG_VIRTIO_VSOCKETS CONFIG_VIRTIO CONFIG_VIRTIO_PCI CONFIG_PCI CONFIG_SYSFS; do
    rg -q "^${config}=y$" "$kernel_config" ||
        fail "Linux build lacks ${config}=y: $kernel_config"
done

run_id=$(date -u +%Y%m%dT%H%M%SZ)-$$
run_root=$evidence_root/$run_id
mkdir -p "$run_root"
staging=$(mktemp -d "${TMPDIR:-/tmp}/cangyao-vsock-initramfs.XXXXXX")
socket_root=$(mktemp -d "${TMPDIR:-/tmp}/cangyao-vsock-sockets.XXXXXX")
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
[[ -x $staging/bin/sleep ]] || fail 'base initramfs has no /bin/sleep after extraction'
"$probe_cc" -static -O2 -Wall -Wextra -Werror \
    -o "$staging/bin/cangyao-vsock-probe" "$probe_source" \
    >"$run_root/probe-build.log" 2>&1
chmod 0755 "$staging/bin/cangyao-vsock-probe"
host_binary=$run_root/cangyao-vsock-host
"$host_cc" -O2 -Wall -Wextra -Werror -o "$host_binary" "$host_source" \
    >"$run_root/host-build.log" 2>&1
chmod 0755 "$host_binary"
initrd_image=$run_root/vsock-initrd.cpio.gz
(cd "$staging" && find . -print0 | cpio --null -o -H newc --owner=0:0 --quiet) |
    gzip -1 >"$initrd_image"

initrd_size=$(stat -c %s "$initrd_image")
initrd_hex=$(printf '%x' "$initrd_size")
sha256sum "$qemu_bin" "$opensbi_bin" "$uboot_bin" "$kernel_image" \
    "$base_initrd" "$backend_bin" "$probe_source" "$host_source" "$fixture" \
    "$host_binary" "$initrd_image" >"$run_root/artifacts.sha256"
printf 'qemu=%s\nopensbi=%s\nuboot=%s\nkernel=%s\nbase_initrd=%s\nbackend=%s\n' \
    "$qemu_bin" "$opensbi_bin" "$uboot_bin" "$kernel_image" "$base_initrd" "$backend_bin" \
    >"$run_root/inputs.env"
printf 'probe_source=%s\nhost_source=%s\nfixture=%s\nprobe_cc=%s\nhost_cc=%s\n' \
    "$probe_source" "$host_source" "$fixture" "$probe_cc" "$host_cc" >>"$run_root/inputs.env"
printf 'guest_cid=%s\ndestination_cid=%s\ndestination_port=4242\npayload=%s\n' \
    "$guest_cid" 2 "$payload" >>"$run_root/inputs.env"
if git -C "$(dirname "$backend_bin")/../.." rev-parse HEAD >"$run_root/backend-commit.txt" 2>/dev/null; then
    :
else
    printf 'backend-commit=unavailable\n' >"$run_root/backend-commit.txt"
fi

run_case()
{
    local case_name=$1
    local expect_success=$2
    local case_root=$run_root/$case_name
    local serial_socket=$socket_root/$case_name.serial.sock
    local serial_fifo=$socket_root/$case_name.serial.in
    local vhost_socket=$socket_root/$case_name.vhost.sock
    local uds_base=$socket_root/$case_name.guest-vsock
    local host_socket=${uds_base}_4242
    local serial_fd
    local backend_pid qemu_pid serial_pid host_pid
    local qemu_args

    mkdir -p "$case_root"
    printf '%s\n' "$payload" >"$case_root/expected.payload"
    "$backend_bin" --guest-cid "$guest_cid" --socket "$vhost_socket" \
        --uds-path "$uds_base" >"$case_root/backend.log" 2>&1 &
    backend_pid=$!
    track_process "$backend_pid"
    wait_for_socket "$vhost_socket" || fail "$case_name backend did not create vhost socket"
    if ((expect_success)); then
        "$host_binary" "$host_socket" "$payload" >"$case_root/host.log" 2>&1 &
        host_pid=$!
        track_process "$host_pid"
        wait_for_socket "$host_socket" || fail "$case_name host listener did not start"
    else
        [[ ! -e $host_socket ]] || fail "$case_name unexpectedly has a host listener"
    fi

    qemu_args=(
        "$qemu_bin" -machine 'cangyao-rv64,memory-backend=mem0' -m 4G -nographic -monitor none
        -object 'memory-backend-memfd,id=mem0,size=4G,share=on'
        -serial "unix:$serial_socket,server=on,wait=off"
        -bios "$opensbi_bin" -kernel "$uboot_bin"
        -device "loader,file=$kernel_image,addr=0x90400000,force-raw=on"
        -device "loader,file=$initrd_image,addr=0x92200000,force-raw=on"
        -chardev "socket,id=char0,path=$vhost_socket"
        -device 'vhost-user-vsock-pci,chardev=char0,bus=pcie.0,addr=0x6'
        -action panic=none
    )
    "${qemu_args[@]}" >"$case_root/qemu.log" 2>&1 &
    qemu_pid=$!
    track_process "$qemu_pid"
    wait_for_socket "$serial_socket" || fail "$case_name QEMU did not create serial socket"

    mkfifo "$serial_fifo"
    exec {serial_fd}<>"$serial_fifo"
    nc -U "$serial_socket" <"$serial_fifo" >"$case_root/serial.log" 2>&1 &
    serial_pid=$!
    track_process "$serial_pid"
    printf '\n' >&"$serial_fd"
    sleep 3
    printf '%s\n' 'setenv bootargs earlycon=uart8250,mmio,0xfd890000,115200n8 keep_bootcon console=ttyS0,115200' >&"$serial_fd"
    sleep 1
    printf "booti 0x90400000 0x92200000:0x%s \${fdtcontroladdr}\n" "$initrd_hex" >&"$serial_fd"
    wait_for_marker "$case_root/serial.log" 'CANGYAO_VSOCK_READY=1' ||
        fail "$case_name did not reach the Linux vsock fixture"

    rg -q '^CANGYAO_VSOCK_LINUX=1\r?$' "$case_root/serial.log" ||
        fail "$case_name did not report Linux init"
    rg -q "^CANGYAO_VSOCK_LOCAL_CID=${guest_cid}\r?$" "$case_root/serial.log" ||
        fail "$case_name local CID did not match configured guest CID"
    rg -q '^CANGYAO_VSOCK_DRIVER_BOUND=1\r?$' "$case_root/serial.log" ||
        fail "$case_name did not prove virtio-vsock sysfs binding"
    rg -q '^CANGYAO_VSOCK_SOCKET=created\r?$' "$case_root/serial.log" ||
        fail "$case_name AF_VSOCK socket creation failed"
    if ((expect_success)); then
        rg -q '^CANGYAO_VSOCK_PROBE_STATUS=0\r?$' "$case_root/serial.log" ||
            fail "$case_name guest probe did not succeed"
        rg -q '^CANGYAO_VSOCK_PAYLOAD=' "$case_root/serial.log" ||
            fail "$case_name guest payload marker is missing"
        rg -q '^CANGYAO_VSOCK_REPLY=cangyao-vsock-reply\r?$' "$case_root/serial.log" ||
            fail "$case_name guest reply marker is missing"
        wait_for_prefix "$case_root/host.log" 'CANGYAO_VSOCK_HOST_PAYLOAD=' ||
            fail "$case_name host did not receive the guest payload"
        rg -q '^CANGYAO_VSOCK_HOST_PAYLOAD=' "$case_root/host.log" ||
            fail "$case_name host payload marker is missing"
        rg -q '^CANGYAO_VSOCK_HOST_REPLY=cangyao-vsock-reply\r?$' "$case_root/host.log" ||
            fail "$case_name host reply marker is missing"
        wait "$host_pid" || fail "$case_name host listener failed"
    else
        rg -q '^CANGYAO_VSOCK_PROBE_STATUS=5\r?$' "$case_root/serial.log" ||
            fail "$case_name did not fail at AF_VSOCK connect"
        rg -q '^CANGYAO_VSOCK_CONNECT_ERR=' "$case_root/serial.log" ||
            fail "$case_name has no AF_VSOCK connect error marker"
    fi
    exec {serial_fd}>&-
    cleanup_processes
    sha256sum "$case_root/serial.log" "$case_root/qemu.log" \
        "$case_root/backend.log" >"$case_root/logs.sha256"
    [[ $expect_success -eq 0 ]] || sha256sum "$case_root/host.log" >>"$case_root/logs.sha256"
    printf '%s\n' "CANGYAO_VSOCK_CASE=$case_name" >"$case_root/result.txt"
    printf '%s\n' "CANGYAO_VSOCK_EXPECT_SUCCESS=$expect_success" >>"$case_root/result.txt"
}

run_case positive 1
run_case negative-missing-host-listener 0
positive_log=$run_root/positive/serial.log
"$script_dir/cangyao-evidence-provenance.sh" \
    "$positive_log" "$qemu_bin" check-cangyao-vsock-linux.sh >/dev/null
printf 'Cangyao Linux virtio-vsock verification passed: %s\n' "$run_root"
