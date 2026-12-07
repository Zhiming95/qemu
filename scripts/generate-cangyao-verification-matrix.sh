#!/usr/bin/env bash
#
# Emit the Cangyao verification matrix: exactly one evidence tier per catalog
# record, derived from the evidence matrices rather than from prose.
#
# The five tiers are ordered and NON-PROMOTABLE by wording:
#
#   qemu_admission        < qemu_identity   < qemu_transport
#                         < guest_driver_datapath
#   external_fixture_required   (orthogonal until a bound fixture run exists)
#   not_applicable              (orthogonal: never a Cangyao peripheral)
#
# Every tier is assigned from a machine-readable proof.  A model reaches
# guest_driver_datapath only if cangyao-guest-datapath.tsv names a token that a
# real boot actually emitted, and qemu_transport-by-boot only if
# cangyao-runtime-transport.tsv does the same;
# check-cangyao-verification-matrix.sh re-verifies both sets of tokens against
# run logs.
#
# QEMU-only.  No row in this matrix implies board or silicon validation.
set -euo pipefail

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

catalog=${1:-"$script_dir/cangyao-model-catalog.tsv"}
jedec=${2:-"$script_dir/cangyao-spi-nor-jedec.tsv"}
pci=${3:-"$script_dir/cangyao-pci-catalog.tsv"}
external=${4:-"$script_dir/cangyao-external-gate.tsv"}
qtest=${5:-"$script_dir/cangyao-qtest-evidence.tsv"}
datapath=${6:-"$script_dir/cangyao-guest-datapath.tsv"}
assertion=${7:-"$script_dir/cangyao-qtest-assertion.tsv"}
transport=${8:-"$script_dir/cangyao-runtime-transport.tsv"}

for f in "$catalog" "$jedec" "$pci" "$external" "$qtest" "$datapath" \
         "$assertion" "$transport"; do
    [[ -r $f ]] || { printf 'error: unreadable input: %s\n' "$f" >&2; exit 1; }
done

LC_ALL=C awk -F'\t' '
function die(msg) { printf("error: %s\n", msg) > "/dev/stderr"; exit 1 }

# Every input is "# banner" comments followed by one header row then data.
# Drop comments, then drop the first surviving row of each file.
/^#/ { next }
!header_seen[FILENAME]++ { next }

# ---- evidence inputs -------------------------------------------------------
FILENAME == jedec {
    jedec_id[$1] = $3
    next
}
FILENAME == pci {
    pci_verdict[$1] = $2
    pci_identity[$1] = $3
    next
}
FILENAME == external {
    ext_verdict[$1] = $2
    ext_evidence[$1] = $3
    next
}
FILENAME == qtest {
    qtest_path[$1] = $4
    next
}
FILENAME == assertion {
    # Col 2: assertion_bearing = "yes" (fixture asserts a value/IRQ readback)
    # or "no" (construction-only: reads MMIO and discards via (void)).
    if ($1 == "" || ($2 != "yes" && $2 != "no"))
        die("invalid qtest assertion row: " $0)
    if ($1 in qtest_assert) die("duplicate qtest assertion row: " $1)
    qtest_assert[$1] = $2
    next
}
FILENAME == datapath {
    dp_harness[$1] = $2
    dp_kind[$1] = $3
    dp_token[$1] = $4
    next
}
FILENAME == transport {
    rt_harness[$1] = $2
    rt_kind[$1] = $3
    rt_token[$1] = $4
    next
}

