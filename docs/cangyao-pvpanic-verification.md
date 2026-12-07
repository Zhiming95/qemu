# Cangyao pvpanic-pci verification

## Scope

This note records the Cangyao-RV64 QEMU verification of the `pvpanic-pci`
guest crash-notification path, including a separately built Linux guest image.
It does not claim physical-board behavior.

## Facts used by the test

- `docs/specs/pvpanic.rst` defines the PCI interface as a one-byte event
  register in BAR0.
- `hw/misc/pvpanic-pci.c` registers a two-byte BAR0 memory region, identifies
  as Red Hat vendor `0x1b36`, device `0x0011`, and advertises `PVPANIC_EVENTS`
  by default.
- `hw/misc/pvpanic.c` returns the advertised event mask on reads. Writes are
  passed to `handle_event()`: zero and unknown-only bits are no-ops, while
  `PANICKED`, `CRASH_LOADED`, and `SHUTDOWN` generate their respective QMP
  paths. The implementation does not use the advertised mask to gate writes.

## Cangyao QTest behavior

`tests/qtest/cangyao-rv64-test.c` registers
`/machine/cangyao-rv64/p3_pvpanic_pci_guest_crash_notification`. The fixture
adds `pvpanic-pci` at BDF `06.0` on `pcie.0`, reads the identity through the
Cangyao ECAM window, assigns BAR0 to `0x80000000`, enables PCI memory, and
accesses the event byte through that BAR.

The fixture verifies:

- default capability readback is `0x7` (`PANICKED | CRASH_LOADED | SHUTDOWN`);
- zero and unknown-only (`0x80`) writes produce no QMP event;
- `PANICKED` produces `GUEST_PANICKED` with action `run` under
  `-action panic=none`;
- `CRASH_LOADED` produces `GUEST_CRASHLOADED` with action `run`;
- `PANICKED` produces action `pause` and `query-status` state
  `guest-panicked` after the fixture resumes the VM under
  `-action panic=pause`;
- `SHUTDOWN` produces `GUEST_PVSHUTDOWN` and `SHUTDOWN`; and
- advertising only `PANICKED` changes the capability readback but does not
  suppress a direct `CRASH_LOADED` write, matching the implementation.

Each write is followed by a QMP `query-status` barrier. A QMP event callback
records notification event names before the test consumes the expected event;
only the `RESUME` and `STOP` runstate controls are consumed without recording,
so a wrong notification cannot be hidden by a filtering event lookup.

## Linux and board boundary

Validation on 2026-09-12: the QTest binary build and dedicated test exited 0;
the main agent independently reran the dedicated test successfully. The
QTest evidence checker, shell syntax check, and diff whitespace check passed.
Logs are retained under `.omo/evidence/cangyao-pvpanic/`.

Reproduce the dedicated test with:

```sh
ninja -C build tests/qtest/cangyao-rv64-test
QTEST_QEMU_BINARY="$PWD/build/qemu-system-riscv64" timeout 30s \
  build/tests/qtest/cangyao-rv64-test \
  -p /riscv64/machine/cangyao-rv64/p3_pvpanic_pci_guest_crash_notification
```

`scripts/check-cangyao-p3.sh` now invokes this test and propagates failure.
The full P3 model sweep was not rerun for this addition.

The pre-existing Cangyao guest artifact still has `CONFIG_PVPANIC` unset. A
separate Linux output at `../linux/build/cangyao-pvpanic` was built from the
Cangyao defconfig with `CONFIG_PVPANIC=y` and `CONFIG_PVPANIC_PCI=y`. The
Linux launcher ran two private guests and passed both cases:

- `positive`: the driver bound at `0000:00:06.0`, read capability `7`, kept
  events at `7`, and a real PID1 exit produced the kernel panic plus QMP
  `GUEST_PANICKED`.
- `negative`: the same driver binding and real kernel panic occurred after its
  sysfs `events` value was changed from `7` to `0`; no QMP `GUEST_PANICKED`
  event was emitted.

Evidence is under
`.omo/evidence/cangyao-pvpanic/linux-runs-review3/20260912T044314Z-2127713/`.
This proves the QEMU and Linux guest path for the dedicated image. It does not
prove physical-board signaling.

## Launcher hardening review

The follow-up review found that the launcher could ignore a failing gzip
producer when cpio emitted no unexpected diagnostic. Injecting exit status 9
after successful decompression made the old launcher proceed to QEMU startup
instead of rejecting the input. The baseline script and reproduction log are
retained in `.omo/evidence/cangyao-pvpanic/hardening/`.

The first Linux panic message is also insufficient to finish the negative
case: `kernel/panic.c` prints it before invoking `panic_notifier_list`, where
the pvpanic driver writes its event. Acceptance must wait for the final
`---[ end Kernel panic ... ]---` marker and a subsequent correlated QMP
`query-status` response before checking notification absence.

The launcher now checks both extraction pipeline statuses, permits only GNU
cpio status 2 with the exact single `/dev/console` permission diagnostic,
and rejects a failed gzip producer. FIFO writers are held by the parent
shell; all three child processes are tracked, terminated and reaped on
normal completion and trapped exits.

Independent review on 2026-09-12 passed both real guest cases with the
stronger panic-end and QMP response checks. Fresh evidence:
`.omo/evidence/cangyao-pvpanic/hardening/runtime-final/20260912T082915Z-2156807/`.
Artifact and serial/QMP log hashes verified successfully. Additional checks:

- Injected gzip exit 9: rejected at decompression, before QEMU startup
  (`hardening/green.log`); the baseline continued to socket startup
  (`hardening/red.log`).
- Replaced `query-status` with an unknown command using the same response ID:
  the guest panicked, but the launcher rejected the QMP error response
  (`hardening/qmp-error.log` and its run directory).
- `CANGYAO_PVPANIC_TIMEOUT=0`: rejected before resource creation.
- SIGTERM during startup: exit 143, no remaining test QEMU or nc processes.
- Bash syntax, ShellCheck and diff whitespace checks passed.

This follow-up changes the dedicated launcher's acceptance and cleanup. The
Linux test is still separate from the main P4 matrix.
