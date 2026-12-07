#!/usr/bin/env bash
set -euo pipefail

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
repo_root=$(cd "$script_dir/.." && pwd)
QEMU_BIN="${1:-$repo_root/build/qemu-system-riscv64}"
MANIFEST="${2:-$repo_root/docs/cangyao-qemu-model-manifest.tsv}"
CATALOG="${3:-$script_dir/cangyao-model-catalog.tsv}"
RUNTIME_MATRIX="${4:-$script_dir/cangyao-runtime-admission.tsv}"
TMP_MANIFEST="$(mktemp)"

cleanup() {
    rm -f "$TMP_MANIFEST"
}
trap cleanup EXIT

if [[ ! -f "$MANIFEST" ]]; then
    printf 'error: manifest does not exist: %s\n' "$MANIFEST" >&2
    exit 1
fi

awk -F '\t' '
BEGIN {
    header = "source_file\tkconfig_symbol\tqom_type\tdevice_type\tmodel_class\tstatus\ttransport\tparent_bus\tmmio_or_bar\tirq_or_msi\tbackend_or_child_bus\trequired_properties\tarchitecture_dependency\tqtest\trationale"
}
NR == 1 {
    if ($0 != "# Cangyao QEMU model manifest") {
        print "error: manifest schema marker is invalid" > "/dev/stderr"
        failed = 1
    }
    next
}
NR == 2 { next }
NR == 3 {
    if ($0 != header || NF != 15) {
        print "error: manifest header is not the required 15-column schema" > "/dev/stderr"
        failed = 1
    }
    next
}
{
    if (NF != 15) {
        print "error: manifest row " NR " has " NF " fields, expected 15" > "/dev/stderr"
        failed = 1
        next
    }
    name = $4
    status = $6
    if (name == "" || ++seen[name] != 1) {
        print "error: manifest row " NR " has an empty or duplicate device identity" > "/dev/stderr"
        failed = 1
    }
    if (status !~ /^(machine_wired|runtime_optional|external_dependency|not_applicable)$/) {
        print "error: manifest row " NR " has unknown status " status > "/dev/stderr"
        failed = 1
    }
    if ($15 == "" || $15 == "-") {
        print "error: manifest record " name " has no rationale" > "/dev/stderr"
        failed = 1
    }
    if ($13 != "riscv64-softmmu") {
        print "error: manifest record " name " has unexpected architecture dependency" > "/dev/stderr"
        failed = 1
    }
    if ($14 != "-" && $14 !~ /^\/riscv64\/machine\/cangyao-rv64\/[A-Za-z0-9_.-]+$/) {
        print "error: manifest record " name " has invalid QTest path " $14 > "/dev/stderr"
        failed = 1
    }
    if (status == "machine_wired" && ($1 !~ /^hw\// || $14 == "-")) {
        print "error: machine_wired manifest record " name " lacks construction source or QTest evidence" > "/dev/stderr"
        failed = 1
    }
    if (status == "runtime_optional" && ($8 == "" || $8 == "-")) {
        print "error: runtime_optional manifest record " name " lacks attachment graph" > "/dev/stderr"
        failed = 1
    }
    if (status == "external_dependency" && $11 !~ /^prerequisite:[^;]+; probe:[^;]+$/) {
        print "error: external_dependency manifest record " name " lacks prerequisite/probe" > "/dev/stderr"
        failed = 1
    }
    if (status == "not_applicable" && $15 !~ /^architecture\/topology:/) {
        print "error: not_applicable manifest record " name " lacks architecture/topology rationale" > "/dev/stderr"
        failed = 1
    }
    if (previous != "" && name <= previous) {
        print "error: manifest device identities are not strictly sorted at " name > "/dev/stderr"
        failed = 1
    }
    previous = name
}
END {
    if (NR < 4) {
        print "error: manifest has no records" > "/dev/stderr"
        failed = 1
    }
    exit failed
}
' "$MANIFEST"

LC_ALL=C "$script_dir/generate-cangyao-manifest.sh" "$QEMU_BIN" "$CATALOG" "$RUNTIME_MATRIX" > "$TMP_MANIFEST"
if ! cmp -s "$TMP_MANIFEST" "$MANIFEST"; then
    diff -u "$MANIFEST" "$TMP_MANIFEST" || true
    printf 'error: manifest is stale; regenerate it with scripts/generate-cangyao-manifest.sh\n' >&2
    exit 1
fi
