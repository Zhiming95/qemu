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
fixture=${CANGYAO_EMMC_INIT:-"$qemu_root/tests/data/cangyao-emmc-init"}
evidence_root=${CANGYAO_EMMC_EVIDENCE_DIR:-"$qemu_root/.omo/evidence/cangyao-emmc/linux-runs"}
case_timeout=${CANGYAO_EMMC_TIMEOUT:-45}
transport=${CANGYAO_EMMC_TRANSPORT:-pci}
usage()
{
    cat <<'EOF'
Usage: scripts/check-cangyao-emmc-linux.sh [--help]

Boot the canonical Cangyao OpenSBI -> U-Boot -> Linux chain with an opt-in
SDHCI eMMC, verify ext4 read/write persistence across two guest boots, and run
absent-device, wrong-type SD, wrong-partition-seed, corrupt-Image, and
missing-initrd negative boots. The default transport is PCI; set
CANGYAO_EMMC_TRANSPORT=native for native SDHCI0 eMMC, including boot-
partition reads. A fresh private regular image is created below the evidence
directory for every invocation.

Inputs may be selected with CANGYAO_QEMU, CANGYAO_OPENSBI, CANGYAO_UBOOT,
CANGYAO_KERNEL, CANGYAO_INITRD, CANGYAO_EMMC_INIT, and
CANGYAO_EMMC_EVIDENCE_DIR. CANGYAO_EMMC_TIMEOUT sets each wait deadline in
seconds (default 45). CANGYAO_EMMC_TRANSPORT accepts pci or native. Native
also runs boot-partition write-protect cases (default RO, unlock, bounds,
isolation, remount). No block-device path is accepted.
EOF
}
if [[ ${1:-} == --help || ${1:-} == -h ]]; then usage; exit 0; fi
[[ $# -eq 0 ]] || { usage >&2; exit 2; }
if [[ ! $case_timeout =~ ^[1-9][0-9]*$ ]]; then
    printf 'Cangyao Linux eMMC verification failed: timeout must be positive: %s\n' "$case_timeout"
    exit 1
fi
case $transport in
    pci|native) ;;
    *) printf 'Cangyao Linux eMMC verification failed: unsupported transport: %s\n' "$transport" >&2; exit 1 ;;
esac
active_pids=()
track_process() { active_pids+=("$1"); }
cleanup_processes()
{
    local pid
    for pid in "${active_pids[@]}"; do kill "$pid" 2>/dev/null || true; done
    for pid in "${active_pids[@]}"; do wait "$pid" 2>/dev/null || true; done
    active_pids=()
}
fail() { printf 'Cangyao Linux eMMC verification failed: %s\n' "$*" >&2; exit 1; }
require_file() { [[ -f $1 ]] || fail "$2 does not exist: $1"; }
require_executable() { [[ -x $1 ]] || fail "$2 is not executable: $1"; }
require_file "$qemu_bin" QEMU
require_file "$opensbi_bin" OpenSBI
require_file "$uboot_bin" U-Boot
require_file "$kernel_image" 'Linux Image'
require_file "$base_initrd" 'Buildroot initramfs'
require_file "$fixture" 'eMMC init fixture'
require_executable "$qemu_bin" QEMU
for tool in cpio debugfs head mkfs.ext4 nc sha256sum truncate rg dd awk timeout; do
    command -v "$tool" >/dev/null 2>&1 || fail "$tool is required"
done
kernel_build_dir=$(cd "$(dirname "$kernel_image")/../../.." && pwd)
kernel_config=$kernel_build_dir/.config
require_file "$kernel_config" 'Linux build configuration'
for config in CONFIG_MMC CONFIG_MMC_BLOCK CONFIG_MMC_SDHCI CONFIG_MMC_SDHCI_PCI CONFIG_EXT4_FS; do
    rg -q "^$config=y$" "$kernel_config" || fail "Linux build lacks $config=y: $kernel_config"
