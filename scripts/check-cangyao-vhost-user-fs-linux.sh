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
virtiofsd_bin=${CANGYAO_VIRTIOFSD:-/usr/libexec/virtiofsd}
fixture=${CANGYAO_VHOST_USER_FS_INIT:-"$qemu_root/tests/data/cangyao-vhost-user-fs-init"}
evidence_root=${CANGYAO_VHOST_USER_FS_EVIDENCE_DIR:-"$qemu_root/.omo/evidence/cangyao-vhost-user-fs"}
case_timeout=${CANGYAO_VHOST_USER_FS_TIMEOUT:-60}

fail() { printf 'Cangyao Linux vhost-user-fs verification failed: %s\n' "$*" >&2; exit 1; }
require_file() { [[ -f $1 ]] || fail "$2 does not exist: $1"; }
require_executable() { [[ -x $1 ]] || fail "$2 is not executable: $1"; }
[[ $case_timeout =~ ^[1-9][0-9]*$ ]] || fail "timeout must be a positive integer: $case_timeout"
require_file "$qemu_bin" QEMU; require_file "$opensbi_bin" OpenSBI
require_file "$uboot_bin" U-Boot; require_file "$kernel_image" 'Linux Image'
require_file "$base_initrd" 'Buildroot initramfs'; require_file "$fixture" 'init fixture'
require_file "$virtiofsd_bin" virtiofsd; require_executable "$qemu_bin" QEMU
require_executable "$virtiofsd_bin" virtiofsd
command -v cpio >/dev/null || fail 'cpio is required'
command -v nc >/dev/null || fail 'nc with Unix socket support is required'
kernel_build_dir=$(cd "$(dirname "$kernel_image")/../../.." && pwd)
kernel_config=$kernel_build_dir/.config
kernel_defconfig=$workspace_root/linux/arch/riscv/configs/cangyao_rv64_defconfig
require_file "$kernel_config" 'Linux build configuration'
require_file "$kernel_defconfig" 'Linux Cangyao defconfig'
for symbol in CONFIG_VIRTIO CONFIG_VIRTIO_PCI CONFIG_FUSE_FS CONFIG_VIRTIO_FS; do
    rg -q "^${symbol}=y$" "$kernel_config" || fail "Linux lacks ${symbol}=y"
done

run_id=$(date -u +%Y%m%dT%H%M%SZ)-$$
run_root=$evidence_root/$run_id
staging=$(mktemp -d "${TMPDIR:-/tmp}/cangyao-vfs-initramfs.XXXXXX")
socket_root=$(mktemp -d "${TMPDIR:-/tmp}/cangyao-vfs-sockets.XXXXXX")
active_pids=()
track() { active_pids+=("$1"); }
cleanup() {
    local pid
    for pid in "${active_pids[@]}"; do kill "$pid" 2>/dev/null || true; done
    for pid in "${active_pids[@]}"; do wait "$pid" 2>/dev/null || true; done
    rm -rf "$staging" "$socket_root"
}
trap cleanup EXIT; trap 'exit 129' HUP; trap 'exit 130' INT; trap 'exit 143' TERM

mkdir -p "$run_root/shared"
printf 'cangyao-host-payload\n' >"$run_root/shared/host-payload"
expected_host_sha=$(sha256sum "$run_root/shared/host-payload" | awk '{print $1}')
mkdir -p "$run_root"
gzip_extract_log=$run_root/gzip-extract.log; cpio_extract_log=$run_root/cpio-extract.log
set +e
gzip -dc "$base_initrd" 2>"$gzip_extract_log" | (cd "$staging" && cpio -idm --quiet --no-absolute-filenames 2>"$cpio_extract_log")
pipeline_status=("${PIPESTATUS[@]}"); set -e
((pipeline_status[0] == 0)) || fail "cannot decompress initramfs; see $gzip_extract_log"
if ((pipeline_status[1] != 0)); then
    [[ $(<"$cpio_extract_log") == 'cpio: dev/console: Cannot mknod: Operation not permitted' ]] || fail "cannot extract initramfs; see $cpio_extract_log"
fi
install -m 0755 "$fixture" "$staging/init"
[[ -x $staging/bin/mount && -x $staging/usr/bin/sha256sum ]] || fail 'initramfs lacks tools'
initrd_image=$run_root/vhost-user-fs-initrd.cpio.gz
(cd "$staging" && find . -print0 | cpio --null -o -H newc --owner=0:0 --quiet) | gzip -1 >"$initrd_image"
initrd_hex=$(printf '%x' "$(stat -c %s "$initrd_image")")
sha256sum "$qemu_bin" "$opensbi_bin" "$uboot_bin" "$kernel_image" "$kernel_config" "$kernel_defconfig" "$base_initrd" "$virtiofsd_bin" "$script_dir/check-cangyao-vhost-user-fs-linux.sh" "$fixture" "$initrd_image" >"$run_root/artifacts.sha256"
printf 'qemu=%s\nopensbi=%s\nuboot=%s\nkernel=%s\nkernel_config=%s\nkernel_defconfig=%s\nbase_initrd=%s\nvirtiofsd=%s\nfixture=%s\ninitrd=%s\n' "$qemu_bin" "$opensbi_bin" "$uboot_bin" "$kernel_image" "$kernel_config" "$kernel_defconfig" "$base_initrd" "$virtiofsd_bin" "$fixture" "$initrd_image" >"$run_root/inputs.env"
"$virtiofsd_bin" --version >"$run_root/virtiofsd.version"

