# Cangyao Linux eMMC verification

Update 2026-09-23: the sections below retain the original PCI validation record
and the 2026-09-22 evidence. A fresh independent U-Boot replay after the
erase-boundary fix is recorded under
`.omo/evidence/cangyao-review-20260923/green3-uboot/`.
Native SDHCI0, boot partition and RPMB/U-Boot work and remaining acceptance tasks
are recorded in [the OpenCode handoff](cangyao-opencode-handoff-2026-09-22.md).

## Independent U-Boot/RPMB re-run — 2026-09-22

P0 independent re-run of `scripts/check-cangyao-emmc-uboot.sh` completed with
exit status 0. Evidence directory (run ID uses UTC):

`.omo/evidence/cangyao-emmc-deep/uboot/20260922T115820Z-1641216.cFUSqY/`

| Check | Observed result |
| --- | --- |
| Boot partitions | `CANGYAO_UBOOT_BOOT1=1`, `CANGYAO_UBOOT_BOOT2=1` |
| RPMB no-key reject | `Authentication key not yet programmed`; `CANGYAO_UBOOT_RPMB_NO_KEY=1` |
| RPMB key write | `CANGYAO_UBOOT_RPMB_KEY_RESULT=1`; counter stayed 0 |
| RPMB authenticated write/read | roundtrip `cmp.b` passed; counter advanced 0→1 |
| RPMB wrong-key read reject | `MAC error on block #0`; `CANGYAO_UBOOT_RPMB_BAD_KEY=1` |
| RPMB key reprogram reject | `ERROR - Key already programmed`; result=0 |
| RPMB counter/data after rejects | counter still 1; `CANGYAO_UBOOT_RPMB_INTACT=1` |
| `ext4load` Image/initrd | 29679616 and 6501975 bytes read; both load markers=1 |
| Linux handoff | `CANGYAO_EMMC_UBOOT_LINUX=1`; guest file SHA-256 match |
| Ready / fail markers | `CANGYAO_EMMC_UBOOT_READY=1`; no `FAIL` line in `serial.log` |
| QMP quit | `uboot-emmc-quit` returned `{"return": {}}` |
| Manifests | `artifacts.sha256`, `logs.sha256`, `final-image.sha256` all `sha256sum -c` OK |

QEMU loads only OpenSBI (`-bios`) and U-Boot (`-kernel`); Linux Image and
initrd are not passed through QEMU loaders and are read from the eMMC user-area
ext4 by U-Boot `ext4load` then handed off with `booti`.

Cross-repo U-Boot patch review (no ARM cross-compile this round): Kconfig only
adds `TARGET_CANGYAO_RV64` to `MMC_SDHCI_ZYNQ` depends; `zynq_sdhci.c` guards
`asm/arch/sys_proto.h` and the ZynqMP/Versal tap-delay block to
`ARCH_ZYNQMP || ARCH_VERSAL || ARCH_VERSAL_NET || ARCH_VERSAL2`, matching
where `current_el()`/`NODE_SD_*` are used; `arasan_ops` remains assigned only
for those ARM arches; Cangyao probe leaves `host->ops` unset and uses
`IS_ENABLED()` paths. Preprocessor nesting is balanced. ARM platform
cross-compile regression was not run.

This closes the P0 independent re-run gap for RPMB and load-Linux. It remains
QEMU-only: no ROM Boot from eMMC, root-on-eMMC, HS200/HS400, physical board,
or F4 provenance closure.

## Follow-up replay — 2026-09-23

After making `sd_erase()` use the selected eMMC partition limit, the complete
U-Boot harness and native Linux harness were rebuilt and rerun against the
current QEMU binary. Both exited 0 and their artifact/log/image manifests
verified with `sha256sum -c`.

- U-Boot/RPMB/Linux handoff: `.omo/evidence/cangyao-review-20260923/final-uboot/20260922T222717Z-1904920.cwJIq3/`
- Native Linux user-area/bootwp/negative controls: `.omo/evidence/cangyao-review-20260923/final-native/20260922T222801Z-1906143.hFd6z8/`

The U-Boot run writes a sentinel to the final boot0 block, attempts an erase
that crosses into boot1, and verifies both the sentinel and boot1's first block
remain unchanged. U-Boot still reports the transport command as completed
because QEMU returns R1b while setting `OUT_OF_RANGE`; the data-preservation
assertion is therefore the acceptance signal.

## P1-1 native SDHCI v3 single-variable experiment — 2026-09-22

