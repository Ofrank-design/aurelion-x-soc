// SHA-256 compression core (FIPS 180-4), one round per clock, 64 clocks per block.
// start: process `block` (word 0 = block[511:480]); init: restart from the standard IV first, otherwise continue from the
// previous digest (multi-block messages). Padding is done by software. digest is valid while !busy.
module sha256_core (
    input  logic         clk,
    input  logic         rst_n,
    input  logic         start,
    input  logic         init,
    input  logic [511:0] block,
    output logic         busy,
    output logic [255:0] digest
);
`include "sha256_k.svh"
    logic [31:0] w [0:15];
    logic [31:0] a, b, c, d, e, f, g, h;
    logic [31:0] hs [0:7];
    logic [5:0]  t;
    logic        run;

    function automatic logic [31:0] rotr(input logic [31:0] x, input int n); rotr = (x >> n) | (x << (32 - n)); endfunction
    wire [31:0] s0w  = rotr(w[1], 7)  ^ rotr(w[1], 18)  ^ (w[1]  >> 3);
    wire [31:0] s1w  = rotr(w[14], 17) ^ rotr(w[14], 19) ^ (w[14] >> 10);
    wire [31:0] wt   = (!t[5] && !t[4]) ? w[0] : (s1w + w[9] + s0w + w[0]);
    wire [31:0] bs1  = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25);
    wire [31:0] bs0  = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22);
    wire [31:0] ch   = (e & f) ^ (~e & g);
    wire [31:0] maj  = (a & b) ^ (a & c) ^ (b & c);
    wire [31:0] t1   = h + bs1 + ch + sha_k(t) + wt;
    wire [31:0] t2   = bs0 + maj;
    wire [31:0] na = t1 + t2, ne = d + t1;
    wire [255:0] nxt = {na, a, b, c, ne, e, f, g};

    assign busy = run;
    always_comb for (int i = 0; i < 8; i++) digest[255 - 32*i -: 32] = hs[i];

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            t <= 0; run <= 0;
            for (int i = 0; i < 16; i++) w[i] <= 0;
            for (int i = 0; i < 8; i++) hs[i] <= sha_iv(3'(i));
            {a, b, c, d, e, f, g, h} <= '0;
        end else if (run) begin
            for (int i = 0; i < 15; i++) w[i] <= w[i+1];
            w[15] <= wt;
            h <= g; g <= f; f <= e; e <= ne; d <= c; c <= b; b <= a; a <= na;
            t <= t + 6'd1;
            if (t == 6'd63) begin
                run <= 1'b0;
                for (int i = 0; i < 8; i++) hs[i] <= hs[i] + nxt[255 - 32*i -: 32];
            end
        end else if (start) begin
            for (int i = 0; i < 16; i++) w[i] <= block[511 - 32*i -: 32];
            if (init) begin
                for (int i = 0; i < 8; i++) hs[i] <= sha_iv(3'(i));
                {a, b, c, d, e, f, g, h} <= {sha_iv(3'd0), sha_iv(3'd1), sha_iv(3'd2), sha_iv(3'd3), sha_iv(3'd4), sha_iv(3'd5), sha_iv(3'd6), sha_iv(3'd7)};
            end else {a, b, c, d, e, f, g, h} <= {hs[0], hs[1], hs[2], hs[3], hs[4], hs[5], hs[6], hs[7]};
            t <= 6'd0; run <= 1'b1;
        end
    end
endmodule
