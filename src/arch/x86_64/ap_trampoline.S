/*
 * ap_trampoline.S — kernel-side AP startup wrapper (M13, per-AP pages M17/T7).
 *
 * Embeds three copies of the standalone blob (ap_blob.S linked at
 * 0x7000 / 0x8000 / 0x9000) as .rodata bytes. The BSP copies blob k
 * to physical 0x7000+0x1000*k, patches its slots (entry @+0x1F8,
 * CR3 @+0x200, stack_top @+0x208, IDT @+0x210/+0x218, TSS @+0x220),
 * then INIT/SIPI-vector (7+k) targets that AP — serialized per AP
 * via online flags so slot reuse across APs is safe. Legacy symbols
 * ap_blob_start/ap_blob_end/ap_stack_top keep the 0x7000 blob and
 * the last stack working for single-AP tests.
 */

	.section .rodata
	.align 8
	.globl ap_blob_start
ap_blob_start:
	.incbin "build/ap_blob7k.bin"
	.globl ap_blob_end
ap_blob_end:

	.align 8
	.globl ap_blob8k_start
ap_blob8k_start:
	.incbin "build/ap_blob8k.bin"
	.globl ap_blob8k_end
ap_blob8k_end:

	.align 8
	.globl ap_blob9k_start
ap_blob9k_start:
	.incbin "build/ap_blob9k.bin"
	.globl ap_blob9k_end
ap_blob9k_end:

	.align 8
	.globl ap_bloba_start
ap_bloba_start:
	.incbin "build/ap_bloba.bin"
	.globl ap_bloba_end
ap_bloba_end:

	.align 8
	.globl ap_blobb_start
ap_blobb_start:
	.incbin "build/ap_blobb.bin"
	.globl ap_blobb_end
ap_blobb_end:

	.align 8
	.globl ap_blobc_start
ap_blobc_start:
	.incbin "build/ap_blobc.bin"
	.globl ap_blobc_end
ap_blobc_end:

	.align 8
	.globl ap_blobd_start
ap_blobd_start:
	.incbin "build/ap_blobd.bin"
	.globl ap_blobd_end
ap_blobd_end:

	.section .bss
	.align 16
	.globl ap_stacks
ap_stacks:
	.space 114688                 /* 7 stacks x 16 KiB (AP1..AP7, T88) */
	.globl ap_stack_top
ap_stack_top:

	.align 16
	.globl ap_online_flags
ap_online_flags:
	.space 64                     /* 8 CPUs x u64 (T88) */

	.text
	.globl ap_stacks_base
	.type ap_stacks_base, @function
ap_stacks_base:
	movabs $ap_stacks, %rax
	ret

	.globl ap_online_flags_base
	.type ap_online_flags_base, @function
ap_online_flags_base:
	movabs $ap_online_flags, %rax
	ret

	.section .note.GNU-stack, "", @progbits
