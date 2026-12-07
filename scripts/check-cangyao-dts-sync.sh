#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Cangyao RV64 device tree synchronisation gate.
#
# The Linux device tree under linux/arch/riscv/boot/dts/cangyao/ is the
# formal hardware contract for the Cangyao RV64 SoC.  U-Boot is required to
# consume *the same* SoC device tree, not an adaptation of it, so the two
# copies must stay byte-identical.
#
# That is achievable because the contract files carry no
# #include <dt-bindings/...> dependencies at all: the only include in the
# set is cangyao-rv64.dts -> "cangyao-soc.dtsi".  Everything else is raw
# numeric literals, so the sources are portable between trees verbatim.
#
# U-Boot specific properties therefore do not belong in these files; they
# live in u-boot/arch/riscv/dts/cangyao-rv64-u-boot.dtsi, which U-Boot's
# build appends automatically (see u_boot_dtsi_options in
# u-boot/scripts/Makefile.lib).
#
# Exit status: 0 when both files match byte for byte, 1 on any drift or
# missing file.

set -uo pipefail

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
qemu_root=$(cd "$script_dir/.." && pwd)
workspace_root=$(cd "$qemu_root/.." && pwd)

linux_dts_dir=${CANGYAO_LINUX_DTS_DIR:-"$workspace_root/linux/arch/riscv/boot/dts/cangyao"}
uboot_dts_dir=${CANGYAO_UBOOT_DTS_DIR:-"$workspace_root/u-boot/arch/riscv/dts"}

# Files that must be byte-identical between the two trees.
files=(
    cangyao-soc.dtsi
    cangyao-rv64.dts
)

failures=0
checked=0

for name in "${files[@]}"; do
    linux_file="$linux_dts_dir/$name"
    uboot_file="$uboot_dts_dir/$name"

    if [[ ! -f $linux_file ]]; then
        printf 'MISSING %s: contract file absent (%s)\n' "$name" "$linux_file" >&2
        failures=$((failures + 1))
        continue
    fi

    if [[ ! -f $uboot_file ]]; then
        printf 'MISSING %s: U-Boot copy absent (%s)\n' "$name" "$uboot_file" >&2
        failures=$((failures + 1))
        continue
    fi

    checked=$((checked + 1))

    if cmp -s "$linux_file" "$uboot_file"; then
        printf 'OK      %s: byte-identical\n' "$name"
    else
        printf 'DRIFT   %s: U-Boot copy differs from the Linux contract\n' "$name" >&2
        printf '        contract: %s\n' "$linux_file" >&2
        printf '        u-boot:   %s\n' "$uboot_file" >&2
        diff -u "$linux_file" "$uboot_file" >&2 || true
        failures=$((failures + 1))
    fi
done

if (( failures == 0 )); then
    printf 'cangyao dts sync PASS: %d/%d files byte-identical (linux <-> u-boot)\n' \
        "$checked" "${#files[@]}"
    exit 0
fi

printf 'cangyao dts sync FAIL: %d of %d files drifted or missing; U-Boot must carry the Linux SoC contract verbatim (put U-Boot-only properties in cangyao-rv64-u-boot.dtsi)\n' \
    "$failures" "${#files[@]}" >&2
exit 1
