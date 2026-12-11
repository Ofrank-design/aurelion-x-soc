`timescale 1ns/1ps
// Bus level testbench for crypto_regs + the exported aes_gcm_engine.
//  KAT=1:     replays build/crypto/vec.txt (OpenSSL oracle: encrypt with hardware IV, decrypt, tamper cases) then policy tests
//  KAT=0 (exhaust): nonce counter starts at 2^64-2 (CTR_INIT) and must refuse the third IV
module tb_crypto #(parameter logic [63:0] CTR_INIT = 64'd0, parameter int KAT = 1);
    import aurelion_map_pkg::*;
    logic clk = 0, rst_n = 0;
    always #5 clk = ~clk;
    logic reg_wr = 0, reg_rd = 0, reg_werr, reg_rerr;
    logic [11:0] waddr = 0, raddr = 0; logic [31:0] wdata = 0, rdata; logic [3:0] wstrb = 4'hF;
    crypto_regs #(.CTR_RESET(CTR_INIT)) dut (.clk, .rst_n, .reg_wr, .reg_waddr(waddr), .reg_wdata(wdata), .reg_wstrb(wstrb), .reg_werr,
                                              .reg_rd, .reg_raddr(raddr), .reg_rdata(rdata), .reg_rerr);
    int errors = 0, n_e = 0, n_d = 0, n_t = 0, n_ok_checks = 0;
    task automatic fail(input [8*64-1:0] m); begin errors++; if (errors < 20) $display("FAIL @%0t: %0s", $time, m); end endtask
    task automatic chk(input bit c, input [8*64-1:0] m); begin n_ok_checks++; if (!c) fail(m); end endtask

    task automatic wr(input [11:0] a, input [31:0] d, output bit err);
        begin @(negedge clk); reg_wr = 1; waddr = a; wdata = d; wstrb = 4'hF; #1 err = reg_werr; @(posedge clk); #1 reg_wr = 0; end
    endtask
    task automatic wr_ns(input [11:0] a, input [31:0] d, input [3:0] strb, output bit err);
        begin @(negedge clk); reg_wr = 1; waddr = a; wdata = d; wstrb = strb; #1 err = reg_werr; @(posedge clk); #1 reg_wr = 0; wstrb = 4'hF; end
    endtask
    task automatic rd(input [11:0] a, output [31:0] d, output bit err);
        begin @(negedge clk); reg_rd = 1; raddr = a; #1 d = rdata; err = reg_rerr; @(posedge clk); #1 reg_rd = 0; end
    endtask
    bit bv;
    task automatic rds(output [31:0] s); bit e; begin rd(CRYPTO_STATUS, s, e); end endtask
    task automatic rb(input int b, output bit v); logic [31:0] d; bit e; begin rd(CRYPTO_STATUS, d, e); v = d[b]; end endtask

    // status field helpers
    localparam int S_BUSY = 0, S_DONE = 1, S_AFAIL = 2, S_KEYV = 3, S_INRDY = 4, S_AAD = 5, S_AVAIL = 6, S_ERR = 7;
    function automatic [3:0] ecode(input [31:0] s); ecode = s[11:8]; endfunction

    // poll STATUS until bit b equals v; ok=0 on timeout
    task automatic poll(input int b, input bit v, output bit ok);
        int t; logic [31:0] s;
        begin ok = 0; for (t = 0; t < 4000 && !ok; t++) begin rds(s); if (s[b] == v) ok = 1; end end
    endtask
    task automatic wait_idle(); bit ok; logic [31:0] s; int t; begin
        ok = 0;
        for (t = 0; t < 4000 && !ok; t++) begin rds(s); if (!s[S_BUSY] && !s[12]) ok = 1; end
        if (!ok) fail("timeout waiting for idle");
    end endtask

    task automatic clear_flags(); bit e; begin wr(CRYPTO_CTRL, 32'h8, e); end endtask

    task automatic zeroize(); bit e; begin wr(CRYPTO_CTRL, 32'h4, e); wait_idle(); end endtask

    task automatic load_key(input [127:0] key, input [31:0] fixed);
        bit e;
        begin
            zeroize();
            wr(CRYPTO_IV_FIXED, fixed, e); chk(!e, "iv_fixed write");
            wr(CRYPTO_KEY0, key[127:96], e); chk(!e, "key0 write");
            wr(CRYPTO_KEY1, key[95:64], e);  wr(CRYPTO_KEY2, key[63:32], e); wr(CRYPTO_KEY3, key[31:0], e);
            rb(S_KEYV, bv); chk(bv, "key_valid after four words");
        end
    endtask

    // one operation; results in g_* globals
    logic [511:0] g_out; int g_bytes; logic [127:0] g_tag; logic g_afail, g_done, g_timeout; logic [95:0] g_ivused;
    task automatic run_op(input bit dec, input [95:0] iv, input int alen, input int dlen, input [383:0] aad, input [511:0] din, input [127:0] tagin);
        int nba, nbd, i, k; bit e, ok; logic [31:0] d, s; logic [127:0] blk; logic [31:0] by;
        begin
            nba = (alen + 15) / 16; nbd = (dlen + 15) / 16; g_out = 0; g_bytes = 0; g_timeout = 0;
            wr(CRYPTO_AAD_LEN, alen, e); wr(CRYPTO_DATA_LEN, dlen, e);
            if (dec) begin
                wr(CRYPTO_IV_IN0, iv[95:64], e); wr(CRYPTO_IV_IN1, iv[63:32], e); wr(CRYPTO_IV_IN2, iv[31:0], e);
                wr(CRYPTO_TAG_IN0, tagin[127:96], e); wr(CRYPTO_TAG_IN1, tagin[95:64], e); wr(CRYPTO_TAG_IN2, tagin[63:32], e); wr(CRYPTO_TAG_IN3, tagin[31:0], e);
            end
            wr(CRYPTO_CTRL, dec ? 32'h3 : 32'h1, e);
            for (i = 0; i < nba + nbd; i++) begin
                poll(S_INRDY, 1, ok); rds(s);
                if (!ok) begin fail("timeout waiting in_ready"); g_timeout = 1; i = nba + nbd; end
                else begin
                    chk(s[S_AAD] == (i < nba), "in_is_aad flag");
                    blk = (i < nba) ? aad[383 - 128*i -: 128] : din[511 - 128*(i - nba) -: 128];
                    wr(CRYPTO_DIN0, blk[127:96], e); wr(CRYPTO_DIN1, blk[95:64], e); wr(CRYPTO_DIN2, blk[63:32], e); wr(CRYPTO_DIN3, blk[31:0], e);
                    chk(!e, "din write");
                end
            end
            if (!g_timeout) begin
                poll(S_DONE, 1, ok);
                if (!ok) begin fail("timeout waiting done"); g_timeout = 1; end
            end
            rds(s); g_done = s[S_DONE]; g_afail = s[S_AFAIL];
            k = 0;
            rb(S_AVAIL, bv);
            while (bv && k < 4) begin
                rd(CRYPTO_DOUT_BYTES, by, e);
                rd(CRYPTO_DOUT0, d, e); blk[127:96] = d; chk(!e, "dout0 err");
                rd(CRYPTO_DOUT1, d, e); blk[95:64] = d;
                rd(CRYPTO_DOUT2, d, e); blk[63:32] = d;
                rd(CRYPTO_DOUT3, d, e); blk[31:0] = d;
                g_out[511 - 128*k -: 128] = blk; g_bytes += by; k++; rb(S_AVAIL, bv);
            end
            for (i = 0; i < 4; i++) begin rd(CRYPTO_TAG_OUT0 + 4*i, d, e); g_tag[127 - 32*i -: 32] = d; end
            for (i = 0; i < 3; i++) begin rd(CRYPTO_IV_USED0 + 4*i, d, e); g_ivused[95 - 32*i -: 32] = d; end
        end
    endtask

    function automatic [511:0] dmask(input int n); dmask = (n == 0) ? 512'b0 : ({512{1'b1}} << (512 - 8*n)); endfunction

    function automatic bit buffers_zero();
        buffers_zero = (dut.obuf[0] == 0) && (dut.obuf[1] == 0) && (dut.obuf[2] == 0) && (dut.obuf[3] == 0);
    endfunction

    // ---- sweep ----
    task automatic sweep();
        int fd, r, alen, dlen; logic [63:0] kind; logic [127:0] what; bit e;
        logic [127:0] key, tag; logic [31:0] fixed; logic [95:0] iv; logic [383:0] aad; logic [511:0] a, b;
        begin
            fd = $fopen("build/crypto/vec.txt", "r");
            if (fd == 0) fail("cannot open vec.txt");
            while (fd != 0 && !$feof(fd)) begin
                r = $fscanf(fd, "%s", kind);
                if (r == 1) begin
                    case (kind[7:0])
                        "K": begin r = $fscanf(fd, "%h %h\n", key, fixed); load_key(key, fixed); end
                        "E": begin
                            r = $fscanf(fd, "%h %d %d %h %h %h %h\n", iv, alen, dlen, aad, a, b, tag);   // a = pt, b = ct
                            run_op(0, 0, alen, dlen, aad, a, 0); n_e++;
                            chk(g_done && !g_afail, "encrypt done");
                            chk(g_ivused === iv, "hardware IV equals fixed:counter");
                            chk((g_out & dmask(dlen)) === (b & dmask(dlen)), "ciphertext vs OpenSSL");
                            chk(g_bytes == dlen, "output byte count");
                            chk(g_tag === tag, "tag vs OpenSSL");
                        end
                        "D": begin
                            r = $fscanf(fd, "%h %d %d %h %h %h %h\n", iv, alen, dlen, aad, a, b, tag);   // a = ct, b = pt
                            run_op(1, iv, alen, dlen, aad, a, tag); n_d++;
                            chk(g_done && !g_afail, "valid decrypt accepted");
                            chk((g_out & dmask(dlen)) === (b & dmask(dlen)), "plaintext vs OpenSSL");
                            chk(g_bytes == dlen, "decrypt output byte count");
                            chk(g_tag === 0, "no tag shown after decrypt");
                        end
                        "T": begin
                            r = $fscanf(fd, "%h %d %d %h %h %h %h %s\n", iv, alen, dlen, aad, a, b, tag, what);
                            run_op(1, iv, alen, dlen, aad, a, tag); n_t++;
                            chk(g_done && g_afail, "tampered input rejected");
                            chk(g_bytes == 0 && g_out == 0, "no plaintext released after tampered input");
                            chk(buffers_zero(), "private buffer wiped on failure");
                            chk(g_tag === 0, "no tag oracle after failure");
                            begin logic [31:0] d; bit e2; rd(CRYPTO_DOUT0, d, e2); chk(e2 && d == 0, "DOUT reads 0 with bus error after failure"); end
                        end
                        default: fail("bad vector line");
                    endcase
                end
            end
            if (fd != 0) $fclose(fd);
        end
    endtask

    // ---- policy tests ----
    localparam logic [127:0] H0 = 128'h66e94bd4ef8a2c3b884cfa59ca342b2e;   // AES-128 of the zero block under the zero key
    task automatic probes_clean(input [8*64-1:0] m);
        begin
            chk(dut.key_q == 0 && dut.kmask == 0, "key register wiped");
            chk(dut.u_eng.key_r == 0, "engine key copy overwritten");
            chk(dut.u_eng.h_r == H0, "engine hash key recomputed from zero key");
            chk(buffers_zero() && dut.din_q == 0 && dut.tag_q == 0 && dut.tagin_q == 0 && dut.ivin_q == 0, "buffers wiped");
        end
    endtask

    task automatic policy();
        bit e; logic [31:0] d, s; logic [31:0] c0; logic [127:0] K; logic [511:0] zr; logic [383:0] za; bit ok;
        begin
            K = 128'h000102030405060708090a0b0c0d0e0f; zr = 0; za = 0;
            load_key(K, 32'h11223344);
            // key interface
            wr(CRYPTO_KEY0, 32'hFFFFFFFF, e); chk(e, "key write rejected while key valid");
            rds(s); chk(s[S_ERR] && ecode(s) == 5, "key rejection sets code 5");
            chk(dut.key_q[127:96] == K[127:96], "rejected key write changed nothing");
            clear_flags();
            rd(CRYPTO_KEY0, d, e); chk(e && d == 0, "key read gives bus error and 0");
            wr(CRYPTO_IV_FIXED, 32'h1, e); chk(e, "iv_fixed locked while key valid");
            // length checks, no engine start
            rd(CRYPTO_NONCE_CTR, c0, e);
            wr(CRYPTO_DATA_LEN, 65, e); wr(CRYPTO_CTRL, 1, e);
            rds(s); chk(s[S_ERR] && ecode(s) == 3 && !s[S_BUSY], "data_len 65 refused"); clear_flags();
            wr(CRYPTO_DATA_LEN, 16, e); wr(CRYPTO_AAD_LEN, 4096, e); wr(CRYPTO_CTRL, 1, e);
            rds(s); chk(s[S_ERR] && ecode(s) == 3 && !s[S_BUSY], "aad_len 4096 refused"); clear_flags();
            rd(CRYPTO_NONCE_CTR, d, e); chk(d == c0, "refused starts do not consume nonces");
            // start while busy: second START refused, first completes
            wr(CRYPTO_AAD_LEN, 0, e); wr(CRYPTO_DATA_LEN, 16, e); wr(CRYPTO_CTRL, 1, e); wr(CRYPTO_CTRL, 1, e);
            rds(s); chk(s[S_ERR] && ecode(s) == 1, "start while busy refused");
            poll(S_INRDY, 1, ok);
            wr(CRYPTO_DIN0, 1, e); wr(CRYPTO_DIN1, 2, e); wr(CRYPTO_DIN2, 3, e); wr(CRYPTO_DIN3, 4, e);
            poll(S_DONE, 1, ok);
            rb(S_AFAIL, bv); chk(ok && !bv, "first operation still completes");
            rd(CRYPTO_NONCE_CTR, d, e); chk(d == c0 + 1, "exactly one nonce consumed");
            // encrypt IVs never repeat
            begin
                logic [95:0] prev; int n;
                run_op(0, 0, 0, 16, za, zr, 0); prev = g_ivused;
                for (n = 0; n < 5; n++) begin run_op(0, 0, 0, 16, za, zr, 0); chk(g_ivused != prev, "IV changes every encrypt"); chk(g_ivused[95:64] == 32'h11223344, "fixed field kept"); prev = g_ivused; end
            end
            // output of a decrypt is not readable before the tag was checked: wait until the engine has produced
            // unauthenticated plaintext into the private buffer, and the operation is still running, then try to read it
            wr(CRYPTO_AAD_LEN, 0, e); wr(CRYPTO_DATA_LEN, 32, e);
            wr(CRYPTO_IV_IN0, 0, e); wr(CRYPTO_IV_IN1, 0, e); wr(CRYPTO_IV_IN2, 0, e);
            wr(CRYPTO_CTRL, 3, e);
            poll(S_INRDY, 1, ok);
            wr(CRYPTO_DIN0, 1, e); wr(CRYPTO_DIN1, 2, e); wr(CRYPTO_DIN2, 3, e); wr(CRYPTO_DIN3, 4, e);
            poll(S_INRDY, 1, ok);
            wr(CRYPTO_DIN0, 5, e); wr(CRYPTO_DIN1, 6, e); wr(CRYPTO_DIN2, 7, e); wr(CRYPTO_DIN3, 8, e);
            begin int w; w = 0; while (dut.ocnt == 0 && w < 4000) begin @(posedge clk); w++; end
                  chk(dut.ocnt != 0 && dut.act, "unauthenticated plaintext is buffered while the operation runs"); end
            rd(CRYPTO_DOUT0, d, e); chk(e && d == 0, "buffered plaintext not readable before the tag check");
            rd(CRYPTO_DOUT_BYTES, d, e); chk(d == 0, "no byte count before release");
            poll(S_DONE, 1, ok);
            rb(S_AFAIL, bv); chk(bv, "wrong tag (zero tag, random data) fails");
            // zeroize in the middle of an operation
            clear_flags();
            wr(CRYPTO_DATA_LEN, 32, e); wr(CRYPTO_CTRL, 1, e);
            repeat (3) @(posedge clk);
            wr(CRYPTO_CTRL, 4, e); wait_idle();
            rds(s); chk(!s[S_BUSY] && !s[S_KEYV] && !s[S_DONE], "zeroize mid operation ends idle without key");
            probes_clean("zeroize mid-op");
            wr(CRYPTO_CTRL, 1, e); rds(s); chk(s[S_ERR] && ecode(s) == 2, "start without key refused (code 2)");
            clear_flags();
            // the engine really works again after zeroize
            load_key(K, 32'h55667788);
            run_op(0, 0, 0, 16, za, zr, 0); chk(g_done && !g_afail && g_bytes == 16, "encrypt after zeroize and reload");
            // reset during operation clears everything including the nonce counter
            wr(CRYPTO_DATA_LEN, 32, e); wr(CRYPTO_CTRL, 1, e); repeat (4) @(posedge clk);
            #1 rst_n = 0; repeat (3) @(posedge clk); #1 rst_n = 1; @(posedge clk);
            rds(s); chk(!s[S_BUSY] && !s[S_KEYV] && !s[S_DONE], "reset during operation clears state");
            chk(dut.key_q == 0 && dut.ctr == CTR_INIT, "reset clears key and restores counter");
        end
    endtask

    task automatic exhaust();
        bit e; logic [31:0] s, d; logic [511:0] zr = 0; logic [383:0] za = 0; logic [127:0] K = 128'hA5A5A5A5_5A5A5A5A_0F0F0F0F_F0F0F0F0;
        begin
            load_key(K, 32'hCAFE0001);
            run_op(0, 0, 0, 16, za, zr, 0); chk(g_done && g_ivused[63:0] == 64'hFFFF_FFFF_FFFF_FFFE, "last but one nonce used");
            wr(CRYPTO_DATA_LEN, 16, e); wr(CRYPTO_CTRL, 1, e);
            rds(s); chk(s[S_ERR] && ecode(s) == 4 && !s[S_BUSY], "counter exhausted: encrypt refused (code 4)");
            // decrypt does not need a fresh nonce
            run_op(1, 96'h1, 0, 16, za, zr, 0); chk(g_done, "decrypt still allowed when counter exhausted");
            // zeroize and reload must not rewind the counter
            load_key(K, 32'hCAFE0001);
            wr(CRYPTO_DATA_LEN, 16, e); wr(CRYPTO_CTRL, 1, e);
            rds(s); chk(s[S_ERR] && ecode(s) == 4, "zeroize does not rewind the nonce counter");
        end
    endtask

    initial begin
        #12 rst_n = 1; repeat (3) @(posedge clk);
        if (KAT) begin sweep(); policy(); end
        else exhaust();
        if (KAT) $display("info vectors: %0d encrypt, %0d decrypt, %0d tamper, %0d checks", n_e, n_d, n_t, n_ok_checks);
        if (errors == 0) $display("PASS: tb_crypto kat=%0d", KAT); else $display("FAIL: tb_crypto kat=%0d (%0d errors)", KAT, errors);
        $finish;
    end
    initial begin #400000000; $display("FAIL: tb_crypto timeout"); $finish; end
endmodule
