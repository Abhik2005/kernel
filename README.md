# Velo Kernel

Bare-metal x86_64 kernel written in Velo. Design and phased plan:
[`ROADMAP.md`](ROADMAP.md). Current status: **T84 complete**
(compiler-upgrade bugfix pass; see `tasks.md`). The stock kernel
boots to a ring-3 shell (`USER_Q.ELF`) with SMP scheduling, ELF
loading by filename, COW fork, pipes, and a lite IPv4/UDP/ICMP
stack; full suite `python tests/run_all.py` = **89/89 PASS**,
`make check` green (83/83 Velo checks + host_check).

## Layout

| File | Role |
| --- | --- |
| `src/kmain.vl` | Velo kernel entry (`kmain`): banner/VGA/zone self-test, then `cpu_install()` + `sti` + `hlt` loop. Adapted from `C:\projects\easylang\examples\kernel_hello\`. |
| `src/drivers/serial.vl` | COM1 polled serial + `klog` hex/dec (`view`-exported; shared by kmain/cpu/pf_test). |
| `src/arch/x86_64/cpu.vl` | GDT/TSS/IDT fill, PIC remap, PIT, PS/2 keyboard, `isr_dispatch` (exception dump + halt), `cpu_install()`. |
| `src/arch/x86_64/isr.S` | Per-vector stubs 0–47 + register-saving common handler → `isr_dispatch`. |
| `src/arch/x86_64/cpu_data.S` | `.bss` GDT/IDT/TSS + IST stacks, ISR stub table, base accessors. |
| `src/mm/pmm.vl` | Bitmap physical allocator: PVH/Multiboot2 RAM map parse, `pmm_alloc_page/contig/free_page` (double-free fails-stop). |
| `src/mm/vmm.vl` | 4 KiB `vmm_map`/`vmm_unmap` over the boot tables (allocates intermediate tables from PMM, splits 2 MiB PS entries, `invlpg`). |
| `src/mm/heap.vl` | Slab heap (32/128/512/2048 classes over PMM pages; magic-header slabs, free-list double-free detection, OOM returns 0). |
| `tests/vmm_test.vl` | Paging ELF (`make run-vmm-test`): PS-split map, high-VA map/remap, unmap → expected `#PF` halt. |
| `tests/heap_test.vl` | Heap/PMM stress ELF (`make run-heap-test`): zone-over-slab, patterns, contig16, exhaustion (32k allocs) + recovery, deliberate double-free halt. |
| `src/drivers/pci.vl` | PCI config-mechanism-#1 enumeration (logs vendor/device/class, captures VGA BAR0); shared `inw/outw/inl/outl` helpers. |
| `src/drivers/fb.vl` | Framebuffer console: MB2 FB tag (GRUB) or PCI VGA BAR0 + Bochs DISPI 1024×768×32 (QEMU PVH); embedded 8×8 uppercase font, `fb_write`. |
| `src/drivers/ata.vl` | Primary IDE PIO (polling): IDENTIFY, READ SECTORS word-sum checksum, single-word read. |
| `src/drivers/apic.vl` | LAPIC periodic timer (vector 32) + IOAPIC pin-1 keyboard redirect (vector 33), PIC masked; `apic_enable()` after `pmm_init`, PIC fallback if no APIC. |
| `src/arch/x86_64/ring3.S` | `syscall` entry (stack switch + register save → Velo `syscall_dispatch`), STAR/LSTAR/FMASK/EFER setup, `enter_user_mode` (iretq), position-independent user program in `.usertext`. |
| `src/arch/x86_64/sched.S` | Scheduler state: thread table {saved_rsp, stack_top, state, wake}×4, per-CPU current/next/switch + thread_cpu arrays, three 16 KiB thread stacks. Frame swap in `isr_common` (per-CPU, gated by RAM enable flag). |
| `tests/smp_sched_test.vl` | Per-CPU scheduling ELF (`make run-smp-sched-test`, `-smp 2`): main+A pinned CPU0, B pinned CPU1 (logs `cpu=1`), AP idle thread on CPU1. Blob GDT entry 1 is runtime-patched code32→code64 so IDT gates (selector 0x08) validate on the AP. Thread B deliberately faults after 3 laps — delivered via CPU1's own IST2 (per-CPU TSS) while BSP threads continue. |
| `tests/as_test.vl` | Address-space ELF (`make run-as-test`): each thread gets a cloned PML4 (`sched_new_address_space`), maps a private page at the same VA `0x400000000000` with a distinct pattern (AAAA/BBBB/CCCC) — isolation verified per thread. |
| `tests/user_b.vl` / `tests/user_c.vl` | Second/third userland Velo programs (`B!`×20 exit 21, `C!`×20 exit 22, volatile burn loops for timesharing visibility), embedded at LBA 64/128. |
| `tests/multi_test.vl` | Multi-program ELF (`make run-multi-test`): loads all three disk ELFs into per-thread ASs, runs them as ring-3 scheduler threads, exit syscall marks thread done + reschedules; verifies codes 12/21/22. |
| `src/mm/vfs.vl` | VELFS1 filesystem: superblock magic check, directory scan, 8-slot round-robin sector cache (hit counter, dirty-bit writeback on evict/sync), fd table (8), `vfs_open/read/close/list` + `vfs_create/write/sync/invalidate_cache` (bump allocation from sb `next_free`). Disk layout written by `tests/make_disk.py` (superblock @20, dir @21, `HELLO.TXT` @32, ELFs also listed). |
| `tests/vfs_write_test.vl` | Writable-VFS ELF (`make run-vfs-write-test`): creates `OUT.TXT`, writes two chunks, syncs, invalidates cache, re-reads persisted contents from disk; duplicate-create rejected. |
| `tests/vfs_test.vl` | VFS ELF (`make run-vfs-test`): mount/list, HELLO.TXT contents + EOF + reopen cache-hit, USER_B.ELF magic via VFS, missing-file handling. |
| `tests/user_vfs.vl` + `tests/user_lib.c` | Fourth userland Velo program: open/read/close `HELLO.TXT` via syscalls 3/4/5 (built `-mno-sse` + freestanding `memset/memcpy` helpers), embedded at LBA 192 as `USER_D.ELF`. |
| `tests/vfs_syscall_test.vl` | Syscall-test ELF (`make run-vfs-syscall-test`): mounts VFS, loads `USER_D.ELF`, extended dispatch (open/read/close with user-name copy-in); user exits 41 after verified read + EOF. |
| `tests/user_argv.vl` + `tests/user_argv_stub.S` | Fifth userland program: GAS `_start` stub captures `[argc, argv0, argv1]` from the loader-built initial stack into slots, Velo `velo_start` verifies strings via accessors, exits 52. |
| `tests/argv_test.vl` | Argv ELF (`make run-argv-test`): loads `USER_E.ELF` (LBA256) via `elf_load_argv` with `["USER_E.ELF", "hello-argv"]`. |
| `src/mm/mutex.vl` | Spin mutex: `lock xchg` try-acquire (register-indirect, SMP-safe), pause/yield-spinning `mutex_lock`, barrier+volatile `mutex_unlock`. |
| `tests/mutex_test.vl` | Mutex stress ELF (`make run-mutex-test`): 3 threads × 20000 increments under mutex; exact final counter 60000 verified. |
| `tests/sched_test.vl` | Preemption ELF (`make run-sched-test`): main + threads A/B counter loops log laps in rotation, proving timer-driven descheduling/resume. |
| `tests/sleep_test.vl` | Blocking ELF (`make run-sleep-test`): sleeper thread `sched_sleep(300)` cycles sleep/wake while worker (yields per lap) and main keep progressing. Scheduler state per thread: {rsp, stack, state, wake_tick}. |
| `src/arch/x86_64/ap_blob.S` + `ap_trampoline.S` | AP trampoline: standalone blob linked at `0x7000` (real→protected→long, entry/CR3/stack patch slots at +0x1F8/+0x200/+0x208), embedded via `.incbin` with the AP stack. |
| `tests/smp_test.vl` | SMP ELF (`make run-smp-test`, QEMU `-smp 2`): BSP copies/patches trampoline, INIT+SIPI via LAPIC ICR, AP runs `ap_main` on its own stack. |
| `tests/ring3_test.vl` | Ring-3 ELF (`make run-ring3-test`): maps USER pages, copies user prog, drops to CPL3; write syscall prints `user says hi!`, exit(7) halts. |
| `src/mm/elfload.vl` | ELF64 loader: size from sector 2, file at LBA 8 read via `ata_read_bytes` into a PMM-contiguous buffer, PT_LOAD segments mapped USER + copied + BSS-zeroed, stack page above segments. |
| `tests/user_velo.vl` + `tests/user.ld` | Userland program written in Velo (freestanding `syscall` asm wrappers, `_start` entry, initialized `.data` + zero `.bss` globals verified in-program), linked at `0x20000000` (`build/user_velo.elf`, one LOAD `FileSiz 0x200 < MemSiz 0x210`), embedded into `disk.img` at LBA 8 by `tests/make_disk.py`. `tests/user_prog.S` is the earlier hand-ASM variant, retained as reference. |
| `tests/elfload_test.vl` | Loader ELF (`make run-elfload-test`, needs disk): loads user ELF from ATA, enters at its entry point; prints `hello from ELF!`, exit(9) halts. |
| `tests/dev_test.vl` | Devices ELF (`make run-dev-test`, needs `build/disk.img` from `tests/make_disk.py`): PCI list + FB banner + ATA sector0/1 sum & MBR signature. |
| `tests/pf_test.vl` | Injected-`#PF` ELF (`make run-pf-test`): reads unmapped `0x40000000`, expects IST2 dump + halt. |
| `tests/panic_test.vl` | Deliberate div-by-zero ELF (`make run-panic-test`): proves the strong panic override prints `[velo panic] division by zero`. |
| `src/arch/x86_64/boot.S` | Multiboot2/PVH entry: phys stack/BSS clear, identity 4 GiB + high-half alias (PML4[511]→PDPT[510]), long-mode transition, movabs jump to high entry, `call kmain`. All 32-bit-phase symbol refs are physical (`sym - HH_BASE`). |
| `panic.c` | Strong `velo_kernel_panic` override → COM1 (replaces the weak silent default in `velo_freestanding.h`). |
| `linker.ld` | Higher-half: VMA `0xFFFFFFFF80100000`, LMA `0x100000` (`AT()` on `.text` only); exports `__bss_start`/`__bss_end`, `__kernel_end` (VMA). |
| `Makefile` | MSYS2 build (`make`, `make check`, `make test`, `make run`, `make audit`). |
| `scripts/check.ps1` | PowerShell: `velo check --freestanding` on every source (bare `velo check --freestanding` errors — it needs a file path). |