Four variants were run with `CANGYAO_EMMC_TRANSPORT=native` against
`scripts/check-cangyao-emmc-linux.sh`. On SDHCI0 (`emmc=on`), defaults are
`sd-spec-version=2` and `capareg=0x280737ec34b4`; overrides come from
`CANGYAO_EMMC_SDHCI_SPEC` and `CANGYAO_EMMC_CAPAREG` in
`hw/riscv/cangyao_rv64.c`. Current Linux harness runs also record the raw
override state in `emmc-profile.env`, included in `artifacts.sha256`.

| Variant | `sd-spec-version` | `capareg` | Result |
| --- | --- | --- | --- |
| A | 2 | v2cap `0x280737ec34b4` | **PASS** — `CANGYAO_EMMC_READY=1`, boot SHA OK |
| B | 3 | v2cap | **FAIL** — `CANGYAO_EMMC_FAIL=boot0-sha:e3b0c442…` |
| C | 2 | v3cap `0x280737ec6481` | No `positive-write`; realize error in undersized negative |
| D | 3 | v3cap | **FAIL** — same `boot0-sha:e3b0c442…` as B |

Evidence (UTC run IDs):

- A: `.omo/evidence/cangyao-emmc-deep/native-spec-exp-A/20260922T125015Z-1660407.z5hw0o/`
- B: `.omo/evidence/cangyao-emmc-deep/native-spec-exp-B/20260922T125153Z-1662693.4CRqMX/`
- C: `.omo/evidence/cangyao-emmc-deep/native-spec-exp-C/20260922T125154Z-1662830.vAoSHb/`
- D: `.omo/evidence/cangyao-emmc-deep/native-spec-exp-D/20260922T125222Z-1663545.kN3m8K/`

### Single-variable conclusion (proven)

B ≡ D under identical failure markers: **`sd-spec-version=3` alone is the
runtime failure variable for native boot-partition I/O.** Changing only
`capareg` does not produce a live B/D-equivalent failure because variant C
never reaches guest I/O: with v3cap encoding and `sd-spec-version=2`,
`sdhci_check_capareg` / `sdhci_check_capab_freq_range` rejects realize with
`SD timeout clock frequency can have value in range 0-63 only`
(`hw/sd/sdhci.c`). Version 3 skips that frequency range check, so D starts
and then fails the same way as B. Capareg is therefore not an independent
on-line root cause under the tested encodings.

Command-level contrast (`positive-write/qemu.log`, `serial.log`):

| Check | A (v2 PASS) | B (v3 FAIL) |
| --- | --- | --- |
| `sdcard_*` trace lines | 183347 | 5297 |
| `idx:179` (EXT_CSD_PART_CONFIG) switches | 5 | 0 |
| CMD25 multi-block write | 102466 | 0 |
| guest `I/O error` in serial | 0 | 28 |
| `CANGYAO_EMMC_READY` / `boot0-sha` FAIL | READY=1 | FAIL empty SHA |

Host `sdhci_*` trace count is 0 in these runs because an earlier
`--trace "enable=sdhci*,enable=sdcard*"` invocation only honored one
`enable=`. The script now passes two `--trace enable=…` flags; a re-run can
refresh host traces without changing the single-variable result above
(card-side `sdcard_*` and guest serial already close the matrix).

### Mechanism status (not proven)

Linux enables `SDHCI_AUTO_CMD23` for spec ≥ 3.0 when ADMA and related host
caps allow (`drivers/mmc/host/sdhci.c`). QEMU `sdhci_end_transfer` only
auto-issues CMD12 for `SDHC_TRNS_ACMD12`; `SDHC_TRNS_ACMD23` has no consumer
in this tree. That mismatch is the leading hypothesis for partition-switch /
boot-read breakage under v3, but it is **not** recorded as confirmed root
cause: single-block boot reads and the CMD06 `sendingdata` stall still need a
closed causal chain. Per handoff constraint, do not promote Auto-CMD23 to
proven.

### Decision

**Keep `emmc=on` SDHCI0 on the conservative v2 configuration**
(`sd-spec-version=2`, `capareg=0x280737ec34b4`) as the supported native
config. Do not enable Auto-CMD23 in QEMU for this round. Env overrides remain
a debug switch only (defaults unchanged). This closes P1-1 for acceptance
scope (QEMU-only).

## P1-2 boot partition write protect — 2026-09-22

Native-only cases `bootwp` and `bootwp-remount` run after the two positive
user-area boots. Linux exposes eMMC boot partitions with `force_ro` default
true (`mmc_part_add(..., ro=true)` for boot areas); QEMU `sd_blk_write` does
not implement `EXT_CSD_BOOT_WP` hardware lock bits—acceptance covers the
software force_ro contract plus partition-bounds isolation.

