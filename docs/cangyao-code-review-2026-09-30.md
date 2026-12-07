# Cangyao QEMU 全范围代码审查（2026-09-30）

> 修复状态（2026-09-30）：本报告列出的 R1-R8 已全部修复并完成针对性验证。
> 下文“结论”和问题描述保留为修复前的审计快照，最终验收结果见文末
> “R1-R8 修复验收”。范围仍仅限 QEMU，不包含实体板或 silicon 验证。

## 结论

本轮发布审查不通过：确认 8 项问题，按优先级分为 2 项 P1、5 项 P2、1 项 P3。
当前模型能够继续用于开发测试，但不应仅凭现有门禁 PASS 宣称发布验证全部闭环。
本轮只审查、复现并记录，没有修改实现或测试判定，也没有提交代码。

范围是当前工作区的 Cangyao 机器模型、管理域、相关共享 PCI/SD 改动、测试、
受控后端补丁、门禁和发布证据。不是对未修改的整个上游 QEMU 逐行重审。
采用全范围风险检查、核心路径深查、全量相关脚本语法检查和关键运行验证；
不等于每行人工审计、全分支覆盖或所有 Linux 外设场景本轮重跑。
所有结论限于 QEMU，不要求实体板、BootROM、silicon 或宿主真实设备直通。

本轮证据根目录：`.omo/evidence/cangyao-code-review-20260930/`。

## 问题清单

### R1 / P1：APLIC 在整机复位后保留旧配置和 pending

位置：`hw/intc/riscv_aplic.c:1014`。

`riscv_aplic_class_init()` 注册了 realize 和 VMState，却没有注册复位处理。
Cangyao 的整机复位因此无法将 APLIC 恢复到冷启动状态。这是当前依赖模型的既存问题，
不是声称本轮未提交 diff 新引入了该问题。

本轮用当前二进制启动 `cangyao-rv64,migration-safe=on`，通过 QTest 设置 APLIC-M
源 403，随后执行 QMP `system_reset`。观察到 RESET 事件，并以 GPIO INPUT_EN
已归零确认复位实际发生。APLIC 读回如下：

| 状态 | sourcecfg | target | pending 位 | enable 位 |
| --- | --- | --- | --- | --- |
| 冷启动 | 0 | 0 | 0 | 0 |
| 配置后 | 4 | 7 | 0x80000 | 0x80000 |
| system_reset 后 | 4 | 7 | 0x80000 | 0x80000 |

复现使用 APLIC-M 基址 `0x0d000000`，sourcecfg 偏移 `4 * 403`，target 偏移
`0x3004 + 4 * 402`；写 SETIENUM `0x1edc`、SETIPNUM `0x1cdc` 为 403。
pending/enable 读回字偏移分别为 `0x1c00 + 4 * 12`、`0x1e00 + 4 * 12`。
QEMU 参数含 `-accel qtest -S -bios none -m 256M -display none -audio none`。

影响：同一 QEMU 进程内的重新启动会继承上一轮中断路由和待处理中断，不能保证与
冷启动等价。已证明寄存器残留，未声称已复现 Linux 重启必然卡死。

修复建议：建立 APLIC 的复位生命周期，按模型合同恢复可写配置、源状态和输出；
同时检查 IMSIC 与板级 GPIO 汇聚的复位联动，不能仅清除本例的一个 pending 位。
验收：增加 M/S APLIC 配置、屏蔽、pending 在整机 reset 前后的回归测试；保留
已有跨核和迁移测试，并增加至少一轮客体重启验证。

证据：`aplic-reset-probe.log`。已有 AIA 9 场景通过不包含这个 reset 场景。

### R2 / P1：发布冻结与隔离安装验证尚未形成可重放的交付物

位置：`docs/cangyao-release-validation-2026-09-28.md:34`、`:52`，
`.omo/release-validation-inputs.sha256:2`。

本轮复核此前发布审查的问题仍存在：

