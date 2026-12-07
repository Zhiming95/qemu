#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
set -euo pipefail

if [[ ${1:-} == --help ]]; then
    echo 'Usage: scripts/check-cangyao-aia.sh [qemu-system-riscv64]'
    echo 'Runs M/S-mode TCG cross-hart APLIC/IMSIC tests and routing/masking negative controls.'
    echo 'CANGYAO_AIA_CC selects the RV64 GCC; CANGYAO_AIA_EVIDENCE_DIR selects output root.'
    exit 0
fi
if (($# > 1)); then
    echo 'Expected at most one QEMU binary path' >&2
    exit 2
fi
root_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
qemu_bin=$(realpath "${1:-$root_dir/build/qemu-system-riscv64}")
cc=${CANGYAO_AIA_CC:-$root_dir/../buildroot/build/cangyao-p4/host/bin/riscv64-buildroot-linux-gnu-gcc}
command -v "$cc" >/dev/null || { echo "Missing RV64 compiler: $cc" >&2; exit 1; }
[[ -x $qemu_bin ]] || { echo "Not executable: $qemu_bin" >&2; exit 1; }
evidence_root=${CANGYAO_AIA_EVIDENCE_DIR:-$root_dir/.omo/evidence/cangyao-aia}
mkdir -p "$evidence_root"
run_dir=$(mktemp -d "$evidence_root/$(date -u +%Y%m%dT%H%M%SZ)-XXXXXX")
source_file=$root_dir/tests/tcg/riscv64/cangyao-aia.S
echo "AIA evidence: $run_dir"
trap 'echo "AIA verification failed; inspect $run_dir (stage: ${mode:-setup})" >&2' ERR
sha256sum "$qemu_bin" "$source_file" "$0" \
    "$root_dir/hw/riscv/cangyao_rv64.c" \
    "$root_dir/include/hw/riscv/cangyao_rv64.h" \
    "$(command -v "$cc")" > "$run_dir/artifacts.sha256"
"$cc" --version > "$run_dir/compiler.txt"

qtest_bin=$(dirname "$qemu_bin")/tests/qtest/cangyao-rv64-test
[[ -x $qtest_bin ]]
sha256sum "$qtest_bin" >> "$run_dir/artifacts.sha256"
for mode in normal wrong-hart masked-source supervisor supervisor-wrong-hart \
            supervisor-masked-source supervisor-wrong-child migration \
            supervisor-migration; do
    defines=()
    limit=10
    pass_marker=CANGYAO_AIA_HART1_CLAIM7_CLEAR_PASS
    case $mode in
        wrong-hart) defines=(-DWRONG_HART); limit=3 ;;
        masked-source) defines=(-DMASK_SOURCE); limit=3 ;;
        supervisor) defines=(-DSUPERVISOR) ;;
        supervisor-wrong-hart) defines=(-DSUPERVISOR -DWRONG_HART); limit=3 ;;
        supervisor-masked-source) defines=(-DSUPERVISOR -DMASK_SOURCE); limit=3 ;;
        supervisor-wrong-child) defines=(-DSUPERVISOR -DWRONG_CHILD); limit=3 ;;
        migration) defines=(-DMIGRATION) ;;
        supervisor-migration) defines=(-DSUPERVISOR -DMIGRATION) ;;
    esac
    if [[ $mode == supervisor* ]]; then
        pass_marker=CANGYAO_AIA_S_HART1_CLAIM7_CLEAR_PASS
    fi
    "$cc" -nostdlib -static -march=rv64im_zicsr -mabi=lp64 \
        -Wl,-Ttext=0x90000000 -Wl,--section-start=.data=0x90100000 \
        -Wl,--build-id=none "${defines[@]}" \
        "$source_file" -o "$run_dir/$mode.elf" \
        > "$run_dir/$mode.build.log" 2>&1
    status=0
    if [[ $mode == *migration ]]; then
        CANGYAO_AIA_FIRMWARE="$run_dir/$mode.elf" \
        QTEST_QEMU_BINARY="$qemu_bin" timeout 30 "$qtest_bin" \
            -p /riscv64/machine/cangyao-rv64/aia_imsic_pending_migration \
            > "$run_dir/$mode.log" 2>&1 || status=$?
        printf '%s\t%s\n' "$mode" "$status" >> "$run_dir/exit-status.tsv"
        sha256sum "$run_dir/$mode.elf" "$run_dir/$mode.log" >> "$run_dir/artifacts.sha256"
        [[ $status == 0 ]]
        grep -qx "$pass_marker" "$run_dir/$mode.log"
        grep -q '^ok 1 /riscv64/machine/cangyao-rv64/aia_imsic_pending_migration$' \
            "$run_dir/$mode.log"
        printf '%s\tPASS\n' "$mode" >> "$run_dir/summary.tsv"
        continue
    fi
    timeout "$limit" "$qemu_bin" -M cangyao-rv64 -accel tcg -m 1G \
        -bios "$run_dir/$mode.elf" -display none -monitor none -serial stdio \
        > "$run_dir/$mode.log" 2>&1 || status=$?
    printf '%s\t%s\n' "$mode" "$status" >> "$run_dir/exit-status.tsv"
    sha256sum "$run_dir/$mode.elf" "$run_dir/$mode.log" >> "$run_dir/artifacts.sha256"
    grep -qx 'CANGYAO_AIA_READY' "$run_dir/$mode.log"
    if [[ $mode == normal || $mode == supervisor ]]; then
        [[ $status == 0 ]]
        grep -qx "$pass_marker" "$run_dir/$mode.log"
    else
        [[ $status == 124 ]]
        if grep -q 'CLAIM7_CLEAR_PASS' "$run_dir/$mode.log"; then
            echo "Negative control unexpectedly passed: $mode" >&2
            exit 1
        fi
    fi
    printf '%s\tPASS\n' "$mode" >> "$run_dir/summary.tsv"
done
echo 'Cangyao AIA cross-hart verification passed (QEMU TCG only).'
