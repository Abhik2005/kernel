#!/usr/bin/env python3
"""Generate the ATA test disk image (1 MiB, raw).

Sector 0: byte i = (i*7+13) % 256, with MBR signature 0xAA55 at 510.
Sector 1: byte i = (i*3+99) % 256.
Sector 2: up to three user ELF sizes as u32s at word offsets
0/2/4 (M19 multi-program layout; 0 = absent). ELF files (argv[2:])
are embedded at LBA 384 / 64 / 128 respectively. Prints the expected
wrapping u16-word sums for sectors 0..1 and sector 0 alone so test
output can be verified exactly (unaffected by these embeddings).
"""
import struct
import sys


def fnv1a(data):
    h = 2166136261
    for b in data:
        h ^= b
        h = (h * 16777619) & 0xFFFFFFFF
    return h

path = sys.argv[1] if len(sys.argv) > 1 else "build/disk.img"
d = bytearray(1024 * 1024)
for i in range(512):
    d[i] = (i * 7 + 13) % 256
d[510] = 0x55
d[511] = 0xAA
for i in range(512, 1024):
    d[i] = (i * 3 + 99) % 256
elf_sizes = []
for j, elf_path in enumerate(sys.argv[2:]):
    elf = open(elf_path, "rb").read()
    off = [196608, 32768, 65536, 98304, 131072, 163840, 229376, 262144, 294912, 327680, 360448, 393216, 425984, 458752, 491520, 524288, 557056, 589824, 622592][j]
    d[off:off + len(elf)] = elf
    struct.pack_into("<I", d, 1024 + 4 * j, len(elf))
    elf_sizes.append(len(elf))
# VELFS1 filesystem (M20): superblock sector 20, directory 21-22,
# HELLO.TXT payload at sector 32. Entries for embedded ELFs point at
# their LBA384/64/128 payloads with sizes from sector 2 above.
# (USER_A moved off LBA8 in T33+: its span overlapped sb/dir sectors.)
elf_lbas = [384, 64, 128, 192, 256, 320, 448, 512, 576, 640, 704, 768, 832, 896, 960, 1024, 1088, 1152, 1216]
files = [("HELLO.TXT", 32, 15)]
for j, sz in enumerate(elf_sizes):
    files.append((["USER_A.ELF", "USER_B.ELF", "USER_C.ELF", "USER_D.ELF", "USER_E.ELF", "USER_F.ELF", "USER_G.ELF", "USER_H.ELF", "USER_I.ELF", "USER_J.ELF", "USER_K.ELF", "USER_L.ELF", "USER_M.ELF", "USER_N.ELF", "USER_O.ELF", "USER_P.ELF", "USER_Q.ELF", "USER_R.ELF", "USER_S.ELF"][j], elf_lbas[j], sz))
d[32 * 512:32 * 512 + 15] = b"hello from vfs\n"
sb = bytearray(512)
sb[0:8] = b"VELFS1\x00\x00"
struct.pack_into("<I", sb, 8, 1)
struct.pack_into("<I", sb, 12, 21)
struct.pack_into("<I", sb, 16, 4)  # dir sectors (32 entries; was 2/16, T43)
struct.pack_into("<I", sb, 20, len(files))
struct.pack_into("<I", sb, 24, 512)  # next_free_lba (bump allocator start)
struct.pack_into("<I", sb, 504, fnv1a(bytes(sb[:504])))  # T33 sb checksum
d[20 * 512:21 * 512] = sb
dirbuf = bytearray(2048)
for idx, (name, lba, size) in enumerate(files):
    e = idx * 64
    dirbuf[e:e + len(name)] = name.encode()
    struct.pack_into("<I", dirbuf, e + 24, lba)
    struct.pack_into("<I", dirbuf, e + 28, size)
    struct.pack_into("<I", dirbuf, e + 32, 1)
d[21 * 512:25 * 512] = dirbuf
# T33 checksums computed over the FINAL image bytes (USER_A's span
# overlaps the sb/dir sectors written above), then dir rewritten.
for idx, (name, lba, size) in enumerate(files):
    e = idx * 64
    struct.pack_into("<I", dirbuf, e + 48, fnv1a(bytes(d[lba * 512:lba * 512 + size])))
    struct.pack_into("<I", dirbuf, e + 52, fnv1a(bytes(dirbuf[e:e + 52])))
d[21 * 512:25 * 512] = dirbuf
with open(path, "wb") as f:
    f.write(d)
# Boot-module fixture (T13): 8 KiB pattern starting with VELINITRD1
# (data byte at file offset F>=10 is (F-10)%251; enlarged for T26
# multi-page demand-file tests).
import os
initrd = b"VELINITRD1" + bytes(i % 251 for i in range(8272))
with open(os.path.join(os.path.dirname(path) or ".", "initrd.bin"), "wb") as f:
    f.write(initrd)


def word_sum(buf):
    words = struct.unpack("<%dH" % (len(buf) // 2), buf)
    return sum(words) & 0xFFFFFFFF


print("sector0_sum=0x%08x" % word_sum(bytes(d[0:512])))
print("sectors0_1_sum=0x%08x" % word_sum(bytes(d[0:1024])))
print("sector0_word255=0x%04x" % struct.unpack("<H", bytes(d[510:512]))[0])
print("elf_sizes=%s (LBAs 8/64/128, sizes at sector2)" % elf_sizes)