done
run_id=$(date -u +%Y%m%dT%H%M%SZ)-$$
for input_path in "$evidence_root" "$kernel_image" "$base_initrd"; do
    [[ $input_path != *[[:space:],\"\\]* ]] || fail "unsupported whitespace, comma, quote or backslash in path: $input_path"
done
mkdir -p "$evidence_root"
evidence_root=$(cd "$evidence_root" && pwd)
run_root=$(mktemp -d "$evidence_root/${run_id}.XXXXXX")
profile_env=$run_root/emmc-profile.env
printf 'CANGYAO_EMMC_SDHCI_SPEC=%s\n' "${CANGYAO_EMMC_SDHCI_SPEC-<unset>}" >"$profile_env"
printf 'CANGYAO_EMMC_CAPAREG=%s\n' "${CANGYAO_EMMC_CAPAREG-<unset>}" >>"$profile_env"
qemu_provenance=$run_root/qemu-provenance.env
qemu_build_command=${CANGYAO_QEMU_BUILD_COMMAND:-"ninja -C $qemu_root/build qemu-system-riscv64"}
{
    printf 'QEMU_HEAD=%s\n' "$(git -C "$qemu_root" rev-parse HEAD)"
    printf 'QEMU_BUILD_COMMAND=%q\n' "$qemu_build_command"
    printf 'QEMU_BINARY=%s\n' "$qemu_bin"
    printf 'QEMU_BINARY_SHA256=%s\n' "$(sha256sum "$qemu_bin" | cut -d ' ' -f 1)"
    printf 'QEMU_SOURCE_SHA256=%s\n' "$(sha256sum "$qemu_root/hw/sd/sd.c" | cut -d ' ' -f 1)"
} >"$qemu_provenance"
git -C "$qemu_root" status --short --untracked-files=all >"$run_root/qemu-worktree.status"
git -C "$qemu_root" diff --binary -- >"$run_root/qemu-worktree.diff"
staging=$(mktemp -d "${TMPDIR:-/tmp}/cangyao-emmc-initramfs.XXXXXX")
socket_root=$(mktemp -d "${TMPDIR:-/tmp}/cangyao-emmc-sockets.XXXXXX")
trap 'cleanup_processes; rm -rf "$staging" "$socket_root"' EXIT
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
gzip_status=${pipeline_status[0]}
cpio_status=${pipeline_status[1]}
((gzip_status == 0)) || fail "cannot decompress initramfs; see $gzip_extract_log"
if ((cpio_status != 0)); then
    cpio_mknod_error='cpio: dev/console: Cannot mknod: Operation not permitted'
    if ((cpio_status != 2)) || [[ $(wc -l <"$cpio_extract_log") -ne 1 ]] ||
        [[ $(<"$cpio_extract_log") != "$cpio_mknod_error" ]]; then
        fail "cannot extract initramfs; see $cpio_extract_log"
    fi
fi
image=$run_root/emmc.raw
user_image=$run_root/emmc-user.ext4
hostseed=$run_root/hostseed
guestwrite_expected=$run_root/guestwrite.expected
boot0_seed=$run_root/boot0.seed
boot1_seed=$run_root/boot1.seed
boot0_unlocked=$run_root/boot0.unlocked
printf '%s\n' 'CANGYAO eMMC host seed v1: initialized outside the guest.' >"$hostseed"
if [[ $transport == native ]]; then
    printf '%s\n' 'CANGYAO eMMC guest write payload v1: native SDHCI persistence.' >"$guestwrite_expected"
else
    printf '%s\n' 'CANGYAO eMMC guest write payload v1: PCI SDHCI persistence.' >"$guestwrite_expected"
fi
printf '%s\n' 'CANGYAO eMMC boot0 marker v1.' >"$boot0_seed"
printf '%s\n' 'CANGYAO eMMC boot1 marker v1.' >"$boot1_seed"
printf '%s\n' 'CANGYAO eMMC boot0 unlocked v1.' >"$boot0_unlocked"
install -m 0755 "$fixture" "$staging/init"
mkdir -p "$staging/run"
install -m 0644 "$boot0_seed" "$staging/run/boot0.seed"
install -m 0644 "$boot1_seed" "$staging/run/boot1.seed"
[[ -x $staging/bin/sh && -x $staging/bin/mount ]] || fail 'base initramfs lacks required shell or mount'
[[ -x $staging/usr/bin/sha256sum || -x $staging/bin/sha256sum ]] || fail 'base initramfs lacks sha256sum'
initrd_image=$run_root/emmc-initrd.cpio.gz
(cd "$staging" && find . -print0 | cpio --null -o -H newc --owner=0:0 --quiet) | gzip -1 >"$initrd_image"
if [[ $transport == native ]]; then
    truncate -s 64M "$user_image"
    mkfs.ext4 -F -q "$user_image" >"$run_root/mkfs.log" 2>&1
    debugfs -w -R "write $hostseed hostseed" "$user_image" >"$run_root/debugfs-seed.log" 2>&1 || fail 'debugfs could not seed hostseed'
    truncate -s 67M "$image"
    dd if="$boot0_seed" of="$image" bs=1M seek=0 conv=notrunc status=none
    dd if="$boot1_seed" of="$image" bs=1M seek=1 conv=notrunc status=none
    dd if="$user_image" of="$image" bs=1M seek=3 conv=notrunc status=none
else
    image=$user_image
    truncate -s 64M "$image"
    mkfs.ext4 -F -q "$image" >"$run_root/mkfs.log" 2>&1
    debugfs -w -R "write $hostseed hostseed" "$image" >"$run_root/debugfs-seed.log" 2>&1 || fail 'debugfs could not seed hostseed'
fi
hostseed_sha=$(sha256sum "$hostseed" | cut -d ' ' -f 1)
guestwrite_sha=$(sha256sum "$guestwrite_expected" | cut -d ' ' -f 1)
boot0_sha=$(sha256sum "$boot0_seed" | cut -d ' ' -f 1)
boot1_sha=$(sha256sum "$boot1_seed" | cut -d ' ' -f 1)
boot0_len=$(wc -c <"$boot0_seed")
boot1_len=$(wc -c <"$boot1_seed")
boot0_unlocked_sha=$(sha256sum "$boot0_unlocked" | cut -d ' ' -f 1)
boot0_unlocked_len=$(wc -c <"$boot0_unlocked")
if [[ $transport == native ]]; then
    actual_boot0=$(dd if="$image" bs=512 count=1 skip=0 status=none | head -c "$boot0_len" | sha256sum | cut -d ' ' -f 1)
    actual_boot1=$(dd if="$image" bs=512 count=1 skip=$((1024 * 1024 / 512)) status=none | head -c "$boot1_len" | sha256sum | cut -d ' ' -f 1)
    [[ $actual_boot0 == "$boot0_sha" ]] || fail "host boot0 layout mismatch: $actual_boot0"
    [[ $actual_boot1 == "$boot1_sha" ]] || fail "host boot1 layout mismatch: $actual_boot1"
fi
sha256sum "$qemu_bin" "$opensbi_bin" "$uboot_bin" "$kernel_image" "$base_initrd" \
    "$fixture" "$script_dir/check-cangyao-emmc-linux.sh" "$kernel_config" \
    "$initrd_image" "$hostseed" "$guestwrite_expected" "$boot0_seed" \
    "$boot1_seed" "$boot0_unlocked" "$profile_env" "$qemu_provenance" \
    "$run_root/qemu-worktree.status" "$run_root/qemu-worktree.diff" >"$run_root/artifacts.sha256"
qmp_wait_id()
{
    local qmp_log=$1 id=$2 deadline=$((SECONDS + case_timeout))
    while ((SECONDS < deadline)); do
        if rg -q "\"id\"[[:space:]]*:[[:space:]]*\"$id\"" "$qmp_log"; then return 0; fi
        sleep 0.1
    done
    return 1
}
qmp_request()
{
    local qmp_fd=$1 qmp_log=$2 id=$3 request=$4
    printf '%s\n' "$request" >&"$qmp_fd"
    qmp_wait_id "$qmp_log" "$id" || fail "QMP response timeout for $id"
}
qmp_quit_request()
{
    local qmp_fd=$1 qmp_log=$2 id=$3 request=$4 deadline=$((SECONDS + case_timeout))

    printf '%s\n' "$request" >&"$qmp_fd"
    while ((SECONDS < deadline)); do
        if rg -q "\"id\"[[:space:]]*:[[:space:]]*\"$id\"" "$qmp_log"; then
            return 0
        fi
        if rg -q '"event"[[:space:]]*:[[:space:]]*"SHUTDOWN".*"reason"[[:space:]]*:[[:space:]]*"host-qmp-quit"' "$qmp_log"; then
            return 0
        fi
        sleep 0.1
    done
    fail "QMP response timeout for $id"
}
run_boot()
{
    local case_name=$1 mode=$2 attachment_kind=$3 expect=$4
    local loader_kernel=${5:-$kernel_image}
    local loader_initrd=${6:-$initrd_image}
    local case_root=$run_root/$case_name serial_socket=$socket_root/$case_name.serial.sock
    local qmp_socket=$socket_root/$case_name.qmp.sock qmp_fifo=$socket_root/$case_name.qmp.in
    local serial_fifo=$socket_root/$case_name.serial.in qemu_pid qmp_pid serial_pid qmp_fd serial_fd
    mkdir -p "$case_root"
    local initrd_hex bootargs_mode bootargs_hostseed reject_pattern
    initrd_hex=$(stat -c %s "$loader_initrd" | xargs printf '%x')
    bootargs_mode=$mode
    bootargs_hostseed=$hostseed_sha
    reject_pattern=
    case $mode in
        wrong-seed)
            bootargs_mode='write'
            ;;
        corrupt-image|missing-initrd)
            bootargs_mode='write'
            reject_pattern='Bad Linux RISCV Image magic|Wrong Image Format|Failed to load|Ramdisk image is corrupt|Invalid initrd|No working init found|Requesting init|Kernel panic|error loading|Illegal instruction|Unhandled exception|Please RESET the board|Cannot load specified image|empty file'
            ;;
    esac
    machine_arg=cangyao-rv64
    [[ $attachment_kind == emmc && $transport == native ]] && machine_arg=cangyao-rv64,emmc=on
    qemu_args=(
        "$qemu_bin" -machine "$machine_arg" -m 4G -nographic -monitor none
        -serial "unix:$serial_socket,server=on,wait=off"
        -qmp "unix:$qmp_socket,server=on,wait=off"
        -bios "$opensbi_bin" -kernel "$uboot_bin"
        -device "loader,file=$loader_kernel,addr=0x90400000,force-raw=on"
        -device "loader,file=$loader_initrd,addr=0x92200000,force-raw=on"
        --trace enable=sdhci* --trace enable=sdcard*
    )
    case $attachment_kind in
        emmc)
            if [[ $transport == native ]]; then
                qemu_args+=( -drive "if=sd,index=0,format=raw,file=$image" )
            else
                qemu_args+=(
                    -drive "if=none,id=emmc-img,format=raw,file=$image"
                    -device 'sdhci-pci,id=emmc-host,bus=cangyao-rp2,addr=0x0'
                    -device 'emmc,bus=cangyao-rp2/emmc-host/sd-bus,id=emmc-test,drive=emmc-img'
                )
            fi
            ;;
        sd)
            if [[ $transport == native ]]; then
                qemu_args+=( -drive "if=sd,index=0,format=raw,file=$sd_image" )
            else
                qemu_args+=(
                    -drive "if=none,id=sd-img,format=raw,file=$sd_image"
                    -device 'sdhci-pci,id=wrong-host,bus=cangyao-rp2,addr=0x0'
                    -device 'sd-card,bus=cangyao-rp2/wrong-host/sd-bus,id=wrong-card,drive=sd-img'
                )
            fi
            ;;
        none) ;;
        *) fail "$case_name has unknown attachment kind: $attachment_kind" ;;
    esac
    "${qemu_args[@]}" >"$case_root/qemu.log" 2>&1 &
    qemu_pid=$!
    track_process "$qemu_pid"
    for _ in $(seq 1 100); do [[ -S $serial_socket && -S $qmp_socket ]] && break; sleep 0.1; done
    [[ -S $serial_socket && -S $qmp_socket ]] || fail "$case_name QEMU did not create sockets"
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
        printf '%s\n' "setenv bootargs earlycon=uart8250,mmio,0xfd890000,115200n8 keep_bootcon console=ttyS0,115200 cangyao_emmc_mode=$bootargs_mode cangyao_emmc_transport=$transport cangyao_emmc_hostseed_sha=$bootargs_hostseed cangyao_emmc_guestwrite_sha=$guestwrite_sha cangyao_emmc_boot0_sha=$boot0_sha cangyao_emmc_boot1_sha=$boot1_sha cangyao_emmc_boot0_len=$boot0_len cangyao_emmc_boot1_len=$boot1_len cangyao_emmc_boot0_unlocked_sha=$boot0_unlocked_sha cangyao_emmc_boot0_unlocked_len=$boot0_unlocked_len" >&"$serial_fd"
    sleep 1
    printf "booti 0x90400000 0x92200000:0x%s \${fdtcontroladdr}\n" "$initrd_hex" >&"$serial_fd"
    deadline=$((SECONDS + case_timeout))
    while ((SECONDS < deadline)); do
        case $mode in
            wrong-seed)
                if rg -q '^CANGYAO_EMMC_FAIL=hostseed-sha:' "$case_root/serial.log"; then break; fi
                if rg -q '^CANGYAO_EMMC_READY=1\r?$' "$case_root/serial.log"; then
                    fail "$case_name unexpectedly reached READY with a wrong partition seed"
                fi
                ;;
            corrupt-image|missing-initrd)
                if rg -q '^CANGYAO_EMMC_READY=1\r?$' "$case_root/serial.log"; then
                    fail "$case_name unexpectedly reached READY despite injected fault"
                fi
                if rg -q "$reject_pattern" "$case_root/serial.log" "$case_root/qemu.log" 2>/dev/null; then
                    sleep 1
                    break
                fi
                if ! kill -0 "$qemu_pid" 2>/dev/null; then
                    break
                fi
                ;;
            *)
                if rg -q '^CANGYAO_EMMC_READY=1\r?$' "$case_root/serial.log"; then break; fi
                if rg -q '^CANGYAO_EMMC_FAIL=' "$case_root/serial.log"; then fail "$case_name fixture failure"; fi
                ;;
        esac
        sleep 0.1
    done
    case $mode in
        wrong-seed)
            rg -q '^CANGYAO_EMMC_LINUX=1\r?$' "$case_root/serial.log" ||
                fail "$case_name did not reach Linux for the seed negative"
            rg -q '^CANGYAO_EMMC_FAIL=hostseed-sha:' "$case_root/serial.log" ||
                fail "$case_name missing explicit hostseed-sha reject"
            if rg -q '^CANGYAO_EMMC_READY=1\r?$' "$case_root/serial.log"; then
                fail "$case_name false pass: READY despite wrong partition seed"
            fi
            if rg -q '^CANGYAO_EMMC_(WRITE|REMOUNT)=1\r?$' "$case_root/serial.log"; then
                fail "$case_name false pass: positive marker despite wrong partition seed"
            fi
            ;;
        corrupt-image|missing-initrd)
            rg -q '^CANGYAO_EMMC_READY=1\r?$' "$case_root/serial.log" &&
                fail "$case_name false pass: READY despite injected fault"
            rg -q '^CANGYAO_EMMC_WRITE=1\r?$' "$case_root/serial.log" &&
                fail "$case_name false pass: WRITE despite injected fault"
            rg -q "$reject_pattern" "$case_root/serial.log" "$case_root/qemu.log" 2>/dev/null ||
                fail "$case_name missing explicit boot reject evidence"
            if rg -q '^CANGYAO_EMMC_FAIL=' "$case_root/serial.log"; then
                fail "$case_name fixture ran after injected boot fault"
            fi
            if rg -q '^CANGYAO_EMMC_LINUX=1\r?$' "$case_root/serial.log"; then
                fail "$case_name false pass: Linux reached despite injected fault"
            fi
            ;;
        *)
            rg -q '^CANGYAO_EMMC_LINUX=1\r?$' "$case_root/serial.log" || fail "$case_name did not reach Linux"
            rg -q '^CANGYAO_EMMC_READY=1\r?$' "$case_root/serial.log" || fail "$case_name fixture not ready"
            if rg -q '^CANGYAO_EMMC_FAIL=' "$case_root/serial.log"; then fail "$case_name fixture failure"; fi
            ;;
    esac
    if [[ $mode == write || $mode == remount || $mode == bootwp || $mode == bootwp-remount ]]; then
        if [[ $transport == native ]]; then
            rg -q '^CANGYAO_EMMC_BOOT_PARTITIONS=1\r?$' "$case_root/serial.log" || fail "$case_name missing boot partition marker"
            rg -q '^CANGYAO_EMMC_NATIVE_DISCOVERY=1\r?$' "$case_root/serial.log" || fail "$case_name missing native discovery marker"
            case $mode in
                write)
                    rg -q '^CANGYAO_EMMC_WRITE=1\r?$' "$case_root/serial.log" || fail "$case_name missing native write marker"
                    ;;
                remount)
                    rg -q '^CANGYAO_EMMC_REMOUNT=1\r?$' "$case_root/serial.log" || fail "$case_name missing native remount marker"
                    ;;
                bootwp)
                    for marker in BOOT0_DEFAULT_RO BOOT1_DEFAULT_RO BOOT0_RO_REJECT BOOT1_RO_REJECT \
                        BOOT0_UNLOCKED BOOT0_UNLOCK_WRITE BOOT0_OOB_REJECT BOOT1_ISOLATED \
                        BOOT0_RELOCK USER_ISOLATED BOOTWP; do
                        rg -q "^CANGYAO_EMMC_${marker}=1\r?$" "$case_root/serial.log" ||
                            fail "$case_name missing marker $marker"
                    done
                    ;;
                bootwp-remount)
                    for marker in BOOT0_PERSIST BOOT1_PERSIST BOOT0_REMOUNT_DEFAULT_RO \
                        BOOT0_REMOUNT_RO_REJECT BOOTWP_REMOUNT; do
                        rg -q "^CANGYAO_EMMC_${marker}=1\r?$" "$case_root/serial.log" ||
                            fail "$case_name missing marker $marker"
                    done
                    ;;
            esac
        else
            rg -q "^CANGYAO_EMMC_$expect=1\r?$" "$case_root/serial.log" || fail "$case_name missing expected $expect marker"
        fi
    fi
    if [[ $mode == absent || $mode == wrong-type ]]; then
        if rg -q '^CANGYAO_EMMC_(WRITE|REMOUNT)=1\r?$' "$case_root/serial.log"; then
            fail "$case_name emitted a positive success marker"
        fi
    fi
    if [[ $mode == absent ]]; then rg -q '^CANGYAO_EMMC_REJECTED=absent\r?$' "$case_root/serial.log" || fail "$case_name accepted absent eMMC"; fi
    if [[ $mode == wrong-type ]]; then
        rg -q '^CANGYAO_EMMC_REJECTED=wrong-type\r?$' "$case_root/serial.log" || fail "$case_name accepted SD as eMMC"
        rg -q '^CANGYAO_EMMC_WRONG_TYPE=SD\r?$' "$case_root/serial.log" || fail "$case_name did not identify SD wrong type"
    fi
    if [[ $mode == corrupt-image || $mode == missing-initrd ]] && ! kill -0 "$qemu_pid" 2>/dev/null; then
        wait "$qemu_pid" || true
        active_pids=("$qmp_pid" "$serial_pid")
        cleanup_processes
        sha256sum "$case_root/serial.log" "$case_root/qmp.log" "$case_root/qemu.log" >"$case_root/logs.sha256"
        return 0
    fi
    qmp_quit_request "$qmp_fd" "$case_root/qmp.log" "$case_name-quit" "{\"execute\":\"quit\",\"id\":\"$case_name-quit\"}"
    quit_response=$(rg "\"id\"[[:space:]]*:[[:space:]]*\"$case_name-quit\"" "$case_root/qmp.log" | tail -n 1 || true)
    if [[ -n $quit_response ]]; then
        [[ $quit_response == *'"return"'* && $quit_response != *'"error"'* ]] ||
            fail "$case_name QMP quit was rejected: $quit_response"
    else
        rg -q '"event"[[:space:]]*:[[:space:]]*"SHUTDOWN".*"reason"[[:space:]]*:[[:space:]]*"host-qmp-quit"' \
            "$case_root/qmp.log" || fail "$case_name QMP quit had no success response or host-qmp-quit event"
    fi
    exec {qmp_fd}>&-
    exec {serial_fd}>&-
    for _ in $(seq 1 100); do kill -0 "$qemu_pid" 2>/dev/null || break; sleep 0.1; done
    if kill -0 "$qemu_pid" 2>/dev/null; then fail "$case_name QEMU did not exit after quit"; fi
    wait "$qemu_pid" || fail "$case_name QEMU exited unsuccessfully"
    active_pids=("$qmp_pid" "$serial_pid")
    cleanup_processes
    sha256sum "$case_root/serial.log" "$case_root/qmp.log" "$case_root/qemu.log" >"$case_root/logs.sha256"
}

