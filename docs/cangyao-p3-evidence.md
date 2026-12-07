# Cangyao P3 可复现证据

P3 是 QEMU 模型目录和证据记账阶段，不是 SoC 外设全部已装配的声明。唯一的 P3 数字来源是下列 gate 对同一已构建 QEMU 二进制的输出：

```bash
scripts/check-cangyao-p3.sh build/qemu-system-riscv64
```

该命令先验证 `-device help` 导出的目录、由目录生成的 manifest、精确 QTest 注册表和外部依赖探针，然后为每一个目录记录输出一条结果。不要手工修改 [cangyao-qemu-model-manifest.tsv](cangyao-qemu-model-manifest.tsv)：它由目录生成，manifest checker 会拒绝过期或手工改写的文件。

## 当前记账语义

对配置的 `build/qemu-system-riscv64`，P3 gate 的固定目录分布是 368 条：

| 状态 | 数量 | P3 所能证明的内容 |
| --- | ---: | --- |
| `machine_wired` | 31 | 已由 Cangyao 默认 machine 构造，并且对应的精确 QTest 已通过。 |
| `runtime_optional` | 273 | 已通过运行时准入矩阵的精确 QTest：在声明的 Cangyao 父总线上完成 QEMU 构造并在 qtree 中出现。这不是默认 machine 装配。 |
| `external_dependency` | 54 | 需要显式宿主资源。已逐项执行非破坏性前提 probe；被外部 gate 拒绝不是功能证据。 |
| `not_applicable` | 10 | 仅有架构或拓扑不适用的理由，不计作设备验证。 |
| **合计** | **368** | 每条目录记录恰好被记账一次。 |

上表只是**状态**记账，回答“这条记录属于哪一类”，不回答“它被验证到什么程度”。后者由
[cangyao-verification-matrix.tsv](cangyao-verification-matrix.tsv) 的**证据分级**回答，两者是正交的
两个维度，不要互相替代（见下一节）。

这不是 368 个默认 SoC 外设，也不是 Linux 或实体板的兼容性结论。若 QEMU 配置、`-device help`
输出或目录内容变化，gate 会拒绝陈旧的总数，而不是沿用本文的文字。

## 证据分级（P1）

`docs/cangyao-verification-matrix.tsv` 由 `generate-cangyao-verification-matrix.sh` 从目录与各证据
矩阵生成，给 368 条记录每条恰好一个档位，并由 `check-cangyao-verification-matrix.sh` 把关：

| 档位 | 数量 | 含义 |
| --- | ---: | --- |
| `qemu_admission` | 2 | 仅构造/MMIO 准入，无行为断言：`aplic` 与 `imsic`。 |
| `qemu_identity` | 115 | 另有实测身份证据，但没有传输或 guest 数据路径证明。 |
| `qemu_transport` | 147 | 真实总线事务到达模型并返回型号应答或寄存器行为；均不自动等价于 guest 驱动数据路径。 |
| `guest_driver_datapath` | 53 | 已启动 Linux 中 guest 驱动真实搬运数据，或读取模型特有的有效数据/输出配置。 |
| `external_fixture_required` | 41 | 仍需宿主资源或专用后端夹具，QEMU 侧尚未形成统一 guest 兑付。 |
| `not_applicable` | 10 | 架构/拓扑上根本不是 Cangyao 外设。 |

> **Phase 1 修正（erratum 3）：** 不能把全部 `machine_wired` 模型自动记为 `qemu_transport`，
> 但 `aplic`/`imsic` 的唯一夹具 `test_mmio_readable`（`tests/qtest/cangyao-rv64-test.c`）只做 7 次
> `qtest_readl` 且每次 `(void)val` 丢弃，**零断言**——对未映射地址同样会通过。因此 `qemu_transport`
> 改为只授予真正断言了回读值/IRQ 的夹具（`test_msip_mtip`、`test_p2_dwc2_instances`、
> `test_p2_sdhci_data_irq`、`test_p2_virtio_crypto`、`test_p2_usb_xhci`，以及覆盖 GPU/声卡
> virtio common configuration 行为的 `test_p2_rk3588_count_parity`），`aplic`/`imsic` 退到
> `qemu_admission`。断言强度由独立的 `scripts/cangyao-qtest-assertion.tsv` 声明，与构造/身份注册表
> `cangyao-qtest-evidence.tsv` 正交。详见 `cangyao-95452c2-audit.md`。

