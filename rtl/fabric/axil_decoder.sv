// One AXI4-Lite master to N slaves with a built-in default error slave (DECERR for unmapped).
// Single outstanding write and single outstanding read. Slave i matches when (addr & MASKS[i]) == BASES[i].
// AW is routed by address and the choice is latched at the AW handshake; W follows the latched choice,
// so W may arrive before or after AW. READY never depends combinationally on the same channel's VALID
// beyond the slave's own ready, and there is no combinational path from a response channel to a request channel.
module axil_decoder #(
    parameter int N = 5,
    parameter logic [N*32-1:0] BASES = '0,
    parameter logic [N*32-1:0] MASKS = '0
) (
    input  logic            clk,
    input  logic            rst_n,
    // master side
    input  logic [31:0]     m_awaddr,
    input  logic            m_awvalid,
    output logic            m_awready,
    input  logic [31:0]     m_wdata,
    input  logic [3:0]      m_wstrb,
    input  logic            m_wvalid,
    output logic            m_wready,
    output logic [1:0]      m_bresp,
    output logic            m_bvalid,
    input  logic            m_bready,
    input  logic [31:0]     m_araddr,
    input  logic            m_arvalid,
    output logic            m_arready,
    output logic [31:0]     m_rdata,
    output logic [1:0]      m_rresp,
    output logic            m_rvalid,
    input  logic            m_rready,
    // slave side, flattened; slave i = [i*W +: W]
    output logic [N*32-1:0] s_awaddr,
    output logic [N-1:0]    s_awvalid,
    input  logic [N-1:0]    s_awready,
    output logic [N*32-1:0] s_wdata,
    output logic [N*4-1:0]  s_wstrb,
    output logic [N-1:0]    s_wvalid,
    input  logic [N-1:0]    s_wready,
    input  logic [N*2-1:0]  s_bresp,
    input  logic [N-1:0]    s_bvalid,
    output logic [N-1:0]    s_bready,
    output logic [N*32-1:0] s_araddr,
    output logic [N-1:0]    s_arvalid,
    input  logic [N-1:0]    s_arready,
    input  logic [N*32-1:0] s_rdata,
    input  logic [N*2-1:0]  s_rresp,
    input  logic [N-1:0]    s_rvalid,
    output logic [N-1:0]    s_rready
);
    localparam int NS = N + 1;            // index N = default error slave
    localparam int SW = $clog2(NS + 1);

    function automatic logic [SW-1:0] decode(input logic [31:0] a);
        decode = SW'(N);
        for (int i = 0; i < N; i++)
            if ((a & MASKS[i*32 +: 32]) == BASES[i*32 +: 32]) decode = SW'(i);
    endfunction

    function automatic integer clip(input logic [SW-1:0] x);
        integer xi;
        xi = 32'(x);
        clip = (xi < N) ? xi : 0;
    endfunction

    // default error slave
    logic        e_awready, e_wready, e_bvalid, e_arready, e_rvalid;
    logic [1:0]  e_bresp, e_rresp;
    logic [31:0] e_rdata;
    logic        e_awvalid, e_wvalid, e_bready, e_arvalid, e_rready;
    logic        e_wr, e_rd;
    axil_to_reg #(.AW(32), .ERR_RESP(2'b11)) u_err (
        .clk, .rst_n,
        .s_awaddr(m_awaddr), .s_awvalid(e_awvalid), .s_awready(e_awready),
        .s_wdata(m_wdata), .s_wstrb(m_wstrb), .s_wvalid(e_wvalid), .s_wready(e_wready),
        .s_bresp(e_bresp), .s_bvalid(e_bvalid), .s_bready(e_bready),
        .s_araddr(m_araddr), .s_arvalid(e_arvalid), .s_arready(e_arready),
        .s_rdata(e_rdata), .s_rresp(e_rresp), .s_rvalid(e_rvalid), .s_rready(e_rready),
        .reg_wr(e_wr), .reg_waddr(), .reg_wdata(), .reg_wstrb(), .reg_werr(1'b1),
        .reg_rd(e_rd), .reg_raddr(), .reg_rdata(32'b0), .reg_rerr(1'b1));

    // ---------------- write path ----------------
    logic          wsel_v, w_done;
    logic [SW-1:0] wsel;
    wire  [SW-1:0] aw_dec = decode(m_awaddr);

    logic aw_rdy_sel;
    always_comb begin
        aw_rdy_sel = (aw_dec == SW'(N)) ? e_awready : s_awready[clip(aw_dec)];
    end
    assign m_awready = !wsel_v && aw_rdy_sel;
    wire aw_fire = m_awvalid && m_awready;

    wire w_route_ok = wsel_v && !w_done;
    always_comb begin
        s_awvalid = '0; s_wvalid = '0; s_bready = '0; e_awvalid = 0; e_wvalid = 0; e_bready = 0;
        s_awaddr = {N{m_awaddr}}; s_wdata = {N{m_wdata}}; s_wstrb = {N{m_wstrb}};
        for (int i = 0; i < N; i++) begin
            s_awvalid[i] = m_awvalid && !wsel_v && aw_dec == SW'(i);
            s_wvalid[i]  = m_wvalid && w_route_ok && wsel == SW'(i);
            s_bready[i]  = m_bready && wsel_v && wsel == SW'(i);
        end
        e_awvalid = m_awvalid && !wsel_v && aw_dec == SW'(N);
        e_wvalid  = m_wvalid && w_route_ok && wsel == SW'(N);
        e_bready  = m_bready && wsel_v && wsel == SW'(N);
    end
    always_comb begin
        m_wready = 1'b0; m_bvalid = 1'b0; m_bresp = 2'b00;
        if (w_route_ok) m_wready = (wsel == SW'(N)) ? e_wready : s_wready[clip(wsel)];
        if (wsel_v) begin
            if (wsel == SW'(N)) begin m_bvalid = e_bvalid; m_bresp = e_bresp; end
            else begin m_bvalid = s_bvalid[clip(wsel)]; m_bresp = s_bresp[clip(wsel)*2 +: 2]; end
        end
    end
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin wsel_v <= 0; w_done <= 0; wsel <= '0; end
        else begin
            if (aw_fire) begin wsel_v <= 1; wsel <= aw_dec; end
            if (m_wvalid && m_wready) w_done <= 1;
            if (m_bvalid && m_bready) begin wsel_v <= 0; w_done <= 0; end
        end
    end

    // ---------------- read path ----------------
    logic          rsel_v;
    logic [SW-1:0] rsel;
    wire  [SW-1:0] ar_dec = decode(m_araddr);
    logic ar_rdy_sel;
    always_comb ar_rdy_sel = (ar_dec == SW'(N)) ? e_arready : s_arready[clip(ar_dec)];
    assign m_arready = !rsel_v && ar_rdy_sel;
    wire ar_fire = m_arvalid && m_arready;

    always_comb begin
        s_arvalid = '0; s_rready = '0; e_arvalid = 0; e_rready = 0;
        s_araddr = {N{m_araddr}};
        for (int i = 0; i < N; i++) begin
            s_arvalid[i] = m_arvalid && !rsel_v && ar_dec == SW'(i);
            s_rready[i]  = m_rready && rsel_v && rsel == SW'(i);
        end
        e_arvalid = m_arvalid && !rsel_v && ar_dec == SW'(N);
        e_rready  = m_rready && rsel_v && rsel == SW'(N);
        m_rvalid = 0; m_rdata = '0; m_rresp = 2'b00;
        if (rsel_v) begin
            if (rsel == SW'(N)) begin m_rvalid = e_rvalid; m_rdata = e_rdata; m_rresp = e_rresp; end
            else begin
                m_rvalid = s_rvalid[clip(rsel)];
                m_rdata  = s_rdata[clip(rsel)*32 +: 32];
                m_rresp  = s_rresp[clip(rsel)*2 +: 2];
            end
        end
    end
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin rsel_v <= 0; rsel <= '0; end
        else begin
            if (ar_fire) begin rsel_v <= 1; rsel <= ar_dec; end
            if (m_rvalid && m_rready) rsel_v <= 0;
        end
    end
endmodule
