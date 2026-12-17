#!/usr/bin/env python3
"""vfsimg.py — host-side VELFS1 disk image editor (ROADMAP T54-plan P3).

Mutates a disk image built by tests/make_disk.py in place,
respecting the exact on-disk format the kernel verifies:
superblock FNV-1a @504, per-entry meta csum @52 and data
csum @48, free-extent table in the superblock spare area.

Usage:
  python tools/vfsimg.py ls   <image>
  python tools/vfsimg.py add  <image> <hostfile> [name]
  python tools/vfsimg.py rm   <image> <name>
  python tools/vfsimg.py cat  <image> <name> > out
"""
import struct
import sys
import time
from pathlib import Path

SECTOR = 512
SB_LBA = 20
SB_CSUM_OFF = 504
EXT_COUNT_OFF = 28
EXT_TABLE_OFF = 32
MAX_EXTENTS = 8
ENTRY_SIZE = 64
NAME_MAX = 23


def fnv1a(data):
    h = 2166136261
    for b in data:
        h ^= b
        h = (h * 16777619) & 0xFFFFFFFF
    return h


class Image:
    def __init__(self, path):
        self.path = Path(path)
        self.data = bytearray(self.path.read_bytes())
        if len(self.data) % SECTOR:
            raise SystemExit(f"{path}: size not a multiple of 512")
        self.total_sectors = len(self.data) // SECTOR
        sb = self.sb()
        if sb[:6] != b"VELFS1":
            raise SystemExit(f"{path}: bad superblock magic")
        if struct.unpack_from("<I", sb, SB_CSUM_OFF)[0] != fnv1a(sb[:SB_CSUM_OFF]):
            raise SystemExit(f"{path}: bad superblock checksum (refusing to edit)")
        self.dir_lba = struct.unpack_from("<I", sb, 12)[0]
        self.dir_sectors = struct.unpack_from("<I", sb, 16)[0]
        self.count = struct.unpack_from("<I", sb, 20)[0]
        self.next_free = struct.unpack_from("<I", sb, 24)[0]

    def sb(self):
        return memoryview(self.data)[SB_LBA * SECTOR:(SB_LBA + 1) * SECTOR]

    def sb_mut(self):
        # Live view (bytearray slicing would copy and lose writes).
        return memoryview(self.data)[SB_LBA * SECTOR:(SB_LBA + 1) * SECTOR]

    def dir_bytes(self):
        start = self.dir_lba * SECTOR
        return self.data[start:start + self.dir_sectors * SECTOR]

    def entry(self, idx):
        off = idx * ENTRY_SIZE
        return bytearray(self.dir_bytes()[off:off + ENTRY_SIZE])

    def entries(self):
        out = []
        for i in range(self.count):
            e = self.entry(i)
            if struct.unpack_from("<I", e, 32)[0] != 1:
                continue
            name = bytes(e[:24]).split(b"\x00")[0].decode("ascii", "replace")
            start, size = struct.unpack_from("<II", e, 24)
            out.append((i, name, start, size))
        return out

    def find(self, name):
        for (i, n, start, size) in self.entries():
            if n == name:
                return i, start, size
        return None

    def extents(self):
        sb = self.sb()
        n = struct.unpack_from("<I", sb, EXT_COUNT_OFF)[0]
        out = []
        for i in range(min(n, MAX_EXTENTS)):
            s, c = struct.unpack_from("<II", sb, EXT_TABLE_OFF + i * 8)
            if c:
                out.append([s, c])
        return out

    def set_extents(self, exts):
        sb = self.sb_mut()
        struct.pack_into("<I", sb, EXT_COUNT_OFF, len(exts))
        for i in range(MAX_EXTENTS):
            s, c = (exts[i] if i < len(exts) else (0, 0))
            struct.pack_into("<II", sb, EXT_TABLE_OFF + i * 8, s, c)

    def ext_add(self, start, count):
        if count <= 0:
            return
        exts = self.extents()
        exts.append([start, count])
        exts.sort()
        merged = []
        for s, c in exts:
            if merged and merged[-1][0] + merged[-1][1] == s:
                merged[-1][1] += c
            else:
                merged.append([s, c])
        if len(merged) > MAX_EXTENTS:
            raise SystemExit("free-extent table full (8 entries); delete fragmentation first")
        self.set_extents(merged)

    def ext_take(self, sectors):
        exts = self.extents()
        for i, (s, c) in enumerate(exts):
            if c >= sectors:
                if c == sectors:
                    del exts[i]
                else:
                    exts[i] = [s + sectors, c - sectors]
                self.set_extents(exts)
                return s
        return 0

    def seal_entry(self, idx):
        base = self.dir_lba * SECTOR + idx * ENTRY_SIZE
        e = bytearray(self.data[base:base + ENTRY_SIZE])
        start, size = struct.unpack_from("<II", e, 24)
        payload = self.data[start * SECTOR:start * SECTOR + size]
        struct.pack_into("<I", e, 48, fnv1a(payload))
        struct.pack_into("<I", e, 52, fnv1a(e[:52]))
        self.data[base:base + ENTRY_SIZE] = e

    def seal_sb(self):
        sb = self.sb_mut()
        struct.pack_into("<I", sb, SB_CSUM_OFF, fnv1a(bytes(sb[:SB_CSUM_OFF])))

    def save(self):
        self.path.write_bytes(bytes(self.data))


