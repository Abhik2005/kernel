#!/usr/bin/env python3
"""Velo kernel QEMU regression suite (ROADMAP M2-M5).

Runs the built ELFs under QEMU, polls the serial log for terminal
markers (instead of fixed sleeps), and asserts expected output.
Cases:
  kernel_disk  stock kernel + ATA disk: PMM/heap/PCI/FB/ATA + ticks
  kernel_nodisk stock kernel without disk: ATA absent tolerated
  pf           injected #PF dump via IST2 (cr2=0x10000000000)
  panic        deliberate div-by-zero via COM1 panic override
  vmm          PS-split/remap/unmap -> #PF (cr2=0x60000000)
  heap         slab stress, exhaustion/OOM=0, recovery, double-free halt
  dev          PCI list + FB screendump pixel check + ATA exact sums
  kbd          monitor sendkey a/b/ret logged between timer ticks
  ring3        user program: syscall write from CPL3 + exit halt
  elfload      user ELF loaded from ATA disk, run at CPL3
  sched        preemptive round-robin: main+A+B threads all progress
  sleep        blocking sleeper thread wakes on tick deadline, others run
  smp          -smp 2: AP trampoline INIT/SIPI startup, ap_main online
  smp_sched    -smp 2: per-CPU scheduling (B pinned to CPU1, A+main CPU0)
  mutex        3 threads x20000 increments under mutex, exact total
  as           per-thread address spaces: same VA, isolated contents
  multi        3 Velo user ELFs from disk run concurrently at CPL3
  vfs          VELFS1 mount/list/read/EOF/cache/missing-file checks
  vfssys       ring3 user program reads HELLO.TXT via open/read/close syscalls
  argv         loader-built initial stack (argc/argv) verified by user prog
  vfs_write    create/write/sync/reopen-persist OUT.TXT via VFS
  sched_pic    preemptive scheduling on PIC/PIT only (no APIC MMIO)
  pmm_smp      -smp 2 concurrent PMM alloc/free stress, exact patterns
  smp_multi    -smp 3: two APs started on separate trampoline pages
  userfault    CPL3 #PF kills only faulting thread, others continue
  grub         stock kernel booted from GRUB ISO (multiboot2)
  limine       stock kernel booted from Limine MBR image (multiboot2)
  bootinfo     GRUB module2 parsing (addr/size/contents verified)
  bootinfo_pvh PVH -initrd modlist parsing (addr/size/contents verified)
  uefi         Limine UEFI (OVMF) boot of stock kernel via ESP image
  acpi         MADT parsing under PVH (-smp 2): RSDP/topology/bases
  ioapic       IOAPIC expansion: serial IRQ4 loopback + ATA IRQ14 + INTx
  msi          MSI-X on virtio-net-pci: TX completion with MSI-X armed
  ecam         ECAM on q35: MCFG window reads match raw CF8
  thread       Dynamic lifecycle: create/exit/recycle slots, PMM stacks, no leak
  idle         Per-CPU idle: sleep-to-idle deadline + SMP AP idle cycle (-smp 2)
  sync         Blocking queues: sem tokens, cond bounded buffer, broadcast
  mutex2       Mutex hardening: owner tokens, violations, IRQ-safe, timeout
  reclaim      Page-table/AS/slab reclamation: exact PMM accounting
  demand       Demand paging: zero/file fault-in, reclaim, ring3 touch
  aslr         User stack ASLR: randomized placements differ, progs run
  stack        User stacks: 8-page span + guard page, overflow kills thread only
  heap2        Heap growth: buddy large allocs, coalescing, poison, double-free
  bigmem       PMM >256MiB: 70000-page contig above old cap (-m 1024)
  vfsdel       VFS delete/rename/truncate + extent/slot reuse
  vfsdir       VFS directories, permissions, timestamps (one level)
  vfssync      VFS checksums + ordered sync + fsync + corruption detect
  ata2         ATA: multi-sector reads, slave drive, LBA48
  partmbr      Partition: VFS on MBR partition offset (LBA 2048)
  partgpt      Partition: VFS on GPT partition offset (LBA 2048)
  dynload      Dynamic loading by VFS filename (two progs, missing-name clean)

Usage: python tests/run_all.py [case ...]     (default: all)
Requires ELFs in build/ (see Makefile targets) and, for ATA cases,
build/disk.img (auto-generated via tests/make_disk.py if missing).
Exit code 0 iff every selected case passes.
"""
import shutil
import struct
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BUILD = ROOT / "build"
DISK = BUILD / "disk.img"


class QemuRun:
    """One QEMU process with serial-to-file; optional stdio monitor."""

    def __init__(self, name, elf, extra_args=(), monitor=False, use_kernel=True):
        self.log_path = BUILD / f"serial_{name}.log"
        self.log_path.unlink(missing_ok=True)
        self.err_path = BUILD / f"qemu_{name}.err"
        self.err_path.unlink(missing_ok=True)
        self._err_fh = open(self.err_path, "wb")
        args = ["qemu-system-x86_64"]
        # Cases may override the CPU model (baremetal: qemu64);
        # duplicate -cpu flags are rejected by some QEMU builds.
        if "-cpu" not in extra_args:
            args += ["-cpu", "max"]
        if use_kernel:
            args += ["-kernel", str(elf)]
        args += ["-serial", f"file:{self.log_path}",
                 "-display", "none", "-no-reboot", "-m", "128", *extra_args]
        if monitor:
            args += ["-monitor", "stdio"]
        self.proc = subprocess.Popen(
            args, cwd=ROOT,
            stdin=subprocess.PIPE if monitor else subprocess.DEVNULL,
            stdout=subprocess.DEVNULL, stderr=self._err_fh)
        self.name = name

    def text(self):
        try:
            return self.log_path.read_bytes().decode("ascii", "replace")
        except FileNotFoundError:
            return ""

    def wait_for(self, marker, timeout):
        deadline = time.time() + timeout
        while time.time() < deadline:
            if marker in self.text():
                return True
            if self.proc.poll() is not None:
                return marker in self.text()
            time.sleep(0.2)
        return marker in self.text()

    def monitor(self, cmd):
        assert self.proc.stdin is not None
        self.proc.stdin.write(f"{cmd}\n".encode())
        self.proc.stdin.flush()

    def kill(self):
        if self.proc.poll() is None:
            self.proc.kill()
            self.proc.wait(timeout=10)
        try:
            self._err_fh.close()
        except Exception:
            pass


def check(cond, label):
    return (bool(cond), label)


def run_and_assert(name, elf_rel, extra, done_marker, timeout, asserts, monitor=False, after=None, use_kernel=True):
    elf = BUILD / elf_rel
    if not elf.exists():
        return False, [(False, f"{elf_rel} missing - build it first (see Makefile)")]
    q = QemuRun(name, elf, extra, monitor=monitor, use_kernel=use_kernel)
    try:
        reached = q.wait_for(done_marker, timeout) if after is None else after(q, done_marker, timeout)
    finally:
        text = q.text()
        q.kill()
    results = [check(r, lbl) for r, lbl in asserts(text)]
    results.append(check(reached, f"reached marker {done_marker!r} within {timeout}s"))
    return all(ok for ok, _ in results), results


def ensure_disk():
    # Regenerate whenever all user ELFs exist so embedded payloads are
    # never stale (1 MiB rewrite is cheap); checksum sectors 0-1 are
    # unaffected by the embedding. make_disk.py assigns LBAs
    # positionally over argv, so a partial subset would shift every
    # ELF after the gap into the wrong slot -- only regenerate from a
    # complete set (or when no image exists at all).
    elves = [BUILD / n for n in ("user_velo.elf", "user_b.elf", "user_c.elf", "user_vfs.elf", "user_argv.elf", "user_fault.elf", "user_sys.elf", "user_env.elf", "user_heap.elf", "user_sig.elf", "user_pie.elf", "user_line.elf", "user_net.elf", "user_spawn.elf", "user_fuzz.elf", "user_exc.elf", "user_shell.elf", "user_fork.elf", "user_filemap.elf")]
    present = [str(e) for e in elves if e.exists()]
    if len(present) == len(elves) or not DISK.exists():
        args = [sys.executable, str(ROOT / "tests" / "make_disk.py"), str(DISK), *present]
        subprocess.run(args, check=True, cwd=ROOT)
    elif len(present) != len(elves):
        print(f"warn: {len(elves) - len(present)} user ELF(s) missing; keeping existing disk.img")


def tps_positive(t):
    parts = t.split("[apic] LAPIC ticks/sec=")
    if len(parts) < 2:
        return False
    toks = parts[1].split()
    return bool(toks) and toks[0].isdigit() and int(toks[0]) > 0


def case_kernel_disk():
    ensure_disk()
    extra = ["-drive", f"file={DISK},format=raw,if=ide,index=0"]
    return run_and_assert(
        "kernel_disk", "kernel.elf", extra, "tick 1000", 40,
        lambda t: [
            ("[pmm] PVH memmap entries=7" in t, "[pmm] PVH memmap parsed"),
            ("[heap] smoke ok" in t, "[heap] smoke ok"),
            ("[apic] LAPIC timer + IOAPIC keyboard active (PIC masked)" in t, "[apic] LAPIC/IOAPIC active"),
            (tps_positive(t), "LAPIC timer calibrated against RTC (tps>0)"),
            ("[pmm] alloc hint=" in t, "PMM allocation hint randomized (T27)"),
            ("[acpi] MADT ok=1" in t, "MADT parsed (PVH boot)"),
            ("[acpi] MADT lapic base=0x00000000fee00000" in t, "LAPIC base from MADT"),
            ("[pci] devices=6" in t, "[pci] 6 devices"),
            ("[fb] PCI VGA framebuffer 1024x768x32" in t, "[fb] framebuffer up"),
            ("[ata] sector0 word sum=0x0000000000802356" in t, "[ata] sector0 sum exact"),
            ("[rtc] epoch=" in t, "RTC wall clock logged"),
            ("tick 100" in t, "timer ticks after sti"),
        ])


