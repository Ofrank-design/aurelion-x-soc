module irqc_regs
    import aurelion_map_pkg::*; import aurelion_util_pkg::*;
(
    input  logic        clk,
    input  logic        rst_n,
    input  logic        reg_wr,  input logic [11:0] reg_waddr, input logic [31:0] reg_wdata, input logic [3:0] reg_wstrb,
    output logic        reg_werr,
    input  logic        reg_rd,  input logic [11:0] reg_raddr, output logic [31:0] reg_rdata, output logic reg_rerr,
    input  logic [7:0]  src,
    output logic        irq_out
);
    logic [7:0] en;
    always_ff @(posedge clk or negedge rst_n)
        if (!rst_n) en <= 0;
        else if (reg_wr && reg_waddr[11:2] == IRQC_ENABLE[11:2] && reg_wstrb[0]) en <= reg_wdata[7:0];
    assign irq_out = |(src & en);
    always_comb begin
        reg_rdata = 0; reg_rerr = 0; reg_werr = 0;
        case (reg_raddr[11:2])
            IRQC_RAW[11:2]:    reg_rdata = {24'b0, src};
            IRQC_ENABLE[11:2]: reg_rdata = {24'b0, en};
            IRQC_ACTIVE[11:2]: reg_rdata = {24'b0, src & en};
            default: reg_rerr = 1;
        endcase
        if (reg_waddr[11:2] != IRQC_ENABLE[11:2]) reg_werr = 1;
    end
endmodule
