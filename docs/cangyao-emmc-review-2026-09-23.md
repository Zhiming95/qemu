# Cangyao eMMC 审核（2026-09-23）

## 结论

限定功能已有真实 QEMU guest 验证，不是仅完成规划。本次独立运行 U-Boot/RPMB
和原生 Linux 两个脚本均退出 0。限定功能验收通过；交接记录需修改后关闭，
原因是文档状态矛盾和当前版本证据表述不准确。
分区隔离和 RPMB 多帧是后续补强项，不作为本次限定功能未通过的依据。
不能据此宣称完整 eMMC 安全模型或整个 QEMU 完工。

本次只审核、运行私有镜像测试、记录发现，没有修改实现，没有操作实体卡。
下面严格区分新增改动、原有模型限制、静态发现和实际复跑结果。

## 发现与 OpenCode 后续任务

### R1 / 高风险补强项：擦除路径未纳入分区边界保护（历史发现，已关闭）

位置：`hw/sd/sd.c:1357`、`:1380`、`:2155`、`:3036`。

普通读写的 `address_in_range()` 已按选中分区确定上限，但 eMMC CMD35/36/38
进入 `sd_erase()`，仍用用户区 `sd->size` 检查起止地址，随后
`sd_blk_write()` 加上所选分区偏移。选择 boot0 后，跨过其 1 MiB 末尾的擦除
范围不会被正确限制到 boot0，存在覆盖邻接分区的路径。

这是 2026-09-23 初始审核时的原有问题，不是当前工作树状态。2026-09-24
已修复并由 QEMU-only U-Boot 回归验证；本报告保留原始发现，当前结论以文末
推进记录和最新独立运行证据为准。

- [x] 用新建镜像增加底层命令级复现：选择 boot0，擦除最后一块及下一块；核对状态及邻接分区完整哈希。
- [x] 统一选中分区长度计算，检查包含末块长度的边界，并覆盖拒绝和合法末块回归。
- [x] 检查 RPMB 选择状态下的普通擦除访问策略；认证 RPMB 仍单独走 RPMB 命令路径。

### R2 / 覆盖补强项：边界和启动分区验收有明确限制（仍存在）

位置：`scripts/check-cangyao-emmc-uboot.sh:275`、`:288`，
`tests/data/cangyao-emmc-init:178`、`:187`、`:215`。

RPMB 现有用例都是单帧请求，不能验证 QEMU 多帧读的末帧 HMAC 和跨边界响应。
bootwp 用例解锁、写入、跨进程读回的是 boot0；boot1 现已补充同一会话的最后合法块
写入、读回和整块恢复，但仍未验证重启/掉电后的持久性。
boot0 的 `dd seek=2048` 经过 Linux 块设备边界检查，其失败本身不能证明
越界命令到达 QEMU 后被新模型检查拒绝。

- [ ] 增加真正一次请求的合法双帧 RPMB 读，以及 4095 起始、长度 2 的跨界读；不要用两次单帧循环替代。
- [ ] 核对返回状态、数据、HMAC、计数及邻接区域完整性。
- [x] 增加 boot1 最后合法块的同会话写入、读回和整块恢复，避免污染后续 Linux 夹具。
- [ ] 若要宣称两个 boot 分区均完成写入持久化，增加 boot1 重启/掉电后读回；当前仍明确限定为同会话覆盖。
- [ ] 给模型边界补底层命令/QTest，不只依赖 Linux 已经拒绝的块设备请求。

### R3 / 中：交接状态与证据版本不一致

位置：`docs/cangyao-opencode-handoff-2026-09-22.md:8`、`:10`、`:79`、`:134`。

开头仍说缺独立复跑、9 月 22 日未运行 guest，后文却记载当天复跑通过。
RPMB 负控任务未勾选，但同段记载已经完成。
旧运行的 `artifacts.sha256` 引用可变的当前构建/脚本路径，因此后续代码修改后
不再全部匹配；这不是旧运行伪造的证据，但不能再声称它们与当前文件全部一致。
最新 P1-3/P1-4 清单仍匹配，且本次产生了新的独立运行证据。

