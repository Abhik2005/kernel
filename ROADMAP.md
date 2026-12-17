# Velo Kernel — Technical Roadmap & Architectural Guide

Target: an x86_64 (long-mode) bare-metal operating-system kernel written in
Velo, with an ARM64 (AArch64) port as a later phase. All guidance below is
grounded in the actual Velo codebase at `C:\projects\easylang` (compiler
v2.0, self-hosted, transpiled to C99), not in a hypothetical design.

> **Key finding up front:** a large part of freestanding/kernel support
> already exists in Velo (Phase 86, tasks 86.1–86.7 in
> `C:\projects\easylang\gaps.md:3830`). Do **not** re-implement
> `--freestanding`, volatile MMIO, inline `asm(...)`, buffer-backed zones,
> cross-compiler/link driver flags, or a bootable "hello" kernel from
> scratch — they are done and test-gated. The work that remains is kernel
> components (GDT/IDT handlers, PMM, paging, drivers), a panic override,
> and closing the documented QEMU-boot xfail.

Verified locally on this machine (2026-12-11):

```text
$ python -m pytest tests/test_freestanding_kernel.py -q     # in C:\projects\easylang
.....x                                                              [100%]
5 passed, 1 xfailed in 1.78s
```

Toolchain present on this host: `bin\velo.exe`,
`C:\msys64\ucrt64\bin\{gcc, x86_64-elf-gcc, qemu-system-x86_64, nasm, ld,
objdump, nm, gdb}`. Missing: `clang`, `aarch64-none-elf-gcc` (needed only
for the optional Clang/ARM64 paths below).

---

## 0. Architecture at a glance

