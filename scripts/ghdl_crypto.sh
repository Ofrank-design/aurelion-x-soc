#!/usr/bin/env bash
# Export the unmodified AES-128-GCM engine VHDL (ip/secure-uart-crypto-engine) as Verilog through the Yosys GHDL plugin: <outdir>/aes_gcm_engine.v
# Same route and reasons as scripts/ghdl_dsp.sh (ADR-0007).
set -euo pipefail
cd "$(dirname "$0")/.."
O=${1:-build/crypto}; mkdir -p "$O"
if [ ! -e /usr/lib/ghdl/gcc ] && [ -d /usr/lib/ghdl/mcode ]; then
    (ln -s /usr/lib/ghdl/mcode /usr/lib/ghdl/gcc 2>/dev/null || sudo ln -s /usr/lib/ghdl/mcode /usr/lib/ghdl/gcc)
fi
R=ip/secure-uart-crypto-engine/rtl
yosys -q -m ghdl -p "ghdl --std=08 $R/aes_pkg.vhd $R/aes128_key_expansion.vhd $R/aes128_core.vhd $R/ghash_mult.vhd $R/aes_gcm_engine.vhd -e aes_gcm_engine; proc; opt; write_verilog -noattr $O/aes_gcm_engine.v" >/dev/null 2>&1
# the export holds helper modules too (aes128_core etc.): keep the whole file
echo "exported $O/aes_gcm_engine.v ($(wc -l < $O/aes_gcm_engine.v) lines)"
