#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Negative controls for check-cangyao-verification-matrix.sh.
#
# Why this exists: the matrix gate is the only thing standing between "a model
# was described as verified" and "a model was verified".  A gate is worth
# exactly as much as the tampering it refuses, and the audit found it refusing
# less than advertised -- it exited 0 with a warning when handed no logs at all,
# accepted any historical log, matched tokens by bare substring, and tested the
# tier name with index() into a string so that "identity" passed as a tier.
#
# Each control below performs one specific forgery and asserts the gate rejects
# it.  A control that stops failing is itself a finding: it means the check it
# guards has been weakened or removed.
#
# Nothing here writes to the working tree; every artefact lives in a temporary
# directory that is removed on exit, including on failure.
#
# Usage: check-cangyao-matrix-negative-controls.sh [qemu-binary]
set -uo pipefail

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
repo_root=$(cd "$script_dir/.." && pwd)

qemu_bin=${1:-"$repo_root/build/qemu-system-riscv64"}
gate="$script_dir/check-cangyao-verification-matrix.sh"
transport="$script_dir/cangyao-runtime-transport.tsv"
datapath="$script_dir/cangyao-guest-datapath.tsv"

src_spi="$repo_root/.omo/evidence/cangyao-linux-port/spi-nor-jedec-readback.log"
src_boot="$repo_root/.omo/evidence/cangyao-linux-port/p4-runs/20260808T013142Z-991890/boot.log"
src_i2c=$(find "$repo_root/.omo/evidence/cangyao-vhost-user-i2c-linux" \
    -path '*/positive/serial.log' -type f -print 2>/dev/null | sort | tail -1)
src_gpio=$(find "$repo_root/.omo/evidence/cangyao-vhost-user-gpio-linux" \
    -path '*/positive/serial.log' -type f -print 2>/dev/null | sort | tail -1)
src_spi_user=$(find "$repo_root/.omo/evidence" -maxdepth 5 \
    -path '*/cangyao-vhost-user-spi-linux*/202*/positive/serial.log' \
    -type f -print 2>/dev/null | sort | tail -1)

for f in "$gate" "$transport" "$datapath" "$src_spi" "$src_boot" "$src_i2c" "$src_gpio" "$src_spi_user"; do
    [[ -r $f ]] || { printf 'negative controls: missing input: %s\n' "$f" >&2; exit 2; }
done
[[ -x $qemu_bin ]] ||
    { printf 'negative controls: not executable: %s\n' "$qemu_bin" >&2; exit 2; }

work=$(mktemp -d "${TMPDIR:-/tmp}/cangyao-matrix-nc.XXXXXX") || exit 2
trap 'rm -rf "$work"' EXIT INT TERM
sed 's/CANGYAO_GUEST_IO_DWC2_SHA256=0a0cc9065de1a2012f0bd7c61cbe65df70df34b8787c8fa26e79afcfb23c0184/CANGYAO_GUEST_IO_DWC2_SHA256=080acf35a507ac9849cfcba47dc2ad83e01b75663a516279c8b9d243b719643e/' \
    "$src_boot" >"$work/source-boot.log"
printf '%s\n' \
    'CANGYAO_GUEST_IO_EEPROM_BYTES=15' \
    'CANGYAO_GUEST_IO_CTUCAN_RX_BYTES=12' \
    'CANGYAO_GUEST_IO_PVT_COUNT=6' \
    'CANGYAO_GUEST_IO_GPU_OUTPUT_COUNT=7' \
    'CANGYAO_GUEST_IO_NVME_SHA256=5fe2da05580506bcea03c62f81743c1a43849b589275694402199142b7582954' \
    'CANGYAO_GUEST_IO_NVME_SIZE=16777216' \
    'CANGYAO_GUEST_IO_UFS_SHA256=4f0cac7c8a0be3dfcc6f141509f290078d6b9cf6845cf63ba066e7054d2fdcfa' \
    'CANGYAO_GUEST_IO_UFS_SIZE=16777216' \
    'CANGYAO_GUEST_IO_VSERIAL_RX_BYTES=21' \
    'CANGYAO_GUEST_IO_VSERIAL_TX_BYTES=21' \
    'CANGYAO_GUEST_IO_VSERIAL_TOTAL_BYTES=42' \
    'CANGYAO_GUEST_IO_LED_ON=1' \
    'CANGYAO_GUEST_IO_VRNG_BYTES=32' \
    'CANGYAO_GUEST_IO_TABLET_EVENT_COUNT=3' \
    'CANGYAO_GUEST_IO_TABLET_ABS_X=20000' \
    'CANGYAO_GUEST_IO_VSND_PCM_BYTES=192000' \
    'CANGYAO_GUEST_IO_VSND_IRQ_DELTA=14' \
    'CANGYAO_GUEST_IO_SPINOR_SIZE=8388608' \
    'CANGYAO_GUEST_IO_SPINOR_SHA256=a358abca4d1e4f76a13eaf287f026bb20a7282ca410ff18b51760b17e85b21d0' >>"$work/source-boot.log"
