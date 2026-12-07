#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Probe every cangyao-rv64 external_dependency model.

Scope, stated honestly.  These models cannot be admitted the way the
runtime_optional set is, because each one refuses to finish realizing until a
resource that lives *outside QEMU* is handed to it: a vhost-user backend, a
VFIO group, a host SG_IO node, a 9p export, an evdev node.  P3 used to account
for them with a host-resource existence test that skips whenever the operator
has not supplied the resource -- on a machine with none of them, that probed
nothing at all.

This harness probes them without needing any of those resources, by asserting
the *gate itself*:

  * the type exists and cangyao-rv64 accepts it onto a real parent bus, and
  * its own realize() runs and refuses, naming the external resource the
    catalog says it needs.

A wrong bus, a missing type, or a model whose external_dependency
classification is a dodge all fail that assertion, because the refusal would
either not happen or would not be the model's own.  Where QEMU ships a usable
backend we go further and realize the device for real (see EXTERNAL_ATTACH
below), which is the same escalation P3 already applies to ivshmem-doorbell via
contrib/ivshmem-server.

Verdicts:
  EXTERNAL_ATTACH_VERIFIED -- realized against a live backend we stood up; the
                              embedded core type and PCI identity were read back.
  EXTERNAL_GATE_VERIFIED   -- reached its own realize and refused, naming the
                              declared external resource.
  MACHINE_REJECTED         -- cangyao-rv64 refuses the type outright, so no
                              host resource could ever make it instantiate.

Transport-independent cores (the "-device" halves of these pairs) have no
reachable transport of their own on cangyao-rv64: virtio-pci is abstract,
virtio-mmio is not pluggable, and the machine's only virtio-pci-bus instances
are already filled by its wired virtio-crypto-pci devices.  Those rows are
therefore probed through their PCI wrapper and say so in the evidence.

