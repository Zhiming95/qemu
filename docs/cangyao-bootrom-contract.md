# Cangyao QEMU BootROM contract

This document specifies the opt-in Cangyao chip-style boot path implemented by
`bootrom=FILE`. It describes QEMU behavior and the ROM/SPL media ABI. It does
not claim VisionFive 2 compatibility or physical-board validation.

## Machine mode

Use the version 1.3 machine alias with an eMMC backend and a 16 KiB ROM file:

```sh
build/qemu-system-riscv64 \
  -machine cangyao-rv64,emmc=on,bootrom=/path/to/bootrom.bin \
  -m 128M -smp 11 \
  -drive if=sd,index=0,format=raw,file=/path/to/emmc.raw
```

The ROM is mapped at address zero, and every application hart starts there.
BootROM mode rejects `-bios`, `-kernel`, `-shim`, `-initrd`, `-dtb`, and a
non-empty `-append`; it also requires `emmc=on`, an SDHCI0 drive, and at least
99 MiB of RAM. The machine does not load later-stage firmware, a kernel, or a
DTB into guest RAM. The ordinary machine mode keeps its legacy reset and host
loader path.

The ROM starts the PIO eMMC flow on SDHCI0 at `0xfe2b0000`. It reads the OCR
response to determine whether CMD17 arguments are block or byte addressed.
For the byte-addressed card response used by this QEMU model, a 512-byte sector
number is multiplied by 512 before it is sent to CMD17. The selected media
partition is boot0 while the ROM and SPL read their images. The SPL selects the
user partition before entering OpenSBI.

## Boot media

The validation harness creates a new 133 MiB raw fixture from the existing
131 MiB release image. Its partition offsets are in MiB:

| Offset | Size | Contents |
| ---: | ---: | --- |
| 0 | 2 | Boot0: manifest, SPL, OpenSBI, U-Boot, and offline DTB |
| 2 | 2 | Boot1, copied from the old image's boot1 area |
| 4 | 1 | RPMB area, copied from the old image |
| 5 | 128 | User area, copied from the old image's user area |

The original 131 MiB image is read-only input. The validation script assembles
a separate output image and does not write to the source. The QEMU BootROM
machine does not require a 133 MiB backend: it configures 2 MiB each for boot0
and boot1 plus 1 MiB for RPMB, and uses the remaining backing bytes as the user
area subject to QEMU's existing eMMC backing-size checks. The script's exact
131 MiB input check and 133 MiB output are fixture requirements for its tested
partition copy, not a general machine-capacity rule. Legacy mode retains the
existing 1 MiB boot0, 1 MiB boot1, and 1 MiB RPMB layout.

Boot0 starts with one 512-byte manifest block. Payloads follow in type order
and each payload offset is aligned to 512 bytes. The host packer checks that all
four payloads and the manifest fit within the 2 MiB boot0 area.

## Manifest ABI, version 1

All integer fields are little-endian. The header is exactly 512 bytes:

| Byte offset | Width | Field | Required value |
| ---: | ---: | --- | --- |
| 0 | 8 | Magic | ASCII `CANGYAO1` |
| 8 | 4 | Version | 1 |
| 12 | 4 | Header size | 512 |
| 16 | 4 | Boot0 size | 2,097,152 |
| 20 | 4 | Descriptor count | 4 |
| 24 | 4 | Header CRC32 | CRC over the header with this field treated as zero |
| 28 | 4 | Reserved | 0 |
| 32 | 4 x 40 | Descriptors | SPL, OpenSBI, U-Boot, FDT, in that order |
| 192 | 320 | Reserved bytes | All zero |

Each 40-byte descriptor contains `type:u32`, `flags:u32`, `offset:u32`,
`length:u32`, `load_address:u64`, `entry_address:u64`, `payload_crc32:u32`,
and `reserved:u32`. Flags and reserved fields must be zero. Offsets must be
512-byte aligned and at or beyond the manifest; lengths must be nonzero; the
payload range must fit boot0 and may not overlap another payload. The type,
load address, and entry address must match this table:

