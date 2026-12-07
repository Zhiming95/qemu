#!/usr/bin/env bash
#
# Cangyao P3 is a QEMU-only catalog and evidence gate.  It deliberately does
# not claim guest-OS or hardware-board validation.
set -euo pipefail

root_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
qemu_bin=${1:-"$root_dir/build/qemu-system-riscv64"}
qtest_bin=${CANGYAO_P3_QTEST_BINARY:-"$(dirname "$qemu_bin")/tests/qtest/cangyao-rv64-test"}
ivshmem_server=${CANGYAO_IVSHMEM_SERVER:-"$(dirname "$qemu_bin")/contrib/ivshmem-server/ivshmem-server"}
catalog=${CANGYAO_P3_CATALOG:-"$root_dir/scripts/cangyao-model-catalog.tsv"}
manifest=${CANGYAO_P3_MANIFEST:-"$root_dir/docs/cangyao-qemu-model-manifest.tsv"}
registry=${CANGYAO_P3_REGISTRY:-"$root_dir/scripts/cangyao-qtest-evidence.tsv"}
runtime_matrix=${CANGYAO_P3_RUNTIME_MATRIX:-"$root_dir/scripts/cangyao-runtime-admission.tsv"}
jedec_matrix=${CANGYAO_P3_JEDEC_MATRIX:-"$root_dir/scripts/cangyao-spi-nor-jedec.tsv"}
pci_catalog=${CANGYAO_P3_PCI_CATALOG:-"$root_dir/scripts/cangyao-pci-catalog.tsv"}
external_gate=${CANGYAO_P3_EXTERNAL_GATE:-"$root_dir/scripts/cangyao-external-gate.tsv"}
vhost_user_blk=${CANGYAO_VHOST_USER_BLK:-"$(dirname "$qemu_bin")/contrib/vhost-user-blk/vhost-user-blk"}
p3_run_id=$(date -u +%Y%m%dT%H%M%SZ)-$$
spi_nor_evidence=${CANGYAO_P3_SPI_NOR_EVIDENCE:-}
if [[ -z $spi_nor_evidence ]]; then
    p3_evidence_root="$root_dir/.omo/evidence/cangyao-linux-port/p3-runs"
    mkdir -p "$p3_evidence_root"
    p3_evidence_dir=$(mktemp -d "$p3_evidence_root/${p3_run_id}.XXXXXX")
    spi_nor_evidence="$p3_evidence_dir/spi-nor-jedec-readback.log"
fi
if [[ -e $spi_nor_evidence || -L $spi_nor_evidence ]]; then
    printf 'refusing existing SPI-NOR evidence path: %s\n' \
        "$spi_nor_evidence" >&2
    exit 2
fi
spi_nor_tmp=
tmpdir=$(mktemp -d "${TMPDIR:-/tmp}/cangyao-p3.XXXXXX")

cleanup()
{
    if [[ -n $spi_nor_tmp ]]; then
        rm -f -- "$spi_nor_tmp"
    fi
    rm -rf -- "$tmpdir"
}
trap cleanup EXIT

fail()
{
    printf 'Cangyao P3 check failed: %s\n' "$*" >&2
    exit 1
}

run_check()
{
    local name=$1
    shift

    if ! "$@" >"$tmpdir/$name.log" 2>&1; then
        sed -n '1,160p' "$tmpdir/$name.log" >&2
        fail "$name failed"
    fi
}

[[ -x $qemu_bin ]] ||
    fail "QEMU binary is not executable: $qemu_bin"
[[ -x $qtest_bin ]] ||
    fail "Cangyao QTest binary is not executable: $qtest_bin (build it with ninja -C build tests/qtest/cangyao-rv64-test)"
[[ -x $ivshmem_server ]] ||
    fail "Cangyao ivshmem helper is not executable: $ivshmem_server (build it with ninja -C build contrib/ivshmem-server/ivshmem-server)"
[[ -x $vhost_user_blk ]] ||
    fail "Cangyao vhost-user-blk helper is not executable: $vhost_user_blk (build it with ninja -C build contrib/vhost-user-blk/vhost-user-blk)"
