/*
 * sched.S — preemptive scheduler state and thread stacks (M11–M14).
 *
 * Table: 4 entries x 32 bytes {saved_rsp, stack_top, state, wake_tick},
 * indexed by thread id (state: 0=unused, 1=runnable, 2=blocked/sleeping
 * until this CPU's tick >= wake_tick). Per-CPU arrays (indexed by LAPIC id):
 * sched_cpu_current / sched_cpu_next / sched_cpu_switch (u64 each),
 * plus sched_thread_cpu[thread] = owning CPU (M14 pinning).
 *
 * The context switch lives in isr.S isr_common: after isr_dispatch
 * returns, if sched_cpu_switch[this_cpu] is set it stores this
 * thread's frame rsp into sched_table[current], loads
 * sched_table[next].saved_rsp, and falls through to pops + iretq.
 * Thread 0 is the boot/main thread (frame captured live on first
 * switch); other threads start from fabricated frames built by
 * cpu.vl sched_setup_thread on the stacks below.
 * Dormant by default: switch flags stay 0 unless cpu.vl's
 * sched_on_timer (timer IRQ, quantum expiry) sets this CPU's flag.
 */

	.section .data
	.align 8
	.globl sched_enabled_flag
sched_enabled_flag:
	.byte 0
	.globl sched_apic_flag
sched_apic_flag:
	.byte 0

	.section .bss
	.align 16
	.globl sched_table
sched_table:
	.space 512                    /* 8 entries x 64B {rsp, stack, state, wake, cr3, pad} */

	.align 16
	.globl sched_cpu_current
sched_cpu_current:
	.space 64                     /* 8 CPUs x u64 thread index (T88) */

	.align 16
	.globl sched_cpu_next
sched_cpu_next:
	.space 64

	.align 16
	.globl sched_cpu_switch
sched_cpu_switch:
	.space 64

	.align 16
	.globl sched_thread_cpu
sched_thread_cpu:
	.space 64                     /* 8 threads x u64 owning CPU (slots 4-7 must not alias sched_cpu_slice) */

	.align 16
	.globl sched_cpu_slice
sched_cpu_slice:
	.space 64                     /* per-CPU quantum slice counter (T2/T88) */

	.align 16
	.globl sched_cpu_tick
sched_cpu_tick:
	.space 64                     /* per-CPU timer tick counter (T2/T88) */

	.align 16
	.globl sched_cpu_faultkills
sched_cpu_faultkills:
	.space 64                     /* per-CPU fault-kill counter (T9/T88) */

	.align 16
sched_stack1_mem:
	.space 16384
	.globl sched_stack1_top
sched_stack1_top:

	.align 16
sched_stack2_mem:
	.space 16384
	.globl sched_stack2_top
sched_stack2_top:

	.align 16
sched_stack3_mem:
	.space 16384
	.globl sched_stack3_top
sched_stack3_top:

	.align 16
sched_stack4_mem:
	.space 16384
	.globl sched_stack4_top
sched_stack4_top:

	.align 16
sched_stack5_mem:
	.space 16384
	.globl sched_stack5_top
sched_stack5_top:

	.align 16
sched_stack6_mem:
	.space 16384
	.globl sched_stack6_top
sched_stack6_top:

	.align 16
sched_stack7_mem:
	.space 16384
	.globl sched_stack7_top
sched_stack7_top:

	/* Per-CPU idle stacks (T21): 4 x 16 KiB, top of CPU i at
	 * sched_idle_stacks + (i+1)*16384. Idle frames live outside
	 * sched_table (sentinel current/next = 9999). */
	.align 16
	.globl sched_idle_stacks
sched_idle_stacks:
	.space 131072

	.align 16
	.globl sched_idle_rsp
sched_idle_rsp:
	.space 64                     /* 8 CPUs x u64 saved idle rsp (T88) */

	.align 16
	.globl sched_idle_hlts
sched_idle_hlts:
	.space 64                     /* 8 CPUs x u64 idle hlt wake counter (T88) */

	.align 16
	.globl sched_exit_codes
sched_exit_codes:
	.space 64                     /* 8 threads x u64 exit codes (T37) */

	.align 16
	.globl sched_heap_curs