run_reject()
{
    local case_name=$1 expected=$2
    shift 2
    local case_root=$run_root/$case_name
    mkdir -p "$case_root"
    set +e
    timeout "${case_timeout}s" "$qemu_bin" "$@" >"$case_root/qemu.log" 2>&1
    local status=$?
    set -e
    [[ $status -ne 0 ]] || fail "$case_name unexpectedly accepted invalid eMMC setup"
    rg -q "$expected" "$case_root/qemu.log" || fail "$case_name missing rejection: $expected"
    sha256sum "$case_root/qemu.log" >"$case_root/logs.sha256"
}

run_reject negative-emmc-no-media 'eMMC machine requires an SD drive backend' \
    -machine cangyao-rv64,emmc=on -m 4G -nographic -monitor none \
    -bios "$opensbi_bin" -kernel "$uboot_bin"
run_reject negative-emmc-empty-backend 'eMMC machine requires an SD drive backend|A block device must be specified for "file"' \
    -machine cangyao-rv64,emmc=on -m 4G -nographic -monitor none \
    -bios "$opensbi_bin" -kernel "$uboot_bin" \
    -drive 'if=sd,index=0,format=raw'
undersized_image=$run_root/emmc-undersized.raw
truncate -s 2M "$undersized_image"
run_reject negative-emmc-undersized 'eMMC image smaller than boot partitions' \
    -machine cangyao-rv64,emmc=on -m 4G -nographic -monitor none \
    -bios "$opensbi_bin" -kernel "$uboot_bin" \
    -drive "if=sd,index=0,format=raw,file=$undersized_image"