- [ ] 统一摘要、表格、勾选状态，区分历史通过与当前版本通过。
- [ ] 将当前验收引用更新为本次运行；保留旧日志和原始清单，不重算旧清单掩盖漂移。
- [ ] 后续归档冻结输入或使用内容寻址快照，避免清单只指向会被覆盖的构建路径。
- [ ] 补源码到二进制的构建证据：当前清单锁定二进制和脚本，但没有生产源码/工作树差异及构建记录。本轮源码哈希和二进制同时记录，也不能倒推构建来源；应冻结源码后定向构建并保存输入、命令及输出哈希。

### R4 / 低：实验环境变量影响有效配置，证据未记录取值

位置：`hw/riscv/cangyao_rv64.c:580`，`scripts/check-cangyao-emmc-linux.sh:156`。

SDHCI 版本/capareg 可被 `CANGYAO_EMMC_SDHCI_SPEC`、`CANGYAO_EMMC_CAPAREG`
覆盖。它们已在 verification 文档实验章节说明，不应称为“未文档化”。
但二进制和脚本哈希不能锁定继承环境决定的实际配置。

- [ ] 验收入口显式固定受支持配置，或记录并校验有效版本、capareg 和实验变量。
- [ ] 决定是否保留实验入口；若保留，校验完整字符串和数值范围，不静默截断。

## 原有 RPMB 限制及协议注意事项

1. **普通 CMD17/CMD24/CMD35/36/38 的 RPMB 绕过（历史发现，已关闭）**：
   2026-09-24 已在选择 RPMB 分区时拒绝这些未认证命令，并通过 U-Boot
   负控确认认证数据和计数器保持不变。不能把这项关闭等同于完整 RPMB 多帧安全性。
2. 新增越界读分支 `hw/sd/sd.c:1214` 跳过响应 HMAC 计算；U-Boot 在
   `drivers/mmc/rpmb.c:273` 先处理错误结果，当前负控不会检查该错误帧 MAC。
   本轮未证明具体安全影响，作为协议/覆盖注意项，不列为已证实安全回归。
3. RPMB 密钥/计数跨进程持久化、ROM 启动、root-on-eMMC、HS200/HS400、实板验证仍未完成。

## 本次证据与范围

证据根：`.omo/evidence/cangyao-review-20260923/`。
目录名使用 UTC，因此下列 `20260922T21...` 对应北京时间 2026-09-23。

- U-Boot：`qa-uboot/20260922T214941Z-1876988.13aiKO/`，脚本退出 0；
  认证读写、错误密钥写、旧计数、越界拒绝、计数/数据保持、从卡加载 Image/initrd 到 Linux READY。
- Native Linux：`qa-native/20260922T215053Z-1879134.RDCnHU/`，脚本退出 0；
  用户区读写重启、bootwp、无效介质及防假通过负控。
- 两次运行全部 artifact/log/image 清单核验通过；help 退出 0，非法参数退出 2，ShellCheck 通过；测试进程已退出。详见证据根 `cangyao-review-20260923-manual-qa.md`。
- goals 审核通道本次执行默认 SD `p0_topology`、`p2_sdhci_data_irq` 均通过；静态检查通过。
- PCI 全脚本本次没有重跑，只核对最新已有证据；没有遍历可选模型、构建 ARM 回归或验证 F4 全局合同。

两个仓库均有未提交改动，仅 HEAD 不足以标识审核版本：

- QEMU HEAD：`8955b7da2574e85b250c8bd6ce263478de16d699`
- U-Boot HEAD：`4bc155e595f22355e0ee55c1bf9ec73905562b03`
- 具体源码哈希、五路审核结论及运行清单见证据根的 `review-ledger.md`。

本报告是 OpenCode 后续修正清单，不改变历史证据，也不表示上述待办已经修复。

## 2026-09-23 推进记录

- R1 已修复：`sd_erase()` 与普通读写共用选中分区上限，并使用包含末块长度的
  溢出安全检查；最终 U-Boot 真实 QEMU 回归验证 boot0 末块和 boot1 首块保持不变，
  证据为 `.omo/evidence/cangyao-review-20260923/final-uboot/20260922T222717Z-1904920.cwJIq3/`。
- R3 已修复：交接文档改正独立复跑日期、RPMB 勾选状态及历史清单的当前性表述。
- R2 仍是覆盖补强项：RPMB 多帧 HMAC/跨帧边界仍未加入；boot1 已加入同会话
  对称写入、读回和整块恢复，但重启/掉电持久化仍未加入。
