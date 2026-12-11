// AURELION-X SoC, milestones I1 to I5: canonical RV32I CPU, boot ROM, SRAM, AXI4-Lite control fabric,
// UART, GPIO, timer, interrupt controller, system info. Memory map comes from docs/spec/address_map.json.
// Instructions are fetched from ROM only. Data accesses: ROM (read-only), SRAM, or the AXI window.
module aurelion_soc
    import aurelion_map_pkg::*;
#(
    parameter int ROM_WORDS = ROM_BYTES / 4,
    parameter int RAM_WORDS = SRAM_BYTES / 4,
    parameter int UART_DIV  = 434,
    parameter     ROM_INIT  = "",
    parameter logic [31:0] ROLLBACK_INIT = 32'd0
) (
    input  logic        clk,
    input  logic        arst_n,
    input  logic [31:0] gpio_in,
    output logic [31:0] gpio_out,
    output logic [31:0] gpio_oe,
    input  logic        uart_rxd,
    output logic        uart_txd,
    output logic        rst_done,
    // DMA stream ports (memory-to-stream out, stream-to-memory in)
    output logic        dma_tx_valid,
    input  logic        dma_tx_ready,
    output logic [31:0] dma_tx_data,
    output logic        dma_tx_last,
    input  logic        dma_rx_valid,
    output logic        dma_rx_ready,
    input  logic [31:0] dma_rx_data,
    input  logic        dma_rx_last,
    // NoC egress: unrelated clock domain (noc_clk). One shared word bus, valid/ready per port.
    input  logic        noc_clk,
    output logic [3:0]  noc_out_valid,
    input  logic [3:0]  noc_out_ready,
    output logic        noc_out_sop,
    output logic        noc_out_eop,
    output logic [1:0]  noc_out_dest,
    output logic [31:0] noc_out_data
);
    // Reset: power-on domain (por_n) and system reset (rst_n = power-on or watchdog). The watchdog flop wdt_rst
    // asserts the system reset asynchronously (it is a clk flop in the por domain); release goes through the synchronizer.
    logic rst_n, por_n, wdt_rst;
    wire  sys_arst_n = arst_n & ~wdt_rst;
    reset_sync u_por (.clk, .arst_n, .srst_n(por_n));
    reset_sync u_rs (.clk, .arst_n(sys_arst_n), .srst_n(rst_n));
    assign rst_done = rst_n;

    // ---------------- CPU ----------------
    logic [31:0] pc, instr, d_addr, d_wdata, d_rdata, rom_rd, ram_rd, axi_rd;
    logic [3:0]  d_wstrb;
    logic        d_re, hold, req_raw, timer_irq, ext_irq;

    wire sel_axi = (d_addr[31:24] == AXI_BASE[31:24]);
    wire sel_rom = (d_addr < ROM_BYTES);
    wire sel_ram = (d_addr[31:28] == SRAM_BASE[31:28]) && (d_addr[27:0] < 28'(SRAM_BYTES));
    wire irq_block = req_raw && sel_axi;

    cpu_core_ax u_cpu (.clk, .rst_n, .timer_irq, .ext_irq, .hold, .irq_block, .dmem_req_raw(req_raw),
                       .imem_addr(pc), .imem_data(instr),
                       .dmem_addr(d_addr), .dmem_wdata(d_wdata), .dmem_wstrb(d_wstrb),
                       .dmem_re(d_re), .dmem_rdata(d_rdata));

    logic [31:0] ram_instr, rom_instr;
    rom_mem #(ROM_WORDS, ROM_INIT) u_rom (.clk, .i_addr(pc), .i_data(rom_instr), .d_addr(d_addr), .d_data(rom_rd));
    logic [31:0] dma_maddr, dma_mwdata, dma_mrdata;
    logic [3:0]  dma_mwstrb;
    ram_dp #(RAM_WORDS) u_ram (.clk, .a_addr(d_addr), .a_wdata(d_wdata), .a_wstrb(sel_ram ? d_wstrb : 4'b0), .a_rdata(ram_rd),
                               .b_addr(dma_maddr), .b_wdata(dma_mwdata), .b_wstrb(dma_mwstrb), .b_rdata(dma_mrdata),
                               .c_addr(pc), .c_rdata(ram_instr));
    // instruction fetch: ROM at 0, SRAM at 0x1000_0000 (the verified boot image runs from SRAM). Registered select, data comes a clock after the address.
    logic i_ram_q;
    always_ff @(posedge clk) i_ram_q <= (pc[31:28] == SRAM_BASE[31:28]);
    assign instr = i_ram_q ? ram_instr : rom_instr;

    always_comb begin
        if      (sel_axi) d_rdata = axi_rd;
        else if (sel_rom) d_rdata = rom_rd;
        else if (sel_ram) d_rdata = ram_rd;
        else              d_rdata = 32'b0;
    end

    // ---------------- bus error policy (ADR-0005) ----------------
    logic        br_err_pulse;
    logic [31:0] br_err_addr;
    wire local_err = (d_re && !(sel_rom || sel_ram || sel_axi)) || (|d_wstrb && !(sel_ram || sel_axi));
    wire        err_set  = local_err || br_err_pulse;
    wire [31:0] err_addr = local_err ? d_addr : br_err_addr;

    // ---------------- CPU -> AXI4-Lite ----------------
    logic [31:0] awaddr, wdata, araddr, rdata_m;
    logic [3:0]  wstrb;
    logic        awvalid, awready, wvalid, wready, bvalid, bready, arvalid, arready, rvalid, rready;
    logic [1:0]  bresp, rresp;
    axil_master_bridge u_br (
        .clk, .rst_n, .sel(sel_axi), .addr(d_addr), .wdata(d_wdata), .wstrb(d_wstrb), .re(d_re),
        .hold, .rdata(axi_rd), .err_pulse(br_err_pulse), .err_addr(br_err_addr),
        .m_awaddr(awaddr), .m_awvalid(awvalid), .m_awready(awready),
        .m_wdata(wdata), .m_wstrb(wstrb), .m_wvalid(wvalid), .m_wready(wready),
        .m_bresp(bresp), .m_bvalid(bvalid), .m_bready(bready),
        .m_araddr(araddr), .m_arvalid(arvalid), .m_arready(arready),
        .m_rdata(rdata_m), .m_rresp(rresp), .m_rvalid(rvalid), .m_rready(rready));

    logic [N_SLAVES-1:0]    r_wr, r_werr, r_rd, r_rerr;
    logic [N_SLAVES*12-1:0] r_waddr, r_raddr;
    logic [N_SLAVES*32-1:0] r_wdata, r_rdata;
    logic [N_SLAVES*4-1:0]  r_wstrb;
    aurelion_fabric u_fab (
        .clk, .rst_n,
        .m_awaddr(awaddr), .m_awvalid(awvalid), .m_awready(awready),
        .m_wdata(wdata), .m_wstrb(wstrb), .m_wvalid(wvalid), .m_wready(wready),
        .m_bresp(bresp), .m_bvalid(bvalid), .m_bready(bready),
        .m_araddr(araddr), .m_arvalid(arvalid), .m_arready(arready),
        .m_rdata(rdata_m), .m_rresp(rresp), .m_rvalid(rvalid), .m_rready(rready),
        .reg_wr(r_wr), .reg_waddr(r_waddr), .reg_wdata(r_wdata), .reg_wstrb(r_wstrb), .reg_werr(r_werr),
        .reg_rd(r_rd), .reg_raddr(r_raddr), .reg_rdata(r_rdata), .reg_rerr(r_rerr));

    // ---------------- peripherals ----------------
    logic uart_irq, gpio_irq, dma_irq;