for input in "$catalog" "$manifest" "$registry" "$runtime_matrix" "$jedec_matrix" \
             "$pci_catalog" "$external_gate"; do
    [[ -f $input ]] || fail "required P3 input does not exist: $input"
done

run_check catalog "$root_dir/scripts/check-cangyao-catalog.sh" "$qemu_bin" "$catalog"
run_check runtime-admission-matrix "$root_dir/scripts/check-cangyao-runtime-admission.sh" \
    "$catalog" "$runtime_matrix" "$manifest"
run_check spi-nor-jedec-matrix "$root_dir/scripts/check-cangyao-spi-nor-jedec.sh" \
    "$jedec_matrix" "$runtime_matrix" "$root_dir/hw/block/m25p80.c"
# The non-ssi half of the runtime_optional set: every model must answer a live
# ECAM/QOM probe with the identity the golden matrix records.
run_check pci-catalog "$root_dir/scripts/check-cangyao-pcie-catalog.sh" \
    "$qemu_bin" "$pci_catalog" "$runtime_matrix"
run_check manifest "$root_dir/scripts/check-cangyao-manifest.sh" \
    "$qemu_bin" "$manifest" "$catalog" "$runtime_matrix"
run_check registry "$root_dir/scripts/check-cangyao-qtest-evidence.sh" \
    "$qemu_bin" "$qtest_bin" "$registry" "$catalog" "$manifest" \
    "$root_dir/tests/qtest/cangyao-rv64-test.c" "$runtime_matrix"

if ! "$qemu_bin" -machine help >"$tmpdir/machine-help.log" 2>&1 ||
   ! grep -Eq '^cangyao-rv64[[:space:]].*alias of cangyao-rv64-1\.3' \
       "$tmpdir/machine-help.log" ||
   ! grep -Eq '^cangyao-rv64-1\.0[[:space:]]' "$tmpdir/machine-help.log" ||
   ! grep -Eq '^cangyao-rv64-1\.1[[:space:]]' "$tmpdir/machine-help.log" ||
   ! grep -Eq '^cangyao-rv64-1\.2[[:space:]]' "$tmpdir/machine-help.log" ||
   ! grep -Eq '^cangyao-rv64-1\.3[[:space:]]' "$tmpdir/machine-help.log"; then
    sed -n '1,160p' "$tmpdir/machine-help.log" >&2
    fail "cangyao-rv64 machine alias/version contract is missing"
fi
alias_dtb="$tmpdir/cangyao-rv64-alias.dtb"
version_dtb="$tmpdir/cangyao-rv64-1.3.dtb"
management_dtb="$tmpdir/cangyao-rv64-1.2.dtb"
stable_dtb="$tmpdir/cangyao-rv64-1.1.dtb"
legacy_dtb="$tmpdir/cangyao-rv64-1.0.dtb"
run_check machine-alias-dtb "$qemu_bin" \
    -machine "cangyao-rv64,dumpdtb=$alias_dtb" \
    -display none -nodefaults
run_check machine-version-dtb "$qemu_bin" \
    -machine "cangyao-rv64-1.3,dumpdtb=$version_dtb" \
    -display none -nodefaults
run_check machine-management-dtb "$qemu_bin" \
    -machine "cangyao-rv64-1.2,dumpdtb=$management_dtb" \
    -display none -nodefaults
run_check machine-stable-dtb "$qemu_bin" \
    -machine "cangyao-rv64-1.1,dumpdtb=$stable_dtb" \
    -display none -nodefaults
run_check machine-legacy-dtb "$qemu_bin" \
    -machine "cangyao-rv64-1.0,dumpdtb=$legacy_dtb" \
    -display none -nodefaults
[[ -s $alias_dtb && -s $version_dtb ]] ||
    fail "machine alias/version generated an empty DTB"
cmp -s "$alias_dtb" "$version_dtb" ||
    fail "cangyao-rv64 alias and cangyao-rv64-1.3 DTBs differ"
cmp -s "$management_dtb" "$version_dtb" &&
    fail "cangyao-rv64-1.3 unexpectedly retained the 1.2 GPIO topology"
