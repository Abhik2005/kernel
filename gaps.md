# Kernel Gaps — Deficiency Catalog vs. a Mature OS Kernel

State baseline: **M23 complete** (higher-half x86_64 kernel, SMP scheduling,
ring-3 Velo userland, writable VFS). Verified by the 21-case QEMU suite
(`python tests/run_all.py` = 21/21 PASS, QEMU 11.0.2). This file lists every
known gap between the current spike-grade kernel and a mature production
kernel, in the style of `C:\projects\easylang\gaps.md` (defect → evidence →
what "done" looks like). Severity: **P0** = correctness/security/data-loss
risk present today, **P1** = required for maturity, **P2** = robustness/polish.

---

## 1. Boot & Firmware Support

- ~~**1.1 [P1] Only QEMU PVH/`-kernel` boot is exercised.** GRUB Multiboot2 and
  Limine boot paths are untested; the MB2 framebuffer-tag path in
  `src/drivers/fb.vl` has never run. Done = boot the stock kernel via GRUB
  ISO and Limine image in QEMU and on bare metal.~~
  **Resolved for QEMU (T10/T11, 2026-12-12):** GRUB ISO (multiboot2) and
  Limine 12.11.3 MBR image both boot the stock kernel to ticks+FB in QEMU
  (`grub`/`limine` suite cases; Limine needs `limine.conf` + `boot():` path).
  Residuals: bare-metal boot untested (12.5); MB2 mmap payload misparses
  under GRUB/Limine (strict validation falls back to conservative range);
  FB tag type corrected to 9 in `fb.vl` (MB2 FB path still exercised only
  via PCI DISPI fallback on these NO-gfxmode configs).
- ~~**1.2 [P1] ELF entry point is a high VA.** `ENTRY(_start)` resolves to
  `0xFFFFFFFF80100018`; PVH works only because the note desc is explicitly
  physical (`boot.S` `.quad _start - HH`). MB2 loaders that jump to `e_entry`
  in 32-bit mode rely on address truncation wrapping to `0x100018`.~~
  **Resolved (T12, 2026-12-12):** empirically GRUB and Limine both map
  segments at their VMA and jump to the high `e_entry` correctly;
  patching `e_entry` to physical FAILS GRUB validation. PVH note keeps
  the physical entry for QEMU `-kernel`. Bare-metal loaders untested.
- ~~**1.3 [P1] No UEFI support.** No PE/COFF or UEFI boot services path, no
  GOP framebuffer discovery, no ACPI table hand-off parsing.~~
  **Resolved for Limine-UEFI boot (T14, 2026-12-12):** Limine 12.11.3
  BOOTX64.EFI on a GPT ESP image boots the stock kernel (multiboot2
  protocol) under OVMF; framebuffer comes up (MB2 tag or DISPI fallback).
  Residuals: native PE/COFF EFI application and ACPI/RSDP parsing in the
  kernel itself remain unimplemented; bare-metal UEFI untested.
- ~~**1.4 [P1] No boot modules/initrd handling.** Multiboot2 module tags and
  PVH module lists are ignored (early `mb_info` parse handles mmap/FB only).~~
  **Resolved (T13, 2026-12-12):** modules parsed into a GAS table
  (MB2 type 3 under GRUB `module2`, PVH modlist under `-initrd`),
  exposed via `boot_module_count/addr/size`; both loaders verified
  end-to-end (addr/size/VELINITRD1 contents) in suite cases.
- ~~**1.5 [P2] PVH note is load-bearing for QEMU.** Removing it silently
  changes loader behavior; nothing documents/tests that fallback.~~
  **Resolved (T12, 2026-12-12):** with the note present QEMU uses PVH;
  GRUB/Limine ignore it and use MB2 — both paths now tested (T10/T11).
  Removing the note would switch QEMU to its MB2 loader (untested).

## 2. CPU, GDT/IDT/TSS

- ~~**2.1 [P1] AP runs on the blob GDT, BSP on the cpu64 GDT.** Descriptor sets
  diverge (blob entries 1–2 patched at runtime); fabricated thread frames
  must use CPU-specific selectors (`0x08/0x10` vs `0x18/0x20`), a fragile
  convention enforced only by caller discipline in `sched_setup_thread*`.~~
  **Resolved (T24, 2026-12-12):** unified 13-entry GDT (TSS0–3)
  built at `cpu_install`, cloned into 4 per-CPU copies (every TSS
  descriptor in copy c patched to struct c); the AP blob still
  uses its private transition GDT to reach long mode, then lgdts
  its copy (slots +0x238/+0x240 via `sched_ap_gdt_slot`), reloads
  data segments and TR (0x28+lapic_id*16), and drops its private
  TSS-descriptor/entry-1 patching. Selector layout is identical
  on all CPUs (0x08 code64, 0x10 data, 0x18/0x20 user), so
  fabricated frames need no CPU-specific convention. CS reload is
  deferred to the first interrupt (`isr_dispatch` rewrites saved
  CS 0x18→0x08): QEMU #GPs on far-jump/lret CS loads with this
  descriptor while IDT-gate CS loads work. SMP cases
  (smp/smp_sched/smp_multi/idle/pmm_smp) all pass on the new blob.
- ~~**2.2 [P1] `RSP0` not updated on `sched_switch_to` path.** Only
  `sched_request_switch` (quantum/blocked paths) writes TSS.RSP0;
  `sched_switch_to` (used by AP entry) can leave a stale RSP0 for the
  target thread until its first quantum switch.~~
  **Resolved (T24, 2026-12-12):** `sched_write_rsp0(cpu,next)`
  helper (slot stack top, or idle stack top for sentinel 9999)
  now backs both `sched_request_switch` and `sched_switch_to`, so
  every switch path installs the incoming context's RSP0 before
  the `int 0x20` round-trip.
- **2.3 [P2] No per-CPU GDT/IDT copies.** Shared descriptors are read by all
  CPUs; IDT gate updates (none dynamic today) would race.
  *Partially resolved (T24, 2026-12-12): per-CPU GDT copies landed
  (4 copies, TSS descriptors per-CPU; see 2.1). IDT is still one
  shared table adopted from slots — gate updates remain static, so
  the race noted here is dormant.*
- ~~**2.4 [P2] Exception handling is dump-and-halt for all vectors < 32.**
  No per-vector recovery (e.g. kill only the faulting thread), no `#DB`,
  `#MC`, NMI, or `#DF` specific paths; a user-thread fault parks that CPU
  in the dispatch `hlt` loop forever.~~
  **Resolved (T8, 2026-12-12):** per-vector policy now: user-mode faults
  kill the thread and reschedule; kernel-mode faults and #DF park.
  Dedicated #DB/#MC/NMI handlers remain unimplemented (they fall into
  the same dump paths — see remaining notes in §2 by implication).
