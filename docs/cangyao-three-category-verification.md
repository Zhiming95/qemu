# Cangyao: three optional category verification

Scope: one representative each for memory ballooning, shared-memory
communication and host/guest socket communication. Results are QEMU-only.
This work does not change the default device topology or treat optional model
variants as separate peripheral categories.

## Acceptance

| Category | Required observable result | Negative control |
| --- | --- | --- |
| Memory balloon | Linux virtio-balloon binding; guest acknowledges inflation and deflation via QMP actual memory values | Missing device or rejected request cannot produce a successful transition claim |
| Shared memory | Host challenge read by Linux userspace through discovered ivshmem BAR2; guest response verified in host backing file | Corrupted challenge cannot produce the normal response |
| Host/guest sockets | Linux AF_VSOCK payload exchange through a working host backend | Disconnected backend or absent endpoint cannot produce successful exchange |

## Execution status

All three categories have passed independent review and execution:

- Memory balloon: `scripts/check-cangyao-balloon-linux.sh` exited 0. Actual
  guest-reported memory changed from 4294967296 to 4227858432 bytes and back.
  The device-absent guest booted normally and both QMP operations returned
  `DeviceNotActive`. Evidence:
  `.omo/evidence/cangyao-balloon/parent-review/20260913T002124Z-8752/`.
- Shared memory: `scripts/check-cangyao-ivshmem-linux.sh` passed the positive
  exchange, corrupt-challenge and device-absent cases. Input/source and log
  hashes were rechecked on 2026-09-13. Evidence:
  `.omo/evidence/cangyao-ivshmem/parent-review/20260912T084848Z-2175731/`.

- Host/guest sockets: `scripts/check-cangyao-vsock-linux.sh` exited 0 with
  `vhost-user-vsock-pci`. The Linux guest reported CID 3 through the standard
  `/dev/vsock` ioctl and bound `vmw_vsock_virtio_transport`. It connected to
  host CID 2, port 4242, sent `cangyao-vsock-payload` and verified
  `cangyao-vsock-reply`; the host independently verified the request. With
  the host listener absent, driver binding and AF_VSOCK socket creation
  still passed while connect failed (probe status 5). Evidence:
  `.omo/evidence/cangyao-vsock/parent-review/20260913T004002Z-19211/`.

The vsock path uses the dedicated kernel
`../linux/build/cangyao-vsock/arch/riscv/boot/Image` and an unprivileged
vhost-device-vsock UDS backend. Its library implements configurable memory
slots, but the backend initially did not advertise that capability, causing
QEMU startup to reject Cangyao's 15 mappings against the legacy 8-slot limit.
`scripts/cangyao-vsock-backend.patch` enables capability negotiation; the
machine memory layout is preserved. Backend build details belong in
`docs/cangyao-vsock-verification.md`.

Input and serial/backend/host log hashes for the independent vsock run all
verified. No test QEMU, backend or nc processes remained after completion.

## Unified gate entry

The three launchers are integrated as `linux-balloon`, `linux-ivshmem`, and
`linux-vsock` in `scripts/check-cangyao-gates.sh`. `--full` enables them
automatically. To run them with the quick platform checks without a model
variant sweep:

```sh
scripts/check-cangyao-gates.sh --quick --no-build --with-optional-categories
```

Each category receives the gate-selected QEMU binary and writes fresh
evidence below the current gate run's `optional-categories/` directory.
Category failures contribute to the overall failure result without skipping
later category checks. Missing dependencies fail their category rather than
silently skipping it.

For alternative Linux builds, set `CANGYAO_BALLOON_KERNEL`,
`CANGYAO_IVSHMEM_KERNEL`, or `CANGYAO_VSOCK_KERNEL`. These override the
kernel only for that category; the generic `CANGYAO_KERNEL` remains the
baseline BSP setting. Defaults retain the separately verified Linux builds.

Unified gate inclusion does not promote these claims into the main P4 model
matrix. Its counts and 20-log full-run producer manifest remain unchanged.

### Integrated verification on 2026-09-13

The main agent ran the command above against the fixed reviewed scripts:
all eight gates passed, exit 0. Each category's positive and negative cases
ran in the same gate directory, and all input and per-case log hashes
verified. Evidence:
`.omo/evidence/cangyao-category-gate/final/20260913T055331Z-10849.Bcz1SV/`.

A separate failure-propagation run supplied a nonexistent
`CANGYAO_BALLOON_KERNEL` and `CANGYAO_VSOCK_BACKEND`. The two gates reported
FAIL, `linux-ivshmem` still executed and passed, the matrix structure check
still ran, and the overall runner exited 1. Evidence:
`.omo/evidence/cangyao-category-gate/negative/20260913T055552Z-13367.QKRJzM/`.
No missing prerequisite was reported as a pass or a skip.

The unchanged quick tier was also verified before integration. The first
integration attempt under `cangyao-category-gate/integrated/` was interrupted
by concurrent edits to the running shell script; it is not acceptance
evidence. `reviewed-controls.sha256` binds the fixed scripts used by the
successful run and the subsequent negative run. Shell syntax, ShellCheck
and whitespace checks passed. The complete `--full` tier was not rerun for
this integration, so this result does not redeem the full model matrix.
