# Kernel Tasks — Prioritized from `gaps.md`

Source of truth: [`gaps.md`](gaps.md) (baseline M23, suite 21/21 PASS).
Tasks are ordered **P0 (correctness/security blockers) → P1 (maturity,
dependency order) → P2 (robustness/polish backlog)**. Each task cites the
gap IDs it closes. When a task is done: check the box, add the milestone +
evidence line, and strike the gap(s) in `gaps.md`.

---

## Phase A — P0: Correctness & Security Blockers (do first)

- [x] **T1. Guard `lapic_id()` when APIC is absent** (gaps 3.1) ✅ 2026-12-12
  cpu-id fallback to 0 when `apic_active()` is false in
  `sched_on_timer`/`sched_sleep`/`sched_switch_to`; add PIC-only scheduler
  test (no `apic_enable`) proving ticks + switching under PIC/PIT.
  Done: `lapic_id()` returns 0 when inactive; GAS swap gates its MMIO
  read on `sched_apic_flag` (set by `apic_enable`, cpu-0 fallback);
  new `sched_pic` case passes (PIT-only preemption, no LAPIC logs).
- [x] **T2. Per-CPU scheduler counters** (gaps 4.1, 9.3) ✅ 2026-12-12
  Replace shared `g_sched_slice`/`g_tick` with per-CPU arrays indexed by
  LAPIC id; quantum accounting correct under SMP.
  Done: `sched_cpu_slice`/`sched_cpu_tick` arrays in `sched.S`; dispatch,
  `sched_on_timer` (owner-filtered wake scan), `sched_sleep/yield/init`
  all per-CPU; `sched`/`sleep`/`sched_pic`/`smp_sched` cases pass.
- [x] **T3. Lock all kernel serial output** (gaps 4.2, 13.3) ✅ 2026-12-12
  Serial mutex (IRQ-safe try-lock variant) around every `serial_putc`
  path incl. dispatch logging; `smp_sched` confirm line can no longer
  garble. Re-run suite 5× to confirm flake gone.
  Done: flags-save + `cli` + `lock xchg` spin in `serial.vl` (raw inner
  writers, locked public wrappers, one lock per `klog` line);
  `smp_sched` passed 3/3 consecutive runs + full suite 22/22.
- [x] **T4. Make the PMM SMP-safe** (gaps 5.1, 9.3) ✅ 2026-12-12
  Lock around bitmap scan/update + hint/free counters (mutex from M15);
  add SMP allocator stress to `smp_sched`-style test.
  Done: self-contained IRQ-safe lock in `pmm.vl` (flags-save + `cli` +
  `lock xchg`, single-exit alloc/free paths; `pmm_init` unlocked by
  design) + new `pmm_smp` case (3 threads × 2000 alloc/free cycles +
  contig bursts across 2 CPUs: patterns exact, free count restored).
- [x] **T5. Enable NXE + SMEP/SMAP and stac/clac copy paths** (gaps 5.4, 8.1, 8.2) ✅ 2026-12-12
  Set EFER.NXE, CR4.SMEP/SMAP; loader maps segments per `p_flags`
  (RX text, RW data, NX stack/data); kernel user copies go through
  `stac/clac` helpers. Depends on T6 for copy validation.
  Done: CPUID-gated enable in boot/blob long-mode entry; loader maps
  per-`p_flags` (phys copies, NX stack) with `user.ld` RX/RW PHDRS split
  (page-aligned, no shared pages); `stac/clac` in all 5 dispatch copies;
  suite runs under `-cpu max` with protections active (23/23).
- [x] **T6. Validate syscall user pointers** (gaps 8.1, 8.2) ✅ 2026-12-12
  Range-check every user VA (write/read/open name) against the current
  AS user region before dereference; return −1/EFAULT-style codes;
  negative test: ring-3 passing a kernel VA must fail cleanly.
  Done: `user_range_ok` window `[0x20000000,0x40000000)` in `cpu.vl`
  applied in all dispatch copies (write) + vfssys open/read; user_vfs
  negative tests (kernel-VA read/write both return −1) pass.
- [x] **T7. Per-AP trampoline slots/stacks for >2 CPUs** (gaps 9.1) ✅ 2026-12-12 (tick restored 2026-12-13)
  Indexed entry/CR3/stack/IDT/TSS slot arrays + per-AP stacks;
  APIC-id-indexed instead of single global slots. Verify `-smp 4`.
  Landed 2026-12-12: per-AP trampoline pages 0x7000/0x8000/
  0x9000 with own stacks and online flags; `-smp 3` verified
  then, `-smp 4` (lapic_id=3) verified by the T71 case.
