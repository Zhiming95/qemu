#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
set -euo pipefail

usage()
{
    cat <<'EOF'
usage:
  cangyao-gate-controls.sh --create --repo-root ROOT --manifest PATH --qemu PATH
      [--optional] [--runtime-input PATH ...]
      [--diagnostic-log PATH] [--controls-from PATH]
  cangyao-gate-controls.sh --check --manifest PATH --expected-sha SHA
      [--diagnostic-log PATH] [--phase NAME]
  cangyao-gate-controls.sh --self-test

--controls-from is an internal fixture hook used only by --self-test.  The
normal gate always derives the exact closure from ROOT and its optional mode.
--runtime-input may be repeated; each path is snapshotted as an additional
control record.  Runtime inputs must be absolute, regular, non-symlinked files.
EOF
}

fail()
{
    printf 'cangyao gate controls: %s\n' "$*" >&2
    return 1
}

append_diagnostic()
{
    local log=${1:-} status=${2:-FAIL} detail=${3:-}
    [[ -n $log ]] || return 0
    [[ ! -L $log ]] || return 0
    if [[ ! -e $log ]]; then
        (umask 077; : >"$log") || return 0
    fi
    printf '%s\t%s\t%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$status" "$detail" >>"$log" || true
}

absolute_regular()
{
    local path=$1 label=${2:-file} resolved
    if [[ $path != /* ]]; then fail "$label is not absolute: $path"; return 1; fi
    if [[ ! -f $path || -L $path ]]; then fail "$label is missing or symlinked: $path"; return 1; fi
    if ! resolved=$(readlink -f -- "$path"); then fail "cannot resolve $label: $path"; return 1; fi
    if [[ $resolved != "$path" ]]; then fail "$label resolves through a symlink: $path"; return 1; fi
}

repo_path()
{
    local root=$1 relative=$2
    printf '%s/%s\n' "$root" "$relative"
}

add_path()
{
    local -n target=$1
    local path=$2
    local existing
    for existing in "${target[@]}"; do
        [[ $existing != "$path" ]] || return 0
    done
    target+=("$path")
}

closure_paths()
{
    local root=$1 optional=$2 controls_from=${3:-}
    local output_name=$4
    local relative

    if [[ -n $controls_from ]]; then
        [[ -f $controls_from && ! -L $controls_from ]] ||
            fail 'fixture control list is missing or symlinked'
        while IFS= read -r relative || [[ -n $relative ]]; do
            [[ -n $relative ]] || continue
            add_path "$output_name" "$relative"
        done <"$controls_from"
        return
    fi

    local -a names=(
        scripts/cangyao-p4-profiles.tsv
        scripts/cangyao-model-catalog.tsv
        scripts/cangyao-spi-nor-jedec.tsv
        scripts/cangyao-pci-catalog.tsv
        scripts/cangyao-external-gate.tsv
        scripts/cangyao-qtest-evidence.tsv
        scripts/cangyao-qtest-assertion.tsv
        scripts/cangyao-runtime-admission.tsv
        scripts/cangyao-runtime-transport.tsv
        scripts/cangyao-guest-datapath.tsv
        docs/cangyao-verification-matrix.tsv
        scripts/check-cangyao-p3.sh
        scripts/check-cangyao-p4.sh
        scripts/check-cangyao-p4-profiles.sh
        scripts/check-cangyao-f4-scope.sh
        scripts/check-cangyao-linux-bsp.sh
        scripts/check-cangyao-gates.sh
        scripts/check-cangyao-verification-matrix.sh
        scripts/generate-cangyao-verification-matrix.sh
        scripts/cangyao-evidence-provenance.sh
        scripts/check-cangyao-dts-parity.py
        scripts/cangyao_fdt.py
        scripts/cangyao-dts-parity-exceptions.tsv
        scripts/check-cangyao-dts-sync.sh
        scripts/check-cangyao-linux-dtb-contract.sh
        scripts/cangyao-gate-controls.sh
        scripts/check-cangyao-p0.sh
        scripts/check-cangyao-p1.sh
        scripts/check-cangyao-p2.sh
        scripts/check-cangyao-p5.sh
        scripts/check-cangyao-aia.sh
        tests/qtest/cangyao-rv64-test.c
        tests/tcg/riscv64/cangyao-aia.S
        hw/riscv/cangyao_rv64.c
        hw/riscv/cangyao_mgmt.c
        include/hw/riscv/cangyao_rv64.h
        include/hw/riscv/cangyao_mgmt.h
    )
    for relative in "${names[@]}"; do
        add_path "$output_name" "$(repo_path "$root" "$relative")"
    done

    if ((optional)); then
        local -a optional_names=(
            scripts/check-cangyao-balloon-linux.sh
            scripts/check-cangyao-ivshmem-linux.sh
            scripts/check-cangyao-vsock-linux.sh
            scripts/check-cangyao-emmc-linux.sh
            scripts/check-cangyao-emmc-uboot.sh
            scripts/check-cangyao-bsp-autoboot.sh
            tests/data/cangyao-bsp-extlinux.conf
            tests/data/cangyao-bsp-disk-extlinux.conf
            tests/data/cangyao-bsp-lifecycle-check
            scripts/mkemmc.sh
            scripts/cangyao-vsock-backend.patch
            scripts/check-cangyao-vhost-user-i2c-linux.sh
            scripts/cangyao-vhost-user-i2c-mock-backend.patch
            scripts/check-cangyao-vhost-user-gpio-linux.sh
            scripts/cangyao-vhost-user-gpio-mock-backend.patch
            scripts/check-cangyao-vhost-user-spi-linux.sh
            scripts/check-cangyao-vhost-user-rng-linux.sh
            scripts/check-cangyao-vhost-user-scsi-linux.sh
            scripts/cangyao-vhost-user-spi-mock-backend.patch
            scripts/cangyao-vhost-user-spi-kernel-test-child.patch
            tests/data/cangyao-balloon-init
            tests/data/cangyao-ivshmem-probe.c
            tests/data/cangyao-ivshmem-init
            tests/data/cangyao-vsock-probe.c
            tests/data/cangyao-vsock-host.c
            tests/data/cangyao-vsock-init
            tests/data/cangyao-emmc-init
            tests/data/cangyao-emmc-uboot-init
            tests/data/cangyao-vhost-user-i2c-init
            tests/data/cangyao-vhost-user-gpio-init
            tests/data/cangyao-vhost-user-spi-init
        )
        for relative in "${optional_names[@]}"; do
            add_path "$output_name" "$(repo_path "$root" "$relative")"
        done
    fi
}

manifest_line_hash()
{
    sha256sum -- "$1" | awk '{print $1}'
}

manifest_hash()
{
    sha256sum -- "$1" | awk '{print $1}'
}

write_manifest()
{
    local manifest=$1 qemu=$2 diagnostic=${3:-}
    shift 3
    local tmp_path path digest

    if [[ -e $manifest || -L $manifest ]]; then
        append_diagnostic "$diagnostic" FAIL "manifest target already exists: $manifest"
        fail "manifest target already exists: $manifest"
        return 1
    fi
    if [[ $manifest != /* ]]; then fail "manifest is not absolute: $manifest"; return 1; fi
    if [[ -L ${manifest%/*} ]]; then fail 'manifest parent is symlinked'; return 1; fi
    if ! absolute_regular "$qemu" QEMU || [[ ! -x $qemu ]]; then
        fail "QEMU is not an executable regular file: $qemu"
        return 1
    fi

    if ! (umask 077; set -o noclobber; : >"$manifest"); then
        append_diagnostic "$diagnostic" FAIL "cannot create exclusive manifest: $manifest"
        fail "cannot create exclusive manifest: $manifest"
        return 1
    fi
    if ! tmp_path=$(mktemp "${manifest}.tmp.XXXXXX"); then
        rm -f -- "$manifest"
        fail 'cannot allocate manifest temporary file'
        return 1
    fi
    {
        printf 'format\tcangyao-gate-controls-v1\n'
        printf 'qemu_path\t%s\n' "$qemu"
        printf 'qemu_sha256\t%s\n' "$(manifest_line_hash "$qemu")"
        for path in "$@"; do
            absolute_regular "$path" control || exit 1
            printf 'control\t%s\t%s\n' "$path" "$(manifest_line_hash "$path")"
        done
    } >"$tmp_path" || {
        rm -f -- "$tmp_path" "$manifest"
        fail 'cannot write control manifest'
        return 1
    }
    if ! cat -- "$tmp_path" >"$manifest" || ! rm -f -- "$tmp_path"; then
        rm -f -- "$tmp_path" "$manifest"
        fail 'cannot finalize control manifest'
    fi
    chmod 400 -- "$manifest" || fail 'cannot make control manifest read-only'
    append_diagnostic "$diagnostic" PASS "manifest-created:$manifest"
    manifest_hash "$manifest"
}

check_manifest()
{
    local manifest=$1 expected_sha=$2 diagnostic=${3:-} phase=${4:-check}
    local actual_sha kind path digest extra qemu_path qemu_sha
    local format_seen=0 qemu_path_seen=0 qemu_sha_seen=0 control_count=0
    local -a seen_paths=()

    if ! absolute_regular "$manifest" control-manifest; then
        append_diagnostic "$diagnostic" FAIL "$phase:manifest-missing-or-symlinked"
        return 1
    fi
    if [[ $(stat -c '%a' -- "$manifest") != 400 ]]; then
        append_diagnostic "$diagnostic" FAIL "$phase:manifest-not-readonly"
        return 1
    fi
    if [[ ! $expected_sha =~ ^[0-9a-f]{64}$ ]]; then
        append_diagnostic "$diagnostic" FAIL "$phase:invalid-expected-manifest-sha"
        return 1
    fi
    actual_sha=$(manifest_hash "$manifest")
    if [[ $actual_sha != "$expected_sha" ]]; then
        append_diagnostic "$diagnostic" FAIL "$phase:manifest-hash-mismatch:expected=$expected_sha:actual=$actual_sha"
        return 1
    fi

    while IFS=$'\t' read -r kind path digest extra || [[ -n $kind ]]; do
        case $kind in
        format)
            [[ $path == cangyao-gate-controls-v1 && -z ${digest:-} && -z ${extra:-} ]] || {
                append_diagnostic "$diagnostic" FAIL "$phase:bad-format-record"
                return 1
            }
            format_seen=$((format_seen + 1))
            ;;
        qemu_path)
            [[ -n $path && -z ${digest:-} && -z ${extra:-} ]] || {
                append_diagnostic "$diagnostic" FAIL "$phase:bad-qemu-path-record"
                return 1
            }
            qemu_path=$path
            qemu_path_seen=$((qemu_path_seen + 1))
            ;;
        qemu_sha256)
            [[ $path =~ ^[0-9a-f]{64}$ && -z ${digest:-} && -z ${extra:-} ]] || {
                append_diagnostic "$diagnostic" FAIL "$phase:bad-qemu-hash-record"
                return 1
            }
            qemu_sha=$path
            qemu_sha_seen=$((qemu_sha_seen + 1))
            ;;
        control)
            [[ -n $path && $digest =~ ^[0-9a-f]{64}$ && -z ${extra:-} ]] || {
                append_diagnostic "$diagnostic" FAIL "$phase:bad-control-record:$path"
                return 1
            }
            for seen in "${seen_paths[@]}"; do
                [[ $seen != "$path" ]] || {
                    append_diagnostic "$diagnostic" FAIL "$phase:duplicate-control:$path"
                    return 1
                }
            done
            seen_paths+=("$path")
            control_count=$((control_count + 1))
            ;;
        *)
            append_diagnostic "$diagnostic" FAIL "$phase:unknown-manifest-record:$kind"
            return 1
            ;;
        esac
    done <"$manifest"

    if ((format_seen != 1 || qemu_path_seen != 1 || qemu_sha_seen != 1 ||
         control_count == 0)); then
        append_diagnostic "$diagnostic" FAIL "$phase:manifest-record-counts"
        return 1
    fi
    if ! absolute_regular "$qemu_path" QEMU || [[ ! -x $qemu_path ]]; then
        append_diagnostic "$diagnostic" FAIL "$phase:qemu-missing-or-symlinked"
        return 1
    fi
    actual_sha=$(manifest_line_hash "$qemu_path")
    if [[ $actual_sha != "$qemu_sha" ]]; then
        append_diagnostic "$diagnostic" FAIL "$phase:qemu-hash-mismatch"
        return 1
    fi
    for index in "${!seen_paths[@]}"; do
        path=${seen_paths[$index]}
        if ! absolute_regular "$path" control; then
            append_diagnostic "$diagnostic" FAIL "$phase:control-missing-or-symlinked:$path"
            return 1
        fi
        digest=$(awk -F '\t' -v wanted="$path" '$1 == "control" && $2 == wanted { print $3 }' "$manifest")
        actual_sha=$(manifest_line_hash "$path")
        if [[ $actual_sha != "$digest" ]]; then
            append_diagnostic "$diagnostic" FAIL "$phase:control-hash-mismatch:$path"
            return 1
        fi
    done
    append_diagnostic "$diagnostic" PASS "$phase:verified:controls=$control_count"
}

run_self_test()
{
    local root manifest qemu list expected
    root=$(mktemp -d "${TMPDIR:-/tmp}/cangyao-gate-controls-test.XXXXXX")
    chmod 700 "$root"
    cleanup_root=$root
    trap 'rm -rf -- "$cleanup_root"' EXIT
    mkdir -p "$root/fixture"
    printf 'alpha\n' >"$root/fixture/a"
    printf 'beta\n' >"$root/fixture/b"
    printf 'runtime\n' >"$root/fixture/runtime"
    printf '#!/bin/sh\nexit 0\n' >"$root/fixture/qemu"
    chmod 755 "$root/fixture/qemu"
    cp -- "$0" "$root/fixture/helper"
    list=$root/controls.list
    printf '%s\n' "$root/fixture/a" "$root/fixture/b" "$root/fixture/helper" >"$list"
    manifest=$root/manifest
    qemu=$root/fixture/qemu
    expected=$(
        "$0" --create --manifest "$manifest" --qemu "$qemu" \
            --controls-from "$list" --runtime-input "$root/fixture/runtime" \
            --diagnostic-log "$root/diagnostic.log"
    )
    cp -- "$manifest" "$root/manifest.baseline"
    [[ $expected =~ ^[0-9a-f]{64}$ ]] || fail 'self-test create did not return manifest SHA'
    "$0" --check --manifest "$manifest" --expected-sha "$expected" \
        --diagnostic-log "$root/diagnostic.log" --phase honest

    printf 'runtime changed\n' >>"$root/fixture/runtime"
    if "$0" --check --manifest "$manifest" --expected-sha "$expected" \
        --diagnostic-log "$root/diagnostic.log" --phase runtime-changed; then
        fail 'self-test accepted changed runtime input'
    fi
    grep -q 'runtime-changed:control-hash-mismatch:' "$root/diagnostic.log"
    printf 'runtime\n' >"$root/fixture/runtime"
    rm -- "$root/fixture/runtime"
    if "$0" --check --manifest "$manifest" --expected-sha "$expected" \
        --diagnostic-log "$root/diagnostic.log" --phase runtime-deleted; then
        fail 'self-test accepted deleted runtime input'
    fi
    grep -q 'runtime-deleted:control-missing-or-symlinked:' "$root/diagnostic.log"
    printf 'runtime\n' >"$root/fixture/runtime"

    printf 'changed\n' >>"$root/fixture/a"
    if "$0" --check --manifest "$manifest" --expected-sha "$expected" \
        --diagnostic-log "$root/diagnostic.log" --phase changed; then
        fail 'self-test accepted changed control'
    fi
    grep -q 'changed:control-hash-mismatch:' "$root/diagnostic.log"
    printf 'alpha\n' >"$root/fixture/a"
    rm -- "$root/fixture/b"
    if "$0" --check --manifest "$manifest" --expected-sha "$expected" \
        --diagnostic-log "$root/diagnostic.log" --phase deleted; then
        fail 'self-test accepted deleted control'
    fi
    grep -q 'deleted:control-missing-or-symlinked:' "$root/diagnostic.log"
    printf 'beta\n' >"$root/fixture/b"
    chmod 600 "$manifest"
    printf 'control\t%s\t%s\n' "$root/fixture/a" "$(manifest_line_hash "$root/fixture/a")" >>"$manifest"
    chmod 400 "$manifest"
    if "$0" --check --manifest "$manifest" --expected-sha "$expected" \
        --diagnostic-log "$root/diagnostic.log" --phase manifest-edited; then
        fail 'self-test accepted edited manifest'
    fi
    grep -q 'manifest-edited:manifest-hash-mismatch:' "$root/diagnostic.log"

    chmod 600 "$manifest"
    cp -- "$root/manifest.baseline" "$manifest"
    chmod 400 "$manifest"
    "$0" --check --manifest "$manifest" --expected-sha "$expected" \
        --diagnostic-log "$root/diagnostic.log" --phase restored
    rm -- "$manifest"
    ln -s "$root/fixture/a" "$manifest"
    if "$0" --check --manifest "$manifest" --expected-sha "$expected" \
        --diagnostic-log "$root/diagnostic.log" --phase manifest-symlink; then
        fail 'self-test accepted symlinked manifest'
    fi
    grep -q 'manifest-symlink:manifest-missing-or-symlinked' "$root/diagnostic.log"
    rm -- "$manifest"
    cp -- "$root/manifest.baseline" "$manifest"
    chmod 400 "$manifest"

    printf 'runner changed\n' >>"$root/fixture/helper"
    if "$0" --check --manifest "$manifest" --expected-sha "$expected" \
        --diagnostic-log "$root/diagnostic.log" --phase runner-changed; then
        fail 'self-test accepted changed runner fixture'
    fi
    grep -q 'runner-changed:control-hash-mismatch:' "$root/diagnostic.log"
    cp -- "$0" "$root/fixture/helper"

    [[ -s $root/diagnostic.log ]] || fail 'self-test did not persist diagnostics'
    printf 'Cangyao gate-control self-test passed (honest/changed/deleted/manifest-edited/symlink/runner).\n'
}

main()
{
    local mode='' manifest='' qemu='' repo_root='' diagnostic='' expected_sha='' phase=check
    local optional=0 controls_from='' output_sha=''
    local -a controls=() runtime_inputs=()
    while (($#)); do
        case $1 in
        --create|--check|--self-test)
            [[ -z $mode ]] || fail 'choose exactly one operation'
            mode=${1#--}; shift ;;
        --repo-root) (($# >= 2)) || fail 'missing --repo-root argument'; repo_root=$2; shift 2 ;;
        --manifest) (($# >= 2)) || fail 'missing --manifest argument'; manifest=$2; shift 2 ;;
        --qemu) (($# >= 2)) || fail 'missing --qemu argument'; qemu=$2; shift 2 ;;
        --diagnostic-log) (($# >= 2)) || fail 'missing --diagnostic-log argument'; diagnostic=$2; shift 2 ;;
        --expected-sha) (($# >= 2)) || fail 'missing --expected-sha argument'; expected_sha=$2; shift 2 ;;
        --phase) (($# >= 2)) || fail 'missing --phase argument'; phase=$2; shift 2 ;;
        --optional) optional=1; shift ;;
        --controls-from) (($# >= 2)) || fail 'missing --controls-from argument'; controls_from=$2; shift 2 ;;
        --runtime-input)
            (($# >= 2)) || fail 'missing --runtime-input argument'
            runtime_inputs+=("$2")
            shift 2
            ;;
        -h|--help) usage; return 0 ;;
        *) fail "unknown option: $1" ;;
        esac
    done

    case $mode in
    self-test)
        (($# == 0)) || fail '--self-test takes no positional arguments'
        run_self_test
        ;;
    create)
        [[ -n $manifest && -n $qemu ]] ||
            fail '--create requires --manifest and --qemu'
        [[ -n $controls_from || -n $repo_root ]] ||
            fail '--create requires --repo-root unless --controls-from is used'
        [[ -z $expected_sha ]] || fail '--expected-sha is only valid with --check'
        closure_paths "$repo_root" "$optional" "$controls_from" controls
        for runtime_input in "${runtime_inputs[@]}"; do
            add_path controls "$runtime_input"
        done
        ((${#controls[@]} > 0)) || fail 'control closure is empty'
        output_sha=$(write_manifest "$manifest" "$qemu" "$diagnostic" "${controls[@]}")
        printf '%s\n' "$output_sha"
        ;;
    check)
        [[ -n $manifest && -n $expected_sha ]] ||
            fail '--check requires --manifest and --expected-sha'
        ((${#runtime_inputs[@]} == 0)) ||
            fail '--runtime-input is only valid with --create'
        check_manifest "$manifest" "$expected_sha" "$diagnostic" "$phase"
        ;;
    *)
        fail 'select --create, --check, or --self-test'
        ;;
    esac
}

main "$@"