def case_kernel_nodisk():
    return run_and_assert(
        "kernel_nodisk", "kernel.elf", (), "tick 1000", 40,
        lambda t: [
            ("[ata] no device" in t, "[ata] absent tolerated"),
            ("[fb] PCI VGA framebuffer 1024x768x32" in t, "[fb] framebuffer up"),
            ("[cpu] interrupts on" in t, "interrupts on"),
        ])


def case_pf():
    return run_and_assert(
        "pf", "pf_test.elf", (), "[halted: exception]", 20,
        lambda t: [
            ("vec=14" in t, "vec=14"),
            ("cr2=0x0000010000000000" in t, "cr2=0x10000000000"),
        ])


def case_panic():
    return run_and_assert(
        "panic", "panic_test.elf", (), "[velo panic] division by zero", 20,
        lambda t: [
            ("[panic test] triggering deliberate division by zero" in t, "banner before fault"),
        ])


def case_vmm():
    return run_and_assert(
        "vmm", "vmm_test.elf", (), "[halted: exception]", 25,
        lambda t: [
            ("[vmm] split map write/readback ok=1" in t, "PS-split map ok"),
            ("[vmm] remap va==pa3 ok=1" in t, "remap va==pa3"),
            ("[vmm] remap pa2 preserved ok=1" in t, "remap pa2 preserved"),
            ("[vmm] unmap ok=1" in t, "unmap ok"),
            ("cr2=0x0000000060000000" in t, "unmapped read #PF cr2=0x60000000"),
        ])


def case_heap():
    return run_and_assert(
        "heap", "heap_test.elf", (), "[heap] halted: bad free", 40,
        lambda t: [
            ("[heap] zone-over-slab ok=1" in t, "zone-over-slab"),
            ("[heap] pattern alloc ok=1" in t, "pattern alloc"),
            ("[heap] LIFO reuse ok=1" in t, "LIFO reuse"),
            ("[pmm] contig16 page2 ok=1" in t, "contig16"),
            ("OOM returned 0" in t, "OOM returns 0"),
            ("[heap] recovered alloc ok=1" in t, "recovery alloc"),
            ("bad slab magic" in t, "double free of returned slab detected (magic poisoned, T25)"),
        ])


def case_dev():
    ensure_disk()
    ppm = BUILD / "fb.ppm"
    ppm.unlink(missing_ok=True)

    def after(q, _marker, timeout):
        if not q.wait_for("[dev] done", timeout):
            return False
        q.monitor(f"screendump {ppm}")
        time.sleep(1.5)
        return True

    extra = ["-drive", f"file={DISK},format=raw,if=ide,index=0"]
    ok, results = run_and_assert(
        "dev", "dev_test.elf", extra, "[dev] done", 25,
        lambda t: [
            ("[dev] pci devices=6" in t, "pci devices=6"),
            ("[pci] VGA BAR0=0x00000000fd000000" in t, "VGA BAR0 captured"),
            ("[pci] VGA BAR0 size=16777216" in t, "VGA BAR0 sized 16MiB (T72)"),
            ("[fb] DISPI id=0x000000000000b0c0" in t, "DISPI id readback"),
            ("[ata] sectors0-1 word sum=0x0000000000ffa356" in t, "ATA sum0-1 exact"),
            ("[ata] sector0 word255=0x000000000000aa55" in t, "ATA MBR sig exact"),
        ], monitor=True, after=after)
    # Framebuffer pixel evidence (best-effort via PIL)
    pix_ok, pix_label = True, "screendump exists (PIL unavailable, pixel check skipped)"
    if ppm.exists():
        try:
            from PIL import Image
            im = Image.open(ppm).convert("RGB")
            if im.size == (1024, 768):
                px = im.load()
                nonblack = sum(1 for y in range(0, 48) for x in range(0, 256)
                               if px[x, y] != (0, 0, 0))
                pix_ok = nonblack > 500
                pix_label = f"screendump 1024x768, {nonblack} text pixels in top-left"
            else:
                pix_ok, pix_label = False, f"screendump size {im.size} != 1024x768"
        except ImportError:
            pix_ok, pix_label = True, "screendump exists (PIL unavailable, pixel check skipped)"
    else:
        pix_ok, pix_label = False, "screendump missing"
    return ok and pix_ok, results + [(pix_ok, pix_label)]


def case_kbd():
    def after(q, _marker, timeout):
        if not q.wait_for("[cpu] interrupts on", timeout):
            return False
        time.sleep(1.0)
        for key in ("a", "b", "ret"):
            q.monitor(f"sendkey {key}")
            time.sleep(0.7)
        if not q.wait_for("key: <enter>", 10):
            return False
        # T44: shift, caps lock, ctrl, and release events.
        q.monitor("sendkey shift-a")
        time.sleep(0.7)
        if not q.wait_for("key: A", 10):
            return False
        q.monitor("sendkey caps_lock")
        time.sleep(0.4)
        q.monitor("sendkey c")
        time.sleep(0.7)
        if not q.wait_for("key: C", 10):
            return False
        q.monitor("sendkey caps_lock")
        time.sleep(0.4)
        q.monitor("sendkey ctrl-c")
        time.sleep(0.7)
        if not q.wait_for("key: ^C", 10):
            return False
        q.monitor("sendkey d")
        time.sleep(0.7)
        if not q.wait_for("key-up: d", 10):
            return False
        return q.wait_for("tick 100", 20)

    return run_and_assert(
        "kbd", "kernel.elf", (), "key: <enter>", 30,
        lambda t: [
            ("[kbd] controller test ok=1" in t, "8042 controller self-test"),
            ("[kbd] iface test ok=1" in t, "8042 interface test"),
            ("[kbd] enable ack ok=1" in t, "keyboard enable ACK"),
            ("key: a" in t, "key a logged"),
            ("key: b" in t, "key b logged"),
            ("key: A" in t, "shift-a logged uppercase"),
            ("key: C" in t, "caps-lock c logged uppercase"),
            ("key: ^C" in t, "ctrl-c logged caret notation"),
            ("key-up: d" in t, "release event logged"),
            ("tick 100" in t, "ticks run alongside keys"),
        ], monitor=True, after=after)


def case_ring3():
    return run_and_assert(
        "ring3", "ring3_test.elf", (), "[ring3] halted", 25,
        lambda t: [
            ("[ring3] user maps ok=1" in t, "user pages mapped USER|RW"),
            ("user says hi!" in t, "syscall1 write from ring3"),
            ("[ring3] user exited code=7" in t, "syscall2 exit code=7"),
        ])


def case_elfload():
    ensure_disk()
    extra = ["-drive", f"file={DISK},format=raw,if=ide,index=0"]
    return run_and_assert(
        "elfload", "elfload_test.elf", extra, "[elf] halted", 25,
        lambda t: [
            ("[elf] entry=0x" in t, "ELF entry parsed"),
            ("[elf] loaded ok" in t, "PT_LOAD segments mapped (RX text + RW data)"),
            ("hello from Velo!" in t, "syscall1 write from Velo user prog"),
            ("data+bss ok" in t, ".data copy + .bss zero-fill verified by user prog"),
            ("[elf] user exited code=12" in t, "syscall2 exit code=12"),
        ])


def case_sched():
    def after(q, _marker, timeout):
        # Rotation is MAIN -> A -> B: MAIN may log before B's first
        # slice, so wait for both thread markers explicitly.
        return q.wait_for("[thread MAIN] laps=", timeout) and q.wait_for("[thread B] laps=", 20)

    return run_and_assert(
        "sched", "sched_test.elf", (), "[thread MAIN] laps=", 40,
        lambda t: [
            ("[sched] preemptive round-robin on, threads=3" in t, "scheduler enabled 3 threads"),
            ("[thread A] laps=" in t, "thread A progressed (preempted)"),
            ("[thread B] laps=" in t, "thread B progressed (preempted)"),
            ("[thread MAIN] laps=" in t, "main thread progressed (preempted)"),
        ], after=after)


def case_sleep():
    def after(q, _marker, timeout):
        # Wait for two full sleep/wake cycles of the sleeper thread.
        deadline = time.time() + timeout
        while time.time() < deadline:
            if q.text().count("[sleeper] woke") >= 2:
                return True
            if q.proc.poll() is not None:
                break
            time.sleep(0.25)
        return q.text().count("[sleeper] woke") >= 2

    return run_and_assert(
        "sleep", "sleep_test.elf", (), "[sleeper] woke", 60,
        lambda t: [
            ("[sched] preemptive round-robin on, threads=3" in t, "scheduler enabled"),
            ("[sleeper] sleeping 300 ticks" in t, "sleeper blocks"),
            (t.count("[sleeper] woke") >= 2, "sleeper woke twice (tick deadline)"),
            ("[worker] laps=" in t, "worker progressed during sleeps"),
            ("[thread MAIN] laps=" in t, "main progressed during sleeps"),
        ], after=after)


def case_smp():
    return run_and_assert(
        "smp", "smp_test.elf", ["-smp", "2"], "[bsp] AP online confirmed", 40,
        lambda t: [
            ("[apic] LAPIC timer + IOAPIC keyboard active" in t, "BSP APIC up"),
            ("[ap] online lapic_id=1" in t, "AP online with LAPIC id 1"),
            ("[smp] trampoline bytes=" in t, "trampoline copied"),
        ])


