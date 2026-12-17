# fork-lite design note (ROADMAP T54)

Status: **implemented** (syscall 35, `fork` case): COW AS clone
with u16-refcounted user pages, signal-table inheritance,
parent links + SIGCHLD. Pipes landed later (T83, syscalls
36 `pipe2` / 37 `dup2`): 4 global pipes (fds 200–207, 4 KiB
rings), per-thread stdio redirection (`fd_redir`), fork
duplicates both ends of every live pipe, exec/spawn inherits
redirections, exit releases them. Shell pipelines (`a | b`)
and background jobs (`cmd &`, `jobs`, `wait`) build on this.

## Model

The process model is fixed scheduler slots (8 threads, idx =
pid). There are no process groups, sessions, or credentials yet;
every thread can wait for any other thread except itself
(`sys_waitpid` ECHILD self-check, T54).

fork-lite clones a ring-3 thread:

1. Allocate a free slot (same scan as launcher_exec), a fresh
   PMM kernel stack (sched_create path) — or reuse the static
   16 KiB stack for the slot like launcher_exec does.
2. Clone the address space: new PML4 shallow copy sharing the
   kernel half (sched_new_address_space), then for every
   user mapping of the parent:
   - ELF segments (present, USER): share pages read-only and
     mark COW (below).
   - brk heap / mmap arena pages: same COW treatment.
   - user stack: COW as well (simplest correct choice; the
     child's stack diverges on first write).
   - demand placeholders (lazy PTEs): copied as-is (tag bits
     preserved) — no page to share yet.
3. Copy the parent's SysRegs/iret frame into the child frame
   with rax = 0 (child return value), parent returns the child
   slot idx as the fork result. Signal state: pending mask
   cleared in child (POSIX), blocked mask inherited, handlers
   inherited (tables are per-thread GAS copies — copy the
   4×32-entry tables + blocked mask).
4. Exit status: child exit/signal death follows existing
   sched_exit_status rules; waitpid reaps as usual.

## COW mechanics (fits existing demand paging)

- Present COW PTE: clear W (bit 1), set marker bit 9
  (currently used for present demand-in pages; a COW page is
  by definition faulted-in, so bit 9 + present + !W +
  user-write-fault distinguishes it — demand fault-in only
  handles not-present tags (101/110) and present demand pages).
- vec 14 handler order: (a) demand fault-in (existing);
  (b) COW: if CR2 page is present, marker bit set, W clear,
  error code indicates write → allocate a new page, copy
  4 KiB, install PTE writable, invlpg, retry. Decrement the
  shared page's refcount (see below).
- Refcounts: per-physical-page u16 refcount array would need
  4 GiB/4 KiB × 2 B = 2 MiB of GAS — acceptable but larger
  than today's tables. Cheaper lite alternative: **no
  refcounts** — COW copy always allocates a fresh page and
  the old page is simply leaked until the sharer's AS is
  destroyed... but vmm_destroy_as frees USER leaves
  unconditionally, which would double-free a shared page
  when the first sharer exits. So refcounts are required for
  correctness. Budget: 2 MiB GAS in cpu_data.S (bitmap-style,
  u16 per page, capacity 1M pages = 4 GiB).
- TLB shootdown: pages are unshared by mapping changes on
  the faulting CPU only; the other sharer keeps its RO
  mapping and will COW-fault on write independently. No
  cross-CPU shootdown needed for COW *creation* on other
  CPUs' TLBs because the PTE change (W→RO) happens in the
  *child's* fresh page tables, not the parent's live ones…
  except the parent's own PTEs also flip to RO (shared page
  must be RO in both). Parent may be running on another CPU
  with a stale writable TLB entry → it could write the
  shared page thinking it's private. Mitigation (lite):
  fork only marks pages RO (no parent TLB shootdown) and
  COW-copies on ANY write fault; a parent with stale TLB
  writes through to the shared page — the child then sees
  the write. That is a correctness deviation under SMP.
  Proper fix later: IPI shootdown (reuse the APIC IPI path)
  or restrict COW marking to the forking CPU's thread and
  accept the deviation documented here. Prefer IPI later.

## exec after fork

execve-lite already exists as spawn+exit pattern (parent
spawns, waits, exits). True execve (replace own image in the
same slot) needs: tear down current AS while running on it —
switch CR3 to a scratch AS, destroy old, build new, reset
stack/frame, jump to entry. Spawn covers the common
"run a program and wait" case; execve can be added as
syscall 32 later without ABI breakage.

## Signal/parentage rules to keep

- waitpid: any thread may wait any other (except self);
  children are not tracked beyond slot existence (reap frees
  the slot). A parent exiting before its children leaves
  them as orphans re-parented to slot 0 by convention.
- SIGCHLD: posted to the parent slot on child exit
  (sig_send(parent, 17)) — currently nothing posts it;
  add in sched_mark_current_done path when a parent link
  exists. Parent link field: reuse slot+6? No — that's
  wait_next. Add GAS sched_parent[8] (u8 per thread) in
  sched.S when fork lands.

## Implementation order (when pursued)

1. Page refcount array + pmm_alloc_page/pmm_free_page
   integration (refcount-aware free).
2. COW fault path in sched_demand_fault_in.
3. fork syscall 32: clone AS (COW), copy signal tables,
   frame copy with rax=0 in child.
4. Test: parent writes, forks, both write own copies,
   read-backs diverge correctly; child exit status via
   waitpid; PMM baseline restored after both exit.
