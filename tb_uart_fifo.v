`timescale 1ns/1ps
module tb_uart_fifo_top;
    parameter ECHO       = 1;            // 0: user mode, 1: echo mode (run twice)
    parameter FIFO_DEPTH = 8;            // power of 2
    parameter W          = 8;
    parameter SEED       = 32'hC0DE1234;

    localparam CLK_FREQ = 100_000_000;
    localparam BAUD     = 115200;
    localparam BIT_CLKS = 868;
    localparam real BIT_T = 8680.0;
    localparam QM       = 8192;
    localparam N_DRIFT  = 50 * (2*FIFO_DEPTH + 1);   // frames for the echo drift test

    // DUT
    reg clk = 0, rst = 1, rx = 1, tx_wr_en = 0, rx_rd_en = 0, clr_flags = 0;
    reg [W-1:0] tx_wdata = 0;
    wire tx, tx_full, tx_overflow, rx_empty, rx_full, rx_overflow, tx_busy, rx_busy;
    wire [W-1:0] rx_rdata; wire rx_frame_err;
    integer fe_cnt = 0, fe_cnt0;
    reg fe_allow = 0;

    uart_fifo_top #(.CLK_FREQ(CLK_FREQ), .BAUD_RATE(BAUD), .DATA_WIDTH(W),
                    .FIFO_DEPTH(FIFO_DEPTH), .ECHO_EN(ECHO)) dut (
        .clk(clk), .rst(rst), .rx(rx), .tx(tx),
        .tx_wdata(tx_wdata), .tx_wr_en(tx_wr_en), .tx_full(tx_full), .tx_overflow(tx_overflow),
        .rx_rdata(rx_rdata), .rx_rd_en(rx_rd_en), .rx_empty(rx_empty), .rx_full(rx_full),
        .rx_overflow(rx_overflow), .clr_flags(clr_flags), .tx_busy(tx_busy), .rx_busy(rx_busy) , .rx_frame_err(rx_frame_err));

    always #5 clk = ~clk;
    wire tx_empty_w = dut.tx_empty;

//error handling
    integer err = 0;
    task fail; input [8*64-1:0] msg; begin
        err = err + 1; $display("[%0t] ERR: %0s", $time, msg);
        if (err >= 40) begin $display("Too many errors, aborting"); $finish; end
    end endtask

    // scoreboards
    reg [W-1:0] sent_q [0:QM-1];   integer sent_wi = 0, rv_i = 0;   // driven on rx pin / delivered by uart_rx
    reg [W-1:0] fexp_q [0:QM-1];   integer fexp_wi = 0, fr_i = 0;   // accepted into RX FIFO / read out
    reg [W-1:0] txq    [0:QM-1];   integer txq_wi  = 0, txq_ri = 0; // accepted into TX FIFO / seen on tx pin
    integer n_drop = 0, n_pop = 0, n_frames = 0, n_tx_acc = 0, n_tx_rej = 0;

    task sb_flush; begin
        rv_i = sent_wi; fr_i = fexp_wi; txq_ri = txq_wi; n_pop = n_frames;
    end endtask

    task sb_check; begin
        if (rv_i  != sent_wi) begin $display("   %0d sent byte(s) never delivered by uart_rx", sent_wi-rv_i); fail("rx delivery incomplete"); end
        if (fr_i  != fexp_wi) begin $display("   %0d byte(s) left in RX FIFO", fexp_wi-fr_i);              fail("RX FIFO not fully read"); end
        if (txq_ri!= txq_wi)  begin $display("   %0d queued tx byte(s) never seen on tx", txq_wi-txq_ri);  fail("tx frames missing"); end
        if (n_pop != n_frames) begin $display("   pops=%0d frames=%0d", n_pop, n_frames);                   fail("pop count != frame count"); end
    end endtask

    // cycle-level monitor + FIFO models
    reg chk_en = 0, busy_d = 0;
    always @(posedge clk) busy_d <= tx_busy;

    integer rx_cnt = 0, tx_cnt = 0;
    reg m_rxovf = 0, m_txovf = 0;
    reg rx_vld, rx_drop_e, rx_wacc, rd_acc, tx_w, tx_drop_e, tx_wacc, pop_acc;
    integer cv_rx_full = 0, cv_tx_full = 0, cv_rx_drop = 0, cv_tx_drop = 0, cv_both_busy = 0, cv_valid_pop = 0;

    always @(posedge clk) begin
        // checks against the models (state before this edge)
        if (chk_en) begin
            if (rx_empty !== (rx_cnt == 0) || rx_full !== (rx_cnt == FIFO_DEPTH)) begin
                $display("   rx cnt=%0d empty=%b full=%b", rx_cnt, rx_empty, rx_full); fail("RX FIFO flags vs model"); end
            if (tx_empty_w !== (tx_cnt == 0) || tx_full !== (tx_cnt == FIFO_DEPTH)) begin
                $display("   tx cnt=%0d empty=%b full=%b", tx_cnt, tx_empty_w, tx_full); fail("TX FIFO flags vs model"); end
            if (rx_overflow !== m_rxovf || tx_overflow !== m_txovf) begin
                $display("   rx_ovf %b/%b tx_ovf %b/%b (got/exp)", rx_overflow, m_rxovf, tx_overflow, m_txovf);
                fail("overflow flag vs model"); end
            if ((^{tx, tx_busy, rx_busy}) === 1'bx) fail("X/Z on tx / busy outputs");
            if (tx === 1'b0 && !busy_d)             fail("tx low while idle");
            if (ECHO && tx_overflow === 1'b1)       fail("tx_overflow in echo mode (rx pop must be gated by tx_full)");
            if (!rst && dut.tx_pop === 1'b1 && tx_busy === 1'b1) fail("pop while tx busy (byte would be lost)");
            if (!rst && dut.tx_pop === 1'b1 && tx_cnt == 0)      fail("pop while TX FIFO empty");
        end

        // events this cycle
        rx_vld    = (dut.rx_valid   === 1'b1) && !rst;
        rx_drop_e = rx_vld && (rx_cnt == FIFO_DEPTH);
        rx_wacc   = rx_vld && (rx_cnt != FIFO_DEPTH);
        rd_acc    = (dut.rd_en_int  === 1'b1) && (rx_cnt != 0) && !rst;
        tx_w      = (dut.wr_en_int  === 1'b1) && !rst;
        tx_drop_e = tx_w && (tx_cnt == FIFO_DEPTH);
        tx_wacc   = tx_w && (tx_cnt != FIFO_DEPTH);
        pop_acc   = (dut.tx_pop     === 1'b1) && (tx_cnt != 0) && !rst;

        if (chk_en) begin
            if (rx_cnt == FIFO_DEPTH) cv_rx_full = cv_rx_full + 1;
            if (tx_cnt == FIFO_DEPTH) cv_tx_full = cv_tx_full + 1;
            if (rx_drop_e) cv_rx_drop = cv_rx_drop + 1;
            if (tx_drop_e) cv_tx_drop = cv_tx_drop + 1;
            if (rx_busy === 1'b1 && tx_busy === 1'b1) cv_both_busy = cv_both_busy + 1;
            if (rx_vld && pop_acc) cv_valid_pop = cv_valid_pop + 1;
        end

        //  RX byte delivered by uart_rx 
        if (rx_vld) begin
            if (rv_i == sent_wi) fail("uart_rx delivered a byte but none was sent (glitch/bad frame accepted)");
            else begin
                if (dut.rx_data !== sent_q[rv_i % QM]) begin
                    $display("   rx_data %h expected %h", dut.rx_data, sent_q[rv_i % QM]);
                    fail("uart_rx data != data driven on rx pin"); end
                if (rx_wacc) begin fexp_q[fexp_wi % QM] = sent_q[rv_i % QM]; fexp_wi = fexp_wi + 1; end
                else n_drop = n_drop + 1;
                rv_i = rv_i + 1;
            end
        end

        //  RX FIFO read (user port in user mode, internal in echo mode
        if (rd_acc) begin
            if (fr_i == fexp_wi) fail("RX FIFO returned data but none expected");
            else begin
                if (rx_rdata !== fexp_q[fr_i % QM]) begin
                    $display("   read %h expected %h", rx_rdata, fexp_q[fr_i % QM]);
                    fail("RX FIFO read data wrong"); end
                fr_i = fr_i + 1;
            end
        end

        //TX FIFO write / pop 
        if (tx_wacc) begin txq[txq_wi % QM] = dut.wdata_int; txq_wi = txq_wi + 1; n_tx_acc = n_tx_acc + 1; end
        if (tx_drop_e) n_tx_rej = n_tx_rej + 1;
        if (pop_acc)   n_pop = n_pop + 1;

        // model update
        if (rst) begin rx_cnt = 0; tx_cnt = 0; m_rxovf = 0; m_txovf = 0; end
        else begin
            if (clr_flags) begin m_rxovf = 0; m_txovf = 0; end        // clear wins over set
            else begin if (rx_drop_e) m_rxovf = 1; if (tx_drop_e) m_txovf = 1; end
            rx_cnt = rx_cnt + rx_wacc - rd_acc;
            tx_cnt = tx_cnt + tx_wacc - pop_acc;
        end
    end

    //  independent serial monitor on tx
    reg mon_en = 0;
    reg [W-1:0] got;
    reg a, b;
    integer k_m;
    real last_tx_fall = 0, rx_start_t = 0;

    task mfail; input [8*48-1:0] msg; begin
        if (mon_en) fail(msg);
    end endtask

    reg lat_arm = 0;
    always @(negedge tx) if (mon_en && lat_arm) begin last_tx_fall = $realtime; lat_arm = 0; end

    always @(negedge tx) if (mon_en) begin
        got = 0;
        for (k_m = 0; k_m < W + 2; k_m = k_m + 1) begin
            #(BIT_T*0.25); a = tx;
            #(BIT_T*0.50); b = tx;
            if (k_m != W + 1) #(BIT_T*0.25);          // return early after the stop bit (next start can be 1 clk away)
            if (a !== b) mfail("tx unstable inside a bit (glitch / bad width)");
            if (k_m == 0)        begin if (a !== 1'b0) mfail("start bit not 0"); end
            else if (k_m <= W)   got[k_m-1] = a;
            else                 begin if (a !== 1'b1) mfail("stop bit not 1"); end
        end
        if (mon_en) begin
            n_frames = n_frames + 1;
            if (txq_ri == txq_wi) begin $display("   frame %h", got); fail("unexpected frame on tx (nothing queued)"); end
            else begin
                if (got !== txq[txq_ri % QM]) begin
                    $display("   got %h expected %h", got, txq[txq_ri % QM]); fail("tx frame data wrong"); end
                txq_ri = txq_ri + 1;
            end
        end
    end

    // user-side RX consumer (user mode only)
    // 0 off | 1 greedy | 2 50% | 3 ~6% | 4 random, ignores empty (underflow attempts)
    integer cons_mode = 0, cseed = 32'h5EED5EED;
    reg [31:0] cr;
    always @(negedge clk) if (!ECHO) begin
        cr = $random(cseed);
        case (cons_mode)
            1: rx_rd_en = !rx_empty;
            2: rx_rd_en = !rx_empty && cr[0];
            3: rx_rd_en = !rx_empty && (cr[3:0] == 0);
            4: rx_rd_en = cr[1];
            default: rx_rd_en = 1'b0;
        endcase
    end

    // ------------------------------------------------------------ stimulus helpers
    task rx_frame; input [W-1:0] d; input stop_v; input real t; integer ii; begin
        rx_start_t = $realtime;
        rx = 1'b0; #(t);
        for (ii = 0; ii < W; ii = ii + 1) begin rx = d[ii]; #(t); end
        rx = stop_v; #(t);
    end endtask

    task rx_byte_t; input [W-1:0] d; input real t; begin
        sent_q[sent_wi % QM] = d; sent_wi = sent_wi + 1; rx_frame(d, 1'b1, t);
    end endtask
    task rx_byte;   input [W-1:0] d; begin rx_byte_t(d, BIT_T); end endtask
    task idle_bits; input real n;     begin rx = 1'b1; #(n * BIT_T); end endtask
    task idle_clks; input integer n;  begin rx = 1'b1; #(n * 10.0);  end endtask

    integer seedP = 32'h0BADCAFE;
    task rphase; integer q; begin q = $random(seedP); #((q & 15) * 0.3); end endtask   // 0..4.5 ns vs clk

    task clr_pulse; begin @(negedge clk); clr_flags = 1; @(negedge clk); clr_flags = 0; end endtask

    task tx_put_wait; input [W-1:0] d; begin             // single write, waits while tx_full
        @(negedge clk);
        while (tx_full === 1'b1) @(negedge clk);
        tx_wr_en = 1; tx_wdata = d;
        @(negedge clk); tx_wr_en = 0; tx_wdata = ~d;
    end endtask

    task wait_tx_done; integer g, st; begin
        g = 0; st = 0;
        while (st < 40 && g < 3000000) begin
            @(negedge clk); g = g + 1;
            if (tx_busy || !tx_empty_w) st = 0; else st = st + 1;
        end
        if (g >= 3000000) fail("timeout waiting for TX to finish");
    end endtask

    task wait_all_done; integer g, st; begin             // needs a consumer (or echo mode) to drain RX FIFO
        g = 0; st = 0;
        while (st < 40 && g < 3000000) begin
            @(negedge clk); g = g + 1;
            if (tx_busy || !tx_empty_w || !rx_empty || rx_busy) st = 0; else st = st + 1;
        end
        if (g >= 3000000) fail("timeout waiting for system to go idle");
    end endtask

    task do_reset; begin
        mon_en = 0; cons_mode = 0; rx = 1; tx_wr_en = 0; clr_flags = 0;
        @(negedge clk); rst = 1;
        repeat (3) @(negedge clk);
        rst = 0;
        repeat (BIT_CLKS*12) @(negedge clk);             // let the serial monitor finish any aborted frame
        sb_flush; mon_en = 1;
        repeat (3) @(negedge clk);
    end endtask

    // duplex trial: RX stream starts now, TX stream starts `off` clocks later
    integer seedA = 32'hA11CE, seedB = 32'hB0B, ra, rb, ia, ib;
    task dup_trial; input integer off; begin
        rphase;
        fork
            begin ra = $random(seedA); rx_byte(ra[7:0]); ra = $random(seedA); rx_byte(ra[7:0]); end
            begin repeat (off) @(negedge clk);
                  rb = $random(seedB); tx_put_wait(rb[7:0]); rb = $random(seedB); tx_put_wait(rb[7:0]); end
        join
        wait_all_done;
    end endtask

    // test bookkeeping
    integer err0, drop0, acc0, rej0, fr0;
    reg [8*52-1:0] tname;
    task tstart; input [8*52-1:0] n; begin
        tname = n; err0 = err; drop0 = n_drop; acc0 = n_tx_acc; rej0 = n_tx_rej; fr0 = n_frames;
        $display("[%0t] BEGIN %0s", $time, n); end endtask
    task tend; begin
        if (err == err0) $display("      PASS: %0s", tname); else $display("      FAIL: %0s", tname); end endtask
    task cov; input [8*32-1:0] n; input integer v; input req; begin
        if (v == 0 && req) begin err = err + 1; $display("  %0s : 0   <-- COVERAGE HOLE", n); end
        else $display("  %0s : %0d", n, v);
    end endtask

    //  testssss
    integer i, j, k, r, off;
    real lat;

    initial begin
        if (FIFO_DEPTH < 2 || (FIFO_DEPTH & (FIFO_DEPTH-1)) != 0) begin
            $display("FATAL: FIFO_DEPTH must be a power of 2 and >= 2"); $finish; end
        $display("tb_uart_fifo_top: ECHO=%0d DEPTH=%0d W=%0d BAUD=%0d", ECHO, FIFO_DEPTH, W, BAUD);

        rst = 1; repeat (5) @(negedge clk);
        rst = 0; repeat (3) @(negedge clk);
        chk_en = 1;
        do_reset;

        if (!ECHO) begin
        // USER MoDE
        tstart("U0 reset / idle state");
        repeat (20) @(negedge clk);
        if (tx !== 1 || tx_busy !== 0 || rx_busy !== 0 || rx_empty !== 1 || rx_full !== 0 ||
            tx_full !== 0 || rx_overflow !== 0 || tx_overflow !== 0) fail("bad idle state");
        tend;

        tstart("U1 single RX byte, rx_busy window");
        cons_mode = 0;
        fork
            rx_byte(8'hA5);
            begin #(BIT_T*5.0); if (rx_busy !== 1'b1) fail("rx_busy low mid-frame"); end
        join
        idle_bits(1);
        if (rx_empty !== 1'b0) fail("byte did not reach RX FIFO");
        if (rx_busy  !== 1'b0) fail("rx_busy stuck high");
        cons_mode = 1; wait_all_done; sb_check;
        tend;

        tstart("U2 RX all 256 values, back-to-back + random gaps");
        cons_mode = 1;
        for (i = 0; i < 256; i = i + 1) begin
            rx_byte(i[7:0]);
            r = $random(SEED + i); if (r[1:0] == 0) idle_clks(r[15:8]);
        end
        idle_bits(2); wait_all_done; sb_check;
        tend;

        tstart("U3 RX FIFO full / overflow / sticky / clear");
        cons_mode = 0;
        for (i = 0; i < FIFO_DEPTH; i = i + 1) begin r = $random(SEED + 100 + i); rx_byte(r[7:0]); end
        idle_bits(1);
        if (rx_full !== 1 || rx_overflow !== 0 || n_drop != drop0) fail("exactly DEPTH bytes: expect full and no overflow");
        for (i = 0; i < 3; i = i + 1) begin r = $random(SEED + 200 + i); rx_byte(r[7:0]); end
        idle_bits(1);
        if (rx_overflow !== 1 || (n_drop - drop0) != 3) fail("3 extra bytes: expect overflow set and 3 dropped");
        cons_mode = 1; wait_all_done;                       // survivors drain in order (scoreboard)
        if (rx_overflow !== 1) fail("overflow must stay sticky after draining");
        clr_pulse; repeat (2) @(negedge clk);
        if (rx_overflow !== 0) fail("clr_flags did not clear rx_overflow");
        rx_byte(8'h77); idle_bits(1); wait_all_done;
        if (rx_overflow !== 0) fail("overflow set without a drop");
        sb_check;
        tend;

        tstart("U4 RX with slow / random consumers");
        for (k = 2; k <= 4; k = k + 1) begin
            cons_mode = k;
            for (i = 0; i < 20; i = i + 1) begin r = $random(SEED + 300 + 20*k + i); rx_byte(r[7:0]); end
            idle_bits(2);
        end
        cons_mode = 1; wait_all_done; sb_check;
        tend;

        tstart("U5 single TX byte");
        tx_put_wait(8'h3C);
        repeat (5) @(negedge clk);
        if (tx_busy !== 1'b1) fail("TX did not start after write");
        wait_tx_done; sb_check;
        tend;

        tstart("U6 TX all 256 values, producer honours tx_full");
        for (i = 0; i < 256; i = i + 1) tx_put_wait(i[7:0]);
        wait_tx_done; sb_check;
        if (tx_overflow !== 0) fail("tx_overflow although producer honoured tx_full");
        tend;

        tstart("U7 TX burst: DEPTH+1 accepted, full, overflow, clear");
        for (i = 0; i < 2*FIFO_DEPTH + 4; i = i + 1) begin
            @(negedge clk); tx_wr_en = 1; r = $random(SEED + 400 + i); tx_wdata = r[7:0];
        end
        @(negedge clk); tx_wr_en = 0;
        if ((n_tx_acc - acc0) != FIFO_DEPTH + 1) begin
            $display("   accepted %0d, predicted %0d", n_tx_acc - acc0, FIFO_DEPTH + 1);
            fail("burst: accepted != DEPTH stored + 1 popped into TX"); end
        if ((n_tx_rej - rej0) != FIFO_DEPTH + 3) fail("burst: wrong number of rejected writes");
        if (tx_full !== 1 || tx_overflow !== 1) fail("expected tx_full and tx_overflow after burst");
        wait_tx_done;
        if (tx_overflow !== 1) fail("tx_overflow must stay sticky");
        clr_pulse; repeat (2) @(negedge clk);
        if (tx_overflow !== 0) fail("clr_flags did not clear tx_overflow");
        sb_check;
        tend;

        tstart("U8 TX random single writes, gaps, bursts when idle");
        for (i = 0; i < 40; i = i + 1) begin
            r = $random(SEED + 500 + i);
            if (r[1:0] != 0) begin
                tx_put_wait(r[15:8]); repeat (r[25:16] % 400) @(negedge clk);
            end else begin
                wait_tx_done;
                for (j = 0; j < 1 + (r[10:8] % FIFO_DEPTH); j = j + 1) begin
                    @(negedge clk); tx_wr_en = 1; tx_wdata = r[23:16] + j;
                end
                @(negedge clk); tx_wr_en = 0;
            end
        end
        wait_tx_done; sb_check;
        if (tx_overflow !== 0) fail("unexpected tx_overflow");
        tend;

        tstart("U9 start glitch, bad stop bit, break, frame_err");
        cons_mode = 1;
        clr_pulse; repeat (2) @(negedge clk);
        fe_allow = 1; fe_cnt0 = fe_cnt;
        
        rx = 0; #(BIT_T*0.30); rx = 1; idle_bits(3);               // glitch
        if (rx_busy !== 1'b0) fail("rx_busy stuck after start glitch");
        if (rx_frame_err !== 0 || fe_cnt != fe_cnt0) fail("glitch must not flag frame error");
        
        rx_frame(8'h5A, 1'b0, BIT_T); idle_bits(3);                // bad stop bit
        if (rx_frame_err !== 1 || fe_cnt != fe_cnt0 + 1) fail("bad stop bit: expect exactly one frame_err");
        clr_pulse; repeat (2) @(negedge clk);
        if (rx_frame_err !== 0) fail("clr_flags did not clear rx_frame_err");
        
        rx_byte(8'hA7); idle_bits(2);                              // good frame after error
        if (rx_frame_err !== 0 || fe_cnt != fe_cnt0 + 1) fail("good frame flagged / frame_err repeated");
        
        rx = 0; #(20*BIT_T); idle_bits(3);                         // break
        if (fe_cnt != fe_cnt0 + 2) fail("break must give exactly one frame_err");
        if (rx_frame_err !== 1) fail("break did not set the flag");
        clr_pulse;
        rx_byte(8'h3E); idle_bits(2);
        fe_allow = 0;
        wait_all_done; sb_check;
        tend;

        tstart("U10 full duplex: concurrent independent streams");
        cons_mode = 1;
        fork
            begin for (ia = 0; ia < 40; ia = ia + 1) begin ra = $random(seedA); rx_byte(ra[7:0]); end end
            begin for (ib = 0; ib < 40; ib = ib + 1) begin rb = $random(seedB); tx_put_wait(rb[7:0]); end end
        join
        wait_all_done; sb_check;
        tend;

        tstart("U11 duplex alignment sweep (RX frame vs TX load)");
        cons_mode = 1;
        for (off = 0;    off <= 3300; off = off + 97) dup_trial(off);
        for (off = 1500; off <= 1545; off = off + 1)  dup_trial(off);   // around RX mid-stop (~9.5 bit = 1520 clk)
        sb_check;
        tend;

        tstart("U12 long random duplex with different consumers");
        for (k = 0; k < 3; k = k + 1) begin
            cons_mode = (k == 0) ? 1 : (k == 1) ? 2 : 3;
            fork
                begin for (ia = 0; ia < 60; ia = ia + 1) begin
                          ra = $random(seedA); rx_byte(ra[7:0]); if (ra[9:8] == 0) idle_clks(ra[23:16]); end end
                begin for (ib = 0; ib < 60; ib = ib + 1) begin
                          rb = $random(seedB); tx_put_wait(rb[7:0]); if (rb[9:8] == 0) repeat (rb[23:16]) @(negedge clk); end end
            join
            wait_all_done; sb_check;
        end
        tend;

        tstart("U13 reset in the middle of traffic");
        cons_mode = 0;
        for (i = 0; i < 3; i = i + 1) begin r = $random(SEED + 600 + i); rx_byte(r[7:0]); end   // 3 bytes sit in RX FIFO
        for (i = 0; i < 4; i = i + 1) begin r = $random(SEED + 700 + i); tx_put_wait(r[7:0]); end // TX busy + queued
        rx = 0; #(BIT_T); rx = 1; #(BIT_T); rx = 0; #(BIT_T); rx = 1; #(BIT_T*2.0);   // partial rx frame, line idles high
        repeat (50) @(negedge clk);
        mon_en = 0;
        @(negedge clk); rst = 1; tx_wr_en = 1; tx_wdata = 8'hEE;      // junk write during reset must be ignored
        repeat (3) @(negedge clk);
        if (tx !== 1 || tx_busy !== 0 || rx_busy !== 0 || rx_empty !== 1 || tx_empty_w !== 1 ||
            rx_full !== 0 || tx_full !== 0) fail("not idle/empty after reset");
        tx_wr_en = 0; rst = 0;
        repeat (BIT_CLKS*12) @(negedge clk);
        sb_flush; mon_en = 1;
        if (rx_overflow !== 0 || tx_overflow !== 0) fail("flags not cleared by reset");
        cons_mode = 1;
        rx_byte(8'h12); tx_put_wait(8'h34);                            // normal operation resumes
        wait_all_done; sb_check;
        tend;

        end else begin
        // ECHO MODE
        tstart("E0 user ports ignored in echo mode");
        for (i = 0; i < 3000; i = i + 1) begin
            @(negedge clk); r = $random(SEED + i);
            tx_wr_en = r[0]; rx_rd_en = r[1]; tx_wdata = r[15:8];
        end
        @(negedge clk); tx_wr_en = 0; rx_rd_en = 0;
        repeat (100) @(negedge clk);
        if (tx_empty_w !== 1 || rx_empty !== 1 || tx_busy !== 0) fail("user ports affected echo path");
        sb_check;
        tend;

        tstart("E1 single byte echo + latency");
        rx_byte(8'h5A); idle_bits(1);
        wait_all_done; sb_check;
        lat = last_tx_fall - rx_start_t;
        $display("   rx start -> tx start latency: %0.0f ns (%0.1f clk, ~9.5 bit + pipeline)", lat, lat/10.0);
        if (lat < 9.0*BIT_T || lat > 10.5*BIT_T) fail("echo latency outside 9.0..10.5 bit times");
        tend;

        tstart("E2 echo all 256 values back-to-back (exact baud)");
        for (i = 0; i < 256; i = i + 1) rx_byte(i[7:0]);
        idle_bits(2); wait_all_done; sb_check;
        if (rx_overflow !== 0) fail("unexpected rx_overflow at nominal baud");
        tend;

        tstart("E3 echo random data, random gaps");
        for (i = 0; i < 150; i = i + 1) begin
            r = $random(SEED + 900 + i); rx_byte(r[7:0]);
            r = $random(SEED + 950 + i); if (r[1:0] == 0) idle_clks(r[15:8]);
        end
        idle_bits(2); wait_all_done; sb_check;
        tend;

        tstart("E4 sender 3% fast: backlog -> TX full -> RX full -> drops");
        for (i = 0; i < N_DRIFT; i = i + 1) begin r = $random(SEED + 2000 + i); rx_byte_t(r[7:0], BIT_T*0.97); end
        idle_bits(2); wait_all_done;
        $display("   sent %0d, dropped at RX FIFO %0d, echoed %0d", N_DRIFT, n_drop - drop0, n_frames - fr0);
        if (n_drop == drop0)    fail("expected drops with a 3% fast sender (raise N_DRIFT?)");
        if (rx_overflow !== 1)  fail("rx_overflow should be set after drops");
        if (tx_overflow !== 0)  fail("tx_overflow must stay 0 (rx pop gated by tx_full)");
        if ((n_frames - fr0) != N_DRIFT - (n_drop - drop0)) fail("sent != echoed + dropped");
        sb_check;
        clr_pulse; repeat (2) @(negedge clk);
        if (rx_overflow !== 0) fail("clr_flags did not clear rx_overflow");
        tend;

        tstart("E5 reset during echo traffic");
        for (i = 0; i < 4; i = i + 1) begin r = $random(SEED + 3000 + i); rx_byte(r[7:0]); end
        mon_en = 0;
        @(negedge clk); rst = 1;
        repeat (3) @(negedge clk);
        if (tx !== 1 || tx_busy !== 0 || rx_busy !== 0 || rx_empty !== 1 || tx_empty_w !== 1) fail("not idle/empty after reset");
        rst = 0;
        repeat (BIT_CLKS*12) @(negedge clk);
        sb_flush; mon_en = 1;
        rx_byte(8'hC4); idle_bits(1);
        wait_all_done; sb_check;
        tend;
        end

        // summary
        sb_check;
        $display("---- coverage ----");
        cov("RX FIFO full cycles",        cv_rx_full,    1);
        cov("TX FIFO full cycles",        cv_tx_full,    1);
        cov("RX byte dropped",            cv_rx_drop,    1);
        cov("TX write dropped",           cv_tx_drop,    !ECHO);
        cov("RX busy && TX busy",         cv_both_busy,  1);
        cov("rx_valid same cycle as pop", cv_valid_pop,  !ECHO);
        $display("frames checked=%0d  tx accepted=%0d  rx dropped=%0d", n_frames, n_tx_acc, n_drop);
        $display("=====================================");
        if (err == 0) $display("ALL TESTS PASSED (ECHO=%0d)", ECHO);
        else          $display("TESTS FAILED: %0d errors (ECHO=%0d)", err, ECHO);
        $finish;
    end
    
        
        always @(posedge clk) if (!rst && dut.rx_frame_err_pulse === 1'b1) begin
            fe_cnt = fe_cnt + 1;
            if (chk_en && !fe_allow)         fail("frame_err on good traffic");
            if (dut.rx_valid === 1'b1)       fail("frame_err together with rx_valid");
        end
    
    initial begin #500_000_000; $display("TIMEOUT"); $finish; end
endmodule