def case_smp_sched():
    def after(q, _marker, timeout):
        return (q.wait_for("[thread B] laps=", timeout)
                and q.wait_for("[thread A] laps=", 20)
                and q.wait_for("vec=14", 20))

    return run_and_assert(
        "smp_sched", "smp_sched_test.elf", ["-smp", "2"], "[thread B] laps=", 40,
        lambda t: [
            ("[ap] online lapic_id=1" in t, "AP online id=1"),
            ("[bsp] AP online confirmed" in t, "BSP confirmed AP"),
            ("[thread A] laps=" in t, "thread A progressed on CPU0"),
            ("[thread B] laps=" in t, "thread B progressed on CPU1"),
            ("cpu=1" in t, "thread B reports cpu=1"),
            ("[thread MAIN] laps=" in t, "main progressed on CPU0"),
            ("vec=14" in t and "cr2=0x0000010000000000" in t, "AP #PF delivered via CPU1 IST2 (per-CPU TSS)"),
        ], after=after)


def case_mutex():
    return run_and_assert(
        "mutex", "mutex_test.elf", (), "[mutex] halted", 40,
        lambda t: [
            ("[mutex] thread A done" in t, "thread A completed 20000 increments"),
            ("[mutex] thread B done" in t, "thread B completed 20000 increments"),
            ("[mutex] final counter=60000" in t, "final counter exact (no lost updates)"),
            ("[mutex] ok=1" in t, "mutex ok flag"),
        ])


def case_as():
    return run_and_assert(
        "as", "as_test.elf", (), "[as] halted", 40,
        lambda t: [
            ("[A] priv ok=1" in t, "thread A private page (0xAAAA)"),
            ("[B] priv ok=1" in t, "thread B private page (0xBBBB) same VA"),
            ("[MAIN] priv ok=1" in t, "main private page (0xCCCC) same VA"),
            ("[as] isolation verified" in t, "isolation verified line"),
        ])


def case_multi():
    ensure_disk()
    extra = ["-drive", f"file={DISK},format=raw,if=ide,index=0"]

    def after(q, _marker, timeout):
        return q.wait_for("[multi] halted", timeout)

    return run_and_assert(
        "multi", "multi_test.elf", extra, "[multi] halted", 60,
        lambda t: [
            ("[multi] loads ok=1" in t, "three ELFs loaded into own ASs"),
            ("hello from Velo!" in t, "program A output"),
            (t.count("B!") >= 5, "program B output interleaved"),
            (t.count("C!") >= 5, "program C output interleaved"),
            ("[multi] all done ok=1" in t, "exit codes 12/21/22 recorded"),
        ], after=after)


def case_vfs():
    ensure_disk()
    extra = ["-drive", f"file={DISK},format=raw,if=ide,index=0"]

    def hits_ok(t):
        import re
        m = re.search(r"\[vfs\] cache hits=(\d+)", t)
        return bool(m) and int(m.group(1)) >= 1

    return run_and_assert(
        "vfs", "vfs_test.elf", extra, "[vfs] halted", 40,
        lambda t: [
            ("[vfs] mounted, files=20" in t, "VELFS1 mounted (20 files)"),
            ("USER_A.ELF" in t and "USER_B.ELF" in t and "HELLO.TXT" in t, "directory listed"),
            ("[vfs] hello ok=1" in t, "HELLO.TXT contents verified"),
            ("[vfs] eof ok=1" in t, "EOF read returns 0"),
            ("[vfs] reread ok=1" in t, "reopen reread ok"),
            (hits_ok(t), "sector cache hits >= 1"),
            ("[vfs] elf magic ok=1" in t, "USER_B.ELF magic via VFS"),
            ("[vfs] missing ok=1" in t, "missing file open fails"),
        ])


def case_vfssys():
    ensure_disk()
    extra = ["-drive", f"file={DISK},format=raw,if=ide,index=0"]
    return run_and_assert(
        "vfssys", "vfs_syscall_test.elf", extra, "[vfssys] halted", 40,
        lambda t: [
            ("[vfs] mounted, files=20" in t, "VFS mounted in kernel"),
            ("user read hello ok" in t, "ring3 read HELLO.TXT via syscall"),
            ("user eof ok" in t, "ring3 EOF read via syscall"),
            ("badptr rejected" in t, "kernel-VA read/write rejected (-1)"),
            ("[vfssys] user exited code=41" in t, "exit code 41"),
        ])


def case_argv():
    ensure_disk()
    extra = ["-drive", f"file={DISK},format=raw,if=ide,index=0"]
    return run_and_assert(
        "argv", "argv_test.elf", extra, "[argv] halted", 40,
        lambda t: [
            ("argv ok" in t, "user verified argc=2 + both argv strings"),
            ("[argv] user exited code=52" in t, "exit code 52"),
        ])


def case_vfs_write():
    ensure_disk()
    extra = ["-drive", f"file={DISK},format=raw,if=ide,index=0"]
    return run_and_assert(
        "vfs_write", "vfs_write_test.elf", extra, "[vfs] halted", 40,
        lambda t: [
            ("[vfs] create ok=1" in t, "OUT.TXT created (bump allocation)"),
            ("[vfs] wrote ok=1" in t, "two chunks written"),
            ("OUT.TXT size=100" in t, "directory shows OUT.TXT size=100 after sync"),
            ("[vfs] persist ok=1" in t, "contents persist after cache invalidate"),
            ("[vfs] tail ok=1" in t and "[vfs] eof ok=1" in t, "tail read + EOF"),
            ("[vfs] dup ok=1" in t, "duplicate create rejected"),
        ])


def case_sched_pic():
    def after(q, _marker, timeout):
        return q.wait_for("[thread B] laps=", timeout) and q.wait_for("[thread A] laps=", 20)

    return run_and_assert(
        "sched_pic", "sched_pic_test.elf", (), "[thread B] laps=", 30,
        lambda t: [
            ("[pic] scheduler on PIT path (no APIC)" in t, "PIC-only boot marker"),
            ("LAPIC timer" not in t, "no LAPIC activity (MMIO untouched)"),
            ("[thread A] laps=" in t, "thread A progressed under PIC"),
            ("[thread B] laps=" in t, "thread B progressed under PIC"),
            ("[thread MAIN] laps=" in t, "main progressed under PIC"),
        ], after=after)


def case_pmm_smp():
    return run_and_assert(
        "pmm_smp", "pmm_smp_test.elf", ["-smp", "2"], "[pmm] smp stress halted", 60,
        lambda t: [
            ("[ap] online lapic_id=1" in t, "AP online"),
            ("[bsp] AP online confirmed" in t, "BSP confirmed AP"),
            ("[pmm] smp stress ok=1" in t, "concurrent alloc/free exact (no double-hand, free count restored)"),
        ])


def case_smp_multi():
    return run_and_assert(
        "smp_multi", "smp_multi_test.elf", ["-smp", "3"], "[bsp] all APs online", 60,
        lambda t: [
            ("[ap] online lapic_id=1" in t, "AP1 online (page 0x7000)"),
            ("[ap] online lapic_id=2" in t, "AP2 online (page 0x8000)"),
            ("[bsp] all APs online" in t, "BSP confirmed both APs"),
        ])


def case_smp4():
    return run_and_assert(
        "smp4", "smp_multi_test.elf", ["-smp", "4"], "[bsp] all APs online", 90,
        lambda t: [
            ("[ap] online lapic_id=1" in t, "AP1 online (page 0x7000)"),
            ("[ap] online lapic_id=2" in t, "AP2 online (page 0x8000)"),
            ("[ap] online lapic_id=3" in t, "AP3 online (page 0x9000)"),
            ("[bsp] all APs online" in t, "BSP confirmed all APs"),
        ])


def case_smp8():
    return run_and_assert(
        "smp8", "smp8_test.elf", ["-smp", "8"], "[smp8] all APs online", 240,
        lambda t: [
            ("[ap] online lapic_id=1" in t, "AP1 online (page 0x7000)"),
            ("[ap] online lapic_id=4" in t, "AP4 online (page 0xa000)"),
            ("[ap] online lapic_id=7" in t, "AP7 online (page 0xd000)"),
            ("[smp8] all APs online" in t, "BSP confirmed all 7 APs"),
        ])


def case_smpboot():
    # T90: stock kernel brings up APs itself (no test harness code):
    # APs online from MADT topology, shell still launches on BSP.
    ensure_disk()
    extra = ["-smp", "4",
             "-drive", f"file={DISK},format=raw,if=ide,index=0",
             "-d", "int,cpu_reset", "-D", str(BUILD / "qemu_smpboot_int.err")]
    return run_and_assert(
        "smpboot", "kernel.elf", extra, "tick 1000", 90,
        lambda t: [
            ("[smp] AP online lapic_id=1" in t, "AP1 online (stock bring-up)"),
            ("[smp] AP online lapic_id=2" in t, "AP2 online (stock bring-up)"),
            ("[smp] AP online lapic_id=3" in t, "AP3 online (stock bring-up)"),
            ("[smp] APs started=3" in t, "BSP started 3 APs"),
            ("[init] shell thread=" in t, "shell launched on BSP"),
        ])


def case_balance():
    return run_and_assert(
        "balance", "balance_test.elf", ["-smp", "2"], "[balance] test halted", 90,
        lambda t: [
            ("[balance] migrated ok=1" in t, "waiting worker stolen to idle CPU1"),
            ("[balance] pmm restored ok=1" in t, "PMM baseline restored after reap"),
            ("[balance] test ok=1" in t, "load balancing verified"),
        ])


