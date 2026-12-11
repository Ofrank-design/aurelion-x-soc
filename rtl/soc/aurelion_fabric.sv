// AXI4-Lite control fabric: decoder + one axil_to_reg adapter per slave. Register ports are flattened per slave.
module aurelion_fabric
    import aurelion_map_pkg::*;
(
    input  logic clk,
    input  logic rst_n,
    // AXI4-Lite master
    input  logic [31:0] m_awaddr, input logic m_awvalid, output logic m_awready,
    input  logic [31:0] m_wdata,  input logic [3:0] m_wstrb, input logic m_wvalid, output logic m_wready,
    output logic [1:0]  m_bresp,  output logic m_bvalid, input logic m_bready,
    input  logic [31:0] m_araddr, input logic m_arvalid, output logic m_arready,
    output logic [31:0] m_rdata,  output logic [1:0] m_rresp, output logic m_rvalid, input logic m_rready,
    // per-slave register ports
    output logic [N_SLAVES-1:0]      reg_wr,
    output logic [N_SLAVES*12-1:0]   reg_waddr,
    output logic [N_SLAVES*32-1:0]   reg_wdata,
    output logic [N_SLAVES*4-1:0]    reg_wstrb,
    input  logic [N_SLAVES-1:0]      reg_werr,
    output logic [N_SLAVES-1:0]      reg_rd,
    output logic [N_SLAVES*12-1:0]   reg_raddr,
    input  logic [N_SLAVES*32-1:0]   reg_rdata,
    input  logic [N_SLAVES-1:0]      reg_rerr
);
    localparam int N = N_SLAVES;
    logic [N*32-1:0] s_awaddr, s_wdata, s_araddr, s_rdata;
    logic [N*4-1:0]  s_wstrb;
    logic [N-1:0]    s_awvalid, s_awready, s_wvalid, s_wready, s_bvalid, s_bready, s_arvalid, s_arready, s_rvalid, s_rready;
    logic [N*2-1:0]  s_bresp, s_rresp;

    axil_decoder #(.N(N), .BASES(SLAVE_BASES), .MASKS(SLAVE_MASKS)) u_dec (
        .clk, .rst_n,
        .m_awaddr, .m_awvalid, .m_awready, .m_wdata, .m_wstrb, .m_wvalid, .m_wready,
        .m_bresp, .m_bvalid, .m_bready, .m_araddr, .m_arvalid, .m_arready,
        .m_rdata, .m_rresp, .m_rvalid, .m_rready,
        .s_awaddr, .s_awvalid, .s_awready, .s_wdata, .s_wstrb, .s_wvalid, .s_wready,
        .s_bresp, .s_bvalid, .s_bready, .s_araddr, .s_arvalid, .s_arready,
        .s_rdata, .s_rresp, .s_rvalid, .s_rready);

    for (genvar i = 0; i < N; i++) begin : g_slv
        axil_to_reg #(.AW(12)) u_a (
            .clk, .rst_n,
            .s_awaddr(s_awaddr[i*32 +: 12]), .s_awvalid(s_awvalid[i]), .s_awready(s_awready[i]),
            .s_wdata(s_wdata[i*32 +: 32]), .s_wstrb(s_wstrb[i*4 +: 4]), .s_wvalid(s_wvalid[i]), .s_wready(s_wready[i]),
            .s_bresp(s_bresp[i*2 +: 2]), .s_bvalid(s_bvalid[i]), .s_bready(s_bready[i]),
            .s_araddr(s_araddr[i*32 +: 12]), .s_arvalid(s_arvalid[i]), .s_arready(s_arready[i]),
            .s_rdata(s_rdata[i*32 +: 32]), .s_rresp(s_rresp[i*2 +: 2]), .s_rvalid(s_rvalid[i]), .s_rready(s_rready[i]),
            .reg_wr(reg_wr[i]), .reg_waddr(reg_waddr[i*12 +: 12]), .reg_wdata(reg_wdata[i*32 +: 32]),
            .reg_wstrb(reg_wstrb[i*4 +: 4]), .reg_werr(reg_werr[i]),
            .reg_rd(reg_rd[i]), .reg_raddr(reg_raddr[i*12 +: 12]), .reg_rdata(reg_rdata[i*32 +: 32]), .reg_rerr(reg_rerr[i]));
    end
endmodule
