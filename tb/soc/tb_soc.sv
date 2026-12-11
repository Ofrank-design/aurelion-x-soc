`timescale 1ns/1ps
// SoC-level test. +HEX=<image> +TEST=<name>. Success marker: SRAM word 0 == 0x600D600D.
// External models: UART loopback + independent monitor, GPIO loopback, DMA stream sink/source.
//   gpio_out[30] hold the stream sink (ready=0)     gpio_out[29] source mode: 0 loop back sink data, 1 counter packets
//   gpio_out[28] (test i3_dma_reset) ask the testbench to reset the SoC mid-transfer
module tb_soc;
    localparam int UART_BIT = 16;   // clocks per bit the firmware programs (BAUDDIV=16)
    localparam logic [31:0] SRC_BASE = 32'hC0DE0000;
    logic clk = 0, arst_n = 1;
    always #5 clk = ~clk;
    logic noc_clk = 0;
    always #7 noc_clk = ~noc_clk;   // unrelated to clk
    logic [3:0] noc_out_valid, noc_out_ready;
    logic noc_out_sop, noc_out_eop; logic [1:0] noc_out_dest; logic [31:0] noc_out_data;
    // ---- NoC egress scoreboard (packet spec mirrors fw/tests/i5_noc.c) ----
    localparam int NPK = 7;
    int npk = NPK;
    string tn0;
    int plen [0:63];
    int pdst [0:63];
    int pbad [0:63];
    int rand_beats = 0;
    string pktfile; int pkfd, pk_d, pk_l, pk_r;
    initial begin
        plen[0]=1; plen[1]=5; plen[2]=16; plen[3]=3; plen[4]=8; plen[5]=2; plen[6]=64;
        pdst[0]=0; pdst[1]=1; pdst[2]=2; pdst[3]=3; pdst[4]=3; pdst[5]=1; pdst[6]=2;
        for (int q = 0; q < 64; q++) begin if (q >= NPK) begin plen[q] = 1; pdst[q] = 0; end pbad[q] = (q == 3); end
        // I7 demo sends three packets {1,5,8 beats} to ports 0,1,2 (same header and payload pattern, no bad packet)
        if ($value$plusargs("TEST=%s", tn0) && tn0 == "i7_demo") begin plen[2] = 8; npk = 3; pbad[3] = 0; end
        // constrained-random regression: the packet list (dest, length) comes from scripts/gen_rand_vectors.py
        if ($value$plusargs("TEST=%s", tn0) && tn0 == "i7_rand" && $value$plusargs("PKT=%s", pktfile)) begin
            pkfd = $fopen(pktfile, "r"); npk = 0;
            while (pkfd != 0 && $fscanf(pkfd, "%d %d", pk_d, pk_l) == 2) begin pdst[npk] = pk_d; plen[npk] = pk_l; pbad[npk] = 0; rand_beats += pk_l; npk++; end
            if (pkfd != 0) $fclose(pkfd);
        end
    end
    int p; logic [31:0] ed;
    int e_pk = 0, e_k = 0, noc_beats = 0, noc_errs = 0;
    logic noc_hold_prev = 0; logic [3:0] pv, pr; logic [31:0] pd; logic psop, peop; logic [1:0] pdest;
    wire noc_hold = gpio_out[27] === 1'b1;
    always @(posedge noc_clk) begin
        if (!arst_n || !rst_done) begin noc_out_ready <= 0; pv <= 0; end
        else begin
            if (|pv && !(|(pv & pr)) && !(pv == noc_out_valid && pd === noc_out_data && psop === noc_out_sop && peop === noc_out_eop && pdest === noc_out_dest)) begin
                noc_errs++; $display("FAIL @%0t: router egress changed while stalled", $time);
            end
            pr <= noc_out_ready; pv <= noc_out_valid; pd <= noc_out_data; psop <= noc_out_sop; peop <= noc_out_eop; pdest <= noc_out_dest;
            if ($countones(noc_out_valid) > 1) begin noc_errs++; $display("FAIL: egress valid not one-hot"); end
            if (|(noc_out_valid & noc_out_ready)) begin
                while (e_pk < npk && pbad[e_pk]) e_pk++;
                if (e_pk >= npk) begin noc_errs++; $display("FAIL: unexpected extra egress beat"); end
                else begin
                    p = e_pk;
                    ed = (e_k == 0) ? ((p << 8) | pdst[p]) : (32'hA5000000 | (p << 16) | e_k);
                    if (noc_out_data !== ed || noc_out_sop !== (e_k == 0) || noc_out_eop !== (e_k == plen[p]-1)
                        || noc_out_dest !== pdst[p][1:0] || noc_out_valid !== (4'b1 << pdst[p])) begin
                        noc_errs++; if (noc_errs < 8) $display("FAIL @%0t: egress pkt %0d beat %0d got d=%h sop=%b eop=%b dest=%0d v=%b exp d=%h",
                            $time, p, e_k, noc_out_data, noc_out_sop, noc_out_eop, noc_out_dest, noc_out_valid, ed);
                    end
                    noc_beats++;
                    if (e_k == plen[p]-1) begin e_k = 0; e_pk++; end else e_k++;
                end
            end
            noc_out_ready <= noc_hold ? 4'b0 : {$urandom_range(99,0) < 60, $urandom_range(99,0) < 60, $urandom_range(99,0) < 60, $urandom_range(99,0) < 60};
        end
    end
    logic [31:0] gpio_out, gpio_oe, gpio_in;
    logic txd, rxd, rst_done;
    // wiring used by the firmware tests
    assign rxd = txd;
    assign gpio_in = {24'b0, 4'hA, 2'b00, gpio_out[0], 1'b0};

    logic        tx_valid, tx_last, rx_ready, rx_last;
    logic [31:0] tx_data, rx_data;
    logic        tx_ready, rx_valid;

    aurelion_soc dut (.clk, .arst_n, .gpio_in, .gpio_out, .gpio_oe, .uart_rxd(rxd), .uart_txd(txd), .rst_done,
                      .dma_tx_valid(tx_valid), .dma_tx_ready(tx_ready), .dma_tx_data(tx_data), .dma_tx_last(tx_last),
                      .dma_rx_valid(rx_valid), .dma_rx_ready(rx_ready), .dma_rx_data(rx_data), .dma_rx_last(rx_last),
                      .noc_clk, .noc_out_valid, .noc_out_ready, .noc_out_sop, .noc_out_eop, .noc_out_dest, .noc_out_data);

    wire [31:0] mailbox = dut.u_ram.word0;
    string test = "";
    int errors = 0;
    logic [7:0] ub [0:255];
    int nub = 0;

    // ---------------- stream models ----------------
    logic [32:0] fifo [0:1023];
    int f_wr = 0, f_rd = 0, f_cnt = 0, src_cnt = 0, sunk = 0, sourced = 0;
    int seed_ready_pct = 60, seed_valid_pct = 70;
    logic prev_mode = 0;
    logic p_valid = 0, p_ready_seen = 0; logic [31:0] p_data; logic p_last;
    wire sink_hold = gpio_out[30] === 1'b1;
    wire src_mode  = gpio_out[29] === 1'b1;
    always @(posedge clk) begin
        if (!arst_n) begin
            tx_ready <= 0; rx_valid <= 0; rx_data <= 0; rx_last <= 0; f_wr = 0; f_rd = 0; f_cnt = 0; src_cnt = 0; p_valid <= 0;
        end else begin
            // sink: accept when valid and ready were both high at this edge
            if (tx_valid && tx_ready) begin
                fifo[f_wr] = {tx_last, tx_data}; f_wr = (f_wr + 1) % 1024; f_cnt++; sunk++;
            end
            // protocol check: a stalled beat must stay stable
            // (an abort or timeout error is allowed to withdraw a stalled beat: documented in docs/spec/dma.md)
            if (p_valid && !p_ready_seen && !(tx_valid && tx_data === p_data && tx_last === p_last)
                && !(dut.u_dma.err_code == 4'd10 || dut.u_dma.err_code == 4'd11)) begin
                errors++; $display("FAIL @%0t: stream tx beat changed or dropped while stalled", $time);
            end
            p_valid <= tx_valid && !tx_ready; p_ready_seen <= 0; p_data <= tx_data; p_last <= tx_last;
            tx_ready <= !sink_hold && ($urandom_range(99, 0) < seed_ready_pct);
            // source. On a mode switch drop the pending beat and realign the counter to a packet boundary (test fixture only)
            prev_mode <= src_mode;
            if (src_mode !== prev_mode) begin
                rx_valid <= 0; src_cnt = (src_cnt + 7) & ~7;
            end else if (rx_valid && rx_ready) begin
                rx_valid <= 0; sourced++;
                if (src_mode) src_cnt++; else begin f_rd = (f_rd + 1) % 1024; f_cnt--; end
            end else if (!rx_valid && ($urandom_range(99, 0) < seed_valid_pct)) begin
                if (src_mode) begin rx_valid <= 1; rx_data <= SRC_BASE + src_cnt; rx_last <= ((src_cnt % 8) == 7); end
                else if (f_cnt > 0) begin rx_valid <= 1; rx_data <= fifo[f_rd][31:0]; rx_last <= fifo[f_rd][32]; end
            end
        end
    end

    // ---------------- independent UART monitor ----------------
    initial begin : mon
        logic [7:0] b;
        forever begin
            @(negedge txd);
            repeat (UART_BIT/2) @(posedge clk);
            if (txd === 1'b0) begin
                for (int i = 0; i < 8; i++) begin repeat (UART_BIT) @(posedge clk); b[i] = txd; end
                repeat (UART_BIT) @(posedge clk);
                if (txd !== 1'b1) begin errors++; $display("FAIL: monitor saw framing error"); end
                if (nub < 256) ub[nub] = b;
                nub++;
            end
        end
    end

    // ---------------- watchdog monitor (test i7_wdt) ----------------
    // Counts system resets after the power-on one and measures: last accepted feed -> reset assertion, reset width.
    int wd_resets = 0, wd_feed_to_rst = -1, wd_rst_width = -1, wd_feeds = 0;
    time wd_last_feed = 0, wd_rst_t = 0;
    always @(posedge clk) if (test == "i7_wdt" && arst_n && dut.u_wdt.feed_ok && dut.u_wdt.en) begin wd_last_feed = $time; wd_feeds++; end
    int wd_egress = 0;
    always @(posedge noc_clk) if (test == "i7_wdt" && |(noc_out_valid & noc_out_ready)) wd_egress++;
    always @(negedge rst_done) if (test == "i7_wdt" && arst_n && $time > 100) begin
        wd_resets++; wd_rst_t = $time;
        if (wd_feed_to_rst < 0) wd_feed_to_rst = int'(($time - wd_last_feed) / 10);
    end
    always @(posedge rst_done) if (test == "i7_wdt" && wd_resets == 1 && wd_rst_width < 0) wd_rst_width = int'(($time - wd_rst_t) / 10);

    // ---------------- reset injection ----------------
    initial begin : rst_inject
        wait (test == "i3_dma_reset");
        wait (gpio_out[28] === 1'b1);
        repeat (700) @(posedge clk);
        #1 arst_n = 0; repeat (4) @(posedge clk); #1 arst_n = 1;
        $display("ok   testbench applied reset mid-transfer");
    end

    initial begin
        int cyc, limit;
        if (!$value$plusargs("TEST=%s", test)) test = "i1_memtest";
        if ($value$plusargs("SEED=%d", limit)) void'($urandom(limit));
        if ($value$plusargs("RDY=%d", limit)) seed_ready_pct = limit;
        if ($value$plusargs("VLD=%d", limit)) seed_valid_pct = limit;
        #2 arst_n = 0; repeat (4) @(posedge clk); #1 arst_n = 1;
        cyc = 0; limit = (test == "i7_wdt") ? 300000 : 20000000;
        while (mailbox == 0 && cyc < limit) begin @(posedge clk); cyc++; end
        repeat (200) @(posedge clk);
        if (mailbox !== 32'h600D600D) begin
            errors++; $display("FAIL: mailbox = %h after %0d cycles (0xBAD000NN: failing check NN)", mailbox, cyc);
        end else $display("ok   mailbox success marker after %0d cycles", cyc);
        if (test == "i4_dsp") begin
            logic [63:0] t4; bit ok4;
            t4 = "I4 PASS\n";
            ok4 = (nub == 8);
            for (int k = 0; k < 8 && ok4; k++) if (ub[k] !== t4[(7-k)*8 +: 8]) ok4 = 0;
            if (!ok4) begin errors++; $display("FAIL: uart text wrong (%0d bytes)", nub); end
            else $display("ok   UART text matched independent monitor");
        end
        if (test == "i5_noc") begin
            logic [63:0] t5; bit ok5;
            t5 = "I5 PASS\n"; ok5 = (nub == 8);
            for (int k = 0; k < 8 && ok5; k++) if (ub[k] !== t5[(7-k)*8 +: 8]) ok5 = 0;
            if (!ok5) begin errors++; $display("FAIL: uart text wrong (%0d bytes)", nub); end
            else $display("ok   UART text matched independent monitor");
            errors += noc_errs;
            if (noc_beats != 96 || e_k != 0) begin errors++; $display("FAIL: egress beats %0d (expected 96), partial=%0d", noc_beats, e_k); end
            else $display("ok   egress scoreboard: 96 beats, order/dest/sop/eop/data matched");
        end
        if (test == "i6_crypto") begin
            logic [63:0] t6; bit ok6;
            t6 = "I6 PASS\n"; ok6 = (nub == 8);
            for (int k = 0; k < 8 && ok6; k++) if (ub[k] !== t6[(7-k)*8 +: 8]) ok6 = 0;
            if (!ok6) begin errors++; $display("FAIL: uart text wrong (%0d bytes)", nub); end
            else $display("ok   UART text matched independent monitor");
        end
        if (test == "i7_demo") begin
            string exp7; bit okd;
            exp7 = "AURELION-X DEMO\nID A0E10001 00000700\nOK cpu\nOK mem\nOK irq\nOK dsp\nOK noc\nOK aes\nOK tamper\nDEMO PASS\nPERF ";
            okd = (nub >= exp7.len());
            for (int k = 0; k < exp7.len() && okd; k++) if (k < 256 && ub[k] !== exp7[k]) okd = 0;
            if (!okd) begin errors++; $display("FAIL: demo uart transcript wrong (%0d bytes)", nub); end
            else $display("ok   demo transcript matched (%0d bytes)", nub);
            begin string line; line = ""; for (int k = 0; k < nub && k < 256; k++) if (ub[k] >= 8'h20) line = {line, string'(ub[k])}; $display("info uart (printable) = %0s", line); end
            errors += noc_errs;
            if (noc_beats != 14 || e_k != 0) begin errors++; $display("FAIL: egress beats %0d (expected 14), partial=%0d", noc_beats, e_k); end
            else $display("ok   egress scoreboard: 14 beats in 3 packets matched");
        end
        if (test == "i7_rand") begin
            logic [87:0] t8; bit ok8;
            t8 = "RAND PASS\n"; ok8 = (nub == 10);
            for (int k = 0; k < 10 && ok8; k++) if (ub[k] !== t8[(9-k)*8 +: 8]) ok8 = 0;
            if (!ok8) begin errors++; $display("FAIL: uart text wrong (%0d bytes)", nub); end
            else $display("ok   UART text matched");
            errors += noc_errs;
            if (npk == 0 || noc_beats != rand_beats || e_k != 0 || e_pk != npk) begin errors++; $display("FAIL: egress beats %0d (expected %0d), packets %0d of %0d", noc_beats, rand_beats, e_pk, npk); end
            else $display("ok   egress scoreboard: %0d beats in %0d packets matched", noc_beats, npk);
        end
        if (test == "i7_wdt") begin
            logic [71:0] t7; bit ok7;
            t7 = "I7W PASS\n"; ok7 = (nub == 9);
            for (int k = 0; k < 9 && ok7; k++) if (ub[k] !== t7[(8-k)*8 +: 8]) ok7 = 0;
            if (!ok7) begin errors++; $display("FAIL: uart text wrong (%0d bytes)", nub); end
            else $display("ok   UART text matched independent monitor");
            if (wd_resets != 1) begin errors++; $display("FAIL: %0d system resets after power on (expected exactly 1)", wd_resets); end
            else $display("ok   exactly one watchdog reset");
            // programmed timeout is 2000 clocks; allow the flop and detect latency
            if (wd_feed_to_rst < 2000 || wd_feed_to_rst > 2006) begin errors++; $display("FAIL: feed to reset = %0d clocks (expected 2000..2006)", wd_feed_to_rst); end
            else $display("ok   last feed to reset assertion = %0d clocks (timeout 2000)", wd_feed_to_rst);
            if (wd_rst_width < 8 || wd_rst_width > 14) begin errors++; $display("FAIL: reset width %0d clocks (stretch 8)", wd_rst_width); end
            else $display("ok   system reset width = %0d clocks", wd_rst_width);
            if (wd_egress != 0) begin errors++; $display("FAIL: %0d router beats left the egress after a watchdog reset", wd_egress); end
            else $display("ok   words parked in the router never left it (router was reset)");
            $display("info good feeds seen by monitor = %0d", wd_feeds);
        end
        if (test == "i2_periph") begin
            logic [7:0] exp [0:11];
            logic [63:0] tail;
            bit ok;
            tail = "I2 PASS\n";
            exp[0] = 8'h55; exp[1] = 8'hA3; exp[2] = 8'h01; exp[3] = 8'h3C;
            for (int k = 0; k < 8; k++) exp[4+k] = tail[(7-k)*8 +: 8];
            ok = (nub == 12);
            for (int k = 0; k < 12 && ok; k++) if (ub[k] !== exp[k]) ok = 0;
            if (!ok) begin errors++; $display("FAIL: uart stream wrong (%0d bytes)", nub); for (int k = 0; k < nub && k < 16; k++) $display("  [%0d] %h", k, ub[k]); end
            else $display("ok   UART stream matched independent monitor (12 bytes)");
        end
        if (test == "i2_periph" || test == "i3_dma") begin
            if (dut.u_sys.berr) begin errors++; $display("FAIL: bus error flag set at end"); end
        end
        if (test == "i3_dma") $display("info stream beats sunk=%0d sourced=%0d", sunk, sourced);
        if (errors == 0) $display("PASS: %0s", test); else $display("FAIL: %0s (%0d errors)", test, errors);
        $finish;
    end
endmodule
