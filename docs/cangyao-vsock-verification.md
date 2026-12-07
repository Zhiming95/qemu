# Cangyao Linux virtio-vsock verification

## Scope

`scripts/check-cangyao-vsock-linux.sh` boots the dedicated
`../linux/build/cangyao-vsock/arch/riscv/boot/Image` on the Cangyao-RV64
QEMU machine and exercises Linux virtio-vsock through
`vhost-user-vsock-pci`. This is QEMU-only evidence and does not claim
physical-board behavior.

The launcher uses 4 GiB of guest RAM from a shared
`memory-backend-memfd`, fixed guest CID 3, and host destination
`VMADDR_CID_HOST` (CID 2), port 4242. The backend's UDS base path is
`<uds-path>`; its per-port route is `<uds-path>_4242`.

## Backend

The backend is rust-vmm `vhost-device-vsock-v0.3.0`, source commit
`4fe41e353a005b1b7163f3f38efde3523f3b160c`, in the durable task-private
checkout `.omo/evidence/cangyao-vsock/backend/vhost-device`.

The Cangyao 4 GiB layout exposes 15 memory regions. The upstream v0.3
backend does not advertise configurable memory slots, so this QEMU rejects
its baseline limit of 8. The task-private copy applies
[`scripts/cangyao-vsock-backend.patch`](../scripts/cangyao-vsock-backend.patch),
advertising `CONFIGURE_MEM_SLOTS`; the backend handler reports 509 slots.

Reproduce the unprivileged pinned build from the QEMU repository root, with
Rust/Cargo 1.85.1 available on PATH. The clone command is for a fresh checkout:

```sh
mkdir -p .omo/evidence/cangyao-vsock/backend
git clone --branch vhost-device-vsock-v0.3.0 --depth 1 \
  https://github.com/rust-vmm/vhost-device.git \
  .omo/evidence/cangyao-vsock/backend/vhost-device
git -C .omo/evidence/cangyao-vsock/backend/vhost-device checkout \
  4fe41e353a005b1b7163f3f38efde3523f3b160c
git -C .omo/evidence/cangyao-vsock/backend/vhost-device apply \
  "$PWD/scripts/cangyao-vsock-backend.patch"
cargo build --release --locked --manifest-path \
  .omo/evidence/cangyao-vsock/backend/vhost-device/Cargo.toml \
  -p vhost-device-vsock -j 2
```

Recorded hashes:

- `Cargo.lock`: `8f227e71ed4b4ec18228cd1d5c4a07d944113f98d8ab4cec68a44b620f571992`
- `vhost-device-vsock`: `8c882be39109960296e3b320a6274f6c2af3211fe20c93e97b275453bf3479b4`

## Probes and cases

The init fixture mounts `/dev`, `/proc`, and `/sys`. The static guest
probe reads the local CID using `IOCTL_VM_SOCKETS_GET_LOCAL_CID` from
`/dev/vsock`, finds a bound non-control device below a virtio sysfs driver
whose name contains `vsock`, creates an AF_VSOCK stream, connects to CID 2
port 4242, and exchanges exact payload
`cangyao-vsock-payload` and reply `cangyao-vsock-reply`. The host fixture
listens on `<uds-path>_4242`, checks the exact payload, and returns the exact
reply.

The positive case requires Linux init, local CID 3, actual virtio-vsock sysfs
binding, socket creation, guest status 0 with exact payload/reply markers, and
host exact payload/reply markers.

The negative case starts the same backend and guest but omits the host listener.
It requires the same Linux, CID, sysfs-binding, and socket-creation markers,
then requires status 5 and `CANGYAO_VSOCK_CONNECT_ERR=...`. This proves a
working guest driver reaches connect and fails because the host route is absent;
socket-unsupported or unbound guests cannot satisfy the negative case.

Each run records input paths, backend commit, SHA-256 hashes, generated
initramfs, serial/QEMU/backend logs, and per-case result files under
`.omo/evidence/cangyao-vsock/linux-runs/<run-id>/`.

The successful validation run on 2026-09-13 was
`.omo/evidence/cangyao-vsock/linux-runs/20260913T003852Z-18475/`. The
negative case observed `CANGYAO_VSOCK_CONNECT_ERR=Connection timed out` with
status 5; the positive case observed exact guest and host payload/reply markers.
The launcher reaps QEMU, backend, host listener, and serial client on normal
and trapped exits.

## Reproduce

```sh
scripts/check-cangyao-vsock-linux.sh
```

The standalone launcher does not rebuild Linux, firmware, U-Boot, or Buildroot and
does not modify any canonical verification matrix or global gate. The full Cangyao
gate now consumes its positive `serial.log` as the producer for the single promoted
`vhost-user-vsock-pci` matrix row; the standalone launcher itself remains side-effect
free with respect to the committed matrix.

## Independent verification

The main agent independently ran the launcher successfully on 2026-09-13:
`.omo/evidence/cangyao-vsock/parent-review/20260913T004002Z-19211/`.
All input/source/backend and per-case log hashes verified. Both host and
guest recorded the exact request and response; the missing-listener case
reported connect failure with status 5 after successful binding and socket
creation. A separate SIGTERM test exited 143 with no remaining test QEMU,
backend or nc processes. Bash syntax and ShellCheck passed.

The integrated promotion replay is under
`.omo/evidence/cangyao-gates-vsock-promote-20260927/20260927T074350Z-2290487.tr7Sec/`.
Its matrix redemption is `181/181`; the repaired F4 collector independently verifies
`22/22` canonical producers in `f4-scope-fidelity-fixed.log`. This remains QEMU/Linux
guest evidence, not physical-board validation.