- 环境记录中的源码快照 `/tmp/cangyao-release-validation.ijyldu/source` 已不存在；
  所引用的临时后端目录 `/tmp/cangyao-vfs-probe.f5s4Cm` 也不存在。
  源文件散列清单不是可重新构建的源码归档。
- `sha256sum -c .omo/release-validation-inputs.sha256` 返回 1：源码清单 OK，
  `release-validation-environment.txt` FAILED。
- staging 验证只记录版本、生成 DTB、设备帮助列表，没有安装包脱离开发目录后
  的 OpenSBI/U-Boot/Linux 客体启动证据。
- 包目录的 `artifacts.sha256` 只列 summary、DTB、device-help、install 日志，
  不包含安装后的 QEMU 可执行文件及其运行资源。

安装二进制仍存在，且本轮读到的散列为
`a32d75cc56083f6a3b44efcc0c94affc566f0f58973cf5c50bab542dd35c0669`，
与原发布门禁记录一致。因此不是否定历史运行发生过，而是不能据此声称冻结、
独立安装验证与交付物校验都已完成。

修复建议：保存正式源码/补丁与依赖归档及散列；明确冻结环境文件的最终版本，
解释漂移后重新生成校验；把安装包二进制和资源纳入清单；在不可访问开发目录的
环境中从安装产物启动一个代表性客体并验证串口和一种数据路径。
验收不需要实体硬件。

证据：`release-input-check.log`；原发布记录与
`.omo/evidence/cangyao-release-validation-package-20260928.X0rXPC/`。

### R3 / P2：音频门禁将 I/O 失败与本地文件长度组合成传输 PASS

位置：`tests/data/cangyao-vhost-user-snd-init:67`、`:77`；
`scripts/check-cangyao-vhost-user-snd-linux.sh:158`、`:164`；
`scripts/cangyao-guest-datapath.tsv:75`。

客体脚本接受任意包含 `Input/output error` 的 aplay 错误，将其解释为
`backend-null-no-period-event`，随后以 `wc -c /tmp/cangyao-snd.raw` 输出
`CANGYAO_VHOST_USER_SND_BYTES=192000`。宿主检查仅要求出现一次后端 write 和
Output request 日志，没有累计实际消费的字节数或验证内容。

历史发布 PASS 场景的串口日志实际包含：

```text
CANGYAO_VHOST_USER_SND_APLAY_STATUS=1
CANGYAO_VHOST_USER_SND_APLAY_ERROR=aplay: pcm_write:2191: write error: Input/output error
CANGYAO_VHOST_USER_SND_PLAYBACK=backend-null-no-period-event
CANGYAO_VHOST_USER_SND_BYTES=192000
```

影响：只消费少量数据后失败也可能通过；192000 证明的是输入文件长度，不是已完成
的传输长度。受控 null 后端本身可以使用，但当前 `payload_bytes` 声明过强。

修复建议：后端独立累计完成的字节数并校验 payload，错误场景单独标记为受限测试；
若仅证明请求到达，应收窄 token 和矩阵声明。增加截断/中途 EIO 的负向用例。

证据：`sound-existing-evidence.log`，来自原发布门禁
`optional-categories/vhost-user-snd/20260928T031142Z-3949321/positive/serial.log:731`。
本轮未重新启动音频 Linux 场景，结论依据现有真实日志与当前判定代码。

### R4 / P2：SPI 验证没有验证 TX 数据内容

位置：`scripts/cangyao-vhost-user-spi-mock-backend.patch:99`；
`scripts/cangyao-vhost-user-spi-guest.c:94`；
`scripts/check-cangyao-vhost-user-spi-linux.sh:163`。

mock 的 `rdwr()` 从不检查 `req.tx_buf`，无条件生成递增 RX；客体固定打印
`WRITE=a55a`，宿主只匹配该常量、RX=0102 和 `len=2`。因此 TX 在运输中损坏，
但描述符长度和 RX 正常时，这条 WRITE 判定仍会通过。