def case_userfault():
    ensure_disk()
    extra = ["-drive", f"file={DISK},format=raw,if=ide,index=0"]
    return run_and_assert(
        "userfault", "userfault_test.elf", extra, "[recover] halted", 40,
        lambda t: [
            ("F before fault" in t, "faulting program ran first"),
            ("[exc] killing faulting user thread" in t, "dispatch killed only faulting thread"),
            ("[user] prog exited code=12" in t, "surviving program exited normally"),
            ("[recover] ok=1" in t, "recovery verified by main thread"),
        ])


def case_grub():
    ensure_disk()
    iso = BUILD / "kernel_grub.iso"
    if not iso.exists():
        return False, [(False, "kernel_grub.iso missing - build with: make build/kernel_grub.iso")]
    extra = ["-cdrom", str(iso), "-boot", "order=d",
             "-drive", f"file={DISK},format=raw,if=ide,index=0"]
    return run_and_assert(
        "grub", "kernel.elf", extra, "tick 1000", 40,
        lambda t: [
            ("[pmm] ready" in t, "kernel booted via GRUB multiboot2"),
            ("[fb] PCI VGA framebuffer 1024x768x32" in t, "framebuffer up via GRUB boot"),
            ("[vfs] mounted, files=20" in t, "VFS mounted (ATA disk attached)"),
            ("[acpi] MADT ok=1" in t, "MADT parsed via GRUB boot"),
        ], use_kernel=False)


def case_limine():
    img = BUILD / "limine_mbr.img"
    if not img.exists():
        return False, [(False, "limine_mbr.img missing - build with: make build/limine_mbr.img")]
    extra = ["-drive", f"file={img},format=raw,if=ide,index=0", "-boot", "order=c"]
    return run_and_assert(
        "limine", "kernel.elf", extra, "tick 1000", 40,
        lambda t: [
            ("[pmm] ready" in t, "kernel booted via Limine multiboot2"),
            ("[fb] PCI VGA framebuffer 1024x768x32" in t, "framebuffer up via Limine boot"),
            ("[acpi] MADT ok=1" in t, "MADT parsed via Limine boot"),
        ], use_kernel=False)


def case_bootinfo():
    iso = BUILD / "kernel_bootinfo.iso"
    if not iso.exists():
        return False, [(False, "kernel_bootinfo.iso missing - build with: make build/kernel_bootinfo.iso")]
    extra = ["-cdrom", str(iso), "-boot", "order=d"]
    return run_and_assert(
        "bootinfo", "bootinfo_test.elf", extra, "[bootinfo] halted", 40,
        lambda t: [
            ("[bootinfo] modules=1" in t, "one GRUB module parsed (type 3)"),
            ("[bootinfo] module ok=1" in t, "module addr/size/contents verified"),
        ], use_kernel=False)


def case_bootinfo_pvh():
    ensure_disk()
    extra = ["-initrd", str(BUILD / "initrd.bin")]
    return run_and_assert(
        "bootinfo_pvh", "bootinfo_test.elf", extra, "[bootinfo] halted", 40,
        lambda t: [
            ("[bootinfo] modules=1" in t, "one PVH module parsed (modlist)"),
            ("[bootinfo] module ok=1" in t, "module addr/size/contents verified"),
        ])


def case_uefi():
    import shutil
    img = BUILD / "limine_uefi.img"
    code = BUILD / "OVMF_CODE_4M.fd"
    vars_src = BUILD / "OVMF_VARS_4M.fd"
    if not img.exists() or not code.exists() or not vars_src.exists():
        return False, [(False, "UEFI image/firmware missing - build with: make build/limine_uefi.img")]
    vars_run = BUILD / "OVMF_VARS_RUN.fd"
    shutil.copy(vars_src, vars_run)
    extra = ["-drive", f"if=pflash,format=raw,readonly=on,file={code}",
             "-drive", f"if=pflash,format=raw,file={vars_run}",
             "-drive", f"file={img},format=raw,if=ide,index=0", "-boot", "order=c"]
    return run_and_assert(
        "uefi", "kernel.elf", extra, "tick 1000", 60,
        lambda t: [
            ("[pmm] ready" in t, "kernel booted via Limine UEFI (multiboot2)"),
            ("[fb] " in t, "framebuffer initialized under UEFI boot"),
            ("tick 100" in t, "timer ticks after UEFI boot"),
            ("[acpi] MADT ok=1" in t, "MADT parsed via UEFI boot"),
        ], use_kernel=False)


def case_acpi():
    extra = ["-smp", "2"]
    return run_and_assert(
        "acpi", "acpi_test.elf", extra, "[acpi] test halted", 40,
        lambda t: [
            ("[acpi] MADT ok=1" in t, "MADT parsed (RSDP discovered under PVH)"),
            ("[acpi] MADT cpus=2" in t, "CPU topology: 2 LAPIC entries (-smp 2)"),
            ("[acpi] MADT ioapics=1" in t, "one IOAPIC from MADT"),
            ("[acpi] MADT lapic base=0x00000000fee00000" in t, "standard LAPIC base from MADT"),
            ("[acpi] test ok=1" in t, "acpi_test internal checks pass"),
        ])


def case_ioapic():
    ensure_disk()
    extra = ["-drive", f"file={DISK},format=raw,if=ide,index=0"]
    return run_and_assert(
        "ioapic", "ioapic_test.elf", extra, "[ioapic] test halted", 60,
        lambda t: [
            ("[apic] IOAPIC serial pin4 vec34 active" in t, "serial IRQ4 redirected to vec34"),
            ("[apic] IOAPIC ATA pin14 vec35 active" in t, "ATA IRQ14 redirected to vec35"),
            ("[ioapic] loopback ok=1" in t, "COM1 loopback RX via IRQ4 ring"),
            ("[ioapic] test ok=1" in t, "ioapic_test internal checks pass"),
        ])


def case_msi():
    ensure_disk()
    extra = ["-device", "virtio-net-pci",
             "-drive", f"file={DISK},format=raw,if=ide,index=0"]
    return run_and_assert(
        "msi", "msi_test.elf", extra, "[msi] test halted", 60,
        lambda t: [
            (("[pci] MSI-X enabled" in t) or ("[pci] MSI enabled" in t),
             "MSI-X programmed on virtio-net-pci"),
            ("[msi] used idx=0x0000000000000001" in t, "virtio TX completed with MSI-X armed"),
            ("[msi] test ok=1" in t, "msi_test internal checks pass"),
        ])


def case_ecam():
    extra = ["-machine", "q35"]
    return run_and_assert(
        "ecam", "ecam_test.elf", extra, "[ecam] test halted", 60,
        lambda t: [
            ("[acpi] MCFG base=0x00000000b0000000" in t, "MCFG parsed (q35 ECAM window)"),
            ("[pci] ECAM base=0x00000000b0000000" in t, "PCI layer using ECAM"),
            ("[ecam] test ok=1" in t, "ECAM reads match raw CF8 for all devices"),
        ])


def case_thread():
    return run_and_assert(
        "thread", "thread_test.elf", (), "[thread] test halted", 60,
        lambda t: [
            ("[thread] phase1 ok=1" in t, "create/run/exit/recycle slot1 x6, args intact"),
            ("[thread] phase2 ok=1" in t, "3 concurrent loopers complete exactly"),
            ("[thread] phase3 ok=1" in t, "destroy blocked thread reclaims slot+stack"),
            ("[thread] workers=7" in t, "worker count incl. recycled slot"),
            ("[thread] test ok=1" in t, "thread lifecycle internal checks pass (incl. PMM baseline)"),
        ])


def case_idle():
    extra = ["-smp", "2"]
    return run_and_assert(
        "idle", "idle_test.elf", extra, "[idle] test halted", 90,
        lambda t: [
            ("[idle] phaseA ok=1" in t, "sleep blocks to deadline via idle loop"),
            ("[idle] phaseB ok=1" in t, "created worker preempts idle, completes, reaped"),
            ("[idle] phaseC ok=1" in t, "AP idle->worker->idle cycle on CPU1"),
            ("[idle] test ok=1" in t, "idle internal checks pass"),
        ])


def case_sync():
    return run_and_assert(
        "sync", "sync_test.elf", (), "[sync] test halted", 60,
        lambda t: [
            ("[sync] sem ok=1" in t, "semaphore blocking + token transfer + trywait"),
            ("[sync] cond ok=1" in t, "condvar bounded buffer 12345 in order"),
            ("[sync] bcast ok=1" in t, "FIFO single-signal then broadcast"),
            ("[sync] test ok=1" in t, "sync internal checks pass"),
        ])


def case_mutex2():
    return run_and_assert(
        "mutex2", "mutex2_test.elf", (), "[mutex2] test halted", 60,
        lambda t: [
            ("[mutex] unlock by non-owner" in t, "non-owner unlock refused+logged"),
            ("[mutex] recursive lock" in t, "recursive lock refused+logged"),
            ("[mutex2] test ok=1" in t, "mutex hardening internal checks pass"),
        ])


def case_reclaim():
    return run_and_assert(
        "reclaim", "reclaim_test.elf", (), "[reclaim] test halted", 60,
        lambda t: [
            ("[reclaim] unmap ok=1" in t, "unmap returns empty PT/PD/PDPT pages"),
            ("[reclaim] as ok=1" in t, "thread-exit AS destroy restores PMM exactly"),
            ("[reclaim] slab ok=1" in t, "fully-free slabs return to PMM"),
            ("[reclaim] test ok=1" in t, "reclaim internal checks pass"),
        ])


def case_demand():
    ensure_disk()
    extra = ["-initrd", str(BUILD / "initrd.bin")]
    return run_and_assert(
        "demand", "demand_test.elf", extra, "[demand] test halted", 60,
        lambda t: [
            ("[demand] zero ok=1" in t, "demand-zero fault-in on touch"),
            ("[demand] file ok=1" in t, "demand-file fault-in from initrd module"),
            ("[demand] reclaim ok=1" in t, "clean demand pages reclaimed, dirty kept, refault zero"),
            ("[demand] ring3 ok=1" in t, "ring3 lazy USER page fault-in + exit 33"),
        ])


