ENTRY(_start)

MEMORY
{
    BOOT (rx) : ORIGIN = 0x00000000, LENGTH = 60K
    WORK (rw) : ORIGIN = 0x0000f000, LENGTH = 4K
}

SECTIONS
{
    .text : { KEEP(*(.text.start)) *(.text .text.*) } > BOOT
    .rodata : { *(.rodata .rodata.* .srodata .srodata.*) } > BOOT
    .data : { *(.data .data.* .sdata .sdata.*) } > BOOT
    .bss (NOLOAD) : {
        . = ALIGN(4);
        __bss_start = .;
        *(.bss .bss.* .sbss .sbss.* COMMON)
        . = ALIGN(4);
        __bss_end = .;
    } > WORK
    __stack_top = ORIGIN(WORK) + LENGTH(WORK);
    ASSERT(_start == ORIGIN(BOOT), "reset entry must be at address zero")
    ASSERT(__bss_end + 1024 <= __stack_top, "insufficient stack space")
}