run_boot positive-write write emmc WRITE
run_boot positive-remount remount emmc REMOUNT

printf '%s\n' 'CANGYAO eMMC host seed v1: intentionally wrong for P1-4.' >"$run_root/hostseed.p14"
if [[ $transport == native ]]; then
    dd if="$image" of="$user_image" bs=1M skip=3 status=none
    debugfs -w -R "rm hostseed" "$user_image" >"$run_root/debugfs-p14-seed.log" 2>&1 ||
        fail 'debugfs could not remove hostseed for P1-4'
    debugfs -w -R "write $run_root/hostseed.p14 hostseed" "$user_image" \
        >>"$run_root/debugfs-p14-seed.log" 2>&1 ||
        fail 'debugfs could not write wrong hostseed for P1-4'
    dd if="$user_image" of="$image" bs=1M seek=3 conv=notrunc status=none
else
    debugfs -w -R "rm hostseed" "$image" >"$run_root/debugfs-p14-seed.log" 2>&1 ||
        fail 'debugfs could not remove hostseed for P1-4'
    debugfs -w -R "write $run_root/hostseed.p14 hostseed" "$image" \
        >>"$run_root/debugfs-p14-seed.log" 2>&1 ||
        fail 'debugfs could not write wrong hostseed for P1-4'