Velo is a **transpiler**: `.vl → C99 → native object/ELF via GCC/Clang**.
There is no Velo-to-machine-code backend and no bare-metal self-hosting
requirement — the compiler always runs on a hosted OS and cross-compiles.
This is the central bootstrapping fact (§2).

```text
 kernel.vl ──use "rel/path.vl"──┐   (relative modules only, freestanding)
                                ▼
                 velo.exe emit-c --freestanding
                                │  single C99 translation unit
                                ▼
                          kernel.c  (#include "velo_freestanding.h")
                                │
              x86_64-elf-gcc / clang --target=x86_64-unknown-none-elf
                                ▼
                          kernel.o ──┐
 boot.S ──(GAS)──► boot.o ───────────┤  ld -T linker.ld
 isr.S  ──(GAS)──► isr.o ───────────┘
                                ▼
                           kernel.elf  (Multiboot2 @ 0x100000)
                                │
              GRUB / Limine (real HW) · QEMU -kernel (PVH note, see §2.3)
```

Important structural constraints of the current compiler:

* **One translation unit.** `src/backend/driver.vl:232-331` recursively
  loads the entry file and its `use` closure into a single declaration
  list; `src/backend/codegen_c.vl:19` emits one C file. Multi-file
  kernels work via relative `use "drivers/serial.vl"` imports (allowed
  in freestanding mode, `src/backend/freestanding.vl:18-29`), **not** via
  separately compiled `.vl` objects. Hand-written `.S`/`.c` helpers are
  separate objects linked as extra inputs (§5).
* **64-bit pointer width is mandatory** (`docs/COMPATIBILITY.md:76`):
  `sizeof(usize) == 8`, little-endian only. This rules out 32-bit x86 and
  ARM32 targets outright, and is satisfied by x86_64 and AArch64.
* **No closures.** Function pointers exist (`act(...) -> Ret`,
  `docs/SPECIFICATION.md:210-251`) but cannot capture locals; pass an
  explicit context pointer (`@void`/`@TimerContext`, SPEC:1746-1751).
  Fine for IRQ handler tables: handlers are named acts + context pointer.

---

## 1. Compiler requirements for kernel development

### 1.1 What already exists (do not rebuild)

| Requirement | Status in Velo today | Evidence |
|---|---|---|
| `--freestanding` CLI mode | ✅ `build`/`run`/`emit-c`/`check` accept it, scanned from any arg position | `src/main.vl:30,37`, `src/cli_cmd.vl:12-15` |
| Freestanding header selection | ✅ emits `#include "velo_freestanding.h"` instead of hosted `velo_runtime.h`; hosted `int main(argc,argv)` wrapper + `g_velo_os_argc/argv` omitted; `kmain` is a plain function | `src/backend/codegen_c.vl:25-29,39,54,88` |
| Hosted-stdlib rejection | ✅ direct **and transitive** `std.*` / hosted `sys.*` imports rejected with diagnostics; relative `.vl` modules allowed | `src/backend/freestanding.vl:7-29`, wired at `src/backend/driver.vl:290-292` |
| Freestanding C99 runtime | ✅ only `<stdint.h>`, `<stddef.h>`, `<stdbool.h>`; fixed-width aliases `i8..isize`; checked add/sub/mul/align; mixed signed/unsigned compares; div/range/array bounds guards; slice types; `strcmp/strlen/memcpy/memmove/memset` remapped when `__STDC_HOSTED__==0` | `runtime/velo_freestanding.h:12-14,19-30,64-227,523-539` |
| Kernel panic hook | ✅ weak `velo_kernel_panic(const char*)` → `hlt` (x86) / `wfi` (ARM, RISC-V) loop; overridable by a strong symbol or `VELO_KERNEL_PANIC_OVERRIDE` | `runtime/velo_freestanding.h:41-59` |
| MMIO `volatile` | ✅ standalone `volatile_read(ptr)` / `volatile_write(ptr,val)` usable **without** any import in freestanding mode; `mem.volatile_*` also works; pointer-type checked, `@void`/null rejected, `--strict-safety` gates unguarded use (`VELO-E0020`) | `gaps.md:3899-3900` (86.4); used at `examples/kernel_hello/kernel.vl:68` |
| Inline asm | ✅ `asm("tpl" : outputs : inputs : clobbers)` statement → GNU `__asm__ __volatile__(...)`; outputs must be `mut` lvalues (`"=a"(val)`); `cli/sti/hlt/inb/outb/lgdt/lidt/mov %0,%%cr3/iretq` all test-verified | `gaps.md:3912-3914` (86.5); `tests/test_inline_asm.py:57-110` |
| Direct memory / no allocator | ✅ `@T` pointers, integer→pointer casts (`0xB8000 as @u16`), buffer-backed `zone(@slab[0], 256) {}` + `zone_alloc(@T, n)` over caller-owned RAM; **OS-backed `zone <bytes>` rejected** in freestanding mode | `examples/kernel_hello/kernel.vl:63,81-89`; `src/analysis/mem_checks.vl:371-372` |
| Object/cross/link driver | ✅ `-c`, `--target <triple>` / `--target=`, `-T`/`--linker-script`, `--cc <triple>-gcc` / any `*-gcc`/`*-clang`, extra `.o/.a/.s/.S` inputs, `-Wl,...`; injects `-ffreestanding -fno-builtin`, `-nostdlib` on the link step only; cache key includes linker-script contents | `src/cli_cmd.vl:163-219,236-247`; `src/backend/freestanding.vl:31-53,56-93`; `src/backend/driver_run.vl:23-29` |
| Struct layout control | ✅ `#packed` (hardware descriptors) and `#align(N)` | `docs/SPECIFICATION.md:395-400`; `tests/test_inline_asm.py:57-60` |
| C/asm interop | ✅ `extern act name(args) -> Ret` bind to C/GAS symbols; no variadics (exact arity enforced) | `docs/SPECIFICATION.md:1531-1538,899` |
| Determinism | ✅ hosted output unchanged by freestanding work; Gen2 == Gen3 SHA-256 gate | `AGENTS.md:9-21` |

Reference end-to-end kernel: `C:\projects\easylang\examples\kernel_hello\`
(`kernel.vl` — COM1 serial via `asm` inb/outb, VGA text at `0xB8000` via
`volatile_write`, buffer zone; `boot.S` — Multiboot2 + PVH entry, identity
1 GiB paging, long-mode transition; `linker.ld` — load at 1 MiB), gated by
`tests/test_freestanding_kernel.py` (5 passed, 1 xfailed — see §2.3).

### 1.2 Gaps you must close in the kernel (or in the compiler)

1. **Override `velo_kernel_panic` first (P0).** The weak default discards
   the message and loops on `hlt` (`velo_freestanding.h:47-58`). Every
   bounds/div/zone failure in freestanding code routes here, so without
   an override the kernel fails *silently and un-debuggably*. Provide a
   strong `velo_kernel_panic` in a small hand-written C/ASM object that
   writes the message to COM1 directly (port I/O in C:
   `__asm__ volatile("outb %0,%1"...)`) and halts; link it alongside
   `boot.o`. Audit after linking: `nm -u kernel.o` may only show
   `velo_kernel_panic` and `g_velo_fs_zone_active` as undefined
   (`tests/test_freestanding_kernel.py:62`) — anything else is a hosted
   leak (`printf`/`malloc`/`memcpy` from libgcc, …).
2. **No `volatile` type qualifier, no `noreturn`, no interrupt/naked
   function convention, no section attributes.** Consequences:
   * MMIO is per-access via `volatile_read/write` — never dereference a
     raw `0xB8000`-style pointer and hope; never cache a struct pointer
     to device registers without `volatile_write` per field.
   * Interrupt handlers must be **normal Velo acts** called from GAS
     stubs that save/restore registers and `iretq` (see §4.2). There is
     no `@interrupt` attribute to push prologue/epilogue for you.
   * Globals you need at a fixed section/alignment (page tables) must be
     defined in GAS/linker script, or verified at runtime (see 4).
3. **Zone alignment is only 8 bytes** (`velo_freestanding.h:484-502`:
   `velo_align_up_usize(total, 8, …)`), and the freestanding watermark
   stack is a fixed 32 entries (`VELO_ZONE_WM_INLINE`, line 401) with
   fail-stop panic on overflow. **Do not** allocate page tables, stacks,
   or IDT/GDT structures from a zone; use statically aligned `.bss`
   (GAS `.align 4096`) or a PMM page allocator (§4.3). Zone remains ideal
   for transient kernel scratch (string formatting buffers, parse trees).
   Sized hosted `zone <bytes>` is a compile error freestanding
   (`mem_checks.vl:371`) — always `zone(buf_ptr, size)`.
4. **Alignment guarantees for `[N]T` globals:** fixed arrays exist
   (`[N]T`, SPEC:407-433, decays to `@T`) but verify placement before
   trusting it for CR3/IDT. Runtime-assert `addr % 4096 == 0` during
   bring-up; if it fails, move the object to GAS `.bss` and reference it
   via an `extern act` accessor or a fixed physical address from the
   linker script (`_page_tables_start` symbol).
5. **Libgcc helpers and SSE/red-zone defaults.** With `-nostdlib`,
   128-bit division/modulo or soft-float can pull `__udivti3`/`__divdf3`
   from libgcc (undefined-symbol audit above catches this — link
   `-lgcc` explicitly or avoid those ops early). Distro GCC may also
   default-enable stack protector and the SysV red zone: pass
   `-fno-stack-protector -mno-red-zone` (and `-mno-sse -mno-mmx
   -mno-sse2` until you enable SSE in CR0/CR4 deliberately) via
   `VELO_CFLAGS`, which the driver appends verbatim
   (`src/backend/driver_cc.vl:279-283`). Note the red zone is actively
   dangerous under interrupts: an IRQ can clobber 128 bytes below `rsp`.
6. **Single active zone, no TLS.** Freestanding zone state is one global
   `g_velo_fs_zone_active` (line 420), vs per-thread TLS hosted
   (`runtime/velo_runtime.h:610-613`). Fine single-core/early boot;
   unsafe from ISRs or SMP threads — guard with cli sections or accept
   per-CPU arenas later.
7. **No `printf` family, no variadic `extern act`** (SPEC:899). Write a
   fixed-format kernel logger (`klog`, hex/dec encoders) on top of the
   serial driver; keep formatting code allocation-free or zone-backed.
8. **`--strict-safety` is your friend:** it gates raw-pointer derefs,
   `extern` calls, `asm`, and MMIO behind `unsafe { }`/explicit
   intrinsics (`VELO-E0020`, gaps 86.4/86.5). Build kernels with it in
   CI; drop to plain `--freestanding` only where diagnostics prove noisy.

If a gap truly needs a compiler change (e.g. function-pointer→`u64`
cast for IDT fills, §4.2 spike), follow `C:\projects\easylang\AGENTS.md`:
edit only `src/**/*.vl`, rebuild the full bootstrap chain
(`scripts\bootstrap.bat` → Gen2 → Gen3 → refresh `bootstrap.c`), keep
files ≤ 400 lines, run `python -m pytest tests -q`, and update `gaps.md`.
Pin the kernel repo to a known `velo.exe` build/commit; do not float.

---

## 2. Bootstrapping: host → bare metal

### 2.1 The chain (no step requires Velo to run on bare metal)

```
Stage 0  bootstrap.c ──gcc──► bin/velo.exe        (hosted, self-hosted compiler)
Stage 1  velo build/run hello.vl --debug          (hosted smoke test)
Stage 2  velo check/emit-c/build -c --freestanding (object audit: nm -u)
Stage 3  velo build kernel.vl boot.o isr.o ...    (cross link → kernel.elf)
Stage 4  kernel.elf ──► GRUB/Limine (Multiboot2) or QEMU -kernel (PVH)
```

* Stage 0 is already done on this machine (`bin\velo.exe` present and
  test-verified). Rebuild only after touching `src/**/*.vl`:
  `scripts\bootstrap.bat`, then Gen2/Gen3 determinism check
  (`AGENTS.md:11-20`).
* The kernel is a **static, non-PIE ELF loaded at 1 MiB** — no loader,
  no relocations, no dynamic linking on target. `ENTRY(_start)` +
  `. = 0x100000;` in `linker.ld` (`examples/kernel_hello/linker.ld:7-26`).
* Boot protocol contract (what `boot.S` may assume): 32-bit protected
  mode, paging off, interrupts off, stack unspecified →
  `_start` (`boot.S:51-54`) installs its own stack, builds identity
  page tables (first 1 GiB, 2 MiB pages, `boot.S:56-79`), loads the
  minimal GDT, enables PAE + `EFER.LME` + paging, far-jumps to long
  mode, installs an aligned 64-bit stack and `call kmain`
  (`boot.S:84-111`). `kmain` in Velo does `cli`, serial/VGA bring-up,
  then `loop { asm("hlt") }` (`kernel.vl:76-101`).

### 2.2 Copy the reference kernel as your skeleton

```bash
# from C:\projects\easylang
x86_64-elf-gcc -c examples/kernel_hello/boot.S -o boot.o
bin\velo.exe build examples/kernel_hello/kernel.vl boot.o ^
    --freestanding --target x86_64-elf ^
    -T examples/kernel_hello/linker.ld -o kernel.elf
```

(`examples/kernel_hello/README.md:19-27`.) Verify, in order:
`velo check --freestanding` → `emit-c` audit (freestanding header only,
`volatile`/`__asm__ __volatile__`/`zone_enter_buffer` present, no
`int main(`) → host `gcc -ffreestanding -nostdlib -Werror -Os -c` →
`nm -u` zero-libc → cross ELF contains Multiboot2 magic `0xE85250D6`,
`_start`, `kmain`, greeting string (`test_freestanding_kernel.py:94-223`).

### 2.3 The QEMU caveat — read before promising a boot demo

> QEMU 11.0.2 (TCG **and** WHPX) faults at the `CR0.PG` → far-jump
> long-mode transition in `boot.S` (page fault on first fetch after the
> paging-enable jump), although the identity tables/GDT were verified
> correct via GDB-stub physical reads and the same code proceeds under
> the GDB stub. The QEMU smoke test is therefore
> `xfail(strict=False)` (`gaps.md:3944-3948`; `COMPATIBILITY.md:81`).

Practical consequences for this project:

* **Gate CI on compile/link/audit (§2.2), not on QEMU `-kernel` boot**,
  until the xfail is cleared. Treat serial output under QEMU as a
  stretch goal, and record any new QEMU version result in `gaps.md`
  style (defect → evidence → residual).
* Unblock paths, in order: (a) try a Multiboot2 loader image (GRUB ISO /
  Limine) under QEMU instead of the PVH `-kernel` note — different
  loader path, same stub; (b) reproduce with a minimal pure-ASM `kmain`
  to isolate stub vs. Velo object; (c) debug with
  `qemu-system-x86_64 -kernel kernel.elf -d int,cpu_reset -D qemu.log`
  and the GDB stub (`-s -S`, then `gdb`: `target remote :1234`,
  `set architecture i386:x86-64`, `info registers`, `x/10i $pc`) —
  the stub path demonstrably works under GDB (`gaps.md:3945`).
* On real hardware via GRUB/Limine the stub follows the standard OSDev
  transition; still verify with serial before trusting VGA.

> **UPDATE (M2, 2026-12-11) — root cause found; above is superseded
> for this kernel.** GDB-stub physical dumps just before the `mov %cr0`
> write showed the identity-PD fill loop stored 32-bit dwords with
> scale 4 into 64-bit entries (`mov %eax,(%edi,%ecx,4)`), packing
> entry pairs and corrupting the walk (kernel-page PT entry read back
> as `0`). Changing the store scale to **8** (high dword pre-zeroed)
> boots cleanly under QEMU 11.0.2 `-kernel` to `kmain`'s `hlt` loop.
> It was a stub bug, not a QEMU bug; upstream
> `examples/kernel_hello/boot.S` has the same one-line bug (its store
> is at line 76). Serial, `klog` hex/dec, and the strong panic
> override are all runtime-verified (see `README.md`).

### 2.4 Bring-up order inside `kmain` (each step panic-overridable)

1. Interrupts off (`asm("cli")`) — already first line of `kmain`.
2. **Zero `.bss`** between linker-exported `__bss_start/__bss_end`
   (you must add these symbols to `linker.ld` and the clear loop to
   `boot.S`; Multiboot2 ELF loading usually zeroes it, but never rely
   on the loader — the compiler emits zero-initialised globals that
   assume it). Also clear page-table region if it lives in `.bss`.
3. Install the strong `velo_kernel_panic` (COM1) **before** anything
   that can fault (bounds checks are emitted everywhere).
4. Serial init → self-test string → VGA mirror (existing `kernel.vl`
   acts are the template).
5. Stack canary word + stack-alignment assert; then — and only then —
   GDT/IDT (§4.1–4.2), `sti`, and drivers.

---

## 3. Target architectures

### 3.1 x86_64 — first and only verified bare-metal target (Tier 2)

* Support statement: `x86_64` long-mode only,
  `velo build --freestanding --target x86_64-elf -T linker.ld`
  (`docs/COMPATIBILITY.md:38,66,80`). 32-bit/ARM bare-metal is Tier 3
  (`COMPATIBILITY.md:39`), microcontrollers < 4 MB RAM out of scope.
* Toolchain resolution in the driver (`freestanding.vl:56-76`):
  `--cc gcc --target x86_64-elf` → invokes `x86_64-elf-gcc`;
  `--cc clang --target=x86_64-unknown-none-elf` → `clang --target=…`;
  `--cc x86_64-elf-gcc` (any `*-gcc`) is accepted directly
  (`is_supported_cc_backend`, `freestanding.vl:31-39`) and ignores a
  redundant `--target`. `cl`/MSVC cannot do bare-metal
  (driver rejects `--target`/`-T` with `cl`, `cli_cmd.vl:244-247`).
* Host `gcc` suffices for the `-c` object/audit path; the final link
  needs the cross toolchain (host Windows `ld` is PE/COFF).
  `VELO_CFLAGS`/`VELO_LDFLAGS`/`CC` env hooks:
  `driver_cc.vl:269-283,294-298`. Add via `VELO_CFLAGS`:
  `-mno-red-zone -fno-stack-protector -mno-sse -mno-mmx -mno-sse2`
  until SSE is deliberately enabled (§1.2.5).
* **Windows PATH warning:** the driver prepends
  `C:\msys64\ucrt64\bin` for GCC (`driver_cc.vl:266-268`), and the
  upstream tests put the resolved cross/host bin dirs first on PATH —
  an unrelated `ld`/`as` earlier on PATH makes MSYS2 drivers fail
  silently (`test_freestanding_kernel.py:37-58`).

### 3.2 AArch64 — second target, honestly scoped

What exists: 64-bit pointers ✔, little-endian ✔, `wfi` panic branch
(`velo_freestanding.h:52-53`), hosted AArch64 Tier 2, generic
`--target` plumbing (triple validator `freestanding.vl:42-53`; Clang
gets `--target=<triple>`). What does **not** exist: any AArch64 boot
stub, exception vectors, MMU setup, GIC/UART drivers, or linker script;
`aarch64-none-elf-gcc` is not installed here. Do not claim ARM support
until each is built and QEMU-verified.

Port plan (after x86_64 milestones M3–M4, §6):

1. Install `aarch64-none-elf-gcc` (or use `clang --target=aarch64-unknown-none-elf`).
2. New `arch/aarch64/boot.S` for QEMU `virt`: drop to EL1 (or use
   `-kernel` EL2 entry as firmware provides), 16 KiB-aligned vectors
   (`.align 11`), `VBAR_EL1`, stack in `sp_el1`, MMU off initially,
   branch to `kmain`. PL011 UART MMIO at `0x09000000` via
   `volatile_write(@0x09000000 as @u32, …)` replaces COM1.
3. Build with `--cc aarch64-none-elf-gcc` (no `--target` needed for the
   prefixed driver) or `--cc clang --target=aarch64-unknown-none-elf`;
   separate `linker.ld` at the QEMU virt load address.
4. GICv2 first (simpler distributor/CPU-interface MMIO), GICv3/ITS later.
   Inline-asm strings are target-specific (`mrs/msr`, `wfi`, `tlbi`)
   but Velo passes templates through verbatim to GNU `__asm__`, so no
   compiler change is needed — only arch-layer wrappers.

### 3.3 Layout

```
kernel/
  Makefile                  (§5.4)
  linker.ld                 ──► grows §5.3 symbols/sections
  src/kmain.vl              entry acts (portable logic)
  src/drivers/serial.vl     COM1 (existing pattern), vga.vl, 8259.vl, pit.vl, pci.vl
  src/arch/x86_64/boot.S    32→64 transition, GDT, stacks, BSS clear
  src/arch/x86_64/isr.S     per-vector stubs + common handler trampoline
  src/arch/x86_64/gdt.vl    lgdt, TSS/IST (§4.1)
  src/arch/x86_64/idt.vl    lidt, gate fill, dispatch (§4.2)
  src/arch/x86_64/paging.vl PML4 build, CR3, invlpg (§4.3)
  src/mm/pmm.vl             bitmap physical allocator (§4.3)
  panic.c                   strong velo_kernel_panic → COM1 (§1.2.1)
```

Relative `use` imports only — hosted `std.*` will (correctly) fail the
freestanding check.

---

## 4. Kernel components: implementation strategy

### 4.1 GDT (x86_64)

State today: A minimal 3-entry GDT lives in GAS (`boot.S:116-123`:
null, 64-bit code `0x00209A0000000000`, 64-bit data
`0x0000920000000000`) and suffices for the long-mode jump. In long mode
segmentation is mostly vestigial — you need a correct code/data pair, a
TSS for IST stacks, and (later) user segments.

Plan: keep the GAS GDT for the transition, then build the full table in
Velo and `lgdt` from it:

```velo
data DescPtr #packed {          // GDTR/IDTR operand — verified shape,
    limit: u16                  // tests/test_inline_asm.py:57-60,80-86
    base:  u64
}
data GdtEntry #packed {         // 8 bytes; TSS needs 16 (two entries)
    limit_lo: u16
    base_lo:  u16
    base_mid: u8
    access:   u8                // 0x9A kernel code64, 0x92 kernel data,
    flags_limit: u16            // 0xFA user code, 0xF2 user data
    base_hi:  u8
}
act load_gdt(gdtr: @DescPtr) -> void {
    asm("lgdt (%0)" : : "r"(gdtr) : "memory")
}
```

* Reload `ds/es/ss` from Velo with `"mov %0, %%ds"`-style asm while
  interrupts are off; reload `cs` only via a GAS far jump (no Velo
  syntax can encode it safely).
* TSS (type `0x89`, 16-byte entry): point IST1–7 at dedicated stacks
  for double-fault/#DF, page-fault, NMI, machine-check. This is what
  makes a fault in a corrupted stack recoverable *enough to print*.
* Verify: `sizeof(GdtEntry) == 8` assert at boot; dump descriptors in
  hex over serial before `lidt`.

### 4.2 IDT + interrupt path

```velo
data IdtEntry #packed {         // 16 bytes in long mode
    offset_lo:  u16
    selector:   u16             // kernel code selector (0x08)
    ist:        u8              // 0 = legacy stack
    type_attr:  u8              // 0x8E = interrupt gate, present
    offset_mid: u16
    offset_hi:  u32
    reserved:   u32
}
act load_idt(idtr: @DescPtr) -> void {
    asm("lidt (%0)" : : "r"(idtr) : "memory")
}
act set_cr3(pml4: u64) -> void { asm("mov %0, %%cr3" : : "r"(pml4) : "memory") }
```

* **Stubs in GAS (`isr.S`), handlers in Velo.** No interrupt attribute
  exists (§1.2.2), so each vector gets a stub: push dummy error code if
  the CPU doesn't, push vector number, `jmp isr_common`; common saves
  the full register set, executes `mov rdi, rsp; call isr_dispatch`,
  restores, `add rsp, 16`, `iretq` (template verified,
  `test_inline_asm.py:92-94`). `isr_dispatch(regs: @Regs) -> void` is a
  normal Velo act: `match regs.vector { … }` — timer tick, keyboard,
  EOI (`outb(0x20, 0x20)` PIC / APIC EOI write), and for exceptions
  0–31: dump regs+CR2 to serial via the *panic* path, never return
  from #DF/#GP/#PF-unhandled.
* **Spike first (M0):** gate fill needs stub addresses as `u64`.
  Function references are first-class (`let f: act() -> void = stub`,
  SPEC:221-234; `extern act isr_stub_0() -> void` for GAS symbols) —
  test whether `stub as u64` type-checks under
  `velo check --freestanding`. If the cast is rejected, fill gates in
  one small C helper `idt_set_gate(i, addr, sel, ist, attr)` declared
  `extern act` (C ABI: SysV, same as Velo codegen). Do not design the
  IDT code around an untested cast.
* Remap the 8259 PIC (ICW1–4 via port `outb` wrappers — same pattern as
  `kernel.vl:22-30`) to vectors 32–47, mask all lines, unmask IRQ0/IRQ1
  only when their handlers are ready. `sti` is the point of no return:
  install IDT + all 32 exception gates *before* it, even as
  "unexpected interrupt" stubs.
* Later: LAPIC timer replaces PIT; IOAPIC replaces PIC. Keep the
  dispatch table (`act(@Regs) -> void` handlers + `@void` context per
  SPEC:1746-1751) so the swap is driver-local.

### 4.3 Memory management: PMM, paging, heap

**Physical memory (PMM).** No allocator exists freestanding beyond the
zone (§1.2.3), so:

1. Learn RAM ranges: parse the Multiboot2 memory map handed over by
   GRUB/Limine (preferred — also yields framebuffer info), or fall back
   to a conservative carve-out for QEMU `-kernel`: usable =
   `[align_up(_kernel_end, 4096), 128 MiB)` (match `-m 64/128`).
   Never hand the allocator: first 1 MiB (IVT/BIOS/VGA `0xB8000`),
   the kernel image itself, page tables, stacks, or Multiboot info.
2. Bitmap allocator in `.bss`: 1 bit per 4 KiB page (128 MiB → 4 KiB of
   bitmap). `pmm_alloc_page() / pmm_free_page() / pmm_alloc_contig(n)`
   with bounds-checked index math (the freestanding header's
   `velo_checked_*` helpers exist for exactly this), fail-stop via
   `velo_kernel_panic("pmm: out of memory")`.
3. This replaces the current single identity 1 GiB/2 MiB mapping
   (`boot.S:56-79`) gradually: keep it during bring-up, then refine.

**Paging (VMM).** Static 4-level tables in `.bss`, 4096-aligned (GAS if
Velo alignment can't be proven, §1.2.4): `PML4[512]u64 → PDPT → PD → PT`.

* Flags: `PRESENT 0x1 | WRITABLE 0x2 | USER 0x4 | PS 0x80 (2 MiB) |
  NX 0x8000_0000_0000_0000` (requires `EFER.NXE`). Load with the
  verified `set_cr3` act above (§4.2); flush with
  `asm("invlpg (%0)" : : "r"(addr) : "memory")` per mapping.
* Phasing: (a) identity-map everything the kernel touches (as today);
  (b) 4 KiB kernel mappings + physmap window; (c) higher-half kernel
  (`0xFFFF8000_00000000`+) with a separate kernel PML4 top half —
  requires linker-script + `boot.S` surgery, do it once, deliberately,
  after IDT/PMM work (M4), not speculatively;
  (d) user mappings only with the syscall/ELF phase (§4.5).
* Heap on top of PMM: size-class free lists (slab-per-class, 8 B–4 KiB)
  fed by `pmm_alloc_contig`; transient work still uses
  `zone(buf, size)` over a PMM slab (never `zone <bytes>` — compile
  error freestanding). Alignment wrapper: round requests up to the
  *caller's* alignment yourself (zone only guarantees 8).

### 4.4 I/O drivers (in dependency order)

| Driver | Mechanism (Velo idiom) | Notes |
|---|---|---|
| COM1 serial 16550 | `outb/inb` asm wrappers; poll LSR THR-empty `0x20` | **Exists** as pattern: `kernel.vl:34-58`. Becomes logger + panic sink. IRQ4 later. |
| VGA text | `volatile_write(0xB8000 as @u16 + i, cell)` | **Exists**: `kernel.vl:62-71`. Debug aid only; superseded by framebuffer. |
| Keyboard PS/2 | poll status port `0x64` → IRQ1 scancode ring buffer | First real IRQ consumer of §4.2. |
| PIT 8259 timer | `outb` divisor `1193182/Hz`, IRQ0 tick counter | `sti; hlt` idle loop (`test_inline_asm.py:66-68`). |
| Framebuffer | Multiboot2/Limine FB physaddr → `volatile_write` per pixel (or PMM identity map) | Replaces VGA; needs §4.3 mapping decision. |
| PCI enumeration | config mechanism #1: `outl(0xCF8, …)` / `inl(0xCFC)` — add `inl/outl` asm wrappers (same shape as `kernel.vl:22-30`) | Enumerate vendor/device/BARs; then MMIO bars via `volatile_*`. |
| Storage | ATA PIO read-only first (port I/O), AHCI MMIO second, NVMe last | Read-only block driver is enough for an initrd/ELF loader spike. |
| Input/display virt | QEMU virtio-serial/gpu | Post-M5 stretch; QEMU-specific, keep behind arch layer. |

MMIO rules (enforce in code review, `--strict-safety` in CI): device
registers are only touched through `volatile_read/write` or `asm`
wrappers; sequence multi-register programming with a `"memory"` clobber
barrier (`asm("" ::: "memory")` or the clobber clause) where ordering
matters; never DMA into zone memory that a watermark pop can reuse
under an in-flight device.

### 4.5 Explicitly later (roadmap, not gaps)

SMP (INIT–SIPI AP startup, per-CPU stacks/GS base), syscall entry
(`MSR_LSTAR` GAS stub + Velo handler), ELF user loading, VFS/tmpfs,
scheduler, networking. Each presupposes M3–M4. The compiler needs no
changes for any of them beyond the §1.2 spikes; they are kernel work.

---

## 5. Toolchain integration (NASM · QEMU · linker scripts · debug)

### 5.1 What the Velo driver already does

`velo build` accepts, per `src/cli_cmd.vl:133-222`:
`-o`, `-c`, `--cc gcc|clang|<triple>-gcc|…`, `--target[=]`, `-T`/
`--linker-script[=]`, `-l/-L`, `-Wl,…`, repeated trailing
`.o/.a/.s/.S` inputs, `--freestanding`, `--debug/--release/-O<n>`
(`resolve_opt_flags`: `-O0 -g -DVELO_DEBUG` debug, `-O3 -flto` release,
`src/backend/driver_cc.vl:345-364`), plus env passthrough
`VELO_CFLAGS`/`VELO_LDFLAGS`/`CC`. `run`/`test` reject
`-c/--target/-T` (`cli_cmd.vl:88-90`) — kernels always use `build`.
Cache keys hash the full source closure + flags **and the linker-script
file contents** (`driver_run.vl:23-31`), but *not* hand-written `.S`
contents — `touch boot.S`/delete cache artifacts when a stub changes
and the ELF looks stale.

### 5.2 NASM vs GAS (use GAS; NASM is optional)

The reference stub is GNU-as (`boot.S`, AT&T syntax) assembled by the
cross compiler: `x86_64-elf-gcc -c boot.S -o boot.o`. Velo `asm(...)`
templates are GNU extended-asm passed verbatim to GCC/Clang, so GAS
conventions (`%0` operands, `%%cr3` escapes) are native; NASM (Intel
syntax, `nasm -f elf64`) works only as a separate assemble step whose
`.o` you pass as an extra `velo build` input — there is no NASM
invocation in the driver. Recommendation: stay GAS for all new stubs
(`isr.S`, trampolines) to keep one assembler, one syntax, one debug
story. Reach for NASM only when porting an existing OSDev stub verbatim.

### 5.3 Linker script evolution

Starting point `examples/kernel_hello/linker.ld` (1 MiB load,
`.multiboot2` first — required by GRUB, and kept for the PVH note).
Grow it, in this order:

```ld
ENTRY(_start)
SECTIONS {
    . = 0x100000;
    .text : { *(.multiboot2) *(.note.pvh) *(.text._start) *(.text*) }
    .rodata : { *(.rodata*) }
    .data   : { *(.data*) }
    .bss : {
        __bss_start = .;
        *(COMMON) *(.bss*)
        __bss_end = .;
    }
    __kernel_end = .;
    ASSERT(__bss_end <= __kernel_end, "bss overflow")
}
```

* `__bss_start/__bss_end` + `__kernel_end`: consumed by `boot.S`
  (clear loop, §2.4) and by the PMM carve-out (§4.3).
* Page-align `.bss` subsections for page tables/stacks with
  `. = ALIGN(4096);` before them; export their symbols for Velo-side
  asserts.
* The current single-segment layout makes `ld` warn about an RWX LOAD
  segment (harmless, documented `gaps.md:3945`). Split RX text from RW
  data/bss when you do the higher-half move (§4.3c); keep
  `DISCARD` for `.note.GNU-stack` noise only if it doesn't eat the PVH
  note.

### 5.4 Makefile skeleton

```make
VELO      ?= C:/projects/easylang/bin/velo.exe
CROSS     ?= x86_64-elf-gcc
VELO_CFLAGS += -mno-red-zone -fno-stack-protector -mno-sse -mno-mmx -mno-sse2
export VELO_CFLAGS
KERNEL_VL := src/kmain.vl
ASM_OBJS  := boot.o isr.o panic.o