src_boot="$work/source-boot.log"

pass=0
fail=0

# Assert the gate REJECTS something.  Passing is the failure mode here.
reject()
{
    local name=$1
    shift
    local out rc

    out=$("$@" 2>&1)
    rc=$?
    if ((rc != 0)); then
        printf '  ok      %-42s rejected\n' "$name"
        pass=$((pass + 1))
    else
        printf '  FAILED  %-42s ACCEPTED (gate did not bite)\n' "$name"
        printf '%s\n' "$out" | sed 's/^/          | /' | tail -5
        fail=$((fail + 1))
    fi
}

accept()
{
    local name=$1
    shift
    local out rc

    out=$("$@" 2>&1)
    rc=$?
    if ((rc == 0)); then
        printf '  ok      %-42s accepted\n' "$name"
        pass=$((pass + 1))
    else
        printf '  FAILED  %-42s REJECTED (gate is over-strict)\n' "$name"
        printf '%s\n' "$out" | sed 's/^/          | /' | tail -5
        fail=$((fail + 1))
    fi
}

bind()
{
    case ${1##*/} in
    spi.log) producer=check-cangyao-p3.sh ;;
    boot.log) producer=check-cangyao-p4.sh ;;
    emmc.log) producer=check-cangyao-emmc-linux.sh ;;
    vfs.log) producer=check-cangyao-vhost-user-fs-linux.sh ;;
    vsock.log) producer=check-cangyao-vsock-linux.sh ;;
    rng.log) producer=check-cangyao-vhost-user-rng-linux.sh ;;
    scsi.log) producer=check-cangyao-vhost-user-scsi-linux.sh ;;
    snd.log) producer=check-cangyao-vhost-user-snd-linux.sh ;;
    i2c.log) producer=check-cangyao-vhost-user-i2c-linux.sh ;;
    gpio.log) producer=check-cangyao-vhost-user-gpio-linux.sh ;;
    spi-user.log) producer=check-cangyao-vhost-user-spi-linux.sh ;;
    *) return 2 ;;
    esac
    "$script_dir/cangyao-evidence-provenance.sh" "$1" "$qemu_bin" "$producer" >/dev/null
}

bind_profile()
{
    local log=$1 run_identity=$2 profile=$3 variant=$4 mode=$5

    env CANGYAO_P4_PROFILE="$profile" CANGYAO_P4_VARIANT="$variant" \
        CANGYAO_P4_INTERRUPT_MODE="$mode" CANGYAO_P4_RUN_IDENTITY="$run_identity" \
        "$script_dir/cangyao-evidence-provenance.sh" \
        "$log" "$qemu_bin" check-cangyao-p4-profiles.sh >/dev/null
}

printf 'Cangyao matrix negative controls\n'
printf 'gate:  %s\n' "$gate"
printf 'qemu:  %s\n\n' "$qemu_bin"

#
# Baseline: a complete, bound test fixture must pass, or every "rejected" below is
# meaningless -- a gate that refuses everything refuses nothing in particular.
#
mkdir -p "$work/honest"
cp -- "$src_spi" "$work/honest/spi.log"
cp -- "$src_boot" "$work/honest/boot.log"
printf '%s\n' \
    'CANGYAO_EMMC_LINUX=1' \
    'CANGYAO_EMMC_GUESTWRITE_SHA=647c998acfc15658fa9fba954c7aef2e22fb8f2aad3c21c213c162e541bc7624' \
    >"$work/honest/emmc.log"
