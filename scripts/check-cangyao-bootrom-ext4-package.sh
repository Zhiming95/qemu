#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
set -euo pipefail

fail()
{
    printf 'BootROM ext4 package acceptance failed: %s\n' "$*" >&2
    exit 1
}

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
package_root=$(cd "$script_dir/.." && pwd -P)
qemu=$package_root/bin/qemu-system-riscv64
rom=$package_root/firmware/bootrom/bootrom.bin
boot0=$package_root/firmware/bootrom/boot0.bin
sealed_media=$package_root/images/cangyao-bootrom-emmc.raw
kernel=$package_root/images/linux/Image
rootfs=$package_root/images/rootfs.ext4
boot_config=$package_root/tests/data/cangyao-bsp-disk-extlinux.conf
guest_check=$package_root/tests/data/cangyao-bsp-lifecycle-check
mkemmc=$script_dir/mkemmc.sh
layout=$package_root/provenance/bootrom-media-layout.tsv
evidence_dir=${CANGYAO_BOOTROM_EXT4_EVIDENCE_DIR:-}
positive_timeout=300
negative_timeout=120

for tool in awk cmp cp dd debugfs find mkfifo mkfs.ext4 mktemp nc rg rm \
    rmdir sha256sum sfdisk sleep stat tail timeout truncate; do
    command -v "$tool" >/dev/null 2>&1 ||
        fail "required host tool is missing: $tool"
done
for path in "$qemu" "$rom" "$boot0" "$sealed_media" "$kernel" \
    "$rootfs" "$boot_config" "$guest_check" "$mkemmc" "$layout"; do
    [[ -f $path && -r $path ]] || fail "packaged input is missing: $path"
done
[[ -x $qemu && -x $mkemmc ]] ||
    fail 'packaged QEMU launcher or eMMC image builder is not executable'
[[ $(stat -c %s "$rom") == 16384 ]] || fail 'packaged ROM is not 16 KiB'
[[ $(stat -c %s "$boot0") == 2097152 ]] ||
    fail 'packaged boot0 is not 2 MiB'
[[ $(stat -c %s "$rootfs") == 134217728 ]] ||
    fail 'packaged rootfs.ext4 is not 128 MiB'
for path in "$package_root" "$qemu" "$rom" "$boot0" "$kernel" \
    "$rootfs" "$boot_config" "$guest_check" "$mkemmc"; do
    case $path in *[[:space:]]*|*','*|*'"'*|*$'\\'*)
        fail "unsupported package path: $path"
        ;;
    esac
done

if [[ -z $evidence_dir ]]; then
    evidence_dir=$(mktemp -d "${TMPDIR:-/tmp}/cangyao-bootrom-ext4-evidence.XXXXXX")
