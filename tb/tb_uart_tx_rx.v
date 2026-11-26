`timescale 1ns/1ps
module tb_uart_loopback;
    localparam CLK_FREQ = 100_000_000, BAUD = 625_000, W = 8;
    reg clk = 0, rst = 1, start = 0;
    reg [W-1:0] data_in = 0;
    wire line, tx_busy, rx_busy, rvalid;
    wire [W-1:0] rdata;wire frame_err;

    uart_tx #(.CLK_FREQ(CLK_FREQ), .BAUD_RATE(BAUD), .DATA_WIDTH(W)) u_tx (
        .clk(clk), .rst(rst), .data_in(data_in), .start(start), .tx(line), .busy(tx_busy));
    uart_rx #(.CLK_FREQ(CLK_FREQ), .BAUD_RATE(BAUD), .DATA_WIDTH(W)) u_rx (
        .clk(clk), .rst(rst), .rx(line), .data_out(rdata), .data_valid(rvalid), .busy(rx_busy),.frame_err(frame_err));

    always #5 clk = ~clk;

    reg [W-1:0] q [0:1023];
    integer wr_i = 0, rd_i = 0, err = 0, i, r, seed = 32'h1234;
    
    
    integer fe_cnt = 0;
    always @(posedge clk) if (!rst && frame_err === 1'b1) begin
        fe_cnt = fe_cnt + 1;
        err = err + 1;
        $display("[%0t] ERR: frame_err on a clean loopback", $time);
    end
    always @(posedge clk) if (!rst && frame_err === 1'b1 && rvalid === 1'b1) begin
        err = err + 1; $display("[%0t] ERR: frame_err and valid together", $time);
    end
    
    always @(posedge clk) if (!rst && rvalid) begin
        if (rd_i == wr_i) begin err = err + 1; $display("ERR: spurious byte 0x%02h", rdata); end
        else begin
            if (rdata !== q[rd_i % 1024]) begin
                err = err + 1; $display("[%0t] ERR: got 0x%02h exp 0x%02h", $time, rdata, q[rd_i % 1024]);
            end
            rd_i = rd_i + 1;
        end
    end

    initial begin
        repeat (5) @(negedge clk); rst = 0; repeat (3) @(negedge clk);
        for (i = 0; i < 300; i = i + 1) begin
            while (tx_busy !== 1'b0) @(negedge clk);
            r = $random(seed);
            q[wr_i % 1024] = r[7:0]; wr_i = wr_i + 1;
            data_in = r[7:0]; start = 1; @(negedge clk); start = 0;
            r = $random(seed);
            if (r[1:0] == 0) repeat (r[15:8]) @(negedge clk);   // 25%: random gap, else back-to-back
        end
        while (tx_busy !== 1'b0) @(negedge clk);
        repeat (3000) @(negedge clk);
        if (rd_i != wr_i) begin err = err + 1; $display("ERR: sent %0d, received %0d", wr_i, rd_i); end
        if (err == 0) $display("LOOPBACK PASSED (%0d bytes)", wr_i); else $display("LOOPBACK FAILED: %0d errors", err);
        if (fe_cnt != 0) begin err = err + 1; $display("ERR: %0d spurious frame_err", fe_cnt); end
        $finish;
    end
    initial begin #300_000_000; $display("TIMEOUT"); $finish; end
endmodule