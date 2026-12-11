# ADR-0004: Derived CPU copy with stall, external interrupt and interrupt-block inputs
Status: accepted.

Problem: upstream `cpu_core` assumes single-cycle memories (loads take a fixed two cycles) and has only a machine timer interrupt. An AXI4-Lite bus access takes a variable number of cycles, and the blueprint needs a platform interrupt controller.

Decision: `scripts/patch_cpu.py` derives `rtl/cpu/cpu_core_ax.sv` and `rtl/cpu/csr_file_ax.sv` from the unmodified upstream files (`ip/rv32i-soc/rtl`). Every edit is an exact-match replacement that fails loudly if upstream changes. `make check-cpu` fails if the checked-in derived files are stale.

Changes: `hold` input freezes the instruction (no register write, CSR retire, PC advance or load_wait); `irq_block` suppresses taking an interrupt on the current instruction; `ext_irq` adds MEIP (mie bit 11, mip bit 11, mcause 0x8000000B, higher priority than the timer); `dmem_req_raw` exposes "this instruction is a load/store" without depending on trap state (avoids a combinational loop).

Why `irq_block`: if an interrupt aborted a bus access that had already started, the instruction would re-execute after `mret` and the access would happen twice. The SoC blocks interrupts while an instruction accesses the AXI window. Verified by SYSINFO `SCR_WRITES`/`SCR_READS` counters in the I2 firmware (removing the block makes check 44 fail).

Consequence: interrupt latency grows by up to one bus access. Upstream tests of the unmodified core still run via `make ip-rv32i`.
