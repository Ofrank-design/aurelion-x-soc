// CPU data port to AXI4-Lite master. One access at a time.
//   IDLE: a request (req) starts a transaction; hold is asserted combinationally in this same cycle.
//   BUSY: waiting for the response; hold stays high.
//   FIN1: hold released so the core completes (stores) or finishes its address cycle (loads).
//   FIN2: loads only: the core's load_wait cycle consumes rdata; the request is ignored in FIN states.
// The core keeps dmem_re/dmem_wstrb asserted in FIN states, so requests are only taken in IDLE.
module axil_master_bridge (
    input  logic        clk,
    input  logic        rst_n,
    // CPU side
    input  logic        sel,          // address is in the AXI window
    input  logic [31:0] addr,
    input  logic [31:0] wdata,
    input  logic [3:0]  wstrb,
    input  logic        re,
    output logic        hold,
    output logic [31:0] rdata,
    output logic        err_pulse,    // one cycle when a transaction completes with a non-OKAY response
    output logic [31:0] err_addr,
    // AXI4-Lite master
    output logic [31:0] m_awaddr,  output logic m_awvalid, input  logic m_awready,
    output logic [31:0] m_wdata,   output logic [3:0] m_wstrb, output logic m_wvalid, input logic m_wready,
    input  logic [1:0]  m_bresp,   input  logic m_bvalid,  output logic m_bready,
    output logic [31:0] m_araddr,  output logic m_arvalid, input  logic m_arready,
    input  logic [31:0] m_rdata,   input  logic [1:0] m_rresp, input logic m_rvalid, output logic m_rready
);
    typedef enum logic [1:0] {IDLE, BUSY, FIN1, FIN2} st_t;
    st_t st;
    logic is_rd;
    logic [31:0] a_q;
    wire req = sel && (re || |wstrb);
    wire start = (st == IDLE) && req;
    assign hold = start || (st == BUSY);
    assign err_addr = a_q;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            st <= IDLE; is_rd <= 0; a_q <= 0; rdata <= 0; err_pulse <= 0;
            m_awvalid <= 0; m_wvalid <= 0; m_arvalid <= 0; m_bready <= 0; m_rready <= 0;
            m_awaddr <= 0; m_wdata <= 0; m_wstrb <= 0; m_araddr <= 0;
        end else begin
            err_pulse <= 0;
            case (st)
                IDLE: if (start) begin
                    a_q <= {addr[31:2], 2'b00};
                    is_rd <= re;
                    st <= BUSY;
                    if (re) begin m_araddr <= {addr[31:2], 2'b00}; m_arvalid <= 1; m_rready <= 1; end
                    else begin
                        m_awaddr <= {addr[31:2], 2'b00}; m_awvalid <= 1;
                        m_wdata <= wdata; m_wstrb <= wstrb; m_wvalid <= 1; m_bready <= 1;
                    end
                end
                BUSY: begin
                    if (m_awvalid && m_awready) m_awvalid <= 0;
                    if (m_wvalid && m_wready)   m_wvalid <= 0;
                    if (m_arvalid && m_arready) m_arvalid <= 0;
                    if (is_rd && m_rvalid && m_rready) begin
                        m_rready <= 0; rdata <= m_rdata; st <= FIN1;
                        err_pulse <= (m_rresp != 2'b00);
                    end
                    if (!is_rd && m_bvalid && m_bready) begin
                        m_bready <= 0; st <= FIN1;
                        err_pulse <= (m_bresp != 2'b00);
                    end
                end
                FIN1: st <= is_rd ? FIN2 : IDLE;
                FIN2: st <= IDLE;
                default: st <= IDLE;
            endcase
        end
    end
endmodule
