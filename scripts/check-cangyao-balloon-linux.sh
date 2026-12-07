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
fixture=${CANGYAO_BALLOON_INIT:-"$qemu_root/tests/data/cangyao-balloon-init"}
evidence_root=${CANGYAO_BALLOON_EVIDENCE_DIR:-"$qemu_root/.omo/evidence/cangyao-balloon/linux-runs"}
case_timeout=${CANGYAO_BALLOON_TIMEOUT:-30}

if [[ ! $case_timeout =~ ^[1-9][0-9]*$ ]]; then
    printf 'Cangyao Linux virtio-balloon verification failed: timeout must be a positive integer: %s\n' \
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
    printf 'Cangyao Linux virtio-balloon verification failed: %s\n' "$*" >&2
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
require_file "$fixture" 'balloon init fixture'
require_executable "$qemu_bin" QEMU
command -v cpio >/dev/null 2>&1 || fail 'cpio is required to build the test initramfs'
command -v nc >/dev/null 2>&1 || fail 'nc with Unix socket support is required'

kernel_build_dir=$(cd "$(dirname "$kernel_image")/../../.." && pwd)
kernel_config=$kernel_build_dir/.config
require_file "$kernel_config" 'Linux build configuration'
rg -q '^CONFIG_VIRTIO=y$' "$kernel_config" ||
    fail "Linux build lacks CONFIG_VIRTIO=y: $kernel_config"
rg -q '^CONFIG_VIRTIO_PCI=y$' "$kernel_config" ||
    fail "Linux build lacks CONFIG_VIRTIO_PCI=y: $kernel_config"
rg -q '^CONFIG_VIRTIO_BALLOON=y$' "$kernel_config" ||
    fail "Linux build lacks CONFIG_VIRTIO_BALLOON=y: $kernel_config"

run_id=$(date -u +%Y%m%dT%H%M%SZ)-$$
run_root=$evidence_root/$run_id
mkdir -p "$run_root"
staging=$(mktemp -d "${TMPDIR:-/tmp}/cangyao-balloon-initramfs.XXXXXX")
socket_root=$(mktemp -d "${TMPDIR:-/tmp}/cangyao-balloon-sockets.XXXXXX")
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
initrd_image=$run_root/balloon-initrd.cpio.gz
(cd "$staging" && find . -print0 | cpio --null -o -H newc --owner=0:0 --quiet) |
    gzip -1 >"$initrd_image"

initrd_size=$(stat -c %s "$initrd_image")
initrd_hex=$(printf '%x' "$initrd_size")
sha256sum "$qemu_bin" "$opensbi_bin" "$uboot_bin" "$kernel_image" "$base_initrd" \
    "$fixture" "$initrd_image" >"$run_root/artifacts.sha256"
printf 'qemu=%s\nopensbi=%s\nuboot=%s\nkernel=%s\nbase_initrd=%s\ninitrd=%s\n' \
    "$qemu_bin" "$opensbi_bin" "$uboot_bin" "$kernel_image" "$base_initrd" "$initrd_image" \
    >"$run_root/inputs.env"

qmp_wait_id()
{
    local qmp_log=$1
    local id=$2
    local deadline=$((SECONDS + case_timeout))

    while ((SECONDS < deadline)); do
        if awk -v id="$id" \
            '$0 ~ /"id"[[:space:]]*:[[:space:]]*"/ {
                 if ($0 ~ ("\"id\"[[:space:]]*:[[:space:]]*\"" id "\"")) found=1
             }
             END { exit !found }' "$qmp_log"; then
            return 0
        fi
        sleep 0.1
    done
    return 1
}

qmp_response_line()
{
    local qmp_log=$1
    local id=$2

    awk -v id="$id" \
        '$0 ~ /"id"[[:space:]]*:[[:space:]]*"/ &&
             $0 ~ ("\"id\"[[:space:]]*:[[:space:]]*\"" id "\"") { line=$0 }
         END { print line }' "$qmp_log"
}

qmp_actual()
{
    local qmp_log=$1
    local id=$2
    local response

    response=$(qmp_response_line "$qmp_log" "$id")
    [[ $response == *'"return"'* && $response == *'"actual"'* ]] || return 1
    sed -nE 's/.*"actual"[[:space:]]*:[[:space:]]*([0-9]+).*/\1/p' <<<"$response"
}

qmp_request()
{
    local qmp_fd=$1
    local qmp_log=$2
    local id=$3
    local request=$4

    printf '%s\n' "$request" >&"$qmp_fd"
    qmp_wait_id "$qmp_log" "$id" || fail "QMP response timeout for $id"
}

