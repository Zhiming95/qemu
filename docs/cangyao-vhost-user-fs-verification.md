# Cangyao vhost-user-fs 验证记录（2026-09-27）

## 结论

`vhost-user-fs-pci` 已完成一次真实 QEMU → Linux guest → virtiofsd 的读写闭环，
结果为 QEMU-only PASS。该结果关闭“缺少专用后端运行证据”的当前验证缺口，但不
等同于实体板、宿主 `/dev/fuse` 权限策略或生产 sandbox 配置验证。

## 复现

```sh
CANGYAO_QEMU=$PWD/build/qemu-system-riscv64 \
CANGYAO_VIRTIOFSD=/tmp/cangyao-vfs-probe.f5s4Cm/root/usr/libexec/virtiofsd \
CANGYAO_VHOST_USER_FS_EVIDENCE_DIR=$PWD/.omo/evidence/cangyao-vhost-user-fs \
scripts/check-cangyao-vhost-user-fs-linux.sh
```

脚本会从当前 Buildroot initramfs 构造临时 initrd，启动当前 Cangyao QEMU，挂载
`cangyao-vfs`，读取宿主写入的 `host-payload`，再写回 `guest-payload`。它同时要求
当前 Linux `.config` 中 `CONFIG_VIRTIO=y`、`CONFIG_VIRTIO_PCI=y`、
`CONFIG_FUSE_FS=y` 和 `CONFIG_VIRTIO_FS=y`。

## Fresh 证据

- 目录：`.omo/evidence/cangyao-vhost-user-fs/20260927T045837Z-1992139/`
- 串口标记：`CANGYAO_VHOST_USER_FS_LINUX=1`、`MOUNTED=1`、`READY=1`
- 宿主读入摘要：`c657f6cfc22c69eb576067d800fe14fd847b66aed9a3f02c54565c2b619a822f`
- guest 写回摘要：`320b3c338e3addaf4222b8b03631e8f0aef5391795e2349fb3daafa975599ce0`
- `artifacts.sha256` 与 `logs.sha256` 均通过 `sha256sum -c`
- virtiofsd 版本记录在 `virtiofsd.version`，QEMU 日志中仅有配置特性兼容性 warning，
  没有启动或传输失败。

## 矩阵边界

本次独立证据已被接入统一矩阵的 producer/token 定义；最终晋升仍需下一次 fresh
full gate 兑付并完成 F4 provenance。该兑付已在
`.omo/evidence/cangyao-gates-vhostfs-20260927-fixed/20260927T065138Z-2188670.rcH6dr/`
完成：vhost-user-fs lane PASS、矩阵 `180/180` claims、F4 `21/21` producers。
结论仍严格限于 QEMU/Linux guest，不延伸到实体板成熟度。