def case_aslr():
    ensure_disk()
    extra = ["-drive", f"file={DISK},format=raw,if=ide,index=0"]
    return run_and_assert(
        "aslr", "aslr_test.elf", extra, "[aslr] test halted", 60,
        lambda t: [
            ("[aslr] stacks differ ok=1" in t, "two loads get different in-window stack VAs"),
            ("[aslr] test ok=1" in t, "randomized-stack programs run to expected exit codes"),
        ])


def case_stack():
    ensure_disk()
    extra = ["-drive", f"file={DISK},format=raw,if=ide,index=0"]
    return run_and_assert(
        "stack", "stack_test.elf", extra, "[stack] test halted", 60,
        lambda t: [
            ("[stack] span ok=1" in t, "8-page stack mapped, guard page below unmapped"),
            ("[stack] overflow ok=1" in t, "overflow kills only the offending thread, PMM restored"),
            ("[stack] test ok=1" in t, "stack internal checks pass"),
        ])


def case_heap2():
    return run_and_assert(
        "heap2", "heap2_test.elf", (), "[heap] halted: double free", 60,
        lambda t: [
            ("[heap2] large ok=1" in t, "large buddy alloc/free + deterministic reuse"),
            ("[heap2] buddy ok=1" in t, "buddy coalesce serves 400K after freeing 60K pair"),
            ("[heap2] poison ok=1" in t, "freed slab chunks poisoned 0xA5"),
            ("[heap] DOUBLE FREE (large)" in t, "large double free detected (halt)"),
        ])


def case_bigmem():
    extra = ["-machine", "q35", "-m", "1024",
             "-object", "memory-backend-ram,size=512M,id=mem0",
             "-object", "memory-backend-ram,size=512M,id=mem1",
             "-numa", "node,nodeid=0,memdev=mem0",
             "-numa", "node,nodeid=1,memdev=mem1"]
    return run_and_assert(
        "bigmem", "bigmem_test.elf", extra, "[bigmem] test halted", 90,
        lambda t: [
            ("[bigmem] test ok=1" in t, "contig crosses 256MiB ceiling, free count restored"),
        ])


def case_vfsdel():
    ensure_disk()
    extra = ["-drive", f"file={DISK},format=raw,if=ide,index=0"]
    return run_and_assert(
        "vfsdel", "vfsdel_test.elf", extra, "[vfsdel] test halted", 60,
        lambda t: [
            ("[vfsdel] delete ok=1" in t, "delete frees entry+extent, reopen fails"),
            ("[vfsdel] rename ok=1" in t, "rename moves file, clashes refused"),
            ("[vfsdel] trunc ok=1" in t, "shrink/extend with zero-fill, blocked extend refused"),
            ("[vfsdel] test ok=1" in t, "sync persistence across cache invalidation"),
        ])


def case_vfsdir():
    ensure_disk()
    extra = ["-drive", f"file={DISK},format=raw,if=ide,index=0"]
    return run_and_assert(
        "vfsdir", "vfsdir_test.elf", extra, "[vfsdir] test halted", 60,
        lambda t: [
            ("[vfsdir] dirs ok=1" in t, "mkdir + slashed create/open, parent required"),
            ("[vfsdir] perms ok=1" in t, "chmod gates open(read) and write"),
            ("[vfsdir] mtime ok=1" in t, "mtime bumps on write (RTC seconds)"),
            ("[vfsdir] nested ok=1" in t, "nested NA/NB paths, ancestor enforcement, subtree rename"),
            ("[vfsdir] test ok=1" in t, "dir rename rewrites children, empty-only delete"),
        ])


def case_vfssync():
    ensure_disk()
    extra = ["-drive", f"file={DISK},format=raw,if=ide,index=0"]
    return run_and_assert(
        "vfssync", "vfssync_test.elf", extra, "[vfssync] test halted", 60,
        lambda t: [
            ("[vfssync] fsync ok=1" in t, "fsync persists across remount (sb csum verified)"),
            ("[vfssync] csum ok=1" in t, "data corruption detected at open, restore reopens"),
            ("[vfs] data checksum mismatch" in t, "mismatch logged"),
        ])


def case_ata2():
    ensure_disk()
    shutil.copyfile(DISK, BUILD / "disk2.img")
    extra = ["-drive", f"file={DISK},format=raw,if=ide,index=0",
             "-drive", f"file={BUILD / 'disk2.img'},format=raw,if=ide,index=1"]
    return run_and_assert(
        "ata2", "ata2_test.elf", extra, "[ata2] test halted", 60,
        lambda t: [
            ("[ata2] multi ok=1" in t, "300-sector multi read matches single-sector checksum"),
            ("[ata2] slave ok=1" in t, "slave drive identify/read + master restore"),
            ("[ata2] lba48 ok=1" in t, "LBA48 reads + beyond-media graceful fail"),
            ("[ata2] lba48 supported=1" in t, "device advertises LBA48"),
        ])


def make_part_image(kind):
    ensure_disk()
    src = DISK.read_bytes()
    total_secs = len(src) // 512
    part_lba = 2048
    total = part_lba + total_secs
    img = bytearray(total * 512)
    img[part_lba * 512:] = src
    if kind == "mbr":
        img[446 + 4] = 0x83
        struct.pack_into("<I", img, 446 + 8, part_lba)
        struct.pack_into("<I", img, 446 + 12, total_secs)
        img[510] = 0x55
        img[511] = 0xAA
        path = BUILD / "disk_part_mbr.img"
    else:
        img[446 + 4] = 0xEE
        struct.pack_into("<I", img, 446 + 8, 1)
        struct.pack_into("<I", img, 446 + 12, min(total - 1, 0xFFFFFFFF))
        img[510] = 0x55
        img[511] = 0xAA
        hdr = 512
        img[hdr:hdr + 8] = b"EFI PART"
        struct.pack_into("<I", img, hdr + 8, 0x00010000)
        struct.pack_into("<I", img, hdr + 12, 92)
        struct.pack_into("<Q", img, hdr + 24, 1)
        struct.pack_into("<Q", img, hdr + 32, total - 1)
        struct.pack_into("<Q", img, hdr + 40, 34)
        struct.pack_into("<Q", img, hdr + 48, total - 34)
        struct.pack_into("<Q", img, hdr + 72, 2)
        struct.pack_into("<I", img, hdr + 80, 128)
        struct.pack_into("<I", img, hdr + 84, 128)
        e = 2 * 512
        img[e:e + 16] = bytes([0xAF, 0x3D, 0xC6, 0x0F, 0x83, 0x84, 0x72, 0x47,
                               0x8E, 0x9C, 0x3D, 0x65, 0x1F, 0xA3, 0x29, 0x0A])
        struct.pack_into("<Q", img, e + 32, part_lba)
        struct.pack_into("<Q", img, e + 40, total - 1)
        path = BUILD / "disk_part_gpt.img"
    path.write_bytes(bytes(img))
    return path


def case_partmbr():
    path = make_part_image("mbr")
    extra = ["-drive", f"file={path},format=raw,if=ide,index=0"]
    return run_and_assert(
        "partmbr", "part_test.elf", extra, "[part] test halted", 60,
        lambda t: [
            ("[vfs] MBR partition at lba=2048" in t, "MBR partition detected"),
            ("[part] test ok=1" in t, "HELLO + write/sync round-trip via partition offset"),
        ])


def case_partgpt():
    path = make_part_image("gpt")
    extra = ["-drive", f"file={path},format=raw,if=ide,index=0"]
    return run_and_assert(
        "partgpt", "part_test.elf", extra, "[part] test halted", 60,
        lambda t: [
            ("[vfs] GPT partition at lba=2048" in t, "GPT partition detected"),
            ("[part] test ok=1" in t, "HELLO + write/sync round-trip via GPT offset"),
        ])


def case_dynload():
    ensure_disk()
    extra = ["-drive", f"file={DISK},format=raw,if=ide,index=0"]
    return run_and_assert(
        "dynload", "dynload_test.elf", extra, "[dynload] test halted", 60,
        lambda t: [
            ("[dynload] stacks ok=1" in t, "by-name loads on distinct randomized stacks"),
            ("[dynload] test ok=1" in t, "by-name programs exit 12/21, missing name refused"),
        ])


def case_syscall2():
    ensure_disk()
    extra = ["-drive", f"file={DISK},format=raw,if=ide,index=0"]
    return run_and_assert(
        "syscall2", "syscall2_test.elf", extra, "[sys2] test halted", 60,
        lambda t: [
            ("SYSERR\n" in t, "write_fd(2) reached serial"),
            ("[sys2] stdin seeded ok=1" in t, "stdin byte seeded via loopback"),
            ("user_sys ok" in t, "user checks pass (pid/time/errno/yield/sleep)"),
            ("[sys2] user exited code=60" in t, "exit code 60"),
            ("[sys2] test ok=1" in t, "canonical dispatcher verified"),
        ])


def case_env():
    ensure_disk()
    extra = ["-drive", f"file={DISK},format=raw,if=ide,index=0"]
    return run_and_assert(
        "env", "env_test.elf", extra, "[env] test halted", 60,
        lambda t: [
            ("[env] load ok=1" in t, "USER_H loaded by name with env"),
            ("user_env ok" in t, "argv/envp/auxv/alignment verified by user"),
            ("[env] user exited code=70" in t, "exit code 70"),
            ("[env] test ok=1" in t, "general initial-stack layout verified"),
        ])