这不否定已验证的 RX 路径，也不是已经发现 QEMU 实际损坏了 TX；缺陷在验证判据。
当前矩阵使用 READ token，其 RX 声明与 TX 缺口必须分开描述。

修复建议：mock 校验实际接收到的 a55a 并独立输出断言结果，或回送与 TX 相关的
响应；加入更改 TX 内容后必须失败的负向测试。不要仅改变 guest 打印内容。

### R5 / P2：RNG/SCSI 执行脚本没有进入运行期控制文件冻结集合

位置：`scripts/cangyao-gate-controls.sh:125`；
`scripts/check-cangyao-gates.sh:613`。

optional closure 没有包含 `check-cangyao-vhost-user-rng-linux.sh` 和
`check-cangyao-vhost-user-scsi-linux.sh`。顶层 runtime_inputs 补充了两者的
fixture、backend、patch，却没有补充这两个执行脚本；相邻的 snd/gpio/i2c/spi
执行脚本则显式绑定了。

两个脚本虽在 `artifacts.sha256` 中记录了开始时的散列，但该表不是每个 lane
前后执行的 `control_guard` 检查集合。发布运行的 `control-manifest.tsv` 也没有
这两个脚本。producer sidecar 记录运行结束时的 producer 散列，不能代替入口
冻结值与执行前后的一致性检查。

影响：运行期间修改这两个判定脚本不受原定控制文件漂移检查保护。此处是静态合同
缺口，不声称历史结果遭到修改。

修复建议：补齐两者的冻结集合，并让声明为 lane producer 的执行脚本自动进入
控制集合，避免多份手工清单遗漏。验收应使用隔离 fixture 模拟执行前/执行中
producer 漂移并确认 gate 失败，不要修改实际工作区脚本做负向测试。

### R6 / P2：DTS parity 默认命令必然失败

位置：`scripts/check-cangyao-dts-parity.py:495`；
`hw/riscv/cangyao_rv64.c:2269`。

默认 machine 是 alias `cangyao-rv64`，已指向固定 11 核的 1.2；脚本默认
`--smp 8`。直接运行返回 1：

```text
QEMU did not produce a DTB:
qemu-system-riscv64: Invalid SMP CPUs 8. The min CPUs supported by machine 'cangyao-rv64-1.2' is 11
```

相同命令加 `--smp 11` 返回 0，QEMU/Linux 各 160 节点，比较 159 节点，8 项
差异全部由 4 条已审例外覆盖。顶层 P4 已显式传 11，因此这是独立入口默认值错误，
不是声称当前 P4 主流程失败。

修复建议：不指定 SMP 时采用机器默认值，或根据明确版本设置默认值；保持用户
显式参数能力。验收覆盖默认 alias 与显式 1.0/1.1/1.2 的适用参数。

证据：`dts-parity-default.log`、`dts-parity-11.log`。

### R7 / P2：Cangyao 整套 qtest 仍使用不够的通用超时

位置：`tests/qtest/meson.build:1`、`:484`；
`tests/qtest/cangyao-rv64-test.c:5176`。

Cangyao 不在 slow_qtests 中，因此默认预算为 60 秒。套件包含逐模型启动的
137 个 SPI-NOR 检查和其它 admission 检查。本机把预算翻倍到 120 秒，仍在
80/98 项后被杀；同一构建放宽为 600 秒后 215.33 秒正常完成。

影响：常规 Meson 入口在本审查环境无法跑完，制造超时失败；不是设备模型在该处
卡死。实际耗时会随宿主和负载变化，215 秒不是所有机器的固定耗时。

修复建议：将该测试纳入合理的 slow_qtests 预算，或拆分长尾目录 sweep 与快速
功能回归。常规验收可以每种类别选代表模型，完整目录检查另列慢测。
验收使用正常 Meson 入口而非只靠调用者设置较大的 multiplier。

