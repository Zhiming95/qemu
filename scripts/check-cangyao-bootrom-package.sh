#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
set -euo pipefail

fail()
{
    printf 'BootROM package acceptance failed: %s\n' "$*" >&2
    exit 1
}

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
package_root=$(cd "$script_dir/.." && pwd -P)
qemu=$package_root/bin/qemu-system-riscv64
rom=$package_root/firmware/bootrom/bootrom.bin
packer=$package_root/firmware/bootrom/pack-cangyao-bootrom
boot0=$package_root/firmware/bootrom/boot0.bin
sealed_media=$package_root/images/cangyao-bootrom-emmc.raw
evidence_dir=${CANGYAO_BOOTROM_PACKAGE_EVIDENCE_DIR:-}
negative_timeout=5
positive_timeout=300

for tool in awk cmp cp dd find mkfifo mktemp nc realpath rg rm rmdir sha256sum \
    sleep stat timeout truncate; do
    command -v "$tool" >/dev/null 2>&1 || fail "required host tool is missing: $tool"
done
for path in "$qemu" "$rom" "$packer" "$boot0" "$sealed_media"; do
    [[ -f $path && -r $path ]] || fail "packaged input is missing: $path"
done
[[ -x $qemu && -x $packer ]] || fail 'packaged QEMU or host packer is not executable'
[[ $(stat -c %s "$rom") == 16384 ]] ||
    fail 'packaged BootROM must be exactly 16 KiB'
[[ $(stat -c %s "$sealed_media") == 139460608 ]] ||
    fail 'packaged BootROM media must be exactly 133 MiB'
cmp -n 2097152 "$boot0" "$sealed_media" ||
    fail 'packaged BootROM media boot0 does not match the packaged boot0 image'
for path in "$package_root" "$qemu" "$rom" "$packer" "$boot0" "$sealed_media"; do
    case $path in *[[:space:]]*|*','*|*'"'*|*$'\\'*)
        fail "unsupported package path: $path"
        ;;
    esac
done

if [[ -z $evidence_dir ]]; then
    evidence_dir=$(mktemp -d "${TMPDIR:-/tmp}/cangyao-bootrom-package-evidence.XXXXXX")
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
run_dir=$evidence_dir/bootrom-package
mkdir "$run_dir"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/cangyao-bootrom-package-run.XXXXXX")

qemu_pid=
qmp_pid=
listener_pid=
qmp_fd=
serial_fd=
qmp_in=$tmp/qmp.in
qmp_sock=$tmp/qmp.sock
serial_in=$tmp/virtio.in
serial_sock=$tmp/virtio.sock
socket_dir=$tmp/sockets
mkdir "$socket_dir"
qmp_sock=$socket_dir/qmp.sock
serial_sock=$socket_dir/virtio.sock

