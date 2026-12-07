# Cangyao QEMU 发布验证记录（2026-09-28）

> 历史记录：其中 `/tmp` 源码快照和后端路径不可持久重放。本记录已由
> `cangyao-release-validation-2026-09-30.md` 的持久源码/运行时归档、全量散列和
> 隔离 guest 启动验证取代；不要再将本页单独作为当前 release provenance。

本记录覆盖发布前约定的三项验证：源码/依赖冻结、干净构建及完整门禁、隔离安装包
启动验证。范围是 QEMU/Linux/受控后端，不包含实体板或 silicon。

## 1. 源码与依赖冻结

当前工作区生成了源文件快照清单：

`.omo/release-validation-source-manifest.tsv`

清单包含当前快照的 16,670 个源文件以及每个文件的
SHA-256 和字节数；构建环境记录在 `.omo/release-validation-environment.txt`。
当前工作区原本有未提交修改，因此这次验证冻结的是工作区快照，Git HEAD 仅作为
provenance 记录，发布时仍需将快照正式提交或导出归档。

## 2. 干净构建与完整门禁

干净源码快照在全新 `build/` 中完成配置和构建：

- QEMU 11.0.3，目标 `riscv64-softmmu`。
- `ninja -C build -j2` 完成 2,768/2,768 个构建目标。
- 新二进制：`/tmp/cangyao-release-validation.ijyldu/source/build/qemu-system-riscv64`。

最终完整门禁证据：

`.omo/evidence/cangyao-release-validation-gate/20260928T030840Z-3934133.IHGBDj/`

23/23 lanes PASS：AIA、P3、Linux BSP、DTB compatibility、eMMC Linux、eMMC U-Boot、
virtio-fs、balloon、ivshmem、vsock、RNG/SCSI/SND/GPIO/I2C/SPI、16 个 P4 profiles、
F4 scope-fidelity 和 matrix 均通过。矩阵证据为
`spi-nor=FRESH boot=FRESH emmc-linux=FRESH emmc-uboot=FRESH`。

## 3. 隔离安装包启动

干净构建通过 `meson install --destdir` 安装到独立 staging 目录，使用 staging 中的
QEMU 二进制完成：

- `QEMU emulator version 11.0.3` 启动。
- `cangyao-rv64` 生成非空 DTB。
- `-device help` 找到 `virtio-net-pci`、`nvme`、`ufs`、`virtio-gpu-pci`、
  `virtio-sound-pci`、`vfio-pci`、`usb-host`、`scsi-generic` 和
  `virtio-input-host-pci`。
- staging 产物及日志 SHA-256 校验通过。

隔离包证据目录：

`.omo/evidence/cangyao-release-validation-package-20260928.X0rXPC/`

## 发布判断

三项验证均已完成，当前可以发布 **RC/测试版**。正式稳定版还需要将当前工作区快照
提交或导出为正式归档，并在干净机器上按同一命令重放一次；这属于发布工程收尾，不是
外设模型缺失。
