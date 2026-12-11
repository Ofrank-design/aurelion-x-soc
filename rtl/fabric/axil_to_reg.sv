// AXI4-Lite slave to simple register port adapter.
//  - AW and W are accepted independently, in either order, one transaction deep each.
//  - The write is performed (reg_wr pulse) only when both are held and no B response is pending.
//  - B and R are held stable until accepted. Single outstanding read, single outstanding write.
//  - Register side: reg_wr/reg_rd are one-cycle pulses. reg_rdata, reg_werr, reg_rerr are sampled in that cycle.
//  - Low two address bits are ignored (32-bit registers). WSTRB is passed through to the peripheral.
module axil_to_reg #(
    parameter int AW = 12,
    parameter logic [1:0] ERR_RESP = 2'b10   // SLVERR; the default-error slave uses DECERR (2'b11)
) (
    input  logic          clk,
    input  logic          rst_n,
    input  logic [AW-1:0] s_awaddr,
    input  logic          s_awvalid,
    output logic          s_awready,
    input  logic [31:0]   s_wdata,
    input  logic [3:0]    s_wstrb,
    input  logic          s_wvalid,
    output logic          s_wready,
    output logic [1:0]    s_bresp,
    output logic          s_bvalid,
    input  logic          s_bready,
    input  logic [AW-1:0] s_araddr,
    input  logic          s_arvalid,
    output logic          s_arready,
    output logic [31:0]   s_rdata,
    output logic [1:0]    s_rresp,
    output logic          s_rvalid,
    input  logic          s_rready,
    output logic          reg_wr,
    output logic [AW-1:0] reg_waddr,
    output logic [31:0]   reg_wdata,
    output logic [3:0]    reg_wstrb,
    input  logic          reg_werr,
    output logic          reg_rd,
    output logic [AW-1:0] reg_raddr,
    input  logic [31:0]   reg_rdata,
    input  logic          reg_rerr
);
    logic aw_got, w_got, ar_got;
    logic [AW-1:0] aw_q, ar_q;
    logic [31:0] w_q;
    logic [3:0] ws_q;

    assign s_awready = !aw_got;
    assign s_wready  = !w_got;
    assign s_arready = !ar_got;

    assign reg_wr    = aw_got && w_got && !s_bvalid;
    assign reg_waddr = aw_q;
    assign reg_wdata = w_q;
    assign reg_wstrb = ws_q;
    assign reg_rd    = ar_got && !s_rvalid;
    assign reg_raddr = ar_q;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            aw_got <= 0; w_got <= 0; ar_got <= 0; s_bvalid <= 0; s_rvalid <= 0;
            aw_q <= '0; ar_q <= '0; w_q <= '0; ws_q <= '0; s_bresp <= 0; s_rresp <= 0; s_rdata <= '0;
        end else begin
            if (s_awvalid && s_awready) begin aw_got <= 1; aw_q <= s_awaddr; end
            if (s_wvalid && s_wready)   begin w_got <= 1; w_q <= s_wdata; ws_q <= s_wstrb; end
            if (reg_wr) begin
                aw_got <= 0; w_got <= 0;
                s_bvalid <= 1; s_bresp <= reg_werr ? ERR_RESP : 2'b00;
            end else if (s_bvalid && s_bready) s_bvalid <= 0;

            if (s_arvalid && s_arready) begin ar_got <= 1; ar_q <= s_araddr; end
            if (reg_rd) begin
                ar_got <= 0; s_rvalid <= 1;
                s_rdata <= reg_rerr ? 32'b0 : reg_rdata; s_rresp <= reg_rerr ? ERR_RESP : 2'b00;
            end else if (s_rvalid && s_rready) s_rvalid <= 0;
        end
    end
endmodule
