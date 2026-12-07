# 苍曜 RV64：从零开始的 QEMU Linux 启动与验证手册

## 1. 目的与边界

本手册用于在同一工作区中，从源代码构建并验证苍曜 RV64 的软件启动链：

```text
QEMU reset ROM → OpenSBI fw_dynamic.bin → U-Boot → Linux Image
                                               ↘ 运行时生成 DTB
Linux → Buildroot CPIO initramfs (/init) → guest 探针与 I/O 测试
```

这是 **QEMU 仿真验证**。它证明的是当前 `cangyao-rv64` machine、所选
OpenSBI/U-Boot/Linux/Buildroot 产物及脚本能够协同运行；不是实体芯片、开发板、
引脚、电气、时钟复位、物理网络链路或启动介质布局的验证。机器的 Linux 可见硬件
合同由 QEMU 运行时生成的 DTB 给出，不使用也不验证静态 Linux DTS。请先阅读
[苍曜 RV64 数据手册](cangyao-rv64-datasheet.md) 和
[生成 DTB 合同说明](cangyao-linux-dtb-contract.md)。

本手册的唯一成功判据是统一门禁输出：

```text
Cangyao Linux BSP verification passed (QEMU only).
```

## 2. 工作区和产物位置

以下命令以工作区根目录为 `/home/user/gill-me` 为例。根目录并不写死在脚本中，
但四个同级源码目录必须保持这一相对关系：

```text
<workspace>/
├── opensbi/
├── u-boot/
├── linux/
├── buildroot/
└── qemu/
    ├── scripts/check-cangyao-linux-bsp.sh
    └── build/qemu-system-riscv64
```

默认消费下列产物；也可通过统一门禁的 `--opensbi`、`--uboot`、`--kernel`、
`--initrd` 参数，或同名 `CANGYAO_*` 环境变量替换它们。

| 阶段 | 默认文件 |
|---|---|
| OpenSBI | `opensbi/build/platform/generic/firmware/fw_dynamic.bin` |
| U-Boot | `u-boot/build/cangyao-p4/u-boot.bin` |
| Linux | `linux/build/cangyao-p4/arch/riscv/boot/Image` |
| Buildroot | `buildroot/build/cangyao-p4/images/rootfs.cpio.gz` |
| QEMU | `qemu/build/qemu-system-riscv64` |

## 3. 主机前提条件

需要可用的 RISC-V 64 位交叉编译器前缀，且 `${CROSS_COMPILE}gcc` 必须能在
`PATH` 找到。例如：

```sh
export CROSS_COMPILE=riscv64-unknown-linux-gnu-
```

还需要 QEMU 和各门禁实际调用的主机工具：`bash`、`make`、`ninja`、`dtc`、
`fdtget`、`rg`（ripgrep）、`nc`（必须支持 `nc -U`）、`timeout`、`seq`、
`sha256sum`、`dd`、`stat` 和 `mktemp`。若安装了 Linux DT schema 工具
`dt-validate`，DTB 门禁会额外运行 Arasan SDHCI schema 校验；未安装时，脚本会
记录该工具不可用并执行确定性的属性检查。

完整 I/O 门禁必须有 QEMU 的 user 网络后端，也就是构建时启用 libslirp。检查方法：

```sh
cd /home/user/gill-me/qemu
build/qemu-system-riscv64 -netdev help | rg -x user
```

没有输出 `user` 时，P4 扩展 I/O 的双 GEM 测试会在 guest 启动前明确失败。安装对应发行版的
libslirp 开发包后，重新配置当前 QEMU build 目录使 `slirp` 为 enabled，并重建
`qemu-system-riscv64`。当前工作区的已配置 build 使用 `-Dslirp=enabled`；可检查
`build/meson-logs/meson-log.txt`，不要把宿主机上其他 QEMU 的功能当成此 build 的
功能。

下面的 QEMU 首次配置命令只给出当前树的最小目标组合；若项目已有 `build/`，保留其
已有配置并仅确认 slirp 已启用即可：

```sh
cd /home/user/gill-me/qemu
./configure --target-list=riscv64-softmmu --enable-slirp
ninja -C build qemu-system-riscv64
```

## 4. 从源构建每个阶段

