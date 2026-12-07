#!/usr/bin/env bash
set -euo pipefail

qemu_bin=${1:-build/qemu-system-riscv64}
dtc_bin=${DTC:-dtc}
tmpdir=$(mktemp -d "${TMPDIR:-/tmp}/cangyao-p0.XXXXXX")
trap 'rm -rf "$tmpdir"' EXIT

fail() {
    echo "P0 check failed: $*" >&2
    exit 1
}

require_line() {
    local pattern=$1
    local file=$2

    rg -q -- "$pattern" "$file" || fail "missing '$pattern' in $file"
}

require_count() {
    local expected=$1
    local pattern=$2
    local file=$3
    local actual

    actual=$(rg -c -- "$pattern" "$file" || true)
    actual=${actual:-0}
    [[ $actual == "$expected" ]] ||
        fail "expected $expected matches for '$pattern' in $file, got $actual"
}

[[ -x $qemu_bin ]] || fail "QEMU binary is not executable: $qemu_bin"
command -v "$dtc_bin" >/dev/null || fail "dtc not found: $dtc_bin"

"$qemu_bin" -machine cangyao-rv64,dumpdtb="$tmpdir/cangyao.dtb" \
    -S -nographic -serial none -monitor none >"$tmpdir/dumpdtb.log" 2>&1
"$dtc_bin" -I dtb -O dts "$tmpdir/cangyao.dtb" >"$tmpdir/cangyao.dts" \
    2>"$tmpdir/dtc.err"
[[ ! -s $tmpdir/dtc.err ]] || fail "dtc emitted warnings: $(<"$tmpdir/dtc.err")"

"$qemu_bin" -machine cangyao-rv64 -S -nographic -serial none -monitor stdio \
    >"$tmpdir/hmp.log" 2>&1 <<'EOF'
info cpus
info mtree
quit
EOF
awk '{ sub(/\r$/, "") }
     /^address-space: memory$/ {
         if (in_memory) {
             exit
         }
         in_memory = 1
         next
     }
     in_memory && /^memory-region: system$/ { exit }
     in_memory && /^address-space:/ { exit }
     in_memory { print }' "$tmpdir/hmp.log" >"$tmpdir/memory-mtree.log"

require_count 11 'CPU #[0-9]+:' "$tmpdir/hmp.log"
require_count 4 'model=cangyao-big' "$tmpdir/hmp.log"
require_count 4 'model=cangyao-little' "$tmpdir/hmp.log"
require_count 3 'model=rv32i' "$tmpdir/hmp.log"
require_line 'cangyao.rv64.rom' "$tmpdir/memory-mtree.log"
require_line 'cangyao.rv64.ram' "$tmpdir/memory-mtree.log"
require_line 'riscv.aclint.swi' "$tmpdir/memory-mtree.log"
require_line 'riscv.aclint.mtimer' "$tmpdir/memory-mtree.log"
require_count 16 'riscv.imsic' "$tmpdir/memory-mtree.log"
require_count 2 'riscv.aplic' "$tmpdir/memory-mtree.log"
require_line '00000000fd890000-00000000fd890007 .*serial' "$tmpdir/memory-mtree.log"

require_count 8 'cpu@[0-7] \{' "$tmpdir/cangyao.dts"
require_count 8 'compatible = "riscv,cpu-intc"' "$tmpdir/cangyao.dts"
require_count 4 'riscv,vlen-bits = <0x100>;' "$tmpdir/cangyao.dts"
require_count 0 'riscv,vlen-bits = <0x80>;' "$tmpdir/cangyao.dts"
require_count 2 'qemu,imsics' "$tmpdir/cangyao.dts"
require_count 2 'qemu,aplic' "$tmpdir/cangyao.dts"
require_line 'mswi@2000000' "$tmpdir/cangyao.dts"
require_line 'mtimer@200bff8' "$tmpdir/cangyao.dts"
require_line 'serial@fd890000' "$tmpdir/cangyao.dts"
require_line 'interrupts = <0x9c 0x04>;' "$tmpdir/cangyao.dts"

if "$qemu_bin" -machine cangyao-rv64 -smp 1 -S -nographic \
    -serial none -monitor none >"$tmpdir/invalid-smp.log" 2>&1; then
    fail "machine accepted an invalid -smp 1 topology"
fi
require_line "min CPUs supported by machine 'cangyao-rv64-1\.3' is 11" \
    "$tmpdir/invalid-smp.log"

echo "Cangyao P0 verification passed (QEMU only)."
