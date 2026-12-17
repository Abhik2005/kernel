/*
 * boot.S — Multiboot2 entry stub (adapted from
 * C:\projects\easylang\examples\kernel_hello\boot.S, plus ROADMAP M1
 * .bss zeroing between __bss_start/__bss_end from linker.ld).
 *
 * Boot protocol contract (Multiboot2, and QEMU's PVH loader): control
 * arrives in 32-bit protected mode, flat 32-bit segments, paging
 * disabled, stack unspecified, interrupts off. This stub:
 *
 *   1. installs a kernel-owned 32-bit stack,
 *   2. zeroes .bss (__bss_start..__bss_end) — never rely on the loader,
 *   3. builds identity page tables mapping the first 1 GiB with 2 MiB
 *      pages (covers the 1 MiB kernel image and the VGA buffer), plus
 *      the same PD aliased at the higher half (PML4[511]),
 *   4. enables PAE + long mode (EFER.LME) and paging,
 *   5. far-jumps through the 64-bit code segment into long mode at the
 *      low identity address, then jumps to the high-VA entry stub,
 *   6. installs a 16-byte-aligned 64-bit stack (high VA) and calls
 *      `kmain`, then halts forever if it returns.
 *
 * Higher-half note (M16): kernel VMA = 0xFFFF800000100000, LMA =
 * 0x100000. All symbol references in the 32-bit phase below use
 * (symbol - 0xFFFFFFFF80000000) physical addresses; the identity
 * map is retained alongside the high alias so phys-addressed
 * buffers (PMM pages, MMIO, MB info) keep working at low VA.
 */

	.section .multiboot2, "a"
	.align 8
	.globl multiboot2_header
multiboot2_header:
	.long 0xE85250D6                  /* Multiboot2 magic */
	.long 0                           /* architecture: i386 (protected) */
	.long multiboot2_header_end - multiboot2_header
	.long -(0xE85250D6 + (multiboot2_header_end - multiboot2_header))
	/* End tag */
	.short 0                          /* type: end */
	.short 0                          /* flags */
	.long 8                           /* size */
multiboot2_header_end:

	/* PVH ELF note for QEMU `-kernel` (XEN_ELFNOTE_PHYS32_ENTRY = 18,
	 * owner "Xen", desc = physical entry address). */
	.section .note.pvh, "a", @note
	.align 4
	.long 4                           /* namesz: "Xen\0" */
	.long 8                           /* descsz: one 64-bit address */
	.long 18                          /* XEN_ELFNOTE_PHYS32_ENTRY */
	.ascii "Xen\0"
	.quad _start - 0xFFFFFFFF80000000

	.section .text._start, "ax"
	.globl _start
	.type _start, @function
	.code32