def cmd_ls(img):
    for (_i, name, start, size) in img.entries():
        print(f"{name} {size} @{start}")


def cmd_cat(img, name):
    found = img.find(name)
    if not found:
        raise SystemExit(f"{name}: not found")
    _i, start, size = found
    sys.stdout.buffer.write(bytes(img.data[start * SECTOR:start * SECTOR + size]))


def cmd_add(img, hostfile, name):
    data = Path(hostfile).read_bytes()
    if len(data) == 0:
        raise SystemExit("add: refusing empty file")
    if len(name) > NAME_MAX:
        raise SystemExit(f"add: name too long ({len(name)} > {NAME_MAX})")
    if img.find(name):
        raise SystemExit(f"add: {name} already exists")
    sectors = (len(data) + SECTOR - 1) // SECTOR
    start = img.ext_take(sectors)
    if start == 0:
        start = img.next_free
        if start + sectors > img.total_sectors:
            raise SystemExit("add: disk full")
        struct.pack_into("<I", img.sb_mut(), 24, start + sectors)
        img.next_free = start + sectors
    # Find a free directory slot (valid flag at +32 == 0).
    free_idx = None
    for i in range(img.dir_sectors * SECTOR // ENTRY_SIZE):
        if struct.unpack_from("<I", img.dir_bytes(), i * ENTRY_SIZE + 32)[0] == 0:
            free_idx = i
            break
    if free_idx is None:
        raise SystemExit("add: directory full")
    # Write data (zero-pad the tail of the last sector).
    off = start * SECTOR
    padded = data + b"\x00" * (sectors * SECTOR - len(data))
    img.data[off:off + len(padded)] = padded
    # Build the entry.
    base = img.dir_lba * SECTOR + free_idx * ENTRY_SIZE
    e = bytearray(ENTRY_SIZE)
    e[:len(name)] = name.encode("ascii")
    struct.pack_into("<I", e, 24, start)
    struct.pack_into("<I", e, 28, len(data))
    struct.pack_into("<I", e, 32, 1)
    struct.pack_into("<I", e, 36, 420)
    struct.pack_into("<I", e, 40, int(time.time()) & 0xFFFFFFFF)
    img.data[base:base + ENTRY_SIZE] = e
    img.seal_entry(free_idx)
    if free_idx >= img.count:
        struct.pack_into("<I", img.sb_mut(), 20, free_idx + 1)
    img.seal_sb()
    img.save()
    print(f"added {name} ({len(data)} bytes) at LBA {start} (entry {free_idx})")


def cmd_rm(img, name):
    found = img.find(name)
    if not found:
        raise SystemExit(f"rm: {name} not found")
    idx, start, size = found
    sectors = (size + SECTOR - 1) // SECTOR
    base = img.dir_lba * SECTOR + idx * ENTRY_SIZE
    img.data[base:base + ENTRY_SIZE] = bytes(ENTRY_SIZE)
    if idx == img.count - 1:
        struct.pack_into("<I", img.sb_mut(), 20, idx)
    img.ext_add(start, sectors)
    img.seal_sb()
    img.save()
    print(f"removed {name} (freed {sectors} sectors at {start})")


def main(argv):
    if len(argv) < 3:
        print(__doc__)
        return 2
    cmd, image = argv[1], argv[2]
    img = Image(image)
    if cmd == "ls":
        cmd_ls(img)
    elif cmd == "cat":
        if len(argv) < 4:
            raise SystemExit("cat: missing name")
        cmd_cat(img, argv[3])
    elif cmd == "add":
        if len(argv) < 4:
            raise SystemExit("add: missing hostfile")
        name = argv[4] if len(argv) > 4 else Path(argv[3]).name
        cmd_add(img, argv[3], name)
    elif cmd == "rm":
        if len(argv) < 4:
            raise SystemExit("rm: missing name")
        cmd_rm(img, argv[3])
    else:
        print(f"unknown command {cmd}")
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