def case_userheap():
    ensure_disk()
    extra = ["-drive", f"file={DISK},format=raw,if=ide,index=0"]
    return run_and_assert(
        "userheap", "heap3_test.elf", extra, "[heap3] test halted", 60,
        lambda t: [
            ("[heap3] load ok=1" in t, "USER_I loaded"),
            ("user_heap ok" in t, "brk/mmap/munmap checks pass in user"),
            ("[heap3] user exited code=80" in t, "exit code 80"),
            ("[heap3] pte ok=1" in t, "AS page tables: brk present, munmap gone, hint present"),
            ("[heap3] pmm restored ok=1" in t, "PMM baseline restored after reap"),
            ("[heap3] test ok=1" in t, "user heap syscalls verified"),
        ])


def case_signals():
    ensure_disk()
    extra = ["-drive", f"file={DISK},format=raw,if=ide,index=0"]
    return run_and_assert(
        "signals", "sig_test.elf", extra, "[sig] test halted", 60,
        lambda t: [
            ("user_sig handler ok" in t, "SIGUSR1 handler via frame+restorer+sigreturn"),
            ("user_sig ignore ok" in t, "SIGALRM SIG_IGN survives"),
            ("user_sig waitpid ok" in t, "waitpid ECHILD in user"),
            ("[sig] stopped ok=1" in t, "WUNTRACED reports SIGSTOP stop"),
            ("user_sig resumed" in t, "SIGCONT resumes stopped thread"),
            ("[sig] died ok=1" in t, "blocking waitpid collects SIGTERM status"),
            ("[sig] reaped ok=1" in t, "kill ESRCH + waitpid ECHILD after reap"),
            ("[sig] test ok=1" in t, "signals + waitpid verified"),
        ])


def case_pie():
    ensure_disk()
    extra = ["-drive", f"file={DISK},format=raw,if=ide,index=0"]
    return run_and_assert(
        "pie", "pie_test.elf", extra, "[pie] test halted", 60,
        lambda t: [
            ("[pie] load ok=1" in t, "ET_DYN loaded at a bias"),
            ("pie string ok" in t, "relocated string pointer works"),
            ("[pie] user exited code=100" in t, "exit code 100 (reloc + bias verified in user)"),
            ("[pie] test ok=1" in t, "PIE + RELATIVE relocs verified"),
        ])


def case_line():
    ensure_disk()
    extra = ["-drive", f"file={DISK},format=raw,if=ide,index=0"]
    return run_and_assert(
        "line", "line_test.elf", extra, "[line] test halted", 90,
        lambda t: [
            ("ab\x08 \x08c\r\n" in t, "echo with backspace editing"),
            ("user_line cooked ok" in t, "cooked line reads back edited"),
            ("user_line ctrlc ok" in t, "^C discards partial + SIGINT handler ran"),
            ("user_line raw ok" in t, "raw mode single-byte read"),
            ("[line] user exited code=110" in t, "exit code 110"),
            ("[line] test ok=1" in t, "line discipline verified"),
        ])


def case_fb2():
    ppm = BUILD / "fb2.ppm"
    ppm.unlink(missing_ok=True)

    def after(q, _marker, timeout):
        if not q.wait_for("[fb2] test halted", timeout):
            return False
        q.monitor(f"screendump {ppm}")
        time.sleep(1.5)
        return True

    ok, results = run_and_assert(
        "fb2", "fb2_test.elf", (), "[fb2] test halted", 90,
        lambda t: [
            ("[fb2] lowercase ok=1" in t, "lowercase glyph distinct from uppercase"),
            ("[fb2] scroll ok=1" in t, "scrolls instead of clearing, END preserved"),
            ("[fb2] test ok=1" in t, "framebuffer maturity verified"),
        ], monitor=True, after=after)
    pix_ok, pix_label = True, "screendump exists (PIL unavailable, pixel check skipped)"
    if ppm.exists():
        try:
            from PIL import Image
            im = Image.open(ppm).convert("RGB")
            if im.size == (1024, 768):
                px = im.load()
                nonblack = sum(1 for y in range(700, 768) for x in range(0, 64)
                               if px[x, y] != (0, 0, 0))
                pix_ok = nonblack > 50
                pix_label = f"screendump bottom strip {nonblack} text pixels"
            else:
                pix_ok, pix_label = False, f"screendump size {im.size} != 1024x768"
        except ImportError:
            pass
    else:
        pix_ok, pix_label = False, "screendump missing"
    return ok and pix_ok, results + [(pix_ok, pix_label)]


def ensure_blk():
    img = BUILD / "blk.img"
    data = bytearray(4 * 1024 * 1024)
    for s in range(8192):
        data[s * 512:(s + 1) * 512] = bytes([(s * 7 + 3) & 0xFF]) * 512
    img.write_bytes(data)


def case_vblk():
    ensure_blk()
    extra = ["-drive", f"file={BUILD / 'blk.img'},format=raw,if=none,id=blk0",
             "-device", "virtio-blk-pci,drive=blk0"]
    return run_and_assert(
        "vblk", "vblk_test.elf", extra, "[vblk] test halted", 60,
        lambda t: [
            ("[vblk] ready" in t, "virtio-blk init (reset/features/queue)"),
            ("[vblk] sectors=8192" in t, "capacity from device config"),
            ("[vblk] reads ok=1" in t, "sector 0/1/8191 pattern reads"),
            ("[vblk] write roundtrip ok=1" in t, "write+readback sector 5"),
            ("[vblk] test ok=1" in t, "virtio-blk driver verified"),
        ])


def case_net():
    ensure_disk()
    extra = ["-drive", f"file={DISK},format=raw,if=ide,index=0",
             "-device", "virtio-net-pci,netdev=n0", "-netdev", "user,id=n0"]
    return run_and_assert(
        "net", "net_test.elf", extra, "[net] test halted", 90,
        lambda t: [
            ("[vnet] ready" in t, "virtio-net init"),
            ("[net] link up=1" in t, "virtio-net link up"),
            ("user_net udp ok" in t, "UDP loopback round-trip"),
            ("user_net icmp ok" in t, "ICMP echo over raw socket"),
            ("[net] user exited code=120" in t, "exit code 120"),
            ("[net] arp ok=1" in t, "ARP resolved via slirp gateway (nic RX)"),
            ("[net] test ok=1" in t, "networking verified"),
        ])


def case_power():
    if not (BUILD / "power_test.elf").exists():
        return False, [(False, "power_test.elf missing - build it first (see Makefile)")]
    q = QemuRun("power", str(BUILD / "power_test.elf"), (), False)
    results = []
    try:
        ok_marker = q.wait_for("[power] shutting down", 60)
        results.append((ok_marker, "shutdown requested in guest"))
        t = q.text()
        results.append(("[acpi] FADT pm1a_cnt=0x0000000000000604" in t, "PM1a_CNT_BLK from FADT"))
        alive_at_exit = None
        try:
            code = q.proc.wait(timeout=20)
            alive_at_exit = code
        except subprocess.TimeoutExpired:
            alive_at_exit = None
        results.append((alive_at_exit is not None, "QEMU exited on its own after SLP_EN"))
        results.append((alive_at_exit == 0, f"QEMU exit code 0 (got {alive_at_exit})"))
        ok = all(r for r, _ in results)
        return ok, results
    finally:
        q.kill()


