# Cangyao QEMU eMMC 最终审核记录（可恢复审计）

初始日期：2026-09-23；最新复核：2026-09-26

状态：已完成的 fail 项保持通过；2026-09-26 独立深验证与 full gate 接入复核通过。
QEMU-only；RPMB 多帧、boot1 重启/掉电持久化、BootROM/原生接线及实体板验证仍未完成。

## 1. 审核目标

对 `docs/cangyao-emmc-review-2026-09-23.md` 后续修复进行独立复核，确认：

- QEMU eMMC 用户区、BOOT0/BOOT1、RPMB 和 Linux/U-Boot 路径的实现与验证证据一致；
- 分区边界、写保护、负向场景和中断路径没有因本轮修复退化；
- 文档不把 QEMU 结果误写为真实板卡验证；
- 当前审核过程、命令、退出码和证据路径可从本文件第 10 节恢复，不依赖对话上下文；
  第 4、5 节保留的历史审阅路线名只用于说明当日来源。

约束：以实际代码、退出码和日志为准；QEMU 验证与板卡验证严格区分；不猜测 DTS、寄存器或启动介质布局。

## 2. 审核快照

- 分支：`cangyao-p3-review`
- Git HEAD：`8955b7da2574e85b250c8bd6ce263478de16d699`
- 工作区状态：存在未提交修改；因此除 HEAD 外，使用下列 SHA256 锁定关键审核对象。
- `build/qemu-system-riscv64`：`b989f7246edb41a23d34cc6c53bb62735a1c0bb5fb26cd63ff7734db67503c4d`
- `hw/sd/sd.c`：`b48d205c2515117a1f0c56ee9c2be689b47b761e4b710b175db8b5b289338f03`
- `scripts/check-cangyao-emmc-linux.sh`：`17884d92c8a750066e20b21a90fddc11dbc56dc557c21d1504c3e8802559220b`
- `scripts/check-cangyao-emmc-uboot.sh`：`1cab352882355d6cd67d7856d16af65fa6ae85f87067baf691fd1612ec46bb7a`
- `tests/data/cangyao-emmc-init`：`9a656f4ea786328843f1bd7c01b3230709aef87a9eb2f5e395554597f648f9c9`
- `tests/data/cangyao-emmc-uboot-init`：`2836f867616e127ead6a44a813b092baa3c18f285e3987d417ec827a71681e84`

本轮重点文件：

- `hw/sd/sd.c`
- `scripts/check-cangyao-emmc-linux.sh`
- `scripts/check-cangyao-emmc-uboot.sh`
- `tests/data/cangyao-emmc-init`
- `tests/data/cangyao-emmc-uboot-init`
- `docs/cangyao-emmc-review-2026-09-23.md`
- `docs/cangyao-emmc-verification.md`
- `docs/cangyao-opencode-handoff-2026-09-22.md`

## 3. 已取得的运行证据

以下结果已在本轮审核开始前、相同文件哈希下重新执行并观察退出码为 0：

- `ninja -C build qemu-system-riscv64`
- `bash -n`：两套 eMMC 验证脚本
- `shellcheck`：两套脚本和两套 init fixture
- `git diff --check`
- QTest：`/riscv64/machine/cangyao-rv64/p0_topology`
- QTest：`/riscv64/machine/cangyao-rv64/p2_sdhci_data_irq`
- U-Boot eMMC/RPMB 全流程：证据目录 `.omo/evidence/cangyao-review-20260923/verify-uboot-20260922T230341Z/20260922T230341Z-1921068.no1daB`
- Linux native SDHCI eMMC 全流程：证据目录 `.omo/evidence/cangyao-review-20260923/verify-native-20260922T230442Z/20260922T230442Z-1922505.UTo1Ay`
- 两套证据目录中的 SHA256 manifest 均通过 `sha256sum -c`。

这些均为 QEMU 结果，不是物理板卡验证。

## 4. 五路独立审核状态

