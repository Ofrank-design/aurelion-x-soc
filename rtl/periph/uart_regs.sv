// Simple 8N1 UART with 1-byte TX and RX buffers. See docs/spec/address-map.md for registers.
module uart_regs
    import aurelion_map_pkg::*; import aurelion_util_pkg::*;
#(parameter int DEFAULT_DIV = 434) (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        reg_wr,  input logic [11:0] reg_waddr, input logic [31:0] reg_wdata, input logic [3:0] reg_wstrb,
    output logic        reg_werr,
    input  logic        reg_rd,  input logic [11:0] reg_raddr, output logic [31:0] reg_rdata, output logic reg_rerr,
    input  logic        rxd,
    output logic        txd,
    output logic        irq
);
    logic [15:0] div, div_eff;
    logic [31:0] div_n;
    assign div_n = merge32({16'b0, div}, reg_wdata, reg_wstrb);
    logic [1:0]  irq_en;
    logic        rx_ovr, tx_ovr, frame_err, rx_valid;
    logic [7:0]  rx_byte;
    assign div_eff = (div < 16'd4) ? 16'd4 : div;

    // ---- TX ----
    logic        tx_busy;
    logic [9:0]  tx_sh;
    logic [3:0]  tx_n;
    logic [15:0] tx_cnt;
    wire tx_start = reg_wr && reg_waddr[11:2] == UART_TXDATA[11:2] && reg_wstrb[0];
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin tx_busy <= 0; tx_sh <= 10'h3FF; tx_n <= 0; tx_cnt <= 0; txd <= 1; tx_ovr <= 0; end
        else begin
            if (tx_busy) begin
                if (tx_cnt == div_eff - 1) begin
                    tx_cnt <= 0;
                    if (tx_n == 4'd9) begin tx_busy <= 0; txd <= 1; end
                    else begin tx_sh <= {1'b1, tx_sh[9:1]}; txd <= tx_sh[1]; tx_n <= tx_n + 1; end
                end else tx_cnt <= tx_cnt + 1;
            end
            if (tx_start) begin
                if (tx_busy) tx_ovr <= 1;
                else begin tx_busy <= 1; tx_sh <= {1'b1, reg_wdata[7:0], 1'b0}; txd <= 1'b0; tx_n <= 0; tx_cnt <= 0; end
            end
            if (reg_wr && reg_waddr[11:2] == UART_STATUS[11:2] && reg_wstrb[0] && reg_wdata[3]) tx_ovr <= 0;
        end
    end

    // ---- RX ----
    logic [1:0]  rxs;
    logic        rx_busy;
    logic [3:0]  rx_n;
    logic [15:0] rx_cnt;
    logic [7:0]  rx_sh;
    wire rx_pop = reg_rd && reg_raddr[11:2] == UART_RXDATA[11:2];
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rxs <= 2'b11; rx_busy <= 0; rx_n <= 0; rx_cnt <= 0; rx_sh <= 0;
            rx_valid <= 0; rx_byte <= 0; rx_ovr <= 0; frame_err <= 0;
        end else begin
            rxs <= {rxs[0], rxd};
            if (rx_pop) rx_valid <= 0;
            if (reg_wr && reg_waddr[11:2] == UART_STATUS[11:2] && reg_wstrb[0]) begin
                if (reg_wdata[2]) rx_ovr <= 0;
                if (reg_wdata[4]) frame_err <= 0;
            end
            if (!rx_busy) begin
                if (!rxs[1]) begin rx_busy <= 1; rx_n <= 0; rx_cnt <= 0; end   // start edge seen
            end else begin
                if (rx_n == 0) begin   // wait half a bit, re-check start
                    if (rx_cnt == (div_eff >> 1) - 1) begin
                        rx_cnt <= 0;
                        if (rxs[1]) rx_busy <= 0; else rx_n <= 1;
                    end else rx_cnt <= rx_cnt + 1;
                end else begin
                    if (rx_cnt == div_eff - 1) begin
                        rx_cnt <= 0;
                        if (rx_n <= 4'd8) begin rx_sh <= {rxs[1], rx_sh[7:1]}; rx_n <= rx_n + 1; end
                        else begin   // stop bit
                            rx_busy <= 0;
                            if (!rxs[1]) frame_err <= 1;
                            else if (rx_valid && !rx_pop) rx_ovr <= 1;
                            else begin rx_byte <= rx_sh; rx_valid <= 1; end
                        end
                    end else rx_cnt <= rx_cnt + 1;
                end
            end
        end
    end

    // ---- config regs ----
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin div <= 16'(DEFAULT_DIV); irq_en <= 0; end
        else if (reg_wr) begin
            if (reg_waddr[11:2] == UART_BAUDDIV[11:2]) div <= div_n[15:0];
            if (reg_waddr[11:2] == UART_IRQ_EN[11:2] && reg_wstrb[0]) irq_en <= reg_wdata[1:0];
        end
    end
    assign irq = (irq_en[0] & rx_valid) | (irq_en[1] & ~tx_busy);

    always_comb begin
        reg_rdata = 32'b0; reg_rerr = 1'b0; reg_werr = 1'b0;
        case (reg_raddr[11:2])
            UART_RXDATA[11:2]: reg_rdata = {24'b0, rx_byte};
            UART_STATUS[11:2]: reg_rdata = {27'b0, frame_err, tx_ovr, rx_ovr, rx_valid, tx_busy};
            UART_BAUDDIV[11:2]: reg_rdata = {16'b0, div};
            UART_IRQ_EN[11:2]: reg_rdata = {30'b0, irq_en};
            UART_TXDATA[11:2]: reg_rdata = 32'b0;
            default: reg_rerr = 1'b1;
        endcase
        case (reg_waddr[11:2])
            UART_TXDATA[11:2], UART_STATUS[11:2], UART_BAUDDIV[11:2], UART_IRQ_EN[11:2]: ;
            default: reg_werr = 1'b1;
        endcase
    end
endmodule
