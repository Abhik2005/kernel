/*
 * ap_blob.S — SMP AP trampoline blob (ROADMAP M13).
 *
 * Standalone binary linked at VMA 0x7000 (gcc -Ttext=0x7000, objcopy
 * to flat binary), copied to physical 0x7000 by the BSP. The BSP
 * patches quad slots before sending INIT/SIPI:
 *   +0x1F8 ap_entry_slot : kernel VA of ap_main (long-mode entry)
 *   +0x200 ap_cr3_slot   : CR3 (shared BSP page tables, identity)
 *   +0x208 ap_stack_slot : AP stack top VA (identity-mapped kernel BSS)
 *   +0x210/+0x218        : BSP IDT base/limit (adopted in long mode)
 *   +0x220 ap_tss_slot   : legacy, unused since T24 (per-CPU GDT
 *                          copies carry the TSS descriptors)
 *   +0x238/+0x240        : this CPU's BSP GDT copy base/limit
 *                          (adopted in long mode, T24 unified GDT)
 * Path: 16-bit real mode (own temporary stack at 0x7FF0) -> protected
 * mode (own flat transition GDT here) -> long mode (PAE + LME + PG
 * with the shared CR3) -> lgdt unified copy + CS/ltr reload ->
 * call *ap_entry_slot on the AP stack. Absolute
 * addresses are correct because this blob is linked at its run
 * address 0x7000. Keep the blob well under 0x800 bytes total.
 */

	.text
	.globl _start
_start:
	.code16
	cli
	xorw %ax, %ax
	movw %ax, %ds
	movw %ax, %es
	movw %ax, %ss
	movw $0x7FF0, %sp
	lgdt gdtdesc
	movl %cr0, %eax
	orl $1, %eax
	movl %eax, %cr0
	ljmp $0x08, $prot_start

	.code32
prot_start:
	movw $0x10, %ax
	movw %ax, %ds
	movw %ax, %es
	movw %ax, %ss
	movl $0x7FF0, %esp
	movl $0x20, %eax                    /* CR4.PAE (SMEP/SMAP set in long mode) */
	movl %eax, %cr4
	movl ap_cr3_slot, %eax
	movl %eax, %cr3
	movl $0xC0000080, %ecx               /* IA32_EFER */
	rdmsr
	orl $0x100, %eax                    /* LME (NXE gated in long mode) */
	wrmsr
	movl %cr0, %eax
	orl $0x80000001, %eax               /* PG | PE */
	movl %eax, %cr0
	ljmp $0x18, $long_start

	.code64
long_start:
	/* Gated feature enable (T5): NXE/SMEP/SMAP iff CPUID says so. */
	mov $0x80000001, %eax
	cpuid
	mov %edx, %r8d
	shr $20, %r8
	and $1, %r8
	shl $11, %r8
	mov $7, %eax
	xor %ecx, %ecx
	cpuid
	mov %cr4, %r9
	test $0x80, %ebx
	jz .Lno_smep
	or $0x100000, %r9
.Lno_smep:
	test $0x200000, %ebx
	jz .Lno_smap
	or $0x200000, %r9
.Lno_smap:
	mov %r9, %cr4
	mov $0xC0000080, %ecx
	rdmsr
	or %r8, %rax
	wrmsr
	/* Unified GDT adoption (T24): lgdt this CPU's BSP-built GDT
	 * copy (slots patched by BSP), far-reload CS 0x08 (code64 in
	 * every copy, so the shared IDT gates work unmodified), reload
	 * data segments 0x10, then ltr with this CPU's TSS selector
	 * (0x28 + lapic_id*16) computed from the LAPIC ID register.
	 * The transition GDT above is only used to reach long mode;
	 * its TSS descriptor storage is now unused padding. */
	mov ap_gdt_base_slot, %rax
	mov %rax, gdt_desc_unified+2
	mov ap_gdt_limit_slot, %rax
	movw %ax, gdt_desc_unified
	lgdt gdt_desc_unified
	/* CS reload deferred to the first interrupt (T24): QEMU
	 * far-jump/lret CS loads #GP with this descriptor while IDT
	 * gate CS loads work. Execution continues on the cached blob
	 * code64 CS (0x18); isr_dispatch rewrites saved CS 0x18->0x08
	 * so the first iretq lands on the unified code64. */
long_start2:
	movw $0x10, %ax
	movw %ax, %ds
	movw %ax, %es
	movw %ax, %ss
	mov $0xFEE00020, %ecx
	movl (%rcx), %eax
	shr $24, %eax
	shl $4, %eax
	add $0x28, %eax
	ltr %ax
	/* Per-CPU GS base for syscall entry scratch (T54). */
	mov ap_gs_base_slot, %rax
	test %rax, %rax
	jz 1f
	mov %rax, %rdx
	shr $32, %rdx
	mov $0xC0000101, %ecx
	wrmsr
1:	mov ap_stack_slot, %rsp
	/* Load the BSP IDT (slots patched by BSP): without this the AP
	 * has the reset-state IDTR and the first interrupt triple-faults. */
	mov ap_idt_base_slot, %rax
	mov %rax, idt_desc+2
	mov ap_idt_limit_slot, %rax
	movw %ax, idt_desc
	lidt idt_desc
	mov ap_entry_slot, %rax
	call *%rax
1:	cli
	hlt
	jmp 1b

	.align 8
gdt:
	.quad 0
	.word 0xFFFF
	.word 0
	.byte 0
	.byte 0x9A                          /* code32 (transition CS) */
	.byte 0xCF
	.byte 0
	.word 0xFFFF
	.word 0
	.byte 0
	.byte 0x92                          /* data32 */
	.byte 0xCF
	.byte 0
	.word 0
	.word 0
	.byte 0
	.byte 0x9A                          /* code64 */
	.byte 0x20
	.byte 0
	.word 0
	.word 0
	.byte 0
	.byte 0x92                          /* data64 */
	.byte 0
	.byte 0
tss_desc:
	.word 0
	.word 0
	.byte 0
	.byte 0
	.byte 0
	.byte 0
	.word 0
	.word 0
	.byte 0
	.byte 0
	.byte 0
	.byte 0
gdtdesc:
	.word 55
	.long gdt

	/* Patch slots at fixed blob offsets (see header comment). */
	.fill 0x1F8 - (. - _start), 1, 0
	.globl ap_entry_slot
ap_entry_slot:
	.quad 0
	.globl ap_cr3_slot
ap_cr3_slot:
	.quad 0
	.globl ap_stack_slot
ap_stack_slot:
	.quad 0
	.globl ap_idt_base_slot
ap_idt_base_slot:
	.quad 0
	.globl ap_idt_limit_slot
ap_idt_limit_slot:
	.quad 0
	.globl ap_tss_slot
ap_tss_slot:
	.quad 0
idt_desc:
	.word 0
	.quad 0

	.align 8
	.globl ap_gdt_base_slot
ap_gdt_base_slot:
	.quad 0
	.globl ap_gdt_limit_slot
ap_gdt_limit_slot:
	.quad 0

	.globl gdt_desc_unified
gdt_desc_unified:
	.word 0
	.quad 0

	.align 8
	.globl ap_gs_base_slot
ap_gs_base_slot:                        /* +0x258: per-CPU GS scratch VA (T54) */
	.quad 0

	/* (CS reload after lgdt uses push/retf in long_start; the
	 * immediate ljmp form is not encodable in .code64.) */

	.section .note.GNU-stack, "", @progbits