This is a QEMU-side model probe.  It is NOT a guest driver proof and NOT a
claim that the device works once its backend is supplied.
"""

import argparse
import json
import os
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import time

ECAM_BASE = 0x0A40000000  # cangyao_rv64.c:81
PCI_VENDOR_ID = 0x00
PCI_CLASS_REVISION = 0x08

SLOT = 6


def ecam_addr(slot, offset, bus=0, func=0):
    return ECAM_BASE + (bus << 20) + (slot << 15) + (func << 12) + offset


class QTest:
    """One isolated cangyao-rv64 machine, driven over qtest + QMP."""

    def __init__(self, qemu, args, timeout=20):
        self.dir = tempfile.mkdtemp(prefix="cangyao-extgate.")
        self.path = os.path.join(self.dir, "qtest.sock")
        self.qmp_path = os.path.join(self.dir, "qmp.sock")
        self.qmp_file = None
        self.proc = subprocess.Popen(
            [qemu, "-machine", "cangyao-rv64,accel=qtest", "-display", "none",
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
            except OSError:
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

    def readl(self, addr):
        return int(self.cmd(f"readl 0x{addr:x}")[0], 16)

    def qmp(self, command, **arguments):
        if self.qmp_file is None:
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
            line = self.qmp_file.readline()
            if not line:
                raise RuntimeError("QMP connection closed")
            reply = json.loads(line)
            if "event" in reply:
                continue
            if "error" in reply:
                raise RuntimeError(reply["error"].get("desc", "QMP error"))
            return reply["return"]

    def close(self):
        for handle in (self.qmp_file, getattr(self, "qmp_sock", None),
                       self.file, self.sock):
            try:
                handle.close()
            except Exception:
                pass
        self.proc.terminate()
        try:
            self.proc.wait(timeout=10)
        except subprocess.TimeoutExpired:
            self.proc.kill()
            self.proc.wait()
        self.proc.stderr.close()
        shutil.rmtree(self.dir, ignore_errors=True)


def read_ecam_ident(qt, slot):
    ident = qt.readl(ecam_addr(slot, PCI_VENDOR_ID))
    klass = qt.readl(ecam_addr(slot, PCI_CLASS_REVISION))
    if ident in (0xFFFFFFFF, 0x00000000):
        raise RuntimeError(f"slot {slot} did not answer ECAM (got 0x{ident:08x})")
    return (f"{ident & 0xFFFF:04x}:{ident >> 16:04x} "
            f"class={klass >> 8:06x}")


def normalise(message, env):
    """Reduce a QEMU refusal to the model's own words.

    Strips the argv echo and the run-specific temporary paths so the recorded
    evidence is stable across runs and machines but still quotes verbatim what
    the model said.
    """
    text = message.strip()
    text = re.sub(r"^qemu-system-\S+:\s*", "", text)
    # "-device foo,bar=baz: real message" / "-fsdev ...: real message"
    text = re.sub(r"^-[a-z-]+ \S+:\s*", "", text)
    for name, value in env.items():
        if value:
            text = text.replace(value, "{" + name + "}")
    # /dev/vhost-vsock and /dev/vhost-scsi are real host nodes, so the strerror
    # QEMU reports depends on whether the running host has them and on the
    # caller's permissions ("No such file or directory" vs "Permission
    # denied").  The evidence that matters is *which* node the model insisted
    # on opening, so keep the path and drop the host-specific tail.
    text = re.sub(r"(Could not open '/dev/vhost-(?:vsock|scsi)'):.*", r"\1",
                  text)
    return text


def run_gate(qemu, args, env, timeout=30):
    """Run one machine that is expected to refuse, and return its refusal.

    A model that realizes does not exit -- it sits in the stopped state
    waiting for a monitor -- so "still running" is itself the answer, and the
    caller must be told the device was accepted rather than left to time out.
    """
    proc = subprocess.Popen(
        [qemu, "-machine", "cangyao-rv64,accel=qtest", "-display", "none",
         "-S"] + args,
        stdout=subprocess.DEVNULL, stderr=subprocess.PIPE,
    )
    try:
        err = proc.communicate(timeout=timeout)[1].decode(errors="replace")
    except subprocess.TimeoutExpired:
        proc.kill()
        proc.communicate()
        raise RuntimeError(
            "QEMU accepted the device with no external resource") from None
    err = err.strip()
    if proc.returncode == 0:
        raise RuntimeError("QEMU accepted the device with no external resource")
    if not err:
        raise RuntimeError(f"QEMU exited {proc.returncode} with no diagnostic")
    return normalise(err.splitlines()[0], env)


def run_attach(qemu, backend, model, wrapper, core, workdir):
    """Stand up a real vhost-user backend and realize the device against it."""
    sock = os.path.join(workdir, "vub.sock")
    image = os.path.join(workdir, "vub.img")
    with open(image, "wb") as handle:
        handle.truncate(16 << 20)
    helper = subprocess.Popen([backend, "-s", sock, "-b", image],
                              stdout=subprocess.DEVNULL,
                              stderr=subprocess.DEVNULL)
    try:
        deadline = time.monotonic() + 15
        while time.monotonic() < deadline and not os.path.exists(sock):
            if helper.poll() is not None:
                raise RuntimeError("vhost-user-blk helper exited early")
            time.sleep(0.05)
        if not os.path.exists(sock):
            raise RuntimeError("vhost-user-blk helper never created its socket")
        qt = QTest(qemu, ["-chardev", f"socket,id=catvub,path={sock}",
                          "-device", f"{wrapper},chardev=catvub,bus=pcie.0,"
                                     f"addr=0x{SLOT:x},id=catvub0"])
        try:
            ident = read_ecam_ident(qt, SLOT)
            got = qt.qmp("qom-get",
                         path="/machine/peripheral/catvub0/virtio-backend",
                         property="type")
            if got != core:
                raise RuntimeError(f"embedded core is {got!r}, expected {core!r}")
            if model == core:
                return ("EXTERNAL_ATTACH_VERIFIED",
                        f"core under {wrapper} against a live "
                        f"contrib/vhost-user-blk backend {ident}")
            return ("EXTERNAL_ATTACH_VERIFIED",
                    f"realized against a live contrib/vhost-user-blk "
                    f"backend {ident}")
        finally:
            qt.close()
    finally:
        helper.terminate()
        try:
            helper.wait(timeout=10)
        except subprocess.TimeoutExpired:
            helper.kill()
            helper.wait()
        for path in (sock, image):
            try:
                os.unlink(path)
            except FileNotFoundError:
                pass


PCIE = f",bus=pcie.0,addr=0x{SLOT:x}"

# Every recipe deliberately withholds exactly one thing: the external resource.
# Everything else the model needs -- its parent bus, its mandatory properties,
# its controller -- is supplied, so the refusal we record can only be the
# external gate and not a setup mistake.
#
# "core" marks a transport-independent model reached through the PCI wrapper
# named in "via", because cangyao-rv64 offers it no other transport.
GATES = {
    # Host SG_IO passthrough: give it a real HBA and a real drive, just not a
    # SCSI generic node.
    "scsi-block": {"args": [
        "-device", f"virtio-scsi-pci{PCIE},id=cathba",
        "-drive", "if=none,id=cat0,file={img},format=raw",
        "-device", "scsi-block,bus=cathba.0,drive=cat0"]},
    "scsi-generic": {"args": [
        "-device", f"virtio-scsi-pci{PCIE},id=cathba",
        "-drive", "if=none,id=cat0,file={img},format=raw",
        "-device", "scsi-generic,bus=cathba.0,drive=cat0"]},

    "u2f-passthru": {"args": ["-device", "u2f-passthru"]},
    "usb-host": {"args": ["-device", "usb-host,hostdevice={nonexistent}/usb"]},

    "vfio-pci": {"args": ["-device", f"vfio-pci,host=0000:ff:1f.7{PCIE}"]},
    "vfio-pci-nohotplug": {"args": [
        "-device", f"vfio-pci-nohotplug,host=0000:ff:1f.7{PCIE}"]},
    # socket is a SocketAddress, which only the JSON -device form can express.
    "vfio-user-pci": {"args": [
        "-device", json.dumps({"driver": "vfio-user-pci",
                               "socket": {"type": "unix",
                                          "path": "{nonexistent}/vfio-user.sock"},
                               "bus": "pcie.0", "addr": f"0x{SLOT:x}"},
                              separators=(",", ":"))]},
}

# vhost-scsi: wwpn names the host target, so supplying it drives the model past
# its property check and into opening /dev/vhost-scsi.
for _model in ("vhost-scsi-pci", "vhost-scsi-pci-non-transitional",
               "vhost-scsi-pci-transitional"):
    GATES[_model] = {"args": [
        "-device", f"{_model},wwpn=naa.5001405cangyao0{PCIE}"]}
GATES["vhost-scsi"] = {"args": [
    "-device", f"vhost-scsi-pci,wwpn=naa.5001405cangyao0{PCIE}"],
    "via": "vhost-scsi-pci"}

# vhost-user: the chardev *is* the external resource, so withholding it is the
# gate.  vhost-user-blk is the exception -- QEMU ships a backend for it, so it
# gets a real attach instead.
_VHOST_USER_BARE = (
    "vhost-user-fs-pci", "vhost-user-gpio-pci", "vhost-user-gpu-pci",
    "vhost-user-i2c-pci", "vhost-user-input-pci", "vhost-user-rng-pci",
    "vhost-user-scsi-pci", "vhost-user-scsi-pci-non-transitional",
    "vhost-user-scsi-pci-transitional", "vhost-user-snd-pci",
    "vhost-user-spi-pci", "vhost-user-test-device-pci",
    "vhost-user-vsock-pci", "vhost-user-vsock-pci-non-transitional",
)
for _model in _VHOST_USER_BARE:
    suffix = ",tag=cat" if _model == "vhost-user-fs-pci" else ""
    GATES[_model] = {"args": ["-device", f"{_model}{suffix}{PCIE}"]}
GATES["vhost-user-vga"] = {"args": ["-device", f"vhost-user-vga{PCIE}"]}

_VHOST_USER_CORES = {
    "vhost-user-fs-device": ("vhost-user-fs-pci", ",tag=cat"),
    "vhost-user-gpio-device": ("vhost-user-gpio-pci", ""),
    "vhost-user-gpu": ("vhost-user-gpu-pci", ""),
    "vhost-user-i2c-device": ("vhost-user-i2c-pci", ""),
    "vhost-user-input": ("vhost-user-input-pci", ""),
    "vhost-user-rng": ("vhost-user-rng-pci", ""),
    "vhost-user-scsi": ("vhost-user-scsi-pci", ""),
    "vhost-user-snd": ("vhost-user-snd-pci", ""),
    "vhost-user-spi-device": ("vhost-user-spi-pci", ""),
    "vhost-user-test-device": ("vhost-user-test-device-pci", ""),
    "vhost-user-vsock-device": ("vhost-user-vsock-pci", ""),
}
for _model, (_wrapper, _suffix) in _VHOST_USER_CORES.items():
    GATES[_model] = {"args": ["-device", f"{_wrapper}{_suffix}{PCIE}"],
                     "via": _wrapper}

# vhost-vdpa: vhostdev names the host character device.
for _model in ("vhost-vdpa-device-pci", "vhost-vdpa-device-pci-non-transitional",
               "vhost-vdpa-device-pci-transitional"):
    GATES[_model] = {"args": [
        "-device", f"{_model},vhostdev={{nonexistent}}/vhost-vdpa{PCIE}"]}
GATES["vhost-vdpa-device"] = {"args": [
    "-device", f"vhost-vdpa-device-pci,vhostdev={{nonexistent}}/vhost-vdpa{PCIE}"],
    "via": "vhost-vdpa-device-pci"}

# vhost-vsock: guest-cid is mandatory before the model will open /dev/vhost-vsock.
for _model in ("vhost-vsock-pci", "vhost-vsock-pci-non-transitional"):
    GATES[_model] = {"args": ["-device", f"{_model},guest-cid=3{PCIE}"]}
GATES["vhost-vsock-device"] = {"args": [
    "-device", f"vhost-vsock-pci,guest-cid=3{PCIE}"], "via": "vhost-vsock-pci"}

# virtio-9p: the fsdev's exported host directory is the external resource.
_FSDEV = ["-fsdev", "local,id=catfs,path={nonexistent}/9p-root,security_model=none"]
for _model in ("virtio-9p-pci", "virtio-9p-pci-non-transitional",
               "virtio-9p-pci-transitional"):
    GATES[_model] = {"args": _FSDEV + [
        "-device", f"{_model},fsdev=catfs,mount_tag=cat{PCIE}"]}
GATES["virtio-9p-device"] = {"args": _FSDEV + [
    "-device", f"virtio-9p-pci,fsdev=catfs,mount_tag=cat{PCIE}"],
    "via": "virtio-9p-pci"}

# virtio-input-host: evdev names the host input node.
GATES["virtio-input-host-pci"] = {"args": [
    "-device", f"virtio-input-host-pci,evdev={{nonexistent}}/event{PCIE}"]}
GATES["virtio-input-host-device"] = {"args": [
    "-device", f"virtio-input-host-pci,evdev={{nonexistent}}/event{PCIE}"],
    "via": "virtio-input-host-pci"}

# QEMU ships contrib/vhost-user-blk, so these four are realized for real.
ATTACH = {
    "vhost-user-blk": ("vhost-user-blk-pci", "vhost-user-blk"),
    "vhost-user-blk-pci": ("vhost-user-blk-pci", "vhost-user-blk"),
    "vhost-user-blk-pci-non-transitional":
        ("vhost-user-blk-pci-non-transitional", "vhost-user-blk"),
    "vhost-user-blk-pci-transitional":
        ("vhost-user-blk-pci-transitional", "vhost-user-blk"),
}


def probe(qemu, backend, model, workdir):
    if model in ATTACH:
        if not backend or not os.access(backend, os.X_OK):
            raise RuntimeError(
                "contrib/vhost-user-blk is required for this model "
                "(build it with: ninja -C build "
                "contrib/vhost-user-blk/vhost-user-blk)")
        wrapper, core = ATTACH[model]
        return run_attach(qemu, backend, model, wrapper, core, workdir)

    recipe = GATES.get(model)
    if recipe is None:
        raise RuntimeError("no external gate recipe is defined for this model")

    image = os.path.join(workdir, "scratch.img")
    if not os.path.exists(image):
        with open(image, "wb") as handle:
            handle.truncate(4 << 20)
    absent = os.path.join(workdir, "absent")
    env = {"img": image, "nonexistent": absent}
    # Plain replacement rather than str.format(): one recipe is a JSON -device
    # clause, whose braces str.format() would try to interpret.
    args = [a.replace("{img}", image).replace("{nonexistent}", absent)
            for a in recipe["args"]]
    refusal = run_gate(qemu, args, env)

    verdict = recipe.get("verdict", "EXTERNAL_GATE_VERIFIED")
    via = recipe.get("via")
    if via:
        return verdict, f"via {via}; refused: {refusal}"
    return verdict, f"refused: {refusal}"


def self_test(qemu):
    """Prove the gate assertion cannot pass vacuously.

    Every recorded verdict rests on run_gate() observing a refusal.  If QEMU
    ever stopped rejecting devices -- or if run_gate() misread a clean start as
    a refusal -- all 55 rows would become meaningless.  Push a model with no
    external dependency at all through the same path: it must realize, and
    run_gate() must say so rather than manufacture a gate.
    """
    control = "virtio-net-pci"
    try:
        refusal = run_gate(qemu, ["-device", f"{control}{PCIE}"], {})
    except RuntimeError as error:
        if "accepted the device with no external resource" in str(error):
            return
        raise RuntimeError(f"control model {control} failed unexpectedly: "
                           f"{error}") from None
    raise RuntimeError(f"control model {control} has no external dependency "
                       f"but was reported as gated: {refusal}")


def load_expected(path):
    expected = {}
    with open(path) as handle:
        for number, line in enumerate(handle, 1):
            if number == 1:
                if line.strip() != "# cangyao-external-gate-matrix-v1":
                    sys.exit(f"{path}:1: wrong matrix header")
                continue
            if number == 2 or not line.strip():
                continue
            fields = line.rstrip("\n").split("\t")
            if len(fields) != 3 or not all(fields):
                sys.exit(f"{path}:{number}: expected model/verdict/evidence")
            if fields[0] in expected:
                sys.exit(f"{path}:{number}: duplicate model {fields[0]}")
            expected[fields[0]] = (fields[1], fields[2])
    return expected


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--qemu", required=True)
    parser.add_argument("--models",
                        help="file listing the models to probe, one per line")
    parser.add_argument("--backend",
                        help="path to contrib/vhost-user-blk/vhost-user-blk")
    parser.add_argument("--expect", help="golden matrix to enforce")
    parser.add_argument("--evidence", help="write the observed matrix here")
    parser.add_argument("--self-test", action="store_true",
                        help="prove the gate assertion is not vacuous")
    args = parser.parse_args()

    if args.self_test:
        self_test(args.qemu)
        print("self-test passed: an ungated model is not reported as gated")
        return

    if not args.models:
        sys.exit("error: --models is required unless --self-test is given")
    with open(args.models) as handle:
        models = [line.strip() for line in handle
                  if line.strip() and not line.startswith("#")]
    if not models:
        sys.exit("error: no models to probe")

    expected = load_expected(args.expect) if args.expect else None
    if expected is not None:
        missing = sorted(set(models) - set(expected))
        extra = sorted(set(expected) - set(models))
        if missing:
            sys.exit(f"error: golden matrix has no row for: {' '.join(missing)}")
        if extra:
            sys.exit(f"error: golden matrix has rows never probed: "
                     f"{' '.join(extra)}")

    workdir = tempfile.mkdtemp(prefix="cangyao-extgate-work.")
    observed = []
    failures = []
    try:
        for model in models:
            try:
                verdict, evidence = probe(args.qemu, args.backend, model,
                                          workdir)
            except Exception as error:  # noqa: BLE001 - reported per model
                failures.append(f"{model}: {error}")
                print(f"not ok - {model}: {error}", flush=True)
                continue
            observed.append((model, verdict, evidence))
            if expected is not None:
                want = expected[model]
                if (verdict, evidence) != want:
                    failures.append(
                        f"{model}: got {verdict} {evidence!r}, "
                        f"expected {want[0]} {want[1]!r}")
                    print(f"not ok - {model}: {verdict} {evidence}", flush=True)
                    continue
            print(f"ok - {model}: {verdict} {evidence}", flush=True)
    finally:
        shutil.rmtree(workdir, ignore_errors=True)

    if args.evidence:
        with open(args.evidence, "w") as handle:
            handle.write("# cangyao-external-gate-matrix-v1\n")
            handle.write("model\tverdict\tevidence\n")
            for row in sorted(observed):
                handle.write("\t".join(row) + "\n")

    if failures:
        for failure in failures:
            print(f"error: {failure}", file=sys.stderr)
        sys.exit(1)
    print(f"probed {len(observed)} external_dependency models")


if __name__ == "__main__":
    main()
