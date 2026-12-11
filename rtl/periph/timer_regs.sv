module timer_regs
    import aurelion_map_pkg::*; import aurelion_util_pkg::*;
(
    input  logic        clk,
    input  logic        rst_n,
    input  logic        reg_wr,  input logic [11:0] reg_waddr, input logic [31:0] reg_wdata, input logic [3:0] reg_wstrb,
    output logic        reg_werr,
    input  logic        reg_rd,  input logic [11:0] reg_raddr, output logic [31:0] reg_rdata, output logic reg_rerr,
    output logic        irq
);
    logic [63:0] mtime, cmp;
    logic        en;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin mtime <= 0; cmp <= '1; en <= 1; end
        else begin
            if (en) mtime <= mtime + 64'd1;
            if (reg_wr) case (reg_waddr[11:2])
                TIMER_MTIME_LO[11:2]: mtime[31:0]  <= merge32(mtime[31:0],  reg_wdata, reg_wstrb);
                TIMER_MTIME_HI[11:2]: mtime[63:32] <= merge32(mtime[63:32], reg_wdata, reg_wstrb);
                TIMER_CMP_LO[11:2]:   cmp[31:0]    <= merge32(cmp[31:0],    reg_wdata, reg_wstrb);
                TIMER_CMP_HI[11:2]:   cmp[63:32]   <= merge32(cmp[63:32],   reg_wdata, reg_wstrb);
                TIMER_CTRL[11:2]:     if (reg_wstrb[0]) en <= reg_wdata[0];
                default: ;
            endcase
        end
    end
    assign irq = (mtime >= cmp);
    always_comb begin
        reg_rdata = 0; reg_rerr = 0; reg_werr = 0;
        case (reg_raddr[11:2])
            TIMER_MTIME_LO[11:2]: reg_rdata = mtime[31:0];
            TIMER_MTIME_HI[11:2]: reg_rdata = mtime[63:32];
            TIMER_CMP_LO[11:2]:   reg_rdata = cmp[31:0];
            TIMER_CMP_HI[11:2]:   reg_rdata = cmp[63:32];
            TIMER_CTRL[11:2]:     reg_rdata = {31'b0, en};
            default: reg_rerr = 1;
        endcase
        case (reg_waddr[11:2])
            TIMER_MTIME_LO[11:2], TIMER_MTIME_HI[11:2], TIMER_CMP_LO[11:2], TIMER_CMP_HI[11:2], TIMER_CTRL[11:2]: ;
            default: reg_werr = 1;
        endcase
    end
endmodule