| 审核路线 | 状态 | 结果摘要 | 证据 |
| --- | --- | --- | --- |
| 目标与约束 | FAIL（历史快照） | R1 缺合法末块擦除回归；R4 的 U-Boot 入口未固定或记录 SDHCI 环境配置 | 历史审核路线 `/root/emmc_final_goal`；当前闭环见第 10 节 |
| 运行 QA | PASS（高置信度） | 当前 QEMU 构建、两套端到端脚本、两个 QTest、manifest 和 CLI 负控均通过 | `.omo/evidence/cangyao-review-20260923/qa-executor-20260923/cangyao-emmc-qa-manual-qa.md` |
| 代码质量 | FAIL（历史快照） | RPMB 通用擦除策略未关闭；源码到二进制 provenance 不足；越界擦除未检查卡状态 | `.omo/evidence/emmc_final_code-code-review.md`；当前闭环见第 10 节 |
| 安全性 | FAIL（历史快照） | 选中 RPMB 后，普通 CMD17/CMD24/CMD38 仍可绕过认证和计数器 | 历史审核路线 `/root/emmc_final_security`；当前闭环见第 10 节 |
| 历史与上下文 | PASS（历史快照） | 主要背景与已知限制已被报告覆盖；剩余缺口是覆盖与 provenance 闭环 | 历史审核路线 `/root/emmc_final_context`；当前闭环见第 10 节 |

## 5. 当前发现

以下结论是 2026-09-23 初始复审的历史快照；2026-09-24 的修复闭环见第 9 节及其
“本轮复审结论”，不再把历史 FAIL 结果当作当前工作树的最终状态。

历史结论：**FAILED / REQUEST_CHANGES**。五路结果为 2 PASS、3 FAIL；当时限定的
QEMU eMMC 功能回归可以使用，但不能升级为“R1/R4 全部关闭”“RPMB 安全模型完成”
或“eMMC 深层功能全部完成”。

静态范围确认：`hw/sd/sd.c` 的当前差异除擦除边界外，还包含空后端 reset 防护、
RPMB 单帧读写地址上限和普通读写按活动分区限界；五路审核必须覆盖这些内容，
不能只复核 R1 的擦除修复。

### 2026-09-23 历史与上下文路线

结论：PASS（中高置信度）。

- `sd_part_offset()` 明确记录了 boot0、boot1、RPMB、用户区的合成镜像布局；这是
  模拟器布局，不是对板卡启动介质布局的推测。
- 当前通用 QTest `p2_sdhci_data_irq` 只覆盖 SDHCI 数据和 IRQ，不覆盖 eMMC 专属的
  RPMB、启动分区或擦除边界。
- 报告已明确记录 RPMB 多帧 HMAC、boot1 对称写入、普通 CMD17/CMD24 访问 RPMB
  的策略缺口、BootROM/root-on-eMMC/HS200/HS400/掉电/迁移/实板验证等未完成项。
- 仍需后续闭环：eMMC 专属命令级/QTest、环境覆盖值的严格范围检查、冻结源码和
  构建输入以证明二进制 provenance。

### 2026-09-23 目标与约束路线

结论：FAIL（高置信度）。

已通过的部分：

- 当日快照文件及二进制哈希与第 2 节一致，两套当日证据 manifest 可重新核验；
- 活动分区长度静态映射正确，跨 boot0 边界的两块擦除被拒绝，boot0 末块和
  boot1 首块保持不变；
- R3 文档矛盾已改正，R2 的 RPMB 多帧和 boot1 写入限制仍被准确保留；
- Linux 验收入口已记录并哈希两个 SDHCI 实验环境变量。

阻塞项：

1. R1 清单要求拒绝越界和接受合法末块两类回归；当日 U-Boot 脚本只有
   `mmc erase 7ff 2` 的跨界拒绝，没有 `mmc erase 7ff 1` 或等价的合法末块擦除
   和擦后内容检查。因此 off-by-one 接受路径只有静态推导，没有运行回归。
2. U-Boot 验收同样启动 `emmc=on` 机器并继承 `CANGYAO_EMMC_SDHCI_SPEC`、
   `CANGYAO_EMMC_CAPAREG`，但未固定、记录或纳入 manifest。R4 只能维持“部分关闭”。

### 2026-09-23 代码质量路线

结论：FAIL（高置信度）。完整报告：
`.omo/evidence/emmc_final_code-code-review.md`。

阻塞项：

1. 选中 RPMB 后，CMD35/36/38 仍走通用 `sd_erase()`/`sd_blk_write()`，没有密钥、
   HMAC 或写计数器检查。R1 原清单明确要求检查 RPMB 擦除策略；这是当日未关闭项。
