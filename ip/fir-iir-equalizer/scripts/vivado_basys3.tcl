# Full Basys 3 build: synthesis, implementation, reports, bitstream.
# Usage: vivado -mode batch -source scripts/vivado_basys3.tcl
# Exits non-zero if timing is not met.
set root [file normalize [file dirname [info script]]/..]
set out  $root/build/vivado
file mkdir $out
create_project -in_memory -part xc7a35tcpg236-1
read_vhdl -vhdl2008 [list \
  $root/rtl/eq_coeffs_pkg.vhd $root/rtl/fir4.vhd $root/rtl/biquad.vhd \
  $root/rtl/eq_top.vhd $root/rtl/i2s_eq_wrapper.vhd $root/rtl/eq_board_top.vhd]
read_xdc $root/constraints/basys3.xdc
synth_design -top eq_board_top -part xc7a35tcpg236-1
report_utilization    -file $out/util_synth.rpt
opt_design
place_design
route_design
report_utilization    -file $out/util_impl.rpt
report_timing_summary -file $out/timing.rpt -max_paths 10
report_drc            -file $out/drc.rpt
set wns [get_property SLACK [get_timing_paths -max_paths 1 -setup]]
puts "WNS = $wns ns"
if {$wns < 0} { puts "ERROR: timing not met"; exit 1 }
write_bitstream -force $out/eq_board_top.bit
