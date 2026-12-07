#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
set -euo pipefail

usage()
{
    printf 'usage: %s OUTPUT_DIR [QEMU_BUILD_DIR] [RV64_GCC]\n' "${0##*/}"
}

fail()
{
    printf 'Cangyao release bundle failed: %s\n' "$*" >&2
    exit 1
}

if [[ ${1:-} == --help || ${1:-} == -h ]]; then
    usage
    exit 0
fi
[[ $# -ge 1 && $# -le 3 ]] || { usage >&2; exit 2; }

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
repo_root=$(cd "$script_dir/.." && pwd -P)
workspace_root=$(cd "$repo_root/.." && pwd)
output_dir=$1
build_dir=${2:-"$repo_root/build"}
rv64_gcc=${3:-"$workspace_root/buildroot/build/cangyao-p4/host/bin/riscv64-buildroot-linux-gnu-gcc"}

[[ $output_dir == /* ]] || output_dir=$PWD/$output_dir
[[ ! -e $output_dir ]] || fail "output already exists: $output_dir"
[[ -f $build_dir/build.ninja ]] || fail "not a configured QEMU build: $build_dir"
[[ -x $build_dir/qemu-system-riscv64 ]] || fail "QEMU binary is missing: $build_dir/qemu-system-riscv64"
[[ -x $rv64_gcc ]] || fail "RV64 compiler is missing: $rv64_gcc"
for tool in git meson readlink realpath sha256sum sort tar timeout xargs xz; do
    command -v "$tool" >/dev/null 2>&1 || fail "required tool is missing: $tool"
done

work=$(mktemp -d "${TMPDIR:-/tmp}/cangyao-release-bundle.XXXXXX")
cleanup()
{
    rm -rf -- "$work"
}
trap cleanup EXIT HUP INT TERM

file_list=$work/source-files.list0
git_files=$work/git-files.list0
if ! git -C "$repo_root" ls-files --stage -z >"$git_files"; then
    fail 'could not list tracked source files'
fi
[[ -s $git_files ]] || fail 'tracked source file list is empty'

required_inputs=(
    roms/cangyao-bootrom/LICENSE
    roms/cangyao-bootrom/Makefile
    roms/cangyao-bootrom/bootrom.S
    roms/cangyao-bootrom/bootrom.c
    roms/cangyao-bootrom/bootrom.ld
    roms/cangyao-bootrom/bootrom_format.h
    roms/cangyao-bootrom/bootrom_support.h
    roms/cangyao-bootrom/bootrom_validate.h
    roms/cangyao-bootrom/pack.c
    roms/cangyao-bootrom/spl.S
    roms/cangyao-bootrom/spl.c
    roms/cangyao-bootrom/spl.ld
    scripts/accept-cangyao-bsp-delivery.sh
    scripts/cangyao-bsp-source-rules.sh
    scripts/boot-cangyao-bootrom.sh
    scripts/check-cangyao-bootrom-ext4-package.sh
    scripts/check-cangyao-bootrom-package.sh
    scripts/check-cangyao-bootrom.sh
    scripts/check-cangyao-bsp-autoboot.sh
    scripts/check-cangyao-fullchain-closure.sh
    scripts/create-cangyao-bsp-delivery.sh
    tests/data/cangyao-bsp-disk-extlinux.conf
    tests/data/cangyao-bsp-extlinux.conf
    tests/data/cangyao-bsp-lifecycle-check
    tests/tcg/riscv64/cangyao-aia.S
    docs/cangyao-bootrom-contract.md
)
for path in "${required_inputs[@]}"; do
    [[ -f $repo_root/$path ]] || fail "required Cangyao release input is missing: $path"
done

while IFS= read -r -d '' entry; do
    metadata=${entry%%$'\t'*}
    path=${entry#*$'\t'}
    [[ $metadata != "$entry" ]] || fail 'could not parse tracked source metadata'
    read -r mode _ stage_number <<<"$metadata"
    [[ $stage_number == 0 ]] || fail "unmerged tracked source entry: $path (stage $stage_number)"
    [[ $mode != 160000 ]] || continue
    case $path in
        .omo/*|build/*|.tmp/*|.codebuddy/*|.debug-journal.md) continue ;;
    esac
    if [[ $mode == 100644 || $mode == 100755 ]]; then
        [[ -f $repo_root/$path && ! -L $repo_root/$path ]] ||
            fail "regular tracked source file is missing: $path"
    elif [[ $mode == 120000 ]]; then
        [[ -L $repo_root/$path ]] || fail "tracked source symlink is missing: $path"
    else
        fail "unsupported tracked source mode $mode: $path"
    fi
    printf '%s\0' "$path" >>"$file_list"
done <"$git_files"
for path in "${required_inputs[@]}"; do
    printf '%s\0' "$path" >>"$file_list"
done
[[ -s $file_list ]] || fail 'source file list is empty'
sort -zu -o "$file_list" "$file_list"

# Reject archive paths that can escape the source tree through a link. Parent
# links are rejected even when they currently resolve inside the tree, so tar
# cannot walk a different tree while packaging a path below them.
while IFS= read -r -d '' path; do
    [[ $path != /* ]] || fail "unsafe source archive path: $path"
    case /$path/ in */../*) fail "unsafe source archive path: $path" ;; esac
    IFS=/ read -r -a components <<<"$path"
    parent=
    for ((i = 0; i < ${#components[@]} - 1; i++)); do
        parent=${parent:+$parent/}${components[i]}
        [[ ! -L $repo_root/$parent ]] || fail "symlinked parent in source archive path: $parent"
    done
    if [[ -L $repo_root/$path ]]; then
        link_target=$(readlink -- "$repo_root/$path") || fail "could not read source symlink: $path"
        [[ $link_target != /* ]] || fail "absolute source symlink is not allowed: $path"
        resolved=$(realpath -m -- "$repo_root/$path") || fail "could not resolve source symlink: $path"
        [[ $resolved == "$repo_root/"* ]] || fail "source symlink escapes repository: $path -> $link_target"
    fi
done <"$file_list"

hash_file_list=$work/source-hash-files.list0
while IFS= read -r -d '' path; do
    [[ -f $repo_root/$path && ! -L $repo_root/$path ]] && printf '%s\0' "$path" >>"$hash_file_list"
done <"$file_list"

mkdir -p "$output_dir"
(
    cd "$repo_root"
    xargs -0 -r sha256sum -- <"$hash_file_list"
) >"$output_dir/source-files.sha256"
tar -C "$repo_root" --null --files-from="$file_list" \
    --owner=0 --group=0 --numeric-owner --mtime='UTC 2026-09-30' \
    -cJf "$output_dir/source.tar.xz"

source_extracted=$work/source-extracted
runtime_extracted=$work/runtime-extracted
mkdir -p "$source_extracted" "$runtime_extracted"
tar -C "$source_extracted" -xJf "$output_dir/source.tar.xz"
while IFS= read -r -d '' path; do
    [[ -L $repo_root/$path ]] || continue
    [[ -L $source_extracted/$path ]] || fail "extracted source symlink is missing: $path"
    source_link_target=$(readlink -- "$repo_root/$path") || fail "could not read source symlink: $path"
    extracted_link_target=$(readlink -- "$source_extracted/$path") || fail "could not read extracted source symlink: $path"
    [[ $extracted_link_target == "$source_link_target" ]] ||
        fail "extracted source symlink target differs: $path"
done <"$file_list"
(
    cd "$source_extracted"
    sha256sum -c "$output_dir/source-files.sha256"
) >"$output_dir/source-manifest-check.log"

git -C "$repo_root" submodule status --recursive >"$output_dir/submodules.txt"
git -C "$repo_root" rev-parse HEAD >"$output_dir/git-head.txt"
git -C "$repo_root" status --short >"$output_dir/worktree-status.txt"
meson --version >"$output_dir/meson-version.txt"
"$rv64_gcc" --version >"$output_dir/rv64-compiler-version.txt"

stage=$work/stage
meson install -C "$build_dir" --destdir "$stage" \
    >"$output_dir/install.log" 2>&1
mapfile -t installed_qemus < <(find "$stage" -type f -path '*/bin/qemu-system-riscv64' -print)
[[ ${#installed_qemus[@]} -eq 1 ]] ||
    fail "expected one installed qemu-system-riscv64, found ${#installed_qemus[@]}"
(
    cd "$stage"
    find . -type f -print0 | sort -z | xargs -0 sha256sum
) >"$output_dir/runtime-files.sha256"
tar -C "$stage" --owner=0 --group=0 --numeric-owner \
    --mtime='UTC 2026-09-30' -cJf "$output_dir/runtime.tar.xz" .
tar -C "$runtime_extracted" -xJf "$output_dir/runtime.tar.xz"
(
    cd "$runtime_extracted"
    sha256sum -c "$output_dir/runtime-files.sha256"
) >"$output_dir/runtime-manifest-check.log"

"$rv64_gcc" -nostdlib -static -march=rv64im_zicsr -mabi=lp64 \
    -Wl,-Ttext=0x90000000 -Wl,--section-start=.data=0x90100000 \
    -Wl,--build-id=none "$source_extracted/tests/tcg/riscv64/cangyao-aia.S" \
    -o "$output_dir/guest.elf"

mapfile -t extracted_qemus < <(find "$runtime_extracted" -type f -path '*/bin/qemu-system-riscv64' -print)
[[ ${#extracted_qemus[@]} -eq 1 ]] ||
    fail "expected one extracted qemu-system-riscv64, found ${#extracted_qemus[@]}"
extracted_qemu=${extracted_qemus[0]}
extracted_prefix=${extracted_qemu%/bin/qemu-system-riscv64}

isolated=$work/isolated
mkdir -p "$isolated"
(
    cd "$isolated"
    env -i PATH=/usr/bin:/bin timeout 30 "$extracted_qemu" \
        -L "$extracted_prefix/share/qemu" \
        -machine cangyao-rv64 -accel tcg -m 1G \
        -bios "$output_dir/guest.elf" -display none -monitor none -serial stdio
) >"$output_dir/guest-boot.log" 2>&1
grep -qx 'CANGYAO_AIA_READY' "$output_dir/guest-boot.log" ||
    fail 'packaged guest did not start'
grep -qx 'CANGYAO_AIA_HART1_CLAIM7_CLEAR_PASS' "$output_dir/guest-boot.log" ||
    fail 'packaged guest did not complete its APLIC/IMSIC data path'

(
    cd "$isolated"
    env -i PATH=/usr/bin:/bin "$extracted_qemu" \
        -L "$extracted_prefix/share/qemu" \
        -machine "cangyao-rv64,dumpdtb=$output_dir/cangyao-rv64.dtb" \
        -m 4G -S -display none -monitor none -serial none
) >"$output_dir/dtb.log" 2>&1
[[ -s $output_dir/cangyao-rv64.dtb ]] || fail 'installed QEMU did not generate a DTB'

qemu_sha=$(sha256sum "$extracted_qemu" | awk '{print $1}')
source_sha=$(sha256sum "$output_dir/source.tar.xz" | awk '{print $1}')
runtime_sha=$(sha256sum "$output_dir/runtime.tar.xz" | awk '{print $1}')
printf 'format=cangyao-release-bundle-v1\nqemu_sha256=%s\nsource_archive_sha256=%s\nruntime_archive_sha256=%s\nguest_boot=PASS\naia_datapath=PASS\ndtb_generation=PASS\n' \
    "$qemu_sha" "$source_sha" "$runtime_sha" >"$output_dir/result.env"

(
    cd "$output_dir"
    sha256sum cangyao-rv64.dtb dtb.log git-head.txt guest-boot.log guest.elf \
        install.log meson-version.txt result.env runtime-files.sha256 \
        runtime-manifest-check.log runtime.tar.xz rv64-compiler-version.txt source-files.sha256 \
        source-manifest-check.log \
        source.tar.xz submodules.txt worktree-status.txt
) >"$output_dir/artifacts.sha256"
(
    cd "$output_dir"
    sha256sum -c artifacts.sha256
) >"$output_dir/artifacts-check.log"

printf 'Cangyao release bundle passed: %s\n' "$output_dir"
