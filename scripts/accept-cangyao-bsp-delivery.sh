#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
set -euo pipefail

usage() { printf 'usage: %s [BUNDLE_DIR] [EVIDENCE_DIR]\n' "${0##*/}"; }
fail() { printf 'Cangyao BSP delivery acceptance failed: %s\n' "$*" >&2; exit 1; }

if [[ ${1:-} == --help || ${1:-} == -h ]]; then usage; exit 0; fi
[[ $# -le 2 ]] || { usage >&2; exit 2; }
script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
bundle_input=${1:-$(cd "$script_dir/.." && pwd)}
[[ $bundle_input == /* ]] || bundle_input=$PWD/$bundle_input
[[ -d $bundle_input ]] || fail "bundle directory is missing: $bundle_input"
bundle=$(cd "$bundle_input" && pwd -P)

for tool in bash cmp cp diff env find git gzip mktemp nc realpath rg sha256sum \
    sort stat strace tar timeout awk; do
    command -v "$tool" >/dev/null 2>&1 || fail "required acceptance tool is missing: $tool"
done

verify_package()
{
    local root=$1 expected=$2 actual=$3
    [[ -s $root/provenance/package-files.sha256 ]] ||
        fail "package manifest is missing: $root"
    [[ -z $(find "$root" -type l -print -quit) ]] ||
        fail "package contains a symbolic link: $root"
    (cd "$root" && sha256sum -c provenance/package-files.sha256) >"$actual.check" ||
        fail "package hash verification failed: $root"
    (cd "$root" && find . -type f ! -path './provenance/package-files.sha256' -print |
        LC_ALL=C sort) >"$actual"
    awk '{ print $2 }' "$root/provenance/package-files.sha256" |
        LC_ALL=C sort >"$expected"
    cmp -s "$actual" "$expected" || fail "package inventory differs from its manifest: $root"
}

if [[ -n ${2:-} ]]; then
    evidence_dir=$2
    [[ $evidence_dir == /* ]] || evidence_dir=$PWD/$evidence_dir
    [[ ! -e $evidence_dir && ! -L $evidence_dir ]] ||
        fail "evidence directory already exists: $evidence_dir"
    mkdir -p "$evidence_dir"
else
    evidence_dir=$(mktemp -d "${TMPDIR:-/tmp}/cangyao-bsp-acceptance.XXXXXX")
fi
evidence_dir=$(cd "$evidence_dir" && pwd -P)
if [[ $evidence_dir == *[[:space:]]* || $evidence_dir == *','* ||
      $evidence_dir == *'"'* || $evidence_dir == *$'\\'* ]]; then
    fail "unsupported evidence path: $evidence_dir"
fi
[[ $evidence_dir != "$bundle" && $evidence_dir != "$bundle"/* ]] ||
    fail 'evidence directory must be outside the source bundle'

origin_roots=$bundle/provenance/origin-roots.tsv
[[ -s $origin_roots ]] || fail 'origin-roots.tsv is missing'
while IFS=$'\t' read -r name path; do
    [[ -n $name && $path == /* ]] || fail "invalid original root record: $name"
    case $evidence_dir in "$path"|"$path"/*)
        fail "evidence directory is inside original workspace root: $path" ;;
    esac
    case $bundle in "$path"|"$path"/*)
        fail "source bundle is inside original workspace root: $path" ;;
    esac
done <"$origin_roots"

tmp=$(cd "$(mktemp -d "${TMPDIR:-/tmp}/cangyao-bsp-accept-run.XXXXXX")" && pwd -P)
cleanup() { rm -rf -- "$tmp"; }
trap cleanup EXIT HUP INT TERM
if [[ $tmp == *[[:space:]]* || $tmp == *','* ||
      $tmp == *'"'* || $tmp == *$'\\'* ]]; then
    fail "unsupported acceptance temporary path: $tmp"
fi
external_cwd=$tmp/external-cwd
mkdir "$external_cwd"
if [[ $external_cwd == *[[:space:]]* || $external_cwd == *','* ||
      $external_cwd == *'"'* || $external_cwd == *$'\\'* ]]; then
    fail "unsupported external working directory: $external_cwd"
fi
while IFS=$'\t' read -r name path; do
    case $external_cwd in "$path"|"$path"/*)
        fail "external working directory is inside original workspace root: $path" ;;
    esac
done <"$origin_roots"
verify_package "$bundle" "$tmp/source.expected" "$tmp/source.actual"
package_copy=$evidence_dir/isolated-package
mkdir "$package_copy"
cp -a "$bundle/." "$package_copy/"
verify_package "$package_copy" "$tmp/copy.expected" "$tmp/copy.actual"
source "$script_dir/cangyao-bsp-source-rules.sh"
while IFS= read -r archive_path; do
    [[ $archive_path =~ ^sources/([A-Za-z0-9_.+-]+)\.tar\.xz$ ]] ||
        fail "invalid source archive path: $archive_path"
    source_name=${BASH_REMATCH[1]}
    tracked_paths=$package_copy/provenance/repos/$source_name/tracked-source-files.txt
    [[ -f $tracked_paths && ! -L $tracked_paths ]] ||
        fail "tracked source path inventory is missing: $source_name"
    if ! cangyao_bsp_archive_has_only_allowed_paths \
        "$package_copy/$archive_path" "$tracked_paths" "$tmp"; then
        fail "source archive has a private or untracked build/output path: $archive_path"
    fi
done < <(awk '{ print substr($0, 67) }' "$package_copy/provenance/source-archives.sha256")
delivery_mode=legacy
if [[ -s $package_copy/provenance/delivery-mode.txt ]]; then
    IFS='=' read -r mode_key delivery_mode < "$package_copy/provenance/delivery-mode.txt"
    [[ $mode_key == delivery_mode ]] || fail 'invalid package delivery-mode record'
fi
case $delivery_mode in
    legacy|legacy+bootrom) ;;
    *) fail "unsupported package delivery mode: $delivery_mode" ;;
esac
if [[ $delivery_mode == legacy+bootrom ]]; then
    for tool in mkdir mkfifo sleep tee truncate; do
        command -v "$tool" >/dev/null 2>&1 ||
            fail "required BootROM acceptance tool is missing: $tool"
    done
fi

for input in bin/qemu-system-riscv64 bin/boot-cangyao-emmc.sh \
    firmware/opensbi/fw_dynamic.bin firmware/u-boot/emmc-u-boot.bin \
    images/linux/Image images/rootfs.cpio.gz images/rootfs.ext4 \
    images/cangyao-emmc.raw scripts/check-cangyao-bsp-autoboot.sh \
    tests/data/cangyao-bsp-extlinux.conf tests/data/cangyao-bsp-disk-extlinux.conf \
    tests/data/cangyao-bsp-lifecycle-check; do
    [[ -f $package_copy/$input && ! -L $package_copy/$input ]] ||
        fail "packaged input is missing: $input"
done
[[ -x $package_copy/bin/qemu-system-riscv64 && -x $package_copy/bin/boot-cangyao-emmc.sh ]] ||
    fail 'packaged QEMU launcher is not executable'
[[ $(stat -c %s "$package_copy/images/rootfs.ext4") == 134217728 ]] ||
    fail 'packaged rootfs.ext4 is not the 128 MiB ext4 image'
gzip -t "$package_copy/images/rootfs.cpio.gz" || fail 'packaged initramfs is corrupt'
if [[ $delivery_mode == legacy+bootrom ]]; then
    for input in bin/boot-cangyao-bootrom.sh \
        firmware/bootrom/bootrom.bin firmware/bootrom/spl.bin \
        firmware/bootrom/pack-cangyao-bootrom \
        firmware/bootrom/u-boot.bin \
        firmware/bootrom/cangyao-rv64-128m-smp11.dtb \
        firmware/bootrom/boot0.bin images/cangyao-bootrom-emmc.raw \
        scripts/check-cangyao-bootrom-package.sh \
        scripts/check-cangyao-bootrom-ext4-package.sh scripts/mkemmc.sh \
        provenance/bootrom-media-layout.tsv \
        provenance/configs/u-boot-bootrom-20261012.config \
        provenance/bootrom-inputs.sha256; do
        [[ -f $package_copy/$input && ! -L $package_copy/$input ]] ||
            fail "packaged BootROM input is missing: $input"
    done
    [[ -x $package_copy/bin/boot-cangyao-bootrom.sh &&
       -x $package_copy/firmware/bootrom/pack-cangyao-bootrom &&
       -x $package_copy/scripts/check-cangyao-bootrom-package.sh &&
       -x $package_copy/scripts/check-cangyao-bootrom-ext4-package.sh &&
       -x $package_copy/scripts/mkemmc.sh ]] ||
        fail 'packaged BootROM launcher or host packer is not executable'
    [[ $(stat -c %s "$package_copy/images/cangyao-bootrom-emmc.raw") == 139460608 ]] ||
        fail 'packaged BootROM eMMC media is not 133 MiB'
    (
        cd "$package_copy"
        sha256sum -c provenance/bootrom-inputs.sha256
    ) >"$evidence_dir/bootrom-inputs.initial.log" ||
        fail 'packaged BootROM input hashes do not verify'
fi
qemu_head_file=$package_copy/provenance/repos/qemu/head.txt
qemu_git_dir=$package_copy/provenance/repos/qemu/ref-only
repo_head=$(awk -F '\t' '$1 == "qemu" { print $3 }' \
    "$package_copy/provenance/repositories.tsv")
[[ ! -e $package_copy/.git && ! -L $package_copy/.git &&
   ! -e $qemu_git_dir/objects/info/alternates ]] ||
    fail 'package contains a workspace-linked Git metadata path'
[[ -s $qemu_head_file && -f $qemu_git_dir/HEAD &&
   -s $qemu_git_dir/refs/heads/package-origin ]] ||
    fail 'package-local QEMU ref metadata is missing'
git_head=$(GIT_DIR=$qemu_git_dir git -C "$package_copy" rev-parse HEAD 2>/dev/null) ||
    fail 'package harness could not resolve its package-local QEMU revision'
[[ $git_head == "$(cat "$qemu_head_file")" &&
   $git_head == "$(cat "$qemu_git_dir/refs/heads/package-origin")" &&
   $git_head == "$repo_head" ]] ||
    fail 'package harness revision differs from provenance'

run_tmp=$tmp/run
mkdir -p "$run_tmp/home" "$run_tmp/tmp"
qemu=$package_copy/bin/qemu-system-riscv64
opensbi=$package_copy/firmware/opensbi/fw_dynamic.bin
uboot=$package_copy/firmware/u-boot/emmc-u-boot.bin
kernel=$package_copy/images/linux/Image
initramfs=$package_copy/images/rootfs.cpio.gz
rootfs=$package_copy/images/rootfs.ext4

run_audited_harness()
{
    local name=$1 mode=$2 log trace rc
    local -a mode_args=()
    log=$evidence_dir/$name.stdout.log
    trace=$evidence_dir/$name.strace.log
    [[ $mode == disk-root ]] && mode_args+=(--disk-root)
    set +e
    (
        cd "$external_cwd"
        strace -f -qq -e trace=%file -o "$trace" -- \
            env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$run_tmp/home" \
            TMPDIR="$run_tmp/tmp" LC_ALL=C GIT_DIR="$qemu_git_dir" \
            CANGYAO_QEMU="$qemu" CANGYAO_OPENSBI="$opensbi" \
            CANGYAO_UBOOT="$uboot" CANGYAO_KERNEL="$kernel" \
            CANGYAO_INITRD="$initramfs" CANGYAO_ROOTFS_EXT4="$rootfs" \
            CANGYAO_AUTOBOOT_EVIDENCE_DIR="$evidence_dir/$name-runs" \
            CANGYAO_AUTOBOOT_TIMEOUT=300 \
            bash "$package_copy/scripts/check-cangyao-bsp-autoboot.sh" "${mode_args[@]}"
    ) >"$log" 2>&1
    rc=$?
    set -e
    printf '%s\n' "$rc" >"$evidence_dir/$name.exit-code"
    ((rc == 0)) || fail "$name package-only harness exited $rc; see $log"
}

run_audited_harness packaged-autoboot unattended
rg -q 'Cangyao BSP unattended eMMC boot PASS: 4/4' \
    "$evidence_dir/packaged-autoboot.stdout.log" ||
    fail 'packaged autoboot did not report all positive and negative cases'
run_audited_harness packaged-ext4-root disk-root
rg -q 'Cangyao BSP ext4 root/lifecycle PASS' \
    "$evidence_dir/packaged-ext4-root.stdout.log" ||
    fail 'packaged native ext4 lifecycle did not report PASS'

package_media_before=$(sha256sum "$package_copy/images/cangyao-emmc.raw" | awk '{print $1}')
private_media=$evidence_dir/prebuilt-media.emmc.raw
cp --sparse=always "$package_copy/images/cangyao-emmc.raw" "$private_media"
[[ $(sha256sum "$private_media" | awk '{print $1}') == "$package_media_before" ]] ||
    fail 'private prebuilt-media copy differs from the packaged source image'

set +e
(
    cd "$external_cwd"
    strace -f -qq -e trace=%file -o "$evidence_dir/prebuilt-media.strace.log" -- \
        env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$run_tmp/home" \
        TMPDIR="$run_tmp/tmp" LC_ALL=C \
        CANGYAO_BSP_MEDIA="$private_media" \
        CANGYAO_BSP_VSERIAL_LOG="$evidence_dir/prebuilt-media.virtio-rx.log" \
        timeout --foreground --signal=TERM --kill-after=5 120 \
            "$package_copy/bin/boot-cangyao-emmc.sh" </dev/null
) >"$evidence_dir/prebuilt-media.boot.log" 2>&1
media_rc=$?
set -e
printf '%s\n' "$media_rc" >"$evidence_dir/prebuilt-media.exit-code"
rg -q 'buildroot login:' "$evidence_dir/prebuilt-media.boot.log" ||
    fail "prebuilt packaged media did not reach Buildroot login (rc=$media_rc)"
if ((media_rc != 0 && media_rc != 124)); then
    fail "prebuilt media QEMU exited unexpectedly: $media_rc"
fi
[[ $(rg -c '^CANGYAO_GUEST_PROBE_PASS\r?$' "$evidence_dir/prebuilt-media.boot.log") == 2 ]] ||
    fail 'prebuilt media did not pass both guest peripheral checks'
if rg -q '^CANGYAO_GUEST_.*FAIL' "$evidence_dir/prebuilt-media.boot.log"; then
    fail 'prebuilt media guest peripheral check failed'
fi
[[ $(stat -c %s "$evidence_dir/prebuilt-media.virtio-rx.log") == 42 ]] ||
    fail 'prebuilt media virtio-serial reply mismatch'
[[ $(sha256sum "$package_copy/images/cangyao-emmc.raw" | awk '{print $1}') == "$package_media_before" ]] ||
    fail 'prebuilt media launcher changed the sealed package image'

bootrom_traces=()
if [[ $delivery_mode == legacy+bootrom ]]; then
    bootrom_check_log=$evidence_dir/bootrom-package-check.stdout.log
    bootrom_check_trace=$evidence_dir/bootrom-package-check.strace.log
    set +e
    (
        cd "$external_cwd"
        strace -f -qq -e trace=%file -o "$bootrom_check_trace" -- \
            env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$run_tmp/home" \
            TMPDIR="$run_tmp/tmp" LC_ALL=C \
            CANGYAO_BOOTROM_PACKAGE_EVIDENCE_DIR="$evidence_dir/bootrom-package-output" \
            bash "$package_copy/scripts/check-cangyao-bootrom-package.sh"
    ) >"$bootrom_check_log" 2>&1
    bootrom_check_rc=$?
    set -e
    printf '%s\n' "$bootrom_check_rc" >"$evidence_dir/bootrom-package-check.exit-code"
    ((bootrom_check_rc == 0)) ||
        fail "packaged BootROM checks exited $bootrom_check_rc; see $bootrom_check_log"
    rg -q 'Cangyao BootROM package checks PASS: 12/12 media negatives; 9/9 startup guards; two ROM-to-Linux cycles' \
        "$bootrom_check_log" || fail 'packaged BootROM checks missed their complete PASS summary'

    bootrom_ext4_log=$evidence_dir/bootrom-ext4-root-check.stdout.log
    bootrom_ext4_trace=$evidence_dir/bootrom-ext4-root-check.strace.log
    set +e
    (
        cd "$external_cwd"
        strace -f -qq -e trace=%file -o "$bootrom_ext4_trace" -- \
            env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$run_tmp/home" \
            TMPDIR="$run_tmp/tmp" LC_ALL=C \
            CANGYAO_BOOTROM_EXT4_EVIDENCE_DIR="$evidence_dir/bootrom-ext4-root-output" \
            bash "$package_copy/scripts/check-cangyao-bootrom-ext4-package.sh"
    ) >"$bootrom_ext4_log" 2>&1
    bootrom_ext4_rc=$?
    set -e
    printf '%s\n' "$bootrom_ext4_rc" >"$evidence_dir/bootrom-ext4-root-check.exit-code"
    ((bootrom_ext4_rc == 0)) ||
        fail "packaged BootROM ext4 checks exited $bootrom_ext4_rc; see $bootrom_ext4_log"
    rg -q 'Cangyao BootROM ext4 root acceptance PASS: guest reboot, poweroff, same-backend restart, persistence, and missing-root rejection' \
        "$bootrom_ext4_log" || fail 'packaged BootROM ext4 checks missed their complete PASS summary'

    bootrom_media_before=$(sha256sum \
        "$package_copy/images/cangyao-bootrom-emmc.raw" | awk '{print $1}')
    bootrom_launcher_log=$evidence_dir/prebuilt-bootrom.boot.log
    bootrom_virtio_log=$evidence_dir/prebuilt-bootrom.virtio-rx.log
    bootrom_launcher_trace=$evidence_dir/prebuilt-bootrom.strace.log
    set +e
    (
        cd "$external_cwd"
        strace -f -qq -e trace=%file -o "$bootrom_launcher_trace" -- \
            env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$run_tmp/home" \
            TMPDIR="$run_tmp/tmp" LC_ALL=C \
            CANGYAO_BOOTROM_LOG="$bootrom_launcher_log" \
            CANGYAO_BOOTROM_VSERIAL_LOG="$bootrom_virtio_log" \
            timeout --foreground --signal=TERM --kill-after=5 180 \
                "$package_copy/bin/boot-cangyao-bootrom.sh" </dev/null
    ) >"$evidence_dir/prebuilt-bootrom.stdout.log" 2>&1
    bootrom_launcher_rc=$?
    set -e
    printf '%s\n' "$bootrom_launcher_rc" >"$evidence_dir/prebuilt-bootrom.exit-code"
    rg -q 'buildroot login:' "$bootrom_launcher_log" ||
        fail "packaged BootROM launcher did not reach Buildroot login (rc=$bootrom_launcher_rc)"
    [[ $(rg -c '^CANGYAO_GUEST_PROBE_PASS\r?$' "$bootrom_launcher_log") == 2 ]] ||
        fail 'packaged BootROM launcher did not pass both peripheral probes'
    if rg -q '^CANGYAO_GUEST_.*FAIL' "$bootrom_launcher_log"; then
        fail 'packaged BootROM launcher reported a guest probe failure'
    fi
    [[ $(stat -c %s "$bootrom_virtio_log") == 42 ]] ||
        fail 'packaged BootROM launcher virtio-serial reply mismatch'
    ((bootrom_launcher_rc == 124)) ||
        fail "packaged BootROM launcher ended unexpectedly (rc=$bootrom_launcher_rc)"
    [[ $(sha256sum "$package_copy/images/cangyao-bootrom-emmc.raw" | awk '{print $1}') == "$bootrom_media_before" ]] ||
        fail 'packaged BootROM launcher changed the sealed default media'
    bootrom_traces+=("$bootrom_check_trace" "$bootrom_ext4_trace" \
        "$bootrom_launcher_trace")
    (
        cd "$package_copy"
        sha256sum -c provenance/bootrom-inputs.sha256
    ) >"$evidence_dir/bootrom-inputs.final.log" ||
        fail 'packaged BootROM inputs changed during acceptance'
fi

for trace in "$evidence_dir/packaged-autoboot.strace.log" \
    "$evidence_dir/packaged-ext4-root.strace.log" \
    "$evidence_dir/prebuilt-media.strace.log" "${bootrom_traces[@]}"; do
    while IFS=$'\t' read -r name path; do
        if rg -F -q -- "$path" "$trace"; then
            fail "QEMU acceptance opened original $name path: $trace"
        fi
        relative_path=$(realpath --relative-to="$external_cwd" "$path")
        if rg -F -q -- "$relative_path" "$trace"; then
            fail "QEMU acceptance opened original $name path relative to external cwd: $trace"
        fi
    done <"$origin_roots"
done

verify_package "$bundle" "$tmp/source-after.expected" "$tmp/source-after.actual"
verify_package "$package_copy" "$tmp/copy-after.expected" "$tmp/copy-after.actual"
(
    cd "$package_copy"
    sha256sum -c provenance/delivered-bsp-inputs.sha256
    sha256sum -c provenance/source-archives.sha256
) >"$evidence_dir/post-run-delivered-hashes.log" ||
    fail 'package-relative delivered or source archive hashes failed after runtime cases'

{
    printf 'format=cangyao-bsp-delivery-acceptance-v1\n'
    printf 'qemu_sha256=%s\n' "$(sha256sum "$qemu" | awk '{print $1}')"
    printf 'qemu_wrapper_sha256=%s\n' "$(sha256sum "$qemu" | awk '{print $1}')"
    printf 'qemu_elf_sha256=%s\n' \
        "$(sha256sum "$package_copy/runtime/usr/local/bin/qemu-system-riscv64" | awk '{print $1}')"
    printf 'qemu_head=%s\n' "$git_head"
    printf 'package_manifest_sha256=%s\n' \
        "$(sha256sum "$package_copy/provenance/package-files.sha256" | awk '{print $1}')"
    printf 'relocated_package=%s\n' "$package_copy"
    printf 'package_manifest=PASS\n'
    printf 'env_i_guest_runs=PASS\n'
    printf 'file_trace_original_workspace_access=NONE\n'
    printf 'unattended_emmc_autoboot_and_negative_controls=PASS\n'
    printf 'native_ext4_root_reboot_shutdown_persistence=PASS\n'
    printf 'prebuilt_emmc_media_boot=PASS\n'
    printf 'delivery_mode=%s\n' "$delivery_mode"
    if [[ $delivery_mode == legacy+bootrom ]]; then
        printf 'bootrom_package_two_cycle_acceptance=PASS\n'
        printf 'bootrom_ext4_lifecycle_acceptance=PASS\n'
        printf 'bootrom_launcher_fixed_profile_and_default_media_copy=PASS\n'
    fi
    printf 'package_media_unchanged=PASS\n'
    printf 'execution_cwd=%s\n' "$external_cwd"
    printf 'namespace_isolation=NOT_CLAIMED\n'
    printf 'acceptance_boundary=same-host relocated package; file syscall audit\n'
} >"$evidence_dir/result.env"
(
    cd "$evidence_dir"
    find . -type f ! -path './artifacts.sha256' ! -path './isolated-package/*' -print |
        LC_ALL=C sort | while IFS= read -r path; do sha256sum -- "$path"; done
    sha256sum isolated-package/provenance/package-files.sha256
) >"$evidence_dir/artifacts.sha256"
(
    cd "$evidence_dir"
    sha256sum -c artifacts.sha256
) >/dev/null || fail 'acceptance artifact hashes do not verify'

printf 'Cangyao BSP package acceptance passed: %s\n' "$evidence_dir"
