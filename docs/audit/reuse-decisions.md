# Reuse decisions

| Repo | Decision | Role in AURELION-X | Conditions / gaps |
|---|---|---|---|
| rv32i-soc | ACCEPT WITH CONDITIONS | Canonical CPU (I1): RV32I, M-mode CSRs, timer IRQ, boot ROM/SRAM | Used via derived copy with stall/MEIP/irq_block (ADR-0004), bridged to AXI4-Lite by `axil_master_bridge`; loads take 2 clk; peripheral layouts are project-local, not hardened; only toolchain-gated tests |
| bootloader-cpu | ACCEPT AS CONCEPT | Boot/firmware ideas only; its single-cycle core is NOT a second CPU | Superseded by rv32i-soc for CPU role. I6b: only the UART-loaded-image idea used; boot ROM, image format, hashing and LMS check are new (ADR-0011) |
| axi4l-regmap | ACCEPT AS REFERENCE | Contract and test ideas for I2; adapter rewritten (ADR-0006) | Formal proofs unverified here and not applied to the new adapter |
| cdc-packet-router | ACCEPT WITH CONDITIONS | I5 packet router and Gray-pointer async FIFO (VHDL-2008) | Mixed-language boundary; 36-bit word format must be reconciled with network_switch packet format. I5 outcome: integrated unmodified, exported via Yosys GHDL plugin (ADR-0007); upstream tests are VHDL testbenches, so fidelity of the export is covered by tb/noc/tb_noc.sv scoreboard instead |
| fir-iir-equalizer | ACCEPT WITH CONDITIONS | I4 DSP block (FIR4 + biquad) | Integrated unmodified via ADR-0007 (export, not co-simulation); wrapper `dsp_regs` adds AXI4-Lite control and stream spacing/credit handling; I2S wrapper unused; no Vivado timing |
| secure-uart-crypto-engine | REWORK | I6 AES-GCM core only | Upstream self-rates not production-ready; UART protocol/key manager not a secure-boot design; secure boot needs asymmetric signature, per-key nonce policy review; no side-channel analysis. I6a outcome: only the AES-GCM engine is used (unmodified, exported); UART protocol, packet parser and key manager are not used; policy wrapper written new (crypto_regs.sv); upstream 9600-baud e2e still not run |
| network_switch_uvm | ACCEPT WITH CONDITIONS | Verification methodology + switch RTL for NoC study (post-I7 or I5 reference) | Requires UVM-capable flow (Verilator+Accellera UVM per upstream); not reproduced |

Licenses: every upstream carries its own LICENSE (kept under ip/<name>/). Re-check compatibility before relicensing; the top-level LICENSE covers only original AURELION-X files.