_start:
	cli
	mov $(kernel_stack_top - 0xFFFFFFFF80000000), %esp /* phys stack */
	and $-16, %esp

	/* Zero .bss (ROADMAP M1): globals emitted by the Velo compiler
	 * assume zero-initialisation; do not trust the loader to do it. */
	mov $(__bss_start - 0xFFFFFFFF80000000), %edi
	mov $(__bss_end - 0xFFFFFFFF80000000), %ecx
	sub %edi, %ecx                    /* ecx = byte count */
	xor %eax, %eax
	rep stosb

	/* Save the Multiboot2 information pointer (%ebx on entry) for
	 * kmain(mb_info) — %ebx is overwritten by the table setup below.
	 * Saved after the .bss clear; storage is in .data regardless. */
	mov $(mb_info_ptr - 0xFFFFFFFF80000000), %edx
	mov %ebx, (%edx)

	/* Identity-map the first 4 GiB with 2 MiB pages (T30):
	 *   PML4[0] -> PDPT[0..3] -> PD0..3[0..511] (2 MiB pages, present+writable). */
	mov $(page_tables - 0xFFFFFFFF80000000), %edi
	xor %eax, %eax
	mov $7168, %ecx                   /* 28 KiB of tables = 7168 dwords */
	rep stosl                         /* zero tables (32-bit stores) */

	mov $(page_tables - 0xFFFFFFFF80000000), %edx /* edx = PML4 base (phys) */
	mov %edx, %ebx
	add $4096, %ebx                   /* ebx = PDPT base */
	mov %ebx, (%edx)                  /* PML4[0] = PDPT */
	orl $0x03, (%edx)                 /* PML4[0] |= present+writable */
	mov %ebx, %edi
	add $4096, %edi                   /* edi = PD base */
	mov %edi, (%ebx)                  /* PDPT[0] = PD */
	orl $0x03, (%ebx)                 /* PDPT[0] |= present+writable */
	/* Higher-half alias (M16): spare page becomes PDPT_hi sharing
	 * the same PD; PML4[511] -> PDPT_hi maps phys 0..1 GiB also at
	 * 0xFFFFFFFF80000000. Registers: edx=PML4, ebx=PDPT, edi=PD. */
	mov %edi, %eax
	add $4096, %eax                   /* eax = PD1 */
	mov %eax, 8(%ebx)                 /* PDPT[1] = PD1 */
	orl $0x03, 8(%ebx)
	add $4096, %eax                   /* eax = PD2 */
	mov %eax, 16(%ebx)                /* PDPT[2] = PD2 */
	orl $0x03, 16(%ebx)
	add $4096, %eax                   /* eax = PD3 */
	mov %eax, 24(%ebx)                /* PDPT[3] = PD3 */
	orl $0x03, 24(%ebx)
	add $4096, %eax                   /* eax = spare page (PDPT_hi) */
	mov %edi, 4080(%eax)              /* PDPT_hi[510] = PD0 (VA bits 38:30) */
	orl $0x03, 4080(%eax)
	mov %eax, %ecx
	orl $0x03, %ecx
	mov %ecx, 4088(%edx)              /* PML4[511] = PDPT_hi */
	xor %ecx, %ecx                    /* i = 0..511 */
1:	mov %ecx, %eax
	shl $21, %eax                     /* i * 2 MiB */
	or $0x83, %eax                    /* present | writable | PS */
	mov %eax, (%edi, %ecx, 8)         /* 64-bit entries (scale 8!);
	                                     high dword already zeroed above.
	                                     Scale 4 packs dwords into entries
	                                     and corrupts the walk — that was
	                                     the real cause of the long-standing
	                                     QEMU transition xfail (see README). */
	inc %ecx
	cmp $512, %ecx
	jb 1b

	/* T30: fill PD1..PD3 (phys +1..3 GiB): esi = pd index. */
	mov %edi, %ebp
	add $4096, %ebp
	mov $1, %esi
.Lpd_fill:
	xor %ecx, %ecx
2:	mov %ecx, %eax
	shl $21, %eax
	mov %esi, %edx
	shl $30, %edx
	add %edx, %eax
	or $0x83, %eax
	mov %eax, (%ebp, %ecx, 8)
	inc %ecx
	cmp $512, %ecx
	jb 2b
	add $4096, %ebp
	inc %esi
	cmp $4, %esi
	jb .Lpd_fill

	/* Load the 64-bit GDT while still unpaged (register-indirect: the
	 * only operand form that encodes identically in 32-bit and 64-bit
	 * assembly), then enable PAE/long mode and paging. */
	mov $(gdtdesc - 0xFFFFFFFF80000000), %eax
	lgdt (%eax)

	/* Enable PAE, load CR3, set EFER.LME, enable paging (CR0.PG|PE). */
	mov $(page_tables - 0xFFFFFFFF80000000), %eax
	mov %eax, %cr3
	mov $0x20, %eax                   /* CR4.PAE (SMEP/SMAP set in long mode) */
	mov %eax, %cr4
	mov $0xC0000080, %ecx             /* IA32_EFER */
	rdmsr
	or $0x100, %eax                   /* EFER.LME (NXE gated in long mode) */
	wrmsr
	mov %cr0, %eax
	or $0x80000001, %eax              /* CR0.PG | CR0.PE */
	mov %eax, %cr0
	ljmp $0x08, $long_mode_start - 0xFFFFFFFF80000000 /* phys target */

	.code64
