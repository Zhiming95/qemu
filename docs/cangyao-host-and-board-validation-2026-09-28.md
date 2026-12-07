# Cangyao 宿主直通与实体板验证记录（2026-09-28）

## 结论

本轮完成了一个只读、可复现的宿主能力审计，但没有执行任何真实设备直通。审计不会
打开、claim、reset、bind/unbind 或把宿主设备交给 QEMU，因此不能把“节点可见”写成
VFIO、USB-host、SG_IO 或宿主输入数据路径通过。

本记录不是当前 QEMU-only 完成度的阻断清单。按 2026-09-28 范围确认，实体板接线、
BootROM、掉电保持和 silicon 均属于独立硬件工作流；QEMU 目标只验收虚拟模型、总线/中断
接线、拒绝合同和 guest/受控后端闭环。真实宿主设备 attach 也是可选 external fixture，
没有安全目标时不强行占用宿主设备。

权威证据目录：

`.omo/evidence/cangyao-host-passthrough/20260928T005112Z-3712015/`

目录内的 `capabilities.tsv`、`metadata.tsv`、`summary.txt` 和 `artifacts.sha256`
由 `scripts/check-cangyao-host-passthrough-capabilities.sh` 生成。

## 当前宿主结果

QEMU 侧外部门禁回归保持通过：`scripts/check-cangyao-external-gate.sh` 返回
`models=54 attach=4 gate=50 machine_rejected=0`。这里的 `attach=4` 是已有受控
vhost-user-blk fixture，不是本机 VFIO/USB/SG_IO 设备；其余 external model 的拒绝合同
仍然有效。

| 项目 | 结果 | 证据含义 |
| --- | --- | --- |
| VFIO | BLOCKED | `/dev/vfio/vfio` 可见，但没有可供本进程审计的 VFIO group 节点；未打开或分配任何 group。 |
| USB-host | CAPABILITY VISIBLE | `/dev/bus/usb` 下存在可读节点；没有选择、claim、reset 或 attach 具体 USB 设备。 |
| SG_IO | BLOCKED | 没有可读写的 `/dev/sg*` 节点；没有发出 SG_IO ioctl。 |
| 宿主输入 evdev | BLOCKED | 本进程看不到可读的 `/dev/input/event*` 节点；没有读取事件流。 |
| 宿主输入 uinput | BLOCKED | `/dev/uinput` 存在，但当前用户没有读写权限；没有创建虚拟输入设备。 |

“USB-host CAPABILITY VISIBLE”只说明设备节点存在，仍缺少明确的设备 ID、用户授权、
隔离/解绑方案和 guest 读写证据，不能晋级为 `EXTERNAL_ATTACH_VERIFIED`。

## 实体板与 silicon 阻断

| 项目 | 当前状态 | 需要的外部证据 |
| --- | --- | --- |
| SoC/连接器接线 | BLOCKED | 明确的板卡型号/修订、原理图或 pinmux 资料、串口与电源/复位/时钟测量记录。 |
| BootROM | BLOCKED | 板上复位后的 BootROM 串口 trace、真实启动介质布局及每个启动阶段的日志。 |
| 掉电保持 | BLOCKED | 可控断电夹具、断电时刻、恢复上电后的介质校验和重复次数；QEMU reset 不等价。 |
| silicon | BLOCKED | 实体芯片运行日志、时序/PHY/电气测量和可复现的 silicon 回归记录。 |

当前工作区没有这些硬件工件；不能猜测 DTS 属性、寄存器含义、启动介质布局，也不能
把 QEMU/Linux/mock 证据提升为实体板结论。

## 下一步准入条件

1. VFIO：提供明确 PCI BDF、IOMMU group、驱动绑定状态和授权窗口；先做只读枚举，再由
   操作员确认是否允许解绑/绑定，最后运行最小 guest 枚举闭环。
2. USB-host：提供 VID:PID 或 bus/address、可接受的设备占用范围和恢复方案；未指定设备
   前不 attach 宿主 USB。
3. SG_IO：提供可安全占用的 `/dev/sg*` 目标及其对应块设备；先记录只读 inquiry，再运行
   受限的 QEMU `scsi-generic`/`scsi-block` 测试。
4. 宿主输入：由管理员授予最小化 evdev/uinput 权限，并指定测试设备；验证只读事件或
   私有 uinput 设备，不读取/注入用户实际输入。
5. 实体板：提供板卡、串口、电源控制和逻辑分析/示波器条件，按“失败启动阶段优先”
   分开记录接线、BootROM、固件、内核和 rootfs 结果。
