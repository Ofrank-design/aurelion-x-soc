// Watchdog (I7, PER-REQ-007). Down counter in clk cycles. See docs/spec/wdt.md.
//   Arm: write LOAD (>= 16), then CTRL.EN = 1 (loads the counter). Once armed, EN cannot be cleared and LOAD cannot be
//   changed (bus error) until a reset. Feed: write FEED with the key 0x5EEDF00D (full word); any other value is a bus
//   error, is counted in BADFEED and does NOT reload. When the counter reaches zero the watchdog holds the whole SoC in
//   reset for RST_STRETCH clocks. The cause flag and the reset count live in the power-on domain (por_n) and survive that
//   reset; everything else, including EN and LOAD, returns to its reset value (the watchdog is disarmed after any reset).
module wdt_regs
    import aurelion_map_pkg::*; import aurelion_util_pkg::*;
#(
    parameter logic [31:0] LOAD_RESET = 32'h0010_0000,
    parameter int          RST_STRETCH = 8
) (
    input  logic        clk,
    input  logic        por_n,      // power-on reset only
    input  logic        rst_n,      // system reset (power-on or watchdog)
    input  logic        reg_wr,  input logic [11:0] reg_waddr, input logic [31:0] reg_wdata, input logic [3:0] reg_wstrb,
    output logic        reg_werr,
    input  logic        reg_rd,  input logic [11:0] reg_raddr, output logic [31:0] reg_rdata, output logic reg_rerr,
    output logic        wdt_rst     // high while the watchdog holds the SoC in reset (por domain flop)
);
    localparam logic [31:0] FEED_KEY = 32'h5EED_F00D;
    logic [31:0] load, cnt;
    logic        en;
    logic [7:0]  badfeed;
    // power-on domain
    logic        cause;
    logic [7:0]  nrst;
    logic [$clog2(RST_STRETCH+1)-1:0] str;
    logic        expire;
    assign expire = en && (cnt == 0);
    logic rst_q;
    assign wdt_rst = rst_q;   // a flop output: glitch free as an asynchronous reset source

    wire wr_load = reg_wr && reg_waddr[11:2] == WDT_LOAD[11:2];
    wire wr_ctrl = reg_wr && reg_waddr[11:2] == WDT_CTRL[11:2];
    wire wr_feed = reg_wr && reg_waddr[11:2] == WDT_FEED[11:2];
    wire feed_ok = wr_feed && reg_wstrb == 4'hF && reg_wdata == FEED_KEY;
    wire load_ok = wr_load && !en && reg_wstrb == 4'hF && reg_wdata >= 32'd16;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin load <= LOAD_RESET; cnt <= LOAD_RESET; en <= 0; badfeed <= 0; end
        else begin
            if (load_ok) load <= reg_wdata;
            if (wr_ctrl && reg_wstrb[0] && reg_wdata[0] && !en) begin en <= 1; cnt <= load; end
            else if (feed_ok && en) cnt <= load;
            else if (en && cnt != 0) cnt <= cnt - 1;
            if (wr_feed && !feed_ok && badfeed != 8'hFF) badfeed <= badfeed + 1;
        end
    end

    always_ff @(posedge clk or negedge por_n) begin
        if (!por_n) begin cause <= 0; nrst <= 0; str <= 0; rst_q <= 0; end
        else begin
            rst_q <= (str > 1) || (str == 0 && expire);
            if (str != 0) str <= str - 1;
            else if (expire) begin
                str <= RST_STRETCH[$bits(str)-1:0]; cause <= 1;
                if (nrst != 8'hFF) nrst <= nrst + 1;
            end
            if (reg_wr && reg_waddr[11:2] == WDT_STATUS[11:2] && reg_wstrb[0] && reg_wdata[0]) cause <= 0;
        end
    end

    always_comb begin
        reg_rdata = 0; reg_rerr = 0; reg_werr = 0;
        case (reg_raddr[11:2])
            WDT_CTRL[11:2]:    reg_rdata = {31'b0, en};
            WDT_LOAD[11:2]:    reg_rdata = load;
            WDT_FEED[11:2]:    reg_rerr = 1;
            WDT_COUNT[11:2]:   reg_rdata = cnt;
            WDT_STATUS[11:2]:  reg_rdata = {16'b0, nrst, 7'b0, cause};
            WDT_BADFEED[11:2]: reg_rdata = {24'b0, badfeed};
            WDT_VERSION[11:2]: reg_rdata = 32'h0DC0_0001;
            default: reg_rerr = 1;
        endcase
        case (reg_waddr[11:2])
            WDT_CTRL[11:2], WDT_STATUS[11:2]: ;
            WDT_LOAD[11:2]: if (en || reg_wstrb != 4'hF || reg_wdata < 32'd16) reg_werr = 1;
            WDT_FEED[11:2]: if (reg_wstrb != 4'hF || reg_wdata != FEED_KEY) reg_werr = 1;
            default: reg_werr = 1;
        endcase
    end
endmodule
