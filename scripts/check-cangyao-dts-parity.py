#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Strict parity between the QEMU runtime DTB and the Linux SoC device tree.

The Linux DTS (linux/arch/riscv/boot/dts/cangyao/) is the formal hardware
contract for the Cangyao SoC.  QEMU still generates its DTB at runtime, so the
two descriptions can drift apart silently -- a drift that only shows up much
later as a driver that does not probe, or worse, as a BSP that works under
emulation and fails on silicon.

This gate walks both trees in full -- the root nodes, /cpus, /soc and every
child beneath them -- and fails on any divergence that is not listed, with a
written justification, in the exception table.  Comparison is
phandle-independent: interrupt parents, clocks, interrupt maps and every other
property holding a phandle are resolved to what they actually point at, because
the two producers number their phandles differently.

Nodes are keyed by a path of unit addresses rather than of names, because the
address is what identifies the hardware.  A node name carries no register, so
keying on it would turn a rename on either side into a pair of phantom
missing-node reports rather than the non-event it is.

Scope, stated honestly.  This proves the two *descriptions* agree.  It does not
prove either one matches real silicon, and it does not prove a Linux driver
binds -- that is what the P4 boot gate covers.

More sharply: it proves consistency, not correctness.  A value transcribed
wrongly into both trees agrees and therefore passes.  That is not hypothetical
-- the PCIe bus-range was sixteenfold too small in both trees at once, and no
amount of field coverage here would have caught it, because the Linux DTS was
derived from the QEMU model rather than independently.  Schema validation
(make dtbs_check) and reading the device models are what catch that class of
defect; this gate catches drift between the two descriptions.
"""

import argparse
import os
import subprocess
import sys
import shutil
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import cangyao_fdt as fdt  # noqa: E402

# Properties that form the hardware contract.  Anything outside this set is
# considered presentation detail and is not compared.
#
# Boolean properties matter as much as valued ones: a node that claims
# "gpio-controller" is making a hardware assertion, and a node that silently
# drops it is understating the device behind it.  They carry a zero-length
# value, so they are tracked by presence rather than by value.
BOOLEAN_FIELDS = (
    "gpio-controller",
    "interrupt-controller",
    "dma-coherent",
    "wakeup-source",
    "msi-controller",
)

CELL_FIELDS = (
    "#address-cells",
    "#size-cells",
    "#interrupt-cells",
    "#gpio-cells",
    "#dma-cells",
    "#clock-cells",
    "#pwm-cells",
    "#msi-cells",
    "#iommu-cells",
    "clock-frequency",
    "timebase-frequency",
    "reg-shift",
    "reg-io-width",
    "riscv,vlen-bits",
    "riscv,num-ids",
    "riscv,num-sources",
    "riscv,guest-index-bits",
    "linux,pci-domain",
    "offset",
    "value",
)

STRING_FIELDS = (
    "compatible",
    "clock-names",
    "dma-names",
    "interrupt-names",
    "reg-names",
    "clock-output-names",
    "device_type",
    "dr_mode",
    "mmu-type",
    "phy-mode",
    "stdout-path",
    "riscv,isa",
    "riscv,isa-base",
    "riscv,isa-extensions",
)

WORD_FIELDS = (
    "interrupts",
    "bus-range",
    "interrupt-map-mask",
)

# <phandle specifier...> lists, resolved through the target's cell count.
PHANDLE_LIST_FIELDS = (
    ("interrupts-extended", "#interrupt-cells"),
    ("dmas", "#dma-cells"),
    ("msi-parent", "#msi-cells"),
)

# Properties holding a single bare phandle and nothing else.
PHANDLE_FIELDS = (
    "cpu",
    "phy-handle",
    "regmap",
    "riscv,children",
)

CONTRACT_FIELDS = (BOOLEAN_FIELDS + CELL_FIELDS + STRING_FIELDS + WORD_FIELDS
                   + PHANDLE_FIELDS
                   + tuple(name for name, _ in PHANDLE_LIST_FIELDS)
                   + ("reg", "ranges", "interrupt-parent", "interrupt-map",
                      "iommu-map",
                      "riscv,delegation", "status"))

# "phandle" is deliberately absent from every list above: it is the identity
# the two producers number differently, so comparing it is pure noise.  Every
# property that *holds* a phandle is resolved to what it points at instead.


def node_role(node):
    """A phandle-independent identity for a referenced node."""
    if node is None:
        return "<unresolved>"
    compatible = fdt.strings(node.props.get("compatible"))
    head = compatible[0] if compatible else node.name.split("@")[0]
    return f"{head}@{node.unit_address}" if node.unit_address else head


def inherited(node, prop):
    """Walk up the tree for an inheritable property such as #address-cells."""
    while node is not None:
        if prop in node.props:
            return fdt.u32s(node.props[prop])[0]
        node = node.parent
    return None


