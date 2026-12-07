#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Read-only host capability audit for Cangyao external passthrough lanes.
# It never opens, claims, resets, binds, unbinds, or passes a host device.
set -euo pipefail

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
root_dir=$(cd "$script_dir/.." && pwd)
run_id=$(date -u +%Y%m%dT%H%M%SZ)-$$
evidence_dir=${CANGYAO_HOST_AUDIT_DIR:-$root_dir/.omo/evidence/cangyao-host-passthrough/$run_id}

umask 077
mkdir -p "$evidence_dir"
metadata="$evidence_dir/metadata.tsv"
capabilities="$evidence_dir/capabilities.tsv"
summary="$evidence_dir/summary.txt"

{
    printf '# cangyao-host-passthrough-capabilities-v1\n'
    printf 'key\tvalue\n'
    printf 'timestamp_utc\t%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    printf 'uid\t%s\n' "$(id -u)"
    printf 'gid\t%s\n' "$(id -g)"
    printf 'user\t%s\n' "$(id -un)"
    printf 'kernel\t%s\n' "$(uname -srvm)"
    printf 'qemu_binary\t%s\n' "${CANGYAO_QEMU_BINARY:-$root_dir/build/qemu-system-riscv64}"
} >"$metadata"

printf '# cangyao-host-passthrough-capabilities-v1\n' >"$capabilities"
printf 'capability\tstatus\tevidence\tinterpretation\n' >>"$capabilities"

record()
{
    local capability=$1 status=$2 evidence=$3 interpretation=$4
    printf '%s\t%s\t%s\t%s\n' "$capability" "$status" "$evidence" "$interpretation" >>"$capabilities"
}

node_mode_owner()
{
    local node=$1
    stat -c 'path=%n mode=%a type=%F owner=%U:%G major=%t minor=%T' -- "$node" 2>/dev/null ||
        printf 'path=%s missing' "$node"
}

vfio_control='absent'
vfio_groups=0
if [[ -c /dev/vfio/vfio ]]; then
    vfio_control=$(node_mode_owner /dev/vfio/vfio)
    vfio_groups=$(find /dev/vfio -mindepth 1 -maxdepth 1 -type c -name '[0-9]*' -printf '%f\n' 2>/dev/null | LC_ALL=C sort | wc -l)
fi
printf 'vfio_control\t%s\n' "$vfio_control" >>"$metadata"
printf 'vfio_group_count\t%s\n' "$vfio_groups" >>"$metadata"
if [[ -c /dev/vfio/vfio && $vfio_groups -gt 0 ]]; then
    record vfio_group PASS "$(node_mode_owner /dev/vfio/vfio);groups=$vfio_groups" \
        'VFIO control and group nodes are visible; no group was opened or assigned.'
else
    record vfio_group BLOCKED "$(node_mode_owner /dev/vfio/vfio);groups=$vfio_groups" \
        'VFIO assignment cannot be validated without an explicit host IOMMU group.'
fi

usb_nodes=()
if [[ -d /dev/bus/usb ]]; then
    while IFS= read -r node; do usb_nodes+=("$node"); done < <(
        find /dev/bus/usb -mindepth 2 -maxdepth 2 -type c -readable -print 2>/dev/null | LC_ALL=C sort)
fi
printf 'usb_readable_node_count\t%s\n' "${#usb_nodes[@]}" >>"$metadata"
if ((${#usb_nodes[@]} > 0)); then
    record usb_host VISIBLE "count=${#usb_nodes[@]};first=${usb_nodes[0]}" \
        'Readable USB bus nodes are visible; no device was selected or claimed.'
else
    record usb_host BLOCKED 'count=0' \
        'No readable USB device node is visible; an explicit authorized host USB target is required.'
fi

sg_nodes=()
while IFS= read -r node; do sg_nodes+=("$node"); done < <(
    find /dev -maxdepth 1 -type c -name 'sg*' -readable -writable -print 2>/dev/null | LC_ALL=C sort)
printf 'sg_io_read_write_node_count\t%s\n' "${#sg_nodes[@]}" >>"$metadata"
if ((${#sg_nodes[@]} > 0)); then
    record sg_io PASS "count=${#sg_nodes[@]};first=${sg_nodes[0]}" \
        'A readable/writable SG node is visible; no SG_IO ioctl was issued.'
else
    record sg_io BLOCKED 'count=0' \
        'No readable/writable /dev/sg* node is visible; SG_IO cannot be validated on this host.'
fi

input_nodes=()
while IFS= read -r node; do input_nodes+=("$node"); done < <(
    find /dev/input -maxdepth 1 -type c -name 'event*' -readable -print 2>/dev/null | LC_ALL=C sort)
printf 'input_event_readable_node_count\t%s\n' "${#input_nodes[@]}" >>"$metadata"
if ((${#input_nodes[@]} > 0)); then
    record host_input_event PASS "count=${#input_nodes[@]};first=${input_nodes[0]}" \
        'Readable evdev nodes are visible; no event stream was read or attached.'
else
    record host_input_event BLOCKED 'count=0' \
        'No readable evdev event node is visible to this process.'
fi

if [[ -c /dev/uinput ]]; then
    uinput_evidence=$(node_mode_owner /dev/uinput)
    if [[ -r /dev/uinput && -w /dev/uinput ]]; then
        record host_input_uinput PASS "$uinput_evidence" \
            'uinput is readable/writable; no virtual input device was created.'
    else
        record host_input_uinput BLOCKED "$uinput_evidence" \
            'uinput exists but is not readable/writable by this process.'
    fi
else
    record host_input_uinput BLOCKED 'path=/dev/uinput missing' \
        'The uinput control node is absent.'
fi

record entity_board_wiring BLOCKED 'no-board-artifact-in-workspace' \
    'Host/QEMU metadata cannot establish physical SoC pin, power, reset, clock, or connector wiring.'
record bootrom BLOCKED 'no-bootrom-console-or-media-trace' \
    'Loader-preloaded QEMU boots are not BootROM execution; a board trace and documented media layout are required.'
record power_loss_persistence BLOCKED 'no-controlled-power-cut-fixture' \
    'QEMU reset or process termination is not equivalent to board power removal and retention behavior.'
record silicon BLOCKED 'no-silicon-run-artifact' \
    'QEMU/host evidence cannot establish silicon timing, PHY, or process-corner correctness.'

{
    printf 'Cangyao host/board validation audit (read-only)\n'
    printf 'Evidence directory: %s\n\n' "$evidence_dir"
    awk -F '\t' 'NR > 2 { printf "%-24s %-8s %s\n", $1, $2, $4 }' "$capabilities"
    printf '\nScope: visibility only; no host device was opened, claimed, reset, bound, unbound, or passed through.\n'
} | tee "$summary"

sha256sum "$metadata" "$capabilities" "$summary" >"$evidence_dir/artifacts.sha256"
printf 'evidence_dir=%s\n' "$evidence_dir"
