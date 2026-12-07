#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
set -euo pipefail

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
qemu_root=$(cd "$script_dir/.." && pwd)
workspace_root=$(cd "$qemu_root/.." && pwd)
qemu_bin=${CANGYAO_QEMU:-"$qemu_root/build/qemu-system-riscv64"}
opensbi_bin=${CANGYAO_OPENSBI:-"$workspace_root/opensbi/build/cangyao-autoboot-20261003/platform/generic/firmware/fw_dynamic.bin"}
uboot_bin=${CANGYAO_UBOOT:-"$workspace_root/u-boot/build/cangyao-bootrom-20261012/u-boot.bin"}
uboot_config_override=${CANGYAO_UBOOT_CONFIG:-}
old_emmc=${CANGYAO_OLD_EMMC:-"/tmp/cangyao-bsp-release-20261009.F70bmj/bundle-fixed/images/cangyao-emmc.raw"}
evidence_root=${CANGYAO_BOOTROM_EVIDENCE_DIR:-"$qemu_root/.omo/evidence/cangyao-bootrom-20261011/runs"}
ram_size=${CANGYAO_BOOTROM_RAM:-128M}
negative_timeout=${CANGYAO_BOOTROM_NEGATIVE_TIMEOUT:-10}
positive_timeout=${CANGYAO_BOOTROM_TIMEOUT:-300}

fail()
{
    printf 'Cangyao BootROM check failed: %s\n' "$*" >&2
    exit 1
}

if [[ ${1:-} == --help ]]; then
    printf '%s\n' \
        'Usage: scripts/check-cangyao-bootrom.sh' \
        'Builds the independent ROM/SPL, packages a new boot0, and checks' \
        'ROM-only boot, corruption rejection, Linux init, and QMP reset.' \
        'The original eMMC image is read-only input; evidence is kept in a' \
        'unique directory under .omo/evidence/cangyao-bootrom-20261011/runs.' \
        'Environment: CANGYAO_QEMU, CANGYAO_OPENSBI, CANGYAO_UBOOT,' \
        'CANGYAO_UBOOT_CONFIG, CANGYAO_OLD_EMMC, CANGYAO_BOOTROM_EVIDENCE_DIR,' \
        'CANGYAO_BOOTROM_RAM (default 128M), CANGYAO_BOOTROM_TIMEOUT,' \
        'CANGYAO_BOOTROM_NEGATIVE_TIMEOUT.'
    exit 0
