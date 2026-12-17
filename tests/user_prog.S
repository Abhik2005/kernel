/*
 * user_prog.S — tiny userland ELF program (ROADMAP M8).
 *
 * Linked at VA 0x20000000 (tests/user.ld), loaded from disk by
 * elfload.vl into USER pages, entered at _start via enter_user_mode.
 * Syscall ABI is the M7 custom one (ring3.S): rax=1 write
 * (rsi=buf, rdx=len), rax=2 exit (rdi=code). Position-independent
 * (RIP-relative lea) although the link VA matches the load VA.
 */

	.text
	.globl _start
	.type _start, @function
_start:
	lea msg(%rip), %rsi
	mov $1, %eax                        /* SYS_WRITE */
	mov $16, %edx                       /* strlen("hello from ELF!\n") */
	syscall
	mov $2, %eax                        /* SYS_EXIT */
	mov $9, %edi                        /* exit code 9 */
	syscall
1:	jmp 1b
msg:
	.ascii "hello from ELF!\n"

	.section .note.GNU-stack, "", @progbits
