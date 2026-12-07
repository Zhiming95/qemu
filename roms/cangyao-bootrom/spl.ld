OUTPUT_ARCH(riscv)
ENTRY(_spl_start)

MEMORY
{
    SPLRAM (rwx) : ORIGIN = 0x08000000, LENGTH = 0x30000
}

SECTIONS
{
    .text :
    {
        KEEP(*(.text.start))
        *(.text .text.*)
        *(.rodata .rodata.*)
    } > SPLRAM
    .data :
    {
        *(.data .data.*)
    } > SPLRAM
    .bss (NOLOAD) :
    {
        . = ALIGN(8);
        __bss_start = .;
        *(.sbss .sbss.* .bss .bss.* COMMON)
        . = ALIGN(8);
        __bss_end = .;
    } > SPLRAM
    __spl_image_end = .;
    /DISCARD/ : { *(.comment .note .eh_frame .riscv.attributes) }
    ASSERT(__spl_image_end <= ORIGIN(SPLRAM) + LENGTH(SPLRAM), "SPL exceeds 192 KiB")
    ASSERT((__bss_start & 7) == 0 && (__bss_end & 7) == 0, "SPL BSS is not 8-byte aligned")
    ASSERT(ORIGIN(SPLRAM) + LENGTH(SPLRAM) <= 0x08030000, "SPL overlaps BootROM data")
    ASSERT(0x08030000 + 0x1000 <= 0x08031000, "BootROM data overlaps BootROM stack")
    ASSERT(0x08033000 <= 0x0803b000, "BootROM stack overlaps SPL stack")
    ASSERT(0x0803b000 <= 0x0803f000, "SPL stack overlaps hart mailboxes")
    ASSERT(0x0803f000 + 8 * 64 <= 0x08040000, "hart mailboxes exceed SRAM")
}