printf '%s\n' \
    'CANGYAO_VHOST_USER_FS_LINUX=1' \
    'CANGYAO_VHOST_USER_FS_MOUNTED=1' \
    'CANGYAO_VHOST_USER_FS_HOST_SHA256=c657f6cfc22c69eb576067d800fe14fd847b66aed9a3f02c54565c2b619a822f' \
    'CANGYAO_VHOST_USER_FS_GUEST_SHA256=320b3c338e3addaf4222b8b03631e8f0aef5391795e2349fb3daafa975599ce0' \
    'CANGYAO_VHOST_USER_FS_READY=1' >"$work/honest/vfs.log"
printf '%s\n' \
    'CANGYAO_VSOCK_LINUX=1' \
    'CANGYAO_VSOCK_PAYLOAD_BYTES=21' \
    'CANGYAO_VSOCK_PROBE_STATUS=0' \
    'CANGYAO_VSOCK_READY=1' >"$work/honest/vsock.log"
printf '%s\n' \
    'CANGYAO_VHOST_USER_RNG_LINUX=1' \
    'CANGYAO_VHOST_USER_RNG_CURRENT=virtio_rng.0' \
    'CANGYAO_VHOST_USER_RNG_VIRTIO=virtio2' \
    'CANGYAO_VHOST_USER_RNG_DRIVER=virtio_rng' \
    'CANGYAO_VHOST_USER_RNG_BYTES=32' \
    'CANGYAO_VHOST_USER_RNG_NONZERO=1' \
    'CANGYAO_VHOST_USER_RNG_READY=1' >"$work/honest/rng.log"
printf '%s\n' \
    'CANGYAO_VHOST_USER_SCSI_LINUX=1' \
    'CANGYAO_VHOST_USER_SCSI_DISK=sda' \
    'CANGYAO_VHOST_USER_SCSI_BYTES=512' \
    'CANGYAO_VHOST_USER_SCSI_PAYLOAD=43414e4759414f2d534353492d4f4b21' \
    'CANGYAO_VHOST_USER_SCSI_READY=1' >"$work/honest/scsi.log"
printf '%s\n' \
    'CANGYAO_VHOST_USER_SND_LINUX=1' \
    'CANGYAO_VHOST_USER_SND_CARD=card0' \
    'CANGYAO_VHOST_USER_SND_PCM=/dev/snd/pcmC0D0p' \
    'CANGYAO_VHOST_USER_SND_PCI=0000:00:06.0' \
    'CANGYAO_VHOST_USER_SND_APLAY_STATUS=1' \
    'CANGYAO_VHOST_USER_SND_PLAYBACK=backend-null-no-period-event' \
    'CANGYAO_VHOST_USER_SND_SUBMITTED_BYTES=192000' \
    'CANGYAO_VHOST_USER_SND_BACKEND_BYTES=95984' \
    'CANGYAO_VHOST_USER_SND_READY=1' >"$work/honest/snd.log"
bind "$work/honest/spi.log"
bind "$work/honest/boot.log"
bind "$work/honest/emmc.log"
bind "$work/honest/vfs.log"
bind "$work/honest/vsock.log"
bind "$work/honest/rng.log"
bind "$work/honest/scsi.log"
bind "$work/honest/snd.log"
cp -- "$src_i2c" "$work/honest/i2c.log"
bind "$work/honest/i2c.log"
cp -- "$src_gpio" "$work/honest/gpio.log"
bind "$work/honest/gpio.log"
cp -- "$src_spi_user" "$work/honest/spi-user.log"
bind "$work/honest/spi-user.log"
profile_logs=
while IFS=$'\t' read -r run_identity profile variant _ _ mode _ _; do
    [[ $profile != baseline ]] || continue
    log="$work/honest/profile-$run_identity.log"
    if [[ $run_identity == external-9p ]]; then
        printf 'CANGYAO_GUEST_PROBE_PROFILE_%s_OK\r\n' "${profile^^}" >"$log"
    else
        printf 'CANGYAO_GUEST_PROBE_PROFILE_%s_OK\n' "${profile^^}" >"$log"
    fi
    awk -F '\t' -v run="$run_identity" \
        '$1 !~ /^#/ && NF == 5 && $3 == run { print $1 }' \
        "$script_dir/cangyao-p4-profiles.tsv" >>"$log"
    bind_profile "$log" "$run_identity" "$profile" "$variant" "$mode"
    profile_logs+="${profile_logs:+:}$log"