cmp -s "$stable_dtb" "$management_dtb" ||
    fail "management-domain 1.2 unexpectedly changed the Linux DTB"
cmp -s "$legacy_dtb" "$stable_dtb" &&
    fail "cangyao-rv64-1.0 unexpectedly gained the 1.1 topology"

if ! QTEST_QEMU_BINARY="$qemu_bin" \
    "$qtest_bin" -p \
    /riscv64/machine/cangyao-rv64/machine_version_contract \
    >"$tmpdir/qtest.machine-version-contract.log" 2>&1; then
    sed -n '1,160p' "$tmpdir/qtest.machine-version-contract.log" >&2
    fail "machine version contract QTest failed"
fi

{
    awk -F '\t' 'NR > 2 { print $4 }' "$registry"
    awk -F '\t' 'NR > 2 { print $3 }' "$runtime_matrix"
} | LC_ALL=C sort -u > "$tmpdir/qtest-paths"
[[ -s $tmpdir/qtest-paths ]] || fail "QTest evidence registry has no fixture paths"
while IFS= read -r path <&3; do
    [[ $path == /riscv64/machine/cangyao-rv64/* ]] ||
        fail "registry supplied an invalid Cangyao QTest path: $path"
    if ! QTEST_QEMU_BINARY="$qemu_bin" \
        CANGYAO_RUNTIME_ADMISSION_MATRIX="$runtime_matrix" \
        CANGYAO_SPI_NOR_JEDEC_MATRIX="$jedec_matrix" \
        CANGYAO_IVSHMEM_SERVER="$ivshmem_server" \
        "$qtest_bin" -p "$path" >"$tmpdir/qtest.$(basename "$path").log" 2>&1; then
        sed -n '1,160p' "$tmpdir/qtest.$(basename "$path").log" >&2
        fail "registered self-contained QTest failed: $path"
    fi
    printf '%s\n' "$path" >> "$tmpdir/passed-qtest-paths"
done 3< "$tmpdir/qtest-paths"

# AER is an independent behavior of the same fixed root-port graph.  Keep it
# explicit because the one-model/one-primary-fixture registry remains anchored
# on the hotplug lifecycle test above.
if ! QTEST_QEMU_BINARY="$qemu_bin" \
    "$qtest_bin" -p /riscv64/machine/cangyao-rv64/p3_pcie_root_port_aer_injection \
    >"$tmpdir/qtest.p3-pcie-root-port-aer.log" 2>&1; then
    sed -n '1,160p' "$tmpdir/qtest.p3-pcie-root-port-aer.log" >&2
    fail "PCIe root-port AER injection test failed"
fi

if ! QTEST_QEMU_BINARY="$qemu_bin" \
    "$qtest_bin" -p /riscv64/machine/cangyao-rv64/p3_pcie_e1000e_nonfatal_aer_injection \
    >"$tmpdir/qtest.p3-pcie-e1000e-nonfatal-aer.log" 2>&1; then
    sed -n '1,160p' "$tmpdir/qtest.p3-pcie-e1000e-nonfatal-aer.log" >&2
    fail "PCIe e1000e Non-Fatal AER injection test failed"
fi

if ! QTEST_QEMU_BINARY="$qemu_bin" \
    "$qtest_bin" -p /riscv64/machine/cangyao-rv64/p3_pcie_e1000e_fatal_aer_injection \
    >"$tmpdir/qtest.p3-pcie-e1000e-fatal-aer.log" 2>&1; then
    sed -n '1,160p' "$tmpdir/qtest.p3-pcie-e1000e-fatal-aer.log" >&2
    fail "PCIe e1000e Fatal AER injection test failed"
fi

if ! QTEST_QEMU_BINARY="$qemu_bin" \
    "$qtest_bin" -p \
    /riscv64/machine/cangyao-rv64/p3_pcie_root_port_dpc_fatal_containment \
    >"$tmpdir/qtest.p3-pcie-root-port-dpc.log" 2>&1; then
    sed -n '1,160p' "$tmpdir/qtest.p3-pcie-root-port-dpc.log" >&2
    fail "PCIe root-port DPC fatal containment test failed"
fi

if ! QTEST_QEMU_BINARY="$qemu_bin" \
    "$qtest_bin" -p \
    /riscv64/machine/cangyao-rv64/p3_pcie_root_port_dpc_dma_irq_containment \
    >"$tmpdir/qtest.p3-pcie-root-port-dpc-dma-irq.log" 2>&1; then
    sed -n '1,160p' "$tmpdir/qtest.p3-pcie-root-port-dpc-dma-irq.log" >&2
    fail "PCIe root-port DPC DMA/IRQ containment test failed"
fi

if ! QTEST_QEMU_BINARY="$qemu_bin" \
    "$qtest_bin" -p \
    /riscv64/machine/cangyao-rv64/p3_pcie_root_port_surprise_down \
    >"$tmpdir/qtest.p3-pcie-root-port-surprise-down.log" 2>&1; then
    sed -n '1,160p' "$tmpdir/qtest.p3-pcie-root-port-surprise-down.log" >&2
    fail "PCIe root-port Surprise Down lifecycle test failed"
fi

if ! QTEST_QEMU_BINARY="$qemu_bin" \
    "$qtest_bin" -p \
    /riscv64/machine/cangyao-rv64/p3_pcie_root_port_dpc_migration \
    >"$tmpdir/qtest.p3-pcie-root-port-dpc-migration.log" 2>&1; then
    sed -n '1,160p' "$tmpdir/qtest.p3-pcie-root-port-dpc-migration.log" >&2
    fail "PCIe root-port DPC migration test failed"
fi

if ! QTEST_QEMU_BINARY="$qemu_bin" \
    "$qtest_bin" -p \
    /riscv64/machine/cangyao-rv64/p3_pcie_nested_bridge_graph \
    >"$tmpdir/qtest.p3-pcie-nested-bridge.log" 2>&1; then
    sed -n '1,160p' "$tmpdir/qtest.p3-pcie-nested-bridge.log" >&2
    fail "PCIe nested bridge graph test failed"
fi

if ! QTEST_QEMU_BINARY="$qemu_bin" \
    CANGYAO_IVSHMEM_SERVER="$ivshmem_server" \
    "$qtest_bin" -p /riscv64/machine/cangyao-rv64/p3_ivshmem_server_lifecycle \
    >"$tmpdir/qtest.ivshmem-lifecycle.log" 2>&1; then
    sed -n '1,160p' "$tmpdir/qtest.ivshmem-lifecycle.log" >&2
    fail "ivshmem helper lifecycle QTest failed"
fi

# SPI-NOR parts are the largest runtime_optional family.  These two paths raise
# them above bare qtree admission: every part must answer RDID with the JEDEC id
# declared in hw/block/m25p80.c, and an empty SSI bus must answer with zeroes so
# the readback cannot pass vacuously.
#
# The readback log is kept rather than discarded with $tmpdir: it carries one
# CANGYAO_QTEST_SPIFLASH_<part>_RDID= token per part, and those tokens are what
# scripts/check-cangyao-verification-matrix.sh redeems before it will promote a
# part to qemu_transport.  A claim with no surviving log is not redeemable.
for spi_nor_path in p3_spi_nor_jedec_readback p3_spi_nor_jedec_absent; do
    if ! QTEST_QEMU_BINARY="$qemu_bin" \
        CANGYAO_SPI_NOR_JEDEC_MATRIX="$jedec_matrix" \
        "$qtest_bin" -p "/riscv64/machine/cangyao-rv64/$spi_nor_path" \
        >"$tmpdir/qtest.$spi_nor_path.log" 2>&1; then
        sed -n '1,160p' "$tmpdir/qtest.$spi_nor_path.log" >&2
        fail "SPI-NOR JEDEC QTest failed: $spi_nor_path"
    fi
done
mkdir -p "$(dirname "$spi_nor_evidence")"
spi_nor_tmp=$(mktemp -- "$(dirname "$spi_nor_evidence")/.spi-nor.XXXXXX")
cp -- "$tmpdir/qtest.p3_spi_nor_jedec_readback.log" "$spi_nor_tmp"
if ! ln -- "$spi_nor_tmp" "$spi_nor_evidence" 2>/dev/null; then
    rm -f -- "$spi_nor_tmp"
    fail "refusing to replace SPI-NOR evidence path: $spi_nor_evidence"
fi
rm -f -- "$spi_nor_tmp"
spi_nor_tmp=
printf 'spi-nor readback evidence: %s\n' "$spi_nor_evidence"
# Bind the log to the exact binary that wrote it.  The matrix gate redeems the
# 135 per-part RDID tokens only against a log whose sidecar names the QEMU
# under test; without this, an unbound log could outlive a regression.
"$root_dir/scripts/cangyao-evidence-provenance.sh" \
    "$spi_nor_evidence" "$qemu_bin" check-cangyao-p3.sh

if ! QTEST_QEMU_BINARY="$qemu_bin" \
    "$qtest_bin" -p /riscv64/machine/cangyao-rv64/p3_runtime_admission_cleanup_failure \
    >"$tmpdir/qtest.runtime-admission-cleanup.log" 2>&1; then
    sed -n '1,160p' "$tmpdir/qtest.runtime-admission-cleanup.log" >&2
    fail "runtime-admission cleanup QTest failed"
fi

if ! QTEST_QEMU_BINARY="$qemu_bin" \
    "$qtest_bin" -p \
    /riscv64/machine/cangyao-rv64/p3_pvpanic_pci_guest_crash_notification \
    >"$tmpdir/qtest.pvpanic-pci-guest-crash-notification.log" 2>&1; then
    sed -n '1,160p' "$tmpdir/qtest.pvpanic-pci-guest-crash-notification.log" >&2
    fail "pvpanic-pci guest crash notification QTest failed"
fi

# Two independent passes over the external_dependency set.
#
# The host-resource probe below reports whether the operator supplied each
# model's backend.  A skipped prerequisite is intentionally only an accounting
# outcome; it never upgrades an external model to verified evidence.  On a host
# with none of these resources it probes nothing, which is why it is no longer
# the only pass:
#
# The external-gate check needs no host resources at all.  It proves each model
# exists, that cangyao-rv64 admits it onto a real parent bus, and that its own
# realize() refuses by name for the resource the catalog declares -- plus a
# live attach for the four models QEMU ships a backend for.
run_check external-gate "$root_dir/scripts/check-cangyao-external-gate.sh" \
    "$qemu_bin" "$external_gate" "$catalog"
run_check external-probes "$root_dir/scripts/check-cangyao-external-deps.sh" "$catalog"
awk '
    /^(ok|not ok) [0-9]+ - external_dependency:/ {
        line = $0
        sub(/^(ok|not ok) [0-9]+ - external_dependency:/, "", line)
        count = split(line, part, ":")
        if (count < 3 || part[1] == "" || part[3] !~ /^probe/) {
            printf "error: malformed external probe result: %s\\n", $0 > "/dev/stderr"
            failed = 1
            next
        }
        if (++seen[part[1]] != 1) {
            printf "error: duplicate external probe result for %s\\n", part[1] > "/dev/stderr"
            failed = 1
        }
        print part[1] "\t" ($0 ~ /# SKIP / ? "skipped" : "probed")
    }
    END { exit failed }
' "$tmpdir/external-probes.log" | LC_ALL=C sort -u > "$tmpdir/external-results.tsv" ||
    fail "external probe output is malformed"

awk -F '\t' \
    -v qtest_paths="$tmpdir/passed-qtest-paths" \
    -v external_results="$tmpdir/external-results.tsv" \
    -v runtime_matrix="$runtime_matrix" \
    -v jedec_matrix="$jedec_matrix" \
    -v pci_catalog="$pci_catalog" \
    -v external_gate="$external_gate" \
    -v manifest="$manifest" '
FILENAME == qtest_paths {
    passed_path[$1] = 1
    next
}
FILENAME == external_results {
    if (NF != 2 || ($2 != "probed" && $2 != "skipped")) {
        print "error: invalid external result row " $0 > "/dev/stderr"
        failed = 1
    } else {
        external_result[$1] = $2
    }
    next
}
FILENAME == runtime_matrix {
    if (FNR > 2) {
        if (NF != 4 || $1 == "" || $3 == "" || ++runtime_seen[$1] != 1) {
            print "error: invalid runtime admission identity while accounting: " $1 > "/dev/stderr"
            failed = 1
        }
        runtime_path[$1] = $3
    }
    next
}
FILENAME == jedec_matrix {
    if (FNR > 2 && $1 != "") {
        jedec_id[$1] = $3
    }
    next
}
FILENAME == pci_catalog {
    if (FNR > 2 && $1 != "") {
        pci_verdict[$1] = $2
        pci_identity[$1] = $3
    }
    next
}
FILENAME == external_gate {
    if (FNR > 2 && $1 != "") {
        gate_verdict[$1] = $2
        gate_evidence[$1] = $3
    }
    next
}
FILENAME == manifest {
    if (FNR > 3) {
        if (NF != 15 || ++manifest_seen[$4] != 1) {
            print "error: invalid manifest identity while accounting: " $4 > "/dev/stderr"
            failed = 1
        }
        manifest_qtest[$4] = $14
    }
    next
}
FNR <= 2 { next }
{
    name = $1
    status = $2
    catalog_status[name] = status
    evidence = $10
    rationale = $11
    if (++catalog_seen[name] != 1) {
        print "error: duplicate catalog identity while accounting: " name > "/dev/stderr"
        failed = 1
        next
    }
    if (!(name in manifest_qtest)) {
        print "error: unaccounted catalog model absent from manifest: " name > "/dev/stderr"
        failed = 1
        next
    }
    if (status == "machine_wired") {
        if (evidence !~ /\/riscv64\/machine\/cangyao-rv64\//) {
            print "error: machine_wired model lacks QTest evidence: " name > "/dev/stderr"
            failed = 1
        }
        path = ""
        if (match(evidence, /\/riscv64\/machine\/cangyao-rv64\/[A-Za-z0-9_.-]+/)) {
            path = substr(evidence, RSTART, RLENGTH)
        }
        if (manifest_qtest[name] != path || !(path in passed_path)) {
            print "error: machine_wired model has no passed exact QTest result: " name > "/dev/stderr"
            failed = 1
        }
        result = "machine_wired_pass"
        detail = path
        wired++
    } else if (status == "runtime_optional") {
        if (!(name in runtime_path)) {
            print "error: runtime_optional model is missing runtime admission mapping: " name > "/dev/stderr"
            failed = 1
        }
        if (manifest_qtest[name] != runtime_path[name]) {
            print "error: runtime_optional model has manifest/matrix admission mismatch: " name > "/dev/stderr"
            failed = 1
        }
        if (!(runtime_path[name] in passed_path)) {
            print "error: runtime_optional model has no passed exact admission QTest: " name > "/dev/stderr"
            failed = 1
        }
        result = "runtime_optional_admitted"
        # Admission is the floor, not the whole story: each runtime_optional
        # model also carries exactly one identity proof -- an RDID readback for
        # SPI-NOR parts, or a live ECAM/QOM probe for everything else.  Report
        # which one, and refuse to emit the admission-only wording for a model
        # that in fact has neither.
        if (name in jedec_id && name in pci_verdict) {
            print "error: runtime_optional model claims both JEDEC and PCI identity proofs: " name > "/dev/stderr"
            failed = 1
        }
        if (name in jedec_id) {
            detail = "qtree admission + JEDEC RDID readback over PL022 (id " jedec_id[name] "); guest function unverified"
        } else if (name in pci_verdict) {
            detail = "qtree admission + " pci_verdict[name] " (" pci_identity[name] "); guest function unverified"
        } else {
            print "error: runtime_optional model has no identity proof in either matrix: " name > "/dev/stderr"
            failed = 1
            detail = "QEMU construction and qtree admission only; guest function unverified"
        }
        runtime++
    } else if (status == "external_dependency") {
        if (!(name in external_result)) {
            print "error: external_dependency model has no probe result: " name > "/dev/stderr"
            failed = 1
        }
        if (manifest_qtest[name] != "-") {
            print "error: external_dependency model has an unsupported self-contained QTest claim: " name > "/dev/stderr"
            failed = 1
        }
        # The host-resource probe answers "did the operator supply the
        # backend"; the gate answers "is this model real and does it actually
        # demand that backend".  Report both, and refuse to describe a model as
        # merely skipped when it was in fact driven to its own refusal.
        if (!(name in gate_verdict)) {
            print "error: external_dependency model has no external-gate result: " name > "/dev/stderr"
            failed = 1
        }
        result = "external_dependency_probe_" external_result[name] "_unverified"
        # Say who supplied what.  The four attach rows stood up their own
        # backend, so "host prerequisite skipped" alone would read as a
        # contradiction next to "realized against a live backend".
        detail = gate_verdict[name] " (" gate_evidence[name] "); " \
            (external_result[name] == "probed" \
                ? "operator host prerequisite supplied" \
                : "no operator host prerequisite") \
            "; guest function unverified"
        external++
        if (external_result[name] == "probed") {
            external_probed++
        } else {
            external_skipped++
        }
    } else if (status == "not_applicable") {
        if (manifest_qtest[name] != "-" || evidence !~ ("^not_applicable:" name ":") ||
            rationale !~ /^architecture\/topology:/) {
            print "error: not_applicable model lacks topology-only accounting: " name > "/dev/stderr"
            failed = 1
        }
        result = "not_applicable_rationale"
        detail = rationale
        topology++
    } else {
        print "error: catalog model has unknown accounting status: " name > "/dev/stderr"
        failed = 1
        next
    }
    print name "\t" status "\t" result "\t" detail
    accounted++
}
END {
    for (name in manifest_qtest) {
        if (!(name in catalog_seen)) {
            print "error: unaccounted manifest-only model: " name > "/dev/stderr"
            failed = 1
        }
    }
    for (name in external_result) {
        if (!(name in catalog_seen) || catalog_status[name] != "external_dependency") {
            print "error: external probe emitted an unaccounted model: " name > "/dev/stderr"
            failed = 1
        }
    }
    for (name in runtime_path) {
        if (!(name in catalog_seen) || catalog_status[name] != "runtime_optional") {
            print "error: runtime admission matrix emitted an unaccounted non-runtime model: " name > "/dev/stderr"
            failed = 1
        }
    }
    for (name in gate_verdict) {
        if (!(name in catalog_seen) || catalog_status[name] != "external_dependency") {
            print "error: external-gate matrix emitted an unaccounted non-external model: " name > "/dev/stderr"
            failed = 1
        }
    }
    if (accounted != wired + runtime + external + topology) {
        print "error: P3 accounting did not emit exactly one result per catalog row" > "/dev/stderr"
        failed = 1
    }
    if (failed) {
        exit 1
    }
}
' "$tmpdir/passed-qtest-paths" "$tmpdir/external-results.tsv" "$runtime_matrix" \
    "$jedec_matrix" "$pci_catalog" "$external_gate" "$manifest" "$catalog" \
    | LC_ALL=C sort -t $'\t' -k1,1 > "$tmpdir/model-summary.tsv" ||
    fail "per-model P3 accounting failed"

summary_rows=$(wc -l < "$tmpdir/model-summary.tsv")
catalog_rows=$(awk 'NR > 2 { count++ } END { print count + 0 }' "$catalog")
[[ $summary_rows == "$catalog_rows" ]] ||
    fail "per-model summary has $summary_rows rows, expected $catalog_rows catalog records"

wired_verified=$(awk -F '\t' '$2 == "machine_wired" && $3 == "machine_wired_pass" { n++ } END { print n + 0 }' "$tmpdir/model-summary.tsv")
runtime_admitted=$(awk -F '\t' '$2 == "runtime_optional" && $3 == "runtime_optional_admitted" { n++ } END { print n + 0 }' "$tmpdir/model-summary.tsv")
external_total=$(awk -F '\t' '$2 == "external_dependency" { n++ } END { print n + 0 }' "$tmpdir/model-summary.tsv")
external_probed=$(awk -F '\t' '$2 == "external_dependency" && $3 == "external_dependency_probe_probed_unverified" { n++ } END { print n + 0 }' "$tmpdir/model-summary.tsv")
external_skipped=$(awk -F '\t' '$2 == "external_dependency" && $3 == "external_dependency_probe_skipped_unverified" { n++ } END { print n + 0 }' "$tmpdir/model-summary.tsv")
topology_total=$(awk -F '\t' '$2 == "not_applicable" && $3 == "not_applicable_rationale" { n++ } END { print n + 0 }' "$tmpdir/model-summary.tsv")

# Every runtime_optional model now carries evidence beyond bare admission, in
# one of two forms.  Report both subsets so the admission-only wording is not
# applied to models that were actually driven:
#   * SPI-NOR parts exchanged real RDID bytes over PL022
#     (p3_spi_nor_jedec_readback),
#   * the rest answered a live ECAM config-space read or a QOM-tree identity
#     check on their real parent bus (check-cangyao-pcie-catalog.sh).
# Neither is a guest driver data-path proof; those live in P4.
spi_nor_readback_total=$(awk -F '\t' 'NR > 2 && $1 != "" { n++ } END { print n + 0 }' "$jedec_matrix")
spi_nor_readback=$(awk -F '\t' 'NR > 2 && $2 == "ssi" { n++ } END { print n + 0 }' "$runtime_matrix")
default_spi_nor_readback=$((spi_nor_readback_total - spi_nor_readback))
pci_catalog_probed=$(awk -F '\t' 'NR > 2 && $1 != "" { n++ } END { print n + 0 }' "$pci_catalog")
unproven=$((runtime_admitted - spi_nor_readback - pci_catalog_probed))
[[ $unproven -ge 0 ]] ||
    fail "JEDEC ($spi_nor_readback) plus PCI catalog ($pci_catalog_probed) exceed the $runtime_admitted admitted runtime_optional models"

# The external set is now probed from the QEMU side regardless of what the host
# offers.  Keep the three outcomes separate: a live attach is real device
# operation, a gate refusal proves only that the model exists and demands its
# declared backend, and a machine rejection means no backend could ever help.
gate_attached=$(awk -F '\t' 'NR > 2 && $2 == "EXTERNAL_ATTACH_VERIFIED" { n++ } END { print n + 0 }' "$external_gate")
gate_refused=$(awk -F '\t' 'NR > 2 && $2 == "EXTERNAL_GATE_VERIFIED" { n++ } END { print n + 0 }' "$external_gate")
gate_rejected=$(awk -F '\t' 'NR > 2 && $2 == "MACHINE_REJECTED" { n++ } END { print n + 0 }' "$external_gate")
[[ $((gate_attached + gate_refused + gate_rejected)) -eq $external_total ]] ||
    fail "external-gate matrix accounts for $((gate_attached + gate_refused + gate_rejected)) models, expected $external_total"

printf 'Cangyao P3 per-model summary (QEMU-only; a gate refusal is not a working device):\n'
printf 'device_name\tstatus\tresult\tdetail\n'
cat "$tmpdir/model-summary.tsv"
printf 'Cangyao P3 verification passed (QEMU-only): machine_wired=%d verified (including %d default SPI-NOR with JEDEC RDID); runtime_optional=%d admitted (of which %d SPI-NOR parts also passed JEDEC RDID readback over PL022 and %d answered live ECAM/QOM identity probes; %d are construction/qtree only); external_dependency=%d probed (%d realized against a live backend, %d refused at their own external gate, %d rejected outright by the machine; host prerequisites supplied for %d, absent for %d); not_applicable=%d topology rationales; total=%d accounted.\n' \
    "$wired_verified" "$default_spi_nor_readback" "$runtime_admitted" "$spi_nor_readback" \
    "$pci_catalog_probed" "$unproven" "$external_total" "$gate_attached" \
    "$gate_refused" "$gate_rejected" "$external_probed" \
    "$external_skipped" "$topology_total" "$summary_rows"