sched_heap_curs:
	.space 64                     /* 8 threads x u64 brk current (T39) */

	.globl sched_mmap_curs
sched_mmap_curs:
	.space 64                     /* 8 threads x u64 mmap bump ptr (T39) */

	.align 16
	.globl sched_sig_pending
sched_sig_pending:
	.space 64                     /* 8 threads x u64 pending mask (T40) */

	.globl sched_sig_blocked
sched_sig_blocked:
	.space 64                     /* 8 threads x u64 blocked mask (T40) */

	.globl sched_sig_handlers
sched_sig_handlers:
	.space 2048                   /* 8 threads x 32 sigs x u64 handler (T40) */

	.globl sched_sig_flags
sched_sig_flags:
	.space 2048                   /* 8 threads x 32 sigs x u64 sa_flags (T40) */

	.globl sched_sig_restorers
sched_sig_restorers:
	.space 2048                   /* 8 threads x 32 sigs x u64 restorer (T40) */

	.globl sched_sig_sa_masks
sched_sig_sa_masks:
	.space 2048                   /* 8 threads x 32 sigs x u64 sa_mask (T40) */

	.globl sched_sig_stop
sched_sig_stop:
	.space 64                     /* 8 threads x u64 stop signo (T40) */

	.globl sched_exit_stat
sched_exit_stat:
	.space 64                     /* 8 threads x u64 wait status (T40) */

	.align 16
	.globl sched_wd_activity
sched_wd_activity:
	.space 8                      /* last-activity tick, CPU0 clock (T52) */

	.globl sched_wd_reported
sched_wd_reported:
	.space 8                      /* 1 once a lockup episode is reported */

	.globl sched_prio
sched_prio:
	.space 64                     /* 8 threads x u64 priority 0..2 (T65) */

	.globl sched_parent
sched_parent:
	.space 64                     /* 8 threads x u64 parent slot (T54 fork) */

	/* Sync objects (T22): semaphores {count, head, tail, pad} and
	 * condvars {head, tail, pad, pad}; head/tail are thread indices
	 * (0-1 = none), queues link via slot+6 (wait_next). */
	.align 16
	.globl sched_sem_table
sched_sem_table:
	.space 256

	.align 16
	.globl sched_cond_table
sched_cond_table:
	.space 256

	.text
	.globl sched_table_base
	.type sched_table_base, @function
sched_table_base:
	movabs $sched_table, %rax
	ret

	.globl sched_cpu_current_base
	.type sched_cpu_current_base, @function
sched_cpu_current_base:
	movabs $sched_cpu_current, %rax
	ret

	.globl sched_cpu_next_base
	.type sched_cpu_next_base, @function
sched_cpu_next_base:
	movabs $sched_cpu_next, %rax
	ret

	.globl sched_cpu_switch_base
	.type sched_cpu_switch_base, @function
sched_cpu_switch_base:
	movabs $sched_cpu_switch, %rax
	ret

	.globl sched_thread_cpu_base
	.type sched_thread_cpu_base, @function
sched_thread_cpu_base:
	movabs $sched_thread_cpu, %rax
	ret

	.globl sched_cpu_slice_base
	.type sched_cpu_slice_base, @function
sched_cpu_slice_base:
	movabs $sched_cpu_slice, %rax
	ret

	.globl sched_cpu_tick_base
	.type sched_cpu_tick_base, @function
sched_cpu_tick_base:
	movabs $sched_cpu_tick, %rax
	ret

	.globl sched_cpu_faultkills_base
	.type sched_cpu_faultkills_base, @function
sched_cpu_faultkills_base:
	movabs $sched_cpu_faultkills, %rax
	ret

	.globl sched_stack1
	.type sched_stack1, @function
sched_stack1:
	movabs $sched_stack1_top, %rax
	ret

	.globl sched_stack2
	.type sched_stack2, @function
sched_stack2:
	movabs $sched_stack2_top, %rax
	ret

	.globl sched_stack3
	.type sched_stack3, @function
sched_stack3:
	movabs $sched_stack3_top, %rax
	ret

	.globl sched_stack4
	.type sched_stack4, @function
sched_stack4:
	movabs $sched_stack4_top, %rax
	ret

	.globl sched_stack5
	.type sched_stack5, @function