done < <(awk -F '\t' '$1 !~ /^#/ && NF == 8 { print }' \
    "$script_dir/cangyao-p4-profiles.tsv")
honest_logs="$work/honest/spi.log:$work/honest/boot.log:$work/honest/emmc.log:$work/honest/vfs.log:$work/honest/vsock.log:$work/honest/rng.log:$work/honest/scsi.log:$work/honest/snd.log:$work/honest/gpio.log:$work/honest/i2c.log:$work/honest/spi-user.log:$profile_logs"

accept "baseline: complete bound fixture" \
    env "CANGYAO_MATRIX_RUN_LOGS=$honest_logs" "CANGYAO_MATRIX_QEMU=$qemu_bin" "$gate" --test-fixture

awk '
    {
        output = $0
        if (!done && output ~ /^\|[[:space:]]*`guest_driver_datapath`[[:space:]]*\|/) {
            if (match(output, /\|[[:space:]]*[0-9]+[[:space:]]*\|/)) {
                field = substr(output, RSTART, RLENGTH)
                number = field
                gsub(/[^0-9]/, "", number)
                replacement = field
                sub(number, number - 1, replacement)
                output = substr(output, 1, RSTART - 1) replacement \
                    substr(output, RSTART + RLENGTH)
                done = 1
            }
        }
        print output
    }
    END { exit !done }
' "$repo_root/docs/cangyao-p3-evidence.md" >"$work/stale-maturity.md"
reject "stale documented maturity count" \
    env "CANGYAO_MATRIX_MATURITY_DOC=$work/stale-maturity.md" \
        "CANGYAO_MATRIX_QEMU=$qemu_bin" "$gate" --structure-only

mkdir -p "$work/wrong-profile-owner"
wrong_profile_logs=
while IFS=$'\t' read -r run_identity profile variant _ _ mode _ _; do
    [[ $profile != baseline ]] || continue
    source_log="$work/honest/profile-$run_identity.log"
    log="$work/wrong-profile-owner/profile-$run_identity.log"
    if [[ $run_identity == network-e1000-normal ]]; then
        sed '/^CANGYAO_P4_MODEL_E1000=1$/d' "$source_log" >"$log"
    else
        cp -- "$source_log" "$log"
    fi
    if [[ $run_identity == network-igb-normal ]]; then
        printf 'CANGYAO_P4_MODEL_E1000=1\n' >>"$log"
    fi
    bind_profile "$log" "$run_identity" "$profile" "$variant" "$mode"
    wrong_profile_logs+="${wrong_profile_logs:+:}$log"
done < <(awk -F '\t' '$1 !~ /^#/ && NF == 8 { print }' \
    "$script_dir/cangyao-p4-profiles.tsv")
reject "claim token emitted by the wrong profile run" \
    env "CANGYAO_MATRIX_RUN_LOGS=$work/honest/spi.log:$work/honest/boot.log:$wrong_profile_logs" \
        "CANGYAO_MATRIX_QEMU=$qemu_bin" "$gate" --test-fixture

mkdir -p "$work/crlf-profile-fail"
crlf_fail_profile_logs=
while IFS=$'\t' read -r run_identity profile variant _ _ mode _ _; do
    [[ $profile != baseline ]] || continue
    source_log="$work/honest/profile-$run_identity.log"
    log="$work/crlf-profile-fail/profile-$run_identity.log"
    cp -- "$source_log" "$log"
    if [[ $run_identity == external-9p ]]; then
        printf 'CANGYAO_GUEST_PROBE_PROFILE_EXTERNAL_FAIL\r\n' >>"$log"
    fi
    bind_profile "$log" "$run_identity" "$profile" "$variant" "$mode"
    crlf_fail_profile_logs+="${crlf_fail_profile_logs:+:}$log"
done < <(awk -F '\t' '$1 !~ /^#/ && NF == 8 { print }' \
    "$script_dir/cangyao-p4-profiles.tsv")
reject "CRLF profile failure sentinel" \
    env "CANGYAO_MATRIX_RUN_LOGS=$work/honest/spi.log:$work/honest/boot.log:$crlf_fail_profile_logs" \
        "CANGYAO_MATRIX_QEMU=$qemu_bin" "$gate" --test-fixture

