# Cangyao vhost-user-rng Linux verification

## Scope

本记录只覆盖 QEMU `vhost-user-rng-pci` 的一个代表模型。 `vhost-user-rng` device
及其他包装层仍保留 `external_fixture_required`，不把一个代表模型扩展成全部
vhost-user 变体。结论是 QEMU/QTest/Linux guest 证据，不是实体板或 silicon 验证。

## Fail 与根因

首次启动在 guest 进入 Linux 前失败：

```text
vhost backend memory slots limit (8) is less than current number of used (15)
```

根因是 rust-vmm `vhost-device-rng` 后端只声明 `MQ`，没有声明
`CONFIGURE_MEM_SLOTS`。修复位于外部 backend checkout，精确 diff 固化在
`scripts/cangyao-vhost-user-rng-backend.patch`，并已重新编译
`vhost-device-rng`。

第二个可复现问题是异步时序：`/sys/class/misc/hw_random/rng_current` 先出现，
PCI virtio sysfs 子设备稍后出现。`tests/data/cangyao-vhost-user-rng-init` 现在
等待 PCI `virtio*` child 和 `virtio_rng` driver，再执行 `/dev/hwrng` 读取。

## Guest contract

成功日志必须包含：

```text
CANGYAO_VHOST_USER_RNG_LINUX=1
CANGYAO_VHOST_USER_RNG_CURRENT=virtio_rng.0
CANGYAO_VHOST_USER_RNG_VIRTIO=virtio2
CANGYAO_VHOST_USER_RNG_DRIVER=virtio_rng
CANGYAO_VHOST_USER_RNG_BYTES=32
CANGYAO_VHOST_USER_RNG_NONZERO=1
CANGYAO_VHOST_USER_RNG_READY=1
```

`/dev/hwrng` 的 32 字节读取由 guest `dd` 完成，`NONZERO=1` 防止只验证设备枚举。

## Evidence

- Initial red: `.omo/evidence/cangyao-vhost-user-rng-promote-20260927/20260927T091918Z-2461140/`
- Standalone green:
  `.omo/evidence/cangyao-vhost-user-rng-promote-20260927/20260927T093501Z-2468693/`
- Integrated full gate:
  `.omo/evidence/cangyao-gates-vhost-user-rng-20260927/20260927T094220Z-2481313.qaiCdE/`

The integrated gate exited 0 with 18/18 lanes PASS, F4 `23/23` canonical producers,
matrix `182/182` token-bearing claims over 368 records, and final-manifest checksum
verification passing. Current counts are 48 `guest_driver_datapath`, 46
`external_fixture_required`, and runtime-optional backlog 249.

## Reproduction

```bash
CANGYAO_VHOST_USER_RNG_EVIDENCE_DIR="$PWD/.omo/evidence/cangyao-vhost-user-rng-replay" \
  scripts/check-cangyao-vhost-user-rng-linux.sh
```

The full gate is the only command that makes a matrix/F4 redemption claim:

```bash
CANGYAO_VIRTIOFSD=/tmp/cangyao-vfs-probe.f5s4Cm/root/usr/libexec/virtiofsd \
CANGYAO_GATES_EVIDENCE_DIR="$PWD/.omo/evidence/cangyao-gates-vhost-user-rng-replay" \
timeout 3600 scripts/check-cangyao-gates.sh --full --no-build \
  --qemu "$PWD/build/qemu-system-riscv64"
```

## Marker-race repair (2026-09-27)

An SMP guest could interleave deferred printk output with the exact serial marker,
although `/sys/class/misc/hw_random/rng_current` and the virtio device were correct.
The fixture now waits for the `virtio_rng` driver symlink, lowers informational printk,
and emits a final complete marker burst after the data read. Replays passed twice:

- `.omo/evidence/cangyao-vhost-user-rng-replay-20260927-r6/20260927T114508Z-2686838/`
- `.omo/evidence/cangyao-vhost-user-rng-replay-20260927-r7/20260927T114540Z-2687297/`

The patched representative gate passed 12/12 lanes, including RNG and SCSI:
`.omo/evidence/cangyao-gates-vhost-user-scsi-optional-20260927/20260927T114623Z-2687797.pOSbCP/`.

Fresh full-gate closure is recorded at
`.omo/evidence/cangyao-gates-full-maturity-20260927/20260927T115844Z-2719953.a3TA6L/`:
exit 0, 19/19 lanes PASS, F4 24/24, matrix 183/183 claims. The earlier 18/18 run remains
historical pre-marker-race evidence; the fresh run is the current maturity result.