def resolve_interrupt_parent(node, phandles):
    """interrupt-parent is inheritable; report what it ultimately targets."""
    probe = node
    while probe is not None:
        raw = probe.props.get("interrupt-parent")
        if raw is not None:
            return node_role(phandles.get(fdt.u32s(raw)[0]))
        probe = probe.parent
    return None


def normalize_reg(node):
    """Fold reg into (address, size) pairs using the parent's cell counts."""
    raw = node.props.get("reg")
    if raw is None:
        return None
    # "or 2" would be wrong here: a parent may legitimately declare
    # #size-cells = <0> (an MDIO bus, /cpus), and 0 is falsy.
    address_cells = inherited(node.parent, "#address-cells")
    size_cells = inherited(node.parent, "#size-cells")
    address_cells = 2 if address_cells is None else address_cells
    size_cells = 1 if size_cells is None else size_cells
    words = fdt.u32s(raw)
    stride = address_cells + size_cells
    if stride == 0 or len(words) % stride:
        return tuple(words)
    pairs = []
    for start in range(0, len(words), stride):
        address = fdt.read_cells(words, start, address_cells)
        size = fdt.read_cells(words, start + address_cells, size_cells)
        pairs.append((address, size))
    return tuple(pairs)


def normalize_clocks(node, phandles):
    """Resolve each clock phandle to the rate it actually supplies."""
    raw = node.props.get("clocks")
    if raw is None:
        return None
    words = fdt.u32s(raw)
    rates = []
    index = 0
    while index < len(words):
        target = phandles.get(words[index])
        cells = 0
        if target is not None:
            cells = target.cells("#clock-cells", 0)
            frequency = target.props.get("clock-frequency")
            rates.append(fdt.u32s(frequency)[0] if frequency else node_role(target))
        else:
            rates.append("<unresolved>")
        index += 1 + cells
    return tuple(rates)


def normalize_phandle_list(node, prop, cells_prop, phandles):
    """Resolve a <phandle specifier...> list to what it actually targets."""
    raw = node.props.get(prop)
    if raw is None:
        return None
    words = fdt.u32s(raw)
    entries = []
    index = 0
    while index < len(words):
        target = phandles.get(words[index])
        count = target.cells(cells_prop, 0) if target is not None else 0
        specifier = tuple(words[index + 1 : index + 1 + count])
        entries.append((node_role(target), specifier))
        index += 1 + count
    return tuple(entries)


def normalize_phandle(node, prop, phandles):
    """Resolve a property holding a single bare phandle."""
    raw = node.props.get(prop)
    if raw is None:
        return None
    return node_role(phandles.get(fdt.u32s(raw)[0]))


def normalize_delegation(node, phandles):
    """riscv,delegation is <phandle first-source count>.

    Only the first word is a phandle; the other two are plain numbers, so the
    generic list resolver -- which reads its stride from the target's cell
    count -- cannot be used here.
    """
    raw = node.props.get("riscv,delegation")
    if raw is None:
        return None
    words = fdt.u32s(raw)
    return (node_role(phandles.get(words[0])),) + tuple(words[1:])


def normalize_interrupt_map(node, phandles):
    """Resolve interrupt-map row by row.

    Each row is <child-address, child-interrupt, parent-phandle,
    parent-specifier>.  The child halves are sized by this node's own cell
    counts and the parent specifier by the target's, so the row length is only
    known once the phandle has been looked up.
    """
    raw = node.props.get("interrupt-map")
    if raw is None:
        return None
    words = fdt.u32s(raw)
    child_address = node.cells("#address-cells", 0)
    child_interrupt = node.cells("#interrupt-cells", 0)
    rows = []
    index = 0
    while index < len(words):
        head = index + child_address + child_interrupt
        if head >= len(words):
            # Malformed for this node's cell counts; compare raw rather than
            # inventing a structure.
            return tuple(words)
        child = tuple(words[index:head])
        target = phandles.get(words[head])
        count = 0
        if target is not None:
            count = (target.cells("#address-cells", 0)
                     + target.cells("#interrupt-cells", 0))
        specifier = tuple(words[head + 1 : head + 1 + count])
        rows.append((child, node_role(target), specifier))
        index = head + 1 + count
    return tuple(rows)


