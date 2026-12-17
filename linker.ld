/* linker.ld — kernel link layout (ROADMAP M1/M16 higher-half).
 *
 * VMA = 0xFFFFFFFF80100000 (higher half), LMA = 0x100000 (1 MiB).
 * The FFFFFFFF80000000 base is required for -mcmodel=kernel
 * (32S relocations sign-extend correctly only from this base).
 * Only .text carries an explicit AT(0x100000); following sections
 * keep the same VMA-LMA delta per GNU ld rules. The Multiboot2
 * header sits at the start of .text (physical 0x100000, inside the
 * first 8 KiB of the image). Exports __bss_start/__bss_end (VMA,
 * for kernel code) and __kernel_end (VMA; PMM subtracts the HH
 * base to obtain the physical end).
 */
ENTRY(_start)
SECTIONS
{
    . = 0xFFFFFFFF80100000;
    .text : AT(0x100000) {
        *(.multiboot2)
        *(.text._start)
        *(.text*)
    }
    .rodata : {
        *(.rodata*)
    }
    /* Ring-3 user program blob (ring3.S): copied to a user VA at
     * runtime by ring3_test; linked here only as copy source. */
    .usertext : {
        *(.usertext)
    }
    .data : {
        *(.data*)
    }
    .bss : {
        __bss_start = .;
        *(COMMON)
        *(.bss*)
        __bss_end = .;
    }
    __kernel_end = .;
}