#
# 1. Missing evidence must be a failure, not a warning.
#
reject "no run logs at all" \
    env "CANGYAO_MATRIX_RUN_LOGS=" "CANGYAO_MATRIX_QEMU=$qemu_bin" "$gate" --test-fixture

#
# 2-4. Binding.  A log is evidence about one binary and one byte sequence.
#
mkdir -p "$work/unbound"
cp -- "$src_spi" "$work/unbound/spi.log"
cp -- "$src_boot" "$work/unbound/boot.log"
reject "log with no provenance sidecar" \
    env "CANGYAO_MATRIX_RUN_LOGS=$work/unbound/spi.log:$work/unbound/boot.log" \
        "CANGYAO_MATRIX_QEMU=$qemu_bin" "$gate" --test-fixture

mkdir -p "$work/tampered"
cp -- "$src_spi" "$work/tampered/spi.log"
cp -- "$src_boot" "$work/tampered/boot.log"
bind "$work/tampered/spi.log"
bind "$work/tampered/boot.log"
printf '# CANGYAO_QTEST_SPIFLASH_FORGED_RDID=deadbeefcafe\n' >>"$work/tampered/spi.log"
reject "log edited after it was bound" \
    env "CANGYAO_MATRIX_RUN_LOGS=$work/tampered/spi.log:$work/tampered/boot.log" \
        "CANGYAO_MATRIX_QEMU=$qemu_bin" "$gate" --test-fixture

# A different binary under test: the log is internally consistent and honest,
# it simply does not describe the QEMU being gated.  This is the historical-log
# case the audit flagged, and it is the whole point of binding.
cp -- "$qemu_bin" "$work/other-qemu"
printf '\n# not the binary the logs came from\n' >>"$work/other-qemu"
chmod +x "$work/other-qemu"
reject "logs from a different QEMU binary" \
    env "CANGYAO_MATRIX_RUN_LOGS=$honest_logs" "CANGYAO_MATRIX_QEMU=$work/other-qemu" "$gate" --test-fixture

printf 'CANGYAO_GUEST_PROBE_PASS\n' >"$work/fabricated.log"
reject "arbitrary executable cannot bind evidence" \
    "$script_dir/cangyao-evidence-provenance.sh" \
        "$work/fabricated.log" /usr/bin/true check-cangyao-p4.sh

mkdir -p "$work/detached-fabrication"
{
    printf 'ok 1 /riscv64/machine/cangyao-rv64/p3_spi_nor_jedec_readback\n'
    awk -F '\t' '!/^#/ && ++row > 1 { print $4 }' "$transport"
} >"$work/detached-fabrication/spi.log"
{
    printf 'CANGYAO_GUEST_PROBE_PASS\n'
    awk -F '\t' '!/^#/ && ++row > 1 { print $4 }' "$datapath"
} >"$work/detached-fabrication/boot.log"
bind "$work/detached-fabrication/spi.log"
bind "$work/detached-fabrication/boot.log"
reject "detached fabricated logs are not execution evidence" \
    env "CANGYAO_MATRIX_RUN_LOGS=$work/detached-fabrication/spi.log:$work/detached-fabrication/boot.log" \
        "CANGYAO_MATRIX_QEMU=$qemu_bin" "$gate"

reject "bootargs cannot inject evidence tokens" \
    env 'CANGYAO_BOOTARGS=console=ttyS0 CANGYAO_GUEST_PROBE_PASS' \
        "$script_dir/check-cangyao-p4.sh" "$qemu_bin"

mkdir -p "$work/value-fail-sentinel"
cp -- "$src_spi" "$work/value-fail-sentinel/spi.log"
cp -- "$src_boot" "$work/value-fail-sentinel/boot.log"
printf 'CANGYAO_GUEST_PROBE_FAIL=1\n' >>"$work/value-fail-sentinel/boot.log"
bind "$work/value-fail-sentinel/spi.log"
bind "$work/value-fail-sentinel/boot.log"
reject "value-bearing guest failure sentinel" \
    env "CANGYAO_MATRIX_RUN_LOGS=$work/value-fail-sentinel/spi.log:$work/value-fail-sentinel/boot.log:$profile_logs" \
        "CANGYAO_MATRIX_QEMU=$qemu_bin" "$gate" --test-fixture

