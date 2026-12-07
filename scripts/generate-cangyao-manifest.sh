#!/usr/bin/env bash
set -euo pipefail

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
repo_root=$(cd "$script_dir/.." && pwd)
QEMU_BIN="${1:-$repo_root/build/qemu-system-riscv64}"
CATALOG="${2:-$script_dir/cangyao-model-catalog.tsv}"
RUNTIME_MATRIX="${3:-$script_dir/cangyao-runtime-admission.tsv}"
HELP_NAMES="$(mktemp)"

cleanup() {
    rm -f "$HELP_NAMES"
}
trap cleanup EXIT

if [[ ! -x "$QEMU_BIN" ]]; then
    printf 'error: QEMU binary is not executable: %s\n' "$QEMU_BIN" >&2
    exit 1
fi

"$script_dir/check-cangyao-catalog.sh" "$QEMU_BIN" "$CATALOG" >/dev/null
"$script_dir/generate-cangyao-runtime-admission-matrix.sh" "$CATALOG" |
    cmp -s - "$RUNTIME_MATRIX" || {
        printf 'error: runtime admission matrix is stale: %s\n' "$RUNTIME_MATRIX" >&2
        exit 1
    }

LC_ALL=C "$QEMU_BIN" -device help | awk '
    /^name / {
        name = $0
        sub(/^name "/, "", name)
        sub(/".*$/, "", name)
        print name
    }
' | LC_ALL=C sort -u > "$HELP_NAMES"

printf '# Cangyao QEMU model manifest\n'
printf '%s%s\n' \
    '# Generated from the configured RISC-V QEMU binary -device help and ' \
    'scripts/cangyao-model-catalog.tsv; do not edit.'
printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
    source_file kconfig_symbol qom_type device_type model_class status \
    transport parent_bus mmio_or_bar irq_or_msi backend_or_child_bus \
    required_properties architecture_dependency qtest rationale

awk -F '\t' '
    NR == FNR {
        if (FNR > 2) {
            wanted[$1] = 1
        }
        next
    }
    { help[$1] = 1 }
    END {
        for (name in wanted) {
            if (name !~ /^machine-internal:/ && !(name in help)) {
                print "error: catalog device absent from QEMU -device help: " name > "/dev/stderr"
                failed = 1
            }
        }
        if (failed) {
            exit 1
        }
    }
' "$CATALOG" "$HELP_NAMES"

awk -F '\t' '
    BEGIN { OFS = "\t" }
    FILENAME == ARGV[1] {
        if (FNR > 2) {
            runtime_qtest[$1] = $3
        }
        next
    }
    FNR <= 2 { next }
    {
        qtest = runtime_qtest[$1]
        if (qtest == "") {
            qtest = "-"
        }
        if (qtest == "-" && match($10, /\/riscv64\/machine\/cangyao-rv64\/[A-Za-z0-9_.-]+/)) {
            qtest = substr($10, RSTART, RLENGTH)
        }
        print $3, "-", $1, $1, $4, $2, $4, $5, $6, $7, $8, $9,
              "riscv64-softmmu", qtest, $11
    }
' "$RUNTIME_MATRIX" "$CATALOG" | LC_ALL=C sort -t $'\t' -k4,4