- **2.5 [P2] No `SYSENTER/SYSEXIT`, no CET/shadow stack, no IBRS/retbleed
  mitigations.** Speculation controls untouched.

## 3. Interrupts & APIC/IOAPIC

- ~~**3.1 [P0] `lapic_id()` MMIO read is unguarded when scheduler is enabled
  without APIC mapping.** `sched_on_timer`/`sched_sleep`/`sched_switch_to`
  call `lapic_id()` (reads `0xFEE00020`) whenever `g_sched_enabled`, but in
  PIC-fallback boots the LAPIC page is never mapped (only `apic_enable`
  maps it) → `#PF` on first tick. Currently masked because every
  scheduler test also enables the APIC first. Done = cpu-id fallback to 0
  when `apic_active()` is false, plus a PIC-only sched test.~~
  **Resolved (T1, 2026-12-12):** `lapic_id()` returns 0 when
  `apic_active()` is false; GAS swap gates its MMIO read on
  `sched_apic_flag` (set by `apic_enable`) with cpu-0 fallback; new
  `sched_pic` suite case proves PIT-only preemption with no LAPIC access.
- ~~**3.2 [P1] LAPIC timer rate is uncalibrated.** Initial count 400,000 with
  divide config 3 chosen empirically under QEMU TCG; real Hz varies by
  host/TSC. `tick` logging therefore doesn't correspond to wall time, and
  `sched_sleep(300)` is not 300 anything predictable. Done = calibrate
  against PIT/RTC/HPET at boot and store ticks-per-second.~~
  **Resolved (T15, 2026-12-12):** LAPIC periodic timer calibrated at boot
  in `apic.vl` by counting expiries between RTC-second boundaries
  (two passes; PIT ch2 and LCURRENT sampling were unreliable under QEMU
  TCG); measured rate stored, `lapic_ticks_per_second()` exposed, ~108 Hz
  actual for 100 Hz target. `sched_sleep(300)` ≈ 2.8 s wall time.
- **3.3 [P1] Only IOAPIC pin 1 is redirected.** All other pins masked;
  serial IRQ, ATA IRQ14, PCI INTx via IOAPIC, and MSI/MSI-X are unimplemented.
  *Partially resolved (T17, 2026-12-12): generalized
  `ioapic_redirect_pin`; serial IRQ4→vec34 with IRQ-driven RX ring,
  ATA IRQ14→vec35 acked/counted (data path still polls), PCI INTx
  GSI16-19→vec36-39 programmed level/active-low but masked until a
  driver claims a pin (`ioapic_unmask_pin`); per-device
  intpin/intline views added. MSI/MSI-X remains T18; PIC-fallback
  boots keep polling. MSI/MSI-X programming (T18): capability
  walking + `pci_msi_enable`/`pci_msix_map`/`pci_msix_enable`
  implemented and config-readback-verified (true word-sized config
  transactions, BME+INTx-disable); device-originated MSI delivery
  under QEMU was not observed despite verified programming
  (guest-originated MSI write and IOAPIC vec40 delivery verified)
  — tracked as residual under T18.*
- **3.4 [P1] No ACPI discovery.** LAPIC (`0xFEE00000`) and IOAPIC
  (`0xFEC00000`) bases are hardcoded; MADT parsing, x2APIC, and ECAM
  (MMCONFIG) are absent — legacy CF8 PCI access caps at bus 256.
  *Partially resolved (T16, 2026-12-12): RSDP discovery (MB2 tag /
  EBDA / ROM / RAM scan, all checksum-validated) + RSDT/XSDT walk +
  MADT parse in `drivers/acpi.vl`; LAPIC/IOAPIC bases and CPU
  topology (incl. x2APIC type-15 entries) exposed via views and
  consumed by `apic_enable` (hardcoded fallbacks retained). Verified
  under PVH, GRUB, Limine MBR, and Limine UEFI boots. ECAM/MMCONFIG
  remains T19; IOAPIC pins beyond keyboard remain T17. ECAM
  landed in T19 (2026-12-12): MCFG parsed (q35 base 0xB0000000;
  absent on i440fx, CF8 fallback retained), `pci_cfg_*` via ECAM
  window when present, verified vs raw CF8 (`ecam` case).*
- **3.5 [P2] Spurious-vector and EOI-error handling:** spurious vector set
  but never reasoned about; no ESR error logging.
- **3.6 [P2] PIC fallback path is only partially exercised** (`pf_test`
  only, no scheduler/keyboard-under-PIC coverage given 3.1).

## 4. Scheduler & Synchronization

- ~~**4.1 [P0] `g_sched_slice` and `g_tick` are single globals shared across
  CPUs.** Quantum accounting double-counts on SMP and races; per-CPU
  slice counters required for correct per-CPU timeslices.~~
  **Resolved (T2, 2026-12-12):** `sched_cpu_slice[]`/`sched_cpu_tick[]`
  arrays indexed by LAPIC id (0 fallback without APIC); wake scan is
  owner-filtered so deadlines compare in the owning CPU's tick units.
- ~~**4.2 [P0] Serial output races.** `serial_putc` polling writes from
  multiple threads/CPUs (dispatch tick logs, thread laps, AP logs) interleave
  at character granularity with no lock — observed garbled lines
  (`smp_sched` flake). Done = serial mutex (try-lock with the M15 primitive,
  IRQ-safe variant) around all kernel logging.~~
  **Resolved (T3, 2026-12-12):** IRQ-safe serial lock in `serial.vl`
  (RFLAGS save + `cli` + `lock xchg` spin + restore; raw inner writers,
  locked public `serial_putc`/`serial_write`/`klog_*`); `smp_sched`
  passed 3/3 consecutive runs.
- ~~**4.3 [P1] Fixed thread capacity:** 4 threads, 3 reusable stacks, static
  table in GAS. No dynamic thread creation/destruction, no stack
  allocation from PMM/heap, finished threads (state 3) are never recycled.~~
  **Resolved (T20, 2026-12-12):** `sched_create(entry,arg,cpu)`
  (free-slot scan, PMM contig 16 KiB stack, wrapper entry with
  rdi=entry/rsi=arg so returning threads exit cleanly),
  `sched_destroy`/`sched_exit`, and zombie reaping
  (`sched_reap_done`: frees stack pages, clears slot) under a
  lifecycle spinlock; pick/wake scans cover all 8 slots.
  `thread` suite case: sequential recycle ×6, 3 concurrent loopers
  exact counters, destroy-blocked, capacity 7+overflow-fail, PMM
  free count returns to baseline. Residual: slot table still
  fixed at 8 entries (GAS); stacks are the dynamic part.
