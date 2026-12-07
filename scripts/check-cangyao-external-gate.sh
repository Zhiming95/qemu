#!/usr/bin/env bash
#
# Guard the external-gate matrix that finally probes the external_dependency
# models instead of skipping them.
#
# check-cangyao-external-deps.sh accounts for these models by testing whether
# the operator supplied the host resource each one needs.  That is worth
# keeping -- it is the only thing that can ever exercise the real backend --
# but on a host with no vhost-scsi node, no VFIO group and no SG_IO target it
# probes nothing, and P3 reported all 55 as "skipped".
#
# This gate closes that hole from the QEMU side.  For every external_dependency
# model it asserts the *gate itself*: the type exists, cangyao-rv64 puts it on
# a real parent bus, its own realize() runs, and it refuses by name for the
# external resource the catalog declares.  Four models go further and realize
# for real against contrib/vhost-user-blk.
#
# As with the PCI catalog gate, the expected set is derived rather than
# trusted:
#
#   1. the probed set is exactly the catalog's external_dependency rows,
#   2. the golden matrix covers exactly that set -- no extra rows, none
#      missing,
#   3. each verdict carries evidence of the shape that verdict requires, so a
#      row cannot decay into an unfalsifiable free-text note, and
#   4. every model reproduces its recorded verdict and evidence exactly.
#
# Before any of that, the harness self-test pushes a model with no external
# dependency (virtio-net-pci) through the same code path and requires that it
# is NOT reported as gated.  Without that control, a QEMU that rejected
# everything would score 55/55.
#
# Scope, stated honestly: this is a QEMU-side model probe.  It is NOT a claim
# that any of these devices works once its backend is supplied, and NOT a guest
# driver proof.
set -euo pipefail

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
root_dir=$(cd "$script_dir/.." && pwd)
qemu_bin=${1:-"$root_dir/build/qemu-system-riscv64"}
matrix=${2:-"$script_dir/cangyao-external-gate.tsv"}
catalog=${3:-"$script_dir/cangyao-model-catalog.tsv"}
backend=${CANGYAO_VHOST_USER_BLK:-"$(dirname "$qemu_bin")/contrib/vhost-user-blk/vhost-user-blk"}

[[ -x $qemu_bin ]] || { printf 'error: QEMU binary is not executable: %s\n' "$qemu_bin" >&2; exit 1; }
[[ -x $backend ]] || {
    printf 'error: vhost-user-blk helper is not executable: %s\n' "$backend" >&2
    printf '       build it with: ninja -C build contrib/vhost-user-blk/vhost-user-blk\n' >&2
    exit 1
}
for input in "$matrix" "$catalog"; do
    [[ -f $input ]] || { printf 'error: required input does not exist: %s\n' "$input" >&2; exit 1; }
done

workdir=$(mktemp -d "${TMPDIR:-/tmp}/cangyao-external-gate.XXXXXX")
trap 'rm -rf -- "$workdir"' EXIT

