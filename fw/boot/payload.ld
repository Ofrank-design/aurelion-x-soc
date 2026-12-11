OUTPUT_ARCH(riscv)
ENTRY(payload_main)
SECTIONS { . = 0x10001800; .text : { KEEP(*(.text.entry)) *(.text*) *(.rodata*) } }
