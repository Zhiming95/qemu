#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
set -euo pipefail

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
qemu_root=$(cd "$script_dir/.." && pwd)
workspace_root=$(cd "$qemu_root/.." && pwd)
qemu_bin=${CANGYAO_QEMU:-"$qemu_root/build/qemu-system-riscv64"}
opensbi_bin=${CANGYAO_OPENSBI:-"$workspace_root/opensbi/build/platform/generic/firmware/fw_dynamic.bin"}
uboot_bin=${CANGYAO_UBOOT:-"$workspace_root/u-boot/build/cangyao-emmc/u-boot.bin"}
kernel_image=${CANGYAO_KERNEL:-"$workspace_root/linux/build/cangyao-p4/arch/riscv/boot/Image"}
base_initrd=${CANGYAO_INITRD:-"$workspace_root/buildroot/build/cangyao-p4/images/rootfs.cpio.gz"}
fixture=${CANGYAO_EMMC_UBOOT_INIT:-"$qemu_root/tests/data/cangyao-emmc-uboot-init"}
evidence_root=${CANGYAO_EMMC_UBOOT_EVIDENCE_DIR:-"$qemu_root/.omo/evidence/cangyao-emmc-deep/uboot"}
case_timeout=${CANGYAO_EMMC_UBOOT_TIMEOUT:-60}
mkemmc=${CANGYAO_MKEMMC:-"$script_dir/mkemmc.sh"}
uboot_kconfig=${CANGYAO_UBOOT_KCONFIG:-"$workspace_root/u-boot/drivers/mmc/Kconfig"}
uboot_driver=${CANGYAO_UBOOT_DRIVER:-"$workspace_root/u-boot/drivers/mmc/zynq_sdhci.c"}
uboot_fragment=${CANGYAO_UBOOT_FRAGMENT:-"$workspace_root/u-boot/configs/cangyao-rv64-emmc.fragment"}

usage()
{
    cat <<'EOF'
Usage: scripts/check-cangyao-emmc-uboot.sh [--help]

Build a fresh private native Cangyao eMMC image, boot OpenSBI -> isolated
U-Boot, validate both boot partitions and authenticated RPMB operations, then
load Linux Image and initrd with U-Boot ext4load and hand off with booti.

The script only accepts paths through environment variables and never opens a
physical block device. Linux and initrd are not passed through QEMU loaders;
they are files in the eMMC user-area ext4 filesystem.
EOF
}

