/*
 * user_overflow.S — ring-3 stack overflow probe (T28).
 *
 * Entered with rsp at the top of an 8-page guarded stack: touches
 * the top page (fine), then writes 0x9000 below rsp — below the
 * stack bottom, into the guard/unmapped region — which must fault
 * and get only this thread killed (fault-kill path). The exit
 * syscall below is unreachable when the guard works.
 */
	.section .usertext
	.globl user_overflow_entry
user_overflow_entry:
	mov %rsp, %rbx
	movl $0x1, (%rbx)
	sub $0x9000, %rbx
	movl $0x1, (%rbx)
	mov $44, %edi
	mov $2, %eax
	syscall
1:	jmp 1b
	.globl user_overflow_end
user_overflow_end:

	.section .note.GNU-stack, "", @progbits