证据：`qtest-timeout-120s.log`、`qtest-complete-600s.log`。

### R8 / P3：ShellCheck 指令注释格式错误

位置：`scripts/generate-cangyao-pci-id-matrix.sh:76`。

`# shellcheck disable=SC2086 -- args is ...` 的尾部解释被当作指令解析，
`shellcheck -S error` 返回 SC1073、SC1072。Shell 本身能解析该文件，
但静态检查被阻断。将解释放到单独的普通注释行即可。

证据：`shellcheck.log`。本轮未修改该行。

## 本轮运行验证

| 检查 | 结果 |
| --- | --- |
| ninja 构建 QEMU 和 cangyao-rv64-test | 返回 0 |
| Cangyao qtest，120 秒预算 | 超时，80/98 项完成 |
| 同套件，600 秒预算 | 返回 0，215.33 秒，97 PASS、1 SKIP |
| check-cangyao-aia.sh | 9/9 PASS，补做 M/S IMSIC migration 跳过项 |
| APLIC system_reset 最小探针 | 复现 R1 |
| DTS parity 默认 / --smp 11 | 分别 FAIL / PASS |
| 59 个 shell/guest-init 文件 bash -n | PASS |
| 7 个 guest/host C probe，宿主 cc -fsyntax-only -Wall -Wextra | PASS，仅语法检查 |
| 5 个相关 Python 文件 AST 解析 | PASS，仅语法检查 |
| ShellCheck error 级检查 | R8 两条诊断 |
| git diff --check，hw/include/target/scripts/tests | PASS |
| 原发布 inputs 散列检查 | R2 环境文件 FAILED |

主要命令：

```sh
ninja -C build -j2 qemu-system-riscv64 tests/qtest/cangyao-rv64-test
meson test -C build --no-rebuild --print-errorlogs --timeout-multiplier 10 qemu:qtest-riscv64/cangyao-rv64-test
CANGYAO_AIA_EVIDENCE_DIR="$PWD/.omo/evidence/cangyao-code-review-20260930/aia" scripts/check-cangyao-aia.sh
python3 scripts/check-cangyao-dts-parity.py
python3 scripts/check-cangyao-dts-parity.py --smp 11
shellcheck -S error -f gcc scripts/*cangyao*.sh tests/data/cangyao*-init
sha256sum -c .omo/release-validation-inputs.sha256
```

曾直接运行 qtest 而未提供矩阵环境变量，导致 SPI 用例前置断言失败。
该次调用不作为产品缺陷；上表正式结果使用 Meson 正确提供的环境。

本轮 QEMU 散列：
`082d6fd4dd0b557e849c66207f81d05b74b0592e946e7a147b417e570fb3cd00`。
它与历史发布 staging 二进制不同，本轮结果不能冒充原发布包的重新验证。
核心输入散列记录于 `review-inputs.sha256`。

## 覆盖与剩余边界

- 范围索引 `scope-files.txt` 收集了 109 个 Cangyao 相关文件及当前共享代码改动；
  另检查 APLIC/GPIO/IMSIC 和 CPU 定义等依赖上下文。索引不是逐行审计完成清单。
- 核心审查包括机器接线和 FDT、管理核生命周期、PCIe DPC 的 config/DMA/INTx
  containment 与迁移、SD/eMMC 分区边界及 RPMB、门禁 token 和 provenance。
  这些领域未列问题不代表已证明没有任何缺陷。
- 旧版机器默认设备变化曾被列为疑点，但当前 diff 同时引入机器版本定义，缺少
  可比较的已发布 1.0 基线，故不将“已破坏旧 ABI”作为确认发现。
- GPIO 汇聚、IMSIC 的复位联动需要随 R1 补充验证；没有把未隔离的疑点重复计数。
- 本轮没有重新跑数十分钟的完整 Linux/后端发布门禁，也没有做 fuzz、ASan/UBSan
  全路径测试。现有 Linux 日志的静态复核与本轮实际运行已在各项中区分。
