/*
 * AG32 linker script that reserves the upper half of SRAM for the FPGA.
 *
 * The FPGA capture pipeline writes the upper 64 KiB of AG32 SRAM through AHB:
 *   MCU:  0x20000000 - 0x2000FFFF
 *   FPGA: 0x20010000 - 0x2001FFFF
 *
 * This is intentionally project-owned. Selected for all firmware environments
 * in platformio.ini; the SDK linker scripts are left unchanged.
 */

PROVIDE(FLASH_BASE = 0x80000000);
PROVIDE(FLASH_SIZE = 16M);
PROVIDE(OPTBY_BASE = 0x81000000);
PROVIDE(OPTBY_SIZE = 256);
PROVIDE(ITIM_BASE  = 0x10000000);
PROVIDE(ITIM_SIZE  = 16K);
PROVIDE(SRAM_BASE  = 0x20000000);
/* Keep the upper 64 KiB exclusively available to the FPGA capture pipeline. */
SRAM_SIZE = 64K;
PROVIDE(ROM_BASE   = 0x00010000);
PROVIDE(ROM_SIZE   = 8K);

MEMORY
{
  ROM   (rx)  : ORIGIN = ROM_BASE,   LENGTH = ROM_SIZE
  FLASH (rx)  : ORIGIN = FLASH_BASE, LENGTH = FLASH_SIZE
  SRAM  (rwx) : ORIGIN = SRAM_BASE,  LENGTH = SRAM_SIZE
  ITIM  (rwx) : ORIGIN = ITIM_BASE,  LENGTH = ITIM_SIZE
}

PROVIDE(__boot_addr = FLASH_BASE);
ASSERT(__boot_addr >= FLASH_BASE && __boot_addr < FLASH_BASE + FLASH_SIZE,
       "Wrong FLASH rodata boot address");

REGION_ALIAS("REGION_TEXT", FLASH);
REGION_ALIAS("REGION_EXEC", FLASH);
REGION_ALIAS("REGION_DATA", SRAM);
REGION_ALIAS("REGION_RODATA", FLASH);

OUTPUT_ARCH("riscv")
ENTRY(_start)

SECTIONS
{
  PROVIDE(__stack_pointer$ = SRAM_BASE + SRAM_SIZE);
  . = __boot_addr;

  .text.init __boot_addr : ALIGN(4) {
    *(.text.entry)
    *(.text.init)
    *(.text.init.*)
    . = ALIGN(4);
  } >REGION_TEXT

  .text.itim : ALIGN(4) {
    *(.text.itim);
    *(.text.itim.*);
    . = ALIGN(4);
  } >ITIM AT >REGION_TEXT
  __itim_text_lma  = LOADADDR(.text.itim);
  __itim_text_vma  = ADDR(.text.itim);
  __itim_text_size = __itim_text_lma == __itim_text_vma ? 0 : SIZEOF(.text.itim);

  .text.sram : ALIGN(4) {
    *(.text.sram);
    *(.text.sram.*);
    . = ALIGN(4);
  } >SRAM AT >REGION_TEXT
  __sram_text_lma  = LOADADDR(.text.sram);
  __sram_text_vma  = ADDR(.text.sram);
  __sram_text_size = __sram_text_lma == __sram_text_vma ? 0 : SIZEOF(.text.sram);

  .flash : ALIGN(4) {
    *(.flash);
    *(.flash.*);
    . = ALIGN(4);
  } >FLASH

  .text : ALIGN(4) {
    *(.text*)
    . = ALIGN(4);
  } >REGION_EXEC AT >REGION_TEXT
  __exec_text_lma  = LOADADDR(.text);
  __exec_text_vma  = ADDR(.text);
  __exec_text_size = __exec_text_lma == __exec_text_vma ? 0 : SIZEOF(.text);

  .preinit_array : ALIGN(4) {
    PROVIDE_HIDDEN (__preinit_array_start = .);
    KEEP (*(.preinit_array*))
    PROVIDE_HIDDEN (__preinit_array_end = .);
  } >REGION_EXEC AT >REGION_TEXT

  .init_array : ALIGN(4) {
    PROVIDE_HIDDEN (__init_array_start = .);
    KEEP (*(SORT(.init_array.*)))
    KEEP (*(.init_array*))
    PROVIDE_HIDDEN (__init_array_end = .);
  } >REGION_EXEC AT >REGION_TEXT

  .fini_array : ALIGN(4) {
    PROVIDE_HIDDEN (__fini_array_start = .);
    KEEP (*(SORT(.fini_array.*)))
    KEEP (*(.fini_array*))
    PROVIDE_HIDDEN (__fini_array_end = .);
  } >REGION_EXEC AT >REGION_TEXT

  .data : ALIGN(4) {
    *(.data*);
    *(.got*);
    . = ALIGN(4);
  } >REGION_DATA AT >REGION_TEXT
  __data_lma  = LOADADDR(.data);
  __data_vma  = ADDR(.data);
  __data_size = __data_lma == __data_vma ? 0 : SIZEOF(.data);

  .rodata : ALIGN(4) {
    *(.rodata*);
    . = ALIGN(4);
  } >REGION_RODATA AT >REGION_TEXT
  __rodata_lma  = LOADADDR(.rodata);
  __rodata_vma  = ADDR(.rodata);
  __rodata_size = __rodata_lma == __rodata_vma ? 0 : SIZEOF(.rodata);

  .sdata : ALIGN(4) {
    __global_pointer$ = . + 0x800;
    *(.sdata* .srodata*)
    . = ALIGN(4);
  } >REGION_DATA AT >REGION_TEXT
  __sdata_lma  = LOADADDR(.sdata);
  __sdata_vma  = ADDR(.sdata);
  __sdata_size = __sdata_lma == __sdata_vma ? 0 : SIZEOF(.sdata);

  .bss : ALIGN(4) {
    *(.bss*)
    *(COMMON)
    . = ALIGN(4);
  } >REGION_DATA
  __bss_vma  = ADDR(.bss);
  __bss_size = SIZEOF(.bss);

  .sbss : ALIGN(4) {
    *(.sbss*)
    . = ALIGN(4);
  } >REGION_DATA
  __sbss_vma = ADDR(.sbss);
  __sbss_size = SIZEOF(.sbss);

  .noinit (NOLOAD) : ALIGN(4) {
    *(.noinit*)
    . = ALIGN(4);
  } >REGION_DATA

  .tdata : ALIGN(4) {
    _tls_data = .;
    *(.tdata*)
    . = ALIGN(4);
  } >REGION_DATA AT >REGION_TEXT

  /* End of the flash image: .tdata is the last section loaded from flash, so
     the .bin spans __boot_addr to here. src/app/build_identity.cpp hashes this
     range for the HELLO version, and scripts/ag32_release.sh checks it against
     the .bin size. */
  __flash_image_end = LOADADDR(.tdata) + SIZEOF(.tdata);

  .tbss : ALIGN(4) {
    *(.tbss*)
    . = ALIGN(4);
  } >REGION_DATA

  . = ALIGN(4);
  end = .;
  __malloc_start = .;

  PROVIDE(__stack_size = 0x1000);
  .stack : {
    ASSERT((__malloc_start + __stack_size < SRAM_BASE + SRAM_SIZE),
           "Error: Not enough SRAM for stack");
  }
}
