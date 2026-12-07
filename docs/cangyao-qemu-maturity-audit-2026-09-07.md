# 苍曜 QEMU 成熟度审核（2026-09-07）

开始于2026-09-07，2026-09-08收尾；文件名保留审核开始日期。

本文件审核当前实现、验证证据及交付缺口，不修改外设实现。优先级使用“高/中/后续”，避免与项目阶段 P0–P5 混淆。

## 2026-09-22 eMMC 进度与交接

原生 SDHCI0 eMMC 用户区读写、启动分区读取、重启持久化及 PCI 回归已有
主代理独立通过记录。RPMB 认证正负控、U-Boot 从 eMMC 加载 Linux 在同日完成
主代理独立复跑：`bash scripts/check-cangyao-emmc-uboot.sh` 退出 0，证据目录
`.omo/evidence/cangyao-emmc-deep/uboot/20260922T115820Z-1641216.cFUSqY/`
（RPMB 正负控、计数保持、两次 ext4load、Linux 文件哈希、READY、无 FAIL、
三份 manifest 复核通过）。不包含 ROM 从 eMMC 加载固件、root-on-eMMC、
ARM 交叉编译回归或实板验证，亦不关闭 F4。
具体源码、证据、复现命令和后续优先级见
[OpenCode 交接文档](cangyao-opencode-handoff-2026-09-22.md)与
[eMMC 验证记录](cangyao-emmc-verification.md)。

## 2026-09-16 F4生命周期修复与复核

Luna high完成P4脚本修复，主代理独立复核和重跑。修复范围是host验收脚本，
不是QEMU外设或APLIC模型：

- helper不再通过命令替换启动，保持为主脚本的直接子进程；无法回收和异常
  退出会使cleanup失败，不再把`wait=127`当成成功清理。
- 资源`stat`使用明确分隔符，保留`regular file`完整类型，mode正确记录为600。
- journal写入前检查文件与打开FD的身份一致，拒绝末级软链接和inode替换；
  finalize先fsync并关闭本脚本FD，再计算哈希，记录接口拒绝finalize后追加。
  这不等于防止同一用户重新打开文件，也不代表所有资源已纳入F4合同。

验收证据位于`.omo/evidence/cangyao-f4-resume-20260916/`：

- `independent-qa/root-replay4.log`：直接子进程回收、exit7负控、完整类型/mode、
  同目标软链接/inode替换拒绝、finalize关闭FD和拒绝追加、cleanup失败传播、
  原失败码保留均通过。此前三次夹具试跑存在提取/初始化问题，不计通过。
- 主代理真实vhost运行`root-vhost/runs/20260916T105807Z-622145.gcuAEP/`退出0，
  guest roundtrip及IRQ增量517通过，串口回包42字节；cleanup记录
  `removed:helper_status=0`，原退出码/cleanup码均为0。全部本地manifest哈希
  独立复核通过，helper进程和profile介质目录均已消失。
- Luna真实9p及vhost代表运行均通过，见`lifecycle/representative/`。
- 主代理quick门禁通过，见`root-quick.log`；profile合同、自测、Bash语法、
  ShellCheck及`git diff --check`通过。脚本冻结SHA256：
  `e0d172bb662671a28045806b2aead9f650941343e323fff3c5b3d9296a5dae16`。

更正上一节“合同实现已完成”的表述：上一轮full2仅证明13项功能门禁通过，
不能证明F4完整交付。新全局合同草稿因通配路径代替精确预绑定、清单哈希漏验
等问题未通过主代理审核，已撤回本轮新增代码；不存在已验收的全局
`final-manifest.tsv`实现。本轮没有重跑完整full gate，也没有实板验证。

F4继续保持未完成，下一步依次处理：

1. gate启动前独占分配20个producer的精确路径/身份，并由producer原样绑定。
2. 将剩余host临时介质和P3生命周期纳入资源记录，清理失败完整传播。
3. 修复legacy claim的非owner诊断命名，并验证19-log输入集合和唯一owner；
   当前矩阵实际接收18份日志，不应把guest init/late重复探针误算成跨owner重复。
4. 最终resource record、sidecar、全局manifest按无环顺序发布，补全篡改负控，
   最后冻结源码重跑full gate。历史日志不得重写为新合同证据。

全局合同与独立QA子任务遇到Luna用量限制；主代理接手验收收尾，未把中断任务
计为通过。详细审核记录：`root-review.md`。

## 2026-09-15 F4资源与最终provenance合同推进

Luna high实现，主代理审核并运行真实QEMU。P4脚本现在在producer启动前，
通过继承的run-directory FD打开`O_APPEND`资源journal，并逐条`fsync`；profile
介质继续使用固定dev/inode/type/mode和持有的dirfd。vhost-user-blk由父进程
prebind UNIX listener，再以继承FD(`--fd`)启动helper；journal记录listener
FD/flags/socket身份、helper PID和run身份。

退出时先停止QEMU和helper，记录cleanup前后状态，再生成并fsync
`resource-final-record.tsv`、`.provenance` sidecar、`resource-manifest.tsv`及
其sha256文件。manifest覆盖run目录内已生成的证据文件；sidecar绑定record、
journal、boot log及退出码。清理失败会保留原失败码或将原成功转为失败。

真实验收：

- 9p profile通过：`.omo/evidence/cangyao-f4-contract/9p/20260915T124646Z-414475.pBfhjX/`。
  manifest sha256核验通过，journal包含dirfd、生命周期和cleanup前后身份。
- vhost-user-blk通过：`.omo/evidence/cangyao-f4-contract/vhost2/20260915T125029Z-418110.KRJqL1/`。
  journal的`listener_bound`记录listener FD=3、flags、socket dev/inode/type/mode
  及helper PID；guest roundtrip/IRQ517和最终manifest通过。
- 首次vhost尝试因metadata转义字符而拒绝启动，未计为通过；修复为真实TSV后重跑通过。
  `bash -n`、ShellCheck、`git diff --check`通过。

以上是局部资源记录实现和代表profile功能证据，不是完整F4合同。后续复核发现
helper回收与字段错误，已于2026-09-16修复，见前节。Todo 9/F4整体仍未勾选；
须先完成全局合同和负控，再运行fresh full gate。全部结果仅为QEMU验证，不代表实板。

## 2026-09-15 virtio-serial 两阶段握手修复

Luna high编码，主代理审核并独立运行真实QEMU。修复的是Linux启动后guest
探针与host测试脚本的握手竞态，不是APLIC、中断控制器或vhost设备模型。

主代理使用同一份测试initrd，SHA256为
`5c440d7f61709595c62b966d6a0ca070012aee32936012d20a3fc826cc5ebea2`，
只切换host发送时机：旧方式在首轮回复后立即发第二份21字节，内核统计
`bytes_received: 42`，关闭端口后`bytes_discarded: 21`，第二轮读超时；
等待每轮端口打开就绪后发送，则关闭后`bytes_discarded: 0`，两轮均完成，
host收到完整42字节。首轮关闭前的3秒延迟仅存在于复现夹具，生产代码没有
增加此延迟、自动重试或放宽QEMU超时。该实验确认了关闭丢弃机制；历史失败
日志本身未采集丢弃计数，不能声称从旧日志直接读到了这一内核状态。

实现改动：

- Buildroot `board/cangyao/rootfs-overlay/usr/bin/cangyao-guest-check`
  在打开FD3后输出`CANGYAO_GUEST_IO_VSERIAL_READY_PHASE=init|late`。
- `scripts/check-cangyao-p4.sh`用有界状态循环分别等待两阶段就绪，第二阶段
  同时检查首轮回复已到达；所有profile均检查feeder退出状态和两份精确回复。
  QEMU退出后通知feeder停止，缺少就绪不能被报告为成功。
- 执行`make O=build/cangyao-p4 -j$(nproc)`重建实际Buildroot镜像。
  overlay、target及initrd内探针SHA256一致：
  `93669d6f48bfa60f89f02cf407df3c138dfdf3888e8622019dd4723ba030bdd1`。
  新镜像SHA256：`ce591a0784ede6cf656e4dab39e8e3771ee37ba44dd15ae2d1b2ddc42a1817c6`。
  host与guest探针须配套更新，旧探针没有就绪标记，会被明确拒绝。

独立验收证据根目录：`.omo/evidence/cangyao-vserial-handshake/`。

- 同镜像机制对照：`parent-red/20260915T111612Z-378004/`复现丢弃与超时；
  `parent-ready/20260915T111619Z-378202/`完成两轮。两份断言脚本均按各自
  预期退出0；red的0表示成功复现缺陷，不表示旧握手正确。
- 三路并行完整P4通过，均有init/late就绪、两份21字节回复和正IRQ增量：
  `parent-p4-long-path-parallel-retest/`下vhost（517）、9p（20）、键盘（8）。
  三份boot日志provenance哈希、实际42字节内容、profile介质清理均独立核验。
- 默认P4基线通过：`parent-baseline/20260915T112105Z-401870.kONzQr/`，
  两轮探针完成并进入Buildroot，按原150秒QEMU预算结束后脚本退出0。
- 缺少就绪负控：`parent-missing-ready/20260915T111914Z-387211.JAaciV/`。
  使用旧镜像，guest运行至UFS后没有串口就绪；45秒测试预算结束后退出1，
  明确报告握手未完成，host捕获0字节，没有成熟度PASS。
- quick五项通过：`.omo/evidence/cangyao-gates/20260915T111925Z-388498.dJ9gia/`。
  Bash/Sh语法、ShellCheck与`git diff --check`通过；源码/镜像冻结哈希记录在
  `reviewed-inputs.sha256`。早期无效复现夹具日志保留，不计为通过证据。

本轮不增加外设类别，不重跑全部可选型号矩阵；F4资源journal、预绑定listener
及最终provenance合同仍未完成。全部结果仅为QEMU验证，没有实板结论。

## 2026-09-15 Profile资源归属与清理记录

Luna high编码、主代理独立审核和实测。P4非baseline profile介质现在分配在
本次`p4_run_dir`下的独占0700子目录，固定规范路径、dev/inode、类型与权限。
清理时拒绝路径/符号链接/身份替换，不递归删除替代对象；清理失败使原成功
命令退出非零，原失败码保留。QEMU停止状态不明时保留其介质并报错。
vhost与输入QMP socket通过保持打开的目录FD的短`/proc/<pid>/fd/<fd>/...`
路径访问，实际socket仍在私有目录内，避免长证据路径超过Unix socket上限。

`profile-media-lifecycle.tsv`追加记录分配、helper启动、删除前剩余直接子项的
身份和删除后结果，包括helper回收状态。本轮没有实现完整继承FD资源journal，
也没有将QEMU已自行移除的socket等全部生命周期纳入记录；vhost仍使用`-s`
而不是计划要求的预先绑定listener FD。不能据此标记Todo 9或F4整体完成。

独立证据位于`.omo/evidence/cangyao-profile-resources/`：

- 长路径9p、USB键盘通过，数据往返/事件及正IRQ增量分别为20、8；成功的
  vhost独立重跑完成两轮相同roundtrip SHA256及IRQ增量517，退出0。
  9p、键盘目录位于`long-evidence-directory-for-unix-socket-regression/parent-positive/`；
  vhost成功目录为`vhost-isolated/20260914T230130Z-275066.ny9DZm/`。
  三条路径均核验cleanup_pre/post、实际目录移除及boot日志provenance哈希。
- `replacement-summary.tsv`的symlink/inode两条负控退出1，替代目录及链接
  指向的victim均保留，清理记录拒绝原因；测试故意保留的替代对象与原目录
  快照仅位于各自隔离fixture内，未触碰工作区外数据。
- `term.PvLS4r/summary.tsv`：分配介质并启动QEMU/helper后发送TERM，退出143，
  QEMU/helper均停止，profile介质清理完成；失败码未被清理成功覆盖。
- quick门禁5项PASS，证据为`quick/20260914T230512Z-278838.Sz30PZ/`。
  Bash语法、ShellCheck和冻结源码哈希核验通过。

### 首次发现：并行回归中第二轮virtio-serial未完成

以下保留首次调查结论；后续确定性复现与修复验收见本文顶部“两阶段握手修复”。

首次三路并行回归的vhost命令360秒超时，不能计为通过；保留`vhost.log`
和`parent-positive/vhost/20260914T105459Z-198308.85Dw1D/`原始证据。
该日志首轮vhost往返和全部guest探针已通过，第二轮停在UFS成功之后；紧随
其后的探针是VSERIAL。失败host RX文件仅21字节，通过的同代码独立重跑为
42字节。因此已定位到第二轮串口往返未完成，不应描述为vhost连接失败。

候选机制尚需确定性复现：host收到首轮21字节后立即发送第二份payload，而
guest首轮回复后关闭端口；Linux virtio_console关闭端口时会丢弃未读数据。
失败记录首轮RX在启动约35秒时已到达，不支持120秒feeder先超时的解释。
当前没有控制变量toggle证据，不能将该竞态或并行负载认定为已确认根因。
后续应复现关闭窗口并验证按guest端口就绪握手的修复，不能加自动重试掩盖。

本轮未跑full型号矩阵，成熟度数字不变，全部证据限于QEMU，不代表实板。

## 2026-09-14 运行目录交付接口

Luna high实现、主代理独立验收：统一入口支持`CANGYAO_GATE_RUN_DIR_FILE`。
不设置时无指针文件副作用；设置时要求规范绝对新路径及已存在、非符号链接
父目录，空值拒绝。运行输入预检和控制清单创建成功后、首个producer前，
通过同目录临时文件及`ln -T`无覆盖原子发布mode 0600的一行证据目录路径。
后续每个gate前后核验路径、类型、权限、内容SHA256及发布前固定的dev/inode；
同内容替换成另一inode也会终止本轮。普通测试失败仍保留指针供诊断使用。

私有run目录内的`run-dir-pointer-record.tsv`记录指针身份、预期字节、
SHA256、run目录及控制清单哈希；`run-dir-pointer-drift.log`记录漂移原因。
这些是目录发现和本地核验记录，不是通过证明、认证签名或完整F4最终sidecar，
也未承诺断电持久性或防御同UID攻击。

独立验收：

- 真实`--quick --no-build`的5项全部通过，指针0600、证据目录0700，
  record中的指针/清单哈希及dev/inode均与实物一致。入口文件：
  `.omo/evidence/cangyao-run-dir/real/current-run`；本次证据目录：
  `.omo/evidence/cangyao-run-dir/real/runs/20260913T225824Z-153933.gqCehL/`
  （目录名使用UTC，执行本地日期为9月14日）。
- 15个独立隔离入口案例通过：正常、未设置、已有文件、悬空链接、已有目录、
  父目录链接、发布瞬间插入文件/目录/链接、内容变更、删除、权限变更、
  链接替换、同内容inode替换、普通gate失败。碰撞对象原样保留，临时名字
  无残留，漂移后后续producer未执行。证据：
  `.omo/evidence/cangyao-run-dir/integration.Cj0Bqs/summary.tsv`。
- 空值退出2；缺失运行输入时未发布指针；Bash语法、ShellCheck、help及冻结
  源码哈希核验通过，记录保存在`.omo/evidence/cangyao-run-dir/`。

未重跑guest或full型号矩阵，统计数字不变；F4的资源journal、最终
resource-record/final-sidecar/final-manifest合同仍未完成。全部结果为QEMU-only。

## 2026-09-13 三类扩展能力推进

按用户要求，内存气球、共享内存通信、vsock各选一个代表模型推进。
`virtio-balloon-pci`已完成Linux绑定、64 MiB回收及恢复，QMP actual值分别
达到4227858432和4294967296；无设备负例要求DeviceNotActive。
`ivshmem-plain`已完成Linux用户态BAR2映射及主机/guest挑战响应，损坏挑战和
缺失设备两条负例均通过且后备文件保持不变。主代理独立执行并核验输入和日志
哈希，证据见`docs/cangyao-three-category-verification.md`。

vsock也已完成独立端到端验收：Linux CID 3通过AF_VSOCK向host CID 2发送请求，
主机验证请求后返回响应，guest核验响应；缺失主机监听端时驱动和socket创建
正常、connect失败。专用内核配合无需特权的vhost-device-vsock用户态后端，
通过`CONFIGURE_MEM_SLOTS`能力补丁解决其默认8槽与Cangyao 15个映射的冲突。
三类专项均已通过，复现入口和证据汇总见上述三类验证文档。本节不将33类基础
清单、43条主矩阵数据路径或250条型号库存当作本次三类验收的分母。
上述独立专项尚未接入主P4矩阵，均为QEMU结果，不是实体板验证。

