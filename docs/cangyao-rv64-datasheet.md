# 苍曜 RV64 数据手册（QEMU 实现基线）

**状态：** P5 QEMU 管理域 + P4 Linux BSP 验证基线
**机器名：** `cangyao-rv64`
**适用范围：** 本文档描述当前 QEMU machine 实现及其运行时生成的 DTB，不是物理芯片规格书。

## 1. 使用边界

本文是 P4 固件、引导加载器和 Linux 移植的机器合同。地址、IRQ、DTB compatible 与默认接线均来自 `hw/riscv/cangyao_rv64.c` 和 `include/hw/riscv/cangyao_rv64.h`。

- 可将本文列出的地址、IRQ 和 DTB 节点用于 QEMU 下的软件移植。
- 不能把本文推断为实体芯片寄存器定义、时钟/复位时序、引脚复用、电气参数或启动介质布局。
- 设备寄存器语义以所列 QEMU 设备模型的上游实现为准；本项目没有为其另行定义私有寄存器手册。
- P3 的 368 条模型 catalog 是 QEMU 设备可用性与装配证据，不代表全部为默认 SoC 外设。

## 2. 顶层架构

| 项目 | 当前实现 |
|---|---|
| ISA | RISC-V 64-bit，DTB 按实际 CPU ISA 属性生成 |
| CPU 拓扑 | 8 个 RV64 应用 hart（两个 4-hart cluster）+ 3 个 RV32I 管理 hart；Linux DT 仅含前 8 个 |
| cluster0 | hart 0–3，`cangyao-big-riscv-cpu`，RVV VLEN=256 bit |
| cluster1 | hart 4–7，`cangyao-little-riscv-cpu`，不配置 RVV |
| hart ID | 应用域 0–7；管理域 `0x100`–`0x102` |
| 默认/最小/最大 CPU 数 | 1.2/1.3 均为 11，1.0/1.1 均为 8；不能以 `-smp` 改变拓扑 |
| 默认 RAM backing | 4 GiB，基址 `0x9000_0000`；实际大小由 QEMU `-m` 决定 |
| ROM/reset vector 区 | `0x0000_0000`，16 KiB |
| 时基 | 10 MHz |
| 中断架构 | RISC-V AIA：ACLINT + IMSIC-M/IMSIC-S + APLIC-M/APLIC-S |
| PCIe | GPEX 根复合体，ECAM、32-bit/64-bit MMIO、PIO 均已映射 |

机器生成根节点 `model = "cangyao-rv64"`、`compatible = "cangyao,rv64"`。为避免 RAM 与固定高 MMIO 重叠，生成 DTB 将 RAM 表示为不连续的 memory bank：低 bank 从 `0x9000_0000` 延伸至 `0xfb00_0000`，高 bank 从 `0x1_0000_0000` 开始。默认 `-m 4G` 向 guest 公布 4016 MiB RAM；中间 80 MiB aperture 由 MMIO 占用，不可作为 RAM 使用。

在默认机型 1.3 中，物理 RAM 的映射与这两个 bank 对齐；增加 `-m` 不会让 MMIO 窗口里未实现的地址变成 RAM。显式选用 1.0–1.2 时保留旧的物理映射。

应用核为固定的异构组合：可省略 `-cpu` 或指定 `-cpu cangyao-big`，后者不会把小核改成大核。USB 控制器为固定接线，不能用 `usb=off` 禁用。非空 `dt-compatible` 可以覆盖 **QEMU 自动生成** 的设备树根节点兼容字符串，不会改写用户提供的 DTB。

## 3. 地址空间

地址和范围采用 `[base, base + size)` 表示。

