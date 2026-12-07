#!/usr/bin/env bash
#
# Gate the Cangyao verification matrix.  QEMU-only; no board or silicon claim.
#
# Five independent checks:
#
#   1. Freshness     -- the committed matrix must equal a fresh regeneration, so
#      it cannot drift from the catalog and evidence matrices it derives from.
#   2. Input hygiene -- the token-bearing matrices must have the right shape:
#      exact field count, no duplicate model, no duplicate or aliasing token.
#   3. Structure     -- every catalog record carries exactly one known tier, and
#      the orthogonal tiers line up with their catalog status.
#   4. Binding       -- every run log offered for redemption must hash-bind the
#      QEMU binary under test and come from the current successful full gate.
#   5. Redeemability -- every guest_driver_datapath claim, and every
#      boot-derived qemu_transport claim, must be redeemed by its declared
#      token appearing in such a log, with a value its proof_kind accepts.
#
# Checks 4 and 5 need run logs from the current top-level full gate.  The gate
# supplies both CANGYAO_MATRIX_RUN_LOGS and --gate-run-dir; arbitrary detached
# logs are intentionally not accepted as execution evidence.  A provenance
# sidecar is a hash/drift binding, not a signature against the local user.
# Running with no logs is a FAILURE, not a warning: a gate that goes green on
# the half of itself that cannot fail is not a gate.
# Pass --structure-only to deliberately run checks 1-3 alone; it says so in
# every line of its output and must never be used to declare the matrix passed.
set -euo pipefail

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
repo_root=$(cd "$script_dir/.." && pwd)

structure_only=0
test_fixture=0
gate_run_dir=
while (($#)); do
    case $1 in
    --structure-only) structure_only=1; shift ;;
    --test-fixture) test_fixture=1; shift ;;
    --gate-run-dir)
        (($# >= 2)) || { printf 'missing argument for --gate-run-dir\n' >&2; exit 2; }
        gate_run_dir=$2; shift 2 ;;
    -h|--help)
        sed -n '2,25p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
        exit 0 ;;
    *) printf 'unknown option: %s\n' "$1" >&2; exit 2 ;;
    esac
done