long_mode_start:
	/* Gated feature enable (T5): NXE iff CPUID.80000001:EDX.20,
	 * SMEP iff CPUID.7:EBX.7, SMAP iff CPUID.7:EBX.21. (Setting
	 * unsupported CR4 bits faults on QEMU's qemu64 model.) Max-leaf
	 * checks first (T90): older QEMU qemu64 models may return
	 * garbage EBX for leaf 7 when the max basic leaf is < 7, which
	 * would set bogus CR4 bits and #GP before serial init. */
	xor %eax, %eax
	cpuid
	mov %eax, %r10d                   /* r10d = max basic leaf */
	mov $0x80000000, %eax
	cpuid
	cmp $0x80000001, %eax
	jb .Lno_nx
	mov $0x80000001, %eax
	cpuid
	mov %edx, %r8d
	shr $20, %r8
	and $1, %r8
	shl $11, %r8                      /* r8 = EFER.NXE bit or 0 */
	jmp .Lhave_nx
.Lno_nx:
	xor %r8, %r8
.Lhave_nx:
	mov %cr4, %r9
	cmp $7, %r10d
	jb .Lskip_sms
	mov $7, %eax
	xor %ecx, %ecx
	cpuid
	test $0x80, %ebx
	jz .Lno_smep
	or $0x100000, %r9
.Lno_smep:
	test $0x200000, %ebx
	jz .Lno_smap
	or $0x200000, %r9
.Lno_smap:
.Lskip_sms:
	mov %r9, %cr4
	mov $0xC0000080, %ecx
	rdmsr
	or %r8, %rax
	wrmsr
	mov $0x10, %ax                    /* 0x10 = 64-bit data segment */
	mov %ax, %ds
	mov %ax, %es
	mov %ax, %ss
	/* Still at low identity VA here: pass mb_info (phys pointer
	 * value) in rdi, then jump to the high-VA stub via movabs. */
	mov $(mb_info_ptr - 0xFFFFFFFF80000000), %rax
	mov (%rax), %rdi                  /* arg1: Multiboot2 info pointer */
	movabs $high_entry, %rax
	jmp *%rax
high_entry:
	movabs $kernel_stack_top, %rsp    /* high VA stack top */
	and $-16, %rsp                    /* SysV 16-byte stack alignment */
	/* Randomize the stack-canary guard before any C/Velo frame
	 * exists (T51): tsc folded with a fixed odd constant. */
	rdtsc
	shl $32, %rdx
	or %rdx, %rax
	movabs $0xA5C3F17E9D2B4865, %rdx
	xor %rdx, %rax
	movabs $__stack_chk_guard, %rdx
	mov %rax, (%rdx)
	call kmain
1:	hlt
	jmp 1b
	.size _start, . - _start

	.section .data
	.align 8
gdt:
	.quad 0                           /* null descriptor */
	.quad 0x00209A0000000000          /* 64-bit code: base 0, limit 0 */
	.quad 0x0000920000000000          /* 64-bit data: base 0, limit 0 */
gdt_end:
gdtdesc:
	.word gdt_end - gdt - 1
	.long gdt - 0xFFFFFFFF80000000
	.globl mb_info_ptr
mb_info_ptr:
	.quad 0                           /* Multiboot2 info ptr, saved at _start */

	.section .bss
	.align 4096
	.globl page_tables
page_tables:
	.space 28672                      /* PML4 + PDPT + 4xPD + spare (T30) */

	.align 16
kernel_stack:
	.space 16384                      /* 16 KiB stack */
	.globl kernel_stack_top
kernel_stack_top:

	/* Stack-canary guard value (T51): -fstack-protector-strong
	 * (global guard model) reads __stack_chk_guard for every
	 * protected frame; randomized in high_entry before kmain.
	 * Lives in boot.o so even standalone TUs (panic_test) link. */
	.align 8
	.globl __stack_chk_guard
__stack_chk_guard:
	.space 8

	.section .note.GNU-stack, "", @progbits
