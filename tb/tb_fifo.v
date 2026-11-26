`timescale 1ns/1ps
module tb_fifo;
    parameter DATA_WIDTH = 8;       // keep >= clog2(DEPTH)+1 so entries stay distinguishable
    parameter DEPTH      = 8;       // power of 2, >= 2
    parameter SEED       = 32'h1BADB002;
    parameter N_RAND     = 20000;   // cycles per random mode

    localparam [DATA_WIDTH-1:0] ZERO = {DATA_WIDTH{1'b0}};

    reg clk = 0, rst = 1, w_en = 0, r_en = 0, clr_flag = 0;
    reg [DATA_WIDTH-1:0] din = 0;
    wire full, empty, overflow;
    wire [DATA_WIDTH-1:0] dout;

    fifo #(.DATA_WIDTH(DATA_WIDTH), .DEPTH(DEPTH)) dut (
        .din(din), .clk(clk), .rst(rst), .w_en(w_en), .r_en(r_en),
        .clr_flag(clr_flag), .full(full), .empty(empty),
        .dout(dout), .overflow(overflow));

    always #5 clk = ~clk;

    // error handling
    integer err = 0;
    task fail; input [8*56-1:0] msg; begin
        err = err + 1;
        $display("[%0t] ERR: %0s", $time, msg);
        if (err >= 30) begin $display("Too many errors, aborting"); $finish; end
    end endtask

    // reference model (checks every cycle) + coverage
    // Spec encoded here :
    //   write accepted iff w_en && !full      (even if r_en is also high)
    //   read  accepted iff r_en && !empty
    //   dout = read accepted ? mem[rp] : 0    (combinational, same cycle)
    //   overflow: sticky, set by (w_en && full), cleared by rst or clr_flag,
    //             clear has priority, visible one cycle after the event
  
    reg [DATA_WIDTH-1:0] m_mem [0:DEPTH-1];
    integer m_wp = 0, m_rp = 0, m_cnt = 0;
    reg m_ovf = 0;
    reg chk_en = 0;

    reg exp_full, exp_empty, do_w, do_r;
    reg [DATA_WIDTH-1:0] exp_dout;

    integer n_cycles = 0, n_wr = 0, n_rd = 0;
    integer cv_full = 0, cv_empty = 0;
    integer cv_rw_full = 0, cv_rw_empty = 0, cv_rw_mid = 0;
    integer cv_ovf_set = 0, cv_uf = 0;
    integer cv_wrap_w = 0, cv_wrap_r = 0;
    integer cv_clr_ovf = 0, cv_clr_and_ovf = 0;
    integer cv_rst_nonempty = 0, cv_rst_full = 0;

    always @(posedge clk) begin
        n_cycles  = n_cycles + 1;
        exp_full  = (m_cnt == DEPTH);
        exp_empty = (m_cnt == 0);
        do_w      = w_en && !exp_full;
        do_r      = r_en && !exp_empty;
        exp_dout  = do_r ? m_mem[m_rp] : ZERO;

        if (chk_en) begin
            if (full !== exp_full || empty !== exp_empty ||
                overflow !== m_ovf || dout !== exp_dout) begin
                $display("[%0t] MISMATCH cnt=%0d | full %b/%b empty %b/%b ovf %b/%b dout %h/%h (got/exp) | w=%b r=%b rst=%b clr=%b din=%h",
                    $time, m_cnt, full, exp_full, empty, exp_empty, overflow, m_ovf,
                    dout, exp_dout, w_en, r_en, rst, clr_flag, din);
                fail("DUT vs model mismatch");
            end
        end

        // model update
        if (rst) begin
            if (m_cnt != 0)     cv_rst_nonempty = cv_rst_nonempty + 1;
            if (m_cnt == DEPTH) cv_rst_full     = cv_rst_full + 1;
            m_wp = 0; m_rp = 0; m_cnt = 0; m_ovf = 0;
        end else begin
            if (clr_flag) begin
                if (m_ovf)                cv_clr_ovf     = cv_clr_ovf + 1;
                if (w_en && exp_full)     cv_clr_and_ovf = cv_clr_and_ovf + 1;
                m_ovf = 0;
            end else if (w_en && exp_full) begin
                if (!m_ovf) cv_ovf_set = cv_ovf_set + 1;
                m_ovf = 1;
            end
            if (w_en && r_en) begin
                if (exp_full)       cv_rw_full  = cv_rw_full  + 1;
                else if (exp_empty) cv_rw_empty = cv_rw_empty + 1;
                else                cv_rw_mid   = cv_rw_mid   + 1;
            end
            if (r_en && exp_empty) cv_uf    = cv_uf + 1;
            if (exp_full)          cv_full  = cv_full + 1;
            if (exp_empty)         cv_empty = cv_empty + 1;

            if (do_w) begin
                m_mem[m_wp] = din;
                n_wr = n_wr + 1;
                if (m_wp == DEPTH-1) begin m_wp = 0; cv_wrap_w = cv_wrap_w + 1; end
                else m_wp = m_wp + 1;
            end
            if (do_r) begin
                n_rd = n_rd + 1;
                if (m_rp == DEPTH-1) begin m_rp = 0; cv_wrap_r = cv_wrap_r + 1; end
                else m_rp = m_rp + 1;
            end
            if (do_w && !do_r)      m_cnt = m_cnt + 1;
            else if (!do_w && do_r) m_cnt = m_cnt - 1;
        end
    end

    // stimulus helpers: every call drives inputs for ONE upcoming posedge
    task step; input w; input r; input [DATA_WIDTH-1:0] d; input c; begin
        @(negedge clk); rst = 0; w_en = w; r_en = r; din = d; clr_flag = c;
    end endtask

    task step_rst; input w; input r; input [DATA_WIDTH-1:0] d; input c; begin
        @(negedge clk); rst = 1; w_en = w; r_en = r; din = d; clr_flag = c;
    end endtask

    task do_reset; begin step_rst(0,0,0,0); step(0,0,0,0); end endtask

    task idle; input integer n; integer j; begin
        for (j = 0; j < n; j = j + 1) step(0,0,$random,0);   // din toggles, enables low
    end endtask

    task wr; input [DATA_WIDTH-1:0] d; begin step(1,0,d,0); end endtask

    // one read cycle- dout is combinational, so check it 1ns after driving
    task rd_expect; input [DATA_WIDTH-1:0] e; begin
        step(0,1,$random,0); #1;
        if (dout !== e) begin
            $display("[%0t] rd_expect: got %h expected %h", $time, dout, e);
            fail("read data wrong");
        end
    end endtask

    // idle cycle, then checkin' the state left by all previous cycles
    task expect_flags; input f; input e; input o; begin
        step(0,0,$random,0); #1;
        if (full !== f || empty !== e || overflow !== o) begin
            $display("[%0t] flags got full=%b empty=%b ovf=%b, expected %b %b %b",
                     $time, full, empty, overflow, f, e, o);
            fail("flag mismatch");
        end
        if (dout !== ZERO) fail("dout not 0 while r_en=0 (design-specific)");
    end endtask

    function [DATA_WIDTH-1:0] pat(input integer i);
        pat = i*7 + 3;
    endfunction

    integer err0;
    reg [8*40-1:0] tname;
    task tstart; input [8*40-1:0] n; begin
        tname = n; err0 = err; $display("[%0t] BEGIN %0s", $time, n); end endtask
    task tend; begin
        if (err == err0) $display("      PASS: %0s", tname);
        else             $display("      FAIL: %0s", tname);
    end endtask

    task cov; input [8*32-1:0] n; input integer v; begin
        if (v == 0) begin err = err + 1; $display("  %0s : 0   <-- COVERAGE HOLE", n); end
        else        $display("  %0s : %0d", n, v);
    end endtask

    // tests
    integer i, k, L, S, off, mode, pw, pr, seed;
    reg rw, rr, rc;
    reg [31:0] rnd;

    initial begin
        if (DEPTH < 2 || (DEPTH & (DEPTH-1)) != 0) begin
            $display("FATAL: DEPTH must be a power of 2 and >= 2"); $finish;
        end
        seed = SEED;
        $display("tb_fifo: DATA_WIDTH=%0d DEPTH=%0d SEED=%h", DATA_WIDTH, DEPTH, SEED);

        rst = 1;
        repeat (3) @(negedge clk);
        chk_en = 1;                       // outputs are defined after reset edges

        // T1 
        tstart("T1 reset state");
        do_reset;
        expect_flags(0,1,0);
        tend;

        // T2 
        tstart("T2 single write / read");
        do_reset;
        wr(pat(0));        expect_flags(0,0,0);
        rd_expect(pat(0)); expect_flags(0,1,0);
        tend;

        // T3 
        tstart("T3 fill, full flag, ordered drain");
        do_reset;
        for (i = 0; i < DEPTH; i = i + 1) begin
            wr(pat(i)); expect_flags(i == DEPTH-1, 0, 0);   // full exactly at DEPTH
        end
        idle(5);                                            // din toggles: contents must hold
        expect_flags(1,0,0);
        for (i = 0; i < DEPTH; i = i + 1) begin
            rd_expect(pat(i)); expect_flags(0, i == DEPTH-1, 0);
        end
        tend;

        // T4
        tstart("T4 write at full: reject + sticky ovf");
        do_reset;
        for (i = 0; i < DEPTH; i = i + 1) wr(pat(i));
        expect_flags(1,0,0);
        wr(pat(100));                                       // rejected
        expect_flags(1,0,1);                                // visible one cycle later
        idle(4); expect_flags(1,0,1);                       // sticky
        for (i = 0; i < 2*DEPTH; i = i + 1) step(1,0,pat(200+i),0);   // w_en held high
        expect_flags(1,0,1);
        for (i = 0; i < DEPTH; i = i + 1) rd_expect(pat(i));          // only first DEPTH survive
        expect_flags(0,1,1);                                // still sticky after drain
        tend;

        // T5
        tstart("T5 clr_flag behaviour");
        do_reset;
        step(0,0,0,1); expect_flags(0,1,0);                 // clear when already 0: harmless
        for (i = 0; i < DEPTH; i = i + 1) wr(pat(i));
        wr(pat(50));          expect_flags(1,0,1);          // overflow set
        step(1,0,pat(77),1);  expect_flags(1,0,0);          // clear + overflow same cycle: clear wins
        wr(pat(78));          expect_flags(1,0,1);          // next overflow sets again
        step(0,0,0,1);        expect_flags(1,0,0);          // clear alone
        for (i = 0; i < DEPTH; i = i + 1) rd_expect(pat(i));// rejected writes never stored
        expect_flags(0,1,0);
        tend;

        // T6 
        tstart("T6 read at empty (underflow)");
        do_reset;
        for (i = 0; i < 3; i = i + 1) rd_expect(ZERO);
        for (i = 0; i < 2*DEPTH; i = i + 1) step(0,1,$random,0);      // r_en held high
        expect_flags(0,1,0);                                // no side effects, no ovf
        wr(pat(9)); expect_flags(0,0,0);                    // pointers not corrupted
        rd_expect(pat(9)); expect_flags(0,1,0);
        tend;

        // T7 
        tstart("T7 simultaneous R/W at empty");
        do_reset;
        step(1,1,pat(1),0); #1;
        if (dout !== ZERO) fail("read must be ignored at empty");
        expect_flags(0,0,0);                                // write accepted
        rd_expect(pat(1)); expect_flags(0,1,0);
        tend;

        // T8 
        tstart("T8 simultaneous R/W at full");
        do_reset;
        for (i = 0; i < DEPTH; i = i + 1) wr(pat(i));
        step(1,1,pat(99),0); #1;
        if (dout !== pat(0)) fail("read at full must be accepted");
        expect_flags(0,0,1);                                // write rejected -> ovf (design choice)
        for (i = 1; i < DEPTH; i = i + 1) rd_expect(pat(i));
        expect_flags(0,1,1);                                // pat(99) was never stored
        tend;

        // T9 
        tstart("T9 simultaneous R/W stream per level");
        for (L = 1; L < DEPTH; L = L + 1) begin
            do_reset;
            for (i = 0; i < L; i = i + 1) wr(pat(i));
            for (S = 0; S < 3*DEPTH+2; S = S + 1) begin
                step(1,1,pat(L+S),0); #1;
                if (dout !== pat(S)) begin
                    $display("[%0t] L=%0d S=%0d got %h exp %h", $time, L, S, dout, pat(S));
                    fail("stream data wrong");
                end
            end
            expect_flags(0,0,0);
            for (i = 0; i < L; i = i + 1) rd_expect(pat(3*DEPTH+2+i));
            expect_flags(0,1,0);
        end
        tend;

        // T10 
        tstart("T10 pointer wrap at every alignment");
        for (off = 0; off < 2*DEPTH; off = off + 1) begin
            do_reset;
            for (i = 0; i < off; i = i + 1) begin wr(pat(i)); rd_expect(pat(i)); end
            for (i = 0; i < DEPTH; i = i + 1) wr(pat(off+i+40));
            expect_flags(1,0,0);                            // full flag after wrap
            for (i = 0; i < DEPTH; i = i + 1) rd_expect(pat(off+i+40));
            expect_flags(0,1,0);
        end
        tend;

        // T11
        tstart("T11 reset in every state");
        do_reset; wr(pat(1)); wr(pat(2)); wr(pat(3));       // reset with data inside
        do_reset; expect_flags(0,1,0);
        rd_expect(ZERO);                                    // old data must not resurface
        wr(pat(4)); rd_expect(pat(4)); expect_flags(0,1,0);

        do_reset;                                           // reset while full + ovf set
        for (i = 0; i < DEPTH; i = i + 1) wr(pat(i));
        wr(pat(50)); expect_flags(1,0,1);
        do_reset;    expect_flags(0,1,0);

        step_rst(1,0,pat(5),0); step(0,0,0,0);              // write during reset: ignored
        expect_flags(0,1,0);
        rd_expect(ZERO);

        wr(pat(6)); wr(pat(7));                             // read during reset
        step_rst(0,1,0,0); step(0,0,0,0);
        expect_flags(0,1,0);

        step_rst(1,1,pat(8),1); step(0,0,0,0);              // everything at once
        expect_flags(0,1,0);

        wr(pat(9));                                         // multi-cycle reset hold
        step_rst(1,0,pat(10),0); step_rst(1,1,pat(11),0); step_rst(0,0,0,0);
        step(0,0,0,0); expect_flags(0,1,0);

        step_rst(0,0,0,0); step(1,0,pat(12),0);             // write in first cycle after reset
        expect_flags(0,0,0);
        rd_expect(pat(12)); expect_flags(0,1,0);
        tend;

        // T12 
        tstart("T12 r_en tied high / w_en tied high");      // checked by the model
        do_reset;
        for (i = 0; i < 6*DEPTH; i = i + 1) step((i % 3) == 0, 1, pat(i), 0);
        idle(2);
        do_reset;
        for (i = 0; i < 6*DEPTH; i = i + 1) step(1, (i % 4) == 0, pat(i), 0);
        idle(2);
        tend;

        // T13 random 
        tstart("T13 constrained random vs model");
        for (mode = 0; mode < 7; mode = mode + 1) begin
            case (mode)
                0: begin pw = 50;  pr = 50;  end
                1: begin pw = 90;  pr = 10;  end
                2: begin pw = 10;  pr = 90;  end
                3: begin pw = 100; pr = 100; end
                4: begin pw = 70;  pr = 70;  end
                5: begin pw = 30;  pr = 30;  end
                default: begin pw = 100; pr = 0; end        // mode 6: bursts, set below
            endcase
            for (i = 0; i < N_RAND; i = i + 1) begin
                if (mode == 6) begin
                    pw = ((i / (2*DEPTH)) % 2) ? 0 : 100;   // alternate write / read bursts
                    pr = 100 - pw;
                end
                rnd = $random(seed);
                rw  = ((rnd[15:0]  % 100) < pw);
                rr  = ((rnd[31:16] % 100) < pr);
                rc  = (({$random(seed)} % 100) == 0);       // ~1% clr_flag
                if (({$random(seed)} % 400) == 0)           // ~0.25% reset
                    step_rst(rw, rr, $random(seed), rc);
                else
                    step(rw, rr, $random(seed), rc);
            end
        end
        idle(3);
        tend;

        // coverage + summary 
        $display("---- coverage ----");
        cov("full cycles",             cv_full);
        cov("empty cycles",            cv_empty);
        cov("R+W at full",             cv_rw_full);
        cov("R+W at empty",            cv_rw_empty);
        cov("R+W mid-level",           cv_rw_mid);
        cov("overflow set events",     cv_ovf_set);
        cov("read at empty",           cv_uf);
        cov("write ptr wraps",         cv_wrap_w);
        cov("read ptr wraps",          cv_wrap_r);
        cov("clr while ovf set",       cv_clr_ovf);
        cov("clr same cycle as ovf",   cv_clr_and_ovf);
        cov("reset with data",         cv_rst_nonempty);
        cov("reset while full",        cv_rst_full);
        $display("cycles=%0d accepted writes=%0d accepted reads=%0d", n_cycles, n_wr, n_rd);
        $display("=====================================");
        if (err == 0) $display("ALL TESTS PASSED");
        else          $display("TESTS FAILED: %0d errors", err);
        $finish;
    end

    initial begin #200_000_000; $display("TIMEOUT"); $finish; end
endmodule