- **4.4 [P1] No blocking queues.** Sleep is tick-deadline polling (wake scan
  every tick); mutex waiters spin+yield. No condition variables,
  semaphores, or wait queues; no priority inheritance (a preempted holder
  delays waiters by a full quantum per contention round).
  *Partially resolved (T22, 2026-12-12): true blocking queues landed —
  scheduler state 4 (wait-blocked) with per-object FIFO queues
  (slot+6 wait_next links, GAS sem/cond tables, sync-lock-serialized
  enqueue/signal, `sched_on_timer` treats state 4 as blocked with idle
  fallback). Counting semaphores (direct token transfer to head waiter,
  trywait/value) and Mesa condition variables (`sched_cond_wait`
  releases/reacquires the caller mutex; signal/broadcast) in
  `src/mm/mutex.vl`; `sync` suite case covers sem producer/consumer,
  a condvar bounded buffer (exact 12345), and FIFO single-signal +
  broadcast. Remaining: timed sleep still uses the tick-deadline wake
  scan by design; the mutex itself still spins+yields (hardening is
  T23); no priority inheritance.*
- ~~**4.5 [P1] Mutex is spike-grade:** no owner tracking, no recursion
  detection, unlock by non-owner not checked, not IRQ-safe (locking from
  dispatch context would deadlock/yield weirdly), no try-lock timeout.~~
  **Resolved (T23, 2026-12-12):** owner tokens in the lock word
  (0=free, N=held by thread N−1, ~0=non-thread/IRQ context) with
  single-`lock cmpxchg` acquire; recursive lock/try-lock,
  unlock-by-non-owner, and unlock-of-free are logged, counted
  (`mutex_violations()`), and refused as no-ops instead of
  deadlocking or corrupting the word. IRQ-safe
  `mutex_lock_irq`/`mutex_unlock_irq` pair (flags save + cli,
  pause-only acquire, never yields in dispatch context; same-CPU
  interrupted-holder caveat documented in mutex.vl).
  `mutex_try_lock_timeout` bounds acquisition by scheduler ticks
  (+ spin cap). `mutex2` suite case verifies all five behaviors
  with exact violation counts; `mutex`/`sync` cases unaffected.
  Still no priority inheritance (tracked under 4.4).
- ~~**4.6 [P1] No idle thread per CPU.** Idle is "main thread loops on hlt"
  or a parked AP loop; scheduler pick-next has no idle fallback (returns
  -1 and keeps current thread running, violating sleep semantics when no
  other runnable thread exists — documented best-effort).~~
  **Resolved (T21, 2026-12-12):** per-CPU idle contexts outside the
  slot table (sentinel current/next == 9999; GAS swap in isr.S
  saves/loads `sched_idle_rsp[cpu]`; idle runs in the outgoing AS).
  CPUs with no initial thread start in idle (`sched_init` default);
  blocked/zombie currents fall back to idle in `sched_on_timer`,
  and the fault-kill path idles instead of parking when nothing is
  runnable — `sched_sleep` now truly blocks to its deadline.
  `idle` suite case (-smp 2): BSP sleep-to-idle with exact
  100-tick deadline + hlt counter, worker preempts idle, AP runs
  idle→worker→idle cycle. Manual idle threads (smp_sched slot 3)
  remain supported as ordinary runnable threads.
- **4.7 [P2] No priorities, no load balancing/migration, no CPU affinity
  API beyond setup-time pinning, no realtime classes.**
  *Partially resolved (T65/T91): per-thread priorities 0..2 with
  strict-priority pick (T65); steal-on-idle load balancing (T91)
  — an idle CPU migrates a waiting runnable thread from a busy
  victim under g_sched_lock (`balance` case). Pinning is now
  initial affinity only. Remaining: periodic rebalancing of
  running threads, explicit affinity API, realtime classes.*
- **4.8 [P2] User-thread exit path is a hack:** exit syscall marks done and
  forces `int $0x20`; the abandoned syscall frame on the shared syscall
  stack is only safe because the thread never resumes. A general
  return-to-kernel-throw mechanism doesn't exist.

## 5. Memory Management

- ~~**5.1 [P0] PMM allocator is not SMP-safe.** Bitmap scan/update and
  `g_pmm_hint/free` counters race if two CPUs allocate concurrently
  (only the BSP allocates in current tests). Done = PMM lock.~~
  **Resolved (T4, 2026-12-12):** IRQ-safe spinlock in `pmm.vl` around
  alloc/free/count paths (init stays unlocked pre-SMP); `pmm_smp`
  stress case (3 threads × 2000 cycles + contig bursts, 2 CPUs) shows
  exact patterns and restored free count.
- **5.2 [P1] PMM is a linear-scan bitmap** capped at 256 MiB, hint-based
  first-fit; `pmm_alloc_contig` is O(capacity) per call; no buddy/slab
  page allocator, no NUMA, no reclamation.
  *Partially resolved (T30, 2026-12-12): segregated free-run index
  over the bitmap (9 length classes, O(1) alloc_page, first-fit
  contig over classes; bitmap remains validation/count truth with
  scan fallback on record-pool exhaustion); cap raised 256 MiB ->
  4 GiB (128 KiB bitmap, boot identity extended to 4 GiB, MB2 addr
  filter raised); NUMA-ready plumbing — SRAT parsed into node
  ranges (QEMU layout decoded empirically) and
  `pmm_alloc_page_node` allocates inside a node's range with
  any-page fallback. `bigmem` case (-m 1024, q35 2-node NUMA)
  verifies >256 MiB contig + node-local allocation. Remaining:
  true buddy PMM (needs allocation headers; conflicts with the
  per-page free API), contig worst-case on the fallback path,
  >4 GiB RAM, remote-free TLB shootdown on reclaim.*
