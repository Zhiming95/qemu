# 苍曜 RV64（Cangyao-RV64）SoC
## QEMU 11 RISC-V 八核虚拟 SoC 实施规范

## 0. 文档目的与边界

本规范定义 **苍曜 RV64（Cangyao-RV64）**：一款以 QEMU 现有设备模型为器件库的 RISC-V 虚拟 SoC。当前已完成的 P4 QEMU 软件验证覆盖运行时生成 DTB、OpenSBI、U-Boot、Linux 和 Buildroot 的选定控制器路径；其 MMIO、IRQ、设备树和启动 ABI 全部由苍曜定义。未选或 deferred 模型与物理板支持不属于该结论。

QEMU 虚拟硬件 ABI 当前发布版本为 `cangyao-rv64-1.2`；`cangyao-rv64-1.0`
与 `cangyao-rv64-1.1` 继续作为冻结兼容版本保留，`cangyao-rv64` 是指向最新
版本的便捷 alias。长期验证、迁移和发布镜像必须显式指定版本；后续客体可见拓扑
变化通过新增机器版本演进，不得回写改变 `1.0`。

### 0.1 非目标

- 不模拟其它 SoC 的私有 CRU、PMU、IOMMU、GPU、NPU、ISP、VPU、Display、MIPI 或 PCIe PHY 寄存器；1.2 的管理控制窗口是苍曜自有 ABI。
- 不声称苍曜 MMIO 地址、IRQ、`compatible` 或启动镜像兼容任何其他 SoC 的二进制 ABI。
- 通用外设必须使用当前 QEMU 树中已有的 QOM 设备模型；P5 只新增苍曜管理域所需的 reset、固件装载、共享 SRAM 和 mailbox 组合设备。
- QEMU 设备模型是软件仿真 IP，不是可综合 RTL IP。

### 0.2 无成熟 QEMU 模型的暂时搁置规则

第 3 章中 `QEMU 成熟模型` 标为 `-` 的模块在苍曜 v1 **暂时搁置**：不开发寄存器模型、不实例化 QOM 设备、不加入 Kconfig、DTB 或 QTest；其第 2 章既定地址 aperture 保持保留，禁止改作其他设备。`-` 不表示可用相近模型替代，只有 QEMU 后续出现功能和 transport 都等价的成熟模型时才重新评审该项。

### 0.3 “外设正确”的设计阶段验收定义

本规范中的“正确”只针对苍曜硬件 ABI。某个设备只有同时满足以下条件才可标记为已纳入 SoC：

1. QEMU type、源码路径和 Kconfig 依赖已记录。
2. MMIO 大小和 IRQ 输出数量与该 QEMU 模型的实现一致。
3. parent bus、DMA memory link、clock/reset 前提、MMIO aperture 与 IRQ 输出均已在装配方案中声明。
4. 至少有一个 QTest 覆盖实例创建、寄存器访问和 IRQ；没有 guest 软件也可完成这一阶段。

Linux binding、DTB compatible 和 guest I/O 是后续软件移植的验收项，不是本阶段拒绝 QEMU 外设模型的理由。

---

## 1. 平台概览

| 项目 | 苍曜 v1 契约 |
| --- | --- |
| 机器名 | `cangyao-rv64` |
| 架构 | RISC-V RV64，little-endian |
| CPU | 8 hart，两个 4-hart cluster |
| 大核 cluster | hart 0–3：RV64GC + Zba/Zbb/Zbs + RVV；VLEN=256 作为目标配置 |
| 小核 cluster | hart 4–7：RV64GC + Zba/Zbb/Zbs，不启用 RVV |
| 中断 | RISC-V AIA：ACLINT + IMSIC + APLIC，APLIC 使用 MSI mode |
| RAM | 从 `0x9000_0000` 开始，默认 4 GiB，最大 8 GiB |
| 引导 | Boot ROM reset vector；固件与 OS 软件栈后续确定 |
| 管理域 | 3 个 RV32 管理核：PMU、DDR、NPU 域；不是 Linux CPU，苍曜对参考设计的 ISA 替换 |
| 设备树 ABI | `compatible = "cangyao,rv64", "riscv"`；DTB 是后续软件接口，不限制当前硬件选型 |

### 1.1 异构 CPU 的 QEMU 实现约束

QEMU 的 `RISCVHartArrayState` 内部是同构 hart array：单个 array 只能有一种 `cpu-type`。苍曜必须创建两个 array，分别覆盖 hart 0–3 与 hart 4–7；或以等价的逐 hart QOM 创建方式实现。不得把 8 个 hart 放入一个 array 后再假设可以逐 hart 修改 vector 属性。

CPU 创建完成后，必须验证：

- `mhartid` 连续为 0–7；
- 两个 cluster 的 ISA 字符串与实际 CPU feature 一致；
- 所有 hart 的 ACLINT timer、IMSIC M/S page 和 APLIC 路由可达；
- 不可用的 CPU feature 使机器创建失败，而不是悄悄降级。

### 1.2 三个管理核与 Linux 隔离契约

参考资料把 `MCU (Cortex-M0) x3` 与 NPU、GPU、多媒体处理器分别列出；本地参考 DTS 又出现 PMU、DDR、NPU 三个 `CM0` 时钟/控制域，以及三个独立的 `rknn_core_0`、`rknn_core_1`、`rknn_core_2` NPU 节点。苍曜保留“三个控制域”的系统组织，但把 ARM Cortex-M0 替换为三个 RV32 管理核：`pmu-mcu`、`ddr-mcu`、`npu-mcu`。这是苍曜自有架构，不宣称二进制、固件或寄存器兼容参考设计。

三个管理核的职责只限于各自域的上电、复位、时钟/低功耗状态机和已获准的域内初始化；它们不是 GPU、VPU 或 NPU 计算核心，也不承担 Linux 工作负载。其与应用核的接口只允许是受控 mailbox 和显式共享 SRAM，禁止把管理核作为 Linux 可调度 CPU 或通用 DMA master。

为使 Linux 保持单一 RV64 SMP 域，所有机器版本必须满足：

- 未显式提供对应管理固件时，三个管理核保持 reset；
- DTB 的 `/cpus` 仅有 hart 0–7，不得为管理核添加 CPU、`remoteproc`、mailbox 或 reserved-memory 节点；
- OpenSBI HSM 仅管理 hart 0–7；管理核不进入启动链、CPU hotplug 或 suspend/resume 路径；
- Linux 不依赖管理核启动，也不通过 DTB 自动发现或启动管理域。

`cangyao-rv64-1.2` 已启用三个 RV32I CPU 对象、64 KiB 共享 SRAM、三路控制窗口、三路 mailbox、raw 固件装载和独立 reset/recovery。管理核 hart ID 为 `0x100`–`0x102`，不进入应用域 AIA/ACLINT 或 OpenSBI HSM；请求 doorbell 直接连接各管理核 M_SOFT，响应连接 APLIC source 425–427。寄存器合同见 [docs/cangyao-management-domain.md](docs/cangyao-management-domain.md)。

---

## 2. 固定苍曜地址空间与 IRQ 分配

地址是苍曜的虚拟硬件 ABI。`reserved` 区域不得由其他设备占用；已实现设备的实际 region 大小不得超过表中 aperture。