## Build (Windows / PowerShell)

> MSYS2's UCRT64 bin dir **must be first on PATH**: an unrelated
> binutils earlier on PATH makes `x86_64-elf-gcc` fail silently
> (exit 1, no output) — same workaround as upstream
> `test_freestanding_kernel.py:_tool_env`.

```powershell
$env:PATH = "C:\msys64\ucrt64\bin;$env:PATH"
$env:VELO_CFLAGS = "-mno-red-zone -fno-stack-protector -mno-sse -mno-mmx -mno-sse2"
x86_64-elf-gcc -c src/arch/x86_64/boot.S -o build/boot.o
x86_64-elf-gcc -c src/arch/x86_64/isr.S -o build/isr.o
x86_64-elf-gcc -c src/arch/x86_64/cpu_data.S -o build/cpu_data.o
x86_64-elf-gcc -ffreestanding -nostdlib -c panic.c -o build/panic.o
C:\projects\easylang\bin\velo.exe check src/kmain.vl --freestanding
C:\projects\easylang\bin\velo.exe build src/kmain.vl build/boot.o build/isr.o build/cpu_data.o build/panic.o `
    --freestanding --target x86_64-elf -T linker.ld -o build/kernel.elf
```

To check all sources at once (note: bare `velo check --freestanding`
fails with `'check' requires a source file path` — pass a file, e.g.
`velo check src/kmain.vl --freestanding`):

```powershell
.\scripts\check.ps1   # PowerShell; MSYS2 equivalent: make check
```

(`ld` warns about an RWX LOAD segment — known/harmless for this
single-segment layout, see `gaps.md` §86.7.)

## Verify

```powershell
$env:PATH = "C:\msys64\ucrt64\bin;$env:PATH"
x86_64-elf-nm build/kernel.elf        # _start, kmain, velo_kernel_panic (T, strong)
x86_64-elf-nm -u build/kernel.elf     # must be empty: zero undefined/libc symbols
x86_64-elf-readelf -h build/kernel.elf  # ELF64, x86-64, entry 0x100018
```

Verified 2026-12-11: ELF64 x86-64, entry `0x100018`, Multiboot2 magic
and `Hello from Velo kernel` present, `nm -u` empty, `.bss`-clear loop
(`rep stosb` over `__bss_start..__bss_end`) present in `_start`.

## Run in QEMU — boots with interrupts (M3 verified 2026-12-11)

```bash
qemu-system-x86_64 -kernel build/kernel.elf -serial stdio -display none -no-reboot -m 128
# === Velo kernel (M3) ===
# Hello from Velo kernel!
# kmain @ 0x0000000000100d20
# zone arena ok = 1
# [zone arena ok]
# [cpu] GDT/IDT/PIC/PIT/KBD installed
# [cpu] interrupts on
# tick 100            (PIT 100 Hz, one log line per second, forever)
# tick 200 ...