- **5.3 [P1] No demand paging, no page reclaim/swap, no copy-on-write.**
  Everything is mapped upfront; `vmm_unmap` never frees intermediate
  tables (PT/PD/PDPT pages leak per AS/map cycle), slab pages are never
  returned to the PMM, finished threads' AS pages leak.
  *Partially resolved (T25, 2026-12-12): reclamation half landed —
  `vmm_unmap` frees empty PT/PD/PDPT tables (PMM-owned only; boot
  tables below kernel_end never freed), `vmm_destroy_as` tears
  down per-thread ASes on reap (USER leaves + owned tables freed;
  shared kernel/MMIO subtrees dropped conservatively), and the
  slab heap returns fully-free slab pages to the PMM under a heap
  lock (header free-count + unlink + magic poison). `reclaim`
  suite case verifies exact PMM accounting for all three paths.
  Demand paging/swap/COW remain (T26).*
  *Update (T26, 2026-12-12): demand paging landed — not-present
  PTE encodings (zero/file tags) faulted in by the #PF path
  (`sched_demand_fault_in`, any CPL) with the page installed and
  the instruction retried; `vmm_reclaim_as` second-chance sweep
  evicts clean demand-zero pages (accessed-bit clearing pass,
  dirty pages kept). `demand` suite case covers zero fault-in,
  initrd file fault-in, reclaim+refault, and a ring3 lazy USER
  page. Remaining: swap backing for dirty anonymous pages,
  file-page eviction beyond unmap (no side registry), COW.*
- ~~**5.4 [P0] Executable protections are off.** EFER.NXE never set; SMEP/SMAP
  absent (CR4 = PAE only): kernel pages execute everywhere, user pages are
  RWX in effect, kernel can dereference user pointers freely (and vice versa
  via shared clones). Done = enable NXE + SMEP/SMAP with `stac/clac`
  around verified user copies, mark segments RX/RW per `p_flags` (loader
  currently maps everything `0x7`).~~
  **Resolved (T5, 2026-12-12):** CPUID-gated NXE/SMEP/SMAP set in long-mode
  entry (boot + blob); loader maps per-`p_flags` (RX text, RW+NX data/stack,
  phys copying immune to SMAP); `stac/clac` around syscall user copies in
  all dispatch copies. Pointer *validation* itself is T6 (8.1/8.2 remain).
- **5.5 [P1] No ASLR/KASLR:** kernel base and user load addresses fixed;
  user stack directly above segments with no guard page (overflow =
  silent corruption or fault into caller).
  *Partially resolved (T27, 2026-12-12): user stack ASLR landed —
  elfload places the stack page at a TSC+counter-randomized page
  in [0x30000000, 0x40000000) with the window below it unmapped as
  guard space (overflow faults in gaps instead of corrupting
  segments) — and the PMM allocation hint is randomized at boot
  so kernel object addresses vary per boot. Remaining: kernel
  base slide and user load-base randomization both need
  relocatable/PIC images (kernel and user binaries are
  absolute-linked at fixed VMAs, loaders place at fixed p_paddr,
  and the ELF loader applies no relocations). Update (T28,
  2026-12-12): stacks are now 8 pages with a true unmapped guard
  page — the window moved above the identity-mapped first 1 GiB
  ([0x40000000, 0x80000000)) because T27's window sat inside the
  identity range, where the "guard" page was identity-mapped RAM
  and overflow corrupted it silently; `user_range_ok` widened to
  match.*
- **5.6 [P1] Heap limits:** 4 size classes (max 2048 B; larger allocations
  rejected), no large-object path except raw PMM contig, no coalescing,
  double-free detection is O(list) walk without poisoning/redzones.
  *Partially resolved (T29, 2026-12-12): large-object path landed —
  a 512-page buddy arena (orders 0..9, split/coalesce, header-page
  metadata) serves `heap_alloc(>2048)` with page-aligned results
  and validated double-free halts; slab frees poison the chunk
  payload (0xA5, including slabs being returned to the PMM).
  `heap2` suite case verifies reuse-after-coalesce (400 KiB alloc
  over a freed 60 KiB pair), arena bound, and poison. Remaining:
  redzone guard words around chunks (changes slab stride
  accounting; poisoning covers use-after-free reads only).*
- **5.7 [P2] Zone allocator:** 32-entry watermark stack (overflow panics),
  8-byte alignment guarantee only, single global active zone (not
  per-thread/per-CPU).
- **5.8 [P2] Identity window is load-bearing:** PMM buffers, MMIO, and
  kernel high-half all coexist in the 1 GiB identity map, so "physical"
  and "identity VA" are conflated in most driver code; a future
  physmap-only design would require touching every driver.

## 6. VFS & Storage

- ~~**6.1 [P1] Bump allocation only.** `next_free` never reuses freed space;
  file contiguity breaks if two files grow interleaved (documented);
  no delete (directory slots never reusable), no rename, no truncate,
  no shrink, no overwrite beyond create-time reserved size.~~
  **Resolved (T31, 2026-12-12):** free-extent table in the
  superblock spare area with adjacent merging; create allocates
  first-fit from extents before bumping; delete frees entry +
  sectors (and closes fds); rename is metadata-only with clash
  refusal; truncate shrinks (releasing the tail extent) and
  grows into an adjacent extent or contiguous bump space with
  zero-fill (blocked grow refused). Interleaved-grow contiguity
  still breaks by design (grow needs adjacent space). `vfsdel`
  suite case covers reuse/rename/truncate/blocked-extend.
- **6.2 [P1] No directories, permissions, ownership, timestamps, links,
  or extended attributes.** Flat 16-entry namespace, 23-char names.
  *Partially resolved (T32, 2026-12-12): one-level directories
  (flag bit, "DIR/FILE" flat names, parent-required create,
  dir rename rewrites children, non-empty delete refused),
  mode permissions (chmod + open/write checks, legacy mode 0 =
  default 0o666), and RTC mtimes (full date computation in
  vfs_now). Remaining: nested directories, ownership, links,
  xattrs.*
  *Update (T87, 2026-12-17): nested directories landed — literal
  full-path names with every-ancestor validation, direct-children
  listings (vfs_getdents_dir, syscall 32 dir form), syscall 38
  mkdir, shell cwd/cd/ls [PATH]. Remaining: ownership, links,
  xattrs; depth bounded by the 23-char full-path name limit.*
- ~~**6.3 [P1] No crash consistency.** `vfs_sync` writes dirty sectors, then
  superblock, then directory — power loss mid-sync can corrupt directory/
  allocation state; no journal, no checksums on metadata or file data.~~
  **Resolved (T33, 2026-12-12):** FNV-1a checksums on superblock
  (@504, verified at mount), per-entry metadata+data (@52/@48,
  resealed on mutation/sync, verified at open/find); sync order
  is now data -> resealed directory -> superblock last (commit
  record), so a mid-sync crash leaves the old superblock pointing
  at consistent older directory state. No journal (the sb-last
  ordering is the atomicity mechanism). `vfssync` case covers
  remount verification and corruption detection.
