#!/usr/bin/env python3
"""Derive rtl/cpu/{cpu_core_ax,csr_file_ax}.sv from the unmodified upstream rv32i-soc RTL.
Every replacement must match exactly once, so an upstream change fails loudly. See ADR-0004.
Adds: hold (external stall), irq_block, ext_irq (MEIP), dmem_req_raw."""
import sys, pathlib
root = pathlib.Path(__file__).resolve().parent.parent
up = root / "ip/rv32i-soc/rtl"

def sub(t, pairs):
    for a, b in pairs:
        if t.count(a) != 1: sys.exit(f"patch anchor not unique/found: {a!r}")
        t = t.replace(a, b)
    return t

cpu = (up / "cpu_core.sv").read_text()
cpu = sub(cpu, [
 ("module cpu_core #(", "module cpu_core_ax #("),
 ("    input  logic        timer_irq,\n",
  "    input  logic        timer_irq,\n    input  logic        ext_irq,       // AURELION: machine external interrupt (MEIP)\n"
  "    input  logic        hold,          // AURELION: freeze the instruction (bus access in flight)\n"
  "    input  logic        irq_block,     // AURELION: do not take an interrupt on this instruction\n"
  "    output logic        dmem_req_raw,  // AURELION: current instruction is a load/store (independent of traps)\n"),
 ("assign reg_we = (reg_write || is_csr) && !trap && !stall;",
  "assign reg_we = (reg_write || is_csr) && !trap && !stall && !hold;"),
 ("    logic        exc, irq_pending;\n", "    logic        exc, irq_pending, irq_ext, irq_take;\n"),
 ("    assign trap       = irq_pending || exc;\n    assign trap_cause = irq_pending ? 32'h80000007 : exc_cause;\n    assign trap_val   = irq_pending ? 32'd0 : exc_val;",
  "    assign irq_take   = irq_pending && !irq_block;\n    assign trap       = irq_take || exc;\n"
  "    assign trap_cause = irq_take ? (irq_ext ? 32'h8000000B : 32'h80000007) : exc_cause;\n"
  "    assign trap_val   = irq_take ? 32'd0 : exc_val;"),
 ("csr_file u_csr (", "csr_file_ax u_csr ("),
 (".retire(!trap && !stall), .timer_irq,", ".retire(!trap && !stall && !hold), .timer_irq, .ext_irq, .irq_ext,"),
 ("        else if (stall)             pc_next = pc;", "        else if (stall || hold)     pc_next = pc;"),
 ("load_wait <= stall;  end", "load_wait <= stall && !hold;  end"),
 ("    assign dmem_addr = alu_y;\n", "    assign dmem_addr = alu_y;\n    assign dmem_req_raw = mem_read || mem_write;\n"),
])
(root / "rtl/cpu/cpu_core_ax.sv").write_text("// DERIVED by scripts/patch_cpu.py from ip/rv32i-soc/rtl/cpu_core.sv (see ADR-0004). Do not edit.\n" + cpu)

csr = (up / "csr_file.sv").read_text()
csr = sub(csr, [
 ("module csr_file (", "module csr_file_ax ("),
 ("    input  logic        timer_irq,\n", "    input  logic        timer_irq,\n    input  logic        ext_irq,\n    output logic        irq_ext,\n"),
 ("    logic mie_b, mpie, mtie;", "    logic mie_b, mpie, mtie, meie;"),
 ("12'h304: rdata = {24'b0, mtie, 7'b0};", "12'h304: rdata = {20'b0, meie, 3'b0, mtie, 7'b0};"),
 ("12'h344: rdata = {24'b0, timer_irq, 7'b0};", "12'h344: rdata = {20'b0, ext_irq, 3'b0, timer_irq, 7'b0};"),
 ("    assign irq_pending = mie_b & mtie & timer_irq;",
  "    assign irq_ext     = mie_b & meie & ext_irq;\n    assign irq_pending = mie_b & ((mtie & timer_irq) | (meie & ext_irq));"),
 ("mie_b <= 0; mpie <= 0; mtie <= 0;", "mie_b <= 0; mpie <= 0; mtie <= 0; meie <= 0;"),
 ("12'h304: mtie     <= nv[7];", "12'h304: begin mtie <= nv[7]; meie <= nv[11]; end"),
])
(root / "rtl/cpu/csr_file_ax.sv").write_text("// DERIVED by scripts/patch_cpu.py from ip/rv32i-soc/rtl/csr_file.sv (see ADR-0004). Do not edit.\n" + csr)
