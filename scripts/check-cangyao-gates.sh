#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
#
# One entry point that runs every top-level Cangyao gate.
#
# Why this exists: check-cangyao-p2.sh sat red for three days after an
# unanchored assertion stopped matching, and nobody noticed, because nothing
# ran it.  There is no CI and no hook in this tree that mentions cangyao, and
# check-cangyao-linux-bsp.sh only covers the boot half.  A gate that is not run
# routinely is not a gate.
#
# Tiers, ordered by cost so the cheap one is cheap enough to actually be used:
#
#   --quick     dts-sync, P2, P5, matrix                      ~15s
#   --no-boot   the above plus P3                             ~2.5min
#   (default)   dts-sync, P2, P5, linux-bsp, matrix structure
#   --full      adds P3, DTB-compat, and all compatibility profiles
#
# Coverage: the top-level gates are dts-sync, P2 (which runs P1, which runs
# P0), P5, P3, linux-bsp (dtb-contract plus two P4 extended-I/O boots),
# p4-dtb-compat, all 16 non-baseline profile runs, and matrix.  A separate plain P4 run is redundant --
# the extended-I/O path
# falls through to the same P4_MATURITY_BOOT completion and emits the same
# eight datapath tokens.  check-cangyao-dts-parity.py runs only from inside
# check-cangyao-p4.sh, so it is covered in the full tier only.
#
# This script runs gates.  It does not change their verdicts, and it never
# edits a tracked file to make one pass.
set -uo pipefail

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
qemu_root=$(cd "$script_dir/.." && pwd)
workspace_root=$(cd "$qemu_root/.." && pwd)

tier=representative
do_build=1
qemu_bin=
with_optional_categories=0
emmc_uboot_gate_timeout=${CANGYAO_EMMC_UBOOT_GATE_TIMEOUT:-300s}
evidence_root=${CANGYAO_GATES_EVIDENCE_DIR:-"$qemu_root/.omo/evidence/cangyao-gates"}

pointer_enabled=0
pointer_path=
pointer_parent=
pointer_expected_bytes=
pointer_expected_sha256=
pointer_dev=
pointer_inode=
pointer_diagnostic_log=
pointer_record=

usage()
{
    cat <<'EOF'
Usage: scripts/check-cangyao-gates.sh [options]

Run the selected Cangyao gates against one binary and report a summary.
All gates run even after one fails, so a single invocation shows every red
light rather than only the first.

Options:
  --representative  default platform representatives: dts-sync, P2, P5,
                    bare-metal AIA, normal/nomsi Linux BSP and matrix structure;
                    skips the P3 model sweep and compatibility profiles
  --quick        dts-sync, P2, P5, matrix only (without optional categories,
                    no P3 sweep or guest boot)
  --no-boot      the above plus P3 (without optional categories, no guest boot)
  --with-optional-categories
                    run the Linux balloon, ivshmem, vsock, vhost-user-rng,
                    vhost-user-scsi, vhost-user-snd, vhost-user-gpio, vhost-user-i2c, and vhost-user-spi guest gates;
                    --full includes these automatically
  --full         everything, including two P4 extended-I/O boots, the
                 DTB-compat boot, PCI/native eMMC Linux, U-Boot deep lanes,
                 unattended eMMC BSP boot, ext4 root/guest lifecycle, and all 16
                 non-baseline profile boots
  --qemu PATH    use this QEMU binary instead of building one
  --no-build     skip the ninja build and use the existing build/ output
  -h, --help     show this help

Full-tier eMMC U-Boot watchdog:
  CANGYAO_EMMC_UBOOT_GATE_TIMEOUT=300s (default; positive integer seconds plus s)
  CANGYAO_UBOOT_EMMC must include the Cangyao distro boot environment and MMC.

Full-tier vhost-user-fs backend:
  CANGYAO_VIRTIOFSD=/usr/libexec/virtiofsd (required executable)

Optional category kernel overrides (also passed as CANGYAO_KERNEL):
  CANGYAO_BALLOON_KERNEL, CANGYAO_IVSHMEM_KERNEL, CANGYAO_VSOCK_KERNEL,
  CANGYAO_VHOST_USER_RNG_BACKEND, CANGYAO_VHOST_USER_I2C_KERNEL, CANGYAO_VHOST_USER_SPI_KERNEL

Optional guest probe compiler:
  CANGYAO_RV64_GCC=<Buildroot-host>/bin/riscv64-buildroot-linux-gnu-gcc

CANGYAO_GATE_RUN_DIR_FILE is unset by default, which disables pointer
publication.  When set, it must name a new canonical absolute path in an
existing non-symlinked directory; the published file is mode 0600 and contains
one UTF-8 line naming this run directory.  An empty value is rejected.  A
pointer remains after a gate failure for diagnostics and directory discovery;
its presence is not a full F4 authentication claim.

Exit status: 0 all gates passed, 1 at least one gate failed, 2 usage error.

The matrix gate redeems its token-bearing claims only against logs bound to
the QEMU binary under test (--full, which produces them).  --quick and
--no-boot run it in --structure-only mode, reported as matrix-structure, which
is NOT a matrix pass; archived logs are never accepted, because they describe
whichever binary happened to write them.
EOF
}