- R4 已部分关闭：Linux 验收脚本现在把 `CANGYAO_EMMC_SDHCI_SPEC`/
  `CANGYAO_EMMC_CAPAREG` 的原始取值（含 `<unset>`）写入并纳入 artifacts manifest；
  环境变量仍未做严格数值校验，后续可再决定是否收紧为固定配置。

## 2026-09-26 审核复核与独立深验证

本次按审核请求重新核对当前文件、历史报告和可恢复证据，并修正了两类一致性
问题：R1/RPMB 普通访问已关闭的缺陷不再标作当前未修复；当前 Linux checker
SHA256 更新为 `17884d92c8a750066e20b21a90fddc11dbc56dc557c21d1504c3e8802559220b`。
历史 artifact 使用了可变外部输入路径，不能在今天对所有条目重新宣称一致；本节
只引用新运行目录，不覆盖旧清单。

独立复跑命令：

```text
CANGYAO_QEMU=build/qemu-system-riscv64 \
CANGYAO_OPENSBI=/home/user/gill-me/opensbi/build/platform/generic/firmware/fw_dynamic.bin \
CANGYAO_UBOOT=/home/user/gill-me/u-boot/build/cangyao-emmc/u-boot.bin \
CANGYAO_KERNEL=/home/user/gill-me/linux/build/cangyao-p4/arch/riscv/boot/Image \
CANGYAO_INITRD=/home/user/gill-me/buildroot/build/cangyao-p4/images/rootfs.cpio.gz \
CANGYAO_EMMC_UBOOT_EVIDENCE_DIR=.omo/evidence/cangyao-emmc-deep/uboot-audit-20260926 \
timeout 300 scripts/check-cangyao-emmc-uboot.sh
```

退出码为 0。证据目录为
`.omo/evidence/cangyao-emmc-deep/uboot-audit-20260926/20260926T114117Z-336045.SmUo1j/`，
其中 `artifacts.sha256`、`logs.sha256`、`final-image.sha256` 均由脚本生成；
串口日志包含 boot0/boot1 读回、合法末块擦除、越界隔离、RPMB 认证读写、错误密钥、
旧计数、越界和普通原始访问拒绝，以及 `ext4load` 加载 Image/initrd 后
`CANGYAO_EMMC_UBOOT_READY=1`。QEMU 日志包含模型侧 `OUT_OF_RANGE`。

2026-09-26 审核结论：

- QEMU-only eMMC 深功能：PASS；没有实体卡、BootROM 或 SoC 原生接线结论。
- full gate 已纳入 `emmc-uboot` lane；2026-09-26 集成重跑 15/15 lanes PASS，
  证据目录为 `.omo/evidence/cangyao-gates-emmc-uboot-20260926/20260926T114617Z-341072.YDriRZ/`。
  它与 `emmc-linux` 一样使用本次 run 私有证据目录。U-Boot/RPMB 日志不是
  verification-matrix 的 token producer，不伪装成矩阵输入。
- 仍未关闭：RPMB 多帧 HMAC/跨帧边界、boot1 重启/掉电持久化、BootROM/root-on-eMMC、
  HS200/HS400、掉电/迁移和实体板验证。

### 2026-09-26 boot1 对称写入补强

在同一 U-Boot/QEMU 会话中，脚本先以 `0xa5` 初始化 512-byte boot1 最后合法块，
再把前 100 bytes 改为 `0x3c` 并执行 `mmc write`，随后 `mmc read`/`cmp.b` 验证
读回，最后恢复完整 512 bytes 的 `0xa5` 原始内容并再次读回。该补强避免改变后续
Linux 夹具看到的 boot1 种子，但只证明本次会话内的写入路径，不证明重启、掉电或
真实 eMMC 的写保护/启动持久化。

独立证据：`.omo/evidence/cangyao-emmc-deep/uboot-boot1-20260926/20260926T123740Z-418689.pPmmKO/`，
脚本退出码为 0；串口标记 `CANGYAO_UBOOT_BOOT1_WRITE=1`、
`CANGYAO_UBOOT_BOOT1_WRITE_READBACK=1`、`CANGYAO_UBOOT_BOOT1_RESTORE=1`，
且 `artifacts.sha256`、`logs.sha256` 均通过核验。该运行仍为 QEMU-only。