fi
run_boot negative-wrong-seed wrong-seed emmc WRITE
if [[ $transport == native ]]; then
    dd if="$image" of="$user_image" bs=1M skip=3 status=none
    debugfs -w -R "rm hostseed" "$user_image" >"$run_root/debugfs-p14-restore.log" 2>&1 ||
        fail 'debugfs could not remove P1-4 hostseed'
    debugfs -w -R "write $hostseed hostseed" "$user_image" \
        >>"$run_root/debugfs-p14-restore.log" 2>&1 ||
        fail 'debugfs could not restore hostseed for P1-4'
    dd if="$user_image" of="$image" bs=1M seek=3 conv=notrunc status=none
else
    debugfs -w -R "rm hostseed" "$image" >"$run_root/debugfs-p14-restore.log" 2>&1 ||
        fail 'debugfs could not remove P1-4 hostseed'
    debugfs -w -R "write $hostseed hostseed" "$image" \
        >>"$run_root/debugfs-p14-restore.log" 2>&1 ||
        fail 'debugfs could not restore hostseed for P1-4'
fi

if [[ $transport == native ]]; then
    run_boot bootwp bootwp emmc BOOTWP
    run_boot bootwp-remount bootwp-remount emmc BOOTWP
fi
sd_image=$run_root/wrong-type.sd
truncate -s 64M "$sd_image"
mkfs.ext4 -F -q "$sd_image" >"$run_root/mkfs-sd.log" 2>&1
run_boot negative-absent absent none REJECTED
run_boot negative-wrong-type wrong-type sd REJECTED

