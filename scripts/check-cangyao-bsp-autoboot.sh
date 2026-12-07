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
initrd_image=${CANGYAO_INITRD:-"$workspace_root/buildroot/build/cangyao-p4/images/rootfs.cpio.gz"}
rootfs_image=${CANGYAO_ROOTFS_EXT4:-"$workspace_root/buildroot/build/cangyao-p4/images/rootfs.ext4"}
evidence_root=${CANGYAO_AUTOBOOT_EVIDENCE_DIR:-"$qemu_root/.omo/evidence/cangyao-bsp-autoboot"}
case_timeout=${CANGYAO_AUTOBOOT_TIMEOUT:-120}
boot_config=$qemu_root/tests/data/cangyao-bsp-extlinux.conf
disk_root=0
guest_check=$qemu_root/tests/data/cangyao-bsp-lifecycle-check
if [[ ${1:-} == --disk-root ]]; then
    disk_root=1
    boot_config=$qemu_root/tests/data/cangyao-bsp-disk-extlinux.conf
    case_timeout=${CANGYAO_AUTOBOOT_TIMEOUT:-240}
    shift
fi

if [[ ${1:-} == --help ]]; then
    printf '%s\n' \
        'Usage: scripts/check-cangyao-bsp-autoboot.sh [--disk-root]' \
        'Native eMMC unattended boot of the original Buildroot initramfs.' \
        'Requires a Cangyao U-Boot with MMC and distro boot environment enabled.' \
        'No console input and no Linux/initrd loader are used.' \
        'Also checks missing kernel/config controls; never uses host block devices.' \
        '--disk-root uses CANGYAO_ROOTFS_EXT4 as /, tests guest reboot/poweroff,' \
        'data persistence and missing-root rejection. Console commands start only after login.' \
        'Inputs: CANGYAO_QEMU, CANGYAO_OPENSBI, CANGYAO_UBOOT, CANGYAO_KERNEL,' \
        'CANGYAO_INITRD, CANGYAO_AUTOBOOT_EVIDENCE_DIR, CANGYAO_AUTOBOOT_TIMEOUT.'
    exit 0