else
    [[ $evidence_dir == /* ]] || evidence_dir=$PWD/$evidence_dir
    [[ ! -e $evidence_dir && ! -L $evidence_dir ]] ||
        fail "evidence directory already exists: $evidence_dir"
    mkdir -p "$evidence_dir"
fi
evidence_dir=$(cd "$evidence_dir" && pwd -P)
case $evidence_dir in
    "$package_root"|"$package_root"/*)
        fail 'acceptance evidence must be outside the package tree'
        ;;
esac
for path in "$evidence_dir" "${TMPDIR:-/tmp}"; do
    case $path in *[[:space:]]*|*','*|*'"'*|*$'\\'*)
        fail "unsupported runtime path: $path"
        ;;
    esac
done
run_dir=$evidence_dir/bootrom-ext4-root
mkdir "$run_dir"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/cangyao-bootrom-ext4-run.XXXXXX")
socket_dir=$tmp/sockets
mkdir "$socket_dir"

qemu_pid=
qmp_pid=
virtio_pid=
handshake_pid=
serial_fd=
qmp_fd=
virtio_fd=

stop_process()
{
    local pid=$1 attempt
    [[ -n $pid ]] || return 0
    if kill -0 "$pid" 2>/dev/null; then
        kill "$pid" 2>/dev/null || true
        for ((attempt = 0; attempt < 50; attempt++)); do
            kill -0 "$pid" 2>/dev/null || break
            sleep 0.1
        done
        if kill -0 "$pid" 2>/dev/null; then
            kill -KILL "$pid" 2>/dev/null || true
        fi
    fi
    wait "$pid" 2>/dev/null || true
}

close_cycle_fds()
{
    if [[ -n $serial_fd ]]; then
        exec {serial_fd}>&-
        serial_fd=
    fi
    if [[ -n $qmp_fd ]]; then
        exec {qmp_fd}>&-
        qmp_fd=
    fi
    if [[ -n $virtio_fd ]]; then
        exec {virtio_fd}>&-
        virtio_fd=
    fi
    exec 8>&- || true
}

stop_cycle_helpers()
{
    stop_process "$handshake_pid"
    stop_process "$qmp_pid"
    stop_process "$virtio_pid"
    handshake_pid=
    qmp_pid=
    virtio_pid=
    close_cycle_fds
}

cleanup()
{
    stop_process "$qemu_pid"
    qemu_pid=
    stop_cycle_helpers
    rm -rf -- "$tmp"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

(cd "$package_root" && sha256sum -c provenance/bootrom-inputs.sha256) \
    >"$run_dir/package-inputs.initial.log" ||
    fail 'packaged BootROM inputs failed their manifest'
sealed_media_sha=$(sha256sum "$sealed_media" | awk '{print $1}')

layout_field()
{
    awk -F '\t' -v region="$1" -v column="$2" \
        '$1 == region { print $column; found = 1 } END { if (!found) exit 1 }' \
        "$layout"
}

boot0_offset=$(layout_field boot0 2) || fail 'boot0 layout record missing'
boot0_bytes=$(layout_field boot0 3) || fail 'boot0 size record missing'
boot1_offset=$(layout_field boot1 2) || fail 'boot1 layout record missing'
boot1_bytes=$(layout_field boot1 3) || fail 'boot1 size record missing'
rpmb_offset=$(layout_field rpmb 2) || fail 'RPMB layout record missing'
rpmb_bytes=$(layout_field rpmb 3) || fail 'RPMB size record missing'
user_offset=$(layout_field user 2) || fail 'user-area layout record missing'
[[ $boot0_offset == 0 && $boot0_bytes == 2097152 &&
   $boot1_offset == "$boot0_bytes" && $boot1_bytes == "$boot0_bytes" &&
   $rpmb_offset == $((boot1_offset + boot1_bytes)) && $rpmb_bytes == 1048576 &&
   $user_offset == $((rpmb_offset + rpmb_bytes)) ]] ||
    fail 'BootROM eMMC partition geometry differs from its packaged layout contract'
[[ $(stat -c %s "$boot0") == "$boot0_bytes" ]] ||
    fail 'boot0 file size differs from its packaged layout record'

# Match the existing --disk-root harness: a 1 MiB first-sector gap, a 64 MiB
# ext4 boot partition, and root partition 2 immediately following it. Derive
# root partition length from the packaged rootfs.ext4 artifact. The user area
# is rounded to the next power of two required by scripts/mkemmc.sh.
first_partition_sector=2048
boot_partition_sectors=131072
root_partition_sector=$((first_partition_sector + boot_partition_sectors))
root_partition_bytes=$(stat -c %s "$rootfs")
((root_partition_bytes % 512 == 0)) || fail 'rootfs.ext4 size is not sector aligned'
root_partition_sectors=$((root_partition_bytes / 512))
minimum_user_sectors=$((root_partition_sector + root_partition_sectors))
user_sectors=1
while ((user_sectors < minimum_user_sectors)); do
    user_sectors=$((user_sectors * 2))
done
boot_partition_bytes=$((boot_partition_sectors * 512))
user_bytes=$((user_sectors * 512))
root_offset_bytes=$((user_offset + root_partition_sector * 512))
root_offset_sectors=$((root_offset_bytes / 512))

printf 'rootfs_bytes=%s\n' "$root_partition_bytes" >"$run_dir/layout.env"
printf 'boot_partition_start_sector=%s\n' "$first_partition_sector" \
    >>"$run_dir/layout.env"
printf 'boot_partition_sectors=%s\n' "$boot_partition_sectors" \
    >>"$run_dir/layout.env"
printf 'root_partition_start_sector=%s\n' "$root_partition_sector" \
    >>"$run_dir/layout.env"
printf 'root_partition_sectors=%s\n' "$root_partition_sectors" \
    >>"$run_dir/layout.env"
printf 'user_area_bytes=%s\n' "$user_bytes" >>"$run_dir/layout.env"
printf 'eMMC_user_offset_bytes=%s\n' "$user_offset" >>"$run_dir/layout.env"
printf 'rootfs_absolute_offset_bytes=%s\n' "$root_offset_bytes" \
    >>"$run_dir/layout.env"

boot_files=$run_dir/boot-files
mkdir -p "$boot_files/extlinux"
cp "$kernel" "$boot_files/Image"
cp "$boot_config" "$boot_files/extlinux/extlinux.conf"
boot_partition=$run_dir/boot-partition.ext4
truncate -s "$boot_partition_bytes" "$boot_partition"
mkfs.ext4 -F -q -d "$boot_files" "$boot_partition" \
    >"$run_dir/boot-partition-mkfs.log" 2>&1 ||
    fail 'could not create the package-only ext4 boot partition'
disk_boot_config=$run_dir/disk-extlinux.conf
debugfs -R "dump /extlinux/extlinux.conf $disk_boot_config" "$boot_partition" \
    >"$run_dir/disk-extlinux-extract.log" 2>&1 ||
    fail 'could not read extlinux.conf back from the package-only boot partition'
cmp "$boot_config" "$disk_boot_config" ||
    fail 'boot-partition extlinux.conf differs from the packaged disk configuration'
disk_init_path=$(awk '
    $1 == "APPEND" {
        for (i = 2; i <= NF; i++) {
            if ($i ~ /^init=/) {
                init_count++
                init_path = substr($i, 6)
            }
        }
    }
    END {
        if (init_count != 1 || init_path == "") exit 1
        print init_path
    }
' "$disk_boot_config") ||
    fail 'boot-partition extlinux.conf must contain exactly one nonempty init= option'
[[ $disk_init_path == /init ]] ||
    fail "boot-partition init path is $disk_init_path, expected /init for lifecycle checks"

rootfs_with_check=$run_dir/rootfs-with-lifecycle-check.ext4
cp --sparse=always "$rootfs" "$rootfs_with_check"
debugfs -w -R "write $guest_check /cangyao-bsp-lifecycle-check" \
    "$rootfs_with_check" >"$run_dir/rootfs-lifecycle-install.log" 2>&1 ||
    fail 'could not install the lifecycle check in a private rootfs copy'
debugfs -R "dump /cangyao-bsp-lifecycle-check $run_dir/lifecycle-check.copy" \
    "$rootfs_with_check" >>"$run_dir/rootfs-lifecycle-install.log" 2>&1 ||
    fail 'could not verify the lifecycle check copied into the private rootfs'
cmp "$guest_check" "$run_dir/lifecycle-check.copy" ||
    fail 'private rootfs lifecycle check differs from the packaged script'

make_user_area()
{
    local name=$1 include_root=$2
    local user_area=$run_dir/$name-user-area.raw
    local media=$run_dir/$name-emmc.raw
    local label_id=0xcab00001

    truncate -s "$user_bytes" "$user_area"
    printf 'label: dos\nlabel-id: %s\nstart=%s, size=%s, type=83, bootable\nstart=%s, size=%s, type=83\n' \
        "$label_id" "$first_partition_sector" "$boot_partition_sectors" \
        "$root_partition_sector" "$root_partition_sectors" |
        sfdisk "$user_area" >"$run_dir/$name-partition.log" 2>&1 ||
        fail "$name user-area partition table creation failed"
    dd if="$boot_partition" of="$user_area" bs=512 \
        seek="$first_partition_sector" count="$boot_partition_sectors" \
        conv=notrunc status=none
    if [[ $include_root == yes ]]; then
        dd if="$rootfs_with_check" of="$user_area" bs=512 \
            seek="$root_partition_sector" conv=notrunc status=none
    fi
    "$mkemmc" -b "$boot0:$boot0_bytes" -r "/dev/zero:$rpmb_bytes" \
        "$user_area:$user_bytes" "$media" >"$run_dir/$name-mkemmc.log" ||
        fail "$name eMMC fixture assembly failed"
    [[ $(stat -c %s "$media") == $((user_offset + user_bytes)) ]] ||
        fail "$name eMMC fixture has an unexpected size"
}

make_user_area ext4-root yes
make_user_area missing-root no
positive_media=$run_dir/ext4-root-emmc.raw
missing_root_media=$run_dir/missing-root-emmc.raw
sha256sum "$positive_media" "$missing_root_media" \
    >"$run_dir/media.initial.sha256"

count_log_regex_lines()
{
    local log=$1 pattern=$2 count result
    [[ -f $log && -r $log ]] || fail "wait log is missing or unreadable: $log"
    if count=$(rg -c -- "$pattern" "$log"); then
        :
    else
        result=$?
        if ((result == 1)); then
            count=0
        else
            fail "could not scan wait log $log (rg exit $result)"
        fi
    fi
    [[ $count =~ ^[0-9]+$ ]] ||
        fail "rg returned an invalid match count for $log: $count"
    printf '%s\n' "$count"
}

wait_for_regex_count()
{
    local log=$1 pattern=$2 wanted=$3 seconds=$4 deadline count
    [[ $wanted =~ ^[1-9][0-9]*$ && $seconds =~ ^[1-9][0-9]*$ ]] ||
        fail 'invalid regex wait count or timeout'
    deadline=$((SECONDS + seconds))
    while :; do
        count=$(count_log_regex_lines "$log" "$pattern")
        ((count >= wanted)) && return 0
        ((SECONDS < deadline)) || break
        sleep 0.1
    done
    fail "timed out waiting for $wanted occurrence(s) of /$pattern/ in $log"
}

wait_for_new_regex_count()
{
    local log=$1 pattern=$2 baseline=$3 seconds=$4 deadline count
    [[ $baseline =~ ^[0-9]+$ && $seconds =~ ^[1-9][0-9]*$ ]] ||
        fail 'invalid regex baseline or timeout'
    deadline=$((SECONDS + seconds))
    while :; do
        count=$(count_log_regex_lines "$log" "$pattern")
        ((count > baseline)) && return 0
        ((SECONDS < deadline)) || break
        sleep 0.1
    done
    fail "timed out waiting for a new line matching /$pattern/ in $log"
}

initialize_cycle_logs()
{
    local name=$1
    : >"$run_dir/$name.console.log"
    : >"$run_dir/$name.qmp.log"
    : >"$run_dir/$name.qemu.log"
    : >"$run_dir/$name.virtio-rx.log"
}

start_guest()
{
    local name=$1 media=$2 console_log qmp_log qemu_log
    local qmp_sock virtio_sock attempt device
    local -a args
    console_log=$run_dir/$name.console.log
    qmp_log=$run_dir/$name.qmp.log
    qemu_log=$run_dir/$name.qemu.log
    local serial_in=$tmp/$name.serial.in
    local qmp_in=$tmp/$name.qmp.in
    local virtio_in=$tmp/$name.virtio.in
    qmp_sock=$socket_dir/$name.qmp.sock
    virtio_sock=$socket_dir/$name.virtio.sock

    initialize_cycle_logs "$name"
    mkfifo "$serial_in" "$qmp_in" "$virtio_in"
    exec {serial_fd}<>"$serial_in"
    exec {qmp_fd}<>"$qmp_in"
    exec {virtio_fd}<>"$virtio_in"
    exec 8>&- || true
    exec 8>&"$virtio_fd"
    for device in dwc2 nvme ufs; do
        truncate -s 16M "$run_dir/$name-$device.raw"
    done
    : >"$run_dir/$name-audio.wav"
    nc -lU "$virtio_sock" <"$virtio_in" >"$run_dir/$name.virtio-rx.log" 2>&1 &
    virtio_pid=$!
    for ((attempt = 0; attempt < 200; attempt++)); do
        [[ -S $virtio_sock ]] && break
        kill -0 "$virtio_pid" 2>/dev/null ||
            fail "$name virtio-serial listener exited before readiness"
        sleep 0.05
    done
    [[ -S $virtio_sock ]] || fail "$name virtio-serial listener is not ready"

    args=(
        -machine "cangyao-rv64,emmc=on,bootrom=$rom"
        -m 128M -smp 11 -display none -monitor none -serial stdio
        -drive "if=sd,index=0,format=raw,file=$media"
        -audiodev "wav,id=cangyao-audio,path=$run_dir/$name-audio.wav"
        -device 'i2c-ddc,bus=i2c-bus.3,address=0x50'
        -drive "if=none,id=dwc2,file=$run_dir/$name-dwc2.raw,format=raw"
        -device 'usb-storage,bus=usb-bus.0,drive=dwc2'
        -drive "if=none,id=nvme,file=$run_dir/$name-nvme.raw,format=raw"
        -device 'nvme-ns,bus=cangyao-nvme,drive=nvme,nsid=1'
        -drive "if=none,id=ufs,file=$run_dir/$name-ufs.raw,format=raw"
        -device 'ufs-lu,bus=cangyao-ufs,drive=ufs,lun=0'
        -chardev "socket,id=vserial,path=$virtio_sock"
        -device 'virtserialport,bus=cangyao-vserial.0,chardev=vserial,name=org.cangyao.control'
        -qmp "unix:$qmp_sock,server=on,wait=off"
    )
    printf '%q ' "$qemu" "${args[@]}" >"$run_dir/$name.command.txt"
    printf '\n' >>"$run_dir/$name.command.txt"
    "$qemu" "${args[@]}" <"$serial_in" >"$console_log" 2>"$qemu_log" &
    qemu_pid=$!
    for ((attempt = 0; attempt < 200; attempt++)); do
        [[ -S $qmp_sock ]] && break
        kill -0 "$qemu_pid" 2>/dev/null ||
            fail "$name QEMU exited before QMP was ready"
        sleep 0.05
    done
    [[ -S $qmp_sock ]] || fail "$name QMP socket is not ready"
    nc -U "$qmp_sock" <"$qmp_in" >"$qmp_log" 2>&1 &
    qmp_pid=$!
    wait_for_regex_count "$qmp_log" '"QMP"' 1 10
    printf '%s\n' '{"execute":"qmp_capabilities"}' >&"$qmp_fd"
    wait_for_regex_count "$qmp_log" '"return"' 1 10

    timeout --signal=TERM --kill-after=2 "$positive_timeout" \
        bash -c 'tail -n +1 -F --pid="$1" "$2" | awk "/CANGYAO_GUEST_IO_VSERIAL_READY_PHASE=/ { print; fflush() }" | while IFS= read -r _; do printf "%s" CANGYAO-HOST-TO-GUEST >&8; done' \
        _ "$qemu_pid" "$console_log" >"$run_dir/$name.host-handshake.log" 2>&1 &
    handshake_pid=$!
}

send_qmp()
{
    printf '%s\n' "$1" >&"$qmp_fd"
}

send_console()
{
    printf '%s\n' "$1" >&"$serial_fd"
}

wait_for_guest_exit()
{
    local name=$1 expected=$2 result
    set +e
    timeout --signal=TERM --kill-after=2 30 \
        tail --pid="$qemu_pid" -f /dev/null >/dev/null 2>&1
    result=$?
    set -e
    [[ $result == 0 ]] || fail "$name QEMU did not exit within 30 seconds after shutdown"
    set +e
    wait "$qemu_pid"
    result=$?
    set -e
    qemu_pid=
    printf '%s\n' "$result" >"$run_dir/$name.exit-code"
    [[ $result == "$expected" ]] ||
        fail "$name QEMU exit was $result, expected $expected"
    stop_process "$handshake_pid"
    handshake_pid=
    stop_process "$qmp_pid"
    qmp_pid=
    stop_process "$virtio_pid"
    virtio_pid=
    close_cycle_fds
}

assert_boot_cycles()
{
    local log=$1 wanted=$2 require_login=$3 init_path=$4
    [[ $require_login == yes || $require_login == no ]] ||
        fail "invalid login expectation: $require_login"
    awk -v wanted="$wanted" -v require_login="$require_login" \
        -v init_path="$init_path" '
        index($0, "BR:START") { cycle++ }
        cycle > 0 && index($0, "BR:HEADER_OK") { header[cycle] = 1 }
        cycle > 0 && index($0, "BR:SPL_READY") { spl_ready[cycle] = 1 }
        cycle > 0 && index($0, "SPL:START") { spl_start[cycle] = 1 }
        cycle > 0 && index($0, "SPL:DDR_READY") { ddr[cycle] = 1 }
        cycle > 0 && index($0, "SPL:OPENSBI_OK") { opensbi_loaded[cycle] = 1 }
        cycle > 0 && index($0, "SPL:UBOOT_OK") { uboot_loaded[cycle] = 1 }
        cycle > 0 && index($0, "SPL:FDT_OK") { fdt[cycle] = 1 }
        cycle > 0 && index($0, "SPL:USER_PARTITION") { user[cycle] = 1 }
        cycle > 0 && index($0, "SPL:HANDOFF") { handoff[cycle] = 1 }
        cycle > 0 && index($0, "OpenSBI") { opensbi[cycle] = 1 }
        cycle > 0 && index($0, "U-Boot") { uboot[cycle] = 1 }
        cycle > 0 && index($0, "Found /extlinux/extlinux.conf") { extlinux[cycle] = 1 }
        cycle > 0 && index($0, "Starting kernel") { kernel[cycle] = 1 }
        cycle > 0 && index($0, "Linux version") { linux[cycle] = 1 }
        cycle > 0 && index($0, "smp: Brought up 1 node, 8 CPUs") { smp[cycle] = 1 }
        cycle > 0 && index($0, "Run " init_path " as init process") { init[cycle] = 1 }
        cycle > 0 && index($0, "buildroot login:") { login[cycle] = 1 }
        END {
            if (cycle != wanted) exit 1
            for (i = 1; i <= wanted; i++) {
                if (!header[i] || !spl_ready[i] || !spl_start[i] || !ddr[i] ||
                    !opensbi_loaded[i] || !uboot_loaded[i] || !fdt[i] ||
                    !user[i] || !handoff[i] || !opensbi[i] || !uboot[i] ||
                    !extlinux[i] || !kernel[i] || !linux[i] || !smp[i] ||
                    (require_login == "yes" && (!init[i] || !login[i]))) exit 1
            }
        }
    ' "$log" || fail "incomplete ROM-to-Linux stage evidence in $log"
}

assert_root_identity()
{
    local log=$1 expected=$2
    awk -v expected="$expected" '
        {
            sub(/\r$/, "")
        }
        /^CANGYAO_LIFECYCLE_ROOT=/ {
            if (have_root) invalid = 1
            root_device = $0
            sub(/^CANGYAO_LIFECYCLE_ROOT=/, "", root_device)
            if (root_device != "/dev/root" &&
                root_device !~ /^\/dev\/mmcblk[0-9]+p2$/) invalid = 1
            have_root = 1
            next
        }
        /^CANGYAO_LIFECYCLE_ROOT_PATH=/ {
            if (!have_root) invalid = 1
            root_path = $0
            sub(/^CANGYAO_LIFECYCLE_ROOT_PATH=/, "", root_path)
            if (root_path !~ /^\/sys\/devices\/platform\/soc\/fe2b0000\.mmc\/mmc_host\/mmc[0-9]+\/mmc[0-9]+:[0-9]+\/block\/mmcblk[0-9]+\/mmcblk[0-9]+p2$/) {
                invalid = 1
            } else {
                device_pair = root_path
                sub(/^.*\/block\/mmcblk/, "", device_pair)
                split(device_pair, device, "/")
                block_number = device[1]
                partition_number = device[2]
                sub(/^mmcblk/, "", partition_number)
                sub(/p2$/, "", partition_number)
                if (block_number != partition_number) invalid = 1
                if (root_device != "/dev/root") {
                    root_number = root_device
                    sub(/^\/dev\/mmcblk/, "", root_number)
                    sub(/p2$/, "", root_number)
                    if (root_number != partition_number) invalid = 1
                }
            }
            paired++
            have_root = 0
        }
        END {
            if (invalid || have_root || paired != expected) exit 1
        }
    ' "$log" ||
        fail "root device and sysfs path do not identify the native eMMC user partition 2 in $log"
}

assert_irq_health()
{
    local log=$1 result
    if rg -q 'irq .*: nobody cared|Disabling IRQ #[0-9]+|rcu:.*stall|rcu_preempt detected stalls' \
        "$log"; then
        fail "positive BootROM run reported an IRQ or RCU health failure: $log"
    else
        result=$?
        [[ $result == 1 ]] || fail "could not scan IRQ/RCU health log $log (rg exit $result)"
    fi
}

positive_log=$run_dir/positive.console.log
positive_qmp=$run_dir/positive.qmp.log
start_guest positive "$positive_media"
wait_for_regex_count "$positive_log" 'buildroot login:' 1 "$positive_timeout"
prompt_count=$(count_log_regex_lines "$positive_log" '^# ')
send_console root
wait_for_new_regex_count "$positive_log" '^# ' "$prompt_count" 30
send_console 'sh /cangyao-bsp-lifecycle-check first'
wait_for_regex_count "$positive_log" 'CANGYAO_LIFECYCLE_WRITE=1' 1 30
send_console reboot
wait_for_regex_count "$positive_qmp" '"event": "RESET"' 1 "$positive_timeout"
rg '"event": "RESET"' "$positive_qmp" | rg -q '"guest": true' ||
    fail 'guest reboot did not produce a QMP guest RESET event'
wait_for_regex_count "$positive_log" 'buildroot login:' 2 "$positive_timeout"
prompt_count=$(count_log_regex_lines "$positive_log" '^# ')
send_console root
wait_for_new_regex_count "$positive_log" '^# ' "$prompt_count" 30
send_console 'sh /cangyao-bsp-lifecycle-check negative && sh /cangyao-bsp-lifecycle-check second'
wait_for_regex_count "$positive_log" 'CANGYAO_LIFECYCLE_BOOT_ID_NEGATIVE=4/4' 1 30
wait_for_regex_count "$positive_log" 'CANGYAO_LIFECYCLE_PERSIST=1' 1 30
send_console poweroff
wait_for_regex_count "$positive_qmp" '"event": "SHUTDOWN"' 1 "$positive_timeout"
rg '"event": "SHUTDOWN"' "$positive_qmp" |
    rg -q '"reason": "guest-shutdown"' ||
    fail 'guest poweroff did not produce a QMP guest-shutdown event'
wait_for_guest_exit positive 0
assert_boot_cycles "$positive_log" 2 yes "$disk_init_path"
assert_root_identity "$positive_log" 3
assert_irq_health "$positive_log"
[[ $(rg -c '^CANGYAO_LIFECYCLE_PERSIST=1\r?$' "$positive_log") == 1 ]] ||
    fail 'guest reboot did not verify ext4 persistence'
[[ $(rg -c '^CANGYAO_GUEST_PROBE_PASS\r?$' "$positive_log") == 4 ]] ||
    fail 'positive guest boots did not complete both guest probes per boot'
if rg -q '^CANGYAO_GUEST_.*FAIL|Unhandled exception|Kernel panic' "$positive_log"; then
    fail 'positive ext4 lifecycle run reported a guest failure'
fi
[[ $(stat -c %s "$run_dir/positive.virtio-rx.log") == 84 ]] ||
    fail 'positive run did not complete both virtio-serial phases in both boots'
sha256sum "$positive_media" >"$run_dir/media.after-guest-reboot-and-poweroff.sha256"

restart_log=$run_dir/restart.console.log
restart_qmp=$run_dir/restart.qmp.log
start_guest restart "$positive_media"
wait_for_regex_count "$restart_log" 'buildroot login:' 1 "$positive_timeout"
prompt_count=$(count_log_regex_lines "$restart_log" '^# ')
send_console root
wait_for_new_regex_count "$restart_log" '^# ' "$prompt_count" 30
send_console 'sh /cangyao-bsp-lifecycle-check second'
wait_for_regex_count "$restart_log" 'CANGYAO_LIFECYCLE_PERSIST=1' 1 30
send_console poweroff
wait_for_regex_count "$restart_qmp" '"event": "SHUTDOWN"' 1 "$positive_timeout"
rg '"event": "SHUTDOWN"' "$restart_qmp" |
    rg -q '"reason": "guest-shutdown"' ||
    fail 'restart poweroff did not produce a QMP guest-shutdown event'
wait_for_guest_exit restart 0
assert_boot_cycles "$restart_log" 1 yes "$disk_init_path"
assert_root_identity "$restart_log" 1
assert_irq_health "$restart_log"
[[ $(rg -c '^CANGYAO_LIFECYCLE_PERSIST=1\r?$' "$restart_log") == 1 ]] ||
    fail 'restart did not read the persisted ext4 payload'
[[ $(rg -c '^CANGYAO_GUEST_PROBE_PASS\r?$' "$restart_log") == 2 ]] ||
    fail 'restart guest did not complete both peripheral probes'
if rg -q '^CANGYAO_GUEST_.*FAIL|Unhandled exception|Kernel panic' "$restart_log"; then
    fail 'restart reported a guest failure'
fi
[[ $(stat -c %s "$run_dir/restart.virtio-rx.log") == 42 ]] ||
    fail 'restart did not complete both virtio-serial phases'

final_rootfs=$run_dir/final-rootfs.ext4
dd if="$positive_media" of="$final_rootfs" bs=512 \
    skip="$root_offset_sectors" count="$root_partition_sectors" status=none
debugfs -R "dump /root/cangyao-lifecycle-data $run_dir/persisted-data" \
    "$final_rootfs" >"$run_dir/persistence-readback.log" 2>&1 ||
    fail 'could not read the lifecycle payload back from the final eMMC image'
printf '%s\n' 'Cangyao ext4 root persistence through guest reboot.' |
    cmp - "$run_dir/persisted-data" ||
    fail 'final eMMC image did not retain the guest-written lifecycle payload'
sha256sum "$run_dir/persisted-data" "$final_rootfs" \
    >"$run_dir/persistence.sha256"

missing_log=$run_dir/missing-root.console.log
missing_qmp=$run_dir/missing-root.qmp.log
start_guest missing-root "$missing_root_media"
wait_for_regex_count "$missing_log" \
    'Kernel panic.*VFS: Unable to mount root fs' 1 "$negative_timeout"
assert_boot_cycles "$missing_log" 1 no "$disk_init_path"
if rg -q 'buildroot login:|CANGYAO_LIFECYCLE_ROOT=|CANGYAO_GUEST_PROBE_PASS' "$missing_log"; then
    fail 'missing-root negative control reached a mounted root or login'
fi
send_qmp '{"execute":"quit"}'
wait_for_regex_count "$missing_qmp" '"return"' 2 10
wait_for_guest_exit missing-root 0

[[ $(sha256sum "$sealed_media" | awk '{print $1}') == "$sealed_media_sha" ]] ||
    fail 'BootROM ext4 acceptance changed the sealed default media'
(cd "$package_root" && sha256sum -c provenance/bootrom-inputs.sha256) \
    >"$run_dir/package-inputs.final.log" ||
    fail 'packaged BootROM inputs changed during ext4 acceptance'
sha256sum "$positive_media" "$missing_root_media" \
    >"$run_dir/media.final.sha256"
{
    printf 'format=cangyao-bootrom-ext4-package-acceptance-v1\n'
    printf 'profile=128MiB RAM, 11 QEMU CPUs, 8 Linux application harts\n'
    printf 'positive_boots=3 ROM-to-SPL-to-SBI-to-U-Boot-to-ext4-root cycles\n'
    printf 'guest_reboot=PASS\n'
    printf 'guest_poweroff=PASS\n'
    printf 'same_writable_backend_restart=PASS\n'
    printf 'guest_and_host_ext4_persistence=PASS\n'
    printf 'missing_root_rejection=PASS\n'
    printf 'missing_root_forbidden_login=PASS\n'
    printf 'sealed_default_media_unchanged=PASS\n'
    printf 'packaged_bootrom_inputs_unchanged=PASS\n'
    printf 'validation=QEMU-only\n'
} >"$run_dir/result.env"
(
    cd "$run_dir"
    find . -type f ! -path './artifacts.sha256' -print | LC_ALL=C sort |
        while IFS= read -r path; do sha256sum -- "$path"; done
) >"$run_dir/artifacts.sha256"
(cd "$run_dir" && sha256sum -c artifacts.sha256) >/dev/null ||
    fail 'BootROM ext4 evidence hashes did not verify'
printf 'Cangyao BootROM ext4 root acceptance PASS: guest reboot, poweroff, same-backend restart, persistence, and missing-root rejection. Evidence: %s\n' \
    "$run_dir"
