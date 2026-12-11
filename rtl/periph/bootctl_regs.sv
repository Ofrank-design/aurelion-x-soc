// Boot control: reason code, state, anti-rollback counter, hand-over lock, boot time.
// The rollback counter is NOT cleared by rst_n: it models a one-time-programmable / eFuse counter (initial value from ROLLBACK_INIT,
// it can only go up). It is not real non-volatile storage and has no physical tamper protection (docs/spec/boot.md).
// LOCK is set by the boot ROM before it hands over; every write is refused until the next reset, so the image cannot touch the boot
// record or the counter. The CPU has no privilege levels: LOCK is the only protection.
module bootctl_regs
    import aurelion_map_pkg::*;
#(
    parameter logic [31:0] ROLLBACK_INIT = 32'd0
)(
    input  logic        clk, rst_n,
    input  logic        reg_wr, input logic [11:0] reg_waddr, input logic [31:0] reg_wdata, input logic [3:0] reg_wstrb,
    output logic        reg_werr,
    input  logic        reg_rd, input logic [11:0] reg_raddr, output logic [31:0] reg_rdata, output logic reg_rerr,
    output logic        boot_locked
);
    logic [31:0] roll;
    logic [31:0] reason, state, bcyc, imgv, cyc;
    logic        locked;
    initial roll = ROLLBACK_INIT;
    wire [9:0] wa = reg_waddr[11:2], ra = reg_raddr[11:2];
    assign boot_locked = locked;
    always_comb begin
        reg_werr = 1'b0;
        if (reg_wr) begin
            if (wa == BOOTCTL_LOCK[11:2]) reg_werr = (reg_wstrb != 4'hF);
            else if (wa == BOOTCTL_REASON[11:2] || wa == BOOTCTL_STATE[11:2] || wa == BOOTCTL_BOOT_CYCLES[11:2] || wa == BOOTCTL_IMG_VERSION[11:2])
                reg_werr = locked || (reg_wstrb != 4'hF);
            else if (wa == BOOTCTL_ROLLBACK[11:2]) reg_werr = locked || (reg_wstrb != 4'hF) || (reg_wdata < roll);
            else reg_werr = 1'b1;
        end
    end
    // the rollback counter is deliberately outside the reset branch
    always_ff @(posedge clk) if (reg_wr && !reg_werr && wa == BOOTCTL_ROLLBACK[11:2]) roll <= reg_wdata;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin reason <= 0; state <= 0; bcyc <= 0; imgv <= 0; locked <= 0; cyc <= 0; end
        else begin
            if (cyc != 32'hFFFF_FFFF) cyc <= cyc + 32'd1;
            if (reg_wr && !reg_werr) begin
                if (wa == BOOTCTL_REASON[11:2])       reason <= reg_wdata;
                if (wa == BOOTCTL_STATE[11:2])        state  <= reg_wdata;
                if (wa == BOOTCTL_BOOT_CYCLES[11:2])  bcyc   <= reg_wdata;
                if (wa == BOOTCTL_IMG_VERSION[11:2])  imgv   <= reg_wdata;
                if (wa == BOOTCTL_LOCK[11:2] && reg_wdata[0]) locked <= 1'b1;
            end
        end
    end
    always_comb begin
        reg_rdata = 32'b0; reg_rerr = 1'b0;
        case (ra)
            BOOTCTL_REASON[11:2]:      reg_rdata = reason;
            BOOTCTL_STATE[11:2]:       reg_rdata = state;
            BOOTCTL_LOCK[11:2]:        reg_rdata = {31'b0, locked};
            BOOTCTL_ROLLBACK[11:2]:    reg_rdata = roll;
            BOOTCTL_CYCLES[11:2]:      reg_rdata = cyc;
            BOOTCTL_BOOT_CYCLES[11:2]: reg_rdata = bcyc;
            BOOTCTL_IMG_VERSION[11:2]: reg_rdata = imgv;
            BOOTCTL_VERSION[11:2]:     reg_rdata = 32'hB007_0001;
            default: reg_rerr = 1'b1;
        endcase
    end
    wire unused_ok = &{1'b0, reg_rd};
endmodule
