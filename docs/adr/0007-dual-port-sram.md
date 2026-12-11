# ADR-0007: Dual-port SRAM instead of an arbiter
Status: accepted for I3.
The blueprint asks for SRAM access arbitration. A true dual-port SRAM (CPU on A, DMA on B) removes the need to stall either master and keeps the CPU timing assumptions of the upstream core. Cost: two ports in the memory, and the documented collision rule (CPU wins a same-byte write). The upstream `ram_mem` is no longer used by the SoC. If SRAM later has to be single-ported for an ASIC macro, replace `ram_dp` with an arbiter; the DMA and CPU interfaces do not change.