def normalize_iommu_map(node, phandles):
    """Resolve an iommu-map without comparing producer-local phandles."""
    raw = node.props.get("iommu-map")
    if raw is None:
        return None
    words = fdt.u32s(raw)
    rows = []
    index = 0
    while index < len(words):
        if index + 3 > len(words):
            return tuple(words)
        target = phandles.get(words[index + 1])
        cells = target.cells("#iommu-cells", 0) if target is not None else 0
        end = index + 3 + cells
        if end > len(words):
            return tuple(words)
        rows.append((words[index], node_role(target),
                     tuple(words[index + 2:end - 1]), words[end - 1]))
        index = end
    return tuple(rows)


def describe(node, phandles):
    """Reduce a node to its comparable hardware contract."""
    record = {}
    for field in BOOLEAN_FIELDS:
        if field in node.props:
            record[field] = True
    for field in CELL_FIELDS:
        raw = node.props.get(field)
        if raw:
            record[field] = fdt.u32s(raw)[0]
    for field in STRING_FIELDS:
        value = tuple(fdt.strings(node.props.get(field)))
        if value:
            record[field] = value
    for field in WORD_FIELDS:
        raw = node.props.get(field)
        if raw:
            record[field] = tuple(fdt.u32s(raw))
    reg = normalize_reg(node)
    if reg:
        record["reg"] = reg
    interrupt_parent = resolve_interrupt_parent(node, phandles)
    if interrupt_parent:
        record["interrupt-parent"] = interrupt_parent
    # An absent status means enabled; normalize so the two producers can be
    # compared even when only one spells it out.
    record["status"] = (fdt.strings(node.props.get("status")) or ["okay"])[0]
    # Phandle lists are compared through what they resolve to, never through
    # the phandle numbers themselves.
    # "ranges" is polymorphic: zero-length on /soc (an identity mapping) and a
    # cell blob on the PCI host.  The zero-length form is meaningful, so it is
    # tested for presence rather than truthiness.
    ranges = node.props.get("ranges")
    if ranges is not None:
        record["ranges"] = True if not ranges else tuple(fdt.u32s(ranges))
    rates = normalize_clocks(node, phandles)
    if rates:
        record["clocks(resolved)"] = rates
    for field, cells_prop in PHANDLE_LIST_FIELDS:
        resolved = normalize_phandle_list(node, field, cells_prop, phandles)
        if resolved:
            record[f"{field}(resolved)"] = resolved
    for field in PHANDLE_FIELDS:
        resolved = normalize_phandle(node, field, phandles)
        if resolved:
            record[f"{field}(resolved)"] = resolved
    delegation = normalize_delegation(node, phandles)
    if delegation:
        record["riscv,delegation(resolved)"] = delegation
    interrupt_map = normalize_interrupt_map(node, phandles)
    if interrupt_map:
        record["interrupt-map(resolved)"] = interrupt_map
    iommu_map = normalize_iommu_map(node, phandles)
    if iommu_map:
        record["iommu-map(resolved)"] = iommu_map
    return record


def contract_nodes(root, phandles):
    """Map every node in the tree to its contract, keyed by address path.

    The key is a path of unit addresses, never of names.  A name-based path
    would report a device renamed on one side as missing on both, even though
    the address -- the thing that identifies the hardware -- still agrees.
    """
    table = {}

    def walk(node, prefix):
        for child in node.children.values():
            # Root-level children key by name: they are not addressed devices
            # and "90000000" alone reads as nothing in particular.
            step = child.name if prefix is None else (child.unit_address
                                                      or child.name)
            key = step if prefix is None else f"{prefix}/{step}"
            table[key] = (child, describe(child, phandles))
            walk(child, key)

    walk(root, None)
    if not any(key == "soc" for key in table):
        raise SystemExit("device tree has no /soc node")
    return table


def render(value):
    if isinstance(value, bool):
        # Checked before int: bool is an int subclass and a boolean DT
        # property is about presence, not about the value 1.
        return "present"
    if isinstance(value, tuple):
        return ",".join(render(item) for item in value)
    if isinstance(value, int):
        return f"0x{value:x}"
    if value is None:
        return "<absent>"
    return str(value)


