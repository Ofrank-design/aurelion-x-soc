#!/usr/bin/env bash
# RTL mutation check for rtl/periph/wdt_regs.sv and its SoC wiring. Each mutant must fail `make i7-wdt-sim`. Files restored afterwards.
set -u; cd "$(dirname "$0")/.."
F=rtl/periph/wdt_regs.sv; S=rtl/soc/aurelion_soc.sv; cp $F /tmp/wdt.bak; cp $S /tmp/soc_wdt.bak
mut() { local name=$1 file=$2 pat=$3 rep=$4
    [ -z "${ONLY:-}" ] || [[ $name =~ $ONLY ]] || return
    cp /tmp/wdt.bak $F; cp /tmp/soc_wdt.bak $S
    python3 - "$file" "$pat" "$rep" <<'P' || { echo "PATTERN-MISS: $name"; return; }
import sys; f,a,b=sys.argv[1:]; s=open(f).read()
if s.count(a)!=1: sys.exit(1)
open(f,'w').write(s.replace(a,b,1))
P
    make i7-wdt-sim >/dev/null 2>&1 && echo "SURVIVED: $name" || echo "caught:   $name"
}
mut wrong_key_reloads      $F "wire feed_ok = wr_feed && reg_wstrb == 4'hF && reg_wdata == FEED_KEY;" "wire feed_ok = wr_feed;"
# EXPECTED TO SURVIVE: a CPU store cannot make a partial strobe carry the full key (sb/sh replicate the data lanes). Defends against a DMA master only.
mut partial_feed_reloads   $F "wire feed_ok = wr_feed && reg_wstrb == 4'hF && reg_wdata == FEED_KEY;" "wire feed_ok = wr_feed && reg_wdata == FEED_KEY;"
mut feed_never_reloads     $F "else if (feed_ok && en) cnt <= load;" "else if (1'b0) cnt <= load;"
mut load_writable_when_armed $F "wire load_ok = wr_load && !en &&" "wire load_ok = wr_load &&"
mut load_min_not_checked   $F "reg_wstrb == 4'hF && reg_wdata >= 32'd16;" "reg_wstrb == 4'hF;"
mut en_can_clear           $F "if (wr_ctrl && reg_wstrb[0] && reg_wdata[0] && !en) begin en <= 1; cnt <= load; end" "if (wr_ctrl && reg_wstrb[0] && !en) begin en <= reg_wdata[0]; cnt <= load; end else if (wr_ctrl && reg_wstrb[0]) en <= reg_wdata[0];"
mut counter_runs_disarmed  $F "else if (en && cnt != 0) cnt <= cnt - 1;" "else if (cnt != 0) cnt <= cnt - 1;"
mut off_by_16              $F "if (wr_ctrl && reg_wstrb[0] && reg_wdata[0] && !en) begin en <= 1; cnt <= load; end" "if (wr_ctrl && reg_wstrb[0] && reg_wdata[0] && !en) begin en <= 1; cnt <= load + 16; end"
mut cause_not_set          $F "str <= RST_STRETCH[\$bits(str)-1:0]; cause <= 1;" "str <= RST_STRETCH[\$bits(str)-1:0];"
mut cause_cleared_by_reset $F "always_ff @(posedge clk or negedge por_n) begin
        if (!por_n) begin cause <= 0;" "always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin cause <= 0;"
mut cause_not_w1c          $F "reg_wstrb[0] && reg_wdata[0]) cause <= 0;" "reg_wstrb[0]) cause <= 0;"
mut reset_count_stuck      $F "if (nrst != 8'hFF) nrst <= nrst + 1;" ";"
mut badfeed_not_counted    $F "if (wr_feed && !feed_ok && badfeed != 8'hFF) badfeed <= badfeed + 1;" ";"
mut feed_error_missing     $F "WDT_FEED[11:2]: if (reg_wstrb != 4'hF || reg_wdata != FEED_KEY) reg_werr = 1;" "WDT_FEED[11:2]: ;"
mut feed_readable          $F "WDT_FEED[11:2]:    reg_rerr = 1;" "WDT_FEED[11:2]:    reg_rdata = 32'h5EEDF00D;"
mut reset_too_short        $F "parameter int          RST_STRETCH = 8" "parameter int          RST_STRETCH = 2"
mut soc_reset_not_applied  $S "wire  sys_arst_n = arst_n & ~wdt_rst;" "wire  sys_arst_n = arst_n;"
mut router_not_reset       $S ".rst_n(sys_arst_n)," ".rst_n(arst_n),"
cp /tmp/wdt.bak $F; cp /tmp/soc_wdt.bak $S; make i7-wdt-sim >/dev/null 2>&1; git diff --quiet -- $S && echo "restored soc"