Evidence (exit 0):
`.omo/evidence/cangyao-emmc/linux-runs/20260922T135504Z-1699389.EX0RgY/`

| Case | Markers |
| --- | --- |
| `bootwp` | `BOOT0/1_DEFAULT_RO=1`; `BOOT0/1_RO_REJECT=1`; unlock + `BOOT0_UNLOCK_WRITE=1`; `BOOT0_OOB_REJECT=1` (1 MiB bound); `BOOT1_ISOLATED=1`; `BOOT0_RELOCK=1`; `USER_ISOLATED=1`; `BOOTWP=1` |
| `bootwp-remount` | `BOOT0_PERSIST=1`; `BOOT1_PERSIST=1`; `BOOT0_REMOUNT_DEFAULT_RO=1`; `BOOT0_REMOUNT_RO_REJECT=1`; `BOOTWP_REMOUNT=1` |
| host | `BOOT0_UNLOCKED_SHA` matches offline image; `BOOT1` still seed SHA; user `guestwrite` `debugfs` dump OK; all manifests `sha256sum -c` OK |

QEMU change: `address_in_range` in `hw/sd/sd.c` now limits offsets to
`boot_part_size` / `rpmb_part_size` when `EXT_CSD_PART_CONFIG` selects those
partitions (previously always compared against user-area `sd->size`, so a
boot-partition write past 1 MiB could land in the next region). OOB guest
write at sector 2048 is rejected. `sd_erase()` now uses the same selected
partition limit and rejects an erase whose inclusive end block would exceed it.
The U-Boot replay writes a sentinel to the final boot0 block, attempts a
two-block erase starting there, and then verifies both boot0 and boot1 data are
unchanged. Since CMD38 still returns R1b while setting `OUT_OF_RANGE`, the
assertion is data preservation rather than a command-level failure status.

No physical device was used. Scope remains QEMU-only (no board BOOT_WP
fuse behavior).

## P1-3 RPMB negative controls — 2026-09-22

`scripts/check-cangyao-emmc-uboot.sh` extended after the authenticated
roundtrip (counter 0→1) with wrong-key **write**, stale-counter replay, and
exact first-OOB address (block 4096 on a 1 MiB / 4096-block RPMB) for both
read and write. Every reject is followed by counter + original-data checks.

U-Boot change: `mmc rpmb write` accepts an optional 6th argument
`forced-counter` (`dectoul`); `mmc_rpmb_write` is a thin wrapper over new
`mmc_rpmb_write_counter(..., forced_counter)` so stale-counter replay can be
driven without mutating the live counter. QEMU change:
`emmc_rpmb_blk_write` / `emmc_rpmb_blk_read` reject
`address * 256 + 256 > rpmb_part_size` with `RPMB_RESULT_ADDRESS_FAILURE`
(HMAC and counter checks still run first on write). U-Boot parses the RPMB
block argument with `hextoul`, so the OOB command uses `1000` (=4096).

Evidence (exit 0):
`.omo/evidence/cangyao-emmc-deep/uboot/20260922T142455Z-1760283.9hCW6H/`

| Negative control | Observed reject | Post-reject invariant |
| --- | --- | --- |
| Wrong-key read (pre-existing) | `MAC error on block #0` | `RPMB_BAD_KEY=1` |
| Wrong-key write blk1 | `Authentication failure` | `RPMB_BAD_KEY_WRITE=1` |
| Stale counter (forced=0) blk0 | `Counter failure` | `RPMB_STALE_COUNTER=1` |
| OOB write block 4096 | `Address failure` | `RPMB_OOB_WRITE=1` |
| OOB read block 4096 | `Address failure` | `RPMB_OOB_READ=1` |
| Counter after all rejects | — | still `RPMB Write counter= 1`; `RPMB_COUNTER_AFTER_NEG=1` |
| blk0 original data | — | `cmp.b` identical; `RPMB_DATA_AFTER_NEG=1` |
| blk1 never written | — | still zeroed after `mw.b` clear; `RPMB_BLK1_UNCHANGED=1` |
| Suite close | — | `RPMB_NEG=1`; final counter still 1; key reprogram still rejected |

All manifests (`artifacts`/`logs`/`final-image`) `sha256sum -c` OK; no
`FAIL` marker; Linux handoff `CANGYAO_EMMC_UBOOT_LINUX=1` still reached.
QEMU-only; no physical RPMB.

## P1-4 anti-false-pass negative controls — 2026-09-22