同日将三类专项接入统一门禁：`--full`自动启用，其他档位可用
`--with-optional-categories`开启，分别产生linux-balloon、linux-ivshmem、
linux-vsock摘要项。固定版本的`--quick --no-build --with-optional-categories`
实测8项PASS、exit 0；故意缺失balloon内核和vsock后端的负控使两项FAIL，
ivshmem及后续检查仍执行，总退出码1。证据与输入/日志哈希核验记录见
`docs/cangyao-three-category-verification.md`。本轮未重跑完整型号门禁；
统一入口接入不等于主P4矩阵条目晋级。

### 同日：统一门禁控制输入漂移保护

Luna high实现、主代理独立复核：构建结束后、producer执行前生成独占的
mode 0400控制清单；父shell保存清单和检查助手的SHA256，每个`run_gate`
前后重新核验。控制文件改动/删除、清单篡改/符号链接替换、QEMU二进制
变化都会终止本轮，诊断保存到`control-drift.log`。主流程整体解析后才执行，
避免运行中修改runner造成Bash增量读取语法错误。统一入口拒绝外部matrix
输入覆盖；普通测试失败仍继续收集结果，控制输入漂移则立即终止。

独立真实`--quick --no-build`通过5项，36个控制文件及QEMU哈希的10次
前后检查全部通过；证据：
`.omo/evidence/cangyao-control-guard/quick/20260913T120116Z-26569.KzCiAm/`。
独立复制runner的8个入口级案例通过：正常、控制文件改动、删除、runner
改动、检查助手被替换成exit 0、清单篡改、清单符号链接、QEMU改动。
7个负例均退出2且后续producer未执行，证据：
`.omo/evidence/cangyao-control-guard/integration.13ywU9/summary.tsv`。
helper自测、Bash语法、ShellCheck、help和非法选项/覆盖拒绝检查均通过。

边界：这是检查点之间的本地漂移检测，不是同UID对抗认证，也不能检测
两次检查之间修改后恢复的输入。启用三类专项时额外登记10个控制文件；
本轮真实quick未启动这三类guest，沿用上节已有专项证据，不宣称重新验收。
尚未将QTest/helper二进制、全部固件/内核/DTS运行输入统一绑定，也未完成
资源journal、最终resource-record/final-sidecar和final-manifest；F4仍未完成。
型号库存和主矩阵晋级数字不变，全部结果仅针对QEMU，不代表实板验证。

### 同日：按档位绑定实际运行输入

继续由Luna high编码、主代理独立验收。统一入口现在将实际消费的运行文件
追加到同一固定清单：所有档位包含QTest二进制和DTS同步的四个源码；P3档位
包含所选QTest、ivshmem-server和vhost-user-blk；Linux档位包含OpenSBI、
U-Boot、Image、initrd、DTB及所选DTS/DTSI；三类专项包含各自实际内核、
init/probe覆盖输入和vsock后端。启动参数显式传递已登记的路径。
要求规范绝对路径、非符号链接；缺失文件或不可执行的二进制在producer前
退出2，运行中内容变化或删除由前后哈希检查拒绝。plain quick不要求Linux
启动镜像，optional quick不误绑定被类别内核覆盖的baseline Image。

独立证据：

- 真实quick：5项PASS，故意指定不存在的baseline Image仍通过；41个
  控制/运行文件被绑定，另有QEMU哈希。
  `.omo/evidence/cangyao-runtime-binding/quick/20260913T121022Z-58138.O2Yq21/`
- 真实`--quick --no-build --with-optional-categories`：8项PASS，三类全部
  重跑正/负例；57个控制/运行文件的16次前后检查通过，48条专项产物/日志
  SHA256核验通过。
  `.omo/evidence/cangyao-runtime-binding/optional/20260913T121040Z-70966.Tfb7T9/`
- 15个隔离入口案例全部通过，包含QTest改动/删除、Linux DTS、U-Boot DTSI、
  专项内核和vsock后端变更；另有3个跨档位负控验证representative内核、full
  vhost helper和no-boot P3 QTest覆盖路径，均在首个producer后退出2。
  `.omo/evidence/cangyao-runtime-binding/integration.JIvEwc/summary.tsv`
  和`.omo/evidence/cangyao-runtime-binding/tiers.yQCNcp/summary.tsv`
- 缺失vsock后端在任何producer启动前拒绝；Bash语法、ShellCheck、helper
  自测及help通过。复核脚本与冻结源码哈希保存在
  `.omo/evidence/cangyao-runtime-binding/`。

本节更新上节“尚未绑定运行文件”的状态，但仍不等于F4整体完成：尚缺完整
工具链/动态生成产物闭包、producer资源journal、最终resource-record与
final-sidecar、final-manifest的完整绑定及对抗测试。没有重跑full型号矩阵，
跨档位负控不是对应档位全流程通过证据。统计数字不变，仍仅为QEMU验证。

## 2026-09-12 目标计划推进状态

本轮按“每类选择一个代表模型”的范围继续推进，未将250条optional记录误报为
250个独立硬件。当前QEMU手工QA的五条代表路径均通过：storage/scsi-pci、
network/igb (pci=nomsi)、input/usb-keyboard、external/vhost-user-blk和
external/9p；每条均有guest payload/event与正IRQ增量。对应证据为
`.omo/evidence/cangyao-plan-f3/final-f3-manual-qa.md`及其同目录日志。

同时执行了五条负控：storage媒体、network netdev、input feeder、vhost helper和
9p export均在禁用后失败且不产生成功claim。过程中发现并修复了
`scripts/check-cangyao-p4.sh`的`scsi-media`选择器缺陷：此前该禁用项仍会启动
介质并错误通过；修复后正确退出1。原始错误通过日志保留在
`.omo/evidence/cangyao-plan-f3/storage_scsi_media_disabled.log`，修复后的证据为
`storage_scsi_media_disabled_retry.log`。

F1结构审计通过，保持368条catalog记录、31/273/54/10状态分布、43条guest
datapath登记和250条optional backlog；证据为
`.omo/evidence/cangyao-plan-f3/final-f1-plan-compliance.md`。上述结果均为
QEMU-only，不代表实体板或硅片验证。

2026-09-12补充了`pvpanic-pci`的Linux guest路径验证。独立构建的内核启用
`CONFIG_PVPANIC=y`和`CONFIG_PVPANIC_PCI=y`，正例确认驱动绑定、能力值7、真实
PID1 panic以及QMP `GUEST_PANICKED`；负例通过Linux sysfs将events设为0后仍
触发真实kernel panic且没有QMP通知。证据：
`.omo/evidence/cangyao-pvpanic/linux-runs-review3/20260912T044314Z-2127713/`。
该路径使用独立Linux镜像和专用脚本，尚未接入43条主矩阵兑付，因此不修改
当前统计数字。

同日补强pvpanic专项验收脚本：等待Linux panic结束标记及随后成功的QMP
query-status响应再判定通知；分别检查gzip/cpio退出状态，并清理、回收
QEMU和通信子进程。Luna high实现，主代理独立复测真实正/负例通过；gzip失败、
同ID的QMP错误响应及非法timeout均正确拒绝，SIGTERM退出后无残留测试进程。
新证据位于`.omo/evidence/cangyao-pvpanic/hardening/`，详细边界见
`docs/cangyao-pvpanic-verification.md`。本轮未重新运行完整型号门禁。

随后以`CANGYAO_P4_TIMEOUT=360s`执行新鲜`--full --no-build` gate，dts-sync、
P2、P5、AIA、P3、Linux BSP、DTB兼容、16个profile和matrix全部PASS；matrix
在同一run目录完成`177/177` token兑付。完整摘要和20行producer manifest位于
`.omo/evidence/cangyao-plan-full-rerun/20260912T002827Z-2017426.nxYaKQ/`。
首次150秒预算的`storage-scsi-device-normal`超时日志保留在旧run目录，不能
覆盖这次360秒预算下的成功结果。独立32项matrix负控、16/16 profile身份校验
和profile self-test也通过；F4更强的resource-record/final-sidecar合同尚未
由当前gate生成，故不将其写成已完成。

## 修复复核（截至2026-09-11）

### 2026-09-11：APLIC pending状态迁移及目的端恢复

新增`p1_aplic_pending_migration`，经P1接入P2及默认门禁。使用
`migration-safe=on`，从当前机器别名迁移至`cangyao-rv64-1.2`。
迁移前将UART0 source 156委托给S域，设置hart 1/EIID 7路由并触发pending；
迁移后断言sourcecfg、target、enable和S域pending保留，M域没有同源pending。
目的端屏蔽源不丢pending，拉低UART并清除后pending归零，再次使能及触发可重新置位。

定向测试及连续5次重复均通过；`scripts/check-cangyao-gates.sh --quick` exit 0，
P2日志实际包含本测试PASS，DTS/P5/profile静态合同/矩阵结构亦通过。
证据：`.omo/evidence/cangyao-gates/20260911T103239Z-1841914.oYD4jF/`，
重复测试保存在`aplic-migration-repeat.log`。

边界：CPU保持暂停，domain IE未开启，未验证IMSIC已接收的EIP迁移、
迁移后CPU陷入或运行中改变委托。本项仅为APLIC设备状态恢复证据，
不将A6整体迁移能力、长稳或实板验证标为完成；本轮未修改中断模型。

### 2026-09-11：S域委托、实际S模式陷入与claim

在同一裸机AIA探针中增加SUPERVISOR构建：M域将UART0 source 156委托给
child 0，SMSICFGADDR/H按板级S域IMSIC基址及每hart 0x8000间距配置。
接收hart 1配置PMP和mideleg后执行mret进入S模式；处理程序断言sstatus.SPP=1、
scause为S外部中断9、STOPEI返回ID 7，并验证claim后TOPEI/EIP/SEIP清零。
源屏蔽、IMSIC EIE屏蔽及非目标hart无EIP的检查沿用M域测试。

`scripts/check-cangyao-aia.sh`现在运行7个场景：M/S两条正常路径和5条负控。
S域负控包括错投hart 0、保持源屏蔽和委托不存在的child 1，均须READY后无PASS、
timeout exit 124；M/S正常场景均须专属PASS标记及guest finisher exit 0。
最终专项exit 0：`.omo/evidence/cangyao-aia/20260911T103016Z-rHfZXt/`，
7/7通过，摘要全部核验通过，S域正常ELF另连续运行5次均通过。
快速集成门禁exit 0：`.omo/evidence/cangyao-gates/20260911T103017Z-1839766.7iAukt/`，
DTS、P2、P5、profile静态合同及矩阵结构通过；本轮未重跑Linux及完整型号矩阵。

本节补齐下文历史记录中的“S域端到端未验证”项；仍不覆盖全部hart/guest文件、
运行中改变委托、迁移和长稳，不宣称整个A6或实板成熟度完成。未修改APLIC/IMSIC模型。

### 2026-09-11：M域APLIC→IMSIC→hart端到端回归

新增`tests/tcg/riscv64/cangyao-aia.S`及`scripts/check-cangyao-aia.sh`：
使用RV64交叉GCC生成裸机ELF，从板级RAM基址`0x90000000`启动TCG。
hart 0配置UART0 source 156，通过M域APLIC发送EIID 7到hart 1。
探针检查APLIC源屏蔽时pending保留、hart 1的IMSIC EIP置位但EIE屏蔽时MEIP不置位、
hart 0没有错误接收该EIP；随后使能EIE/MIE并实际进入hart 1的M外部中断处理程序，
验证mcause、MTOPEI返回值以及claim之后TOPEI/EIP/MEIP均清零。

正常场景须输出`CANGYAO_AIA_HART1_CLAIM7_CLEAR_PASS`并由guest finisher以0退出。
错投hart 0、保持APLIC源屏蔽两个负控须先输出READY，之后无PASS且由timeout以124结束，
不能将未启动或提前异常退出算作负控通过。
专项验收exit 0：`.omo/evidence/cangyao-aia/20260911T102004Z-uXH0Os/`。
默认代表及full门禁已接入`aia`阶段，quick/no-boot不运行裸机固件；
脚本保留各模式ELF、日志、退出码及QEMU/源文件/编译器摘要。
集成验收：无参数`scripts/check-cangyao-gates.sh` exit 0，证据
`.omo/evidence/cangyao-gates/20260911T102059Z-1826887.eMmmNx/`。
DTS、P2、P5、profile静态合同、AIA、Linux normal/nomsi及矩阵结构全部PASS；
未运行逐型号P3/16-profile及完整矩阵兑付。集成生成的normal裸机ELF另连续运行5次
均输出PASS并以0退出，AIA产物`sha256sum -c`全部通过。

初版探针误链接到`0x80000000`导致非法指令循环；HMP观察到`mcause=2`及
`mtval=0xffffffff`。修正测试链接地址后通过，恢复错误地址又超时；
这是探针地址错误，不是已发现的APLIC故障。本轮没有修改中断模型。
仍未覆盖S域端到端、全部目标hart/guest文件、运行中切换委托、迁移及长稳；
本节只补齐M域跨hart代表路径，不把A6整体标为完成，也不代表实板验证。

### 2026-09-11：APLIC委托与屏蔽边界回归

新增独立QTest `p1_aplic_delegation_mask`，以UART0真实中断源验证：

- 不存在的child 1不能别名投递到S域；child 0委托后仅S域pending。
- 源未使能时仍能记录pending；SETIENUM/CLRIENUM切换不丢失pending。
- 拉低源线并CLRIPNUM后清除pending；低电平撤销委托后再次触发只进入M域。
- sourcecfg置为inactive后，清除该源的pending和enable状态。

寄存器及路由依据为当前`hw/intc/riscv_aplic.c`和板级APLIC连接；
本轮未发现模型故障，未修改APLIC实现。测试已接入P1，随P2进入默认代表门禁。
`scripts/check-cangyao-gates.sh --quick` exit 0，DTS、P2、P5、profile静态合同及
矩阵结构通过，证据：`.omo/evidence/cangyao-gates/20260911T101210Z-1822532.2Pbvzn/`。
最终测试另连续运行5次均通过。

边界：这是暂停CPU下的APLIC源状态回归，domain IE保持关闭，不验证MSI目的地址、
IMSIC pending/claim或目标hart陷入；A6端到端投递、运行中切换委托及迁移仍未闭环。
本轮没有重跑Linux或完整模型矩阵，不改变guest datapath登记数；仅为QEMU证据。

### 2026-09-11：Linux加密代表模型完成数据通路验证

将Linux的`CONFIG_CRYPTO`、`CONFIG_CRYPTO_DEV_VIRTIO`和
`CONFIG_CRYPTO_USER_API_SKCIPHER`设为内建：此initramfs没有模块加载路径。
Buildroot通过`board/cangyao/post-build.sh`交叉编译`crypto-check.c`，
guest用AF_ALG显式绑定`virtio_crypto_aes_cbc`，校验AES-128-CBC已知密文及
16字节解密回读。探针有10秒超时，并记录绑定驱动的PCI设备和IRQ计数增量。

- normal：`.omo/evidence/cangyao-crypto-linux/20260910T232247Z-1761707.KxtiE7/`，
  P4 exit 0，两轮加解密成功，IRQ 101–104合计增量6。
- nomsi：`.omo/evidence/cangyao-crypto-linux-nomsi/20260910T232539Z-1763020.88wyb1/`，
  P4及extended-I/O exit 0，两轮加解密成功，IRQ 19、16合计增量6。
- 负例：设置`CANGYAO_P4_DISABLE_REQUIRED=CRYPTO`，P4按预期exit 1，
  两轮均记录`CANGYAO_GUEST_PROBE_CRYPTO_FORCED_FAIL`，并以
  `missing guest CRYPTO probe`拒绝验收；启动到Buildroot不能替代探针成功。
  证据：`.omo/evidence/cangyao-crypto-linux-negative/20260910T232818Z-1766787.0LzblN/boot.log`。

PCI设备集合为`0000:00:04.0`、`0000:00:05.0`；算法由Linux virtio驱动选择
其中的后端，IRQ记录为该集合汇总，不能据此声称两个实例各自都完成了传输。
每个成功运行的`boot.log.provenance`绑定QEMU和日志摘要；nomsi的
extended-I/O目录另有`artifacts.sha256`记录kernel/initrd等产物摘要。
P4基线现在要求CRYPTO成功、精确密文、回读长度及正IRQ增量。
本节替代下文较早的“Linux加密载荷未验证”状态；本次未重跑完整模型矩阵，
故保留原矩阵43条登记统计，新的代表类型证据不自动晋升所有包装层/实例。