"$virtiofsd_bin" --socket-path "$socket_root/vhost.sock" --shared-dir "$run_root/shared" --tag cangyao-vfs --sandbox none --seccomp none --cache never --inode-file-handles=never >"$run_root/virtiofsd.log" 2>&1 &
vfs_pid=$!; track "$vfs_pid"
for _ in $(seq 1 100); do [[ -S $socket_root/vhost.sock ]] && break; sleep 0.1; done
[[ -S $socket_root/vhost.sock ]] || fail 'virtiofsd did not create its socket'

serial_socket=$socket_root/serial.sock; serial_fifo=$socket_root/serial.in; mkfifo "$serial_fifo"
qemu_args=(
    "$qemu_bin" -machine 'cangyao-rv64,memory-backend=cangyao-ram,iommu=off' -m 4G
    -object 'memory-backend-memfd,id=cangyao-ram,size=4G,share=on' -nographic -monitor none
    -serial "unix:$serial_socket,server=on,wait=off" -bios "$opensbi_bin" -kernel "$uboot_bin"
    -chardev "socket,id=cangyao-vfs-chardev,path=$socket_root/vhost.sock"
    -device 'vhost-user-fs-pci,chardev=cangyao-vfs-chardev,tag=cangyao-vfs,bus=cangyao-rp2,addr=0x0'
    -device "loader,file=$kernel_image,addr=0x90400000,force-raw=on" -device "loader,file=$initrd_image,addr=0x92200000,force-raw=on"
)
"${qemu_args[@]}" >"$run_root/qemu.log" 2>&1 &
qemu_pid=$!; track "$qemu_pid"
for _ in $(seq 1 100); do [[ -S $serial_socket ]] && break; sleep 0.1; done
[[ -S $serial_socket ]] || fail 'QEMU did not create the serial socket'
nc -U "$serial_socket" <"$serial_fifo" >"$run_root/serial.log" 2>&1 &
serial_pid=$!; track "$serial_pid"; exec {serial_fd}<>"$serial_fifo"
sleep 2
printf '%s\n' 'setenv bootargs earlycon=uart8250,mmio,0xfd890000,115200n8 keep_bootcon console=ttyS0,115200' >&"$serial_fd"
printf "booti 0x90400000 0x92200000:0x%s \${fdtcontroladdr}\n" "$initrd_hex" >&"$serial_fd"
deadline=$((SECONDS + case_timeout))
while ((SECONDS < deadline)); do rg -q '^CANGYAO_VHOST_USER_FS_READY=1\r?$' "$run_root/serial.log" && break; sleep 0.2; done
rg -q '^CANGYAO_VHOST_USER_FS_LINUX=1\r?$' "$run_root/serial.log" || fail 'guest did not reach Linux fixture'
rg -q '^CANGYAO_VHOST_USER_FS_MOUNTED=1\r?$' "$run_root/serial.log" || fail 'guest did not mount virtiofs'
rg -q '^CANGYAO_VHOST_USER_FS_READY=1\r?$' "$run_root/serial.log" || fail 'guest fixture not ready'
rg -q "^CANGYAO_VHOST_USER_FS_HOST_SHA256=$expected_host_sha\r?$" "$run_root/serial.log" || fail 'host hash mismatch'
[[ -f $run_root/shared/guest-payload ]] || fail 'guest write did not reach host'
[[ $(<"$run_root/shared/guest-payload") == 'cangyao-guest-write' ]] || fail 'guest payload mismatch'
guest_sha=$(sha256sum "$run_root/shared/guest-payload" | awk '{print $1}')
rg -q "^CANGYAO_VHOST_USER_FS_GUEST_SHA256=$guest_sha\r?$" "$run_root/serial.log" || fail 'guest hash mismatch'
printf 'CANGYAO_VHOST_USER_FS_HOST_SHA256=%s\nCANGYAO_VHOST_USER_FS_GUEST_SHA256=%s\nCANGYAO_VHOST_USER_FS_READY=1\n' "$expected_host_sha" "$guest_sha" >"$run_root/result.env"
exec {serial_fd}>&-; kill "$qemu_pid" 2>/dev/null || true; wait "$qemu_pid" 2>/dev/null || true
kill "$vfs_pid" 2>/dev/null || true; wait "$vfs_pid" 2>/dev/null || true
"$script_dir/cangyao-evidence-provenance.sh" "$run_root/serial.log" "$qemu_bin" \
    check-cangyao-vhost-user-fs-linux.sh >/dev/null
sha256sum "$run_root/serial.log" "$run_root/qemu.log" "$run_root/virtiofsd.log" >"$run_root/logs.sha256"
printf 'Cangyao Linux vhost-user-fs verification passed (QEMU only).\nEvidence: %s\n' "$run_root"
