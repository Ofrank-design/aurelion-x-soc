module sysinfo_regs
    import aurelion_map_pkg::*; import aurelion_util_pkg::*;
(
    input  logic        clk,
    input  logic        rst_n,
    input  logic        reg_wr,  input logic [11:0] reg_waddr, input logic [31:0] reg_wdata, input logic [3:0] reg_wstrb,
    output logic        reg_werr,
    input  logic        reg_rd,  input logic [11:0] reg_raddr, output logic [31:0] reg_rdata, output logic reg_rerr,
    input  logic        err_set,
    input  logic [31:0] err_addr
);
    localparam logic [31:0] ID = 32'hA0E1_0001, VERSION = 32'h0000_0700;
    logic [31:0] scratch, errA, beat, scr_w, scr_r;
    logic        berr;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin scratch <= 0; errA <= 0; beat <= 0; berr <= 0; scr_w <= 0; scr_r <= 0; end
        else begin
            beat <= beat + 1;
            if (reg_rd && reg_raddr[11:2] == SYSINFO_SCRATCH[11:2]) scr_r <= scr_r + 1;
            if (reg_wr && reg_waddr[11:2] == SYSINFO_SCRATCH[11:2]) scr_w <= scr_w + 1;
            if (err_set && !berr) begin berr <= 1; errA <= err_addr; end
            if (reg_wr) begin
                if (reg_waddr[11:2] == SYSINFO_SCRATCH[11:2]) scratch <= merge32(scratch, reg_wdata, reg_wstrb);
                if (reg_waddr[11:2] == SYSINFO_STATUS[11:2] && reg_wstrb[0] && reg_wdata[0]) berr <= err_set;  // clear; a simultaneous new error re-sets
                if (reg_waddr[11:2] == SYSINFO_STATUS[11:2] && reg_wstrb[0] && reg_wdata[0] && err_set) errA <= err_addr;
            end
        end
    end
    always_comb begin
        reg_rdata = 0; reg_rerr = 0; reg_werr = 0;
        case (reg_raddr[11:2])
            SYSINFO_ID[11:2]:        reg_rdata = ID;
            SYSINFO_VERSION[11:2]:   reg_rdata = VERSION;
            SYSINFO_SCRATCH[11:2]:   reg_rdata = scratch;
            SYSINFO_STATUS[11:2]:    reg_rdata = {31'b0, berr};
            SYSINFO_ERR_ADDR[11:2]:  reg_rdata = errA;
            SYSINFO_HEARTBEAT[11:2]: reg_rdata = beat;
            SYSINFO_SCR_WRITES[11:2]: reg_rdata = scr_w;
            SYSINFO_SCR_READS[11:2]:  reg_rdata = scr_r;
            default: reg_rerr = 1;
        endcase
        case (reg_waddr[11:2])
            SYSINFO_SCRATCH[11:2], SYSINFO_STATUS[11:2]: ;
            default: reg_werr = 1;
        endcase
    end
endmodule