| 区域 | 基址 | 大小 | 说明 |
|---|---:|---:|---|
| ROM/reset vector | `0x0000_0000` | 16 KiB | QEMU 构造的复位向量/ROM |
| ACLINT | `0x0200_0000` | 64 KiB | MSWI + MTIMER |
| IMSIC-M | `0x0c00_0000` | 512 KiB | M-mode MSI 文件区域 |
| IMSIC-S | `0x0c08_0000` | 512 KiB | S-mode MSI 文件区域 |
| APLIC-M | `0x0d00_0000` | 512 KiB | M-mode APLIC；1.0–1.2：512 个源，1.3：672 个源 |
| APLIC-S | `0x0d08_0000` | 512 KiB | S-mode APLIC；1.0–1.2：512 个源，1.3：672 个源 |
| PCIe ECAM | `0x0a40_0000_00` | 256 MiB | bus 0–255，generic ECAM |
| PCIe 32-bit MMIO | `0x8000_0000` | 256 MiB | PCI BAR window |
| DRAM low bank | `0x9000_0000` | 最大 1712 MiB | 至 `0xfb00_0000`，大小受 `-m` 限制 |
| 高 MMIO aperture | `0xfb00_0000` | 80 MiB | 固定外设覆盖区，不在 guest RAM DTB 中 |
| DRAM high bank | `0x1_0000_0000` | 默认 2304 MiB | 默认 `-m 4G` 时的第二个 memory bank |
| PCIe 64-bit MMIO | `0x0b00_0000_00` | 4 GiB | PCI 64-bit BAR window |
| PCIe PIO | `0x0c00_0000_00` | 64 KiB | PCI I/O port window |
| USB0 / USB1 | `0xfc00_0000` / `0xfc40_0000` | 各 68 KiB | DWC2 |
| UART0 | `0xfd89_0000` | 4 KiB | NS16550A，默认 stdout |
| GPIO0 | `0xfd8a_0000` | 4 KiB | SiFive GPIO |
| PWM0–3 | `0xfd8b_0000` | 16 KiB | 每实例 4 KiB |
| GEM0 / GEM1 | `0xfe1b_0000` / `0xfe1c_0000` | 各 16 KiB | Cadence GEM |
| AHCI0–2 | `0xfe21_0000` / `0xfe22_0000` / `0xfe23_0000` | 各 64 KiB | sysbus AHCI |
| SDHCI0–2 | `0xfe2b_0000` / `0xfe2c_0000` / `0xfe2d_0000` | 各 4 KiB | QEMU generic SDHCI；Linux binding 为 `arasan,sdhci-8.9a` |
| I2C1–5 | `0xfea9_0000` | 20 KiB | 5 个 i.MX I2C，4 KiB stride |
| DMA0 / DMA1 | `0xfea1_0000` / `0xfea3_0000` | 各 16 KiB | PL330 |
| Timer0–29 | `0xfeae_0000` | 120 KiB | CMSDK APB timer，4 KiB stride |
| SPI0–4 | `0xfeb0_0000` | 16 KiB | PL022，4 KiB stride |
| WDT0–4 | `0xfeb0_5000` | 20 KiB | CMSDK APB watchdog，4 KiB stride |
| UART1–9 | `0xfeb4_0000` | 36 KiB | 9 个 NS16550A，4 KiB stride |
| PWM4–15 | `0xfebd_0000` | 48 KiB | 12 个 SiFive PWM，4 KiB stride |
| TS ADC | `0xfec0_0000` | 4 KiB | STM32F2xx ADC 通用替代模型 |
| SAR ADC | `0xfec1_0000` | 4 KiB | STM32F2xx ADC 模型 |
| RTC | `0xff00_0000` | 4 KiB | PL031 通用 RTC；苍曜扩展窗口 |
| 管理共享 SRAM | `0xff20_0000` | 64 KiB | 三个 16 KiB raw 固件槽 + 16 KiB 共享数据区；1.2/1.3 |
| PMU / DDR / NPU 管理控制 | `0xff21_0000` / `0xff22_0000` / `0xff23_0000` | 各 64 KiB | RV32 管理核启动、reset、fault、recovery；1.2/1.3 |
| 管理 mailbox | `0xff24_0000` | 64 KiB | 三通道 request/response，stride 4 KiB；1.2/1.3 |
| GPIO1–4 | `0xfec2_0000` | 16 KiB | SiFive GPIO，4 KiB stride |
| I2C6–8 | `0xfec8_0000` | 12 KiB | 3 个 i.MX I2C，4 KiB stride |
| OTP | `0xfecc_0000` | 4 KiB | SiFive U OTP |
| SPI5 | `0xfecc_1000` | 4 KiB | PL022 |
| DMA2 | `0xfed1_0000` | 16 KiB | PL330 |
| SiFive test | `0xff80_0000` | 4 KiB | QEMU 退出/测试设备 |

