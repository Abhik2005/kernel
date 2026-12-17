# Syscall ABI (version 1)

Canonical dispatcher: `src/arch/x86_64/syscall.vl`
(`syscall_dispatch` on the SysRegs frame from `ring3.S`).
Userland wrappers: `tests/userlib.vl` (the libc-lite surface).

## Calling convention

`syscall` instruction: `rax` = number, args in
`rdi, rsi, rdx, r10 (arg4 — rcx is clobbered with RIP by the
`syscall` instruction itself), r8, r9`. Return in `rax`.
Failures return `(u64)-1` and set the calling thread's errno
(per-thread cell, slot+7; read via syscall 11 `errno()`).
Success does not clear errno. Linux errno numbers are used
(ENOENT 2, ESRCH 3, EIO 5, EBADF 9, ECHILD 10, EAGAIN 11,
ENOMEM 12, EACCES 13, EFAULT 14, EINVAL 22, ENOSYS 38,
EADDRINUSE 98).

Pointer arguments must lie in the user window
`[0x20000000, 0x80000000)` or the call fails EFAULT.
String/path arguments are (pointer, length) pairs, never
NUL-termination-dependent, capped at 23 bytes for VFS names.

## Number table

| Nr | Name | Args | Returns | Notes |
|----|------|------|---------|-------|
| 1 | write | buf=rsi, len=rdx | len | stdout (serial) |
| 2 | exit | code=rdi | noreturn | thread done; status = code<<8 |
| 3 | open | name=rsi, len=rdx | fd+3 | VFS; fds 3..10 |
| 4 | read | fd=rdi, buf=rsi, len=rdx | n | fd 0 = stdin (serial ring / cooked line) |
| 5 | close | fd=rdi | 0 | 0/1/2 are no-op 0; >=100 = sockets |
| 6 | yield | — | 0 | |
| 7 | sleep | ticks=rdi | 0 | scheduler ticks (~100 Hz) |
| 8 | time | — | epoch s | RTC wall clock |
| 9 | getpid | — | slot idx | 0 = main/init thread |
| 10 | write_fd | fd=rdi, buf, len | n | 1/2 serial, >=3 VFS file, >=100 socket |
| 11 | errno | — | errno | per-thread |
| 12 | console_mode | cooked=rdi, echo=rsi | old packed | cooked = line discipline |
| 16 | sigreturn | — | restored | signal trampoline restorer |
| 17 | sigprocmask | how=rdi, set=rsi, oset=rdx | 0 | mask is u64 by pointer; KILL/STOP unblockable |
| 18 | kill | pid=rdi, sig=rsi | 0 | pid = thread idx 0..7 |
| 19 | waitpid | pid=rdi, status=rsi, opts=rdx | pid / 0 | WNOHANG=1, WUNTRACED=2; reaps |
| 20 | sigaction | signo=rdi, act=rsi, oact=rdx | 0 | lite struct {handler, flags, restorer, mask} |
| 21 | brk | addr=rdi | new brk | per-thread heap arena 8 MiB |
| 22 | mmap | addr=rdi, len=rsi, prot=rdx, flags=r9, fd=r10, off=r8 | ptr | anon (MAP_ANON) eager, or file (T86): MAP_PRIVATE only, VFS fd, page-aligned offset, demand-faulted pages, zero past EOF; MAP_SHARED rejected |
| 23 | munmap | addr=rdi, len=rsi | 0 | mmap arena only |
| 24 | socket | domain=rdi, type=rsi, proto=rdx | fd (100+) | AF_INET; SOCK_DGRAM=UDP, SOCK_RAW=ICMP |
| 25 | bind | fd=rdi, sockaddr=rsi, len=rdx | 0 | sockaddr_in (16 B) |
| 26 | connect | fd=rdi, sockaddr=rsi, len=rdx | 0 | |
| 27 | sendto | fd, buf, len, flags=r10, dest=r8, dlen=r9 | n | |
| 28 | recvfrom | fd, buf, len, flags=r10, src=r8, slen=r9 | n | flags MSG_DONTWAIT=0x40 |
| 29 | send | fd, buf, len, flags=r10 | n | connected sockets |
| 30 | recv | fd, buf, len, flags=r10 | n | connected sockets |
| 31 | spawn | path=rsi, len=rdx | child pid | exec-by-name; empty child argv |
| 32 | getdents | buf=rsi, len=rdx, dir=r8, dirlen=r9 | bytes | dir=0: legacy all entries; else direct children of dir (dirlen 0 = root), "BASE[/] SIZE\n" lines; missing dir = ENOENT |
| 38 | mkdir | name=rsi, len=rdx | 0 | T87 nested dirs; canonical literal paths, ancestors must exist |
| 33 | creat | name=rsi, len=rdx | fd+3 | reserves 64 KiB; pair with ftruncate |
| 34 | ftruncate | fd=rdi, len=rsi | 0 | |
| 35 | fork | — | child pid / 0 in child | COW clone of calling thread |
| 36 | pipe2 | fds=rsi (u32[2] out) | 0 / -1 | fds 200+2i (read), 201+2i (write); 4 pipes |
| 37 | dup2 | old=rdi, new=rsi (0/1/2) | newfd / -1 | per-thread stdio redirection slot |

Signal numbers are the Linux x86-64 standard set (1..31);
delivery at syscall return and on the timer tick; default
actions per `sig_default_action` in cpu.vl. Exit status word:
normal exit `(code & 0xFF) << 8`; signal death = signo;
stopped `(signo << 8) | 0x7f`.

## Evolution rules (ABI v1)

- Numbers are never reused. New calls take the next free
  number (32+) and must be appended to this table.
- Reserved ranges stay reserved until allocated here:
  none currently (13–15 were once reserved, still unused —
  do not allocate without updating this file).
- Argument-register assignments for new calls must avoid
  rcx (clobbered by `syscall`); use r10 for arg4.
- fd spaces are disjoint by range: 0/1/2 stdio, 3..10 VFS,
  100+ sockets, 200+ pipes. New fd families take new ranges.
- Behavioural tightening (new EFAULT checks etc.) is allowed
  within v1; semantic changes to a number require bumping
  this doc's version and keeping the old number's behaviour
  available or failing ENOSYS.
