`timescale 1ns/1ps
// End-to-end scoreboard for noc_regs (ingress adapter) + packet_router (VHDL exported to Verilog) with two
// unrelated clocks. +WRH=<half period ns> +RDH=<half period ns> +SEED=<n>.
// Scenarios: directed (every destination, single-beat, max packet, header only, bad header), 400 random packets
// with random gaps and random per-port backpressure, head-of-line stall of one port, reset in the middle of packets.
// Global ordering is checked: the single router FIFO means egress transfers must appear in exactly ingress order.
module tb_noc;
    import aurelion_map_pkg::*;
    real wrh = 5.0, rdh = 2.5;
    int  seed = 1;
    logic clk = 0, noc_clk = 0, arst_n = 0;
    initial begin
        void'($value$plusargs("WRH=%f", wrh)); void'($value$plusargs("RDH=%f", rdh)); void'($value$plusargs("SEED=%d", seed));
        fork forever #(wrh) clk = ~clk; forever #(rdh) noc_clk = ~noc_clk; join
    end

    // reset synchronizer for the SoC-side clock (same as the SoC top)
    logic rst_n;
    reset_sync u_rs (.clk, .arst_n, .srst_n(rst_n));

    logic        reg_wr = 0, reg_rd = 0, reg_werr, reg_rerr, route;
    logic [11:0] reg_waddr = 0, reg_raddr = 0; logic [31:0] reg_wdata = 0, reg_rdata; logic [3:0] reg_wstrb = 4'hF;
    logic        s_valid = 0, s_ready, s_last = 0; logic [31:0] s_data = 0;
    logic        r_enable, r_valid, r_ready, r_sop, r_eop, r_wr_full, r_link_up; logic [1:0] r_dest; logic [31:0] r_data; logic [15:0] r_malformed;
    logic [3:0]  out_valid, out_ready = 4'b0; logic out_sop, out_eop, rd_empty; logic [1:0] out_dest; logic [31:0] out_data;

    noc_regs u_ing (.clk, .rst_n, .reg_wr, .reg_waddr, .reg_wdata, .reg_wstrb, .reg_werr, .reg_rd, .reg_raddr, .reg_rdata, .reg_rerr,
                    .route, .s_valid, .s_ready, .s_data, .s_last,
                    .r_enable, .r_valid, .r_ready, .r_sop, .r_eop, .r_dest, .r_data,
                    .r_malformed, .r_wr_full, .r_link_up_async(r_link_up));
    packet_router u_rt (.wr_clk(clk), .rd_clk(noc_clk), .rst_n(arst_n), .src_enable(r_enable), .src_valid(r_valid), .src_ready(r_ready),
                        .src_sop(r_sop), .src_eop(r_eop), .src_dest(r_dest), .src_data(r_data), .rx_malformed(r_malformed), .wr_full(r_wr_full),
                        .out_valid, .out_ready, .out_sop, .out_eop, .out_dest, .out_data, .rd_empty, .link_up(r_link_up));

    // ---------------- scoreboard ----------------
    typedef logic [35:0] ew_t;   // {port[1:0], sop, eop, data}
    ew_t expq [$];
    int errors = 0, n_pkts = 0, n_words = 0, n_bad = 0, n_out = 0, n_stalled = 0;
    int per_port [0:3];
    bit in_reset = 1;
    task automatic fail(input string m); errors++; if (errors < 10) $display("FAIL @%0t: %s", $time, m); endtask

    int rdy_pct [0:3];
    bit hold [0:3];
    initial for (int i = 0; i < 4; i++) begin rdy_pct[i] = 70; hold[i] = 0; per_port[i] = 0; end
    always @(posedge noc_clk) begin
        // monitor uses pre-edge values
        if (!in_reset && arst_n) begin
            for (int p = 0; p < 4; p++) if (out_valid[p] && out_ready[p]) begin
                ew_t e;
                if (p != out_dest) fail($sformatf("valid on port %0d but dest %0d", p, out_dest));
                if (expq.size() == 0) fail($sformatf("phantom word on port %0d data %h", p, out_data));
                else begin
                    e = expq.pop_front();
                    if (e !== {p[1:0], out_sop, out_eop, out_data})
                        fail($sformatf("word mismatch got port%0d sop%b eop%b %h exp port%0d sop%b eop%b %h", p, out_sop, out_eop, out_data, e[35:34], e[33], e[32], e[31:0]));
                    n_out++; per_port[p]++;
                end
            end
            if ((out_valid & ~out_ready) != 0) ;   // stalled word: must stay presented, checked by data match on transfer
        end
        out_ready <= #1 { ($urandom_range(99,0) < rdy_pct[3]) && !hold[3], ($urandom_range(99,0) < rdy_pct[2]) && !hold[2],
                          ($urandom_range(99,0) < rdy_pct[1]) && !hold[1], ($urandom_range(99,0) < rdy_pct[0]) && !hold[0] };
    end
    // a presented word must not change while the port stalls
    logic [3:0] pv; logic [31:0] pd; logic psop, peop;
    always @(posedge noc_clk) if (arst_n) begin
        if (|pv && (out_valid != pv || out_data !== pd || out_sop !== psop || out_eop !== peop)) fail("egress word changed while stalled");
        pv <= out_valid & ~out_ready; pd <= out_data; psop <= out_sop; peop <= out_eop;
    end else pv <= 0;

    // ---------------- generator ----------------
    int tag = 0; int gap_pct = 0;
    function automatic logic [31:0] payload(input int t, input int k); return (t * 32'h01000193) ^ (k * 32'h9E3779B1); endfunction

    task automatic beat(input logic [31:0] d, input logic last, input bit push, input logic [1:0] port, input logic sop);
        bit done;
        while ($urandom_range(99,0) < gap_pct) begin @(posedge clk); #1; end
        s_valid = 1; s_data = d; s_last = last;
        done = 0;
        while (!done) begin
            @(posedge clk);
            if (in_reset) done = 1;
            else if (s_ready) begin
                if (push) begin expq.push_back({port, sop, last, d}); n_words++; end
                done = 1;
            end else n_stalled++;
        end
        #1; s_valid = 0; s_last = 0;
    endtask

    // len = number of beats including the header (>= 1); bad = reserved header bits set
    task automatic packet(input int len, input logic [1:0] dest, input bit bad);
        logic [31:0] h;
        h = {tag[23:0], 6'b0, dest};
        if (bad) h[7] = 1'b1;   // reserved bit
        beat(h, len == 1, !bad, dest, 1'b1);
        for (int k = 1; k < len; k++) beat(bad ? 32'hBAD0BAD0 : payload(tag, k), k == len - 1, !bad, dest, 1'b0);
        if (bad) n_bad++; else n_pkts++;
        tag++;
    endtask

    task automatic wait_drain(input int max_cycles);
        int c = 0;
        while (expq.size() != 0 && c < max_cycles) begin @(posedge noc_clk); c++; end
        if (expq.size() != 0) fail($sformatf("drain timeout, %0d words missing (loss)", expq.size()));
        repeat (20) @(posedge noc_clk);
    endtask
    task automatic regw(input [11:0] a, input [31:0] d);
        @(posedge clk); #1 reg_wr = 1; reg_waddr = a; reg_wdata = d; @(posedge clk); #1 reg_wr = 0;
    endtask
    task automatic do_reset();
        in_reset = 1; arst_n = 0; expq.delete(); s_valid = 0; s_last = 0;
        repeat (6) @(posedge clk); #1 arst_n = 1;
        repeat (12) @(posedge noc_clk); repeat (4) @(posedge clk);     // both domains released before traffic resumes
        in_reset = 0;
        regw(NOC_CTRL, 32'h1);
        repeat (8) @(posedge noc_clk);
    endtask

    int pre_pkts, pre_words, pre_bad;
    initial begin
        begin int sd; sd = seed; void'($urandom(sd)); end
        #100; do_reset();
        if (!r_enable) fail("enable not set");
        // link_up must be seen through the synchronizer
        repeat (10) @(posedge clk);
        if (u_ing.lu[1] !== 1'b1) fail("LINK_UP not visible");

        // ---- directed: single beat per destination ----
        $display("[%0t] phase directed", $time);
        for (int d = 0; d < 4; d++) packet(1, d[1:0], 0);
        // multi-beat per destination, then every destination back to back
        for (int d = 0; d < 4; d++) packet(2 + d, d[1:0], 0);
        for (int d = 0; d < 4; d++) packet(3, d[1:0], 0);
        // maximum tested packet: 64 beats, interleaved with a single-beat packet
        packet(64, 2'd1, 0); packet(1, 2'd3, 0); packet(64, 2'd2, 0);
        // bad headers: single beat and multi beat, between good packets
        packet(1, 2'd0, 1); packet(5, 2'd1, 1); packet(2, 2'd2, 0);
        wait_drain(20000);
        if (n_out != n_words) fail("directed: words in != words out");

        // ---- random traffic with random gaps and backpressure ----
        $display("[%0t] phase random", $time);
        gap_pct = 30; rdy_pct[0] = 90; rdy_pct[1] = 50; rdy_pct[2] = 20; rdy_pct[3] = 70;
        for (int i = 0; i < 400; i++) begin
            if (i == 150) begin gap_pct = 0; rdy_pct[0] = 100; rdy_pct[1] = 100; rdy_pct[2] = 100; rdy_pct[3] = 100; end   // burst, fast sinks
            if (i == 250) begin gap_pct = 0; rdy_pct[0] = 15; rdy_pct[1] = 15; rdy_pct[2] = 15; rdy_pct[3] = 15; end         // congestion
            packet($urandom_range(12,1), $urandom_range(3,0), $urandom_range(19,0) == 0);
        end
        wait_drain(300000);

        // ---- head of line: port 2 blocked, traffic to every port queues behind it ----
        $display("[%0t] phase hol", $time);
        gap_pct = 0; for (int i = 0; i < 4; i++) rdy_pct[i] = 100;
        hold[2] = 1;
        n_stalled = 0;
        fork
            begin for (int i = 0; i < 24; i++) packet($urandom_range(4,1), i % 4, 0); end
        join_none
        repeat (4500) @(posedge noc_clk);
        if (n_stalled == 0) fail("no backpressure seen while port 2 held");
        if (r_wr_full !== 1'b1 && expq.size() < 10) fail("buffer neither full nor holding words during head-of-line stall");
        hold[2] = 0;
        wait fork;                      // the generator finishes only once the blocked packets drain
        wait_drain(100000);

        // ---- reset in the middle of packets, five times at different points ----
        $display("[%0t] phase reset", $time);
        for (int r = 0; r < 6; r++) begin
            rdy_pct[0] = 40; rdy_pct[1] = 40; rdy_pct[2] = 40; rdy_pct[3] = 40; gap_pct = 10;
            for (int i = 0; i < 4; i++) hold[i] = (r % 2 == 0);     // even rounds: buffer is full of words when reset hits
            fork
                begin : gen for (int i = 0; i < 30; i++) packet($urandom_range(10,2), $urandom_range(3,0), 0); end
            join_none
            repeat (40 + r * 37) @(posedge clk);
            disable gen; s_valid = 0; s_last = 0;
            do_reset();
            s_valid = 0; s_last = 0;
            for (int i = 0; i < 4; i++) begin hold[i] = 0; rdy_pct[i] = 100; end
            // after the reset: fresh traffic must arrive complete, in order, with no leftovers from before
            repeat (20) @(posedge noc_clk);
            if (expq.size() != 0) begin wait_drain(20000); end
            for (int d = 0; d < 4; d++) packet(3, d[1:0], 0);
            wait_drain(20000);
        end

        // ---- final checks ----
        if (expq.size() != 0) fail("words still expected at end");
        for (int i = 0; i < 4; i++) if (per_port[i] == 0) fail($sformatf("no traffic reached port %0d", i));
        $display("config wr_half=%0.2fns rd_half=%0.2fns seed=%0d: packets=%0d words=%0d bad=%0d out_words=%0d ports=%0d/%0d/%0d/%0d errors=%0d",
                 wrh, rdh, seed, n_pkts, n_words, n_bad, n_out, per_port[0], per_port[1], per_port[2], per_port[3], errors);
        if (u_ing.drops !== 0 && n_bad == 0) fail("drop counter without bad packets");
        if (r_malformed !== 16'd0) fail($sformatf("router malformed counter = %0d", r_malformed));
        if (errors == 0) $display("PASS: tb_noc"); else $display("FAIL: tb_noc (%0d errors)", errors);
        $finish;
    end
    initial begin #5000000; $display("FAIL: tb_noc timeout"); $finish; end
endmodule
