#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Minimal flattened device tree reader.

Deliberately dependency-free: the Cangyao DTS parity gate must run anywhere
QEMU builds, so it cannot rely on pylibfdt or the dtc Python bindings being
installed.  Only the subset of DTB spec v17 needed for contract comparison is
implemented.
"""

import struct

FDT_MAGIC = 0xD00DFEED

FDT_BEGIN_NODE = 0x1
FDT_END_NODE = 0x2
FDT_PROP = 0x3
FDT_NOP = 0x4
FDT_END = 0x9


class Node:
    def __init__(self, name, parent=None):
        self.name = name
        self.parent = parent
        self.props = {}
        self.children = {}

    @property
    def path(self):
        if self.parent is None:
            return "/"
        prefix = self.parent.path
        return (prefix if prefix.endswith("/") else prefix + "/") + self.name

    @property
    def unit_address(self):
        return self.name.split("@", 1)[1] if "@" in self.name else None

    def cells(self, prop, default):
        """Read an inherited #*-cells style property from this node."""
        raw = self.props.get(prop)
        return default if raw is None else u32s(raw)[0]

    def __repr__(self):
        return f"<Node {self.path}>"


def strings(raw):
    """Decode a stringlist property, dropping the trailing terminator."""
    if raw is None:
        return []
    text = raw.decode("utf-8", "replace")
    parts = text.split("\0")
    if parts and parts[-1] == "":
        parts.pop()
    return parts


def u32s(raw):
    if raw is None:
        return []
    count = len(raw) // 4
    return list(struct.unpack(f">{count}I", raw[: count * 4]))


def read_cells(words, index, count):
    """Fold `count` 32-bit cells starting at `index` into one integer."""
    value = 0
    for offset in range(count):
        value = (value << 32) | words[index + offset]
    return value


def parse(blob):
    """Parse a DTB image and return (root_node, phandle_map)."""
    if len(blob) < 40:
        raise ValueError("DTB image is too short to contain a header")
    magic, _total, off_struct, off_strings = struct.unpack_from(">IIII", blob, 0)
    if magic != FDT_MAGIC:
        raise ValueError(f"bad DTB magic 0x{magic:08x}")
    size_strings, size_struct = struct.unpack_from(">II", blob, 32)

    struct_block = blob[off_struct : off_struct + size_struct]
    string_block = blob[off_strings : off_strings + size_strings]

    def name_at(offset):
        end = string_block.index(b"\0", offset)
        return string_block[offset:end].decode("utf-8", "replace")

    root = None
    current = None
    pos = 0
    while pos < len(struct_block):
        (token,) = struct.unpack_from(">I", struct_block, pos)
        pos += 4
        if token == FDT_NOP:
            continue
        if token == FDT_END:
            break
        if token == FDT_BEGIN_NODE:
            end = struct_block.index(b"\0", pos)
            name = struct_block[pos:end].decode("utf-8", "replace")
            pos = (end + 4) & ~3
            node = Node(name, current)
            if root is None:
                root = node
            else:
                current.children[name] = node
            current = node
            continue
        if token == FDT_END_NODE:
            if current is None:
                raise ValueError("unbalanced FDT_END_NODE")
            current = current.parent
            continue
        if token == FDT_PROP:
            length, name_off = struct.unpack_from(">II", struct_block, pos)
            pos += 8
            current.props[name_at(name_off)] = struct_block[pos : pos + length]
            pos = (pos + length + 3) & ~3
            continue
        raise ValueError(f"unknown FDT token 0x{token:x} at offset {pos - 4}")

    if root is None:
        raise ValueError("DTB contained no root node")

    phandles = {}

    def index(node):
        raw = node.props.get("phandle")
        if raw is not None and len(raw) >= 4:
            phandles[u32s(raw)[0]] = node
        for child in node.children.values():
            index(child)

    index(root)
    return root, phandles


def load(path):
    with open(path, "rb") as handle:
        return parse(handle.read())