2. 当前记录同时给出源码与二进制哈希，但没有保存一次把该 `hw/sd/sd.c` 编译、链接成
   所测 QEMU 二进制的完整构建 provenance；不能由两个哈希反推构建来源。

中风险覆盖缺口：越界 U-Boot 用例检查 boot0/boot1 数据保持，但 `mmc erase` 在串口中
仍显示成功，没有断言 QEMU 卡状态中的 `OUT_OF_RANGE`。低风险硬化项：
`address_in_range()` 可改成减法形式，避免通用加法溢出；当前 32 位命令参数路径不可利用。

### 2026-09-23 安全路线

结论：FAIL / HIGH。

- 当日已知但未修复的高风险项：选中 RPMB 后，普通 CMD17 可直接读取 backing，CMD24 和
  CMD38 可直接写入或擦除 backing，不经过 RPMB key、MAC、nonce/计数器语义。
- 这不是本轮新引入的回归，也已在原审核报告中披露；它不否定限定的单帧功能回归，
  但阻止任何“RPMB 安全/认证模型已完成”的批准。
- RPMB 有效多帧和跨界多帧仍缺测试，属于中风险覆盖缺口。
- 安全路线提及的一份旧 `final-native` 历史清单漂移不适用于本轮最新证据：本轮
  `verify-native-20260922T230442Z/.../artifacts.sha256` 已再次执行并全部匹配。

### 2026-09-23 主线程运行时证据审计

对“退出码 0 但语义未满足”的静默失败风险逐项核查：

1. **越界擦除命令状态：确认存在覆盖缺口。** 最新 U-Boot 串口日志中，
   `mmc erase 7ff 2` 输出 `2 blocks erased: OK`，随后 boot0 末块和 boot1 首块哨兵
   仍保持。现有证据可靠证明“没有跨分区改写”，但没有证明 guest 观察到
   `OUT_OF_RANGE`，也没有合法末块擦除对照。
2. **当前 manifest：通过。** 本轮 `verify-uboot-...` 的 `artifacts.sha256`、
   `logs.sha256`、`final-image.sha256`，以及 `verify-native-...` 的
   `artifacts.sha256`、`verification.sha256`、`final-images.sha256` 均重新执行
   `sha256sum -c` 并全部匹配。历史目录漂移不应冒充当前目录失效。
3. **有效 SDHCI 配置：部分可证。** Linux 最新证据的 `emmc-profile.env` 记录两个
   环境变量均为 `<unset>` 并被 manifest 锁定；U-Boot 最新证据没有等价记录，
   因此只能确认 Linux 入口，不能确认 U-Boot 入口。
4. **负向场景：通过。** native Linux 证据包含无后端、空后端、镜像过小、eMMC
   缺失、介质类型错误、seed 错误、损坏内核和空 initrd 的明确拒绝证据；没有用
   单纯的超时替代所有错误判断。
5. **验证边界：通过。** 当前文档和脚本终态均明确写为 QEMU-only，没有把结果
   表述为真实板卡或物理 eMMC 验证。

### 2026-09-23 运行 QA 路线

结论：PASS（高置信度），仅限当前声明的 QEMU 功能面。

- `ninja -C build qemu-system-riscv64 tests/qtest/cangyao-rv64-test`：退出 0；
- U-Boot eMMC/RPMB 全流程：退出 0；
- native Linux eMMC 全流程：退出 0；
- QTest `p2_sdhci_data_irq`、`p0_topology`：各退出 0；
- `--help`：退出 0；非法位置参数：退出 2；ShellCheck：退出 0；
- 两套最新 artifact manifest：重新核验退出 0；
- QA 证据根：`.omo/evidence/cangyao-review-20260923/qa-executor-20260923/`；
- QA 清理了审核开始前遗留的 qtree QEMU 精确 PID；复核时没有测试 QEMU 残留。

QA 报告把越界场景描述为“clamps”，精确语义应为“整个越界擦除未改写数据”；
当前证据没有证明 guest 收到 `OUT_OF_RANGE`，详见代码质量和主线程审计。

## 7. 最终阻塞项与优先级

本节保留 2026-09-23 审核时的阻塞清单；第 9 节记录了本次实现后的闭环证据，
并以精确的 QEMU-only 语义取代本节的“待修复”状态。

### P0：模型安全语义

