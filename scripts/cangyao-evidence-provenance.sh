#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Hash-bind one Cangyao evidence log to the QEMU binary associated with it.
#
# Why this exists: check-cangyao-verification-matrix.sh redeems maturity claims
# by finding a token inside a run log.  A bare log proves only that *some*
# binary once printed that token -- it says nothing about which source tree,
# which build, or even which machine.  A green light earned that way survives
# any later regression, because the log outlives the binary.
#
# So every log a gate is allowed to redeem against carries a sidecar naming:
#
#   qemu_sha256   the exact bytes that ran
#   qemu_git_*    where those bytes claim to come from, recorded not trusted
#   log_sha256    the log's own digest, so a fresh sidecar cannot be paired
#                 with a stale log (or the reverse)
#
# This sidecar detects later drift.  It is not a signed execution attestation
# and cannot authenticate evidence against the same local user.  A maturity
# pass additionally requires the top-level gate to have run the named producer
# successfully inside its private current-run directory.
#
# Writes <log-path>.provenance.  QEMU-only; records no board or silicon claim.
#
# Safety: the sidecar is written atomically (temp file + rename), the write is
# refused if the target path is a symlink or a directory, and the producer
# never clobbers an existing sidecar with different content.  The gate still
# re-hashes the log at read time, so a sidecar that has drifted from its log
# cannot bind anything.
set -euo pipefail

if (($# != 3)); then
    printf 'usage: %s <log-path> <qemu-binary> <producer>\n' "${0##*/}" >&2
    exit 2
fi

log=$1
qemu_bin=$2
producer=$3
producer_identity=${CANGYAO_EVIDENCE_IDENTITY:-}

case $producer in
check-cangyao-bsp-autoboot.sh)
    case $producer_identity in
    ''|bsp-autoboot|bsp-disk-root) ;;
    *)
        printf 'provenance: invalid BSP producer identity: %s\n' \
            "$producer_identity" >&2
        exit 1
        ;;
    esac
    ;;
check-cangyao-emmc-linux.sh)
    case $producer_identity in
    ''|emmc-linux-pci|emmc-linux-native) ;;
    *)
        printf 'provenance: invalid eMMC producer identity: %s\n' \
            "$producer_identity" >&2
        exit 1
        ;;
    esac
    ;;
check-cangyao-emmc-uboot.sh)
    [[ $producer_identity == emmc-uboot ]] || {
        printf 'provenance: U-Boot eMMC producer identity is required\n' >&2
        exit 1
    }
    ;;
check-cangyao-p3.sh|check-cangyao-p4.sh|\
check-cangyao-vhost-user-fs-linux.sh|check-cangyao-vsock-linux.sh|\
check-cangyao-vhost-user-rng-linux.sh|\
check-cangyao-vhost-user-scsi-linux.sh|\
check-cangyao-vhost-user-snd-linux.sh|\
check-cangyao-vhost-user-gpio-linux.sh|\
check-cangyao-vhost-user-i2c-linux.sh|\
check-cangyao-vhost-user-spi-linux.sh) ;;
check-cangyao-p4-profiles.sh)
    [[ -n ${CANGYAO_P4_PROFILE:-} && -n ${CANGYAO_P4_VARIANT:-} &&
       -n ${CANGYAO_P4_RUN_IDENTITY:-} ]] || {
        printf 'provenance: profile producer requires profile, variant, and run identity\n' >&2
        exit 1
    }
    ;;
*)
    printf 'provenance: untrusted producer: %s\n' "$producer" >&2
    exit 1
    ;;
esac

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
qemu_root=$(cd "$script_dir/.." && pwd)
producer_path=$script_dir/$producer

[[ -f $producer_path && ! -L $producer_path ]] || {
    printf 'provenance: producer script is missing or symlinked: %s\n' "$producer_path" >&2
    exit 1
}

[[ -f $log && ! -L $log && -s $log ]] || {
    printf 'provenance: log is missing, non-regular, symlinked, or empty: %s\n' "$log" >&2
    exit 1
}
[[ -f $qemu_bin && ! -L $qemu_bin && -x $qemu_bin ]] || {
    printf 'provenance: QEMU is missing, non-regular, symlinked, or not executable: %s\n' "$qemu_bin" >&2
    exit 1
}


machine_help=$("$qemu_bin" -machine help 2>/dev/null) || {
    printf 'provenance: executable does not provide QEMU machine help: %s\n' "$qemu_bin" >&2
    exit 1
}
grep -Eq '^cangyao-rv64([[:space:]]|$)' <<<"$machine_help" || {
    printf 'provenance: executable does not advertise cangyao-rv64: %s\n' "$qemu_bin" >&2
    exit 1
}

# Recorded, never asserted.  A dirty tree is a legitimate state to take
# evidence in; silently omitting the fact is what would not be.
git_head=$(git -C "$qemu_root" rev-parse HEAD 2>/dev/null || printf 'unknown')
if git -C "$qemu_root" diff --quiet HEAD -- 2>/dev/null; then
    git_dirty=no
else
    git_dirty=yes
fi

log_sha=$(sha256sum "$log" | cut -d' ' -f1)
provenance="$log.provenance"

# Refuse to follow or replace anything that is not a plain file.  A symlink at
# $provenance would redirect the write; a directory would silently produce a
# rename error far from the cause.
if [[ -e $provenance || -L $provenance ]] &&
   [[ ! -f $provenance || -L $provenance ]]; then
    printf 'provenance: refusing to write through non-regular path: %s\n' "$provenance" >&2
    exit 1
fi

umask 022
tmp=$(mktemp -- "${provenance}.tmp.XXXXXX") || {
    printf 'provenance: cannot create temporary sidecar: %s\n' "$provenance" >&2
    exit 1
}
trap 'rm -f "$tmp"' EXIT
{
    printf '# cangyao-evidence-provenance-v1\n'
    printf 'scope\thash-binding-only\n'
    printf 'producer\t%s\n' "$producer"
    if [[ -n $producer_identity ]]; then
        printf 'producer_identity\t%s\n' "$producer_identity"
    fi
    printf 'producer_path\t%s\n' "$producer_path"
    printf 'producer_sha256\t%s\n' "$(sha256sum "$producer_path" | cut -d' ' -f1)"
    printf 'generated_utc\t%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    printf 'qemu_path\t%s\n' "$qemu_bin"
    printf 'qemu_sha256\t%s\n' "$(sha256sum "$qemu_bin" | cut -d' ' -f1)"
    printf 'qemu_git_head\t%s\n' "$git_head"
    printf 'qemu_git_tracked_dirty\t%s\n' "$git_dirty"
    printf 'log_sha256\t%s\n' "$log_sha"
    if [[ $producer == check-cangyao-p4-profiles.sh ]]; then
        printf 'profile\t%s\n' "$CANGYAO_P4_PROFILE"
        printf 'variant\t%s\n' "$CANGYAO_P4_VARIANT"
        printf 'interrupt_mode\t%s\n' "${CANGYAO_P4_INTERRUPT_MODE:-normal}"
        printf 'run_identity\t%s\n' "$CANGYAO_P4_RUN_IDENTITY"
    fi
} >"$tmp"

if ln -- "$tmp" "$provenance" 2>/dev/null; then
    rm -f -- "$tmp"
elif [[ -f $provenance && ! -L $provenance ]] && cmp -s -- "$tmp" "$provenance"; then
    rm -f -- "$tmp"
else
    printf 'provenance: refusing to replace existing sidecar: %s\n' "$provenance" >&2
    exit 1
fi
trap - EXIT

printf 'provenance: %s\n' "$provenance"