### 2026-09-10修复记录

范围调整：按用户要求，每类外设选一个代表模型。以
`docs/cangyao-canonical-peripherals.tsv`的类型选型为基础；250条optional记录
仅为兼容性库存，不再作为必做任务或整机完成率分母。默认门禁现为
`--representative`：DTS、P2功能QTest、P5管理域、normal/nomsi Linux BSP和
矩阵结构检查；`--full`保留为可选的逐模型回归入口。代表验证不晋升未测型号。
类型表仍需按实际BSP需求维护；其中virtio-crypto目前只有枚举/QTest传输证据，
其Linux加密数据通路是后续优先补齐项，不能声称所有类型均已完成。

加密代表模型补充：`p2_virtio_crypto`现已实际提交数据队列请求，验证AES-128-CBC
零密钥、零IV、零明文的16字节结果为`66e94bd4ef8a2c3b884cfa59ca342b2e`，
并检查used ring完成长度、状态及中断；非法会话返回`INVSESS`后，有效会话
仍能再次生成正确密文。测试须在QMP `cont`后驱动数据队列，暂停VM不会处理
该队列。本项为QTest载荷证据，尚不属于Linux guest_driver_datapath。
本轮`--quick`构建与P2/P5集成回归exit 0，证据为
`.omo/evidence/cangyao-gates/20260910T140347Z-1658706.5UKNA7/`。
`p2.log`中的非法会话错误消息是负例的预期输出；紧随其后的crypto测试为PASS。

代表验证入口实测：无参数运行`scripts/check-cangyao-gates.sh`，exit 0。
证据目录为`.omo/evidence/cangyao-gates/20260910T134100Z-1646135.aW2fhY/`；
构建、DTS、P2、P5、profile静态合同、normal/nomsi Linux BSP和matrix结构检查通过，
未执行P3型号遍历和16个扩展profile。此结果只覆盖所运行的代表平台场景。

本节是原审核之后的实施结果；下文“结论”“本轮实际验证”和失败日志继续作为
2026-09-07至08日的历史快照保留，不能再单独作为当前状态。当前可批准的结论是：
**已登记的43条guest数据通路主张完成QEMU证据闭环，但仍不是全部273条optional
模型、生产级可靠性或实板验证完成。**

| 原审核项 | 当前状态 | 已实施内容与证据 |
| --- | --- | --- |
| A0 扩展profile失败 | 完成 | igb改为汇总设备拥有的全部MSI/MSI-X向量；e1000允许设备归属明确的legacy INTx；nomsi统一传入guest模式并关闭不适用的IOMMU；vhost按两轮guest成功标志收尾。独立16/16运行及哈希核验通过：`.omo/evidence/cangyao-remediation-20260909/profiles-all-green2/` |
| A1 DPC共享INTx | 完成 | 新增Root Port hotplug/AER/DPC聚合电平计算；fatal containment回归覆盖无关配置写后保持、INT_EN切换及W1C清除。P3总门禁通过 |
| A2 回归接入顶层门禁 | 完成 | P5 reset storm、migration recovery及P3 DPC DMA/IRQ containment均已进入对应脚本；本次总门禁的`p3.log`、`p5.log`均通过 |
| A3 profile与矩阵兑付 | 完成（保留一次工具误判记录） | normal、nomsi、Linux DTB兼容、16个profile及20项manifest均在同一目录生成；最终兑换177/177 token。见下方“最终门禁证据” |
| A4 文档与统计一致性 | 完成 | 统计统一为116 identity、43 datapath、50 external、250 optional backlog，并由matrix结构门禁核对 |
| A5 证据与自动化 | 部分完成 | profile独立核验会重算日志/QEMU摘要并校验路径、身份和claim；matrix负控现为32/32。苍曜专用远端CI/定时全启动门禁仍未落地 |
| A6 边界验证 | 部分完成 | 已补DPC共享INTx、DMA/IRQ containment、管理域reset storm与migration recovery，以及两层PCIe bridge构造图和配置枚举；完整AIA路由反例、安全fuzz/长稳仍是缺口 |
| A7 后续外设扩展 | 按需推进 | 250条optional未达guest datapath，不把目录模型数误报为独立完成外设数；下一批应由BSP需求选择 |

### 最终门禁证据

同运行证据目录：
`.omo/evidence/cangyao-gates/20260908T182823Z-1398980.g3vzYY/`。

- 构建、dts-sync、P2、P5、profile合同、P3、Linux BSP、Linux DTB兼容和
  16个profile生产阶段全部PASS。
- `run-manifest.tsv`包含20项：P3、normal baseline、nomsi诊断、DTB兼容诊断和
  16个profile；其中18项是matrix输入，诊断日志不能替代claim owner。
- 原始`--full`进程最终exit 1，原因不是guest或设备失败，而是matrix消费者用
  GNU grep ERE的`\r`匹配CRLF行，错误拒绝了external-9p的
  `CANGYAO_GUEST_PROBE_PROFILE_EXTERNAL_OK`。历史`summary.tsv`和`matrix.log`
  保留该失败，不改写证据。
- 修复后对同一份不可变manifest重新执行matrix，`matrix-rerun.log`通过：
  `token-bearing claims redeemed: 177/177`，总数368，分层为
  2/116/147/43/50/10，optional backlog为250。
- 回归同时证明CRLF profile PASS可接受、CRLF profile FAIL必须拒绝；
  `check-cangyao-matrix-negative-controls.sh`为32/32，profile自测通过。

USB鼠标另有定向实测：QMP先用`query-mice`解析目标handler，再以`mouse_set`
激活并按HID轮询周期发送事件；guest读取192字节`EV_REL`，XHCI IRQ增量6。
证据位于`.omo/evidence/cangyao-remediation-20260909/usb-mouse-paced-final/`。

以上全部是**QEMU-only**结果。本次没有开发板启动日志、板级时序或硅验证，
不得将此处PASS外推为实板PASS。

## 结论

历史审核中的igb/vhost抽测失败和150秒超时不再代表当前状态；2026-09-12
以360秒预算重跑的完整QEMU gate已通过16个profile、Linux normal/nomsi、
DTB兼容和matrix，177/177 claim token兑付。当前平台是**已具备较完整 BSP
联调能力的QEMU虚拟平台**，但仍不能宣布所有273条optional模型、生产级可靠性
或实板/硅验证完成。F4所要求的更强resource-record/final-sidecar合同还未由
当前gate生成，CI定时全启动、长稳、安全fuzz和多层边界覆盖仍是剩余工作。

应区分三个状态：设备实现存在、矩阵登记了成熟度主张、本轮运行成功兑付该主张。不能以矩阵中的 `guest_driver_datapath` 标签替代本轮完整运行证明。

### 当前统计（模型记录数，不是设备实例数）

来源：`scripts/cangyao-model-catalog.tsv`、`docs/cangyao-verification-matrix.tsv`。

| 接入分类 | 数量 | 含义 |
| --- | ---: | --- |
| machine_wired | 31 | 默认机器接线模型，不代表31个物理外设或所有功能均完成 |
| runtime_optional | 273 | 可选运行模型，不要求全部同时或默认接入 |
| external_dependency | 54 | 需要外部后端/夹具；其中4条已登记guest datapath |
| not_applicable | 10 | 不适用于当前架构/拓扑 |
| 合计 | 368 | 目录覆盖，不是368条Linux数据通路 |

| 当前最高登记证据层级 | 数量 |
| --- | ---: |
| qemu_admission | 2 |
| qemu_identity | 116 |
| qemu_transport | 147 |
| guest_driver_datapath | 43 |
| external_fixture_required | 50 |
| not_applicable | 10 |

43条 = 默认模型16 + optional模型23 + external模型4。optional尚未达到guest datapath的数量为 **250（273−23）**。这些包括wrapper/core/child等不同QOM模型，不能直接当作独立功能数量；不提供误导性的整机完成百分比。

之前17个扩展目标已存在实现、profile和矩阵登记：存储4（virtio-scsi PCI/core、scsi-hd、usb-uas）、网络3（e1000、igb、vmxnet3）、输入6（virtio键鼠PCI/core、USB键鼠）、外部后端4（vhost-user-blk PCI/core、9p PCI/core）。`scripts/cangyao-p4-profiles.tsv`定义16个非baseline运行，其中部分是只诊断、不晋升模型的nomsi路径。**已实现不等于本轮16个profile全部通过。**

### 阶段边界

| 阶段 | 已有能力 | 不能由此推导 |
| --- | --- | --- |
| P0–P2 | CPU/地址图/DT合同、基础MMIO、IRQ pending、DMA与总线功能QTest | 所有Linux驱动和所有错误路径可用 |
| P3 | 模型目录、逐模型准入、身份/传输测试与证据矩阵 | 368模型全部有端到端数据通路 |
| P4 | OpenSBI→U-Boot→Linux→Buildroot；normal/nomsi；扩展profile | 无需loader的介质启动、长稳、实板时序 |
| P5 | 三个RV32管理核、SRAM、mailbox、固件启动/reset/fault/recovery | 实体PMU/DDR/NPU、Linux remoteproc/mailbox驱动、安全隔离 |

P5是真实已有的QEMU实现。1.2机器有8个RV64应用核和3个RV32管理核；Linux DT仍只公布8个应用核。管理域是苍曜自有虚拟ABI，详见 `docs/cangyao-management-domain.md`。P4通过loader预置Image/initrd，不等价于BootROM从存储介质完整启动。

APLIC/IMSIC在矩阵中仍是admission层级，这是证据锚点较弱，不等于“APLIC整体仍坏”。已有UART等APLIC pending/清除/委托测试及P5 mailbox source断言；完整CPU投递还要看Linux AIA探针。DPC root-port service IRQ问题与APLIC控制器自身问题不能混为一谈。

## 审核范围与证据记录

- 对象：当前工作树的 `cangyao-rv64`，不是整个上游 QEMU，也不是实体板。
- HEAD：`8955b7da2574e85b250c8bd6ce263478de16d699`。
- 审核开始时 `git diff --binary HEAD | sha256sum`：`48db086b461ba277bb2c5db609ca89d64c7bad058e60b8dc44f257191716be35`。该摘要不包含 untracked 文件，不能单独作为完整源代码快照。
- 本轮保留的产物：本报告、统一门禁自动生成的 `.omo/evidence/cangyao-gates/20260907T154114Z-1070051.z5nxH9/`、Linux BSP 自动生成的独立运行目录。临时媒体和辅助进程由门禁 EXIT 清理；不添加调试插桩，不修改设备实现，不覆盖既有 `.debug-journal.md`。
- 补充抽测产物：`.omo/evidence/cangyao-maturity-20260907/`，检查历史风险较高的 igb、vhost-user-blk profile，以及 P5 两个未接入门禁的回归；保留日志供复查。

运行审核假设：

1. 二进制落后于当前源代码：由默认 ninja 增量构建及产物摘要核验。
2. 文档把历史测试或规划当成当前实现：对比当前目录、矩阵、profile、历史与本轮日志。
3. 中断或驱动通路仍存在可观察运行故障：执行 P3/P5 与 Linux normal MSI-X、nomsi INTx 测试，失败与未测分别记录。

工作步骤：核对基线与实现；运行代表性门禁并交叉审核；汇总优先级、验收标准与验证边界。

### 产物绑定

以下是本轮构建后实测产物；收尾时QEMU与tracked diff摘要仍相同。没有对OpenSBI/U-Boot/Linux/Buildroot重新构建，只使用现存产物，故不声称它们与各自当前dirty源代码完全同步。

| 产物 | SHA256 |
| --- | --- |
| `build/qemu-system-riscv64` | `725f346b381658ec5e8f4e5c9c2a8bf4be428ddab1bf9045bd79d8ef8416641c` |
| `build/tests/qtest/cangyao-rv64-test` | `e00a8a1b6453418721cb7f7fe7d2f26aecb589f5e063de28cd1bee7f3cc4ca33` |
| `docs/cangyao-verification-matrix.tsv` | `c9f28d17a7873a1180bfcd633e9aca3610637b0f9bf119e4dad4a8fbc1f5f8be` |
| `scripts/cangyao-p4-profiles.tsv` | `bf56a3ebf932e2edcba7d6485bb42ac9f4e7d5099e1906cfbbdd28b0d6928709` |
| `hw/riscv/cangyao_mgmt.c`（untracked也单独绑定） | `3ef01530c7ce7a989ba2723b9b9dfeeea1e1d3acec47ff3209358d960e1c3efb` |

固件、kernel、initrd完整摘要在下面BSP证据目录的`artifacts.sha256`中。上述摘要是产物身份绑定，不是完整源码闭包或安全认证。

## 本轮实际验证

证据目录（相对QEMU根目录）：

- **G**：`.omo/evidence/cangyao-gates/20260907T154114Z-1070051.z5nxH9/`
- **B**：`.omo/evidence/cangyao-linux-port/p4-gate-runs/20260907T154221Z-1076117.YO7nNq/`
- **I**：`.omo/evidence/cangyao-maturity-20260907/igb/20260907T154327Z-1082655.aFNYgZ/boot.log`
- **V**：`.omo/evidence/cangyao-maturity-20260907/vhost/20260907T154340Z-1084183.nPiI6m/boot.log`

| 检查/命令 | 结果 | 证据与边界 |
| --- | --- | --- |
| `bash scripts/check-cangyao-gates.sh --no-boot` | PASS，6项 | G/summary.tsv：dts-sync、P2、P5、profile-contract、P3、matrix-structure；G/ninja.log显示重新配置及构建。**matrix-evidence仍为boot=MISSING，不是完整矩阵PASS** |
| `bash scripts/check-cangyao-linux-bsp.sh --qemu /home/user/gill-me/qemu/build/qemu-system-riscv64` | exit 0 | B/cangyao-linux-bsp.log：DTB合同、normal MSI-X与nomsi INTx均通过，两次AIA探针成功，最终`Cangyao Linux BSP verification passed (QEMU only).` |
| P5 reset storm独立QTest | PASS | G/qa-p5-reset-storm.log有`ok 1`及`1..1` |
| P5 migration recovery独立QTest | PASS | G/qa-p5-migration-recovery.log有`ok 1`及`1..1` |
| DPC DMA/IRQ containment独立QTest | PASS | G/qa-dpc-dma-irq.log有`ok 1`；不是A1的service IRQ回归 |
| `bash scripts/check-cangyao-p4-profiles.sh --self-test` | exit 0 | 本轮终端输出`P4 profile self-test passed all embedded negative controls.`；不是16个guest profile运行 |
| 顶层`--help`/非法参数 | 预期退出0/2 | QA执行记录；不算设备功能验证 |
| igb normal profile | **exit 1** | I：RX/TX增量为正，但`CANGYAO_P4_PROFILE_IRQ_DELTA=0`、所选IRQ为21；出现`CANGYAO_GUEST_PROBE_PROFILE_NETWORK_FAIL` |
| vhost-user-blk profile（明确指定helper） | **exit 1，整套未完成** | V：首轮探针有roundtrip、`PROFILE_EXTERNAL_OK=1`和`PROBE_PASS`，SHA256为`af4be03673c15e55642b16f13b43404375f0e5abf86022e3d65dee6e6942aa41`、IRQ delta 517；随后late探针到相同hash/IRQ输出后在默认150s时限结束，host报`missing Buildroot userspace` |

vhost首次直接调用未指定`CANGYAO_VHOST_USER_BLK`，按预期被前置检查拒绝；随后指定`build/contrib/vhost-user-blk/vhost-user-blk`才得到V所述运行结果。不能把前置条件缺失算作设备bug，也不能把V的部分正向证据算作全套PASS。

profile抽测可复跑命令：

```sh
CANGYAO_P4_PROFILE=network CANGYAO_P4_VARIANT=igb \
  bash scripts/check-cangyao-p4.sh "$PWD/build/qemu-system-riscv64"

CANGYAO_VHOST_USER_BLK="$PWD/build/contrib/vhost-user-blk/vhost-user-blk" \
  CANGYAO_P4_PROFILE=external CANGYAO_P4_VARIANT=vhost-user-blk \
  bash scripts/check-cangyao-p4.sh "$PWD/build/qemu-system-riscv64"
```

三个补充QTest使用`QTEST_QEMU_BINARY="$PWD/build/qemu-system-riscv64" build/tests/qtest/cangyao-rv64-test -p /riscv64/machine/cangyao-rv64/<测试名>`。具体测试名见A2。