- [x] **T8. Recoverable faults: kill faulting thread instead of halting CPU** (gaps 11.1, 2.4) ✅ 2026-12-12
  Exception dispatch marks current thread done + reschedules on user
  faults; only kernel-code faults panic. User-thread `#PF` test must
  leave other threads running.
  Done: CPL3 exceptions (except #DF) mark current thread done + request
  switch + return into GAS swap; kernel faults still park. New
  `userfault` case: F faults via IST2, A exits 12 normally, main verifies.
- [x] **T9. Lock scheduler state itself** (gaps 9.3, 4.4) ✅ 2026-12-12
  Guard table/state mutations during dispatch on both CPUs (irq-off
  sections or a sched lock); audit all `volatile_write` table accesses.
  Done: lock-free by construction — per-CPU slice/tick/faultkills arrays,
  owner-CPU-only slot mutation, cli-guarded wake-first sleep pair,
  invariants documented at `sched_slot`. Heap locking remains (gap 9.3 remainder).

## Phase B — P1: Maturity (dependency order)

### B1. Boot & firmware breadth
- [x] **T10. Test GRUB Multiboot2 boot + MB2 framebuffer path** (gaps 1.1, 10.3) ✅ 2026-12-12
  Done: GRUB ISO (WSL grub-mkrescue, `make build/kernel_grub.iso`) boots
  kernel to ticks under QEMU (`grub` suite case); FB via PCI DISPI path.
  Note: MB2 mmap tag payload misparses under GRUB (fallback range used,
  safe) and FB tag type is 9 (fixed in `fb.vl`).
- [x] **T11. Test Limine boot** (gaps 1.1) ✅ 2026-12-12
  Done: Limine 12.11.3 MBR image (`make build/limine_mbr.img`, config
  file is `limine.conf`, v12 `/Title` entry syntax, `boot():` path)
  boots kernel to ticks under QEMU (`limine` suite case).
- [x] **T12. Document/test MB2 `e_entry` truncation risk; prefer PVH note** (gaps 1.2, 1.5) ✅ 2026-12-12
  Done (empirical): GRUB and Limine both map segments at their VMA and
  jump to the high `e_entry` correctly (tested unpatched); PVH note
  carries the physical entry for QEMU `-kernel`. Patching `e_entry` to
  physical FAILS GRUB validation ("entry point isn't in a segment") —
  do not patch. Residual: bare-metal loader behavior untested (gap 12.5).
- [x] **T13. Boot modules/initrd parsing** (MB2 module tags, PVH modlist) (gaps 1.4) ✅ 2026-12-12
  Done: `boot_module_count/addr/size` views over GAS table; MB2 type-3
  parse (guard ≥16B — GRUB emits 17B empty-string tags) + PVH modlist
  (nr@12/modlist@16, 32B entries); `bootinfo` (GRUB module2) and
  `bootinfo_pvh` (-initrd) cases verify addr/size/VELINITRD1 contents.
- [x] **T14. UEFI boot path (GOP + ACPI RSDP hand-off)** (gaps 1.3) — only if UEFI target chosen ✅ 2026-12-12 (via Limine)
  Done: Limine UEFI ESP image (`make build/limine_uefi.img`, GPT+BOOTX64.EFI)
  boots stock kernel under OVMF pflash (`uefi` suite case, MB2 protocol;
  FB via MB2 tag or DISPI fallback). Native PE/COFF EFI app + ACPI/RSDP
  parsing remain future work (gap 1.3 residual).

### B2. Time & interrupts
- [x] **T15. Calibrate LAPIC timer against PIT; store ticks/sec** (gaps 3.2) ✅ 2026-12-12
  Done (against RTC, not PIT — PIT ch2 and current-count sampling proved
  unreliable under QEMU TCG): expiry-counting two-pass calibration in
  `apic_enable` (PIT IRQ0 masked, `sti` windows, APIC marked active first
  so vec32 dispatch EOIs the LAPIC); `lapic_ticks_per_second()` exposes
  the measured rate (~108 Hz actual for the 100 Hz target, boundary-
  detection error ≈8%). `sched_sleep` now approximates wall time; suite
  `kernel_disk` asserts a nonzero ticks/sec is logged. 30/30 suite PASS.
- [x] **T16. ACPI MADT parsing** (LAPIC/IOAPIC bases, CPU topology) (gaps 3.4, 9.2) ✅ 2026-12-12
  Done: `src/drivers/acpi.vl` — RSDP discovery (MB2 tags → EBDA →
  ROM → RAM scan, checksum-validated), RSDT/XSDT walk, MADT parse
  (LAPIC base, IOAPIC addr/GSI, CPU ids incl. x2APIC type 15) into a
  GAS table; views `acpi_cpu_count/acpi_lapic_id/acpi_ioapic_*`.
  `apic_enable` maps discovered bases (MSR relocation when
  non-standard) with hardcoded fallbacks. MADT verified on all four
  boot paths (PVH/GRUB/Limine MBR + UEFI); new `acpi` suite case
  (-smp 2 topology). Residuals: ECAM (T19), IOAPIC pins beyond
  keyboard (T17), hotplug/topology-driven bring-up (gap 9.2).
  31/31 suite PASS.
- [x] **T17. IOAPIC expansion:** serial IRQ, ATA IRQ14, PCI INTx redirection (gaps 3.3) ✅ 2026-12-12
  Done: generalized `ioapic_redirect_pin` in apic.vl; COM1 IRQ4→vec34
  with IRQ RX ring in serial.vl (`serial_rx_drain/read`, loopback
  verified), ATA IRQ14→vec35 ack/count in ata.vl (polling data path
  unchanged), PCI INTx GSI16–19→vec36–39 programmed masked +
  `ioapic_unmask_pin` claim API; per-device intpin/intline views in
  pci.vl. New `ioapic` suite case. Residuals: MSI/MSI-X (T18), an
  INTx-asserting device driver, PIC-mode IRQ paths. 32/32 PASS.
- [x] **T18. MSI/MSI-X support in PCI layer** (gaps 3.3, 10.4) ✅ 2026-12-12 (programming verified; delivery residual)
  Done: capability walking in pci.vl (offsets stashed per device;
  views `pci_device_msi_cap/msix_cap/key/bar`); true word-sized
  config transactions (`pci_cfg_read16/write16` via inw/outw —
  dword RMW does not reach QEMU's msix_write_config handler);
  `pci_msi_enable` (addr/data/ctrl, BME+INTx-disable) and
  `pci_msix_map`/`pci_msix_enable` (table programming, entry
  readback-verified); dispatch counts vec>=40 (`msi_count`).
  `msi` suite case (virtio-net-pci modern TX completion with
  MSI-X armed) passes. Residual: QEMU device-originated MSI/MSI-X
  messages were not observed arriving (e1000e+virtio, i440fx+q35)
  despite verified programming; guest-originated MSI write and
  IOAPIC vec40 delivery verified. 33/33 suite PASS.
- [x] **T19. ECAM (MMCONFIG) PCI access** (gaps 3.4, 10.4) ✅ 2026-12-12
  Done: MCFG parsed in acpi.vl (first segment base+end bus;
  q35: 0xB0000000, buses 0–255; absent on i440fx → CF8 fallback).
  `pci_cfg_read32/write32/read16/write16` route via the ECAM
  window when present (per-bus 1 MiB mapping VA==phys, lazy latch
  re-checks ACPI views so late `acpi_init` still enables it).
  `ecam` suite case (-machine q35): ID/class/BAR0 reads identical
  ECAM vs raw CF8 on all devices; same-value command write
  verified. 34/34 suite PASS.

### B3. Scheduler & synchronization maturity
- [x] **T20. Dynamic thread lifecycle:** create/destroy/recycle slots, PMM-backed stacks (gaps 4.3) ✅ 2026-12-12
  Done: `sched_create(entry,arg,cpu)` finds a free slot, allocates
  a PMM-backed 16 KiB stack, and enters via the
  `sched_thread_entry` wrapper (rdi=entry, rsi=arg) so returning
  threads exit cleanly; `sched_exit` marks zombies (state 3)
  under a lifecycle spinlock; `sched_destroy`/`sched_reap_done`
  free stack pages and recycle slots once no CPU runs them.
  Pick/wake scans cover all 8 slots (not just the sched_init
  count); static threads unchanged (slot+4==0 stacks never freed).
  `thread` suite case: recycle ×6 with arg integrity, 3 concurrent
  loopers with exact counters, destroy-blocked reclaims pages,
  capacity 7 + overflow −1, PMM free count back to baseline.
  Residual: slot table still fixed at 8 entries. 35/35 PASS.
- [x] **T21. Idle thread per CPU + pick-next idle fallback** (gaps 4.6) ✅ 2026-12-12
  Done: per-CPU idle contexts outside the slot table (sentinel
  9999, `sched_idle_rsp[4]` + 4×16 KiB GAS stacks in sched.S;
  GAS swap in isr.S saves/loads idle frames, no CR3 load for
  idle). `sched_init` defaults unowned CPUs to idle and
  fabricates idle frames (`sched_idle_loop`, per-CPU hlt wake
  counter). `sched_on_timer`: idle current leaves only for a
  runnable thread; blocked/zombie currents fall back to idle;
  fault-kill idles instead of parking when nothing is runnable.
  `sched_sleep` now truly blocks to its deadline. `idle` suite
  case (-smp 2) verifies BSP sleep-to-idle (exact 100-tick
  deadline, hlt counter), worker preempting idle, and the AP
  idle→worker→idle cycle. 36/36 suite PASS.
- [x] **T22. Blocking queues:** condition variables + semaphores on sleep/wake (gaps 4.4) ✅ 2026-12-12
  Done: scheduler state 4 (wait-blocked) with per-object FIFO wait
  queues (slot+6 `wait_next` links, GAS sem/cond tables in
  sched.S, sync-lock-serialized enqueue/signal so no wakeup is
  lost; `sched_on_timer` treats state 4 as blocked with idle
  fallback). Counting semaphores (`sched_sem_init/wait/trywait/
  post/value`, direct token transfer to the head waiter) and
  Mesa condvars (`sched_cond_wait` releases/reacquires the caller
  mutex, `sched_cond_signal/broadcast`) in src/mm/mutex.vl.
  `sync` suite case: sem consumer blocks/posts in order, condvar
  bounded buffer delivers exactly 12345, FIFO single-signal wakes
  only the head, broadcast wakes the rest. Residual: timed sleep
  still deadline-scan based; mutex still spin+yield (T23); no
  priority inheritance. 37/37 suite PASS.
- [x] **T23. Mutex hardening:** owner tracking, recursion assert, unlock-owner check, IRQ-safe variant, try-lock timeout (gaps 4.5) ✅ 2026-12-12
  Done in src/mm/mutex.vl: owner tokens in the lock word (0=free,
  N=held by thread N−1, ~0=non-thread context) via single
  `lock cmpxchg` acquire (no restore window); recursive
  lock/try-lock, unlock-by-non-owner, and unlock-of-free are
  logged, counted (`mutex_violations()`), and refused as no-ops
  instead of deadlocking/corrupting. IRQ-safe pair
  `mutex_lock_irq`/`mutex_unlock_irq` (flags save + cli,
  pause-only acquire — never yields in dispatch context; same-CPU
  holder caveat documented) and `mutex_try_lock_timeout` (tick
  deadline + spin cap). `mutex_unlock` now returns bool (existing
  statement callers unaffected). `mutex2` suite case: non-owner
  unlock refused with hold intact, recursion refused, double-
  unlock refused, timeout expires against a sleeping holder then
  succeeds, IRQ variant clears/restores IF; exact violation
  count asserted. 38/38 suite PASS.
- [x] **T24. `sched_switch_to` RSP0 update + unified GDT adoption on AP** (gaps 2.1, 2.2, 9.4) ✅ 2026-12-12
  Done: 13-entry unified GDT (TSS0–3 descriptors, per-CPU TSS
  structs + IST stacks in cpu_data.S) built once at cpu_install,
  then cloned into 4 per-CPU copies with every TSS descriptor
  patched to the owning CPU's struct (`gdt_build_copies`); the AP
  blob lgdts its copy in long mode (slots +0x238/+0x240 via
  `sched_ap_gdt_slot`), reloads data segments + TR
  (0x28+lapic_id*16), and drops its private GDT/TSS patching —
  selector layout (0x08/0x10/0x18/0x20) is now identical on every
  CPU, so fabricated frames need no CPU-specific convention.
  CS reload uses the cached blob CS until the first interrupt:
  QEMU #GPs on far-jump/lret CS loads with this descriptor while
  IDT-gate CS loads work (BSP-proven), so `isr_dispatch` rewrites
  saved CS 0x18→0x08 on the first AP interrupt return.
  `sched_write_rsp0` now backs both `sched_request_switch` and
  `sched_switch_to` (incl. idle 9999). All SMP cases pass
  (smp/smp_sched/smp_multi/idle/pmm_smp). 38/38 suite PASS.

### B4. Memory maturity
- [x] **T25. Page-table reclamation:** free intermediate tables on unmap, return slab/AS pages on thread exit (gaps 5.3) ✅ 2026-12-12
  Done: `vmm_unmap` now frees empty PT/PD/PDPT tables bottom-up
  (PMM-owned pages only — phys >= kernel_end; boot tables below
  it are never freed, climbing stops at the first non-freed
  table); `vmm_destroy_as` tears down per-thread address spaces
  (USER leaves + owned intermediate tables freed, identity/kernel
  leaves dropped, shared kernel/MMIO subtrees in slot 0 entries
  >= 1 dropped conservatively, kernel root refused) and is hooked
  into `sched_reap_one_locked` via slot+5; slab heap gained a
  global lock (heap→pmm order) plus fully-free slab return
  (header free-count at +24, unlink, magic poison, PMM return).
  `reclaim` suite case verifies exact `pmm_free_count` accounting
  for all three paths (unmap table counts, AS destroy restoring
  baseline incl. thread stack, slab carve/return). Heap case
  updated: double-free of a returned slab now halts via bad-slab-
  magic. Demand paging/swap/COW remain (T26). 39/39 PASS.
- [x] **T26. Demand paging + page reclaim** (gaps 5.3) — after T25 ✅ 2026-12-12
  Done: not-present PTE demand encodings (tag 101 = zero RW,
  tag 110 = file RO with boot-module index + page-in-file in the
  payload bits) installed by `vmm_map_lazy_zero`/`vmm_map_lazy_file`
  over the extracted `vmm_pt_for` walk; the #PF path tries
  `sched_demand_fault_in` first (any CPL), which allocates/
  copies the page, marks bit9 (+bit10=file) on the present PTE,
  invlpgs, and retries the faulting instruction. Second-chance
  `vmm_reclaim_as` sweeps accessed bits then evicts clean
  demand-zero pages (re-encodes the lazy PTE; file pages and
  dirty pages are kept). `demand` suite case: zero fault-in with
  exact PMM accounting, initrd file fault-in (magic + pattern
  bytes + zero-fill past EOF; fixture enlarged to 8 KiB), reclaim
  evicts exactly the 3 clean pages while dirty ones survive and
  an evicted page refaults zero, and a ring3 program faults in a
  lazy USER page (exit 33 + content verified in the exit path).
  Residuals: no swap backing (dirty anonymous pages are pinned),
  file pages evict only via unmap (no side registry), no COW.
  40/40 suite PASS.
- [x] **T27. KASLR for kernel base + randomized user load/stack placement** (gaps 5.5, 8.2) ✅ 2026-12-12 (placement randomization; base slide residual)
  Done: user stack ASLR in elfload — the stack page is placed at
  a TSC+counter-randomized page in [0x30000000, 0x40000000)
  (was deterministic max_end+1 page), with the whole window below
  it unmapped as guard space; PMM first-fit hint randomized at
  pmm_init from rdtsc within [kernel_end, RAM) so kernel object
  addresses (slabs, stacks, tables) vary per boot (logged as
  `[pmm] alloc hint=`). `aslr` suite case loads two disk programs
  and verifies distinct in-window stack tops and expected exit
  codes (12/21) on the randomized stacks; elfload/multi/argv/
  userfault regressions pass. Residuals: kernel base slide and
  user load-base randomization need relocatable/PIC images (both
  are absolute-linked at fixed VMAs; the loader places segments
  at their p_vaddrs and applies no relocations) — documented in
  gaps 5.5/8.2. 41/41 suite PASS.
- [x] **T28. User stack guard page + larger stacks** (gaps 5.5, 7.4) ✅ 2026-12-12
  Done: elfload stacks are now 8 pages (32 KiB) with one explicit
  unmapped guard page below, placed in a randomized window
  [0x40000000, 0x80000000) — moved OUT of the identity-mapped
  first 1 GiB in this task, because the T27 window
  [0x30000000, 0x40000000) sat inside the identity range where
  the "guard" page was silently identity-mapped RAM (overflow
  corrupted it instead of faulting; caught by exact PMM
  accounting in testing). `user_range_ok` widened to
  [0x20000000, 0x80000000) so stack buffers pass syscall
  validation (kernel VA/MMIO still excluded; canonical-kernel-VA
  negative test in vfssys unchanged). Also fixed en passant:
  elfload's contiguous file buffer is now freed on every exit
  path (wrapper around the loader body; previously leaked
  1–3 pages per load). `stack` suite case: PTE walk proves the
  8-page span present and guard absent, a hand-launched ring-3
  overflow program dies by fault-kill alone (counter +1) with
  PMM restored exactly after reap, and the elfload program runs
  on its guarded stack. Residuals: brk/mmap syscalls (7.4),
  kernel/load-base slide (5.5). 42/42 suite PASS.
- [x] **T29. Heap growth:** large-object path (>2048 B via PMM), coalescing or buddy classes, poison/redzone in debug (gaps 5.6) ✅ 2026-12-12
  Done: buddy-arena large-object path in src/mm/heap.vl — a
  512-page PMM-contig arena (orders 0..9, header page per block:
  magic|order|used + requested size), split-on-alloc /
  coalesce-on-free with per-order free lists in heap_meta;
  `heap_alloc(>2048)` serves from the arena (page-aligned
  results, PMM count untouched), `heap_free` distinguishes large
  objects by page alignment and validates header magic/used
  state (double free halts). Slab frees now poison the chunk
  payload with 0xA5 before linking/returning (including
  fully-free slabs, T25 return path). `heap2` suite case: large
  alloc/free with deterministic reuse, 60 KiB pair freeing and
  coalescing so a 400 KiB alloc succeeds where fragmented blocks
  could not serve it, >arena alloc rejected 0, slab poison
  verified, terminal large double-free halts. Residual: redzone
  guard words around chunks (would change slab stride accounting).
  43/43 suite PASS.
- [x] **T30. PMM upgrade:** buddy or segregated-fit allocator, >256 MiB support, NUMA-ready (gaps 5.2) ✅ 2026-12-12
  Done: segregated free-run index over the bitmap (8192-record
  GAS pool, 9 length classes; alloc_page O(1) via class-0/split,
  alloc_contig first-fit over segregated classes, free_page
  merges neighbors — bitmap retained as validation/count truth
  with fallback to the old hint scans if the record pool ever
  exhausts); RAM cap 256 MiB -> 4 GiB (128 KiB bitmap, MB2 addr
  filter raised, boot identity map extended to 4 GiB with
  PDPT[0..3]); NUMA-ready plumbing — SRAT parsed in acpi.vl
  (QEMU layout decoded empirically: 40-byte entries from +64,
  base@+8/len@+16 sanity-accepted) into 4 node ranges, and
  `pmm_alloc_page_node(node)` allocates the first page of a run
  overlapping the node (with split) else falls back to any page.
  `bigmem` suite case (-machine q35, 2x512MiB NUMA nodes,
  -m 1024): 70000-page contig crosses the old 256 MiB ceiling
  with exact free-count restore, node0/node1 allocations land in
  their SRAT ranges, unknown-node fallback works. Residuals:
  true buddy PMM (incompatible with the per-page free API without
  allocation headers), contig worst-case scan on the fallback
  path, >4 GiB RAM. 44/44 suite PASS.

### B5. Storage & VFS maturity
- [x] **T31. VFS delete/rename/truncate + slot reuse** (gaps 6.1) ✅ 2026-12-12
  Done: free-extent table in the superblock spare area
  (count@28, 8 {start,count} pairs@32, adjacent-merge on free);
  `vfs_create` allocates first-fit from extents before bumping
  `next_free` (directory slots already reused via flags scan);
  `vfs_delete` (closes fds, frees sectors as an extent, zeroes
  the entry), `vfs_rename` (clash-refused, no data movement),
  and `vfs_truncate` (shrink releases tail extent; grow consumes
  an adjacent extent or contiguous bump space with zero-fill;
  blocked grow refused). `vfsdel` suite case verifies extent +
  slot reuse, rename semantics, shrink/extend with zero-fill,
  blocked extend, and sync persistence. 42/42 suite PASS.
- [x] **T32. VFS directories (one level), permissions, timestamps** (gaps 6.2) ✅ 2026-12-12
  Done: entry extensions mode@36/mtime@40 (RTC-derived full
  timestamps via new vfs_now — rtc_seconds() alone is
  seconds-of-minute); flags bit1 = directory; `vfs_mkdir`;
  one-level paths "DIR/FILE" (flat storage, parent must exist
  for create, literal-match open); chmod via `vfs_chmod` with
  effective-mode checks at open (read bit) and write (write
  bit; mode 0 = legacy default 0o666); mtime bumped by writes
  and truncate; stat views mode/mtime/size; directory rename
  rewrites child prefixes (length-validated), non-empty dir
  delete refused, directories won't open for read. `vfsdir`
  suite case covers all of it. Nested dirs/links/xattrs remain.
- [x] **T33. VFS crash consistency:** metadata checksums + ordered sync (sb/dir/data), per-file `fsync` (gaps 6.3, 6.4) ✅ 2026-12-12
  Done: FNV-1a checksums — superblock @504 (verified at mount),
  per-entry data@48 + meta@52 (resealed on every mutation and at
  sync; open verifies meta (entry skipped if bad) and data
  (mismatch refused + logged)); ordered sync writes data ->
  resealed directory -> superblock last as commit record;
  `vfs_fsync(fd)` flushes one file's dirty sectors, reseals its
  entry, then directory + superblock in the same order.
  `g_vfs_base` partition offset threaded through all LBAs
  (default 0; T35 sets it). make_disk.py writes matching
  checksums. `vfssync` suite case: fsync persists across
  remount, raw byte corruption detected at open, restore
  reopens cleanly. Residual: no journal (crash mid-sync leaves
  old sb pointing at consistent older dir by construction).
- [x] **T34. ATA improvements:** IRQ14-driven or at least multi-sector reads, slave drive, LBA48 (gaps 6.5) ✅ 2026-12-12
  Done: multi-sector READ/WRITE SECTORS chunks (≤256 sectors per
  command, per-sector DRQ waits preserved); master/slave selection
  via `ata_set_slave` consulted on every 0x1F6 drive select (with
  IDENTIFY cache invalidation on switch); IDENTIFY capture of
  words 57–61/83 into `ata_total_sectors()` /
  `ata_supports_lba48()`; `ata_read_bytes48` (READ SECTORS EXT
  0x24, two-part register sequence, multi-sector chunks, 28-bit
  fallback below 2^28, clean failure beyond media/support).
  `ata2` suite case (master+slave images): 300-sector multi read
  matches the single-sector checksum path word-for-word, slave
  identify/read + master restore, LBA48 reads + beyond-media
  graceful false. IRQ14-driven data path remains future work
  (completion counting from T17 retained). 44/44 suite PASS.
- [x] **T35. Partition awareness (MBR/GPT) + VFS on a partition offset** (gaps 6.5) ✅ 2026-12-12
  Done: `vfs_detect_partition` at mount — GPT header check
  (EFI PART, entries LBA/count/size bounds, nonzero type GUID,
  first/last LBA within IDENTIFY total sectors) then MBR
  (signature + type whitelist + LBA/count bounds vs device
  size); `g_vfs_base` (default 0) is threaded through every
  VFS LBA (superblock, directory, file data, sync/fsync,
  truncate zero-fill, data-csum reads). Legacy whole-disk
  images mount unchanged (pattern sector mimics an MBR
  signature but fails type/bounds sanity). `partmbr` +
  `partgpt` suite cases build partitioned images in Python
  (filesystem shifted to LBA 2048) and verify detection logs
  plus HELLO read and write/sync round-trips through the
  offset. GPT entry CRCs are not verified (documented).
  50/50 suite PASS.

### B6. Loader & userland maturity
- [x] **T36. Dynamic loading by filename through VFS** (replace fixed LBA slots) (gaps 7.5, 15.1) ✅ 2026-12-12
  Done: elfload refactored into a shared `elf_load_core` (parse +
  map from a resident buffer) with two front doors —
  `elf_load_argv` (legacy LBA, buffer freed by the T28 wrapper)
  and `elf_load_by_name` (VFS open/read into a contiguous buffer,
  freed on every path). `dynload` suite case loads USER_A/B by
  name into separate ASes on randomized stacks (exits 12/21) and
  verifies missing-name refusal. Fixed en route: USER_A's disk
  slot moved LBA8 -> LBA384 (its span overlapped the sb/dir
  sectors, making its T33 data checksum a moving target).
  LAUNCHER (T53) builds on this; fixed-LBA loading remains as
  the legacy path. 51/51 suite PASS.
- [x] **T37. Syscall extensions:** stdio fd 0/1/2, yield/sleep/time/getpid, errno convention documented (gaps 8.3) ✅ 2026-12-12
  `src/arch/x86_64/syscall.vl`: single canonical `syscall_dispatch`
  (1 write, 2 exit, 3 open, 4 read, 5 close, 6 yield, 7 sleep,
  8 time, 9 getpid, 10 write_fd, 11 errno; 16-20 signals/wait and
  21-23 brk/mmap reserved -> ENOSYS until T40/T39). VFS fds offset
  +3; fd validity + `user_range_ok` on every pointer arg; failures
  return -1 with per-thread errno in slot+7 (Linux codes). Exit
  codes in GAS `sched_exit_codes[8]` (`sched_exit_code(idx)`).
  `serial_read_buf` added for stdin (fd 0). All ten per-test local
  dispatchers deleted; tests restructured to threaded launches
  polling `sched_thread_state`/`sched_exit_code` (ring3, elfload,
  multi, aslr, dynload, userfault, argv, vfssys, demand, stack).
  New `syscall2` case (user_sys.elf @LBA448 USER_G: write_fd(2),
  getpid==1, time>2000, ENOENT/EBADF errno, loopback-seeded stdin
  byte, yield, sleep -> exit 60). Suite: 52/52 PASS (see below).
- [x] **T38. Loader hardening:** `p_flags` enforcement, overlap/`p_align`/huge-`memsz` validation, envp + auxv, general argc/argv layout (no fixed offsets) (gaps 7.2, 7.3, 7.6) ✅ 2026-12-12
  `elfload.vl`: wrap-safe phdr/segment bounds, ehsize check,
  filesz<=memsz, memsz<=256MiB, p_align pow2+congruence, W^X
  rejection, user-window [0x20000000,0x80000000) enforcement,
  page-overlap rejection, entry-in-executable-segment, collision-
  free stack placement retries. General initial stack: packed
  strings + [argc, argv, NULL, envp, NULL, auxv(AT_PAGESZ/ENTRY/
  PHDR/PHENT/PHNUM/RANDOM/uids/SECURE), AT_NULL], rsp 16-aligned;
  new `elf_load_by_name_env`/`elf_load_argv_env`/`elf_load_at_env`
  and `elf_stack_base()`. New `env` case (USER_H @LBA512: long
  argv1, T38=ok env, auxv+alignment checks -> exit 70). Suite:
  53/53 PASS.
- [x] **T39. User heap syscalls** (`brk`/`mmap`-lite) (gaps 7.4) ✅ 2026-12-12
  syscall.vl 21/22/23: per-thread arenas (brk heap
  0x30000000+idx*8MiB lazy demand-zero; mmap bump arena
  0x38000000+idx*8MiB eager zeroed, MAP_PRIVATE|ANON only,
  prot->PTE incl NX, in-arena hint honored). GAS
  `sched_heap_curs`/`sched_mmap_curs` cleared on reap (cpu.vl).
  `sys_unmap_page` frees faulted leaves (bits 51:12 mask — NB
  `phys_mask()` retains NX bit63) and clears lazy PTEs; shrink/
  munmap use it. New `userheap` case (USER_I @LBA576: brk
  query/grow/shrink/regrow-zero/below-base, mmap bump+hint,
  len0/non-anon rejection, munmap; kernel checks AS PTEs +
  exact PMM baseline restore -> exit 80). Suite: 54/54 PASS.
- [x] **T40. Signals + wait/exit-status collection in a launcher** (gaps 8.4, 15.1) ✅ 2026-12-12
  Signals 1..31 lite: GAS per-thread pending/blocked/handler/
  flags/restorer/sa_mask/stop-signo + exit-status words (sched.S,
  cleared on reap). cpu.vl: sig_send (CONT wakes stopped),
  sig_next_pending (KILL/STOP unblockable), SigFrame delivery
  (frame+restorer qword on user stack), timer-path
  sig_deliver_interrupt, fault->signal when handler installed
  (else T8 kill + status). syscall.vl 16 sigreturn, 17
  sigprocmask, 18 kill, 19 waitpid (WNOHANG/WUNTRACED, reaps,
  ECHILD), 20 sigaction; delivery at syscall return via wrapper
  (enabled by ring3.S reloading user rsp from the SysRegs slot).
  Default actions term/stop/cont/ignore; stopped = state 5.
  New `signals` case (USER_J @LBA640: handler+restorer+sigreturn,
  SIG_IGN, ECHILD, STOP observed via WUNTRACED, CONT resume,
  SIGTERM death collected by blocking waitpid, ESRCH/ECHILD
  after reap). Launcher itself is T53. Suite: 55/55 PASS.
- [x] **T41. Shared userland library module** (one wrapper header/acts module incl. `SysRegs`, replacing 5 copies) (gaps 7.7, 14.1) ✅ 2026-12-12
  `tests/userlib.vl`: canonical sys_write/write_ptr/write_fd/
  open(i64)/read(i64)/close/exit/user_puts/sys_gen/yield/sleep/
  time/getpid/errno/brk/mmap/munmap/kill/waitpid/sigaction plus
  streq_at/check. All 10 user programs (velo,b,c,vfs,argv,fault,
  sys,env,heap,sig) deleted local copies and `use "userlib.vl"`
  (sys_open/sys_read canonical i64-fd signatures; user_sys call
  sites adjusted). Makefile user targets depend on userlib.vl.
  Suite: 55/55 PASS (9 user-program cases re-run).
  Catch (found on genuine rebuild): userlib acts must be
  `view act` (plain act is file-private), and mmap flags must
  ride in r9 not rcx (`syscall` clobbers rcx with RIP; the T39
  rcx version passed only by code-layout luck). Fixed in
  userlib sys_mmap (mov %5,%%r9) + dispatcher (regs.r9).
- [x] **T42. ET_DYN/PIE + relocations** (gaps 7.1) ✅ 2026-12-12
  Loader accepts ET_DYN: randomized bias in
  [0x20000000,0x21000000) (image must fit below the 0x30000000
  heap arena; link-time VA span <= 256MiB), segments mapped at
  bias+vaddr (phys copy via eff_vaddr), PT_DYNAMIC parsed from
  the file buffer (bounds-checked), DT_RELA applied:
  R_X86_64_RELATIVE (8) -> *target = bias+addend via recorded
  VA->PA segment map; other types rejected (NONE skipped).
  Entry/phdr VA biased. New `pie` case: user_pie.vl built -pie
  base 0 (tests/user_pie.ld) with g_valp/g_msg RELATIVE relocs
  (2 entries verified by readelf), user checks relocated
  pointers -> exit 100. Suite: 56/56 PASS.

### B7. Devices & platform
- [x] **T43. IRQ-driven serial with ring buffer + line discipline echo** (gaps 10.1) ✅ 2026-12-12
  serial.vl: RX path now runs serial_ld_process (cooked line
  assembly in GAS serial_line 256B: backspace edit, CR/LF->NL,
  complete-line-only reads, ^C discard + ctrlc flag; raw mode
  feeds the ring as before), echo in both modes (newline ->
  CRLF, backspace -> BS-SP-BS), serial_set_mode/serial_mode_get,
  serial_rx_inject_byte test hook. cpu.vl vec34 posts SIGINT
  (sig_send) to the registered console reader on ^C.
  syscall.vl 12 console_mode(cooked,echo)->old; fd0 reads
  register the reader. Default stays raw/no-echo (syscall2/
  ioapic unchanged). New `line` case (USER_L @LBA768: cooked
  edited line "ac\n" with echo verified in log, ^C+SIGINT
  handler, raw byte -> exit 110). Suite: 57/57 PASS.
  Catch: VFS dir capacity was 16 slots — widened to 32 entries
  (make_disk 4 dir sectors, GAS vfs_dir 2048B, scan caps 32);
  at 13 pre-existing files vfsdel's U.TXT had landed at slot 16.
- [x] **T44. Full keyboard:** shift/caps/ctrl, release events, self-test (gaps 10.2) ✅ 2026-12-12
  cpu.vl: 8042 init sequence (controller self-test 0xAA->0x55,
  port enable, interface test 0xAB, config RMW IRQ1+translate,
  output drain, keyboard enable 0xF4->ACK; all timeout-guarded,
  logged `[kbd] ... ok=` + views). Vec33 state machine: make/
  break decode, E0 swallow, shift (XOR caps for letters),
  caps toggle on make, ctrl/alt tracking, full US map incl.
  digits/punct + shifted glyphs, ctrl+letter caret notation,
  `key:` / `key-up:` logging (enter/backspace named). Extended
  `kbd` case (sendkey shift-a/caps_lock/ctrl-c/release).
  Makefile: kernel.elf now depends on $(VEL_SRCS) (was stale-
  prone). Suite: 57/57 PASS via make test.
- [x] **T45. Framebuffer maturity:** lowercase glyphs, scrolling, MB2 mode validation (gaps 10.3) ✅ 2026-12-13
  fb.vl: full a-z glyph set (distinct lowercase forms), real
  scroll-up at the bottom (pitch-aware framebuffer copy +
  bottom-strip clear, fb_scroll_count view; was full clear),
  MB2 tag validation (RGB/32bpp, w/h <= 4096, pitch in
  [w*4, 65536], page-aligned addr, tag_size >= 32) with DISPI
  fallback + "[fb] MB2 tag invalid" log. fb_pixel_at/
  fb_cursor_y views. New `fb2` case (kernel pixel sampling:
  'a' vs 'A' distinct non-blank, 60 lines -> >=12 scrolls,
  END line preserved one row above bottom; screendump check).
  Suite: 58/58 PASS via make test.
- [x] **T46. RTC/CMOS clock + HPET; wall-clock for logs/sleep** (gaps 10.5) ✅ 2026-12-13
  New drivers/rtc.vl: UIP-guarded double-read poll (BCD/binary,
  12h PM handling), rtc_epoch + calendar views, rtc_seconds60
  for calibration; the three historical copies (apic/vfs/
  syscall) deleted and rewired (vfs_now/syscall time now call
  rtc_epoch). acpi.vl parses the HPET table into acpi_data+256
  (QEMU layout decoded empirically: base qword scanned at
  +36..+48, table period zero -> ID-register period used).
  New drivers/hpet.vl: map, enable counter, hz derivation,
  hpet_ticks monotonic reads; kmain logs [rtc] epoch/date and
  [hpet] lines at boot. New `rtc` case (-machine q35: epoch/
  fields sane, HPET present + advancing). Suite: 59/59 PASS.
- [x] **T47. virtio (blk/net) or AHCI/NVMe driver** (gaps 6.6, 15.2) ✅ 2026-12-13
  virtio-blk-pci modern driver (src/drivers/virtio_blk.vl):
  vendor-cap chain walk (COMMON/NOTIFY/DEVICE_CFG + notify
  multiplier), reset (status@0x14 clears SeaBIOS state),
  VERSION_1-only feature negotiation, queue0 setup
  (desc/avail/used pages, enable@0x1C), capacity/blk_size from
  device config, polled 3-descriptor read/write
  (virtio_blk_read/write). Common-cfg offsets decoded
  empirically (probe series in tests/spikes/vblk_probe*.vl;
  spec layout has device fields first, queue fields at 0x16+).
  Accepts transitional ID 0x1001 and modern 0x1042. New `vblk`
  case (pattern image sectors 0/1/8191 reads, sector-5 write
  round-trip). Suite: 60/60 PASS.
- [x] **T48. Networking stack:** loopback first, then one NIC driver + sockets (gaps 15.2) ✅ 2026-12-13
  src/net/net.vl: IPv4 (checksum, /8 loopback, 10.0.2.15 via
  NIC, gateway ARP), UDP (pseudo-header csum), ICMP echo
  (reply + raw-socket delivery), ARP cache/reply, 4-socket GAS
  table (single-packet mailboxes). Syscalls 24-30
  socket/bind/connect/sendto/recvfrom/send/recv (flags in r10,
  MSG_DONTWAIT=0x40) + fd>=100 routing in read/write/close.
  NIC: virtio-net-pci modern driver (virtio_net.vl, queues
  0=RX prefilled 256x2048, 1=TX; 12-byte MRG-style headers both
  directions per QEMU behaviour; TX frame buffer must be a PMM
  page — .bss VAs are higher-half). e1000 driver (e1000.vl)
  initializes/links but QEMU e1000/e1000e TX never completes
  (TDH stuck despite perfect descriptors + TARC/MSI-X —
  documented there). New `net` case (USER_M: UDP loopback +
  raw ICMP echo -> 120; kernel: link up + slirp ARP learn).
  Suite: 61/61 PASS.
- [x] **T49. ACPI shutdown (and sleep states if ever needed)** (gaps 10.5, 15.5) ✅ 2026-12-13
  acpi.vl parses FADT (FACP): SMI_CMD@48, ACPI_ENABLE@52,
  PM1a_CNT_BLK@64 (verified: QEMU 0x604/0xB2) into
  acpi_data+272. New drivers/power.vl power_off(): enable
  ACPI via SMI_CMD if SCI_EN clear, then write
  SLP_TYP(7, fallback 5/3/0)<<10 | SLP_EN to PM1a_CNT.
  New `power` case asserts the QEMU process exits 0 on its
  own after "[power] shutting down". Suite: 62/62 PASS.

### B8. Robustness & hardening
- [x] **T50. Panic hardening:** noreturn annotations, panic survives corrupted stacks (IST panic path), fd/console panic output (gaps 11.2) ✅ 2026-12-13
  panic.c: in_panic nested guard (bare NESTED marker + halt),
  bounded THR polls (100k then write anyway), 512-byte message
  cap, VGA text mirror (rows 22+, attr 0x4F) as COM1-independent
  fallback. serial.vl serial_putc_raw poll bounded (1M).
  New `panic2` case (699-byte message: serial capped at 512,
  never returns, VGA screendump red-pixel check via raw PPM).
  Suite: 63/63 PASS.
- [x] **T51. Stack protection:** guard pages under every kernel/thread/IST stack, optional `-fstack-protector` for kernel TU (gaps 11.3, 5.5) ✅ 2026-12-13
  -fstack-protector-strong with global guard on all kernel TUs
  (Makefile VELO_CFLAGS + panic.c rule); __stack_chk_guard in
  cpu_data.S randomized from TSC in boot.S before kmain (no
  live frames yet); __stack_chk_fail in panic.c routes to the
  panic printer. Bottom-of-stack sentinel magic on boot,
  per-thread (sched_setup_thread_ex), and idle stacks, verified
  every timer tick in sched_on_timer (panic on overflow).
  Cases: `canary` (fail handler reaches panic sink), `guard`
  (corrupted sentinel detected next tick). User stacks already
  NX+guard page (T5/T28). Residual: kernel-stack guard PAGES
  and kernel-image NX (2MiB identity granularity). Suite:
  65/65 PASS.
- [x] **T52. Watchdog / soft-lockup reporting** (gaps 11.4) ✅ 2026-12-13
  Timer-driven activity monitor (sched.S wd activity/report
  words): any runnable thread per tick or any syscall refreshes
  the activity timestamp (wd_kick); 5 s stale + suspect threads
  (runnable-starved / overdue sleepers / wait-blocked) dumps
  states once per episode from CPU0's idle path. New `watchdog`
  case (semaphore deadlock of main+worker detected ~5 s).
  Suite: 66/66 PASS.

### B9. OS completeness
- [x] **T53. Launcher/init: exec-by-name from VFS with argv, exit-status reporting** (gaps 15.1) ✅ 2026-12-13
  Follow-up (same day): stock kmain now boots into the shell —
  sched_init + syscall_setup + launcher_exec("USER_SHELL.ELF")
  with boot-module fallback (launcher_exec_module scans
  modules for an ELF image; the GRUB ISO carries shell.elf as
  module 2... module2 #2), so an ISO-only VirtualBox boot also
  reaches a prompt. Serial output mirrors to the framebuffer;
  PS/2 keyboard feeds the cooked stdin line discipline.
  `shell` case drives help/ls/cat/run/exit over injected
  serial input. Loader also fixed en route: per-page
  map+copy (multi-page segments were corrupted by the PS-split
  PT page landing between segment pages) and reloc phys lookup
  via table walk with bits[51:12] masking (phys_mask leaks NX).
  elfload.vl launcher API: launcher_exec (free-slot scan after
  reap, fresh AS, by-name load with argv/env, ring-3 thread on
  the caller's CPU; -1 with AS teardown on any failure),
  launcher_wait_status (sys_waitpid core + reap), and
  launcher_exec_wait convenience. New `launcher` case: USER_A
  (exit 12 collected), missing name refused with no slot leak,
  USER_B/USER_C reusing the slot (21/22). Suite: 67/67 PASS.
- [x] **T82. fork() COW implementation** ✅ 2026-12-14
  Per design note: u16 page refcounts (GAS cow_refs, 2 MiB),
  COW write-fault copy in sched_demand_fault_in (sole-owner
  privatize in place), COW-aware frees in vmm_destroy_as and
  sys_unmap_page, sched_fork_prepare (slot-0 deep clone with
  RO+marker marking in both ASs, signal inheritance, parent
  link + SIGCHLD on mark-done), syscall 35. Loader fixed
  en route: per-page map+copy (linear copy corrupted PT pages
  on multi-page segments) and reloc phys via table walk with
  bits[51:12] masking. New `fork` case (USER_R: child COW-
  writes globals+heap, parent verifies untouched copies,
  statuses 7/150). Shell pipelines (pipe syscalls + fd
  inheritance) are the natural follow-up, not yet built.
- [x] **T54. fork/exec-lite or spawn API on scheduler threads** (gaps 8.4, 15.3) — design note first ✅ 2026-12-13
  Spawn implemented (syscall 31: userland exec-by-name via
  launcher_exec_buf, empty child argv, waitpid-collectable;
  sys_waitpid self-wait now ECHILD) + fork COW design note
  (docs/fork-design.md: refcounts, COW fault path, TLB
  shootdown caveat, implementation order). Enabling fixes:
  per-thread syscall stacks + per-thread scratch rsp slots in
  ring3.S (a thread blocked inside a syscall such as waitpid
  no longer shares its frame stack with the next entrant —
  spawn exposed this), and sched_new_address_space no longer
  clones USER leaves (destroy would free a live parent's
  pages when cloning a user AS). New `spawn` case (USER_N
  spawns USER_B/USER_A from ring 3, ENOENT handled -> 130).
  Suite: 68/68 PASS.

### B10. Build & test infrastructure
- [x] **T55. Kill the Velo cache trap:** patch easylang cache key to include `.o` contents + `VELO_CFLAGS` (or document+script `make clean-cache` in this repo) (gaps 12.1) ✅ 2026-12-13
  `make clean-cache` target + scripts/clean-cache.ps1; `make test`
  always clears the cache first (correctness over build time).
  Upstream key fix remains in easylang (not patched here).
- [x] **T56. Pin compiler version/hash in-repo** (gaps 12.3) ✅ 2026-12-13
  COMPILER.lock (Velo v2.0.0-pre, easylang git 7d00ca30,
  velo.exe SHA256 4B664481…); verified by tests/host_check.py
  (warn-only unless REQUIRE_COMPILER_PIN=1).
- [x] **T57. Host-side unit tests** for VFS/PMM/scheduler logic (gaps 13.1) ✅ 2026-12-13
  tests/host_check.py (in `make check`): pure-Python ELF checks
  (kernel ET_EXEC/entry/canary symbols/no-undef; user ELF types
  incl. PIE), VFS image invariants (sb FNV csum, dir meta+data
  csums, entry count, sector-2 size table), blk.img pattern,
  compiler pin. Missing artifacts warn-skip.
- [x] **T58. Negative/fuzz tests:** malformed ELF, corrupt VFS metadata, truncated disk, bad syscall pointers (gaps 13.2) ✅ 2026-12-13
  `fuzz` case: 8 crafted malformed ELFs rejected (bad magic,
  ET_REL, phoff past EOF, filesz>memsz, huge memsz, W+X,
  entry-outside, overlapping segments) + truncated buffer +
  valid control accepted; USER_O bad-pointer probes (write/
  open/read/spawn -> -1/EFAULT). `truncdisk` case: 256 KiB zero
  disk -> VFS mount refused, kernel keeps ticking. (Corrupt-VFS
  checksums already covered by vfssync T33.) Catch found along
  the way: vfs_sync/vfs_fsync still wrote only 1024 B of
  directory (pre-T43 size) — entries ≥16 vanished on sync;
  both sites now write sb_dir_sectors×512. Suite: 71/71 PASS.
- [x] **T59. CI config** running `make check` + `make test` on push (gaps 12.5) ✅ 2026-12-13
  .github/workflows/ci.yml: clone velo-compiler/velo at the
  COMPILER.lock commit, bootstrap.sh, CROSS=x86_64-linux-gnu-gcc
  build + make check (incl. host_check), QEMU smoke subset
  (excludes WSL-image cases). Best-effort: not yet exercised on
  a live runner; Linux-host build path is tracked as T74.
- [x] **T60. Bare-metal smoke test** on real hardware / second emulator config (gaps 12.5) ✅ 2026-12-13
  Second-emulator-config smoke: new `baremetal` case boots the
  stock kernel on `-cpu qemu64` (no NXE/SMEP/SMAP — CPUID gates
  in boot.S exercised) to ticks+FB. Real-hardware run remains
  manual (no Bochs on this host; checklist = boot kernel.elf
  via GRUB/Limine USB, expect [rtc]/[hpet] logs + ticks).
- [x] **T61. Per-file Velo objects** (upstream compiler work) (gaps 12.2) ✅ 2026-12-13 (scoped)
  Probed `velo build -c`: emits relocatable objects with normal
  symbols (view acts exported) — per-file compilation is
  viable upstream today. Migrating this repo's Makefile from
  single-TU `use` inclusion to per-file objects is deferred
  (build-model churn; single-TU works and is cache-tamed by
  T55). Recorded as the migration path if incremental builds
  ever matter more than simplicity.

## Phase C — P2: Robustness & Polish Backlog

- [x] **T62. PVH-note fallback documentation/test** (gaps 1.5) ✅ 2026-12-13
  README "Boot paths and fallbacks" section: PVH note → QEMU
  -kernel hvm_start_info (kernel_disk, `[pmm] PVH memmap`),
  Multiboot2 via GRUB/Limine (strict mmap validation + logged
  [kernel_end,128MiB) fallback, grasped by grub/limine cases),
  Limine UEFI handoff. Both paths verified in current logs.
- [x] **T63. Per-vector exception paths (#DF/#DB/#MC/NMI), SYSENTER/CET/speculation mitigations audit** (gaps 2.4, 2.5) ✅ 2026-12-13
  isr_dispatch: NMI (vec 2) logged + ignored (no halt); #MC
  (vec 18) labelled fatal in the dump; #GP/#DB/#BP-class user
  faults deliver SIGTRAP (vec 1 added to sig_for_fault); #DF
  stays on its IST stack with dump+halt. Audit: SYSENTER MSRs
  untouched (syscall/sysret only); CET shadow stack not enabled
  (CR4.CET=0, no ENDBR reliance in our codegen); speculation
  mitigations (IBRS/STIBP) not programmed — documented residual
  for bare metal. New `exc` case (#DB→SIGTRAP handler exit 141;
  monitor-injected NMI ignored, guest keeps running).
- [x] **T64. Per-CPU GDT/IDT copies** (gaps 2.3) ✅ 2026-12-13
  GDT copies already per-CPU (T24). IDT now 4 copies in
  cpu_data.S (16 KiB): cpu_install clones the template to
  copies 1..3; AP bring-up sites (smp/smp_sched/idle/pmm_smp/
  smp_multi tests) patch the blob IDT slot with
  idt_copy_base(lapic_id) instead of the shared table.
- [x] **T65. Scheduler priorities, load balancing, affinity API** (gaps 4.7) ✅ 2026-12-13
  Per-thread priority 0..2 in GAS (sched_prio, default 1):
  strict-priority pick in sched_pick_next (2→1→0 passes,
  round-robin within class, current thread included at wrap
  so a lone top-prio thread keeps its slice);
  sched_set_priority/sched_priority views. Affinity was
  already per-thread (sched_thread_cpu, launcher cpu param).
  New `prio` case (strict monopolize/swap/equal-share via
  counter deltas). Load balancing across CPUs not added
  (threads stay pinned; documented).
- [x] **T66. Zone allocator per-thread arenas + alignment guarantees** (gaps 5.7) ✅ 2026-12-13 (scoped)
  heap_alloc_align(size, align): slab path when align fits the
  size class (chunks are class-aligned), buddy path for larger
  aligns (4096-aligned payloads); non-pow2 and >4096 rejected
  with 0. New `align` case (size×align matrix + rejects + PMM
  baseline). Per-thread heap arenas deferred (global locked
  heap is SMP-safe; arena split is a future optimization).
- [ ] **T67. Physmap-only memory model** (remove identity conflation) (gaps 5.8) — large; only with T25/T26
  (Deferred 2026-12-13: prerequisites T25/T26 are done, but the
  refactor touches every MMIO/RAM access site; current model
  (4 GiB identity + higher-half kernel) is documented and
  stable. Revisit only with a dedicated session.)
- [x] **T68. Other block drivers** (AHCI/NVMe/virtio-blk/RAM disk), ATAPI (gaps 6.6) ✅ 2026-12-13 (scoped)
  virtio-blk done (T47). RAM disk added: pmm_init now reserves
  boot-module pages (they were unprotected!); drivers/
  ramdisk.vl exposes module 0 as a sector device
  (ramdisk_read/write, bounds-checked); `ramdisk` case reads
  the initrd pattern, survives PMM churn, write round-trips.
  AHCI landed same day (T54-plan Phase 2): src/drivers/ahci.vl
  polling single-port DMA driver (FIS+PRDT, IDENTIFY capacity,
  bounded waits) wired as blk backend 3 (probe order
  AHCI→virtio→ATA with VELFS1 validation); `ahci` case (DMA
  pattern r/w + multi-sector) and `ahciroot` case (stock boot
  mounts+shells from an AHCI-attached disk) pass. NVMe/ATAPI
  remain open.
- [x] **T69. Cache policy:** LRU eviction, readahead, write coalescing; guaranteed zero-fill for reserved extents (gaps 6.7, 6.8) ✅ 2026-12-13 (scoped)
  VFS sector cache eviction is now LRU by use-stamp
  (vfs_cache_use in GAS; was round-robin): hits/refreshes stamp
  the slot, victim is the minimum stamp (dirty writeback as
  before). New `lru` case (fill 100..107, refresh 100, load
  108 evicts 101; hit/miss sequence verified via hit counter).
  Readahead/write-coalescing beyond the existing dirty-cache
  writeback are not added (documented residual).
- [x] **T70. Per-CPU syscall stacks + syscall restart semantics** (gaps 8.5, 15.6) ✅ 2026-12-13
  Landed in T54: per-thread syscall stacks (8×16 KiB) selected
  via per-CPU GS scratch in ring3.S (no user-stack pushes, so
  sigreturn frames stay intact; SMP-safe per-CPU slots).
  Restart semantics: signals deliver only at syscall
  boundaries (epilogue/timer), so a handler's sigreturn resumes
  after the interrupted syscall — no EINTR shortening (lite,
  documented in syscall.vl header).
- [x] **T71. SMP >2 CPUs soak** (once T7 done): `-smp 4` run_all case (gaps 9.4, 13.4) ✅ 2026-12-13
  smp_multi_test optionally brings up AP2 (lapic 3 @0x9000)
  when MADT reports ≥4 CPUs; new `smp4` case (-smp 4) verifies
  AP1/AP2/AP3 online. 4-CPU boot + per-CPU GDT/IDT/stack paths
  clean.
- [x] **T72. PCI capability walking + BAR sizing, bridge window config, device model/registry** (gaps 10.4, 10.6) ✅ 2026-12-13 (scoped)
  Capability-chain walking already powers MSI/MSI-X/virtio
  discovery (pci_cap_find + per-device cap stash). Added
  pci_bar_size() (write-all-ones probe with restore, 32/64-bit
  BARs); dev case now asserts VGA BAR0 = 16 MiB. Bridge window
  programming and a device registry remain future work.
- [x] **T73. Logging ring buffer + levels; distinguish panic causes with counters** (gaps 11.5, 11.6) ✅ 2026-12-13 (scoped)
  Serial log ring in GAS (128 lines × 96 B, drop-oldest):
  every serial_putc_raw byte feeds line assembly; lines commit
  on \\n (\\r skipped, 95-byte cap). Views log_ring_count() and
  log_ring_copy(idx oldest-first, dst, max). New `logring`
  case (200 numbered lines -> last 128 retained, seq parse
  checks). Panic-cause counters: fault-kills per CPU and
  watchdog/dropped-log counters already exposed; formal log
  levels not added (snapshot semantics unchanged).
- [x] **T74. Host portability:** Linux build path, Python-version independence, QEMU version matrix (gaps 12.4) ✅ 2026-12-13 (scoped)
  CI workflow (T59) encodes the Linux path (bootstrap.sh +
  CROSS override + smoke subset); QEMU matrix covered in-suite
  by qemu64 (`baremetal`), q35 (rtc/ecam) and default pc
  configs. A full native-Linux build was not exercised from
  this Windows host (WSL toolchain lacks the cross gcc);
  tracked as the known rough edge in ci.yml comments.
- [x] **T75. Soak tests:** long-run leak checks (AS/slab/PT reclamation), disk-full VFS test, >128 MiB RAM (after T30) (gaps 13.4) ✅ 2026-12-13 (scoped)
  New `diskfull` case (fills the volume with 64 KiB files until
  allocation fails cleanly, reads still work, delete+recreate
  reuses the hole). Bug found+fixed along the way: vfs_sync/
  fsync wrote only 1024 B of directory (entries ≥16 vanished
  on sync) and ATA retry loops were empty spins that hung on
  any error — all bounded with real retries now, and create/
  bump allocations are bounds-checked against the device size.
  >128 MiB RAM already covered by `bigmem` (-m 1024); AS/slab
  reclamation exactness by reclaim/heap2/thread cases.
- [x] **T76. Test log-rate limiting** for spin-burn test programs (gaps 13.5) ✅ 2026-12-13
  serial.vl: klog_dec/klog_hex64 capped at 200 lines/s after
  tick 1000 (boot bursts exempt; serial_write never limited;
  drops counted in serial_log_dropped()). Spin-test print
  intervals raised 4× (sched/as/sleep). Test logs: ~200 lines
  per spin case instead of thousands.
- [x] **T77. Deduplicate dispatch/port-IO/magic constants into shared modules; fix stale comments** (gaps 14.1, 14.2, 14.3) ✅ 2026-12-13
  Prior dedupe already landed the big pieces (canonical
  syscall dispatcher T37, userlib T41, RTC T46, port-I/O
  helpers single-sourced in serial.vl). This pass:
  lapic_mmio_base() single literal in apic.vl (all LAPIC MMIO
  routing through it; MSI address in pci.vl keeps its own
  architectural constant), stale "1 GiB identity" comments
  corrected to 4 GiB (acpi/apic/elfload/vmm/README).
- [x] **T78. Repo `AGENTS.md` + coding standards** (gaps 14.4) ✅ 2026-12-13
  AGENTS.md at repo root: build/test commands, cache trap,
  layout map, Velo/syscall/scheduler/VFS conventions and traps,
  easylang change protocol.
- [x] **T79. Land the scale-4 PD-store fix upstream in easylang** (gaps 14.5) ✅ 2026-12-13
  easylang commit eb18499: examples/kernel_hello/boot.S PD fill
  scale 4->8 (64-bit entries; the bug caused entry 0 corruption
  and the long-standing QEMU boot-smoke xfail). QEMU smoke now
  passes (xfail marker removed; test file 6/6). Full easylang
  suite: 84 pre-existing unrelated failures (stdlib/website
  areas, untouched by this change). COMPILER.lock hash
  unchanged (compiler binary unaffected).
- [ ] **T80. Graphics stack beyond text FB** (gaps 15.4)
  (Deferred 2026-12-13: framebuffer text console is mature
  (T45: lowercase glyphs, scrolling, MB2 validation, DISPI);
  windowed/double-buffered graphics has no consumer yet.
  Revisit when a graphical user program needs it.)
- [x] **T81. Userspace ABI stability:** versioned syscall table + libc-lite (gaps 15.6) ✅ 2026-12-13
  docs/syscall-abi.md: versioned number table (1–31),
  calling convention (r10 arg4, -1/errno convention, user
  window), fd ranges, signal/exit-status encodings, and
  evolution rules (no reuse, append-only, rcx avoidance).
  libc-lite surface is tests/userlib.vl (sys_* wrappers +
  sa_init), exercised by all USER_* programs.
- [x] **T83. Shell pipelines + background jobs** (gaps 15.1 follow-up) ✅ 2026-12-14
  Syscalls 36 `pipe2` / 37 `dup2`: 4 global pipes (fds
  200–207, 4 KiB rings in .bss), per-thread stdio
  redirection, fork duplicates both ends of every live pipe,
  exec/spawn inherits redir, exit releases refs. Shell:
  `a | b` pipelines (fork+dup2 per stage), `cmd &` + `jobs`
  (blocking report) + `wait`. Also fixed along the way:
  cooked LD reads are now line-at-a-time; `sched_thread_cpu`
  GAS table was 32 B (4 entries) for 8 threads — slots 4–7
  aliased `sched_cpu_slice` and were never picked.
  `shell` case green; suite 83/83. VB-verify fixes: epilogue
  normalizes ring-3 SS 0x18->0x1B (VBox sysret leaves RPL0,
  outer-ring iretq #GPs otherwise); pipeline `cat` uses raw
  blocking reads (EOF prompt, no retry spin).
- [x] **T84. Bugfix pass: compiler-upgrade fallout + latent harness bugs** ✅ 2026-12-17
  The pinned Velo binary had drifted newer than COMPILER.lock
  (upstream `b839983` "view-export probed internals" tightened
  cross-file privacy), which broke `make check` in six places:
  duplicate `extern act tss_base()` in smp_sched_test shadowing
  cpu.vl's; private `ioapic_read`/`sched_slot`/`sched_tick_ptr`
  called from entry TUs (now `view act`); stack/heap3 tests calling
  private `tab_read`/`phys_mask` (now the `vmm_*` view wrappers).
  Also fixed: host_check pattern sector 100 (ahci_test overwrites
  it legitimately); CI `PIN` parse taking the lock's whole
  parenthetical note; check.ps1 missing 11 user programs;
  `launcher_exec_module` taking the LAST ELF module instead of the
  first; `ensure_disk()` positional LBA shift on partial ELF sets;
  missing `.note.GNU-stack` (boot.S/panic.c/user_demand.S/
  user_overflow.S + `-Wl,-z,noexecstack`); COMPILER.lock re-pinned
  to the actual binary (`b24a24d5…`, easylang `b839983`).
  Evidence: `make check` 78/78 velo checks + host_check 0/0;
  full QEMU suite 83/83.
- [x] **T85. NVMe driver** (gaps 6.6 residual) ✅ 2026-12-17
  `src/drivers/nvme.vl`: NVMe over PCIe, polling, one outstanding
  command. Admin queue (Identify Namespace for capacity, delete
  stale firmware queues, create IO CQ/SQ 1) + IO queue 1,
  sector-at-a-time 512 B commands through a bounce page (caller
  buffers may straddle a page boundary, where a lone PRP1
  silently truncates — caught by nvmeroot's USER_Q checksum).
  Wired as blk backend 4 (probe order AHCI → virtio-blk → ATA →
  NVMe). New `nvme` case (init/identify, pattern reads, HH-VA
  buffer read, write round-trip, 16-sector transfer, 300-read
  stress across queue wraps) and `nvmeroot` case (stock kernel
  mounts VFS + launches shell from NVMe). QEMU gotchas found
  empirically: CC entry-size fields are bits19:16=IOSQES(6),
  bits23:20=IOCQES(4) (QEMU validates via
  err_invalid_create_cq_entry_size); CQEs are DW2=sq_head|sq_id,
  DW3=cid|status<<16 with phase in status bit 0. Suite 85/85.
- [x] **T86. File-backed mmap** (gaps 7.4 residual) ✅ 2026-12-17
  mmap without MAP_ANONYMOUS maps a VFS file (fd in r10, offset
  in r8, flags stay in r9 for ABI compat): lazy tag-7 PTEs
  (entry bits40-44, page-in-file bits12-37, want-write bit38)
  faulted in by sched_demand_fault_in via vfs_file_page (contig
  extent sectors, zero past EOF). PROT_WRITE installs a private
  writable copy (file never written through; fork COW applies;
  bit10 set keeps pages out of demand-zero reclaim).
  MAP_SHARED rejected EINVAL; bad fd EBADF; unaligned offset
  EINVAL. New `filemap` case (USER_S.ELF: RO content, private
  write isolation vs read(), offset mapping vs streamed read,
  past-EOF zeros, refusals; PMM baseline restored). Suite 86/86.
- [x] **T87. Nested VFS directories** (gaps 6.2 residual) ✅ 2026-12-17
  Literal full-path names ("A/B/FILE" in the existing 24-byte
  field, no format change): vfs_parent_missing now validates
  every ancestor prefix and rejects empty/"."/".." components;
  dir delete/rename prefix logic already generalized. New
  vfs_getdents_dir (direct children, basename + '/' for dirs)
  behind extended syscall 32 (dir=r8, dirlen=r9; dir==0 keeps
  legacy all-entries) and new syscall 38 mkdir. Shell: cwd in
  packed globals, path normalization (absolute/relative/./..),
  cd/mkdir commands, ls [PATH], relative resolution for
  cat/run/redirects. Tests: vfsdir nested section (ancestors,
  subtree rename, nested delete refusal) + shell nested
  sequence verified kernel-side at NA/NB/DEEP.TXT. Also fixed
  host_check order dependence (validates a freshly generated
  image, not the suite-mutated build/disk.img).
- [x] **T88. SMP beyond 4 CPUs (8-CPU bring-up)** (gaps 9.1) ✅ 2026-12-17
  Per-CPU structures widened 4 -> 8: scheduler arrays
  (current/next/switch/slice/tick/faultkills, idle rsp/hlts,
  idle stacks 8x16KiB), GDT (21 entries x 8 copies, TSS
  descriptors for CPUs 4-7, limit 167), IDT copies x8, TSS
  structs x8 contiguous, IST DF/PF stacks x8, GS entry scratch
  x8. AP trampolines extended to pages 0xa000-0xd000 (7 AP
  stacks, 8 online flags). cpu_install/sched_init/idle-init/
  fault-kills/reap loops widened to 8. New `smp8` case
  (-smp 8: AP1..AP7 online from pages 0x7000..0xd000).
  Residual: LAPIC ids are still used directly as array indices
  (contiguous 0..7 on QEMU); sparse real-hardware ids need a
  MADT id->index map (gap 9.2). Suite 87/87.
- [x] **T89. CI fix: Velo bootstrap on Linux** ✅ 2026-12-17
  First live CI run failed in easylang's bootstrap: its driver
  converts every '/' in gcc-command paths to '\\'
  (std/path/path.vl path_to_native, unconditional), so Linux gcc
  gets `.velo_cache\\main_<hash>.c` and fails; with
  VELO_TARGET_PLATFORM=linux the _linux stdlib variants also
  fail codegen (`view let` leaked into C), and the internal
  determinism check execs `bin\\velo_gen2.exe`. Kernel-side
  workaround (no upstream patch): scripts/ci/velo_gcc_shim.py
  first on PATH (rewrites argv backslashes, intercepts
  gen2/gen3 exec names), VELO_TARGET_PLATFORM=windows,
  backslash-named verify_*.c symlinks, Makefile -fno-pie flags
  (Ubuntu gcc PIE default vs -mcmodel=kernel) and $(OBJCOPY)
  instead of hardcoded x86_64-elf-objcopy. Verified in WSL:
  bootstrap Gen1->Gen3 SHA-256 MATCH at pinned b839983, kernel
  build with x86_64-linux-gnu-gcc, kernel_disk+baremetal pass;
  Windows build unaffected.
- [x] **T90. Stock-kernel AP bring-up** ✅ 2026-12-17
  New drivers/smp.vl: kmain now starts MADT-discovered APs after
  sched_init (targeted INIT/SIPI per AP from its own trampoline
  page/stack, slots patched as in smp8_test). AP entry flags
  online, starts its LAPIC timer at the BSP-calibrated rate,
  stis into sched_idle_loop; per-CPU scheduler machinery (T88
  arrays) takes over from the first tick. Kernel links
  ap_trampoline.o. New `smpboot` case (-smp 4 stock boot:
  AP1..3 online, shell launches on BSP); -smp 8 stock boot
  verified manually (7 APs, ticks from all CPUs). Added to CI
  smoke subset. Suite 88/88.
- [x] **T93. Upstream path_to_native fix; retire CI shim** ✅ 2026-12-18
  Easylang 783e0bb: path_to_native is platform-aware (converts
  only on Windows hosts via velo_host_platform; view extern in
  std/path + platform_resolve, freestanding header stub added).
  Bootstrap chain regenerated (Gen2==Gen3 SHA-256 MATCH,
  bootstrap.c refreshed + website mirror); easylang full suite
  shows only the pre-existing encoding-pin failure. Kernel
  re-pinned to 783e0bb (Gen3 sha256 3197c02c...): gcc shim and
  verify-symlink workarounds deleted from CI; only the
  x86_64-elf-gcc alias symlink + VELO_TARGET_PLATFORM=windows
  remain (Linux stdlib variants still fail codegen — tracked
  upstream in gaps.md Phase 90). Verified shim-free in WSL:
  bootstrap, kernel build, kernel_disk/baremetal/balance pass.
- [x] **T91. Scheduler load balancing (steal-on-idle)** (gaps 4.7) ✅ 2026-12-18
  sched_on_timer picks via sched_pick_or_steal under g_sched_lock
  (lock now spans pick + request_switch at all three timer sites
  and the fault-kill site): when a CPU owns nothing runnable, it
  steals a *waiting* runnable thread from a busy victim (victim
  current must itself be runnable and != candidate; candidate
  must not be any CPU's current or pending-next target), updating
  sched_thread_cpu as the atomic commit. Pinning becomes initial
  affinity. Migration counter via sched_migrations(). New
  `balance` case (-smp 2: two CPU0-pinned workers, one stolen to
  CPU1, both progress, PMM restored; 5/5 repeat runs clean after
  fixing a pick/request race that double-scheduled the stolen
  thread). Suite 89/89.

---

*Ordering rationale: Phase A removes crash/security risks that undermine
every later test. Phase B is sequenced by dependency (timer calibration
before sleep semantics matter, PMM lock before SMP allocation, paging
reclamation before demand paging, VFS-by-name before launcher). Phase C
is backlog — pull items forward only when a Phase B task needs them.*