stop_process()
{
    local pid attempt
    pid=$1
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

cleanup()
{
    stop_process "$qemu_pid"
    stop_process "$qmp_pid"
    stop_process "$listener_pid"
    if [[ -n $qmp_fd ]]; then
        exec {qmp_fd}>&-
        qmp_fd=
    fi
    if [[ -n $serial_fd ]]; then
        exec {serial_fd}>&-
        serial_fd=
    fi
    rm -rf -- "$tmp"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

(cd "$package_root" && sha256sum -c provenance/bootrom-inputs.sha256) \
    >"$run_dir/bootrom-inputs.initial.log" ||
    fail 'packaged BootROM inputs failed their manifest'
sealed_media_sha=$(sha256sum "$sealed_media" | awk '{print $1}')
bootrom_machine="cangyao-rv64,emmc=on,bootrom=$rom"
base_args=(
    -machine "$bootrom_machine" -m 128M -smp 11
    -display none -monitor none -serial stdio
)

run_halted_case()
{
    local name=$1 case_media=$2 expected=$3 forbidden
    local log=$run_dir/$name.log
    local result
    shift 3
    local -a args=(
        "${base_args[@]}"
        -drive "if=sd,index=0,format=raw,file=$case_media"
    )
    printf '%q ' "$qemu" "${args[@]}" >"$run_dir/$name.command.txt"
    printf '\n' >>"$run_dir/$name.command.txt"
    set +e
    timeout --signal=TERM --kill-after=3 "$negative_timeout" \
        "$qemu" "${args[@]}" >"$log" 2>&1
    result=$?
    set -e
    printf '%s\n' "$result" >"$run_dir/$name.exit-code"
    [[ $result == 124 ]] || fail "$name did not halt after rejection (exit $result)"
    rg -Fq "$expected" "$log" || fail "$name missed marker: $expected"
    for forbidden in "$@"; do
        if rg -Fq "$forbidden" "$log"; then
            fail "$name reached later-stage marker: $forbidden"
        fi
    done
    printf 'PASS %s: %s\n' "$name" "$expected"
}

truncate -s 133M "$run_dir/blank.raw"
run_halted_case blank-media "$run_dir/blank.raw" 'BR:FAIL:HEADER_INVALID' 'SPL:START'

run_manifest_mutation()
{
    local mode=$1 name=$2 expected=$3
    local mutated=$run_dir/negative-media/$name-boot0.bin
    local case_media=$run_dir/negative-media/$name.raw
    shift 3
    mkdir -p "$run_dir/negative-media"
    printf '%q ' "$packer" --mutate "$boot0" "$mutated" "$mode" \
        >"$run_dir/$name-mutate.command.txt"
    printf '\n' >>"$run_dir/$name-mutate.command.txt"
    "$packer" --mutate "$boot0" "$mutated" "$mode" \
        >"$run_dir/$name-mutate.log" 2>&1 || fail "$name mutation failed"
    cp --sparse=always "$sealed_media" "$case_media"
    dd if="$mutated" of="$case_media" bs=1M count=2 conv=notrunc \
        status=none
    (
        cd "$run_dir"
        sha256sum "negative-media/$name-boot0.bin" "negative-media/$name.raw"
    ) >"$run_dir/$name.sha256"
    run_halted_case "$name" "$case_media" "$expected" "$@"
}

run_manifest_mutation header header-corrupt 'BR:FAIL:HEADER_INVALID' 'SPL:START'
run_manifest_mutation header-crc header-crc-corrupt 'BR:FAIL:HEADER_INVALID' 'SPL:START'
run_manifest_mutation bounds descriptor-out-of-range 'BR:FAIL:HEADER_INVALID' 'SPL:START'
run_manifest_mutation length descriptor-too-large 'BR:FAIL:HEADER_INVALID' 'SPL:START'
run_manifest_mutation spl spl-payload-corrupt 'BR:FAIL:SPL_CRC' 'SPL:START'
run_manifest_mutation firmware opensbi-payload-corrupt \
    'SPL:FAIL:OPENSBI_CRC' 'SPL:UBOOT_OK'
run_manifest_mutation uboot uboot-payload-corrupt \
    'SPL:FAIL:UBOOT_CRC' 'SPL:UBOOT_OK' 'SPL:FDT_OK' \
    'SPL:USER_PARTITION'
run_manifest_mutation fdt fdt-payload-corrupt \
    'SPL:FAIL:FDT_CRC_OR_FORMAT' 'SPL:FDT_OK' 'SPL:USER_PARTITION'
run_manifest_mutation fdt-magic fdt-invalid-magic-crc-valid \
    'SPL:FAIL:FDT_CRC_OR_FORMAT' 'SPL:FDT_OK' 'SPL:USER_PARTITION'
run_manifest_mutation fdt-total-length fdt-invalid-total-length-crc-valid \
    'SPL:FAIL:FDT_CRC_OR_FORMAT' 'SPL:FDT_OK' 'SPL:USER_PARTITION'

startup_media=$run_dir/startup-media.raw
cp --sparse=always "$sealed_media" "$startup_media"
[[ $(sha256sum "$startup_media" | awk '{print $1}') == "$sealed_media_sha" ]] ||
    fail 'private startup-guard media differs from the packaged default'
sha256sum "$startup_media" >"$run_dir/startup-media.initial.sha256"

run_startup_rejection()
{
    local name=$1 expected=$2 machine=$3 memory=$4
    shift 4
    local log=$run_dir/$name.log
    local result
    local -a args=(
        -machine "$machine" -m "$memory" -smp 11 -S
        -display none -monitor none -serial none
        -drive "if=sd,index=0,format=raw,file=$startup_media"
        "$@"
    )
    printf '%q ' "$qemu" "${args[@]}" >"$run_dir/$name.command.txt"
    printf '\n' >>"$run_dir/$name.command.txt"
    set +e
    timeout --signal=TERM --kill-after=3 "$negative_timeout" \
        "$qemu" "${args[@]}" >"$log" 2>&1
    result=$?
    set -e
    printf '%s\n' "$result" >"$run_dir/$name.exit-code"
    [[ $result != 0 && $result != 124 ]] ||
        fail "$name did not fail promptly (exit $result)"
    rg -Fq "$expected" "$log" || fail "$name missed startup rejection: $expected"
    printf 'PASS %s: %s\n' "$name" "$expected"
}

loader_rejection='bootrom mode rejects host firmware, kernel, shim, initrd, DTB, and append options'
run_startup_rejection host-bios "$loader_rejection" "$bootrom_machine" \
    128M -bios /dev/null
run_startup_rejection host-kernel "$loader_rejection" "$bootrom_machine" \
    128M -kernel /dev/null
run_startup_rejection host-shim "$loader_rejection" "$bootrom_machine" \
    128M -kernel /dev/null -shim /dev/null
run_startup_rejection host-initrd "$loader_rejection" "$bootrom_machine" \
    128M -kernel /dev/null -initrd /dev/null
run_startup_rejection host-dtb "$loader_rejection" "$bootrom_machine" \
    128M -dtb /dev/null
run_startup_rejection host-append "$loader_rejection" "$bootrom_machine" \
    128M -kernel /dev/null -append cangyao-bootrom-guard
run_startup_rejection no-emmc \
    'bootrom mode requires emmc=on and an SDHCI0 backend' \
    "cangyao-rv64,emmc=off,bootrom=$rom" 128M
run_startup_rejection insufficient-ram \
    'bootrom mode requires at least 99 MiB of RAM' "$bootrom_machine" 98M
short_rom=$run_dir/startup-negative/bootrom-one-byte-short.bin
mkdir -p "$run_dir/startup-negative"
cp "$rom" "$short_rom"
truncate -s 16383 "$short_rom"
(cd "$run_dir" && sha256sum startup-negative/bootrom-one-byte-short.bin) \
    >"$run_dir/wrong-rom-size.sha256"
run_startup_rejection wrong-rom-size \
    "bootrom '$short_rom' must be exactly 16 KiB" \
    "cangyao-rv64,emmc=on,bootrom=$short_rom" 128M

missing_log=$run_dir/missing-media.log
set +e
timeout --signal=TERM --kill-after=3 "$negative_timeout" \
    "$qemu" "${base_args[@]}" >"$missing_log" 2>&1
missing_result=$?
set -e
printf '%s\n' "$missing_result" >"$run_dir/missing-media.exit-code"
if [[ $missing_result == 124 ]]; then
    rg -Fq 'BR:FAIL:SDHCI_INIT' "$missing_log" ||
        fail 'missing media did not report the BootROM SDHCI failure'
else
    [[ $missing_result != 0 ]] || fail 'missing-media QEMU unexpectedly succeeded'
    rg -Fq 'eMMC machine requires an SD drive backend' "$missing_log" ||
        fail 'missing media did not fail at QEMU startup'
fi
if rg -q 'BR:SPL_READY|SPL:START' "$missing_log"; then
    fail 'missing-media run unexpectedly reached SPL'
fi
printf 'PASS missing-media: rejected before SPL (exit %s)\n' "$missing_result"

positive_media=$run_dir/positive-media.raw
cp --sparse=always "$sealed_media" "$positive_media"
[[ $(sha256sum "$positive_media" | awk '{print $1}') == "$sealed_media_sha" ]] ||
    fail 'private writable eMMC copy differs from the packaged default'
(cd "$run_dir" && sha256sum positive-media.raw) \
    >"$run_dir/positive-media.initial.sha256"
for device in dwc2 nvme ufs; do
    truncate -s 16M "$run_dir/$device.raw"
done
(cd "$run_dir" && sha256sum dwc2.raw nvme.raw ufs.raw) \
    >"$run_dir/aux-artifacts.initial.sha256"
: >"$tmp/audio.wav"
mkfifo "$serial_in" "$qmp_in"
exec {serial_fd}<>"$serial_in"
exec {qmp_fd}<>"$qmp_in"
nc -lU "$serial_sock" <"$serial_in" >"$run_dir/virtio-rx.log" 2>&1 &
listener_pid=$!
for ((attempt = 0; attempt < 200; attempt++)); do
    [[ -S $serial_sock ]] && break
    kill -0 "$listener_pid" 2>/dev/null || fail 'virtio-serial listener exited'
    sleep 0.05
done
[[ -S $serial_sock ]] || fail 'virtio-serial listener did not become ready'

positive_log=$run_dir/positive-reset.log
qmp_log=$run_dir/qmp.log
qemu_args=(
    "${base_args[@]}"
    -drive "if=sd,index=0,format=raw,file=$positive_media"
    -audiodev "wav,id=cangyao-audio,path=$tmp/audio.wav"
    -device 'i2c-ddc,bus=i2c-bus.3,address=0x50'
    -drive "if=none,id=dwc2,file=$run_dir/dwc2.raw,format=raw"
    -device 'usb-storage,bus=usb-bus.0,drive=dwc2'
    -drive "if=none,id=nvme,file=$run_dir/nvme.raw,format=raw"
    -device 'nvme-ns,bus=cangyao-nvme,drive=nvme,nsid=1'
    -drive "if=none,id=ufs,file=$run_dir/ufs.raw,format=raw"
    -device 'ufs-lu,bus=cangyao-ufs,drive=ufs,lun=0'
    -chardev "socket,id=vserial,path=$serial_sock"
    -device 'virtserialport,bus=cangyao-vserial.0,chardev=vserial,name=org.cangyao.control'
    -qmp "unix:$qmp_sock,server=on,wait=off"
)
printf '%q ' "$qemu" "${qemu_args[@]}" >"$run_dir/positive-reset.command.txt"
printf '\n' >>"$run_dir/positive-reset.command.txt"
"$qemu" "${qemu_args[@]}" >"$positive_log" 2>&1 &
qemu_pid=$!
for ((attempt = 0; attempt < 200; attempt++)); do
    [[ -S $qmp_sock ]] && break
    kill -0 "$qemu_pid" 2>/dev/null || fail 'QEMU exited before QMP was ready'
    sleep 0.05
done
[[ -S $qmp_sock ]] || fail 'QMP socket did not become ready'
nc -U "$qmp_sock" <"$qmp_in" >"$qmp_log" 2>&1 &
qmp_pid=$!
printf '%s\n' '{"execute":"qmp_capabilities"}' >&"$qmp_fd"
for ((attempt = 0; attempt < 200; attempt++)); do
    rg -q '"return"\s*:\s*\{\s*\}' "$qmp_log" 2>/dev/null && break
    kill -0 "$qemu_pid" 2>/dev/null || fail 'QEMU exited during QMP negotiation'
    sleep 0.05
done
rg -q '"return"\s*:\s*\{\s*\}' "$qmp_log" || fail 'QMP negotiation failed'

count_marker()
{
    local marker=$1 file=$2
    awk -v marker="$marker" '
        {
            rest = $0
            while ((position = index(rest, marker)) != 0) {
                count++
                rest = substr(rest, position + length(marker))
            }
        }
        END { print count + 0 }
    ' "$file"
}

guest_cycles_complete()
{
    local wanted=$1
    awk -v wanted="$wanted" '
        { sub(/\r$/, "", $0) }
        index($0, "buildroot login:") { login[cycle] = 1 }
        index($0, "BR:START") { cycle++; next }
        cycle > 0 && index($0, "SPL:HANDOFF") { handoff[cycle] = 1 }
        cycle > 0 && index($0, "OpenSBI") { opensbi[cycle] = 1 }
        cycle > 0 && index($0, "U-Boot") { uboot[cycle] = 1 }
        cycle > 0 && index($0, "Linux version") { linux[cycle] = 1 }
        cycle > 0 && index($0, "smp: Brought up 1 node, 8 CPUs") { smp[cycle] = 1 }
        cycle > 0 && index($0, "CANGYAO_GUEST_PROBE_PASS") { probes[cycle]++ }
        END {
            if (cycle < wanted) exit 1
            for (i = 1; i <= wanted; i++) {
                if (!handoff[i] || !opensbi[i] || !uboot[i] || !linux[i] ||
                    !smp[i] || probes[i] < 2 || !login[i]) exit 1
            }
        }
    ' "$positive_log"
}

wait_for_guest()
{
    local wanted=$1 deadline=$((SECONDS + positive_timeout)) ready
    while ((SECONDS < deadline)); do
        ready=$(count_marker 'CANGYAO_GUEST_IO_VSERIAL_READY_PHASE=' "$positive_log")
        while ((serial_sent < ready)); do
            printf '%s' 'CANGYAO-HOST-TO-GUEST' >&"$serial_fd"
            serial_sent=$((serial_sent + 1))
        done
        if rg -q 'Unhandled exception|Kernel panic|CANGYAO_GUEST_.*FAIL' "$positive_log"; then
            fail 'positive boot reported a guest probe or boot failure'
        fi
        if guest_cycles_complete "$wanted"; then
            return 0
        fi
        kill -0 "$qemu_pid" 2>/dev/null || fail 'QEMU exited before guest init'
        sleep 0.1
    done
    fail "guest did not complete BootROM cycle $wanted within ${positive_timeout}s"
}

serial_sent=0
wait_for_guest 1
printf '%s\n' '{"execute":"system_reset"}' >&"$qmp_fd"
wait_for_guest 2
if rg -q 'irq .*: nobody cared|Disabling IRQ #[0-9]+|rcu:.*stall|rcu_preempt detected stalls' \
    "$positive_log"; then
    fail 'positive BootROM cycles reported an IRQ or RCU health failure'
else
    irq_health_rc=$?
    [[ $irq_health_rc == 1 ]] || fail "could not scan positive IRQ/RCU health log (rg exit $irq_health_rc)"
fi
printf '%s\n' '{"execute":"quit"}' >&"$qmp_fd"
wait "$qemu_pid" || fail 'QEMU exited nonzero after the successful reset boots'
qemu_pid=

[[ $(sha256sum "$sealed_media" | awk '{print $1}') == "$sealed_media_sha" ]] ||
    fail 'BootROM acceptance changed the sealed default media'
[[ $(sha256sum "$startup_media" | awk '{print $1}') == "$sealed_media_sha" ]] ||
    fail 'startup guards changed their private input media'
[[ $(stat -c %s "$positive_media") == 139460608 ]] ||
    fail 'private eMMC media changed its declared 133 MiB size'
(cd "$run_dir" && sha256sum dwc2.raw nvme.raw ufs.raw) \
    >"$run_dir/aux-artifacts.final.sha256"
(cd "$run_dir" && sha256sum positive-media.raw) \
    >"$run_dir/positive-media.final.sha256"
(cd "$package_root" && sha256sum -c provenance/bootrom-inputs.sha256) \
    >"$run_dir/bootrom-inputs.final.log" ||
    fail 'packaged BootROM inputs changed during acceptance'
{
    printf 'format=cangyao-bootrom-package-acceptance-v1\n'
    printf 'profile=128MiB RAM, 11 QEMU CPUs, 8 Linux application harts\n'
    printf 'media=133MiB, 2MiB boot0, 2MiB boot1, 1MiB RPMB, 128MiB user\n'
    printf 'media_negative_controls=12/12 PASS\n'
    printf 'startup_guards=9/9 PASS\n'
    printf 'bootrom_to_linux_smp8_probe_login_cycles=2/2 PASS\n'
    printf 'sealed_default_media_sha256=%s\n' "$sealed_media_sha"
    printf 'sealed_default_media_unchanged=PASS\n'
    printf 'packaged_bootrom_inputs_unchanged=PASS\n'
    printf 'execution_cwd=%s\n' "$PWD"
    printf 'validation=QEMU-only\n'
} >"$run_dir/result.env"
(
    cd "$run_dir"
    find . -type f ! -path './artifacts.sha256' -print | LC_ALL=C sort |
        while IFS= read -r path; do sha256sum -- "$path"; done
) >"$run_dir/artifacts.sha256"
(cd "$run_dir" && sha256sum -c artifacts.sha256) >/dev/null ||
    fail 'BootROM acceptance evidence hashes did not verify'
printf 'Cangyao BootROM package checks PASS: 12/12 media negatives; 9/9 startup guards; two ROM-to-Linux cycles. Evidence: %s\n' \
    "$run_dir"
