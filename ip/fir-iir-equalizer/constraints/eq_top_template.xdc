## Template timing constraints for eq_top. Not tied to any board.
##
## 1. Pick the real clock from your board and replace the period.
## 2. Add the pin assignments (LOC / IOSTANDARD) for your board once the
##    sample source and sink are wrapped around eq_top.
##
## eq_top has no clocked I/O of its own, so a bare out-of-context run only
## needs the clock constraint.

create_clock -name clk -period 10.000 [get_ports clk]   ;# 100 MHz placeholder

## When eq_top is placed in a larger design, sample_in / sample_in_valid and
## sample_out / sample_out_valid should come from and go to registers in the
## same clock domain, so no extra I/O delay constraints are needed here.