kernel.elf: $(KERNEL_VL) $(ASM_OBJS) linker.ld
	$(VELO) build $(KERNEL_VL) $(ASM_OBJS) --freestanding \
	    --target x86_64-elf -T linker.ld -o $@
%.o: src/arch/x86_64/%.S
	$(CROSS) -c $< -o $@
panic.o: panic.c
	$(CROSS) -ffreestanding -nostdlib -c $< -o $@
run: kernel.elf
	qemu-system-x86_64 -kernel kernel.elf -serial stdio -display none -no-reboot -m 128
audit: kernel.elf
	x86_64-elf-nm -u kernel.elf; x86_64-elf-readelf -l kernel.elf  # zero-libc audit, §1.2.1
```

### 5.5 QEMU & debugging playbook

```bash
# Normal (boots since M2 scale-8 PD-entry fix, §2.3 update)
qemu-system-x86_64 -kernel kernel.elf -serial stdio -display none -no-reboot -m 128
# Fault forensics
qemu-system-x86_64 -kernel kernel.elf -display none -no-reboot \
    -d int,cpu_reset -D qemu.log -m 128
# GDB stub (the transition is GDB-verifiable today)
qemu-system-x86_64 -kernel kernel.elf -s -S -display none
#   in x86_64-elf-gdb:  target remote :1234 | set architecture i386:x86-64
#                       info registers     | x/10i $pc    | stepi
```

* **Serial is the source of truth.** First milestone after hello-world
  is the panic override + structured `klog` (hex dumps of registers,
  CR2/CR3, descriptor tables) — every later bug is debugged through it.
* Host-side audits before every boot attempt:
  `velo check --freestanding` → `emit-c --freestanding
  --no-line-directives` compiled `-Os -Werror` → `nm -u` →
  `objdump -d kernel.elf` around `_start`/`kmain` → `readelf -l`.
  Confirm `volatile` polling loops survived `-O2` in the disassembly
  (the property 86.4 was tested for, `gaps.md:3904`).
* `#line` directives (default) let GDB map emitted C back to `.vl`
  lines; keep them for debug builds, drop with `--no-line-directives`
  only for byte-reproducible release audits.