先设定共享变量。`MAKEFLAGS` 是可选的；不要把工具链绝对路径写进源码或配置。

```sh
export WORKSPACE=/home/user/gill-me
export CROSS_COMPILE=riscv64-unknown-linux-gnu-
export MAKEFLAGS="-j$(nproc)"
```

### 4.1 构建 OpenSBI

本流程使用 generic platform 的动态信息固件 `fw_dynamic.bin`。它由 QEMU 作为
`-bios` 装入，QEMU 将下一阶段 U-Boot 作为 `-kernel` 提供给该固件。

```sh
cd "$WORKSPACE/opensbi"
make PLATFORM=generic CROSS_COMPILE="$CROSS_COMPILE"
test -s build/platform/generic/firmware/fw_dynamic.bin
```

不要把 `fw_payload.bin` 当作本手册的启动输入；统一门禁使用的是 `fw_dynamic.bin`。

### 4.2 构建 U-Boot

使用仓库中的 `cangyao-rv64_smode_defconfig`，并将输出留在专用目录：

```sh
cd "$WORKSPACE/u-boot"
make O=build/cangyao-p4 ARCH=riscv CROSS_COMPILE="$CROSS_COMPILE" \
    cangyao-rv64_smode_defconfig
make O=build/cangyao-p4 ARCH=riscv CROSS_COMPILE="$CROSS_COMPILE"
test -s build/cangyao-p4/u-boot.bin
```

### 4.3 构建 Linux Image

不要手工替换为通用 `defconfig`。使用仓库提供的
[`build-cangyao-rv64-image`](../../linux/scripts/build-cangyao-rv64-image)；它会选中
`cangyao_rv64_defconfig` 并生成未压缩 `Image`。本手册令输出与统一门禁默认位置一致：

```sh
cd "$WORKSPACE/linux"
O="$WORKSPACE/linux/build/cangyao-p4" \
    CROSS_COMPILE="$CROSS_COMPILE" ./scripts/build-cangyao-rv64-image
test -s build/cangyao-p4/arch/riscv/boot/Image
```

该配置的验证范围包括 RISC-V APLIC/IMSIC、8250 串口控制台、generic PCI host、
Cadence MACB、AHCI、SDHCI、devtmpfs 和 initramfs 支持。具体配置应从生成的
`.config` 读取，而不是由本手册推断。

### 4.4 构建 Buildroot CPIO initramfs

Buildroot 不是独立取代 Linux 的引导阶段：它提供 Linux 启动后的根文件系统、`/init`
以及 guest 探针程序。其苍曜配置指定 CPIO gzip 输出和
`board/cangyao/rootfs-overlay`：

```sh
cd "$WORKSPACE/buildroot"
make O=build/cangyao-p4 \
    BR2_DEFCONFIG=configs/cangyao_rv64_defconfig defconfig
make O=build/cangyao-p4
test -s build/cangyao-p4/images/rootfs.cpio.gz
```

overlay 中的 `/init` 先挂载 devtmpfs，再执行 `/sbin/init`；
`cangyao-guest-check` 会在 init 和 late 两个阶段把机器可读标记写到串口。

### 4.5 构建 QEMU

```sh
cd "$WORKSPACE/qemu"
ninja -C build qemu-system-riscv64
test -x build/qemu-system-riscv64
build/qemu-system-riscv64 -machine help | rg -F cangyao-rv64
build/qemu-system-riscv64 -netdev help | rg -x user
```

预期同时看到冻结的 `cangyao-rv64-1.0`、`cangyao-rv64-1.1`、当前 `cangyao-rv64-1.2` 和指向 1.2
的 `cangyao-rv64` alias。手工快速
验证可继续使用 alias；需要长期可复现的 BSP 验证、保存迁移流或对比不同 QEMU
版本时，应显式传入 `-machine cangyao-rv64-1.2`。

默认 virtio-sound 具有无声 fallback，因此串口、CI 和 `-nodefaults` 场景不要求
宿主安装 PulseAudio/PipeWire/ALSA。若要确定地把 guest 音频接到宿主，例如使用
PipeWire，应同时创建 backend 并传给机器：