- ~~**6.4 [P1] No per-file flush/fsync API;** writeback happens only on
  `vfs_sync` or cache eviction of that sector.~~
  **Resolved (T33, 2026-12-12):** `vfs_fsync(fd)` flushes the
  file's dirty sectors, reseals its entry, then writes directory
  + superblock in crash order — per-file durability without a
  full sync. Verified by remount persistence in the `vfssync`
  case.
- ~~**6.5 [P1] ATA is PIO polling, master-only, 28-bit LBA** (≈128 GiB cap),
  one sector per command, no DMA/UDMA, no IRQ14, no slave/secondary bus,
  no ATAPI, no partition awareness (MBR/GPT ignored; raw LBAs hardcoded
  in `make_disk.py`, loader, and VFS layout).~~
  **Resolved (T34/T35, 2026-12-12):** multi-sector PIO reads/writes
  (≤256 sectors/command), master/slave selection, IDENTIFY-driven
  LBA48 (0x24) with 28-bit fallback and total-sectors capture
  (words 100–103), MBR/GPT partition detection at mount with the
  VFS base offset threaded through every LBA (whole-disk legacy
  layout retained when no sane partition is found; GPT entry
  CRCs not verified). IRQ14 still only counts completions (data
  path polls DRQ); no DMA/UDMA, no ATAPI/secondary bus.
- ~~**6.6 [P2] No other block drivers:** AHCI, NVMe, virtio-blk, RAM disk,
  and loop devices absent. Ethernet device is enumerated but driverless.~~
  **Partially resolved (T47, 2026-12-13):** virtio-blk-pci modern
  driver (src/drivers/virtio_blk.vl): cap-chain discovery,
  reset/feature/queue bring-up, polled descriptor-chain sector
  reads/writes (`vblk` case: pattern reads + write round-trip).
  Remaining: AHCI, NVMe, RAM disk, virtio-net (T48).
  **Update (T68/T85, 2026-12-13/17):** AHCI (blk backend 3, polling
  DMA), RAM disk (boot-module device), and NVMe
  (src/drivers/nvme.vl, blk backend 4, polling admin+IO queues
  through a bounce page; `nvme`/`nvmeroot` cases) landed.
  Remaining: ATAPI, loop devices.
- **6.7 [P2] Cache is 8 sectors with round-robin eviction** — thrashing
  on sequential scans; no readahead, no write coalescing beyond sector.
- **6.8 [P2] VFS reads of reserved-but-unwritten extents return whatever
  the disk image contains** (zeros today because the image file is
  zero-filled) rather than guaranteed zero-fill semantics.

## 7. ELF Loader & Userland

- ~~**7.1 [P1] Static `ET_EXEC` only.** No `ET_DYN`/PIE, relocations,
  interpreter (`PT_INTERP`), TLS setup, or dynamic linking.~~
  **Partially resolved (T42, 2026-12-12):** ET_DYN/PIE loading
  with randomized bias + R_X86_64_RELATIVE application from
  PT_DYNAMIC (`pie` case, exit 100). Remaining: PT_INTERP/
  dynamic linking to shared libraries, TLS setup, other reloc
  types (IRELATIVE/GOTPCRELX dynamic forms rejected loudly).
- ~~**7.2 [P1] Segment permissions ignored.** Loader maps every PT_LOAD
  `USER|RW` (0x7) regardless of `p_flags`; W^X unenforced (with 5.4).~~
  **Resolved (T5, 2026-12-12):** per-`p_flags` mapping in `elfload.vl`
  (RX text, RW+NX data, NX stack); `user.ld` PHDRS splits segments
  page-aligned so permissions don't share pages.
- ~~**7.3 [P1] Argument passing is fixed-layout.** Arg strings live at
  fixed stack offsets (`top-64`, `top-32`); arg0 longer than 32 chars
  overwrites arg1's slot. No envp, no auxv, argc ≤ 2 by construction.~~
  **Resolved (T38, 2026-12-12):** Linux-style initial stack built
  generally in `elfload.vl`: strings packed below the top (any
  length, page-fit guarded), then `[argc, argv..., NULL, envp...,
  NULL, auxv..., AT_NULL]` with rsp 16-byte aligned. envp via new
  `elf_load_by_name_env`/`elf_load_argv_env`/`elf_load_at_env`
  (one env string today); auxv carries AT_PAGESZ/AT_ENTRY/AT_PHDR/
  AT_PHENT/AT_PHNUM/AT_RANDOM(+16 entropy bytes)/uids/AT_SECURE.
  Verified by new `env` case (user_env walks the stack, long argv1,
  "T38=ok" env, auxv checks -> exit 70). Argc/envc >2 remain a
  launcher-API extension (T53).
- **7.4 [P1] No user stack guard, no user heap syscalls** (`brk`/`mmap`
  absent): one loader-allocated stack page per program (ELF load) or
  probe page (ring3 test); stack overflow faults the whole kernel
  (dispatch halts CPU).
  *Partially resolved (T28, 2026-12-12): ELF-loaded stacks are now
  8 pages with an unmapped guard page below (window above the
  identity range, see 5.5 update); overflow faults only the
  offending ring-3 thread (fault-kill path, T8) instead of
  halting the kernel. `stack` suite case proves span+guard by
  PTE walk and overflow-kill isolation with exact PMM restore.
  Remaining: brk/mmap user heap syscalls.*
  *Resolved (T39, 2026-12-12): brk (21) + mmap-lite (22) +
  munmap (23) in the canonical dispatcher — per-thread 8 MiB
  arenas (heap 0x30000000+idx*8MiB lazy demand-zero, mmap
  0x38000000+idx*8MiB eager), GAS per-thread cursors cleared on
  reap. Verified by `userheap` case incl. exact PMM restore.
  Residuals: mmap file mappings landed in T86 (2026-12-17,
  demand-faulted VFS pages, private writes copy-on-fault);
  bump
  allocator never reuses VA, no MAP_SHARED/GROWSDOWN.*
- ~~**7.5 [P1] Loader loads by hardcoded LBA/size words**, not by filename
  through the VFS (dynamic loading is future work); sizes live in
  sector 2, a pre-VFS convention the VFS also mirrors.~~
  **Resolved (T36, 2026-12-12):** `elf_load_by_name` loads through
  the VFS (open + entry size + read loop into the shared core
  mapper); fixed-LBA loading remains as the legacy path. The
  launcher (T53) builds on the by-name loader.
