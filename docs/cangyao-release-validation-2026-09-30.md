# Cangyao QEMU 发布包验证（2026-09-30）

## 结论

本轮已形成可持久校验的 QEMU-only 发布包，并从与开发目录隔离的临时工作目录，
使用安装后的 QEMU 和安装资源启动代表性 guest。guest 完成跨 hart APLIC/IMSIC
数据路径，安装包也成功生成 Cangyao DTB。该结论不包含实体板、BootROM 或 silicon。

发布包证据目录：
`.omo/evidence/cangyao-release-bundle-20260930-post-audit/`。

发布级全量门禁证据目录：
`.omo/evidence/cangyao-deep-audit-final-full-green-20260930/20260930T134614Z-338005.6QduA0/`。
该轮 23 个门禁全部通过，包括真实 `virtiofsd` 数据路径、16 个非基线 P4
profile、F4 scope/provenance 合同以及完整 matrix；结论只覆盖 QEMU，不外推到
实体板或 silicon。

## 交付内容

- `source.tar.xz` 与 `source-files.sha256`：当前工作区源码快照及逐文件散列；文件表
  排序，tar owner/group 和时间戳固定。
- `runtime.tar.xz` 与 `runtime-files.sha256`：`meson install --destdir` 生成的完整
  安装运行时及逐文件散列，包含安装后的 `qemu-system-riscv64` 和数据文件。
- `git-head.txt`、`worktree-status.txt`、`submodules.txt`、编译器及 Meson 版本：
  记录快照来源和构建工具。
- `guest.elf`、`guest-boot.log`、`cangyao-rv64.dtb`：独立运行的输入与输出。
- `artifacts.sha256` 与 `artifacts-check.log`：上述交付物的最终完整性校验。

## 固定结果

```text
qemu_sha256=4a41b33b79b3aeb01c3a2c0bbf5cc03bb61376600b8d21263ecfd17df28f0cef
guest_boot=PASS
aia_datapath=PASS
dtb_generation=PASS
full_gate_count=23
full_gate_failures=0
```

源码包与运行时包的散列以发布包中的 `result.env` 和
`artifacts.sha256` 为准。它们由最终源码快照生成，不在本文中复制，避免文档内容
参与源码归档后形成自引用散列。

验证入口：

```sh
scripts/create-cangyao-release-bundle.sh \
    .omo/evidence/cangyao-release-bundle-20260930-post-audit build
cd .omo/evidence/cangyao-release-bundle-20260930-post-audit
sha256sum -c artifacts.sha256
```

`git-head.txt` 标识打包时的基线提交，不代表源码归档与该提交相同。存在未提交
改动时，应以 `source.tar.xz` 和对应散列识别实测源码，不能据此声称从 Git
克隆即可得到相同内容。`.omo` 中的运行状态和证据不属于产品源码。

启动验收也须区分入口：包内 AIA 裸机 guest 验证跨 hart 中断；全量门禁的
`bsp-autoboot` 通过 `-bios` 和 `-kernel` 提供 OpenSBI 和 U-Boot，验证其后的
eMMC 自动启动。两者都不执行独立 BootROM。若发布声明包括从 ROM 复位到 Linux，
应另附使用 `bootrom=` 且不从宿主注入固件的启动记录。