```sh
-audiodev pipewire,id=cangyao-audio \
-machine cangyao-rv64-1.2,audiodev=cangyao-audio
```

P4 自动门禁使用 QEMU `wav` backend，不依赖宿主声卡。guest 的 `virtio_snd`/ALSA
向 `00:0c.0` 播放 192000 字节非零 PCM；门禁同时要求该 PCI function 的中断计数
增加，并在 QEMU 退出后核对宿主输出的 RIFF/WAVE 长度和非零采样。该结果仍是
QEMU 虚拟音频数据通路，不代表实体 codec、I2S、功放或扬声器验证。

第二个检查为完整 I/O 门禁所必需；若仅想做 DTB 或基础启动问题定位，仍应记录它是否
可用，不能把缺少 libslirp 的结果解释为 guest GEM 驱动错误。

## 5. 先验证运行时生成 DTB

从 QEMU 根目录运行：

```sh
mkdir -p /tmp/cangyao-dtb-check
scripts/check-cangyao-linux-dtb-contract.sh \
    --output-dir /tmp/cangyao-dtb-check \
    build/qemu-system-riscv64
```

成功时会输出 `Cangyao Linux DTB contract passed (generated DTB only)`，并保留：

```text
/tmp/cangyao-dtb-check/cangyao.dtb
/tmp/cangyao-dtb-check/cangyao.dts
/tmp/cangyao-dtb-check/dumpdtb.log
/tmp/cangyao-dtb-check/dt-validate.log
```

门禁以 `-m 4G -smp 11` 生成 DTB，检查两段 RAM、八个应用 CPU、M/S IMSIC 与 APLIC、
串口、两个 GEM、三个 SDHCI、三个 AHCI，以及 PCIe ECAM 的 S-mode MSI 和 INTx 路由。
它检查的是实际 dump 的 DTB，而不是手写 DTS。

作为 DTB 门禁自身的反例，可运行：

```sh
scripts/check-cangyao-linux-dtb-contract.sh --machine virt \
    --output-dir /tmp/cangyao-dtb-virt-negative \
    build/qemu-system-riscv64
```

此命令**应失败**，因为 `virt` 不满足苍曜的运行时合同。反例成功不是整体成功；随后
仍须执行正向门禁。

## 6. 一键执行完整启动与 I/O 验证

在四个产物均已存在且 QEMU 已启用 libslirp 后，执行：

```sh
cd "$WORKSPACE/qemu"
scripts/check-cangyao-linux-bsp.sh \
    --output-dir /tmp/cangyao-linux-bsp-$(date -u +%Y%m%dT%H%M%SZ)
```

该脚本会：

1. 增量构建默认 QEMU，并在启动前检查 OpenSBI、U-Boot、Linux、initramfs 文件；
2. 对五个输入产物记录 SHA-256；
3. 执行第 5 节的运行时 DTB 合同；
4. 启动一次 normal 模式的完整 guest I/O 测试；
5. 再独立启动一次带 `pci=nomsi` 的完整 guest I/O 测试；
6. 保留每一步输出并只在两次均成功后打印最终成功标记。

因此完整统一门禁会看到 **恰好两次** `OpenSBI v` banner。这是正常的两种中断模式
各自独立启动，不是同一次启动重复执行 OpenSBI。不要再额外运行基础 P4 启动并把它
计入此门禁；两次 P4 扩展 I/O 启动都已包含完整基础 guest probe。

可用下列覆盖参数消费其他已构建产物，而不改脚本：

```sh
scripts/check-cangyao-linux-bsp.sh \
    --qemu /path/to/qemu-system-riscv64 \
    --opensbi /path/to/fw_dynamic.bin \
    --uboot /path/to/u-boot.bin \
    --kernel /path/to/Image \
    --initrd /path/to/rootfs.cpio.gz \
    --output-dir /tmp/cangyao-linux-bsp
```

## 7. 如何阅读统一门禁日志

`--output-dir` 下的 `cangyao-linux-bsp.log` 是首要证据。按下面顺序定位失败阶段，
不要跳过前一阶段直接归因到驱动或外设：