- ~~**7.6 [P2] Malformed-ELF handling is shallow:** phdr count/ent-size and
  file-bounds checks exist, but overlapping segments, `p_align`
  violations, gigantic `memsz`, and entry-outside-segment edge cases
  beyond the current check are untested; no fuzzing.~~
  **Resolved (loader side) (T38, 2026-12-12):** `elfload.vl` now
  rejects: file <64B, bad e_ehsize, phdr table beyond EOF (wrap-safe),
  segment offset/filesz wrap, filesz > memsz, memsz > 256 MiB,
  non-power-of-two `p_align` or vaddr/offset congruence violation,
  W+X segments, segments outside the user window
  [0x20000000,0x80000000), page-range-overlapping segments, and
  entry not in any *executable* segment; randomized stack placement
  retries until clear of all segment ranges. Runtime fuzz cases
  remain T58.
- ~~**7.7 [P2] User programs duplicate syscall wrappers** per program;
  there is no userland library/header (only `user_lib.c` memory helpers).~~
  **Resolved (T41, 2026-12-12):** `tests/userlib.vl` canonical
  wrappers (syscall subset 1-11, 18-23 + helpers); all ten user
  programs migrated (local copies deleted, `use "userlib.vl"`).

## 8. Syscalls & Security

- ~~**8.1 [P0] Syscall pointers are unvalidated.** The write handler reads
  any VA in `rsi` (including kernel high-half memory — info leak by ring-3
  design) and `vfs_read` writes to any VA in `rsi` (ring-3 can corrupt
  arbitrary kernel memory). No copyin/copyout validation, no SMAP fault
  isolation. Done = validate ranges against the current AS user region,
  add SMAP + `stac/clac` copy helpers.~~
  **Resolved (T5+T6, 2026-12-12):** SMAP + `stac/clac` copies (T5) and
  `user_range_ok` window validation `[0x20000000,0x40000000)` in every
  dispatch copy (write/open/read; −1 on violation — negative-tested
  from ring 3 with a kernel-VA pointer in `user_vfs`).
- **8.2 [P0] No user/kernel address-space separation enforcement:**
  cloned ASs share all kernel mappings (by design for spikes), fixed
  kernel base (no KASLR, 5.5), ring-3 can read kernel `.data/.bss` via
  high VAs if it guesses them (layout is deterministic).
  *Partially resolved (T5/T6, 2026-12-12): SMAP/SMEP/NX now enforced by
  hardware and syscall pointers validated; user-stack ASLR + randomized
  PMM hint landed in T27; kernel-base slide and user load-base
  randomization remain (absolute-linked images, no reloc processing),
  as do clone-shared kernel mappings (inaccessible from ring 3 via
  U/S bits).*
  *Partially resolved (T5, 2026-12-12): SMEP/SMAP+NX now enforced by
  hardware; syscall pointer validation (T6) and KASLR (T27) remain.*
- ~~**8.3 [P1] ABI is five ad-hoc numbers** with no errno convention
  (−1 wrap only on open), no `fd` validation beyond range checks, no
  stdio (fd 0/1/2), no `yield`/`sleep`/`getpid`/`time` syscalls.~~
  **Resolved (T37, 2026-12-12):** canonical dispatcher in
  `src/arch/x86_64/syscall.vl` (numbers 1-11 defined, 16-23 reserved
  for T40/T39: signals/wait, brk/mmap/munmap). fds 0/1/2 = stdio
  (stdin = serial RX ring via `serial_read_buf`), VFS fds offset by
  +3. Failures return -1 and set per-thread errno (slot+7; Linux
  codes ENOENT/EBADF/EFAULT/EINVAL/ENOSYS) readable via syscall 11.
  Exit codes recorded per-thread in GAS `sched_exit_codes`
  (`sched_exit_code(idx)`), replacing ten per-test dispatchers.
  Verified by new `syscall2` case (user_sys: write_fd/getpid/time/
  errno/stdin/yield/sleep).
- ~~**8.4 [P1] No signals, no fork/exec/wait, no process credentials.**
  "Programs" are fixed scheduler slots launched by kernel test code.~~
  **Partially resolved (T40, 2026-12-12):** signals + wait landed
  (syscalls 16-20, timer/syscall-return delivery, SigFrame +
  user restorer + sigreturn, fault-to-handler for SIGSEGV-class,
  STOP/CONT with state 5, waitpid with WNOHANG/WUNTRACED and
  exit-status words, ECHILD/ESRCH). Remaining: fork/exec (T53
  launcher, T54 spawn design), credentials, process groups,
  SA_RESTART/EINTR semantics, si_code/siginfo payloads, SIGKILL
  to stopped-thread edge cases. Verified by `signals` case.
- **8.5 [P2] Syscall entry uses one global syscall stack** shared by all
  threads/CPUs; reentrancy (ring-3 thread interrupted inside a syscall
  handler on SMP) would corrupt it.

## 9. SMP

- ~~**9.1 [P0] At most 2 CPUs tested; structures sized for 4.** Per-CPU
  arrays are 4-entry; a 3rd+ AP would share the single trampoline
  stack/slots (entry/CR3/stack/IDT/TSS patch slots are global) and
  collide. Done = per-AP slot/stack arrays indexed by APIC id.~~
  **Resolved (T7/T71/T88, 2026-12-12/17):** per-AP trampoline
  pages/stacks/slots (T7), `-smp 4` case (T71), and full 8-CPU
  widening (T88): scheduler per-CPU arrays, GDT (21 entries x8),
  IDT copies, TSS/IST stacks, GS scratch all sized 8; trampolines
  at 0x7000..0xd000; `smp8` case brings AP1..AP7 online.
  Residual: LAPIC ids used directly as indices (assumes
  contiguous 0..7; see 9.2).
- **9.2 [P1] APIC ids assumed small/contiguous (<4) and <255.** No x2APIC,
  no MADT-discovered topology, no CPU hotplug/offline.
  *Partially resolved (T16, 2026-12-12): topology discovered from MADT
  (`acpi_cpu_count()`/`acpi_lapic_id(i)`, x2APIC type-15 entries parsed)
  and logged at boot; scheduler/SMP bring-up still assume ids <4 and
  xAPIC mode, and there is still no hotplug/offline.*
- **9.3 [P1] Global scheduler/PMM/heap state races** (4.1, 5.1, plus
  `g_tick` increments from two CPUs, `g_sched_slice` shared). No locks
  around scheduler state itself.
  *Partially resolved (T2/T4/T9, 2026-12-12): tick/slice per-CPU, PMM
  locked, scheduler state lock-free by construction (per-CPU slots,
  owner-only mutation, cli-guarded sleep pair, per-CPU faultkills).
  Heap free-list locking remains open (tracked under 5.6/healing via T29).*
