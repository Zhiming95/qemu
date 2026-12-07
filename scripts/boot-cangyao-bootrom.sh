#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
set -euo pipefail

if (($#)); then
    printf 'usage: %s\n' "${0##*/}" >&2
    exit 2
fi

package_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
qemu=$package_root/bin/qemu-system-riscv64
rom=$package_root/firmware/bootrom/bootrom.bin
sealed_media=${CANGYAO_BOOTROM_MEDIA_INPUT:-$package_root/images/cangyao-bootrom-emmc.raw}
[[ -x $qemu && -r $rom && -r $sealed_media ]] || {
    printf 'BootROM package is incomplete\n' >&2
    exit 1
}
[[ $(stat -c %s "$sealed_media") == 139460608 ]] || {
    printf 'BootROM eMMC input must be exactly 133 MiB: %s\n' "$sealed_media" >&2
    exit 1
}
for path in "$qemu" "$rom" "$sealed_media"; do
    case $path in *[[:space:]]*|*','*|*'"'*|*$'\\'*)
        printf 'unsupported QEMU input path: %s\n' "$path" >&2
        exit 1
        ;;
    esac
done
for tool in cp mkfifo mktemp nc rm sleep stat tee truncate; do
    command -v "$tool" >/dev/null 2>&1 || {
        printf 'required host tool is missing: %s\n' "$tool" >&2
        exit 1
    }
done

work=$(mktemp -d "${TMPDIR:-/tmp}/cangyao-bootrom.XXXXXX")
trap 'rm -rf -- "$work"' EXIT
socket_dir=$work/socket
mkdir -p "$socket_dir"
media=$work/cangyao-bootrom-emmc.raw
cp --sparse=always "$sealed_media" "$media"
[[ $(stat -c %s "$media") == 139460608 ]] || {
    printf 'private BootROM eMMC copy has the wrong size\n' >&2
    exit 1
}
for device in dwc2 nvme ufs; do
    truncate -s 16M "$work/$device.raw"
done
: >"$work/audio.wav"
mkfifo "$socket_dir/virtio.in"
exec {serial_fd}<>"$socket_dir/virtio.in"
listener_pid=
qemu_pid=
output_fd=
output_reader_pid=

cleanup()
{
    local pid attempt
    for pid in "$qemu_pid" "$listener_pid"; do
        [[ -n $pid ]] || continue
        if kill -0 "$pid" 2>/dev/null; then
            kill "$pid" 2>/dev/null || true
            for ((attempt = 0; attempt < 30; attempt++)); do
                kill -0 "$pid" 2>/dev/null || break
                sleep 0.1
            done
            if kill -0 "$pid" 2>/dev/null; then
                kill -KILL "$pid" 2>/dev/null || true
            fi
        fi
        wait "$pid" 2>/dev/null || true
    done
    if [[ -n $output_fd ]]; then
        exec {output_fd}>&-
        output_fd=
    fi
    if [[ -n $output_reader_pid ]]; then
        wait "$output_reader_pid" 2>/dev/null || true
        output_reader_pid=
    fi
    if [[ -n ${serial_fd:-} ]]; then
        exec {serial_fd}>&-
        serial_fd=
    fi
    rm -rf -- "$work"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

if [[ $work == *[[:space:]]* || $work == *','* || $work == *'"'* ||
      $work == *$'\\'* ]]; then
    printf 'unsupported runtime work path: %s\n' "$work" >&2
    exit 1
fi
virtio_rx_log=${CANGYAO_BOOTROM_VSERIAL_LOG:-$work/virtio-rx.log}
boot_log=${CANGYAO_BOOTROM_LOG:-$work/boot.log}
nc -lU "$socket_dir/virtio.sock" <"$socket_dir/virtio.in" \
    >"$virtio_rx_log" &
listener_pid=$!
for ((attempt = 0; attempt < 200; attempt++)); do
    [[ -S $socket_dir/virtio.sock ]] && break
    kill -0 "$listener_pid" 2>/dev/null || {
        printf 'virtio-serial listener exited before becoming ready\n' >&2
        exit 1
    }
    sleep 0.05
done
[[ -S $socket_dir/virtio.sock ]] || {
    printf 'virtio-serial listener did not become ready\n' >&2
    exit 1
}

display_and_ack()
{
    local line
    while IFS= read -r line || [[ -n $line ]]; do
        printf '%s\n' "$line"
        if [[ $line == *CANGYAO_GUEST_IO_VSERIAL_READY_PHASE=* ]]; then
            printf '%s' 'CANGYAO-HOST-TO-GUEST' >&"$serial_fd"
        fi
    done
}
exec {output_fd}> >(tee "$boot_log" | display_and_ack)
output_reader_pid=$!
args=(
    -machine "cangyao-rv64,emmc=on,bootrom=$rom"
    -m 128M -smp 11 -display none -monitor none -serial stdio
    -audiodev "wav,id=cangyao-audio,path=$work/audio.wav"
    -drive "if=sd,index=0,format=raw,file=$media"
    -device 'i2c-ddc,bus=i2c-bus.3,address=0x50'
    -drive "if=none,id=dwc2,file=$work/dwc2.raw,format=raw"
    -device 'usb-storage,bus=usb-bus.0,drive=dwc2'
    -drive "if=none,id=nvme,file=$work/nvme.raw,format=raw"
    -device 'nvme-ns,bus=cangyao-nvme,drive=nvme,nsid=1'
    -drive "if=none,id=ufs,file=$work/ufs.raw,format=raw"
    -device 'ufs-lu,bus=cangyao-ufs,drive=ufs,lun=0'
    -chardev "socket,id=vserial,path=$socket_dir/virtio.sock"
    -device 'virtserialport,bus=cangyao-vserial.0,chardev=vserial,name=org.cangyao.control'
)
printf 'BootROM profile: 128 MiB RAM, 11 QEMU CPUs; ROM and eMMC are package inputs.\n'
printf 'The sealed default media is copied into a private writable file before QEMU starts.\n'
"$qemu" "${args[@]}" <&0 >&"$output_fd" 2>&1 &
qemu_pid=$!
set +e
wait "$qemu_pid"
qemu_status=$?
set -e
qemu_pid=
if [[ -n $output_fd ]]; then
    exec {output_fd}>&-
    output_fd=
fi
trap - EXIT
cleanup
exit "$qemu_status"