| Type | Image | Load range | Entry |
| ---: | --- | --- | --- |
| 1 | SPL | `0x08000000` through `0x0802ffff` | `0x08000000` |
| 2 | OpenSBI | `0x90000000` through `0x901fffff` | `0x90000000` |
| 3 | U-Boot | `0x90200000` through `0x903fffff` | `0x90200000` |
| 4 | FDT | `0x96200000` through `0x962fffff` | 0 (data only) |

The parser validates the full manifest and fixed destination windows before it
loads or jumps to an image. Payload CRC32 is checked over the exact image
length; a final partial sector is copied and checksummed only through that
length. Header and payload CRCs detect accidental corruption. They do not
authenticate the image or provide secure boot.

## SRAM, DDR gate, and handoff

The dedicated 256 KiB application SRAM occupies `0x08000000` through
`0x0803ffff`. The ROM linker limits its image and data; the SPL linker limits
the SPL to the first 192 KiB. ROM and SPL use separate stack tops at
`0x08033000` and `0x0803b000`. The ROM's temporary SD-addressing context and
the later OpenSBI dynamic-info structure share `0x0803e000`. Eight 64-byte
secondary-hart mailboxes start at `0x0803f000`.

The 4 KiB QEMU DDR gate starts at `0x08040000`:

| Offset | Access | Meaning |
| ---: | --- | --- |
| `0x00` | read32 | ID `0x43414e47` |
| `0x04` | read32/write32 | INIT value `0x434e5941` after SPL writes it; otherwise 0 |
| `0x08` | read32 | READY, 1 after a valid INIT write; otherwise 0 |

Writes of other values do not open RAM. A valid INIT write makes QEMU RAM
accessible immediately. This gate models the requested boot-stage ordering;
it does not perform physical DDR training or model electrical timing. System
reset hides RAM again and clears the boot context, OpenSBI info, and secondary
mailboxes so harts cannot reuse a stale release value.

After enabling the gate, the SPL reloads and checks OpenSBI, U-Boot, and the
FDT from boot0. It then switches eMMC to the user area and creates
`fw_dynamic_info` version 2 at `0x0803e000`: magic `0x4942534f`, next address
`0x90200000`, next mode S, options 0, and boot hart 0. Hart0 enters OpenSBI
with `a0=0`, `a1=0x96200000`, and `a2=0x0803e000`. The SPL fills the other
seven mailboxes and publishes the ready value only after the entry arguments
are visible. Secondary harts enter OpenSBI with their hart ID, the same FDT,
and the same dynamic-info pointer. QEMU migration is blocked in BootROM mode.

The FDT is generated offline from the QEMU machine configuration and stored
in boot0. At runtime the SPL loads that media copy into RAM. The positive boot
check inspects the generated FDT and requires byte-wide (`reg-io-width = <1>`)
access on all ten UART nodes, matching the QEMU 16550 register windows and the
S-mode U-Boot serial configuration.

## Build and validation

`roms/cangyao-bootrom/Makefile` builds the freestanding ROM, SPL, and host
packer with warnings treated as errors. The ROM linker enforces the 16 KiB
limit, and the SPL linker enforces its SRAM window. The standalone build used
for development is:

```sh
make -C roms/cangyao-bootrom \
  BUILD=../../build/cangyao-bootrom/firmware
```

It uses the Buildroot RISC-V cross compiler at
`/home/user/gill-me/buildroot/output/host/bin/riscv64-linux-` by default. The
validation harness builds a fresh copy under each run's evidence directory.

The S-mode U-Boot was rebuilt into a separate output directory to match the
byte-wide QEMU UART registers. The build started from
`../u-boot/build/cangyao-rpmb-status-20261007/.config`, with all ten UART
`reg-io-width` values changed to 1 in `arch/riscv/dts/cangyao-soc.dtsi`, and
`SYS_NS16550_MEM32` and `SYS_NS16550_REG_SIZE` disabled in the output config.
The reproducible config and build commands are:

```sh
mkdir -p ../u-boot/build/cangyao-bootrom-20261012
cp ../u-boot/build/cangyao-rpmb-status-20261007/.config \
  ../u-boot/build/cangyao-bootrom-20261012/.config
../u-boot/scripts/config \
  --file ../u-boot/build/cangyao-bootrom-20261012/.config \
  -d SYS_NS16550_MEM32 -u SYS_NS16550_REG_SIZE
make -C ../u-boot O=build/cangyao-bootrom-20261012 \
  CROSS_COMPILE=/home/user/gill-me/buildroot/output/host/bin/riscv64-linux- \
  olddefconfig
make -C ../u-boot O=build/cangyao-bootrom-20261012 \
  CROSS_COMPILE=/home/user/gill-me/buildroot/output/host/bin/riscv64-linux- \
  -j8
```

The resulting U-Boot binary SHA256 is
`c9a60270fef153d395dce260fd1a85c2ac120bfa544ce1ec2ace4fce486440f2`; its
`.config` SHA256 is
`7129bbc431820219cc4315fa9cbad4f9777bab305b2662215fb87bff87d7accd`.
The validation script defaults to this U-Boot output, hashes its adjacent
`.config`, and accepts `CANGYAO_UBOOT_CONFIG` when a different binary's config
must be declared explicitly.

The validation harness is:

```sh
scripts/check-cangyao-bootrom.sh
```

It creates a new evidence run directory under
`.omo/evidence/cangyao-bootrom-20261011/runs/`, builds and packages the ROM,
generates and inspects the exact machine FDT, and writes a new eMMC image. It
checks blank and mutated media, missing media, all host-loader option guards,
the `emmc=off` and low-RAM guards, and a full boot followed by QMP system reset.
Both positive cycles must show ROM, SPL, OpenSBI, U-Boot, Linux SMP8, two
`CANGYAO_GUEST_PROBE_PASS` markers, and the Buildroot login prompt. The script
also records commands, QEMU/U-Boot source revisions, input hashes, initial and
final auxiliary-drive hashes, QEMU trace events, and per-run status.

Set `CANGYAO_OLD_EMMC` to the read-only 131 MiB source image when it is not at
the script's default path. Other input and run-location overrides are
`CANGYAO_QEMU`, `CANGYAO_OPENSBI`, `CANGYAO_UBOOT`,
`CANGYAO_UBOOT_CONFIG`, `CANGYAO_BOOTROM_EVIDENCE_DIR`,
`CANGYAO_BOOTROM_RAM`, `CANGYAO_BOOTROM_TIMEOUT`, and
`CANGYAO_BOOTROM_NEGATIVE_TIMEOUT`.

Current verification is QEMU-only. The earlier manual BootROM run reached
Linux SMP8, but its DWC2 and virtserial guest probes failed because those
virtual devices and the host handshake were absent. The updated full harness
attaches those devices and checks the complete guest probe protocol; its final
acceptance run and the focused BootROM QTests are recorded in the evidence
ledger below. The prior delivery package predates this BootROM path. An
additive bundle option and its passing relocated acceptance are described
below. Package integration does not close the separate BootROM USB reliability
finding. No physical-board boot or DDR training has been performed.

## QMP reset follow-up, 2026-10-13

The full 256 MiB QEMU harness passed: 8/8 media rejection cases, 8/8 startup
guards, and two complete BootROM-to-Linux SMP8 guest-probe/login cycles. Both
USB storage reads emitted SHA256
`080acf35a507ac9849cfcba47dc2ad83e01b75663a516279c8b9d243b719643e`.