#
# 5-8. Redemption: the value has to mean what the proof_kind says it means.
#
# forge <name> <sed-expression> [boot|spi]  -- tamper with one of the two logs,
# leave the other honest, bind both, and require the gate to notice.
forge()
{
    local name=$1 sed_expr=$2 target=${3:-boot}
    local dir="$work/$name" src

    mkdir -p "$dir"
    if [[ $target == spi ]]; then
        cp -- "$src_boot" "$dir/boot.log"
        src=$src_spi
        sed "$sed_expr" "$src_spi" >"$dir/spi.log"
    else
        cp -- "$src_spi" "$dir/spi.log"
        src=$src_boot
        sed "$sed_expr" "$src_boot" >"$dir/boot.log"
    fi
    cmp -s "$src" "$dir/$target.log" &&
        { printf '  FAILED  %-42s forgery changed nothing\n' "$name"; fail=$((fail + 1)); return; }
    bind "$dir/spi.log"
    bind "$dir/boot.log"
    reject "$name" \
        env "CANGYAO_MATRIX_RUN_LOGS=$dir/spi.log:$dir/boot.log:$profile_logs" \
            "CANGYAO_MATRIX_QEMU=$qemu_bin" "$gate" --test-fixture
}

# payload_bytes claims bytes MOVED.  A zero delta is the exact reading a broken
# data path produces, and the old substring search redeemed it.
forge zero-byte-delta 's/CANGYAO_GUEST_IO_E1000E_BYTES_DELTA=[0-9]*/CANGYAO_GUEST_IO_E1000E_BYTES_DELTA=0/'
forge zero-irq-delta  's/CANGYAO_GUEST_IO_XHCI2_IRQ_DELTA=[0-9]*/CANGYAO_GUEST_IO_XHCI2_IRQ_DELTA=0/'
# An empty value is what a shell prints when the command that should have
# produced the checksum failed.
forge empty-checksum  's/CANGYAO_GUEST_IO_AHCI_SHA256=[0-9a-f]*/CANGYAO_GUEST_IO_AHCI_SHA256=/'
forge truncated-checksum 's/\(CANGYAO_GUEST_IO_VBLK_SHA256=[0-9a-f]\{16\}\)[0-9a-f]*/\1/'
# The declared token names an exact value; a different one is a different fact.
forge wrong-exact-value 's/CANGYAO_GUEST_IO_VRNG_NONZERO=1/CANGYAO_GUEST_IO_VRNG_NONZERO=0/'
# Left-boundary anchoring: a token must not be redeemed by the tail of a
# longer identifier that merely ends with it.  Prepending a letter turns the
# declared token into the tail of "XCANGYAO_..."; only an anchored match can
# tell them apart.
forge prefixed-token 's/CANGYAO_GUEST_IO_DWC2_SHA256=/XCANGYAO_GUEST_IO_DWC2_SHA256=/'
# A per-part RDID that the model never answered.  The trailing character also
# checks the right-hand boundary: the declared token is a strict prefix of what
# the log now says, and a prefix match would wrongly redeem it.
forge forged-rdid \
    's/CANGYAO_QTEST_SPIFLASH_160S33B_RDID=898911000000/CANGYAO_QTEST_SPIFLASH_160S33B_RDID=8989110000009/' \
    spi
# An all-zero id is what an absent part answers; the SSI-absent qtest exists
# precisely because zeroes must never count as an identity.
forge zero-rdid \
    's/CANGYAO_QTEST_SPIFLASH_160S33B_RDID=898911000000/CANGYAO_QTEST_SPIFLASH_160S33B_RDID=000000000000/' \
    spi
# A datapath delta that a real run never produced.
forge wrong-delta-value \
    's/CANGYAO_GUEST_IO_VNET_BYTES_DELTA=[0-9][0-9]*/CANGYAO_GUEST_IO_VNET_BYTES_DELTA=0/'

#
# 9-14. Input hygiene of the claim matrices.
#
tamper_transport()
{
    local name=$1
    shift
    local dir="$work/$name"

    mkdir -p "$dir"
    "$@" >"$dir/transport.tsv"
    reject "$name" \
        env "CANGYAO_MATRIX_RUN_LOGS=$honest_logs" "CANGYAO_MATRIX_QEMU=$qemu_bin" \
            "CANGYAO_MATRIX_TRANSPORT=$dir/transport.tsv" "$gate" --test-fixture
}

transport_src="$script_dir/cangyao-runtime-transport.tsv"
datapath_src="$script_dir/cangyao-guest-datapath.tsv"

