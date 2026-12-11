`timescale 1ns/1ps
// Boot ROM scenario testbench: the real aurelion_soc with the boot ROM image, a UART host that sends images from a scenario file
// (+SCN=base path without extension), an independent UART monitor, and checks on the mbx, the exact UART text and the
// anti-rollback counter. Also reports the boot time in clocks.
module tb_boot;
    localparam int UART_BIT = 16;
    logic clk = 0, arst_n = 1;
    always #5 clk = ~clk;
    logic [31:0] gpio_out, gpio_oe; logic [31:0] gpio_in = 0;
    logic txd, rxd = 1, rst_done;
    logic [3:0] noc_valid; logic noc_sop, noc_eop; logic [1:0] noc_dest; logic [31:0] noc_data;


    aurelion_soc #(.ROM_INIT(""), .ROLLBACK_INIT(32'(`ROLLINIT))) dut (
        .clk, .arst_n, .gpio_in, .gpio_out, .gpio_oe, .uart_rxd(rxd), .uart_txd(txd), .rst_done,
        .dma_tx_valid(), .dma_tx_ready(1'b1), .dma_tx_data(), .dma_tx_last(),
        .dma_rx_valid(1'b0), .dma_rx_ready(), .dma_rx_data(32'b0), .dma_rx_last(1'b0),
        .noc_clk(clk), .noc_out_valid(noc_valid), .noc_out_ready(4'hF), .noc_out_sop(noc_sop), .noc_out_eop(noc_eop), .noc_out_dest(noc_dest), .noc_out_data(noc_data));

    wire [31:0] mbx = dut.u_ram.word0;
    logic [7:0] ub [0:255];
    int nub = 0, errors = 0;
    // independent UART monitor
    initial begin : mon
        logic [7:0] b;
        forever begin
            @(negedge txd);
            repeat (UART_BIT/2) @(posedge clk);
            if (txd === 1'b0) begin
                for (int i = 0; i < 8; i++) begin repeat (UART_BIT) @(posedge clk); b[i] = txd; end
                repeat (UART_BIT) @(posedge clk);
                if (txd !== 1'b1) begin errors++; $display("FAIL: UART framing error"); end
                if (nub < 256) ub[nub] = b;
                nub++;
            end
        end
    end

    task automatic send_byte(input [7:0] b);
        begin
            rxd = 0; repeat (UART_BIT) @(posedge clk);
            for (int i = 0; i < 8; i++) begin rxd = b[i]; repeat (UART_BIT) @(posedge clk); end
            rxd = 1; repeat (UART_BIT) @(posedge clk);
        end
    endtask

    task automatic send_byte_badstop(input [7:0] b);   // framing error: stop bit low
        begin
            rxd = 0; repeat (UART_BIT) @(posedge clk);
            for (int i = 0; i < 8; i++) begin rxd = b[i]; repeat (UART_BIT) @(posedge clk); end
            rxd = 0; repeat (UART_BIT) @(posedge clk); rxd = 1; repeat (UART_BIT) @(posedge clk);
        end
    endtask
    int boot_cycles = 0;
    int hb = 0;
    always @(posedge clk) begin hb++; if ($test$plusargs("PCT") && hb < 30000 && hb % 1000 == 0) $display("pc %0d: %h", hb, dut.pc); if (hb % 200000 == 0 && $test$plusargs("HB")) $display("hb %0d clk, nub=%0d mbx=%h pc=%h", hb, nub, mbx, dut.pc); end
    initial begin
        string base, f;
        int fd, r, n, k, g, expn, c, tmo; logic [63:0] op; logic [7:0] bb; logic [31:0] wv; int roll_exp, roll_in; int fe, nexp;
        logic [7:0] ex [0:255]; int w0;
        if (!$value$plusargs("SCN=%s", base)) begin $display("FAIL: +SCN missing"); $finish; end
        f = {base, ".meta"}; fd = $fopen(f, "r"); r = $fscanf(fd, "%d %d\n", roll_in, roll_exp); $fclose(fd);
        f = {base, ".exp"}; fe = $fopen(f, "r"); nexp = 0; if (fe == 0) begin $display("FAIL: no .exp"); $finish; end
        while (!$feof(fe)) begin c = $fgetc(fe); if (c >= 0 && nexp < 256) begin ex[nexp] = c; nexp++; end end
        $fclose(fe);
        #2 arst_n = 0; repeat (4) @(posedge clk); #1 arst_n = 1;
        repeat (4000) @(posedge clk);      // ROM prints BOOT and starts listening
        f = {base, ".scn"}; fd = $fopen(f, "r");
        while (fd != 0 && !$feof(fd)) begin
            r = $fscanf(fd, "%s", op);
            if (r == 1) case (op[7:0])
                "B": begin r = $fscanf(fd, "%d", n); for (k = 0; k < n; k++) begin r = $fscanf(fd, "%h", bb); send_byte(bb); end end
                "E": begin r = $fscanf(fd, "%h", bb); send_byte_badstop(bb); end
                "G": begin r = $fscanf(fd, "%d", g); repeat (g) @(posedge clk); end
                "N": begin r = $fscanf(fd, "%d", expn); tmo = 0; while (nub < expn && tmo < 40000000) begin @(posedge clk); tmo++; end
                           if (nub < expn) begin errors++; $display("FAIL: timeout waiting for %0d UART bytes (have %0d)", expn, nub); end end
                "R": begin #1 arst_n = 0; repeat (4) @(posedge clk); #1 arst_n = 1; repeat (4000) @(posedge clk); end
                "W": begin r = $fscanf(fd, "%h", wv); tmo = 0; while (mbx !== wv && mbx[31:16] !== 16'hBAD0 && tmo < 150000000) begin @(posedge clk); tmo++; end
                           if (mbx !== wv) begin errors++; $display("FAIL: mbx %h, expected %h", mbx, wv); end
                           else $display("ok   mbx %h", mbx); end
                default: begin errors++; $display("FAIL: bad scenario line"); end
            endcase
        end
        $fclose(fd);
        repeat (30000) @(posedge clk);      // let trailing UART output finish; nothing more may appear
        if ($test$plusargs("TEXT")) begin $write("uart text: "); for (k = 0; k < nub && k < 256; k++) if (ub[k] == 8'h0A) $write("\\n"); else $write("%c", ub[k]); $write("\n"); end
        if (nub != nexp) begin errors++; $display("FAIL: UART text length %0d, expected %0d", nub, nexp); end
        for (k = 0; k < nub && k < nexp; k++) if (ub[k] !== ex[k]) begin errors++; $display("FAIL: UART byte %0d is %02h, expected %02h", k, ub[k], ex[k]); k = 9999; end
        if (dut.u_boot.roll !== 32'(roll_exp)) begin errors++; $display("FAIL: rollback counter %0d, expected %0d", dut.u_boot.roll, roll_exp); end
        else $display("ok   rollback counter %0d, UART text matched (%0d bytes)", dut.u_boot.roll, nub);
        if (dut.u_boot.bcyc != 0) $display("info boot hand-over at %0d clocks after reset (incl. UART download)", dut.u_boot.bcyc);
        if (errors == 0) $display("PASS: tb_boot %0s", base); else $display("FAIL: tb_boot %0s (%0d errors)", base, errors);
        $finish;
    end
    initial begin #(64'd1500000000000); $display("FAIL: tb_boot global timeout"); $finish; end
endmodule