解释限制：igb失败可能涉及IRQ选择/计数方法或设备中断行为，本轮没有确认根因；vhost首轮用户态探针通过，但late阶段及整套验收未完成，host的“missing Buildroot userspace”是缺少最终标记，不能据此说内核未启动或vhost从未成功传输。此次profile与baseline并行抽测，超时可能受宿主负载影响，需独立重跑区分稳定故障与预算不足。没有把超时直接诊断成历史eventfd故障复发。

未执行：完整16个profile、完整matrix兑付、当前版本DTB兼容路径、长稳/安全fuzz、实板验证。历史PASS不替代这些缺项。正常baseline在成功探针后由timeout结束QEMU是测试脚本的预期收尾；只有脚本最终exit 0才记PASS。

### 交叉审核记录

所有lane均绑定HEAD **`8955b7da2574e85b250c8bd6ce263478de16d699`** 及本报告所述dirty工作树，而非该HEAD的干净快照。

| Lane | 最终状态 | 依据 |
| --- | --- | --- |
| 目标/成熟度主张 | FAIL | 368/43统计与旧文档失配；来源见A4 |
| Hands-on QA | INCONCLUSIVE（代理未交付终报） | 代理因服务额度限制中断；G日志已落盘，主代理读取并核对上述PASS结果；Linux/profile结果由主代理直接取得，不伪称QA代理全覆盖PASS |
| 代码正确性 | FAIL（静态发现） | A1共享INTx风险及A6覆盖缺口，未动态复现A1 |
| 安全专项 | INCONCLUSIVE | 未证实宿主漏洞；独立证据入口与隔离覆盖不足，未做fuzz/sanitizer |
| 上下文/证据一致性 | FAIL | 当前实现、旧计划/报告与门禁合同不一致；见A3–A5 |
| debugging运行审核（主代理） | FAIL于扩展验收；基础PASS | I、V未通过，B通过；本轮是审核而非修复，不做无证据根因归属 |

未检查远端CI运行、GitHub问题、通信记录或实板日志；结论限本地可见代码与实测产物。审核所要求的报告和后续任务已落盘；不意味着平台获得review PASS。

最终文档独立核验：maturity lane于2026-09-08对上述HEAD、统计和G/B/I/V日志逐项复核，返回 **PASS（仅报告事实一致性）**。核验对象为本文件当时SHA256 `58994f5ac902b8feeaef8e7241274f6a42f19a992a1c5aaeee34e592b28fe687`（追加本记录前）。精确host退出码及`missing Buildroot userspace`来自主代理终端会话69497/5746的完成结果，不在guest boot.log正文中；guest日志本身支持失败/未完成判断。

## 原审核后续任务（历史快照；修复状态见文首）

### A0〔高〕解决已观测到的扩展profile验收失败

- igb：单独重跑，核对所选IRQ 21是否属于实际设备及当前中断模式；同时记录设备BDF、MSI/MSI-X vector、INTx路由、传输前后计数。若探针归属错误，修正探针并加错IRQ反例；若实际未投递，再沿设备→PCI→AIA查因。不得删除IRQ正增量要求以变绿。
- vhost-user-blk：单独重跑并记录每个探针时间点；定位校验和/IRQ输出后停在哪个操作。必要时只为诊断扩大timeout，不能以扩大时限代替修复或掩盖阻塞。
- 验收：独立重复运行成功，有完整profile PASS、模型claim、payload、正确归属IRQ及provenance；然后进入16-profile统一运行。保留本轮失败日志，不用部分输出补造PASS。

### A1〔高〕复现并修复DPC service legacy INTx共享线错误

- 静态证据：`hw/pci/pcie.c:1385`的DPC通知独立拉高IRQ；`hw/pci-bridge/pcie_root_port.c:45`在每次配置写调用AER root hook；`hw/pci/pcie_aer.c:777`只按AER状态重算IRQ；随后DPC config hook并未重新聚合未清除的DPC pending。
- 风险：DPC触发后，无关Root Port配置写可能在DPC Interrupt Status仍置位时撤销legacy IRQ。本轮未动态复现，不能写成已观测到Linux丢中断。
- 验收：在既有fatal containment测试中，触发后写`PCI_MEMORY_LIMIT`，断言service IRQ保持；DPC W1C后正确清除；AER/hotplug同时pending时不误清；覆盖INT_EN、INTX_DISABLE、MSI-X切换、reset。先形成失败回归，再统一各来源的IRQ level计算。

### A2〔高〕补齐统一门禁实际执行的回归

- `scripts/check-cangyao-p5.sh:35`漏掉已注册的`p5_management_reset_storm`与`p5_management_migration_recovery`。
- `scripts/check-cangyao-p3.sh`未调用已存在的`p3_pcie_root_port_dpc_dma_irq_containment`。该测试存在不代表顶层门禁执行了它。
- 验收：三条测试进入对应P3/P5入口；顶层日志列出实际路径；故意制造测试失败时顶层必须非零退出。保留单测通过与“已纳入门禁”两个独立完成条件。

### A3〔高〕取得当前版本完整profile与矩阵兑付证据

- 本轮采用no-boot、两条baseline Linux启动和风险profile抽测；不是`--full`完整验收。43是登记值，不能全数盖章。
- `scripts/check-cangyao-gates.sh:260`只选择最后一份baseline日志，`:294`提交P3+单baseline+16profile共18份；矩阵脚本也明确要求一个baseline。这与旧计划的两baseline身份集合不一致，属于合同待统一，不直接宣称full门禁可被绕过。
- 验收：明确normal为主张来源、nomsi为诊断来源；两份baseline和兼容DTB运行都进入可核验manifest，兼容/诊断不能代替主张owner；缺失、重复、错身份、错误binary/hash均应拒绝。修正合同后执行`bash scripts/check-cangyao-gates.sh --full`并保存所有子门禁、16个profile及最终matrix结果。

### A4〔中〕统一成熟度文档和历史状态

- `docs/cangyao-p3-evidence.md:38`附近仍为identity129/datapath26/external54，`:84`仍为backlog263；当前应为116/43/50/250。
- `.omo/plans/cangyao-next-peripheral-datapaths.md`和旧audit保留旧阻塞状态，不能当当前事实；旧报告应标记历史快照，不抹掉历史失败。
- 验收：从矩阵生成统计或设置一致性门禁；状态栏分为“实现/登记/运行兑付”；文档残留旧数字时检查失败。将`check-cangyao-gates.sh`中“DTB兼容从未执行”的历史性注释改为稳定合同描述。

### A5〔中〕强化证据入口和自动化闭环

- `scripts/check-cangyao-p4-profiles.sh:184`的独立`--verify-logs`核身份/token但不重算log和QEMU摘要；最终matrix有这些检查，不能将此描述成顶层已被绕过。
- 验收：独立核验也拒绝篡改正文、缺失/错误sidecar hash和旧二进制日志；增加负控。绑定QEMU、qtest、helper、固件、kernel、initrd及相关dirty/untracked源文件，不只绑定HEAD。
- 已见Meson QTest注册，但未在`.gitlab-ci.d`、`.github`、`scripts/ci`发现苍曜完整BSP/profile专用门禁调用；不能说完全没有任何CI测试。
- 验收：快速QTest/结构/负控进入日常CI；完整BSP/profile作为受控定时或合入门禁，保留hash、summary、provenance；失败不得晋升成熟度。

### A6〔中〕补总线、中断、迁移及管理域边界验证

- DPC：PIO、嵌套桥、多层containment恢复顺序、MSI/MSI-X消息真实封锁与恢复、迁移前后pending IRQ。既有EDU legacy INTx不能替代这些验证。
- AIA：把APLIC→IMSIC→目标hart的端到端投递、屏蔽/清除、委托/路由反例绑定独立测试与矩阵证据；不能仅凭MMIO可读晋升。
- 管理域：START后立即doorbell、异步CPU reset与MSIP恢复、三域RUNNING且mailbox未ACK的迁移/复位组合。目前这是待复现风险，不是已确认故障。
- 非默认ENTRY的RESET合同：文档说PC恢复当前入口，`hw/riscv/cangyao_mgmt.c`的RESET分支依赖CPU resetvec，需测试后统一文档和实现。
- 验收：每条边界有可重复positive/negative测试；做重复运行及资源泄漏检查。若要宣称安全成熟，另做sanitizer/fuzz/恶意guest审计；当前没有这些通过证据。

### A7〔后续〕按BSP需求扩展功能，不盲目接满目录

- 从250条optional未达guest datapath模型中按实际系统需求选择下一批；每条交付包括driver bind、真实payload/readback、设备归属明确的IRQ增量、负例、reset/错误恢复及证据绑定。
- 50条仍需外部夹具的模型先明确宿主权限/后端/清理合同，不将外部条件缺失当成QEMU代码已经失败。
- 若目标是可启动产品，另立无需loader预置的介质启动闭环，分别验收BootROM/固件/引导器/内核/rootfs阶段。
- 实板是独立工作流：板型、启动介质、串口日志和失败阶段确认后再验证；此报告不提供实板完成率，也不猜寄存器或介质布局。

## 2026-09-26 后续修复与全量 gate 复核

本节是对上文历史审核快照的增量记录，不覆盖当时的失败结论。

### 已修复的实际失败

1. balloon 负例 init fixture 对不存在的 virtio-balloon 设备进行重复轮询，超过门禁 READY 超时；现在改为一次性扫描并立即输出 `BOUND=0`/`READY=1`。
2. P4 profile runner 曾把展示 sentinel 与规范 `..._OK=1` sentinel 同时计数，导致 late profile 被提前收尾；现在只计规范 sentinel。
3. virtio-serial feeder 曾依赖并发 boot-log 中的 late marker，存在 tee/日志可见性竞态；现在以首个 21-byte guest reply 作为第二次发送条件。
4. Buildroot guest-check 的 late 非 I/O profile 会重复执行有状态通用 probe；现在保留 vserial/profile 验证，跳过重复通用 suite，init 阶段证据仍强制保留。

### 最终 QEMU-only gate 证据

完整命令：

```sh
scripts/check-cangyao-gates.sh --full --no-build \
  --qemu build/qemu-system-riscv64
```

最终运行目录：`.omo/evidence/cangyao-gates-final-20260926/20260926T105420Z-263566.newNT5/`

| Lane | 结果 |
| --- | --- |
| dts-sync / P2 / P5 | PASS |
| P4 profile contract | PASS |
| AIA | PASS |
| Linux balloon / ivshmem / vsock | PASS |
| P3 model sweep | PASS |
| Linux BSP normal MSI-X + nomsi INTx | PASS |
| P4 DTB compatibility | PASS |
| eMMC Linux | PASS |
| 16 个非 baseline P4 profiles + provenance | PASS |
| verification matrix | PASS |

最终摘要为 `Cangyao gates passed (QEMU-only; no board or silicon claim)`，矩阵证据为 `spi-nor=FRESH`、`boot=FRESH`、`emmc-linux=FRESH`。

本次对审计中原 A1/A2 关注的回归又做了直接抽测：

- `p3_pcie_root_port_dpc_fatal_containment` PASS；包含 DPC pending 时写 Root Port `PCI_MEMORY_LIMIT`后中断线保持的断言。
- `p3_pcie_root_port_dpc_dma_irq_containment` PASS；包含 DMA/中断 containment 回归。
- `p5_management_reset_storm` PASS、`p5_management_migration_recovery` PASS；两条回归已在 P5 入口和全量 gate 中执行。

因此 A1/A2 不再是当前门禁的缺口；但它们的历史审计描述保留作为当时快照。

绑定产物：

- QEMU：`build/qemu-system-riscv64` SHA256 `b989f7246edb41a23d34cc6c53bb62735a1c0bb5fb26cd63ff7734db67503c4d`
- Buildroot initrd：`/home/user/gill-me/buildroot/build/cangyao-p4/images/rootfs.cpio.gz` SHA256 `00a8f4f4b175b72bad91fd3dd17c8eff2f0048227e44a002db0a301c116f24a8`

### 仍然不能宣称的范围

- 以上是 QEMU 生成 FDT、QEMU guest 和 host backend 的成熟度证据，不是实际 Cangyao 板卡或 silicon bring-up 结果。
- full gate 证明已覆盖当前合同中的 16 个 profile，不代表 250 条 optional backlog 全部具有 guest datapath 证据。
- 启动仍是 OpenSBI/U-Boot loader 预置 Image/initrd 的链路；BootROM 从 eMMC/SD 启动、原生 SoC eMMC 接线、RPMB 和真实板卡时序仍需独立工作流。

推荐顺序：A0已观测profile失败与A1中断正确性 → A2已有回归纳入门禁 → A3完整运行证据；A4/A5同步治理；再做A6和按需求选择A7。

## 2026-09-26 eMMC fail 项增量关闭

针对 eMMC 审核中 boot1 仅只读的 fail 项，U-Boot/QEMU 深验证已补充同会话的最后
合法块写入、读回和整块恢复。独立脚本退出码为 0，证据目录为
`.omo/evidence/cangyao-emmc-deep/uboot-boot1-20260926/20260926T123740Z-418689.pPmmKO/`；
`CANGYAO_UBOOT_BOOT1_WRITE=1`、`CANGYAO_UBOOT_BOOT1_WRITE_READBACK=1`、
`CANGYAO_UBOOT_BOOT1_RESTORE=1`，两个 SHA-256 manifest 均通过。

这只关闭同会话覆盖缺口，成熟度边界仍是 QEMU-only：RPMB 真多帧 HMAC/跨帧边界、
boot1 重启/掉电持久化、BootROM/root-on-eMMC、HS200/HS400、迁移/掉电和实体板
验证仍未完成，不能将该结果写成 silicon 或实板结论。

因 checker 变更后重新执行完整门禁：
`.omo/evidence/cangyao-gates-boot1-20260926/20260926T124116Z-420818.KQ2HUh/`，
15/15 lanes PASS，矩阵证据为 `spi-nor=FRESH boot=FRESH emmc-linux=FRESH
emmc-uboot=FRESH`。该全量结果仍是 QEMU-only。

## 收尾

本轮只新增此Markdown报告并保留测试日志，没有修改设备或门禁实现。tracked diff摘要与开始时一致；审核测试进程已结束，既有历史进程及既有debug journal未动。工作步骤均已完成：基线核对、代表性运行、交叉审核汇总、待办与验收标准记录。平台未通过项明确保留，不因报告完成而改为PASS。

## 2026-09-26 RPMB 多帧 fail 项关闭

旧实现上的强化红测确认 mmc rpmb read ... 2 ... 仍逐帧访问，且 trace 没有 CMD23=2 后的两帧 RPMB response；红测退出码为 1。随后 U-Boot drivers/mmc/rpmb.c 增加真实多帧读请求和跨帧聚合 HMAC 校验，并成功交叉编译。

独立回归证据：.omo/evidence/cangyao-emmc-deep/rpmb-multiframe-green-20260926/20260926T133926Z-508097.Dz9lw6/。退出码 0；串口 CANGYAO_UBOOT_RPMB_MULTIFRAME=1 和 Linux READY 均存在；QEMU trace 显示 CMD23=2 后 read_addr=0x0、read_addr=0x1 两帧且结果为 0；artifacts.sha256、logs.sha256、final-image.sha256 均通过。该项现在可标记为 QEMU/U-Boot PASS，但真实 eMMC/SoC 接线、boot1 重启或掉电持久化、BootROM/root-on-eMMC、HS200/HS400、迁移/掉电和实体板验证仍未完成。

新 U-Boot 镜像随后触发完整 gate 重跑，证据目录 .omo/evidence/cangyao-gates-rpmb-multiframe-20260926/20260926T134343Z-510318.2ig3L1/；退出码 0，15/15 lanes PASS，包含 emmc-uboot=PASS，矩阵为 spi-nor=FRESH boot=FRESH emmc-linux=FRESH emmc-uboot=FRESH。该结果仍限定为 QEMU-only。

## 2026-09-27 fail 项修复与 F4 profile resource contract 收口

修复 `scripts/check-cangyao-emmc-linux.sh` 的 QMP 退出竞态：QEMU 可能先写出
`SHUTDOWN(reason=host-qmp-quit)`、随后关闭连接而不保留带 id 的 quit response；检查器
现在接受该明确的 host-qmp-quit 终态，同时仍拒绝 QMP error 或无明确成功证据。独立
PCI eMMC 门禁退出码为 0，证据为
`.omo/evidence/cangyao-emmc-linux-f4-debug-20260927-000756/20260926T160756Z-715424.0qFKFL/`。