main()
{
while (($#)); do
    case $1 in
    --representative) tier=representative; shift ;;
    --quick) tier=quick; shift ;;
    --no-boot) tier=no-boot; shift ;;
    --with-optional-categories) with_optional_categories=1; shift ;;
    --full) tier=full; shift ;;
    --no-build) do_build=0; shift ;;
    --qemu)
        (($# >= 2)) || { printf 'missing argument for %s\n' "$1" >&2; exit 2; }
        qemu_bin=$2; do_build=0; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) printf 'unknown option: %s\n' "$1" >&2; usage >&2; exit 2 ;;
    esac
done

if [[ $tier == full ]]; then
    with_optional_categories=1
    [[ $emmc_uboot_gate_timeout =~ ^[1-9][0-9]*s$ ]] || {
        printf 'invalid CANGYAO_EMMC_UBOOT_GATE_TIMEOUT: %s\n' \
            "$emmc_uboot_gate_timeout" >&2
        exit 2
    }
    command -v timeout >/dev/null 2>&1 || {
        printf 'full tier requires the timeout command for emmc-uboot\n' >&2
        exit 2
    }
fi

run_id=$(date -u +%Y%m%dT%H%M%SZ)-$$
mkdir -p "$evidence_root" || { printf 'cannot create evidence root: %s\n' "$evidence_root" >&2; exit 2; }
run_dir=$(mktemp -d "$evidence_root/${run_id}.XXXXXX") || {
    printf 'cannot create run directory under: %s\n' "$evidence_root" >&2
    exit 2
}
chmod 700 "$run_dir" || { printf 'cannot secure run directory: %s\n' "$run_dir" >&2; exit 2; }
run_dir=$(cd "$run_dir" && pwd)
summary_tsv="$run_dir/summary.tsv"
artifact_log="$run_dir/artifacts.sha256"
run_manifest="$run_dir/run-manifest.tsv"

# Gate results, recorded in order and printed once at the end.
gate_names=()
gate_status=()
gate_notes=()
runtime_inputs=()

# The top-level runner is often wrapped in an outer `timeout`.  A TERM sent to
# this shell must not leave a guest QEMU (or a gate helper below it) behind.
# Walk only this shell's observed descendant tree; never use a broad process
# pattern that could terminate an unrelated QEMU owned by the caller.
terminate_descendants()
{
    local root=$1 child
    local -a children=()

    mapfile -t children < <(pgrep -P "$root" 2>/dev/null || true)
    for child in "${children[@]}"; do
        terminate_descendants "$child"
    done
    for child in "${children[@]}"; do
        kill -TERM "$child" 2>/dev/null || true
    done
}

on_gate_signal()
{
    local signal=$1
    trap - TERM INT
    terminate_descendants "$$"
    exit "$signal"
}

trap 'on_gate_signal 143' TERM
trap 'on_gate_signal 130' INT

abort()
{
    printf 'cangyao-gates: %s\n' "$*" >&2
    exit 2
}

require_runtime_file()
{
    local path=$1 label=$2 resolved

    [[ $path == /* ]] || abort "runtime preflight: $label is not absolute: $path"
    [[ -f $path && ! -L $path ]] ||
        abort "runtime preflight: $label is missing or symlinked: $path"
    resolved=$(readlink -f -- "$path") ||
        abort "runtime preflight: cannot resolve $label: $path"
    [[ $resolved == "$path" ]] ||
        abort "runtime preflight: $label resolves through a symlink: $path"
}

bind_runtime_file()
{
    local path=$1 label=$2
    require_runtime_file "$path" "$label"
    runtime_inputs+=("$path")
}

bind_runtime_executable()
{
    local path=$1 label=$2
    bind_runtime_file "$path" "$label"
    [[ -x $path ]] || abort "runtime preflight: $label is not executable: $path"
}

build_optional_guest_probe()
{
    local kind=$1
    local source="$script_dir/cangyao-vhost-user-${kind}-guest.c"
    local output="$run_dir/guest-probes/cangyao-vhost-user-${kind}-guest"
    local log="$run_dir/guest-probes/${kind}-build.log"

    [[ -f $source && ! -L $source ]] ||
        abort "optional guest probe source is missing or symlinked: $source"
    [[ -x $rv64_gcc ]] ||
        abort "optional guest probe compiler is not executable: $rv64_gcc"
    mkdir -p "$run_dir/guest-probes" ||
        abort 'cannot create optional guest probe directory'
    "$rv64_gcc" -static -O2 -g -Wall -Wextra -Werror \
        -o "$output" "$source" >"$log" 2>&1 || {
        sed -n '1,120p' "$log" >&2
        abort "cannot build vhost-user-${kind} guest probe"
    }
    printf '%s\n' "$output"
}

record()
{
    gate_names+=("$1")
    gate_status+=("$2")
    gate_notes+=("$3")
}

# Run one gate, tee its output to its own log, and keep going regardless of
# the outcome.  Collecting every failure is the point: fail-fast would hide
# the second red light behind the first, which is how a gate stays broken.
run_gate()
{
    local name=$1
    shift
    local log="$run_dir/$name.log"
    local rc

    if ! control_guard before "$name"; then
        abort "control closure drift before $name"
    fi
    if ! pointer_guard before "$name"; then
        abort "run-dir pointer closure drift before $name"
    fi

    printf '\n==> %s\n' "$name"
    {
        printf '==> %s\nCOMMAND:' "$name"
        printf ' %q' "$@"
        printf '\n\n'
    } >"$log"

    "$@" >>"$log" 2>&1
    rc=$?

    if ! control_guard after "$name"; then
        abort "control closure drift after $name"
    fi
    if ! pointer_guard after "$name"; then
        abort "run-dir pointer closure drift after $name"
    fi

    if ((rc == 0)); then
        printf '    PASS  (%s)\n' "$log"
        record "$name" PASS ''
    else
        printf '    FAIL  rc=%d  (%s)\n' "$rc" "$log"
        # Surface the reason inline; a summary that only says FAIL sends the
        # reader hunting through a log they did not know existed.
        sed -n '$p' "$log" | sed 's/^/    | /'
        record "$name" FAIL "rc=$rc"
    fi
    return 0
}

control_guard()
{
    local phase=$1 producer=$2 actual_helper_sha
    if [[ ! -f $control_helper_path || -L $control_helper_path ]]; then
        printf '%s\tFAIL\t%s:%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
            "$phase" "helper-missing-or-symlinked:$control_helper_path" \
            >>"$control_diagnostic_log" || true
        return 1
    fi
    actual_helper_sha=$(sha256sum -- "$control_helper_path" | awk '{print $1}')
    if [[ $actual_helper_sha != "$control_helper_sha256" ]]; then
        printf '%s\tFAIL\t%s:%s:expected=%s:actual=%s\n' \
            "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$phase" \
            "helper-hash-mismatch:$producer" "$control_helper_sha256" \
            "$actual_helper_sha" >>"$control_diagnostic_log" || true
        return 1
    fi
    "$control_helper_path" --check --manifest "$control_manifest" \
        --expected-sha "$control_manifest_sha256" \
        --diagnostic-log "$control_diagnostic_log" \
        --phase "$phase:$producer"
}

prepare_pointer_target()
{
    local requested parent canonical_parent canonical_target

    [[ ${CANGYAO_GATE_RUN_DIR_FILE+x} ]] || return 0
    pointer_enabled=1
    requested=${CANGYAO_GATE_RUN_DIR_FILE}
    [[ -n $requested ]] || abort 'run-dir pointer: path is empty'
    [[ $requested != *$'\t'* && $requested != *$'\n'* && $requested != *$'\r'* ]] ||
        abort 'run-dir pointer: path contains record-delimiter characters'
    [[ $requested == /* ]] ||
        abort "run-dir pointer: path is not absolute: $requested"

    parent=${requested%/*}
    [[ -n $parent ]] || parent=/
    [[ -d $parent && ! -L $parent ]] ||
        abort "run-dir pointer: parent is missing or symlinked: $parent"
    canonical_parent=$(readlink -f -- "$parent") ||
        abort "run-dir pointer: cannot canonicalize parent: $parent"
    [[ $canonical_parent == "$parent" ]] ||
        abort "run-dir pointer: parent is not canonical: $parent"

    [[ ! -e $requested && ! -L $requested ]] ||
        abort "run-dir pointer: target already exists: $requested"
    canonical_target=$(readlink -f -- "$requested") ||
        abort "run-dir pointer: cannot canonicalize target: $requested"
    [[ $canonical_target == "$requested" ]] ||
        abort "run-dir pointer: target is not canonical: $requested"

    pointer_path=$requested
    pointer_parent=$parent
}

pointer_diagnostic()
{
    local phase=$1 reason=$2
    printf '%s\tFAIL\t%s:%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
        "$phase" "$reason" >>"$pointer_diagnostic_log" || true
}

pointer_guard()
{
    local phase=$1 producer=$2 actual_path actual_sha actual_dev actual_inode
    local reason=

    ((pointer_enabled)) || return 0
    if [[ ! -f $pointer_path || -L $pointer_path ]]; then
        reason="pointer-missing-or-not-regular:$pointer_path"
    elif [[ $(stat -c '%a' -- "$pointer_path" 2>/dev/null) != 600 ]]; then
        reason="pointer-not-mode-0600:$pointer_path"
    else
        actual_path=$(readlink -f -- "$pointer_path" 2>/dev/null) || actual_path=
        if [[ $actual_path != "$pointer_path" ]]; then
            reason="pointer-path-drift:$pointer_path"
        else
            actual_sha=$(sha256sum -- "$pointer_path" 2>/dev/null | awk '{print $1}')
            if [[ $actual_sha != "$pointer_expected_sha256" ]]; then
                reason="pointer-hash-mismatch:$producer:expected=$pointer_expected_sha256:actual=$actual_sha"
            else
                actual_dev=$(stat -c '%d' -- "$pointer_path" 2>/dev/null)
                actual_inode=$(stat -c '%i' -- "$pointer_path" 2>/dev/null)
                if [[ $actual_dev != "$pointer_dev" || $actual_inode != "$pointer_inode" ]]; then
                    reason="pointer-identity-mismatch:$producer:expected=$pointer_dev:$pointer_inode:actual=$actual_dev:$actual_inode"
                fi
            fi
        fi
    fi
    if [[ -n $reason ]]; then
        pointer_diagnostic "$phase" "$reason"
        return 1
    fi
    return 0
}

publish_pointer()
{
    local pointer_tmp expected_bytes_hex

    prepare_pointer_target
    ((pointer_enabled)) || return 0
    [[ $run_dir != *$'\t'* && $run_dir != *$'\n'* && $run_dir != *$'\r'* ]] ||
        abort 'run-dir pointer: canonical run directory is not one-line text'

    pointer_expected_bytes="$run_dir"$'\n'
    pointer_expected_sha256=$(printf '%s' "$pointer_expected_bytes" |
        sha256sum | awk '{print $1}')
    pointer_tmp=$(umask 077; mktemp -- "$pointer_parent/.cangyao-gate-run-dir.XXXXXX") ||
        abort "run-dir pointer: cannot allocate private temporary file in $pointer_parent"
    if ! (umask 077; printf '%s' "$pointer_expected_bytes" >"$pointer_tmp"); then
        rm -f -- "$pointer_tmp"
        abort 'run-dir pointer: cannot write private temporary file'
    fi
    chmod 600 -- "$pointer_tmp" || {
        rm -f -- "$pointer_tmp"
        abort 'run-dir pointer: cannot secure private temporary file'
    }

    pointer_dev=$(stat -c '%d' -- "$pointer_tmp") || {
        rm -f -- "$pointer_tmp"
        abort 'run-dir pointer: cannot stat private temporary file'
    }
    pointer_inode=$(stat -c '%i' -- "$pointer_tmp") || {
        rm -f -- "$pointer_tmp"
        abort 'run-dir pointer: cannot stat private temporary file inode'
    }
    if ! ln -T -- "$pointer_tmp" "$pointer_path"; then
        rm -f -- "$pointer_tmp"
        abort "run-dir pointer: target appeared during publication: $pointer_path"
    fi
    rm -f -- "$pointer_tmp" ||
        abort 'run-dir pointer: cannot remove private temporary name'

    pointer_diagnostic_log="$run_dir/run-dir-pointer-drift.log"
    pointer_record="$run_dir/run-dir-pointer-record.tsv"
    (umask 077; : >"$pointer_diagnostic_log" && : >"$pointer_record") ||
        abort 'run-dir pointer: cannot create private diagnostics'
    chmod 600 -- "$pointer_diagnostic_log" "$pointer_record" ||
        abort 'run-dir pointer: cannot secure private diagnostics'
    expected_bytes_hex=$(printf '%s' "$pointer_expected_bytes" |
        od -An -tx1 -v | tr -d '[:space:]')
    {
        printf 'record_scope\tinformational-only-no-full-F4-claim\n'
        printf 'pointer_path\t%s\n' "$pointer_path"
        printf 'pointer_dev\t%s\n' "$pointer_dev"
        printf 'pointer_inode\t%s\n' "$pointer_inode"
        printf 'pointer_mode\t600\n'
        printf 'pointer_sha256\t%s\n' "$pointer_expected_sha256"
        printf 'pointer_expected_bytes_hex\t%s\n' "$expected_bytes_hex"
        printf 'pointer_run_dir\t%s\n' "$run_dir"
        printf 'control_manifest_sha256\t%s\n' "$control_manifest_sha256"
    } >"$pointer_record" ||
        abort 'run-dir pointer: cannot write private pointer record'
}

# Describe a log's provenance for the summary.  A matrix pass redeemed against
# a committed log from three weeks ago and one redeemed against a log this run
# just produced print identically otherwise, and the difference is the whole
# reason this script exists.
describe_log()
{
    local path=$1 label=$2 age

    if [[ ! -s $path ]]; then
        printf '%s=MISSING' "$label"
        return
    fi
    if [[ $path == "$run_dir"/* ]]; then
        printf '%s=FRESH' "$label"
        return
    fi
    age=$(( ( $(date +%s) - $(stat -c %Y "$path") ) / 86400 ))
    printf '%s=ARCHIVED(%dd)' "$label" "$age"
}

printf 'Cangyao gate runner (QEMU-only; no board or silicon claim)\n'
printf 'tier:           %s\n' "$tier"
printf 'run directory:  %s\n' "$run_dir"

#
# 1. Binary under test.
#
# Every gate must see the same binary, so build once here rather than letting
# each gate rebuild.  P3 additionally needs the qtest binary, ivshmem-server
# and vhost-user-blk, and P1/P2 need the qtest binary too.
#
# The binary is deliberately NOT copied into the run directory: P1/P2 derive
# the qtest binary from dirname($1) and have no environment override, so a
# copy elsewhere breaks them outright.
#
if ((do_build)); then
    printf '\n==> ninja (qemu-system-riscv64 + gate helpers)\n'
    if ! ninja -C "$qemu_root/build" \
        qemu-system-riscv64 \
        tests/qtest/cangyao-rv64-test \
        contrib/ivshmem-server/ivshmem-server \
        contrib/vhost-user-blk/vhost-user-blk \
        >"$run_dir/ninja.log" 2>&1; then
        sed -n '1,40p' "$run_dir/ninja.log" >&2
        abort "build failed; see $run_dir/ninja.log"
    fi
    printf '    ok\n'
fi

qemu_bin=${qemu_bin:-"$qemu_root/build/qemu-system-riscv64"}
[[ -x $qemu_bin ]] || abort "QEMU binary is not executable: $qemu_bin"
# Absolute, because check-cangyao-p{0,1,2}.sh default to a *relative*
# build/qemu-system-riscv64 and would otherwise resolve against $PWD.
qemu_bin=$(cd "$(dirname "$qemu_bin")" && pwd)/$(basename "$qemu_bin")
printf 'qemu binary:    %s\n' "$qemu_bin"
for matrix_override in CANGYAO_MATRIX CANGYAO_MATRIX_CATALOG \
    CANGYAO_MATRIX_DATAPATH CANGYAO_MATRIX_TRANSPORT CANGYAO_MATRIX_PROFILES \
    CANGYAO_MATRIX_MATURITY_DOC CANGYAO_MATRIX_RUN_LOGS; do
    [[ -z ${!matrix_override:-} ]] ||
        abort "matrix input override is not permitted by the control manifest: $matrix_override"
done

#
# 2. Artifact provenance.
#
# Recorded, not judged.  A hash says which bytes ran; it does not say those
# bytes match the commit they claim to come from, and this script does not
# pretend otherwise.
#
opensbi_bin=${CANGYAO_OPENSBI:-"$workspace_root/opensbi/build/platform/generic/firmware/fw_dynamic.bin"}
uboot_bin=${CANGYAO_UBOOT:-"$workspace_root/u-boot/build/cangyao-p4/u-boot.bin"}
emmc_uboot_bin=${CANGYAO_UBOOT_EMMC:-"$workspace_root/u-boot/build/cangyao-emmc/u-boot.bin"}
kernel_image=${CANGYAO_KERNEL:-"$workspace_root/linux/build/cangyao-p4/arch/riscv/boot/Image"}
linux_dtb=${CANGYAO_DTB:-"$workspace_root/linux/build/cangyao-p4/arch/riscv/boot/dts/cangyao/cangyao-rv64.dtb"}
linux_dts=${CANGYAO_DTS:-"$workspace_root/linux/arch/riscv/boot/dts/cangyao/cangyao-rv64.dts"}
initrd_image=${CANGYAO_INITRD:-"$workspace_root/buildroot/build/cangyao-p4/images/rootfs.cpio.gz"}
rootfs_image=${CANGYAO_ROOTFS_EXT4:-\
"$workspace_root/buildroot/build/cangyao-p4/images/rootfs.ext2"}
linux_dts_dir=${CANGYAO_LINUX_DTS_DIR:-"$workspace_root/linux/arch/riscv/boot/dts/cangyao"}
uboot_dts_dir=${CANGYAO_UBOOT_DTS_DIR:-"$workspace_root/u-boot/arch/riscv/dts"}
uboot_source=$workspace_root/u-boot
uboot_configs=$uboot_source/configs

balloon_kernel=${CANGYAO_BALLOON_KERNEL:-"$workspace_root/linux/build/cangyao-pvpanic/arch/riscv/boot/Image"}
ivshmem_kernel=${CANGYAO_IVSHMEM_KERNEL:-"$workspace_root/linux/build/cangyao-pvpanic/arch/riscv/boot/Image"}
vsock_kernel=${CANGYAO_VSOCK_KERNEL:-"$workspace_root/linux/build/cangyao-vsock/arch/riscv/boot/Image"}
balloon_init=${CANGYAO_BALLOON_INIT:-"$qemu_root/tests/data/cangyao-balloon-init"}
ivshmem_probe_source=${CANGYAO_IVSHMEM_PROBE_SOURCE:-"$qemu_root/tests/data/cangyao-ivshmem-probe.c"}
ivshmem_init=${CANGYAO_IVSHMEM_INIT:-"$qemu_root/tests/data/cangyao-ivshmem-init"}
vsock_probe_source=${CANGYAO_VSOCK_PROBE_SOURCE:-"$qemu_root/tests/data/cangyao-vsock-probe.c"}
vsock_host_source=${CANGYAO_VSOCK_HOST_SOURCE:-"$qemu_root/tests/data/cangyao-vsock-host.c"}
vsock_init=${CANGYAO_VSOCK_INIT:-"$qemu_root/tests/data/cangyao-vsock-init"}
vsock_backend=${CANGYAO_VSOCK_BACKEND:-"$qemu_root/.omo/evidence/cangyao-vsock/backend/vhost-device/target/release/vhost-device-vsock"}
vhost_user_rng_init=${CANGYAO_VHOST_USER_RNG_INIT:-"$qemu_root/tests/data/cangyao-vhost-user-rng-init"}
vhost_user_rng_backend=${CANGYAO_VHOST_USER_RNG_BACKEND:-"$qemu_root/.omo/evidence/cangyao-vsock/backend/vhost-device/target/release/vhost-device-rng"}
vhost_user_rng_backend_patch=${CANGYAO_VHOST_USER_RNG_BACKEND_PATCH:-"$qemu_root/scripts/cangyao-vhost-user-rng-backend.patch"}
vhost_user_scsi_init=${CANGYAO_VHOST_USER_SCSI_INIT:-"$qemu_root/tests/data/cangyao-vhost-user-scsi-init"}
vhost_user_scsi_backend=${CANGYAO_VHOST_USER_SCSI_BACKEND:-"$qemu_root/.omo/evidence/cangyao-vsock/backend/vhost-device/target/release/vhost-device-scsi"}
vhost_user_scsi_backend_patch=${CANGYAO_VHOST_USER_SCSI_BACKEND_PATCH:-"$qemu_root/scripts/cangyao-vhost-user-scsi-backend.patch"}
vhost_user_snd_init=${CANGYAO_VHOST_USER_SND_INIT:-"$qemu_root/tests/data/cangyao-vhost-user-snd-init"}
vhost_user_snd_backend=${CANGYAO_VHOST_USER_SND_BACKEND:-"$qemu_root/.omo/evidence/cangyao-vsock/backend/vhost-device/target/release/vhost-device-sound"}
vhost_user_snd_backend_patch=${CANGYAO_VHOST_USER_SND_BACKEND_PATCH:-"$qemu_root/scripts/cangyao-vhost-user-sound-backend.patch"}
vhost_user_i2c_kernel=${CANGYAO_VHOST_USER_I2C_KERNEL:-"$workspace_root/linux/build/cangyao-i2c/arch/riscv/boot/Image"}
vhost_user_i2c_init=${CANGYAO_VHOST_USER_I2C_INIT:-"$qemu_root/tests/data/cangyao-vhost-user-i2c-init"}
vhost_user_i2c_guest=${CANGYAO_VHOST_USER_I2C_GUEST:-}
vhost_user_i2c_backend=${CANGYAO_VHOST_USER_I2C_BACKEND:-"$qemu_root/.omo/evidence/cangyao-vsock/backend/vhost-device/target/release/vhost-device-i2c"}
vhost_user_i2c_backend_patch=${CANGYAO_VHOST_USER_I2C_BACKEND_PATCH:-"$qemu_root/scripts/cangyao-vhost-user-i2c-mock-backend.patch"}
vhost_user_gpio_kernel=${CANGYAO_VHOST_USER_GPIO_KERNEL:-"$workspace_root/linux/build/cangyao-gpio/arch/riscv/boot/Image"}
vhost_user_gpio_init=${CANGYAO_VHOST_USER_GPIO_INIT:-"$qemu_root/tests/data/cangyao-vhost-user-gpio-init"}
vhost_user_gpio_guest=${CANGYAO_VHOST_USER_GPIO_GUEST:-}
vhost_user_gpio_backend=${CANGYAO_VHOST_USER_GPIO_BACKEND:-"$qemu_root/.omo/evidence/cangyao-vsock/backend/vhost-device/target/release/vhost-device-gpio"}
vhost_user_gpio_backend_patch=${CANGYAO_VHOST_USER_GPIO_BACKEND_PATCH:-"$qemu_root/scripts/cangyao-vhost-user-gpio-mock-backend.patch"}
vhost_user_spi_kernel=${CANGYAO_VHOST_USER_SPI_KERNEL:-"$workspace_root/linux/build/cangyao-spi/arch/riscv/boot/Image"}
vhost_user_spi_init=${CANGYAO_VHOST_USER_SPI_INIT:-"$qemu_root/tests/data/cangyao-vhost-user-spi-init"}
vhost_user_spi_guest=${CANGYAO_VHOST_USER_SPI_GUEST:-}
vhost_user_spi_backend=${CANGYAO_VHOST_USER_SPI_BACKEND:-"$qemu_root/.omo/evidence/cangyao-vsock/backend/vhost-device/target/release/vhost-device-spi"}
vhost_user_spi_backend_patch=${CANGYAO_VHOST_USER_SPI_BACKEND_PATCH:-"$qemu_root/scripts/cangyao-vhost-user-spi-mock-backend.patch"}
vhost_user_spi_kernel_patch=${CANGYAO_VHOST_USER_SPI_KERNEL_PATCH:-"$qemu_root/scripts/cangyao-vhost-user-spi-kernel-test-child.patch"}
vhost_user_fs_backend=${CANGYAO_VIRTIOFSD:-/usr/libexec/virtiofsd}
rv64_gcc=${CANGYAO_RV64_GCC:-\
"$workspace_root/buildroot/build/cangyao-p4/host/bin/"\
"riscv64-buildroot-linux-gnu-gcc"}

if ((with_optional_categories)); then
    if [[ -z $vhost_user_gpio_guest ]]; then
        vhost_user_gpio_guest=$(build_optional_guest_probe gpio) || exit $?
    fi
    if [[ -z $vhost_user_i2c_guest ]]; then
        vhost_user_i2c_guest=$(build_optional_guest_probe i2c) || exit $?
    fi
    if [[ -z $vhost_user_spi_guest ]]; then
        vhost_user_spi_guest=$(build_optional_guest_probe spi) || exit $?
    fi
fi

qemu_dir=$(dirname "$qemu_bin")
bind_runtime_executable "$qemu_dir/tests/qtest/cangyao-rv64-test" \
    'sibling Cangyao QTest binary'
bind_runtime_file "$linux_dts_dir/cangyao-soc.dtsi" 'Linux Cangyao SoC DTSI'
bind_runtime_file "$linux_dts_dir/cangyao-rv64.dts" 'Linux Cangyao RV64 DTS'
bind_runtime_file "$uboot_dts_dir/cangyao-soc.dtsi" 'U-Boot Cangyao SoC DTSI'
bind_runtime_file "$uboot_dts_dir/cangyao-rv64.dts" 'U-Boot Cangyao RV64 DTS'

if [[ $tier == no-boot || $tier == full ]]; then
    bind_runtime_executable "${CANGYAO_P3_QTEST_BINARY:-$qemu_dir/tests/qtest/cangyao-rv64-test}" \
        'P3 QTest binary'
    bind_runtime_executable "${CANGYAO_IVSHMEM_SERVER:-$qemu_dir/contrib/ivshmem-server/ivshmem-server}" \
        'P3 ivshmem server'
    bind_runtime_executable "${CANGYAO_VHOST_USER_BLK:-$qemu_dir/contrib/vhost-user-blk/vhost-user-blk}" \
        'P3 vhost-user-blk helper'
fi

if [[ $tier == representative || $tier == full ]]; then
    bind_runtime_file "$opensbi_bin" 'OpenSBI firmware'
    bind_runtime_file "$uboot_bin" 'U-Boot image'
    bind_runtime_file "$kernel_image" 'baseline Linux Image'
    bind_runtime_file "$initrd_image" 'baseline Buildroot initrd'
    bind_runtime_file "$linux_dtb" 'baseline Linux DTB'
    bind_runtime_file "$linux_dts" 'baseline Linux DTS'
    bind_runtime_file "$(dirname "$linux_dts")/cangyao-soc.dtsi" \
        'baseline Linux DTSI'
    if [[ $tier == full ]]; then
        bind_runtime_file "$script_dir/check-cangyao-emmc-linux.sh" \
            'eMMC Linux verification harness'
        bind_runtime_file "$script_dir/check-cangyao-emmc-uboot.sh" \
            'eMMC U-Boot verification harness'
        bind_runtime_file "$script_dir/check-cangyao-bsp-autoboot.sh" \
            'unattended BSP boot verification harness'
        bind_runtime_file "$qemu_root/tests/data/cangyao-bsp-extlinux.conf" \
            'unattended BSP boot configuration'
        bind_runtime_file \
            "$qemu_root/tests/data/cangyao-bsp-disk-extlinux.conf" \
            'disk-root BSP boot configuration'
        bind_runtime_file "$qemu_root/tests/data/cangyao-bsp-lifecycle-check" \
            'guest lifecycle checker'
        bind_runtime_file "$rootfs_image" 'ext4 root filesystem image'
        bind_runtime_file "$emmc_uboot_bin" 'eMMC U-Boot image'
        bind_runtime_file "$script_dir/mkemmc.sh" 'eMMC image builder'
        bind_runtime_file "$qemu_root/tests/data/cangyao-emmc-uboot-init" \
            'eMMC U-Boot Linux fixture'
        bind_runtime_file "$uboot_source/drivers/mmc/Kconfig" \
            'U-Boot MMC Kconfig'
        bind_runtime_file "$uboot_source/drivers/mmc/zynq_sdhci.c" \
            'U-Boot SDHCI driver'
        bind_runtime_file "$uboot_source/drivers/mmc/rpmb.c" \
            'U-Boot RPMB implementation'
        bind_runtime_file "$uboot_source/cmd/mmc.c" \
            'U-Boot MMC command implementation'
        bind_runtime_file "$uboot_source/include/mmc.h" \
            'U-Boot MMC interface'
        bind_runtime_file "$uboot_source/include/configs/cangyao-rv64.h" \
            'U-Boot Cangyao boot environment'
        bind_runtime_file "$uboot_configs/cangyao-rv64_smode_defconfig" \
            'U-Boot Cangyao defconfig'
        bind_runtime_file "$uboot_configs/cangyao-rv64-emmc.fragment" \
            'U-Boot eMMC config fragment'
        bind_runtime_file "$script_dir/cangyao-evidence-provenance.sh" \
            'evidence provenance helper'
        bind_runtime_file "$script_dir/check-cangyao-f4-scope.sh" \
            'F4 scope-fidelity verifier'
        bind_runtime_executable "$vhost_user_fs_backend" 'virtiofsd backend'
        bind_runtime_file "$script_dir/check-cangyao-vhost-user-fs-linux.sh" \
            'vhost-user-fs Linux verification harness'
        bind_runtime_file "$qemu_root/tests/data/cangyao-vhost-user-fs-init" \
            'vhost-user-fs Linux fixture'
        bind_runtime_file "$script_dir/check-cangyao-vsock-linux.sh" \
            'vhost-user-vsock Linux verification harness'
    fi
fi

if ((with_optional_categories)); then
    bind_runtime_file "$opensbi_bin" 'optional OpenSBI firmware'
    bind_runtime_file "$uboot_bin" 'optional U-Boot image'
    bind_runtime_file "$initrd_image" 'optional Buildroot initrd'
    bind_runtime_file "$balloon_kernel" 'balloon Linux Image'
    bind_runtime_file "$balloon_init" 'balloon init fixture'
    bind_runtime_file "$ivshmem_kernel" 'ivshmem Linux Image'
    bind_runtime_file "$ivshmem_probe_source" 'ivshmem probe source'
    bind_runtime_file "$ivshmem_init" 'ivshmem init fixture'
    bind_runtime_file "$vsock_kernel" 'vsock Linux Image'
    bind_runtime_file "$vsock_probe_source" 'vsock probe source'
    bind_runtime_file "$vsock_host_source" 'vsock host source'
    bind_runtime_file "$vsock_init" 'vsock init fixture'
    bind_runtime_executable "$vsock_backend" 'vsock backend'
    bind_runtime_file "$vhost_user_rng_init" 'vhost-user-rng init fixture'
    bind_runtime_executable "$vhost_user_rng_backend" 'vhost-user-rng backend'
    bind_runtime_file "$vhost_user_rng_backend_patch" 'vhost-user-rng backend patch'
    bind_runtime_file "$script_dir/check-cangyao-vhost-user-rng-linux.sh" \
        'vhost-user-rng Linux verification harness'
    bind_runtime_file "$vhost_user_scsi_init" 'vhost-user-scsi init fixture'
    bind_runtime_executable "$vhost_user_scsi_backend" 'vhost-user-scsi backend'
    bind_runtime_file "$vhost_user_scsi_backend_patch" 'vhost-user-scsi backend patch'
    bind_runtime_file "$script_dir/check-cangyao-vhost-user-scsi-linux.sh" \
        'vhost-user-scsi Linux verification harness'
    bind_runtime_file "$vhost_user_snd_init" 'vhost-user-snd init fixture'
    bind_runtime_executable "$vhost_user_snd_backend" 'vhost-user-snd backend'
    bind_runtime_file "$vhost_user_snd_backend_patch" 'vhost-user-snd backend patch'
    bind_runtime_file "$script_dir/check-cangyao-vhost-user-snd-linux.sh" \
        'vhost-user-snd Linux verification harness'
    bind_runtime_file "$vhost_user_i2c_kernel" 'vhost-user-i2c Linux Image'
    bind_runtime_file "$vhost_user_i2c_init" 'vhost-user-i2c init fixture'
    bind_runtime_executable "$vhost_user_i2c_guest" 'vhost-user-i2c guest probe'
    bind_runtime_executable "$vhost_user_i2c_backend" 'vhost-user-i2c backend'
    bind_runtime_file "$vhost_user_i2c_backend_patch" 'vhost-user-i2c backend patch'
    bind_runtime_file "$script_dir/check-cangyao-vhost-user-i2c-linux.sh" \
        'vhost-user-i2c Linux verification harness'
    bind_runtime_file "$vhost_user_gpio_kernel" 'vhost-user-gpio Linux Image'
    bind_runtime_file "$vhost_user_gpio_init" 'vhost-user-gpio init fixture'
    bind_runtime_executable "$vhost_user_gpio_guest" 'vhost-user-gpio guest probe'
    bind_runtime_executable "$vhost_user_gpio_backend" 'vhost-user-gpio backend'
    bind_runtime_file "$vhost_user_gpio_backend_patch" 'vhost-user-gpio backend patch'
    bind_runtime_file "$script_dir/check-cangyao-vhost-user-gpio-linux.sh" \
        'vhost-user-gpio Linux verification harness'
    bind_runtime_file "$vhost_user_spi_kernel" 'vhost-user-spi Linux Image'
    bind_runtime_file "$vhost_user_spi_init" 'vhost-user-spi init fixture'
    bind_runtime_executable "$vhost_user_spi_guest" 'vhost-user-spi guest probe'
    bind_runtime_executable "$vhost_user_spi_backend" 'vhost-user-spi backend'
    bind_runtime_file "$vhost_user_spi_backend_patch" 'vhost-user-spi backend patch'
    bind_runtime_file "$vhost_user_spi_kernel_patch" 'vhost-user-spi kernel patch'
    bind_runtime_file "$script_dir/check-cangyao-vhost-user-spi-linux.sh" \
        'vhost-user-spi Linux verification harness'
fi

: >"$artifact_log"
for spec in "qemu=$qemu_bin" "opensbi=$opensbi_bin" "uboot=$uboot_bin" \
            "kernel=$kernel_image" "initrd=$initrd_image"; do
    label=${spec%%=*}
    path=${spec#*=}
    if [[ -f $path ]]; then
        printf '%s\t%s\t%s\n' "$label" \
            "$(sha256sum "$path" | cut -d' ' -f1)" \
            "$(date -u -d "@$(stat -c %Y "$path")" +%Y-%m-%dT%H:%M:%SZ)" \
            >>"$artifact_log"
    else
        printf '%s\tABSENT\t-\n' "$label" >>"$artifact_log"
    fi
done
if [[ $tier == full ]]; then
    for spec in "emmc-linux-script=$script_dir/check-cangyao-emmc-linux.sh" \
                "emmc-uboot-script=$script_dir/check-cangyao-emmc-uboot.sh" \
                "emmc-uboot=$emmc_uboot_bin" \
                "uboot-rpmb-source=$uboot_source/drivers/mmc/rpmb.c" \
                "uboot-mmc-command=$uboot_source/cmd/mmc.c" \
                "uboot-mmc-interface=$uboot_source/include/mmc.h" \
                "uboot-env=$uboot_source/include/configs/cangyao-rv64.h" \
                "uboot-defconfig=$uboot_configs/cangyao-rv64_smode_defconfig" \
                "evidence-provenance=$script_dir/cangyao-evidence-provenance.sh" \
                "vhost-user-fs-script=$script_dir/check-cangyao-vhost-user-fs-linux.sh" \
                "vhost-user-vsock-script=$script_dir/check-cangyao-vsock-linux.sh" \
                "vhost-user-rng-script=$script_dir/check-cangyao-vhost-user-rng-linux.sh" \
                "vhost-user-rng-init=$vhost_user_rng_init" \
                "vhost-user-rng-backend=$vhost_user_rng_backend" \
                "vhost-user-rng-backend-patch=$vhost_user_rng_backend_patch" \
                "vhost-user-scsi-script=$script_dir/check-cangyao-vhost-user-scsi-linux.sh" \
                "vhost-user-scsi-init=$vhost_user_scsi_init" \
                "vhost-user-scsi-backend=$vhost_user_scsi_backend" \
                "vhost-user-scsi-backend-patch=$vhost_user_scsi_backend_patch" \
                "vhost-user-snd-script=$script_dir/check-cangyao-vhost-user-snd-linux.sh" \
                "vhost-user-snd-init=$vhost_user_snd_init" \
                "vhost-user-snd-backend=$vhost_user_snd_backend" \
                "vhost-user-snd-backend-patch=$vhost_user_snd_backend_patch" \
                "vhost-user-gpio-script=$script_dir/check-cangyao-vhost-user-gpio-linux.sh" \
                "vhost-user-gpio-init=$vhost_user_gpio_init" \
                "vhost-user-gpio-guest=$vhost_user_gpio_guest" \
                "vhost-user-gpio-kernel=$vhost_user_gpio_kernel" \
                "vhost-user-gpio-backend=$vhost_user_gpio_backend" \
                "vhost-user-gpio-backend-patch=$vhost_user_gpio_backend_patch" \
                "vhost-user-i2c-script=$script_dir/check-cangyao-vhost-user-i2c-linux.sh" \
                "vhost-user-i2c-init=$vhost_user_i2c_init" \
                "vhost-user-i2c-guest=$vhost_user_i2c_guest" \
                "vhost-user-i2c-kernel=$vhost_user_i2c_kernel" \
                "vhost-user-i2c-backend=$vhost_user_i2c_backend" \
                "vhost-user-i2c-backend-patch=$vhost_user_i2c_backend_patch" \
                "vhost-user-spi-script=$script_dir/check-cangyao-vhost-user-spi-linux.sh" \
                "vhost-user-spi-init=$vhost_user_spi_init" \
                "vhost-user-spi-guest=$vhost_user_spi_guest" \
                "vhost-user-spi-kernel=$vhost_user_spi_kernel" \
                "vhost-user-spi-backend=$vhost_user_spi_backend" \
                "vhost-user-spi-backend-patch=$vhost_user_spi_backend_patch" \
                "vhost-user-spi-kernel-patch=$vhost_user_spi_kernel_patch" \
                "virtiofsd=$vhost_user_fs_backend"; do
        label=${spec%%=*}
        path=${spec#*=}
        printf '%s\t%s\t%s\n' "$label" \
            "$(sha256sum "$path" | cut -d' ' -f1)" \
            "$(date -u -d "@$(stat -c %Y "$path")" +%Y-%m-%dT%H:%M:%SZ)" \
            >>"$artifact_log"
    done
fi
printf 'artifacts:      %s\n' "$artifact_log"

control_helper_path="$script_dir/cangyao-gate-controls.sh"
control_helper_sha256=$(sha256sum -- "$control_helper_path" | awk '{print $1}') ||
    abort "cannot hash control helper: $control_helper_path"
control_manifest="$run_dir/control-manifest.tsv"
control_diagnostic_log="$run_dir/control-drift.log"
if [[ -e $control_diagnostic_log || -L $control_diagnostic_log ]]; then
    abort "control diagnostic log unexpectedly exists: $control_diagnostic_log"
fi
(umask 077; : >"$control_diagnostic_log") ||
    abort "cannot create control diagnostic log: $control_diagnostic_log"
chmod 600 -- "$control_diagnostic_log" ||
    abort "cannot secure control diagnostic log: $control_diagnostic_log"
control_create_args=(--create --repo-root "$qemu_root" --manifest "$control_manifest" \
    --qemu "$qemu_bin" --diagnostic-log "$control_diagnostic_log")
if ((with_optional_categories)); then
    control_create_args+=(--optional)
fi
for runtime_input in "${runtime_inputs[@]}"; do
    control_create_args+=(--runtime-input "$runtime_input")
done
control_manifest_sha256=$("$control_helper_path" "${control_create_args[@]}" 2>>"$control_diagnostic_log") ||
    abort "cannot create control manifest: $control_manifest"
[[ $control_manifest_sha256 =~ ^[0-9a-f]{64}$ ]] ||
    abort "control helper returned invalid manifest hash"
publish_pointer

#
# 3. Gates, cheapest first.
#
run_gate dts-sync env \
    "CANGYAO_LINUX_DTS_DIR=$linux_dts_dir" \
    "CANGYAO_UBOOT_DTS_DIR=$uboot_dts_dir" \
    "$script_dir/check-cangyao-dts-sync.sh"
run_gate p2 "$script_dir/check-cangyao-p2.sh" "$qemu_bin"
run_gate p5 "$script_dir/check-cangyao-p5.sh" "$qemu_bin"
run_gate p4-profile-contract "$script_dir/check-cangyao-p4-profiles.sh" \
    --contract

if [[ $tier == representative || $tier == full ]]; then
    run_gate aia env "CANGYAO_AIA_EVIDENCE_DIR=$run_dir/aia" \
        bash "$script_dir/check-cangyao-aia.sh" "$qemu_bin"
fi

if ((with_optional_categories)); then
    run_gate linux-balloon env \
        "CANGYAO_QEMU=$qemu_bin" \
        "CANGYAO_OPENSBI=$opensbi_bin" \
        "CANGYAO_UBOOT=$uboot_bin" \
        "CANGYAO_KERNEL=$balloon_kernel" \
        "CANGYAO_INITRD=$initrd_image" \
        "CANGYAO_BALLOON_INIT=$balloon_init" \
        "CANGYAO_BALLOON_EVIDENCE_DIR=$run_dir/optional-categories/balloon" \
        "$script_dir/check-cangyao-balloon-linux.sh"
    run_gate linux-ivshmem env \
        "CANGYAO_QEMU=$qemu_bin" \
        "CANGYAO_OPENSBI=$opensbi_bin" \
        "CANGYAO_UBOOT=$uboot_bin" \
        "CANGYAO_KERNEL=$ivshmem_kernel" \
        "CANGYAO_INITRD=$initrd_image" \
        "CANGYAO_IVSHMEM_PROBE_SOURCE=$ivshmem_probe_source" \
        "CANGYAO_IVSHMEM_INIT=$ivshmem_init" \
        "CANGYAO_IVSHMEM_EVIDENCE_DIR=$run_dir/optional-categories/ivshmem" \
        "$script_dir/check-cangyao-ivshmem-linux.sh"
    run_gate linux-vsock env \
        "CANGYAO_QEMU=$qemu_bin" \
        "CANGYAO_OPENSBI=$opensbi_bin" \
        "CANGYAO_UBOOT=$uboot_bin" \
        "CANGYAO_KERNEL=$vsock_kernel" \
        "CANGYAO_INITRD=$initrd_image" \
        "CANGYAO_VSOCK_PROBE_SOURCE=$vsock_probe_source" \
        "CANGYAO_VSOCK_HOST_SOURCE=$vsock_host_source" \
        "CANGYAO_VSOCK_INIT=$vsock_init" \
        "CANGYAO_VSOCK_BACKEND=$vsock_backend" \
        "CANGYAO_VSOCK_EVIDENCE_DIR=$run_dir/optional-categories/vsock" \
        "$script_dir/check-cangyao-vsock-linux.sh"
    run_gate linux-vhost-user-rng env \
        "CANGYAO_QEMU=$qemu_bin" \
        "CANGYAO_OPENSBI=$opensbi_bin" \
        "CANGYAO_UBOOT=$uboot_bin" \
        "CANGYAO_KERNEL=$kernel_image" \
        "CANGYAO_INITRD=$initrd_image" \
        "CANGYAO_VHOST_USER_RNG_INIT=$vhost_user_rng_init" \
        "CANGYAO_VHOST_USER_RNG_BACKEND=$vhost_user_rng_backend" \
        "CANGYAO_VHOST_USER_RNG_BACKEND_PATCH=$vhost_user_rng_backend_patch" \
        "CANGYAO_VHOST_USER_RNG_EVIDENCE_DIR=$run_dir/optional-categories/vhost-user-rng" \
        "$script_dir/check-cangyao-vhost-user-rng-linux.sh"
    run_gate linux-vhost-user-scsi env \
        "CANGYAO_QEMU=$qemu_bin" \
        "CANGYAO_OPENSBI=$opensbi_bin" \
        "CANGYAO_UBOOT=$uboot_bin" \
        "CANGYAO_KERNEL=$kernel_image" \
        "CANGYAO_INITRD=$initrd_image" \
        "CANGYAO_VHOST_USER_SCSI_INIT=$vhost_user_scsi_init" \
        "CANGYAO_VHOST_USER_SCSI_BACKEND=$vhost_user_scsi_backend" \
        "CANGYAO_VHOST_USER_SCSI_BACKEND_PATCH=$vhost_user_scsi_backend_patch" \
        "CANGYAO_VHOST_USER_SCSI_EVIDENCE_DIR=$run_dir/optional-categories/vhost-user-scsi" \
        "$script_dir/check-cangyao-vhost-user-scsi-linux.sh"
    run_gate linux-vhost-user-snd env \
        "CANGYAO_QEMU=$qemu_bin" \
        "CANGYAO_OPENSBI=$opensbi_bin" \
        "CANGYAO_UBOOT=$uboot_bin" \
        "CANGYAO_KERNEL=$kernel_image" \
        "CANGYAO_INITRD=$initrd_image" \
        "CANGYAO_VHOST_USER_SND_INIT=$vhost_user_snd_init" \
        "CANGYAO_VHOST_USER_SND_BACKEND=$vhost_user_snd_backend" \
        "CANGYAO_VHOST_USER_SND_BACKEND_PATCH=$vhost_user_snd_backend_patch" \
        "CANGYAO_VHOST_USER_SND_EVIDENCE_DIR=$run_dir/optional-categories/vhost-user-snd" \
        "$script_dir/check-cangyao-vhost-user-snd-linux.sh"
    run_gate linux-vhost-user-gpio env \
        "CANGYAO_QEMU=$qemu_bin" \
        "CANGYAO_OPENSBI=$opensbi_bin" \
        "CANGYAO_UBOOT=$uboot_bin" \
        "CANGYAO_KERNEL=$vhost_user_gpio_kernel" \
        "CANGYAO_INITRD=$initrd_image" \
        "CANGYAO_VHOST_USER_GPIO_INIT=$vhost_user_gpio_init" \
        "CANGYAO_VHOST_USER_GPIO_GUEST=$vhost_user_gpio_guest" \
        "CANGYAO_VHOST_USER_GPIO_BACKEND=$vhost_user_gpio_backend" \
        "CANGYAO_VHOST_USER_GPIO_BACKEND_PATCH=$vhost_user_gpio_backend_patch" \
        "CANGYAO_VHOST_USER_GPIO_EVIDENCE_DIR=$run_dir/optional-categories/vhost-user-gpio" \
        "$script_dir/check-cangyao-vhost-user-gpio-linux.sh"
    run_gate linux-vhost-user-i2c env \
        "CANGYAO_QEMU=$qemu_bin" \
        "CANGYAO_OPENSBI=$opensbi_bin" \
        "CANGYAO_UBOOT=$uboot_bin" \
        "CANGYAO_KERNEL=$vhost_user_i2c_kernel" \
        "CANGYAO_INITRD=$initrd_image" \
        "CANGYAO_VHOST_USER_I2C_INIT=$vhost_user_i2c_init" \
        "CANGYAO_VHOST_USER_I2C_GUEST=$vhost_user_i2c_guest" \
        "CANGYAO_VHOST_USER_I2C_BACKEND=$vhost_user_i2c_backend" \
        "CANGYAO_VHOST_USER_I2C_BACKEND_PATCH=$vhost_user_i2c_backend_patch" \
        "CANGYAO_VHOST_USER_I2C_EVIDENCE_DIR=$run_dir/optional-categories/vhost-user-i2c" \
        "$script_dir/check-cangyao-vhost-user-i2c-linux.sh"
    run_gate linux-vhost-user-spi env \
        "CANGYAO_QEMU=$qemu_bin" \
        "CANGYAO_OPENSBI=$opensbi_bin" \
        "CANGYAO_UBOOT=$uboot_bin" \
        "CANGYAO_KERNEL=$vhost_user_spi_kernel" \
        "CANGYAO_INITRD=$initrd_image" \
        "CANGYAO_VHOST_USER_SPI_INIT=$vhost_user_spi_init" \
        "CANGYAO_VHOST_USER_SPI_GUEST=$vhost_user_spi_guest" \
        "CANGYAO_VHOST_USER_SPI_BACKEND=$vhost_user_spi_backend" \
        "CANGYAO_VHOST_USER_SPI_BACKEND_PATCH=$vhost_user_spi_backend_patch" \
        "CANGYAO_VHOST_USER_SPI_KERNEL_PATCH=$vhost_user_spi_kernel_patch" \
        "CANGYAO_VHOST_USER_SPI_EVIDENCE_DIR=$run_dir/optional-categories/vhost-user-spi" \
        "$script_dir/check-cangyao-vhost-user-spi-linux.sh"
fi

# Keep P3's SPI-NOR readback evidence in this gate's private run directory so
# the matrix can require same-run provenance and the summary can identify the
# exact producer output.
spi_nor_log=
if [[ $tier == full || $tier == no-boot ]]; then
    spi_nor_log="$run_dir/spi-nor-jedec-readback.log"
    run_gate p3 env \
        "CANGYAO_P3_QTEST_BINARY=${CANGYAO_P3_QTEST_BINARY:-$qemu_dir/tests/qtest/cangyao-rv64-test}" \
        "CANGYAO_IVSHMEM_SERVER=${CANGYAO_IVSHMEM_SERVER:-$qemu_dir/contrib/ivshmem-server/ivshmem-server}" \
        "CANGYAO_VHOST_USER_BLK=${CANGYAO_VHOST_USER_BLK:-$qemu_dir/contrib/vhost-user-blk/vhost-user-blk}" \
        "CANGYAO_P3_SPI_NOR_EVIDENCE=$spi_nor_log" \
        "$script_dir/check-cangyao-p3.sh" "$qemu_bin"
    # The matrix gate aborts on a missing or unbound log; no fallback.  An
    # archived log describes an older binary and must never stand in for a
    # failed P3.
fi

boot_log=
nomsi_boot_log=
compat_boot_log=
emmc_linux_log=
emmc_native_log=
emmc_uboot_log=
bsp_autoboot_log=
bsp_disk_root_log=
vhost_user_fs_log=
vhost_user_vsock_log=
vhost_user_rng_log=
vhost_user_scsi_log=
vhost_user_snd_log=
vhost_user_gpio_log=
vhost_user_i2c_log=
vhost_user_spi_log=
profile_logs=()
if [[ $tier == representative ]]; then
    run_gate linux-bsp env \
        "CANGYAO_QEMU=$qemu_bin" \
        "CANGYAO_OPENSBI=$opensbi_bin" "CANGYAO_UBOOT=$uboot_bin" \
        "CANGYAO_KERNEL=$kernel_image" "CANGYAO_INITRD=$initrd_image" \
        "CANGYAO_DTB=$linux_dtb" "CANGYAO_DTS=$linux_dts" \
        "$script_dir/check-cangyao-linux-bsp.sh" \
        --qemu "$qemu_bin" --output-dir "$run_dir/linux-bsp"
fi
if [[ $tier == full ]]; then
    run_gate linux-bsp env \
        "CANGYAO_QEMU=$qemu_bin" \
        "CANGYAO_OPENSBI=$opensbi_bin" "CANGYAO_UBOOT=$uboot_bin" \
        "CANGYAO_KERNEL=$kernel_image" "CANGYAO_INITRD=$initrd_image" \
        "CANGYAO_DTB=$linux_dtb" "CANGYAO_DTS=$linux_dts" \
        "$script_dir/check-cangyao-linux-bsp.sh" \
        --qemu "$qemu_bin" --output-dir "$run_dir/linux-bsp"

    # The P4 extended-I/O boot log path embeds a timestamp and a pid, so it can only be
    # found after the fact.  If none was produced, the matrix gate aborts --
    # there is nothing honest to redeem against, and an archived log would
    # only describe a different binary.
    mapfile -t produced < <(find "$run_dir/linux-bsp/p4-runs" -name boot.log -type f 2>/dev/null | sort)
    ((${#produced[@]} == 2)) ||
        abort "linux-bsp must produce normal and nomsi boot logs, got ${#produced[@]}"
    for path in "${produced[@]}"; do
        if rg -q '^CANGYAO_GUEST_PROBE_CMDLINE=.*pci=nomsi' "$path"; then
            [[ -z $nomsi_boot_log ]] || abort "linux-bsp produced duplicate nomsi logs"
            nomsi_boot_log=$path
        else
            [[ -z $boot_log ]] || abort "linux-bsp produced duplicate normal logs"
            boot_log=$path
        fi
    done
    [[ -n $boot_log && -n $nomsi_boot_log ]] ||
        abort "linux-bsp did not produce one normal and one nomsi identity"

    # The compatibility run validates a caller-supplied Linux DTB separately
    # from the generated-DTB baseline.  It is diagnostic evidence and owns no
    # model maturity claims.
    run_gate p4-dtb-compat env \
        "CANGYAO_OPENSBI=$opensbi_bin" "CANGYAO_UBOOT=$uboot_bin" \
        "CANGYAO_KERNEL=$kernel_image" "CANGYAO_INITRD=$initrd_image" \
        "CANGYAO_DTB=$linux_dtb" "CANGYAO_DTS=$linux_dts" \
        "CANGYAO_P4_DTB_COMPAT=1" \
        "CANGYAO_P4_EVIDENCE_DIR=$run_dir/dtb-compat-runs" \
        "$script_dir/check-cangyao-p4.sh" "$qemu_bin"
    mapfile -t produced < <(find "$run_dir/dtb-compat-runs" -name boot.log -type f \
        2>/dev/null | sort)
    ((${#produced[@]} == 1)) ||
        abort "DTB compatibility run must produce one boot log, got ${#produced[@]}"
    compat_boot_log=${produced[0]}

    run_gate emmc-linux env \
        "CANGYAO_QEMU=$qemu_bin" \
        "CANGYAO_OPENSBI=$opensbi_bin" "CANGYAO_UBOOT=$uboot_bin" \
        "CANGYAO_KERNEL=$kernel_image" "CANGYAO_INITRD=$initrd_image" \
        "CANGYAO_EMMC_TRANSPORT=pci" \
        "CANGYAO_EMMC_EVIDENCE_DIR=$run_dir/emmc-linux" \
        "$script_dir/check-cangyao-emmc-linux.sh"
    mapfile -t produced < <(find "$run_dir/emmc-linux" -path '*/positive-write/serial.log' \
        -type f 2>/dev/null | sort)
    ((${#produced[@]} == 1)) ||
        abort "eMMC Linux gate must produce one positive-write log, got ${#produced[@]}"
    emmc_linux_log=${produced[0]}

    run_gate emmc-linux-native env \
        "CANGYAO_QEMU=$qemu_bin" \
        "CANGYAO_OPENSBI=$opensbi_bin" "CANGYAO_UBOOT=$uboot_bin" \
        "CANGYAO_KERNEL=$kernel_image" "CANGYAO_INITRD=$initrd_image" \
        "CANGYAO_EMMC_TRANSPORT=native" \
        "CANGYAO_EMMC_EVIDENCE_DIR=$run_dir/emmc-linux-native" \
        "$script_dir/check-cangyao-emmc-linux.sh"
    mapfile -t produced < <(find "$run_dir/emmc-linux-native" \
        -path '*/positive-write/serial.log' -type f 2>/dev/null | sort)
    ((${#produced[@]} == 1)) ||
        abort "native eMMC gate must produce one positive-write log," \
            "got ${#produced[@]}"
    emmc_native_log=${produced[0]}

    run_gate bsp-autoboot env \
        "CANGYAO_QEMU=$qemu_bin" \
        "CANGYAO_OPENSBI=$opensbi_bin" "CANGYAO_UBOOT=$emmc_uboot_bin" \
        "CANGYAO_KERNEL=$kernel_image" "CANGYAO_INITRD=$initrd_image" \
        "CANGYAO_AUTOBOOT_EVIDENCE_DIR=$run_dir/bsp-autoboot" \
        "$script_dir/check-cangyao-bsp-autoboot.sh"
    mapfile -t produced < <(find "$run_dir/bsp-autoboot" \
        -path '*/positive/boot.log' -type f 2>/dev/null | sort)
    ((${#produced[@]} == 1)) ||
        abort "BSP autoboot gate must produce one positive boot log," \
            "got ${#produced[@]}"
    bsp_autoboot_log=${produced[0]}

    run_gate bsp-disk-root env \
        "CANGYAO_QEMU=$qemu_bin" \
        "CANGYAO_OPENSBI=$opensbi_bin" "CANGYAO_UBOOT=$emmc_uboot_bin" \
        "CANGYAO_KERNEL=$kernel_image" "CANGYAO_ROOTFS_EXT4=$rootfs_image" \
        "CANGYAO_AUTOBOOT_EVIDENCE_DIR=$run_dir/bsp-disk-root" \
        "$script_dir/check-cangyao-bsp-autoboot.sh" --disk-root
    mapfile -t produced < <(find "$run_dir/bsp-disk-root" \
        -path '*/positive/boot.log' -type f 2>/dev/null | sort)
    ((${#produced[@]} == 1)) ||
        abort "BSP disk-root gate must produce one positive boot log," \
            "got ${#produced[@]}"
    bsp_disk_root_log=${produced[0]}
    run_gate emmc-uboot timeout "$emmc_uboot_gate_timeout" env \
        "CANGYAO_QEMU=$qemu_bin" \
        "CANGYAO_OPENSBI=$opensbi_bin" "CANGYAO_UBOOT=$emmc_uboot_bin" \
        "CANGYAO_KERNEL=$kernel_image" "CANGYAO_INITRD=$initrd_image" \
        "CANGYAO_EMMC_UBOOT_EVIDENCE_DIR=$run_dir/emmc-uboot" \
        "$script_dir/check-cangyao-emmc-uboot.sh"
    mapfile -t produced < <(find "$run_dir/emmc-uboot" -name serial.log -type f \
        2>/dev/null | sort)
    ((${#produced[@]} == 1)) ||
        abort "eMMC U-Boot gate must produce one serial log," \
            "got ${#produced[@]}"
    ((${#produced[@]} == 1)) && emmc_uboot_log=${produced[0]}

    run_gate vhost-user-fs env \
        "CANGYAO_QEMU=$qemu_bin" \
        "CANGYAO_OPENSBI=$opensbi_bin" "CANGYAO_UBOOT=$uboot_bin" \
        "CANGYAO_KERNEL=$kernel_image" "CANGYAO_INITRD=$initrd_image" \
        "CANGYAO_VIRTIOFSD=$vhost_user_fs_backend" \
        "CANGYAO_VHOST_USER_FS_INIT=$qemu_root/tests/data/cangyao-vhost-user-fs-init" \
        "CANGYAO_VHOST_USER_FS_EVIDENCE_DIR=$run_dir/vhost-user-fs" \
        "$script_dir/check-cangyao-vhost-user-fs-linux.sh"
    mapfile -t produced < <(find "$run_dir/vhost-user-fs" -name serial.log -type f \
        2>/dev/null | sort)
    ((${#produced[@]} == 1)) ||
        abort "vhost-user-fs gate must produce one serial log, got ${#produced[@]}"
    vhost_user_fs_log=${produced[0]}

    mapfile -t produced < <(find "$run_dir/optional-categories/vsock" \
        -path '*/positive/serial.log' -type f 2>/dev/null | sort)
    ((${#produced[@]} == 1)) ||
        abort "vhost-user-vsock gate must produce one positive serial log, got ${#produced[@]}"
    vhost_user_vsock_log=${produced[0]}

    mapfile -t produced < <(find "$run_dir/optional-categories/vhost-user-rng" \
        -path '*/positive/serial.log' -type f 2>/dev/null | sort)
    ((${#produced[@]} == 1)) ||
        abort "vhost-user-rng gate must produce one positive serial log, got ${#produced[@]}"
    vhost_user_rng_log=${produced[0]}

    mapfile -t produced < <(find "$run_dir/optional-categories/vhost-user-scsi" \
        -path '*/positive/serial.log' -type f 2>/dev/null | sort)
    ((${#produced[@]} == 1)) ||
        abort "vhost-user-scsi gate must produce one positive serial log, got ${#produced[@]}"
    vhost_user_scsi_log=${produced[0]}

    mapfile -t produced < <(find "$run_dir/optional-categories/vhost-user-snd" \
        -path '*/positive/serial.log' -type f 2>/dev/null | sort)
    ((${#produced[@]} == 1)) ||
        abort "vhost-user-snd gate must produce one positive serial log, got ${#produced[@]}"
    vhost_user_snd_log=${produced[0]}

    mapfile -t produced < <(find "$run_dir/optional-categories/vhost-user-gpio" \
        -path '*/positive/serial.log' -type f 2>/dev/null | sort)
    ((${#produced[@]} == 1)) ||
        abort "vhost-user-gpio gate must produce one positive serial log, got ${#produced[@]}"
    vhost_user_gpio_log=${produced[0]}

    mapfile -t produced < <(find "$run_dir/optional-categories/vhost-user-i2c" \
        -path '*/positive/serial.log' -type f 2>/dev/null | sort)
    ((${#produced[@]} == 1)) ||
        abort "vhost-user-i2c gate must produce one positive serial log, got ${#produced[@]}"
    vhost_user_i2c_log=${produced[0]}

    mapfile -t produced < <(find "$run_dir/optional-categories/vhost-user-spi" \
        -path '*/positive/serial.log' -type f 2>/dev/null | sort)
    ((${#produced[@]} == 1)) ||
        abort "vhost-user-spi gate must produce one positive serial log, got ${#produced[@]}"
    vhost_user_spi_log=${produced[0]}

    run_gate p4-profiles env \
        "CANGYAO_OPENSBI=$opensbi_bin" "CANGYAO_UBOOT=$uboot_bin" \
        "CANGYAO_KERNEL=$kernel_image" "CANGYAO_INITRD=$initrd_image" \
        "CANGYAO_DTB=$linux_dtb" "CANGYAO_DTS=$linux_dts" \
        "CANGYAO_VHOST_USER_BLK=${CANGYAO_VHOST_USER_BLK:-$qemu_dir/contrib/vhost-user-blk/vhost-user-blk}" \
        "$script_dir/check-cangyao-p4-profiles.sh" \
        --run-all "$qemu_bin" "$run_dir/p4-profiles"
    mapfile -t profile_logs < <(find "$run_dir/p4-profiles" -name boot.log -type f \
        2>/dev/null | sort)

    manifest_logs=("p3:yes:$spi_nor_log" "baseline-normal:yes:$boot_log"
                   "emmc-linux-pci:yes:$emmc_linux_log"
                   "emmc-linux-native:no:$emmc_native_log"
                   "emmc-uboot:no:$emmc_uboot_log"
                   "bsp-autoboot:no:$bsp_autoboot_log"
                   "bsp-disk-root:no:$bsp_disk_root_log"
                   "vhost-user-fs:yes:$vhost_user_fs_log"
                   "vhost-user-vsock:yes:$vhost_user_vsock_log"
                   "vhost-user-rng:yes:$vhost_user_rng_log"
                   "vhost-user-scsi:yes:$vhost_user_scsi_log"
                   "vhost-user-snd:yes:$vhost_user_snd_log"
                   "vhost-user-gpio:yes:$vhost_user_gpio_log"
                   "vhost-user-i2c:yes:$vhost_user_i2c_log"
                   "vhost-user-spi:yes:$vhost_user_spi_log"
                   "baseline-nomsi:no:$nomsi_boot_log"
                   "dtb-compat:no:$compat_boot_log")
    for path in "${profile_logs[@]}"; do
        run_identity=$(awk -F '\t' '$1 == "run_identity" { print $2 }' \
            "$path.provenance")
        [[ -n $run_identity ]] || abort "profile log has no run identity: $path"
        manifest_logs+=("profile-$run_identity:yes:$path")
    done
    ((${#manifest_logs[@]} == 33)) ||
        abort "full run manifest must contain 33 producer logs," \
            "got ${#manifest_logs[@]}"
    printf 'role\tmatrix_input\tlog_path\tlog_sha256\tqemu_sha256\n' >"$run_manifest"
    for entry in "${manifest_logs[@]}"; do
        role=${entry%%:*}
        remainder=${entry#*:}
        redeemable=${remainder%%:*}
        path=${remainder#*:}
        [[ -s $path && -f $path.provenance && ! -L $path.provenance ]] ||
            abort "manifest log is missing or unbound: $path"
        log_sha=$(awk -F '\t' '$1 == "log_sha256" { print $2 }' "$path.provenance")
        bound_qemu_sha=$(awk -F '\t' '$1 == "qemu_sha256" { print $2 }' "$path.provenance")
        [[ $log_sha == "$(sha256sum "$path" | cut -d' ' -f1)" ]] ||
            abort "manifest log hash mismatch: $path"
        [[ $bound_qemu_sha == "$(sha256sum "$qemu_bin" | cut -d' ' -f1)" ]] ||
            abort "manifest QEMU hash mismatch: $path"
        printf '%s\t%s\t%s\t%s\t%s\n' "$role" "$redeemable" "$path" \
            "$log_sha" "$bound_qemu_sha" >>"$run_manifest"
    done

    run_gate f4-scope-fidelity "$script_dir/check-cangyao-f4-scope.sh" \
        --finalize "$run_dir" "$qemu_bin"

fi

#
# 4. Matrix, last, because it redeems the logs the earlier gates produced.
#
# The matrix gate fails hard when handed logs that are not bound to this
# run's QEMU binary.  Only --full produces such logs (P3's SPI-NOR readback
# and the linux-bsp boots, both sidecarred by the gates that write them), so
# only --full redeems.  --quick and --no-boot pass it --structure-only, which
# is explicitly not a pass; the summary below says so again.
#
if [[ $tier == full ]]; then
    ((${#profile_logs[@]} == 16)) ||
        abort "matrix requires 16 fresh non-baseline profile logs, got ${#profile_logs[@]}"
    all_run_logs=("$spi_nor_log" "$boot_log" "$emmc_linux_log" "$vhost_user_fs_log" \
                  "$vhost_user_vsock_log" "$vhost_user_rng_log" "$vhost_user_scsi_log" \
                  "$vhost_user_snd_log" "$vhost_user_gpio_log" "$vhost_user_i2c_log" \
                  "$vhost_user_spi_log" "${profile_logs[@]}")
    for path in "${all_run_logs[@]}"; do
        [[ -s $path ]] ||
            abort "matrix run log is missing or empty (no archived fallback): $path"
        [[ -f $path.provenance && ! -L $path.provenance && -s $path.provenance ]] ||
            abort "matrix run log has no provenance sidecar: $path"
    done
    run_logs_joined=$(IFS=:; printf '%s' "${all_run_logs[*]}")
    run_gate matrix env \
        "CANGYAO_MATRIX_RUN_LOGS=$run_logs_joined" \
        "CANGYAO_MATRIX_QEMU=$qemu_bin" \
        "$script_dir/check-cangyao-verification-matrix.sh" \
        --gate-run-dir "$run_dir"
else
    run_gate matrix-structure env \
        "CANGYAO_MATRIX_QEMU=$qemu_bin" \
        "$script_dir/check-cangyao-verification-matrix.sh" --structure-only
fi

#
# 5. Summary.
#
provenance="$(describe_log "$spi_nor_log" spi-nor) $(describe_log "$boot_log" boot) $(describe_log "$emmc_linux_log" emmc-linux) $(describe_log "$emmc_uboot_log" emmc-uboot)"

: >"$summary_tsv"
failed=0
printf '\n%s\n' '----------------------------------------------------------------'
printf 'Cangyao gate summary (tier=%s)\n\n' "$tier"
for i in "${!gate_names[@]}"; do
    printf '  %-14s %-4s %s\n' "${gate_names[$i]}" "${gate_status[$i]}" "${gate_notes[$i]}"
    printf '%s\t%s\t%s\n' "${gate_names[$i]}" "${gate_status[$i]}" "${gate_notes[$i]}" \
        >>"$summary_tsv"
    [[ ${gate_status[$i]} == PASS ]] || failed=1
done

printf '\n  matrix evidence: %s\n' "$provenance"
printf '%s\t%s\t%s\n' "matrix-evidence" "-" "$provenance" >>"$summary_tsv"
printf '  run directory:   %s\n' "$run_dir"
if ((with_optional_categories)); then
    printf '  optional categories: enabled (balloon, ivshmem, vsock, vhost-user-rng, vhost-user-scsi, vhost-user-snd, vhost-user-gpio, vhost-user-i2c, vhost-user-spi; per-gate verdicts above)\n'
fi

if [[ $tier == representative ]]; then
    if ((with_optional_categories)); then
        printf '\n  Representative platform tests include Linux BSP; all configured optional Linux category gates were enabled.\n'
    else
        printf '\n  Representative platform tests include Linux BSP; optional model variants were not swept.\n'
    fi
    printf '  Matrix counts are inventory only; this run does not redeem the full model matrix.\n'
elif [[ $tier != full ]]; then
    if ((with_optional_categories)); then
        printf '\n  NOTE: tier=%s enabled optional Linux category guest gates; per-gate verdicts show boot results.\n' "$tier"
        printf '  Gates not run this time:\n'
        [[ $tier == quick ]] && printf '        p3, linux-bsp, p4-dtb-compat\n'
        [[ $tier == no-boot ]] && printf '        linux-bsp, p4-dtb-compat\n'
        printf '        The optional category gates cover balloon, ivshmem, vsock, vhost-user-snd, vhost-user-gpio, vhost-user-i2c, and vhost-user-spi guest data paths.\n'
    else
        printf '\n  NOTE: tier=%s did not boot a guest. Gates not run this time:\n' "$tier"
        [[ $tier == quick ]] && printf '        p3, linux-bsp, p4-dtb-compat\n'
        [[ $tier == no-boot ]] && printf '        linux-bsp, p4-dtb-compat\n'
        printf '        A green summary here does not cover the guest data path.\n'
    fi
fi

printf '%s\n' '----------------------------------------------------------------'

if ((failed)); then
    printf 'Cangyao gates FAILED (%s).\n' "$run_dir" >&2
    exit 1
fi
printf 'Cangyao gates passed (QEMU-only; no board or silicon claim).\n'
}

main "$@"