qemu-system-x86_64 -kernel build/pf_test.elf -serial stdio -display none -no-reboot -m 128
# === Velo PF test (M3) ===
# [cpu] GDT/IDT/PIC/PIT/KBD installed
# [pf test] reading unmapped 0x40000000...
# EXCEPTION
#   vec=14
#   err=0x0000000000000000
#   rip=0x0000000000100d14
#   cr2=0x0000000040000000
#   rax=0x000000000000002a
#   rsp=0x000000000010aff0
# [halted: exception]

qemu-system-x86_64 -kernel build/panic_test.elf -serial stdio -display none -no-reboot -m 128
# === Velo panic test (M2) ===
# [panic test] triggering deliberate division by zero...
# [velo panic] division by zero

# M4 (make run-vmm-test / run-heap-test), abbreviated:
# [pmm] PVH memmap entries=7
# [pmm] free pages=32455
# [pmm] ram_top=0x0000000007fe0000
# [heap] smoke ok
# [vmm] split map write/readback ok=1
# [vmm] remap va==pa3 ok=1 / pa2 preserved ok=1 / pa3 new data ok=1
# [vmm] unmap ok=1  ->  deliberate read: #PF vec=14 cr2=0x60000000, halted
# [heap] zone-over-slab ok=1 / pattern alloc ok=1 / LIFO reuse ok=1
# [pmm] contig16 page2 ok=1, contig16 freed
# [heap] exhausted after 2048-allocs=32423, OOM returned 0
# [heap] recovered alloc ok=1
# [heap] DOUBLE FREE addr=0x...  ->  [heap] halted: double free
# [apic] IOAPIC version=0x20
# [apic] LAPIC timer + IOAPIC keyboard active (PIC masked)
# tick 100 ... (LAPIC timer; keyboard via IOAPIC pin 1, see kbd case)
# [ring3] user maps ok=1
# user says hi!                      (printed by kernel from CPL3 syscall 1)
# [ring3] user exited code=7
# [ring3] halted
# [elf] file size=5760
# [elf] entry=0x0000000020000080
# [elf] segments loaded=1, loaded ok
# hello from Velo!                 (Velo-compiled user ELF from disk, CPL3)
# data+bss ok                      (.data=40→42 copy, .bss zero-fill, in-program)
# [elf] user exited code=12
# [elf] halted
# [sched] preemptive round-robin on, threads=3
# [thread MAIN] laps=... / [thread A] laps=... / [thread B] laps=...
#   (all three threads progress in rotation, descheduled by LAPIC tick)
# [sleeper] sleeping 300 ticks / [sleeper] woke   (repeated cycles;
#   worker+main laps continue while sleeper is blocked)
# [ap] online lapic_id=1 / [bsp] AP online confirmed   (-smp 2 case)
# [ap] laps=...   (AP counting on its own stack while BSP ticks)
# [thread B] laps=... / cpu=1   (B pinned to CPU1; A+MAIN on CPU0)
# EXCEPTION vec=14 cr2=0x40000000 [halted]   (B's deliberate fault via
#   CPU1 IST2 on per-CPU TSS; BSP threads keep running)
# [A] priv ok=1 / [B] priv ok=1 / [MAIN] priv ok=1   (same VA, own AS)
# [as] isolation verified / [as] halted
# hello from Velo! / B!×20 / C!×20 interleaved, exits 12/21/22
# [multi] all done ok=1 / [multi] halted
# [vfs] mounted, files=5 / [vfs] HELLO.TXT size=15 ... / cache hits=1
# [vfssys] open fd=0, user read hello ok, user eof ok, exited code=41
# argv ok / [argv] user exited code=52   (argc=2 stack verified in userland)
# [vfs] create ok=1 / wrote ok=1 / persist ok=1 (OUT.TXT after sync+invalidate)
# [mutex] final counter=60000 / ok=1   (3 threads × 20000, no lost updates)
# kmain @ 0xffffffff80103840   (higher-half boot, M16)

