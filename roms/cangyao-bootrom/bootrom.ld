OUTPUT_ARCH(riscv)
ENTRY(_start)

MEMORY
{
    ROM (rx) : ORIGIN = 0x00000000, LENGTH = 0x4000
    ROMDATA (rw) : ORIGIN = 0x08030000, LENGTH = 0x1000
}

SECTIONS
{
    .text :
    {
        KEEP(*(.text.start))
        *(.text .text.*)
        *(.rodata .rodata.*)
    } > ROM
    .data : AT(ADDR(.text) + SIZEOF(.text))
    {
        __data_start = .;
        *(.data .data.*)
        __data_end = .;
    } > ROMDATA
    __data_load = LOADADDR(.data);
    .bss (NOLOAD) :
    {
        __bss_start = .;
        *(.sbss .sbss.* .bss .bss.* COMMON)
        __bss_end = .;
    } > ROMDATA
    /DISCARD/ : { *(.comment .note .eh_frame .riscv.attributes) }
    ASSERT(SIZEOF(.text) + SIZEOF(.data) <= LENGTH(ROM), "BootROM exceeds 16 KiB")
    ASSERT(__bss_end <= ORIGIN(ROMDATA) + LENGTH(ROMDATA), "BootROM data exceeds its SRAM slot")
    ASSERT(ORIGIN(ROMDATA) + LENGTH(ROMDATA) <= 0x08031000, "BootROM data overlaps its stack")
}