# Same model declared twice: which row is the claim?
tamper_transport duplicate-model \
    awk 'BEGIN{FS=OFS="\t"} {print} /^160s33b\t/ && !d++ {print}' "$transport_src"
# A short row shifts the token into a column nobody reads.
tamper_transport short-row \
    awk 'BEGIN{FS=OFS="\t"} /^160s33b\t/ {print $1, $2, $3; next} {print}' "$transport_src"
# One log line redeeming two models.
tamper_transport aliased-token \
    awk 'BEGIN{FS=OFS="\t"} /^320s33b\t/ {$4 = "CANGYAO_QTEST_SPIFLASH_160S33B_RDID=898911000000"} {print}' "$transport_src"
# A token that is not a token.
tamper_transport freeform-token \
    awk 'BEGIN{FS=OFS="\t"} /^160s33b\t/ {$4 = "the part answered correctly"} {print}' "$transport_src"
# The empty-token forgery the audit flagged: a claim that declares no value
# describes no fact and must not be redeemable by whatever the log happens to
# contain.  (The archived log genuinely contains this token with a value.)
tamper_transport empty-value-token \
    awk 'BEGIN{FS=OFS="\t"} /^160s33b\t/ {$4 = "CANGYAO_QTEST_SPIFLASH_160S33B_RDID="} {print}' "$transport_src"
tamper_transport unknown-harness \
    awk 'BEGIN{FS=OFS="\t"} /^160s33b\t/ {$2 = "p3_typo"} {print}' "$transport_src"
tamper_transport datapath-proof-in-transport \
    awk 'BEGIN{FS=OFS="\t"} /^160s33b\t/ {$3 = "payload_checksum"} {print}' "$transport_src"

tamper_datapath()
{
    local name=$1
    shift
    local dir="$work/$name"

    mkdir -p "$dir"
    "$@" >"$dir/datapath.tsv"
    reject "$name" \
        env "CANGYAO_MATRIX_RUN_LOGS=$honest_logs" "CANGYAO_MATRIX_QEMU=$qemu_bin" \
            "CANGYAO_MATRIX_DATAPATH=$dir/datapath.tsv" "$gate" --test-fixture
}

# register_payload records a machine register read; free text is not one.
tamper_datapath freeform-register-payload \
    awk 'BEGIN{FS=OFS="\t"} /^i2c-ddc\t/ {$4 = "CANGYAO_GUEST_IO_I2C3_EDID_HEADER=read-ok"} {print}' "$datapath_src"
tamper_datapath qtest-harness-in-datapath \
    awk 'BEGIN{FS=OFS="\t"} /^i2c-ddc\t/ {$2 = "p3-qtest"} {print}' "$datapath_src"

#
# 13. Freshness: promoting a model by hand-editing the committed matrix.
#
mkdir -p "$work/handedit"
awk 'BEGIN{FS=OFS="\t"} /^160s33b\t/ {$3 = "guest_driver_datapath"} {print}' \
    "$repo_root/docs/cangyao-verification-matrix.tsv" >"$work/handedit/matrix.tsv"
reject "tier raised by hand-editing the matrix" \
    env "CANGYAO_MATRIX=$work/handedit/matrix.tsv" \
        "CANGYAO_MATRIX_RUN_LOGS=$honest_logs" "CANGYAO_MATRIX_QEMU=$qemu_bin" "$gate" --test-fixture

#
# 14. --structure-only must be unmistakable.  It is allowed to exit 0; it is
#     not allowed to read as a pass.
#
so_out=$("$gate" --structure-only 2>&1)
if [[ $so_out == *"STRUCTURE ONLY (not a pass)"* && $so_out == *"NOT redeemed and NOT bound"* ]]; then
    printf '  ok      %-42s labels itself as not a pass\n' "structure-only output"
    pass=$((pass + 1))
else
    printf '  FAILED  %-42s did not label itself\n' "structure-only output"
    fail=$((fail + 1))
fi

printf '\n%d controls passed, %d failed\n' "$pass" "$fail"
if ((fail)); then
    printf '%s%s\n' \
        'Cangyao matrix negative controls FAILED: one or more controls did not ' \
        'behave as required.' >&2
    exit 1
fi
printf 'Cangyao matrix negative controls passed (QEMU-only; no board or silicon claim).\n'