| 子系统 | 基地址 | Aperture | APLIC source | 苍曜 v1 状态 |
| --- | ---: | ---: | ---: | --- |
| Boot ROM | `0x0000_0000` | 16 KiB | — | required |
| ACLINT MSWI + MTIMER | `0x0200_0000` | 64 KiB | — | required |
| IMSIC aperture | `0x0c00_0000` | 1 MiB | — | required |
| APLIC M/S domains | `0x0d00_0000` | 16 MiB | — | required |
| System control bank | `0xfd58_0000`–`0xfd8f_ffff` | 3.5 MiB | 150–165 | required |
| GPU / USB host bank | `0xfb00_0000`–`0xfcff_ffff` | 32 MiB | 86–149 | required |
| High-speed peripheral bank | `0xfe00_0000`–`0xfeff_ffff` | 16 MiB | 300–423 | required |
| Multimedia / display bank | `0xfdb0_0000`–`0xfdef_ffff` | 4 MiB | 166–299 | required |
| Crypto / mailbox / sensor expansion bank | `0xff00_0000`–`0xff7f_ffff` | 8 MiB | 400–447 | required |
| SiFive test/reset | `0xff80_0000` | 4 KiB | — | required |
| PCIe ECAM | `0x0000_000a_4000_0000` | 256 MiB | — | required |
| PCIe 32-bit MMIO | `0x8000_0000` | 256 MiB | 448–451 | required |
| PCIe MMIO | `0x0000_000b_0000_0000` | 4 GiB | 448–451 | required |
| PCIe PIO | `0x0000_000c_0000_0000` | 64 KiB | — | required |
| LPDDR RAM | `0x9000_0000` | up to 8 GiB | — | required |

### 2.1 参考 DTS 地址布局与苍曜分配规则

地址证据来自本地 Linux 提交 `b4ed78cc7` 的 `arch/arm64/boot/dts/rockchip/rk3588-base.dtsi` 与 `rk3588-extra.dtsi`。下表中的“参考 DTS 窗口”是从 `reg` 提取的原始物理地址；“苍曜采用方式”明确苍曜是否保留该地址。GIC SPI 号不复用，所有苍曜 IRQ 都重新编号为 APLIC source。

| 参考 DTS 窗口 | 已验证模块 | 苍曜采用方式 | APLIC source 区间 |
| --- | --- | --- | --- |
| `0xfb00_0000` / 2 MiB | GPU | 原址保留为 GPU/platform aperture | 86–95 |
| `0xfc00_0000`、`0xfc40_0000` / 各 4 MiB | USB3 host controller 0–1 | 原址保留；DWC3/XHCI 类模型按实际 QOM 选择 | 96–111 |
| `0xfc80_0000`、`0xfc84_0000`、`0xfc88_0000`、`0xfc8c_0000` / 各 256 KiB | EHCI/OHCI host 0–1 | 原址保留为 USB2 子系统 | 112–119 |
| `0xfc90_0000`、`0xfcb0_0000` / 各 2 MiB | PCIe/PHP SMMU | 原址保留为 IOMMU platform aperture | 120–127 |
| `0xfcd0_0000` / 4 MiB | USB3 host controller 2 | 原址保留 | 128–135 |
| `0xfd58_a000`–`0xfd5e_ffff` | GRF、USB/CSI/PHY syscon | 原址保留为苍曜 syscon/PHY control aperture | 136–149 |
| `0xfd7c_0000` / 368 KiB | clock/reset controller | 原址保留为苍曜 CRU aperture | 150–155 |
| `0xfd88_0000`、`0xfd89_0000` | I2C0、UART0 | 原址保留 | 156–157 |
| `0xfd8b_0000`–`0xfd8b_003f` | PWM0–3 | 原址保留 | 158–161 |
| `0xfd8d_8000` | PMU | 原址保留为苍曜 PMU aperture | 162–165 |
| `0xfdb8_0000`–`0xfdc7_ffff` | RGA、VEPU、VDEC、AV1 decoder 及 IOMMU | 原址保留为 media accelerator bank | 166–223 |
| `0xfdd9_0000`–`0xfdef_ffff` | VOP、I2S/SPDIF、DSI、DP、HDMI、eDP、HDMI RX | 原址保留为 display/audio bank | 224–299 |
| `0xfe1b_0000`、`0xfe1c_0000` / 各 64 KiB | GMAC0–1 | 原址保留；使用 QEMU MAC 模型和 NIC backend | 300–301 |
| `0xfe21_0000`–`0xfe23_0fff` | SATA0–2 | 原址保留；每个端口接 AHCI/组合端口拓扑 | 302–304 |
| `0xfe2b_0000`–`0xfe2e_ffff` | SFC、SDMMC、SDIO、eMMC SDHCI | 原址保留；建立 SSI/SD 子总线 | 305–308 |
| `0xfe47_0000`–`0xfe4f_ffff` | I2S0–3、SPDIF0–1 | 原址保留 | 309–314 |
| `0xfea1_0000`、`0xfea3_0000`、`0xfed1_0000` / 各 16 KiB | PL330 DMA0–2 | 原址保留；每个控制器占独立 abort/event source group | 50–67 |
| `0xfea9_0000`–`0xfead_0fff` | I2C1–5 | 原址保留 | 333–337 |
| `0xfeae_0000`、`0xfeaf_0000` | timer anchor、watchdog anchor | 原址保留；其余苍曜 timer/watchdog 在同一 low-speed bank 按自有 stride 扩展 | 338–372 |
| `0xfeb0_0000`–`0xfeb3_0fff`、`0xfecb_0000` | SPI0–4 | 原址保留；第六路 SPI 使用 `0xfecc_1000` 苍曜扩展 aperture | 373–378 |
| `0xfeb4_0000`–`0xfebc_00ff`、`0xfd89_0000` | UART1–9、UART0 | 原址保留 | 379–388 |
| `0xfebd_0000`–`0xfebf_003f` | PWM4–15 | 原址保留 | 389–400 |
| `0xfec0_0000`、`0xfec1_0000` | TSADC、SARADC | 原址保留 | 401–402 |
| `0xfec2_0000`–`0xfec5_00ff` | GPIO1–4；GPIO0 在 `0xfd8a_0000` | 原址保留为 GPIO bank | 403–407 |
| `0xfec8_0000`–`0xfeca_0fff` | I2C6–8 | 原址保留 | 408–410 |
| `0xfecc_0000` | OTP | 原址保留；SPI5 紧邻的苍曜扩展窗口不覆盖 OTP | 411 |
| `0xfed7_0000`–`0xfee9_ffff` | USB/DP/CSI/PCIe PHY、combphy | 原址保留为 PHY/control bank | 412–423 |
| `0xff00_0000`–`0xff7f_ffff` | RTC、crypto、mailbox、MCU、PVTM、未在基础 DTS 单列的 timer/watchdog/PWM 扩展 | **苍曜自有分配**；RTC 使用 `0xff00_0000` / IRQ 424，其余无 DTS `reg` 证据的模块继续在此窗口分配，不伪造参考地址 | 424–447 |
| `0x0000_000a_4000_0000`–`0x0000_000a_413f_ffff` | PCIe3/PCIe2 controller aperture | 以首地址为基准，扩展为 256 MiB 苍曜 GPEX ECAM；该扩展替代离散 controller register block，不宣称寄存器兼容 | MSI / 448–451 |

地址分配规则：

