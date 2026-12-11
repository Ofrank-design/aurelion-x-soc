# Out-of-context synthesis and timing report for eq_top.
#
#   vivado -mode batch -source scripts/vivado_synth.tcl -tclargs <part> <clk_period_ns>
#
# Example: vivado -mode batch -source scripts/vivado_synth.tcl -tclargs xc7a35tcpg236-1 10.0
# Needs Vivado with the target device installed. Reports go to build/vivado/.

if {$argc < 1} {
  puts "usage: -tclargs <part> [clk_period_ns]"
  exit 1
}
set part   [lindex $argv 0]
set period [expr {$argc > 1 ? [lindex $argv 1] : 10.0}]
set out    build/vivado
file mkdir $out

read_vhdl -vhdl2008 [list rtl/eq_coeffs_pkg.vhd rtl/fir4.vhd rtl/biquad.vhd rtl/eq_top.vhd]

synth_design -top eq_top -part $part -mode out_of_context
create_clock -name clk -period $period [get_ports clk]

report_utilization    -file $out/utilization_synth.rpt
report_timing_summary -file $out/timing_synth.rpt -delay_type min_max -max_paths 10
report_drc            -file $out/drc_synth.rpt

opt_design
place_design
route_design
report_utilization    -file $out/utilization_impl.rpt
report_timing_summary -file $out/timing_impl.rpt -delay_type min_max -max_paths 10
write_checkpoint -force $out/eq_top_routed.dcp

set wns [get_property SLACK [get_timing_paths -max_paths 1 -setup]]
puts "worst setup slack: $wns ns"
if {$wns < 0} { puts "TIMING NOT MET"; exit 2 }