本轮同时验证 F4 profile resource final-contract slice：`check-cangyao-p4.sh` 对 final
record/sidecar/manifest/checksum 以 0400 封存并记录稳定 `run_identity`；
`check-cangyao-p4-profiles.sh` 校验 journal 最终行、sidecar/hash、manifest artifact
哈希和不可变权限。完整 16/16 profile run identity 与资源合同均通过。

刷新后的 full gate 证据为
`.omo/evidence/cangyao-gates-f4-resource-20260927/20260926T160950Z-717819.1B0EMR/`：
15/15 lanes PASS，`p4-profiles` 为 16/16，matrix 为 368 条、178/178 claims redeemed，
`spi-nor=FRESH boot=FRESH emmc-linux=FRESH emmc-uboot=FRESH`。结论仍严格限定为
QEMU-only；F4 的 dirfd-relative path、叶子 producer 源码绑定、更强清理生命周期和
实体板验证仍是后续工作；outer aggregate 与 aggregate producer 绑定见下一节。

## 2026-09-27 F4 profile outer aggregate contract

为关闭上一节列出的 F4 outer aggregate 缺口，`scripts/check-cangyao-p4-profiles.sh`
现在在 16 个非 baseline profile 完成后生成 `p4-profiles/resource-aggregate.tsv`
及其 `.sha256` sidecar。aggregate 固定记录 producer、16 个 run identity、相对叶子
路径以及每个叶子的 final record、sidecar、resource manifest 和 lifecycle journal
SHA-256；两个外层文件以 0400 封存。`--verify-logs` 同时检查 16 行完整性、叶子合同、
哈希、路径约束和同一 QEMU provenance。

基于上一轮已通过的 16/16 profile 叶子证据生成并独立核验：

- `.omo/evidence/cangyao-gates-f4-resource-20260927/20260926T160950Z-717819.1B0EMR/p4-profiles/resource-aggregate.tsv`
- `--verify-logs` 以相对和绝对 output path 均退出 0，输出 `16/16 run identities`；aggregate 行数为 16，两个外层文件权限均为 0400。
- aggregate 同时记录 `producer_sha256`，并与当前 `check-cangyao-p4-profiles.sh` 内容哈希严格匹配；伪造 producer hash 的负控退出 1，恢复后再次退出 0。

本项是对已有 QEMU guest 证据的外层封存/一致性校验，不是新的实体板或 silicon
验证；F4 的 dirfd-relative 路径、叶子 producer 的源码级绑定、更强的清理
生命周期合同和实体板验证仍保持未完成；本轮已要求每个 profile journal 含唯一
`cleanup_post` 且状态为 `removed`。

## 2026-09-27 producer provenance hardening

`scripts/cangyao-evidence-provenance.sh` 现在在 sidecar 中记录
`producer_path` 与 `producer_sha256`；`check-cangyao-p4-profiles.sh` 在该字段存在时
校验 producer 脚本仍是同一内容。helper 级正例生成了正确 SHA256，伪造该字段后
binding 校验退出 1；旧 sidecar 仍可被读取，避免把历史证据误写成新合同。

当前 aggregate 已重新生成并绑定最新 profile verifier SHA256
`5afe0a8c084113fc82b3c9c39a78d20b0b22e4451756bb9d8629fb31374302d6`。这证明新的
producer provenance 路径和负控工作。

随后 fresh 运行 16 个 profile，证据目录为
`.omo/evidence/cangyao-p4-producer-bound-20260927/profiles/`，退出码为 0；16/16
guest sidecar 均含 producer path/hash，且与当前脚本内容匹配。篡改任一 sidecar 的
producer hash 后 verifier 退出 1，恢复后再次 `16/16` 通过。因此叶子 producer
源码绑定的 QEMU-only 合同已关闭；dirfd-relative 路径、更强清理生命周期和实体板
验证仍未完成。

## 2026-09-27 F4 dirfd-relative journal contract

为修复上一节遗留的 dirfd-relative 路径缺口，`check-cangyao-p4-profiles.sh` 现在对
每个 final record 强制校验：`journal_path` 位于该 run 目录、规范化路径仍指向
`profile-media-lifecycle.tsv`、`run_dir_fd` 与 `journal_fd` 为不同数字 fd，且
`journal_flags` 含 `O_APPEND`。这只收紧 verifier 合同，不把路径检查推断成板卡能力。

fresh 16-profile 运行证据为
`.omo/evidence/cangyao-p4-dirfd-bound-20260927/profiles/`；`--run-all` 退出码为
0，`--verify-logs` 输出 `P4 profile logs verified: 16/16 run identities, QEMU-only.`。
16/16 sidecar 绑定当前 producer path/SHA256，16/16 lifecycle journal 含唯一
`cleanup_post=removed`，16/16 final record 通过 dirfd、路径规范化和 `O_APPEND`
检查。producer verifier SHA256 为
`fcd9039819acdd8d9e023777f2d974de9290a4a5204ea9d5972b465d7cae4b16`。

负控把一个 final record 的 `journal_path` 临时替换为 `/tmp/escaped-journal.tsv`，
verifier 返回 1 并报告 invalid F4 resource final contract；恢复原文件后再次返回
0 和 `16/16`。因此 F4 的 dirfd-relative journal slice 已关闭。全资源路径覆盖、
更强清理生命周期、迁移/掉电和实体板/silicon 验证仍未完成，结论仍严格限定为
QEMU-only。

## 2026-09-27 F4 media/listener path contract

在 dirfd-relative journal slice 之后，继续收紧 profile lifecycle journal：verifier 现在
逐行校验 `media_path` 只能是当前 run 目录下的 `profile-media.*`，children 元数据
路径必须位于该 media 目录；vhost listener 必须使用 producer PID 和 media directory
fd 派生的 `/proc/<pid>/fd/<fd>/vhost.sock`，并校验 socket 身份字段。cleanup 后
`media_dir_fd=-`、但保留 flags/path 的合法终态也被明确允许，避免把真实清理状态误判为
失败。

最终 fresh 证据为
`.omo/evidence/cangyao-p4-media-path-bound-20260927-final/profiles/`；`--run-all`
退出 0，`--verify-logs` 输出 `P4 profile logs verified: 16/16 run identities,
QEMU-only.`。16/16 producer path/SHA256、16/16 `cleanup_post=removed` 均通过；66 条
media-path journal 行和 5 条 listener-path journal 行通过逐行合同。verifier SHA256 为
`573747aff028d9b85439bd06eca197173659223b841f4ebf9b67974ad1da1768`。

负控将一条 `media_path` 替换为 `/tmp/escaped-media`、将一条 listener 路径替换为
`/tmp/escaped.sock`，两次 verifier 均返回 1；恢复后再次 16/16。该项关闭的是
QEMU profile 资源路径合同，不扩展为实体板、迁移/掉电或 silicon 结论；更广泛的
外部 `run_media_dir` 生命周期仍需单独合同化。

## 2026-09-27 run_media_dir lifecycle contract

前一轮 media/listener 合同后，继续处理所有 profile 共同使用的 `run_media_dir`。直接
把目录放进长证据路径会触发 Unix socket 108 字节路径上限，真实 smoke 已复现并被
撤回；最终实现改用短名 `/tmp/cyp4-m.*`，同时在创建时固定 canonical path、dev/inode
和目录 fd flags，在删除前重新核对身份，删除失败或路径替换都会使 cleanup 失败。
最终 record 新增 `run_media_dir`、`run_media_dir_fd`、`run_media_dir_flags` 和
`run_media_cleanup`，verifier 要求状态为 `removed` 且目录已不存在。

最终 fresh 证据为
`.omo/evidence/cangyao-p4-runmedia-bound-20260927-final/profiles/`；16/16 profile
运行和 `--verify-logs` 通过，16/16 producer binding、16/16 `run_media_cleanup=removed`、
16/16 目录实际消失和 dirfd/flags 记录通过。另有 baseline smoke 通过，证据位于
`.omo/evidence/cangyao-run-media-baseline-smoke/`。producer/verifier SHA256 分别为
`4de898d5d68e95d01b53474fb97c6f64e492c6ab126e4cb47a9733657711fc0e` 和
`2dabd141cc235b9d017117f3ec284aa399b0fcc6bf48f32738f042a505a1f176`。

负控伪造 `run_media_dir` 路径或将 cleanup 状态改为 `kept` 均返回 1，恢复后再次
16/16。该项关闭 QEMU profile 共同 run-media 生命周期 slice；extended-I/O 的
`media_dir`、QOM/serial 临时目录以及迁移/掉电和实体板验证仍需独立合同。

## 2026-09-27 SPI-NOR fail 项与临时目录清理

上一轮 SPI-NOR smoke 的失败输入使用了 `0x10000000`，而 Cangyao PL0225 的实际
MMIO 基址是 `0xfecc1000`；日志中的 `missing m25p80 JEDEC RDID readback` 因而是
地址输入错误，不是 m25p80 模型功能失败。现在 checker 在启动 QEMU 前拒绝非
规范 PL022 基址，同时兼容带或不带 `0x` 前缀并向 guest 规范化为裸十六进制。
使用表格中的 `m25p80` 元组
(`202014000000`, `1048576`) 和真实基址重跑后，guest 输出
`CANGYAO_GUEST_IO_SPIFLASH_TEST_RDID=202014000000`、
`CANGYAO_GUEST_PROBE_SPIFLASH_OK=1`，脚本退出 0。证据为
`.omo/evidence/cangyao-spiflash-valid-preflight-20260927-final/20260926T203559Z-1127390.OxzCJl/`。

同时关闭 SPI-NOR 临时介质目录的清理缺口：创建时固定 canonical/dev/inode，退出时
拒绝路径替换或身份漂移，删除 `.raw` 文件并要求 `rmdir` 成功；final record 新增
`spiflash_media_dir` 和 `spiflash_media_cleanup`，profile verifier 对启用和未启用
两种终态分别校验。有效 smoke 的 final record 为 `original_status=0`、
`cleanup_status=0`、`spiflash_media_cleanup=removed`、`run_media_cleanup=removed`，
且 `/tmp/cangyao-spiflash.*` 无残留。

fresh 16-profile 证据为
`.omo/evidence/cangyao-p4-spiflash-preflight-bound-20260927/profiles/`；运行和
verifier 均为 16/16，篡改 `spiflash_media_dir` 的负控退出 1，恢复后再次 16/16。
producer/verifier SHA256 为
`bd1bc73c19f8819a0589a0d5b8624080fdf62a80bac808f4adb1d0dc6e888c5b`、
`44fb59a551aa212c4063faf4b8a42ef2440b70d1b6b3d29e8b93bb9058758f11`。

该项关闭的是 QEMU SPI-NOR guest readback 与临时目录生命周期 fail；extended-I/O
`media_dir`、QOM/serial 临时目录、迁移/掉电以及实体板/silicon 验证仍未完成。

## 2026-09-27 extended-I/O 临时树 fail 项关闭

上一节遗留的 extended-I/O 临时资源缺口已修复。`scripts/check-cangyao-p4.sh` 现在
为 extended media、QOM monitor 和 serial stream 目录在创建时固定 canonical path 与
dev/inode 身份；退出时先结束占用者，再核对路径和身份，删除已知子项并要求目录本身
成功 `rmdir`。每次 `resource-final-record.tsv` 记录三个目录路径及
`extended_media_cleanup`、`qom_monitor_cleanup`、`extended_stream_cleanup` 状态。
路径替换、身份漂移、删除失败均使 cleanup 失败，不再静默吞掉。

`scripts/check-cangyao-linux-bsp.sh` 新增强制 gate：必须找到 normal MSI-X 与
`pci=nomsi` 两个 final record，且两者 `original_status=0`、`cleanup_status=0`、
`run_media_cleanup=removed`；三个 extended 目录必须是受限前缀、状态为 `removed`，
并在 gate 结束时不存在。当前 producer/verifier/BSP gate SHA256 分别为
`3f32d03c04a735ff7c5483d5ea6a1a6798976929dcccf9e5fb86349dab0aef15`、
`60b3aebfdafd976064db680df8074ab59b743fb9d330aa8533b9c2613d8c1d7a`、
`4acaf2a85b98fcc423221a963a631bc44c378d0c3046bbecfbb3df37bd336a6b`。

独立 BSP 证据 `.omo/evidence/cangyao-extended-contract-gate-20260927/` 退出码为
0：runtime-generated DTB、normal MSI-X、`pci=nomsi`/INTx 均通过，新增输出
`Extended-I/O resource contract verified: 2/2 final records, QEMU-only.`。两个 final
record 均为 `original_status=0`、`cleanup_status=0`，三个目录状态均为 `removed`，
且实际路径已消失。该结果只证明 QEMU/Linux BSP 生命周期；迁移/掉电、真实 eMMC/SoC
接线和实体板/silicon 仍不在本项范围内。

fresh 16-profile 矩阵已用当前 producer/verifier 重新生成并绑定：
`.omo/evidence/cangyao-p4-extended-contract-bound-20260927/`。`--run-all` 与最终
`--verify-logs` 均退出 0，输出 `P4 profile logs verified: 16/16 run identities,
QEMU-only.`；aggregate 记录 `profile_count=16` 和当前 verifier SHA256，16 个 final
record、sidecar、manifest、lifecycle journal 均通过。矩阵结束后没有
`cangyao-p4-io-media.*`、`cyp4io-mon.*`、`cangyao-p4-io-serial.*` 或 `cyp4-m.*`
残留目录，也没有 QEMU/checker 进程。

本 fail 项现可标记为 QEMU-only PASS：extended-I/O 三类临时树生命周期已实现、被 BSP
gate 强制检查，并由当前 16-profile F4 证据链重新绑定。迁移/掉电、真实 eMMC/SoC
接线、BootROM/root-on-eMMC 与实体板/silicon 验证仍保持未完成。

## 2026-09-27 管理域非默认 ENTRY/RESET fail 项关闭

A6 中“管理域非默认 ENTRY 的 RESET 合同”此前只有实现语义，没有执行路径回归。
新增 QTest `/riscv64/machine/cangyao-rv64/p5_management_nondefault_entry` 并纳入
`scripts/check-cangyao-p5.sh`：

- reset-held 状态下写入未对齐 ENTRY 会被拒绝，原入口保持不变；
- 写入 slot 内合法的 `+0x0c` 入口后，管理 CPU 从该偏移执行，计数器写入 `2`，
  并完成 `BOOT_OK`；
- 软件 reset 保留当前入口语义；随后 system reset 将 ENTRY 恢复到 slot 默认基址，
  状态回到 `RESET_HELD|FW_LOADED`。

独立证据目录为 `.omo/evidence/cangyao-management-entry-20260927/`，其中单项
QTest、完整 P5 gate、输入源码/QEMU/QTest 哈希及 logs 哈希均通过 `sha256sum -c`。
本项是 QEMU TCG/QTest-only 回归，不扩展为管理固件真实硬件行为或实体板结论。
随后 quick 顶层门禁也通过（dts-sync、P2、P5、P4 profile contract、matrix
structure）；证据位于 `.omo/evidence/cangyao-management-entry-20260927/top-gate/`。
quick 层不启动 guest，不能替代 full Linux BSP/profile 结果。

## 2026-09-27 PCIe 两层 bridge 构造图 fail 项关闭

A6 原先仅有单层 Root Port/下游设备覆盖，未证明多层 PCIe bridge 的挂接顺序。
新增 QTest `/riscv64/machine/cangyao-rv64/p3_pcie_nested_bridge_graph` 并纳入
`scripts/check-cangyao-p3.sh`。测试启动真实 QOM 图：Root Port `rp0` → `pci-bridge`
`br0` → EDU endpoint `edu0`，随后用 `info qtree` 检查三者按父子顺序出现；这证明
QEMU 构造图和总线归属，而不是把字符串清单当作设备存在证明。

证据目录 `.omo/evidence/cangyao-nested-bridge-20260927/` 中，独立 QTest 输出为
`ok 1 /riscv64/machine/cangyao-rv64/p3_pcie_nested_bridge_graph`，完整 P3 门禁
退出码为 0，输出 `Cangyao P3 verification passed (QEMU-only)`；`artifacts.sha256`
与 `logs.sha256` 均通过 `sha256sum -c`。本项仍不声称 guest 固件完成 downstream
总线号/BAR/INTx 枚举；该边界在下一节继续补齐。它也不覆盖真实 Root Port 接线、
AIA 完整路由、安全 fuzz、长稳或实体板/silicon。

