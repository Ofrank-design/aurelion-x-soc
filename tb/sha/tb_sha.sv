`timescale 1ns/1ps
// Register level test of sha256_regs + core against hashlib digests (build/sha/vec.txt). Padding done here like the boot ROM does it.
module tb_sha;
    import aurelion_map_pkg::*;
    logic clk = 0, rst_n = 0; always #5 clk = ~clk;
    logic reg_wr = 0, reg_rd = 0, reg_werr, reg_rerr; logic [11:0] waddr = 0, raddr = 0; logic [31:0] wdata = 0, rdata;
    sha256_regs dut (.clk, .rst_n, .reg_wr, .reg_waddr(waddr), .reg_wdata(wdata), .reg_wstrb(4'hF), .reg_werr,
                     .reg_rd, .reg_raddr(raddr), .reg_rdata(rdata), .reg_rerr);
    int errors = 0, nvec = 0, nchk = 0;
    task automatic fail(input [8*48-1:0] m); begin errors++; if (errors < 12) $display("FAIL @%0t: %0s", $time, m); end endtask
    task automatic chk(input bit c, input [8*48-1:0] m); begin nchk++; if (!c) fail(m); end endtask
    task automatic wr(input [11:0] a, input [31:0] d, output bit e); begin @(negedge clk); reg_wr = 1; waddr = a; wdata = d; #1 e = reg_werr; @(posedge clk); #1 reg_wr = 0; end endtask
    task automatic rd(input [11:0] a, output [31:0] d, output bit e); begin @(negedge clk); reg_rd = 1; raddr = a; #1 d = rdata; e = reg_rerr; @(posedge clk); #1 reg_rd = 0; end endtask

    task automatic hash(input int n, input [2399:0] msg, output [255:0] dg, output int clocks);
        int nblk, b, i, t; bit e; logic [31:0] d; logic [7:0] bytes [0:639]; logic [31:0] wd; int c0;
        begin
            for (i = 0; i < 640; i++) bytes[i] = 0;
            for (i = 0; i < n; i++) bytes[i] = msg[2399 - 8*i -: 8];
            bytes[n] = 8'h80;
            nblk = (n + 9 + 63) / 64;
            for (i = 0; i < 8; i++) bytes[nblk*64 - 1 - i] = (64'(n) * 8) >> (8*i);
            clocks = 0;
            for (b = 0; b < nblk; b++) begin
                for (i = 0; i < 16; i++) begin
                    wd = {bytes[b*64+4*i], bytes[b*64+4*i+1], bytes[b*64+4*i+2], bytes[b*64+4*i+3]};
                    wr(SHA256_BLOCK0 + 4*i, wd, e); chk(!e, "block write");
                end
                wr(SHA256_CTRL, (b == 0) ? 32'h3 : 32'h1, e); chk(!e, "start");
                c0 = 0; t = 0;
                begin bit busy; busy = 1;
                    while (busy && t < 200) begin rd(SHA256_STATUS, d, e); busy = d[0]; t++; end
                    chk(!busy, "core finishes");
                end
            end
            for (i = 0; i < 8; i++) begin rd(SHA256_DIGEST0 + 4*i, d, e); chk(!e, "digest read"); dg[255 - 32*i -: 32] = d; end
        end
    endtask

    initial begin
        int fd, r, n, clk0; logic [2399:0] msg; logic [255:0] exp, got; int cl; bit e; logic [31:0] d;
        #12 rst_n = 1; repeat (3) @(posedge clk);
        fd = $fopen("build/sha/vec.txt", "r"); if (fd == 0) fail("cannot open vec.txt");
        while (fd != 0 && !$feof(fd)) begin
            r = $fscanf(fd, "%d %h %h\n", n, msg, exp);
            if (r == 3) begin hash(n, msg, got, cl); nvec++; chk(got === exp, "digest vs hashlib"); end
        end
        // register rules
        rd(SHA256_VERSION, d, e); chk(!e && d == 32'h5A256001, "version");
        wr(SHA256_BLOCK0, 32'h0, e); wr(SHA256_CTRL, 32'h3, e);
        wr(SHA256_BLOCK1, 32'h1, e); chk(e, "block write rejected while busy");
        wr(SHA256_CTRL, 32'h1, e); chk(e, "start rejected while busy");
        rd(SHA256_DIGEST0, d, e); chk(e && d == 0, "digest read rejected while busy");
        wr(12'h074, 1, e); chk(e, "unmapped write rejected");
        $display("info %0d vectors, %0d checks", nvec, nchk);
        if (errors == 0) $display("PASS: tb_sha"); else $display("FAIL: tb_sha (%0d errors)", errors);
        $finish;
    end
    initial begin #50000000; $display("FAIL: tb_sha timeout"); $finish; end
endmodule