由于 checker 在旧 full gate 后发生变化，已重新运行完整门禁：
`.omo/evidence/cangyao-gates-boot1-20260926/20260926T124116Z-420818.KQ2HUh/`，
退出码为 0，15/15 lanes PASS，且 `emmc-uboot` 日志同时包含上述三个 boot1
标记和 `CANGYAO_EMMC_UBOOT_READY=1`。矩阵报告
`spi-nor=FRESH boot=FRESH emmc-linux=FRESH emmc-uboot=FRESH`；最终结论仍为
QEMU-only。

## 2026-09-26 RPMB 多帧 fail 修复

针对“RPMB 多帧 HMAC/跨帧边界未覆盖”的 fail 项，U-Boot drivers/mmc/rpmb.c 的 mmc_rpmb_read() 已在 cnt > 1 时改用一次真实的多帧请求：发送单个读请求，使用 CMD23=2 读取两帧，并按 RPMB 规范对所有数据帧及最终帧元数据做聚合 HMAC 校验；单帧路径保持不变。

旧 U-Boot 的强化红测退出码为 1，失败原因为 RPMB multi-frame read did not issue CMD23=2 followed by two RPMB frames。重新编译 U-Boot 后，独立 QEMU 回归退出码为 0，证据目录为 .omo/evidence/cangyao-emmc-deep/rpmb-multiframe-green-20260926/20260926T133926Z-508097.Dz9lw6/。串口包含 CANGYAO_UBOOT_RPMB_MULTIFRAME=1、CANGYAO_EMMC_UBOOT_READY=1；QEMU trace 明确记录：

    sdcard_set_block_count block cnt 0x2
    sdcard_rpmb_read_block resp 0x400 read_addr 0x0 result 0x0
    sdcard_rpmb_read_block resp 0x400 read_addr 0x1 result 0x0

本次 run 的 artifacts.sha256、logs.sha256 和 final-image.sha256 均通过。该结论关闭 QEMU/U-Boot 多帧读与聚合 HMAC 的 fail；仍不能外推到真实 eMMC、掉电持久化、BootROM/root-on-eMMC、HS200/HS400 或实体板。

随后使用新 U-Boot 镜像重跑完整 gate：.omo/evidence/cangyao-gates-rpmb-multiframe-20260926/20260926T134343Z-510318.2ig3L1/，退出码 0，15/15 lanes PASS；summary 中 emmc-uboot=PASS，矩阵为 spi-nor=FRESH boot=FRESH emmc-linux=FRESH emmc-uboot=FRESH。嵌套 eMMC manifest 和多帧 trace 均复核通过。

### 2026-09-27 eMMC checker fail 项修复

`negative-wrong-type-quit`/正向 quit 的失败根因已由日志确认：QEMU 已完成 guest
检查并写出 `SHUTDOWN(reason=host-qmp-quit)`，但 QMP 连接关闭前可能没有带 id 的
response，旧 checker 因此错误超时。`check-cangyao-emmc-linux.sh` 现在把该明确关机
原因作为成功终态，并保留对 QMP error、缺少 success evidence 和 QEMU 未退出的拒绝。

独立 PCI 回归退出码 0，证据目录为
`.omo/evidence/cangyao-emmc-linux-f4-debug-20260927-000756/20260926T160756Z-715424.0qFKFL/`。
刷新 full gate：`.omo/evidence/cangyao-gates-f4-resource-20260927/20260926T160950Z-717819.1B0EMR/`，
`emmc-linux=PASS`、`emmc-uboot=PASS`，总计 15/15 PASS；结论依旧是 QEMU-only，未新增
真实 eMMC 接线、BootROM、掉电/重启持久化或实体板结论。

## 2026-09-27 eMMC fail 项复核收口

针对此前 code-review 的剩余边界，本轮做了最小修复并 fresh replay：

- `hw/sd/sd.c` 的 `address_in_range()` 改为无溢出判断
  `addr > limit || length > limit - addr`。RPMB generic-access guard 已覆盖
  CMD17/CMD24/CMD32/CMD33/CMD38；U-Boot raw RPMB erase 负控额外要求 QEMU trace
  中出现 `eMMC RPMB: unauthenticated CMD35 rejected`，避免只凭 guest 返回码。