## 4. 中断与 AIA

所有下表外设中断接入 APLIC；DTB 使用 APLIC-S 作为普通外设 `interrupt-parent`。PCIe INTx 映射到 APLIC-S source 448–451，MSI parent 为 IMSIC-S。

| 功能块 | APLIC source |
|---|---:|
| UART0 | 156 |
| UART1–9 | 379–387 |
| I2C0 | 157 |
| I2C1–5 | 333–337 |
| I2C6–8 | 408–410 |
| SPI0–5 | 373–378 |
| WDT0–4 | 368–372 |
| Timer0–29 | 338–367 |
| GPIO0–4（1.0–1.2） | 每个 bank 一条汇聚中断，依次为 403–407 |
| GPIO0–4（1.3，pin 0） | 依次为 403–407，不再汇聚其他引脚 |
| GPIO0–4（1.3，pin 1–31） | 各 bank 内按引脚递增：GPIO0 为 512–542，GPIO1 为 543–573，GPIO2 为 574–604，GPIO3 为 605–635，GPIO4 为 636–666 |
| PWM0–15 | 158–173 |
| SAR ADC / TS ADC | 401 / 402 |
| RTC | 424 |
| 管理域响应 PMU / DDR / NPU | 425 / 426 / 427 |
| USB0 / USB1 | 96 / 97 |
| DMA0 | abort 50；event 51–55 |
| DMA1 | abort 56；event 57–61 |
| DMA2 | abort 62；event 63–67 |
| GEM0 / GEM1 | 300 / 301 |
| AHCI0–2 | 302–304 |
| SDHCI0–2 | 305–307 |
| PCIe INTx | 448–451，pin/slot swizzle 由 DTB `interrupt-map` 给出 |

ACLINT 在每个 hart 提供 MSWI（本地中断 3）与 MTIMER（本地中断 7）。IMSIC-M/S 均配置 255 IDs；IMSIC-S 设置 3 个 guest-index bits。生成 DTB 的 `riscv,delegation` 将 source 1–512（1.0–1.2）或 1–672（1.3）从 APLIC-M 委派给 APLIC-S。

## 5. 默认已接线外设

以下项目随 machine 实例化，属于 `machine_wired`，不是通过命令行临时添加：

