# Cangyao P2 严格验收后续项

## 当前基线

提交本文件时，`scripts/check-cangyao-p2.sh`、完整 Cangyao QTest（41 项）和 manifest 一致性检查均已通过。这些结果只证明 QEMU 设备装配与已有自动化场景，不替代实体板验证。

已具备的 P2 证据包括 PL330 的内存复制、event/abort IRQ，SD 卡和 AHCI 磁盘后端创建，GEM 本地 DMA 环回与 netdev 绑定，DWC2 IRQ，XHCI/USB storage 枚举，以及 EDU 的 32-bit BAR、INTx 到 APLIC source 451 和 MSI 写入 S-mode IMSIC。

## 需要补齐的严格 P2 项

| 优先级 | 项目 | 需要实现 | 需要验证的可观察结果 | 依据 |
| --- | --- | --- | --- | --- |
| 完成 | PCIe MSI | EDU QTest 配置 64-bit MSI capability、S-mode IMSIC 地址 `0x0c080000` 与 data 31，并在开启 PCI Bus Master 后触发 endpoint。ECAM、32-bit 与 64-bit BAR 窗口未改动。 | QEMU trace 观察到 `edu-mmio` 触发后，对 `riscv.imsic` 的 `0x0c080000`、值 `0x1f`、4 字节写入；该写入由 IMSIC 模型置位对应 pending ID。INTx 路径仍由同一 QTest 覆盖。 | `hw/pci/pci.c`、`hw/intc/riscv_imsic.c`、`hw/misc/edu.c`、`tests/qtest/cangyao-rv64-test.c` |
| 完成 | XHCI 事件中断 | 第一个固定 `qemu-xhci` endpoint 配置 64-entry command/event ring、完整 16-byte ERST 与 MSI-X table；在包含 USB storage 的运行环境中执行 Enable Slot command。 | event ring 收到 `Command Completion`（成功、slot 1、cycle bit）；`USBSTS.EINT` 和 `ERDP.EHB` 置位。QEMU trace 观察到 MSI-X 对 S-mode IMSIC `0x0c080000`、data 31 的 4-byte 写入。 | `hw/usb/hcd-xhci*.c`、`tests/qtest/cangyao-rv64-test.c` |
| 完成 | SDHCI 数据与 IRQ | 三个 QEMU `generic-sdhci` sysbus 模型分别接入独立临时 raw `sd-card` 后端，保留 `-drive if=sd,index=0..2`；Linux-facing DT 则使用 `arasan,sdhci-8.9a` compatible；执行 PIO read（后端到卡）与 write（卡到后端）。 | 三组数据均逐字节匹配；每个传输的 command/transfer completion 经 APLIC sources 305–307 置 pending；全控制器 reset 后 block size 清零且卡仍在位。 | `hw/sd/sdhci.c`、`hw/riscv/cangyao_rv64.c`、`tests/qtest/cangyao-rv64-test.c` |
| 完成 | AHCI 数据与 IRQ | `sysbus-ahci` + `ide-hd` 接入临时 raw 后端，执行 LBA 0 的 512-byte DMA write 和 DMA read。 | 两次传输的 PRDBC 均为 512；D2H completion 使 APLIC source 302 pending；读回 guest buffer 与退出后 raw 后端均逐字节匹配写入内容。 | `hw/ide/ahci-sysbus.c`、`hw/ide/ahci.c`、`tests/qtest/cangyao-rv64-test.c` |
| 完成 | GEM 外部数据路径 | 保留 GEM0 本地 loopback；另以 `socket` netdev 后端和 Unix socket 对端执行外部 RX/TX，并启用 `filter-dump`。 | 外部 RX 帧进入 DMA RX descriptor，外部 TX 帧从 socket 对端读回且 TX descriptor 完成；两方向均使 APLIC source 300 pending，pcap 包含 TX 帧。GEM1 的实例、DTB 与 source 301 已由 P1 覆盖。 | `hw/net/cadence_gem.c`、`net/socket.c`、`net/dump.c`、`tests/qtest/cangyao-rv64-test.c` |
| 完成 | virtio-crypto ×2 | 固定 `virtio-crypto-pci` 于 PCIe 04.0/05.0；每个 endpoint 绑定独立、machine-internal `cryptodev-backend-builtin`（`/objects/cangyao-crypto0/1`）。PCI 子设备由枚举发现，故 DTB 只保留现有 PCI host，不虚构 endpoint 节点。 | 两个 endpoint 均为 vendor `1af4` / device `1054`、BAR4 modern virtio 1.0 capability 与 hardware-ready config。QTest 在 04.0 配置 control virtqueue，完成 AES-CBC session create（used ring 与 `VIRTIO_CRYPTO_OK`），INTx 经 APLIC source 448 pending。 | `hw/virtio/Kconfig`、`hw/virtio/virtio-crypto*.c`、`backends/cryptodev-builtin.c`、`tests/qtest/cangyao-rv64-test.c` |
| 完成 | PCIe 拓扑观测 | QTest 通过 QMP 的 HMP `info pci` 断言固定拓扑；不额外插入测试 endpoint。 | GPEX 主桥为 00.0；固定 XHCI 为 01.0/02.0、BAR0 64-bit、INTx pin A；virtio-crypto 为 04.0/05.0、BAR1 32-bit + BAR4 64-bit prefetchable、INTx pin A。GPEX 的四条 INTx 输入仍由 source 448-451 提供；crypto0 的 source 448 由 P2 crypto 场景实际触发。 | `hw/pci-host/gpex.c`、`hw/riscv/cangyao_rv64.c`、`tests/qtest/cangyao-rv64-test.c` |

## 完成判定

只有 P2-2 至 P2-7 都完成后，才可将 P2 标记为“严格 100%”。届时需要重新运行：

```bash
scripts/check-cangyao-p2.sh build/qemu-system-riscv64
scripts/check-cangyao-manifest.sh build/qemu-system-riscv64
QTEST_QEMU_BINARY="$PWD/build/qemu-system-riscv64" \
  build/tests/qtest/cangyao-rv64-test
```

P3 对由 gate 生成的完整模型目录做逐项 transport 分类、装配路径和证据记账；它不改变本节已完成的 P2 QEMU 证据。P4 才进入 OpenSBI、U-Boot、Linux 与 Buildroot 的 guest 启动验证及后续板级验证。
