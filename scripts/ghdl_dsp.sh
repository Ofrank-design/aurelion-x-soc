#!/usr/bin/env bash
# Export the unmodified fir-iir-equalizer VHDL (ip/) as Verilog through the Yosys GHDL plugin: <outdir>/eq_top.v
# GHDL's own `--synth --out=verilog` is NOT used: it mis-translates this design (fails the upstream vectors).
# Ubuntu's yosys-plugin-ghdl looks for VHDL libraries in /usr/lib/ghdl/gcc; the mcode package ships them in
# /usr/lib/ghdl/mcode, so a symlink is created when missing (needs root or sudo).
set -euo pipefail
cd "$(dirname "$0")/.."
O=${1:-build/dsp}; mkdir -p "$O"
if [ ! -e /usr/lib/ghdl/gcc ] && [ -d /usr/lib/ghdl/mcode ]; then
    (ln -s /usr/lib/ghdl/mcode /usr/lib/ghdl/gcc 2>/dev/null || sudo ln -s /usr/lib/ghdl/mcode /usr/lib/ghdl/gcc)
fi
R=ip/fir-iir-equalizer/rtl
yosys -q -m ghdl -p "ghdl --std=08 $R/eq_coeffs_pkg.vhd $R/fir4.vhd $R/biquad.vhd $R/eq_top.vhd -e eq_top; proc; opt; write_verilog -noattr $O/eq_top.v"
echo "exported $O/eq_top.v ($(wc -l < $O/eq_top.v) lines)"