| 功能块 | QEMU 模型 | 数量/接线 |
|---|---|---|
| UART | NS16550A | 10；UART0 为 `/chosen/stdout-path` |
| I2C | `imx.i2c` | 9；I2C0–5 各挂 1 个 TMP105 PVT 通用替代传感器；I2C6 挂 256 B AT24C EEPROM（地址 `0x50`） |
| I2C EEPROM | `at24c-eeprom` | 1；Linux `at24` 驱动提供 nvmem 读写 |
| I2C LED controller | `pca9552` | 1；从 machine 1.1 起挂在 I2C7 地址 `0x60`，DT 描述 4 个状态 LED；Linux `leds-pca955x` 完成亮灭写入与读回；1.0 不含该设备 |
| SPI | `pl022` | 6 |
| SPI NOR | `w25q64` | 1；默认挂在 SPI0，以 GPIO4.0 作为低有效片选；Linux MTD 完成 8 MiB 容量识别与写回读验证 |
| WDT | `cmsdk-apb-watchdog` | 5，10 MHz 时钟 |
| Timer | `cmsdk-apb-timer` | 30，10 MHz 时钟 |
| GPIO | `sifive_soc.gpio` | 5 个 bank，每 bank 32 引脚；1.0–1.2 按 bank 汇聚，1.3 按引脚独立接中断 |
| PWM | `sifive-pwm` | 16，10 MHz 时钟 |
| SAR ADC / TS ADC | `stm32f2xx-adc` | 各 1；TS ADC 是通用替代，不兼容 RK3588 寄存器 |
| RTC | `pl031` | 1；Linux `rtc-pl031` 驱动；苍曜自有 MMIO/IRQ ABI |
| DMA | `pl330` | 3；每个 1 abort + 5 event IRQ |
| SD | `sysbus-sdhci` + `sd-card` | 3；每个 SDHCI 自动创建一个 SD child |
| SATA | `sysbus-ahci` | 3 |
| Ethernet | `cadence_gem` | 2，连接 system memory DMA |
| USB | `dwc2` | 2，连接 system memory DMA |
| OTP | `riscv.sifive.u.otp` | 1，`serial=1` |
| PCIe | `gpex` | 1 根复合体 |
| PCIe endpoint | `qemu-xhci` | 2，PCI 自动分配 devfn |
| PCIe endpoint | `virtio-crypto-pci` | 2，固定 devfn 4、5，各使用 builtin cryptodev backend |
| PCIe endpoint | `virtio-rng-pci` | 1，固定 devfn 8（`00:08.0`），ID `cangyao-vrng`；Linux 选择 `virtio_rng.0` 并从 `/dev/hwrng` 读取 32 字节非零数据 |
| PCIe endpoint | `virtio-gpu-pci` | 1，固定 devfn 11，`max_outputs=7`；Linux DRM 枚举 7 个 virtual connector，不宣称 Mali/VOP 或物理显示接口兼容 |
| PCIe endpoint | `virtio-sound-pci` | 1，固定 devfn 12，通用 guest 音频；P4 使用显式 WAV backend，由 Linux `virtio_snd`/ALSA 播放 192000 字节非零 PCM，要求 PCI IRQ 增量、宿主 RIFF/WAVE 有效载荷非空且包含非零采样。machine 仍提供 guaranteed `none` fallback，确保无头及 `-nodefaults` 启动不依赖宿主音频系统；需要实际播放/录音 backend 时，用 `-audiodev <driver>,id=<id> -machine cangyao-rv64-1.2,audiodev=<id>` 显式绑定。不宣称 I2S/SPDIF/PDM 或实体 codec/扬声器兼容 |
| PCIe endpoint | `nvme` | 1，固定 devfn 13（`00:0d.0`），序列号 `CANGYAO-NVME-0001`；namespace 介质由启动参数显式提供 |
| PCIe endpoint | `virtio-serial-pci` | 1，固定 devfn 14（`00:0e.0`），ID `cangyao-vserial`；具名 `virtserialport` 与 chardev 由启动配置显式提供，无独立 DTS 节点 |
| PCIe endpoint | `ctucan_pci` | 1，固定 devfn 15（`00:0f.0`），含 2 个 CTU CAN-FD core；两 core 连接同一 machine-created QEMU `can-bus`，Linux 从 `can0` 向 `can1` 完成 12-byte CAN-FD 帧传输，无独立 DTS 节点 |
| PCIe root port | `pcie-root-port` | 5，固定 devfn 16–20、QEMU ID `cangyao-rp0..4`；Linux `pciehp`/AER/DPC 内建。P4 扩展 I/O 已在 rp0 完成端点热加、驱动绑定、IOMMU group、热删和同槽重插，并验证正确型 Bad TLP 两级计数。normal 模式还在 rp1 下挂 `e1000e`：Non-Fatal `UnsupReq` 由 AER 完成端点/root 计数、Root Port reset、Linux 恢复和恢复后网络；Fatal `DLP` 由 DPC 独占恢复，验证 containment event、下游配置与 BAR 事务冻结、链路失活、清除 Trigger 后恢复、Linux `device recovery successful`、Root AER Fatal 计数保持 0 以及恢复后网络。qtest 还覆盖 DPC capability、状态/原因/source ID、W1C 解冻、系统复位清理、Surprise Down 的 AER 记录，以及 live migration 前后 Control/Trigger/Reason/Interrupt/Source ID、链路冻结和解冻恢复一致。DPC 内部链路切换不生成物理插槽 DLLSC，避免与共享向量上的 pciehp 拔出处理竞争；真实 QMP 热插拔仍由 PDC/ABP 通知。DPC message-triggered containment 会暂停下游 MMIO/PIO、bus-master DMA/MSI 与 INTx 转发；不宣告尚未实现的 Root Port PIO extension/log。Linux `aer_dev_fatal` 的 DLP 增量可能为 0，不拿它冒充 DPC 证据。`pci=nomsi` 降级验证使用 `pciehp` polling 与真实 INTx 数据传输，不执行 AER/DPC 注错。以上是 QEMU 模型验证，不宣称实体 PCIe PHY、参考芯片 controller 数量或寄存器兼容 |
| PCIe endpoint | `virtio-tablet-pci` | 1，固定 devfn 21（`00:15.0`），ID `cangyao-tablet`；Linux `virtio_input`/evdev 绑定，P4 扩展 I/O 通过 QMP 注入并精确读回 ABS_X、ABS_Y 与同步事件；这是通用绝对坐标输入，不冒充特定 touch controller |
| PCIe IOMMU | `riscv-iommu-pci` | 默认 1 个，固定 devfn 22（`00:16.0`），ID `cangyao-iommu`；RISC-V IOMMU 1.0 参考 PCI 接口，复位为 BARE 以允许 Linux 接管前的启动 DMA；不冒充私有 SMMU 寄存器接口 |
| PCIe endpoint | `ufs` | 1，固定 devfn 3（`00:03.0`），序列号 `CANGYAO-UFS-0001`；JEDEC UFS 4.0 controller，`ufs-lu` 介质由启动参数显式提供；较早的 slot 使 UFS 先注册 shared INTx，支持 `pci=nomsi` 的 IRQF_ONESHOT 协商；无独立 DTS 节点，不宣称实体 UFS PHY 或特定芯片寄存器兼容 |
| AIA / ACLINT | QEMU RISC-V AIA、ACLINT helper | 每 machine 创建 |
| RV32 管理域 | `cangyao-mgmt` + `rv32i-riscv-cpu` | machine 1.2/1.3；3 个核、64 KiB SRAM、三路控制窗口和 mailbox；默认保持 reset，raw 固件由 `pmu-firmware`、`ddr-firmware`、`npu-firmware` 显式装载；完整 ABI 见 [cangyao-management-domain.md](cangyao-management-domain.md) |
| Test | `sifive_test` | 1 |