# ---- catalog: assign exactly one tier per record ---------------------------
FILENAME == catalog {
    name = $1
    status = $2
    if (name == "") next
    if (seen[name]++) die("duplicate catalog record: " name)

    tier = ""; basis = ""; proof = ""

    if (status == "not_applicable") {
        # Orthogonal: excluded by architecture/topology, never tiered.
        tier = "not_applicable"
        basis = "catalog:not_applicable"
        proof = $11
    } else if (name in dp_token) {
        # Highest tier: a guest driver moved data / raised IRQs.
        tier = "guest_driver_datapath"
        basis = "guest-" dp_harness[name] ":" dp_kind[name]
        proof = dp_token[name]
    } else if (status == "external_dependency") {
        # Refusal is not function; external models stay gated until a bound
        # fixture run supplies an explicit datapath token.
        if (!(name in ext_verdict)) die("external_dependency without gate row: " name)
        tier = "external_fixture_required"
        basis = "external-gate:" ext_verdict[name]
        proof = ext_evidence[name]
    } else if (name in rt_token) {
        # A real bus transaction reached the model and it answered with
        # something only this model answers.  Strictly below datapath: identity
        # over a live bus is not a payload.
        #
        # Ordered ahead of jedec_id because that branch is a host-side catalog
        # read that never touches the transport.  It is ordered ahead of
        # pci_verdict for a different and weaker reason: an
        # ECAM_CONFIG_VERIFIED row IS a live MMIO read of config space
        # (cangyao-pcie-catalog.py read_ecam_ident()), so it is not a catalog
        # lookup -- but config space is answered by the PCI host bridge decode
        # path, and the reply is the declared ids of the model, not a protocol
        # response the device composed.  Ordering here is a deliberate
        # under-claim; do not "correct" it upward without new evidence.
        #
        # The harness name is printed verbatim rather than prefixed with
        # "guest-": these transactions are not all driven from inside a guest,
        # and the basis string must not imply a guest that never booted.
        tier = "qemu_transport"
        basis = rt_harness[name] ":" rt_kind[name]
        proof = rt_token[name]
    } else if (status == "machine_wired") {
        # Default-machine instance exercised by a registered qtest fixture.
        # qemu_transport requires the fixture to ASSERT behaviour (a value or
        # IRQ readback); a construction-only fixture (read with (void)val) only
        # proves the instance is wired and MMIO-decodable, so it demotes to
        # qemu_admission.  This prevents inflating maturity from an
        # assertion-free fixture.
        if (!(name in qtest_path)) die("machine_wired without qtest evidence: " name)
        if (!(name in qtest_assert))
            die("machine_wired without explicit qtest assertion strength: " name)
        if (qtest_assert[name] == "yes") {
            tier = "qemu_transport"
            basis = "qtest-fixture:assertion-bearing"
            proof = qtest_path[name]
        } else {
            tier = "qemu_admission"
            basis = "qtest-fixture:construction-only"
            proof = qtest_path[name] " (no assertion-bearing check)"
        }
    } else if (name in jedec_id) {
        tier = "qemu_identity"
        basis = "jedec-rdid-over-pl022"
        proof = "id=" jedec_id[name]
    } else if (name in pci_verdict) {
        tier = "qemu_identity"
        basis = "pci-catalog:" tolower(pci_verdict[name])
        proof = pci_identity[name]
    } else if (status == "runtime_optional") {
        tier = "qemu_admission"
        basis = "qtree-admission-only"
        proof = "constructed and admitted to the qtree; no identity probe"
    } else {
        die("unclassified catalog status for " name ": " status)
    }

    rows[++n] = name "\t" status "\t" tier "\t" basis "\t" proof
    tier_count[tier]++
    next
}

END {
    if (n == 0) die("no catalog records parsed")

    # Cross-check: every declared datapath model must exist in the catalog and
    # must not be an external/not_applicable record (those are orthogonal).
    for (m in dp_token) {
        if (!(m in seen)) die("datapath matrix names unknown model: " m)
    }
    for (m in rt_token) {
        if (!(m in seen)) die("transport matrix names unknown model: " m)
        # A model cannot be claimed at two tiers at once.  Datapath already
        # subsumes transport, so listing both is a contradiction, not a
        # refinement.
        if (m in dp_token)
            die("model claimed in both the transport and datapath matrices: " m)
    }

    printf("# cangyao-verification-matrix-v1\n")
    printf("# GENERATED by generate-cangyao-verification-matrix.sh -- do not edit.\n")
    printf("# QEMU-only evidence.  No row implies board or silicon validation.\n")
    printf("device_name\tstatus\ttier\tevidence_basis\tproof\n")
    for (i = 1; i <= n; i++) print rows[i]

    printf("# totals\ttotal=%d", n) > "/dev/stderr"
    for (t in tier_count) printf("\t%s=%d", t, tier_count[t]) > "/dev/stderr"
    printf("\n") > "/dev/stderr"
}
' catalog="$catalog" jedec="$jedec" pci="$pci" external="$external" \
  qtest="$qtest" datapath="$datapath" assertion="$assertion" \
  transport="$transport" \
  "$jedec" "$pci" "$external" "$qtest" "$datapath" "$assertion" \
  "$transport" "$catalog"
