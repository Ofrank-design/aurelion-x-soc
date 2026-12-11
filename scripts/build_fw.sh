#!/usr/bin/env bash
# build_fw.sh <test_name> [outdir]: fw/tests/<test>.c -> <outdir>/<test>.hex (+ .elf, .dis)
set -euo pipefail
T=$1; O=${2:-build/fw}; N=$(basename $T); X=${CROSS:-riscv64-unknown-elf-}
cd "$(dirname "$0")/.."
mkdir -p "$O"
F="-march=rv32i_zicsr -mabi=ilp32 -mno-relax"
${X}gcc $F -Os -Wall -Wextra -Wno-array-bounds -ffreestanding -fno-builtin -nostdlib -fno-pic -fno-tree-loop-distribute-patterns \
    -Ifw/include ${EXTRA_INC:+-I$EXTRA_INC} -T fw/lib/link.ld fw/lib/crt0.S $([ -f fw/$T.c ] && echo fw/$T.c || echo fw/tests/$T.c) -o $O/$N.elf -Wl,--no-relax -Wl,-m,elf32lriscv 2>&1
${X}objcopy -O binary $O/$N.elf $O/$N.bin
python3 ip/rv32i-soc/tools/bin2hex.py $O/$N.bin $O/$N.hex
${X}objdump -d $O/$N.elf > $O/$N.dis
echo "built $O/$N.hex ($(stat -c %s $O/$N.bin) bytes)"
