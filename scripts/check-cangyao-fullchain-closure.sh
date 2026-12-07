#!/usr/bin/env bash
set -euo pipefail

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
scratch=

usage()
{
    printf 'usage: %s --finalize GATES_DIR ACCEPTANCE_DIR QEMU OUT_DIR | --verify OUT_DIR | --self-test\n' \
        "${0##*/}" >&2
}

fail()
{
    printf 'Cangyao full-chain closure: %s\n' "$*" >&2
    exit 1
}

sha256()
{
    sha256sum -- "$1" | awk '{ print $1 }'
}

regular_file()
{
    [[ -f $1 && ! -L $1 && -s $1 ]]
}

safe_relative()
{
    local path=$1
    [[ -n $path && $path != /* && $path != *$'\t'* && $path != *$'\n'* &&
       ! $path =~ (^|/)\.\.(/|$) ]]
}

canonical_directory()
{
    local path=$1 resolved
    [[ $path == /* ]] || path=$PWD/$path
    [[ -d $path && ! -L $path ]] || return 1
    resolved=$(readlink -f -- "$path") || return 1
    [[ $resolved != *$'\t'* && $resolved != *$'\n'* ]] || return 1
    printf '%s\n' "$resolved"
}

canonical_file()
{
    local path=$1 resolved
    [[ $path == /* ]] || path=$PWD/$path
    [[ -f $path && ! -L $path && -r $path ]] || return 1
    resolved=$(readlink -f -- "$path") || return 1
    [[ $resolved != *$'\t'* && $resolved != *$'\n'* ]] || return 1
    printf '%s\n' "$resolved"
}

table_field()
{
    local key=$1 path=$2
    awk -F '\t' -v key="$key" '
        $1 == key { count++; value = $2 }
        END { if (count != 1) exit 1; print value }
    ' "$path"
}

env_field()
{
    local key=$1 path=$2
    awk -F '=' -v key="$key" '
        $1 == key { count++; value = substr($0, index($0, "=") + 1) }
        END { if (count != 1) exit 1; print value }
    ' "$path"
}

tree_is_regular()
{
    local root=$1 path
    [[ -d $root && ! -L $root ]] || return 1
    [[ -z $(find "$root" -type l -print -quit) ]] || return 1
    [[ -z $(find "$root" ! -type d ! -type f -print -quit) ]] || return 1
    while IFS= read -r -d '' path; do
        [[ $path != *$'\t'* && $path != *$'\n'* ]] || return 1
    done < <(find "$root" -print0)
}

verify_hash_inventory()
{
    local root=$1 manifest_rel=$2 manifest="$1/$2"
    local expected="$scratch/inventory.expected" actual="$scratch/inventory.actual"

    tree_is_regular "$root" || return 1
    regular_file "$manifest" || return 1
    awk '
        {
            if (length($0) < 67 || substr($0, 65, 2) != "  ") exit 1
            hash = substr($0, 1, 64)
            path = substr($0, 67)
            if (length(hash) != 64 || hash ~ /[^0-9a-f]/ || path == "" ||
                path ~ /[[:space:]\\]/ || path ~ /^\// || path ~ /(^|\/)\.\.($|\/)/) exit 1
            sub(/^\.\//, "", path)
            if (path == "" || path ~ /[[:space:]\\]/ || path ~ /^\// ||
                path ~ /(^|\/)\.($|\/)/ || path ~ /(^|\/)\.\.($|\/)/) exit 1
            print path
        }
        END { if (NR == 0) exit 1 }
    ' "$manifest" >"$expected" || return 1
    [[ -z $(LC_ALL=C sort "$expected" | uniq -d) ]] || return 1
    (cd "$root" && sha256sum -c "$manifest_rel") >/dev/null || return 1
    find "$root" -type f ! -path "$manifest" -printf '%P\n' |
        LC_ALL=C sort >"$actual"
    LC_ALL=C sort "$expected" -o "$expected"
    cmp -s "$actual" "$expected"
}

verify_acceptance_artifacts()
{
    local root=$1 manifest="$1/artifacts.sha256"
    local expected="$scratch/acceptance.expected" actual="$scratch/acceptance.actual"

    tree_is_regular "$root" || return 1
    regular_file "$manifest" || return 1
    awk '
        {
            if (length($0) < 67 || substr($0, 65, 2) != "  ") exit 1
            hash = substr($0, 1, 64)
            path = substr($0, 67)
            if (length(hash) != 64 || hash ~ /[^0-9a-f]/ || path == "" ||
                path ~ /[[:space:]\\]/ || path ~ /^\// || path ~ /(^|\/)\.\.($|\/)/) exit 1
            sub(/^\.\//, "", path)
            print path
        }
        END { if (NR == 0) exit 1 }
    ' "$manifest" >"$expected" || return 1
    [[ -z $(LC_ALL=C sort "$expected" | uniq -d) ]] || return 1
    (cd "$root" && sha256sum -c artifacts.sha256) >/dev/null || return 1
    {
        find "$root" -type f ! -path "$manifest" ! -path "$root/isolated-package/*" \
            -printf '%P\n'
        printf '%s\n' isolated-package/provenance/package-files.sha256
    } | LC_ALL=C sort >"$actual"
    LC_ALL=C sort "$expected" -o "$expected"
    cmp -s "$actual" "$expected"
}

write_tree_snapshot()
{
    local label=$1 root=$2 manifest=$3 path relative digest
    tree_is_regular "$root" || return 1
    printf 'root\t%s\t%s\n' "$label" "$root" >>"$manifest"
    while IFS= read -r -d '' path; do
        relative=${path#"$root"/}
        safe_relative "$relative" || return 1
        digest=$(sha256 "$path") || return 1
        printf 'file\t%s\t%s\t%s\n' "$label" "$relative" "$digest" >>"$manifest"
    done < <(find "$root" -type f -print0 | LC_ALL=C sort -z)
}

verify_tree_snapshot()
{
    local label=$1 root=$2 manifest=$3 expected="$scratch/tree.expected"
    local actual="$scratch/tree.actual" path relative digest declared_root
    declared_root=$(awk -F '\t' -v label="$label" \
        '$1 == "root" && $2 == label { count++; value = $3 } \
        END { if (count != 1) exit 1; print value }' "$manifest") || return 1
    [[ $declared_root == "$root" ]] || return 1
    tree_is_regular "$root" || return 1
    awk -F '\t' -v label="$label" '
        $1 == "file" && $2 == label {
            if (NF != 4 || $4 !~ /^[0-9a-f]+$/ || length($4) != 64 || $3 == "" ||
                $3 ~ /^\// || $3 ~ /(^|\/)\.\.($|\/)/ || $3 ~ /[\t\n]/) exit 1
            print $3
        }
        END { if (NR == 0) exit 1 }
    ' "$manifest" >"$expected" || return 1
    [[ -z $(LC_ALL=C sort "$expected" | uniq -d) ]] || return 1
    {
        while IFS= read -r relative; do
            safe_relative "$relative" || return 1
            path=$root/$relative
            [[ -f $path && ! -L $path ]] || return 1
            digest=$(sha256 "$path") || return 1
            declared=$(awk -F '\t' -v label="$label" -v relative="$relative" \
                '$1 == "file" && $2 == label && $3 == relative { count++; value = $4 } \
                END { if (count != 1) exit 1; print value }' "$manifest") || return 1
            [[ $digest == "$declared" ]] || return 1
            printf '%s\n' "$relative"
        done <"$expected"
    } >"$scratch/tree.checked" || return 1
    find "$root" -type f -printf '%P\n' | LC_ALL=C sort >"$actual"
    LC_ALL=C sort "$scratch/tree.checked" -o "$scratch/tree.checked"
    cmp -s "$actual" "$scratch/tree.checked"
}

verify_summary()
{
    local summary=$1
    regular_file "$summary" || return 1
    awk -F '\t' '
        BEGIN {
            count = split("dts-sync p2 p5 p4-profile-contract aia " \
                "linux-balloon linux-ivshmem linux-vsock " \
                "linux-vhost-user-rng linux-vhost-user-scsi linux-vhost-user-snd " \
                "linux-vhost-user-gpio linux-vhost-user-i2c linux-vhost-user-spi " \
                "p3 linux-bsp p4-dtb-compat emmc-linux emmc-linux-native " \
                "bsp-autoboot bsp-disk-root emmc-uboot vhost-user-fs " \
                "p4-profiles f4-scope-fidelity matrix", expected, " ")
            if (count != 26) exit 1
            for (i = 1; i <= count; i++) required[expected[i]] = 1
        }
        $1 == "matrix-evidence" {
            if (NF != 3 || $2 != "-") exit 1
            matrix++
            next
        }
        {
            if (NF != 3 || !($1 in required) || $2 != "PASS" || seen[$1]++) exit 1
            lanes++
        }
        END {
            if (lanes != 26 || matrix != 1) exit 1
            for (name in required) if (!seen[name]) exit 1
        }
    ' "$summary"
}

verify_summary_self_test()
{
    local fixture=$scratch/summary-self-test.tsv
    local lanes='dts-sync p2 p5 p4-profile-contract aia linux-balloon linux-ivshmem linux-vsock linux-vhost-user-rng linux-vhost-user-scsi linux-vhost-user-snd linux-vhost-user-gpio linux-vhost-user-i2c linux-vhost-user-spi p3 linux-bsp p4-dtb-compat emmc-linux emmc-linux-native bsp-autoboot bsp-disk-root emmc-uboot vhost-user-fs p4-profiles f4-scope-fidelity matrix'
    : >"$fixture"
    for lane in $lanes; do printf '%s\tPASS\tfixture\n' "$lane" >>"$fixture"; done
    printf 'matrix-evidence\t-\tfixture\n' >>"$fixture"
    verify_summary "$fixture" || fail 'self-test rejected the exact 26-lane matrix'
    # Preserve matrix-evidence and 26 unique PASS rows, but replace the
    # historical matrix lane with an unknown unique lane.
    sed '/^matrix\tPASS\t/d' "$fixture" >"$fixture.bad"
    printf 'unknown-lane\tPASS\tfixture\n' >>"$fixture.bad"
    if verify_summary "$fixture.bad"; then
        fail 'self-test accepted 26 unique PASS rows with an unknown lane replacing matrix'
    fi
}

verify_source_manifest()
{
    local root=$1 declared_sha=$2 manifest="$1/provenance/source-archives.sha256"
    local expected="$scratch/source.expected" actual="$scratch/source.actual"

    regular_file "$manifest" || return 1
    [[ $(sha256 "$manifest") == "$declared_sha" ]] || return 1
    awk '
        {
            if (length($0) < 67 || substr($0, 65, 2) != "  ") exit 1
            hash = substr($0, 1, 64)
            path = substr($0, 67)
            if (length(hash) != 64 || hash ~ /[^0-9a-f]/ || path !~ /^sources\/[A-Za-z0-9_.+-]+\.tar\.xz$/) exit 1
            print path "\t" hash
        }
        END { if (NR == 0) exit 1 }
    ' "$manifest" >"$expected" || return 1
    [[ -z $(cut -f1 "$expected" | LC_ALL=C sort | uniq -d) ]] || return 1
    (cd "$root" && sha256sum -c provenance/source-archives.sha256) >/dev/null || return 1
    find "$root/sources" -maxdepth 1 -type f -name '*.tar.xz' -printf 'sources/%f\n' |
        LC_ALL=C sort >"$actual"
    cut -f1 "$expected" | LC_ALL=C sort >"$scratch/source.expected.paths"
    cmp -s "$actual" "$scratch/source.expected.paths"
}

verify_source_rows()
{
    local label=$1 root=$2 manifest=$3 manifest_sha=$4
    local actual="$scratch/archive.actual" expected="$scratch/archive.expected"
    local relative digest

    verify_source_manifest "$root" "$manifest_sha" || return 1
    awk -F '\t' -v label="$label" \
        '$1 == "archive" && $2 == label { if (NF != 4) exit 1; print $3 "\t" $4 }' \
        "$manifest" | LC_ALL=C sort >"$actual"
    awk -F '\t' '{ print $1 "\t" $2 }' "$scratch/source.expected" |
        LC_ALL=C sort >"$expected"
    cmp -s "$actual" "$expected"
}

verify_elf_pair()
{
    local package_elf=$1 qemu=$2 expected_sha=$3 package_sha qemu_sha
    [[ -f $package_elf && ! -L $package_elf && -x $package_elf &&
       -f $qemu && ! -L $qemu && -x $qemu ]] || return 1
    readelf -h "$package_elf" >/dev/null 2>&1 || return 1
    readelf -h "$qemu" >/dev/null 2>&1 || return 1
    package_sha=$(sha256 "$package_elf") || return 1
    qemu_sha=$(sha256 "$qemu") || return 1
    [[ $package_sha == "$qemu_sha" && $qemu_sha == "$expected_sha" ]]
}

verify_package_and_acceptance()
{
    local acceptance=$1 qemu=$2 package=$1/isolated-package
    local context=$package/provenance/rebuild-context.tsv
    local rebuild_logs=$package/provenance/rebuild-logs
    local expected_qemu_sha bootstrap_root bootstrap_manifest_sha linux_archive
    local linux_archive_sha patch_relative patch_path patch_sha package_elf wrapper_sha path log_name
    local result=$acceptance/result.env

    verify_acceptance_artifacts "$acceptance" || return 1
    verify_hash_inventory "$package" provenance/package-files.sha256 || return 1
    for path in \
        "$package/provenance/package-files.sha256" \
        "$package/provenance/source-archives.sha256" \
        "$package/provenance/rebuild-context.tsv" \
        "$package/provenance/compiler-versions.txt" \
        "$package/provenance/build-inputs.tsv" \
        "$rebuild_logs/rebuild-linux-uart.patch.log" \
        "$package/runtime/usr/local/bin/qemu-system-riscv64" \
        "$package/bin/qemu-system-riscv64" \
        "$acceptance/bootrom-package-check.exit-code" \
        "$acceptance/bootrom-package-check.stdout.log" \
        "$acceptance/bootrom-ext4-root-check.exit-code" \
        "$acceptance/bootrom-ext4-root-check.stdout.log" \
        "$result"; do
        regular_file "$path" || return 1
    done
    [[ -d $rebuild_logs && ! -L $rebuild_logs ]] || return 1
    for log_name in rebuild-uboot.log rebuild-uboot-legacy.log \
        rebuild-opensbi-zero.log rebuild-linux.log rebuild-buildroot.log rebuild-qemu.log \
        rebuild-linux-uart.patch.log; do
        regular_file "$rebuild_logs/$log_name" || return 1
    done
    rg -Fq 'Original Buildroot cross compiler (Linux/OpenSBI/U-Boot firmware)' \
        "$package/provenance/compiler-versions.txt" || return 1
    rg -Fq 'Independent rebuilt Buildroot cross compiler (Buildroot rootfs)' \
        "$package/provenance/compiler-versions.txt" || return 1

    expected_qemu_sha=$(table_field qemu_sha256 "$context") || return 1
    [[ $expected_qemu_sha =~ ^[0-9a-f]{64}$ ]] || return 1
    bootstrap_root=$(table_field bootstrap_package "$context") || return 1
    bootstrap_root=$(canonical_directory "$bootstrap_root") || return 1
    bootstrap_manifest_sha=$(table_field bootstrap_package_manifest_sha256 "$context") || return 1
    [[ $bootstrap_manifest_sha =~ ^[0-9a-f]{64}$ ]] || return 1
    [[ $(sha256 "$bootstrap_root/provenance/package-files.sha256") == "$bootstrap_manifest_sha" ]] || return 1
    verify_hash_inventory "$bootstrap_root" provenance/package-files.sha256 || return 1
    verify_source_manifest "$bootstrap_root" \
        "$(sha256 "$bootstrap_root/provenance/source-archives.sha256")" || return 1
    verify_source_manifest "$package" "$(sha256 "$package/provenance/source-archives.sha256")" || return 1

    linux_archive=$(table_field linux_source_archive "$context") || return 1
    linux_archive=$(canonical_file "$linux_archive") || return 1
    [[ $linux_archive == "$bootstrap_root/sources/linux.tar.xz" ]] || return 1
    linux_archive_sha=$(table_field linux_source_archive_sha256 "$context") || return 1
    [[ $linux_archive_sha =~ ^[0-9a-f]{64}$ && $(sha256 "$linux_archive") == "$linux_archive_sha" ]] || return 1
    patch_relative=$(table_field linux_source_patch "$context") || return 1
    safe_relative "$patch_relative" || return 1
    [[ $patch_relative == provenance/rebuild-logs/rebuild-linux-uart.patch.log ]] || return 1
    patch_path=$(canonical_file "$package/$patch_relative") || return 1
    patch_sha=$(table_field linux_source_patch_sha256 "$context") || return 1
    [[ $patch_sha =~ ^[0-9a-f]{64}$ && $(sha256 "$patch_path") == "$patch_sha" ]] || return 1

    [[ $(<"$acceptance/bootrom-package-check.exit-code") == 0 ]] || return 1
    [[ $(<"$acceptance/bootrom-ext4-root-check.exit-code") == 0 ]] || return 1
    rg -Fq 'Cangyao BootROM package checks PASS: 12/12 media negatives; 9/9 startup guards; two ROM-to-Linux cycles' \
        "$acceptance/bootrom-package-check.stdout.log" || return 1
    rg -Fq 'Cangyao BootROM ext4 root acceptance PASS: guest reboot, poweroff, same-backend restart, persistence, and missing-root rejection' \
        "$acceptance/bootrom-ext4-root-check.stdout.log" || return 1
    [[ $(env_field qemu_elf_sha256 "$result") == "$expected_qemu_sha" ]] || return 1
    wrapper_sha=$(env_field qemu_wrapper_sha256 "$result") || return 1
    [[ $wrapper_sha =~ ^[0-9a-f]{64}$ &&
       $wrapper_sha == "$(env_field qemu_sha256 "$result")" &&
       $wrapper_sha == "$(sha256 "$package/bin/qemu-system-riscv64")" ]] || return 1
    [[ $(env_field package_manifest_sha256 "$result") == \
        "$(sha256 "$package/provenance/package-files.sha256")" ]] || return 1
    [[ $(env_field delivery_mode "$result") == legacy+bootrom ]] || return 1
    [[ $(env_field package_manifest "$result") == PASS &&
       $(env_field bootrom_package_two_cycle_acceptance "$result") == PASS &&
       $(env_field bootrom_ext4_lifecycle_acceptance "$result") == PASS &&
       $(env_field bootrom_launcher_fixed_profile_and_default_media_copy "$result") == PASS &&
       $(env_field package_media_unchanged "$result") == PASS &&
       $(env_field file_trace_original_workspace_access "$result") == NONE ]] || return 1

    package_elf=$package/runtime/usr/local/bin/qemu-system-riscv64
    verify_elf_pair "$package_elf" "$qemu" "$expected_qemu_sha" || return 1
    printf '%s\n' "$bootstrap_root" "$bootstrap_manifest_sha" \
        "$expected_qemu_sha" "$patch_path" "$patch_sha" "$package_elf"
}

verify_gates()
{
    local gates=$1 qemu=$2
    verify_summary "$gates/summary.tsv" || return 1
    bash "$script_dir/check-cangyao-f4-scope.sh" --verify "$gates" "$qemu" || return 1
}

validate_evidence()
{
    local gates=$1 acceptance=$2 qemu=$3
    verify_gates "$gates" "$qemu" || fail 'F4 scope verification or 26-lane gate summary failed'
    verify_package_and_acceptance "$acceptance" "$qemu" >/dev/null ||
        fail 'isolated package, rebuild provenance, BootROM acceptance, or ELF binding failed'
}

write_source_rows()
{
    local label=$1 root=$2 manifest=$3 digest path
    digest=$(sha256 "$root/provenance/source-archives.sha256") || return 1
    verify_source_manifest "$root" "$digest" || return 1
    printf 'source-root\t%s\t%s\n' "$label" "$root" >>"$manifest"
    printf 'source-manifest\t%s\tprovenance/source-archives.sha256\t%s\n' \
        "$label" "$digest" >>"$manifest"
    while IFS=$'\t' read -r path source_digest; do
        printf 'archive\t%s\t%s\t%s\n' "$label" "$path" "$source_digest" >>"$manifest"
    done < <(awk '{ print substr($0, 67) "\t" substr($0, 1, 64) }' \
        "$root/provenance/source-archives.sha256")
}

write_manifest_header()
{
    local manifest=$1 bootstrap_root=$2 bootstrap_sha=$3 qemu=$4 qemu_sha=$5
    local patch_path=$6 patch_sha=$7 package_elf=$8
    {
        printf 'format\tcangyao-fullchain-closure-v1\n'
        printf 'scope\tQEMU-only integrated candidate closure; not release approval; no physical-board validation\n'
        printf 'meta\tqemu_sha256\t%s\n' "$qemu_sha"
        printf 'meta\tfull_gate_pass_lanes\t26\n'
        printf 'meta\tbootstrap_package_manifest_sha256\t%s\n' "$bootstrap_sha"
        printf 'root\tbootstrap-package\t%s\n' "$bootstrap_root"
        printf 'artifact\tqemu-elf\t%s\t%s\n' "$qemu" "$qemu_sha"
        printf 'artifact\tpackaged-qemu-elf\t%s\t%s\n' "$package_elf" "$qemu_sha"
        printf 'artifact\tlinux-source-patch\t%s\t%s\n' "$patch_path" "$patch_sha"
    } >"$manifest"
}

write_manifest()
{
    local manifest=$1 gates=$2 acceptance=$3 qemu=$4
    local package=$acceptance/isolated-package bootstrap_root bootstrap_sha qemu_sha patch_path patch_sha package_elf
    local package_values_text
    local -a package_values=()

    package_values_text=$(verify_package_and_acceptance "$acceptance" "$qemu") ||
        fail 'evidence changed while writing the closure manifest'
    mapfile -t package_values <<<"$package_values_text"
    ((${#package_values[@]} == 6)) || fail 'closure evidence binding returned an incomplete identity record'
    bootstrap_root=${package_values[0]}
    bootstrap_sha=${package_values[1]}
    qemu_sha=${package_values[2]}
    patch_path=${package_values[3]}
    patch_sha=${package_values[4]}
    package_elf=${package_values[5]}
    write_manifest_header "$manifest" "$bootstrap_root" "$bootstrap_sha" "$qemu" \
        "$qemu_sha" "$patch_path" "$patch_sha" "$package_elf"
    write_tree_snapshot gates "$gates" "$manifest" || fail 'could not snapshot gate evidence'
    write_tree_snapshot acceptance "$acceptance" "$manifest" || fail 'could not snapshot acceptance evidence'
    write_source_rows bootstrap "$bootstrap_root" "$manifest" || fail 'could not snapshot bootstrap source hashes'
    write_source_rows current "$package" "$manifest" || fail 'could not snapshot current source hashes'
}

manifest_value()
{
    local kind=$1 key=$2 manifest=$3
    if [[ $kind == scope ]]; then
        awk -F '\t' '
            $1 == "scope" { count++; value = $2 }
            END { if (count != 1) exit 1; print value }
        ' "$manifest"
        return
    fi
    awk -F '\t' -v kind="$kind" -v key="$key" '
        $1 == kind && $2 == key { count++; value = $3 }
        END { if (count != 1) exit 1; print value }
    ' "$manifest"
}

manifest_artifact()
{
    local label=$1 column=$2 manifest=$3
    awk -F '\t' -v label="$label" -v column="$column" \
        '$1 == "artifact" && $2 == label { count++; value = $column } \
        END { if (count != 1) exit 1; print value }' "$manifest"
}

verify_manifest_shape()
{
    local manifest=$1
    awk -F '\t' '
        $1 == "format" {
            if (NF != 2 || $2 != "cangyao-fullchain-closure-v1" || format++) exit 1
            next
        }
        $1 == "scope" {
            if (NF != 2 || scope++) exit 1
            next
        }
        $1 == "meta" {
            if (NF != 3 || $2 == "" || $3 == "" || seen["meta:" $2]++) exit 1
            next
        }
        $1 == "root" {
            if (NF != 3 || $2 == "" || $3 == "" || seen["root:" $2]++) exit 1
            next
        }
        $1 == "file" {
            if (NF != 4 || $2 == "" || $3 == "" || length($4) != 64 || $4 ~ /[^0-9a-f]/ ||
                seen["file:" $2 ":" $3]++) exit 1
            next
        }
        $1 == "artifact" {
            if (NF != 4 || $2 == "" || $3 == "" || length($4) != 64 || $4 ~ /[^0-9a-f]/ || seen["artifact:" $2]++) exit 1
            next
        }
        $1 == "source-root" {
            if (NF != 3 || $2 == "" || $3 == "" || seen["source-root:" $2]++) exit 1
            next
        }
        $1 == "source-manifest" {
            if (NF != 4 || $2 == "" || $3 == "" || length($4) != 64 || $4 ~ /[^0-9a-f]/ || seen["source-manifest:" $2]++) exit 1
            next
        }
        $1 == "archive" {
            if (NF != 4 || $2 == "" || $3 == "" || length($4) != 64 || $4 ~ /[^0-9a-f]/ || seen["archive:" $2 ":" $3]++) exit 1
            next
        }
        { exit 1 }
        END { if (format != 1 || scope != 1) exit 1 }
    ' "$manifest"
}

verify_source_records()
{
    local label=$1 manifest=$2 root source_manifest source_sha
    root=$(manifest_value source-root "$label" "$manifest") || return 1
    root=$(canonical_directory "$root") || return 1
    source_manifest=$(awk -F '\t' -v label="$label" \
        '$1 == "source-manifest" && $2 == label { count++; path = $3; digest = $4 } \
        END { if (count != 1) exit 1; print path "\t" digest }' "$manifest") || return 1
    IFS=$'\t' read -r source_manifest source_sha <<<"$source_manifest"
    safe_relative "$source_manifest" || return 1
    [[ $source_manifest == provenance/source-archives.sha256 ]] || return 1
    verify_source_rows "$label" "$root" "$manifest" "$source_sha"
}

verify_closure()
{
    local output=$1 manifest=$1/closure-manifest.tsv sidecar=$1/closure-manifest.sha256
    local gates acceptance qemu bootstrap_root bootstrap_sha expected_sha package_elf patch_path patch_sha
    local binding_text bootstrap_source_root current_source_root package_root
    local -a binding_values=()
    local actual_inventory="$scratch/closure.actual" expected_inventory="$scratch/closure.expected"

    [[ -d $output && ! -L $output ]] || fail "closure output is not a directory: $output"
    [[ $(stat -c '%a' "$output") == 500 ]] || fail 'closure output directory is not read-only'
    if ! regular_file "$manifest" || ! regular_file "$sidecar"; then
        fail 'closure manifest or SHA file is missing'
    fi
    [[ $(stat -c '%a' "$manifest") == 400 && $(stat -c '%a' "$sidecar") == 400 ]] ||
        fail 'closure manifest files are not read-only'
    tree_is_regular "$output" || fail 'closure output contains symlinks or special files'
    find "$output" -mindepth 1 -printf '%P\n' | LC_ALL=C sort >"$actual_inventory"
    printf '%s\n' closure-manifest.sha256 closure-manifest.tsv | LC_ALL=C sort >"$expected_inventory"
    cmp -s "$actual_inventory" "$expected_inventory" || fail 'closure output has missing or extra files'
    (cd "$output" && sha256sum -c closure-manifest.sha256) >/dev/null ||
        fail 'closure manifest SHA256 does not verify'
    verify_manifest_shape "$manifest" || fail 'closure manifest structure is invalid'
    [[ $(manifest_value scope - "$manifest") == \
        'QEMU-only integrated candidate closure; not release approval; no physical-board validation' ]] ||
        fail 'closure scope statement is invalid'

    gates=$(manifest_value root gates "$manifest") || fail 'gate evidence root is missing'
    acceptance=$(manifest_value root acceptance "$manifest") || fail 'acceptance evidence root is missing'
    bootstrap_root=$(manifest_value root bootstrap-package "$manifest") || fail 'bootstrap package root is missing'
    qemu=$(manifest_artifact qemu-elf 3 "$manifest") || fail 'QEMU ELF path is missing'
    expected_sha=$(manifest_value meta qemu_sha256 "$manifest") || fail 'expected QEMU SHA256 is missing'
    bootstrap_sha=$(manifest_value meta bootstrap_package_manifest_sha256 "$manifest") ||
        fail 'bootstrap package manifest SHA256 is missing'
    package_elf=$(manifest_artifact packaged-qemu-elf 3 "$manifest") || fail 'packaged QEMU ELF path is missing'
    patch_path=$(manifest_artifact linux-source-patch 3 "$manifest") || fail 'Linux DTS patch path is missing'
    patch_sha=$(manifest_artifact linux-source-patch 4 "$manifest") || fail 'Linux DTS patch SHA256 is missing'
    [[ $expected_sha =~ ^[0-9a-f]{64}$ && $bootstrap_sha =~ ^[0-9a-f]{64}$ ]] ||
        fail 'closure SHA256 metadata is malformed'
    [[ $(manifest_value meta full_gate_pass_lanes "$manifest") == 26 ]] ||
        fail 'closure does not declare 26 full gate lanes'

    gates=$(canonical_directory "$gates") || fail 'gate evidence root is missing or noncanonical'
    acceptance=$(canonical_directory "$acceptance") || fail 'acceptance evidence root is missing or noncanonical'
    bootstrap_root=$(canonical_directory "$bootstrap_root") || fail 'bootstrap package root is missing or noncanonical'
    qemu=$(canonical_file "$qemu") || fail 'passed QEMU ELF is missing or noncanonical'
    package_elf=$(canonical_file "$package_elf") || fail 'packaged QEMU ELF is missing or noncanonical'
    patch_path=$(canonical_file "$patch_path") || fail 'Linux DTS patch artifact is missing or noncanonical'
    [[ $(sha256 "$patch_path") == "$patch_sha" ]] || fail 'Linux DTS patch artifact hash drifted'
    [[ $package_elf == "$acceptance/isolated-package/runtime/usr/local/bin/qemu-system-riscv64" ]] ||
        fail 'manifest QEMU artifact points to a package wrapper or unexpected path'

    verify_tree_snapshot gates "$gates" "$manifest" || fail 'gate evidence has missing, extra, symlinked, or drifted files'
    verify_tree_snapshot acceptance "$acceptance" "$manifest" || fail 'acceptance evidence has missing, extra, symlinked, or drifted files'
    verify_gates "$gates" "$qemu" || fail 'F4 scope verification or 26-lane gate summary failed'
    binding_text=$(verify_package_and_acceptance "$acceptance" "$qemu") ||
        fail 'isolated package, rebuild provenance, BootROM acceptance, or ELF binding failed'
    mapfile -t binding_values <<<"$binding_text"
    ((${#binding_values[@]} == 6)) || fail 'acceptance identity record is incomplete'
    [[ ${binding_values[0]} == "$bootstrap_root" &&
       ${binding_values[1]} == "$bootstrap_sha" &&
       ${binding_values[2]} == "$expected_sha" &&
       ${binding_values[3]} == "$patch_path" &&
       ${binding_values[4]} == "$patch_sha" &&
       ${binding_values[5]} == "$package_elf" ]] ||
        fail 'closure manifest identities differ from the accepted package context'
    bootstrap_source_root=$(manifest_value source-root bootstrap "$manifest") ||
        fail 'bootstrap source root is missing'
    current_source_root=$(manifest_value source-root current "$manifest") ||
        fail 'current source root is missing'
    package_root=$(readlink -f -- "$acceptance/isolated-package") || fail 'cannot resolve isolated package root'
    [[ $bootstrap_source_root == "$bootstrap_root" && $current_source_root == "$package_root" ]] ||
        fail 'source archive roots differ from the accepted package identities'
    [[ $(sha256 "$bootstrap_root/provenance/package-files.sha256") == "$bootstrap_sha" ]] ||
        fail 'bootstrap package manifest hash drifted'
    verify_hash_inventory "$bootstrap_root" provenance/package-files.sha256 ||
        fail 'bootstrap package inventory is incomplete or changed'
    verify_source_records bootstrap "$manifest" || fail 'bootstrap source archive set changed'
    verify_source_records current "$manifest" || fail 'current source archive set changed'
    [[ $(manifest_artifact qemu-elf 4 "$manifest") == "$expected_sha" &&
       $(manifest_artifact packaged-qemu-elf 4 "$manifest") == "$expected_sha" ]] ||
        fail 'QEMU ELF hashes differ from the recorded parent SHA256'
    verify_elf_pair "$package_elf" "$qemu" "$expected_sha" ||
        fail 'QEMU ELF identity differs from the packaged QEMU ELF'
    printf 'Cangyao full-chain closure verified: 26/26 gates, F4, isolated package, rebuild sources, and QEMU ELF; QEMU-only candidate.\n'
}

finalize()
{
    local gates acceptance qemu output output_parent manifest bootstrap_root
    gates=$(canonical_directory "$1") || fail "gate evidence directory is missing or noncanonical: $1"
    acceptance=$(canonical_directory "$2") || fail "acceptance evidence directory is missing or noncanonical: $2"
    qemu=$(canonical_file "$3") || fail "QEMU ELF is missing or noncanonical: $3"
    [[ $4 == /* ]] || output=$PWD/$4
    [[ $4 == /* ]] && output=$4
    output=$(realpath -m -- "$output") || fail 'cannot canonicalize closure output path'
    [[ $output != *$'\t'* && $output != *$'\n'* ]] || fail 'closure output path contains a tab or newline'
    [[ ! -e $output && ! -L $output ]] || fail "closure output already exists: $output"
    bootstrap_root=$(table_field bootstrap_package "$acceptance/isolated-package/provenance/rebuild-context.tsv") ||
        fail 'accepted package does not identify its bootstrap package root'
    bootstrap_root=$(canonical_directory "$bootstrap_root") || fail 'bootstrap package root is missing or noncanonical'
    case "$output/" in
        "$gates/"*|"$acceptance/"*|"$bootstrap_root/"*) fail 'closure output must be outside evidence and bootstrap package trees' ;;
    esac
    case "$gates/" in "$output/"*) fail 'gate evidence is inside the closure output' ;; esac
    case "$acceptance/" in "$output/"*) fail 'acceptance evidence is inside the closure output' ;; esac
    case "$bootstrap_root/" in "$output/"*) fail 'bootstrap package is inside the closure output' ;; esac
    verify_elf_pair "$acceptance/isolated-package/runtime/usr/local/bin/qemu-system-riscv64" \
        "$qemu" "$(sha256 "$qemu")" || fail 'passed QEMU is not the packaged runtime ELF'
    validate_evidence "$gates" "$acceptance" "$qemu"
    output_parent=$(dirname -- "$output")
    mkdir -p -- "$output_parent"
    mkdir -- "$output"
    output=$(cd "$output" && pwd -P)
    manifest=$output/closure-manifest.tsv
    write_manifest "$manifest" "$gates" "$acceptance" "$qemu"
    (cd "$output" && sha256sum closure-manifest.tsv >closure-manifest.sha256)
    chmod 0400 "$manifest" "$output/closure-manifest.sha256"
    chmod 0500 "$output"
    verify_closure "$output"
}

self_test()
{
    local fixture gates acceptance manifest package_elf qemu_elf wrapper wrapper_sha
    local bootstrap current patch_file bootstrap_sha qemu_sha input_sha package
    scratch=$(mktemp -d "${TMPDIR:-/tmp}/cangyao-closure-selftest.XXXXXX")
    trap 'rm -rf -- "$scratch"' EXIT HUP INT TERM
    fixture=$scratch/fixture
    gates=$fixture/gates
    acceptance=$fixture/acceptance
    manifest=$fixture/closure-manifest.tsv
    bootstrap=$fixture/bootstrap
    current=$fixture/current
    patch_file=$fixture/rebuild-linux-uart.patch.log
    package_elf=$fixture/package/runtime/usr/local/bin/qemu-system-riscv64
    package=$acceptance/isolated-package
    qemu_elf=$fixture/qemu-system-riscv64
    wrapper=$fixture/package/bin/qemu-system-riscv64
    mkdir -p "$gates" "$acceptance/isolated-package/provenance" \
        "$acceptance/isolated-package/bin" "$bootstrap/provenance" "$bootstrap/sources" \
        "$current/provenance" "$current/sources" "$(dirname "$package_elf")" \
        "$(dirname "$wrapper")"
    printf 'fixed gate evidence\n' >"$gates/gate.log"
    printf 'fixed acceptance evidence\n' >"$acceptance/result.env"
    printf 'fixed package input\n' >"$package/bin/input"
    (cd "$package" && sha256sum bin/input >provenance/package-files.sha256)
    verify_hash_inventory "$package" provenance/package-files.sha256 ||
        fail 'self-test rejected the unprefixed package inventory control'
    input_sha=$(sha256 "$package/bin/input")
    printf '%s  ./bin/input\n' "$input_sha" >"$package/provenance/package-files.sha256"
    verify_hash_inventory "$package" provenance/package-files.sha256 ||
        fail 'self-test rejected the package inventory ./ path format'
    printf '%s  bin/input\n%s  ./bin/input\n' "$input_sha" "$input_sha" \
        >"$package/provenance/package-files.sha256"
    if verify_hash_inventory "$package" provenance/package-files.sha256; then
        fail 'self-test accepted duplicate paths after ./ normalization'
    fi
    printf '%s  ../bin/input\n' "$input_sha" >"$package/provenance/package-files.sha256"
    if verify_hash_inventory "$package" provenance/package-files.sha256; then
        fail 'self-test accepted an unsafe package inventory path'
    fi
    (cd "$package" && sha256sum bin/input >provenance/package-files.sha256)
    ln -s bin/input "$package/symlink-input"
    if verify_hash_inventory "$package" provenance/package-files.sha256; then
        fail 'self-test accepted a symlink in the package tree'
    fi
    rm -- "$package/symlink-input"
    printf 'unexpected package file\n' >"$package/extra-input"
    if verify_hash_inventory "$package" provenance/package-files.sha256; then
        fail 'self-test accepted an extra package file'
    fi
    rm -- "$package/extra-input"
    (cd "$acceptance" && sha256sum ./result.env isolated-package/provenance/package-files.sha256 >artifacts.sha256)
    printf 'bootstrap archive bytes\n' >"$bootstrap/sources/linux.tar.xz"
    printf 'current archive bytes\n' >"$current/sources/linux.tar.xz"
    printf 'ten UART width edits\n' >"$patch_file"
    (cd "$bootstrap" && sha256sum sources/linux.tar.xz >provenance/source-archives.sha256)
    (cd "$current" && sha256sum sources/linux.tar.xz >provenance/source-archives.sha256)
    (cd "$bootstrap" && sha256sum provenance/source-archives.sha256 sources/linux.tar.xz >provenance/package-files.sha256)
    cp -L -- /bin/true "$package_elf"
    cp -L -- /bin/true "$qemu_elf"
    chmod 0755 "$package_elf" "$qemu_elf"
    qemu_sha=$(sha256 "$qemu_elf")
    bootstrap_sha=$(sha256 "$bootstrap/provenance/source-archives.sha256")
    verify_hash_inventory "$package" provenance/package-files.sha256 ||
        fail 'self-test package inventory verification failed'
    verify_acceptance_artifacts "$acceptance" || fail 'self-test acceptance artifact inventory failed'
    verify_hash_inventory "$bootstrap" provenance/package-files.sha256 ||
        fail 'self-test bootstrap package inventory verification failed'
    : >"$manifest"
    write_manifest_header "$manifest" "$bootstrap" "$bootstrap_sha" "$qemu_elf" \
        "$qemu_sha" "$patch_file" "$(sha256 "$patch_file")" "$package_elf"
    write_tree_snapshot gates "$gates" "$manifest" || fail 'self-test could not create gate snapshot'
    write_tree_snapshot acceptance "$acceptance" "$manifest" || fail 'self-test could not create acceptance snapshot'
    write_source_rows bootstrap "$bootstrap" "$manifest" || fail 'self-test could not bind bootstrap source hashes'
    write_source_rows current "$current" "$manifest" || fail 'self-test could not bind current source hashes'
    verify_manifest_shape "$manifest" || fail 'self-test closure manifest structure failed'
    [[ $(manifest_value scope - "$manifest") == \
        'QEMU-only integrated candidate closure; not release approval; no physical-board validation' ]] ||
        fail 'self-test scope binding failed'
    verify_tree_snapshot gates "$gates" "$manifest" || fail 'self-test baseline gate tree verification failed'
    verify_tree_snapshot acceptance "$acceptance" "$manifest" || fail 'self-test baseline acceptance tree verification failed'
    verify_source_records bootstrap "$manifest" || fail 'self-test bootstrap source binding failed'
    verify_source_records current "$manifest" || fail 'self-test current source binding failed'
    rm -- "$gates/gate.log"
    if verify_tree_snapshot gates "$gates" "$manifest"; then fail 'self-test accepted a missing file'; fi
    printf 'fixed gate evidence\n' >"$gates/gate.log"
    printf 'unexpected file\n' >"$gates/extra.log"
    if verify_tree_snapshot gates "$gates" "$manifest"; then fail 'self-test accepted an extra file'; fi
    rm -- "$gates/extra.log"
    printf 'drifted gate evidence\n' >"$gates/gate.log"
    if verify_tree_snapshot gates "$gates" "$manifest"; then fail 'self-test accepted file drift'; fi
    printf 'drifted current archive\n' >"$current/sources/linux.tar.xz"
    if verify_source_records current "$manifest" 2>/dev/null; then fail 'self-test accepted source archive drift'; fi
    verify_elf_pair "$package_elf" "$qemu_elf" "$qemu_sha" || fail 'self-test rejected matching ELF files'
    printf '#!/bin/sh\nexit 0\n' >"$wrapper"
    chmod 0755 "$wrapper"
    wrapper_sha=$(sha256 "$wrapper")
    if verify_elf_pair "$package_elf" "$wrapper" "$wrapper_sha"; then
        fail 'self-test accepted the launcher wrapper in place of the QEMU ELF'
    fi
    verify_summary_self_test
    printf 'Cangyao full-chain closure self-test passed: scope, inventory path normalization, duplicate/unsafe/symlink/extra rejection, source hashes, drift, and wrapper substitution.\n'
}

case ${1:-} in
--finalize)
    (($# == 5)) || { usage; exit 2; }
    scratch=$(mktemp -d "${TMPDIR:-/tmp}/cangyao-closure.XXXXXX")
    trap 'rm -rf -- "$scratch"' EXIT HUP INT TERM
    finalize "$2" "$3" "$4" "$5"
    ;;
--verify)
    (($# == 2)) || { usage; exit 2; }
    scratch=$(mktemp -d "${TMPDIR:-/tmp}/cangyao-closure.XXXXXX")
    trap 'rm -rf -- "$scratch"' EXIT HUP INT TERM
    output=$(canonical_directory "$2") || fail "closure output directory is missing or noncanonical: $2"
    verify_closure "$output"
    ;;
--self-test)
    (($# == 1)) || { usage; exit 2; }
    self_test
    ;;
*)
    usage
    exit 2
    ;;
esac
