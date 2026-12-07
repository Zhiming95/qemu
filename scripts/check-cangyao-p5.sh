#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
set -euo pipefail

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
repo_root=$(cd "$script_dir/.." && pwd)
qemu_bin=${1:-"$repo_root/build/qemu-system-riscv64"}
qtest_bin=${2:-"$(dirname "$qemu_bin")/tests/qtest/cangyao-rv64-test"}
tmpdir=$(mktemp -d "${TMPDIR:-/tmp}/cangyao-p5.XXXXXX")
trap 'rm -r "$tmpdir"' EXIT

fail()
{
    printf 'P5 check failed: %s\n' "$*" >&2
    exit 1
}

[[ -x $qemu_bin ]] || fail "QEMU binary is not executable: $qemu_bin"
[[ -x $qtest_bin ]] || fail "QTest binary is not executable: $qtest_bin"

"$qemu_bin" -machine help >"$tmpdir/machine-help.log"
grep -Eq '^cangyao-rv64[[:space:]].*alias of cangyao-rv64-1\.3' \
    "$tmpdir/machine-help.log" || fail 'machine alias does not select 1.3'
for version in 1.0 1.1 1.2 1.3; do
    grep -Eq "^cangyao-rv64-${version}[[:space:]]" \
        "$tmpdir/machine-help.log" || fail "machine version $version is missing"
done
if "$qemu_bin" -machine cangyao-rv64-1.1,pmu-firmware=/dev/null,\
dumpdtb="$tmpdir/invalid.dtb" -display none -nodefaults \
    >"$tmpdir/legacy-firmware.log" 2>&1; then
    fail 'machine 1.1 accepted a management firmware property'
fi
grep -Fq 'management firmware requires machine version 1.2' \
    "$tmpdir/legacy-firmware.log" || fail 'legacy firmware rejection changed'

paths=(
    /riscv64/machine/cangyao-rv64/machine_version_contract
    /riscv64/machine/cangyao-rv64/p5_management_topology_sram
    /riscv64/machine/cangyao-rv64/p5_management_pmu_boot_reset
    /riscv64/machine/cangyao-rv64/p5_management_nondefault_entry
    /riscv64/machine/cangyao-rv64/p5_management_ddr_mailbox
    /riscv64/machine/cangyao-rv64/p5_management_npu_failure_recovery
    /riscv64/machine/cangyao-rv64/p5_management_reset_storm
    /riscv64/machine/cangyao-rv64/p5_management_migration_recovery
)
for path in "${paths[@]}"; do
    log="$tmpdir/${path##*/}.log"
    if ! QTEST_QEMU_BINARY="$qemu_bin" "$qtest_bin" -p "$path" \
        >"$log" 2>&1; then
        sed -n '1,200p' "$log" >&2
        fail "QTest failed: $path"
    fi
done

printf 'CANGYAO_P5_RV32_CLUSTER_OK=1\n'
printf 'CANGYAO_P5_SHARED_SRAM_OK=1\n'
printf 'CANGYAO_P5_MAILBOX_APLIC_OK=1\n'
printf 'CANGYAO_P5_FIRMWARE_BOOT_RESET_OK=1\n'
printf 'CANGYAO_P5_FAILURE_RECOVERY_OK=1\n'
printf 'Cangyao P5 verification passed (QEMU only; no board or silicon claim).\n'