# M5 (make run-dev-test, with build/disk.img attached):
# [pci] bus=0 slot=0 vendor=0x8086 device=0x1237 class=0x06 ... (6 devices:
#   host bridge, ISA, IDE 7010, ACPI, QEMU VGA 1234:1111, eth 100E)
# [pci] VGA BAR0=0xfd000000
# [fb] DISPI id=0xb0c0
# [fb] PCI VGA framebuffer 1024x768x32   (+ screendump shows
#   "VELO KERNEL M5 / FRAMEBUFFER OK / PCI DEVICES LOGGED")
# [ata] IDENTIFY ok
# [ata] sectors0-1 word sum=0x0ffa356   (exact vs tests/make_disk.py)
# [ata] sector0 word255=0xaa55
```

Keyboard: with `-monitor stdio` on stdin, `sendkey a` logs `key: a`
(also `b`, `ret` → `key: <enter>`), interleaved with ticks.
Reproduce with `python tests/run_all.py kbd` (full suite: `python tests/run_all.py` or `make test`; one-off GDB/debug scripts live in `tests/debug/`, syntax spikes in `tests/spikes/`).

### Root cause of the upstream QEMU xfail — found and fixed here

This kernel initially triple-faulted at the `CR0.PG` → `ljmp`
transition, matching the documented upstream xfail
(`C:\projects\easylang\gaps.md` §86.7). GDB-stub inspection of guest
memory just before the `mov %cr0` write showed the real cause was in
`boot.S`, not QEMU: the identity-PD fill loop stored 32-bit values
with scale **4** (`mov %eax, (%edi,%ecx,4)`) into **64-bit** paging
entries, packing pairs of dwords into each entry (e.g. PT qwords like
`0x0000100300000003`, kernel-page entry `0`). The walk then faulted
not-present on the first fetch after paging enable.

Fix (adopted in `src/arch/x86_64/boot.S`): store with scale **8**;
the high dword of each entry is already zero from the table-zeroing
loop, and all identity addresses fit in 32 bits. The same one-line
bug remains in upstream `examples/kernel_hello/boot.S` (store at
line 76) — changing its `,4` to `,8` should clear the upstream
`test_qemu_boot_smoke` xfail. Not applied upstream in this task.

Two related M2 findings: (1) without `-mno-sse`, GCC zero-initialises
stack arrays with `xorps`, which `#UD`s before SSE is enabled — the
production `VELO_CFLAGS` (above) prevents this, verified zero `xmm`
instructions in `kernel.elf`; (2) Velo spike results: fn-pointer→`u64`
cast works (validates IDT gate fills in M3), raw pointer→`u64` and
pointer→pointer casts are rejected (tables therefore live in GAS
`.bss` behind `u64` base accessors), file-scope array globals are
rejected (scalar globals work), cross-file declarations need the
`view` modifier.