def load_exceptions(path):
    """Read the reviewed divergence table.  Every row needs a justification.

    A row whose key is "*" applies to any node, but it still has to state the
    exact pair of values it forgives.  That keeps a class-wide exception from
    quietly absorbing a different divergence that happens to land on the same
    property.
    """
    records = []
    if path is None:
        return records
    # utf-8-sig: an editor that saves a byte-order mark would otherwise hide
    # it in the first comment line, which then parses as a malformed data row
    # and fails the gate for a reason that has nothing to do with parity.
    with open(path, encoding="utf-8-sig") as handle:
        for lineno, line in enumerate(handle, 1):
            if not line.strip() or line.startswith("#"):
                continue
            fields = line.rstrip("\n").split("\t")
            if len(fields) != 5:
                raise SystemExit(
                    f"{path}:{lineno}: expected 5 tab-separated fields, got {len(fields)}")
            key, field, qemu_value, linux_value, why = fields
            if not why.strip():
                raise SystemExit(
                    f"{path}:{lineno}: exception for {key}/{field} has no justification")
            records.append({"key": key, "field": field, "qemu": qemu_value,
                            "linux": linux_value, "why": why,
                            "lineno": lineno, "matched": 0})
    return records


def match_exception(records, key, field, qemu_value, linux_value):
    """Find the reviewed exception covering a divergence, if there is one.

    Returns (record, exact).  A record with exact=False means the table has an
    entry for this node and property but the values have since changed, which
    is worth reporting differently from having no entry at all.
    """
    partial = None
    for record in records:
        if record["field"] != field or record["key"] not in (key, "*"):
            continue
        if (record["qemu"], record["linux"]) == (qemu_value, linux_value):
            return record, True
        if record["key"] == key:
            partial = record
    return partial, False


def generate_qemu_dtb(qemu, machine, memory, smp, destination):
    command = [qemu, "-machine", f"{machine},dumpdtb={destination}",
               "-m", memory]
    if smp is not None:
        command.extend(["-smp", smp])
    command.extend(["-S", "-nographic", "-serial", "none",
                    "-monitor", "none"])
    result = subprocess.run(command, capture_output=True, text=True)
    if not os.path.exists(destination) or os.path.getsize(destination) == 0:
        raise SystemExit(f"QEMU did not produce a DTB:\n{result.stderr.strip()}")


def build_linux_dtb(dts, destination):
    preprocessed = destination + ".pp"
    include = os.path.dirname(os.path.abspath(dts))
    cpp = subprocess.run(
        ["cpp", "-nostdinc", "-I", include, "-undef",
         "-x", "assembler-with-cpp", dts, "-o", preprocessed],
        capture_output=True, text=True,
    )
    if cpp.returncode:
        raise SystemExit(f"cpp failed on {dts}:\n{cpp.stderr.strip()}")
    dtc = subprocess.run(
        ["dtc", "-I", "dts", "-O", "dtb", "-o", destination, preprocessed],
        capture_output=True, text=True,
    )
    if dtc.returncode:
        raise SystemExit(f"dtc failed on {dts}:\n{dtc.stderr.strip()}")
    return dtc.stderr.strip()


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    root = os.path.dirname(here)
    default_dts = os.path.join(
        root, "..", "linux", "arch", "riscv", "boot", "dts", "cangyao",
        "cangyao-rv64.dts")

    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--qemu", default=os.path.join(root, "build",
                                                       "qemu-system-riscv64"))
    parser.add_argument("--machine", default="cangyao-rv64")
    parser.add_argument("--linux-dts", default=os.path.normpath(default_dts))
    parser.add_argument("--exceptions",
                        default=os.path.join(here,
                                             "cangyao-dts-parity-exceptions.tsv"))
    parser.add_argument("--memory", default="4G")
    parser.add_argument("--smp")
    parser.add_argument("--report", action="store_true",
                        help="list every divergence without consulting the "
                             "exception table (use when authoring it)")
    args = parser.parse_args()

    # The board DTS declares one fixed memory geometry, the 4 GiB split the
    # machine produces by default.  QEMU sizes /memory@* from -m, so at any
    # other size the two disagree by construction and the resulting failure
    # would say nothing about drift.  Refuse rather than mislead.
    if args.memory != "4G":
        raise SystemExit(
            f"--memory {args.memory}: the Linux board DTS hardcodes the 4 GiB "
            f"geometry, so /memory@* can only be compared at 4G.  Change the "
            f"DTS first if the contract geometry is meant to move.")

    workdir = tempfile.mkdtemp(prefix="cangyao-parity.")
    qemu_dtb = os.path.join(workdir, "qemu.dtb")
    linux_dtb = os.path.join(workdir, "linux.dtb")
    try:
        return _run_parity(args, workdir, qemu_dtb, linux_dtb)
    finally:
        shutil.rmtree(workdir, ignore_errors=True)


