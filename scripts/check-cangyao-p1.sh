#!/usr/bin/env bash
set -euo pipefail

qemu_bin=${1:-build/qemu-system-riscv64}
dtc_bin=${DTC:-dtc}
root_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
tmpdir=$(mktemp -d "${TMPDIR:-/tmp}/cangyao-p1.XXXXXX")
trap 'rm -rf "$tmpdir"' EXIT

fail() {
    echo "P1 check failed: $*" >&2
    exit 1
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

require_minimum() {
    local minimum=$1
    local pattern=$2
    local file=$3
    local actual

    actual=$(rg -c -- "$pattern" "$file" || true)
    actual=${actual:-0}
    (( actual >= minimum )) ||
        fail "expected at least $minimum matches for '$pattern' in $file, got $actual"
}

[[ -x $qemu_bin ]] || fail "QEMU binary is not executable: $qemu_bin"
command -v "$dtc_bin" >/dev/null || fail "dtc not found: $dtc_bin"
command -v rg >/dev/null || fail "rg not found"
"$root_dir/scripts/check-cangyao-p0.sh" "$qemu_bin"

"$qemu_bin" -machine cangyao-rv64,dumpdtb="$tmpdir/cangyao.dtb" \
    -S -nographic -serial none -monitor none >"$tmpdir/dumpdtb.log" 2>&1
"$dtc_bin" -I dtb -O dts "$tmpdir/cangyao.dtb" >"$tmpdir/cangyao.dts" \
    2>"$tmpdir/dtc.err"
[[ ! -s $tmpdir/dtc.err ]] || fail "dtc emitted warnings: $(<"$tmpdir/dtc.err")"

"$qemu_bin" -machine cangyao-rv64 -S -nographic -serial none -monitor stdio \
    >"$tmpdir/hmp.log" 2>&1 <<'EOF'
info mtree
quit
EOF
awk '{ sub(/\r$/, "") }
     /^address-space: memory$/ { in_memory = 1; next }
     in_memory && /^memory-region: system$/ { exit }
     in_memory && /^address-space:/ { exit }
     in_memory { print }' "$tmpdir/hmp.log" >"$tmpdir/memory-mtree.log"

require_count 10 'serial$' "$tmpdir/memory-mtree.log"
require_count 9 'imx.i2c' "$tmpdir/memory-mtree.log"
require_count 6 'pl022' "$tmpdir/memory-mtree.log"
require_count 5 'cmsdk-apb-watchdog' "$tmpdir/memory-mtree.log"
require_count 30 'cmsdk-apb-timer' "$tmpdir/memory-mtree.log"
require_count 5 'sifive_soc.gpio' "$tmpdir/memory-mtree.log"
require_count 16 'sifive-pwm' "$tmpdir/memory-mtree.log"
require_count 2 'stm32f2xx-adc' "$tmpdir/memory-mtree.log"
require_count 1 'riscv.sifive.test' "$tmpdir/memory-mtree.log"

require_count 10 'compatible = "ns16550a"' "$tmpdir/cangyao.dts"
require_count 9 'compatible = "fsl,imx27-i2c\\0fsl,imx21-i2c"' "$tmpdir/cangyao.dts"
require_count 6 'compatible = "ti,tmp105"' "$tmpdir/cangyao.dts"
require_count 1 'compatible = "atmel,24c02"' "$tmpdir/cangyao.dts"
require_count 1 'compatible = "jedec,spi-nor"' "$tmpdir/cangyao.dts"
require_count 1 'compatible = "arm,pl031\\0arm,primecell"' "$tmpdir/cangyao.dts"
require_count 6 'compatible = "arm,pl022\\0arm,primecell"' "$tmpdir/cangyao.dts"
require_count 5 'compatible = "arm,cmsdk-apb-watchdog\\0arm,primecell"' "$tmpdir/cangyao.dts"
require_count 30 'compatible = "arm,cmsdk-apb-timer"' "$tmpdir/cangyao.dts"
require_count 5 'compatible = "sifive,gpio0"' "$tmpdir/cangyao.dts"
require_count 16 'compatible = "sifive,pwm0"' "$tmpdir/cangyao.dts"
require_count 2 'compatible = "st,stm32f2xx-adc"' "$tmpdir/cangyao.dts"
require_count 1 'adc@fec00000' "$tmpdir/cangyao.dts"
require_count 1 'adc@fec10000' "$tmpdir/cangyao.dts"
require_count 1 'compatible = "sifive,test0\\0syscon"' "$tmpdir/cangyao.dts"
require_minimum 82 'interrupts = <' "$tmpdir/cangyao.dts"

qtest_bin="$(dirname "$qemu_bin")/tests/qtest/cangyao-rv64-test"
[[ -x $qtest_bin ]] || fail "Cangyao QTest binary is not executable: $qtest_bin"
for qtest_case in p1_instance_registers p1_aplic_delegation_mask \
                  p1_aplic_pending_migration p1_uart_timer_aplic_sources \
                  p1_spi_wdt_aplic_sources p1_gpio_aplic_sources \
                  p1_controller_system_reset; do
    QTEST_QEMU_BINARY="$qemu_bin" "$qtest_bin" \
        -p "/riscv64/machine/cangyao-rv64/$qtest_case"
done

echo "Cangyao P1 verification passed (QEMU only)."
