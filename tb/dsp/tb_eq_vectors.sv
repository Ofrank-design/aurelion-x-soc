`timescale 1ns/1ps
// Replays the upstream cycle-accurate eq_top vectors (rst valid sample | exp_valid exp_out exp_overrun) against the
// exported Verilog netlist, proving the VHDL-to-Verilog export is faithful. +VEC=<file>
module tb_eq_vectors;
    logic clk = 0, rst = 1, v = 0, ov, over;
    logic signed [15:0] x = 0, y;
    always #5 clk = ~clk;
    eq_top dut (.clk, .rst, .sample_in(x), .sample_in_valid(v), .sample_out(y), .sample_out_valid(ov), .overrun(over));
    integer fd, r, rs, vs, xs, ev, eo, eover, n = 0, bad = 0, chk = 0;
    string f;
    initial begin
        if (!$value$plusargs("VEC=%s", f)) f = "build/dsp/vec/eq_top.txt";
        fd = $fopen(f, "r");
        if (fd == 0) begin $display("FAIL: cannot open %0s", f); $finish; end
        while (!$feof(fd)) begin
            r = $fscanf(fd, "%d %d %d %d %d %d\n", rs, vs, xs, ev, eo, eover);
            if (r == 6) begin
                rst = rs[0]; v = vs[0]; x = xs[15:0]; @(posedge clk); #1;
                if (ov !== ev[0]) begin bad++; if (bad < 5) $display("valid mismatch at cycle %0d", n); end
                else if (ev != 0 && y !== eo[15:0]) begin bad++; if (bad < 5) $display("data mismatch at cycle %0d: got %0d expected %0d", n, y, $signed(eo[15:0])); end
                if (over !== eover[0]) begin bad++; if (bad < 5) $display("overrun mismatch at cycle %0d", n); end
                if (ev != 0) chk++;
                n++;
            end
        end
        $display("cycles=%0d checked_outputs=%0d mismatches=%0d", n, chk, bad);
        if (bad == 0 && chk > 1000) $display("PASS: tb_eq_vectors"); else $display("FAIL: tb_eq_vectors");
        $finish;
    end
endmodule