1. 已在 DTS 中验证的设备保留其参考物理窗口；模型不同不改变窗口，只改变苍曜的 QOM type 和后续软件 binding。
2. RISC-V 特有的 Boot ROM、ACLINT、IMSIC、APLIC 继续使用低地址专用窗口，避免与参考外设区冲突。
3. Linux DTS 未提供独立 `reg` 的模块不猜测地址；统一从 `0xff00_0000` 扩展 bank 分配，并在苍曜文档中成为新的 ABI。
4. 所有原 GIC SPI / ITS / IOMMU IRQ 号都不复制到苍曜；苍曜只分配 APLIC source，并由 APLIC/IMSIC 完成路由。
5. `0x8000_0000`–`0x8fff_ffff` 是 PCIe 32-bit non-prefetchable BAR 窗口；它不与从 `0x9000_0000` 开始的 RAM 重叠，必须同时出现在 GPEX 属性和 PCIe DT `ranges`。

管理域分配如下；1.0/1.1 保持未映射，1.2 实例化这些范围，但仍不得写入 Linux DTB：

| 保留范围 | Aperture | 所属域 | 初版状态 |
| --- | ---: | --- | --- |
| `0xff20_0000`–`0xff20_ffff` | 64 KiB | 三管理核共享 SRAM | 1.2 implemented |
| `0xff21_0000`–`0xff21_ffff` | 64 KiB | PMU 管理核控制/状态窗口 | 1.2 implemented |
| `0xff22_0000`–`0xff22_ffff` | 64 KiB | DDR 管理核控制/状态窗口 | 1.2 implemented |
| `0xff23_0000`–`0xff23_ffff` | 64 KiB | NPU 管理核控制/状态窗口 | 1.2 implemented |
| `0xff24_0000`–`0xff24_ffff` | 64 KiB | 管理域 mailbox/doorbell 窗口 | 1.2 implemented |

### 2.2 完整参考模块覆盖矩阵

下表逐项覆盖参考资料所列模块。它是苍曜的**规划清单**，不是对参考芯片地址、寄存器或驱动 ABI 的复制。`苍曜装配类别`规定该模块应进入第 3 节的哪一种 QEMU 装配路径；`地址阶段`说明其地址应何时固定。

| 参考模块 | 数量/形态 | 苍曜装配类别 | 地址阶段 | 规划处理 |
| --- | --- | --- | --- | --- |
| 双 cluster CPU | 4 大核 + 4 小核 | 直接 SoC 核心 | P0 | 两个 RISC-V hart array，4+4 异构 CPU |
| L1/L2/L3、共享 SRAM | 多级 cache + 1 MiB SRAM | SoC 核心 / RAM region | P0 | CPU feature 与 SRAM region；不虚构 cache 寄存器 |
| DDR 控制器与 LPDDR | 四通道外部内存 | RAM region | P0 | `0x9000_0000` 的 machine RAM，容量可配置 |
| Boot ROM、SRAM、OTP | 片上非易失/静态存储 | 直接 MMIO / 子总线 | P0–P1 | ROM 已固定；SRAM/OTP/flash 纳入目录 |
| 时钟、复位、PMU、PLL、系统寄存器 | 集中系统控制 | 平台组合设备 | P1 | 创建苍曜自有 clock/reset/power 控制平面，不能照搬私有寄存器 |
| 中断控制器 | 分层中断 | 直接 SoC MMIO | P0 | ACLINT + IMSIC + APLIC |
| 通用 timer | 30 路 | 直接 SoC MMIO | P1 | timer bank；候选 QEMU timer 模型逐项归类 |
| PWM / PDM | 16 PWM + PDM | 直接 MMIO / 子总线 | P1 | PWM bank 与 PDM/audio 子系统 |
| watchdog | 5 路 | 直接 SoC MMIO | P1 | `cmsdk-apb-watchdog` ×5 |
| crypto | 2 路 | PCIe/virtio 或直接 MMIO | P2 | 所有 QEMU crypto 设备纳入；决定 transport 后固定地址 |
| SAR ADC、TS ADC、PVTM | 2 ADC + 6 PVT monitor | 直接 MMIO / 传感器子总线 | P1 | ADC 与 sensor bank；不省略温度/电压监测类模块 |
| DMA controller | 3 路 | 直接 SoC MMIO | P2 | `pl330` ×3，含 abort/event IRQ groups |
| mailbox | 3 路 | 直接 MMIO | P5 | 1.2 苍曜管理域 mailbox；请求走 M_SOFT，响应走 APLIC 425–427 |
| MCU | 3 个 RV32 管理核：PMU、DDR、NPU 域 | 平台组合设备 | P5 | 1.2 已启用；默认 reset 保持且 Linux 不可见，固件由 machine 属性显式装载 |
| GPIO | 系统 GPIO | 直接 MMIO / 子总线 | P1 | GPIO bank、pin IRQ 与外部设备连接 |
| UART | 10 路 | 直接 SoC MMIO | P1 | `serial-mm` ×10 |
| SPI | 6 路 | 直接 SoC MMIO / SSI 子总线 | P1 | `pl022` ×6，flash/传感器作为从设备 |
| I2C | 9 路 | 直接 SoC MMIO / I2C 子总线 | P1 | `imx.i2c` ×9，挂载 PMIC/touch/sensor 候选 |
| SDIO、SD、eMMC | SDIO 3.0、SD3.0、eMMC5.1 | 直接 MMIO / SD 子总线 | P2 | `generic-sdhci` 控制器与 slot/media 拓扑 |
| 双千兆以太网 | 2 MAC + PHY | 直接 MMIO / NIC backend | P2 | `cadence_gem` ×2，PHY/backends 单列 |
| USB OTG / Host / Type-C | 2 OTG、2 Host、USB3/Type-C 组合 | 直接 MMIO / USB 子总线 | P2 | DWC2/DWC3、EHCI/XHCI 等 QEMU USB 目录全量归类 |
| SATA / 高速组合端口 | SATA3 与复用高速端口 | 直接 MMIO / PCIe 子总线 | P2 | AHCI、PCIe、USB host 组合拓扑；每个端口的 mux 在苍曜控制平面声明 |
| PCIe | PCIe 3.0 多 lane / 多 root port | PCIe root bus | P2 | GPEX 为统一 ECAM/root bus；root port、endpoint、MSI/MSI-X 全量纳入 |
| PCIe 2.x 端口 | 多个组合端口 | PCIe root bus | P2 | 与 SATA/USB 组合端口分别建 root port 或 mux 约束 |
| 音频 | 4 I2S/PCM/TDM、2 SPDIF、PDM、audio PWM | 平台组合 / PCIe/virtio | P3 | 所有 QEMU audio、sound device 和 codec 模型纳入目录 |
| 多媒体编解码 | JPEG、视频编码/解码 | 平台组合 / PCIe/virtio | P3 | 现有 QEMU media/display 设备按 parent/transport 归类 |
| ISP / 图像增强 | 双 ISP、image enhancement | 平台组合 | P3 | camera/media pipeline、DMA、shared memory 与 IRQ 组一起设计 |
| GPU / 2D 图形 | GPU、2D engine | PCIe/virtio 或平台组合 | P3 | 默认 `virtio-gpu-pci` 提供 7 个虚拟 scanout，并由 Linux DRM 枚举；不伪装为特定 GPU ISA、VOP 或物理显示接口 |
| NPU | AI accelerator | PCIe/virtio 或平台组合 | P3 | QEMU accelerator/remote/vfio-user 设备纳入目录 |
| Camera / CSI | 多 CSI DPHY/CPHY | 平台组合 / 子总线 | P3 | 摄像头传感器、CSI receiver、DMA、ISP 连成完整拓扑 |
| Display / DSI / HDMI / eDP / DP | 多输出、HDMI RX/TX、DP/eDP | 平台组合 / PCIe/virtio | P3 | display controller、panel、bridge、GPU/virtio-gpu 模型归类 |
| 无线与定位连接 | Wi-Fi、BT、GPS 外设路径 | PCIe / USB / UART / SDIO 子总线 | P3 | 作为可插拔 endpoint 接入相应控制器，不虚构片上 MAC |
| 外部接口与板级从设备 | PMIC、audio codec、touch、camera、PHY | I2C/SPI/I3C/USB/PCIe 子总线 | P3 | 所有 QEMU 可用从设备和 backend 逐项挂入父总线 |