## 6. DTB 合同

QEMU 在未传入 `-dtb` 时生成 DTB；若显式传入 `-dtb`，该文件替代自动生成 DTB。P4 软件应优先从 DTB 发现设备，而不是硬编码本文地址。

- `/cpus` 包含 8 个 CPU 节点与两 cluster 的 `cpu-map`。
- `/aliases` 至少提供 `serial0..serial9`、`i2c0..i2c8`、`spi0..spi4`、`ethernet0..ethernet1`。
- 普通外设 compatible 为其实际 QEMU 模型的上游 binding，例如 `ns16550a`、`fsl,imx27-i2c`、`arm,pl022`、`arm,pl330`、`arasan,sdhci-8.9a`、`generic-ahci`、`cdns,gem`、`snps,dwc2`、`sifive,u74-otp`。
- `-machine cangyao-rv64,iommu=off` 是显式的无 IOMMU/INTx 回退拓扑：QEMU 同时不创建设备 `00:16.0`，也不生成 `riscv,pci-iommu` 节点和 `iommu-map`。默认值为 `iommu=on`；默认模式下 Linux 已验证绑定上游 `iommu_pci`、创建 22 个隔离组，并在 translated domain 下完成存储、网络和 USB DMA。
- `-machine cangyao-rv64,migration-safe=on` 是整机迁移测试配置，省略上游明确标记为不可迁移的默认 `virtio-crypto`、`virtio-sound`、NVMe、RISC-V PCI IOMMU 与 UFS 控制器，并同步从自动生成 DTB 中省略 PCI IOMMU 节点和 `iommu-map`；默认值为 `off`，因此标准 SoC 外设清单不变。该配置不是声称上述模型已支持迁移，而是把迁移能力边界显式化。目前 qtest 已证明 DPC containment 在源/目标之间保持 Control、Trigger、Reason、Interrupt、Source ID、链路冻结与清除后恢复。
- PCIe 节点是 `pci-host-ecam-generic`，domain 0，bus range 0–255，带 `msi-parent` 与完整 INTx `interrupt-map`。

## 6.1 机器版本兼容合同

- 当前源码中的 `cangyao-rv64` 是 `cangyao-rv64-1.3` 的 alias。
- 镜像、自动化测试、迁移集群和长期复现实验应显式使用
  匹配目标 ABI 的版本（例如 `-machine cangyao-rv64-1.3`）；旧集群保持原版本。
- `1.0` 冻结默认 CPU 数量与类型、内存和 MMIO 地址、IRQ、DTB 合同、PCI
  BDF、默认设备集合、设备属性以及迁移流兼容边界。需要改变这些客体可见状态时，
  必须新增机器版本并通过 compat property 或版本条件保留旧行为，不得直接改变
  `1.0`。
