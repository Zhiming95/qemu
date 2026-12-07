# Cangyao RV32 管理域合同

本文定义 `cangyao-rv64-1.2` 的 QEMU 管理域 ABI。它是苍曜自有虚拟硬件接口，不兼容或冒充任何实体 SoC 的管理 MCU、PMU、DDR 或 NPU 寄存器。本页结果仅代表 QEMU 行为，不代表物理板、硅片、时钟、电源或复位时序验证。

## 拓扑与隔离

管理域包含三个 `rv32i-riscv-cpu`：

| 域 | hart ID | 固件槽 | 控制窗口 | mailbox channel | 响应 IRQ |
| --- | ---: | ---: | ---: | ---: | ---: |
| PMU | `0x100` | `0xff20_0000`–`0xff20_3fff` | `0xff21_0000` | 0 | APLIC source 425 |
| DDR | `0x101` | `0xff20_4000`–`0xff20_7fff` | `0xff22_0000` | 1 | APLIC source 426 |
| NPU | `0x102` | `0xff20_8000`–`0xff20_bfff` | `0xff23_0000` | 2 | APLIC source 427 |

`0xff20_c000`–`0xff20_ffff` 是三域和应用域共同可访问的数据区。整个 64 KiB SRAM 参与 QEMU RAM 保存与迁移。

管理核不是 Linux CPU，也不是通用 DMA master。自动生成的 DTB 仍只包含 hart 0–7，不包含管理核、`remoteproc`、mailbox 或管理 SRAM 节点；OpenSBI 和 Linux 的基础启动不依赖管理固件。QMP/HMP 会看到 8 个 RV64 应用 CPU 和 3 个 RV32 管理 CPU，合计 11 个 QEMU CPU 对象。

## 固件装载与启动

三个 machine 属性分别装载不超过 16 KiB 的 raw little-endian RV32 指令镜像：

```text
-machine cangyao-rv64-1.2,pmu-firmware=/path/pmu.bin
-machine cangyao-rv64-1.2,ddr-firmware=/path/ddr.bin
-machine cangyao-rv64-1.2,npu-firmware=/path/npu.bin
```

镜像在 machine realize 时直接复制到对应固件槽，默认入口为槽首地址。未提供镜像时，该核保持 reset；对未装载固件的域写 `START` 会进入 `FAULT`，不会执行空 SRAM。固件装载不自动启动管理核。

`cangyao-rv64-1.0` 和 `cangyao-rv64-1.1` 不创建设备、管理核或上述 MMIO region，也不接受其为可用管理域的声明。非版本名 `cangyao-rv64` 指向 1.2。

## 控制与状态寄存器

三个控制窗口大小均为 64 KiB，寄存器是 32-bit little-endian；未列出的访问返回 0 或被忽略并记录 guest error。

| Offset | 名称 | 方向 | 语义 |
| ---: | --- | --- | --- |
| `0x00` | `DOMAIN_ID` | RO | PMU=0、DDR=1、NPU=2 |
| `0x04` | `CONTROL` | WO | bit0 `START`、bit1 `RESET`、bit2 `RECOVER`；优先级为 RESET、RECOVER、START |
| `0x08` | `STATUS` | RO | bit0 `RESET_HELD`、bit1 `RUNNING`、bit2 `FW_LOADED`、bit3 `FAULT`、bit4 `BOOTED`、bit5 `STARTING` |
| `0x0c` | `ENTRY` | RW | 仅 reset-held 时可写；必须 4-byte 对齐且位于本域 16 KiB 固件槽 |
| `0x10` | `FAULT` | RW/trigger | 读出 fault code；写非零值立即停止并 reset 该域 |
| `0x14` | `RECOVERY_COUNT` | RO | 成功接受的 `RECOVER` 次数 |
| `0x18` | `BOOT_STATUS` | RW | 运行中写 `0xb0070001` 同时置 `BOOTED`；其它值清 `BOOTED` |
| `0x1c` | `FW_SIZE` | RO | 已装载 raw 固件的字节数，未装载为 0 |
| `0x20` | `RESET_CAUSE` | RO | 1 power-on、2 software reset、3 fault、4 recovery |

`RESET` 清 mailbox、fault 和 boot status，将 PC 恢复为当前入口并保持 halted。`RECOVER` 只在 `FAULT` 状态有效：清 fault、递增 recovery count、复位 CPU 状态并从入口重新执行已装载固件。系统 reset 将三个域恢复为 power-on reset-held 状态，保留已装载固件内容和 `FW_LOADED`。

## Mailbox

mailbox 总窗口为 `0xff24_0000`–`0xff24_ffff`，每域 stride 为 `0x1000`。channel 0/1/2 分别属于 PMU/DDR/NPU。

| Channel offset | 名称 | 语义 |
| ---: | --- | --- |
| `0x00` | `REQUEST` | 应用域写入请求码；管理固件读取 |
| `0x04` | `ARG0` | 请求参数 0 |
| `0x08` | `ARG1` | 请求参数 1 |
| `0x0c` | `DOORBELL` | 写 bit0 置 request-pending，并拉高对应管理核 M-mode software interrupt |
| `0x10` | `RESPONSE` | 管理固件写响应值，同时置 response-valid 并拉高对应 APLIC source |
| `0x14` | `STATUS` | bit0 request-pending、bit1 response-valid |
| `0x18` | `ACK` | 写 bit0 清 request-pending；写 bit1 清 response-valid；可同时写 |

doorbell 和响应都是 level 状态，直到相应 ACK 清除。mailbox 只实现三条固定请求/响应通道，不提供队列、DMA、访问控制、认证或安全隔离；它不是宿主安全边界。

## 验证

```sh
scripts/check-cangyao-p5.sh build/qemu-system-riscv64
```

门禁执行独立 QTest，覆盖 11 CPU/旧版本隔离、三固件槽和共享 SRAM、无固件启动失败、PMU 固件启动与软件 reset、非默认 ENTRY 与 system reset 恢复、DDR 请求/响应及 APLIC source 426、NPU fault reset 与固件重新执行。该证据不扩展为 Linux 驱动或实体板验证。
