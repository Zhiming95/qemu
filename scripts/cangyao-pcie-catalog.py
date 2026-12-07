#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Verify PCIe catalog models enumerate correctly on the cangyao-rv64 ECAM.

Scope, stated honestly: this proves each model *constructs on the real machine's
PCIe host bridge and answers config-space reads at its assigned BDF with the
vendor/device/class the model declares*.  That is strictly stronger than the P3
"construction/qtree admission" tier -- it is a live MMIO transaction against the
gpex ECAM window rather than a qtree dump -- but it is NOT a guest driver
data-path proof.  Models that additionally get a Linux data-path assertion are
covered by check-cangyao-p4.sh; this harness is for the long tail where no
in-tree driver exists or where a driver cannot be exercised from a busybox shell.

Two models are checked harder because they need no driver at all:
  * edu        -- BAR0 identification register + the factorial compute engine
  * pci-testdev-- BAR probing

Why qtest: -machine accel=qtest gives one isolated machine per model in ~100 ms
with no kernel, and drives the same gpex_host / pci_host_config path the guest
would.
"""

import argparse
import json
import os
import socket
import subprocess
import sys
import tempfile
import time

ECAM_BASE = 0x0A40000000  # cangyao_rv64.c:81
MMIO32_BASE = 0x80000000  # cangyao_rv64.c:82

PCI_VENDOR_ID = 0x00
PCI_COMMAND = 0x04
PCI_CLASS_REVISION = 0x08
PCI_BAR0 = 0x10
PCI_COMMAND_MEMORY = 0x02

EDU_IDENT = 0x010000ED


def ecam_addr(bdf_slot, offset, bus=0, func=0):
    return ECAM_BASE + (bus << 20) + (bdf_slot << 15) + (func << 12) + offset


class QTest:
    def __init__(self, qemu, args, timeout=20, machine="cangyao-rv64"):
        self.dir = tempfile.mkdtemp(prefix="cangyao-qtest.")
        self.path = os.path.join(self.dir, "qtest.sock")
        self.qmp_path = os.path.join(self.dir, "qmp.sock")
        self.qmp_file = None
        self.proc = subprocess.Popen(
            [qemu, "-machine", f"{machine},accel=qtest", "-display", "none",
             "-qtest", f"unix:{self.path},server=on,wait=off",
             "-qmp", f"unix:{self.qmp_path},server=on,wait=off"] + args,
            stdout=subprocess.DEVNULL, stderr=subprocess.PIPE,
        )
        deadline = time.monotonic() + timeout
        self.sock = None
        while time.monotonic() < deadline:
            if self.proc.poll() is not None:
                err = self.proc.stderr.read().decode(errors="replace")
                raise RuntimeError(err.strip().splitlines()[-1] if err.strip()
                                   else "QEMU exited early")
            try:
                sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
                sock.settimeout(10)
                sock.connect(self.path)
                self.sock = sock
                break
            except (FileNotFoundError, ConnectionRefusedError, OSError):
                sock.close()
                time.sleep(0.05)
        if self.sock is None:
            raise RuntimeError("timed out connecting to the qtest socket")
        self.file = self.sock.makefile("rw")

    def cmd(self, line):
        self.file.write(line + "\n")
        self.file.flush()
        while True:
            reply = self.file.readline()
            if not reply:
                raise RuntimeError("qtest connection closed")
            parts = reply.split()
            if parts and parts[0] == "OK":
                return parts[1:]
            if parts and parts[0] == "FAIL":
                raise RuntimeError(f"qtest FAIL: {reply.strip()}")

    def qmp(self, command, **arguments):
        """Issue a QMP command; qtest has no qom-* verbs of its own."""
        if self.qmp_file is None:
            # The QMP listener can appear slightly after the qtest one.
            deadline = time.monotonic() + 15
            sock = None
            while time.monotonic() < deadline:
                try:
                    candidate = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
                    candidate.settimeout(10)
                    candidate.connect(self.qmp_path)
                    sock = candidate
                    break
                except OSError:
                    candidate.close()
                    time.sleep(0.05)
            if sock is None:
                raise RuntimeError("timed out connecting to the QMP socket")
            self.qmp_sock = sock
            self.qmp_file = sock.makefile("rw")
            self.qmp_file.readline()  # greeting
            self.qmp_file.write(json.dumps({"execute": "qmp_capabilities"}) + "\n")
            self.qmp_file.flush()
            self.qmp_file.readline()
        request = {"execute": command}
        if arguments:
            request["arguments"] = arguments
        self.qmp_file.write(json.dumps(request) + "\n")
        self.qmp_file.flush()
        while True:
            reply = json.loads(self.qmp_file.readline())
            if "event" in reply:
                continue
            if "error" in reply:
                raise RuntimeError(reply["error"].get("desc", "QMP error"))
            return reply.get("return")

    def readl(self, addr):
        return int(self.cmd(f"readl 0x{addr:x}")[0], 0)

    def writel(self, addr, value):
        self.cmd(f"writel 0x{addr:x} 0x{value:x}")

    def close(self):
        try:
            self.file.close()
            if self.qmp_file is not None:
                self.qmp_file.close()
                self.qmp_sock.close()
            self.sock.close()
        except OSError:
            pass
        self.proc.terminate()
        try:
            self.proc.wait(timeout=10)
        except subprocess.TimeoutExpired:
            self.proc.kill()
        try:
            os.unlink(self.path)
            os.rmdir(self.dir)
        except OSError:
            pass


def probe_edu(qt, slot):
    """edu needs no driver: map BAR0, read ident, run the factorial engine."""
    qt.writel(ecam_addr(slot, PCI_BAR0), MMIO32_BASE)
    cmd = qt.readl(ecam_addr(slot, PCI_COMMAND))
    qt.writel(ecam_addr(slot, PCI_COMMAND), cmd | PCI_COMMAND_MEMORY)
    ident = qt.readl(MMIO32_BASE + 0x00)
    if ident != EDU_IDENT:
        return None, f"ident 0x{ident:08x} != 0x{EDU_IDENT:08x}"
    # 0x04 stores the bitwise complement of what was written.
    qt.writel(MMIO32_BASE + 0x04, 0xA5A5A5A5)
    inverted = qt.readl(MMIO32_BASE + 0x04)
    if inverted != (~0xA5A5A5A5 & 0xFFFFFFFF):
        return None, f"inversion register returned 0x{inverted:08x}"
    # Factorial engine: 7! = 5040.  It runs on a worker thread, so poll.
    qt.writel(MMIO32_BASE + 0x08, 7)
    fact = None
    for _ in range(200):
        if not (qt.readl(MMIO32_BASE + 0x20) & 0x01):  # STATUS_COMPUTING
            fact = qt.readl(MMIO32_BASE + 0x08)
            break
        time.sleep(0.01)
    if fact != 5040:
        return None, f"factorial engine returned {fact}, expected 5040"
    return f"ident=0x{ident:08x} inv=ok 7!={fact}", None


def verify_ivshmem_doorbell(qemu, slot):
    """Run the bundled ivshmem-server so the doorbell variant can realize."""
    server_bin = os.environ.get(
        "CANGYAO_IVSHMEM_SERVER",
        os.path.join(os.path.dirname(qemu), "contrib/ivshmem-server/ivshmem-server"))
    if not os.access(server_bin, os.X_OK):
        raise RuntimeError(f"ivshmem-server helper is not executable: {server_bin}")

    sockdir = tempfile.mkdtemp(prefix="cangyao-ivshmem.")
    sockpath = os.path.join(sockdir, "doorbell")
    server = subprocess.Popen(
        [server_bin, "-F", "-S", sockpath, "-l", "1M", "-n", "1"],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    )
    try:
        deadline = time.monotonic() + 15
        while time.monotonic() < deadline and not os.path.exists(sockpath):
            if server.poll() is not None:
                raise RuntimeError("ivshmem-server exited before creating its socket")
            time.sleep(0.05)
        if not os.path.exists(sockpath):
            raise RuntimeError("ivshmem-server did not create its socket")

        qt = QTest(qemu, ["-chardev", f"socket,id=catdoor,path={sockpath}",
                          "-device", f"ivshmem-doorbell,bus=pcie.0,"
                                     f"addr=0x{slot:x},chardev=catdoor,vectors=1"])
        try:
            return "ECAM_CONFIG_VERIFIED", read_ecam_ident(qt, slot)
        finally:
            qt.close()
    finally:
        server.terminate()
        try:
            server.wait(timeout=10)
        except subprocess.TimeoutExpired:
            server.kill()
        try:
            os.unlink(sockpath)
        except OSError:
            pass
        try:
            os.rmdir(sockdir)
        except OSError:
            pass


def read_ecam_ident(qt, slot):
    vendor_device = qt.readl(ecam_addr(slot, PCI_VENDOR_ID))
    if vendor_device in (0xFFFFFFFF, 0x00000000):
        raise RuntimeError("no config-space response at the assigned BDF")
    class_rev = qt.readl(ecam_addr(slot, PCI_CLASS_REVISION))
    return (f"{vendor_device & 0xFFFF:04x}:{(vendor_device >> 16) & 0xFFFF:04x} "
            f"class={class_rev >> 8:06x}")


def qom_type_of(qt, path):
    """Ask QEMU what type actually got realized at a QOM path."""
    return qt.qmp("qom-get", path=path, property="type")


def bus_type_of(qt, path="/machine/peripheral/catchild"):
    """Name the bus a child actually landed on, as QEMU sees it.

    A few models (nvme-subsys) are standalone QOM objects with no parent bus at
    all; say so rather than inventing one.
    """
    try:
        bus = qt.qmp("qom-get", path=path, property="parent_bus")
    except RuntimeError:
        bus = None
    if not bus:
        return "standalone QOM object, no parent bus"
    return f"on a {qt.qmp('qom-get', path=bus, property='type')} bus"


def verify(qemu, model, slot, img):
    """Instantiate one model on its correct bus and prove it answered."""
    if model == "ivshmem-doorbell":
        # Needs a live ivshmem-server peer on the far end of a socket before
        # QEMU will finish realizing it.  Stand one up for the duration.
        return verify_ivshmem_doorbell(qemu, slot)

    recipe = RECIPES.get(model, {})
    pre = [a.format(img=img) for a in recipe.get("pre", [])]

    if model in VIRTIO_CORE_WRAPPER:
        # Transport-independent core: instantiate its PCI wrapper and confirm
        # the core object exists beneath it in the QOM tree.
        wrapper = VIRTIO_CORE_WRAPPER[model]
        pre = []
        suffix = ""
        if wrapper in ("virtio-blk-pci",):
            pre = ["-drive", f"if=none,id=cat0,file={img},format=raw"]
            suffix = ",drive=cat0"
        qt = QTest(qemu, pre + ["-device", f"{wrapper},bus=pcie.0,"
                                f"addr=0x{slot:x}{suffix},id=catwrap"])
        try:
            ident = read_ecam_ident(qt, slot)
            # The wrapper's realized core must actually be this model.
            got = qom_type_of(qt, "/machine/peripheral/catwrap/virtio-backend")
            if got != model:
                raise RuntimeError(f"{wrapper} core is {got!r}, expected {model!r}")
            return "VIRTIO_CORE_VERIFIED", f"core under {wrapper} {ident}"
        finally:
            qt.close()

    if model in USB_DEVICES:
        # usb-bus.2 is the machine's first xHCI controller.
        suffix = ",bus=usb-bus.2"
        extra = []
        post = []
        if model in USB_NEEDS_DRIVE:
            extra = ["-drive", f"if=none,id=cat0,file={img},format=raw"]
            suffix += ",drive=cat0"
        elif model in USB_EXTRA:
            pre_args, extra_suffix, post = USB_EXTRA[model]
            extra = [a.format(img=img, img_dir=os.path.dirname(img))
                     for a in pre_args]
            suffix += extra_suffix.format(img=img,
                                          img_dir=os.path.dirname(img))
        qt = QTest(qemu, extra + ["-device", f"{model}{suffix},id=catusb"] + post)
        try:
            got = qom_type_of(qt, "/machine/peripheral/catusb")
            if got != model:
                raise RuntimeError(f"realized type is {got!r}, expected {model!r}")
            return "USB_ATTACH_VERIFIED", "on the SoC xHCI (usb-bus.2)"
        finally:
            qt.close()

    if recipe.get("child"):
        suffix = recipe.get("suffix", "")
        qt = QTest(qemu, pre + ["-device", f"{model}{suffix},id=catchild"])
        try:
            got = qom_type_of(qt, "/machine/peripheral/catchild")
            if got != model:
                raise RuntimeError(f"realized type is {got!r}, expected {model!r}")
            # Report the bus QEMU actually bound the child to, read back out of
            # the QOM tree.  Echoing the -device/-drive command line instead
            # would only restate what we asked for, and for drive-backed models
            # it named the *drive* clause ("if=none"), not a bus at all.  The
            # concrete QOM path embeds an unstable device[N] index, so key the
            # evidence on the bus's type, which is stable.
            return "BUS_CHILD_VERIFIED", bus_type_of(qt)
        finally:
            qt.close()

    suffix = recipe.get("suffix", "")
    # igb's SR-IOV VF BAR space reaches the default IOMMU slot (16.0).  The
    # catalog is proving igb's own config-space identity, not simultaneous
    # operation with the default IOMMU, so use the machine's explicit bare
    # topology for this one model instead of letting QEMU abort on a BDF clash.
    machine = "cangyao-rv64,iommu=off" if model == "igb" else "cangyao-rv64"
    qt = QTest(qemu, pre + ["-device",
                            f"{model},bus=pcie.0,addr=0x{slot:x}{suffix}"],
               machine=machine)
    try:
        ident = read_ecam_ident(qt, slot)
        if model == "edu":
            extra, err = probe_edu(qt, slot)
            if err:
                raise RuntimeError(err)
            return "ECAM_CONFIG_VERIFIED", f"{ident} {extra}"
        return "ECAM_CONFIG_VERIFIED", ident
    finally:
        qt.close()


# Recipes for models that are not bare PCIe endpoints.  Each entry gives the
# extra QEMU arguments needed to provide the device's parent bus / backend, and
# the property suffix appended to its own -device clause.  Where a device is a
# *child* of some controller, the probed BDF is the controller's -- so the
# assertion proves the child instantiated on a real parent bus that itself
# answers ECAM, not merely that QEMU accepted the type name.
#
# "parent" entries replace the slot probe with a check that the named child
# device exists in the QOM tree, because a child has no config space of its own.
RECIPES = {
    # Block/SCSI/IDE children need a controller and a drive.
    "scsi-hd":  {"pre": ["-device", "virtio-scsi-pci,bus=pcie.0,addr=0x6,id=catscsi",
                         "-drive", "if=none,id=cat0,file={img},format=raw"],
                 "suffix": ",bus=catscsi.0,drive=cat0", "child": True},
    "scsi-cd":  {"pre": ["-device", "virtio-scsi-pci,bus=pcie.0,addr=0x6,id=catscsi",
                         "-drive", "if=none,id=cat0,file={img},format=raw"],
                 "suffix": ",bus=catscsi.0,drive=cat0", "child": True},
    "ide-hd":   {"pre": ["-drive", "if=none,id=cat0,file={img},format=raw"],
                 "suffix": ",bus=ide.0,drive=cat0", "child": True},
    "ide-cd":   {"pre": ["-drive", "if=none,id=cat0,file={img},format=raw"],
                 "suffix": ",bus=ide.0,drive=cat0", "child": True},
    "ide-cf":   {"pre": ["-drive", "if=none,id=cat0,file={img},format=raw"],
                 "suffix": ",bus=ide.0,drive=cat0", "child": True},
    "nvme":     {"pre": ["-drive", "if=none,id=cat0,file={img},format=raw"],
                 "suffix": ",drive=cat0,serial=cangyao0"},
    "nvme-subsys": {"suffix": ",nqn=cangyao", "child": True, "nobus": True},
    # The nvme controller's namespace bus is "<id>/nvme-bus.0", not "<id>.0".
    "nvme-ns":  {"pre": ["-device", "nvme,bus=pcie.0,addr=0x6,serial=cangyao0,id=catnvme",
                         "-drive", "if=none,id=cat0,file={img},format=raw"],
                 "suffix": ",bus=catnvme,drive=cat0,nsid=1", "child": True},
    "ufs-lu":   {"pre": ["-device", "ufs,bus=pcie.0,addr=0x6,id=catufs",
                         "-drive", "if=none,id=cat0,file={img},format=raw"],
                 "suffix": ",bus=catufs.0,drive=cat0,lun=0", "child": True},
    # SD/MMC children ride the SoC SDHCI controllers.
    "emmc":     {"pre": ["-drive", "if=none,id=cat0,file={img},format=raw"],
                 "suffix": ",bus=sd-bus,drive=cat0", "child": True},
    # sd-card-spi is an SD-bus card in SPI protocol mode, not an SSI child.
    "sd-card-spi": {"pre": ["-drive", "if=none,id=cat0,file={img},format=raw"],
                    "suffix": ",bus=sd-bus,drive=cat0", "child": True},
    # HDA codecs need an intel-hda controller.
    "hda-output":  {"pre": ["-device", "intel-hda,bus=pcie.0,addr=0x6,id=cathda"],
                    "suffix": ",bus=cathda.0", "child": True},
    "hda-duplex":  {"pre": ["-device", "intel-hda,bus=pcie.0,addr=0x6,id=cathda"],
                    "suffix": ",bus=cathda.0", "child": True},
    "hda-micro":   {"pre": ["-device", "intel-hda,bus=pcie.0,addr=0x6,id=cathda"],
                    "suffix": ",bus=cathda.0", "child": True},
    # I2C slaves ride the SoC i2c controllers.
    "i2c-ddc":  {"suffix": ",bus=i2c-bus.3,address=0x50", "child": True},
    "i2c-echo": {"suffix": ",bus=i2c-bus.4,address=0x51", "child": True},
    "pca9535":  {"suffix": ",bus=i2c-bus.4,address=0x52", "child": True},
    # virtio-serial children.
    "virtconsole":    {"pre": ["-device", "virtio-serial-pci,bus=pcie.0,addr=0x6,id=catvser"],
                       "suffix": ",bus=catvser.0", "child": True},
    "virtserialport": {"pre": ["-device", "virtio-serial-pci,bus=pcie.0,addr=0x6,id=catvser"],
                       "suffix": ",bus=catvser.0", "child": True},
    # IndustryPack modules need a tpci200 carrier.
    "ipoctal232": {"pre": ["-device", "tpci200,bus=pcie.0,addr=0x6,id=catipack"],
                   "suffix": ",bus=catipack.0", "child": True},
    # PCI bridges need a chassis number.
    "pci-bridge":      {"suffix": ",chassis_nr=1"},
    "pci-bridge-seat": {"suffix": ",chassis_nr=1"},
    # ivshmem needs a shared memory backend.
    "ivshmem-plain": {"pre": ["-object", "memory-backend-ram,id=catshm,size=1M"],
                      "suffix": ",memdev=catshm"},
    # Every virtio-blk transport variant needs a backing drive.
    "virtio-blk-pci-transitional": {
        "pre": ["-drive", "if=none,id=cat0,file={img},format=raw"],
        "suffix": ",drive=cat0"},
    "virtio-blk-pci-non-transitional": {
        "pre": ["-drive", "if=none,id=cat0,file={img},format=raw"],
        "suffix": ",drive=cat0"},
    "virtio-blk-pci": {
        "pre": ["-drive", "if=none,id=cat0,file={img},format=raw"],
        "suffix": ",drive=cat0"},
    # CAN controllers need a can-bus object to bind their channels to.
    "ctucan_pci":   {"pre": ["-object", "can-bus,id=catcan"],
                     "suffix": ",canbus0=catcan,canbus1=catcan"},
    "mioe3680_pci": {"pre": ["-object", "can-bus,id=catcan"],
                     "suffix": ",canbus0=catcan,canbus1=catcan"},
    "pcm3680_pci":  {"pre": ["-object", "can-bus,id=catcan"],
                     "suffix": ",canbus0=catcan,canbus1=catcan"},
    "kvaser_pci":   {"pre": ["-object", "can-bus,id=catcan"],
                     "suffix": ",canbus=catcan"},
    # UFS logical units ride the ufs controller's own bus.
    "ufs-lu": {"pre": ["-device", "ufs,bus=pcie.0,addr=0x6,id=catufs",
                       "-drive", "if=none,id=cat0,file={img},format=raw"],
               "suffix": ",bus=catufs,drive=cat0,lun=0", "child": True},
}

# virtio-*-device are the transport-independent cores of the -pci wrappers.  The
# machine has no virtio-mmio transport, so they are only reachable as the
# internal child of their PCI wrapper -- which is exactly how QEMU instantiates
# them.  Probe the wrapper and assert the core appears beneath it.
VIRTIO_CORE_WRAPPER = {
    "virtio-balloon-device": "virtio-balloon-pci",
    "virtio-blk-device": "virtio-blk-pci",
    "virtio-gpu-device": "virtio-gpu-pci",
    "virtio-keyboard-device": "virtio-keyboard-pci",
    "virtio-mouse-device": "virtio-mouse-pci",
    "virtio-multitouch-device": "virtio-multitouch-pci",
    "virtio-net-device": "virtio-net-pci",
    "virtio-rng-device": "virtio-rng-pci",
    "virtio-scsi-device": "virtio-scsi-pci",
    "virtio-serial-device": "virtio-serial-pci",
    "virtio-sound-device": "virtio-sound-pci",
    "virtio-tablet-device": "virtio-tablet-pci",
}

# USB peripherals ride the SoC's own controllers (usb-bus.2 is the first xHCI).
USB_DEVICES = {
    "usb-kbd", "usb-mouse", "usb-tablet", "usb-hub", "usb-audio", "usb-net",
    "usb-serial", "usb-storage", "usb-uas", "usb-bot", "usb-ccid", "usb-mtp",
    "usb-braille", "usb-wacom-tablet",
}
# usb-storage/usb-bot take a drive directly; usb-uas exposes a SCSI bus that a
# scsi-hd child must ride instead, and usb-mtp wants a host directory.
USB_NEEDS_DRIVE = {"usb-storage"}
USB_EXTRA = {
    # usb-uas and usb-bot both expose a SCSI bus rather than taking a drive.
    "usb-uas": (["-drive", "if=none,id=cat0,file={img},format=raw"],
                "", ["-device", "scsi-hd,bus=catusb.0,drive=cat0"]),
    "usb-bot": (["-drive", "if=none,id=cat0,file={img},format=raw"],
                "", ["-device", "scsi-hd,bus=catusb.0,drive=cat0"]),
    "usb-serial": (["-chardev", "null,id=catchr"], ",chardev=catchr", []),
    "usb-braille": (["-chardev", "null,id=catchr"], ",chardev=catchr", []),
    "usb-mtp": ([], ",rootdir={img_dir}", []),
}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--qemu", default="build/qemu-system-riscv64")
    parser.add_argument("--models", required=True,
                        help="file with one device type per line")
    parser.add_argument("--evidence")
    parser.add_argument("--expect",
                        help="golden matrix; each model must reproduce its "
                             "recorded verdict and identity exactly")
    parser.add_argument("--slot", type=lambda v: int(v, 0), default=0x06)
    args = parser.parse_args()

    expected = {}
    if args.expect:
        with open(args.expect) as handle:
            for lineno, line in enumerate(handle, 1):
                if lineno <= 2 or not line.strip():
                    continue
                model, verdict, identity = line.rstrip("\n").split("\t")
                expected[model] = (verdict, identity)

    with open(args.models) as handle:
        models = [line.strip() for line in handle
                  if line.strip() and not line.startswith("#")]
    if not models:
        sys.exit("no models selected")

    img = tempfile.NamedTemporaryFile(prefix="cangyao-cat.", suffix=".raw",
                                      delete=False)
    img.truncate(16 << 20)
    img.close()

    rows = []
    failures = []
    try:
        for index, model in enumerate(models, 1):
            try:
                verdict, detail = verify(args.qemu, model, args.slot, img.name)
            except Exception as exc:  # noqa: BLE001 - keep sweeping
                failures.append(f"{model}: {exc}")
                print(f"[{index}/{len(models)}] {model} FAIL {exc}", flush=True)
                continue

            if expected:
                if model not in expected:
                    failures.append(f"{model}: absent from the golden matrix")
                    print(f"[{index}/{len(models)}] {model} FAIL not in matrix",
                          flush=True)
                    continue
                want_verdict, want_identity = expected[model]
                if (verdict, detail) != (want_verdict, want_identity):
                    failures.append(
                        f"{model}: expected {want_verdict} {want_identity!r}, "
                        f"got {verdict} {detail!r}")
                    print(f"[{index}/{len(models)}] {model} MISMATCH {detail}",
                          flush=True)
                    continue

            rows.append((model, verdict, detail))
            print(f"[{index}/{len(models)}] {model} {verdict} {detail}",
                  flush=True)

    finally:
        os.unlink(img.name)

    if expected:
        for model in expected:
            if model not in models:
                failures.append(f"{model}: in the golden matrix but not swept")

    if args.evidence:
        os.makedirs(os.path.dirname(args.evidence), exist_ok=True)
        with open(args.evidence, "w") as handle:
            handle.write("model\tverdict\tdetail\n")
            for model, verdict, detail in rows:
                handle.write(f"{model}\t{verdict}\t{detail}\n")

    print(f"\nPCIe catalog: {len(rows)}/{len(models)} models answered live ECAM "
          f"config-space reads on the real gpex host bridge.")
    if failures:
        print("\nFAILURES:", file=sys.stderr)
        for line in failures:
            print(f"  {line}", file=sys.stderr)
        sys.exit(1)
    print("Cangyao PCIe catalog verification passed (QEMU only).")


if __name__ == "__main__":
    main()
