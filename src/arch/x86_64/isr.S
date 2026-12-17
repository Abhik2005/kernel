/*
 * isr.S — interrupt/exception stubs (ROADMAP M3).
 *
 * One stub per vector 0..47. Vectors whose CPU entry pushes an error
 * code (8,10,11,12,13,14,17,21,29,30) use ISR_ERR; all others push a
 * dummy error 0 so isr_common sees a uniform frame:
 *   [rsp] vector, [rsp+8] err, then CPU iret frame (rip,cs,rflags,rsp,ss).
 * isr_common pushes GP registers (rax first ... r15 last), passes
 * rsp (= @Regs in cpu.vl, r15-first layout) in rdi to the Velo
 * isr_dispatch, pops in reverse, drops vector+err, and iretq.
 * Entry is through interrupt gates (IF cleared by CPU), so handlers
 * run non-reentrantly with respect to interrupts.
 */

	.text

	.macro ISR_NOERR n
	.globl isr\n
	.type isr\n, @function
isr\n:
	push $0
	push $\n
	jmp isr_common
	.endm

	.macro ISR_ERR n
	.globl isr\n
	.type isr\n, @function
isr\n:
	push $\n
	jmp isr_common
	.endm

	ISR_NOERR 0
	ISR_NOERR 1
	ISR_NOERR 2
	ISR_NOERR 3
	ISR_NOERR 4
	ISR_NOERR 5
	ISR_NOERR 6
	ISR_NOERR 7
	ISR_ERR 8
	ISR_NOERR 9
	ISR_ERR 10
	ISR_ERR 11
	ISR_ERR 12
	ISR_ERR 13
	ISR_ERR 14
	ISR_NOERR 15
	ISR_NOERR 16
	ISR_ERR 17
	ISR_NOERR 18
	ISR_NOERR 19
	ISR_NOERR 20
	ISR_ERR 21
	ISR_NOERR 22
	ISR_NOERR 23
	ISR_NOERR 24
	ISR_NOERR 25
	ISR_NOERR 26
	ISR_NOERR 27
	ISR_NOERR 28
	ISR_ERR 29
	ISR_ERR 30
	ISR_NOERR 31
	ISR_NOERR 32
	ISR_NOERR 33
	ISR_NOERR 34
	ISR_NOERR 35
	ISR_NOERR 36
	ISR_NOERR 37
	ISR_NOERR 38
	ISR_NOERR 39
	ISR_NOERR 40
	ISR_NOERR 41
	ISR_NOERR 42
	ISR_NOERR 43
	ISR_NOERR 44
	ISR_NOERR 45
	ISR_NOERR 46
	ISR_NOERR 47

	.globl isr_common
	.type isr_common, @function
isr_common:
	cld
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
	mov %rsp, %rdi
	call isr_dispatch
	/* Preemptive switch (M11/M14, sched.S): per-CPU current/next/
	 * switch arrays indexed by LAPIC id (read from 0xFEE00020).
	 * If this CPU's switch flag is set, save this thread's frame
	 * rsp into sched_table[current] and load sched_table[next]'s;
	 * pops + iretq below resume the incoming thread. Dormant
	 * (flag 0) otherwise. Scratch regs only (pops restore them). */
	cmpb $0, sched_enabled_flag(%rip)
	je .Lpop_regs
	cmpb $0, sched_apic_flag(%rip)
	je .Lcpu0
	mov $0xFEE00020, %ecx
	movl (%rcx), %ecx
	shr $24, %rcx
	jmp .Lhave_cpu
.Lcpu0:
	xor %ecx, %ecx
.Lhave_cpu:
	lea sched_cpu_switch(%rip), %rdx
	cmpq $0, (%rdx,%rcx,8)
	je .Lpop_regs
	movq $0, (%rdx,%rcx,8)
	/* Idle fallback (T21): thread index 9999 means the per-CPU
	 * idle context (sched_idle_rsp[cpu], outside sched_table).
	 * Save: idle current -> sched_idle_rsp, else slot frame.
	 * Load: idle next -> sched_idle_rsp (no CR3 load: idle runs
	 * in the outgoing address space), else slot frame + CR3. */
	lea sched_cpu_current(%rip), %rdx
	mov (%rdx,%rcx,8), %rsi
	cmpq $9999, %rsi
	je .Lsave_idle
	lea sched_table(%rip), %rdx
	mov %rsi, %r8
	shl $6, %r8
	mov %rsp, (%rdx,%r8)
	jmp .Lload_next
.Lsave_idle:
	lea sched_idle_rsp(%rip), %rdx
	mov %rsp, (%rdx,%rcx,8)
.Lload_next:
	lea sched_cpu_next(%rip), %rdx
	mov (%rdx,%rcx,8), %rsi
	lea sched_cpu_current(%rip), %rdx
	mov %rsi, (%rdx,%rcx,8)
	cmpq $9999, %rsi
	je .Lload_idle
	lea sched_table(%rip), %rdx
	mov %rsi, %r8
	shl $6, %r8
	mov (%rdx,%r8), %rsp
	/* Per-thread address space (M18): load next thread's CR3 if
	 * nonzero (0 = keep current AS). Kernel stacks/high mappings
	 * are cloned into every AS, so pops below work either way. */
	mov 40(%rdx,%r8), %rax
	test %rax, %rax
	je .Lpop_regs
	mov %rax, %cr3
	jmp .Lpop_regs
.Lload_idle:
	lea sched_idle_rsp(%rip), %rdx
	mov (%rdx,%rcx,8), %rsp
.Lpop_regs:
	/* Ring-3 return SS fixup: frames saved from ring 3 carry the
	 * SS selector loaded by sysretq. Intel forces SS.RPL=3 there,
	 * but VirtualBox loads the raw STAR+8 selector (0x18, RPL0);
	 * the iretq below then #GPs (err = SS selector) on the next
	 * outer-ring return. Normalize 0x18 -> 0x1B when returning
	 * to user code; a no-op where sysret already set RPL=3. */
	cmpw $0x23, 144(%rsp)
	jne .Lss_fix_done
	cmpw $0x18, 168(%rsp)
	jne .Lss_fix_done
	movw $0x1B, 168(%rsp)
.Lss_fix_done:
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
	pop %rax
	add $16, %rsp
	iretq
	.size isr_common, . - isr_common

	.section .note.GNU-stack, "", @progbits
