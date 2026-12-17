/* user.ld — link layout for Velo userland ELFs (tests/user_*.vl).
 * Two PT_LOAD segments (M21/T5): text+rodata RX, data+bss RW (NX
 * applied by the loader for non-exec segments). */
PHDRS
{
    text PT_LOAD FLAGS(5);
    data PT_LOAD FLAGS(6);
}
ENTRY(_start)
SECTIONS
{
    . = 0x20000000;
    .text : {
        *(.text*)
        *(.rodata*)
    } :text
    . = ALIGN(0x1000);
    .data : {
        *(.data*)
    } :data
    .bss : {
        *(.bss*)
        *(COMMON)
    } :data
}