1. 选中 RPMB 后拒绝普通 CMD17/CMD24 和 CMD35/36/38，禁止绕过 RPMB 认证、
   HMAC 和写计数器直接访问 backing；增加底层命令级负向测试，并核对数据和计数器不变。

### P1：R1/R4 验收闭环

1. 增加合法末块擦除：boot0 最后一块单块擦除应成功且内容变为擦除值；保留现有
   跨界两块场景，并在 QTest/命令层断言 `OUT_OF_RANGE`，不能只检查数据未变化。
2. U-Boot 验收入口固定或记录 `CANGYAO_EMMC_SDHCI_SPEC`、
   `CANGYAO_EMMC_CAPAREG`，并把记录纳入 manifest。
3. 保存一次能把精确 `hw/sd/sd.c`/工作树状态关联到被测 QEMU 二进制的完整构建
   provenance；当前源码哈希与二进制哈希不能证明二者的派生关系。

### P2：后续覆盖与硬化

1. RPMB 一次请求的合法双帧读和 4095+2 跨界读，核对末帧 HMAC、状态和数据；
2. boot1 重启/掉电后的写入持久化（同会话写入、读回和整块恢复已覆盖）；
3. 对 SDHCI 实验环境变量做严格范围/格式校验，或移除验收入口中的可变配置；
4. 将 `address_in_range()` 改为减法式溢出安全边界判断；
5. BootROM 启动、root-on-eMMC、HS200/HS400、掉电/迁移和实体板验证继续保持未完成。

## 8. 后续恢复点

若会话中断，先重新计算第 2 节文件哈希；哈希一致时，本轮五路结论和第 7 节任务
可直接恢复。任何关键文件哈希变化后，必须重新运行受影响的审核路线和运行证据，
不能只修改本文件中的状态。

## 9. 2026-09-24 fail-item closure replay

本节记录本次修复后的 QEMU-only 重放；它不替代真实板卡验证，也不把单帧
RPMB 实现扩展为多帧支持。

### P0 RPMB 通用访问负控

`hw/sd/sd.c` 现在在选择 RPMB 分区时拒绝未认证的 CMD17、CMD24 和
CMD35/36/38，并设置现有 `ILLEGAL_COMMAND` 卡状态；认证 RPMB 的 CMD18/CMD25
请求/响应路径保持不变。U-Boot 重放选择硬分区 3 后，普通读、写、擦除命令均
返回失败；随后认证 RPMB 读取原数据并查询写计数器，仍为原数据和 counter=1。
该测试覆盖当前单帧实现，不声明有效多帧 HMAC/计数器语义。

证据：`.omo/evidence/cangyao-emmc-fix-20260924/final-uboot/20260923T234820Z-2081120.4kb6pP/`，脚本退出码 0；关键串口标记为
`CANGYAO_UBOOT_RPMB_RAW_READ=1`、`RAW_WRITE=1`、`RAW_ERASE=1`、
`RAW_COUNTER=1`、`RAW_DATA=1`。该目录的 `artifacts.sha256`、`logs.sha256`
和 `final-image.sha256` 均通过 `sha256sum -c`。

### P1 R1 合法末块与越界擦除

U-Boot 现在对 boot0 最后一块执行 `mmc erase 7ff 1`，读取并断言该块为擦除值，
再恢复 sentinel 后保留原有 `mmc erase 7ff 2` crossing case 和 boot0/boot1
数据保持断言。crossing case 的 U-Boot 返回仍只作为命令执行结果记录；QEMU
以 `-d guest_errors` 输出模型侧 `OUT_OF_RANGE` 证据到 `qemu.log`，因此不把
该结果描述为 U-Boot 已观察到卡状态。

关键标记：`CANGYAO_UBOOT_BOOT_ERASE_FINAL=1`、
`BOOT_ERASE_FINAL_ERASED=1`、`BOOT_ERASE_SENTINEL_RESTORED=1`、
`BOOT_ERASE_BOUNDARY=1`；模型日志包含 `OUT_OF_RANGE`。

### P1 R4 与 per-run provenance

