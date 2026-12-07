#!/usr/bin/env bash
set -euo pipefail

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
catalog=${1:-"$script_dir/cangyao-model-catalog.tsv"}
matrix=${2:-"$script_dir/cangyao-runtime-admission.tsv"}
manifest=${3:-"$script_dir/../docs/cangyao-qemu-model-manifest.tsv"}

expected=$(mktemp)
actual=$(mktemp)
expected_names=$(mktemp)
actual_names=$(mktemp)
cleanup() { rm -f "$expected" "$actual" "$expected_names" "$actual_names"; }
trap cleanup EXIT

"$script_dir/generate-cangyao-runtime-admission-matrix.sh" "$catalog" > "$expected"
if ! cmp -s "$expected" "$matrix"; then
    awk -F '\t' 'NR > 2 { print $1 }' "$expected" | LC_ALL=C sort -u > "$expected_names"
    awk -F '\t' 'NR > 2 { print $1 }' "$matrix" | LC_ALL=C sort -u > "$actual_names"
    while IFS= read -r name; do
        printf 'error: runtime model missing from matrix: %s\n' "$name" >&2
    done < <(comm -23 "$expected_names" "$actual_names")
    while IFS= read -r name; do
        printf 'error: non-runtime matrix model: %s\n' "$name" >&2
    done < <(comm -13 "$expected_names" "$actual_names")
    diff -u "$matrix" "$expected" || true
    printf 'error: runtime admission matrix is stale; regenerate it with scripts/generate-cangyao-runtime-admission-matrix.sh\n' >&2
    exit 1
fi

awk -F '\t' '
    NR == 1 { if ($0 != "# cangyao-runtime-admission-matrix-v1") fail = 1; next }
    NR == 2 { if ($0 != "device_name\tfixture\tqtest_path\tadmission_boundary" || NF != 4) fail = 1; next }
    {
        if (NF != 4 || $1 == "" || ++seen[$1] != 1 ||
            $3 != "/riscv64/machine/cangyao-rv64/p3_runtime_admission" ||
            $4 != "QEMU construction and qtree admission only") {
            fail = 1
        }
    }
    END { if (NR < 3 || fail) exit 1 }
' "$matrix" || { printf 'error: runtime admission matrix schema is invalid\n' >&2; exit 1; }

awk -F '\t' '
    FILENAME == ARGV[1] { if (FNR > 2 && $2 == "runtime_optional") want[$1] = 1; next }
    FILENAME == ARGV[2] { if (FNR > 2) got[$1] = $3; next }
    FILENAME == ARGV[3] { if (FNR > 3) manifest[$4] = $14; next }
    END {
        for (name in want) {
            if (!(name in got)) { print "error: runtime model missing from matrix: " name > "/dev/stderr"; fail = 1 }
            else if (got[name] != "/riscv64/machine/cangyao-rv64/p3_runtime_admission") { print "error: runtime model has non-exact path: " name > "/dev/stderr"; fail = 1 }
            else if (manifest[name] != got[name]) { print "error: manifest/matrix path mismatch: " name > "/dev/stderr"; fail = 1 }
        }
        for (name in got) if (!(name in want)) { print "error: non-runtime matrix model: " name > "/dev/stderr"; fail = 1 }
        if (length(want) != length(got)) { print "error: runtime matrix count mismatch: catalog=" length(want) " matrix=" length(got) > "/dev/stderr"; fail = 1 }
        exit fail
    }
' "$catalog" "$matrix" "$manifest"

runtime_count=$(awk -F '\t' 'NR > 2 && $2 == "runtime_optional" { count++ } END { print count + 0 }' "$catalog")
printf 'runtime admission matrix check passed: runtime_optional=%s exact_paths=%s\n' "$runtime_count" "$runtime_count"