M4 loader finding: QEMU `-kernel` takes the PVH path (our ELF has a
PVH note) and hands `kmain` an `hvm_start_info` in `%ebx`, **not** a
Multiboot2 info block — the first word is the PVH magic `0x336EC578`,
which naively parsed as MB2 `total_size` also poisoned the
info-reservation range (marking every page used). `pmm_init` now
parses both: PVH (QEMU layout verified by GDB-stub guest dump:
`memmap_paddr`@40, `memmap_entries`@48, 24-byte entries, type 1 =
RAM) and Multiboot2 mmap tags (GRUB), with a
`[kernel_end, 128 MiB)` fallback. Also note GCC RTL can emit real
`memset`/`memcpy` calls under `-ffreestanding -fno-builtin`
(zeroing a large local array); `panic.c` now provides those three
helpers for every ELF.

## Boot paths and fallbacks (T62)

`boot.S` accepts three handoffs, all funnelled through
`mb_info_ptr` → `kmain(mb_info)`:

1. **PVH** (QEMU `-kernel`): the ELF carries a `.note.pvh` Xen
   note (type `0x12`, entry `0x100018`), so QEMU passes an
   `hvm_start_info` in `%ebx` (magic `0x336EC578`).
   `pmm_init` parses `memmap_paddr`@40 / `memmap_entries`@48
   (24-byte entries, type 1 = RAM) — log line
   `[pmm] PVH memmap entries=N`. The `kernel_disk` case
   exercises this path.