- U-Boot/QEMU replay 退出码为 0，合法 boot1 末块擦除可读回，跨分区 `7ff 2`
  产生 `OUT_OF_RANGE` 且两侧哨兵保持不变，RPMB raw read/write/erase 被拒绝，
  counter/data 不变，随后 Linux READY=1。证据：
  `.omo/evidence/cangyao-emmc-fail-repair-20260927/20260926T224333Z-1287483.fkY7IQ/`。
- `artifacts.sha256` 直接绑定 `hw/sd/sd.c`；`build-provenance.sha256` 绑定
  `ninja -C build -v qemu-system-riscv64` 编译日志、`sd.c`、`hw_sd_sd.c.o` 和
  当前 QEMU binary。上述结论为 QEMU-only。

因此旧 review 中的 RPMB generic erase 与 source/binary provenance 两个 blocker
已关闭；boot boundary 现在同时有合法控制、模型 `OUT_OF_RANGE` 证据和两侧数据保持
检查。实体 eMMC、BootROM、掉电/重启持久化、HS200/HS400 仍未验证。

### 2026-09-27 full gate eMMC watchdog

聚合 runner 现在以 `CANGYAO_EMMC_UBOOT_GATE_TIMEOUT=300s`（可覆盖）包住
`emmc-uboot` lane。watchdog 回归中该 lane 明确 PASS 并继续到 P4 profiles；
`.omo/evidence/cangyao-emmc-fail-repair-20260927/full-gate-watchdog.log` 的外层
1800 秒观察在 16-profile sweep 尚未结束时到期，因此不把它写成新的 full 15/15
结论。该变更只保证聚合门禁有界、可记录，不改变 eMMC 功能验收标准。

### 2026-09-27 current full gate final closure

在 watchdog 之后用当前 QEMU binary fresh 重跑了完整 top-level gate：
`.omo/evidence/cangyao-gates-full-current-20260927/20260927T000922Z-1428595.66o7Tf/`。
运行退出 0，15/15 lanes PASS；其中 `emmc-linux` 与 `emmc-uboot` 均在同一
gate-run 内 PASS，随后 16 个 P4 profiles 与 verification matrix 也 PASS。
summary 的 matrix 行为 `spi-nor=FRESH boot=FRESH emmc-linux=FRESH emmc-uboot=FRESH`。

本次使用 QEMU SHA-256
`a178567de9bff7a9edcf22c8fa1dbd6462734946601b2091766f5a69fd6fc523`，并以
`CANGYAO_EMMC_UBOOT_GATE_TIMEOUT=300s` 保证 eMMC lane 有界。此前“full gate
仍未完成”的状态已关闭；结论仍限于 QEMU/U-Boot/Linux 仿真，未新增实体 eMMC
接线、BootROM、掉电/重启持久化、HS200/HS400 或 silicon 结论。

### 2026-09-27 eMMC migration fail 修复与全量复核

新增的 eMMC migration QTest 初次失败于 `sd-card` section footer。无 I/O QMP 探针
也能复现，而 APLIC migration 和普通 SDHCI 控制项通过，故定位为 migration stream
命名冲突。`hw/sd/sd.c` 中 `emmc_extcsd_vmstate` 与 `emmc_rpmb_vmstate` 原先共用
`sd-card/ext_csd_modes-state`；现已将 RPMB 子状态改为唯一的 `sd-card/rpmb-state`。

修复后的构建 SHA-256 为
`082d6fd4dd0b557e849c66207f81d05b74b0592e946e7a147b417e570fb3cd00`。迁移 QTest
连续三次通过，P2 通过；新的完整门禁证据为
`.omo/evidence/cangyao-gates-emmc-migration-20260927/20260927T010359Z-1507366.yZiCTD/`，
15/15 lanes PASS，包含 emmc-linux、emmc-uboot、16/16 P4 profiles 和 matrix。

该项关闭 QEMU eMMC migration fail，不扩展实体 eMMC、BootROM、掉电/重启持久化、
HS200/HS400 或实体板/silicon 结论。