U-Boot 与 Linux harness 都将 `CANGYAO_EMMC_SDHCI_SPEC`、
`CANGYAO_EMMC_CAPAREG`（未设置时为 `<unset>`）写入 `emmc-profile.env` 并纳入
`artifacts.sha256`。每次重放同时保存 QEMU HEAD、完整工作树 status/diff、
`hw/sd/sd.c` 源码 SHA-256、精确构建命令和被测 QEMU binary SHA-256；这些文件
也纳入 artifact manifest。它们证明本次运行的输入和二进制哈希关联，不构成
数学意义上的编译器证明。

U-Boot evidence：上述 `final-uboot` 目录。Linux native evidence：
`.omo/evidence/cangyao-emmc-fix-20260924/final-linux/20260923T234908Z-2082375.AZdk4A/`，脚本退出码 0；其所有 artifact、case log、verification 和
final-image manifest 均通过 `sha256sum -c`。两条路线均为 QEMU-only。

### 本轮复审结论

- P0：已关闭。选中 RPMB 后普通 CMD17/CMD24/CMD35/36/38 被拒绝，认证 RPMB
  数据与写计数器在负控后保持不变。
- P1 R1：已关闭。合法最后块擦除成功并验证擦除值；跨界擦除输出
  `OUT_OF_RANGE`，且 boot0/boot1 边界数据保持不变。
- P1 R4：已关闭。U-Boot 与 Linux 均记录有效 SDHCI 配置变量（本次为
  `<unset>`）并纳入 manifest。
- P1 provenance：已关闭为可追溯证据。每次运行记录 QEMU HEAD、工作树
  status/diff、`hw/sd/sd.c` 源码 SHA、构建命令和 QEMU 二进制 SHA；这不是
  编译器级数学证明。

（截至该历史复审时）剩余项目降为 P2/范围限制：RPMB 多帧 HMAC/边界覆盖、boot1 对称持久化、
BootROM/root-on-eMMC、HS200/HS400、掉电/迁移和实体板验证。

## 10. 2026-09-26 当前复核与 gate 接入

本节是当前工作树的可恢复增量记录；第 4 节和第 5 节中的五路 FAIL 是
2026-09-23 的历史快照，不得与本节的当前结论混读。

### 10.1 独立 U-Boot/RPMB 深验证

命令：

```text
CANGYAO_QEMU=build/qemu-system-riscv64 \
CANGYAO_OPENSBI=/home/user/gill-me/opensbi/build/platform/generic/firmware/fw_dynamic.bin \
CANGYAO_UBOOT=/home/user/gill-me/u-boot/build/cangyao-emmc/u-boot.bin \
CANGYAO_KERNEL=/home/user/gill-me/linux/build/cangyao-p4/arch/riscv/boot/Image \
CANGYAO_INITRD=/home/user/gill-me/buildroot/build/cangyao-p4/images/rootfs.cpio.gz \
CANGYAO_EMMC_UBOOT_EVIDENCE_DIR=.omo/evidence/cangyao-emmc-deep/uboot-audit-20260926 \
timeout 300 scripts/check-cangyao-emmc-uboot.sh
```

退出码：`0`。证据：
`.omo/evidence/cangyao-emmc-deep/uboot-audit-20260926/20260926T114117Z-336045.SmUo1j/`。
串口日志确认 OpenSBI→U-Boot、boot0/boot1 读回、末块合法擦除、跨分区越界隔离、
RPMB 认证读写及错误密钥/旧计数/OOB/普通原始访问负控、`ext4load` 加载 Image/initrd、
`booti` 进入 Linux 和 `CANGYAO_EMMC_UBOOT_READY=1`。QEMU 日志有模型侧
`OUT_OF_RANGE`；没有实体板证据。

### 10.2 full gate 现在的覆盖边界

`scripts/check-cangyao-gates.sh` 的 `--full` 现在预检并运行
`check-cangyao-emmc-uboot.sh`，使用独立的
`/home/user/gill-me/u-boot/build/cangyao-emmc/u-boot.bin`，证据目录为
本次 gate run 下的 `emmc-uboot/`。该 lane 计入顶层 summary，但不伪造为
verification-matrix 的 21 个 token producer；矩阵仍只接收带同一 QEMU provenance
sidecar 的日志。集成重跑退出码为 0，15/15 lanes PASS；证据根为
`.omo/evidence/cangyao-gates-emmc-uboot-20260926/20260926T114617Z-341072.YDriRZ/`。

### 10.3 当前输入快照

