# Cangyao QEMU validation — 2026-12-06

The Cangyao RV64 source snapshot is based on QEMU stable 11.0.3.
See the [machine contract](cangyao-rv64-datasheet.md),
[Linux BSP guide](cangyao-linux-bsp-verification-manual.zh-CN.md), and
[BootROM contract](cangyao-bootrom-contract.md) for setup and constraints.

The working-tree build used for verification passed 135/135 machine QTests
and 26/26 full QEMU gates. The full gate included 16 P4 profiles and a
separate F4 recheck of all 33 evidence producers. The verification matrix
matched 187/187 value-bearing claims. These results are for emulation, not
physical boards, silicon, or independent acceptance of a BSP delivery package.
The tested emulator SHA-256 was
`fed067cb40c6dd19a84dd57cbf24744971b11d69570f8b47e7355e3c38cf011b`.

Run `scripts/check-cangyao-gates.sh --help` for inputs and supported tiers.
For the full run, pass byte-wide UART U-Boot binaries via
`CANGYAO_UBOOT` and `CANGYAO_UBOOT_EMMC`. Both were set to the
eMMC/RPMB-enabled build documented in the BootROM contract for this run.
The generated machine DTB advertises `reg-io-width = <1>`; a U-Boot
image configured for 32-bit-only NS16550 accesses cannot boot that machine.
Supply the host backends and sibling BSP trees separately. Local logs,
firmware binaries and generated disk images are not shipped in this source tree.