((structure_only + test_fixture + (${#gate_run_dir} > 0) <= 1)) || {
    printf 'choose exactly one of --structure-only, --test-fixture, or --gate-run-dir\n' >&2
    exit 2
}
if ((!structure_only && !test_fixture)) && [[ -z $gate_run_dir ]]; then
    printf 'full redemption is only available through --gate-run-dir\n' >&2
    exit 2
fi

matrix=${CANGYAO_MATRIX:-"$repo_root/docs/cangyao-verification-matrix.tsv"}
catalog=${CANGYAO_MATRIX_CATALOG:-"$script_dir/cangyao-model-catalog.tsv"}
datapath=${CANGYAO_MATRIX_DATAPATH:-"$script_dir/cangyao-guest-datapath.tsv"}
transport=${CANGYAO_MATRIX_TRANSPORT:-"$script_dir/cangyao-runtime-transport.tsv"}
profiles=${CANGYAO_MATRIX_PROFILES:-"$script_dir/cangyao-p4-profiles.tsv"}
maturity_doc=${CANGYAO_MATRIX_MATURITY_DOC:-"$repo_root/docs/cangyao-p3-evidence.md"}
run_logs=${CANGYAO_MATRIX_RUN_LOGS:-}
qemu_bin=${CANGYAO_MATRIX_QEMU:-"$repo_root/build/qemu-system-riscv64"}

fail()
{
    printf 'Cangyao verification-matrix check failed: %s\n' "$*" >&2
    exit 1
}

[[ -r $matrix ]] || fail "matrix not found: $matrix (run generate-cangyao-verification-matrix.sh)"

# --- 1. freshness -----------------------------------------------------------
#
# Regenerate through the SAME inputs this run was configured with.  Passing
# them explicitly is what makes the CANGYAO_MATRIX_* overrides usable: with the
# generator left on its own defaults, any run that overrides an input matrix
# would fail here as "stale" before the redeemability check could ever see it,
# which is precisely how a negative control gets silently defeated.
fresh=$(mktemp "${TMPDIR:-/tmp}/cangyao-matrix.XXXXXX")
claims_file=$(mktemp "${TMPDIR:-/tmp}/cangyao-claims.XXXXXX")
snapshot_dir=$(mktemp -d "${TMPDIR:-/tmp}/cangyao-matrix-logs.XXXXXX")
redeemed_file=$(mktemp "${TMPDIR:-/tmp}/cangyao-redeemed.XXXXXX")
trap 'rm -f "$fresh" "$claims_file" "$redeemed_file"; rm -rf "$snapshot_dir"' EXIT
"$script_dir/generate-cangyao-verification-matrix.sh" \
    "$catalog" \
    "$script_dir/cangyao-spi-nor-jedec.tsv" \
    "$script_dir/cangyao-pci-catalog.tsv" \
    "$script_dir/cangyao-external-gate.tsv" \
    "$script_dir/cangyao-qtest-evidence.tsv" \
    "$datapath" \
    "$script_dir/cangyao-qtest-assertion.tsv" \
    "$transport" >"$fresh" 2>/dev/null ||
    fail "matrix generator errored"
cmp -s "$fresh" "$matrix" ||
    fail "matrix is stale; regenerate with generate-cangyao-verification-matrix.sh"

[[ -r $maturity_doc ]] || fail "maturity document not found: $maturity_doc"
for tier in qemu_admission qemu_identity qemu_transport \
            guest_driver_datapath external_fixture_required not_applicable; do
    matrix_count=$(awk -F '\t' -v tier="$tier" \
        '!/^#/ && ++row > 1 && $3 == tier { count++ } END { print count + 0 }' \
        "$matrix")
    documented_count=$(awk -F '|' -v tier="$tier" '
        /^## 证据分级/ { evidence_table = 1; next }
        evidence_table && /^##/ { exit }
        !evidence_table { next }
        {
            name = $2
            count = $3
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", name)
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", count)
            if (name == "`" tier "`") print count
        }
    ' "$maturity_doc")
    [[ $documented_count =~ ^[0-9]+$ && $documented_count == "$matrix_count" ]] ||
        fail "maturity document count for $tier is stale (document=${documented_count:-missing}, matrix=$matrix_count)"
done
matrix_backlog=$(awk -F '\t' '
    !/^#/ && ++row > 1 && $2 == "runtime_optional" &&
        $3 != "guest_driver_datapath" { count++ }
    END { print count + 0 }
' "$matrix")
documented_backlog=$(sed -n \
    's/.*当前为 \*\*\([0-9][0-9]*\)\*\*.*/\1/p' "$maturity_doc")
[[ $documented_backlog =~ ^[0-9]+$ &&
   $documented_backlog == "$matrix_backlog" ]] ||
    fail "maturity document backlog is stale (document=${documented_backlog:-missing}, matrix=$matrix_backlog)"

# --- 2. input hygiene of the token-bearing matrices -------------------------
#
# These two files are the only places a maturity claim can be declared, so a
# malformed row here is worth more than a malformed row anywhere else.  A short
# row silently shifts a token into the wrong column; a duplicated token lets one
# log line redeem two models at once.
check_claim_matrix()
{
    local file=$1 label=$2 domain=$3

    LC_ALL=C awk -F'\t' -v label="$label" -v domain="$domain" '
    function bad(msg) {
        printf("Cangyao verification-matrix check failed: %s: %s\n", label, msg) > "/dev/stderr"
        exit 1
    }
    /^#/ { next }
    !hdr++ {
        if (NF != 4 || $1 != "model" || $2 != "harness" ||
            $3 != "proof_kind" || $4 != "evidence_token")
            bad("unexpected header row: " $0)
        next
    }
    {
        if (NF != 4) bad("line " NR " has " NF " fields, want 4")
        if ($1 == "" || $2 == "" || $3 == "" || $4 == "")
            bad("line " NR " has an empty field")
        if (domain == "datapath") {
            if ($2 !~ /^(p4|p4-io|emmc-linux|vhost-user-fs-linux|vhost-user-vsock-linux|vhost-user-rng-linux|vhost-user-scsi-linux|vhost-user-snd-linux|vhost-user-gpio-linux|vhost-user-i2c-linux|vhost-user-spi-linux|p4-profile:[a-z0-9-]+)$/)
                bad("harness is not valid for datapath claims: " $2)
            if ($3 !~ /^(payload_checksum|payload_bytes|irq_delta|register_payload)$/)
                bad("proof_kind is not valid for datapath claims: " $3)
        } else if (domain == "transport") {
            if ($2 !~ /^(p3-qtest|p4|p4-io)$/)
                bad("harness is not valid for transport claims: " $2)
            if ($3 !~ /^(bus_identity|jedec_rdid)$/)
                bad("proof_kind is not valid for transport claims: " $3)
        } else {
            bad("unknown claim domain: " domain)
        }
        if (seen[$1]++) bad("duplicate model: " $1)
        if ($4 !~ /^CANGYAO_[A-Z0-9_]+=/)
            bad("token is not in CANGYAO_NAME=value form: " $4)
        name = $4; sub(/=.*$/, "", name)
        value = $4; sub(/^[^=]*=/, "", value)
        if (value == "") bad("token declares no value: " $4 " -- every claim must name a value or predicate")
        # register_payload is a machine register read, so its value must be
        # numeric or hex.  The I2C EDID token is a concatenation of 0x.. bytes
        # ("0x00 0xff 0xff ..." run together), so strip 0x prefixes before
        # asking whether only hex digits remain; "read-ok" is not a register
        # value and must not pass.
        if ($3 == "register_payload") {
            bare = value; gsub(/0[xX]/, "", bare)
            if (bare !~ /^[0-9a-fA-F]+$/)
                bad("register_payload token value is not numeric/hex: " $4)
        }
        if (value == "positive" && $3 !~ /^(payload_bytes|irq_delta)$/)
            bad("positive predicate is only valid for payload_bytes or irq_delta: " $4)
        # Two models sharing a token NAME would both be redeemed by one line,
        # whichever of them actually emitted it.
        if (name in owner) bad("token name " name " claimed by both " owner[name] " and " $1)
        owner[name] = $1
        printf("%s\t%s\t%s\t%s\n", $1, $3, $4, $2)
        n++
    }
    END { if (n == 0) bad("declares no rows") }
    ' "$file" || exit 1
}

: >"$claims_file"
check_claim_matrix "$datapath" "guest-datapath matrix" datapath >>"$claims_file"
check_claim_matrix "$transport" "runtime-transport matrix" transport >>"$claims_file"

# Token names must also be unique ACROSS the two files, for the same reason.
dup_across=$(LC_ALL=C awk -F'\t' '{ n = $3; sub(/=.*$/, "", n); print n }' "$claims_file" |
    sort | uniq -d)
[[ -z $dup_across ]] ||
    fail "token name(s) declared in both claim matrices: $(printf '%s ' "$dup_across")"

claim_count=$(wc -l <"$claims_file")

# --- 3. structure -----------------------------------------------------------
LC_ALL=C awk -F'\t' '
function fail(msg) {
    printf("Cangyao verification-matrix check failed: %s\n", msg) > "/dev/stderr"
    exit 1
}
BEGIN {
    # Exact set membership.  The old index()-into-a-string test accepted any
    # substring, so "identity", "qemu_ident" and "" all passed as tiers.
    split("qemu_admission qemu_identity qemu_transport guest_driver_datapath external_fixture_required not_applicable", v, " ")
    for (i in v) valid[v[i]] = 1
}
/^#/ { next }
!hdr[FILENAME]++ { next }
FILENAME == catalog {
    if ($1 == "") fail("catalog line " FNR " has an empty device name")
    if ($1 in cat_status) fail("duplicate catalog record: " $1)
    cat_status[$1] = $2; cat_n++; next
}
{
    if (NF != 5) fail("matrix line " FNR " has " NF " fields, want 5")
    name = $1; status = $2; tier = $3; basis = $4; proof = $5
    if (!(tier in valid)) fail("unknown tier for " name ": " tier)
    if (!(name in cat_status)) fail("matrix row absent from catalog: " name)
    if (cat_status[name] != status) fail("status mismatch for " name)
    if (basis == "" || proof == "") fail("empty basis/proof for " name)

    # Orthogonal tiers must agree with catalog status.  An external dependency
    # may instead carry bound guest datapath evidence from a self-provisioned fixture.
    if ((tier == "not_applicable") != (status == "not_applicable"))
        fail("not_applicable tier/status disagree for " name)
    if (tier == "external_fixture_required" && status != "external_dependency")
        fail("external tier requires external_dependency status for " name)
    if (status == "external_dependency" &&
        tier != "external_fixture_required" && tier != "guest_driver_datapath")
        fail("external dependency lacks fixture or datapath tier for " name)

    if (seen[name]++) fail("duplicate matrix row: " name)
    n++
}
END {
    if (n != cat_n) fail("matrix covers " n " records but catalog has " cat_n)
    printf("matrix structure: %d records, one tier each\n", n)
}
' catalog="$catalog" "$catalog" "$matrix" || exit 1

# --- 4. tier sets must equal the declared claim sets ------------------------
#
# The token-bearing qemu_transport rows are picked out by matching the matrix's
# own proof column against the declared tokens rather than by any naming
# convention in evidence_basis, so renaming a harness cannot quietly drop a
# model out of the redeemability check.  qemu_transport is not a single-origin
# tier: a model also reaches it through an assertion-bearing qtest fixture,
# whose evidence is a fixture path, not a token.
matrix_dp=$(LC_ALL=C awk -F'\t' '!/^#/ && ++r > 1 && $3 == "guest_driver_datapath" { print $1 }' "$matrix" | sort)
declared_dp=$(LC_ALL=C awk -F'\t' '!/^#/ && ++r > 1 && $1 != "" { print $1 }' "$datapath" | sort)
[[ $matrix_dp == "$declared_dp" ]] ||
    fail "datapath tier set does not match the declared datapath matrix"

matrix_rt=$(LC_ALL=C awk -F'\t' -v transport="$transport" '
    FILENAME == transport { if (!/^#/ && ++r > 1 && $1 != "") token[$4] = 1; next }
    !/^#/ && ++m > 1 && $3 == "qemu_transport" && ($5 in token) { print $1 }
' "$transport" "$matrix" | sort)
declared_rt=$(LC_ALL=C awk -F'\t' '!/^#/ && ++r > 1 && $1 != "" { print $1 }' "$transport" | sort)
[[ $matrix_rt == "$declared_rt" ]] ||
    fail "token-bearing qemu_transport set does not match the declared transport matrix"

if ((structure_only)); then
    printf 'STRUCTURE-ONLY: %d token-bearing claims were NOT redeemed and NOT bound.\n' \
        "$claim_count"
    printf 'STRUCTURE-ONLY: this run makes no statement about guest_driver_datapath\n'
    printf 'STRUCTURE-ONLY: or boot-derived qemu_transport.  It is not a matrix pass.\n'
else
    [[ -n $run_logs ]] ||
        fail "no run logs; set CANGYAO_MATRIX_RUN_LOGS=a.log:b.log ($claim_count token-bearing claims would go unredeemed)"

    if ((!test_fixture)); then
        [[ -d $gate_run_dir && ! -L $gate_run_dir ]] ||
            fail "gate run directory is missing, symlinked, or not a directory: $gate_run_dir"
        gate_run_dir=$(realpath -e -- "$gate_run_dir")
        [[ $(stat -c %a -- "$gate_run_dir") == 700 ]] ||
            fail "gate run directory must have mode 0700: $gate_run_dir"
    fi

    # --- 4b. binding --------------------------------------------------------
    #
    # A log is only evidence about the binary that wrote it.  Without this, the
    # strongest gate in the tree can be satisfied by a log from any past build,
    # which means it can never catch a regression.
    [[ -x $qemu_bin ]] ||
        fail "QEMU binary under test is not executable: $qemu_bin (set CANGYAO_MATRIX_QEMU)"
    qemu_sha=$(sha256sum "$qemu_bin" | cut -d' ' -f1)

    IFS=':' read -ra log_files <<<"$run_logs"
    snapshot_logs=()
    p3_logs=0
    p4_logs=0
    emmc_logs=0
    vhost_user_fs_logs=0
    vhost_user_vsock_logs=0
    vhost_user_rng_logs=0
    vhost_user_scsi_logs=0
    vhost_user_snd_logs=0
    vhost_user_gpio_logs=0
    vhost_user_i2c_logs=0
    vhost_user_spi_logs=0
    profile_logs=0
    emmc_claims=$(awk -F '\t' '$1 !~ /^#/ && NF == 4 && $2 == "emmc-linux" { count++ }
        END { print count + 0 }' "$datapath")
    profile_claims=$(awk -F '\t' '$1 !~ /^#/ && NF == 4 && $2 ~ /^p4-profile:/ { count++ }
        END { print count + 0 }' "$datapath")
    declare -A expected_profile_runs=() expected_profile_names=()
    declare -A expected_profile_variants=() expected_profile_modes=() seen_profile_runs=()
    if ((profile_claims > 0)); then
        [[ -f $profiles && ! -L $profiles ]] ||
            fail "profile ledger is missing or not a regular file: $profiles"
        while IFS=$'\t' read -r run_identity profile_name profile_variant _ _ profile_mode _ _; do
            [[ $profile_name != baseline ]] || continue
            expected_profile_runs[$run_identity]=1
            expected_profile_names[$run_identity]=$profile_name
            expected_profile_variants[$run_identity]=$profile_variant
            expected_profile_modes[$run_identity]=$profile_mode
        done < <(awk -F '\t' '$1 !~ /^#/ && NF == 8 { print }' "$profiles")
        ((${#expected_profile_runs[@]} == 16)) ||
            fail "profile ledger must declare exactly 16 non-baseline runs"
    fi
    for i in "${!log_files[@]}"; do
        log=${log_files[$i]}
        [[ -f $log && ! -L $log && -r $log ]] ||
            fail "run log is missing, non-regular, symlinked, or unreadable: $log"
        prov="$log.provenance"
        [[ -f $prov && ! -L $prov && -r $prov ]] ||
            fail "run log is unbound (no $prov); regenerate it with the gate that produces it"
        if ((!test_fixture)); then
            resolved_log=$(realpath -e -- "$log")
            resolved_prov=$(realpath -e -- "$prov")
            [[ $resolved_log == "$gate_run_dir"/* &&
               $resolved_prov == "$gate_run_dir"/* ]] ||
                fail "run log is outside the current gate run directory: $log"
        fi
        log_snapshot="$snapshot_dir/log.$i"
        prov_snapshot="$snapshot_dir/provenance.$i"
        cp -- "$log" "$log_snapshot" || fail "cannot snapshot run log: $log"
        cp -- "$prov" "$prov_snapshot" || fail "cannot snapshot provenance: $prov"
        snapshot_logs+=("$log_snapshot")
        [[ $(head -n1 "$prov_snapshot") == "# cangyao-evidence-provenance-v1" ]] ||
            fail "unrecognised provenance format: $prov"
        [[ $(LC_ALL=C awk -F'\t' '$1 == "scope" { print $2 }' "$prov_snapshot") == \
           hash-binding-only ]] ||
            fail "provenance sidecar does not declare hash-binding-only scope: $prov"

        declared_log=$(LC_ALL=C awk -F'\t' '$1 == "log_sha256" { print $2 }' "$prov_snapshot")
        actual_log=$(sha256sum "$log_snapshot" | cut -d' ' -f1)
        [[ $declared_log == "$actual_log" ]] ||
            fail "run log does not match its own provenance: $log"

        declared_qemu=$(LC_ALL=C awk -F'\t' '$1 == "qemu_sha256" { print $2 }' "$prov_snapshot")
        [[ $declared_qemu == "$qemu_sha" ]] ||
            fail "run log $log is bound to a different QEMU binary (log ${declared_qemu:0:12}, under test ${qemu_sha:0:12})"

        producer=$(LC_ALL=C awk -F'\t' '$1 == "producer" { print $2 }' "$prov_snapshot")
        redemption_source=$producer
        case $producer in
        check-cangyao-p3.sh)
            p3_logs=$((p3_logs + 1))
            grep -q '^ok 1 /riscv64/machine/cangyao-rv64/p3_spi_nor_jedec_readback$' "$log_snapshot" ||
                fail "P3 evidence log lacks its SPI-NOR pass sentinel: $log"
            ;;
        check-cangyao-p4.sh)
            p4_logs=$((p4_logs + 1))
            awk '{ sub(/\r$/, "") }
                 $0 == "CANGYAO_GUEST_PROBE_PASS" { found = 1 }
                 END { exit !found }' "$log_snapshot" ||
                fail "P4 evidence log lacks its guest pass sentinel: $log"
            if awk '{ sub(/\r$/, "") }
                    $0 ~ /^CANGYAO_[A-Z0-9_]*FAIL(=[^[:space:]]*)?$/ { found = 1 }
                    END { exit !found }' "$log_snapshot"; then
                fail "P4 evidence log contains a guest failure sentinel: $log"
            fi
            ;;
        check-cangyao-emmc-linux.sh)
            emmc_logs=$((emmc_logs + 1))
            grep -Eq '^CANGYAO_EMMC_(LINUX|READY)=1[[:space:]]*$' "$log_snapshot" ||
                fail "eMMC evidence log lacks its Linux/ready pass sentinel: $log"
            if awk '{ sub(/\r$/, "") }
                    $0 ~ /^CANGYAO_EMMC_FAIL=/ { found = 1 }
                    END { exit !found }' "$log_snapshot"; then
                fail "eMMC evidence log contains a guest failure sentinel: $log"
            fi
            ;;
        check-cangyao-vhost-user-fs-linux.sh)
            vhost_user_fs_logs=$((vhost_user_fs_logs + 1))
            grep -Eq '^CANGYAO_VHOST_USER_FS_(LINUX|MOUNTED|READY)=1[[:space:]]*$' "$log_snapshot" ||
                fail "vhost-user-fs evidence log lacks Linux/mount/ready markers: $log"
            if awk '{ sub(/\r$/, "") }
                    $0 ~ /^CANGYAO_VHOST_USER_FS_FAIL=/ { found = 1 }
                    END { exit !found }' "$log_snapshot"; then
                fail "vhost-user-fs evidence log contains a failure marker: $log"
            fi
            ;;
        check-cangyao-vsock-linux.sh)
            vhost_user_vsock_logs=$((vhost_user_vsock_logs + 1))
            grep -Eq '^CANGYAO_VSOCK_(LINUX|READY)=1[[:space:]]*$' "$log_snapshot" ||
                fail "vhost-user-vsock evidence log lacks Linux/ready markers: $log"
            grep -Eq '^CANGYAO_VSOCK_PROBE_STATUS=0[[:space:]]*$' "$log_snapshot" ||
                fail "vhost-user-vsock evidence log lacks a successful guest probe: $log"
            grep -Eq '^CANGYAO_VSOCK_PAYLOAD_BYTES=21[[:space:]]*$' "$log_snapshot" ||
                fail "vhost-user-vsock evidence log lacks the expected payload byte count: $log"
            if grep -Eq '^CANGYAO_VSOCK_(PROBE=fail|.*ERR=|.*BAD=)' "$log_snapshot"; then
                fail "vhost-user-vsock evidence log contains a guest failure marker: $log"
            fi
            ;;
        check-cangyao-vhost-user-rng-linux.sh)
            vhost_user_rng_logs=$((vhost_user_rng_logs + 1))
            grep -Eq '^CANGYAO_VHOST_USER_RNG_(LINUX|READY)=1[[:space:]]*$' "$log_snapshot" ||
                fail "vhost-user-rng evidence log lacks Linux/ready markers: $log"
            grep -Eq '^CANGYAO_VHOST_USER_RNG_CURRENT=virtio_rng.0[[:space:]]*$' "$log_snapshot" ||
                fail "vhost-user-rng evidence log lacks the virtio_rng driver marker: $log"
            grep -Eq '^CANGYAO_VHOST_USER_RNG_DRIVER=virtio_rng[[:space:]]*$' "$log_snapshot" ||
                fail "vhost-user-rng evidence log lacks the virtio_rng sysfs driver marker: $log"
            grep -Eq '^CANGYAO_VHOST_USER_RNG_BYTES=32[[:space:]]*$' "$log_snapshot" ||
                fail "vhost-user-rng evidence log lacks the expected byte count: $log"
            grep -Eq '^CANGYAO_VHOST_USER_RNG_NONZERO=1[[:space:]]*$' "$log_snapshot" ||
                fail "vhost-user-rng evidence log lacks non-zero data proof: $log"
            if grep -Eq '^CANGYAO_VHOST_USER_RNG_FAILURE=' "$log_snapshot"; then
                fail "vhost-user-rng evidence log contains a guest failure marker: $log"
            fi
            ;;
        check-cangyao-vhost-user-scsi-linux.sh)
            vhost_user_scsi_logs=$((vhost_user_scsi_logs + 1))
            grep -Eq '^CANGYAO_VHOST_USER_SCSI_(LINUX|READY)=1[[:space:]]*$' "$log_snapshot" ||
                fail "vhost-user-scsi evidence log lacks Linux/ready markers: $log"
            grep -Eq '^CANGYAO_VHOST_USER_SCSI_DISK=sd[a-z]+[[:space:]]*$' "$log_snapshot" ||
                fail "vhost-user-scsi evidence log lacks the SCSI disk marker: $log"
            grep -Eq '^CANGYAO_VHOST_USER_SCSI_BYTES=512[[:space:]]*$' "$log_snapshot" ||
                fail "vhost-user-scsi evidence log lacks the expected byte count: $log"
            grep -Eq '^CANGYAO_VHOST_USER_SCSI_PAYLOAD=43414e4759414f2d534353492d4f4b21[[:space:]]*$' "$log_snapshot" ||
                fail "vhost-user-scsi evidence log lacks the payload proof: $log"
            if grep -Eq '^CANGYAO_VHOST_USER_SCSI_FAILURE=' "$log_snapshot"; then
                fail "vhost-user-scsi evidence log contains a guest failure marker: $log"
            fi
            ;;
        check-cangyao-vhost-user-snd-linux.sh)
            vhost_user_snd_logs=$((vhost_user_snd_logs + 1))
            grep -Eq '^CANGYAO_VHOST_USER_SND_(LINUX|READY)=1[[:space:]]*$' "$log_snapshot" ||
                fail "vhost-user-snd evidence log lacks Linux/ready markers: $log"
            grep -Eq '^CANGYAO_VHOST_USER_SND_PCI=0000:00:06.0[[:space:]]*$' "$log_snapshot" ||
                fail "vhost-user-snd evidence log lacks the vhost-user PCI binding: $log"
            grep -Eq '^CANGYAO_VHOST_USER_SND_SUBMITTED_BYTES=192000[[:space:]]*$' "$log_snapshot" ||
                fail "vhost-user-snd evidence log lacks the submitted byte count: $log"
            grep -Eq '^CANGYAO_VHOST_USER_SND_BACKEND_BYTES=[1-9][0-9]*[[:space:]]*$' "$log_snapshot" ||
                fail "vhost-user-snd evidence log lacks a backend-completed byte count: $log"
            grep -Eq '^CANGYAO_VHOST_USER_SND_PLAYBACK=(0|backend-null-no-period-event)[[:space:]]*$' "$log_snapshot" ||
                fail "vhost-user-snd evidence log lacks playback-transfer proof: $log"
            if grep -Eq '^CANGYAO_VHOST_USER_SND_FAILURE=' "$log_snapshot"; then
                fail "vhost-user-snd evidence log contains a guest failure marker: $log"
            fi
            ;;
        check-cangyao-vhost-user-gpio-linux.sh)
            vhost_user_gpio_logs=$((vhost_user_gpio_logs + 1))
            grep -Eq '^CANGYAO_VHOST_USER_GPIO_(LINUX|READY)=1[[:space:]]*$' "$log_snapshot" ||
                fail "vhost-user-gpio evidence log lacks Linux/ready markers: $log"
            grep -Eq '^CANGYAO_VHOST_USER_GPIO_CHIP=/dev/gpiochip[0-9]+[[:space:]]*$' "$log_snapshot" ||
                fail "vhost-user-gpio evidence log lacks the GPIO chip marker: $log"
            grep -Eq '^CANGYAO_VHOST_USER_GPIO_NAME=dummy0[[:space:]]*$' "$log_snapshot" ||
                fail "vhost-user-gpio evidence log lacks the dummy line marker: $log"
            grep -Eq '^CANGYAO_VHOST_USER_GPIO_GET=1[[:space:]]*$' "$log_snapshot" ||
                fail "vhost-user-gpio evidence log lacks the readback proof: $log"
            if grep -Eq '^CANGYAO_VHOST_USER_GPIO_FAILURE=' "$log_snapshot"; then
                fail "vhost-user-gpio evidence log contains a guest failure marker: $log"
            fi
            ;;
        check-cangyao-vhost-user-i2c-linux.sh)
            vhost_user_i2c_logs=$((vhost_user_i2c_logs + 1))
            grep -Eq '^CANGYAO_VHOST_USER_I2C_(LINUX|READY)=1[[:space:]]*$' "$log_snapshot" ||
                fail "vhost-user-i2c evidence log lacks Linux/ready markers: $log"
            grep -Eq '^CANGYAO_VHOST_USER_I2C_DEV=/dev/i2c-[0-9]+[[:space:]]*$' "$log_snapshot" ||
                fail "vhost-user-i2c evidence log lacks the Linux adapter marker: $log"
            grep -Eq '^CANGYAO_VHOST_USER_I2C_READ=01020304[[:space:]]*$' "$log_snapshot" ||
                fail "vhost-user-i2c evidence log lacks the readback proof: $log"
            if grep -Eq '^CANGYAO_VHOST_USER_I2C_FAILURE=' "$log_snapshot"; then
                fail "vhost-user-i2c evidence log contains a guest failure marker: $log"
            fi
            ;;
        check-cangyao-vhost-user-spi-linux.sh)
            vhost_user_spi_logs=$((vhost_user_spi_logs + 1))
            grep -Eq '^CANGYAO_VHOST_USER_SPI_(LINUX|READY)=1[[:space:]]*$' "$log_snapshot" ||
                fail "vhost-user-spi evidence log lacks Linux/ready markers: $log"
            grep -Eq '^CANGYAO_VHOST_USER_SPI_DEV=/dev/spidev[0-9]+\.[0-9]+[[:space:]]*$' "$log_snapshot" ||
                fail "vhost-user-spi evidence log lacks the spidev marker: $log"
            grep -Eq '^CANGYAO_VHOST_USER_SPI_READ=0102[[:space:]]*$' "$log_snapshot" ||
                fail "vhost-user-spi evidence log lacks the readback proof: $log"
            if grep -Eq '^CANGYAO_VHOST_USER_SPI_ERROR=' "$log_snapshot"; then
                fail "vhost-user-spi evidence log contains a guest failure marker: $log"
            fi
            ;;
        check-cangyao-p4-profiles.sh)
            profile_logs=$((profile_logs + 1))
            run_identity=$(LC_ALL=C awk -F '\t' '$1 == "run_identity" { print $2 }' "$prov_snapshot")
            [[ -n ${expected_profile_runs[$run_identity]:-} ]] ||
                fail "profile log names undeclared run identity: $run_identity"
            [[ -z ${seen_profile_runs[$run_identity]:-} ]] ||
                fail "duplicate profile run identity: $run_identity"
            seen_profile_runs[$run_identity]=1
            profile_name=$(LC_ALL=C awk -F '\t' '$1 == "profile" { print $2 }' "$prov_snapshot")
            profile_variant=$(LC_ALL=C awk -F '\t' '$1 == "variant" { print $2 }' "$prov_snapshot")
            profile_mode=$(LC_ALL=C awk -F '\t' '$1 == "interrupt_mode" { print $2 }' "$prov_snapshot")
            [[ $profile_name == "${expected_profile_names[$run_identity]}" &&
               $profile_variant == "${expected_profile_variants[$run_identity]}" &&
               $profile_mode == "${expected_profile_modes[$run_identity]}" ]] ||
                fail "profile provenance does not match ledger run: $run_identity"
            grep -Eq '^CANGYAO_GUEST_PROBE_PROFILE_(STORAGE|NETWORK|INPUT|EXTERNAL)_OK[[:space:]]*$' "$log_snapshot" ||
                fail "profile evidence log lacks its guest pass sentinel: $log"
            if grep -Eq '^CANGYAO_[A-Z0-9_]*FAIL(=[^[:space:]]*)?[[:space:]]*$' "$log_snapshot"; then
                fail "profile evidence log contains a guest failure sentinel: $log"
            fi
            redemption_source="$producer:$run_identity"
            ;;
        *)
            fail "run log names an untrusted producer: $producer"
            ;;
        esac

        LC_ALL=C awk -v producer="$redemption_source" '
        {
            sub(/\r$/, "")
            if (producer == "check-cangyao-p3.sh" &&
                $0 ~ /^# CANGYAO_[A-Z0-9_]+=[^[:space:]]+$/)
                sub(/^# /, "")
            if ($0 ~ /^CANGYAO_[A-Z0-9_]+=[^[:space:]]+$/)
                print producer "\t" $0
        }
        ' "$log_snapshot" >>"$redeemed_file"

        printf 'bound: %s <- qemu %s %s\n' "${log##*/}" "${qemu_sha:0:12}" \
            "$(LC_ALL=C awk -F'\t' '$1 == "generated_utc" { print $2 }' "$prov_snapshot")"
    done
    [[ $p3_logs == 1 && $p4_logs == 1 ]] ||
        fail "redemption requires exactly one P3 log and one baseline P4 log"
    if ((emmc_claims > 0)); then
        [[ $emmc_logs == 1 ]] ||
            fail "redemption requires exactly one eMMC Linux log, got $emmc_logs"
    fi
    vhost_user_fs_claims=$(awk -F '\t' '$1 !~ /^#/ && NF == 4 && $2 == "vhost-user-fs-linux" { count++ }
        END { print count + 0 }' "$datapath")
    if ((vhost_user_fs_claims > 0)); then
        [[ $vhost_user_fs_logs == 1 ]] ||
            fail "redemption requires exactly one vhost-user-fs Linux log, got $vhost_user_fs_logs"
    fi
    vhost_user_vsock_claims=$(awk -F '\t' '$1 !~ /^#/ && NF == 4 && $2 == "vhost-user-vsock-linux" { count++ }
        END { print count + 0 }' "$datapath")
    if ((vhost_user_vsock_claims > 0)); then
        [[ $vhost_user_vsock_logs == 1 ]] ||
            fail "redemption requires exactly one vhost-user-vsock Linux log, got $vhost_user_vsock_logs"
    fi
    vhost_user_rng_claims=$(awk -F '	' '$1 !~ /^#/ && NF == 4 && $2 == "vhost-user-rng-linux" { count++ }
        END { print count + 0 }' "$datapath")
    if ((vhost_user_rng_claims > 0)); then
        [[ $vhost_user_rng_logs == 1 ]] ||
            fail "redemption requires exactly one vhost-user-rng Linux log, got $vhost_user_rng_logs"
    fi
    vhost_user_scsi_claims=$(awk -F '\t' '$1 !~ /^#/ && NF == 4 && $2 == "vhost-user-scsi-linux" { count++ }
        END { print count + 0 }' "$datapath")
    if ((vhost_user_scsi_claims > 0)); then
        [[ $vhost_user_scsi_logs == 1 ]] ||
            fail "redemption requires exactly one vhost-user-scsi Linux log, got $vhost_user_scsi_logs"
    fi
    vhost_user_snd_claims=$(awk -F '\t' '$1 !~ /^#/ && NF == 4 && $2 == "vhost-user-snd-linux" { count++ }
        END { print count + 0 }' "$datapath")
    if ((vhost_user_snd_claims > 0)); then
        [[ $vhost_user_snd_logs == 1 ]] ||
            fail "redemption requires exactly one vhost-user-snd Linux log, got $vhost_user_snd_logs"
    fi
    vhost_user_gpio_claims=$(awk -F '\t' '$1 !~ /^#/ && NF == 4 && $2 == "vhost-user-gpio-linux" { count++ }
        END { print count + 0 }' "$datapath")
    if ((vhost_user_gpio_claims > 0)); then
        [[ $vhost_user_gpio_logs == 1 ]] ||
            fail "redemption requires exactly one vhost-user-gpio Linux log, got $vhost_user_gpio_logs"
    fi
    vhost_user_i2c_claims=$(awk -F '\t' '$1 !~ /^#/ && NF == 4 && $2 == "vhost-user-i2c-linux" { count++ }
        END { print count + 0 }' "$datapath")
    if ((vhost_user_i2c_claims > 0)); then
        [[ $vhost_user_i2c_logs == 1 ]] ||
            fail "redemption requires exactly one vhost-user-i2c Linux log, got $vhost_user_i2c_logs"
    fi
    vhost_user_spi_claims=$(awk -F '\t' '$1 !~ /^#/ && NF == 4 && $2 == "vhost-user-spi-linux" { count++ }
        END { print count + 0 }' "$datapath")
    if ((vhost_user_spi_claims > 0)); then
        [[ $vhost_user_spi_logs == 1 ]] ||
            fail "redemption requires exactly one vhost-user-spi Linux log, got $vhost_user_spi_logs"
    fi
    if ((profile_claims > 0)); then
        [[ $profile_logs -eq ${#expected_profile_runs[@]} ]] ||
            fail "redemption requires all ${#expected_profile_runs[@]} profile logs, got $profile_logs"
    fi

    # --- 5. redeemability ---------------------------------------------------
    #
    # Matching is anchored and exact on the whole name=value.  A bare substring
    # search accepts a token that is a prefix of a longer name, and an empty or
    # weakened value lets "=0" stand in for bytes actually moved -- which is why
    # check 2 rejects empty declared values and why the exact value a claim
    # declares is what the log must contain.
    LC_ALL=C awk -v claims="$claims_file" '
    BEGIN {
        FS = "\t"
        while ((getline line < claims) > 0) {
            if (split(line, f, "\t") != 4) continue
            nc++; cm[nc] = f[1]; ck[nc] = f[2]; ct[nc] = f[3]
            if (f[4] == "p3-qtest")
                cp[nc] = "check-cangyao-p3.sh"
            else if (f[4] == "p4" || f[4] == "p4-io")
                cp[nc] = "check-cangyao-p4.sh"
            else if (f[4] == "emmc-linux")
                cp[nc] = "check-cangyao-emmc-linux.sh"
            else if (f[4] == "vhost-user-fs-linux")
                cp[nc] = "check-cangyao-vhost-user-fs-linux.sh"
            else if (f[4] == "vhost-user-vsock-linux")
                cp[nc] = "check-cangyao-vsock-linux.sh"
            else if (f[4] == "vhost-user-rng-linux")
                cp[nc] = "check-cangyao-vhost-user-rng-linux.sh"
            else if (f[4] == "vhost-user-scsi-linux")
                cp[nc] = "check-cangyao-vhost-user-scsi-linux.sh"
            else if (f[4] == "vhost-user-snd-linux")
                cp[nc] = "check-cangyao-vhost-user-snd-linux.sh"
            else if (f[4] == "vhost-user-gpio-linux")
                cp[nc] = "check-cangyao-vhost-user-gpio-linux.sh"
            else if (f[4] == "vhost-user-i2c-linux")
                cp[nc] = "check-cangyao-vhost-user-i2c-linux.sh"
            else if (f[4] == "vhost-user-spi-linux")
                cp[nc] = "check-cangyao-vhost-user-spi-linux.sh"
            else if (f[4] ~ /^p4-profile:/) {
                run = f[4]; sub(/^p4-profile:/, "", run)
                cp[nc] = "check-cangyao-p4-profiles.sh:" run
            }
            else {
                printf("untrusted claim harness: %s\n", f[4]) > "/dev/stderr"
                exit 1
            }
        }
        close(claims)
    }
    {
        producer = $1
        token = $2
        eq = index(token, "=")
        name = substr(token, 1, eq - 1)
        value = substr(token, eq + 1)
        vals[producer SUBSEP name] = vals[producer SUBSEP name] SUBSEP value
    }
    END {
        for (i = 1; i <= nc; i++) {
            eq = index(ct[i], "=")
            tname = substr(ct[i], 1, eq - 1)
            texp = substr(ct[i], eq + 1)
            # Empty declared values are rejected at hygiene time (check 2), so
            # by the time a claim reaches redemption every token names a value.
            key = cp[i] SUBSEP tname
            m = split(vals[key], vv, SUBSEP)
            ok = 0
            for (j = 2; j <= m; j++) {
                if (ck[i] ~ /^(payload_bytes|irq_delta)$/ && texp == "positive") {
                    if (vv[j] ~ /^[1-9][0-9]*$/) { ok = 1; break }
                } else if (vv[j] == texp) { ok = 1; break }
            }
            if (!ok) {
                if (m > 1)
                    printf("unredeemed claim: %s expects %s; log has %s=%s\n",
                           cm[i], ct[i], tname, vv[2]) > "/dev/stderr"
                else
                    printf("unredeemed claim: %s expects %s; token absent from every log\n",
                           cm[i], ct[i]) > "/dev/stderr"
                bad++
            }
        }
        if (bad > 0) {
            printf("Cangyao verification-matrix check failed: %d token-bearing claim(s) not redeemed\n",
                   bad) > "/dev/stderr"
            exit 1
        }
        printf("token-bearing claims redeemed: %d/%d, exact name=value match\n", nc, nc)
    }
    ' "$redeemed_file" || exit 1
fi

# --- summary ----------------------------------------------------------------
LC_ALL=C awk -F'\t' -v structure_only="$structure_only" -v test_fixture="$test_fixture" '
/^#/ { next }
++r == 1 { next }
{ t[$3]++; total++ }
{ if ($2 == "runtime_optional" && $3 != "guest_driver_datapath") backlog++ }
END {
    if (structure_only)
        printf("Cangyao verification matrix STRUCTURE ONLY (not a pass): total=%d", total)
    else if (test_fixture)
        printf("Cangyao verification matrix TEST FIXTURE ONLY (not an execution pass): total=%d", total)
    else
        printf("Cangyao verification matrix passed (QEMU-only): total=%d", total)
    split("qemu_admission qemu_identity qemu_transport guest_driver_datapath external_fixture_required not_applicable", order, " ")
    for (i = 1; i <= 6; i++) if (order[i] in t) printf("; %s=%d", order[i], t[order[i]])
    # The backlog is COMPUTED, never hard-coded.
    printf("\nOptional compatibility inventory below guest_driver_datapath (not required peripheral work): %d\n", backlog)
}
' "$matrix"