| 观察到的标记 | 已到达阶段 | 失败时优先检查 |
|---|---|---|
| `OpenSBI v` | OpenSBI 已运行 | `fw_dynamic.bin`、QEMU `-bios` 输入 |
| `U-Boot ` | 已转入 U-Boot | `u-boot.bin`、串口、前一阶段传递 |
| `Starting kernel ...` | U-Boot 已执行 `booti` | Image/initramfs 地址与 `fdtcontroladdr` |
| `software IO TLB: mapped ... 64MB` | Linux 早期初始化 | Linux Image 与 RAM/DTB 合同 |
| `Run /init as init process` | Linux 已转入 initramfs | CPIO 文件和 `/init` |
| `Welcome to Buildroot` | `/sbin/init`/getty 已运行 | Buildroot 用户态；这不是 Linux 缺席 |
| `CANGYAO_GUEST_PROBE_PASS` | 基础 guest probe 通过 | 后续 I/O 标记 |
| `CANGYAO_GUEST_IO_PASS` | 当前 normal 或 nomsi I/O 套件通过 | 模式专属 USB 中断证据 |
| 最终 QEMU-only success 行 | 两次完整启动均通过 | 保存完整输出目录 |

脚本还会主动拒绝 `Kernel panic`、`Initramfs unpacking failed`、devtmpfs 无法建立
`/dev/null`、PCIe INTx DTB 路由失败、以及 MACB `pclk`/probe 失败等标记。

### 7.1 基础 guest 探针

每次启动都必须有下列正向标记：

```text
CANGYAO_GUEST_PROBE_ONLINE_CPUS=0-7
CANGYAO_GUEST_PROBE_CPU_OK
CANGYAO_GUEST_PROBE_AIA_OK
CANGYAO_GUEST_PROBE_AIA_INTERRUPTS_OK
CANGYAO_GUEST_PROBE_SERIAL_OK
CANGYAO_GUEST_PROBE_PCIE_OK
CANGYAO_GUEST_PROBE_ETH0_OK
CANGYAO_GUEST_PROBE_AHCI_OK
CANGYAO_GUEST_PROBE_SDHCI_OK
CANGYAO_GUEST_PROBE_DRIVERS_OK
CANGYAO_GUEST_PROBE_PASS
```

其中 `CANGYAO_GUEST_PROBE_AIA_INTERRUPTS=` 保留原始 `/proc/interrupts` 行，要求其中
同时有 `APLIC-MSI-d080000.interrupt-controller`、`ttyS0` 和至少一个正的 hart 计数。
这是 guest 观察到的 AIA 中断投递证据；不要只用 host qtest 或 dmesg 片段替代它。

`CANGYAO_GUEST_PROBE_PCI=` 记录 guest `lspci -n` 的枚举；基础判据包括两个
`1b36:000d` XHCI endpoint 和两个 `1af4:1054` virtio-crypto endpoint。驱动路径标记
应显示 `macb`、`ahci` 与三个 `sdhci-arasan` 绑定。

### 7.2 双 GEM、存储和 USB 数据路径

normal 与 nomsi 两次均要看到 GEM0、GEM1、AHCI、SDHCI0、USB 的
`CANGYAO_GUEST_PROBE_*_IO_OK` 和 `CANGYAO_GUEST_IO_PASS`。

| 项目 | guest 侧正向证据 |
|---|---|
| GEM0 | `CANGYAO_GUEST_IO_GEM0_CONTROLLER=/sys/bus/platform/devices/fe1b0000.ethernet`、`...GATEWAY=10.0.2.2`、正的 `...BYTES_DELTA` |
| GEM1 | `CANGYAO_GUEST_IO_GEM1_CONTROLLER=/sys/bus/platform/devices/fe1c0000.ethernet`、`...GATEWAY=10.0.3.2`、正的 `...BYTES_DELTA` |
| AHCI | 三个控制器均绑定 `ahci`；AHCI0 的 `...AHCI_DEVICE=/dev/...`，并且 guest 记录的 `...AHCI_SHA256` 与 host 后端 SHA-256 一致 |
| SDHCI0 | `...SDHCI0_DEVICE=/dev/...`，并且 guest 记录的 `...SDHCI0_SHA256` 与 host 后端 SHA-256 一致 |
| USB 存储 | `...USB_XHCI_BDF=00:01.0`、`...USB_DEVICE=/dev/...`、`...USB_BLOCK_SYSFS_PATH` 位于该 BDF 下，且 SHA-256 一致 |

