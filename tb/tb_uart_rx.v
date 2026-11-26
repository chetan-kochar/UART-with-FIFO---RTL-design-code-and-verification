`timescale 1ns/1ps
module tb_uart_rx;
    localparam CLK_FREQ = 100_000_000;
    localparam BAUD     = 625_000;
    localparam W        = 8;
    localparam real BIT_T = 1600.0;      // 1e9/BAUD

    reg clk = 0, rst = 1, rx = 1;
    wire [W-1:0] data_out;
    wire data_valid, busy ,frame_err;

    uart_rx #(.CLK_FREQ(CLK_FREQ), .BAUD_RATE(BAUD), .DATA_WIDTH(W)) dut (
        .clk(clk), .rst(rst), .rx(rx),
        .data_out(data_out), .data_valid(data_valid), .busy(busy) , .frame_err(frame_err));

    always #5 clk = ~clk;

    //  scoreboard 
    reg [W-1:0] exp_q [0:1023];
    integer wr_i = 0, rd_i = 0;
    integer err = 0, rx_cnt = 0;
    integer tol_ok = 0, tol_bad = 0;
    reg tol_mode = 0, prev_valid = 0;
    
    
    integer fe_cnt = 0, exp_fe = 0;
    reg prev_fe = 0;
    
    always @(posedge clk) begin
        prev_fe <= frame_err;
        if (!rst && frame_err === 1'b1) begin
            fe_cnt = fe_cnt + 1;
            if (!tol_mode) begin
                if (prev_fe) begin err = err + 1; $display("[%0t] ERR: frame_err wider than 1 cycle", $time); end
                if (data_valid === 1'b1) begin err = err + 1; $display("[%0t] ERR: frame_err and data_valid together", $time); end
            end
        end
    end
    
    // Samples data_out IN THE SAME CYCLE data_valid is high 
    always @(posedge clk) begin
        prev_valid <= data_valid;
        if (!rst && data_valid === 1'b1) begin
            rx_cnt = rx_cnt + 1;
            if (tol_mode) begin
                if (rd_i != wr_i && data_out === exp_q[rd_i % 1024]) tol_ok = tol_ok + 1;
                else tol_bad = tol_bad + 1;
                if (rd_i != wr_i) rd_i = rd_i + 1;
            end else begin
                if (prev_valid) begin
                    err = err + 1; $display("[%0t] ERR: data_valid wider than 1 cycle", $time);
                end
                if (rd_i == wr_i) begin
                    err = err + 1; $display("[%0t] ERR: spurious data_valid (0x%02h)", $time, data_out);
                end else begin
                    if (data_out !== exp_q[rd_i % 1024]) begin
                        err = err + 1;
                        $display("[%0t] ERR: got 0x%02h expected 0x%02h", $time, data_out, exp_q[rd_i % 1024]);
                    end
                    rd_i = rd_i + 1;
                end
            end
        end
    end

    //  stimulus helpers 
    task send_frame;                       // start + W data (LSB first) + stop_v, no expectation pushed
        input [W-1:0] d; input stop_v; input real t;
        integer i;
        begin
            rx = 1'b0; #(t);
            for (i = 0; i < W; i = i + 1) begin rx = d[i]; #(t); end
            rx = stop_v; #(t);
        end
    endtask

    task send_byte_t;                      // good frame: push expectation, then send
        input [W-1:0] d; input real t;
        begin
            exp_q[wr_i % 1024] = d; wr_i = wr_i + 1;
            send_frame(d, 1'b1, t);
        end
    endtask

    task send_byte; input [W-1:0] d; begin send_byte_t(d, BIT_T); end endtask
    task idle_bits; input real n;    begin rx = 1'b1; #(n * BIT_T); end endtask
    task idle_clks; input integer n; begin rx = 1'b1; #(n * 10.0);  end endtask
    task align;     begin @(negedge clk); #1.3; end endtask   // keep edges away from posedge

    integer err_at_start;
    reg [8*40-1:0] tname;
    integer fe0, ef0;
    task test_begin; input [8*40-1:0] n; begin
        tname = n; err_at_start = err; fe0 = fe_cnt; ef0 = exp_fe;
        $display("[%0t] BEGIN %0s", $time, n); end endtask
    task test_end; begin
        if ((fe_cnt - fe0) != (exp_fe - ef0)) begin
            err = err + 1;
            $display("ERR: frame_err pulses = %0d, expected %0d", fe_cnt - fe0, exp_fe - ef0);
        end
        if (err == err_at_start) $display("      PASS: %0s", tname);
        else $display("      FAIL: %0s (%0d errors)", tname, err - err_at_start);
    end endtask
    
    //  tests 
    integer i, k, r, n, seed;
    reg [W-1:0] d;
    real t;

    initial begin
        seed = 32'hC0FFEE;
        rst = 1; rx = 1;
        repeat (5) @(negedge clk);
        rst = 0;
        repeat (5) align;
        align;

        // T0: reset / idle state
        test_begin("T0 reset+idle state");
        if (data_valid !== 1'b0 || busy !== 1'b0) begin err = err + 1; $display("ERR: bad state after reset"); end
        idle_bits(3);
        if (busy !== 1'b0 || rx_cnt != 0) begin err = err + 1; $display("ERR: activity on idle line"); end
        test_end;

        // T1: corner-case bytes
        test_begin("T1 corner bytes");
        send_byte(8'h00); idle_bits(1);  send_byte(8'hFF); idle_bits(1);
        send_byte(8'h55); idle_bits(1);  send_byte(8'hAA); idle_bits(1);
        send_byte(8'h01); idle_bits(1);  send_byte(8'h80); idle_bits(1);   // LSB-first / bit-order check
        send_byte(8'h7F); idle_bits(1);  send_byte(8'hFE); idle_bits(2);
        test_end;

        // T2: all 256 values
        test_begin("T2 all 256 values");
        for (i = 0; i < 256; i = i + 1) begin send_byte(i[7:0]); idle_bits(1); end
        idle_bits(2);
        test_end;

        // T3: back-to-back frames, zero idle (stop bit directly followed by next start)
        test_begin("T3 back-to-back x100");
        for (i = 0; i < 100; i = i + 1) begin r = $random(seed); send_byte(r[7:0]); end
        idle_bits(2);
        test_end;

        // T4: random idle gaps, 0..255 clocks (random phase vs. RX tick generator)
        test_begin("T4 random gaps x100");
        for (i = 0; i < 100; i = i + 1) begin
            r = $random(seed); send_byte(r[7:0]);
            r = $random(seed); idle_clks(r[7:0]);
        end
        idle_bits(2);
        test_end;

        // T5: false start / glitch rejection
        test_begin("T5 start-bit glitches");
        rx = 0; #10;               rx = 1; idle_bits(2);   // 1-clock glitch
        rx = 0; #(BIT_T*0.25);     rx = 1; idle_bits(2);   // quarter bit
        rx = 0; #(BIT_T*0.40);     rx = 1; idle_bits(2);   // just under half bit
        if (busy !== 1'b0) begin err = err + 1; $display("ERR: busy stuck after glitch"); end
        send_byte(8'hC3); idle_bits(2);                    // still receives properly afterwards
        test_end;

        // T6: framing error (stop bit = 0). Expecting NO data_valid, then recovery.
        test_begin("T6 framing error + recovery");
        exp_fe = exp_fe + 1; send_frame(8'h5A, 1'b0, BIT_T); idle_bits(3);
        exp_fe = exp_fe + 1; send_frame(8'h00, 1'b0, BIT_T); idle_bits(3);
        send_byte(8'hA7); idle_bits(2);          // still received correctly afterwards
        test_end;

        // T7: break condition (line held low 20 bit times)
        test_begin("T7 break condition");
        exp_fe = exp_fe + 1;                     // exactly ONE, not one per bit time
        rx = 0; #(20 * BIT_T); idle_bits(3);
        send_byte(8'h3E); idle_bits(2);
        test_end;

        // T8: reset in the middle of a frame
        test_begin("T8 reset mid-frame");
        rx = 0; #(BIT_T); rx = 1; #(BIT_T); rx = 0; #(BIT_T); rx = 1; #(BIT_T); rx = 1; #(BIT_T*0.5);
        rx = 1;
        @(negedge clk); rst = 1;
        repeat (3) @(negedge clk);
        if (busy !== 1'b0 || data_valid !== 1'b0) begin err = err + 1; $display("ERR: not idle in reset"); end
        rst = 0; align;
        idle_bits(3);
        send_byte(8'hD2); idle_bits(2);
        test_end;

        // T9: busy window. Must be 1 mid-frame, and 0 by the end of the stop bit
        test_begin("T9 busy window");
        fork
            send_byte(8'h96);
            begin
                #(BIT_T*5.0);  if (busy !== 1'b1) begin err = err + 1; $display("ERR: busy low mid-frame"); end
                #(BIT_T*5.0);  if (busy !== 1'b0) begin err = err + 1; $display("ERR: busy high after frame"); end
            end
        join
        idle_bits(2);
        test_end;

        // T10: baud-rate mismatch sweep (informational: finds the tolerance limit)
        $display("--- baud mismatch sweep: sender period vs. nominal ---");
        tol_mode = 1;
        for (k = -8; k <= 8; k = k + 1) begin
            t = BIT_T * (100.0 + k) / 100.0;
            tol_ok = 0; tol_bad = 0;
            send_byte_t(8'h80, t); idle_bits(2);
            send_byte_t(8'h7F, t); idle_bits(2);
            send_byte_t(8'h01, t); idle_bits(2);
            send_byte_t(8'hFE, t); idle_bits(2);
            send_byte_t(8'hAA, t); idle_bits(2);
            send_byte_t(8'h55, t); idle_bits(4);
            rd_i = wr_i;                                   // flush leftovers of failed frames
            $display("  %0d%% : %0d/6 good, %0d bad", k, tol_ok, tol_bad);
        end
        idle_bits(15); rd_i = wr_i; tol_mode = 0;

        // final
        if (rd_i != wr_i) begin err = err + 1; $display("ERR: %0d expected bytes never received", wr_i - rd_i); end
        $display("**************************************");
        if (err == 0) $display("ALL TESTS PASSED");
        else          $display("TESTS FAILED: %0d errors", err);
        $finish;
    end

    initial begin #100_000_000; $display("TIMEOUT"); $finish; end
endmodule