> **Phase 4 修正（erratum 4）：** `runtime_optional` 中 138 个 SPI-NOR 型号此前只有目录读取
> （`qemu_identity`）——「该型号声明了一个 JEDEC id」，没有任何型号真的应答过。现由 P3 的
> `test_p3_spi_nor_jedec_readback` 逐型号发出可兑付 token，136 个升到 `qemu_transport`。两个零 ID 型号（`at25128a-nonjedec`、
> `at25256a-nonjedec`）**故意不升**：全零回复正是空总线的读数，不识别任何型号。
>
> 该证据是 qtest 而非 Linux 启动，且对这 136 个**可选**型号，启动也换不来更高档位：
> `hw/ssi/pl022.c` 没有片选，`ssi_transfer()` 把回复 OR 在一起；六条 SSI 总线同名
> `"ssi"` 且只有第一条可寻址——**每个 QEMU 进程只能挂一片**。它们没有 DT 节点，
> Linux 不会为它们绑定 `drivers/mtd/spi-nor`。
>
> 与可选型号不同，默认 W25Q64（挂在 SPI0，DT 经 `cs-gpios` 用 GPIO4.0 作片选）
> 走的是真实 Linux 数据通路：`cangyao-guest-check` 的 SPINOR 探针通过
> `drivers/mtd/spi-nor` + MTD 写入并回读 16 字节负载，等值断言通过后发出
> SHA256 校验和 token（`CANGYAO_GUEST_IO_SPINOR_SHA256`），由
> `scripts/cangyao-guest-datapath.tsv` 以 `payload_checksum` 兑付
> `guest_driver_datapath`。早期「guest 侧用 devmem 直戳 PL022 寄存器」的
> 探针已不存在；现存的 devmem 探针属于 SiFive PWM，与 SPI 无关。

**档位不能靠措辞晋升。** `guest_driver_datapath` 与 `qemu_transport` 中由 token 支撑的那些行，
每一条都必须在 `scripts/cangyao-guest-datapath.tsv` 或 `scripts/cangyao-runtime-transport.tsv`
声明一个证据 token，而该 token 必须真实出现在运行日志里：

```bash
scripts/check-cangyao-gates.sh --full
```

普通模式不接受任意 detached 日志；只有顶层 full gate 本次私有运行目录中的 P3/P4 产物可以形成矩阵通过。未提供当前运行证据时 gate 直接失败；显式 `--structure-only` 只检查结构并明确标注“not a pass”。sidecar 只绑定日志和 QEMU 哈希以发现漂移，不是针对本地用户的签名证明。

### 可选兼容性库存（不计入必做外设待办）

`runtime_optional` 中尚未达到 `guest_driver_datapath` 的记录数是一个**计算值**，由 gate 每次输出，
当前为 **249**（= 273 − 24）。外部依赖模型的 guest datapath 晋升不改变这个 runtime-optional 库存数。按用户确认的范围，每类选择一个代表模型；这些同类型号、包装层和子设备不要求逐个达到guest datapath，也不作为平台完成度的分母。
默认运行 `scripts/check-cangyao-gates.sh --representative`；需要逐模型兼容性验证时才使用 `--full`。
该统计随证据增长而下降，**不是**「250 个已验证外设」，也不要把它写死；
此前文档中的 `275` 是更早一次计算的快照，已由本矩阵取代。

注意：136 个 SPI-NOR 型号升到 `qemu_transport` **并不减小这个数**。该集合按「低于
`guest_driver_datapath`」计算，而这些型号到的是 transport，不是 datapath。这正是诚实的结果——
总线上的身份应答不等于搬运了数据。

## 四种状态

- `machine_wired`：设备在 `hw/riscv/cangyao_rv64.c` 的默认 machine 构造路径中，且 evidence registry 指向已注册并通过的精确 Cangyao QTest。
- `runtime_optional`：该模型可通过已声明的 Cangyao PCI、SSI、SD、USB 或其他父总线在运行时加入。运行时准入矩阵将每一个此类模型映射到精确的 `/riscv64/machine/cangyao-rv64/p3_runtime_admission` QTest；该测试只证明 QEMU 构造与 qtree 挂接。它不证明默认 machine wiring、guest 驱动/功能、IRQ 投递或数据路径。
- `external_dependency`：模型需要 QEMU 之外的显式资源。每条目录记录都必须有非破坏性 prerequisite probe；资源不存在时输出带原因的 TAP `SKIP`，不会接触任意宿主设备或 socket。
- `not_applicable`：没有符合 Cangyao 的架构或总线拓扑，例如只适用于不具备的 ACPI/固件拓扑；不能用它代替“暂未实现”。

外部资源类别包括 USB host/U2F、SG_IO、VFIO/IOMMU、vfio-user、vhost/vDPA、TPM socket、host-input、9p 私有根目录和其它明确声明的 socket/字符设备。P3 默认不打开这些资源；要做 probe，调用者必须显式提供目录记录所要求的受限路径或 socket。一个探针成功只说明先决条件可见，不能替代设备功能、guest 驱动或硬件验证。

运行时准入矩阵位于 `scripts/cangyao-runtime-admission.tsv`，由目录生成并由 gate 检查。它的 273 条记录全部使用同一精确 QTest 路径，但每条记录都单独受矩阵、manifest 和 catalog 的名称一致性检查约束；这是一项逐模型的 QEMU 构造/qtree 准入证据，不是 273 项 guest 功能测试。

## 边界与后续

所有本页结果都仅限 QEMU。它们不证明 OpenSBI、U-Boot、Linux、Buildroot 的启动或驱动，也不证明寄存器语义、DTB 兼容性、guest IRQ/数据路径，或实体板行为。P4 的边界是 firmware/guest 启动与系统级验证；任何板级 bring-up 必须单独报告实际失败的启动阶段和板上证据。

P2 的已完成 QEMU 测试记录保留在 [cangyao-p2-followups.md](cangyao-p2-followups.md)。P3 对目录状态的重新表述不会追溯改变 P2 的测试含义。