网卡名不是稳定 ABI：当前日志可能显示 GEM0 为 `eth1`、GEM1 为 `eth0`。门禁以
platform controller sysfs 路径和各自 QEMU user-network 网关绑定，而非假设接口名称。

normal 启动必须显示：

```text
CANGYAO_GUEST_IO_USB_IRQ_MODE=MSI-X
CANGYAO_GUEST_IO_USB_IRQ_BDF=00:01.0
CANGYAO_GUEST_IO_USB_IRQ_SOURCE=MSI_X_PCI_SYSFS
CANGYAO_GUEST_IO_USB_IRQ_RAW_BEFORE=...
CANGYAO_GUEST_IO_USB_IRQ_RAW_AFTER=...
CANGYAO_GUEST_IO_USB_IRQ_DELTA=<正整数>
```

第二次启动的命令行包含 `pci=nomsi`，且必须显示
`CANGYAO_GUEST_IO_USB_IRQ_MODE=INTx`、`INTX_PCI_SYSFS` 和同样为正的
`USB_IRQ_DELTA`。这两套结果分别覆盖当前 QEMU 下 XHCI USB 存储的 MSI-X 与
INTx 实际传输；不代表所有 PCIe 设备或实体硬件已验证。

## 8. 手工运行、U-Boot 提示符与 `booti`

统一门禁是推荐入口，因为它会计算 initramfs 长度、注入命令、创建临时介质并检查
标记。若需在 `=>` 调试，请知道当前 U-Boot **没有**完成自主启动的持久 `bootcmd`。
看到以下内容并不表示 Linux 已启动：

```text
Net:   No ethernet found.
## Error: "distro_bootcmd" not defined
=>
```

这只说明已到 U-Boot 命令行。`Net: No ethernet found.` 也不是本手册中 Linux GEM
验证的失败判据：基础 P4 只验证 Linux 能枚举 GEM 并绑定 MACB 驱动；只有开启
`CANGYAO_P4_EXTENDED_IO=1` 的 P4 扩展 I/O/统一门禁才验证双 GEM 到 QEMU user-network 网关的实际传输。

为复现脚本的手工 `booti` 上下文，先在 host 上取得 initramfs 的十六进制大小：

```sh
INITRD_HEX=$(stat -c %s "$WORKSPACE/buildroot/build/cangyao-p4/images/rootfs.cpio.gz" | xargs printf '%x')
printf '0x%s\n' "$INITRD_HEX"
```

然后以脚本所用加载位置启动 QEMU；此命令只用于交互调试，不会提供 P4 扩展 I/O 的临时磁盘、
双 user-network 或 USB storage，因此不能代替统一门禁：

```sh
cd "$WORKSPACE/qemu"
build/qemu-system-riscv64 \
  -machine cangyao-rv64 -m 4G -nographic -monitor none -serial stdio \
  -bios "$WORKSPACE/opensbi/build/platform/generic/firmware/fw_dynamic.bin" \
  -kernel "$WORKSPACE/u-boot/build/cangyao-p4/u-boot.bin" \
  -device "loader,file=$WORKSPACE/linux/build/cangyao-p4/arch/riscv/boot/Image,addr=0x90400000,force-raw=on" \
  -device "loader,file=$WORKSPACE/buildroot/build/cangyao-p4/images/rootfs.cpio.gz,addr=0x92200000,force-raw=on"
```

在 U-Boot `=>` 提示符输入（把 `$INITRD_HEX` 替换为上一步打印的值）：

```text
setenv bootargs earlycon=uart8250,mmio,0xfd890000,115200n8 keep_bootcon console=ttyS0,115200
booti 0x90400000 0x92200000:0x<INITRD_HEX> ${fdtcontroladdr}
```

这里的 `${fdtcontroladdr}` 是 U-Boot 当前控制 DTB 地址；本流程不从磁盘加载 DTS/DTB。
看到 `Welcome to Buildroot` 与 `buildroot login:` 后，输入 `root`（通常无密码）即可
进行只读检查：