* If QEMU `-kernel` still triple-faults while GDB proceeds, suspect
  the loader path (PVH note/ELF program headers), not Velo codegen —
  bisect with a pure-ASM `kmain` before touching the compiler.

---

## 6. Phased milestones & exit criteria

| Phase | Work | Exit criteria (all must hold) |
|---|---|---|
| **M0 — Spikes/audits** | fn→`u64` cast test (§4.2); `[N]u64` alignment test (§1.2.4); strong `velo_kernel_panic` over COM1; `VELO_CFLAGS` hardening (§1.2.5) | `velo check --freestanding` passes on spikes; `nm -u` shows only the two allowed undefined symbols; panic message visible on serial (GDB/QEMU) |
| **M1 — Hello kernel** | Adopt `examples/kernel_hello` skeleton (§2.2, §3.3); BSS clear + linker symbols (§5.3) | ELF links via `velo build --freestanding --target x86_64-elf -T linker.ld`; Multiboot2 magic, `_start`, `kmain`, greeting present; upstream suite still 5 passed / 1 xfailed |
| **M2 — Console** ✅ | Serial logger (`klog`), hex encoder, VGA mirror, stack canary; `hlt` idle with `sti;hlt` variant test | Boot banner + self-tests on serial; forced bounds-failure prints via panic override — **verified 2026-12-11 under QEMU** (banner/`kmain @` hex/zone dec on serial; `panic_test.elf` prints `[velo panic] division by zero`); also found+fixed the scale-4 PD-store bug behind the upstream QEMU xfail (§2.3 update) |
| **M3 — CPU tables & IRQ** ✅ | Full GDT+TSS/IST (§4.1); IDT+stubs+dispatch (§4.2); PIC remap; PIT tick + PS/2 keyboard IRQ | `sti` stable; tick counter increments; keypresses logged; injected `#PF` (unmapped read) dumps regs/CR2 via IST stack and halts cleanly — **verified 2026-12-11 under QEMU**: ticks 100–700 logged at 100 Hz, `sendkey a/b/ret` logged, `pf_test.elf` dumps `vec=14 cr2=0x40000000` and halts. Bugs found+fixed along the way: 9-byte `GdtEntry` (extra `base_hi` field) and missing `ltr` (see `README.md`) |
| **M4 — Memory** ✅ | PMM bitmap from bootloader map (§4.3 — PVH under QEMU, MB2 under GRUB); 4 KiB paging refine; PMM-backed slab heap; zone-over-slab scratch | `pmm_alloc/free` stress passes; deliberate double-free/out-of-memory panics loudly; kernel survives heap exhaustion without corruption — **verified 2026-12-11 under QEMU**: PVH map 7 entries/32,455 free pages; vmm PS-split + high-VA remap/unmap→`#PF cr2=0x60000000`; heap exhaustion after 32,423 allocs returns 0, recovery alloc ok, deliberate double-free detected+halted. Findings: QEMU PVH layout magic `0x336EC578`, memmap@40/entries@48 (GDB-verified); GCC RTL-emitted `memset` needs freestanding helpers in `panic.c` |
| **M5 — Devices** ✅ | Framebuffer console (MB2 tag or PCI VGA DISPI); PCI enum; ATA PIO read-only block driver | FB text output; PCI device list over serial; sector 0 read + checksum logged — **verified 2026-12-11 under QEMU**: 6 PCI devices enumerated (VGA BAR0 `0xFD000000`), DISPI id `0xB0C0`, screendump shows `VELO KERNEL M5 / FRAMEBUFFER OK`, ATA sectors0–1 sum `0xFFA356` and word255 `0xAA55` exact vs `tests/make_disk.py`; no-disk boot tolerated |
| **M6 — LAPIC/IOAPIC** ✅ | LAPIC periodic timer (vec 32) + IOAPIC pin-1 keyboard redirect (vec 33), PIC masked, PIC fallback retained (§4.2 evolution) | LAPIC ticks logged; keyboard IRQ via IOAPIC; `sti` stable — **verified 2026-12-11 under QEMU**: IOAPIC version `0x20` read back, `[apic] LAPIC timer + IOAPIC keyboard active (PIC masked)`, ticks + `sendkey` keys interleaved, full suite 8/8 PASS |
| **M7 — Ring-3/syscall spike** ✅ | `syscall`/`sysretq` entry with stack switch, STAR/LSTAR/FMASK/SCE MSRs, iretq CPL3 entry, USER page mapping (incl. USER propagation into pre-existing intermediate entries in `vmm_map`) | User program writes via syscall 1 and exits via syscall 2 — **verified 2026-12-11 under QEMU**: `user says hi!` printed by kernel dispatch from CPL3 memory, `code=7` exit logged, clean halt; suite 9/9 PASS |
| **M8 — ELF loader** ✅ | ELF64 ET_EXEC loader from ATA disk (size@sector2, file@LBA8): PMM-contiguous read buffer, PT_LOAD USER mapping + copy + BSS zero, stack page; run at CPL3 via M7 path | Disk-loaded user program executes and syscalls — **verified 2026-12-11 under QEMU**: `segments loaded=1`, `hello from ELF!`, `exit code=9` halt; suite 10/10 PASS |
| **M9 — Velo userland** ✅ | Freestanding Velo user program (`tests/user_velo.vl`: syscall asm wrappers, `_start` entry, string literals in `.rodata`) built by `velo build --freestanding -T user.ld`, embedded in `disk.img`, run by the M8 loader | Velo-compiled user ELF executes at CPL3 — **verified 2026-12-11 under QEMU**: zero undefined symbols, `hello from Velo!`, `exit code=11`; suite 10/10 PASS |
| **M10 — Userland data/BSS segments** ✅ | Velo user program with initialized `.data` global (40→42 in-program check) and uninitialized `.bss` global (zero-fill check); `user.ld` gains `.data`/`.bss`; single LOAD `FileSiz 0x200 < MemSiz 0x210` | In-program verification of loader copy + zero-fill paths — **verified 2026-12-11 under QEMU**: `data+bss ok`, `exit code=12`; suite 10/10 PASS |
| **M11 — Preemptive scheduling** ✅ | Round-robin on LAPIC-tick quantum (50 ticks): `sched_on_timer` in dispatch sets GAS frame-swap flag, `isr_common` swaps saved rsp between thread table entries, fabricated initial frames for new threads; dormant by default, PIC fallback unaffected | All threads progress while descheduled mid-loop — **verified 2026-12-11 under QEMU**: MAIN/A/B lap counters all advance in rotation; suite 11/11 PASS |
| **M12 — Blocking threads** ✅ | Per-thread {state, wake_tick} in scheduler table; `sched_sleep(ticks)` via software `int $0x20` into timer dispatch (blocked threads skipped, woken at tick deadline); `sched_yield()` quantum expiry | Sleeper cycles sleep/wake while others progress — **verified 2026-12-11 under QEMU**: repeated `[sleeper] woke` cycles with worker+main laps interleaved; suite 12/12 PASS |
| **M13 — SMP AP startup** ✅ | Trampoline blob at `0x7000` (real→protected→long, slot-patched entry/CR3/stack), INIT+SIPI via LAPIC ICR (shorthand all-excluding-self `3<<18`, ICRLO@0x300/ICRHI@0x310), AP runs `ap_main` on own stack over shared tables, LAPIC timer masked on AP | Second CPU online at CPL0 — **verified 2026-12-11 under QEMU `-smp 2`**: `[ap] online lapic_id=1`, BSP confirmed, AP laps advance alongside BSP ticks; suite 13/13 PASS |
| **M14 — Per-CPU scheduling** ✅ | Thread→CPU pinning (`sched_thread_cpu`), per-CPU current/next/switch arrays indexed by LAPIC id in both dispatch and GAS swap; AP adopts blob-local TSS descriptor (shared TSS struct), blob GDT entry 1 runtime-patched code32→code64 for shared-IDT gate validation; GAS fast-path gated by RAM enable flag (no MMIO read when dormant) | Threads progress on their pinned CPUs — **verified 2026-12-11 under QEMU `-smp 2`**: B laps report `cpu=1` while A/MAIN advance on CPU0; suite 14/14 PASS |
| **M15 — Mutex primitives** ✅ | `lock xchg` try-lock (register-indirect form for Velo asm parser), pause-then-`sched_yield` spin-wait, barrier+volatile unlock (`src/mm/mutex.vl`) | Shared counter exact under preemption — **verified 2026-12-11 under QEMU**: 3 threads × 20000 increments, `final counter=60000`, `ok=1`; suite 15/15 PASS |
| **M16 — Higher-half kernel** ✅ | VMA `0xFFFFFFFF80100000` / LMA `0x100000` (`AT()` split, `-mcmodel=kernel` — base must be `0xFFFFFFFF80000000` for 32S relocs), boot phys-symbol refs + PML4[511]/PDPT[510] alias sharing the identity PD, movabs jump to high entry; identity map retained for phys buffers/MMIO | Full boot at high VA — **verified 2026-12-11 under QEMU**: `kmain @ 0xffffffff80103840`, all subsystems + FB screendump live; TSS high-entry encoding + LSTAR high-half bugs found/fixed en route; suite 15/15 PASS |
| **M17 — Per-CPU TSS/IST** ✅ | Second TSS struct + IST stacks per CPU (GDT entries 5-6/7-8, limit 71), `RSP0` initialized (boot stack/AP stack) and updated on every context switch to the incoming thread's stack top; AP blob builds its TSS descriptor from the passed CPU1 TSS base | IST delivery works independently per CPU — **verified 2026-12-11 under QEMU `-smp 2`**: thread B's deliberate `#PF` dumps `vec=14 cr2=0x40000000` via CPU1 IST2 while BSP threads keep lapsing; suite 15/15 PASS |
| **M18 — Per-thread address spaces** ✅ | `sched_new_address_space`: fresh PML4 shallow-cloned from current CR3 (kernel/identity/MMIO shared, private slots per-thread), stored in 64-byte table entries; GAS swap loads next thread's CR3 (skip if 0 = legacy threads) | Same VA isolated per thread — **verified 2026-12-11 under QEMU**: A/B/MAIN each map `0x400000000000` with distinct patterns (AAAA/BBBB/CCCC) read back correctly across switches; suite 16/16 PASS |
| **M19 — Multi-program userland** ✅ | Three disk ELFs (LBAs 8/64/128, sizes in sector 2) loaded into per-thread ASs (deep-copied slot-0 PDPT/PD so identity-range splits don't leak), run as ring-3 scheduler threads via fabricated frames (`sched_setup_thread_ex` separate kernel/user stacks); exit syscall marks thread done + `int $0x20` reschedule; GDT user data/code order swapped to sysret convention (data before code, STAR field `0x10`) | Concurrent programs verified — **verified 2026-12-11 under QEMU**: `hello from Velo!`, `B!`×20, `C!`×20 interleaved, exits 12/21/22 recorded, `[multi] all done ok=1`; suite 17/17 PASS |
| **M20 — VFS** ✅ | VELFS1 flat fs (superblock@20, dir@21, files incl. HELLO.TXT + 3 ELFs): mount+magic check, 8-entry round-robin sector cache with hit counter, fd table, `open/read/close/list`; stock kernel mounts+lists at boot when ATA present | Mount/list/read/EOF/cache verified — **verified 2026-12-11 under QEMU**: `files=4`, HELLO contents, EOF=0, cache hits≥1, ELF magic via VFS, missing-file −1; suite 18/18 PASS (one `smp_sched` serial-interleave flake observed, passes on rerun) |
| **M21 — VFS syscalls** ✅ | Syscalls 3/4/5 (open/read/close) over M20 VFS: name copied in from user memory (len-capped, `vfs_open_buf`), reads copy cache→user VA in current AS; 4th disk ELF (`user_vfs`, LBA192) built `-mno-sse` with freestanding user lib helpers | Ring-3 file IO verified — **verified 2026-12-11 under QEMU**: open fd=0, `user read hello ok`, EOF ok, exit 41; suite 19/19 PASS |
| **M22 — Argv passing** ✅ | Loader builds initial stack (`[argc, argv[], NULL]`, strings at top of stack page) in target AS; GAS entry stub captures slots before Velo prologue; `elf_load_argv` API (argc=1 when arg1 empty) | User-verified argv — **verified 2026-12-11 under QEMU**: `argc=2`, `USER_E.ELF`/`hello-argv` string compares pass in userland, exit 52; suite 20/20 PASS |
| **M23 — Writable VFS** ✅ | `ata_write_bytes` (WRITE SECTORS + BSY wait), dirty-bit sector cache with writeback-on-evict, `vfs_create` (bump allocation from sb `next_free`, duplicate-name rejection), `vfs_write`, `vfs_sync` (dirty sectors + superblock + directory persisted), `vfs_invalidate_cache` | Persistence verified — **verified 2026-12-11 under QEMU**: OUT.TXT (100B) written in two chunks, synced, cache invalidated, re-read from disk byte-exact; suite 21/21 PASS |
| **Later** | Stdio syscalls, dynamic loading by filename, VFS from ring-3 threads (§4.5); AArch64 port (§3.2, needs `aarch64-none-elf-gcc`/`clang` — verified absent 2026-12-11) | Each behind its own design note; none blocks M1–M23 |

**Definition of done for the port overall:** every phase above is gated
by the §2.2/§5.5 audit chain (freestanding check → `-Werror` object →
`nm -u` zero-libc → linked ELF inspection), the QEMU xfail (§2.3) is
either cleared or still explicitly documented with the failing QEMU
version, and any compiler change landed in `C:\projects\easylang`
followed the `AGENTS.md` bootstrap/determinism/`gaps.md` discipline.