Two isolated 128 MiB runs also completed both reset cycles with the same USB
hash. One used DWC2 and USB MSD tracing from startup; the other retained the
historical SDHCI-only startup trace and would enable USB events after five
seconds of an unmatched `/dev/sdb` marker. The second run's hash completed
before that threshold. These QEMU passes do not explain the earlier 128 MiB
run that stopped after discovering `/dev/sdb` and before emitting its hash.
That failed run has no DWC2 or USB MSD trace, and its cause remains unknown.

The parent's fresh full 128 MiB run passed at
`parent-recheck128-20261013/20261013T114223Z-600981.oGNKvj/`: 8/8 media
rejections, 8/8 startup guards, and two full Linux SMP8 guest-probe/login
cycles. Both USB hashes were
`080acf35a507ac9849cfcba47dc2ad83e01b75663a516279c8b9d243b719643e`, with IRQ
deltas 3504/4631 and Domain0 Boot HART 7->2. Manual QA verdict: current
scenario PASS, reliability closure NOT APPROVED. No QEMU model change or
guest-probe relaxation was made. The historical stall remains unexplained, so
no fix is claimed. That earlier report predated the accepted additive package
documented below; package acceptance and reliability closure remain separate.

Source identity for the latest run is QEMU HEAD
`157fa911aef7aa67e147bbfd6fd15068ceedb434` (dirty worktree). The final BootROM
SHA256 is `6e7bccc64f2ac8a96d65cab6aa88122d425d6e1378214cfbaf6936f378012d12`;
the final SPL SHA256 is
`99515a99bde85a6b564917fa15f7fbec5c398ee88e91961480d20de2e06180e3`. The
evidence ledger, binary/source hashes, traces, and exact run paths are in
`.omo/evidence/cangyao-bootrom-20261011/status.md`. All results are QEMU-only;
there is no physical-board validation.

## Additive local delivery candidate, 2026-10-13

The existing legacy package command and `bin/boot-cangyao-emmc.sh` launcher
remain available. The additive `--bootrom` option creates a dual-mode package:

```sh
scripts/create-cangyao-bsp-delivery.sh --bootrom /tmp/cangyao-bsp-bootrom-candidate
```

The 2026-10-13 candidate was built at
`/tmp/cangyao-bsp-bootrom-candidate-20261013/`. Its 285 package-manifest
entries verify; the manifest SHA256 is
`7c7c6d8d621526a16b8046f49f98547fc99a1de7829861528eeaee954580481d`.
Relocated dual-mode acceptance passed on the copy at
`/home/user/cangyao-deliveries/cangyao-bootrom-candidate-20261013-7c7c6d8d`,
with evidence under `/home/user/cangyao-deliveries/acceptance-20261013-7c7c6d8d`.
It passed legacy boot/lifecycle checks, 8/8 BootROM media negatives, 8/8
startup guards, two ROM-to-Linux SMP8 probe/login cycles, and the packaged
launcher checks. The file audit found no access to original workspace roots.
The 221-entry acceptance evidence manifest SHA256 is
`c79cdcefe9bcb0f82af436fc1f0a7ad90f324e747b53de6fe5b1dec677da5277`. The
full acceptance record is in
`.omo/evidence/cangyao-bootrom-20261011/package-acceptance-20261013.md`.

This mode builds a fresh ROM/SPL/host-packer and stages the byte-wide-UART
U-Boot binary and configuration from
`../u-boot/build/cangyao-bootrom-20261012`, a matching offline DTB, and a
133 MiB eMMC image. The generator constructs the user-area ext4 partition from
the packaged Linux `Image`, Buildroot initramfs, and extlinux file. Boot1 and
RPMB start zeroed. Provenance includes the firmware build log, source revisions
and dirty source snapshots, configuration, input and media hashes, layout, and
the relative package inventory. Source archives exclude build/output trees,
private evidence, and agent-state directories.

