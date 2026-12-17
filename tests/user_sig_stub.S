/*
 * user_sig_stub.S — signal restorer for tests/user_sig.vl (T40).
 *
 * The kernel delivery frame places this address at the handler's
 * [rsp] return slot; when the handler rets, execution lands here
 * with rsp = SigFrame+168, and sigreturn (syscall 16) restores
 * the interrupted context from the frame.
 */

	.text
	.globl sig_restorer
	.type sig_restorer, @function
sig_restorer:
	mov $16, %rax
	syscall
1:	hlt
	jmp 1b

	.section .note.GNU-stack, "", @progbits