- **9.4 [P2] APs run cli/hlt parked loops outside the scheduler** in
  `smp_test`; `smp_sched_test` AP thread waits are the only SMP-scheduling
  evidence (2 CPUs, pinned threads only).
  *Update (T21/T24): AP scheduling evidence now also includes the
  `idle` case (AP idle→pinned-worker→idle cycle on CPU1, T21) and
  `pmm_smp` concurrent stress; APs run on unified per-CPU GDT
  copies with correct TSS/RSP0 (T24). `smp_test` still parks its AP
  by design (bring-up smoke test).*

## 10. Drivers & Devices

- ~~**10.1 [P1] Serial is polled with no IRQ, no buffering, no flow control**
  beyond THR polling; and it is the sole console (see 4.2 races).~~
  **Resolved (T17+T37+T43, 2026-12-12):** IRQ4 RX ring (T17),
  `serial_read_buf` stdin (T37), and a line discipline (T43):
  cooked mode with backspace editing, CR/LF normalization,
  complete-line reads, optional echo (both modes), ^C discards
  the partial line and posts SIGINT to the console reader.
  Tunables via syscall 12 (console_mode) / `serial_set_mode`.
  Residual: no XON/XOFF flow control, single global console
  (one reader), no per-fd termios. Verified by `line` case.
- ~~**10.2 [P1] Keyboard:** make-codes only for a fixed US map; no shift/
  caps/ctrl handling, no release events, no controller self-test,
  no mouse/PS2 auxiliary device.~~
  **Partially resolved (T44, 2026-12-12):** full modifier state
  machine (shift/caps XOR for letters, shifted glyphs, ctrl
  caret notation, alt tracked), make+break (`key:`/`key-up:`)
  events, E0-prefix swallow, and an 8042 bring-up sequence
  with controller/interface self-tests + enable ACK (logged,
  timeout-guarded). Remaining: mouse/aux device, numpad/LED
  control, layout switching beyond US.
- ~~**10.3 [P1] Framebuffer:** hardcoded DISPI 1024×768×32 fallback and an
  untested MB2-tag path; font is uppercase/digits/punctuation 8×8
  (lowercase renders as blank glyph), no scrolling (clears screen),
  no double buffering, no mode validation beyond DISPI id readback.~~
  **Partially resolved (T45, 2026-12-13):** full lowercase glyph
  set, true scroll-up (no full clear), MB2 tag validation
  (geometry/pitch/alignment/bpp/type with DISPI fallback).
  Remaining: double buffering, non-32bpp modes, color masks
  beyond white-on-black, UTF-8/wide glyphs. Verified by `fb2`
  case (kernel pixel sampling + screendump).
- **10.4 [P2] PCI:** legacy CF8 only, no ECAM, no capability walking
  (MSI/MSI-X, PCIe), BAR sizing not performed (assumes firmware-assigned
  BAR0 for VGA), bridge windows not configured (bus scan works on QEMU
  pc by luck of default routing).
  *Partially resolved (T18, 2026-12-12): capability walking added
  (MSI/MSI-X/vendor caps enumerated + stashed per device, word-sized
  config transactions); MSI/MSI-X programming implemented (see 3.3
  residual   on QEMU device delivery). ECAM landed in T19; BAR sizing
  and bridge windows remain open.*
- **10.5 [P1] No networking, audio, USB, RTC/CMOS clock, HPET, or power
  management (ACPI shutdown/sleep absent — tests kill QEMU externally).**
  *Partially resolved (T46, 2026-12-13): consolidated RTC driver
  (drivers/rtc.vl: UIP-safe double-read, BCD/binary + 12/24h,
  epoch + calendar views; vfs_now/sys_time_now/apic calibration
  all consume it) and HPET discovery+counter (ACPI table scan
  into acpi_data+256, ID-register period fallback, hpet_ticks/
  hpet_hz views; 100 MHz on QEMU q35). Remaining: networking
  (T48), audio/USB, ACPI shutdown (T49).*
- **10.6 [P2] No device model:** no driver registry, no hotplug, no
  ref-counting on devices; drivers are static act collections.

## 11. Robustness & Production Hardening

