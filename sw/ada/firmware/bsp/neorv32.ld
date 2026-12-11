OUTPUT_ARCH(riscv)
ENTRY(_start)
MEMORY {
  IMEM (rx)  : ORIGIN = 0x00000000, LENGTH = 32K
  DMEM (rwx) : ORIGIN = 0x80000000, LENGTH = 16K
}
SECTIONS {
  .text : {
    KEEP(*(.text.start))
    *(.text .text.*)
    *(.rodata .rodata.* .srodata .srodata.*)
    . = ALIGN(4);
    KEEP(*(.init_array .init_array.*))
    KEEP(*(.fini_array .fini_array.*))
  } > IMEM
  .data : {
    . = ALIGN(4);
    __data_start = .;
    __global_pointer$ = . + 0x800;
    *(.data .data.* .sdata .sdata.*)
    . = ALIGN(4);
    __data_end = .;
  } > DMEM AT > IMEM
  __data_load = LOADADDR(.data);
  .bss (NOLOAD) : {
    . = ALIGN(4);
    __bss_start = .;
    *(.bss .bss.* .sbss .sbss.* COMMON)
    . = ALIGN(4);
    __bss_end = .;
  } > DMEM
  __stack_top = ORIGIN(DMEM) + LENGTH(DMEM);
  __stack_bottom = __stack_top - 4096;
  ASSERT(__bss_end <= __stack_bottom, "DMEM overlaps reserved 4 KiB stack")
  ASSERT(LOADADDR(.data) + SIZEOF(.data) <= ORIGIN(IMEM) + LENGTH(IMEM), "IMEM overflow")
  /DISCARD/ : { *(.comment .note .eh_frame .eh_frame.*) }
}
