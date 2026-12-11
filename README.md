# AURELION-X SoC

Integration repository for a RISC-V heterogeneous SoC, built incrementally from seven audited blocks (see `docs/audit/`).

## Status (evidence-based)

| Milestone | State |
|---|---|
| I0 skeleton | Simulated, generic-synth checked |
| I1 CPU + ROM/SRAM | Simulated (`aurelion_soc`, firmware memory test) |
| I2 AXI4-Lite fabric, UART, GPIO, timer, IRQ controller, SYSINFO | Simulated (protocol test + 44-check firmware test) |
| I3 DMA + stream ports | Simulated (descriptor DMA, 17 error cases, reset semantics) |
| I4 DSP (FIR + biquad on the DMA stream path) | Simulated (256 samples vs independent model; VHDL via Yosys-GHDL export checked against upstream vectors) |
| I5 Packet router + CDC | Simulated |
| I6a AES-GCM peripheral | Simulated |
| I6b secure boot (SHA-256, LMS signature, anti-rollback) | Simulated |
| I7 watchdog, scripted demo (also as a signed boot payload), randomized stress, constrained-random regression | Simulated |
| I7 remaining exit items (UVM regression, formal, CDC/RDC, implementation flows) | Not done |

Upstream blocks live unmodified in `ip/` (provenance in each `PROVENANCE.md`). Their own suites run with `make ip-tests`. DSP, router/CDC, crypto and secure boot are **not integrated yet**; the DMA stream ports are only exercised by a testbench model. Nothing has run on FPGA or an ASIC flow.

## Quick start

Tools: iverilog, verilator, yosys, yosys-plugin-ghdl, ghdl, riscv64-unknown-elf-gcc, python3, sv2v 0.0.13 (for `soc-synth` only).

```
make test         # original RTL: generated-file checks, I0, SoC lint/synth, fabric, I1 to I4
make ip-tests     # the seven upstream suites, unmodified
make help
```

## Layout

```
docs/spec/address_map.json   single source for the address map and registers; `make gen` writes
                             rtl/pkg/aurelion_map_pkg.sv, fw/include/aurelion_map.h, docs/spec/address-map.md
rtl/top, rtl/soc             I0 top, SoC top
rtl/fabric, rtl/periph       AXI4-Lite decoder/adapter/bridge, peripherals
rtl/cpu                      derived CPU copy (scripts/patch_cpu.py, ADR-0004)
fw/                          crt0, linker script, firmware tests (C, rv32i)
tb/                          fabric protocol test, SoC test, I0 test
ip/                          imported upstream repos
docs/                        audit, ADRs, roadmap, known limitations
```

Read `docs/known-limitations.md` before relying on anything here.