- ~~**11.1 [P0] Faults are unrecoverable by design:** exception dispatch
  dumps registers and halts the CPU (no thread kill, no kernel recovery,
  no panic screen/core dump). A single user-page fault in a user thread
  parks its CPU forever.~~
  **Resolved (T8, 2026-12-12):** CPL3 exceptions (except #DF) kill only
  the faulting thread (mark done + reschedule via GAS swap) and return;
  kernel-mode faults still park the CPU by design. Verified by
  `userfault` case (F killed via IST2, A/main continue).
- ~~**11.2 [P1] Panic path is serial-only** (strong COM1 override) with the
  weak default elsewhere still discarding messages if a TU forgets
  `panic.c` linkage; no `noreturn` annotation ensures noreturn flows.~~
  **Partially resolved (T50, 2026-12-13):** panic.c hardened —
  nested-panic guard, bounded THR polls (also in serial.vl raw
  writer), 512-byte message cap, VGA text-buffer mirror
  (red rows 22+) as serial-independent fallback. Verified by
  `panic2` case (cap + VGA screendump). Remaining: noreturn
  annotations in Velo signatures, weak-default linkage audit.
- ~~**11.3 [P1] No stack canaries or guard pages** on kernel/thread/syscall/
  IST stacks — overflow corrupts adjacent BSS silently. Freestanding
  `-fno-stack-protector` is deliberate today.~~
  **Partially resolved (T51, 2026-12-13):** -fstack-protector-strong
  (global guard, randomized in boot.S pre-kmain) on all kernel
  TUs + __stack_chk_fail → panic path (`canary` case); bottom-
  of-stack sentinel words on boot/per-thread/idle kernel stacks
  checked every timer tick (`guard` case). User stacks already
  NX+guard (T5/T28). Remaining: guard PAGES under kernel stacks
  (needs per-stack page isolation from .bss), NX kernel image
  (2 MiB identity granularity), IST stack sentinels.
- ~~**11.4 [P1] No watchdog, no hang detection, no soft-lockup reporting.**~~
  **Partially resolved (T52, 2026-12-13):** scheduler-activity
  soft-lockup detector (5 s without runnable-thread activity or
  syscalls while threads are starved/overdue/wait-blocked →
  one-shot dump per episode, `watchdog` case). Remaining: hard
  hang detection (cli-off spins defeat timer-based checks;
  needs NMI/PMU or HPET watchdog interrupts), lockup stack
  traces.
- **11.5 [P2] No logging levels/ring buffer:** everything is immediate
  serial `klog` at polling speed; no dmesg persistence across panic.
- **11.6 [P2] Bounds-check panics** (freestanding header) route to the
  same panic for programming errors and resource exhaustion alike —
  no distinction, no counters.

## 12. Build, Toolchain & Portability

- **12.1 [P1] Velo build cache trap (recurring):** cache keys exclude
  linked `.o` contents and `VELO_CFLAGS`; ASM-only or flag-only changes
  silently reuse stale ELFs until `.velo_cache` is deleted. Documented in
  README but still manual.
- **12.2 [P1] Single-translation-unit Velo builds** (closure inlined into
  one C TU): no per-file objects, slower rebuilds, name-collision surface.
- **12.3 [P1] Compiler pinned only by filesystem path**
  (`C:\projects\easylang\bin\velo.exe`); no version lock/hash in-repo.
- **12.4 [P2] Host assumptions:** MSYS2 UCRT64 PATH ordering (silent GCC
  failures otherwise), `C:/msys64/usr/bin/sh.exe` SHELL shim,
  `python3` vs `python` variance (PIL availability differs), QEMU 11.0.2
  behavioral quirks relied upon (PVH layout, LAPIC timer rates).
- **12.5 [P2] No CI configuration** in-repo; the 21-case suite is manual
  (`make test` / `python tests/run_all.py`). No bare-metal hardware run
  has ever been performed — all verification is QEMU/TCG.

## 13. Testing Gaps

- **13.1 [P1] No host-side unit tests** for VFS/PMM/scheduler logic —
  everything is whole-kernel QEMU integration, slow to iterate.
- **13.2 [P1] No negative/fuzz tests:** malformed ELF headers, corrupt
  VFS superblock/directory, truncated disks, bad syscall pointers
  (other than the accidental discoveries during development).
- **13.3 [P1] Timing-sensitive cases are flake-prone:** `smp_sched`
  confirm line garbled once by concurrent serial writers (passed on
  rerun); tick-rate assumptions under TCG vary by host load.
  *Partially resolved (T3, 2026-12-12): serial garbling fixed by the
  serial lock; tick-rate variance remains until T15 calibration.*
- **13.4 [P2] No soak/long-run tests** (leaks in 5.3 accumulate only over
  long sessions), no SMP >2 CPU runs, no >128 MiB RAM runs (PMM cap),
  no disk-full / allocation-exhaustion tests for VFS `next_free`.
- **13.5 [P2] Spin-burn test programs** (sched/sleep/as) pollute logs with
  megabytes of lap lines; no log-rate limiting in kernel tests.

## 14. Documentation & Maintainability

- **14.1 [P2] Duplicated syscall dispatch** across five test TUs
  (ring3/elfload/multi/vfssys/argv), each with its own `SysRegs` copy —
  should be one shared module; ABI changes must be made in five places.
- **14.2 [P2] Duplicated port-I/O/serial helpers** in standalone
  `panic_test.vl`; magic LAPIC/IOAPIC addresses repeated across
  `apic.vl`/`cpu.vl`/tests instead of single definitions.
- **14.3 [P2] Stale comments exist** (e.g. `smp_sched_test.vl` still
  describes the TSS as shared post-M17; `ring3.S` header predates the
  M19 segment-order swap in places).
- **14.4 [P2] No `AGENTS.md`/contributor guide in this repo** (build
  discipline lives in README/Makefile comments); no coding-standard
  enforcement (line limits, file sizes) on the kernel side.
- **14.5 [P2] Upstream easylang fix not landed:** the scale-4 PD-store
  bug in `examples/kernel_hello/boot.S` and its QEMU xfail remain
  documented-but-unpatched there (this kernel carries the fix).

## 15. Missing Major Subsystems (vs. a mature OS)

- ~~**15.1 [P1] No shell/init/launcher:** programs are launched by hardcoded
  kernel test code at fixed LBAs; no exec-by-filename, no argv beyond
  the M22 two-string loader path, no job control.~~
  **Partially resolved (T53+T36, 2026-12-13):** kernel launcher API
  (elfload.vl: launcher_exec by VFS name with argv into a fresh
  AS on a free slot, launcher_wait_status via waitpid core with
  reap+slot reuse, clean -1 on load failure). Verified by
  `launcher` case (USER_A/B/C sequential execs, missing refused).
  Remaining: interactive shell/job control, execve syscall for
  userland-initiated exec (ring-to-ring spawn is T54 design).
- ~~**15.2 [P1] No networking stack** (loopback, virtio-net/e1000 driver,
  sockets) — the NIC is enumerated and ignored.~~
  **Partially resolved (T48, 2026-12-13):** src/net/net.vl lite
  IPv4 stack (loopback /8 + 10.0.2.15 via NIC, UDP, ICMP echo,
  ARP cache, socket table with single-packet mailboxes) +
  socket syscalls 24-30 (fd 100+, MSG_DONTWAIT via r10) +
  read/write/close routing. NIC: virtio-net-pci modern driver
  (virtio_net.vl; TX/RX verified against slirp incl. ARP).
  e1000 driver exists (init/link/MAC proven) but QEMU e1000/
  e1000e TX never completes descriptors (TDH stuck) despite
  perfect descriptor programming — documented in e1000.vl.
  Remaining: TCP, fragmentation, multiple queued packets per
  socket, DHCP, IPv6.
- **15.3 [P1] No preemptive userland beyond fixed slots:** no fork,
  no per-program heap, no shared libraries, no signals, no ELF
  interpreter.
- **15.4 [P2] No graphics stack** beyond text FB (no windows, fonts
  beyond the embedded 8×8, no input focus).
- ~~**15.5 [P2] No power management** (ACPI parsing, sleep states,
  shutdown syscall — QEMU is always killed externally).~~
  **Partially resolved (T49, 2026-12-13):** FADT parsing +
  ACPI S5 power-off (drivers/power.vl; QEMU exits cleanly,
  `power` case). Remaining: sleep states S1-S4, reboot syscall,
  battery/thermal devices.
- **15.6 [P2] No userspace ABI stability:** custom spike ABI only;
  no libc, no ABI versioning, no syscall restart semantics.

---

*Maintenance note: when a gap above is closed, strike it through in place
with a one-line resolution (milestone + evidence), mirroring
`C:\projects\easylang\gaps.md` discipline, and update the suite count.*
