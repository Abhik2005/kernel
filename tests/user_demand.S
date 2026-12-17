/*
 * user_demand.S — ring-3 demand-paging probe (T26).
 *
 * Position-independent user code copied to 0x20000000 by
 * demand_test.vl: writes a magic value to a lazily mapped zero
 * page at 0x20003000 (first touch #PFs in the kernel and faults
 * the page in), reads it back, then exits via syscall 2 with
 * code 33 (pass) or 31 (fail).
 */
	.section .usertext
	.globl user_demand_entry
user_demand_entry:
	movabs $0x20003000, %rbx
	movl $0x11223344, (%rbx)
	cmpl $0x11223344, (%rbx)
	jne .Lfail
	mov $33, %edi
	jmp .Lexit
.Lfail:
	mov $31, %edi
.Lexit:
	mov $2, %eax
	syscall
1:	jmp 1b
	.globl user_demand_end
user_demand_end:

	.section .note.GNU-stack, "", @progbits
