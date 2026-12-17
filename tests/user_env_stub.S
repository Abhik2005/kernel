/*
 * user_env_stub.S — entry stub for the T38 env/auxv user program.
 *
 * Captures the initial rsp (pointing at [argc, argv..., NULL,
 * envp..., NULL, auxv...]) into a .bss slot, aligns rsp to the
 * call convention (rsp % 16 == 8 after the sub), and jumps to
 * velo_start. stack_ptr_val() returns the captured rsp.
 */

	.text
	.globl _start
	.type _start, @function
_start:
	mov %rsp, %rax
	mov %rax, stack_slot(%rip)
	sub $8, %rsp
	jmp velo_start

	.globl stack_ptr_val
	.type stack_ptr_val, @function
stack_ptr_val:
	mov stack_slot(%rip), %rax
	ret

	.section .bss
	.align 8
stack_slot:
	.quad 0

	.section .note.GNU-stack, "", @progbits