awk -F '\t' '
    NR == 1 { if ($0 != "# cangyao-external-gate-matrix-v1") { print "error: expected schema marker cangyao-external-gate-matrix-v1" > "/dev/stderr"; exit 1 } next }
    NR == 2 { if ($0 != "model\tverdict\tevidence") { print "error: matrix header does not match the v1 schema" > "/dev/stderr"; exit 1 } next }
    {
        if (NF != 3 || $1 == "" || $2 == "" || $3 == "") {
            printf "error: malformed matrix row: %s\n", $0 > "/dev/stderr"
            fail = 1
            next
        }
        if (++seen[$1] != 1) {
            printf "error: duplicate matrix record for %s\n", $1 > "/dev/stderr"
            fail = 1
        }
        if ($2 !~ /^(EXTERNAL_GATE_VERIFIED|EXTERNAL_ATTACH_VERIFIED|MACHINE_REJECTED)$/) {
            printf "error: unknown verdict %s for %s\n", $2, $1 > "/dev/stderr"
            fail = 1
        }
        # A gate verdict must quote the refusal the model actually produced.
        # "via <wrapper>;" is allowed only for the transport-independent cores,
        # which cangyao-rv64 can reach no other way.
        if ($2 == "EXTERNAL_GATE_VERIFIED" &&
            $3 !~ /^(via [A-Za-z0-9_.-]+; )?refused: .+/) {
            printf "error: %s claims a gate without quoting its refusal: %s\n", $1, $3 > "/dev/stderr"
            fail = 1
        }
        # An attach verdict is the strong one, so it must carry the PCI
        # identity that was read back off the live device.
        if ($2 == "EXTERNAL_ATTACH_VERIFIED" &&
            $3 !~ /[0-9a-f][0-9a-f][0-9a-f][0-9a-f]:[0-9a-f][0-9a-f][0-9a-f][0-9a-f] class=[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]$/) {
            printf "error: %s claims a live attach without a vendor:device class= identity: %s\n", $1, $3 > "/dev/stderr"
            fail = 1
        }
        # MACHINE_REJECTED says no host resource could ever help, so it must
        # cite the machine refusing the type rather than a backend refusal.
        if ($2 == "MACHINE_REJECTED" && $3 !~ /^refused: Parameter .driver. expects /) {
            printf "error: %s claims machine rejection without the machine s refusal: %s\n", $1, $3 > "/dev/stderr"
            fail = 1
        }
    }
    END { if (NR < 3 || fail) exit 1 }
' "$matrix" || { printf 'error: external-gate matrix schema is invalid\n' >&2; exit 1; }

awk -F '\t' 'NR > 2 { print $1 }' "$matrix" | LC_ALL=C sort -u > "$workdir/matrix-names"
awk -F '\t' 'NR > 2 && $2 == "external_dependency" { print $1 }' "$catalog" |
    LC_ALL=C sort -u > "$workdir/expected-names"
[[ -s $workdir/expected-names ]] ||
    { printf 'error: catalog has no external_dependency models\n' >&2; exit 1; }

status=0
while IFS= read -r name; do
    printf 'error: matrix record is not an external_dependency model: %s\n' "$name" >&2
    status=1
done < <(LC_ALL=C comm -23 "$workdir/matrix-names" "$workdir/expected-names")
while IFS= read -r name; do
    printf 'error: external_dependency model missing from the matrix: %s\n' "$name" >&2
    status=1
done < <(LC_ALL=C comm -13 "$workdir/matrix-names" "$workdir/expected-names")
[[ $status -eq 0 ]] || exit 1

python3 "$script_dir/cangyao-external-gate.py" --qemu "$qemu_bin" --self-test \
    > "$workdir/self-test.log" 2>&1 ||
    { sed -n '1,80p' "$workdir/self-test.log" >&2
      printf 'error: external-gate self-test failed; the probe may be vacuous\n' >&2
      exit 1; }

cp "$workdir/expected-names" "$workdir/models"
python3 "$script_dir/cangyao-external-gate.py" \
    --qemu "$qemu_bin" \
    --models "$workdir/models" \
    --backend "$backend" \
    --expect "$matrix" \
    > "$workdir/sweep.log" 2>&1 ||
    { sed -n '1,200p' "$workdir/sweep.log" >&2
      printf 'error: external-gate sweep did not reproduce the golden matrix\n' >&2
      exit 1; }

printf 'external gate check passed: models=%s attach=%s gate=%s machine_rejected=%s\n' \
    "$(wc -l < "$workdir/matrix-names")" \
    "$(awk -F '\t' 'NR > 2 && $2 == "EXTERNAL_ATTACH_VERIFIED" { n++ } END { print n + 0 }' "$matrix")" \
    "$(awk -F '\t' 'NR > 2 && $2 == "EXTERNAL_GATE_VERIFIED" { n++ } END { print n + 0 }' "$matrix")" \
    "$(awk -F '\t' 'NR > 2 && $2 == "MACHINE_REJECTED" { n++ } END { print n + 0 }' "$matrix")"
