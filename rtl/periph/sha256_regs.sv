// Register wrapper for sha256_core. Software pads and chains blocks. Rejected: writes to BLOCK or CTRL while busy, digest reads while busy.
module sha256_regs
    import aurelion_map_pkg::*;
(
    input  logic        clk, rst_n,
    input  logic        reg_wr, input logic [11:0] reg_waddr, input logic [31:0] reg_wdata, input logic [3:0] reg_wstrb,
    output logic        reg_werr,
    input  logic        reg_rd, input logic [11:0] reg_raddr, output logic [31:0] reg_rdata, output logic reg_rerr
);
    logic [511:0] blk;
    logic         core_busy, go, ini;
    wire          busy = core_busy || go;      // a start accepted but not yet taken by the core counts as busy
    logic [255:0] dig;
    sha256_core u_core (.clk, .rst_n, .start(go), .init(ini), .block(blk), .busy(core_busy), .digest(dig));
    wire [9:0] wa = reg_waddr[11:2], ra = reg_raddr[11:2];
    wire is_blk_w = (wa >= SHA256_BLOCK0[11:2]) && (wa <= SHA256_BLOCK15[11:2]);
    wire [3:0] widx = 4'(wa - SHA256_BLOCK0[11:2]);
    always_comb begin
        reg_werr = 1'b0;
        if (reg_wr) begin
            if (is_blk_w || wa == SHA256_CTRL[11:2]) reg_werr = busy || (reg_wstrb != 4'hF);
            else reg_werr = 1'b1;
        end
    end
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin blk <= '0; go <= 1'b0; ini <= 1'b0; end
        else begin
            go <= 1'b0;
            if (reg_wr && !reg_werr) begin
                if (is_blk_w) blk[511 - 32*widx -: 32] <= reg_wdata;
                if (wa == SHA256_CTRL[11:2]) begin go <= reg_wdata[0]; ini <= reg_wdata[1]; end
            end
        end
    end
    wire [2:0] didx = 3'(ra - SHA256_DIGEST0[11:2]);
    always_comb begin
        reg_rdata = 32'b0; reg_rerr = 1'b0;
        if (ra == SHA256_STATUS[11:2]) reg_rdata = {31'b0, busy};
        else if (ra == SHA256_VERSION[11:2]) reg_rdata = 32'h5A25_6001;
        else if (ra >= SHA256_DIGEST0[11:2] && ra <= SHA256_DIGEST7[11:2]) begin
            reg_rdata = busy ? 32'b0 : dig[255 - 32*didx -: 32]; reg_rerr = busy;
        end else if (ra >= SHA256_BLOCK0[11:2] && ra <= SHA256_BLOCK15[11:2]) reg_rdata = blk[511 - 32*4'(ra - SHA256_BLOCK0[11:2]) -: 32];
        else reg_rerr = 1'b1;
    end
    wire unused_ok = &{1'b0, reg_rd};
endmodule
