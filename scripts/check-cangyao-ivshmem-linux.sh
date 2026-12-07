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
probe_source=${CANGYAO_IVSHMEM_PROBE_SOURCE:-"$qemu_root/tests/data/cangyao-ivshmem-probe.c"}
fixture=${CANGYAO_IVSHMEM_INIT:-"$qemu_root/tests/data/cangyao-ivshmem-init"}
evidence_root=${CANGYAO_IVSHMEM_EVIDENCE_DIR:-"$qemu_root/.omo/evidence/cangyao-ivshmem/linux-runs"}
case_timeout=${CANGYAO_IVSHMEM_TIMEOUT:-30}
cross_compile=${CANGYAO_CROSS_COMPILE:-"$workspace_root/buildroot/output/host/bin/riscv64-linux-"}
probe_cc=${CANGYAO_IVSHMEM_CC:-"${cross_compile}gcc"}

if [[ ! $case_timeout =~ ^[1-9][0-9]*$ ]]; then
    printf 'Cangyao Linux ivshmem verification failed: timeout must be a positive integer: %s\n' \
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
    printf 'Cangyao Linux ivshmem verification failed: %s\n' "$*" >&2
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
require_file "$probe_source" 'ivshmem probe source'
require_file "$fixture" 'ivshmem init fixture'
require_executable "$qemu_bin" QEMU
require_executable "$probe_cc" 'RISC-V cross compiler'
command -v cpio >/dev/null 2>&1 || fail 'cpio is required to build the test initramfs'
command -v nc >/dev/null 2>&1 || fail 'nc with Unix socket support is required'

kernel_build_dir=$(cd "$(dirname "$kernel_image")/../../.." && pwd)
kernel_config=$kernel_build_dir/.config
require_file "$kernel_config" 'Linux build configuration'
rg -q '^CONFIG_PCI=y$' "$kernel_config" ||
    fail "Linux build lacks CONFIG_PCI=y: $kernel_config"
rg -q '^CONFIG_SYSFS=y$' "$kernel_config" ||
    fail "Linux build lacks CONFIG_SYSFS=y: $kernel_config"

run_id=$(date -u +%Y%m%dT%H%M%SZ)-$$
run_root=$evidence_root/$run_id
mkdir -p "$run_root"
staging=$(mktemp -d "${TMPDIR:-/tmp}/cangyao-ivshmem-initramfs.XXXXXX")
socket_root=$(mktemp -d "${TMPDIR:-/tmp}/cangyao-ivshmem-sockets.XXXXXX")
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
"$probe_cc" -static -O2 -Wall -Wextra -Werror \
    -o "$staging/bin/cangyao-ivshmem-probe" "$probe_source" \
    >"$run_root/probe-build.log" 2>&1
chmod 0755 "$staging/bin/cangyao-ivshmem-probe"
initrd_image=$run_root/ivshmem-initrd.cpio.gz
(cd "$staging" && find . -print0 | cpio --null -o -H newc --owner=0:0 --quiet) |
    gzip -1 >"$initrd_image"

initrd_size=$(stat -c %s "$initrd_image")
initrd_hex=$(printf '%x' "$initrd_size")
sha256sum "$qemu_bin" "$opensbi_bin" "$uboot_bin" "$kernel_image" "$base_initrd" \
    "$probe_source" "$fixture" "$initrd_image" >"$run_root/artifacts.sha256"
printf 'qemu=%s\nopensbi=%s\nuboot=%s\nkernel=%s\ninitrd=%s\nprobe_cc=%s\n' \
    "$qemu_bin" "$opensbi_bin" "$uboot_bin" "$kernel_image" "$initrd_image" "$probe_cc" \
    >"$run_root/inputs.env"

