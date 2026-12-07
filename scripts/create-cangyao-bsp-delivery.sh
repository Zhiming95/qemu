#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
set -euo pipefail

usage()
{
    printf 'usage: %s [--bootrom] OUTPUT_DIR\n' "${0##*/}"
    printf 'optional rebuild inputs: CANGYAO_BSP_REBUILD_ROOT and CANGYAO_BSP_REBUILD_EVIDENCE_DIR\n'
}

fail()
{
    printf 'Cangyao BSP delivery build failed: %s\n' "$*" >&2
    exit 1
}

if [[ ${1:-} == --help || ${1:-} == -h ]]; then
    usage
    exit 0
fi
delivery_mode=legacy
if [[ ${1:-} == --bootrom ]]; then
    [[ $# == 2 ]] || { usage >&2; exit 2; }
    delivery_mode=legacy+bootrom
    output_dir=$2
else
    [[ $# == 1 ]] || { usage >&2; exit 2; }
    output_dir=$1
fi

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
source "$script_dir/cangyao-bsp-source-rules.sh"
qemu_root=$(cd "$script_dir/.." && pwd)
workspace_root=$(cd "$qemu_root/.." && pwd)
opensbi_root=$workspace_root/opensbi
uboot_root=$workspace_root/u-boot
linux_root=$workspace_root/linux
buildroot_root=$workspace_root/buildroot

qemu_build=$qemu_root/build
opensbi_build=$opensbi_root/build/cangyao-autoboot-20261003
opensbi_config=$opensbi_build/platform/generic/kconfig/.config
uboot_build=$uboot_root/build/cangyao-rpmb-status-20261007
bootrom_uboot_build=$uboot_root/build/cangyao-bootrom-20261012
linux_build=$linux_root/build/cangyao-bsp-clean-20261003
buildroot_build=$buildroot_root/build/cangyao-bsp-clean-20261003
firmware_cross_gcc=$buildroot_root/output/host/bin/riscv64-linux-gcc
cross_gcc=$firmware_cross_gcc

qemu_binary=$qemu_build/qemu-system-riscv64
opensbi_image=$opensbi_build/platform/generic/firmware/fw_dynamic.bin
uboot_image=$uboot_build/u-boot.bin
linux_image=$linux_build/arch/riscv/boot/Image
initramfs_image=$buildroot_build/images/rootfs.cpio.gz
rootfs_link=$buildroot_build/images/rootfs.ext4

bootrom_uboot_image=$bootrom_uboot_build/u-boot.bin
bootrom_uboot_config=$bootrom_uboot_build/.config
bootrom_uboot_defconfig=$uboot_root/configs/cangyao-rv64_smode_defconfig
rebuild_root=${CANGYAO_BSP_REBUILD_ROOT:-}
rebuild_evidence_dir=${CANGYAO_BSP_REBUILD_EVIDENCE_DIR:-}
rebuild_mode=disabled
rebuild_log_names=(
    rebuild-uboot.log
    rebuild-uboot-legacy.log
    rebuild-opensbi-zero.log
    rebuild-linux.log
    rebuild-buildroot.log
    rebuild-qemu.log
    rebuild-linux-uart.patch.log
)

if [[ -n $rebuild_root ]]; then
    [[ -n $rebuild_evidence_dir ]] ||
        fail 'CANGYAO_BSP_REBUILD_EVIDENCE_DIR is required with CANGYAO_BSP_REBUILD_ROOT'
    [[ -d $rebuild_root ]] || fail "rebuild root is not a directory: $rebuild_root"
    [[ -d $rebuild_evidence_dir ]] ||
        fail "rebuild evidence directory is not a directory: $rebuild_evidence_dir"
    [[ -f $firmware_cross_gcc && -r $firmware_cross_gcc && -x $firmware_cross_gcc ]] ||
        fail "original Buildroot firmware compiler is missing or not executable: $firmware_cross_gcc"
    rebuild_root=$(cd "$rebuild_root" && pwd -P)
    rebuild_evidence_dir=$(cd "$rebuild_evidence_dir" && pwd -P)
    case "$rebuild_root$rebuild_evidence_dir" in
        *$'\t'*|*$'\n'*) fail 'rebuild paths must not contain tabs or newlines' ;;
    esac
    for output_name in u-boot u-boot-legacy opensbi-zero linux buildroot qemu; do
        [[ -d $rebuild_root/outputs/$output_name ]] ||
            fail "required rebuild output is missing: $rebuild_root/outputs/$output_name"
    done

    bootrom_uboot_build=$rebuild_root/outputs/u-boot
    uboot_build=$rebuild_root/outputs/u-boot-legacy
    opensbi_build=$rebuild_root/outputs/opensbi-zero
    linux_build=$rebuild_root/outputs/linux
    buildroot_build=$rebuild_root/outputs/buildroot
    qemu_build=$rebuild_root/outputs/qemu
    opensbi_config=$opensbi_build/platform/generic/kconfig/.config
    opensbi_image=$opensbi_build/platform/generic/firmware/fw_dynamic.bin
    uboot_image=$uboot_build/u-boot.bin
    linux_image=$linux_build/arch/riscv/boot/Image
    initramfs_image=$buildroot_build/images/rootfs.cpio.gz
    rootfs_link=$buildroot_build/images/rootfs.ext4
    cross_gcc=$buildroot_build/host/bin/riscv64-linux-gcc
    qemu_binary=$qemu_build/qemu-system-riscv64
    bootrom_uboot_image=$bootrom_uboot_build/u-boot.bin
    bootrom_uboot_config=$bootrom_uboot_build/.config
    rebuild_mode=enabled

    rebuild_required_paths=(
        "$bootrom_uboot_image" "$bootrom_uboot_config"
        "$uboot_image" "$uboot_build/.config"
        "$opensbi_image" "$opensbi_config"
        "$linux_image" "$linux_build/.config"
        "$initramfs_image" "$rootfs_link" "$buildroot_build/.config"
        "$cross_gcc" "$qemu_binary"
        "$qemu_build/meson-info/intro-buildoptions.json"
        "$qemu_build/meson-info/intro-compilers.json"
        "$qemu_build/meson-logs/meson-log.txt"
        "$rebuild_evidence_dir/rebuild-context.tsv"
    )
    for path in "${rebuild_required_paths[@]}"; do
        [[ -f $path && -r $path ]] || fail "required rebuild input is missing: $path"
    done
    for log_name in "${rebuild_log_names[@]}"; do
        log_path=$rebuild_evidence_dir/$log_name
        [[ -f $log_path && ! -L $log_path && -r $log_path && -s $log_path ]] ||
            fail "required rebuild evidence log is missing or empty: $log_path"
    done
    [[ ! -L $rebuild_evidence_dir/rebuild-context.tsv &&
       -s $rebuild_evidence_dir/rebuild-context.tsv ]] ||
        fail 'rebuild-context.tsv must be a nonempty regular file'
fi
if [[ -z $rebuild_root && -n $rebuild_evidence_dir ]]; then
    fail 'CANGYAO_BSP_REBUILD_EVIDENCE_DIR requires CANGYAO_BSP_REBUILD_ROOT'
fi

[[ $output_dir == /* ]] || output_dir=$PWD/$output_dir
if [[ $delivery_mode == legacy+bootrom ]]; then
    output_dir=$(realpath -m -- "$output_dir")
    case $output_dir in
        "$workspace_root"|"$workspace_root"/*)
            fail 'BootROM package output must be outside the source workspace'
            ;;
        *[[:space:]]*|*','*|*'"'*|*\\*)
            fail "unsupported BootROM package path: $output_dir"
            ;;
    esac
fi
output_parent=$(dirname "$output_dir")
output_name=$(basename "$output_dir")
[[ $output_name != . && $output_name != .. ]] || fail 'invalid output directory'
[[ ! -e $output_dir && ! -L $output_dir ]] || fail "output already exists: $output_dir"

for tool in git meson ninja ldd readelf realpath tar xz sha256sum sort cc \
    awk sed find cp install stat truncate sfdisk mkfs.ext4 dd gzip cmp rg \
    uname head readlink du wc chmod date; do
    command -v "$tool" >/dev/null 2>&1 || fail "required tool is missing: $tool"
done
if [[ $delivery_mode == legacy+bootrom ]]; then
    for tool in make dtc; do
        command -v "$tool" >/dev/null 2>&1 || fail "required tool is missing: $tool"
    done
fi
for path in "$qemu_binary" "$opensbi_image" "$uboot_image" "$linux_image" \
    "$initramfs_image" "$rootfs_link" "$cross_gcc" \
    "$qemu_build/meson-info/intro-buildoptions.json" \
    "$qemu_build/meson-info/intro-compilers.json" \
    "$qemu_build/meson-logs/meson-log.txt" \
    "$opensbi_config" "$uboot_build/.config" \
    "$linux_build/.config" "$buildroot_build/.config"; do
    [[ -f $path && -r $path ]] || fail "required regular input is missing: $path"
done
[[ -x $qemu_binary && -x $cross_gcc ]] || fail 'QEMU or cross compiler is not executable'
[[ $(uname -m) == x86_64 ]] || fail 'this local package currently targets an x86_64 host'
[[ $(stat -Lc %s "$rootfs_link") == 134217728 ]] ||
    fail "clean BSP ext4 root image must be 128 MiB: $rootfs_link"
if [[ $delivery_mode == legacy+bootrom ]]; then
    for path in "$bootrom_uboot_image" "$bootrom_uboot_config" \
        "$bootrom_uboot_defconfig" "$qemu_root/roms/cangyao-bootrom/Makefile" \
        "$script_dir/boot-cangyao-bootrom.sh" \
        "$script_dir/check-cangyao-bootrom-package.sh"; do
        [[ -f $path && -r $path ]] || fail "required BootROM input is missing: $path"
    done
    if rg -q '^CONFIG_SYS_NS16550_MEM32=y$|^CONFIG_SYS_NS16550_REG_SIZE=' \
        "$bootrom_uboot_config"; then
        fail 'BootROM U-Boot config must use byte-wide 16550 registers'
    fi
fi

for repo in "$qemu_root" "$opensbi_root" "$uboot_root" "$linux_root" "$buildroot_root"; do
    git -C "$repo" rev-parse --show-toplevel >/dev/null 2>&1 ||
        fail "not a Git worktree: $repo"
done

mkdir -p "$output_parent"
work=$(mktemp -d "${TMPDIR:-/tmp}/cangyao-bsp-delivery.XXXXXX")
cleanup()
{
    rm -rf -- "$work"
}
trap cleanup EXIT HUP INT TERM
stage=$work/package
mkdir -p "$stage"/{bin,firmware/opensbi,firmware/u-boot,firmware/bootrom,images/linux,runtime,provenance/configs,provenance/repos,sources,scripts,tests/data}

copy_input()
{
    local source=$1 destination=$2
    [[ -f $source && ! -d $source ]] || fail "not a regular input: $source"
    mkdir -p "$(dirname "$destination")"
    cp -L -- "$source" "$destination"
    [[ -f $destination && ! -L $destination ]] || fail "failed to copy input: $source"
}

copy_input "$opensbi_image" "$stage/firmware/opensbi/fw_dynamic.bin"
copy_input "$uboot_image" "$stage/firmware/u-boot/emmc-u-boot.bin"
copy_input "$linux_image" "$stage/images/linux/Image"
copy_input "$initramfs_image" "$stage/images/rootfs.cpio.gz"
# rootfs.ext4 is intentionally dereferenced: this build names the ordinary
# ext4 image rootfs.ext2 and provides rootfs.ext4 as a symlink to it.
copy_input "$rootfs_link" "$stage/images/rootfs.ext4"
gzip -t "$stage/images/rootfs.cpio.gz" || fail 'Buildroot initramfs is corrupt'
[[ $(stat -c %s "$stage/images/rootfs.ext4") == 134217728 ]] ||
    fail 'copied ext4 image has the wrong logical size'

for input in check-cangyao-bsp-autoboot.sh cangyao-evidence-provenance.sh \
    mkemmc.sh cangyao-bsp-source-rules.sh create-cangyao-bsp-delivery.sh \
    accept-cangyao-bsp-delivery.sh; do
    copy_input "$script_dir/$input" "$stage/scripts/$input"
done
if [[ $delivery_mode == legacy+bootrom ]]; then
    copy_input "$script_dir/boot-cangyao-bootrom.sh" \
        "$stage/bin/boot-cangyao-bootrom.sh"
    copy_input "$script_dir/check-cangyao-bootrom-package.sh" \
        "$stage/scripts/check-cangyao-bootrom-package.sh"
    copy_input "$script_dir/check-cangyao-bootrom-ext4-package.sh" \
        "$stage/scripts/check-cangyao-bootrom-ext4-package.sh"
fi
for input in cangyao-bsp-extlinux.conf cangyao-bsp-disk-extlinux.conf \
    cangyao-bsp-lifecycle-check; do
    copy_input "$qemu_root/tests/data/$input" "$stage/tests/data/$input"
done
chmod 0755 "$stage/scripts/"*.sh

# Install QEMU's non-modular runtime data as meson installs it, then collect
# its complete ELF shared-library closure and the ELF loader used on this host.
meson install --no-rebuild -C "$qemu_build" --destdir "$work/qemu-install" \
    >"$stage/provenance/qemu-meson-install.log" 2>&1 ||
    fail 'meson install failed; see provenance/qemu-meson-install.log'
[[ -d $work/qemu-install ]] || fail 'Meson produced no install tree'
cp -a "$work/qemu-install/." "$stage/runtime/"
# Meson can install compatibility aliases as symlinks. Resolve each inside
# the staged runtime so relocation never follows a host or source-tree link.
while IFS= read -r -d '' link; do
    target=$(realpath -e "$link") || fail "broken installed runtime symlink: $link"
    case $target in "$stage/runtime"/*) ;; *) fail "runtime symlink escapes package: $link -> $target" ;; esac
    [[ -f $target ]] || fail "runtime contains a non-file symlink: $link"
    cp -L -- "$link" "$work/runtime-link-copy"
    chmod --reference="$target" "$work/runtime-link-copy"
    mv -f -- "$work/runtime-link-copy" "$link"
done < <(find "$stage/runtime" -type l -print0)
mapfile -t installed_binaries < <(find "$stage/runtime" -type f -name qemu-system-riscv64 -print)
[[ ${#installed_binaries[@]} == 1 ]] ||
    fail "expected one installed qemu-system-riscv64, found ${#installed_binaries[@]}"
installed_qemu=${installed_binaries[0]}
qemu_relative=${installed_qemu#"$stage/runtime"/}
[[ $qemu_relative != "$installed_qemu" ]] || fail 'installed QEMU escaped the runtime tree'
share_relative=${qemu_relative%/bin/qemu-system-riscv64}/share/qemu
[[ $share_relative != "$qemu_relative" && -d $stage/runtime/$share_relative ]] ||
    fail "installed QEMU data directory is missing: $share_relative"

ldd "$installed_qemu" >"$work/qemu-ldd.txt" 2>&1 ||
    fail 'ldd could not inspect installed QEMU'
if rg -q 'not found' "$work/qemu-ldd.txt"; then
    cat "$work/qemu-ldd.txt" >&2
    fail 'QEMU has an unresolved shared-library dependency'
fi
loader=$(readelf -l "$installed_qemu" |
    sed -n 's/.*Requesting program interpreter: \(.*\)]/\1/p')
[[ $loader == /* && -f $loader ]] || fail "could not resolve ELF interpreter: $loader"
mkdir -p "$stage/runtime/lib"
copy_runtime_library()
{
    local source=$1 name destination
    name=$(basename "$source")
    destination=$stage/runtime/lib/$name
    if [[ -e $destination ]]; then
        cmp -s "$source" "$destination" || fail "ELF library basename collision: $name"
        return
    fi
    cp -L -- "$source" "$destination"
}
copy_runtime_library "$loader"
while IFS= read -r line; do
    dependency=
    if [[ $line =~ \=\>[[:space:]]+(/[^[:space:]]+) ]]; then
        dependency=${BASH_REMATCH[1]}
    elif [[ $line =~ ^[[:space:]]*(/[^[:space:]]+)[[:space:]] ]]; then
        dependency=${BASH_REMATCH[1]}
    fi
    [[ -n $dependency ]] || continue
    [[ -f $dependency ]] || fail "ldd dependency is not a file: $dependency"
    copy_runtime_library "$dependency"
done <"$work/qemu-ldd.txt"
cp "$work/qemu-ldd.txt" "$stage/provenance/qemu-elf-dependencies.txt"
cp "$qemu_build/meson-info/intro-buildoptions.json" \
    "$stage/provenance/configs/qemu-meson-buildoptions.json"
cp "$qemu_build/meson-info/intro-compilers.json" \
    "$stage/provenance/configs/qemu-meson-compilers.json"
cp "$qemu_build/meson-logs/meson-log.txt" \
    "$stage/provenance/configs/qemu-meson-log.txt"

# Package tracked files, plus ordinary untracked source files. Untracked build
# outputs, Git object stores, private evidence, and local agent state are not
# part of any source snapshot. Build configurations are copied separately.
exclude_source_path()
{
    cangyao_bsp_source_path_excluded "$1" "${2:-no}"
}

source_excludes=(
    ':(exclude).omo' ':(exclude).omo/**' ':(exclude)**/.omo/**'
    ':(exclude).tmp' ':(exclude).tmp/**' ':(exclude)**/.tmp/**'
    ':(exclude).codebuddy' ':(exclude).codebuddy/**' ':(exclude)**/.codebuddy/**'
    ':(exclude).codex' ':(exclude).codex/**' ':(exclude)**/.codex/**'
    ':(exclude).claude' ':(exclude).claude/**' ':(exclude)**/.claude/**'
    ':(exclude).agents' ':(exclude).agents/**' ':(exclude)**/.agents/**'
    ':(exclude)agent-logs' ':(exclude)agent-logs/**' ':(exclude)**/agent-logs/**'
    ':(exclude)**/agents/logs/**'
    ':(exclude).cache' ':(exclude).cache/**' ':(exclude)**/.cache/**'
    ':(exclude)node_modules' ':(exclude)node_modules/**' ':(exclude)**/node_modules/**'
    ':(exclude).debug-journal.md' ':(exclude)**/.debug-journal.md'
)

snapshot_repo()
{
    local name=$1 repo=$2 files path head dirty
    files=$work/$name.files0
    local snapshot=$stage/sources/$name.tar.xz
    local state_dir=$stage/provenance/repos/$name
    mkdir -p "$state_dir"
    head=$(git -C "$repo" rev-parse HEAD)
    if git -C "$repo" diff --quiet HEAD -- . "${source_excludes[@]}"; then
        dirty=no
    else
        dirty=yes
    fi
    git -C "$repo" status --short --untracked-files=all -- . \
        "${source_excludes[@]}" >"$state_dir/worktree-status.txt"
    git -C "$repo" submodule status --recursive >"$state_dir/submodules.txt"
    git -C "$repo" diff --binary --no-ext-diff HEAD -- . \
        "${source_excludes[@]}" >"$state_dir/tracked-worktree.patch"
    if rg -q '^diff --git .*[/](\.omo|\.tmp|\.codebuddy|\.codex|\.claude|\.agents|agent-logs|\.cache|node_modules|\.debug-journal\.md)(/|[[:space:]]|$)' \
        "$state_dir/tracked-worktree.patch"; then
        fail "$name tracked patch contains a private or build-output path"
    fi
    git -C "$repo" ls-files -z |
        while IFS= read -r -d '' path; do
            exclude_source_path "$path" yes && continue
            printf '%s\n' "$path"
        done | LC_ALL=C sort >"$state_dir/tracked-source-files.txt"
    git -C "$repo" ls-files --others --exclude-standard -z |
        while IFS= read -r -d '' path; do
            exclude_source_path "$path" no || printf '%s\n' "$path"
        done >"$state_dir/untracked-source-files.txt"
    : >"$files"
    git -C "$repo" ls-files -z >"$work/$name.tracked-files0"
    while IFS= read -r -d '' path; do
        exclude_source_path "$path" yes && continue
        [[ -f $repo/$path || -L $repo/$path ]] || continue
        case $path in *$'\t'*|*$'\n'*|*\\*) fail "$name has an unsupported source path: $path" ;; esac
        printf '%s\0' "$path" >>"$files"
    done <"$work/$name.tracked-files0"
    git -C "$repo" ls-files --others --exclude-standard -z >"$work/$name.untracked-files0"
    while IFS= read -r -d '' path; do
        exclude_source_path "$path" no && continue
        [[ -f $repo/$path || -L $repo/$path ]] || continue
        case $path in *$'\t'*|*$'\n'*|*\\*) fail "$name has an unsupported source path: $path" ;; esac
        printf '%s\0' "$path" >>"$files"
    done <"$work/$name.untracked-files0"
    [[ -s $files ]] || fail "$name source snapshot is empty"
    sort -z -o "$files" "$files"
    tar -C "$repo" --null --files-from="$files" --sort=name \
        --owner=0 --group=0 --numeric-owner --mtime='UTC 2026-10-08' \
        -cJf "$snapshot"
    printf '%s\n' "$head" >"$state_dir/head.txt"
    printf '%s\n' "$dirty" >"$state_dir/tracked-dirty.txt"
    printf '%s\t%s\t%s\t%s\t%s\n' \
        "$name" "$repo" "$head" "$dirty" "sources/$name.tar.xz" \
        >>"$stage/provenance/repositories.tsv"
}

: >"$stage/provenance/repositories.tsv"
snapshot_repo qemu "$qemu_root"
snapshot_repo opensbi "$opensbi_root"
snapshot_repo u-boot "$uboot_root"
snapshot_repo linux "$linux_root"
snapshot_repo buildroot "$buildroot_root"

copy_config()
{
    local name=$1 source=$2
    [[ -f $source && ! -L $source ]] || fail "missing build configuration: $source"
    copy_input "$source" "$stage/provenance/configs/$name"
}
copy_config opensbi-cangyao-autoboot-20261003.config "$opensbi_config"
copy_config u-boot-rpmb-status-20261007.config "$uboot_build/.config"
copy_config linux-cangyao-bsp-clean-20261003.config "$linux_build/.config"
copy_config buildroot-cangyao-bsp-clean-20261003.config "$buildroot_build/.config"
if [[ $rebuild_mode == enabled ]]; then
    mkdir -p "$stage/provenance/rebuild-logs"
    for log_path in "$rebuild_evidence_dir"/rebuild-*.log; do
        [[ -e $log_path || -L $log_path ]] || continue
        [[ -f $log_path && ! -L $log_path && -r $log_path && -s $log_path ]] ||
            fail "rebuild log must be a nonempty regular file: $log_path"
        copy_input "$log_path" "$stage/provenance/rebuild-logs/${log_path##*/}"
    done
    copy_input "$rebuild_evidence_dir/rebuild-context.tsv" \
        "$stage/provenance/rebuild-context.tsv"
fi

{
    printf 'created_utc\t%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    printf 'host_arch\t%s\n' "$(uname -m)"
    printf 'qemu_build_dir\t%s\n' "$qemu_build"
    printf 'opensbi_build_dir\t%s\n' "$opensbi_build"
    printf 'uboot_build_dir\t%s\n' "$uboot_build"
    printf 'linux_build_dir\t%s\n' "$linux_build"
    printf 'buildroot_build_dir\t%s\n' "$buildroot_build"
    if [[ $rebuild_mode == enabled ]]; then
        printf 'rebuild_mode\tenabled\n'
        printf 'rebuild_root\t%s\n' "$rebuild_root"
        printf 'rebuild_evidence_dir\t%s\n' "$rebuild_evidence_dir"
        printf 'linux_profile\tselected independent Linux/Buildroot outputs; see rebuild-context.tsv\n'
    else
        printf 'linux_profile\tcangyao-bsp-clean-20261003 (P4 baseline)\n'
    fi
    printf 'rootfs_ext4_source\t%s\n' "$(readlink -f "$rootfs_link")"
    printf 'rootfs_ext4_source_is_symlink\t%s\n' "$(if [[ -L $rootfs_link ]]; then printf yes; else printf no; fi)"
    if [[ $rebuild_mode == enabled ]]; then
        printf 'packaged_qemu_source_head\t%s\n' "$(git -C "$qemu_root" rev-parse HEAD)"
        printf 'independent_build_context\tprovenance/rebuild-context.tsv\n'
    else
        printf 'qemu_head\t%s\n' "$(git -C "$qemu_root" rev-parse HEAD)"
    fi
} >"$stage/provenance/build-context.tsv"
{
    printf 'qemu_original\t%s\n' "$qemu_root"
    printf 'workspace_original\t%s\n' "$workspace_root"
    printf 'opensbi_original\t%s\n' "$opensbi_root"
    printf 'u-boot_original\t%s\n' "$uboot_root"
    printf 'linux_original\t%s\n' "$linux_root"
    printf 'buildroot_original\t%s\n' "$buildroot_root"
    if [[ $rebuild_mode == enabled ]]; then
        printf 'bsp_rebuild_root\t%s\n' "$rebuild_root"
        printf 'bsp_rebuild_evidence_dir\t%s\n' "$rebuild_evidence_dir"
    fi
} >"$stage/provenance/origin-roots.tsv"
{
    printf 'host C compiler:\n'; cc --version | head -n 1
    printf '\nMeson:\n'; meson --version
    printf '\nNinja:\n'; ninja --version
    if [[ $rebuild_mode == enabled ]]; then
        printf '\nOriginal Buildroot cross compiler (Linux/OpenSBI/U-Boot firmware):\n'
        "$firmware_cross_gcc" --version | head -n 1
        printf '\nIndependent rebuilt Buildroot cross compiler (Buildroot rootfs):\n'
        "$cross_gcc" --version | head -n 1
    else
        printf '\nBuildroot cross compiler (Linux/U-Boot/OpenSBI):\n'
        "$cross_gcc" --version | head -n 1
    fi
    printf '\nQEMU build binary:\n'; "$qemu_binary" --version | head -n 1
} >"$stage/provenance/compiler-versions.txt"
{
    printf 'repo\tbuild_output\tconfiguration\tprimary_delivered_artifact\n'
    printf 'qemu\t%s\t%s\t%s\n' "$qemu_build" \
        'Meson options, compilers, log' 'runtime/usr/local/bin/qemu-system-riscv64'
    if [[ $rebuild_mode == enabled ]]; then
        printf 'opensbi-zero\t%s\t%s\t%s\n' "$opensbi_build" \
            'provenance/configs/opensbi-cangyao-autoboot-20261003.config' \
            'firmware/opensbi/fw_dynamic.bin'
        printf 'u-boot-legacy\t%s\t%s\t%s\n' "$uboot_build" \
            'provenance/configs/u-boot-rpmb-status-20261007.config' \
            'firmware/u-boot/emmc-u-boot.bin'
    else
        printf 'opensbi\t%s\t%s\t%s\n' "$opensbi_build" \
            'provenance/configs/opensbi-cangyao-autoboot-20261003.config' \
            'firmware/opensbi/fw_dynamic.bin'
        printf 'u-boot\t%s\t%s\t%s\n' "$uboot_build" \
        'provenance/configs/u-boot-rpmb-status-20261007.config' \
        'firmware/u-boot/emmc-u-boot.bin'
    fi
    printf 'linux\t%s\t%s\t%s\n' "$linux_build" \
        'provenance/configs/linux-cangyao-bsp-clean-20261003.config' \
        'images/linux/Image'
    printf 'buildroot\t%s\t%s\t%s\n' "$buildroot_build" \
        'provenance/configs/buildroot-cangyao-bsp-clean-20261003.config' \
        'images/rootfs.cpio.gz, images/rootfs.ext4'
} >"$stage/provenance/build-inputs.tsv"
sha256sum "$opensbi_image" "$uboot_image" "$linux_image" "$initramfs_image" \
    "$rootfs_link" "$qemu_binary" >"$stage/provenance/original-inputs.sha256"
(
    cd "$stage"
    sha256sum firmware/opensbi/fw_dynamic.bin firmware/u-boot/emmc-u-boot.bin \
        images/linux/Image images/rootfs.cpio.gz images/rootfs.ext4
) >"$stage/provenance/delivered-bsp-inputs.sha256"
(
    cd "$stage"
    sha256sum sources/*.tar.xz
) >"$stage/provenance/source-archives.sha256"

git init -q --bare --initial-branch=package-origin \
    "$stage/provenance/repos/qemu/ref-only"
git -C "$qemu_root" rev-parse HEAD \
    >"$stage/provenance/repos/qemu/ref-only/refs/heads/package-origin"

# Construct a private, DOS-partitioned eMMC user area containing the packaged
# Linux Image and cpio initramfs, then wrap it with zeroed boot/RPMB regions.
mkdir -p "$work/media-files/extlinux"
cp "$stage/images/linux/Image" "$work/media-files/Image"
cp "$stage/images/rootfs.cpio.gz" "$work/media-files/rootfs.cpio.gz"
cp "$stage/tests/data/cangyao-bsp-extlinux.conf" \
    "$work/media-files/extlinux/extlinux.conf"
truncate -s 127M "$work/boot-partition.ext4"
mkfs.ext4 -F -q -d "$work/media-files" "$work/boot-partition.ext4" \
    >"$stage/provenance/media-mkfs.log" 2>&1
truncate -s 128M "$work/user-area.raw"
printf 'label: dos\nstart=2048, size=260096, type=83, bootable\n' |
    sfdisk "$work/user-area.raw" >"$stage/provenance/media-partition.log" 2>&1
dd if="$work/boot-partition.ext4" of="$work/user-area.raw" bs=1M \
    seek=1 conv=notrunc status=none
"$stage/scripts/mkemmc.sh" -b /dev/zero:1M -r /dev/zero:1M \
    "$work/user-area.raw:128M" "$stage/images/cangyao-emmc.raw" \
    >"$stage/provenance/media-mkemmc.log"

printf 'delivery_mode=%s\n' "$delivery_mode" \
    >"$stage/provenance/delivery-mode.txt"

if [[ $delivery_mode == legacy+bootrom ]]; then
    bootrom_firmware_build=$work/bootrom-firmware
    bootrom_firmware=$stage/firmware/bootrom
    bootrom_rom=$bootrom_firmware/bootrom.bin
    bootrom_spl=$bootrom_firmware/spl.bin
    bootrom_packer=$bootrom_firmware/pack-cangyao-bootrom
    bootrom_dtb=$bootrom_firmware/cangyao-rv64-128m-smp11.dtb
    bootrom_dtb_dts=$stage/provenance/cangyao-rv64-128m-smp11.dts
    bootrom_boot0=$bootrom_firmware/boot0.bin
    bootrom_user_area=$work/bootrom-user-area.raw
    bootrom_partition=$work/bootrom-user-partition.ext4
    bootrom_media=$stage/images/cangyao-bootrom-emmc.raw

    make -C "$qemu_root/roms/cangyao-bootrom" BUILD="$bootrom_firmware_build" \
        >"$stage/provenance/bootrom-firmware-build.log" 2>&1 || {
            tail -80 "$stage/provenance/bootrom-firmware-build.log" >&2
            fail 'independent BootROM/SPL/packer build failed'
        }
    copy_input "$bootrom_firmware_build/bootrom.bin" "$bootrom_rom"
    copy_input "$bootrom_firmware_build/spl.bin" "$bootrom_spl"
    copy_input "$bootrom_firmware_build/pack-cangyao-bootrom" "$bootrom_packer"
    [[ $(stat -c %s "$bootrom_rom") == 16384 ]] ||
        fail 'BootROM binary must be exactly 16 KiB'
    chmod 0755 "$bootrom_packer"
    copy_input "$bootrom_uboot_image" "$bootrom_firmware/u-boot.bin"
    copy_input "$bootrom_uboot_config" \
        "$stage/provenance/configs/u-boot-bootrom-20261012.config"
    copy_input "$bootrom_uboot_defconfig" \
        "$stage/provenance/configs/u-boot-bootrom-defconfig"

    truncate -s 133M "$work/bootrom-dumpdtb-emmc.raw"
    "$qemu_binary" \
        -machine "cangyao-rv64,emmc=on,bootrom=$bootrom_rom,dumpdtb=$work/bootrom-machine.dtb" \
        -m 128M -smp 11 -S -nographic -serial none -monitor none \
        -drive "if=sd,index=0,format=raw,file=$work/bootrom-dumpdtb-emmc.raw" \
        >"$stage/provenance/bootrom-dumpdtb.log" 2>&1 || {
            cat "$stage/provenance/bootrom-dumpdtb.log" >&2
            fail 'matching fixed-profile BootROM DTB generation failed'
        }
    dtc -I dtb -O dts -o "$bootrom_dtb_dts" "$work/bootrom-machine.dtb" \
        >"$stage/provenance/bootrom-dtc.log" 2>&1 ||
        fail 'could not inspect generated BootROM DTB'
    uart_width_count=$(rg -c 'reg-io-width = <0x0?1>;' "$bootrom_dtb_dts" || true)
    [[ ${uart_width_count:-0} == 10 ]] ||
        fail "BootROM DTB must describe all ten UARTs as byte-wide, found ${uart_width_count:-0}"
    rg -Fq 'reg = <0x00 0x90000000 0x00 0x8000000>;' "$bootrom_dtb_dts" ||
        fail 'BootROM DTB does not describe the fixed 128 MiB RAM profile'
    dtb_cpu_count=$(rg -c 'device_type = "cpu";' "$bootrom_dtb_dts" || true)
    [[ ${dtb_cpu_count:-0} == 8 ]] ||
        fail "BootROM DTB must describe eight application harts, found ${dtb_cpu_count:-0}"
    dtc -I dtb -O dtb -o "$bootrom_dtb" "$work/bootrom-machine.dtb" \
        >>"$stage/provenance/bootrom-dtc.log" 2>&1 ||
        fail 'could not copy compact matching BootROM DTB'

    "$bootrom_packer" "$bootrom_spl" "$stage/firmware/opensbi/fw_dynamic.bin" \
        "$bootrom_firmware/u-boot.bin" "$bootrom_dtb" "$bootrom_boot0" \
        >"$stage/provenance/bootrom-pack.log" 2>&1 || {
            cat "$stage/provenance/bootrom-pack.log" >&2
            fail 'could not pack the BootROM boot0 image'
        }
    mkdir -p "$work/bootrom-user-files/extlinux"
    cp "$stage/images/linux/Image" "$work/bootrom-user-files/Image"
    cp "$stage/images/rootfs.cpio.gz" \
        "$work/bootrom-user-files/rootfs.cpio.gz"
    cp "$stage/tests/data/cangyao-bsp-extlinux.conf" \
        "$work/bootrom-user-files/extlinux/extlinux.conf"
    truncate -s 127M "$bootrom_partition"
    mkfs.ext4 -F -q -d "$work/bootrom-user-files" "$bootrom_partition" \
        >"$stage/provenance/bootrom-user-mkfs.log" 2>&1 ||
        fail 'could not create BootROM user-area filesystem from packaged inputs'
    truncate -s 128M "$bootrom_user_area"
    printf 'label: dos\nstart=2048, size=260096, type=83, bootable\n' |
        sfdisk "$bootrom_user_area" \
            >"$stage/provenance/bootrom-user-partition.log" 2>&1 ||
        fail 'could not partition BootROM user area'
    dd if="$bootrom_partition" of="$bootrom_user_area" bs=1M seek=1 \
        conv=notrunc status=none
    "$stage/scripts/mkemmc.sh" -b "$bootrom_boot0:2M" -r /dev/zero:1M \
        "$bootrom_user_area:128M" "$bootrom_media" \
        >"$stage/provenance/bootrom-media-build.log"
    [[ $(stat -c %s "$bootrom_media") == 139460608 ]] ||
        fail 'BootROM eMMC image must be exactly 133 MiB'
    cmp -n 2097152 "$bootrom_boot0" "$bootrom_media" ||
        fail 'BootROM eMMC boot0 partition differs from the packaged boot0 image'
    {
        printf 'region\toffset_bytes\tsize_bytes\tcontents\n'
        printf 'profile\t-\t-\t128 MiB RAM, 11 QEMU CPUs, 8 application harts\n'
        printf 'bootrom_property\t-\t16384\tROM loaded by bootrom=; no host firmware option\n'
        printf 'boot0\t0\t2097152\tmanifest, SPL, OpenSBI, U-Boot, offline DTB\n'
        printf 'boot1\t2097152\t2097152\tzeroed\n'
        printf 'rpmb\t4194304\t1048576\tzeroed\n'
        printf 'user\t5242880\t134217728\tDOS partition with Image, rootfs.cpio.gz, extlinux.conf\n'
    } >"$stage/provenance/bootrom-media-layout.tsv"
    {
        printf 'qemu_binary\t%s\n' "$qemu_binary"
        printf 'bootrom_uboot_build\t%s\n' "$bootrom_uboot_build"
        printf 'bootrom_uboot_defconfig\t%s\n' "$bootrom_uboot_defconfig"
        printf 'profile\t128M RAM, -smp 11, version 1.3 machine\n'
        printf 'dtb\tfirmware/bootrom/cangyao-rv64-128m-smp11.dtb\n'
        printf 'dtb_uart_reg_io_width_count\t%s\n' "$uart_width_count"
        printf 'dtb_application_cpu_count\t%s\n' "$dtb_cpu_count"
        printf 'u_boot_binary_sha256\t%s\n' "$(sha256sum "$bootrom_uboot_image" | awk '{print $1}')"
        printf 'u_boot_config_sha256\t%s\n' "$(sha256sum "$bootrom_uboot_config" | awk '{print $1}')"
        if [[ $rebuild_mode == enabled ]]; then
            printf 'u_boot_build_log_status\tnew compile log is provenance/rebuild-logs/rebuild-uboot.log; original compile log was not restored\n'
        else
            printf 'u_boot_build_log_status\toriginal compile log not retained; binary, configuration, and source revision are pinned\n'
        fi
    } >"$stage/provenance/bootrom-build-context.tsv"
    (
        cd "$stage"
        sha256sum firmware/bootrom/bootrom.bin firmware/bootrom/spl.bin \
            firmware/bootrom/pack-cangyao-bootrom \
            firmware/bootrom/u-boot.bin \
            firmware/bootrom/cangyao-rv64-128m-smp11.dtb \
            firmware/bootrom/boot0.bin \
            provenance/configs/u-boot-bootrom-20261012.config \
            images/cangyao-bootrom-emmc.raw images/linux/Image \
            images/rootfs.cpio.gz images/rootfs.ext4 \
            scripts/check-cangyao-bootrom-package.sh \
            scripts/check-cangyao-bootrom-ext4-package.sh scripts/mkemmc.sh \
            tests/data/cangyao-bsp-disk-extlinux.conf \
            tests/data/cangyao-bsp-lifecycle-check \
            provenance/bootrom-media-layout.tsv
    ) >"$stage/provenance/bootrom-inputs.sha256"
    (
        cd "$stage"
        sha256sum firmware/bootrom/bootrom.bin firmware/bootrom/spl.bin \
            firmware/bootrom/pack-cangyao-bootrom firmware/bootrom/u-boot.bin \
            firmware/bootrom/cangyao-rv64-128m-smp11.dtb \
            firmware/bootrom/boot0.bin \
            provenance/configs/u-boot-bootrom-20261012.config \
            images/cangyao-bootrom-emmc.raw
    ) >>"$stage/provenance/delivered-bsp-inputs.sha256"
    {
        printf 'qemu\t%s\tMeson options, compilers, log\truntime/usr/local/bin/qemu-system-riscv64\n' "$qemu_build"
        printf 'cangyao-bootrom\t%s\troms/cangyao-bootrom/Makefile\tfirmware/bootrom/bootrom.bin, spl.bin, pack-cangyao-bootrom\n' "$bootrom_firmware_build"
        printf 'u-boot\t%s\tprovenance/configs/u-boot-bootrom-20261012.config\tfirmware/bootrom/u-boot.bin\n' "$bootrom_uboot_build"
    } >>"$stage/provenance/build-inputs.tsv"
fi

loader_name=$(basename "$loader")
cat >"$stage/bin/qemu-system-riscv64" <<EOF
#!/usr/bin/env bash
set -euo pipefail
here=\$(cd "\$(dirname "\${BASH_SOURCE[0]}")/.." && pwd)
loader=\$here/runtime/lib/$loader_name
qemu=\$here/runtime/$qemu_relative
datadir=\$here/runtime/$share_relative
[[ -x \$loader && -x \$qemu ]] || { printf 'incomplete packaged QEMU runtime\\n' >&2; exit 1; }
exec "\$loader" --inhibit-cache --library-path "\$here/runtime/lib" \
    "\$qemu" -L "\$datadir" "\$@"
EOF
cat >"$stage/bin/boot-cangyao-emmc.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
if (($#)); then
    printf 'usage: %s\n' "${0##*/}" >&2
    exit 2
fi
here=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
qemu=$here/bin/qemu-system-riscv64
opensbi=$here/firmware/opensbi/fw_dynamic.bin
uboot=$here/firmware/u-boot/emmc-u-boot.bin
requested_media=${CANGYAO_BSP_MEDIA:-}
for path in "$qemu" "$opensbi" "$uboot"; do
    if [[ $path == *[[:space:]]* || $path == *','* || $path == *'"'* || $path == *$'\\'* ]]; then
        printf 'unsupported QEMU input path: %s\n' "$path" >&2
        exit 1
    fi
done
for tool in cp mkfifo mktemp nc rm rmdir sleep tee truncate; do
    command -v "$tool" >/dev/null 2>&1 || {
        printf 'required host tool is missing: %s\n' "$tool" >&2
        exit 1
    }
done
work=$(mktemp -d "${TMPDIR:-/tmp}/cangyao-bsp-boot.XXXXXX")
socket_dir=$work/socket
mkdir -p "$socket_dir"
qemu_pid=
listener_pid=
serial_fd=
output_fd=
output_reader_pid=
cleanup()
{
    local pid attempt
    for pid in "$qemu_pid" "$listener_pid"; do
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
    if [[ -n $output_fd ]]; then exec {output_fd}>&-; output_fd=; fi
    if [[ -n $output_reader_pid ]]; then wait "$output_reader_pid" 2>/dev/null || true; fi
    output_reader_pid=
    if [[ -n $serial_fd ]]; then exec {serial_fd}>&-; serial_fd=; fi
    rm -rf -- "$work"
    qemu_pid=
    listener_pid=
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
if [[ $work == *[[:space:]]* || $work == *','* ||
      $work == *'"'* || $work == *$'\\'* ]]; then
    printf 'unsupported runtime work path: %s\n' "$work" >&2
    exit 1
fi
if [[ -n $requested_media ]]; then
    media=$requested_media
    [[ -f $media && -r $media && -w $media ]] || {
        printf 'media must be a readable and writable regular file: %s\n' "$media" >&2
        exit 1
    }
else
    media=$work/cangyao-emmc.raw
    cp --sparse=always "$here/images/cangyao-emmc.raw" "$media"
fi
if [[ $media == *[[:space:]]* || $media == *','* ||
      $media == *'"'* || $media == *$'\\'* ]]; then
    printf 'unsupported QEMU input path: %s\n' "$media" >&2
    exit 1
fi
boot_log=${CANGYAO_BSP_BOOT_LOG:-$work/boot.log}
virtio_rx_log=${CANGYAO_BSP_VSERIAL_LOG:-$work/virtio-rx.log}

for device in dwc2 nvme ufs; do truncate -s 16M "$work/$device.raw"; done
: >"$work/audio.wav"
mkfifo "$socket_dir/virtio.in"
exec {serial_fd}<>"$socket_dir/virtio.in"
nc -lU "$socket_dir/virtio.sock" <"$socket_dir/virtio.in" >"$virtio_rx_log" &
listener_pid=$!
for ((attempt=0; attempt<100; attempt++)); do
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
    -machine 'cangyao-rv64,emmc=on' -m 4G -display none -monitor none -serial stdio
    -audiodev "wav,id=cangyao-audio,path=$work/audio.wav"
    -bios "$opensbi" -kernel "$uboot"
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
"$qemu" "${args[@]}" <&0 >&"$output_fd" 2>&1 &
qemu_pid=$!
set +e
wait "$qemu_pid"
qemu_status=$?
set -e
qemu_pid=
exec {output_fd}>&-
output_fd=
trap - EXIT
cleanup
exit "$qemu_status"
EOF
chmod 0755 "$stage/bin/"*.sh "$stage/bin/qemu-system-riscv64"

cat >"$stage/README.md" <<'EOF'
# Cangyao BSP local delivery

This package is a host-side QEMU delivery for the Cangyao RISC-V machine. It
contains the QEMU runtime and its resolved ELF libraries, OpenSBI, the current
RPMB-fixed eMMC U-Boot image, Linux `Image`, the matching Buildroot initramfs
and ext4 root image, and a prebuilt private eMMC image. The root image is the
P4 baseline from the named clean-output build; this package does not claim that
one kernel covers every optional Linux profile in the source bundle.

## Start the packaged media

On the same x86_64/glibc host class, run:

```sh
./bin/boot-cangyao-emmc.sh
```

The launcher reads the package files, copies the eMMC image and auxiliary test
disks into a temporary directory by default, and does not open a host block
device. It connects the guest's virtio-serial control port and supplies the
expected host reply when the guest announces readiness. Set `CANGYAO_BSP_MEDIA`
to a writable working copy to use a specific eMMC image. Exit QEMU from the
guest or send the normal QEMU interrupt from the terminal.

## Package acceptance

The host needs Bash, `git`, `strace`, `nc`, `rg`, `sfdisk`, `mkfs.ext4`, `debugfs`,
`gzip`, `dd`, `timeout`, `sha256sum`, and the standard core utilities. Run:

```sh
./scripts/accept-cangyao-bsp-delivery.sh
```

Acceptance verifies the package inventory, copies the complete package to a
new temporary path, runs unattended boot plus missing/corrupt input controls,
boots the prebuilt eMMC image, runs the native ext4-root reboot/shutdown and
persistence checks, and audits file syscalls for references to the original
workspace roots. It uses an empty environment for guest runs. User namespaces
are not claimed; this is independent-path, same-host QEMU acceptance.

The source tarballs, Git revisions, tracked patches, untracked-source lists,
build configurations, compiler versions, and delivered-file hashes are under
`sources/` and `provenance/`. `.omo` evidence, Git object stores, and repository
build/output directories are excluded. The QEMU `ref-only` directory contains
only a package-local branch ref for the existing harness's `qemu-head.txt`
field; it has no commit objects and is not a Git checkout. The source tarball
and recorded worktree changes are the source record. Hash manifests use paths
relative to the package root and can be checked from any working directory.
The source snapshots and runtime are not an offline rebuild kit: host build
dependencies and Buildroot download sources are not bundled.

This package records QEMU execution only. It is not board validation and does
not establish physical BootROM behavior, silicon, physical eMMC, or power-loss
behavior.
EOF

if [[ $delivery_mode == legacy+bootrom ]]; then
    cat >>"$stage/README.md" <<'EOF'

## Opt-in BootROM delivery

The additive BootROM path keeps the legacy host-loader launcher above. Use the
independent ROM/SPL path with:

```sh
./bin/boot-cangyao-bootrom.sh
```

This launcher uses the packaged ROM and the packaged 133 MiB eMMC image. It
fixes the profile at 128 MiB RAM and 11 QEMU CPUs, matching the packaged offline
DTB's 128 MiB memory node and eight Linux application harts. QEMU receives the
ROM through the `bootrom=` machine property and boots from virtual eMMC; the
launcher does not pass host `-bios`, `-kernel`, `-initrd`, or `-dtb` files. It
copies the sealed default image to a private writable file before QEMU starts.
Set `CANGYAO_BOOTROM_MEDIA_INPUT` to choose a different readable 133 MiB image;
the launcher still copies that input before QEMU writes to it.

The boot0 image contains the independently compiled ROM-chain SPL, OpenSBI,
the byte-wide-UART U-Boot selected in `provenance/build-inputs.tsv`, and the
offline DTB. The user area is constructed from this package's Linux `Image`,
Buildroot `rootfs.cpio.gz`, and extlinux configuration. ROM/SPL/packer, DTB,
and media build logs, firmware configuration, media offsets, hashes, source
revisions, dirty source snapshots, and the full package inventory are recorded
under `provenance/`. The original U-Boot compile log was not retained; its
binary and configuration hashes and U-Boot source revision are recorded.

The independent package acceptance reruns legacy package lifecycle checks and
adds BootROM media corruption controls for each manifest payload, CRC-correct
invalid FDT headers, a wrong-size ROM startup guard, and two complete
ROM-to-Linux SMP8 reset cycles. It also creates a private larger eMMC fixture
from the packaged ext4 root and checks guest reboot, guest poweroff, restart
with the same writable image, persistence, and missing-root rejection. These
checks run from package inputs without a runtime toolchain. To run acceptance
from a relocated package:

```sh
./scripts/accept-cangyao-bsp-delivery.sh
```

This package is an integrated candidate, not release approval. Historical QEMU
USB logs record IRQ 54 as `nobody cared`, followed by the IRQ being disabled; the
affected run reached the DWC2 `/dev/sdb` marker and did not emit its expected
SHA256. A later six-reset diagnostic recorded a Linux DWC2 probe-stage RCU
stall after two complete cycles. The diagnosis links the stale IRQ to the
stalled completion, but the bounded fixed regression and final closure still
need to pass before these findings are closed. All results are QEMU-only; no
physical-board validation has been performed.
EOF
fi

if [[ $rebuild_mode == enabled ]]; then
    cat >>"$stage/README.md" <<'EOF'

## Independent rebuild inputs

This package selected its QEMU, OpenSBI, U-Boot, Linux, and Buildroot outputs
from the independent `CANGYAO_BSP_REBUILD_ROOT/outputs/` tree. The exact root
and evidence directory are recorded in `provenance/origin-roots.tsv` and
`provenance/build-context.tsv`.

The creator uses `CANGYAO_BSP_REBUILD_ROOT` and
`CANGYAO_BSP_REBUILD_EVIDENCE_DIR` together. When those variables are unset,
the existing workspace build paths remain the defaults.

Only `rebuild-*.log` files and `rebuild-context.tsv` were copied from the
explicit rebuild evidence directory. They are stored under
`provenance/rebuild-logs/` and `provenance/rebuild-context.tsv`. These are new
logs from this independent rebuild. In particular, `rebuild-uboot.log` does
not restore the original U-Boot compile log, which was not retained. The
rebuild context distinguishes the source hashes used for the rebuild from the
current source snapshots included in this package.
EOF
fi

for archive in "$stage/sources/"*.tar.xz; do
    name=${archive##*/}
    name=${name%.tar.xz}
    if ! cangyao_bsp_archive_has_only_allowed_paths "$archive" \
        "$stage/provenance/repos/$name/tracked-source-files.txt" "$work"; then
        fail "source archive contains a private/build tree: $archive"
    fi
done

# Keep package filenames simple so the exact inventory can be checked with
# sha256sum -c and without ambiguous escaped paths.
while IFS= read -r -d '' path; do
    rel=${path#"$stage"/}
    case $rel in *[[:space:]]*|*$'\t'*|*$'\n'*|*\\*) fail "unsupported package path: $rel" ;; esac
    [[ ! -L $path ]] || fail "package contains a symbolic link: $rel"
done < <(find "$stage" -print0)
(
    cd "$stage"
    find . -type f ! -path './provenance/package-files.sha256' -print |
        LC_ALL=C sort | while IFS= read -r path; do sha256sum -- "$path"; done
) >"$stage/provenance/package-files.sha256"
(
    cd "$stage"
    sha256sum -c provenance/package-files.sha256
) >/dev/null

cp -a "$stage" "$output_dir"
printf 'Cangyao BSP delivery created: %s\n' "$output_dir"
printf 'Package files: %s\n' "$(find "$output_dir" -type f | wc -l)"
printf 'Package size: %s\n' "$(du -sh "$output_dir" | awk '{print $1}')"
