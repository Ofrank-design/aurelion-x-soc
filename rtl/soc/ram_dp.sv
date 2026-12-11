// True dual-port SRAM, 32-bit words with byte strobes, registered reads (data one clock after address).
// Port A: CPU. Port B: DMA. Same-cycle write to the same byte: port A wins. A read on one port in the
// cycle the other writes the same word returns the OLD data. Same interface and word0 probe as upstream ram_mem.
module ram_dp #(parameter int WORDS = 1024) (
    input  logic        clk,
    input  logic [31:0] a_addr,
    input  logic [31:0] a_wdata,
    input  logic [3:0]  a_wstrb,
    output logic [31:0] a_rdata,
    input  logic [31:0] b_addr,
    input  logic [31:0] b_wdata,
    input  logic [3:0]  b_wstrb,
    output logic [31:0] b_rdata,
    input  logic [31:0] c_addr,       // port C: instruction fetch, read only
    output logic [31:0] c_rdata
);
    localparam int AW = $clog2(WORDS);
    logic [7:0] m0 [0:WORDS-1];
    logic [7:0] m1 [0:WORDS-1];
    logic [7:0] m2 [0:WORDS-1];
    logic [7:0] m3 [0:WORDS-1];
    integer k;
    initial for (k = 0; k < WORDS; k = k + 1) begin
        m0[k] = 8'h00; m1[k] = 8'h00; m2[k] = 8'h00; m3[k] = 8'h00;
    end
    wire [AW-1:0] ai = a_addr[AW+1:2];
    wire [AW-1:0] bi = b_addr[AW+1:2];
    wire [AW-1:0] ci = c_addr[AW+1:2];
    always_ff @(posedge clk) begin
        // port B first, port A last: A wins a same-byte collision
        if (b_wstrb[0]) m0[bi] <= b_wdata[7:0];
        if (b_wstrb[1]) m1[bi] <= b_wdata[15:8];
        if (b_wstrb[2]) m2[bi] <= b_wdata[23:16];
        if (b_wstrb[3]) m3[bi] <= b_wdata[31:24];
        if (a_wstrb[0]) m0[ai] <= a_wdata[7:0];
        if (a_wstrb[1]) m1[ai] <= a_wdata[15:8];
        if (a_wstrb[2]) m2[ai] <= a_wdata[23:16];
        if (a_wstrb[3]) m3[ai] <= a_wdata[31:24];
        a_rdata <= {m3[ai], m2[ai], m1[ai], m0[ai]};
        b_rdata <= {m3[bi], m2[bi], m1[bi], m0[bi]};
        c_rdata <= {m3[ci], m2[ci], m1[ci], m0[ci]};
    end
    wire [31:0] word0 = {m3[0], m2[0], m1[0], m0[0]};   // handy for testbenches
endmodule
