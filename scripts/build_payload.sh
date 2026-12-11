#!/usr/bin/env bash
# build_payload.sh [outdir]: fw/boot/payload.c -> <outdir>/payload.bin linked at 0x10001800 (entry = first byte). The payload starts with
# a stub that sets sp, so it needs nothing from the boot ROM.
set -euo pipefail
O=${1:-build/boot}; SRC=${2:-payload}; X=${CROSS:-riscv64-unknown-elf-}
cd "$(dirname "$0")/.."; mkdir -p "$O"
F="-march=rv32i_zicsr -mabi=ilp32 -mno-relax"
# Payload start stub: own trap vector (the ROM one would report a failure), own stack, then the C entry.
{
cat <<'S'
    .section .text.entry
    .globl _pstart
_pstart:
    la  t0, ptrap
    csrw mtvec, t0
    li  sp, 0x10004000
    j   payload_main_c
    .balign 4
S
sed -n '/^trap_entry:/,/^    mret/p' fw/lib/crt0.S | sed 's/^trap_entry:/ptrap:/'
} > "$O/payload_start.S"
sed 's/payload_main/payload_main_c/g' fw/boot/$SRC.c | sed 's/section(".text.entry")/section(".text.main")/' > "$O/${SRC}_c.c"
sed 's/KEEP(\*(.text.entry))/KEEP(*(.text.entry)) *(.text.main)/; s/payload_main/_pstart/' fw/boot/payload.ld > "$O/$SRC.ld"
${X}gcc $F -Os -Wall -Wextra -ffreestanding -fno-builtin -nostdlib -fno-pic -Ifw/include -Ifw/tests -T "$O/$SRC.ld" "$O/payload_start.S" "$O/${SRC}_c.c" -o "$O/$SRC.elf" -Wl,--no-relax -Wl,-m,elf32lriscv
${X}objcopy -O binary "$O/$SRC.elf" "$O/$SRC.bin"
echo "built $O/$SRC.bin ($(stat -c %s $O/$SRC.bin) bytes)"
