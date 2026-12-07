# Cangyao Linux virtio-balloon verification

## Scope

`scripts/check-cangyao-balloon-linux.sh` boots the separately configured
Linux image at `../linux/build/cangyao-pvpanic/` on the Cangyao-RV64 QEMU
machine. It exercises one representative `virtio-balloon-pci` device and
does not claim physical-board behavior.

## Acceptance

The Linux init fixture mounts `/dev`, `/proc`, and `/sys`, waits for
`virtio_balloon` to bind under `/sys/bus/virtio/drivers/virtio_balloon/`, and
keeps PID 1 alive. The positive case then checks QMP `query-balloon.actual`
at the initial 4 GiB logical size, requests an inflate to 4032 MiB, waits
until `actual` is exactly 4227858432, requests a deflate to 4 GiB, and waits
until `actual` is exactly 4294967296. This verifies the guest driver, QMP
target command, and guest-reported completion rather than only command
acceptance.

The negative case boots the same kernel and fixture without a balloon device.
It requires the fixture to report `CANGYAO_BALLOON_BOUND=0`, and requires
both `query-balloon` and a `balloon` target command to return QMP errors. A
missing or unsupported device therefore cannot be mistaken for a passing
balloon operation.

Each run records SHA-256 hashes for QEMU, firmware, U-Boot, kernel, base and
generated initrds, and each case records hashes for serial, QMP, and QEMU
logs. The launcher tracks and reaps QEMU and both Unix-socket clients on all
exit paths.

## Reproduce

```sh
scripts/check-cangyao-balloon-linux.sh
```

The result is QEMU-only evidence under
`.omo/evidence/cangyao-balloon/linux-runs/<run-id>/`. The script expects the
existing firmware, U-Boot, Buildroot initramfs, and Linux build; it does not
build a kernel.

## Independent verification

On 2026-09-13 the main agent ran the launcher successfully (exit 0) and
verified all artifact and per-case log hashes. Evidence:
`.omo/evidence/cangyao-balloon/parent-review/20260913T002124Z-8752/`.
`balloon-progress.log` records actual memory reaching both targets, and the
negative case records `DeviceNotActive` for both queries and commands.