challenge='CANGYAO-IVSHMEM-CHALLENGE-v1'
response='CANGYAO-IVSHMEM-RESPONSE-v1'
response_length=$((${#response} + 1))

run_case()
{
    local case_name=$1
    local case_mode=$2
    local case_root=$run_root/$case_name
    local serial_socket=$socket_root/$case_name.serial.sock
    local serial_fifo=$socket_root/$case_name.serial.in
    local backing_file=$case_root/ivshmem.backing
    local expected_backing=$case_root/expected.backing
    local expected_response=$case_root/expected.response
    local challenge_file=$case_root/expected.challenge
    local serial_fd
    local qemu_pid serial_pid
    local deadline marker_seen=0 status_seen=0 response_seen=0
    local qemu_args

    mkdir -p "$case_root"
    printf '%s\n' "$challenge" >"$challenge_file"
    if [[ $case_mode == device ]]; then
        cp "$challenge_file" "$backing_file"
        truncate -s 4096 "$backing_file"
        printf '%s\n' "$response" >"$expected_response"
        truncate -s "$response_length" "$expected_response"
    else
        printf '%s\n' 'CANGYAO-IVSHMEM-CORRUPTED-v1' >"$backing_file"
        truncate -s 4096 "$backing_file"
    fi
    cp "$backing_file" "$expected_backing"

    qemu_args=(
        -machine cangyao-rv64 -m 4G -nographic -monitor none
        -serial "unix:$serial_socket,server=on,wait=off"
        -bios "$opensbi_bin" -kernel "$uboot_bin"
        -device "loader,file=$kernel_image,addr=0x90400000,force-raw=on"
        -device "loader,file=$initrd_image,addr=0x92200000,force-raw=on"
        -action panic=none
    )
    if [[ $case_mode != missing ]]; then
        qemu_args+=(
            -object "memory-backend-file,id=ivmem,size=4K,mem-path=$backing_file,share=on"
            -device 'ivshmem-plain,memdev=ivmem,bus=pcie.0,addr=0x6'
        )
    fi

    "$qemu_bin" "${qemu_args[@]}" >"$case_root/qemu.log" 2>&1 &
    qemu_pid=$!
    track_process "$qemu_pid"
    for _ in $(seq 1 100); do
        [[ -S $serial_socket ]] && break
        sleep 0.1
    done
    [[ -S $serial_socket ]] || fail "$case_name QEMU did not create the serial socket"

    mkfifo "$serial_fifo"
    nc -U "$serial_socket" <"$serial_fifo" >"$case_root/serial.log" 2>&1 &
    serial_pid=$!
    track_process "$serial_pid"
    exec {serial_fd}<>"$serial_fifo"
    printf '\n' >&"$serial_fd"

    prompt_seen=0
    prompt_deadline=$((SECONDS + 10))
    while ((SECONDS < prompt_deadline)); do
        if rg -Fq -- '=> ' "$case_root/serial.log"; then
            prompt_seen=1
            break
        fi
        sleep 0.1
    done
    ((prompt_seen)) || fail "$case_name U-Boot prompt did not become ready"

    send_uboot_command()
    {
        local command=$1 attempt command_deadline

        for attempt in 1 2 3; do
            printf '%s\n' "$command" >&"$serial_fd"
            command_deadline=$((SECONDS + 5))
            while ((SECONDS < command_deadline)); do
                if rg -Fq -- "=> $command" "$case_root/serial.log"; then
                    return 0
                fi
                sleep 0.1
            done
        done
        fail "$case_name U-Boot did not echo command after retries (attempt $attempt): $command"
    }

    send_uboot_command 'setenv bootargs earlycon=uart8250,mmio,0xfd890000,115200n8 keep_bootcon console=ttyS0,115200 pci=nomsi'
    send_uboot_command "booti 0x90400000 0x92200000:0x${initrd_hex} \${fdtcontroladdr}"

    deadline=$((SECONDS + case_timeout))
    while ((SECONDS < deadline)); do
        if [[ $case_mode == device ]] &&
            rg -q '^CANGYAO_IVSHMEM_RESPONSE_WRITTEN=1\r?$' "$case_root/serial.log"; then
            marker_seen=1
        elif [[ $case_mode == corrupt ]] &&
            rg -q '^CANGYAO_IVSHMEM_FAILURE=challenge-mismatch\r?$' "$case_root/serial.log"; then
            marker_seen=1
        elif [[ $case_mode == missing ]] &&
            rg -q '^CANGYAO_IVSHMEM_FAILURE=device-missing\r?$' "$case_root/serial.log"; then
            marker_seen=1
        fi
        if [[ $case_mode == device ]] &&
            rg -q '^CANGYAO_IVSHMEM_PROBE_STATUS=0\r?$' "$case_root/serial.log"; then
            status_seen=1
        elif [[ $case_mode != device ]] &&
            rg -q '^CANGYAO_IVSHMEM_PROBE_STATUS=1\r?$' "$case_root/serial.log"; then
            status_seen=1
        fi
        if [[ $case_mode == device ]] &&
            cmp -s "$expected_response" <(dd if="$backing_file" bs=1 count="$response_length" status=none); then
            response_seen=1
        fi
        if ((marker_seen && status_seen)) &&
            { [[ $case_mode != device ]] || ((response_seen)); }; then
            break
        fi
        sleep 1
    done

    exec {serial_fd}>&-
    cleanup_processes
    [[ $marker_seen == 1 ]] || fail "$case_name did not emit its expected guest marker"
    if [[ $case_mode == device ]]; then
        [[ $response_seen == 1 ]] || fail "$case_name host did not observe the exact response"
        cmp -s "$expected_response" <(dd if="$backing_file" bs=1 count="$response_length" status=none) ||
            fail "$case_name response bytes differ from the expected response"
        rg -q '^CANGYAO_IVSHMEM_CHALLENGE=matched\r?$' "$case_root/serial.log" ||
            fail "$case_name guest did not validate the challenge"
        rg -q '^CANGYAO_IVSHMEM_PROBE_STATUS=0\r?$' "$case_root/serial.log" ||
            fail "$case_name guest probe did not return success"
    else
        cmp -s "$expected_backing" "$backing_file" ||
            fail "$case_name unexpectedly changed the backing file"
        if rg -q '^CANGYAO_IVSHMEM_RESPONSE_WRITTEN=1\r?$' "$case_root/serial.log" ||
            rg -q '^CANGYAO_IVSHMEM_PROBE_STATUS=0\r?$' "$case_root/serial.log"; then
            fail "$case_name unexpectedly reported a successful response"
        fi
        if [[ $case_mode == corrupt ]]; then
            rg -q '^CANGYAO_IVSHMEM_PROBE_STATUS=1\r?$' "$case_root/serial.log" ||
                fail "$case_name guest probe did not return failure"
        else
            rg -q '^CANGYAO_IVSHMEM_DEVICE=missing\r?$' "$case_root/serial.log" ||
                fail "$case_name did not prove the device was absent"
        fi
    fi
    sha256sum "$backing_file" "$case_root/serial.log" "$case_root/qemu.log" \
        >"$case_root/logs.sha256"
    printf 'CANGYAO_IVSHMEM_CASE=%s\nCANGYAO_IVSHMEM_MODE=%s\nCANGYAO_IVSHMEM_MARKER=1\nCANGYAO_IVSHMEM_RESPONSE=%s\n' \
        "$case_name" "$case_mode" "$response_seen" >"$case_root/result.env"
}

run_case positive device
run_case negative-corrupt corrupt
run_case negative-missing missing
printf 'Cangyao Linux ivshmem-plain verification passed (QEMU only).\n'
printf 'Evidence: %s\n' "$run_root"