sched_stack5:
	movabs $sched_stack5_top, %rax
	ret

	.globl sched_stack6
	.type sched_stack6, @function
sched_stack6:
	movabs $sched_stack6_top, %rax
	ret

	.globl sched_stack7
	.type sched_stack7, @function
sched_stack7:
	movabs $sched_stack7_top, %rax
	ret

	.globl sched_idle_stacks_base
	.type sched_idle_stacks_base, @function
sched_idle_stacks_base:
	movabs $sched_idle_stacks, %rax
	ret

	.globl sched_idle_rsp_base
	.type sched_idle_rsp_base, @function
sched_idle_rsp_base:
	movabs $sched_idle_rsp, %rax
	ret

	.globl sched_idle_hlt_base
	.type sched_idle_hlt_base, @function
sched_idle_hlt_base:
	movabs $sched_idle_hlts, %rax
	ret

	.globl sched_exit_codes_base
	.type sched_exit_codes_base, @function
sched_exit_codes_base:
	movabs $sched_exit_codes, %rax
	ret

	.globl sched_stacks_base
	.type sched_stacks_base, @function
sched_stacks_base:
	movabs $sched_stack1_mem, %rax
	ret

	.globl sched_heap_cur_base
	.type sched_heap_cur_base, @function
sched_heap_cur_base:
	movabs $sched_heap_curs, %rax
	ret

	.globl sched_mmap_cur_base
	.type sched_mmap_cur_base, @function
sched_mmap_cur_base:
	movabs $sched_mmap_curs, %rax
	ret

	.globl sched_sig_pending_base
	.type sched_sig_pending_base, @function
sched_sig_pending_base:
	movabs $sched_sig_pending, %rax
	ret

	.globl sched_sig_blocked_base
	.type sched_sig_blocked_base, @function
sched_sig_blocked_base:
	movabs $sched_sig_blocked, %rax
	ret

	.globl sched_sig_handlers_base
	.type sched_sig_handlers_base, @function
sched_sig_handlers_base:
	movabs $sched_sig_handlers, %rax
	ret

	.globl sched_sig_flags_base
	.type sched_sig_flags_base, @function
sched_sig_flags_base:
	movabs $sched_sig_flags, %rax
	ret

	.globl sched_sig_restorers_base
	.type sched_sig_restorers_base, @function
sched_sig_restorers_base:
	movabs $sched_sig_restorers, %rax
	ret

	.globl sched_sig_sa_masks_base
	.type sched_sig_sa_masks_base, @function
sched_sig_sa_masks_base:
	movabs $sched_sig_sa_masks, %rax
	ret

	.globl sched_sig_stop_base
	.type sched_sig_stop_base, @function
sched_sig_stop_base:
	movabs $sched_sig_stop, %rax
	ret

	.globl sched_exit_stat_base
	.type sched_exit_stat_base, @function
sched_exit_stat_base:
	movabs $sched_exit_stat, %rax
	ret

	.globl sched_wd_activity_base
	.type sched_wd_activity_base, @function
sched_wd_activity_base:
	movabs $sched_wd_activity, %rax
	ret

	.globl sched_wd_reported_base
	.type sched_wd_reported_base, @function
sched_wd_reported_base:
	movabs $sched_wd_reported, %rax
	ret

	.globl sched_prio_base
	.type sched_prio_base, @function
sched_prio_base:
	movabs $sched_prio, %rax
	ret

	.globl sched_parent_base
	.type sched_parent_base, @function
sched_parent_base:
	movabs $sched_parent, %rax
	ret

	.globl sched_sem_table_base
	.type sched_sem_table_base, @function
sched_sem_table_base:
	movabs $sched_sem_table, %rax
	ret

	.globl sched_cond_table_base
	.type sched_cond_table_base, @function
sched_cond_table_base:
	movabs $sched_cond_table, %rax
	ret

	.globl sched_enabled_ptr
	.type sched_enabled_ptr, @function
sched_enabled_ptr:
	movabs $sched_enabled_flag, %rax
	ret

	.globl sched_apic_ptr
	.type sched_apic_ptr, @function
sched_apic_ptr:
	movabs $sched_apic_flag, %rax
	ret

	.section .note.GNU-stack, "", @progbits