2. **Multiboot2** (GRUB, Limine BIOS): the MB2 header in the
   first 8 KiB is found by the bootloader, which passes the
   info block in `%ebx` (`[pmm] mb_info bytes=N`). Memory
   comes from mmap tag 4 (strictly validated: entry_size 24,
   sane tag_size/count), framebuffer from tag 9, boot modules
   from tag 3. On current GRUB/Limine the mmap payload still
   fails strict validation, so PMM falls back to
   `[kernel_end, 128 MiB)` — logged as
   `[pmm] no usable mmap entry, fallback …`; boot proceeds
   normally (the `grub`/`limine` cases).
3. **Limine UEFI**: the PE/COFF EFI application jumps to the
   same entry with Limine's boot info; ACPI is then found by
   signature scan (EBDA/ROM/RAM), and PMM uses the same
   fallback range when no usable mmap is present (`uefi` case).

Framebuffer follows the same split: MB2 tag 9 when present
(validated in T45), else PCI VGA BAR0 + Bochs DISPI
1024×768×32. If neither yields a usable mode, the kernel
runs headless on serial only.

Two M3 bugs found by GDB fault analysis, both classic: (1) `GdtEntry`
was 9 bytes — a separate `base_hi: u8` field on top of the
`flags_limit: u16` that already encodes base[31:24] in its high byte;
every descriptor after the first shifted by one byte (`#GP` on the
first segment reload). (2) Missing `ltr` after `lgdt`: the TSS
descriptor was installed but TR was never loaded, so IST delivery
read a zero TSS and the injected `#PF` double-faulted during
delivery. Fixed with `ltr %w0` (selector `0x28`) in `cpu_install()`.

## Next step
**Later** (ROADMAP §4.5): stdio syscalls (fd 0/1 to serial),
dynamic user-program loading by filename through the VFS,
VFS-backed syscalls from multi-program threads.
AArch64 port remains deferred until an
`aarch64-none-elf-gcc`/`clang` toolchain is installed on this host
(verified absent 2026-12-11).