```sh
uname -a
cat /proc/cmdline
cat /proc/interrupts
ip link
lspci -n
```

手工启动不会自动附加 `cangyao_io=1`，所以不应期待完整 I/O pass 标记。退出 QEMU
可在串口使用 `Ctrl-a x`。

## 9. 分层门禁与反例

### 9.1 基础 P4 guest probe

当只定位启动/DTB/基础驱动时，可运行单次 P4：

```sh
cd "$WORKSPACE/qemu"
scripts/check-cangyao-p4.sh build/qemu-system-riscv64
```

它会启动 OpenSBI→U-Boot→Linux→Buildroot，并验证基础 probe；默认日志位于
`.omo/evidence/cangyao-linux-port/p4-runs/`。它不是完整 P4 扩展 I/O 数据路径验证。

可用显式测试覆盖项确认 host gate 会拒绝缺失 probe；例如：

```sh
CANGYAO_P4_DISABLE_REQUIRED=ETH0 \
  scripts/check-cangyao-p4.sh build/qemu-system-riscv64
```

命令应非零退出，并保留 `boot.log` 路径。支持的基础 probe 名称仅为
`CPU`、`AIA`、`AIA_INTERRUPTS`、`SERIAL`、`PCIE`、`ETH0`、`AHCI`、`SDHCI`、
`DRIVERS`。

### 9.2 单次 P4 扩展 I/O 数据路径及断开反例

单独执行 normal 或 INTx 套件时，必须明确开启 `CANGYAO_P4_EXTENDED_IO=1`：

```sh
cd "$WORKSPACE/qemu"
CANGYAO_P4_EXTENDED_IO=1 CANGYAO_P4_EXTENDED_IO_MODE=normal \
  scripts/check-cangyao-p4.sh build/qemu-system-riscv64

CANGYAO_P4_EXTENDED_IO=1 CANGYAO_P4_EXTENDED_IO_MODE=nomsi \
  scripts/check-cangyao-p4.sh build/qemu-system-riscv64
```

第二条会自动向 kernel bootargs 追加 `pci=nomsi`，不用也不应另行手写部分
`CANGYAO_BOOTARGS`。脚本每次创建 16 MiB 的 AHCI、SDHCI0、USB 临时 raw 后端并在
退出时删除；若需保留排查，设置 `CANGYAO_P4_EXTENDED_IO_KEEP_MEDIA=1`。

normal 套件执行两级 AER 行为验证：首先在热删并同槽重插
`virtio-rng-pci,aer=on` 后，通过 QMP 注入正确型 `BAD_TLP`，要求 Linux 端点
`aer_dev_correctable` 的 `BadTLP` 计数和 root port 的
`aer_rootport_total_err_cor` 均增加，随后端点仍由 `virtio-pci`/`virtio_rng`
绑定且配置空间可读。其次在 `cangyao-rp1` 下冷插 `e1000e`，先完成一次网络传输，
再注入不可纠正 Non-Fatal `UNSUP`；门禁要求端点 `aer_dev_nonfatal` 的 `UnsupReq`
和 root port 的 `aer_rootport_total_err_nonfatal` 均增加，Linux 日志出现 Root Port
link reset 与 `device recovery successful`，且同一接口随后再次产生正向传输字节
增量。这证明 QEMU AER Non-Fatal 投递、Linux e1000e recovery callback、链路复位和
恢复后数据路径的闭环。随后脚本对同一端点注入 Fatal `DLP`：DPC qtest 证明
capability、Trigger/ERR_FATAL reason、Source ID、链路失活、下游配置冻结、W1C
解冻和系统复位清理；Linux 侧要求 `pcie008` DPC port service 绑定，DPC
containment event 增加一次，完成 `device recovery successful`，e1000e 重新 Link
Up 且恢复后网络字节继续增长。同时要求 root port
`aer_rootport_total_err_fatal` 增量为 0，证明 Fatal 仅由 DPC 恢复，没有 AER/DPC
双重恢复。containment 期间端点不可访问，所以 Linux `aer_dev_fatal` 的 DLP 计数
可能保持 0，不能单独作为失败依据。该验证是 QEMU 配置空间、Linux port service
与虚拟数据通路闭环，不宣称实体 PCIe PHY 行为。`nomsi` 套件不执行 AER/DPC
注错，只回归显式 polling/INTx 路径。

