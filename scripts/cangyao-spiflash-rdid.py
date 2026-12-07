#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Prove every m25p80 SPI-NOR model answers JEDEC RDID through a real PL022.

Why qtest rather than a Linux boot: the machine wires no chip-select GPIO to
the PL022 SSI buses, and hw/ssi/ssi.c ssi_transfer() broadcasts each byte to
every child of a bus and ORs the replies, so only ONE flash per bus is
decodable.  Nor can the six buses be filled independently: they are all named
"ssi" (hw/ssi/pl022.c:292) and qbus_find() (system/qdev-monitor.c:503) resolves
both "bus=ssi" and any absolute path to the first match, with no index syntax,
so buses 2..6 are unreachable from the command line.  A Linux boot could
therefore cover exactly ONE of the 137 models -- 137 boots.  qtest drives the
exact same MMIO path (pl022_write -> pl022_xfer -> ssi_transfer ->
m25p80_transfer8) without the kernel, so each model gets its own isolated
machine instance in milliseconds.

The transfer semantics being exercised are real:
  * writing PL022 DR runs pl022_xfer() immediately (hw/ssi/pl022.c:100)
  * m25p80 decodes 0x9F, stages id[0..id_len-1] zero-padded to 6 bytes into
    s->data and enters STATE_READING_DATA (hw/block/m25p80.c:1372)
  * subsequent dummy bytes shift those out through the RX FIFO

Expected RDID and the exact backing-store size are both derived from QEMU's own
known_devices[] table (scripts/cangyao-spiflash-table.awk), so this gate cannot
drift from the model it verifies.
"""

import argparse
import os
import socket
import subprocess
import sys
import tempfile
import time

PL022_BASE = 0xFECC1000  # SPI5; any of the six PL022 instances behaves alike
PL022_CR0 = PL022_BASE + 0x00
PL022_CR1 = PL022_BASE + 0x04
PL022_DR = PL022_BASE + 0x08
PL022_SR = PL022_BASE + 0x0C

PL022_CR0_DSS8 = 0x07  # 8-bit data
PL022_CR1_SSE = 0x02  # port enable (loopback bit deliberately NOT set)
JEDEC_READ = 0x9F
RDID_LEN = 6


class QTest:
    def __init__(self, qemu, args):
        # QEMU owns the listening socket (server=on); we connect to it.
        self.dir = tempfile.mkdtemp(prefix="cangyao-qtest.")
        self.path = os.path.join(self.dir, "qtest.sock")
        self.proc = subprocess.Popen(
            [qemu, "-machine", "cangyao-rv64,accel=qtest", "-display", "none",
             "-qtest", f"unix:{self.path},server=on,wait=off"] + args,
            stdout=subprocess.DEVNULL, stderr=subprocess.PIPE,
        )
        deadline = time.monotonic() + 20
        self.sock = None
        while time.monotonic() < deadline:
            if self.proc.poll() is not None:
                err = self.proc.stderr.read().decode(errors="replace")
                raise RuntimeError(f"QEMU exited early: {err.strip()}")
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

    def writel(self, addr, value):
        self.cmd(f"writel 0x{addr:x} 0x{value:x}")

    def readl(self, addr):
        return int(self.cmd(f"readl 0x{addr:x}")[0], 0)

    def close(self):
        try:
            self.file.close()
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


def read_rdid(qemu, model, size):
    """Attach one flash to a PL022 and shift out its 6-byte JEDEC RDID."""
    img = tempfile.NamedTemporaryFile(prefix=f"{model}.", suffix=".raw", delete=False)
    try:
        img.truncate(size)  # m25p80 rejects a backend of the wrong size
        img.close()
        qt = QTest(qemu, [
            "-drive", f"if=none,id=sf,file={img.name},format=raw,auto-read-only=off",
            "-device", f"{model},bus=ssi,drive=sf",
        ])
        try:
            qt.writel(PL022_CR0, PL022_CR0_DSS8)
            qt.writel(PL022_CR1, PL022_CR1_SSE)
            # Opcode + 6 dummy bytes; each DR write shifts one byte both ways.
            qt.writel(PL022_DR, JEDEC_READ)
            for _ in range(RDID_LEN):
                qt.writel(PL022_DR, 0x00)
            qt.readl(PL022_DR)  # reply latched while the opcode was clocking in
            return "".join(f"{qt.readl(PL022_DR) & 0xFF:02x}"
                           for _ in range(RDID_LEN))
        finally:
            qt.close()
    finally:
        os.unlink(img.name)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--qemu", default="build/qemu-system-riscv64")
    parser.add_argument("--table", default="scripts/cangyao-spiflash-table.txt")
    parser.add_argument("--evidence")
    parser.add_argument("--only", nargs="*")
    args = parser.parse_args()

    models = []
    with open(args.table) as handle:
        for line in handle:
            if not line.strip():
                continue
            name, rdid, size = line.split()
            if args.only and name not in args.only:
                continue
            models.append((name, rdid, int(size)))
    if not models:
        sys.exit("no models selected")

    # RDID cannot separate models that share an identical 6-byte reply; report
    # them honestly as ID-verified but not ID-distinguishable.
    by_rdid = {}
    for name, rdid, _ in models:
        by_rdid.setdefault(rdid, []).append(name)
    ambiguous = {n for group in by_rdid.values() if len(group) > 1 for n in group}

    rows = []
    failures = []
    for index, (name, want, size) in enumerate(models, 1):
        try:
            got = read_rdid(args.qemu, name, size)
        except Exception as exc:  # noqa: BLE001 - report and keep sweeping
            failures.append(f"{name}: {exc}")
            print(f"[{index}/{len(models)}] {name} ERROR {exc}", flush=True)
            continue
        ok = got == want
        if not ok:
            failures.append(f"{name}: expected {want} got {got}")
        verdict = "RDID_VERIFIED" if ok else "MISMATCH"
        if ok and name in ambiguous:
            verdict = "RDID_VERIFIED_NOT_UNIQUE"
        rows.append((name, verdict, got))
        print(f"[{index}/{len(models)}] {name} {got} {verdict}", flush=True)

    if args.evidence:
        os.makedirs(os.path.dirname(args.evidence), exist_ok=True)
        with open(args.evidence, "w") as handle:
            handle.write("model\tverdict\trdid\n")
            for name, verdict, got in rows:
                handle.write(f"{name}\t{verdict}\t{got}\n")

    verified = sum(1 for _, v, _ in rows if v.startswith("RDID_VERIFIED"))
    unique = sum(1 for _, v, _ in rows if v == "RDID_VERIFIED")
    print(f"\nSPI-NOR catalog: {verified}/{len(models)} models answered the "
          f"expected JEDEC RDID over a real PL022 SSI transfer "
          f"({unique} uniquely identified, {verified - unique} share an RDID "
          f"with another model).")
    if failures:
        print("\nFAILURES:", file=sys.stderr)
        for line in failures:
            print(f"  {line}", file=sys.stderr)
        sys.exit(1)
    print("Cangyao SPI-NOR catalog verification passed (QEMU only).")


if __name__ == "__main__":
    main()