- 调试进程已退出，没有接入宿主真实设备，没有创建需要清理的源代码探针或 core 文件。
  本轮保存的 Meson 日志副本已删除其 inherited-environment 行；原始构建日志可能
  含环境变量，不能未经检查直接打包公开。
- `omo:review-work` 用于审查门禁；`omo:debugging` 用于隔离并复现 reset 问题。
  它们没有引入实现修改。调试日志的既有内容保留，本轮结果追加记录。

## 建议处理顺序

1. 修复 R1 并锁定 reset 回归；复核 GPIO/IMSIC 联动。
2. 修复 R3/R4 数据路径判据和 R5 控制文件集合，补相应负向测试。
3. 修复 R6/R7/R8 验证入口问题。
4. 使用修复后冻结的源码重新构建，执行代表性门禁并完成 R2 的独立安装包验证。

## R1-R8 修复验收

| 项目 | 修复结果 | 验收证据 |
| --- | --- | --- |
| R1 APLIC reset | 新增 APLIC 复位处理，清除域配置、MSI 配置、源配置、pending/enable、target 和 hart 投递状态；保留当前输入电平，wired 输出复位为低。回归同时覆盖 M/S 域。 | 修复前 `r1-red.log` 稳定复现残留；修复后 `p1_controller_system_reset` PASS。 |
| R2 发布冻结/隔离包 | 新增 `create-cangyao-release-bundle.sh`，保存排序后的源码归档、安装运行时归档、逐文件散列、编译器/子模块/工作区记录，并从隔离临时目录用安装后的 QEMU 启动 bare-metal AIA guest。 | `.omo/evidence/cangyao-release-bundle-20260930-final/`：归档校验、guest boot、跨 hart APLIC/IMSIC 数据路径和 DTB 生成均 PASS。 |
| R3 sound 判据 | 将 192000 明确改为 submitted bytes；门禁从后端已完成 Output request 累计实际字节数，矩阵只接受正数完成量。 | Linux guest/backend 实测完成 95984 字节；零完成请求负向控制被拒绝。 |
| R4 SPI TX | mock 后端读取真实 TX buffer 并记录内容；宿主门禁要求后端观察到 `tx=a55a`，不再依赖 guest 自报 WRITE。 | Rust 单测 9/9、release 构建 PASS；Linux guest 实测 TX `a55a`、RX `0102`；错误 TX 负向匹配被拒绝。 |
| R5 RNG/SCSI 冻结 | 两个 producer 脚本均加入 optional control closure、runtime preflight 和运行清单。 | gate-control 自测 PASS；matrix structure 368/368 一致。 |
| R6 DTS 默认 SMP | 未显式传 `--smp` 时使用 machine 默认 CPU 数；仍保留显式覆盖。 | 默认 alias 与显式 `--smp 11` 均 PASS，160/160 节点、159 节点参与比较。 |
| R7 qtest 超时 | 将 `cangyao-rv64-test` 纳入 slow qtest，默认预算 360 秒。 | 正常 Meson suite 入口完成 97 个 Cangyao 子测试，用时 219.04 秒；整个 riscv64 qtest suite 13 PASS、1 SKIP。 |
| R8 ShellCheck | 将解释与 `shellcheck disable=SC2086` 指令拆为两行。 | `shellcheck -S error` PASS。 |

本轮集中证据位于 `.omo/evidence/cangyao-eight-fixes-20260930/`。发布包的
固定结果和散列另见 `docs/cangyao-release-validation-2026-09-30.md`。Rust 工具链
没有安装 `rustfmt` 或 Miri 组件，因此该外部受控后端没有得到格式化或 Miri 复核；其编译、单测和
真实 Linux guest 运行验证均已完成。该限制不扩展为任何板级结论。

无需为完成这些事项增加几百种外设模型，也无需实体板验证。
