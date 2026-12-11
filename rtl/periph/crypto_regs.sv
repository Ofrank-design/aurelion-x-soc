// AES-128-GCM peripheral: policy wrapper around the upstream aes_gcm_engine (VHDL, exported to Verilog, ADR-0007).
// Policy enforced here, in hardware (docs/spec/crypto.md):
//   * key words are write-only, rejected while a key is loaded or an operation runs (ZEROIZE first), never readable
//   * encrypt IV = {IV_FIXED, 64 bit counter}, built by hardware and incremented at every encrypt START, so an IV
//     is never reused for a loaded key; software cannot choose an encrypt IV. Counter exhausted -> refuse
//   * decrypt output stays in a private buffer and is released only if the engine's tag compare passed;
//     on failure the buffer is wiped, DOUT reads 0 with a bus error, the tag is not shown (no tag oracle)
//   * ZEROIZE wipes every secret-dependent register here and overwrites the engine's internal key copy by running
//     one dummy zero-key transaction; it is allowed at any time and ends in a known state
//   * any failed START leaves the engine untouched (fail closed) and sets a sticky error code
module crypto_regs
    import aurelion_map_pkg::*; import aurelion_util_pkg::*;
#(
    parameter logic [63:0] CTR_RESET = 64'd0     // test hook: start the nonce counter near its limit
)(
    input  logic        clk,
    input  logic        rst_n,
    input  logic        reg_wr,  input logic [11:0] reg_waddr, input logic [31:0] reg_wdata, input logic [3:0] reg_wstrb,
    output logic        reg_werr,
    input  logic        reg_rd,  input logic [11:0] reg_raddr, output logic [31:0] reg_rdata, output logic reg_rerr
);
    localparam int MAX_DATA = 64;
    localparam logic [31:0] VER = 32'hC0DE_0001;

    // ---- engine ----
    logic         eng_rst, eng_start, eng_in_valid, eng_in_ready, eng_in_is_aad, eng_out_valid;
    logic         eng_busy, eng_done, eng_error, eng_auth_ok;
    logic [127:0] eng_key, eng_in_block, eng_out_block, eng_tag_out, eng_tag_in;
    logic [95:0]  eng_iv;
    logic [11:0]  eng_aad_len, eng_data_len;
    logic [4:0]   eng_out_bytes;
    logic         dec_q;
    aes_gcm_engine u_eng (.clk, .rst(eng_rst | ~rst_n), .start(eng_start), .decrypt(dec_q), .key(eng_key), .iv(eng_iv),
        .aad_len(eng_aad_len), .data_len(eng_data_len), .tag_in(eng_tag_in),
        .in_valid(eng_in_valid), .in_block(eng_in_block), .in_ready(eng_in_ready), .in_is_aad(eng_in_is_aad),
        .out_valid(eng_out_valid), .out_block(eng_out_block), .out_bytes(eng_out_bytes),
        .busy(eng_busy), .done(eng_done), .error(eng_error), .tag_out(eng_tag_out), .auth_ok(eng_auth_ok));

    // ---- state ----
    logic [127:0] key_q, tagin_q, tag_q, din_q;
    logic [95:0]  ivin_q, ivl_q, ivused_q;
    logic [31:0]  fixed_q, aadlen_q, datalen_q;
    logic [63:0]  ctr;
    logic [3:0]   kmask;
    logic         act, start_p, din_full, done_q, afail_q, err_q, rel;
    logic [3:0]   ecode;
    logic [1:0]   zst;                       // 0 idle, 1 engine reset, 2 dummy start, 3 wait done
    logic [127:0] obuf [0:3];
    logic [4:0]   olen [0:3];
    logic [2:0]   ocnt, rdi;

    wire key_valid = &kmask;
    wire zeroizing = (zst != 2'd0);
    wire busy_all  = act || zeroizing;
    assign eng_rst      = (zst == 2'd1);
    assign eng_start    = start_p || (zst == 2'd2);
    assign eng_key      = key_q;
    assign eng_iv       = ivl_q;
    assign eng_aad_len  = aadlen_q[11:0];
    assign eng_data_len = datalen_q[11:0];
    assign eng_tag_in   = tagin_q;
    assign eng_in_block = din_q;
    assign eng_in_valid = din_full && act;

    wire avail = rel && (rdi < ocnt);
    wire [9:0] wa = reg_waddr[11:2];
    wire [9:0] ra = reg_raddr[11:2];
    wire is_key  = (wa >= CRYPTO_KEY0[11:2]) && (wa <= CRYPTO_KEY3[11:2]);
    wire is_din  = (wa >= CRYPTO_DIN0[11:2]) && (wa <= CRYPTO_DIN3[11:2]);
    wire is_ivin = (wa >= CRYPTO_IV_IN0[11:2]) && (wa <= CRYPTO_IV_IN2[11:2]);
    wire is_tagin= (wa >= CRYPTO_TAG_IN0[11:2]) && (wa <= CRYPTO_TAG_IN3[11:2]);
    wire full_w  = (reg_wstrb == 4'hF);

    // bus-visible rule violations (nothing is changed on these)
    always_comb begin
        reg_werr = 1'b0;
        if (reg_wr) begin
            if (is_key) reg_werr = !full_w || key_valid || busy_all;
            else if (wa == CRYPTO_IV_FIXED[11:2]) reg_werr = !full_w || key_valid || busy_all;
            else if (is_din) reg_werr = !full_w || din_full || !act;
            else if (is_ivin || is_tagin || wa == CRYPTO_AAD_LEN[11:2] || wa == CRYPTO_DATA_LEN[11:2]) reg_werr = !full_w || busy_all;
            else if (wa == CRYPTO_CTRL[11:2]) reg_werr = 1'b0;
            else reg_werr = 1'b1;
        end
    end

    wire wr_ok = reg_wr && !reg_werr;
    wire cz    = wr_ok && wa == CRYPTO_CTRL[11:2] && reg_wstrb[0] && reg_wdata[2];       // ZEROIZE
    wire cs    = wr_ok && wa == CRYPTO_CTRL[11:2] && reg_wstrb[0] && reg_wdata[0] && !reg_wdata[2];   // START
    wire c_dec = reg_wdata[1];

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            key_q <= 0; tagin_q <= 0; tag_q <= 0; din_q <= 0; ivin_q <= 0; ivl_q <= 0; ivused_q <= 0;
            fixed_q <= 0; aadlen_q <= 0; datalen_q <= 0; ctr <= CTR_RESET; kmask <= 0;
            act <= 0; start_p <= 0; din_full <= 0; done_q <= 0; afail_q <= 0; err_q <= 0; rel <= 0;
            ecode <= 0; zst <= 0; ocnt <= 0; rdi <= 0; dec_q <= 0;
            for (int i = 0; i < 4; i++) begin obuf[i] <= 0; olen[i] <= 0; end
        end else begin
            start_p <= 1'b0;
            // ---- register writes ----
            if (wr_ok) begin
                if (is_key) begin
                    key_q[(3 - (wa - CRYPTO_KEY0[11:2])) * 32 +: 32] <= reg_wdata;
                    kmask[2'(wa - CRYPTO_KEY0[11:2])] <= 1'b1;
                end
                if (wa == CRYPTO_IV_FIXED[11:2]) fixed_q <= reg_wdata;
                if (is_ivin)  ivin_q[(2 - (wa - CRYPTO_IV_IN0[11:2])) * 32 +: 32] <= reg_wdata;
                if (is_tagin) tagin_q[(3 - (wa - CRYPTO_TAG_IN0[11:2])) * 32 +: 32] <= reg_wdata;
                if (wa == CRYPTO_AAD_LEN[11:2])  aadlen_q  <= reg_wdata;
                if (wa == CRYPTO_DATA_LEN[11:2]) datalen_q <= reg_wdata;
                if (is_din) begin
                    din_q[(3 - (wa - CRYPTO_DIN0[11:2])) * 32 +: 32] <= reg_wdata;
                    if (wa == CRYPTO_DIN3[11:2]) din_full <= 1'b1;
                end
            end
            if (reg_wr && reg_werr && (is_key || wa == CRYPTO_IV_FIXED[11:2])) begin err_q <= 1; ecode <= 4'd5; end
            if (reg_wr && reg_werr && is_din) begin err_q <= 1; ecode <= 4'd6; end
            // ---- START ----
            if (cs) begin
                if (busy_all)                               begin err_q <= 1; ecode <= 4'd1; end
                else if (!key_valid)                        begin err_q <= 1; ecode <= 4'd2; end
                else if (datalen_q > MAX_DATA || aadlen_q > 4095) begin err_q <= 1; ecode <= 4'd3; end
                else if (!c_dec && ctr == 64'hFFFF_FFFF_FFFF_FFFF) begin err_q <= 1; ecode <= 4'd4; end
                else begin
                    act <= 1; start_p <= 1; dec_q <= c_dec; done_q <= 0; afail_q <= 0; rel <= 0; ocnt <= 0; rdi <= 0;
                    din_full <= 0; tag_q <= 0; err_q <= 0; ecode <= 0;
                    for (int i = 0; i < 4; i++) begin obuf[i] <= 0; olen[i] <= 0; end
                    if (c_dec) ivl_q <= ivin_q;
                    else begin ivl_q <= {fixed_q, ctr}; ivused_q <= {fixed_q, ctr}; ctr <= ctr + 64'd1; end
                end
            end
            if (wr_ok && wa == CRYPTO_CTRL[11:2] && reg_wstrb[0] && reg_wdata[3] && !cs && !cz) begin
                done_q <= 0; afail_q <= 0; err_q <= 0; ecode <= 0;
            end
            // ---- engine results ----
            if (din_full && eng_in_ready && act) din_full <= 1'b0;
            if (eng_out_valid && act && !zeroizing && ocnt < 3'd4) begin
                obuf[ocnt[1:0]] <= eng_out_block; olen[ocnt[1:0]] <= eng_out_bytes; ocnt <= ocnt + 3'd1;
            end
            if (eng_done && act && !zeroizing) begin
                act <= 0; done_q <= 1;
                if (dec_q) begin
                    if (eng_auth_ok) rel <= 1;
                    else begin
                        afail_q <= 1; ocnt <= 0; rdi <= 0;
                        for (int i = 0; i < 4; i++) begin obuf[i] <= 0; olen[i] <= 0; end
                    end
                end else begin rel <= 1; tag_q <= eng_tag_out; end
            end
            // ---- output pop ----
            if (reg_rd && ra == CRYPTO_DOUT3[11:2] && avail) begin
                obuf[rdi[1:0]] <= 0; olen[rdi[1:0]] <= 0; rdi <= rdi + 3'd1;
            end
            // ---- zeroize sequence (overrides everything above) ----
            case (zst)
                2'd1: zst <= 2'd2;
                2'd2: zst <= 2'd3;
                2'd3: if (eng_done) zst <= 2'd0;
                default: ;
            endcase
            if (cz) begin
                key_q <= 0; kmask <= 0; fixed_q <= 0; ivin_q <= 0; ivl_q <= 0; ivused_q <= 0;
                tagin_q <= 0; tag_q <= 0; din_q <= 0; din_full <= 0; aadlen_q <= 0; datalen_q <= 0; dec_q <= 0;
                act <= 0; start_p <= 0; done_q <= 0; afail_q <= 0; err_q <= 0; ecode <= 0; rel <= 0; ocnt <= 0; rdi <= 0;
                for (int i = 0; i < 4; i++) begin obuf[i] <= 0; olen[i] <= 0; end
                zst <= 2'd1;
            end
        end
    end

    // ---- reads ----
    wire [127:0] dout_blk = avail ? obuf[rdi[1:0]] : 128'b0;
    wire         show_tag = rel && !dec_q;
    always_comb begin
        reg_rdata = 32'b0; reg_rerr = 1'b0;
        case (ra)
            CRYPTO_CTRL[11:2]:      reg_rdata = {29'b0, 1'b0, dec_q, 1'b0};
            CRYPTO_STATUS[11:2]:    reg_rdata = {19'b0, zeroizing, ecode, err_q, avail, eng_in_is_aad && act, (eng_in_ready && !din_full && act),
                                                 key_valid, afail_q, done_q, busy_all};
            CRYPTO_AAD_LEN[11:2]:   reg_rdata = aadlen_q;
            CRYPTO_DATA_LEN[11:2]:  reg_rdata = datalen_q;
            CRYPTO_IV_FIXED[11:2]:  reg_rdata = fixed_q;
            CRYPTO_IV_IN0[11:2]:    reg_rdata = ivin_q[95:64];
            CRYPTO_IV_IN1[11:2]:    reg_rdata = ivin_q[63:32];
            CRYPTO_IV_IN2[11:2]:    reg_rdata = ivin_q[31:0];
            CRYPTO_IV_USED0[11:2]:  reg_rdata = ivused_q[95:64];
            CRYPTO_IV_USED1[11:2]:  reg_rdata = ivused_q[63:32];
            CRYPTO_IV_USED2[11:2]:  reg_rdata = ivused_q[31:0];
            CRYPTO_NONCE_CTR[11:2]: reg_rdata = ctr[31:0];
            CRYPTO_TAG_IN0[11:2]:   reg_rdata = tagin_q[127:96];
            CRYPTO_TAG_IN1[11:2]:   reg_rdata = tagin_q[95:64];
            CRYPTO_TAG_IN2[11:2]:   reg_rdata = tagin_q[63:32];
            CRYPTO_TAG_IN3[11:2]:   reg_rdata = tagin_q[31:0];
            CRYPTO_TAG_OUT0[11:2]:  reg_rdata = show_tag ? tag_q[127:96] : 32'b0;
            CRYPTO_TAG_OUT1[11:2]:  reg_rdata = show_tag ? tag_q[95:64]  : 32'b0;
            CRYPTO_TAG_OUT2[11:2]:  reg_rdata = show_tag ? tag_q[63:32]  : 32'b0;
            CRYPTO_TAG_OUT3[11:2]:  reg_rdata = show_tag ? tag_q[31:0]   : 32'b0;
            CRYPTO_DOUT0[11:2]:     begin reg_rdata = dout_blk[127:96]; reg_rerr = !avail; end
            CRYPTO_DOUT1[11:2]:     begin reg_rdata = dout_blk[95:64];  reg_rerr = !avail; end
            CRYPTO_DOUT2[11:2]:     begin reg_rdata = dout_blk[63:32];  reg_rerr = !avail; end
            CRYPTO_DOUT3[11:2]:     begin reg_rdata = dout_blk[31:0];   reg_rerr = !avail; end
            CRYPTO_DOUT_BYTES[11:2]: reg_rdata = avail ? {27'b0, olen[rdi[1:0]]} : 32'b0;
            CRYPTO_VERSION[11:2]:   reg_rdata = VER;
            default: reg_rerr = 1'b1;       // KEY*, DIN* are write only; everything else unmapped
        endcase
    end
    wire unused_ok = &{1'b0, eng_busy, eng_error};
endmodule