run_case()
{
    local case_name=$1
    local with_device=$2
    local case_root=$run_root/$case_name
    local serial_socket=$socket_root/$case_name.serial.sock
    local qmp_socket=$socket_root/$case_name.qmp.sock
    local qmp_fifo=$socket_root/$case_name.qmp.in
    local serial_fifo=$socket_root/$case_name.serial.in
    local qemu_pid qmp_pid serial_pid qmp_fd serial_fd
    local deadline

    mkdir -p "$case_root"
    qemu_args=(
        "$qemu_bin" -machine cangyao-rv64 -m 4G -nographic -monitor none
        -serial "unix:$serial_socket,server=on,wait=off"
        -qmp "unix:$qmp_socket,server=on,wait=off"
        -bios "$opensbi_bin" -kernel "$uboot_bin"
        -device "loader,file=$kernel_image,addr=0x90400000,force-raw=on"
        -device "loader,file=$initrd_image,addr=0x92200000,force-raw=on"
    )
    if ((with_device)); then
        qemu_args+=( -device 'virtio-balloon-pci,bus=pcie.0,addr=0x6' )
    fi
    "${qemu_args[@]}" >"$case_root/qemu.log" 2>&1 &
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
    printf '%s\n' 'setenv bootargs earlycon=uart8250,mmio,0xfd890000,115200n8 keep_bootcon console=ttyS0,115200' \
        >&"$serial_fd"
    sleep 1
    printf "booti 0x90400000 0x92200000:0x%s \${fdtcontroladdr}\n" "$initrd_hex" >&"$serial_fd"

    deadline=$((SECONDS + case_timeout))
    while ((SECONDS < deadline)); do
        if rg -q '^CANGYAO_BALLOON_READY=1\r?$' "$case_root/serial.log"; then
            break
        fi
        sleep 0.1
    done
    rg -q '^CANGYAO_BALLOON_LINUX=1\r?$' "$case_root/serial.log" ||
        fail "$case_name did not reach the Linux init fixture"
    rg -q '^CANGYAO_BALLOON_READY=1\r?$' "$case_root/serial.log" ||
        fail "$case_name Linux init fixture did not become ready"
    rg -q "^CANGYAO_BALLOON_BOUND=$with_device\r?$" "$case_root/serial.log" ||
        fail "$case_name Linux balloon binding did not match expected=$with_device"

    qmp_request "$qmp_fd" "$case_root/qmp.log" "${case_name}-query-initial" \
        "{\"execute\":\"query-balloon\",\"id\":\"${case_name}-query-initial\"}"
    initial_response=$(qmp_response_line "$case_root/qmp.log" "${case_name}-query-initial")
    if ((with_device)); then
        initial_actual=$(qmp_actual "$case_root/qmp.log" "${case_name}-query-initial") ||
            fail "$case_name initial query-balloon response lacks actual"
        [[ $initial_actual == 4294967296 ]] ||
            fail "$case_name initial balloon actual is $initial_actual, expected 4294967296"

        for target in 4227858432 4294967296; do
            if [[ $target == 4227858432 ]]; then
                step=inflate
            else
                step=deflate
            fi
            command_id="${case_name}-${step}-command"
            query_number=0
            qmp_request "$qmp_fd" "$case_root/qmp.log" "$command_id" \
                "{\"execute\":\"balloon\",\"arguments\":{\"value\":$target},\"id\":\"$command_id\"}"
            command_response=$(qmp_response_line "$case_root/qmp.log" "$command_id")
            [[ $command_response == *'"return"'* && $command_response != *'"error"'* ]] ||
                fail "$case_name $step balloon command was rejected: $command_response"

            reached=0
            deadline=$((SECONDS + case_timeout))
            while ((SECONDS < deadline)); do
                query_id="${case_name}-${step}-query-$query_number"
                qmp_request "$qmp_fd" "$case_root/qmp.log" "$query_id" \
                    "{\"execute\":\"query-balloon\",\"id\":\"$query_id\"}"
                actual=$(qmp_actual "$case_root/qmp.log" "$query_id") ||
                    fail "$case_name $step query-balloon response lacks actual"
                printf 'CANGYAO_BALLOON_%s_TARGET=%s ACTUAL=%s\n' \
                    "${step^^}" "$target" "$actual" >>"$case_root/balloon-progress.log"
                if [[ $actual == "$target" ]]; then
                    reached=1
                    break
                fi
                query_number=$((query_number + 1))
                sleep 0.2
            done
            ((reached)) || fail "$case_name $step actual did not reach target $target"
        done
        printf 'CANGYAO_BALLOON_INITIAL_ACTUAL=%s\nCANGYAO_BALLOON_INFLATE_TARGET=4227858432\nCANGYAO_BALLOON_DEFLATE_TARGET=4294967296\n' \
            "$initial_actual" >"$case_root/result.env"
    else
        [[ $initial_response == *'"error"'* && $initial_response != *'"return"'* ]] ||
            fail "$case_name query-balloon unexpectedly succeeded: $initial_response"
        grep -Eq '"class"[[:space:]]*:[[:space:]]*"DeviceNotActive"' <<<"$initial_response" ||
            fail "$case_name query-balloon error class is not DeviceNotActive: $initial_response"
        command_id="${case_name}-command"
        qmp_request "$qmp_fd" "$case_root/qmp.log" "$command_id" \
            "{\"execute\":\"balloon\",\"arguments\":{\"value\":4227858432},\"id\":\"$command_id\"}"
        command_response=$(qmp_response_line "$case_root/qmp.log" "$command_id")
        [[ $command_response == *'"error"'* && $command_response != *'"return"'* ]] ||
            fail "$case_name balloon command unexpectedly succeeded: $command_response"
        grep -Eq '"class"[[:space:]]*:[[:space:]]*"DeviceNotActive"' <<<"$command_response" ||
            fail "$case_name balloon error class is not DeviceNotActive: $command_response"
        printf 'CANGYAO_BALLOON_DEVICE_ABSENT=1\nCANGYAO_BALLOON_QMP_QUERY_ERROR=1\nCANGYAO_BALLOON_QMP_COMMAND_ERROR=1\n' \
            >"$case_root/result.env"
    fi

    exec {qmp_fd}>&-
    exec {serial_fd}>&-
    cleanup_processes
    sha256sum "$case_root/serial.log" "$case_root/qmp.log" "$case_root/qemu.log" \
        >"$case_root/logs.sha256"
}

run_case positive 1
run_case negative 0
printf 'Cangyao Linux virtio-balloon-pci verification passed (QEMU only).\n'
printf 'Evidence: %s\n' "$run_root"