## 2026-09-27 Linux virtio-balloon 负控 fail 快照复核

历史门禁目录中的 `linux-balloon` 负控曾只记录到
`CANGYAO_BALLOON_LINUX=1`，没有 READY；该目录绑定的是旧的 initramfs/运行快照，不能
直接代表当前脚本状态。使用当前 `scripts/check-cangyao-balloon-linux.sh`、当前
QEMU/OpenSBI/U-Boot/Linux/Buildroot 输入和当前 `tests/data/cangyao-balloon-init` fresh
重跑，正例与无设备负例均退出 0：
`.omo/evidence/cangyao-balloon-fail-repair-20260927/`。

当前负例串口实际包含 `CANGYAO_BALLOON_LINUX=1`、`CANGYAO_BALLOON_BOUND=0` 和
`CANGYAO_BALLOON_READY=1`，正例包含对应的 `BOUND=1` 与 READY；输入、initramfs 和
两侧日志哈希均通过 `sha256sum -c`。因此本条当前 QEMU/Linux 负控为 PASS，不修改
balloon 模型；这不扩展为实体板或 silicon 结论。

## 2026-09-27 PCIe 两层 bridge 配置枚举边界关闭

在上一节 QOM 构造图测试上继续补齐固件式配置路径：先为 Root Port 写入 secondary
bus=1、subordinate bus=2，再为 conventional `pci-bridge` 写入 primary=1、
secondary=2、subordinate=2，并配置两级 memory window。随后通过 bus 2/device 1
读取 EDU 的 `1234:11e8`，写入 BAR0 并读回 EDU ID `0x010000ed`，同时确认
`PCI_INTERRUPT_PIN=1` 和 MSI capability 存在。

fresh 证据目录为 `.omo/evidence/cangyao-nested-bridge-enumeration-20260927/`：
focused QTest 和完整 P3 门禁均退出 0，P3 输出 `machine_wired=31`、总计 368 项；
所有 artifact/log manifest 通过 `sha256sum -c`，证据文件为 mode 0400。该项关闭的是
QEMU 配置空间/下游 BAR 枚举边界；nested EDU 的 legacy INTx→APLIC pending 运行态在
下一节补齐。它不覆盖 MSI 真实 guest 驱动、AIA 完整 hart 陷入、fuzz/长稳或实体板/silicon。

## 2026-09-27 eMMC fail 项与嵌套 PCIe legacy INTx 收口

本轮修复并验证了 eMMC 深审中仍可复现的两个 fail 边界：

- `hw/sd/sd.c` 的通用地址边界检查改为 `addr > limit || length > limit - addr`，
  不再依赖可能溢出的 `addr + length`；RPMB 仍由现有 generic-access guard 拒绝
  未认证 CMD17/CMD24/CMD32/CMD33/CMD38。U-Boot raw RPMB erase 负控现在还必须看到
  `eMMC RPMB: unauthenticated CMD35 rejected`，不是只看命令返回值。
- U-Boot/QEMU fresh replay 退出 0，合法 boot1 最后块擦除后可读回 `ff`，跨分区
  `7ff 2` 保持哨兵且 QEMU trace 有 `OUT_OF_RANGE`，RPMB raw read/write/erase 均拒绝，
  RPMB counter/data 保持不变，随后 Linux READY=1。证据目录为
  `.omo/evidence/cangyao-emmc-fail-repair-20260927/20260926T224333Z-1287483.fkY7IQ/`；
  `artifacts.sha256` 直接绑定 `hw/sd/sd.c`，另有 `build-provenance.sha256` 绑定
  `ninja -C build -v qemu-system-riscv64` 的编译日志、`sd.c`、`hw_sd_sd.c.o` 与
  QEMU binary。

嵌套 PCIe Root Port→conventional bridge→EDU 的 legacy INTx 也已由 focused QTest
和完整 P3 门禁实测：按实际 GPEX `(slot + pin) % 4` 映射，EDU INTx 只置 APLIC source
451，错误 source 450 保持清零；lower 加 APLIC clear 后 source 451 回到 0。证据目录为
`.omo/evidence/cangyao-nested-bridge-intx-20260927/`，focused 与完整 P3 均退出 0，
总计 368 项通过。该结果仍是 QEMU/QTest-only；guest hart 真正陷入、MSI 驱动、完整
AIA、fuzz/长稳和实体板/silicon 仍不在本项范围。

## 2026-09-27 current top-level full gate 15/15 收口

此前 watchdog 观察在 P4 profile sweep 中止步、current profile/matrix 只能独立
兑付的状态，已经由一次 fresh 的单进程 top-level `--full --no-build` 运行收口。
证据目录：`.omo/evidence/cangyao-gates-full-current-20260927/20260927T000922Z-1428595.66o7Tf/`。

- exit 0，`summary.tsv` 中 15/15 lane 全部 `PASS`：dts-sync、P2、P5、profile
  contract、AIA、balloon、ivshmem、vsock、P3、Linux BSP、P4 DTB compatibility、
  emmc-linux、emmc-uboot、P4 profiles、matrix。
- matrix 行记录 `spi-nor=FRESH boot=FRESH emmc-linux=FRESH emmc-uboot=FRESH`；
  eMMC U-Boot lane 与 16 个 P4 profile 均在同一 gate-run 内完成。
- 当前 QEMU binary SHA-256 为
  `a178567de9bff7a9edcf22c8fa1dbd6462734946601b2091766f5a69fd6fc523`；运行期间使用
  `CANGYAO_EMMC_UBOOT_GATE_TIMEOUT=300s`，因此 eMMC 子门禁有明确终止边界。

该结果关闭当前 QEMU aggregate 的 fail/incomplete 记录，但仍严格是 QEMU-only：
不等同于实体板、真实 eMMC SoC 接线、BootROM、掉电/重启持久化、HS200/HS400 或
silicon 验证。

同日还修复了 full gate 的 eMMC lane 可终止性：`scripts/check-cangyao-gates.sh`
现在以 `CANGYAO_EMMC_UBOOT_GATE_TIMEOUT`（默认 `300s`）包住聚合
`emmc-uboot` 子进程。子进程若遇宿主负载导致的阻塞，会记录非零 lane 并继续输出
P4 profile/matrix summary，不再让整个 runner 无终态。watchdog 回归中 dts-sync、P2、
P5、profile-contract、AIA、三个 optional Linux lane、P3、Linux BSP、DTB compat、
emmc-linux 和 emmc-uboot 均 PASS，随后正常进入 16-profile sweep；该次外层观察在
profiles 完成前到达 1800 秒上限，因此不把它记为新的 15/15 full-gate PASS。

随后用当前 QEMU hash `a178567d…` 独立完成 16-profile producer：
`.omo/evidence/cangyao-p4-current-20260927-run1/` 的 `--run-all` 和
`--verify-logs` 均退出 0，输出 `16/16 run identities`。将该 16/16、当前 P3
SPI-NOR、normal Linux baseline 和 emmc-linux log 放入独立 current gate-run 后，
verification matrix 退出 0：`178/178` token-bearing claims redeemed，`368` records
accounted。矩阵证据为 `.omo/evidence/cangyao-current-full-20260927.6pNPuA/`；这
证明当前 binary 的 profile/matrix 兑付链路，但由于不是同一次 top-level `--full`
进程，不把它改写成 top-level full-gate 15/15 结论。

## 2026-09-27 eMMC migration VMState fail closure

本轮新增了 QTest `/riscv64/machine/cangyao-rv64/p2_emmc_migration`，覆盖 eMMC
SDHCI 写入、源端读回、live migration 和目标端读回。初次运行失败，源/目标均报
`Missing section footer for sd-card` / `Section footer error, section_id: 150`。
独立的无 I/O QMP 迁移探针复现同一错误，而 APLIC migration 与普通 SDHCI 控制项通过，
因此故障定位在 eMMC migration stream，而不是测试时序或卡初始化。

根因是 `hw/sd/sd.c` 的 `emmc_extcsd_vmstate` 与 `emmc_rpmb_vmstate` 使用了相同的
`VMStateDescription.name`：均为 `sd-card/ext_csd_modes-state`。现已将 RPMB 子状态
改为唯一的 `sd-card/rpmb-state`，并重新构建 QEMU。

fresh 证据：当前 QEMU SHA-256 为
`082d6fd4dd0b557e849c66207f81d05b74b0592e946e7a147b417e570fb3cd00`；聚焦迁移 QTest
连续 3 次通过，P2 也通过。新的 top-level full gate 目录为
`.omo/evidence/cangyao-gates-emmc-migration-20260927/20260927T010359Z-1507366.yZiCTD/`，
exit 0，15/15 lanes PASS；其中 P2、emmc-linux、emmc-uboot、16/16 P4 profiles
和 matrix 均 PASS，matrix 为 `spi-nor=FRESH boot=FRESH emmc-linux=FRESH
emmc-uboot=FRESH`。

该修复关闭 QEMU eMMC migration fail；结论仍严格限于 QEMU/QTest。实体 eMMC SoC
接线、BootROM 启动、掉电/重启持久化、HS200/HS400 与 silicon/实板验证不在本项内。

## 2026-09-27 matrix 负控 fail 修复与 F4 provenance 收口

本轮修复了验证矩阵负控夹具的两个 fail：诚实基线补齐了矩阵声明的 eMMC Linux
producer 与 `CANGYAO_EMMC_GUESTWRITE_SHA` token；过期成熟度文档夹具改为锚定当前
`guest_driver_datapath` 行并动态减一，避免硬编码旧计数。当前 verifier 在
`--structure-only` 分支前仍检查成熟度文档，因此该负控保持有效。

`scripts/check-cangyao-matrix-negative-controls.sh build/qemu-system-riscv64` 现为
`32 controls passed, 0 failed`。`bash -n` 与 `shellcheck -e SC2016` 通过；未修改
矩阵门禁的兑换语义。

同一 fresh full gate 证据位于
`.omo/evidence/cangyao-f4-scope-final-20260927/20260927T015603Z-1587781.faj46x/`：
16/16 lanes PASS，含 `f4-scope-fidelity` 与 `matrix`；F4 final manifest 收录
20/20 canonical producers，20 个 final sidecar、immutable/final manifest 均为
0400，`sha256sum -c final-manifest.tsv.sha256` 与独立 `--verify` 均通过。结论仍为
QEMU-only，不延伸到实体板、BootROM、掉电持久化或 silicon。

使用该 run 的 `run-manifest.tsv` 重放 matrix 也退出 0：`178/178` token-bearing claims
redeemed，`368` 条记录 accounted。

## 2026-09-27 F4 资源生命周期合同增强与 fresh full gate

本轮继续修复 F4 资源 provenance 的 fail 边界。`scripts/check-cangyao-f4-scope.sh`
现对每个资源 producer 同时校验 record、sidecar、journal、resource manifest 和
checksum：固定权限与普通文件类型、leaf/run identity、继承 dirfd 与 `O_APPEND`、
profile-media 路径及删除结果、listener FD/socket 元数据、唯一且位于末尾的 final
行、cleanup 结果，以及 manifest 内每个相对 artifact 的实际摘要。self-test 增加
journal path 篡改、finalization 后追加和 manifest 摘要伪造负控；并修正 self-test
退出时局部临时目录变量失效的问题。

fresh 证据目录：
`.omo/evidence/cangyao-f4-resource-strong-20260927/20260927T025437Z-1715006.xLuPWT/`。
以当前 QEMU 执行 `scripts/check-cangyao-gates.sh --full --no-build`，退出码 0，
`summary.tsv` 为 16/16 lanes PASS，包含 `f4-scope-fidelity` 和 `matrix`。F4
独立验证为 20/20 canonical producers；`final-manifest.tsv.sha256` 校验通过；
P4 profile `--verify-logs` 为 16/16；P4 self-test 与 F4 self-test 均通过。同一
`run-manifest.tsv` 重放 matrix 为 `178/178` token-bearing claims redeemed、`368`
records accounted。run-directory pointer 为
`.tmp/cangyao-f4-strong-pointer-20260927.vzwFqo`，权限 0600。

成熟度结论：当前 QEMU aggregate 的资源内容/摘要/生命周期校验缺口已收口，但计划
F4 明确列出的 outside-9p、`--socket-path`、stale-log、duplicate-claim、
compatibility-redemption、foreign-run-dir、forged-cleanup 等 adversarial fixture
尚未全部纳入 self-test，因此计划项继续保持未勾选，不宣称 F4 完成。以上全部是
QEMU/QTest-only 证据，不等同于实体板、BootROM、掉电持久化或 silicon 验证。

## 2026-09-27 F4 compatibility-role fail 修复与最终收口

严格身份校验在复核旧 evidence 时发现一个真实 fail：DTB compatibility producer 的
`role` 曾写成 `compatibility`，不符合保留身份合同。现已修复为精确的
`p4-dtb-compat / compatibility / dtb`，并让 final manifest 同时校验 canonical
identity、role/profile/variant 与 fresh run directory。F4 self-test 也已加入并实际
拒绝 outside-9p、`--socket-path`、stale-log、duplicate-claim、
compatibility-redemption、foreign-run-dir、forged-cleanup 夹具。

新的单进程 full gate 证据目录为：
`.omo/evidence/cangyao-f4-role-fixed-20260927/20260927T034529Z-1825672.FxqNTP/`。
退出码 0，16/16 lanes PASS；F4 `--verify` 为 20/20 producers，
`sha256sum -c final-manifest.tsv.sha256` 通过，P4 profile verify 为 16/16，F4/P4
self-test 通过。相同 run-manifest 的 matrix 兑换为 `178/178` claims、`368`
records；独立 matrix negative controls 为 `32 controls passed, 0 failed`。

因此计划 F4 已勾选完成。最终成熟度结论仍严格限定为 QEMU/QTest：不延伸到实体板、
真实 SoC 接线、BootROM、掉电持久化或 silicon 验证。

## 2026-09-27 当前 fail 项复核与计划收口

旧 `linux-balloon` 负控目录曾停在 `CANGYAO_BALLOON_LINUX=1`，但它绑定的是旧
initramfs 快照。用当前 fixture 和当前输入独立重跑，正负两例均退出 0；负例实际包含
`CANGYAO_BALLOON_BOUND=0`、`CANGYAO_BALLOON_READY=1`，证据为
`.omo/evidence/cangyao-balloon-fail-repair-20260927/rerun/20260927T043448Z-1946654/`。
这关闭的是当前 QEMU/Linux 负控 fail，不扩展为实体板结论。

当前生成器与门禁事实为：矩阵文件与生成器字节一致，目录状态总数为
`31/273/54/10`，矩阵为 368 行、`2 admission / 115 identity / 147 transport /
46 guest datapath / 48 external fixture / 10 N/A`，可选兼容 backlog 为 249；P4
合同为 18 runs、17 targets、44 claims，矩阵负控 `32/32`。此前计划中的
`43/116/250` 是旧快照数字，已在计划中标为历史而非当前 fail。

## 2026-09-27 vhost-user-fs fail 项独立关闭

针对专用后端中 `vhost-user-fs-device` / `vhost-user-fs-pci` 过去只有“缺少
chardev”拒绝证据的问题，本轮增加了可复现的 Linux guest datapath checker：
`scripts/check-cangyao-vhost-user-fs-linux.sh` 启动当前 QEMU、`virtiofsd 1.10.0`，
并由临时 initrd 挂载 `cangyao-vfs`。Linux guest 读取宿主 `host-payload`，再写入
`guest-payload`，宿主读回并核对摘要。

Fresh 证据为 `.omo/evidence/cangyao-vhost-user-fs/20260927T045837Z-1992139/`：
串口包含 `CANGYAO_VHOST_USER_FS_LINUX=1`、`MOUNTED=1`、`READY=1`，宿主/guest
摘要一致，`artifacts.sha256` 与 `logs.sha256` 均通过校验，运行结束无残留 QEMU 或
virtiofsd 进程。为支持该路径，`linux/arch/riscv/configs/cangyao_rv64_defconfig`
和对应 `cangyao-p4` Image 已包含并重编译 `CONFIG_FUSE_FS=y`、`CONFIG_VIRTIO_FS=y`。

该记录关闭的是独立运行层面的 vhost-user-fs fail/unknown；统一 16-profile/P4
矩阵仍保留两行 `external_fixture_required`，直到该 checker 作为正式 producer
接入 token、sidecar 与 provenance 合同。结论严格限 QEMU/Linux guest，不延伸到
实体板、宿主生产 sandbox、BootROM 或 silicon。

