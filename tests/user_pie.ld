/* user_pie.ld — link layout for the ET_DYN/PIE acceptance test
 * (tests/user_pie.vl, ROADMAP T42): base 0, loaded at a
 * loader-chosen bias. Read-only PT_LOAD includes .dynamic,
 * .got and .data.rel.ro so RELATIVE relocs can be applied. */
PHDRS
{
    text PT_LOAD FLAGS(5);
    data PT_LOAD FLAGS(6);
    dynamic PT_DYNAMIC;
}
ENTRY(_start)
SECTIONS
{
    . = 0;
    .text : {
        *(.text*)
        *(.rodata*)
    } :text
    . = ALIGN(0x1000);
    .dynamic : {
        *(.dynamic)
    } :data :dynamic
    .got : {
        *(.got*)
    } :data
    .data.rel.ro : {
        *(.data.rel.ro*)
    } :data
    .data : {
        *(.data*)
    } :data
    .bss : {
        *(.bss*)
        *(COMMON)
    } :data
}
