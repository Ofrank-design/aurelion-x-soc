// NoC ingress adapter and register block (clk domain). Converts the DMA stream into router words.
// Packet format v1 (docs/spec/noc.md): stream beat 0 is the header, the stream's `last` ends the packet.
//   header = { tag[31:8], reserved[7:2] (must be 0), dest[1:0] }
// A good packet is forwarded beat for beat (header first, sop on the header, eop on `last`).
// A header with reserved bits set drops the whole packet (every beat consumed, nothing forwarded) and is counted.
module noc_regs
    import aurelion_map_pkg::*; import aurelion_util_pkg::*;
(
    input  logic        clk,
    input  logic        rst_n,
    input  logic        reg_wr,  input logic [11:0] reg_waddr, input logic [31:0] reg_wdata, input logic [3:0] reg_wstrb,
    output logic        reg_werr,
    input  logic        reg_rd,  input logic [11:0] reg_raddr, output logic [31:0] reg_rdata, output logic reg_rerr,
    output logic        route,
    // DMA stream in
    input  logic        s_valid, output logic s_ready, input logic [31:0] s_data, input logic s_last,
    // router write side (same clock)
    output logic        r_enable,
    output logic        r_valid, input logic r_ready, output logic r_sop, output logic r_eop,
    output logic [1:0]  r_dest, output logic [31:0] r_data,
    input  logic [15:0] r_malformed,
    input  logic        r_wr_full,
    input  logic        r_link_up_async     // level from the egress clock domain
);
    logic        in_pkt, drop_pkt, enable_q;
    logic [1:0]  dest_q;
    logic [31:0] pkts, words, drops;
    logic [1:0]  lu;

    wire first    = !in_pkt;
    wire bad_hdr  = first && (s_data[7:2] != 6'b0);
    wire dropping = drop_pkt || bad_hdr;          // this beat belongs to a dropped packet
    wire fwd      = s_valid && !dropping;

    assign r_enable = enable_q;
    assign r_valid  = fwd;
    assign r_sop    = first;
    assign r_eop    = s_last;
    assign r_dest   = first ? s_data[1:0] : dest_q;
    assign r_data   = s_data;
    assign s_ready  = dropping ? enable_q : r_ready;   // drop path still needs the adapter enabled
    wire   take     = s_valid && s_ready;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            in_pkt <= 0; drop_pkt <= 0; dest_q <= 0; pkts <= 0; words <= 0; drops <= 0; lu <= 0;
            enable_q <= 0; route <= 0;
        end else begin
            lu <= {lu[0], r_link_up_async};
            if (take) begin
                if (first) dest_q <= s_data[1:0];
                if (dropping) begin
                    if (bad_hdr) drops <= drops + 1;
                    drop_pkt <= !s_last;
                    in_pkt <= !s_last;
                end else begin
                    words <= words + 1;
                    if (s_last) pkts <= pkts + 1;
                    in_pkt <= !s_last;
                    drop_pkt <= 1'b0;
                end
            end
            if (reg_wr && reg_waddr[11:2] == NOC_CTRL[11:2] && reg_wstrb[0]) begin
                enable_q <= reg_wdata[0]; route <= reg_wdata[1];
            end
        end
    end

    always_comb begin
        reg_rdata = 0; reg_rerr = 0; reg_werr = 0;
        case (reg_raddr[11:2])
            NOC_CTRL[11:2]:      reg_rdata = {30'b0, route, enable_q};
            NOC_STATUS[11:2]:    reg_rdata = {30'b0, r_wr_full, lu[1]};
            NOC_PKTS_IN[11:2]:   reg_rdata = pkts;
            NOC_WORDS_IN[11:2]:  reg_rdata = words;
            NOC_DROP_HDR[11:2]:  reg_rdata = drops;
            NOC_MALFORMED[11:2]: reg_rdata = {16'b0, r_malformed};
            default: reg_rerr = 1;
        endcase
        reg_werr = (reg_waddr[11:2] != NOC_CTRL[11:2]);
    end
endmodule