下面的反例分别断开一个 QEMU 后端；每条都应令目标 I/O probe 失败、输出
`CANGYAO_GUEST_IO_FAIL`，同时保留其余已选 I/O probe 的 `OK`。这是**已验证的
负向结果**，因此 `check-cangyao-p4.sh` 在逐项确认这些条件后会以状态 0 退出；反之，
任何建立环境、启动 QEMU 或 host gate 自身的失败都必须停止循环：

```sh
for backend in GEM0 GEM1 AHCI SDHCI0 USB; do
  CANGYAO_P4_EXTENDED_IO=1 CANGYAO_P4_EXTENDED_IO_MODE=normal \
    CANGYAO_P4_EXTENDED_IO_DISABLE_BACKEND="$backend" \
    scripts/check-cangyao-p4.sh build/qemu-system-riscv64
done
```

## 10. 证据、清理与故障定位

统一门禁会在指定输出目录保留：

```text
cangyao-linux-bsp.log          总日志和各步骤命令
artifacts.sha256                QEMU/OpenSBI/U-Boot/Linux/initramfs 哈希
generated-dtb/                  cangyao.dtb、cangyao.dts 与 DTB 检查日志
p4-runs/                        每次启动的基础 boot.log
p4-extended-io-runs/            每种中断模式的 boot/QOM/network/哈希证据
```

优先保留整个输出目录，而不是只复制 `PASS` 行。使用 `artifacts.sha256` 将日志绑定到
实际输入版本；QEMU/板级差异、工具链更新或任何一个输入变更后，都应重新运行门禁。

常见症状与下一步：

| 症状 | 首先检查 | 不应作出的推断 |
|---|---|---|
| `OpenSBI v` 缺失 | `fw_dynamic.bin` 存在性、QEMU `-bios` | 不能先归咎 Linux |
| 有 U-Boot 但无 `Starting kernel` | host 注入的 `booti`、Image/initramfs 大小和地址 | 不能认为 Buildroot 有问题 |
| 有 `Starting kernel` 但无 `/init` | Linux Image、生成 DTB、CPIO 文件 | 不能认为是 U-Boot 网络失败 |
| 有 Buildroot 登录但无 guest PASS | `cangyao-guest-check` 标记和前一个失败 probe | `Welcome to Buildroot` 只证明 Linux 用户态已到达 |
| `netdev user` 缺失 | 当前 QEMU build 的 libslirp 配置 | 不能把它报告为 GEM guest 驱动故障 |
| `distro_bootcmd not defined` | 当前 U-Boot 的自主启动尚未实现 | 不能把手工停在 `=>` 当成 Linux 启动成功 |
| normal 成功、nomsi 失败 | 第二次日志中的 `pci=nomsi`、XHCI INTx sysfs/原始 IRQ 行 | 不能用 MSI-X 成功替代 INTx 证据 |

`/tmp` 下由本手册创建的结果目录可在确认不再需要后手工删除，例如：

```sh
rm -rf /tmp/cangyao-linux-bsp-<时间戳> /tmp/cangyao-dtb-check
```

不要删除工作区的 `build/cangyao-p4` 产物来“清理”日志；它们是下一次统一门禁的默认
输入。若确实要做全新构建，请先选择一个新的输出目录或明确清理各组件自己的 build
目录，并重新完成本手册所有正向步骤。

## 11. 覆盖范围总结

本手册完整覆盖当前选定的 QEMU Linux BSP 启动链、运行时 DTB 合同、guest 所见 CPU/
AIA/串口/PCIe/驱动、双 GEM user 网络、AHCI/SDHCI0/USB 读写校验、以及 USB 的
MSI-X 和 INTx 两条路径及其断开反例。

它不覆盖 P3 catalog 中所有 runtime-optional 或 external-dependency QEMU 模型的
Linux 功能，也不覆盖物理板。模型装配范围参见
[P3 设备清单](cangyao-qemu-model-manifest.tsv)；PCIe/USB transport 的较底层 QTest
证据见 [P2 后续验证记录](cangyao-p2-followups.md)。
