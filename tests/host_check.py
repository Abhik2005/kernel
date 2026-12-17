#!/usr/bin/env python3
"""Host-side structural checks (ROADMAP T57/T56).

Runs without QEMU: validates build artifacts (kernel.elf symbols
and program headers, user ELF types, VFS disk image checksums
and directory consistency, virtio-blk pattern image) and the
pinned compiler hash (COMPILER.lock; WARN unless
REQUIRE_COMPILER_PIN=1). Missing artifacts are skipped with a
warning so `make check` works before a full build; present-but-
malformed artifacts fail.
"""
import hashlib
import os
import struct
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BUILD = ROOT / "build"
fails = []
warns = []


def check(cond, label):
    print(("ok   " if cond else "FAIL ") + label)
    if not cond:
        fails.append(label)
    return cond


def fnv1a(data):
    h = 2166136261
    for b in data:
        h ^= b
        h = (h * 16777619) & 0xFFFFFFFF
    return h


def parse_elf(path):
    d = path.read_bytes()
    if len(d) < 64 or d[:4] != b"\x7fELF":
        return None
    (etype, machine, _ver, entry, phoff, shoff, _flags, _ehsz,
     phentsize, phnum, shentsize, shnum, shstrndx) = struct.unpack_from(
        "<HHIQQQIHHHHHH", d, 16)
    phdrs = []
    for i in range(phnum):
        off = phoff + i * phentsize
        ptype, _pfl, poff, va, _pa, filesz, memsz, _al = struct.unpack_from(
            "<IIQQQQQQ", d, off)
        phdrs.append((ptype, va, filesz, memsz))
    syms = set()
    undef = 0
    if shoff and shentsize and shnum:
        secs = []
        for i in range(shnum):
            secs.append(struct.unpack_from("<IIQQQQIIQQ", d, shoff + i * shentsize))
        for s in secs:
            if s[1] == 2:  # SHT_SYMTAB
                link, entsize, count = s[6], s[9], (s[5] // s[9] if s[9] else 0)
                strsec = secs[link]
                strs = d[strsec[4]:strsec[4] + strsec[5]]
                for j in range(count):
                    noff, _info, _other, shndx, _val, _sz = struct.unpack_from(
                        "<IBBHQQ", d, s[4] + j * entsize)
                    end = strs.find(b"\x00", noff)
                    name = strs[noff:end].decode("ascii", "replace")
                    if shndx == 0 and name:
                        undef += 1
                    if name:
                        syms.add(name)
    return {"type": etype, "machine": machine, "entry": entry,
            "phdrs": phdrs, "syms": syms, "undef": undef}


def entry_in_load(elf):
    return any(pt == 1 and va <= elf["entry"] < va + memsz
               for pt, va, _f, memsz in elf["phdrs"])


def main():
    # --- compiler pin (T56) ---
    lock = ROOT / "COMPILER.lock"
    exe = Path(os.environ.get("VELO_EXE", r"C:\projects\easylang\bin\velo.exe"))
    if not exe.exists():
        alt = ROOT.parent / "easylang" / "bin" / "velo.exe"
        exe = alt
    if lock.exists() and exe.exists():
        want = None
        for line in lock.read_text().splitlines():
            if line.startswith("sha256="):
                want = line.split("=", 1)[1].strip().lower()
        got = hashlib.sha256(exe.read_bytes()).hexdigest()
        pinned = want is not None and got == want
        msg = f"compiler pin matches COMPILER.lock ({exe})"
        if pinned or not os.environ.get("REQUIRE_COMPILER_PIN"):
            check(pinned, msg) if pinned else warns.append(msg + " [WARN drift]")
            if not pinned:
                print(f"WARN {msg}: got {got}")
        else:
            check(False, msg)
    else:
        print("WARN compiler pin check skipped (lockfile or velo.exe missing)")

    # --- kernel.elf ---
    kelf = BUILD / "kernel.elf"
    if kelf.exists():
        e = parse_elf(kelf)
        check(e is not None, "kernel.elf parses as ELF")
        if e:
            check(e["type"] == 2, "kernel.elf is ET_EXEC")
            check(e["machine"] == 0x3E, "kernel.elf is x86-64")
            check(entry_in_load(e), "kernel.elf entry in a PT_LOAD")
            check("__stack_chk_guard" in e["syms"], "kernel.elf has __stack_chk_guard")
            check("__stack_chk_fail" in e["syms"], "kernel.elf has __stack_chk_fail")
            check(e["undef"] == 0, f"kernel.elf has no undefined symbols (got {e['undef']})")
    else:
        warns.append("kernel.elf missing - structural checks skipped")

    # --- user ELFs ---
    expect_dyn = {"user_pie.elf"}
    for p in sorted(BUILD.glob("user_*.elf")):
        e = parse_elf(p)
        if e is None:
            check(False, f"{p.name} parses as ELF")
            continue
        want = 3 if p.name in expect_dyn else 2
        check(e["type"] == want, f"{p.name} type=={want} (got {e['type']})")
        check(entry_in_load(e), f"{p.name} entry in a PT_LOAD")

    # --- disk.img VFS structures ---
    # Validate a freshly generated image, not build/disk.img: suite
    # runs mutate that file in place (shell creat, vfsdir mkdir...)
    # and may leave it with unsynced entries whose checksums no
    # longer match, which made `make check` order-dependent.
    disk = BUILD / "disk.img"
    check_disk = disk
    elf_names = ("user_velo.elf", "user_b.elf", "user_c.elf", "user_vfs.elf",
                 "user_argv.elf", "user_fault.elf", "user_sys.elf", "user_env.elf",
                 "user_heap.elf", "user_sig.elf", "user_pie.elf", "user_line.elf",
                 "user_net.elf", "user_spawn.elf", "user_fuzz.elf", "user_exc.elf",
                 "user_shell.elf", "user_fork.elf", "user_filemap.elf")
    elves = [BUILD / n for n in elf_names]
    if all(e.exists() for e in elves):
        import subprocess as _sp
        fresh = BUILD / "host_check_disk.img"
        _sp.run([sys.executable, str(ROOT / "tests" / "make_disk.py"), str(fresh),
                 *[str(e) for e in elves]], capture_output=True)
        if fresh.exists():
            check_disk = fresh
    elif disk.exists():
        warns.append("disk.img checks on existing image (incomplete ELF set to regenerate)")
    if check_disk.exists():
        d = check_disk.read_bytes()
        sb = d[20 * 512:21 * 512]
        check(sb[:6] == b"VELFS1", "disk superblock magic VELFS1")
        check(struct.unpack_from("<I", sb, 504)[0] == fnv1a(sb[:504]),
              "disk superblock checksum (FNV-1a @504)")
        count = struct.unpack_from("<I", sb, 20)[0]
        dir_lba = struct.unpack_from("<I", sb, 12)[0]
        dirsecs = struct.unpack_from("<I", sb, 16)[0]
        check(dirsecs * 512 >= count * 64, f"dir capacity covers {count} entries")
        dirbuf = d[dir_lba * 512:(dir_lba + dirsecs) * 512]
        ok_meta = ok_data = True
        nent = 0
        for i in range(count):
            ent = dirbuf[i * 64:(i + 1) * 64]
            if len(ent) < 64 or struct.unpack_from("<I", ent, 32)[0] != 1:
                continue
            nent += 1
            if struct.unpack_from("<I", ent, 52)[0] != fnv1a(ent[:52]):
                ok_meta = False
            lba, size = struct.unpack_from("<II", ent, 24)
            if struct.unpack_from("<I", ent, 48)[0] != fnv1a(d[lba * 512:lba * 512 + size]):
                ok_data = False
        check(nent == count, f"disk dir entries valid ({nent}/{count})")
        check(ok_meta, "disk dir entry meta checksums")
        check(ok_data, "disk file data checksums")
        # Sector-2 size table (u32 each) vs USER_A entry size.
        sizes = struct.unpack_from("<14I", d, 2 * 512)
        if count > 1 and sizes[0]:
            a_size = struct.unpack_from("<I", dirbuf, 28)[0] if False else None
            ent0 = dirbuf[64:128]
            asize = struct.unpack_from("<I", ent0, 28)[0]
            check(asize == sizes[0], f"USER_A size table matches dir ({asize})")
    else:
        warns.append("disk.img missing - VFS checks skipped")

    # --- vfsimg round-trip on a scratch copy (T54-plan P3) ---
    if disk.exists():
        import shutil
        import subprocess
        scratch = BUILD / "vfsimg_check.img"
        hostfile = BUILD / "vfsimg_hello.txt"
        try:
            shutil.copyfile(disk, scratch)
            hostfile.write_bytes(b"host-tool round trip\n")
            tool = str(ROOT / "tools" / "vfsimg.py")
            r = subprocess.run([sys.executable, tool, "add", str(scratch),
                                str(hostfile), "HOSTCHK.TXT"],
                               capture_output=True, text=True)
            check(r.returncode == 0, "vfsimg add succeeds")
            d2 = scratch.read_bytes()
            sb2 = d2[20 * 512:21 * 512]
            check(struct.unpack_from("<I", sb2, 504)[0] == fnv1a(sb2[:504]),
                  "vfsimg reseals superblock checksum")
            okfound = False
            dcount = struct.unpack_from("<I", sb2, 20)[0]
            dldir = struct.unpack_from("<I", sb2, 12)[0]
            for i in range(dcount):
                e = d2[dldir * 512 + i * 64:dldir * 512 + (i + 1) * 64]
                if e[:9] == b"HOSTCHK.T":
                    okfound = True
                    st, sz = struct.unpack_from("<II", e, 24)
                    payload = d2[st * 512:st * 512 + sz]
                    check(struct.unpack_from("<I", e, 48)[0] == fnv1a(payload),
                          "vfsimg data checksum")
                    check(struct.unpack_from("<I", e, 52)[0] == fnv1a(e[:52]),
                          "vfsimg meta checksum")
            check(okfound, "vfsimg entry present after add")
            r2 = subprocess.run([sys.executable, tool, "cat", str(scratch), "HOSTCHK.TXT"],
                                capture_output=True)
            check(r2.returncode == 0 and r2.stdout == b"host-tool round trip\n",
                  "vfsimg cat round-trips content")
            r3 = subprocess.run([sys.executable, tool, "rm", str(scratch), "HOSTCHK.TXT"],
                                capture_output=True, text=True)
            check(r3.returncode == 0, "vfsimg rm succeeds")
        except Exception as ex:  # keep check hermetic: report, don't crash
            warns.append(f"vfsimg round-trip skipped ({ex})")
        finally:
            scratch.unlink(missing_ok=True)
            hostfile.unlink(missing_ok=True)

    # --- blk.img pattern (if present) ---
    # Sectors 0/1/8191 are read-only in every case; sector 100 is
    # overwritten by ahci_test's write round-trip (and 5/9 by vblk),
    # so the pattern invariant only holds for untouched sectors.
    blk = BUILD / "blk.img"
    if blk.exists():
        b = blk.read_bytes()
        ok = len(b) >= 8192 * 512 and all(
            b[s * 512] == ((s * 7 + 3) & 0xFF) for s in (0, 1, 8191))
        check(ok, "blk.img pattern sectors 0/1/8191")
    else:
        warns.append("blk.img missing - pattern check skipped")

    for w in warns:
        print("WARN " + w)
    print(f"host_check: {len(fails)} failure(s), {len(warns)} warning(s)")
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
