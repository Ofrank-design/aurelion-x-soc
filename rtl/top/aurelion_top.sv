// AURELION-X I0 skeleton: one clock, synchronized reset, read-only ID/STATUS
// registers and a read/write SCRATCH register on a simple register port.
// Register map (offset): 0x0 ID (RO, 0xA0E1_0001), 0x4 STATUS (RO), 0x8 SCRATCH (RW)
// STATUS[0]=reset released, STATUS[31:8]=free-running heartbeat counter[23:0]
module aurelion_top (
    input  logic        clk,
    input  logic        arst_n,
    input  logic        reg_we,
    input  logic [3:0]  reg_addr,
    input  logic [31:0] reg_wdata,
    output logic [31:0] reg_rdata,
    output logic        rst_done
);
    localparam logic [31:0] ID = 32'hA0E1_0001;
    logic srst_n;
    reset_sync u_rs (.clk, .arst_n, .srst_n);

    logic [23:0] beat;
    logic [31:0] scratch;
    always_ff @(posedge clk or negedge srst_n)
        if (!srst_n) begin beat <= '0; scratch <= '0; end
        else begin
            beat <= beat + 24'd1;
            if (reg_we && reg_addr == 4'h8) scratch <= reg_wdata;
        end

    assign rst_done = srst_n;
    always_comb
        case (reg_addr)
            4'h0:    reg_rdata = ID;
            4'h4:    reg_rdata = {beat, 7'b0, srst_n};
            4'h8:    reg_rdata = scratch;
            default: reg_rdata = 32'b0;
        endcase
endmodule
