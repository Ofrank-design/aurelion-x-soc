#!/usr/bin/env bash
# RTL mutation check for rtl/periph/bootctl_regs.sv. Each mutant must fail `make boot-ctl-sim` or the rollback scenario. File restored afterwards.
set -u; cd "$(dirname "$0")/.."
F=rtl/periph/bootctl_regs.sv; cp $F /tmp/bootctl.bak
mut() { local name=$1 pat=$2 rep=$3
    cp /tmp/bootctl.bak $F
    python3 - "$F" "$pat" "$rep" <<'P' || { echo "PATTERN-MISS: $name"; cp /tmp/bootctl.bak $F; return; }
import sys; f,a,b=sys.argv[1:]; s=open(f).read()
if s.count(a)!=1: sys.exit(1)
open(f,'w').write(s.replace(a,b,1))
P
    local c=0
    make boot-ctl-sim >/dev/null 2>&1 || c=1
    if [ $c = 0 ]; then make $PWD/build/boot/vobj0/tb_boot_v >/dev/null 2>&1; build/boot/vobj0/tb_boot_v +HEX=build/boot/bootrom.hex +SCN=build/boot/rollback 2>&1 | grep -q '^PASS' || c=1; fi
    [ $c = 1 ] && echo "caught:   $name" || echo "SURVIVED: $name"
}
mut rollback_can_decrease  " || (reg_wdata < roll);" ";"
mut rollback_ignores_lock  "reg_werr = locked || (reg_wstrb != 4'hF) || (reg_wdata < roll);" "reg_werr = (reg_wstrb != 4'hF) || (reg_wdata < roll);"
mut lock_not_sticky        "if (wa == BOOTCTL_LOCK[11:2] && reg_wdata[0]) locked <= 1'b1;" "if (wa == BOOTCTL_LOCK[11:2]) locked <= reg_wdata[0];"
mut reason_ignores_lock    "reg_werr = locked || (reg_wstrb != 4'hF);" "reg_werr = (reg_wstrb != 4'hF);"
mut rollback_cleared_by_reset "always_ff @(posedge clk) if (reg_wr && !reg_werr && wa == BOOTCTL_ROLLBACK[11:2]) roll <= reg_wdata;" "always_ff @(posedge clk or negedge rst_n) if (!rst_n) roll <= ROLLBACK_INIT; else if (reg_wr && !reg_werr && wa == BOOTCTL_ROLLBACK[11:2]) roll <= reg_wdata;"
cp /tmp/bootctl.bak $F; make boot-ctl-sim >/dev/null 2>&1; git diff --quiet -- $F && echo "restored"