fi
[[ $# == 0 ]] || { printf 'unexpected arguments\n' >&2; exit 2; }
fail() { printf 'Cangyao BSP autoboot failed: %s\n' "$*" >&2; exit 1; }
[[ $case_timeout =~ ^[1-9][0-9]*$ ]] || fail 'timeout must be positive seconds'
for tool in mkfs.ext4 sfdisk truncate dd nc rg sha256sum gzip cmp debugfs; do
    command -v "$tool" >/dev/null || fail "required tool unavailable: $tool"
done
root_input=$initrd_image
((disk_root == 0)) || root_input=$rootfs_image
for input in "$qemu_bin" "$opensbi_bin" "$uboot_bin" "$kernel_image" "$root_input" "$boot_config" "$guest_check"; do
    [[ -f $input && -r $input ]] || fail "missing regular input: $input"
done
[[ -x $qemu_bin ]] || fail 'QEMU is not executable'
# These paths are passed to QEMU's comma-separated option parser.
for input in "$qemu_bin" "$opensbi_bin" "$uboot_bin" "$evidence_root"; do
    [[ $input != *[[:space:],\"\\]* ]] || fail "unsupported path: $input"
done
if ((disk_root)); then
    [[ $(stat -Lc %s "$rootfs_image") == 134217728 ]] || fail 'disk root must be a 128 MiB filesystem image'
else
    gzip -t "$initrd_image"
fi
mkdir -p "$evidence_root"
evidence_root=$(cd "$evidence_root" && pwd)
run_dir=$(mktemp -d "$evidence_root/$(date -u +%Y%m%dT%H%M%SZ)-$$.XXXXXX")
socket_dir=$(mktemp -d "${TMPDIR:-/tmp}/cyboot.XXXXXX")
qemu_pid=
listener_pid=
serial_fd=
console_fd=
qmp_fd=
qmp_pid=
stop_case()
{
    local pid attempt
    for pid in "$qemu_pid" "$listener_pid" "$qmp_pid"; do
        [[ -n $pid ]] || continue
        if kill -0 "$pid" 2>/dev/null; then
            kill "$pid" 2>/dev/null || true
            for ((attempt=0; attempt<30; attempt++)); do
                kill -0 "$pid" 2>/dev/null || break
                sleep 0.1
            done
            if kill -0 "$pid" 2>/dev/null; then kill -KILL "$pid" 2>/dev/null || true; fi
        fi
        wait "$pid" 2>/dev/null || true
    done
    qemu_pid=
    listener_pid=
    qmp_pid=
    if [[ -n $serial_fd ]]; then exec {serial_fd}>&-; serial_fd=; fi
    if [[ -n $console_fd ]]; then exec {console_fd}>&-; console_fd=; fi
    if [[ -n $qmp_fd ]]; then exec {qmp_fd}>&-; qmp_fd=; fi
    rm -f "$socket_dir/virtio.sock" "$socket_dir/virtio.in" \
        "$socket_dir/console.in" "$socket_dir/qmp.in" "$socket_dir/qmp.sock"
}
cleanup()
{
    stop_case
    rmdir "$socket_dir"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

printf 'Evidence: %s\n' "$run_dir"
sha256sum "$qemu_bin" "$opensbi_bin" "$uboot_bin" "$kernel_image" \
    "$root_input" "$boot_config" "$guest_check" "$0" "$script_dir/mkemmc.sh" >"$run_dir/artifacts.sha256"
git -C "$qemu_root" rev-parse HEAD >"$run_dir/qemu-head.txt"

run_case()
{
    local name=$1 case_dir stage disk log deadline ready attempt media sent=0 completed=0
    local phase=first-login logins prompt_count=0 root_size=128M console_input=/dev/null
    case_dir=$run_dir/$name
    stage=$case_dir/files
    disk=$case_dir/emmc.raw
    log=$case_dir/boot.log
    mkdir -p "$stage/extlinux"
    [[ $name == missing-config ]] || install -m 0644 "$boot_config" "$stage/extlinux/extlinux.conf"
    [[ $name == missing-kernel ]] || install -m 0644 "$kernel_image" "$stage/Image"
    if [[ $name == corrupt-kernel ]]; then
        local magic2
        magic2=$(od -An -tx1 -j56 -N4 "$stage/Image" | tr -d ' \n')
        [[ $magic2 == 52534305 ]] ||
            fail "$name: expected RISC-V Image magic2 RSC\\x05 at offset 56, found $magic2"
        printf '\0\0\0\0' | dd of="$stage/Image" bs=1 seek=56 conv=notrunc status=none
        [[ $(od -An -tx1 -j56 -N4 "$stage/Image" | tr -d ' \n') != "$magic2" ]] ||
            fail "$name: failed to corrupt RISC-V Image magic2"
    fi
    # The eMMC user area contains a DOS disk with one bootable Linux partition.
    # mkemmc supplies the native model's boot0/boot1/RPMB prefix separately.
    if ((disk_root)); then
        truncate -s 64M "$case_dir/partition.ext4"
        root_size=256M
    else
        install -m 0644 "$initrd_image" "$stage/rootfs.cpio.gz"
        cmp "$initrd_image" "$stage/rootfs.cpio.gz"
        truncate -s 127M "$case_dir/partition.ext4"
    fi
    mkfs.ext4 -F -q -d "$stage" "$case_dir/partition.ext4" >"$case_dir/mkfs.log" 2>&1
    truncate -s "$root_size" "$case_dir/user.raw"
    if ((disk_root)); then
        printf 'label: dos\nlabel-id: 0xcab00001\nstart=2048, size=131072, type=83, bootable\nstart=133120, size=262144, type=83\n' |
            sfdisk "$case_dir/user.raw" >"$case_dir/sfdisk.log" 2>&1
        if [[ $name != missing-root ]]; then
            cp --sparse=always "$rootfs_image" "$case_dir/root.ext4"
            debugfs -w -R "write $guest_check /cangyao-bsp-lifecycle-check" "$case_dir/root.ext4" >"$case_dir/debugfs-check.log" 2>&1
            debugfs -R "dump /cangyao-bsp-lifecycle-check $case_dir/guest-check.copy" "$case_dir/root.ext4" >>"$case_dir/debugfs-check.log" 2>&1
            cmp "$guest_check" "$case_dir/guest-check.copy"
            dd if="$case_dir/root.ext4" of="$case_dir/user.raw" bs=1M seek=65 conv=notrunc status=none
        fi
    else
        printf 'label: dos\nstart=2048, size=260096, type=83, bootable\n' |
            sfdisk "$case_dir/user.raw" >"$case_dir/sfdisk.log" 2>&1
    fi
    dd if="$case_dir/partition.ext4" of="$case_dir/user.raw" bs=1M seek=1 conv=notrunc status=none
    "$script_dir/mkemmc.sh" -b /dev/zero:1M -r /dev/zero:1M \
        "$case_dir/user.raw:$root_size" "$disk" >"$case_dir/mkemmc.log"
    for media in dwc2 nvme ufs; do truncate -s 16M "$case_dir/$media.raw"; done

    mkfifo "$socket_dir/virtio.in"
    exec {serial_fd}<>"$socket_dir/virtio.in"
    nc -lU "$socket_dir/virtio.sock" <"$socket_dir/virtio.in" >"$case_dir/virtio-rx.log" &
    listener_pid=$!
    for ((attempt=0; attempt<100; attempt++)); do
        [[ -S $socket_dir/virtio.sock ]] && break
        kill -0 "$listener_pid" 2>/dev/null || fail 'virtio-serial listener exited'
        sleep 0.05
    done
    [[ -S $socket_dir/virtio.sock ]] || fail 'virtio-serial listener not ready'
    local -a args=(
        -machine 'cangyao-rv64,emmc=on' -m 4G -display none -monitor none -serial stdio
        -audiodev "wav,id=cangyao-audio,path=$case_dir/audio.wav"
        -bios "$opensbi_bin" -kernel "$uboot_bin"
        -drive "if=sd,index=0,format=raw,file=$disk"
        -device 'i2c-ddc,bus=i2c-bus.3,address=0x50'
        -drive "if=none,id=dwc2,file=$case_dir/dwc2.raw,format=raw"
        -device 'usb-storage,bus=usb-bus.0,drive=dwc2'
        -drive "if=none,id=nvme,file=$case_dir/nvme.raw,format=raw"
        -device 'nvme-ns,bus=cangyao-nvme,drive=nvme,nsid=1'
        -drive "if=none,id=ufs,file=$case_dir/ufs.raw,format=raw"
        -device 'ufs-lu,bus=cangyao-ufs,drive=ufs,lun=0'
        -chardev "socket,id=vserial,path=$socket_dir/virtio.sock"
        -device 'virtserialport,bus=cangyao-vserial.0,chardev=vserial,name=org.cangyao.control'
    )
    if ((disk_root)); then
        args+=( -qmp "unix:$socket_dir/qmp.sock,server=on,wait=off" )
        mkfifo "$socket_dir/console.in" "$socket_dir/qmp.in"
        exec {console_fd}<>"$socket_dir/console.in"
        exec {qmp_fd}<>"$socket_dir/qmp.in"
        console_input=$socket_dir/console.in
    fi
    printf '%q ' "$qemu_bin" "${args[@]}" >"$case_dir/command.txt"
    printf '< %q\n' "$console_input" >>"$case_dir/command.txt"
    "$qemu_bin" "${args[@]}" <"$console_input" >"$log" 2>&1 &
    qemu_pid=$!
    if ((disk_root)); then
        for ((attempt=0; attempt<100; attempt++)); do
            [[ -S $socket_dir/qmp.sock ]] && break
            kill -0 "$qemu_pid" 2>/dev/null || fail 'QEMU exited before QMP listener'
            sleep 0.05
        done
        [[ -S $socket_dir/qmp.sock ]] || fail 'QMP listener not ready'
        nc -U "$socket_dir/qmp.sock" <"$socket_dir/qmp.in" >"$case_dir/qmp.log" &
        qmp_pid=$!
        printf '%s\n' '{"execute":"qmp_capabilities"}' >&"$qmp_fd"
    fi
    deadline=$((SECONDS + case_timeout))
    while ((SECONDS < deadline)); do
        if [[ $phase == poweroff ]] && ! kill -0 "$qemu_pid" 2>/dev/null; then
            wait "$qemu_pid" || fail 'QEMU exited nonzero after guest poweroff'
            qemu_pid=
            completed=1
            break
        fi
        kill -0 "$qemu_pid" 2>/dev/null || fail "$name: QEMU exited before completion; $log"
        if [[ $name == missing-root ]]; then
            if rg -q 'buildroot login:|CANGYAO_GUEST_PROBE_PASS' "$log"; then fail 'missing root unexpectedly booted'; fi
            if rg -q 'Kernel panic.*VFS: Unable to mount root fs' "$log"; then completed=1; break; fi
            sleep 0.1
            continue
        fi
        if rg -q 'distro_bootcmd.*not defined|Kernel panic|Unhandled exception' "$log"; then
            fail "$name: boot-stage error; $log"
        fi
        if [[ $name == positive ]]; then
            ready=$(rg -c '^CANGYAO_GUEST_IO_VSERIAL_READY_PHASE=' "$log" || true)
            if ((${ready:-0} > sent)); then
                printf 'CANGYAO-HOST-TO-GUEST' >&"$serial_fd"
                sent=$((sent + 1))
            fi
            if ((disk_root)); then
                logins=$(rg -c 'buildroot login:' "$log" || true)
                case $phase in
                first-login)
                    if ((${logins:-0} == 1)); then
                        prompt_count=$(rg -c '^# ' "$log" || true)
                        prompt_count=${prompt_count:-0}
                        printf 'root\n' >&"$console_fd"
                        phase=first-shell
                    fi
                    ;;
                first-shell)
                    if [[ $(rg -c '^# ' "$log" || true) -gt $prompt_count ]]; then
                        printf '%s\n' 'sh /cangyao-bsp-lifecycle-check first' >&"$console_fd"
                        phase=verify-write
                    fi
                    ;;
                verify-write)
                    if rg -q '^CANGYAO_LIFECYCLE_WRITE=1\r?$' "$log"; then
                        printf 'reboot\n' >&"$console_fd"
                        phase=second-login
                    fi
                    ;;
                second-login)
                    if ((${logins:-0} == 2)); then
                        prompt_count=$(rg -c '^# ' "$log" || true)
                        prompt_count=${prompt_count:-0}
                        printf 'root\n' >&"$console_fd"
                        phase=second-shell
                    fi
                    ;;
                second-shell)
                    if [[ $(rg -c '^# ' "$log" || true) -gt $prompt_count ]]; then
                        printf '%s\n' 'sh /cangyao-bsp-lifecycle-check negative && sh /cangyao-bsp-lifecycle-check second' >&"$console_fd"
                        phase=verify-read
                    fi
                    ;;
                verify-read)
                    if rg -q '^CANGYAO_LIFECYCLE_PERSIST=1\r?$' "$log"; then
                        printf 'poweroff\n' >&"$console_fd"
                        phase=poweroff
                    fi
                    ;;
                esac
                if rg -q '^CANGYAO_LIFECYCLE_FAIL=' "$log"; then fail "$name: lifecycle check failed; $log"; fi
            elif rg -q 'buildroot login:' "$log"; then completed=1; break; fi
            if rg -q '^=> ' "$log"; then fail "$name: autoboot returned to U-Boot prompt; $log"; fi
        else
            if rg -q 'Starting kernel|Linux version|buildroot login:' "$log"; then
                fail "$name: unexpectedly booted despite missing boot input; $log"
            fi
            if [[ $name == corrupt-kernel ]] &&
                rg -q 'Found /extlinux/extlinux.conf' "$log" &&
                rg -q 'Bad Linux RISCV Image magic|Wrong Image Format|Failed to load|Invalid image' "$log"; then
                :
            elif [[ $name == corrupt-kernel ]] && rg -q '^=> ' "$log"; then
                fail "$name: U-Boot returned without an explicit corrupt-image rejection; $log"
            fi
            if rg -q '^=> ' "$log"; then completed=1; break; fi
        fi
        sleep 0.1
    done
    ((completed)) || fail "$name: no expected terminal state within ${case_timeout}s; $log"
    if [[ $name == positive ]]; then
        for marker in 'OpenSBI' 'U-Boot' 'Found /extlinux/extlinux.conf' \
            'Starting kernel' 'Run /init as init process' 'Welcome to Buildroot'; do
            rg -q "$marker" "$log" || fail "$name: missing $marker; $log"
        done
        [[ $(rg -c '^CANGYAO_GUEST_PROBE_PASS\r?$' "$log") == $((2 + 2 * disk_root)) ]] ||
            fail "$name: original init/late peripheral checks did not both pass; $log"
        if rg -q 'CANGYAO_GUEST_.*FAIL' "$log"; then fail "$name: guest probe failure; $log"; fi
        [[ $(stat -c %s "$case_dir/virtio-rx.log") == $((42 + 42 * disk_root)) ]] || fail 'virtio-serial reply mismatch'
        if ((disk_root)); then
            rg '"event": "RESET"' "$case_dir/qmp.log" | rg -q '"guest": true' || fail 'no guest reset event'
            rg '"event": "SHUTDOWN"' "$case_dir/qmp.log" | rg -q '"reason": "guest-shutdown"' || fail 'no guest shutdown event'
            rg -q '^CANGYAO_LIFECYCLE_BOOT_ID_NEGATIVE=4/4\r?$' "$log" || fail 'boot-id negative checks incomplete'
            rg -q '^CANGYAO_LIFECYCLE_PERSIST=1\r?$' "$log" || fail 'no guest persistence verification'
            dd if="$disk" of="$case_dir/final-root.ext4" bs=1M skip=68 count=128 status=none
            debugfs -R "dump /root/cangyao-lifecycle-data $case_dir/persisted-data" "$case_dir/final-root.ext4" >"$case_dir/persist-dump.log" 2>&1
            printf '%s\n' 'Cangyao ext4 root persistence through guest reboot.' | cmp - "$case_dir/persisted-data"
            sha256sum "$case_dir/persisted-data" "$case_dir/final-root.ext4" >"$case_dir/persistence.sha256"
        fi
    elif [[ $name != missing-root ]]; then
        rg -q 'Scanning mmc [0-2]:1' "$log" || fail "$name: no native media scan; $log"
        if [[ $name == missing-kernel ]]; then
            rg -q '\*\* File not found /Image \*\*' "$log" || fail "$name: no explicit Image rejection; $log"
            rg -q 'Skipping cangyao for failure retrieving kernel' "$log" ||
                fail "$name: boot entry was not rejected; $log"
        elif [[ $name == corrupt-kernel ]]; then
            rg -q 'Found /extlinux/extlinux.conf' "$log" ||
                fail "$name: did not load the packaged boot configuration; $log"
            rg -q 'Bad Linux RISCV Image magic|Wrong Image Format|Failed to load|Invalid image' "$log" ||
                fail "$name: missing explicit corrupt-image rejection; $log"
        elif rg -q 'Found /extlinux/extlinux.conf' "$log"; then
            fail "$name: unexpectedly discovered absent boot configuration; $log"
        fi
    fi
    stop_case
    sha256sum "$log" "$case_dir/command.txt" >"$case_dir/logs.sha256"
    if ((disk_root)); then
        sha256sum "$case_dir/qmp.log" >>"$case_dir/logs.sha256"
    else
        sha256sum "$stage/rootfs.cpio.gz" >>"$case_dir/logs.sha256"
    fi
    printf '%s PASS\n' "$name" | tee -a "$run_dir/result.txt"
}

run_case positive
if ((disk_root)); then
    run_case missing-root
else
    run_case missing-kernel
    run_case missing-config
    run_case corrupt-kernel
fi
producer_identity=bsp-autoboot
((disk_root == 0)) || producer_identity=bsp-disk-root
CANGYAO_EVIDENCE_IDENTITY=$producer_identity \
    "$script_dir/cangyao-evidence-provenance.sh" \
    "$run_dir/positive/boot.log" "$qemu_bin" \
    check-cangyao-bsp-autoboot.sh >/dev/null
if ((disk_root)); then
    printf 'Cangyao BSP ext4 root/lifecycle PASS: guest reboot, poweroff, persistence, missing-root rejection.\n'
else
    printf 'Cangyao BSP unattended eMMC boot PASS: 4/4; original initramfs, no console commands.\n'
fi
