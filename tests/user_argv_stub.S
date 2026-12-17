/*
 * user_argv_stub.S — entry stub for the M22 argv user program.
 *
 * The loader (elfload.vl) enters with rsp -> [argc, argv0, argv1, NULL]
 * (strings at stack top). A compiled Velo function cannot reliably
 * read those slots after its prologue, so this stub captures them
 * into .bss slots first, aligns rsp to the call convention
 * (rsp % 16 == 8), and jumps to velo_start. Accessors below return
 * the captured values to Velo code.
 */

	.text
	.globl _start
	.type _start, @function
_start:
	mov (%rsp), %rax
	mov %rax, argc_slot(%rip)
	mov 8(%rsp), %rax
	mov %rax, argv0_slot(%rip)
	mov 16(%rsp), %rax
	mov %rax, argv1_slot(%rip)
	sub $8, %rsp
	jmp velo_start

	.globl argc_val
	.type argc_val, @function
argc_val:
	mov argc_slot(%rip), %rax
	ret

	.globl argv0_val
	.type argv0_val, @function
argv0_val:
	mov argv0_slot(%rip), %rax
	ret

	.globl argv1_val
	.type argv1_val, @function
argv1_val:
	mov argv1_slot(%rip), %rax
	ret

	.section .bss
	.align 8
argc_slot:
	.quad 0
argv0_slot:
	.quad 0
argv1_slot:
	.quad 0

	.section .note.GNU-stack, "", @progbits