- QEMU：`b989f7246edb41a23d34cc6c53bb62735a1c0bb5fb26cd63ff7734db67503c4d`
- `hw/sd/sd.c`：`b48d205c2515117a1f0c56ee9c2be689b47b761e4b710b175db8b5b289338f03`
- Linux checker：`17884d92c8a750066e20b21a90fddc11dbc56dc557c21d1504c3e8802559220b`
- U-Boot checker：`1cab352882355d6cd67d7856d16af65fa6ae85f87067baf691fd1612ec46bb7a`
- Full gate runner：`3506bde817d74c4027b8fcc6e545cd13a25bc0106c38d174945b55ce035bce35`
- U-Boot eMMC image：`2db2165458c436a972fab07badc8dc1c7170cbb6d604f18468fcdce7575a031a`

当前结论仍限定为 QEMU-only。RPMB 多帧 HMAC/跨界覆盖、boot1 重启/掉电持久化、
BootROM/root-on-eMMC、HS200/HS400、掉电/迁移和实体板验证保留为未完成范围。

### 10.4 boot1 对称写入补强（同会话）

为关闭审核中的 boot1 只读覆盖缺口，U-Boot checker 新增以下同会话序列：

1. 将 boot1 最后合法块初始化为 `0xa5`，前 100 bytes 改为 `0x3c` 并写入；
2. 读回同一块并比较修改区；
3. 将完整 512-byte 块恢复为 `0xa5`，再读回并比较整块。

独立运行退出码为 `0`，证据目录为
`.omo/evidence/cangyao-emmc-deep/uboot-boot1-20260926/20260926T123740Z-418689.pPmmKO/`。
串口日志中的三个标记均为 `1`，并且 `sha256sum -c artifacts.sha256` 与
`sha256sum -c logs.sha256` 均通过。此结果证明 QEMU 模型和 U-Boot 驱动的同会话
boot1 写入/读回/恢复路径；不证明跨重启、掉电、真实卡写保护或 BootROM 启动。

### 10.5 checker 变更后的 full gate 重放

因 10.4 修改了 checker，旧的 15/15 结果不直接继承。使用当前 checker
`1cab352882355d6cd67d7856d16af65fa6ae85f87067baf691fd1612ec46bb7a` 重新运行
`--full --no-build`，新证据目录为
`.omo/evidence/cangyao-gates-boot1-20260926/20260926T124116Z-420818.KQ2HUh/`。
退出码为 `0`，15/15 lanes PASS；summary 中 `emmc-uboot=PASS`，矩阵为
`spi-nor=FRESH boot=FRESH emmc-linux=FRESH emmc-uboot=FRESH`。该门禁结果仍只
表示 QEMU-only，不扩大为实体卡、BootROM 或 silicon 结论。

### 10.6 RPMB 多帧读 fail 修复与复核

旧 U-Boot 多帧红测按 trace 关联条件复现失败：没有出现 CMD23=2 后紧跟两条 sdcard_rpmb_read_block。修复 drivers/mmc/rpmb.c 后，U-Boot 重新编译成功，独立 checker 退出码为 0，证据目录为 .omo/evidence/cangyao-emmc-deep/rpmb-multiframe-green-20260926/20260926T133926Z-508097.Dz9lw6/。串口 CANGYAO_UBOOT_RPMB_MULTIFRAME=1，QEMU trace 为 CMD23=2、地址 0 和地址 1 两个 RPMB response，聚合 HMAC 和数据比较均通过；三个证据 manifest 均由 sha256sum -c 核验通过。该结果仅关闭 QEMU/U-Boot 多帧读 fail，不能替代实体板、重启/掉电、BootROM/root-on-eMMC 或 HS200/HS400 验证。

随后使用新 U-Boot 镜像重跑完整 gate：.omo/evidence/cangyao-gates-rpmb-multiframe-20260926/20260926T134343Z-510318.2ig3L1/，退出码 0，15/15 lanes PASS；summary 中 emmc-uboot=PASS，矩阵为 spi-nor=FRESH boot=FRESH emmc-linux=FRESH emmc-uboot=FRESH。嵌套 eMMC manifest 与多帧 trace 均复核通过。
U-Boot eMMC 镜像 SHA256 为 1b575477e752af0ab887c394ea8200afe735e092d65934cee8229c0d14dc360c；该哈希由独立 run 的 artifacts.sha256 和 full-gate 嵌套 manifest 同时绑定。