## 2026-09-27 当前 fail 项修复与 fresh full gate 收口

上一轮统一门禁唯一的运行时 fail 是 `linux-ivshmem` 的 `negative-corrupt`：U-Boot
串口首字节丢失，把 `setenv` 回显成 `etenv`，导致 Linux 未带 `pci=nomsi`，启动卡在
SATA 探测，因而没有到达 ivshmem 负控 marker。`scripts/check-cangyao-ivshmem-linux.sh`
现等待 U-Boot prompt，要求 `setenv` 与 `booti` 的精确回显，并在未确认时重试；四路
CPU 压力下连续两次三案例 replay 均通过，正例、corrupt、missing marker 全部出现。

同一轮的 F4 fail 是 `external-vhost-user-fs` 身份未进入严格白名单；
`scripts/check-cangyao-f4-scope.sh` 现为该保留身份校验精确的
`external / external / vhost-user-fs` 三元组。

最终 fresh 单进程 full gate：
`.omo/evidence/cangyao-gates-vhostfs-20260927-fixed/20260927T065138Z-2188670.rcH6dr/`。
退出码 0，summary 为 `17/17 PASS`，包括 `linux-ivshmem`、`vhost-user-fs`、
`emmc-linux`、`emmc-uboot`、`p4-profiles`、`f4-scope-fidelity` 与 `matrix`。
F4 独立 verify 为 `21/21 canonical producers`，`final-manifest.tsv.sha256` 通过；
矩阵为 368 条记录、`180/180` token-bearing claims，分类为
`2 admission / 115 identity / 147 transport / 46 guest datapath /
48 external fixture / 10 N/A`，可选兼容 backlog 249。门禁结束后无 QEMU 或
virtiofsd 残留进程。

以上仍是 QEMU/QTest/Linux guest 证据，不延伸为实体板 SoC 接线、BootROM、掉电持久化、
宿主生产 sandbox 或 silicon 验证。

## 2026-09-27 vhost-user-vsock 代表模型接入与 F4 路径修复

本轮只晋升一个代表模型 `vhost-user-vsock-pci`，没有把 device/non-transitional
包装层或其他 vsock 变体一并宣称完成。独立 Linux guest 正向路径已记录
`CANGYAO_VSOCK_PROBE_STATUS=0`、`CANGYAO_VSOCK_PAYLOAD_BYTES=21`、精确 payload/reply
以及实际 virtio-vsock sysfs 绑定；缺少宿主 listener 的负例仍要求 connect 失败，证明
不是只看设备枚举。正向 serial log 现在带有 producer provenance sidecar，并由 full
gate 的 matrix/F4 收集。

首次 fresh full gate 暴露的唯一集成 fail 是 F4 收集器把
`optional-categories/vsock/<run-id>/positive/serial.log` 按两层深度搜索，实际路径为
三层，故报告 `expected one vhost-user-vsock log, got 0`；linux-vsock 与 matrix 当时
已经 PASS。`scripts/check-cangyao-f4-scope.sh` 已修正为 `mindepth/maxdepth 3`，并在
同一完整 run 目录上独立 verify 通过：
`.omo/evidence/cangyao-gates-vsock-promote-20260927/20260927T074350Z-2290487.tr7Sec/f4-scope-fidelity-fixed.log`。

该 run 的其余 lane 均已 PASS（包括 `linux-vsock`、`p4-profiles` 与 `matrix`）；同一
run 的 matrix 重放为 `181/181` token-bearing claims、`368` records，分类为
`2 admission / 115 identity / 147 transport / 47 guest datapath / 47 external fixture /
10 N/A`，可选兼容 backlog 仍为 249。F4 独立 verify 为 `22/22 canonical producers`，
final manifest 已包含 `external-vhost-user-vsock`，且 checksum 已由 finalize 生成。
这是 QEMU/QTest/Linux guest 证据；不延伸到实体板、真实 SoC 接线、BootROM、掉电持久化
或 silicon。原始 full-gate 汇总保留了首次 F4 路径 fail，修复后的 fresh full gate 已
重新跑通全部 17 个 lane：
`.omo/evidence/cangyao-gates-vsock-promote-fixed-20260927/20260927T082837Z-2378595.WMwHZf/`。
该 run 的 `summary.tsv` 为 `17/17 PASS`，F4 为 `22/22 canonical producers`，matrix 为
`181/181`，`final-manifest.tsv.sha256` 通过，且结束后无 QEMU/virtiofsd 残留。

## 2026-09-27 vhost-user-rng fail 修复与代表模型接入

首次运行 `vhost-user-rng-pci` 时，QEMU 在 guest 启动前拒绝 vhost-user 后端：
后端只声明 8 个 memory slots，而 Cangyao 当前内存布局需要 15 个。该 fail 已在
`.omo/evidence/cangyao-vhost-user-rng-promote-20260927/20260927T091918Z-2461140/`
保留；根因是后端协议能力声明缺少 `CONFIGURE_MEM_SLOTS`，不是 guest RNG 数据路径失败。
`vhost-device-rng` 现在声明 `MQ | CONFIGURE_MEM_SLOTS`，并由
`scripts/cangyao-vhost-user-rng-backend.patch` 固化可重放修改。

同时修复了一个异步时序问题：`rng_current=virtio_rng.0` 出现时，PCI virtio sysfs 子设备
可能尚未创建。`tests/data/cangyao-vhost-user-rng-init` 现在等待
`0000:00:06.0/virtio*`、driver=`virtio_rng` 后，才读取 `/dev/hwrng` 32 字节并检查非零
数据。独立 fresh 证据为
`.omo/evidence/cangyao-vhost-user-rng-promote-20260927/20260927T093501Z-2468693/`。

该轮将一个代表模型 `vhost-user-rng-pci` 晋升到 `guest_driver_datapath`；device 和其他
包装层仍保持 external。新的 full gate 证据为
`.omo/evidence/cangyao-gates-vhost-user-rng-20260927/20260927T094220Z-2481313.qaiCdE/`：
退出码 0，18/18 lanes PASS；F4 `23/23 canonical producers`，matrix `182/182`
token-bearing claims over 368 records，分类为 `2 admission / 115 identity / 147 transport /
48 guest datapath / 46 external fixture / 10 N/A`，可选兼容 backlog 249，最终 manifest
checksum 通过。新增 RNG 的 guest marker 为 `virtio_rng.0`、`virtio_rng`、32 字节非零
`/dev/hwrng` 读回。证据仍严格限定 QEMU/QTest/Linux guest，不等同于实体板、真实 SoC
接线、BootROM、掉电持久化或 silicon 验证。

## 2026-09-27 vhost-user-scsi fail 项修复与代表模型晋升

首次 `vhost-user-scsi-pci` Linux guest 运行在 vhost-user memory-table 握手阶段失败，
QEMU 日志中的 `vhost_set_mem_table failed: Input/output error` 是后端已断开后的次生报错。
运行时 strace 记录到 QEMU 发送 `SET_FEATURES=0x170000006`，其中 bit 2 为
`VIRTIO_SCSI_F_CHANGE`；rust-vmm `vhost-device-scsi` 不支持动态 LUN 参数变更，因而返回
`invalid parameters`。该根因与上游示例要求 `param_change=off` 一致，不能通过压低
memory-slot 能力掩盖。

修复保持后端原有 `CONFIG` 能力并加入 `CONFIGURE_MEM_SLOTS`，同时在 QEMU 设备参数中明确
`param_change=off`。可重放的外部后端差异记录在
`scripts/cangyao-vhost-user-scsi-backend.patch`；checker、provenance、矩阵、F4 scope 和
negative controls 均已接入，仍只选择 `vhost-user-scsi-pci` 一个代表模型。

独立 Linux guest 绿证据：
`.omo/evidence/cangyao-vhost-user-scsi-promote-20260927-r5/20260927T105326Z-2579583/`。
日志证明 SCSI 磁盘为 `sda`，读取 512 字节，并得到精确 payload
`CANGYAO-SCSI-OK!`（hex `43414e4759414f2d534353492d4f4b21`）；provenance 绑定当前 QEMU
与 producer。后端编译及 `vhost-device-scsi` 单测通过（49 passed, 0 failed）。

矩阵重生成后的分类为 `2 admission / 115 identity / 147 transport / 49 guest datapath /
45 external fixture / 10 N/A`，368 条记录；可选兼容 backlog 为 248（273 − 25）。这仍是
QEMU/QTest/Linux guest 证据，不表示实体板 SoC 接线、真实 eMMC/启动介质、BootROM、掉电持久化
或 silicon 验证。原始 vhost-user-scsi 红证据保留在
`.omo/evidence/cangyao-vhost-user-scsi-promote-20260927/20260927T103546Z-2570587/`。

## 2026-09-27 vhost-user-rng 串口竞态修复

后续 fresh full gate 曾暴露 `CANGYAO_VHOST_USER_RNG_CURRENT=virtio_rng.0` 偶发无法按整行
匹配的问题。原始 serial log 同时证明 `rng_current` 已是 `virtio_rng.0`，但 SMP guest 的
并发 printk 把 marker 拆成了 `CANGY[AO_V...`；另一次运行还显示 virtio sysfs 节点先于
`driver=virtio_rng` 建立。该 fail 是观测边界竞态，不是 vhost-user-rng 后端失败。

fixture 现等待 `virtio_rng` driver symlink，降低信息级 printk，在数据读取完成后以单次
marker burst 输出完整的 current/virtio/driver/bytes/nonzero/ready 集合。两次 standalone
replay 均通过：
`.omo/evidence/cangyao-vhost-user-rng-replay-20260927-r6/20260927T114508Z-2686838/`、
`.omo/evidence/cangyao-vhost-user-rng-replay-20260927-r7/20260927T114540Z-2687297/`。
随后代表性集成 gate 退出 0，12/12 lanes PASS，包含 RNG、SCSI、Linux BSP 和 matrix-structure：
`.omo/evidence/cangyao-gates-vhost-user-scsi-optional-20260927/20260927T114623Z-2687797.pOSbCP/`。
原始 1800 秒 full-gate watchdog 与旧 fixture 的 RNG fail 保留为历史红证据；不将其误报为修复后
full gate 通过。边界仍为 QEMU/QTest/Linux guest，不延伸到实体板或 silicon。

## 2026-09-27 fresh full gate 完成度提升

修复后的 fresh full gate 使用同一 QEMU、同一私有运行目录和当前 RNG/SCSI fixtures，最终
退出码为 0，`19/19` lanes PASS：DTS/P2/P5、AIA、balloon、ivshmem、vsock、vhost-user-rng、
vhost-user-scsi、P3、Linux BSP、DTB compatibility、eMMC Linux/U-Boot、vhost-user-fs、16 个
P4 profiles、F4 scope 与 matrix 均通过。

证据目录：
`.omo/evidence/cangyao-gates-full-maturity-20260927/20260927T115844Z-2719953.a3TA6L/`。
F4 报告 `24/24 canonical producers`，最终 manifest checksum 通过；matrix 报告
`183/183` token-bearing claims，368 条记录分类为 `2 admission / 115 identity /
147 transport / 49 guest datapath / 45 external fixture / 10 N/A`，可选兼容 backlog 249。

这次 full gate 收口了此前历史红证据中的两个 fail：vhost-user-scsi 握手协议不匹配，以及
vhost-user-rng 的 SMP serial marker 竞态。结论仍限 QEMU/QTest/Linux guest，不等同于实体板、
SoC 接线、BootROM、掉电持久化或 silicon 验证。

## 2026-09-27 门禁超时残留 fail 修复

代表性门禁复核时发现一个独立于外设功能的生命周期 fail：外层 `timeout` 向
`check-cangyao-gates.sh` 发送 TERM 后，聚合 shell 退出，但其正在运行的 Linux BSP
子脚本及后代 QEMU 可能继续存活。该问题不会改变 gate 判定，却会污染后续运行并使
“无残留进程”结论失真。

修复位置：`scripts/check-cangyao-gates.sh`。新增 TERM/INT handler，递归遍历当前
门禁 shell 的实际后代 PID，仅向这些后代发送 TERM；不使用宽泛的进程名匹配，避免
误杀调用者已有的 QEMU。正常 gate 判定逻辑不变。

证据：

- 45 秒中断回归在 AIA 之后、Linux BSP 活跃时返回外层 `124`，部分日志保留在
  `.omo/evidence/cangyao-gates-timeout-regression-20260927-r2/20260927T125448Z-2832827.PoyXxI/`；
  随后没有该 run 的 QEMU 或门禁后代进程。
- 2 秒中断回归同样无残留；正常 `--quick --no-build` 返回 `0`，证据为
  `.omo/evidence/cangyao-gates-timeout-regression-20260927-r1/20260927T125407Z-2829262.E1u0F7/`。
- `bash -n`、`shellcheck -e SC2016` 和 `git diff --check` 均通过。

该项关闭的是 QEMU-only 门禁生命周期 fail，不扩展任何实体板、BootROM、掉电或
silicon 结论。
## 2026-09-27 vhost-user-snd fail 修复与证据边界

本轮修复了一个可复现但此前未被分类清楚的外设验证失败：vhost-user-snd 在 Cangyao Linux 启动中会因 `pci=nomsi` 导致声卡 probe 不稳定/超时；同时 rust-vmm sound backend 将 control、event、TX、RX 队列放在共享 worker 路径时会出现 event traffic 让控制/IO 处理失去确定性。

修复内容：

- sound 专用 checker 不再使用 `pci=nomsi`，并以 `migration-safe=on` 关闭机器内置的 00:0c virtio-sound，避免把内置声卡误认成外部 vhost-user 声卡；fixture 沿 sysfs 祖先路径严格确认 `0000:00:06.0`。
- vhost-device-sound 默认使用四个 worker，分别处理 control、event、TX、RX；同时保留 QEMU 所需的 `CONFIGURE_MEM_SLOTS` 协议特性。
- checker 不再把 null backend 的已知 `aplay` period-event 限制伪装成真实扬声器播放成功：它要求 backend 日志同时证明 `NullBackend write stream_id 0` 与 `dropping Output request`，并明确记录 `CANGYAO_VHOST_USER_SND_PLAYBACK=backend-null-no-period-event`。因此本项证明的是 Linux virtio-snd 绑定、控制生命周期和 guest→backend 音频 payload transfer；不证明宿主音频输出或 period elapsed event 完整性。

证据：

- backend 单元测试：24 个库测试、2 个 main 测试、0 个 doctest 失败。
- standalone QEMU/Linux：`r14` 与 `r15` 均通过，证据目录为 `.omo/evidence/cangyao-vhost-user-snd-promote-20260927-r14/20260927T133320Z-2862782` 与 `.omo/evidence/cangyao-vhost-user-snd-promote-20260927-r15/20260927T133339Z-2863122`。
- 当前总门禁集成运行：`.omo/evidence/cangyao-gates-optional-snd-20260927/20260927T133725Z-2864328.AKNAlZ`；sound lane 已通过，Linux BSP lane 尚未结束，故此处不提前宣称完整 gate 通过。

门禁与矩阵已加入 `vhost-user-snd-pci`，F4 canonical producer 从 24 增至 25；该增加不改变“QEMU-only”边界，也不代表真实 Cangyao 板级音频硬件验证。

稳定集成回归：`.omo/evidence/cangyao-gates-optional-snd-r2-20260927/20260927T134645Z-2887264.SQpn7d` 的 dts-sync、P2、P5、profile contract、balloon、ivshmem、vsock、vhost-user-rng、vhost-user-scsi、vhost-user-snd 和 matrix-structure 均 PASS，control-drift 全程 PASS。该 run 是 quick tier，故没有 full matrix evidence/F4 结论；`matrix-evidence=-` 是预期边界，不是漏报。
## 2026-09-27 矩阵负向控制夹具同步修复

vhost-user-snd 晋级后的首次矩阵负向控制运行，发现的是测试夹具遗漏新声音日志，而不是门禁放宽或外设证据失败。已在完整诚实夹具中加入带 provenance 的 `snd.log`，并绑定 `check-cangyao-vhost-user-snd-linux.sh`；没有跳过或削弱任何拒绝控制。重跑结果为 `32 controls passed, 0 failed`，基线接受且所有伪造场景均被拒绝。该结果仍只代表 QEMU/Linux 夹具完整性，不代表实体板或 silicon。

