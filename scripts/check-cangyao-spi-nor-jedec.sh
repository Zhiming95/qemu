#!/usr/bin/env bash
#
# Guard the SPI-NOR JEDEC matrix used by the Cangyao P3 readback proof:
#   1. it must be byte-identical to what the generator derives from
#      hw/block/m25p80.c (so the golden ids can never silently drift), and
#   2. it must cover every SSI flash in the model catalog, including a model
#      promoted from runtime_optional to a default machine-wired instance.
set -euo pipefail

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
jedec=${1:-"$script_dir/cangyao-spi-nor-jedec.tsv"}
admission=${2:-"$script_dir/cangyao-runtime-admission.tsv"}
model=${3:-"$script_dir/../hw/block/m25p80.c"}
catalog=${4:-"$script_dir/cangyao-model-catalog.tsv"}

for input in "$jedec" "$admission" "$model" "$catalog"; do
    [[ -f $input ]] || { printf 'error: required input does not exist: %s\n' "$input" >&2; exit 1; }
done

expected=$(mktemp)
jedec_names=$(mktemp)
ssi_names=$(mktemp)
catalog_ssi_names=$(mktemp)
cleanup() { rm -f "$expected" "$jedec_names" "$ssi_names" "$catalog_ssi_names"; }
trap cleanup EXIT

"$script_dir/generate-cangyao-spi-nor-jedec-matrix.sh" "$model" > "$expected"
if ! cmp -s "$expected" "$jedec"; then
    diff -u "$jedec" "$expected" || true
    printf 'error: SPI-NOR JEDEC matrix is stale; regenerate it with scripts/generate-cangyao-spi-nor-jedec-matrix.sh\n' >&2
    exit 1
fi

awk -F '\t' '
    NR == 1 { if ($0 != "# cangyao-spi-nor-jedec-matrix-v1") fail = 1; next }
    NR == 2 { if ($0 != "part_name\tid_len\tid_bytes" || NF != 3) fail = 1; next }
    {
        if (NF != 3 || $1 == "" || ++seen[$1] != 1 ||
            $2 !~ /^[0-9]+$/ || $2 + 0 > 6 ||
            $3 !~ /^[0-9a-f][0-9a-f](:[0-9a-f][0-9a-f]){5}$/) {
            printf "error: malformed JEDEC row: %s\n", $0 > "/dev/stderr"
            fail = 1
        }
        if ($2 + 0 == 0) zero_id++
    }
    END {
        if (NR < 3 || fail) exit 1
        # at25128a-nonjedec and at25256a-nonjedec declare jedec_id 0; any other
        # zero-id part would make the RDID proof vacuous without notice.
        if (zero_id != 2) {
            printf "error: unexpected zero-id part count: %d (expected 2)\n", zero_id > "/dev/stderr"
            exit 1
        }
    }
' "$jedec" || { printf 'error: SPI-NOR JEDEC matrix schema is invalid\n' >&2; exit 1; }

awk -F '\t' 'NR > 2 { print $1 }' "$jedec" | LC_ALL=C sort -u > "$jedec_names"
awk -F '\t' 'NR > 2 && $2 == "ssi" { print $1 }' "$admission" | LC_ALL=C sort -u > "$ssi_names"
awk -F '\t' 'NR > 2 && $4 == "SSI child" &&
    ($2 == "runtime_optional" || $2 == "machine_wired") { print $1 }' \
    "$catalog" | LC_ALL=C sort -u > "$catalog_ssi_names"

status=0
while IFS= read -r name; do
    printf 'error: JEDEC matrix part is not an SSI runtime model: %s\n' "$name" >&2
    status=1
done < <(comm -23 "$jedec_names" "$catalog_ssi_names")
while IFS= read -r name; do
    printf 'error: SSI runtime model missing from JEDEC matrix: %s\n' "$name" >&2
    status=1
done < <(comm -13 "$jedec_names" "$catalog_ssi_names")
[[ $status -eq 0 ]] || exit 1

printf 'SPI-NOR JEDEC matrix check passed: parts=%s zero_id=2 runtime_ssi=%s catalog_ssi=%s\n' \
    "$(wc -l < "$jedec_names")" "$(wc -l < "$ssi_names")" \
    "$(wc -l < "$catalog_ssi_names")"