`scripts/check-cangyao-emmc-linux.sh` now injects three harness faults after
the positive boots and requires an **explicit reject** plus **absence of
success markers** (not merely “READY never appeared”). Each case has its own
`serial.log`/`qemu.log` and `logs.sha256`.

| Control | Injection | Required reject evidence | Forbidden markers |
| --- | --- | --- | --- |
| Wrong partition seed | Replace ext4 `hostseed` on the live user area (native restores from the live image so `guestwrite` is preserved), keep the original expected SHA | `CANGYAO_EMMC_FAIL=hostseed-sha:…` after `CANGYAO_EMMC_LINUX=1` | `READY=1`, `WRITE=1`, `REMOUNT=1` |
| Corrupted Image | QEMU loader file = copy of `Image` with leading bytes overwritten | serial: `Illegal instruction` / `Unhandled exception` / `Please RESET the board` (or other boot-reject tokens) | `READY=1`, `WRITE=1`, `LINUX=1`, fixture `FAIL=` |
| Missing initrd | Empty file passed as the initrd loader | `qemu.log`: `Cannot load specified image` / `empty file` | same as corrupt Image |

Evidence (exit 0):

- PCI: `.omo/evidence/cangyao-emmc/linux-runs/20260922T145914Z-1817611.1jpZf0/`
- native: `.omo/evidence/cangyao-emmc/linux-runs/20260922T145646Z-1813762.OOhElC/`

Wrong-seed runs before bootwp so boot0 still matches `boot0_sha`; hostseed is
then restored before bootwp and host offline verification. Corrupt-image and
missing-initrd run after absent/wrong-type. Positive write/remount, native
bootwp, host `guestwrite` dump, and prior negative cases still pass in the
same run. QEMU-only.

## Scope

`scripts/check-cangyao-emmc-linux.sh` exercises the opt-in PCI-backed eMMC
model on Cangyao-RV64. It attaches `sdhci-pci` to the empty
`cangyao-rp2` root port and attaches QEMU's `emmc` child to the exact
`cangyao-rp2/emmc-host/sd-bus` bus. The machine's default topology is not
changed, and this test does not claim native SoC eMMC wiring, board behavior,
boot-from-eMMC, RPMB, or HS400 behavior.

## Acceptance

Every invocation creates a fresh 64 MiB regular file under its evidence
directory and formats the entire file as ext4 (no partition table). Host `debugfs -w` seeds `hostseed`
before boot. The first Linux boot discovers an MMC card through sysfs, checks
that its card type is `MMC` and its parent driver is `sdhci-pci`, mounts the
actual discovered `/dev/mmcblk*`, verifies `hostseed`, writes and syncs a
distinct `guestwrite` payload, then unmounts. A second boot remounts the same
image and verifies both checksums. After QEMU exits, read-only `debugfs` dumps
`guestwrite` and the host compares its checksum to the guest's expected hash.

The negative boots are also full OpenSBI -> U-Boot -> Linux boots. One omits
the eMMC and requires an explicit `CANGYAO_EMMC_REJECTED=absent` result. The
other supplies an SD card to the same PCI SDHCI host and requires the guest to
identify `SD` and reject it as the wrong type. A QEMU preflight failure cannot
be mistaken for either negative result because the fixture's Linux and ready
markers are required.

Both positive cases read the IRQ number from the discovered PCI device's
sysfs `irq`, sum only CPU counters on its `/proc/interrupts` row, and require
a positive delta across mount/I/O/unmount. Missing counters fail the test.
This proves IRQ activity on that line, not electrical timing fidelity.

## Reproduce

```sh
bash scripts/check-cangyao-emmc-linux.sh
```

Use `--help` for the bounded, environment-variable-only CLI. The script does
not accept a block-device argument and never touches `/dev/sda` or any other
physical device. Existing firmware, kernel, U-Boot, and Buildroot initramfs
outputs are consumed read-only; no build is performed. Evidence and retained
logs are written under `.omo/evidence/cangyao-emmc/linux-runs/<run-id>/`.

The attachment arguments, in addition to the existing Cangyao boot chain, are:

```sh
-drive if=none,id=emmc-img,format=raw,file=/absolute/path/to/private-emmc.ext4 \
-device sdhci-pci,id=emmc-host,bus=cangyao-rp2,addr=0x0 \
-device emmc,bus=cangyao-rp2/emmc-host/sd-bus,id=emmc-test,drive=emmc-img
```

Use a private regular image. Do not substitute a physical device. This harness
creates the image itself; it does not accept an existing media image. The
test's Linux root remains the generated initramfs, not the eMMC filesystem.