- `1.1` 只在 `1.0` 基础上新增 I2C7 地址 `0x60` 的 PCA9552 和对应 DT 节点；
  P3 明确验证 `1.0` 中没有该节点，防止兼容版本被回写。
- `1.2` 在 `1.1` 基础上新增三个 RV32I 管理核、共享 SRAM、三路控制窗口、mailbox
  和显式 raw 固件属性。管理域不进入 Linux DTB，因此 1.2 与 1.1 的 DTB 必须逐字节一致。
- `1.3` 保留 1.2 管理域，按引脚连接 GPIO，扩展 APLIC 源数，并将物理 RAM 按 DTB 分段映射。
- P3 门禁验证 `-machine help` 的 alias 关系、alias/显式 `1.3` 生成的非空 DTB
  逐字节一致；该 DTB 命令刻意使用 `-nodefaults` 且不补命令行音频后端，以防默认
  virtio-sound 再次阻断无头启动。门禁还验证从 alias 源到显式 `1.3` 目标的活动
  DPC containment 迁移。
- 该合同约束的是 QEMU 虚拟硬件 ABI，不代表实体板卡或参考芯片硬件 ABI。

## 7. QEMU 设备模型 catalog

P3 catalog 共 368 条：360 个来自当前 RISC-V QEMU binary 的 `-device help`，另加 8 个 machine-internal 条目。

| 状态 | 数量 | 含义 |
|---|---:|---|
| `machine_wired` | 31 | 默认 machine 已创建，具有精确 QTest 构造证据；其中部分另有 Linux 数据通路证据 |
| `runtime_optional` | 273 | 可用私有 QEMU fixture 在现有 Cangyao 总线图中完成构造/QOM admission；不等同默认接线或 guest 功能验证 |
| `external_dependency` | 54 | 需要宿主设备、内核接口、daemon/socket 或私有 fsdev；默认只做前提 probe，不能视作已验证 |
| `not_applicable` | 10 | 当前架构/拓扑无法支持；包括需要 Cangyao hotplug handler 的 `virtio-iommu-{device,pci}` |

完整逐模型 transport、后端、QTest 与理由见 [cangyao-qemu-model-manifest.tsv](cangyao-qemu-model-manifest.tsv)。

## 8. 引导、已验证 P4 范围与边界

QEMU machine 已实现 ROM reset vector、RAM 放置、默认 RISC-V firmware 加载、可选 `-kernel` 加载及 FDT 放置。P4 的 QEMU-only 门禁已验证 OpenSBI → U-Boot → Linux → Buildroot：OpenSBI 将 machine **运行时生成的 DTB**交给 U-Boot，U-Boot 使用 `booti` 启动预置的 Linux Image 与 Buildroot CPIO initrd，guest 实际执行 `/init` 后进入 `/sbin/init`。

该门禁先导出并核对运行时生成 DTB 的 RAM/CPU、AIA、UART、GEM、AHCI、SDHCI 与 PCIe MSI/INTx 合同，再由 guest 观察并报告 8 个 online CPU、AIA domain、串口、PCIe endpoint、MACB/AHCI/SDHCI/NVMe/virtio-serial/CTU CAN-FD/virtio RNG/virtio tablet 驱动枚举。它在 QEMU 内独立验证 GEM0（`fe1b0000`、`10.0.2.2`）和 GEM1（`fe1c0000`、`10.0.3.2`）到各自 user-network gateway 的 guest 传输及正字节增量；GEM0、GEM1 的 detach 控制分别只允许对应接口失败，其余已选数据路径必须保持 `OK`。它还验证 AHCI/SDHCI0/XHCI USB storage 的校验和读写、默认 NVMe controller + namespace 的 Linux 写回读与宿主镜像校验和一致、`virtserialport` 的宿主机↔Linux 精确双向 payload、CTU CAN 两 core 经共享 QEMU can-bus 的 12-byte CAN-FD 帧收发、`/dev/hwrng` 非零熵，以及 QMP→virtio tablet→Linux evdev 的精确绝对坐标事件；XHCI 同时覆盖正常 MSI-X 和 `pci=nomsi` INTx 路径。CAN-FD 验证 rootfs 固定启用 can-utils 与 iproute2：完整 iproute2 负责提交 data-bit-timing netlink 属性，避免 BusyBox `ip` 只解析 `dbitrate` 却不提交该属性造成的假失败。这些设备均为 PCI 枚举设备，因此不增加 SoC DTS 节点。以上均是 QEMU guest 结果，不是实体 CAN 收发器、TRNG、触摸控制器、物理网口/链路或板级验证。运行时由 QEMU 生成并传递的 DTB 是 guest 启动接口的真源；Linux 树中的静态 Cangyao DTS 用于 binding、构建和同步合同检查，不替代运行时 DTB。