if [[ ${1:-} == --help || ${1:-} == -h ]]; then usage; exit 0; fi
[[ $# -eq 0 ]] || { usage >&2; exit 2; }
[[ $case_timeout =~ ^[1-9][0-9]*$ ]] || {
    printf 'Cangyao U-Boot eMMC verification failed: timeout must be positive: %s\n' "$case_timeout" >&2
    exit 1
}

fail() { printf 'Cangyao U-Boot eMMC verification failed: %s\n' "$*" >&2; exit 1; }
require_file() { [[ -f $1 ]] || fail "$2 does not exist: $1"; }
require_executable() { [[ -x $1 ]] || fail "$2 is not executable: $1"; }
require_regular_path()
{
    [[ $1 != *[[:space:]]* ]] || fail "unsupported whitespace in path: $1"
    [[ $1 != *,* ]] || fail "unsupported comma in path: $1"
    [[ $1 != *\\* ]] || fail "unsupported backslash in path: $1"
    [[ $1 != *\"* ]] || fail "unsupported quote in path: $1"
}

require_file "$qemu_bin" QEMU
require_file "$opensbi_bin" OpenSBI
require_file "$uboot_bin" 'isolated U-Boot'
require_file "$kernel_image" 'Linux Image'
require_file "$base_initrd" 'Buildroot initramfs'
require_file "$fixture" 'U-Boot Linux fixture'
require_file "$mkemmc" mkemmc
require_file "$uboot_kconfig" 'U-Boot MMC Kconfig'
require_file "$uboot_driver" 'U-Boot SDHCI driver'
require_file "$uboot_fragment" 'U-Boot eMMC config fragment'
require_file "$script_dir/check-cangyao-emmc-uboot.sh" 'U-Boot verification script'
require_executable "$qemu_bin" QEMU
require_executable "$mkemmc" mkemmc
for tool in cpio debugfs mkfs.ext4 nc rg sha256sum stat truncate dd cmp gzip; do
    command -v "$tool" >/dev/null 2>&1 || fail "$tool is required"
done
for path in "$qemu_bin" "$opensbi_bin" "$uboot_bin" "$kernel_image" "$base_initrd" "$fixture" "$mkemmc" \
    "$uboot_kconfig" "$uboot_driver" "$uboot_fragment" "$script_dir/check-cangyao-emmc-uboot.sh" "$evidence_root"; do
    require_regular_path "$path"
done

run_id=$(date -u +%Y%m%dT%H%M%SZ)-$$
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
staging=$(mktemp -d "${TMPDIR:-/tmp}/cangyao-emmc-uboot-initramfs.XXXXXX")
socket_root=$(mktemp -d "${TMPDIR:-/tmp}/cangyao-emmc-uboot-sockets.XXXXXX")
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

gzip_log=$run_root/gzip-extract.log
cpio_log=$run_root/cpio-extract.log
set +e
gzip -dc "$base_initrd" 2>"$gzip_log" |
    (cd "$staging" && cpio -idm --quiet --no-absolute-filenames 2>"$cpio_log")
pipeline_status=("${PIPESTATUS[@]}")
set -e
((pipeline_status[0] == 0)) || fail "cannot decompress initramfs; see $gzip_log"
if ((pipeline_status[1] != 0)); then
    expected='cpio: dev/console: Cannot mknod: Operation not permitted'
    ((pipeline_status[1] == 2)) || fail "cannot extract initramfs; see $cpio_log"
    [[ $(wc -l <"$cpio_log") -eq 1 && $(<"$cpio_log") == "$expected" ]] ||
        fail "cannot extract initramfs; see $cpio_log"
fi
install -m 0755 "$fixture" "$staging/init"
[[ -x $staging/bin/sh && -x $staging/bin/mount ]] || fail 'base initramfs lacks shell or mount'
[[ -x $staging/usr/bin/sha256sum || -x $staging/bin/sha256sum ]] || fail 'base initramfs lacks sha256sum'

image=$run_root/emmc.raw
user_image=$run_root/user.ext4
boot0=$run_root/boot0.seed
boot1=$run_root/boot1.seed
rpmb=$run_root/rpmb.seed
initrd_image=$run_root/uboot-initrd.cpio.gz
printf '%*s' 256 '' | tr ' ' '\132' >"$boot0"
printf '%*s' 256 '' | tr ' ' '\245' >"$boot1"
truncate -s 1M "$boot0"; truncate -s 1M "$boot1"; truncate -s 1M "$rpmb"
(cd "$staging" && find . -print0 | cpio --null -o -H newc --owner=0:0 --quiet) |
    gzip -1 >"$initrd_image"
truncate -s 128M "$user_image"
mkfs.ext4 -F -q "$user_image" >"$run_root/mkfs.log" 2>&1
debugfs -w -R "write $kernel_image Image" "$user_image" >"$run_root/debugfs-image.log" 2>&1 ||
    fail 'debugfs could not add Linux Image'
debugfs -w -R "write $initrd_image initrd" "$user_image" >"$run_root/debugfs-initrd.log" 2>&1 ||
    fail 'debugfs could not add initramfs'

"$mkemmc" -b "$boot0:1M" -B "$boot1" -r "$rpmb:1M" \
    "$user_image:128M" "$image" >"$run_root/mkemmc.log"
cmp <(dd if="$image" bs=1 count=256 skip=0 status=none) <(dd if="$boot0" bs=1 count=256 status=none)
cmp <(dd if="$image" bs=1 count=256 skip=$((1024 * 1024)) status=none) <(dd if="$boot1" bs=1 count=256 status=none)

kernel_sha=$(sha256sum "$kernel_image" | cut -d ' ' -f 1)
initrd_sha=$(sha256sum "$initrd_image" | cut -d ' ' -f 1)
initrd_hex=$(stat -c %s "$initrd_image" | xargs printf '%x')
sha256sum "$qemu_bin" "$opensbi_bin" "$uboot_bin" "$kernel_image" "$base_initrd" \
    "$fixture" "$mkemmc" "$uboot_kconfig" "$uboot_driver" "$uboot_fragment" \
    "$script_dir/check-cangyao-emmc-uboot.sh" "$initrd_image" "$boot0" "$boot1" \
    "$qemu_root/hw/sd/sd.c" "$rpmb" "$user_image" "$profile_env" "$qemu_provenance" \
    "$run_root/qemu-worktree.status" "$run_root/qemu-worktree.diff" \
        >"$run_root/artifacts.sha256"

serial_socket=$socket_root/serial.sock
qmp_socket=$socket_root/qmp.sock
serial_fifo=$socket_root/serial.in
qmp_fifo=$socket_root/qmp.in
serial_log=$run_root/serial.log
qmp_log=$run_root/qmp.log
qemu_log=$run_root/qemu.log
rpmb_trace_log=$run_root/rpmb-trace.log
rpmb_trace_events=$run_root/rpmb-trace.events
rpmb_multiframe_requested=0
printf '%s\n' sdcard_set_block_count sdcard_normal_command sdcard_rpmb_read_block >"$rpmb_trace_events"
mkfifo "$serial_fifo" "$qmp_fifo"
qemu_args=(
    "$qemu_bin" -machine "cangyao-rv64,emmc=on" -m 4G -nographic -monitor none
    -d guest_errors
    -trace "events=$rpmb_trace_events,file=$rpmb_trace_log"
    -serial "unix:$serial_socket,server=on,wait=off"
    -qmp "unix:$qmp_socket,server=on,wait=off"
    -bios "$opensbi_bin" -kernel "$uboot_bin"
    -drive "if=sd,index=0,file=$image,format=raw"
)
"${qemu_args[@]}" >"$qemu_log" 2>&1 &
qemu_pid=$!
active_pids+=("$qemu_pid")
for _ in $(seq 1 200); do [[ -S $serial_socket && -S $qmp_socket ]] && break; sleep 0.1; done
[[ -S $serial_socket && -S $qmp_socket ]] || fail 'QEMU did not create serial/QMP sockets'
nc -U "$serial_socket" <"$serial_fifo" >"$serial_log" 2>&1 &
serial_pid=$!
active_pids+=("$serial_pid")
nc -U "$qmp_socket" <"$qmp_fifo" >"$qmp_log" 2>&1 &
qmp_pid=$!
active_pids+=("$qmp_pid")
exec {serial_fd}<>"$serial_fifo"
exec {qmp_fd}<>"$qmp_fifo"

wait_for()
{
    local pattern=$1 deadline=$((SECONDS + case_timeout))
    while ((SECONDS < deadline)); do
        rg -q -- "$pattern" "$serial_log" 2>/dev/null && return 0
        sleep 0.1
    done
    tail -100 "$serial_log" >&2 || true
    fail "timed out waiting for serial marker: $pattern"
}
wait_for_guest_ready()
{
    local deadline=$((SECONDS + case_timeout))
    while ((SECONDS < deadline)); do
        if rg -q '^CANGYAO_EMMC_UBOOT_FAIL=' "$serial_log" 2>/dev/null; then
            tail -100 "$serial_log" >&2 || true
            fail 'guest fixture reported a failure marker'
        fi
        rg -q '^CANGYAO_EMMC_UBOOT_READY=1\r?$' "$serial_log" 2>/dev/null && return 0
        sleep 0.1
    done
    tail -100 "$serial_log" >&2 || true
    fail 'timed out waiting for serial marker: ^CANGYAO_EMMC_UBOOT_READY=1\\r?$'
}
send() { printf '%s\n' "$1" >&"$serial_fd"; }
send_raw() { printf '%s' "$1" >&"$serial_fd"; }
step()
{
    local command=$1 marker=$2 offset response
    offset=$(wc -c <"$serial_log")
    send "if $command; then echo ${marker}=1; else echo ${marker}=0; fi"
    wait_for "^${marker}=1\r?$"
    response=$(tail -c +$((offset + 1)) "$serial_log")
    step_response=$response
}
step_fail()
{
    local command=$1 marker=$2 offset response
    offset=$(wc -c <"$serial_log")
    send "if $command; then echo ${marker}=0; else echo ${marker}=1; fi"
    wait_for "^${marker}=1\r?$"
    response=$(tail -c +$((offset + 1)) "$serial_log")
    step_response=$response
}
rpmb_read_fail()
{
    local args=$1 marker=$2 error=$3
    step 'mw.b 0xa0003a00 69 200 && mw.b 0xa0003c00 69 200' "${marker}_SEED"
    step_fail "mmc rpmb read 0xa0003a00 $args" "$marker"
    rg -q "$error" <<<"$step_response" ||
        fail "$marker returned the wrong RPMB error"
    step 'cmp.b 0xa0003a00 0xa0003c00 200' "${marker}_INTACT"
}
qmp_wait()
{
    local id=$1 deadline=$((SECONDS + case_timeout))
    while ((SECONDS < deadline)); do
        rg -q -- "\"id\"[[:space:]]*:[[:space:]]*\"$id\"" "$qmp_log" && return 0
        sleep 0.1
    done
    fail "QMP response timeout for $id"
}
qmp_send()
{
    local id=$1 request=$2
    printf '%s\n' "$request" >&"$qmp_fd"
    qmp_wait "$id"
}

printf '%s\n' '{"execute":"qmp_capabilities"}' >&"$qmp_fd"
sleep 1
printf '\n' >&"$serial_fd"
sleep 2
step 'mmc list' CANGYAO_UBOOT_MMC_LIST
[[ $step_response =~ mmc@fe2b0000:[[:space:]]*([0-9]+) ]] || fail 'U-Boot mmc list did not expose SDHCI0'
mmc_dev=${BASH_REMATCH[1]}
step "mmc dev $mmc_dev" CANGYAO_UBOOT_MMC_DEV
step 'mmc info' CANGYAO_UBOOT_MMC_INFO
rg -q 'MMC version|eMMC' "$serial_log" || fail 'U-Boot did not identify an eMMC card'

step "mw.b 0xa0000000 5a 100 && mmc dev $mmc_dev 1 && mmc read 0xa0001000 0 1 && cmp.b 0xa0000000 0xa0001000 100" CANGYAO_UBOOT_BOOT1
step "mw.b 0xa0000000 a5 100 && mmc dev $mmc_dev 2 && mmc read 0xa0001000 0 1 && cmp.b 0xa0000000 0xa0001000 100" CANGYAO_UBOOT_BOOT2
step "mw.b 0xa0003400 a5 200 && mw.b 0xa0003400 3c 100 && mmc dev $mmc_dev 2 && mmc write 0xa0003400 7ff 1" CANGYAO_UBOOT_BOOT1_WRITE
step "mmc read 0xa0003500 7ff 1 && cmp.b 0xa0003400 0xa0003500 100" CANGYAO_UBOOT_BOOT1_WRITE_READBACK
step "mw.b 0xa0003400 a5 200 && mmc write 0xa0003400 7ff 1 && mmc read 0xa0003500 7ff 1 && cmp.b 0xa0003400 0xa0003500 200" CANGYAO_UBOOT_BOOT1_RESTORE
step "mw.b 0xa0003000 5a 100 && mmc dev $mmc_dev 1 && mmc write 0xa0003000 7ff 1" CANGYAO_UBOOT_BOOT_ERASE_SENTINEL
step "mmc read 0xa0003100 7ff 1 && cmp.b 0xa0003000 0xa0003100 100" CANGYAO_UBOOT_BOOT_ERASE_SENTINEL_WRITE
step "mmc dev $mmc_dev 1 && mmc erase 7ff 1" CANGYAO_UBOOT_BOOT_ERASE_FINAL
step "mw.b 0xa0003000 ff 100 && mmc read 0xa0003100 7ff 1 && cmp.b 0xa0003000 0xa0003100 100" CANGYAO_UBOOT_BOOT_ERASE_FINAL_ERASED
step "mw.b 0xa0003000 5a 100 && mmc write 0xa0003000 7ff 1 && mmc read 0xa0003100 7ff 1 && cmp.b 0xa0003000 0xa0003100 100" CANGYAO_UBOOT_BOOT_ERASE_SENTINEL_RESTORED
step "mmc dev $mmc_dev 1 && mmc erase 7ff 2" CANGYAO_UBOOT_BOOT_ERASE_BOUNDARY
if ! rg -q 'OUT_OF_RANGE' "$qemu_log" && ! rg -q 'OUT_OF_RANGE' "$rpmb_trace_log"; then
    fail 'cross-partition erase did not log OUT_OF_RANGE'
fi
step "mmc read 0xa0003100 7ff 1 && cmp.b 0xa0003000 0xa0003100 100" CANGYAO_UBOOT_BOOT_ERASE_BOOT0_INTACT
step "mmc dev $mmc_dev 2 && mmc read 0xa0003100 0 1 && cmp.b 0xa0000000 0xa0003100 100" CANGYAO_UBOOT_BOOT_ERASE_BOOT1_INTACT
step "mmc dev $mmc_dev 0" CANGYAO_UBOOT_USER

step_fail 'mw.b 0xa0002000 11 20 && mw.b 0xa0002100 22 20 && mw.b 0xa0002200 5a 100 && mmc rpmb counter' CANGYAO_UBOOT_RPMB_NO_KEY
rg -q 'Authentication key not yet programmed' <<<"$step_response" || fail 'RPMB no-key counter was not rejected'
rpmb_read_fail '0 2' CANGYAO_UBOOT_RPMB_MULTIFRAME_NO_KEY \
    'Authentication key not yet programmed'
send_rpmb_key()
{
    local key=$1 offset=$(( $(wc -c <"$serial_log") + 1 )) deadline=$((SECONDS + case_timeout))
    send "if mmc rpmb key $key; then echo CANGYAO_UBOOT_RPMB_KEY_RESULT=1; else echo CANGYAO_UBOOT_RPMB_KEY_RESULT=0; fi"
    while ((SECONDS < deadline)); do
        if tail -c +"$offset" "$serial_log" | rg -q 'Really perform the key programming\?'; then
            send_raw $'y\r'
            break
        fi
        sleep 0.1
    done
    ((SECONDS < deadline)) || fail 'timed out waiting for RPMB key confirmation prompt'
    while ((SECONDS < deadline)); do
        if tail -c +"$offset" "$serial_log" | rg -q '^CANGYAO_UBOOT_RPMB_KEY_RESULT=[01]\r?$'; then
            step_response=$(tail -c +"$offset" "$serial_log")
            return 0
        fi
        sleep 0.1
    done
    fail 'timed out waiting for RPMB key command completion'
}
send_rpmb_key 0xa0002000
rg -q '^CANGYAO_UBOOT_RPMB_KEY_RESULT=1\r?$' <<<"$step_response" || fail 'RPMB key programming failed'
step 'echo RPMB_KEY_DONE' CANGYAO_UBOOT_RPMB_KEY
step 'mmc rpmb counter' CANGYAO_UBOOT_RPMB_COUNTER_KEY
rg -q '^RPMB Write counter= 0\r?$' <<<"$step_response" || fail 'RPMB counter changed while programming key'
step 'mmc rpmb write 0xa0002200 0 1 0xa0002000' CANGYAO_UBOOT_RPMB_WRITE
step 'mmc rpmb read 0xa0002400 0 1 0xa0002000 && cmp.b 0xa0002200 0xa0002400 100' CANGYAO_UBOOT_RPMB_ROUNDTRIP
rg -q 'Total of 256 byte\(s\) were the same' <<<"$step_response" || fail 'RPMB authenticated roundtrip cmp.b failed'
step 'mmc rpmb read 0xa0003600 0 2 0xa0002000 && cmp.b 0xa0002200 0xa0003600 100 && mw.b 0xa0003800 0 100 && cmp.b 0xa0003800 0xa0003700 100' CANGYAO_UBOOT_RPMB_MULTIFRAME
rg -q 'Total of 256 byte\(s\) were the same' <<<"$step_response" || fail 'RPMB multi-frame readback cmp.b failed'
rpmb_read_command='mw.b 0xa0003600 69 200'
rpmb_read_command+=' && mmc rpmb read 0xa0003600 0 2'
rpmb_read_command+=' && cmp.b 0xa0002200 0xa0003600 100'
rpmb_read_command+=' && cmp.b 0xa0003800 0xa0003700 100'
step "$rpmb_read_command" CANGYAO_UBOOT_RPMB_MULTIFRAME_UNKEYED
rpmb_multiframe_requested=1
step 'mmc rpmb counter' CANGYAO_UBOOT_RPMB_COUNTER_WRITE
rg -q '^RPMB Write counter= 1\r?$' <<<"$step_response" || fail 'RPMB counter did not advance to one'
step_fail 'mmc rpmb read 0xa0002400 0 1 0xa0002100' CANGYAO_UBOOT_RPMB_BAD_KEY
rg -q 'MAC error|Authentication failure' <<<"$step_response" || fail 'RPMB wrong-key read was not rejected'
step_fail 'mw.b 0xa0002600 33 20 && mmc rpmb write 0xa0002600 1 1 0xa0002100' CANGYAO_UBOOT_RPMB_BAD_KEY_WRITE
rg -q 'Authentication failure' <<<"$step_response" || fail 'RPMB wrong-key write was not rejected'
step_fail 'mw.b 0xa0002800 44 20 && mmc rpmb write 0xa0002800 0 1 0xa0002000 0' CANGYAO_UBOOT_RPMB_STALE_COUNTER
rg -q 'Counter failure' <<<"$step_response" || fail 'RPMB stale-counter write was not rejected'
step_fail 'mw.b 0xa0002a00 55 20 && mmc rpmb write 0xa0002a00 1000 1 0xa0002000' CANGYAO_UBOOT_RPMB_OOB_WRITE
rg -q 'Address failure' <<<"$step_response" || fail 'RPMB out-of-range write was not rejected'
step_fail 'mmc rpmb read 0xa0002c00 1000 1 0xa0002000' CANGYAO_UBOOT_RPMB_OOB_READ
rg -q 'Address failure|Read failure' <<<"$step_response" || fail 'RPMB out-of-range read was not rejected'
rpmb_read_fail '1000 2' CANGYAO_UBOOT_RPMB_MULTIFRAME_OOB_UNKEYED \
    'Address failure|Read failure'
rpmb_read_fail '1000 2 0xa0002000' \
    CANGYAO_UBOOT_RPMB_MULTIFRAME_OOB_KEYED 'Address failure|Read failure'
rpmb_read_fail 'fff 2' CANGYAO_UBOOT_RPMB_MULTIFRAME_CROSS_UNKEYED \
    'Address failure|Read failure'
rpmb_read_fail 'fff 2 0xa0002000' \
    CANGYAO_UBOOT_RPMB_MULTIFRAME_CROSS_KEYED 'Address failure|Read failure'
rpmb_read_fail '0 2 0xa0002100' CANGYAO_UBOOT_RPMB_MULTIFRAME_BAD_KEY \
    'MAC error|Authentication failure'
step 'mmc rpmb counter' CANGYAO_UBOOT_RPMB_COUNTER_AFTER_NEG
rg -q '^RPMB Write counter= 1\r?$' <<<"$step_response" || fail 'RPMB counter changed after rejected writes'
step 'mmc rpmb read 0xa0002400 0 1 0xa0002000 && cmp.b 0xa0002200 0xa0002400 100' CANGYAO_UBOOT_RPMB_DATA_AFTER_NEG
rg -q 'Total of 256 byte\(s\) were the same' <<<"$step_response" || fail 'RPMB data changed after rejected writes'
step 'mw.b 0xa0002e00 0 100 && mmc rpmb read 0xa0002d00 1 1 0xa0002000 && cmp.b 0xa0002e00 0xa0002d00 100' CANGYAO_UBOOT_RPMB_BLK1_UNCHANGED
rg -q 'Total of 256 byte\(s\) were the same' <<<"$step_response" || fail 'RPMB block 1 changed after rejected writes'
step 'echo RPMB_NEG_DONE' CANGYAO_UBOOT_RPMB_NEG
step "mmc dev $mmc_dev 3" CANGYAO_UBOOT_RPMB_RAW_SELECT
step_fail 'mw.b 0xa0003000 00 100 && mmc read 0xa0003000 0 1' CANGYAO_UBOOT_RPMB_RAW_READ
step_fail 'mw.b 0xa0003200 aa 100 && mmc write 0xa0003200 0 1' CANGYAO_UBOOT_RPMB_RAW_WRITE
step_fail 'mmc erase 0 1' CANGYAO_UBOOT_RPMB_RAW_ERASE
if ! rg -q 'eMMC RPMB: unauthenticated CMD35 rejected' "$qemu_log" "$rpmb_trace_log"; then
    fail 'RPMB raw erase did not produce the unauthenticated erase rejection'
fi
step 'mmc rpmb counter' CANGYAO_UBOOT_RPMB_RAW_COUNTER
rg -q '^RPMB Write counter= 1\r?$' <<<"$step_response" || fail 'RPMB counter changed after raw access'
step 'mmc rpmb read 0xa0002400 0 1 0xa0002000 && cmp.b 0xa0002200 0xa0002400 100' CANGYAO_UBOOT_RPMB_RAW_DATA
rg -q 'Total of 256 byte\(s\) were the same' <<<"$step_response" || fail 'RPMB data changed after raw access'
step "mmc dev $mmc_dev 0" CANGYAO_UBOOT_RPMB_RAW_RESTORE
send_rpmb_key 0xa0002100
rg -q 'ERROR - Key already programmed' <<<"$step_response" || fail 'RPMB key reprogramming was not rejected'
rg -q '^CANGYAO_UBOOT_RPMB_KEY_RESULT=0\r?$' <<<"$step_response" || fail 'RPMB key reprogram command unexpectedly succeeded'
step 'echo RPMB_REPROGRAM_DONE' CANGYAO_UBOOT_RPMB_REPROGRAM
step 'mmc rpmb counter' CANGYAO_UBOOT_RPMB_COUNTER_FINAL
rg -q '^RPMB Write counter= 1\r?$' <<<"$step_response" || fail 'RPMB counter changed after rejected operations'
step 'mmc rpmb read 0xa0002400 0 1 0xa0002000 && cmp.b 0xa0002200 0xa0002400 100' CANGYAO_UBOOT_RPMB_INTACT

step "mmc dev $mmc_dev 0 && ext4load mmc $mmc_dev:0 0x90400000 /Image" CANGYAO_UBOOT_LOAD_IMAGE
step "ext4load mmc $mmc_dev:0 0x92200000 /initrd" CANGYAO_UBOOT_LOAD_INITRD
(( $(rg -c 'bytes read' "$serial_log") >= 2 )) || fail 'U-Boot ext4load did not read both Linux files'
send "setenv bootargs earlycon=uart8250,mmio,0xfd890000,115200n8 keep_bootcon console=ttyS0,115200 cangyao_emmc_uboot=1 cangyao_emmc_image_sha=$kernel_sha cangyao_emmc_initrd_sha=$initrd_sha"
send "booti 0x90400000 0x92200000:0x$initrd_hex \${fdtcontroladdr}"
wait_for '^CANGYAO_EMMC_UBOOT_LINUX=1\r?$'
wait_for_guest_ready
qmp_send uboot-emmc-quit '{"execute":"quit","id":"uboot-emmc-quit"}'
[[ $(rg '"id"[[:space:]]*:[[:space:]]*"uboot-emmc-quit"' "$qmp_log" | tail -n 1) == *'"return"'* ]] ||
    fail 'QMP quit was rejected'
for _ in $(seq 1 100); do kill -0 "$qemu_pid" 2>/dev/null || break; sleep 0.1; done
kill -0 "$qemu_pid" 2>/dev/null && fail 'QEMU did not exit after QMP quit'
wait "$qemu_pid" || fail 'QEMU exited unsuccessfully'
if ((rpmb_multiframe_requested)) && ! awk '
    /sdcard_set_block_count block cnt 0x2/ { candidate = 1; frames = 0; next }
    /sdcard_set_block_count/ { candidate = 0; frames = 0; next }
    candidate && /sdcard_rpmb_read_block resp 0x400 .* result 0x0$/ {
        frames++
        if (frames >= 2) found = 1
    }
    END { exit !found }
' "$rpmb_trace_log"; then
    fail 'RPMB multi-frame read did not issue CMD23=2 followed by two RPMB frames'
fi
sha256sum "$serial_log" "$qmp_log" "$qemu_log" "$rpmb_trace_log" >"$run_root/logs.sha256"
sha256sum "$image" >"$run_root/final-image.sha256"
CANGYAO_EVIDENCE_IDENTITY=emmc-uboot \
    "$script_dir/cangyao-evidence-provenance.sh" \
    "$serial_log" "$qemu_bin" check-cangyao-emmc-uboot.sh >/dev/null
printf 'Cangyao native SDHCI U-Boot eMMC/RPMB verification passed (QEMU only).\nEvidence: %s\n' "$run_root"