## Evidence interpretation

`positive-write/serial.log` proves card identity, hostseed read, guest write,
sync, unmount, and the IRQ delta. `positive-remount/serial.log`
proves persistence in a new Linux boot. `host-verification.env` and
`verification.sha256` record the post-QEMU, offline read-only debugfs checksum.
`negative-*/serial.log` contains the explicit rejection markers; failure markers
and positive success markers are rejected in negative cases. `artifacts.sha256`
covers immutable inputs and the generated initrd, `final-images.sha256` covers
the final mutable images, and per-case `logs.sha256` covers retained logs.

## Verified result — 2026-09-17 (Asia/Shanghai)

Independent root replay completed with exit status 0:

```sh
CANGYAO_EMMC_EVIDENCE_DIR="$PWD/.omo/evidence/cangyao-emmc/root-runs" \
  bash scripts/check-cangyao-emmc-linux.sh
```

Evidence directory (run ID uses UTC):
`.omo/evidence/cangyao-emmc/root-runs/20260916T233141Z-712233.LpFGkL/`.

| Case | Observed result |
| --- | --- |
| First boot | `MMC`, `sdhci-pci`, `/dev/mmcblk0`; ext4 read/write and clean unmount; IRQ 25: 30 → 246 |
| Fresh second boot | Both file hashes match; clean unmount; IRQ 26: 30 → 175 |
| No added card | Linux reached; `REJECTED=absent`; no positive success marker |
| SD instead of eMMC | Linux reached; `WRONG_TYPE=SD`, `REJECTED=wrong-type`; no positive success marker |
| Host offline read | `debugfs` extraction is byte-identical to expected guest payload (`cmp` exit 0) |

Guest payload SHA-256:
`647c998acfc15658fa9fba954c7aef2e22fb8f2aad3c21c213c162e541bc7624`.
Linux IRQ numbers differ between boots and are therefore discovered, not hardcoded.
All seven SHA-256 manifests were rechecked successfully. `e2fsck -fn` on
the retained eMMC image completed all five passes with exit 0. Bash/sh syntax
checks and ShellCheck passed. `--help` succeeded; timeout `0` was rejected.
The extensionless guest init has no configured LSP; shell syntax and ShellCheck
provide static diagnostics. No QEMU C code, firmware or kernel rebuild was needed.

The earlier Luna run `linux-runs/20260916T152707Z-648760.8YqXGO` remains
historical evidence, not the final acceptance run: its pre-write image digest
was incorrectly included in the immutable manifest and its label-based IRQ
lookup returned `unavailable`. The final harness separates final image hashes
and requires discovered-IRQ counters. This is independent subtype coverage,
not a promotion of the main gate matrix or the final F4 provenance contract.

No physical SD device was opened, unmounted or passed through. This result
does not validate native SoC eMMC wiring, eMMC boot partitions, RPMB, HS400,
root-on-eMMC, boot-from-eMMC, or any physical board.

## 2026-09-24 fail-item closure replay

The eMMC model now rejects unauthenticated generic CMD17/CMD24 and CMD35/36/38
when the RPMB hardware partition is selected, using the existing
`ILLEGAL_COMMAND` card-status convention. Authenticated RPMB request/response
paths remain unchanged; this is still a single-frame implementation and does
not claim multi-frame HMAC/counter support.

The U-Boot harness selects RPMB partition 3 and records failed raw read/write/
erase commands, then verifies the authenticated RPMB payload and write counter
remain unchanged. Evidence (QEMU only, exit 0):
`.omo/evidence/cangyao-emmc-fix-20260924/final-uboot/20260923T234820Z-2081120.4kb6pP/`.

The same harness now erases boot0 block `0x7ff` exactly, verifies erased data,
restores its sentinel, and retains the crossing `0x7ff/2` data-preservation
case. QEMU is launched with `-d guest_errors`, so the crossing case also has
model-side `OUT_OF_RANGE` evidence in `qemu.log`; the U-Boot command result is
not described as status-verified.

Both eMMC harnesses save `CANGYAO_EMMC_SDHCI_SPEC` and
`CANGYAO_EMMC_CAPAREG` (including `<unset>`) plus QEMU HEAD, worktree status and
diff, source hash, exact build command, and QEMU binary hash. These files are
hashed by each run's `artifacts.sha256`; they are source/build hash evidence,
not a mathematical compiler proof. Linux native full replay (exit 0) is at
`.omo/evidence/cangyao-emmc-fix-20260924/final-linux/20260923T234908Z-2082375.AZdk4A/`.
