#!/usr/bin/env bash
#
# Guard the PCI/bus catalog matrix that raises the non-SPI-NOR runtime_optional
# models above bare qtree admission.
#
# The harness (scripts/cangyao-pcie-catalog.py) takes its model list from a
# file, so on its own it can only prove that whatever it happened to be handed
# answered config space.  Nothing stops that list from silently shrinking.  This
# gate closes that hole by deriving the expected set instead of trusting one:
#
#   1. the swept set is exactly the runtime_optional models the admission matrix
#      routes through a non-"ssi" fixture (the "ssi" family is covered by
#      check-cangyao-spi-nor-jedec.sh, whose RDID readback is a stronger proof),
#   2. the golden matrix covers exactly that set -- no extra rows, none missing,
#   3. each model's verdict matches the fixture the admission matrix assigns it,
#      so a device cannot be quietly downgraded from an ECAM identity read to a
#      mere QOM-tree existence check, and
#   4. every model reproduces its recorded verdict and identity exactly, via a
#      live ECAM/QOM probe against the real gpex host bridge.
#
# Scope, stated honestly: this is a QEMU-side proof.  It shows each model
# constructs on the machine's real PCIe host bridge and answers with the
# identity it declares.  It is NOT a guest driver data-path proof -- those live
# in check-cangyao-p4.sh, and several models here (e1000e, nec-usb-xhci,
# virtio-{blk,net,rng}-pci) additionally carry one.
set -euo pipefail

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
root_dir=$(cd "$script_dir/.." && pwd)
qemu_bin=${1:-"$root_dir/build/qemu-system-riscv64"}
catalog=${2:-"$script_dir/cangyao-pci-catalog.tsv"}
admission=${3:-"$script_dir/cangyao-runtime-admission.tsv"}

[[ -x $qemu_bin ]] || { printf 'error: QEMU binary is not executable: %s\n' "$qemu_bin" >&2; exit 1; }
for input in "$catalog" "$admission"; do
    [[ -f $input ]] || { printf 'error: required input does not exist: %s\n' "$input" >&2; exit 1; }
done

workdir=$(mktemp -d "${TMPDIR:-/tmp}/cangyao-pci-catalog.XXXXXX")
trap 'rm -rf -- "$workdir"' EXIT

# Which verdict each admission fixture must produce.  The mapping is 1:1 by
# construction: the fixture decides how the harness reaches the device, and that
# in turn decides what kind of evidence is obtainable.
declare -A fixture_verdict=(
    [pcie]=ECAM_CONFIG_VERIFIED
    [usb]=USB_ATTACH_VERIFIED
    [virtio]=VIRTIO_CORE_VERIFIED
    [ide]=BUS_CHILD_VERIFIED
    [hda]=BUS_CHILD_VERIFIED
    [sd]=BUS_CHILD_VERIFIED
    [scsi]=BUS_CHILD_VERIFIED
    [i2c]=BUS_CHILD_VERIFIED
    [ufs]=BUS_CHILD_VERIFIED
    [nvme-ns]=BUS_CHILD_VERIFIED
    [nvme-subsys]=BUS_CHILD_VERIFIED
    [industrypack]=BUS_CHILD_VERIFIED
    [virtio-serial]=BUS_CHILD_VERIFIED
)

