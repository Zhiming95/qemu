# Cangyao Linux ivshmem-plain verification

This is a QEMU-only end-to-end check. It boots the existing
`linux/build/cangyao-pvpanic/arch/riscv/boot/Image` and Buildroot
`rootfs.cpio.gz`, adds one `ivshmem-plain` PCI function, and exchanges bytes
through a private host backing file.

The test does not claim a Linux ivshmem kernel-driver datapath. The guest
userspace probe finds PCI vendor/device `1af4:1110` in sysfs, reads the BAR
table from the same PCI function's `resource` file, and maps the discovered
`resource2` BAR. BAR2 is the shared-memory region described by
[`docs/specs/ivshmem-spec.rst`](specs/ivshmem-spec.rst). The plain model uses a
host memory backend and has no peer/doorbell interrupt service in this test.

## Run

From the QEMU repository:

```sh
./scripts/check-cangyao-ivshmem-linux.sh
```

The script uses the Buildroot cross compiler by default:

```text
../buildroot/output/host/bin/riscv64-linux-gcc
```

Paths and the timeout can be overridden with `CANGYAO_QEMU`,
`CANGYAO_KERNEL`, `CANGYAO_INITRD`, `CANGYAO_CROSS_COMPILE`, and
`CANGYAO_IVSHMEM_TIMEOUT`. A run creates a timestamped directory under
`.omo/evidence/cangyao-ivshmem/linux-runs/`; it records input and per-case
SHA-256 files, serial/QEMU logs, the generated initramfs, and the backing
files. Temporary staging and socket directories are removed by the script's
exit trap.

## Cases and acceptance

The positive case creates a 4 KiB private backing file containing:

```text
CANGYAO-IVSHMEM-CHALLENGE-v1
```

The guest validates those bytes through mapped BAR2, then writes:

```text
CANGYAO-IVSHMEM-RESPONSE-v1
```

The host polls the backing file and compares the response bytes exactly. The
guest also reports the PCI BDF, the BAR2 resource path, and the resource span;
no guest physical BAR address is assumed.

Two negative controls are required:

* `negative-corrupt` supplies a different challenge and requires the guest to
  report `CANGYAO_IVSHMEM_FAILURE=challenge-mismatch`, return status 1, and
  leave the backing file byte-for-byte unchanged.
* `negative-missing` boots the same guest initramfs without the ivshmem device
  and requires `CANGYAO_IVSHMEM_FAILURE=device-missing`, status 1, and an
  unchanged host backing file.

The init fixture exits PID 1 after reporting the probe status. That produces
the expected Linux PID-1 failure after the relevant marker; the launcher uses
`-action panic=none` and stops QEMU after collecting the evidence. This is
intentional test control, not a claim that a production init should exit.

## Scope

The result proves the Cangyao QEMU machine, its PCI enumeration, Linux sysfs
resource exposure, userspace BAR2 mapping, and host/guest data visibility in
QEMU. It does not validate physical-board PCI wiring, a Linux ivshmem driver,
or interrupt/doorbell behavior. No canonical verification matrix or gate is
changed by this check.

## Independent verification

The main-agent run at
`.omo/evidence/cangyao-ivshmem/parent-review/20260912T084848Z-2175731/`
passed the positive and both negative cases. On 2026-09-13 the input/source
and per-case log hashes were revalidated against the current files. The
positive backing file contains the exact guest response; negative backing
files remain unchanged and their guest logs report probe status 1.