def case_panic2():
    ppm = BUILD / "panic2.ppm"
    ppm.unlink(missing_ok=True)

    def after(q, _marker, timeout):
        if not q.wait_for("[velo panic] ", timeout):
            return False
        q.monitor(f"screendump {ppm}")
        time.sleep(1.5)
        return True

    ok, results = run_and_assert(
        "panic2", "panic2_test.elf", (), "[velo panic] ", 30,
        lambda t: [
            ("[panic2] triggering bounded panic" in t, "banner before panic"),
            ("A" * 512 in t, "panic message emitted (512B cap)"),
            ("A" * 600 not in t, "message truncated at cap"),
            ("[panic2] UNREACHABLE" not in t, "panic never returns"),
        ], monitor=True, after=after)
    pix_ok, pix_label = True, "screendump exists (VGA check skipped)"
    if ppm.exists():
        raw = ppm.read_bytes()
        if raw[:2] == b"P6":
            # Parse PPM header (P6 whitespace-separated w/h/maxval).
            parts = raw[2:].split(None, 3)
            if len(parts) == 4:
                w, h = int(parts[0]), int(parts[1])
                pix = parts[3]
                red = 0
                for y in range(h // 2, h):
                    row = y * w * 3
                    for x in range(w):
                        o = row + x * 3
                        if o + 2 < len(pix) and pix[o] > 100 and pix[o + 1] < 80 and pix[o + 2] < 80:
                            red += 1
                pix_ok = red > 200
                pix_label = f"VGA panic rows {red} red pixels (ppm {w}x{h})"
        else:
            try:
                from PIL import Image
                im = Image.open(ppm).convert("RGB")
                w, h = im.size
                px = im.load()
                red = sum(1 for y in range(h // 2, h) for x in range(w)
                          if px[x, y][0] > 100 and px[x, y][1] < 80 and px[x, y][2] < 80)
                pix_ok = red > 200
                pix_label = f"VGA panic rows {red} red pixels"
            except ImportError:
                pass
    else:
        pix_ok, pix_label = False, "screendump missing"
    return ok and pix_ok, results + [(pix_ok, pix_label)]


def case_canary():
    return run_and_assert(
        "canary", "canary_test.elf", (), "[stack] stack canary corrupted", 30,
        lambda t: [
            ("[canary] invoking stack-chk fail" in t, "banner before fail"),
            ("[velo panic] [stack] stack canary corrupted" in t, "canary fail reaches panic sink"),
            ("[canary] UNREACHABLE" not in t, "chk_fail never returns"),
        ])


def case_guard():
    return run_and_assert(
        "guard", "guard_test.elf", (), "[stack] kernel stack overflow", 30,
        lambda t: [
            ("[guard] corrupting boot stack sentinel" in t, "sentinel corrupted by test"),
            ("[stack] kernel stack overflow" in t, "timer sentinel check panics"),
            ("[guard] UNREACHABLE" not in t, "overflow never returns"),
        ])


def case_watchdog():
    return run_and_assert(
        "watchdog", "wd_test.elf", (), "[watchdog] soft lockup suspected", 40,
        lambda t: [
            ("[wd] deadlocking on semaphore 0" in t, "deadlock staged"),
            ("[watchdog] soft lockup suspected" in t, "watchdog fired after ~5s idle"),
            ("[watchdog] thread=0" in t, "dump includes main thread"),
            ("[watchdog]  state=4" in t, "dump shows wait-blocked state"),
            ("[wd] UNREACHABLE" not in t, "deadlock never resolves"),
        ])


def case_launcher():
    ensure_disk()
    extra = ["-drive", f"file={DISK},format=raw,if=ide,index=0"]
    return run_and_assert(
        "launcher", "launcher_test.elf", extra, "[launch] test halted", 90,
        lambda t: [
            ("hello from Velo!" in t, "USER_A ran via launcher"),
            ("[launch] A ok=1" in t, "USER_A exit status 12 collected"),
            ("[launch] missing refused ok=1" in t, "missing program refused cleanly"),
            ("[launch] B ok=1" in t, "USER_B exit 21 (slot reuse)"),
            ("[launch] C ok=1" in t, "USER_C exit 22 (slot reuse)"),
            ("[launch] test ok=1" in t, "launcher verified"),
        ])


def case_spawn():
    ensure_disk()
    extra = ["-drive", f"file={DISK},format=raw,if=ide,index=0"]
    return run_and_assert(
        "spawn", "spawn_test.elf", extra, "[spawn] test halted", 90,
        lambda t: [
            ("user_spawn B ok" in t, "USER_B spawned+waited from ring3"),
            ("user_spawn A ok" in t, "USER_A spawned+waited (slot reuse)"),
            ("user_spawn ok" in t, "missing spawn refused ENOENT"),
            ("[spawn] USER_N status=33280" in t, "outer wait status 130<<8"),
            ("[spawn] test ok=1" in t, "spawn verified"),
        ])


def case_baremetal():
    # T60: stock kernel on the plain qemu64 CPU model (no
    # NXE/SMEP/SMAP — CPUID gates in boot.S must keep it booting).
    # -d int,cpu_reset captures the fault vector/RIP if the guest
    # dies early (CI-only failure mode, T90 follow-up) into
    # build/qemu_baremetal_int.err (dumped on failure below).
    ensure_disk()
    extra = ["-cpu", "qemu64",
             "-drive", f"file={DISK},format=raw,if=ide,index=0",
             "-d", "int,cpu_reset", "-D", str(BUILD / "qemu_baremetal_int.err")]
    return run_and_assert(
        "baremetal", "kernel.elf", extra, "tick 1000", 90,
        lambda t: [
            ("[pmm] ready" in t, "PMM ready on qemu64"),
            ("[fb] PCI VGA framebuffer 1024x768x32" in t, "framebuffer up on qemu64"),
            ("[apic] LAPIC ticks/sec=" in t, "LAPIC calibrated on qemu64"),
            ("tick 100" in t, "timer ticks on qemu64"),
        ])


def case_fuzz():
    ensure_disk()
    extra = ["-drive", f"file={DISK},format=raw,if=ide,index=0"]
    return run_and_assert(
        "fuzz", "fuzz_test.elf", extra, "[fuzz] test halted", 90,
        lambda t: [
            ("[fuzz] control valid ok=1" in t, "minimal valid ELF accepted"),
            (t.count("[fuzz] case rejected ok=1") == 8, "8 malformed ELFs rejected"),
            ("[fuzz] truncated rejected ok=1" in t, "truncated buffer rejected"),
            ("user_fuzz ok" in t, "bad pointers fail EFAULT cleanly"),
            ("[fuzz] badptr ok=1" in t, "USER_O exit 140"),
            ("[fuzz] test ok=1" in t, "negative/fuzz coverage verified"),
        ])


def case_truncdisk():
    trunc = BUILD / "trunc.img"
    trunc.write_bytes(b"\x00" * (256 * 1024))
    extra = ["-drive", f"file={trunc},format=raw,if=ide,index=0"]
    return run_and_assert(
        "truncdisk", "kernel.elf", extra, "tick 1000", 60,
        lambda t: [
            ("[pmm] ready" in t, "kernel boots with truncated disk"),
            ("[vfs] mounted" not in t, "VFS mount refused on garbage sb"),
            ("tick 100" in t, "kernel keeps ticking without VFS"),
        ])


def case_exc():
    ensure_disk()
    extra = ["-drive", f"file={DISK},format=raw,if=ide,index=0"]

    def after(q, _marker, timeout):
        if not q.wait_for("[exc] test halted", timeout):
            return False
        q.monitor("nmi")
        return q.wait_for("[exc] NMI (ignored)", 15)

    return run_and_assert(
        "exc", "exc_test.elf", extra, "[exc] test halted", 60,
        lambda t: [
            ("[exc] db-delivered ok=1" in t, "#DB delivered as SIGTRAP to handler"),
            ("[exc] NMI (ignored)" in t, "monitor NMI logged and ignored"),
            ("[exc] test ok=1" in t, "exception paths verified"),
        ], monitor=True, after=after)


def case_prio():
    return run_and_assert(
        "prio", "prio_test.elf", (), "[prio] test halted", 60,
        lambda t: [
            ("[prio] strict ok=1" in t, "high prio monopolizes CPU"),
            ("[prio] swap ok=1" in t, "priority swap reverses flow"),
            ("[prio] share ok=1" in t, "equal prio shares round-robin"),
            ("[prio] test ok=1" in t, "scheduler priorities verified"),
        ])


def case_ramdisk():
    ensure_disk()
    extra = ["-initrd", str(BUILD / "initrd.bin")]
    return run_and_assert(
        "ramdisk", "ramdisk_test.elf", extra, "[ramdisk] test halted", 60,
        lambda t: [
            ("[ramdisk] ready" in t, "ramdisk over boot module 0"),
            ("[ramdisk] reads ok=1" in t, "initrd pattern reads"),
            ("[ramdisk] reserved ok=1" in t, "module pages reserved vs PMM churn"),
            ("[ramdisk] write ok=1" in t, "sector write/readback + bounds"),
            ("[ramdisk] test ok=1" in t, "RAM disk verified"),
        ])


def case_align():
    return run_and_assert(
        "align", "align_test.elf", (), "[align] test halted", 60,
        lambda t: [
            ("[align] matrix ok=1" in t, "size x align matrix honored"),
            ("[align] rejects ok=1" in t, "non-pow2 / >4096 rejected"),
            ("[align] pmm restored ok=1" in t, "PMM baseline restored"),
            ("[align] test ok=1" in t, "heap alignment verified"),
        ])


def case_lru():
    ensure_disk()
    extra = ["-drive", f"file={DISK},format=raw,if=ide,index=0"]
    return run_and_assert(
        "lru", "lru_test.elf", extra, "[lru] test halted", 60,
        lambda t: [
            ("[lru] sequence ok=1" in t, "LRU victim is least-recently-used"),
            ("[lru] test ok=1" in t, "cache LRU verified"),
        ])


def case_diskfull():
    ensure_disk()
    extra = ["-drive", f"file={DISK},format=raw,if=ide,index=0"]
    return run_and_assert(
        "diskfull", "diskfull_test.elf", extra, "[diskfull] test halted", 120,
        lambda t: [
            ("[diskfull] filled ok=1" in t, "volume fills then fails cleanly"),
            ("[diskfull] survives ok=1" in t, "existing files readable when full"),
            ("[diskfull] reuse ok=1" in t, "freed extent reusable"),
            ("[diskfull] test ok=1" in t, "disk-full behaviour verified"),
        ])


def case_logring():
    return run_and_assert(
        "logring", "logring_test.elf", (), "[logring] test halted", 30,
        lambda t: [
            ("[logring] ring ok=1" in t, "128-line ring retains last 128 (seq 73..200)"),
            ("[logring] test ok=1" in t, "log ring verified"),
        ])


def case_shell():
    ensure_disk()
    extra = ["-drive", f"file={DISK},format=raw,if=ide,index=0"]
    return run_and_assert(
        "shell", "shell_test.elf", extra, "[shell] test halted", 90,
        lambda t: [
            ("velo> " in t, "shell prompt"),
            ("commands: help ls cat NAME run NAME echo TEXT exit" in t, "help text"),
            ("HELLO.TXT 15" in t, "ls lists HELLO.TXT with size"),
            ("hello from vfs" in t, "cat HELLO.TXT content"),
            ("hello-from-shell" in t, "echo>redirect then cat prints it"),
            ("[shell] outfile ok=1" in t, "kernel verifies OUT.TXT contents+size"),
            ("[bg] pid=" in t, "background job launched"),
            ("done exit 12" in t, "jobs reports bg completion"),
            ("exit 21" in t, "run USER_B.ELF status printed"),
            ("bye" in t, "exit command bids farewell"),
            ("[shell] status ok=1" in t, "shell exit status 0 via waitpid"),
            ("[shell] nested ok=1" in t, "nested mkdir/cd/relative create via shell"),
            ("[shell] test ok=1" in t, "shell verified"),
        ])


def case_ahci():
    ensure_blk()
    extra = ["-drive", f"file={BUILD / 'blk.img'},format=raw,if=none,id=d0",
             "-device", "ahci,id=ahci0", "-device", "ide-hd,drive=d0,bus=ahci0.0"]
    return run_and_assert(
        "ahci", "ahci_test.elf", extra, "[ahci] test halted", 90,
        lambda t: [
            ("[ahci] ready" in t, "AHCI init (link + IDENTIFY)"),
            ("[ahci] sectors=8192" in t, "capacity from IDENTIFY"),
            ("[ahci] reads ok=1" in t, "pattern reads via DMA"),
            ("[ahci] write roundtrip ok=1" in t, "write+readback sector 9"),
            ("[ahci] multi-sector ok=1" in t, "8192-byte multi-sector transfer"),
            ("[ahci] test ok=1" in t, "AHCI driver verified"),
        ])


def case_ahciroot():
    ensure_disk()
    extra = ["-drive", f"file={DISK},format=raw,if=none,id=d0",
             "-device", "ahci,id=ahci0", "-device", "ide-hd,drive=d0,bus=ahci0.0"]
    return run_and_assert(
        "ahciroot", "kernel.elf", extra, "tick 1000", 90,
        lambda t: [
            ("[blk] backend=ahci" in t, "AHCI selected as root backend"),
            ("[vfs] mounted, files=20" in t, "VFS mounted over AHCI"),
            ("[init] shell thread=" in t, "shell launched from AHCI root"),
            ("tick 100" in t, "kernel ticking on AHCI root"),
        ])


def case_nvme():
    ensure_blk()
    extra = ["-drive", f"file={BUILD / 'blk.img'},format=raw,if=none,id=d0",
             "-device", "nvme,drive=d0,serial=velo0"]
    return run_and_assert(
        "nvme", "nvme_test.elf", extra, "[nvme] test halted", 90,
        lambda t: [
            ("[nvme] ready" in t, "NVMe init (enable + identify + queues)"),
            ("[nvme] sectors=8192" in t, "capacity from Identify Namespace"),
            ("[nvme] reads ok=1" in t, "pattern reads via DMA"),
            ("[nvme] hhbuf read ok=1" in t, "DMA into higher-half buffer"),
            ("[nvme] write roundtrip ok=1" in t, "write+readback sector 9"),
            ("[nvme] multi-sector ok=1" in t, "8192-byte multi-sector transfer"),
            ("[nvme] stress ok=1" in t, "300 scattered reads across queue wraps"),
            ("[nvme] test ok=1" in t, "NVMe driver verified"),
        ])


def case_nvmeroot():
    ensure_disk()
    extra = ["-drive", f"file={DISK},format=raw,if=none,id=d0",
             "-device", "nvme,drive=d0,serial=velo0"]
    return run_and_assert(
        "nvmeroot", "kernel.elf", extra, "tick 1000", 90,
        lambda t: [
            ("[blk] backend=nvme" in t, "NVMe selected as root backend"),
            ("[vfs] mounted, files=20" in t, "VFS mounted over NVMe"),
            ("[init] shell thread=" in t, "shell launched from NVMe root"),
            ("tick 100" in t, "kernel ticking on NVMe root"),
        ])


def case_filemap():
    ensure_disk()
    extra = ["-drive", f"file={DISK},format=raw,if=ide,index=0"]
    return run_and_assert(
        "filemap", "filemap_test.elf", extra, "[filemap] test halted", 90,
        lambda t: [
            ("[filemap] USER_S status=" in t, "USER_S launched by name"),
            ("[filemap] exit ok=1" in t, "file mmap checks pass in user (exit 90)"),
            ("[filemap] pmm restored ok=1" in t, "PMM baseline restored after reap"),
            ("[filemap] test ok=1" in t, "file-backed mmap verified"),
        ])


def case_fork():
    ensure_disk()
    extra = ["-drive", f"file={DISK},format=raw,if=ide,index=0"]
    return run_and_assert(
        "fork", "fork_test.elf", extra, "[fork] test halted", 90,
        lambda t: [
            ("user_fork ok" in t, "child COW writes + parent verify"),
            ("[fork] USER_R status=38400" in t, "outer wait status 150<<8"),
            ("[fork] test ok=1" in t, "COW fork verified"),
        ])


def case_rtc():
    extra = ["-machine", "q35"]
    return run_and_assert(
        "rtc", "rtc_test.elf", extra, "[rtc] test halted", 60,
        lambda t: [
            ("[rtc] epoch=" in t, "RTC epoch logged"),
            ("[rtc] fields ok=1" in t, "calendar fields sane"),
            ("[hpet] hz=" in t, "HPET frequency derived"),
            ("[rtc] hpet hz ok=1" in t, "HPET hz plausible"),
            ("[rtc] hpet advances ok=1" in t, "HPET counter advances"),
            ("[rtc] test ok=1" in t, "RTC+HPET verified"),
        ])


CASES = {
    "kernel_disk": case_kernel_disk,
    "kernel_nodisk": case_kernel_nodisk,
    "pf": case_pf,
    "panic": case_panic,
    "vmm": case_vmm,
    "heap": case_heap,
    "dev": case_dev,
    "kbd": case_kbd,
    "ring3": case_ring3,
    "elfload": case_elfload,
    "sched": case_sched,
    "sleep": case_sleep,
    "smp": case_smp,
    "smp_sched": case_smp_sched,
    "mutex": case_mutex,
    "as": case_as,
    "multi": case_multi,
    "vfs": case_vfs,
    "vfssys": case_vfssys,
    "argv": case_argv,
    "vfs_write": case_vfs_write,
    "sched_pic": case_sched_pic,
    "pmm_smp": case_pmm_smp,
    "smp_multi": case_smp_multi,
    "smp4": case_smp4,
    "smp8": case_smp8,
    "smpboot": case_smpboot,
    "balance": case_balance,
    "userfault": case_userfault,
    "grub": case_grub,
    "limine": case_limine,
    "bootinfo": case_bootinfo,
    "bootinfo_pvh": case_bootinfo_pvh,
    "uefi": case_uefi,
    "acpi": case_acpi,
    "ioapic": case_ioapic,
    "msi": case_msi,
    "ecam": case_ecam,
    "thread": case_thread,
    "idle": case_idle,
    "sync": case_sync,
    "mutex2": case_mutex2,
    "reclaim": case_reclaim,
    "demand": case_demand,
    "aslr": case_aslr,
    "stack": case_stack,
    "heap2": case_heap2,
    "bigmem": case_bigmem,
    "vfsdel": case_vfsdel,
    "vfsdir": case_vfsdir,
    "vfssync": case_vfssync,
    "ata2": case_ata2,
    "partmbr": case_partmbr,
    "partgpt": case_partgpt,
    "dynload": case_dynload,
    "syscall2": case_syscall2,
    "env": case_env,
    "userheap": case_userheap,
    "signals": case_signals,
    "pie": case_pie,
    "line": case_line,
    "fb2": case_fb2,
    "rtc": case_rtc,
    "vblk": case_vblk,
    "net": case_net,
    "power": case_power,
    "panic2": case_panic2,
    "canary": case_canary,
    "guard": case_guard,
    "watchdog": case_watchdog,
    "launcher": case_launcher,
    "spawn": case_spawn,
    "baremetal": case_baremetal,
    "fuzz": case_fuzz,
    "truncdisk": case_truncdisk,
    "exc": case_exc,
    "prio": case_prio,
    "ramdisk": case_ramdisk,
    "align": case_align,
    "lru": case_lru,
    "diskfull": case_diskfull,
    "logring": case_logring,
    "shell": case_shell,
    "ahci": case_ahci,
    "ahciroot": case_ahciroot,
    "nvme": case_nvme,
    "nvmeroot": case_nvmeroot,
    "fork": case_fork,
    "filemap": case_filemap,
}


def main(argv):
    selected = [a for a in argv[1:] if not a.startswith("-")] or list(CASES)
    unknown = [s for s in selected if s not in CASES]
    if unknown:
        print(f"unknown case(s): {unknown}; known: {sorted(CASES)}")
        return 2
    failures = 0
    for name in selected:
        ok, results = CASES[name]()
        # run_and_assert returns (bool, [(ok,label)...]); case_dev appends its own
        if isinstance(ok, list):
            results, ok = ok, all(r for r, _ in ok)
        status = "PASS" if ok else "FAIL"
        print(f"[{status}] {name}")
        for r_ok, label in results:
            print(f"    {'ok  ' if r_ok else 'FAIL'}  {label}")
        if not ok:
            failures += 1
            # Diagnostics: tail of the serial log + QEMU stderr,
            # so failures like a silent baremetal hang are
            # debuggable from CI output alone.
            try:
                tail = (BUILD / f"serial_{name}.log").read_bytes().decode("ascii", "replace").splitlines()[-40:]
                if tail:
                    print(f"    serial[{name}] tail:")
                    for ln in tail:
                        print(f"      {ln}")
                err = (BUILD / f"qemu_{name}.err").read_bytes().decode("ascii", "replace").splitlines()[:10]
                if err:
                    print(f"    qemu[{name}] stderr:")
                    for ln in err:
                        print(f"      {ln}")
                intlog = BUILD / f"qemu_{name}_int.err"
                if intlog.exists():
                    il = intlog.read_bytes().decode("ascii", "replace").splitlines()[-25:]
                    if il:
                        print(f"    qemu[{name}] int-log tail:")
                        for ln in il:
                            print(f"      {ln}")
            except Exception:
                pass
    print(f"\n{len(selected) - failures}/{len(selected)} cases passed")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