fi
[[ $# == 0 ]] || fail 'unexpected arguments'
[[ $negative_timeout =~ ^[1-9][0-9]*$ ]] || fail 'negative timeout must be positive'
[[ $positive_timeout =~ ^[1-9][0-9]*$ ]] || fail 'positive timeout must be positive'

for tool in make dtc timeout sha256sum stat dd truncate cp realpath rg nc awk dirname; do
    command -v "$tool" >/dev/null || fail "required tool unavailable: $tool"
done
for input in "$qemu_bin" "$opensbi_bin" "$uboot_bin" "$old_emmc"; do
    [[ -f $input && -r $input ]] || fail "missing regular input: $input"
done
[[ -x $qemu_bin ]] || fail 'QEMU is not executable'
[[ $(stat -Lc %s "$old_emmc") == 137363456 ]] ||
    fail 'old eMMC input must be the original 131 MiB image'
for input in "$qemu_bin" "$opensbi_bin" "$uboot_bin" "$old_emmc" "$evidence_root"; do
    case "$input" in
        *','*|*' '*|*$'\t'*|*'"'*|*\\*)
            fail "unsupported QEMU path: $input"
            ;;
    esac
done

qemu_bin=$(realpath "$qemu_bin")
opensbi_bin=$(realpath "$opensbi_bin")
uboot_bin=$(realpath "$uboot_bin")
old_emmc=$(realpath "$old_emmc")
if [[ -n $uboot_config_override ]]; then
    [[ -f $uboot_config_override && -r $uboot_config_override ]] ||
        fail "missing U-Boot config: $uboot_config_override"
    uboot_config=$(realpath "$uboot_config_override")
else
    uboot_config=$(dirname "$uboot_bin")/.config
    [[ -f $uboot_config && -r $uboot_config ]] &&
        uboot_config=$(realpath "$uboot_config") || uboot_config=
fi
mkdir -p "$evidence_root"
evidence_root=$(realpath "$evidence_root")
run_dir=$(mktemp -d "$evidence_root/$(date -u +%Y%m%dT%H%M%SZ)-$$.XXXXXX")
firmware_dir=$run_dir/firmware
rom=$firmware_dir/bootrom.bin
spl=$firmware_dir/spl.bin
packer=$firmware_dir/pack-cangyao-bootrom
boot0=$run_dir/boot0.bin
media=$run_dir/emmc.raw
blank_media=$run_dir/blank.raw
dump_media=$run_dir/dumpdtb-emmc.raw
trace_events=$run_dir/trace-events.txt
qemu_pid=
qmp_pid=
listener_pid=
qmp_fd=
serial_fd=
qmp_in=$run_dir/qmp.in
qmp_sock=
serial_in=$run_dir/virtio.in
serial_sock=
socket_dir=

stop_qemu()
{
    local pid attempt
    for pid in "$qemu_pid" "$qmp_pid" "$listener_pid"; do
        [[ -n $pid ]] || continue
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
    done
    qemu_pid=
    qmp_pid=
    listener_pid=
    if [[ -n $qmp_fd ]]; then
        exec {qmp_fd}>&-
        qmp_fd=
    fi
    if [[ -n $serial_fd ]]; then
        exec {serial_fd}>&-
        serial_fd=
    fi
    rm -f -- "$qmp_in" "$serial_in"
    if [[ -n $socket_dir ]]; then
        rm -f -- "$qmp_sock" "$serial_sock"
        rmdir -- "$socket_dir" 2>/dev/null || true
        socket_dir=
    fi
    return 0
}
trap stop_qemu EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

printf 'Evidence: %s\n' "$run_dir"
printf '%s\n' sdhci_send_command sdcard_req_addr >"$trace_events"
make -C "$qemu_root/roms/cangyao-bootrom" BUILD="$firmware_dir" \
    >"$run_dir/firmware-build.log" 2>&1 || {
        tail -80 "$run_dir/firmware-build.log" >&2
        fail 'ROM/SPL/packer build failed'
    }
[[ $(stat -Lc %s "$rom") == 16384 ]] || fail 'ROM binary must be 16 KiB'

truncate -s 133M "$dump_media"
dump_args=(
    -machine "cangyao-rv64,emmc=on,bootrom=$rom,dumpdtb=$run_dir/machine.dtb"
    -m "$ram_size" -smp 11 -S -nographic -serial none -monitor none
    -drive "if=sd,index=0,format=raw,file=$dump_media"
)
printf '%q ' "$qemu_bin" "${dump_args[@]}" >"$run_dir/dumpdtb-command.txt"
printf '\n' >>"$run_dir/dumpdtb-command.txt"
"$qemu_bin" "${dump_args[@]}" >"$run_dir/dumpdtb.log" 2>&1 || {
    cat "$run_dir/dumpdtb.log" >&2
    fail 'QEMU could not generate the offline DTB'
}
dtc -I dtb -O dtb -o "$run_dir/machine.compact.dtb" "$run_dir/machine.dtb" \
    >"$run_dir/dtc.log" 2>&1 || fail 'could not compact the QEMU DTB'
dtc -I dtb -O dts -o "$run_dir/machine.dts" "$run_dir/machine.dtb" \
    >>"$run_dir/dtc.log" 2>&1 || fail 'could not inspect the QEMU DTB'
uart_width_count=$(rg -c 'reg-io-width = <0x0?1>;' "$run_dir/machine.dts" || true)
[[ ${uart_width_count:-0} == 10 ]] ||
    fail "expected byte-wide register access on all ten UARTs, got ${uart_width_count:-0}"

"$packer" "$spl" "$opensbi_bin" "$uboot_bin" \
    "$run_dir/machine.compact.dtb" "$boot0" >"$run_dir/pack.log" 2>&1 || {
        cat "$run_dir/pack.log" >&2
        fail 'boot0 packaging failed'
    }
truncate -s 133M "$media"
dd if="$boot0" of="$media" bs=1M seek=0 conv=notrunc status=none
dd if="$old_emmc" of="$media" bs=1M skip=1 count=1 seek=2 \
    conv=notrunc status=none
dd if="$old_emmc" of="$media" bs=1M skip=2 count=1 seek=4 \
    conv=notrunc status=none
dd if="$old_emmc" of="$media" bs=1M skip=3 count=128 seek=5 \
    conv=notrunc status=none
truncate -s 133M "$blank_media"
artifact_inputs=(
    "$qemu_bin" "$rom" "$spl" "$packer" "$opensbi_bin" "$uboot_bin" \
    "$old_emmc" "$boot0" "$media" "$run_dir/machine.compact.dtb" \
    "$script_dir/check-cangyao-bootrom.sh" \
    "$qemu_root/hw/riscv/cangyao_rv64.c" \
    "$qemu_root/include/hw/riscv/cangyao_rv64.h" \
    "$qemu_root/tests/qtest/cangyao-rv64-test.c" \
    "$qemu_root"/roms/cangyao-bootrom/* \
    "$workspace_root/u-boot/arch/riscv/dts/cangyao-soc.dtsi" \
    "$workspace_root/u-boot/configs/cangyao-rv64_smode_defconfig"
)
if [[ -n $uboot_config ]]; then
    artifact_inputs+=("$uboot_config")
fi
sha256sum "${artifact_inputs[@]}" >"$run_dir/artifacts.sha256"
printf '%s\n' "${uboot_config:-not supplied}" >"$run_dir/uboot-config-input.txt"
git -C "$qemu_root" rev-parse HEAD >"$run_dir/qemu-head.txt"
git -C "$workspace_root/u-boot" rev-parse HEAD >"$run_dir/uboot-head.txt"

machine_arg="cangyao-rv64,emmc=on,bootrom=$rom"
base_args=(
    -machine "$machine_arg" -m "$ram_size" -smp 11
    -display none -monitor none -serial stdio
)

run_halted_case()
{
    local name=$1 case_media=$2 expected=$3 forbidden=${4:-}
    local log=$run_dir/$name.log
    local trace=$run_dir/$name.trace
    local -a args=(
        "${base_args[@]}"
        -drive "if=sd,index=0,format=raw,file=$case_media"
        -trace "events=$trace_events,file=$trace"
    )
    local result

    printf '%q ' "$qemu_bin" "${args[@]}" >"$run_dir/$name-command.txt"
    printf '\n' >>"$run_dir/$name-command.txt"
    set +e
    timeout --signal=TERM --kill-after=3 "$negative_timeout" \
        "$qemu_bin" "${args[@]}" >"$log" 2>&1
    result=$?
    set -e
    [[ $result == 124 ]] || fail "$name did not halt after its explicit rejection (exit $result)"
    rg -Fq "$expected" "$log" || fail "$name missed expected marker: $expected"
    if [[ -n $forbidden ]]; then
        if rg -Fq "$forbidden" "$log"; then
            fail "$name reached forbidden later-stage marker: $forbidden"
        fi
    fi
    printf 'PASS %s: %s\n' "$name" "$expected"
}

run_halted_case blank-media "$blank_media" 'BR:FAIL:HEADER_INVALID' 'SPL:START'

run_manifest_mutation()
{
    local mode=$1 name=$2 expected=$3 forbidden=$4
    local mutated=$run_dir/$name-boot0.bin
    local case_media=$run_dir/negative-media/$name.raw

    mkdir -p "$run_dir/negative-media"
    "$packer" --mutate "$boot0" "$mutated" "$mode" \
        >"$run_dir/$name-mutate.log" 2>&1 || fail "$name mutation failed"
    cp --reflink=auto --sparse=always "$media" "$case_media"
    dd if="$mutated" of="$case_media" bs=1M count=2 conv=notrunc \
        status=none
    sha256sum "$mutated" "$case_media" >"$run_dir/$name.sha256"
    run_halted_case "$name" "$case_media" "$expected" "$forbidden"
}

run_manifest_mutation header header-corrupt 'BR:FAIL:HEADER_INVALID' 'SPL:START'
run_manifest_mutation header-crc header-crc-corrupt 'BR:FAIL:HEADER_INVALID' 'SPL:START'
run_manifest_mutation bounds descriptor-out-of-range 'BR:FAIL:HEADER_INVALID' 'SPL:START'
run_manifest_mutation length descriptor-too-large 'BR:FAIL:HEADER_INVALID' 'SPL:START'
run_manifest_mutation spl spl-payload-corrupt 'BR:FAIL:SPL_CRC' 'SPL:START'
run_manifest_mutation firmware opensbi-payload-corrupt \
    'SPL:FAIL:OPENSBI_CRC' 'SPL:UBOOT_OK'

run_startup_rejection()
{
    local name=$1 expected=$2 machine=$3 memory=$4
    shift 4
    local log=$run_dir/$name.log
    local -a args=(
        -machine "$machine" -m "$memory" -smp 11 -S
        -display none -monitor none -serial none
        -drive "if=sd,index=0,format=raw,file=$media"
        "$@"
    )
    local result

    printf '%q ' "$qemu_bin" "${args[@]}" >"$run_dir/$name-command.txt"
    printf '\n' >>"$run_dir/$name-command.txt"
    set +e
    timeout --signal=TERM --kill-after=3 "$negative_timeout" \
        "$qemu_bin" "${args[@]}" >"$log" 2>&1
    result=$?
    set -e
    [[ $result != 0 && $result != 124 ]] ||
        fail "$name did not fail promptly (exit $result)"
    rg -Fq "$expected" "$log" ||
        fail "$name missed expected startup rejection: $expected"
    printf 'PASS %s: %s\n' "$name" "$expected"
}

loader_rejection='bootrom mode rejects host firmware, kernel, shim, initrd, DTB, and append options'
run_startup_rejection host-bios "$loader_rejection" "$machine_arg" \
    "$ram_size" -bios /dev/null
run_startup_rejection host-kernel "$loader_rejection" "$machine_arg" \
    "$ram_size" -kernel /dev/null
run_startup_rejection host-shim "$loader_rejection" "$machine_arg" \
    "$ram_size" -kernel /dev/null -shim /dev/null
run_startup_rejection host-initrd "$loader_rejection" "$machine_arg" \
    "$ram_size" -kernel /dev/null -initrd /dev/null
run_startup_rejection host-dtb "$loader_rejection" "$machine_arg" \
    "$ram_size" -dtb /dev/null
run_startup_rejection host-append "$loader_rejection" "$machine_arg" \
    "$ram_size" -kernel /dev/null -append cangyao-bootrom-guard
run_startup_rejection no-emmc \
    'bootrom mode requires emmc=on and an SDHCI0 backend' \
    "cangyao-rv64,emmc=off,bootrom=$rom" "$ram_size"
run_startup_rejection insufficient-ram \
    'bootrom mode requires at least 99 MiB of RAM' "$machine_arg" 98M

missing_log=$run_dir/missing-media.log
missing_args=("${base_args[@]}")
printf '%q ' "$qemu_bin" "${missing_args[@]}" >"$run_dir/missing-media-command.txt"
printf '\n' >>"$run_dir/missing-media-command.txt"
set +e
timeout --signal=TERM --kill-after=3 "$negative_timeout" \
    "$qemu_bin" "${missing_args[@]}" >"$missing_log" 2>&1
missing_result=$?
set -e
if [[ $missing_result == 124 ]]; then
    rg -Fq 'BR:FAIL:SDHCI_INIT' "$missing_log" ||
        fail 'missing-media timeout did not include the BootROM SDHCI failure'
else
    [[ $missing_result != 0 ]] || fail 'missing-media QEMU unexpectedly exited successfully'
    rg -Fq 'eMMC machine requires an SD drive backend' "$missing_log" ||
        fail 'missing-media startup did not include the eMMC backend diagnostic'
fi
if rg -q 'BR:SPL_READY|SPL:START' "$missing_log"; then
    fail 'missing-media run unexpectedly reached SPL'
fi
printf 'PASS missing-media: rejected before SPL (exit %s)\n' "$missing_result"

positive_log=$run_dir/positive-reset.log
positive_trace=$run_dir/positive-reset.trace
qmp_log=$run_dir/qmp.log
virtio_rx_log=$run_dir/virtio-rx.log
for device in dwc2 nvme ufs; do
    truncate -s 16M "$run_dir/$device.raw"
done
sha256sum "$run_dir/dwc2.raw" "$run_dir/nvme.raw" "$run_dir/ufs.raw" \
    >"$run_dir/aux-artifacts.initial.sha256"
socket_dir=$(mktemp -d /tmp/cybr.XXXXXX)
qmp_sock=$socket_dir/qmp.sock
serial_sock=$socket_dir/virtio.sock
mkfifo "$serial_in"
exec {serial_fd}<>"$serial_in"
nc -lU "$serial_sock" <"$serial_in" >"$virtio_rx_log" 2>&1 &
listener_pid=$!
for ((attempt = 0; attempt < 200; attempt++)); do
    [[ -S $serial_sock ]] && break
    kill -0 "$listener_pid" 2>/dev/null || fail 'virtio-serial listener exited'
    sleep 0.05
done
[[ -S $serial_sock ]] || fail 'virtio-serial listener did not become ready'
qmp_args=(
    "${base_args[@]}"
    -drive "if=sd,index=0,format=raw,file=$media"
    -audiodev "wav,id=cangyao-audio,path=$run_dir/audio.wav"
    -device 'i2c-ddc,bus=i2c-bus.3,address=0x50'
    -drive "if=none,id=dwc2,file=$run_dir/dwc2.raw,format=raw"
    -device 'usb-storage,bus=usb-bus.0,drive=dwc2'
    -drive "if=none,id=nvme,file=$run_dir/nvme.raw,format=raw"
    -device 'nvme-ns,bus=cangyao-nvme,drive=nvme,nsid=1'
    -drive "if=none,id=ufs,file=$run_dir/ufs.raw,format=raw"
    -device 'ufs-lu,bus=cangyao-ufs,drive=ufs,lun=0'
    -chardev "socket,id=vserial,path=$serial_sock"
    -device 'virtserialport,bus=cangyao-vserial.0,chardev=vserial,name=org.cangyao.control'
    -trace "events=$trace_events,file=$positive_trace"
    -qmp "unix:$qmp_sock,server=on,wait=off"
)
printf '%q ' "$qemu_bin" "${qmp_args[@]}" >"$run_dir/positive-reset-command.txt"
printf '\n' >>"$run_dir/positive-reset-command.txt"
mkfifo "$qmp_in"
exec {qmp_fd}<>"$qmp_in"
timeout --signal=TERM --kill-after=5 "$positive_timeout" \
    "$qemu_bin" "${qmp_args[@]}" >"$positive_log" 2>&1 &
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
        cycle > 0 && index($0, "smp: Brought up 1 node, 8 CPUs") {
            smp[cycle] = 1
        }
        cycle > 0 && index($0, "CANGYAO_GUEST_PROBE_PASS") {
            probes[cycle]++
        }
        END {
            if (cycle < wanted) exit 1
            for (i = 1; i <= wanted; i++) {
                if (!login[i] || probes[i] < 2) exit 1
            }
            exit 0
        }
    ' "$positive_log"
}

wait_for_guest()
{
    local wanted=$1 deadline=$((SECONDS + positive_timeout)) ready

    while ((SECONDS < deadline)); do
        ready=$(count_marker 'CANGYAO_GUEST_IO_VSERIAL_READY_PHASE=' \
            "$positive_log")
        while ((serial_sent < ready)); do
            printf 'CANGYAO-HOST-TO-GUEST' >&"$serial_fd"
            serial_sent=$((serial_sent + 1))
        done
        if rg -q 'Unhandled exception|Kernel panic|CANGYAO_GUEST_.*FAIL' \
            "$positive_log"; then
            fail 'positive boot reported a guest probe or boot failure'
        fi
        if guest_cycles_complete "$wanted"; then
            return 0
        fi
        kill -0 "$qemu_pid" 2>/dev/null || fail 'QEMU exited before guest init'
        sleep 0.1
    done
    fail "guest did not complete boot $wanted within ${positive_timeout}s"
}

serial_sent=0
wait_for_guest 1
awk '
    { sub(/\r$/, "", $0) }
    index($0, "buildroot login:") { login[cycle] = 1 }
    index($0, "BR:START") { cycle++; next }
    cycle < 1 || cycle > 2 { next }
    index($0, "SPL:HANDOFF") { handoff[cycle] = 1 }
    index($0, "OpenSBI") { opensbi[cycle] = 1 }
    index($0, "U-Boot") { uboot[cycle] = 1 }
    index($0, "Linux version") { linux[cycle] = 1 }
    index($0, "smp: Brought up 1 node, 8 CPUs") { smp[cycle] = 1 }
    index($0, "CANGYAO_GUEST_PROBE_PASS") { probes[cycle]++ }
    END {
        if (cycle < 1 || !handoff[1] || !opensbi[1] || !uboot[1] ||
            !linux[1] || !smp[1] || probes[1] < 2 || !login[1]) exit 1
    }
' "$positive_log" || fail 'boot 1 did not reach a fully validated Linux userspace'
printf '%s\n' '{"execute":"system_reset"}' >&"$qmp_fd"
wait_for_guest 2
awk '
    { sub(/\r$/, "", $0) }
    cycle == 2 && index($0, "buildroot login:") { login = 1 }
    index($0, "BR:START") { cycle++; next }
    cycle != 2 { next }
    index($0, "SPL:HANDOFF") { handoff = 1 }
    index($0, "OpenSBI") { opensbi = 1 }
    index($0, "U-Boot") { uboot = 1 }
    index($0, "Linux version") { linux = 1 }
    index($0, "smp: Brought up 1 node, 8 CPUs") { smp = 1 }
    index($0, "CANGYAO_GUEST_PROBE_PASS") { probes++ }
    END { exit !(cycle >= 2 && handoff && opensbi && uboot && linux && smp &&
                 probes >= 2 && login) }
' "$positive_log" || fail 'system reset boot missed a BootROM-to-userspace marker'
rg -q 'sdcard_req_addr req 0x200 addr 0x200' "$positive_trace" ||
    fail 'trace did not show byte-addressed CMD17 sector 1'
rg -q 'sdhci_send_command CMD17' "$positive_trace" ||
    fail 'trace did not include CMD17 reads'
printf '%s\n' '{"execute":"quit"}' >&"$qmp_fd"
wait "$qemu_pid" || fail 'QEMU exited nonzero after the successful reset boots'
qemu_pid=
sha256sum "$run_dir/dwc2.raw" "$run_dir/nvme.raw" "$run_dir/ufs.raw" \
    >"$run_dir/aux-artifacts.final.sha256"
sha256sum "$media" >"$run_dir/emmc.final.sha256"

printf '%s\n' \
    'QEMU BootROM run: PASS' \
    'Machine: cangyao-rv64 alias (version 1.3), emmc=on, bootrom=FILE' \
    "RAM: $ram_size; QEMU CPUs: 11; application harts in FDT: 8" \
    'Boot media: 2 MiB boot0 + 2 MiB boot1 + 1 MiB RPMB + 128 MiB user area' \
    'Boot chain: ROM -> SPL -> OpenSBI -> U-Boot -> Linux init and guest probes' \
    'Startup guards: host loader options, emmc=off and RAM below 99 MiB rejected' \
    'Reset: two complete BootROM, SMP8, guest-probe and login cycles observed' \
    'Negative cases: blank, corrupt header, corrupt header CRC, out-of-range and' \
    'oversized descriptors, corrupt SPL and OpenSBI payloads, missing media' \
    'QEMU only. This run does not validate physical hardware or DDR training.' \
    >"$run_dir/status.txt"
printf 'Cangyao BootROM checks PASS: 8/8 negative checks; 8/8 startup guards; two Linux guest-probe cycles. Evidence: %s\n' \
    "$run_dir"