def _run_parity(args, workdir, qemu_dtb, linux_dtb):
    exceptions = [] if args.report else load_exceptions(
        args.exceptions if os.path.exists(args.exceptions) else None)

    generate_qemu_dtb(args.qemu, args.machine, args.memory, args.smp, qemu_dtb)
    warnings = build_linux_dtb(args.linux_dts, linux_dtb)
    if warnings:
        print(f"dtc warnings while building the Linux DTB:\n{warnings}",
              file=sys.stderr)

    qemu_root, qemu_phandles = fdt.load(qemu_dtb)
    linux_root, linux_phandles = fdt.load(linux_dtb)

    qemu_soc = contract_nodes(qemu_root, qemu_phandles)
    linux_soc = contract_nodes(linux_root, linux_phandles)

    divergences = []

    only_qemu = sorted(set(qemu_soc) - set(linux_soc))
    only_linux = sorted(set(linux_soc) - set(qemu_soc))
    for key in only_qemu:
        node, _ = qemu_soc[key]
        divergences.append((key, "node-presence", node_role(node), "<absent>"))
    for key in only_linux:
        node, _ = linux_soc[key]
        divergences.append((key, "node-presence", "<absent>", node_role(node)))

    for key in sorted(set(qemu_soc) & set(linux_soc)):
        _, qemu_record = qemu_soc[key]
        _, linux_record = linux_soc[key]
        for field in sorted(set(qemu_record) | set(linux_record)):
            qemu_value = qemu_record.get(field)
            linux_value = linux_record.get(field)
            if qemu_value != linux_value:
                divergences.append((key, field, render(qemu_value),
                                    render(linux_value)))

    if args.report:
        print(f"QEMU nodes:  {len(qemu_soc)}")
        print(f"Linux nodes: {len(linux_soc)}")
        print(f"divergences:      {len(divergences)}\n")
        for key, field, qemu_value, linux_value in divergences:
            print(f"{key}\t{field}\t{qemu_value}\t{linux_value}\t")
        return

    unexpected = []
    for key, field, qemu_value, linux_value in divergences:
        record, exact = match_exception(exceptions, key, field,
                                        qemu_value, linux_value)
        if record is not None:
            record["matched"] += 1
        if exact:
            continue
        if record is not None:
            unexpected.append(
                (key, field,
                 f"{qemu_value} (line {record['lineno']} forgives "
                 f"{record['qemu']})",
                 f"{linux_value} (line {record['lineno']} forgives "
                 f"{record['linux']})"))
            continue
        unexpected.append((key, field, qemu_value, linux_value))

    for record in exceptions:
        if record["matched"] == 0:
            unexpected.append(
                (record["key"], record["field"], "<no divergence>",
                 f"stale exception at line {record['lineno']}: the trees now "
                 f"agree, remove it"))

    print(f"Cangyao DTS parity: QEMU nodes={len(qemu_soc)} "
          f"Linux nodes={len(linux_soc)} "
          f"compared={len(set(qemu_soc) & set(linux_soc))} "
          f"divergences={len(divergences)} "
          f"reviewed-exceptions={len(exceptions)}")

    if exceptions:
        # Print what each exception actually covered.  A class-wide row that
        # starts forgiving more nodes than it used to is a signal worth
        # seeing, even when the gate still passes.
        print("\nreviewed exceptions, and how many nodes each covered:")
        for record in exceptions:
            print(f"  line {record['lineno']:>3}  {record['key']:<10} "
                  f"{record['field']:<18} x{record['matched']}")

    if unexpected:
        print("\nUNREVIEWED DIVERGENCES (QEMU vs Linux):", file=sys.stderr)
        for key, field, qemu_value, linux_value in unexpected:
            print(f"  {key:<16} {field:<18} qemu={qemu_value} linux={linux_value}",
                  file=sys.stderr)
        print(f"\n{len(unexpected)} divergence(s) are not in "
              f"{args.exceptions}.\nEither fix the tree that is wrong, or add a "
              f"reviewed exception with a written justification.", file=sys.stderr)
        sys.exit(1)

    print("Cangyao DTS parity passed: the QEMU DTB and the Linux SoC DTS "
          "agree on every compared contract field.")


if __name__ == "__main__":
    main()