参考模块来源：官方简版资料的系统外设、连接性、多媒体和接口框图。[参考资料](https://www.rock-chips.com/uploads/pdf/2022.8.26/192/RK3588%20Brief%20Datasheet.pdf)

### 2.3 AIA 子布局

IMSIC 和 APLIC 的 1 MiB / 16 MiB aperture 是保留窗口，不是某个单一 QEMU device 的必然 size。实现必须在窗口内显式放置以下 region，并在 DTB 中逐一公布真实地址和大小：

| 组件 | 放置位置 | 说明 |
| --- | ---: | --- |
| M-mode IMSIC pages | `0x0c00_0000` 起 | 每 hart 一页；仅供 M-mode 中断域使用 |
| S-mode IMSIC pages | `0x0c08_0000` 起 | 每 hart 一页；Linux AIA 使用此域 |
| M-mode APLIC | `0x0d00_0000` | 传统有线中断进入 AIA 的 M 域 |
| S-mode APLIC | `0x0d08_0000` | Linux 所见的 APLIC 域 |

APLIC source 0 保留。表中的 source 号均为 1 起始的 APLIC source ID。

### 2.4 PL330 IRQ 规则

PL330 模型具有 abort IRQ 和 event IRQ 输出，不能把它误写成单一“DMA 完成 IRQ”。DMA0–2 使用 `50–55`、`56–61`、`62–67` 三段预留 source。每一个控制器实际连接哪些 source，取决于 `num-events` 属性；QOM 配置和 QTest 必须一致。DTB 生成属于后续软件阶段。

---

## 3. 已选 QEMU 设备模型

本表与第 2.2 节逐行对应，是苍曜的正式选型表。`QEMU 成熟模型`只写当前源码中可验证的 type；`-` 表示 QEMU 没有可替代该功能的成熟设备模型，苍曜 v1 不得为该项自行编写寄存器模型。功能相近但总线或寄存器 ABI 不同的模型不得代填。

| 第 2.2 模块 | 数量/子功能 | QEMU 成熟模型 | 源码证据 / 原因 |
| --- | --- | --- | --- |
| 双 cluster CPU | 4+4 hart | `RISCVHartArrayState` / RISC-V CPU QOM | `hw/riscv/riscv_hart.c`；SoC 核心，不是外设 |
| L1/L2/L3 cache | cache | `-` | 无独立、可复用 cache-controller QOM 模型 |
| 共享 SRAM、DDR、Boot ROM | SRAM、DRAM、ROM | QEMU `MemoryRegion` | QEMU core memory region；不是 qdev 外设 |
| OTP | 1 | `riscv.sifive.u.otp` | `hw/misc/sifive_u_otp.c` |
| 时钟、复位、PMU、PLL、系统寄存器 | 控制平面 | `-` | 无通用 clock/reset/PMU SoC 外设模型 |
| 中断控制器 | ACLINT、IMSIC、APLIC | `riscv.aclint.mtimer`、`riscv.aclint.swi`、`riscv.imsic`、`riscv.aplic` | `hw/intc/riscv_aclint.c`、`riscv_imsic.c`、`riscv_aplic.c` |
| 通用 timer | 30 路 | `cmsdk-apb-timer` ×30 | `hw/timer/cmsdk-apb-timer.c` |
| PWM | 16 路 | `sifive-pwm` ×16 | `hw/timer/sifive_pwm.c` |
| PDM | PDM audio | `-` | 无 PDM 控制器 QOM 模型 |
| watchdog | 5 路 | `cmsdk-apb-watchdog` ×5 | `hw/watchdog/cmsdk-apb-watchdog.c` |
| crypto | 2 路 | `virtio-crypto-device` ×2 | `hw/virtio/virtio-crypto.c`；采用 virtio transport，不伪装为 MMIO crypto IP |
| 硬件随机数 | 1 路默认通用 RNG | `virtio-rng-pci` | 固定 `00:08.0`；Linux `virtio_rng.0` 从 `/dev/hwrng` 读取 32 字节非零数据；不宣称实体 TRNG 电气或熵质量验证 |
| SAR ADC | 1 路 | `stm32f2xx-adc` | `hw/adc/stm32f2xx_adc.c` |
| TS ADC | 1 路 | `stm32f2xx-adc` | 通用转换行为替代；保留 `0xfec0_0000` 与 IRQ 402，不宣称 RK3588 寄存器兼容 |
| PVTM | 6 PVT monitor | `tmp105` ×6 | I2C/hwmon 功能替代；提供 6 路独立温度读数，不宣称 RK3588 PVT 寄存器兼容 |
| RTC | 1 路 | `pl031` | `0xff00_0000` / IRQ 424；Linux `rtc-pl031` 行为验证；苍曜自有 ABI，不宣称 RK3588 RTC 寄存器兼容 |
| I2C EEPROM | 1 颗 / 256 B | `at24c-eeprom` | I2C6 地址 `0x50`；Linux `at24` nvmem 写入/读回验证 |
| DMA controller | 3 路 | `pl330` ×3 | `hw/dma/pl330.c` |
| mailbox | 3 路 | `cangyao-mgmt` | `hw/riscv/cangyao_mgmt.c`；苍曜自有三通道请求/响应 ABI，不宣称其它 SoC 兼容 |
| 管理 MCU | 3 个 RV32 管理核（PMU、DDR、NPU 域） | `cangyao-mgmt` + `rv32i-riscv-cpu` ×3 | `hw/riscv/cangyao_mgmt.c`；hart ID `0x100`–`0x102`，独立固件槽、reset 和 recovery |
| GPIO | 系统 GPIO | `sifive_soc.gpio` | `hw/gpio/sifive_gpio.c` |
| UART | 10 路 | `serial-mm` ×10 | `hw/char/serial-mm.c` |
| SPI | 6 路 | `pl022` ×6 | `hw/ssi/pl022.c` |
| I2C | 9 路 | `imx.i2c` ×9 | `hw/i2c/imx_i2c.c` |
| SDIO、SD、eMMC | 3 个控制器及介质 | `generic-sdhci` ×3；`sd-card` / `emmc` | `hw/sd/sdhci.c`；介质 type 由运行时 `-device help` 验证 |
| 双千兆以太网 | 2 MAC | `cadence_gem` ×2 | `hw/net/cadence_gem.c` |
| USB OTG | 2 路 | `dwc2-usb` ×2 | `hw/usb/hcd-dwc2.c` |
| USB Host | 2 路 | `qemu-xhci` ×2 | 当前 RISC-V build 的 `-device help`；经 GPEX PCIe 接入 |
| USB3 / Type-C PHY、mux | 组合高速 PHY | `-` | DWC2/XHCI 不实现 Type-C/PHY/mux 寄存器模型 |
| SATA | 3 路 SATA3 controller | `sysbus-ahci` ×3 | `hw/ide/ahci-sysbus.c`；`0xfe21_0000`–`0xfe23_0000`，APLIC source 302–304 |
| NVMe | 1 个默认 PCIe controller；namespace 由启动配置提供 | `nvme` + `nvme-ns` | 默认 controller 固定 `00:0d.0`，Linux `nvme` 驱动完成 16 MiB namespace 写回读和宿主镜像校验；不宣称参考芯片寄存器或 PHY 兼容 |
| UFS | 1 个默认 PCIe controller；logical unit 由启动配置提供 | `ufs` + `ufs-lu` | 默认 JEDEC UFS 4.0 controller 固定 `00:03.0`，Linux `ufshcd` 驱动在 MSI 与 `pci=nomsi` INTx 模式完成 16 MiB LU 写回读和宿主镜像校验；这是成熟 QEMU UFS 数据路径，不宣称参考芯片寄存器或实体 UFS PHY 兼容 |
| 宿主机/guest 管理通道 | 1 个默认 controller；具名 port 由启动配置提供 | `virtio-serial-pci` + `virtserialport` | controller 固定 `00:0e.0`；Linux `virtio_console` 驱动与 Unix chardev 完成两轮精确双向 payload 验证；PCI 枚举，不增加 DTS 节点 |
| CAN / CAN-FD | 1 个默认 PCIe endpoint、2 个 CAN-FD core | `ctucan_pci` | controller 固定 `00:0f.0`；两个 core 连接同一 machine-created QEMU `can-bus`，Linux `ctucanfd_pci` 驱动从 `can0` 向 `can1` 完成精确 12-byte CAN-FD 帧收发；PCI 枚举，不增加 DTS 节点，不宣称实体 CAN PHY/收发器或特定芯片寄存器兼容 |
| PCIe root complex | ECAM / root bus | `gpex-pcihost` | `hw/pci-host/gpex.c` |
| PCIe 2.x / 3.x port | 5 个默认通用下游 root port；switch 可选 | `pcie-root-port` ×5；`pcie-pci-bridge`、`x3130-upstream`、`xio3130-downstream` 可选 | 一个 GPEX host bridge 后挂五个通用下游桥，固定 QEMU ID `cangyao-rp0..4`；Linux `pciehp`/AER 内建，P4 扩展 I/O 在 rp0 完成 QMP 热加、驱动与 IOMMU group、热删及同槽重插；normal 使用原生 port-service IRQ，`pci=nomsi` 降级场景使用 Linux `pciehp` polling 并另行验证端点 INTx 数据通路；参考 Brief Datasheet 未给出可据此宣称“五个独立 PCIe controller”的实例计数，不宣称 lane/PHY 寄存器兼容 |
| I2S/PCM/TDM、SPDIF、PDM audio | 片上音频控制器 | `-` | HDA、AC97、virtio-sound 均不是 I2S/SPDIF/PDM 控制器 |
| 通用 guest 音频 endpoint | 1 个通用音频子系统 | `virtio-sound-pci` | `hw/audio/virtio-snd.c`；P4 由 Linux `virtio_snd`/ALSA 向 QEMU WAV backend 播放 192000 字节非零 PCM，并验证 PCI IRQ 增量及宿主 WAV 有效载荷；仅作为 PCIe/virtio 子设备，不冒充 4 I2S + 2 SPDIF + PDM，也不代表实体 codec、功放或扬声器验证 |
| 通用绝对坐标输入 | 1 个默认 endpoint | `virtio-tablet-pci` | 固定 `00:15.0`；Linux `virtio_input`/evdev 绑定，QMP 注入的 ABS_X=20000、ABS_Y=400 与同步事件完成端到端读回；不冒充特定 touch controller |
| I/O 地址转换与隔离 | 1 个默认 PCIe IOMMU | `riscv-iommu-pci` | 固定 `00:16.0`；采用 RISC-V IOMMU 1.0 参考接口，复位 BARE 后由 Linux `iommu_pci` 接管并建立 IOMMU groups；默认 `-machine cangyao-rv64,iommu=on`，显式 `iommu=off` 时端点、DT 节点和 `iommu-map` 一并省略，供无 MSI 的 INTx 回退验证；不复制或冒充私有 SMMU 寄存器、DTS binding 或 IRQ 编号 |
| 多媒体 JPEG / 视频编解码 | codec | `-` | 无 JPEG/VPU 编码或解码 QOM 模型 |
| ISP / 图像增强 | ISP、image enhancement | `-` | 无 ISP pipeline QOM 模型 |
| GPU / 2D 图形 | 1 个通用 guest GPU/display 子系统、7 个虚拟输出 | `virtio-gpu-pci` | `hw/display/virtio-gpu.c`；默认 `max_outputs=7`，Linux DRM 枚举 7 个 virtual connector；不等价于 Mali、2D engine、VOP 或显示接口 IP |
| NPU | AI accelerator | `-` | 无 NPU QOM 模型 |
| Camera / CSI | CSI DPHY/CPHY、sensor receiver | `-` | 无 CSI receiver / camera pipeline QOM 模型 |
| Display controller、DSI、HDMI、eDP、DP | 显示输出接口 | `-` | 7 个 virtio 虚拟输出不提供 DSI/HDMI/eDP/DP controller、PHY 或 connector ABI，这些地址继续保留且暂不开发 |
| 无线与定位连接 | Wi-Fi、BT、GPS | `-` | 无 Wi-Fi MAC、BT controller 或 GPS QOM 模型；不能将普通 NIC/USB net 代填 |
| PMIC、I2S codec、touch、camera、外置 PHY | 板级从设备 | `-` | 当前 QEMU 没有与这些功能一一对应的通用模型；现有 sensor/USB/HDA 模型不等价 |
| QTest reset/poweroff | 测试辅助 | `riscv.sifive.test` | `hw/misc/sifive_test.c` |

第 3.1–3.3 节的 QEMU 全局目录只用于证明候选模型是否存在及其 transport，**不增加首表之外的苍曜功能**。苍曜的设备选型以本表为准；首表写 `-` 的模块保持 `-`，不得因为 QEMU 中存在用途相近的设备而改填。

### 3.1 全量设备的定义与选择原则

本章的“全量”不是只把若干常用控制器写进文字，而是覆盖当前 QEMU 源码树中所有**可作为苍曜设备或其总线从设备使用的 QOM 外设模型**。每一个候选模型必须有一条装配记录，状态只能是 `selected`、`deferred` 或 `not-realizable`，绝不能因目录、CPU 架构或尚未有 Linux 驱动而静默遗漏。

`not-realizable` 不是删除条目：必须写明它要求的父 SoC、CPU 架构、ISA/LPC/NuBus 等不可由苍曜现有总线产生的前置条件，并记录可替代的已有 QEMU transport。这样才能区分“本版尚未接入”与“该模型不是可独立挂接的外设”。

| 状态 | 含义 | v1 处理 |
| --- | --- | --- |
| `selected` | 现有 QOM 模型可经 SysBus、现有子总线、PCIe 或 virtio 挂入 | 固定 QOM type、parent bus、地址/BAR、IRQ/MSI、后端与 QTest |
| `deferred` | QOM 模型可挂接，但需要 P2/P3 的控制器、桥或后端先存在 | 在本章登记目标 transport 和依赖；依赖实现后转为 `selected` |
| `not-realizable` | 模型只能作为特定其他架构 SoC/板卡的内部组件，或依赖苍曜不存在的总线 | 保留完整来源与原因；不得把它伪装为苍曜 MMIO IP |

所有 `selected` 模型必须进入下列四种装配路径之一：

| 装配路径 | 适用模型 | 强制记录 |
| --- | --- | --- |
| 直接 SoC MMIO | 独立 `SysBusDevice` | MMIO aperture、APLIC source、DMA memory link、clock/reset 与 QTest |
| 现有子总线 | I2C/I3C/SPI/SD/USB/SCSI、GPIO、PMBus、IPMI | 父控制器、bus name、地址/CS/port/LUN、后端与 QTest |
| PCIe/CXL | PCI/PCIe endpoint、bridge、root port、CXL device | GPEX slot、PCI ID、BAR、MSI/MSI-X/INTx、IOMMU/后端与 QTest |
| virtio/remote | virtio-mmio、virtio-pci、vhost-user、vfio-user、9P | transport、后端 socket/chardev/blockdev、IRQ/MSI 与 QTest |

### 3.2 QEMU 外设源目录全量覆盖矩阵

下表按当前源码树的外设目录列出**全部纳入审计范围**。`模型族`中的 Kconfig 名称是源码可追溯的选择锚点，不把 Kconfig symbol 误称为 QOM type；实际 QOM type、属性和 parent bus 必须在 3.3 的逐模型清单中固化。

| QEMU 源目录 | 必须审计并纳入的模型族 | 苍曜目标 transport | 默认状态 |
| --- | --- | --- | --- |
| `hw/char` | 16550/serial、PL011、CMSDK、SiFive、Shakti、STM32、Xilinx/其他 UART，serial PCI，virtio-serial | SysBus 或 PCIe/virtio | `selected` / `deferred` |
| `hw/gpio`、`hw/adc`、`hw/timer`、`hw/rtc`、`hw/watchdog` | GPIO、GPIO key、PL061、PWM、通用/SoC timer、RTC、ADC、所有 watchdog | SysBus；I2C GPIO expander/RTC 走 I2C | `selected` / `deferred` |
| `hw/i2c`、`hw/i3c`、`hw/ssi` | 全部 I2C/I3C/SPI 控制器，以及 EEPROM、mux、PMBus、I3C target、SSI flash/SD/其他从设备 | 对应控制器 SysBus；其余作为子总线从设备 | `selected` / `deferred` |
| `hw/sensor` | TMP、DPS、EMC、ADM、MAX、LSM 等温度、电源、磁力与风扇传感器 | I2C/PMBus 子总线 | `deferred` |
| `hw/dma`、`hw/intc` | PL080、PL330、SiFive PDMA、Xilinx DMA；ACLINT、APLIC、IMSIC、PLIC 与其他可独立 realize 的中断控制器 | SysBus；苍曜 v1 主路径为 ACLINT/APLIC/IMSIC | `selected` / `deferred` |
| `hw/block`、`hw/sd`、`hw/ide` | pflash/CFI、SPI NOR、FDC、SD/SDHCI、Cadence SDHCI、IDE、AHCI、CF | SysBus、SPI/SD 子总线或 PCIe | `selected` / `deferred` |
| `hw/scsi`、`hw/nvme`、`hw/ufs` | LSI/NCR/MPT/MEGA/VMware SCSI、virtio/vhost SCSI、NVMe、UFS | PCIe 或 SCSI 子总线 | `selected` / `deferred` |
| `hw/net`（含 `hw/net/can`） | Cadence、OpenCores、FEC、Xilinx、PCI NIC、Rocker、CAN/CAN-FD 与全部 PHY/后端可见模型 | SysBus、PCIe 或 CAN bus | `selected` / `deferred` |
| `hw/usb` | UHCI/OHCI/EHCI/XHCI/DWC2/DWC3/ChipIdea host、hub、HID、tablet、storage、UAS、audio、serial、network、smartcard、MTP、U2F、CanoKey | SysBus/PCIe host；USB bus 子设备 | `selected` / `deferred` |
| `hw/audio`、`hw/display`、`hw/input` | HDA/AC97/ES1370/PL041/virtio-snd；VGA/QXL/virtio-gpu/bochs/PCI display/framebuffer；PS/2、PL050、virtio-input | PCIe/virtio；必要时 SysBus framebuffer/codec | `selected` / `deferred` |
| `hw/tpm`、`hw/ipmi`、`hw/nvram` | TPM TIS/CRB、IPMI KCS/BT/SSIF、EEPROM、NVRAM、eFuse、BBRAM | SysBus、I2C 或 PCIe | `selected` / `deferred` |
| `hw/pci`、`hw/pci-bridge`、`hw/pci-host`、`hw/cxl` | PCI/PCIe endpoint、root port、switch/bridge、PCI-to-PCI bridge、CXL host/bridge/memory device | GPEX root complex / CXL hierarchy | `selected` / `deferred` |
| `hw/mem` | DIMM、NVDIMM、memory-device、CXL memory | machine RAM 或 CXL/PCIe | `selected` / `deferred` |
| `hw/virtio`、`hw/9pfs` | virtio-mmio/PCI、block/net/console/rng/balloon/crypto/iommu/fs/gpu/input/snd/scsi/mem/pmem/vsock/i2c/gpio/scmi/spi 与 vhost/vhost-user 变体 | virtio-mmio 或 GPEX PCIe | `selected` / `deferred` |
| `hw/remote`、`hw/vfio-user`、`hw/vfio` | multi-process、remote PCI host、vfio-user server/client、VFIO PCI device | GPEX PCIe 或 vhost-user transport | `deferred` |
| `hw/fsi`、`hw/ipack`、`hw/isa`、`hw/nubus` | FSI、IPACK、ISA、NuBus 设备与桥 | 仅经已有兼容 bridge/bus；无 bridge 的模型保留 `not-realizable` 原因 | `deferred` / `not-realizable` |
| `hw/uefi`、`hw/nitro`、`hw/vmapple` | UEFI flash/firmware 接口、Nitro enclave、Apple VM 专用设备 | pflash/PCIe/virtio 可接入者登记；其余记录 host 或专有 machine 前置条件 | `deferred` / `not-realizable` |
| `hw/misc` | test/debug、LED、RNG/TRNG、crypto、mailbox、power/clock、OTP、NVRAM、ivshmem、EDU、pvpanic、IOMMU test 等可独立设备 | SysBus、PCIe、I2C 或 virtio | `selected` / `deferred` |
| `hw/acpi`、`hw/smbios`、`hw/hyperv`、`hw/xen`、`hw/xenpv` | 固件/虚拟化/来宾接口设备 | 不是原生 SoC MMIO；经 PCIe/virtio/host 管理接口单独审计 | `deferred` / `not-realizable` |

`hw/alpha`、`hw/arm`、`hw/avr`、`hw/hppa`、`hw/i386`、`hw/loongarch`、`hw/m68k`、`hw/microblaze`、`hw/mips`、`hw/or1k`、`hw/ppc`、`hw/riscv`、`hw/rx`、`hw/s390x`、`hw/sh4`、`hw/sparc`、`hw/sparc64`、`hw/tricore` 与 `hw/xtensa` 中的模型也不得被忽略：逐模型清单必须将其中可独立 realize 的外设归入上表的 transport；仅能由该架构专有 machine/SoC wrapper 创建的对象标为 `not-realizable` 并写出 QOM parent/架构依赖。CPU、board machine、SoC wrapper、memory controller 内部逻辑和纯 helper 不是“待挂接外设”，但同样必须在清单中明确归类，不能无记录地跳过。

### 3.3 运行时可用模型目录、逐模型清单与冻结门槛

第 3.2 节不是最终的设备清单。先用下列命令取得**当前 `riscv64-softmmu` binary 实际接受的全部 `-device` 模型**；输出含类别、device type 与 QEMU 报告的 parent bus，不能再以若干示例代替完整清单：

```bash
bash scripts/cangyao-qemu-device-catalog.sh build/qemu-system-riscv64
```

在本规范的当前 QEMU 11.0.3 构建中，该命令输出 358 个 user-creatable device type。`-device help` 的 `name` 是运行时可创建的 device type；它不包含只能由 machine 作为 SysBus 子设备创建的内部 QOM type。因此 P1 还必须从当前源码 revision 生成 `docs/cangyao-qemu-model-manifest.tsv`，其覆盖集合为运行时目录和第 3.2 节各目录/架构目录中的候选 QOM 外设的并集。该文件是苍曜“全部使用 QEMU 成熟模型”要求的唯一可审计证据，至少包含：

```text
source_file | kconfig_symbol | qom_type | device_type | model_class | status |
transport | parent_bus | mmio_or_bar | irq_or_msi | backend_or_child_bus |
required_properties | architecture_dependency | qtest | rationale
```

生成后必须执行以下门槛，任一失败都不能进入 P2：

1. 每个候选模型恰有一行；不得用“同类设备”合并多种 QOM type。
2. `selected` 必须有已存在的 transport、parent bus、地址/BAR、IRQ/MSI 和 QTest；无这些字段只能是 `deferred`。
3. `not-realizable` 必须给出源码路径与实际 QOM/架构前置条件，不能只写“暂不支持”。
4. `deferred` 必须指定前置控制器/桥与目标阶段；P3 结束时不得遗留 `deferred`。
5. QEMU 升级时重新生成并与上一版 manifest diff；新增类型必须先分类才能启用苍曜 machine。

生成与冻结检查统一使用以下命令；检查会验证生成物与受版本控制 TSV 完全一致、每行恰有 15 个字段，并验证每个 `selected` 条目都有独立的地址/BAR 与 QTest：

```bash
bash scripts/check-cangyao-manifest.sh build/qemu-system-riscv64
```

`designware_i2c` 与 `dwc_gmac` 不能按旧文档名称直接实例化，因此其 manifest 条目记录为“无此 QEMU type”，并选择树中真实存在的同类模型；这不是排除 I2C 或 Ethernet 功能。

本章是硬件设计范围，不取决于 Linux 是否已有或是否移植了驱动。

---

## 4. QEMU 集成设计

### 4.1 文件与职责

| 文件 | 职责 |
| --- | --- |
| `include/hw/riscv/cangyao_rv64.h` | 类型、计数、固定地址、APLIC source 和 SoC state |
| `hw/riscv/cangyao_rv64_soc.c` | 两个 CPU cluster、ACLINT、IMSIC、APLIC、SoC 内 SysBus 设备 |
| `hw/riscv/cangyao_rv64.c` | Machine type、RAM、ROM reset vector、GPEX、动态 DTB、镜像加载 |
| `hw/riscv/Kconfig` | `CANGYAO_RV64` 及准确的 QEMU device selects |
| `hw/riscv/meson.build` | `CONFIG_CANGYAO_RV64` 条件编译 |
| `tests/qtest/cangyao-rv64-test.c` | 平台地址、IRQ、ROM/DTB 和基础启动测试 |

### 4.2 Kconfig 依赖

下列是 P0/P1 必须直接选择的基座配置，而不是复制设备实现：

```text
DEVICE_TREE
RISCV_ACLINT
RISCV_APLIC
RISCV_IMSIC
SERIAL_MM
IMX_I2C
PL022
CMSDK_APB_WATCHDOG
PL330
CADENCE
SDHCI
AHCI_SYSBUS
USB_DWC2
PCI_EXPRESS_GENERIC_BRIDGE
SIFIVE_TEST
```

第 3.3 节 manifest 中的每个 `selected` 模型必须落实为 `CONFIG_CANGYAO_RV64` 的 Kconfig `select`，或明确由其已选 parent/transport 的 Kconfig 提供；每一项都要在 manifest 的 `kconfig_symbol` 栏留下证据。`deferred` 模型在其依赖完成的同一提交中追加 Kconfig select 与装配代码。不得把“尚未移植 Linux 驱动”作为省略设备的理由。

### 4.3 外设装配通用规则

- 所有 DMA-capable 模型（PL330、Cadence GEM）都将 `memory` / `dma` QOM link 指向 `get_system_memory()`。
- 所有 legacy wired IRQ 都接到对应 APLIC input；APLIC 负责 MSI 投递至 IMSIC，CPU 不直接连接外设 IRQ。
- 所有 QOM `realize` 错误沿 `Error **errp` 返回；不使用 `error_fatal` 来掩盖可报告的装配错误。
- 使用 QEMU 自带 RAM `machine->ram` 映射到 `0x9000_0000`；不得另行创建与 machine RAM 重叠的匿名 RAM。
- GPEX 的 ECAM、MMIO 和 PIO 使用与 `hw/riscv/virt.c` 相同的 region alias 机制；不得假设其 SysBus MMIO index 固定等于 ECAM/MMIO/PIO。

---

## 5. 设备树与启动契约

### 5.1 软件接口的所有权

硬件阶段先在 QEMU machine init 中确定 QOM、地址和中断拓扑；DTB、OpenSBI、U-Boot 和 Linux 是后续软件接口。QEMU 生成 DTB 的工作在硬件拓扑冻结后进行，手写 DTS 仅用于设计审查，不能替代运行时 DTB。

后续 DTB 至少包含：

- `/cpus` 下的 8 个 CPU 节点、正确 `reg`/hart ID、CPU interrupt-controller 和双 cluster `cpu-map`；
- RAM 节点，其大小等于实际 `-m`；
- ACLINT、IMSIC M/S、APLIC M/S 节点及正确 `interrupts-extended` / `msi-parent`；
- 每一个已实现 UART、I2C、SPI、watchdog、GEM、SDHCI、AHCI、USB 和 PCIe 节点；
- `/chosen/stdout-path` 指向 UART0；
- PCIe 的 ECAM `reg`、`ranges`、`bus-range`、INTx swizzle 和 APLIC interrupt-map。

管理域在 1.2 启用后，DTB 仍必须**不包含**管理核 CPU 节点、`remoteproc` 节点、管理 mailbox 节点和管理共享 SRAM reserved-memory 节点。Linux 只面对 8 个 RV64 hart；管理域由 machine 属性和独立固件使用，不成为 Linux 自动发现接口。

### 5.2 后续 DTB 约束

- 不声明其他 SoC 的 compatible、clock/reset binding 或 IOMMU binding。
- 不为不存在的外设添加节点。
- 不把 `generic-sdhci` 宣称为其他 SoC 的 eMMC 控制器；它是苍曜的通用 SDHCI。
- 不把 Cadence GEM 宣称为 Synopsys DWMAC；DTB compatible 必须与实际设备模型匹配。

### 5.3 后续引导顺序

1. Boot ROM 位于 `0x0`，含 QEMU RISC-V reset vector。
2. reset vector 跳转至 OpenSBI firmware；hart 0 继续，其他 hart 在 OpenSBI HSM 中等待。
3. OpenSBI 取得 QEMU 提供的 DTB 并交给 U-Boot 或 Linux。
4. U-Boot / Linux 根据苍曜 DTB 初始化 AIA、console、storage、network 和 PCIe。

三个管理核不参与上述引导顺序。1.2 未指定固件时始终保持 reset；指定固件后仍须由控制寄存器显式启动，并通过冻结的 mailbox 协议提供有限服务。Linux 不通过 remoteproc 启动它们，基础启动也不等待管理域。

每个阶段须单独记录日志；QEMU 成功不代表真实硬件板已验证。

---

## 6. 分阶段交付

| 阶段 | 范围 | 退出条件 |
| --- | --- | --- |
| P0: topology skeleton | ROM、RAM、双 cluster、ACLINT、AIA、UART0 | `-machine cangyao-rv64 -S -nographic` 创建成功；`info mtree` 与地址表一致 |
| P1: base I/O | UART1–9、I2C、SPI、watchdog、SiFive test、ADC/GPIO/timer 候选 | 每个模型有 QOM 依赖记录、MMIO/IRQ 分配和 QTest |
| P2: fabric | DMA、SDHCI、AHCI、双 GEM、USB、GPEX、PCIe/virtio 目录 | 所有 root bus、DMA link、IRQ/MSI 路由与 QTest 完整 |
| P3: full catalogue | 3.1 与 3.2 的所有分类设备 | 每一条 QEMU 外设记录都已归类并有装配路径；无静默遗漏 |
| P4: software port | 运行时生成 DTB、OpenSBI、U-Boot、Linux、Buildroot rootfs | QEMU 中导出并核对 machine DTB；OpenSBI → U-Boot → Linux → Buildroot 实际进入用户空间。guest 核对 CPU/AIA/console/PCIe 与 MACB/AHCI/SDHCI/NVMe/UFS/virtio-serial/CTU CAN-FD/virtio RNG/virtio tablet 枚举；GEM0、GEM1 分别走独立 QEMU user-network gateway 传输与逐接口 detach 控制，AHCI、SDHCI0、XHCI USB storage、默认 NVMe namespace、默认 UFS logical unit、virtserialport 双向 payload、CTU CAN-FD 帧、`/dev/hwrng` 非零熵及 QMP→evdev 坐标事件走真实 QEMU guest I/O，XHCI 覆盖 MSI-X 与 `pci=nomsi` INTx。不代表实体启动介质、UFS PHY、TRNG、触摸控制器、CAN 收发器、物理网口/链路、板级验证或未选/deferred 模型支持 |
| P5: management-domain enablement | 三 RV32 管理核、共享 SRAM、mailbox、管理固件 | 独立 QTest 覆盖 reset、域间请求与失败恢复；Linux 基础启动不依赖此阶段 |

在 P0 未通过前，不进入 P1。P0–P3 出错时先定位 QOM 创建、总线、地址、DMA、IRQ 或 reset 拓扑；软件启动问题留给 P4。P5 的管理域问题不得回归为 Linux 启动问题，先检查管理核 reset、固件装载、共享 SRAM 与 mailbox 事务。

---

## 7. 验证矩阵

| 类别 | 必测场景 | 证据 |
| --- | --- | --- |
| Machine | `-machine help` 出现 `cangyao-rv64`；`-machine cangyao-rv64 -S -nographic` 创建成功 | QEMU exit code 和 monitor `info mtree` |
| CPU/AIA | 8 hart 创建、timer interrupt、UART wired IRQ 经 APLIC/IMSIC 投递 | QTest CSR/IRQ 断言 |
| DTB | P4 后导出 DTB，并核对节点、reg、interrupts 与 QEMU 装配一致 | `-dumpdtb` 文件和 diff |
| I2C/SPI/WDT | 寄存器访问、IRQ、reset/migration 基础行为 | 每类至少一个 QTest |
| DMA | 真实内存复制、event IRQ、abort IRQ | PL330 QTest；未通过不得通过 P2 |
| Storage | SD card / AHCI disk 的模型创建、MMIO、IRQ 和 backend 连接 | QTest 与 monitor block 信息 |
| Ethernet | GEM TX/RX 路径、DMA link、NIC backend 连接 | QTest 与 packet capture |
| PCIe | ECAM 访问、INTx/MSI、至少一个 PCIe endpoint 枚举 | QTest 与 monitor `info pci` |
| USB | USB controller 和 USB storage 的总线枚举/IRQ | QTest 与 monitor USB 信息 |

### 7.1 P4 Linux BSP 验证入口

从 QEMU 仓库根目录执行以下唯一 P4 验证入口。它增量构建 QEMU 的 `qemu-system-riscv64`，检查已构建的 OpenSBI、U-Boot、Linux Image 和 Buildroot CPIO artifact，验证运行时生成 DTB，并运行 guest probe 与正常 MSI-X、`pci=nomsi` INTx I/O 套件。它保留完整日志；缺失 artifact 会在 QEMU 启动前失败。该结果只适用于 QEMU，不代表物理板或启动介质。

```bash
scripts/check-cangyao-linux-bsp.sh
```

通过 `--qemu`、`--opensbi`、`--uboot`、`--kernel` 或 `--initrd` 可显式替换 artifact 用于受控测试；不得把未加载镜像的 QEMU 进程当作 guest 启动成功。

---

## 8. 实施前检查清单

- [ ] QEMU tree 中每个 type 和 source path 仍存在。
- [ ] `CONFIG_CANGYAO_RV64` 的所有 Kconfig 选择均可编译进 `riscv64-softmmu`。
- [ ] 所有 aperture 无地址重叠；所有实际 region 大小符合 QEMU 模型。
- [ ] QEMU machine、生成 DTB、Linux driver binding 三者使用相同的 type/compatible/IRQ 契约。
- [x] P0–P5 的每一步都有对应 QTest 或 guest 可观察结果。
- [ ] 所有报告明确标注“QEMU 验证”，不替代实体板验证。

## 9. 决策记录

1. **采用产品级系统规模，不复制其他 SoC ABI。** 这允许使用成熟 QEMU 模型，同时避免编造私有寄存器。
2. **苍曜地址空间固定。** 软件栈以苍曜 DTB 为唯一硬件合同。
3. **成熟模型优先于型号相似。** 例如网络选当前树中实际可用的 `cadence_gem`，而不是文档名相近但不可实例化的 `dwc_gmac`。
4. **全量目录、逐项验证。** 不因软件移植尚未开始而删除外设；每个模型以 QTest、总线和资源拓扑证据完成硬件阶段验收。