Run the packaged BootROM mode with `bin/boot-cangyao-bootrom.sh`. The launcher
uses a fixed 128 MiB RAM and 11-CPU QEMU profile matching the packaged DTB. It
passes the ROM through `bootrom=` and starts from virtual eMMC; it does not load
host BIOS, kernel, initrd, or DTB files. The packaged eMMC image is copied to a
private writable file before QEMU starts. `scripts/accept-cangyao-bsp-delivery.sh`
preserves legacy package lifecycle acceptance and adds BootROM corruption,
missing-media, startup-guard, two-cycle reset, sealed-input, and file-syscall
checks from a relocated package under an empty environment.

Relocated package acceptance passed, but this is not release approval while the
historical post-DEVICE USB SHA stall remains unexplained.
The separate six-reset baseline ended in a Linux DWC2 probe-stage RCU stall on
boot 3 after two complete cycles, before that boot reached the `/dev/sdb`
marker; the runner timed out at 360 seconds and QEMU received SIGTERM during
cleanup. It was neither a six-reset completion nor a 90-second stopped capture.
The two bounded DWC2 IRQ regressions pass red-to-green, but they do not establish
the cause of either Linux stall. All evidence remains QEMU-only.

The post-fix seven-boot/six-reset run is at
`diagnostics-20261013/128m-six-reset-postfix-20261013/`. Its guest log records
seven complete guest-probe/login cycles and seven matching DWC2 SHA256 values;
the QMP log records all six reset replies. The runner did not finalize: it has
no `status.txt`, QEMU received a timeout SIGTERM, and the parent reported an
exit-2 unexpected-EOF matching-quote error at line 405 during command cleanup.
The copied run script hash was `527138784cba7f27200c6bb1bfed75339e8cb5b602147abc9fd08cea3f63c1e9`,
while the live script hash was
`348dde254b6f2c2ffc67468d3784e3dc2d8e9c1b6af68be8e7c728b2b1516fdf`. Their
diff shows that profile DTS and dumpdtb-command copying was added to the live
runner at 22:14:54 during the 22:09:18-22:18 run. The runner was edited during
execution, so the seven observed guest cycles are not a clean harness pass or
reliability closure. A read-only retry copy is retained as
`diagnostics-20261013/parent-frozen-seven-boot-runner.sh`.

The clean retry with that read-only copy completed at
`diagnostics-20261013/parent-clean-seven-boot-20261013/`: seven guest-probe/login
cycles, six acknowledged QMP resets, and seven DWC2 reads with the same
SHA256, `080acf35a507ac9849cfcba47dc2ad83e01b75663a516279c8b9d243b719643e`.
All copied inputs verified against their initial hashes, and the runner wrote
`status=seven-guest-cycles-passed`. This remains an intermittent-behavior
observation; it neither identifies the historical stall cause nor closes
reliability.

## Additional package acceptance controls

The BootROM package checker includes separate U-Boot and FDT CRC corruption,
CRC-correct FDT magic and total-length format failures, and a startup rejection
for a ROM one byte shorter than the required 16 KiB. Each media control retains
its mutated boot0 image, assembled media, command, output, exit status, and
hashes, and checks the expected failure marker before later firmware stages.

The package-only ext4 checker builds a private eMMC user area from the packaged
Linux `Image`, `rootfs.ext4`, extlinux file, and lifecycle check. Its DOS
partition geometry follows `check-cangyao-bsp-autoboot.sh --disk-root`: the
first ext4 partition starts at sector 2048 and spans 131072 sectors; partition
2 starts immediately after it and uses the packaged rootfs image size. The user
area rounds up to the next power-of-two size accepted by `mkemmc.sh`. Boot0,
boot1, RPMB, and user-area prefix offsets come from the packaged media layout;
the default 133 MiB image stays sealed. The larger private fixture boots with
the same ROM-only QEMU arguments, checks the ext4 root identity, guest reboot
and poweroff, restarts QEMU on the same writable image, verifies guest and
host-side persistence, and rejects a fixture without a root filesystem.

These scripts define package acceptance behavior. Their runtime results belong
to the matching rebuilt package and must be recorded there; historical results
above describe the older candidate only.