`define PORT(IDX) .reg_wr(r_wr[IDX]), .reg_waddr(r_waddr[(IDX)*12 +: 12]), .reg_wdata(r_wdata[(IDX)*32 +: 32]), \
    .reg_wstrb(r_wstrb[(IDX)*4 +: 4]), .reg_werr(r_werr[IDX]), .reg_rd(r_rd[IDX]), \
    .reg_raddr(r_raddr[(IDX)*12 +: 12]), .reg_rdata(r_rdata[(IDX)*32 +: 32]), .reg_rerr(r_rerr[IDX])

    uart_regs #(.DEFAULT_DIV(UART_DIV)) u_uart (.clk, .rst_n, `PORT(UART_IDX), .rxd(uart_rxd), .txd(uart_txd), .irq(uart_irq));
    gpio_regs   u_gpio (.clk, .rst_n, `PORT(GPIO_IDX), .pin_in(gpio_in), .pin_out(gpio_out), .pin_oe(gpio_oe), .irq(gpio_irq));
    timer_regs  u_tmr  (.clk, .rst_n, `PORT(TIMER_IDX), .irq(timer_irq));
    irqc_regs   u_irqc (.clk, .rst_n, `PORT(IRQC_IDX), .src({5'b0, dma_irq, gpio_irq, uart_irq}), .irq_out(ext_irq));
    dma_engine  u_dma  (.clk, .rst_n, `PORT(DMA_IDX),
                        .mem_addr(dma_maddr), .mem_wdata(dma_mwdata), .mem_wstrb(dma_mwstrb), .mem_rdata(dma_mrdata),
                        .tx_valid(dm_tx_valid), .tx_ready(dm_tx_ready), .tx_data(dm_tx_data), .tx_last(dm_tx_last),
                        .rx_valid(dm_rx_valid), .rx_ready(dm_rx_ready), .rx_data(dm_rx_data), .rx_last(dm_rx_last),
                        .irq(dma_irq));

    // ---- DMA stream routing: external stream ports (ROUTE=0, default) or the DSP (ROUTE=1) ----
    logic        dm_tx_valid, dm_tx_ready, dm_tx_last, dm_rx_valid, dm_rx_ready, dm_rx_last;
    logic [31:0] dm_tx_data, dm_rx_data;
    logic        dsp_route, dsp_in_ready, dsp_out_valid, dsp_out_last;
    logic [31:0] dsp_out_data;
    logic        noc_route, noc_s_ready;
    wire         to_dsp = dsp_route;
    wire         to_noc = !dsp_route && noc_route;
    assign dma_tx_valid = !dsp_route && !noc_route && dm_tx_valid;
    assign dma_tx_data  = dm_tx_data;
    assign dma_tx_last  = dm_tx_last;
    assign dm_tx_ready  = to_dsp ? dsp_in_ready : to_noc ? noc_s_ready : dma_tx_ready;
    assign dm_rx_valid  = dsp_route ? dsp_out_valid : dma_rx_valid;
    assign dm_rx_data   = dsp_route ? dsp_out_data  : dma_rx_data;
    assign dm_rx_last   = dsp_route ? dsp_out_last  : dma_rx_last;
    assign dma_rx_ready = !dsp_route && dm_rx_ready;
    dsp_regs u_dsp (.clk, .rst_n, `PORT(DSP_IDX), .route(dsp_route),
                    .in_valid(dsp_route && dm_tx_valid), .in_ready(dsp_in_ready), .in_data(dm_tx_data), .in_last(dm_tx_last),
                    .out_valid(dsp_out_valid), .out_ready(dsp_route && dm_rx_ready), .out_data(dsp_out_data), .out_last(dsp_out_last));

    // ---- NoC: ingress adapter (clk) -> packet_router (VHDL, exported) -> egress ports (noc_clk) ----
    logic        r_enable, r_valid, r_ready, r_sop, r_eop, r_wr_full, r_link_up, r_rd_empty;
    logic [1:0]  r_dest;
    logic [31:0] r_data;
    logic [15:0] r_malformed;
    noc_regs u_noc (.clk, .rst_n, `PORT(NOC_IDX), .route(noc_route),
                    .s_valid(to_noc && dm_tx_valid), .s_ready(noc_s_ready), .s_data(dm_tx_data), .s_last(dm_tx_last),
                    .r_enable, .r_valid, .r_ready, .r_sop, .r_eop, .r_dest, .r_data,
                    .r_malformed, .r_wr_full, .r_link_up_async(r_link_up));
    packet_router u_router (.wr_clk(clk), .rd_clk(noc_clk), .rst_n(sys_arst_n),
                    .src_enable(r_enable), .src_valid(r_valid), .src_ready(r_ready), .src_sop(r_sop), .src_eop(r_eop),
                    .src_dest(r_dest), .src_data(r_data), .rx_malformed(r_malformed), .wr_full(r_wr_full),
                    .out_valid(noc_out_valid), .out_ready(noc_out_ready), .out_sop(noc_out_sop), .out_eop(noc_out_eop),
                    .out_dest(noc_out_dest), .out_data(noc_out_data), .rd_empty(r_rd_empty), .link_up(r_link_up));
    crypto_regs u_crypto (.clk, .rst_n, `PORT(CRYPTO_IDX));
    sha256_regs u_sha (.clk, .rst_n, `PORT(SHA256_IDX));
    bootctl_regs #(.ROLLBACK_INIT(ROLLBACK_INIT)) u_boot (.clk, .rst_n, `PORT(BOOTCTL_IDX), .boot_locked());
    wdt_regs u_wdt (.clk, .por_n, .rst_n, `PORT(WDT_IDX), .wdt_rst);
    sysinfo_regs u_sys (.clk, .rst_n, `PORT(SYSINFO_IDX), .err_set, .err_addr);
`undef PORT
endmodule
