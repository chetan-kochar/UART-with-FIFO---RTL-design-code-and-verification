`timescale 1ns/1ps
module tb_uart_tx;
    localparam CLK_FREQ = 100_000_000;
    localparam BAUD     = 625_000;
    localparam W        = 8;
    localparam BIT_CLKS = 160;
    localparam real BIT_T = 1600.0;

    reg clk = 0, rst = 1, start = 0;
    reg [W-1:0] data_in = 0;
    wire tx, busy;

    uart_tx #(.CLK_FREQ(CLK_FREQ), .BAUD_RATE(BAUD), .DATA_WIDTH(W)) dut (
        .clk(clk), .rst(rst), .data_in(data_in), .start(start), .tx(tx), .busy(busy));

    always #5 clk = ~clk;

    reg [W-1:0] exp_q [0:1023];
    integer wr_i = 0, rd_i = 0, err = 0, frames = 0;
    reg mon_en = 0;

    task mfail; input [8*44-1:0] msg; begin
        if (mon_en) begin err = err + 1; $display("[%0t] MON ERR: %0s", $time, msg); end
    end endtask

    // independent serial monitor
    reg [W-1:0] got;
    reg a, b;
    integer k;
    always @(negedge tx) if (mon_en) begin
        got = 0;
        for (k = 0; k < W + 2; k = k + 1) begin
            #(BIT_T*0.25); a = tx;
            #(BIT_T*0.50); b = tx;
            #(BIT_T*0.25);
            if (a !== b) mfail("tx unstable inside bit (glitch/bad width)");
            if (k == 0)       begin if (a !== 1'b0) mfail("start bit not 0"); end
            else if (k <= W)  got[k-1] = a;
            else              begin if (a !== 1'b1) mfail("stop bit not 1"); end
        end
        if (mon_en) begin
            frames = frames + 1;
            if (rd_i == wr_i) begin err = err + 1; $display("[%0t] ERR: unexpected frame 0x%02h", $time, got); end
            else begin
                if (got !== exp_q[rd_i % 1024]) begin
                    err = err + 1;
                    $display("[%0t] ERR: got 0x%02h expected 0x%02h", $time, got, exp_q[rd_i % 1024]);
                end
                rd_i = rd_i + 1;
            end
        end
    end

    // busy duration and idle-level checks
    integer busy_cnt = 0;
    always @(posedge clk) begin
        if (busy === 1'b1) busy_cnt = busy_cnt + 1;
        else if (busy_cnt != 0) begin
            if (mon_en && busy_cnt != 10*BIT_CLKS) begin
                err = err + 1; $display("[%0t] ERR: busy lasted %0d clks, expected %0d", $time, busy_cnt, 10*BIT_CLKS);
            end
            busy_cnt = 0;
        end
        if (mon_en && busy === 1'b0 && tx !== 1'b1) begin
            err = err + 1; $display("[%0t] ERR: tx low while busy=0", $time);
        end
    end

    // helpers (all drive on negedge)
    task wait_idle; begin while (busy !== 1'b0) @(negedge clk); end endtask

    task tx_send; input [W-1:0] d; begin
        wait_idle;
        exp_q[wr_i % 1024] = d; wr_i = wr_i + 1;
        data_in = d; start = 1'b1;
        @(negedge clk);
        start = 1'b0; data_in = ~d;       
    end endtask

    task drain; begin wait_idle; repeat (12*BIT_CLKS) @(negedge clk); end endtask

    integer err_at_start;
    reg [8*40-1:0] tname;
    task test_begin; input [8*40-1:0] n; begin
        tname = n; err_at_start = err; $display("[%0t] BEGIN %0s", $time, n); end endtask
    task test_end; begin
        if (err == err_at_start) $display("      PASS: %0s", tname);
        else $display("      FAIL: %0s (%0d errors)", tname, err - err_at_start);
    end endtask

    integer i, r, seed;

    initial begin
        seed = 32'hBEEF01;
        rst = 1; start = 0; data_in = 0;
        repeat (5) @(negedge clk);
        rst = 0;
        repeat (3) @(negedge clk);
        mon_en = 1;

        test_begin("T0 idle state after reset");
        repeat (50) begin
            @(negedge clk);
            if (tx !== 1'b1 || busy !== 1'b0) begin err = err + 1; $display("ERR: tx/busy wrong in idle"); end
        end
        test_end;

        test_begin("T1 corner bytes");
        tx_send(8'h00); tx_send(8'hFF); tx_send(8'h55); tx_send(8'hAA);
        tx_send(8'h01); tx_send(8'h80); tx_send(8'h7F); tx_send(8'hFE);
        drain;
        test_end;

        test_begin("T2 all 256 back-to-back");
        for (i = 0; i < 256; i = i + 1) tx_send(i[7:0]);
        drain;
        test_end;

        test_begin("T3 random gaps x100");
        for (i = 0; i < 100; i = i + 1) begin
            r = $random(seed); tx_send(r[7:0]);
            r = $random(seed); repeat (r[7:0]) @(negedge clk);
        end
        drain;
        test_end;

        test_begin("T4 start ignored while busy");
        tx_send(8'hA5);
        repeat (3*BIT_CLKS) @(negedge clk);
        data_in = 8'h3C; start = 1'b1; @(negedge clk); start = 1'b0; data_in = 0;
        drain;                              
        test_end;

        test_begin("T5 reset mid-frame");
        tx_send(8'hF0);
        repeat (4*BIT_CLKS + 80) @(negedge clk);
        mon_en = 0;
        rst = 1; @(negedge clk);
        if (tx !== 1'b1 || busy !== 1'b0) begin err = err + 1; $display("ERR: not idle in reset"); end
        @(negedge clk); rst = 0;
        repeat (12*BIT_CLKS) @(negedge clk);   
        rd_i = wr_i; mon_en = 1;
        @(negedge clk);
        tx_send(8'h96);                        
        drain;
        test_end;

        if (rd_i != wr_i) begin err = err + 1; $display("ERR: %0d frames never observed", wr_i - rd_i); end
        $display("*************************************");
        if (err == 0) $display("ALL TESTS PASSED (%0d frames checked)", frames);
        else          $display("TESTS FAILED: %0d errors", err);
        $finish;
    end

    initial begin #200_000_000; $display("TIMEOUT"); $finish; end
endmodule