默认 `ufs` controller（`00:03.0`）由 Linux `ufshcd` PCI 驱动绑定；P4 为其挂载 16 MiB `ufs-lu`，在 guest 中完成真实写回读，并要求 guest 与宿主后端 SHA-256 完全一致；正常 MSI 与 `pci=nomsi` legacy INTx 两种模式均纳入门禁。这仅证明 QEMU 的 JEDEC UFS controller/LU 数据路径，不是实体 UFS PHY、时序或板级介质验证。

该证据仍**没有**证明下列事项：

- SD/eMMC/SPI-NOR/PCIe/NVMe/SATA 的物理启动介质布局；
- 实体板行为、物理链路、电气特性或 SD/eMMC/SPI-NOR/PCIe/NVMe/SATA 启动介质布局；
- 任何未被上述门禁选中的控制器、端点或模型，特别是 P3 catalog 的 `runtime_optional`、`external_dependency` 和 deferred 项；
- 管理域的 Linux 驱动、实体 PMU/DDR/NPU 控制、时钟/电源时序或板级行为。

该 P4 路径使用 QEMU `loader` 设备预置 Linux Image 和 initrd，属于可重复的软件加载验证，而不是 SD/eMMC/SPI-NOR/PCIe/NVMe/SATA 的启动介质验证。U-Boot 默认 `distro_bootcmd` 尚未定义；实际介质启动策略留作后续独立工作。

## 9. 验证入口

```sh
scripts/check-cangyao-linux-bsp.sh
```

从 QEMU 仓库根目录运行该唯一 P4 入口。它只增量构建 `qemu-system-riscv64`，检查指定的 OpenSBI、U-Boot、Linux Image 和 Buildroot CPIO artifact，并执行生成 DTB 合同。随后它恰好启动两次独立的 QEMU guest：一次正常 MSI-X、一次 `pci=nomsi` INTx I/O 套件。两次 P4 扩展 I/O 启动均在 I/O 断言之前强制检查完整基础 guest probe（CPU、AIA/AIA interrupt delivery、串口、PCIe、ETH0、AHCI、SDHCI、驱动枚举和 `CANGYAO_GUEST_PROBE_PASS`），因此不再额外启动第三个仅 probe 的 OpenSBI/QEMU 实例。每次运行将完整输出、DTB 和 artifact hash 保存在 `.omo/evidence/cangyao-linux-port/p4-gate-runs/`。P4 launcher 本身也会把每次 boot log 保存在 `.omo/evidence/cangyao-linux-port/p4-runs/`，或 `CANGYAO_P4_EVIDENCE_DIR` 指定的位置；不会再在 `/tmp` 留下 `cangyao-p4.*` 日志。它会在启动前检查 `rg`、支持 `-U` 的 `nc`、`timeout`、`seq` 和 `sha256sum`，并给出安装提示。可用 `--qemu`、`--opensbi`、`--uboot`、`--kernel`、`--initrd` 或同名 `CANGYAO_*` 环境变量显式覆盖 artifact；缺失 artifact 会在启动 QEMU 前失败并打印保留日志路径。

## 10. 证据与维护规则

- 本文随 `hw/riscv/cangyao_rv64.c`、`include/hw/riscv/cangyao_rv64.h`、DTB 生成逻辑和 P3 catalog 一起维护。
- 改变地址、IRQ、DTB compatible、默认接线或 CPU 拓扑时，必须同步更新本文与相应 QTest。
- 对物理 SoC 新增的字段必须标明独立的硬件证据来源；不得用 QEMU 行为补写未知硬件规格。