corrupt_image=$run_root/Image.corrupt
cp "$kernel_image" "$corrupt_image"
printf 'CORRUPT' | dd of="$corrupt_image" bs=1 seek=0 conv=notrunc status=none
run_boot negative-corrupt-image corrupt-image emmc WRITE "$corrupt_image" "$initrd_image"

missing_initrd=$run_root/missing-initrd.cpio.gz
: >"$missing_initrd"
run_boot negative-missing-initrd missing-initrd emmc WRITE "$kernel_image" "$missing_initrd"

if [[ $transport == pci ]]; then
    host_dump=$run_root/host-debugfs-guestwrite
    debugfs -R "dump guestwrite $host_dump" "$image" >"$run_root/debugfs-dump.log" 2>&1 || fail 'read-only debugfs extraction failed'
    host_dump_sha=$(sha256sum "$host_dump" | cut -d ' ' -f 1)
    [[ $host_dump_sha == "$guestwrite_sha" ]] || fail "host guestwrite checksum mismatch: $host_dump_sha"
    printf 'CANGYAO_EMMC_HOST_DUMP_SHA=%s\nCANGYAO_EMMC_EXPECTED_SHA=%s\n' "$host_dump_sha" "$guestwrite_sha" >"$run_root/host-verification.env"
    sha256sum "$host_dump" "$run_root/debugfs-dump.log" "$run_root/host-verification.env" >"$run_root/verification.sha256"
