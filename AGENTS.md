# AGENTS.md — working on the Velo kernel

A freestanding x86_64 OS kernel written in Velo (single-TU
transpile-to-C). Compiler lives in the sibling repo
`C:\projects\easylang` (pinned in `COMPILER.lock`); this repo
never patches it casually.

## Build & test

- Build one ELF: `make build/<name>_test.elf` (see Makefile).
  Kernel: `make build/kernel.elf`.
- **Always clear the Velo cache after touching any `.S` file or
  build flags** — the cache key ignores object contents and
  `VELO_CFLAGS`, and stale ELFs look exactly like good ones:
  `make clean-cache` (or delete `.velo_cache`). `make test`
  does this automatically.
- Full suite: `make test` (rebuilds everything + QEMU suite,
  71 cases) or `python tests/run_all.py [case ...]`.
- Cheap checks: `make check` (Velo semantic checks for every TU
  + `tests/host_check.py` structural artifact tests).
- Boot images (GRUB/Limine/UEFI) are rebuilt from
  `build/kernel.elf` via the recipes in the Makefile/`tools/`;
  after changing kernel code, refresh them or the
  grub/limine/uefi cases silently test the old kernel.
- MSYS2 PATH trap: prefix PATH with
  `C:\msys64\ucrt64\bin;C:\msys64\usr\bin` or GCC drivers fail
  silently with exit 1.

## Layout

- `src/kmain.vl` — stock kernel entry (serial, CPU, PMM, ACPI,
  RTC/HPET, APIC, FB, ATA/VFS probe, ticks).
- `src/arch/x86_64/` — boot.S, ISR/scheduler/syscall asm,
  cpu.vl (GDT/IDT/scheduler/signals), cpu_data.S (all GAS
  tables; add new shared state there with an accessor).
- `src/mm/` — pmm (bitmap + run index), vmm, heap (slab+buddy),
  elfload (+launcher), vfs, mutex (semaphores/condvars).
- `src/drivers/` — serial, pci (CF8+ECAM), ata, apic, acpi,
  fb, rtc, hpet, power, virtio_blk, virtio_net, e1000
  (init/link only — TX hangs on QEMU, see file header).
- `src/net/net.vl` — IPv4/UDP/ICMP/ARP/socket core.
- `src/arch/x86_64/syscall.vl` — canonical dispatcher
  (numbers documented in its header; 16–20 signals/wait,
  21–23 brk/mmap, 24–30 sockets, 31 spawn).
- `tests/` — `*_test.vl` kernel tests (single TU, `use` NB:
  cross-file calls need `view act`; plain `act` is private),
  `user_*.vl` ring-3 programs (share `tests/userlib.vl`),
  `run_all.py` harness, `make_disk.py` image builder,
  `spikes/` for one-off probes.

## Conventions & traps

- Velo: no closures (explicit context), no pointer→u64 casts
  (use fn-ptr→u64 or GAS `.bss` + `u64` accessors), scalar
  globals OK but file-scope arrays rejected, `ring`/`of`/`mut`
  etc. are keywords — avoid as identifiers.
- Syscall ABI: rcx is clobbered with RIP by `syscall` — arg4
  rides in r10 (see sendto/recvfrom wrappers). SysRegs layout
  is defined by ring3.S push order; keep them in sync.
- Fault priority: demand fault-in runs before fault-kill and
  signal delivery in isr_dispatch. Kernel-mode faults halt by
  design; CPL3 faults kill/deliver per T8/T40.
- Scheduler: 8 slots × 64 B in sched.S (slot fields documented
  in cpu.vl); slot+5 = CR3, slot+7 = errno. Stopped = state 5.
  Idle sentinel current==9999.
- VFS: directory is 4 sectors/32 entries since T43; both
  create-scan caps and sync write sizes must cover it.
  Bump allocator starts at sector 512 — new embedded ELF
  slots (make_disk elf_lbas) must stay ≥64 sectors apart.
- Test harness: QEMU `-cpu max` (NX/SMEP/SMAP exercised);
  changes to boot paths must keep the qemu64 `baremetal` case
  green. Cases are marker-based on the serial log; keep
  marker strings stable or update asserts in the same change.
- Docs: tick tasks in `tasks.md` as you land them; strike
  resolved gaps in `gaps.md` in place with date+evidence.
- easylang changes (rare): edit only `src/**/*.vl` there,
  ≤400 lines/file, rebuild via its bootstrap, Gen2==Gen3
  hash gate, `python -m pytest tests -q`, update its gaps.md,
  then bump COMPILER.lock here.
