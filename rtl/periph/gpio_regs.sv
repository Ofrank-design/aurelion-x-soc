module gpio_regs
    import aurelion_map_pkg::*; import aurelion_util_pkg::*;
(
    input  logic        clk,
    input  logic        rst_n,
    input  logic        reg_wr,  input logic [11:0] reg_waddr, input logic [31:0] reg_wdata, input logic [3:0] reg_wstrb,
    output logic        reg_werr,
    input  logic        reg_rd,  input logic [11:0] reg_raddr, output logic [31:0] reg_rdata, output logic reg_rerr,
    input  logic [31:0] pin_in,
    output logic [31:0] pin_out,
    output logic [31:0] pin_oe,
    output logic        irq
);
    logic [31:0] out_q, dir_q, irq_en, irq_st, s1, s2, prev;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin out_q <= 0; dir_q <= 0; irq_en <= 0; irq_st <= 0; s1 <= 0; s2 <= 0; prev <= 0; end
        else begin
            s1 <= pin_in; s2 <= s1; prev <= s2;
            irq_st <= irq_st | (s2 & ~prev);
            if (reg_wr) case (reg_waddr[11:2])
                GPIO_OUT[11:2]:    out_q  <= merge32(out_q, reg_wdata, reg_wstrb);
                GPIO_DIR[11:2]:    dir_q  <= merge32(dir_q, reg_wdata, reg_wstrb);
                GPIO_SET[11:2]:    out_q  <= out_q | merge32(32'b0, reg_wdata, reg_wstrb);
                GPIO_CLR[11:2]:    out_q  <= out_q & ~merge32(32'b0, reg_wdata, reg_wstrb);
                GPIO_IRQ_EN[11:2]: irq_en <= merge32(irq_en, reg_wdata, reg_wstrb);
                GPIO_IRQ_ST[11:2]: irq_st <= (irq_st | (s2 & ~prev)) & ~merge32(32'b0, reg_wdata, reg_wstrb);
                default: ;
            endcase
        end
    end
    assign pin_out = out_q;
    assign pin_oe  = dir_q;
    assign irq     = |(irq_st & irq_en);
    always_comb begin
        reg_rdata = 0; reg_rerr = 0; reg_werr = 0;
        case (reg_raddr[11:2])
            GPIO_OUT[11:2]:    reg_rdata = out_q;
            GPIO_DIR[11:2]:    reg_rdata = dir_q;
            GPIO_IN[11:2]:     reg_rdata = s2;
            GPIO_SET[11:2], GPIO_CLR[11:2]: reg_rdata = 0;
            GPIO_IRQ_EN[11:2]: reg_rdata = irq_en;
            GPIO_IRQ_ST[11:2]: reg_rdata = irq_st;
            default: reg_rerr = 1;
        endcase
        case (reg_waddr[11:2])
            GPIO_OUT[11:2], GPIO_DIR[11:2], GPIO_SET[11:2], GPIO_CLR[11:2], GPIO_IRQ_EN[11:2], GPIO_IRQ_ST[11:2]: ;
            default: reg_werr = 1;   // includes writes to read-only IN
        endcase
    end
endmodule
