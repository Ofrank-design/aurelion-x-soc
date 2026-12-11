// DSP stream adapter around the fir-iir-equalizer core (eq_top, VHDL exported to Verilog by GHDL).
// Stream in: one 32-bit word per sample, sample = data[15:0] (upper bits ignored). Stream out: sample sign-extended.
// The core needs >= 4 clocks between samples and has no output backpressure, so the adapter
//  - accepts a sample only when the 4-clock spacing has elapsed,
//  - accepts only while (accepted - read out) < DEPTH, so the result FIFO can never overflow,
//  - carries the stream `last` flag through a side FIFO in lockstep with the samples.
// Samples are processed strictly in order; every accepted sample produces exactly one result.
module dsp_regs
    import aurelion_map_pkg::*; import aurelion_util_pkg::*;
#(parameter int DEPTH = 16) (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        reg_wr,  input logic [11:0] reg_waddr, input logic [31:0] reg_wdata, input logic [3:0] reg_wstrb,
    output logic        reg_werr,
    input  logic        reg_rd,  input logic [11:0] reg_raddr, output logic [31:0] reg_rdata, output logic reg_rerr,
    output logic        route,
    input  logic        in_valid, output logic in_ready, input logic [31:0] in_data, input logic in_last,
    output logic        out_valid, input logic out_ready, output logic [31:0] out_data, output logic out_last
);
    localparam int PW = $clog2(DEPTH);
    localparam logic [PW:0] DEPTH_W = (PW+1)'(DEPTH);
    logic srst;
    logic [2:0] cool;
    logic [PW:0] inflight;
    logic [31:0] in_cnt, out_cnt;

    wire eq_rst = !rst_n || srst;
    wire accept = in_valid && in_ready;
    assign in_ready = route && !srst && (cool == 3'd0) && (inflight < DEPTH_W);

    logic signed [15:0] eq_out;
    logic               eq_ov, eq_ov_valid;
    eq_top u_eq (.clk, .rst(eq_rst), .sample_in(in_data[15:0]), .sample_in_valid(accept),
                 .sample_out(eq_out), .sample_out_valid(eq_ov_valid), .overrun(eq_ov));

    // result FIFO and last-flag FIFO
    logic [15:0] rf [0:DEPTH-1];
    logic        lf [0:DEPTH-1];
    logic [PW-1:0] rwp, rrp, lwp, lrp;
    logic [PW:0]  rcnt;
    wire pop = out_valid && out_ready;
    assign out_valid = (rcnt != 0);
    assign out_data  = {{16{rf[rrp][15]}}, rf[rrp]};
    assign out_last  = lf[lrp];

    function automatic logic [PW-1:0] inc(input logic [PW-1:0] x);
        inc = (x == PW'(DEPTH-1)) ? '0 : x + 1'b1;
    endfunction

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            srst <= 0; route <= 0; cool <= 0; inflight <= 0; in_cnt <= 0; out_cnt <= 0;
            rwp <= 0; rrp <= 0; lwp <= 0; lrp <= 0; rcnt <= 0;
        end else begin
            srst <= 0;
            if (srst) begin
                cool <= 0; inflight <= 0; in_cnt <= 0; out_cnt <= 0; rwp <= 0; rrp <= 0; lwp <= 0; lrp <= 0; rcnt <= 0;
            end else begin
                if (cool != 0) cool <= cool - 1'b1;
                if (accept) begin
                    cool <= 3'd3; in_cnt <= in_cnt + 1;
                    lf[lwp] <= in_last; lwp <= inc(lwp);
                end
                if (eq_ov_valid) begin rf[rwp] <= eq_out; rwp <= inc(rwp); end
                case ({eq_ov_valid, pop})
                    2'b10:   rcnt <= rcnt + 1'b1;
                    2'b01:   rcnt <= rcnt - 1'b1;
                    default: ;
                endcase
                if (pop) begin rrp <= inc(rrp); lrp <= inc(lrp); out_cnt <= out_cnt + 1; end
                case ({accept, pop})
                    2'b10:   inflight <= inflight + 1'b1;
                    2'b01:   inflight <= inflight - 1'b1;
                    default: ;
                endcase
            end
            if (reg_wr && reg_waddr[11:2] == DSP_CTRL[11:2] && reg_wstrb[0]) begin
                route <= reg_wdata[0];
                if (reg_wdata[1]) srst <= 1;
            end
        end
    end

    logic ov_sticky;
    always_ff @(posedge clk or negedge rst_n)
        if (!rst_n) ov_sticky <= 0; else if (srst) ov_sticky <= 0; else if (eq_ov) ov_sticky <= 1;

    always_comb begin
        reg_rdata = 0; reg_rerr = 0; reg_werr = 0;
        case (reg_raddr[11:2])
            DSP_ID[11:2]:        reg_rdata = 32'hD500_0001;
            DSP_CTRL[11:2]:      reg_rdata = {31'b0, route};
            DSP_STATUS[11:2]:    reg_rdata = {23'b0, inflight[PW], inflight[3:0], 2'b0, out_valid, ov_sticky};
            DSP_IN_COUNT[11:2]:  reg_rdata = in_cnt;
            DSP_OUT_COUNT[11:2]: reg_rdata = out_cnt;
            default: reg_rerr = 1;
        endcase
        case (reg_waddr[11:2])
            DSP_CTRL[11:2]: ;
            default: reg_werr = 1;
        endcase
    end
endmodule
