# Milestone status
Status words follow the blueprint vocabulary and only describe evidence in docs/audit/evidence-ledger.md.

| Milestone | Status |
|---|---|
| I0 skeleton | Simulated, generic-synth checked (`aurelion_top`, standalone) |
| I1 CPU + ROM/SRAM + firmware | Simulated: `aurelion_soc` runs `i1_memtest` to the success marker (`make i1-sim`) |
| I2 AXI4-Lite fabric + UART/GPIO/timer/IRQ | Simulated: fabric protocol test + 44-check firmware test; header/map generated from one file (`make i2-sim`, `make fabric-sim`) |
| I3 DMA and data plane | Simulated: single-channel descriptor DMA, M2M, MM2S, S2MM, SRAM dual port, stream ports at the SoC top (`make i3-sim i3-reset-sim`). Not yet connected to a DSP or router |
| I4 DSP | Simulated: fir-iir-equalizer (VHDL, exported to Verilog, ADR-0007) between the DMA stream ports, 256-sample model-checked run (`make i4-sim`). I2S wrapper not used |
| I5 Router + CDC | Simulated (cdc-packet-router via Yosys-GHDL export, see docs/spec/noc.md) |
| I6a AES-GCM peripheral | Simulated (docs/spec/crypto.md, ADR-0010) |
| I6b SHA-256, signed boot, anti-rollback | Simulated (docs/spec/boot.md, ADR-0011: LMS/LM-OTS, UART boot) |
| I7 Full system | Partly done. Simulated: watchdog (docs/spec/wdt.md), scripted demo (docs/spec/demo.md), randomized stress. Not done: UVM integration regression, formal runs, CDC/RDC checks, implementation flow, so the I7 exit criteria are NOT met |
