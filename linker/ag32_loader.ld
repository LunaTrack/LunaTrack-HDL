/*
 * AG32 SRAM flash loader (src/loader). The C5 writes the binary to 0x20000000
 * and resumes the hart there, so .text.entry comes first and every section is
 * loaded in place. Must match src/include/loader/flash_loader_mailbox.hpp:
 * image at most 8 KiB, mailbox at 0x20002000, stack top at 0x20005000.
 */

MEMORY
{
  LOADER (rwx) : ORIGIN = 0x20000000, LENGTH = 8K
}

OUTPUT_ARCH("riscv")
ENTRY(_start)

SECTIONS
{
  .text : ALIGN(4) {
    KEEP(*(.text.entry))
    *(.text*)
    *(.rodata*)
    *(.srodata*)
    . = ALIGN(4);
  } >LOADER

  .data : ALIGN(4) {
    *(.data*)
    *(.sdata*)
    . = ALIGN(4);
  } >LOADER

  .bss (NOLOAD) : ALIGN(4) {
    __bss_start = .;
    *(.bss*)
    *(.sbss*)
    *(COMMON)
    . = ALIGN(4);
    __bss_end = .;
  } >LOADER

  /DISCARD/ : {
    *(.eh_frame*)
    *(.comment)
    *(.riscv.attributes)
  }

  __stack_top = 0x20005000;
}
