`timescale 1ns/1ps
// AXI4-Lite protocol test of aurelion_fabric (decoder + adapters) with register-model slaves,
// random channel delays, independent AW/W ordering, byte strobes, error responses and concurrent R/W.
module tb_fabric;
    import aurelion_map_pkg::*;
    localparam int N = N_SLAVES;
    logic clk = 0, rst_n = 0;
    always #5 clk = ~clk;

    logic [31:0] awaddr = 0, wdata = 0, araddr = 0, rdata;
    logic [3:0]  wstrb = 0;
    logic awvalid = 0, awready, wvalid = 0, wready, bvalid, bready = 0, arvalid = 0, arready, rvalid, rready = 0;
    logic [1:0] bresp, rresp;

    logic [N-1:0] r_wr, r_werr, r_rd, r_rerr;
    logic [N*12-1:0] r_waddr, r_raddr;
    logic [N*32-1:0] r_wdata, r_rdata;
    logic [N*4-1:0] r_wstrb;

    aurelion_fabric dut (
        .clk, .rst_n,
        .m_awaddr(awaddr), .m_awvalid(awvalid), .m_awready(awready),
        .m_wdata(wdata), .m_wstrb(wstrb), .m_wvalid(wvalid), .m_wready(wready),
        .m_bresp(bresp), .m_bvalid(bvalid), .m_bready(bready),
        .m_araddr(araddr), .m_arvalid(arvalid), .m_arready(arready),
        .m_rdata(rdata), .m_rresp(rresp), .m_rvalid(rvalid), .m_rready(rready),
        .reg_wr(r_wr), .reg_waddr(r_waddr), .reg_wdata(r_wdata), .reg_wstrb(r_wstrb), .reg_werr(r_werr),
        .reg_rd(r_rd), .reg_raddr(r_raddr), .reg_rdata(r_rdata), .reg_rerr(r_rerr));

    // ---- register-model slaves: 16 words each. slave 3 read-only. slave 4 errors at word >= 8. ----
    logic [31:0] mem [0:N-1][0:15];
    function automatic bit w_bad(input int s, input int w);
        return (s == 3) || (s == 4 && w >= 8);
    endfunction
    function automatic bit r_bad(input int s, input int w);
        return (s == 4 && w >= 8);
    endfunction
    for (genvar s = 0; s < N; s++) begin : g_mdl
        wire [3:0] ww = r_waddr[s*12+2 +: 4];
        wire [3:0] rw = r_raddr[s*12+2 +: 4];
        assign r_werr[s]  = w_bad(s, ww);
        assign r_rerr[s]  = r_bad(s, rw);
        assign r_rdata[s*32 +: 32] = r_bad(s, rw) ? 32'hBAD0BAD0 : mem[s][rw];   // adapter must zero this
        always @(posedge clk) if (r_wr[s] && !w_bad(s, ww))
            for (int b = 0; b < 4; b++) if (r_wstrb[s*4+b]) mem[s][ww][b*8 +: 8] <= r_wdata[s*32 + b*8 +: 8];
    end
    initial for (int s = 0; s < N; s++) for (int w = 0; w < 16; w++) mem[s][w] = (s == 3) ? 32'hC0DE0000 + w : 0;

    // ---- shadow model ----
    logic [31:0] sh [0:N-1][0:15];
    initial for (int s = 0; s < N; s++) for (int w = 0; w < 16; w++) sh[s][w] = (s == 3) ? 32'hC0DE0000 + w : 0;

    int errors = 0, n_wr = 0, n_rd = 0, n_err_resp = 0;
    task automatic fail(input string m); errors++; $display("FAIL @%0t: %s", $time, m); endtask

    // ---- response stability checkers ----
    logic pb = 0, pr = 0; logic [1:0] pbresp, prresp; logic [31:0] prdata;
    always @(posedge clk) if (rst_n) begin
        if (pb && !(bvalid && bresp == pbresp)) fail("B changed or dropped while stalled");
        if (pr && !(rvalid && rresp == prresp && rdata === prdata)) fail("R changed or dropped while stalled");
        pb <= bvalid && !bready; pbresp <= bresp;
        pr <= rvalid && !rready; prresp <= rresp; prdata <= rdata;
        if (^{bvalid, rvalid, awready, wready, arready} === 1'bx) fail("X on handshake output");
    end

    function automatic int rnd(input int mx); return $urandom_range(mx, 0); endfunction

    // ---- master tasks ----
    task automatic wr(input [31:0] a, input [31:0] d, input [3:0] st, input int order, input int maxd, output [1:0] resp);
        int da, dw, db;
        da = rnd(maxd); dw = rnd(maxd); db = rnd(maxd);
        fork
            begin repeat (da + (order == 1 ? 6 : 0)) @(posedge clk); #1 awaddr = a; awvalid = 1;
                  do @(posedge clk); while (!awready); #1 awvalid = 0; end
            begin repeat (dw + (order == 0 ? 6 : 0)) @(posedge clk); #1 wdata = d; wstrb = st; wvalid = 1;
                  do @(posedge clk); while (!wready); #1 wvalid = 0; end
        join
        repeat (db) @(posedge clk);
        #1 bready = 1;
        do @(posedge clk); while (!bvalid); resp = bresp;
        #1 bready = 0;
        n_wr++;
    endtask
    task automatic rd(input [31:0] a, input int maxd, output [31:0] d, output [1:0] resp);
        int da, dr;
        da = rnd(maxd); dr = rnd(maxd);
        repeat (da) @(posedge clk); #1 araddr = a; arvalid = 1;
        do @(posedge clk); while (!arready); #1 arvalid = 0;
        repeat (dr) @(posedge clk);
        #1 rready = 1;
        do @(posedge clk); while (!rvalid); d = rdata; resp = rresp;
        #1 rready = 0;
        n_rd++;
    endtask

    // checked wrappers using the shadow model
    task automatic cwr(input int s, input int w, input [31:0] d, input [3:0] st, input int order, input int maxd);
        logic [1:0] resp; logic [31:0] a;
        a = SLAVE_BASES[s*32 +: 32] + w*4;
        wr(a, d, st, order, maxd, resp);
        if (w_bad(s, w)) begin
            if (resp != 2'b10) fail($sformatf("write s%0d w%0d expected SLVERR got %0d", s, w, resp)); n_err_resp++;
        end else begin
            if (resp != 2'b00) fail($sformatf("write s%0d w%0d expected OKAY got %0d", s, w, resp));
            for (int b = 0; b < 4; b++) if (st[b]) sh[s][w][b*8 +: 8] = d[b*8 +: 8];
        end
    endtask
    task automatic crd(input int s, input int w, input int maxd);
        logic [1:0] resp; logic [31:0] d, a;
        a = SLAVE_BASES[s*32 +: 32] + w*4;
        rd(a, maxd, d, resp);
        if (r_bad(s, w)) begin
            if (resp != 2'b10 || d !== 0) fail($sformatf("read s%0d w%0d expected SLVERR/0 got %0d/%h", s, w, resp, d)); n_err_resp++;
        end else begin
            if (resp != 2'b00) fail($sformatf("read s%0d w%0d expected OKAY got %0d", s, w, resp));
            if (d !== sh[s][w]) fail($sformatf("read s%0d w%0d got %h exp %h", s, w, d, sh[s][w]));
        end
    endtask

    logic [1:0] resp; logic [31:0] d, ua;
    int s, w, md;
    initial begin
        repeat (4) @(posedge clk); #1 rst_n = 1; repeat (2) @(posedge clk);

        // directed: all three AW/W orderings, with full strobe and partial strobes
        for (int o = 0; o < 3; o++) begin
            cwr(0, o, 32'h11223344 + o, 4'hF, o, 0); crd(0, o, 0);
        end
        cwr(0, 5, 32'hAABBCCDD, 4'hF, 2, 0);
        cwr(0, 5, 32'h00000011, 4'b0001, 2, 0); crd(0, 5, 0);
        cwr(0, 5, 32'h22000000, 4'b1000, 2, 0); crd(0, 5, 0);
        cwr(0, 5, 32'h00FF0000, 4'b0100, 1, 0); crd(0, 5, 0);
        cwr(0, 5, 32'h12345678, 4'b0000, 2, 0); crd(0, 5, 0);   // zero strobe changes nothing

        // unmapped: DECERR on read and write, read data 0, no side effects
        wr(32'h4000_D000, 32'hDEADBEEF, 4'hF, 2, 0, resp); if (resp != 2'b11) fail("unmapped write not DECERR"); n_err_resp++;
        rd(32'h4000_D004, 0, d, resp);                     if (resp != 2'b11 || d !== 0) fail("unmapped read not DECERR/0"); n_err_resp++;
        wr(32'h0000_0000, 32'h1, 4'hF, 0, 0, resp);        if (resp != 2'b11) fail("below window write not DECERR"); n_err_resp++;
        wr(32'h4000_C000, 32'h1, 4'hF, 1, 3, resp);        if (resp != 2'b11) fail("above the last slave write not DECERR"); n_err_resp++;
        crd(0, 5, 0);

        // read-only and errored registers
        cwr(3, 2, 32'h0, 4'hF, 2, 0); crd(3, 2, 0);
        cwr(4, 9, 32'h0, 4'hF, 2, 0); crd(4, 9, 0); crd(4, 7, 0);

        // random sequential traffic with backpressure on every channel
        for (int i = 0; i < 3000; i++) begin
            s = rnd(N-1); w = rnd(15); md = (i % 3 == 0) ? 0 : (i % 3 == 1 ? 3 : 9);
            if (rnd(1)) cwr(s, w, $urandom, 4'(rnd(15)), rnd(2), md); else crd(s, w, md);
            if (rnd(40) == 0) begin   // sprinkle unmapped
                ua = 32'h4000_C000 + rnd(3)*32'h1000 + rnd(15)*4;   // gap after BOOTCTL: unmapped
                if (rnd(1)) begin wr(ua, $urandom, 4'hF, rnd(2), md, resp); if (resp != 2'b11) fail("random unmapped write"); end
                else begin rd(ua, md, d, resp); if (resp != 2'b11 || d !== 0) fail("random unmapped read"); end
                n_err_resp++;
            end
        end

        // concurrent read and write streams on different slaves (R and W channels are independent)
        fork
            for (int i = 0; i < 400; i++) cwr(0, rnd(15), $urandom, 4'hF, rnd(2), rnd(4));
            for (int i = 0; i < 400; i++) crd(3, rnd(15), rnd(4));
        join
        // final sweep of every register of the RW slaves
        for (int si = 0; si < N; si++) for (int wi = 0; wi < 16; wi++) crd(si, wi, 0);

        $display("writes=%0d reads=%0d error_responses=%0d errors=%0d", n_wr, n_rd, n_err_resp, errors);
        if (errors == 0) $display("PASS: tb_fabric"); else $display("FAIL: tb_fabric");
        $finish;
    end
    initial begin #100000000; $display("FAIL: tb_fabric timeout"); $finish; end
endmodule
