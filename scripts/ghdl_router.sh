#!/usr/bin/env bash
# Export the unmodified cdc-packet-router VHDL (ip/) as Verilog through the Yosys GHDL plugin: <outdir>/packet_router.v
# Same route and reasons as scripts/ghdl_dsp.sh (ADR-0007). Both clock domains stay in one netlist.
set -euo pipefail
cd "$(dirname "$0")/.."
O=${1:-build/noc}; mkdir -p "$O"
if [ ! -e /usr/lib/ghdl/gcc ] && [ -d /usr/lib/ghdl/mcode ]; then
    (ln -s /usr/lib/ghdl/mcode /usr/lib/ghdl/gcc 2>/dev/null || sudo ln -s /usr/lib/ghdl/mcode /usr/lib/ghdl/gcc)
fi
R=ip/cdc-packet-router/rtl
yosys -q -m ghdl -p "ghdl --std=08 $R/packages/router_types_pkg.vhd $R/cdc/cdc_bit_sync.vhd $R/cdc/cdc_gray_sync.vhd $R/cdc/reset_sync.vhd $R/fifo/async_fifo.vhd $R/router/packet_ingress.vhd $R/router/packet_egress.vhd $R/router/packet_router.vhd -e packet_router; proc; opt; write_verilog -noattr $O/packet_router.v"
echo "exported $O/packet_router.v ($(wc -l < $O/packet_router.v) lines)"
