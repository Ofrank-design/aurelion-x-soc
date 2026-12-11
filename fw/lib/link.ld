OUTPUT_ARCH(riscv)
ENTRY(_start)
MEMORY
{
  ROM (rx)  : ORIGIN = 0x00000000, LENGTH = 16K
  RAM (rwx) : ORIGIN = 0x10000000, LENGTH = 16K
}
/* First 16 bytes of RAM are the test mailbox. */
SECTIONS
{
  .text : { KEEP(*(.text.start)) *(.text*) } > ROM
  .rodata : { *(.rodata*) . = ALIGN(4); } > ROM
  .data ORIGIN(RAM) + 16 : { _sdata = .; *(.data*) . = ALIGN(4); _edata = .; } > RAM AT > ROM
  _sidata = LOADADDR(.data);
  .bss (NOLOAD) : { _sbss = .; *(.bss*) *(COMMON) . = ALIGN(4); _ebss = .; } > RAM
  .noinit (NOLOAD) : { *(.noinit) . = ALIGN(4); } > RAM   /* survives reset in simulation; not zeroed by crt0 */
  _stack_top = ORIGIN(RAM) + LENGTH(RAM);
}