最终一致性检查：相关脚本 `bash -n`、`shellcheck -e SC2016` 与 `git diff --check` 均通过；矩阵结构检查为 368 条记录，分类 `2/115/147/50/44/10`。结构检查仍明确标记为 non-pass，因为它不兑换 guest 证据；不能据此宣称完整矩阵或实体板验证完成。

## 2026-09-27 修复后 fresh full gate

由于宿主默认 `/usr/libexec/virtiofsd` 不存在，未设置环境变量的 full gate 在 runtime preflight 阶段退出 2；这属于环境缺件，不计为代码回归。随后使用已核实存在且可执行的临时 virtiofsd：
`CANGYAO_VIRTIOFSD=/tmp/cangyao-vfs-probe.f5s4Cm/root/usr/libexec/virtiofsd`，重新执行完整 gate。

权威证据目录为 `.omo/evidence/cangyao-gates/20260927T135615Z-2927499.whWfcJ/`：20/20 lanes 全部 PASS，包括 `linux-vhost-user-snd`、Linux BSP、16 个 P4 profiles、F4 scope 与 matrix。F4 为 `25/25 canonical producers`；矩阵 `184/184` token claims 已兑换，368 条记录分类为 `2/115/147/50/44/10`，兼容性 backlog 249。结束后未发现 QEMU、virtiofsd 或 vhost 后端残留。结论仍限 QEMU/QTest/Linux guest，不延伸到实体板、SoC 接线或 silicon。

## 2026-09-27 vhost-user-input 下一类探测

vhost-user-input 作为“宿主输入设备直通”代表类开始推进。首先修复了 rust-vmm `vhost-device-input` 的测试 fail：原 `test_fail_listener` 使用 fd 0，测试运行器中该 fd 不保证可注册 epoll，实际先得到 `CouldNotRegisterInputEvent`，与预期的无效 socket `ServeFailed` 不同。测试 mock 现创建并释放 CLOEXEC/nonblocking eventfd，修复后 backend 单测为 `10 passed, 0 failed`，release build 通过；可重放差异为 `scripts/cangyao-vhost-user-input-backend.patch`。

宿主闭环未被过度宣称：私有 uinput feeder 可编译，但实测打开 `/dev/uinput` 被拒绝；当前设备权限为 `root:root 0600`，且现有 `/dev/input/event*` 是真实宿主设备，不能替代可控私有输入源。因此本轮没有生成 guest datapath/F4 晋级证据，`vhost-user-input` 仍保持 `external_fixture_required`。GPIO mock backend 也因宿主缺少 `libgpiod >= 2`，同时 guest `CONFIG_GPIO_VIRTIO` 未启用，暂不推进为已验证项。

## 2026-09-27 vhost-user-gpio fail 修复与 Linux 闭环

本轮关闭了 vhost-user-gpio 代表类的三个真实 fail：QEMU 初始化阶段的 8/15 memory-slot 限制、backend 单测对旧协议集合的断言，以及 guest 探针误选 Cangyao 内建 GPIO chip。GPIO backend 现在声明 `VhostUserProtocolFeatures::CONFIGURE_MEM_SLOTS`，单测同步后为 `15 passed, 0 failed`，release 构建通过；可重放差异为 `scripts/cangyao-vhost-user-gpio-mock-backend.patch`。

最终证据为 `.omo/evidence/cangyao-vhost-user-gpio-linux/20260927T151503Z-3054418/`：Linux guest 按 label `virtio0` 选择 `/dev/gpiochip5`，看到 4 条 `dummy0...` lines，写入并读回 value `1`；backend 同时记录 `dummy0 set value to 1` 与 `set direction to 1`，producer provenance 已绑定当前 QEMU/checker。结论仅覆盖 QEMU + Linux guest + mock backend 的 vhost-user-gpio-pci 数据路径，不覆盖实体板 GPIO 接线或 silicon。

## 2026-09-27 vhost-user-i2c mock 闭环

为关闭 vhost-user-i2c 的宿主设备依赖，新增 `mock_i2c` feature：复用既有 I2C map/protocol，
但由受控 MockDevice 产生确定性读回数据，不打开宿主 `/dev/i2c-*`。同时修复 backend
缺少 `CONFIGURE_MEM_SLOTS` 的 QEMU 初始化风险，并同步单测协议断言。

验证结果：backend `18 passed, 0 failed`，release 构建通过；Linux 独立内核配置为
`CONFIG_I2C_VIRTIO=y`。证据目录 `.omo/evidence/cangyao-vhost-user-i2c-linux/20260927T153508Z-3089156/`：
guest 通过 `/dev/i2c-9`（adapter name `i2c_virtio at virtio bus 0`）向地址 `0x50` 写入
`010203`，再读回 `01020304`；backend 日志同时记录 write/read 两个 transfer。该结果
覆盖 QEMU + Linux guest + mock backend 数据路径，不代表实体板 I2C 总线、电气时序或 SoC 接线。

## 2026-09-27 vhost-user-i2c 晋级后的 fresh full gate

在 I2C mock 闭环接入矩阵、F4 和顶层 gate 后，使用同一份干净工作树完成了全量复核。
宿主默认 `/usr/libexec/virtiofsd` 不存在；未设置覆盖变量的尝试在 runtime preflight
退出 2，随后使用已核实可执行的
`CANGYAO_VIRTIOFSD=/tmp/cangyao-vfs-probe.f5s4Cm/root/usr/libexec/virtiofsd`
重跑。该环境缺件结果保留为 preflight 记录，不计为代码回归。

权威证据目录：
`.omo/evidence/cangyao-gates-i2c-full-20260927/20260927T155315Z-3126933.lSD2or/`。

- 20/20 个可执行 lane PASS；16/16 P4 profiles PASS，I2C lane 与其他可选类别一起通过。
- F4 scope-fidelity：`26/26 canonical producers`，`--verify` 复核通过，最终 manifest
  checksum 通过。
- verification matrix：368 条记录，185/185 token-bearing claims 已兑换；层级为
  `qemu_admission=2`、`qemu_identity=115`、`qemu_transport=147`、
  `guest_driver_datapath=51`、`external_fixture_required=43`、`not_applicable=10`。
  兼容性 inventory 仍为 249；它不是待补齐的外设数量。
- I2C 证据继续保持边界：Linux `i2c_virtio`、`/dev/i2c-9`、写入 `010203`、读回
  `01020304`，后端 mock 同步记录 write/read；没有扩展为实体板接线、电气时序或 silicon
  结论。

这次 full gate 的结果只证明 QEMU/QTest/Linux guest 与受控后端夹具；它不替代真实
Cangyao 板、BootROM、掉电保持或 silicon 验证。

## 2026-09-27 balloon negative-fixture fail recheck

此前负控日志缺少 `CANGYAO_BALLOON_READY=1`，根因是 init fixture 在无 balloon 设备时
仍等待轮询结束，属于测试夹具时序问题而非 QEMU balloon 实现失败。当前 fixture 已在
设备探测后立即输出结果；独立复核证据为
`.omo/evidence/cangyao-balloon/linux-runs/20260927T163827Z-3218811/`：正例
`BOUND=1/READY=1`，负例 `BOUND=0/READY=1`。该修复只关闭 QEMU-only 负控 fail，不扩展
到实体板内存压力行为。

## 2026-09-28 vhost-user-gpio 晋级

已有独立 GPIO mock 后端闭环证据，本轮将它正式接入 guest datapath、矩阵负控、F4
scope 和顶层 optional gate。代表模型为 `vhost-user-gpio-pci`；同类 device 包装层仍
保留在 `external_fixture_required`，不扩大“每类一个代表模型”的范围。

- 矩阵由 368 条记录中的 `guest_driver_datapath=51 / external_fixture_required=43`
  更新为 `52 / 42`。
- 新 token 为 `CANGYAO_VHOST_USER_GPIO_GET=1`，由 Linux virtio-gpio guest 在
  `/dev/gpiochip5` 对 `dummy0` 完成 set/get 后产生；mock 后端同时记录 direction/value。
- 顶层 full gate 的 F4 canonical producer 目标由 26 提升为 27；GPIO 日志、kernel、guest
  probe、backend、patch 都纳入 runtime artifact/control binding。

当前证据边界仍是 QEMU + Linux guest + mock backend 数据路径，不代表实体板 GPIO 电气
连接、SoC pinmux 或 silicon。

## 2026-09-28 GPIO 晋级后的 fresh full gate

GPIO promotion 已在同一份 fresh full gate 中完成闭环，权威证据目录为：
`.omo/evidence/cangyao-gates-gpio-full-20260928/20260927T165702Z-3270890.kwhPje/`。

- 所有 summary lane PASS；balloon、ivshmem、vsock、vhost-user-rng/scsi/snd/gpio/i2c、
  P3、Linux BSP、DTB compatibility、eMMC Linux/U-Boot、virtio-fs、16/16 P4 profiles、
  F4 和 matrix 均通过。
- F4 scope-fidelity：`27/27 canonical producers`；独立 `--verify` 返回 0；
  `final-manifest.tsv.sha256` 为 `OK`。
- Verification matrix：368 条记录，`186/186` token-bearing claims exact match；
  `qemu_admission=2`、`qemu_identity=115`、`qemu_transport=147`、
  `guest_driver_datapath=52`、`external_fixture_required=42`、`not_applicable=10`。
  可选兼容性 inventory 仍为 249，不能解释为还缺 249 个外设。
- GPIO token 为 `CANGYAO_VHOST_USER_GPIO_GET=1`，来源为 Linux virtio-gpio 的
  `/dev/gpiochip5`/`dummy0` set-get 与 mock backend direction/value 日志。

本轮仍只证明 QEMU/QTest/Linux guest/mock backend；没有把 GPIO 实体接线、pinmux、
板级电气或 silicon 结果混入成熟度数字。

## 2026-09-28 当前 fail 项修复后的 fresh full gate

针对本轮要求“修复 fail 项”的复核没有发现新的运行时红项；以同一当前 QEMU
（`--no-build`）重跑完整 QEMU-only 门禁，权威证据为：
`.omo/evidence/cangyao-gates-fail-repair-20260928/20260927T174816Z-3377877.R86lvi/`。

- 22/22 summary lanes PASS：包含 balloon、ivshmem、vsock、RNG、SCSI、SND、GPIO、I2C、
  Linux BSP、DTB compatibility、eMMC Linux/U-Boot、virtio-fs、P4 profiles、F4 和 matrix。
- `f4-scope-fidelity`：`27/27 canonical producers`，且结果明确为 QEMU-only；
  `final-manifest.tsv.sha256` 独立校验为 `OK`。
- verification matrix：368 条记录，`186/186` token-bearing claims exact match；分类为
  `2/115/147/52/42/10`（admission/identity/transport/guest datapath/external/N/A），
  compatibility inventory 249 仍是可选兼容清单，不是待补齐外设数。
- eMMC Linux 与 U-Boot 两条 lane 均为 PASS；这仍不等价于真实 SoC 接线、BootROM、掉电
  持久化或实体板验证。

本次复核关闭的是当前 QEMU/guest/受控后端门禁中的 FAIL；历史红证据仍保留在各自目录，
不应被重新解释为当前失败，也不把本轮结果扩展为 board/silicon 结论。

## 2026-09-28 vhost-user-SPI 代表外设闭环

- 失败根因在 guest 探针而非 QEMU 或后端：运行时 sysfs 显示控制器驱动为
  `/sys/bus/virtio/drivers/spi_virtio`，探针错误匹配了 `virtio_spi`。仅修正匹配字符串后，
  原始失败场景恢复为成功。
- 独立证据：`.omo/evidence/cangyao-vhost-user-spi-linux-final-20260928/20260927T214715Z-3521162/`；
  Linux 创建 `/dev/spidev6.0`，发送 `a55a`，读回 `0102`，mock backend 记录
  `mock spi transfer len=2`。
- 代表门禁已通过；full run
  `.omo/evidence/cangyao-gates-spi-full-20260928/20260927T220157Z-3595421.u43HHh/`
  的 P3、Linux BSP、DTB、eMMC Linux/U-Boot、virtio-fs、全部可选 lane 和 16/16 P4 profiles 均完成。
- 同一 run 目录的最终修复校验通过：F4 `28/28`，matrix `187/187` exact claims，层级为
  `2/115/147/53/41/10`，compatibility inventory 为 `249`，`final-manifest.tsv: OK`。
  初始 summary 的 F4/matrix FAIL 是两个账本常量遗漏（F4 仍为 27、matrix 未传 SPI log），已修复并独立复核。
- 边界仍为 QEMU + Linux guest + 受控 mock backend，不代表实体 SPI 接线、板级电气、BootROM 或 silicon。

## 当前目标完成边界（2026-09-28）

按已确认的目标——“每类选一个代表模型，完成 QEMU/Linux guest/受控后端闭环”——本轮目标已完成：
full gate 的可执行 lane、16/16 P4 profiles、F4 `28/28` 和 matrix `187/187` 均已独立复核。
这不等于所有模型或所有宿主/实体板能力都完成：矩阵仍有 `41` 条
`external_fixture_required`，另有 `249` 条可选兼容性 inventory；后两者按范围不是当前完成度分母。
VFIO、真实 USB-host/SG_IO、宿主输入权限、实体 SoC 接线、BootROM、掉电保持和 silicon 仍需单独的宿主或硬件验证。

## 2026-09-28 宿主直通与实体板验证准入审计

为推进 VFIO、真实 USB-host/SG_IO、宿主输入权限以及实体板/BootROM/掉电/silicon 项，
新增只读宿主能力审计脚本：
`scripts/check-cangyao-host-passthrough-capabilities.sh`。它只读取节点存在性、类型、
权限和数量，不打开、claim、reset、bind/unbind 或 attach 任何宿主设备。

本次证据目录为：
`.omo/evidence/cangyao-host-passthrough/20260928T005112Z-3712015/`。

- VFIO：`/dev/vfio/vfio` 可见，但没有 VFIO group 节点，保持 `BLOCKED`。
- USB-host：可见可读 USB bus 节点，记为 `CAPABILITY VISIBLE`；没有具体设备选择或
  guest attach，不能记为真实 USB-host 通过。
- SG_IO：没有可读写 `/dev/sg*`，保持 `BLOCKED`。
- 宿主输入：当前进程没有可读 `event*` 节点，且 `/dev/uinput` 不可读写，保持
  `BLOCKED`。
- 实体 SoC 接线、BootROM、掉电保持、silicon：当前工作区没有板卡/串口/电源控制/测量
  工件，均保持 `BLOCKED`；QEMU/Linux 证据不作硬件替代。

详细的外部准入条件和边界见
`docs/cangyao-host-and-board-validation-2026-09-28.md`。本轮没有改变 QEMU-only
成熟度分母，也没有把宿主能力可见性提升为外设功能通过。

QEMU 侧 `scripts/check-cangyao-external-gate.sh` 回归结果为
`models=54 attach=4 gate=50 machine_rejected=0`；其中 4 个 attach 是受控
vhost-user-blk fixture，不是本机 VFIO/USB/SG_IO 直通。

## 2026-09-28 范围确认：仅验收 QEMU 可完成部分

当前验收目标明确限定为 QEMU 可完成的部分：模型/QOM admission、Cangyao 总线与中断
接线、设备拒绝合同、Linux guest 数据路径以及受控 mock/vhost-user 后端。实体板接线、
BootROM、掉电保持和 silicon 不再作为 QEMU 成熟度的阻断项；它们保留在独立硬件工作流
中，不计入当前 QEMU 完成度。

VFIO、真实 USB-host、SG_IO 和宿主输入的“真实设备 attach”需要宿主资源，属于可选的
external fixture；QEMU 侧模型存在性、父总线接线和缺少资源时的明确拒绝已由现有
external gate 覆盖，不因当前宿主没有安全可用设备而降低 QEMU-only 结论。

## 2026-09-28 发布前三项验证完成

发布前约定的三项验证已完成，详细记录见
`docs/cangyao-release-validation-2026-09-28.md`：

1. 当前工作区已生成 16,670 个源文件的 SHA-256 清单和构建依赖记录。
2. 在独立源码快照和全新 `build/` 中完成 2,768/2,768 目标构建；最终 QEMU-only full
   gate 为 23/23 lanes PASS，包含 eMMC、virtio-fs、16 个 P4 profiles、F4 和 matrix。
3. 干净构建通过独立 staging 安装；staging QEMU 成功启动、生成 Cangyao DTB，并枚举
   代表设备，包内产物校验通过。

当前状态可标记为 RC/测试版发布候选。稳定版仍需把当前工作区快照正式提交/归档，并在
一台干净机器上重放构建和启动命令。