awk -F '\t' '
    NR == 1 { if ($0 != "# cangyao-pci-catalog-matrix-v1") { print "error: expected schema marker cangyao-pci-catalog-matrix-v1" > "/dev/stderr"; exit 1 } next }
    NR == 2 { if ($0 != "model\tverdict\tidentity") { print "error: catalog header does not match the v1 schema" > "/dev/stderr"; exit 1 } next }
    {
        if (NF != 3 || $1 == "" || $2 == "" || $3 == "") {
            printf "error: malformed catalog row: %s\n", $0 > "/dev/stderr"
            fail = 1
            next
        }
        if (++seen[$1] != 1) {
            printf "error: duplicate catalog record for %s\n", $1 > "/dev/stderr"
            fail = 1
        }
        if ($2 !~ /^(ECAM_CONFIG_VERIFIED|BUS_CHILD_VERIFIED|USB_ATTACH_VERIFIED|VIRTIO_CORE_VERIFIED)$/) {
            printf "error: unknown verdict %s for %s\n", $2, $1 > "/dev/stderr"
            fail = 1
        }
        # An ECAM verdict must carry a real vendor:device and class code; this
        # is what stops a row degrading into an unfalsifiable free-text note.
        if ($2 == "ECAM_CONFIG_VERIFIED" &&
            $3 !~ /^[0-9a-f][0-9a-f][0-9a-f][0-9a-f]:[0-9a-f][0-9a-f][0-9a-f][0-9a-f] class=[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]/) {
            printf "error: %s claims ECAM verification without a vendor:device class= identity: %s\n", $1, $3 > "/dev/stderr"
            fail = 1
        }
    }
    END { if (NR < 3 || fail) exit 1 }
' "$catalog" || { printf 'error: PCI catalog matrix schema is invalid\n' >&2; exit 1; }

awk -F '\t' 'NR > 2 { print $1 }' "$catalog" | LC_ALL=C sort -u > "$workdir/catalog-names"
awk -F '\t' 'NR > 2 && $2 != "ssi" { print $1 }' "$admission" | LC_ALL=C sort -u > "$workdir/expected-names"

status=0
while IFS= read -r name; do
    printf 'error: catalog record is not a non-ssi runtime model: %s\n' "$name" >&2
    status=1
done < <(LC_ALL=C comm -23 "$workdir/catalog-names" "$workdir/expected-names")
while IFS= read -r name; do
    printf 'error: non-ssi runtime model missing from the catalog: %s\n' "$name" >&2
    status=1
done < <(LC_ALL=C comm -13 "$workdir/catalog-names" "$workdir/expected-names")
[[ $status -eq 0 ]] || exit 1

# Verdict must follow from the fixture, not from whatever the sweep produced.
while IFS=$'\t' read -r name fixture; do
    want=${fixture_verdict[$fixture]:-}
    if [[ -z $want ]]; then
        printf 'error: admission fixture %s (%s) has no expected catalog verdict\n' \
            "$fixture" "$name" >&2
        status=1
        continue
    fi
    got=$(awk -F '\t' -v n="$name" 'NR > 2 && $1 == n { print $2 }' "$catalog")
    if [[ $got != "$want" ]]; then
        printf 'error: %s rides the %s fixture so it must be %s, but the catalog says %s\n' \
            "$name" "$fixture" "$want" "$got" >&2
        status=1
    fi
done < <(awk -F '\t' 'NR > 2 && $2 != "ssi" { print $1 "\t" $2 }' "$admission")
[[ $status -eq 0 ]] || exit 1

cp "$workdir/expected-names" "$workdir/models"
python3 "$script_dir/cangyao-pcie-catalog.py" \
    --qemu "$qemu_bin" \
    --models "$workdir/models" \
    --expect "$catalog" \
    > "$workdir/sweep.log" 2>&1 ||
    { sed -n '1,200p' "$workdir/sweep.log" >&2
      printf 'error: PCI catalog sweep did not reproduce the golden matrix\n' >&2
      exit 1; }

printf 'PCI catalog check passed: models=%s ecam=%s bus_child=%s usb=%s virtio_core=%s\n' \
    "$(wc -l < "$workdir/catalog-names")" \
    "$(awk -F '\t' 'NR > 2 && $2 == "ECAM_CONFIG_VERIFIED" { n++ } END { print n + 0 }' "$catalog")" \
    "$(awk -F '\t' 'NR > 2 && $2 == "BUS_CHILD_VERIFIED" { n++ } END { print n + 0 }' "$catalog")" \
    "$(awk -F '\t' 'NR > 2 && $2 == "USB_ATTACH_VERIFIED" { n++ } END { print n + 0 }' "$catalog")" \
    "$(awk -F '\t' 'NR > 2 && $2 == "VIRTIO_CORE_VERIFIED" { n++ } END { print n + 0 }' "$catalog")"
