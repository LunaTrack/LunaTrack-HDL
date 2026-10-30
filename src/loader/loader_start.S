/*
 * Entry of the AG32 SRAM flash loader. The C5 resumes the hart here, at the
 * first byte of the image (linker/ag32_loader.ld places .text.entry first).
 * Interrupts stay disabled as they are out of reset.
 */

    .section .text.entry, "ax"
    .globl _start
_start:
    csrci mstatus, 0x8
    la sp, __stack_top

    /* Clear .bss; the image carries .data in place, since it is loaded into SRAM. */
    la t0, __bss_start
    la t1, __bss_end
1:
    bgeu t0, t1, 2f
    sw zero, 0(t0)
    addi t0, t0, 4
    j 1b
2:
    j loader_main
