`timescale 1ns/1ps
module tb_aurelion_top;
    logic clk = 0, arst_n = 1, we = 0; logic [3:0] a = 0; logic [31:0] wd = 0, rd; logic done;
    int errors = 0;
    aurelion_top dut (.clk, .arst_n, .reg_we(we), .reg_addr(a), .reg_wdata(wd), .reg_rdata(rd), .rst_done(done));
    always #5 clk = ~clk;
    task automatic chk(string n, logic [31:0] got, logic [31:0] exp);
        if (got !== exp) begin errors++; $display("FAIL %s got %h exp %h", n, got, exp); end
        else $display("ok   %s", n);
    endtask
    initial begin
        #2 arst_n = 0; // real negedge so async reset fires
        a = 4'h0; #1; chk("ID readable in reset", rd, 32'hA0E1_0001);
        chk("rst_done low in reset", {31'b0, done}, 32'b0);
        repeat (4) @(posedge clk); #1; arst_n = 1;
        @(posedge clk); #1; chk("reset still held 1 clk after release", {31'b0, done}, 32'b0);
        repeat (2) @(posedge clk); #1; chk("rst_done after sync", {31'b0, done}, 32'b1);
        a = 4'h8; we = 1; wd = 32'hDEADBEEF; @(posedge clk); #1; we = 0;
        chk("scratch write/read", rd, 32'hDEADBEEF);
        a = 4'h4; repeat (300) @(posedge clk); #1;
        if (rd[31:8] == 0 || rd[0] !== 1'b1) begin errors++; $display("FAIL status heartbeat %h", rd); end else $display("ok   heartbeat running");
        arst_n = 0; #1; a = 4'h8; #1; chk("scratch cleared by async reset", rd, 32'b0);
        if (errors == 0) $display("PASS: tb_aurelion_top"); else $display("FAIL: %0d errors", errors);
        $finish;
    end
endmodule
