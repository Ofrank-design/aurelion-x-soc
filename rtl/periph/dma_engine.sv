// Single-channel descriptor DMA, descriptor layout v1 (docs/spec/dma.md). One word per memory access,
// one outstanding access, bounded chain, window-checked. Memory side is SRAM port B (registered reads).
module dma_engine
    import aurelion_map_pkg::*; import aurelion_util_pkg::*;
#(parameter int MAX_LEN = 4096, parameter int MAX_CHAIN = 8) (
    input  logic        clk,
    input  logic        rst_n,
    // register port
    input  logic        reg_wr,  input logic [11:0] reg_waddr, input logic [31:0] reg_wdata, input logic [3:0] reg_wstrb,
    output logic        reg_werr,
    input  logic        reg_rd,  input logic [11:0] reg_raddr, output logic [31:0] reg_rdata, output logic reg_rerr,
    // SRAM port B
    output logic [31:0] mem_addr,
    output logic [31:0] mem_wdata,
    output logic [3:0]  mem_wstrb,
    input  logic [31:0] mem_rdata,
    // stream out (memory to stream)
    output logic        tx_valid, input logic tx_ready, output logic [31:0] tx_data, output logic tx_last,
    // stream in (stream to memory)
    input  logic        rx_valid, output logic rx_ready, input logic [31:0] rx_data, input logic rx_last,
    output logic        irq
);
    typedef enum logic [3:0] {S_IDLE, S_FETCH, S_VALID, S_RD, S_RDW, S_WR, S_PUSH, S_RXW, S_DONE} st_t;
    localparam logic [3:0] E_DESC = 1, E_VER = 2, E_MODE = 3, E_ALIGN = 4, E_LEN = 5, E_RANGE = 6,
                           E_OVERLAP = 7, E_CHAIN = 8, E_EARLY = 9, E_ABORT = 10, E_TIMEOUT = 11;
    localparam logic [1:0] M_M2M = 0, M_MM2S = 1, M_S2MM = 2;
    localparam logic [32:0] SR_END = {1'b0, SRAM_BASE} + 33'(SRAM_BYTES);

    st_t         st;
    // registers
    logic        irq_en, st_done, st_err, st_ign, abort_pend;
    logic [3:0]  err_code;
    logic [31:0] desc_ptr, win_base, win_limit, thresh, timeout_cfg, completed, bytes_moved, err_addr_r;
    logic [7:0]  chain_pos, pend;
    // working state
    logic [31:0] cur_ptr, d_src, d_dst, d_ctl, d_next, w_src, w_dst, buf_q, stall_cnt;
    logic [2:0]  fi;
    logic [12:0] rem;
    logic        rx_last_seen;
    logic [7:0]  desc_count;

    wire [1:0]  d_mode = d_ctl[17:16];
    wire        d_irq  = d_ctl[24];
    wire [3:0]  d_ver  = d_ctl[31:28];
    wire [15:0] d_len  = d_ctl[15:0];
    wire        busy   = (st != S_IDLE);
    wire        uses_src = (d_mode == M_M2M) || (d_mode == M_MM2S);
    wire        uses_dst = (d_mode == M_M2M) || (d_mode == M_S2MM);

    // effective window, clamped to SRAM
    wire [32:0] win_lo = ({1'b0, win_base} < {1'b0, SRAM_BASE}) ? {1'b0, SRAM_BASE} : {1'b0, win_base};
    wire [32:0] win_hi = ({1'b0, win_limit} > SR_END) ? SR_END : {1'b0, win_limit};
    function automatic logic in_win(input logic [31:0] a, input logic [31:0] l);
        logic [32:0] e;
        e = {1'b0, a} + {1'b0, l};
        in_win = ({1'b0, a} >= win_lo) && (e <= win_hi) && (e >= {1'b0, a}) && (win_lo < win_hi);
    endfunction

    // ---- validation (combinational, evaluated in S_VALID) ----
    logic [3:0]  v_code;
    logic [31:0] v_addr;
    logic [32:0] s_end, t_end;
    always_comb begin
        v_code = 0; v_addr = 0;
        s_end = {1'b0, d_src} + {17'b0, d_len};
        t_end = {1'b0, d_dst} + {17'b0, d_len};
        if (d_ver != 4'd1)                               begin v_code = E_VER;   v_addr = cur_ptr; end
        else if (d_mode == 2'd3)                         begin v_code = E_MODE;  v_addr = cur_ptr; end
        else if (d_len > 16'(MAX_LEN))                   begin v_code = E_LEN;   v_addr = {16'b0, d_len}; end
        else if (d_len[1:0] != 0)                        begin v_code = E_ALIGN; v_addr = {16'b0, d_len}; end
        else if (uses_src && d_src[1:0] != 0)            begin v_code = E_ALIGN; v_addr = d_src; end
        else if (uses_dst && d_dst[1:0] != 0)            begin v_code = E_ALIGN; v_addr = d_dst; end
        else if (d_next[3:0] != 0)                       begin v_code = E_ALIGN; v_addr = d_next; end
        else if (d_len != 0 && uses_src && !in_win(d_src, {16'b0, d_len})) begin v_code = E_RANGE; v_addr = d_src; end
        else if (d_len != 0 && uses_dst && !in_win(d_dst, {16'b0, d_len})) begin v_code = E_RANGE; v_addr = d_dst; end
        else if (d_len != 0 && d_mode == M_M2M && ({1'b0, d_src} < t_end) && ({1'b0, d_dst} < s_end))
                                                         begin v_code = E_OVERLAP; v_addr = d_dst; end
    end

    // ---- memory port ----
    always_comb begin
        mem_addr  = 32'b0;
        mem_wdata = buf_q;
        mem_wstrb = 4'b0;
        case (st)
            S_FETCH: mem_addr = cur_ptr + {27'b0, fi[1:0], 2'b00};
            S_RD:    mem_addr = w_src;
            S_WR:    begin mem_addr = w_dst; mem_wstrb = 4'hF; end
            default: ;
        endcase
    end
    assign tx_valid = (st == S_PUSH);
    assign tx_data  = buf_q;
    assign tx_last  = (st == S_PUSH) && (rem == 13'd4);
    assign rx_ready = (st == S_RXW);
    assign irq      = irq_en & (st_done | st_err);

    // ---- config write legality ----
    wire cfg_addr = (reg_waddr[11:2] == DMA_DESC_PTR[11:2]) || (reg_waddr[11:2] == DMA_WIN_BASE[11:2]) ||
                    (reg_waddr[11:2] == DMA_WIN_LIMIT[11:2]) || (reg_waddr[11:2] == DMA_IRQ_THRESH[11:2]) ||
                    (reg_waddr[11:2] == DMA_TIMEOUT[11:2]);
    always_comb begin
        reg_werr = 1'b0; reg_rerr = 1'b0; reg_rdata = 32'b0;
        case (reg_waddr[11:2])
            DMA_CTRL[11:2], DMA_STATUS[11:2]: ;
            DMA_DESC_PTR[11:2], DMA_WIN_BASE[11:2], DMA_WIN_LIMIT[11:2], DMA_IRQ_THRESH[11:2], DMA_TIMEOUT[11:2]:
                reg_werr = busy;                     // configuration is locked while a transfer runs
            default: reg_werr = 1'b1;                // read-only or unknown
        endcase
        case (reg_raddr[11:2])
            DMA_CTRL[11:2]:       reg_rdata = {29'b0, irq_en, 2'b0};
            DMA_STATUS[11:2]:     reg_rdata = {8'b0, chain_pos, 4'b0, err_code, 4'b0, st_ign, st_err, st_done, busy};
            DMA_DESC_PTR[11:2]:   reg_rdata = desc_ptr;
            DMA_WIN_BASE[11:2]:   reg_rdata = win_base;
            DMA_WIN_LIMIT[11:2]:  reg_rdata = win_limit;
            DMA_IRQ_THRESH[11:2]: reg_rdata = thresh;
            DMA_COMPLETED[11:2]:  reg_rdata = completed;
            DMA_ERR_ADDR[11:2]:   reg_rdata = err_addr_r;
            DMA_TIMEOUT[11:2]:    reg_rdata = timeout_cfg;
            DMA_BYTES[11:2]:      reg_rdata = bytes_moved;
            DMA_VERSION[11:2]:    reg_rdata = 32'd1;
            default:              reg_rerr = 1'b1;
        endcase
    end

    wire start_w = reg_wr && reg_waddr[11:2] == DMA_CTRL[11:2] && reg_wstrb[0] && reg_wdata[0];
    wire abort_w = reg_wr && reg_waddr[11:2] == DMA_CTRL[11:2] && reg_wstrb[0] && reg_wdata[1];

    // task-like helpers implemented as inline code via these temporaries
    wire  [7:0] pend_n = pend + {7'b0, d_irq};
    logic       stalled;
    always_comb stalled = (st == S_PUSH && !tx_ready) || (st == S_RXW && !rx_valid);

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            st <= S_IDLE; irq_en <= 0; st_done <= 0; st_err <= 0; st_ign <= 0; abort_pend <= 0; err_code <= 0;
            desc_ptr <= 0; win_base <= SRAM_BASE; win_limit <= SR_END[31:0]; thresh <= 1; timeout_cfg <= 0;
            completed <= 0; bytes_moved <= 0; err_addr_r <= 0; chain_pos <= 0; pend <= 0;
            cur_ptr <= 0; d_src <= 0; d_dst <= 0; d_ctl <= 0; d_next <= 0; w_src <= 0; w_dst <= 0; buf_q <= 0;
            fi <= 0; rem <= 0; rx_last_seen <= 0; desc_count <= 0; stall_cnt <= 0;
        end else begin
            // ---- register writes ----
            if (reg_wr) begin
                case (reg_waddr[11:2])
                    DMA_CTRL[11:2]: if (reg_wstrb[0]) irq_en <= reg_wdata[2];
                    DMA_STATUS[11:2]: if (reg_wstrb[0]) begin
                        if (reg_wdata[1]) st_done <= 0;
                        if (reg_wdata[2]) begin st_err <= 0; err_code <= 0; end
                        if (reg_wdata[3]) st_ign <= 0;
                    end
                    default: ;
                endcase
                if (!busy) case (reg_waddr[11:2])
                    DMA_DESC_PTR[11:2]:   desc_ptr    <= merge32(desc_ptr, reg_wdata, reg_wstrb);
                    DMA_WIN_BASE[11:2]:   win_base    <= merge32(win_base, reg_wdata, reg_wstrb);
                    DMA_WIN_LIMIT[11:2]:  win_limit   <= merge32(win_limit, reg_wdata, reg_wstrb);
                    DMA_IRQ_THRESH[11:2]: thresh      <= merge32(thresh, reg_wdata, reg_wstrb);
                    DMA_TIMEOUT[11:2]:    timeout_cfg <= merge32(timeout_cfg, reg_wdata, reg_wstrb);
                    default: ;
                endcase
            end
            if (abort_w && busy) abort_pend <= 1;

            // ---- stall timer ----
            if (stalled) stall_cnt <= stall_cnt + 1; else stall_cnt <= 0;

            case (st)
                S_IDLE: begin
                    abort_pend <= 0;
                    if (start_w) begin
                        chain_pos <= 0; desc_count <= 0; pend <= 0; cur_ptr <= desc_ptr;
                        if (desc_ptr[3:0] != 0 || !in_win(desc_ptr, 32'd16)) begin
                            st_err <= 1; err_code <= E_DESC; err_addr_r <= desc_ptr;
                        end else begin st <= S_FETCH; fi <= 0; end
                    end
                end
                S_FETCH: begin
                    case (fi)
                        3'd1: d_src  <= mem_rdata;
                        3'd2: d_dst  <= mem_rdata;
                        3'd3: d_ctl  <= mem_rdata;
                        3'd4: d_next <= mem_rdata;
                        default: ;
                    endcase
                    if (fi == 3'd4) st <= S_VALID; else fi <= fi + 1;
                end
                S_VALID: begin
                    if (v_code != 0) begin
                        st <= S_IDLE; st_err <= 1; err_code <= v_code; err_addr_r <= v_addr;
                        if (pend != 0) begin st_done <= 1; pend <= 0; end
                    end else begin
                        w_src <= d_src; w_dst <= d_dst; rem <= d_len[12:0]; rx_last_seen <= 0;
                        if (d_len == 0) st <= S_DONE;
                        else if (d_mode == M_S2MM) st <= S_RXW;
                        else st <= S_RD;
                    end
                end
                S_RD:  st <= S_RDW;
                S_RDW: begin buf_q <= mem_rdata; st <= (d_mode == M_MM2S) ? S_PUSH : S_WR; end
                S_WR: begin
                    w_dst <= w_dst + 4; w_src <= w_src + 4; rem <= rem - 13'd4;
                    if (rem == 13'd4) st <= S_DONE;
                    else if (d_mode == M_S2MM && rx_last_seen) begin   // stream ended before LEN bytes
                        st <= S_IDLE; st_err <= 1; err_code <= E_EARLY; err_addr_r <= w_dst;
                        if (pend != 0) begin st_done <= 1; pend <= 0; end
                    end else st <= (d_mode == M_S2MM) ? S_RXW : S_RD;
                end
                S_PUSH: if (tx_ready) begin
                    w_src <= w_src + 4; rem <= rem - 13'd4;
                    st <= (rem == 13'd4) ? S_DONE : S_RD;
                end
                S_RXW: if (rx_valid) begin buf_q <= rx_data; rx_last_seen <= rx_last; st <= S_WR; end
                S_DONE: begin
                    completed <= completed + 1; bytes_moved <= bytes_moved + {16'b0, d_len};
                    chain_pos <= chain_pos + 1; desc_count <= desc_count + 1;
                    if (d_next == 0) begin
                        st <= S_IDLE; st_done <= 1; pend <= 0;
                    end else if (desc_count + 1 >= 8'(MAX_CHAIN)) begin
                        st <= S_IDLE; st_err <= 1; err_code <= E_CHAIN; err_addr_r <= d_next;
                        st_done <= (pend_n != 0); pend <= 0;
                    end else if (!in_win(d_next, 32'd16)) begin
                        st <= S_IDLE; st_err <= 1; err_code <= E_DESC; err_addr_r <= d_next;
                        st_done <= (pend_n != 0); pend <= 0;
                    end else begin
                        cur_ptr <= d_next; st <= S_FETCH; fi <= 0;
                        if ({24'b0, pend_n} >= ((thresh == 0) ? 32'd1 : thresh)) begin st_done <= 1; pend <= 0; end
                        else pend <= pend_n;
                    end
                end
                default: st <= S_IDLE;
            endcase
            if (start_w && busy) st_ign <= 1;

            // ---- abort and timeout (taken at word boundaries / while waiting) ----
            if ((st == S_RD || st == S_PUSH || st == S_RXW) && abort_pend) begin
                st <= S_IDLE; st_err <= 1; err_code <= E_ABORT; err_addr_r <= w_src; abort_pend <= 0;
                if (pend != 0) begin st_done <= 1; pend <= 0; end
            end else if (stalled && timeout_cfg != 0 && stall_cnt + 1 >= timeout_cfg) begin
                st <= S_IDLE; st_err <= 1; err_code <= E_TIMEOUT; err_addr_r <= (st == S_PUSH) ? w_src : w_dst;
                if (pend != 0) begin st_done <= 1; pend <= 0; end
            end
        end
    end
endmodule
