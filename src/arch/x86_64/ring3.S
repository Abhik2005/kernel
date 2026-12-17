/*
 * ring3.S — syscall entry, MSR setup, ring-3 entry, user program (M7).
 *
 * ABI (custom, spike-grade): rax = syscall number, rdi/rsi/rdx = args.
 *   1 = write: rsi = user string pointer, rdx = length; returns rax=len
 *   2 = exit:  rdi = exit code (kernel logs and halts; spike-grade)
 * The `syscall` instruction loads RIP from IA32_LSTAR, CS/SS from
 * IA32_STAR, masks RFLAGS per IA32_FMASK, and — critically — keeps
 * the ring-3 RSP. syscall_entry builds the SysRegs frame on the
 * user stack, copies it to the current thread's dedicated kernel
 * syscall stack (per-thread stacks since T54 — a thread may block
 * inside a syscall while another enters one on the same CPU),
 * and calls the Velo syscall_dispatch(@SysRegs). On return it
 * pops, restores the user RSP from the per-thread slot, and
 * sysretq. rcx/r11 are clobbered by the CPU itself (rcx = user
 * RIP, r11 = user RFLAGS) per ABI.
 *
 * GDT layout assumed (cpu.vl): 0x08 kernel code64, 0x10 kernel data64,
 * 0x18 user data64 (sel 0x1B at ring 3), 0x20 user code64 (sel 0x23).
 * STAR = 0x0010000800000000: bits 47:32 = 0x08 (syscall CS),
 * bits 63:48 = 0x0010 (sysret: SS = base+8 = 0x1B, CS = base+16 = 0x23;
 * data segment precedes code in the GDT — empirically verified).
 * FMASK = IF only (0x200): interrupts are off inside the handler.
 */

	.text

	.globl syscall_setup
	.type syscall_setup, @function
syscall_setup:                          /* rdi = entry address */
	mov $0xC0000082, %ecx               /* IA32_LSTAR */
	mov %rdi, %rax
	mov %rax, %rdx
	shr $32, %rdx                       /* EDX = high32 (entry may be high VA) */
	wrmsr
	mov $0xC0000081, %ecx               /* IA32_STAR */
	xor %eax, %eax                      /* low32 = 0 */
	mov $0x00100008, %edx               /* high32: CS 0x08, sysret base 0x10 */
	wrmsr
	mov $0xC0000084, %ecx               /* IA32_FMASK */
	mov $0x200, %eax                    /* mask IF */
	xor %edx, %edx
	wrmsr
	mov $0xC0000080, %ecx               /* IA32_EFER */
	rdmsr
	or $1, %eax                         /* SCE bit */
	wrmsr
	ret
	.size syscall_setup, . - syscall_setup

	.globl enter_user_mode
	.type enter_user_mode, @function
enter_user_mode:                        /* rdi = rip, rsi = rsp */
	push $0x1B                          /* user data SS (entry 3, ring 3) */
	push %rsi
	push $0x202                         /* RFLAGS: IF=1, reserved bit 1 */
	push $0x23                          /* user code64 CS (entry 4, ring 3) */
	push %rdi
	iretq
	.size enter_user_mode, . - enter_user_mode

	.globl syscall_entry
	.type syscall_entry, @function
syscall_entry:
	/* T54: per-thread syscall stacks selected via per-CPU GS
	 * scratch (no pushes on the user stack at all — a sigreturn
	 * trampoline's rsp points just above its SigFrame, so any
	 * user-stack push would corrupt it). swapgs first: GS then
	 * addresses this CPU's entry_scratch slot {nr@0, arg3@8,
	 * rip@16, rflags@24, arg6@32, ursp@40, idx@48}, set up by
	 * cpu_install (BSP) and the AP blob (slot +0x248). */
	swapgs
	mov %rax, %gs:0
	mov %rdx, %gs:8
	mov %rcx, %gs:16
	mov %r11, %gs:24
	mov %r10, %gs:32
	movabs $0xFEE00020, %rax
	mov (%rax), %eax
	shr $24, %eax
	movabs $sched_cpu_current, %rdx
	mov (%rdx,%rax,8), %rax
	cmp $7, %rax
	jbe 1f
	xor %eax, %eax
1:	mov %rax, %gs:48
	mov %rsp, %gs:40
	shl $14, %rax
	movabs $syscall_stacks, %rdx
	lea 16384(%rdx,%rax,1), %rax
	mov %rax, %rsp
	mov %gs:0, %rax
	mov %gs:8, %rdx
	mov %gs:16, %rcx
	mov %gs:24, %r11
	mov %gs:32, %r10
	push %rax
	push %rbx
	push %rcx
	push %rdx
	push %rsi
	push %rdi
	push %rbp
	push %r8
	push %r9
	push %r10
	push %r11
	push %r12
	push %r13
	push %r14
	push %r15
	mov %gs:40, %rax
	push %rax                           /* SysRegs.user_rsp (top slot) */
	mov %rsp, %rdi
	call syscall_dispatch
	mov (%rsp), %rdx                    /* final user_rsp (slot) */
	mov %rdx, %gs:40                    /* park it in GS scratch */
	pop %rax                            /* discard saved user_rsp slot copy */
	pop %r15
	pop %r14
	pop %r13
	pop %r12
	pop %r11
	pop %r10
	pop %r9
	pop %r8
	pop %rbp
	pop %rdi
	pop %rsi
	pop %rdx
	pop %rcx
	pop %rbx
	pop %rax                            /* syscall result */
	pushq %gs:40                        /* final user_rsp (no reg clobber) */
	pop %rsp
	swapgs
	sysretq
	.size syscall_entry, . - syscall_entry

	/* User program: position-independent (RIP-relative lea only), so
	 * it can be copied verbatim to its user VA (0x20000000) even
	 * though its linked address differs. rcx/r11 not used (clobbered
	 * by syscall). */
	.section .usertext, "ax"
	.globl user_entry
	.type user_entry, @function
user_entry:
	lea user_msg(%rip), %rsi
	mov $1, %eax                        /* SYS_WRITE */
	mov $14, %edx                       /* length of "user says hi!\n" */
	syscall
	mov $2, %eax                        /* SYS_EXIT */
	mov $7, %edi                        /* exit code 7 */
	syscall
1:	jmp 1b
user_msg:
	.ascii "user says hi!\n"
	.globl user_end
user_end:

	.section .data
	/* (scratch_user_rsp_arr removed in T54 GS redesign:
	 * final user RSP lives in per-CPU GS scratch +40.) */

	.section .bss
	.align 16
	.globl syscall_stacks
syscall_stacks:
	.space 131072                       /* 8 threads x 16 KiB (T54) */
	.globl syscall_stack_top
syscall_stack_top:

	/* Per-CPU syscall-entry scratch lives in cpu_data.S
	 * (entry_scratch, 4 x 64 B): GS base points at slot
	 * lapic_id; fields +0 nr, +8 arg3, +16 rip, +24 rflags,
	 * +32 arg6, +40 ursp, +48 idx. */

	.section .note.GNU-stack, "", @progbits