else
    offline_user_image=$run_root/native-offline-user.ext4
    host_dump=$run_root/host-debugfs-guestwrite
    dd if="$image" of="$offline_user_image" bs=1M skip=3 status=none
    debugfs -R "dump guestwrite $host_dump" "$offline_user_image" >"$run_root/debugfs-dump.log" 2>&1 || fail 'native read-only debugfs extraction failed'
    host_dump_sha=$(sha256sum "$host_dump" | cut -d ' ' -f 1)
    [[ $host_dump_sha == "$guestwrite_sha" ]] || fail "native host guestwrite checksum mismatch: $host_dump_sha"
    actual_boot0=$(dd if="$image" bs=1 count="$boot0_len" skip=0 status=none | sha256sum | cut -d ' ' -f 1)
    actual_boot1=$(dd if="$image" bs=1 count="$boot1_len" skip=$((1024 * 1024)) status=none | sha256sum | cut -d ' ' -f 1)
    actual_boot0_unlocked=$(dd if="$image" bs=1 count="$boot0_unlocked_len" skip=0 status=none | sha256sum | cut -d ' ' -f 1)
    [[ $actual_boot0_unlocked == "$boot0_unlocked_sha" ]] || fail "native host boot0 unlocked checksum mismatch: $actual_boot0_unlocked"
    [[ $actual_boot1 == "$boot1_sha" ]] || fail "native host boot1 checksum mismatch: $actual_boot1"
    [[ $actual_boot0 != "$actual_boot1" ]] || fail 'native boot0 and boot1 are not distinct'
    printf 'CANGYAO_EMMC_NATIVE_USER_IO=verified\nCANGYAO_EMMC_NATIVE_USER_OFFSET=3MiB\nCANGYAO_EMMC_HOST_DUMP_SHA=%s\nCANGYAO_EMMC_EXPECTED_SHA=%s\nCANGYAO_EMMC_BOOT0_UNLOCKED_SHA=%s\nCANGYAO_EMMC_BOOT1_SHA=%s\n' \
        "$host_dump_sha" "$guestwrite_sha" "$actual_boot0_unlocked" "$actual_boot1" >"$run_root/native-verification.env"
    sha256sum "$offline_user_image" "$host_dump" "$run_root/debugfs-dump.log" "$run_root/native-verification.env" >"$run_root/verification.sha256"
fi
sha256sum "$image" "$sd_image" >"$run_root/final-images.sha256"
CANGYAO_EVIDENCE_IDENTITY="emmc-linux-$transport" \
"$script_dir/cangyao-evidence-provenance.sh" \
    "$run_root/positive-write/serial.log" "$qemu_bin" \
    check-cangyao-emmc-linux.sh >/dev/null
printf 'Cangyao Linux %s eMMC verification passed (QEMU only).\nEvidence: %s\n' "$transport SDHCI" "$run_root"
