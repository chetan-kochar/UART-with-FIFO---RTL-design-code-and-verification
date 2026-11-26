
`timescale 1ns / 1ps

module tb_baud_tick_gen;

    parameter CLK_FREQ  = 100_000_000;
    parameter BAUD_RATE = 115200;

    localparam TX_BPS =
        ((CLK_FREQ + (BAUD_RATE / 2)) / BAUD_RATE) - 1;

    localparam RX_BPS =
        ((CLK_FREQ + ((BAUD_RATE * 16) / 2)) /
         (BAUD_RATE * 16)) - 1;

    reg clk;
    reg rst;
    reg tx_enable;
    reg rx_enable;
    reg tx_restart;
    reg rx_restart;

    wire tx_tick;
    wire rx_tick;

    integer tx_ref_count;
    integer rx_ref_count;
    integer tx_tick_count;
    integer rx_tick_count;
    integer errors;
    integer i;

    // DUT
    baud_tick_gen #(
        .CLK_FREQ(CLK_FREQ),
        .BAUD_RATE(BAUD_RATE)
    ) dut (
        .clk(clk),
        .rst(rst),
        .tx_enable(tx_enable),
        .rx_enable(rx_enable),
        .tx_restart(tx_restart),
        .rx_restart(rx_restart),
        .tx_tick(tx_tick),
        .rx_tick(rx_tick)
    );

    // 100 MHz clock: 10 ns period
    initial begin
        clk = 1'b0;
        forever #5 clk = ~clk;
    end

    // Applying inputs on negedge, checking before the next posedge,
    // then update the reference model after the DUT updates
    task run_cycle;
        input rst_i;
        input tx_en_i;
        input rx_en_i;
        input tx_rst_i;
        input rx_rst_i;

        reg expected_tx_tick;
        reg expected_rx_tick;

        begin
            @(negedge clk);

            rst        = rst_i;
            tx_enable  = tx_en_i;
            rx_enable  = rx_en_i;
            tx_restart = tx_rst_i;
            rx_restart = rx_rst_i;
            #1;

            expected_tx_tick =
    (tx_ref_count == TX_BPS) &&
    tx_enable && !rst && !tx_restart;

expected_rx_tick =
    (rx_ref_count == RX_BPS) &&
    rx_enable && !rst && !rx_restart;

            if (tx_tick !== expected_tx_tick) begin
                $display(
                    "ERROR: TX tick mismatch at time %0t",
                    $time
                );
                $display(
                    "  ref_count=%0d expected=%b actual=%b",
                    tx_ref_count, expected_tx_tick, tx_tick
                );
                errors = errors + 1;
            end

            if (rx_tick !== expected_rx_tick) begin
                $display(
                    "ERROR: RX tick mismatch at time %0t",
                    $time
                );
                $display(
                    "  ref_count=%0d expected=%b actual=%b",
                    rx_ref_count, expected_rx_tick, rx_tick
                );
                errors = errors + 1;
            end

            if (tx_tick === 1'b1)
                tx_tick_count = tx_tick_count + 1;

            if (rx_tick === 1'b1)
                rx_tick_count = rx_tick_count + 1;

            // DUT counters update on this posedge
            @(posedge clk);
            #1;

            // Update the independent reference counters
            if (rst || tx_restart)
                tx_ref_count = 0;
            else if (tx_enable) begin
                if (tx_ref_count == TX_BPS)
                    tx_ref_count = 0;
                else
                    tx_ref_count = tx_ref_count + 1;
            end
            else
                tx_ref_count = 0;

            if (rst || rx_restart)
                rx_ref_count = 0;
            else if (rx_enable) begin
                if (rx_ref_count == RX_BPS)
                    rx_ref_count = 0;
                else
                    rx_ref_count = rx_ref_count + 1;
            end
            else
                rx_ref_count = 0;
        end
    endtask

    initial begin
        rst        = 1'b1;
        tx_enable  = 1'b0;
        rx_enable  = 1'b0;
        tx_restart = 1'b0;
        rx_restart = 1'b0;

        tx_ref_count = 0;
        rx_ref_count = 0;
        tx_tick_count = 0;
        rx_tick_count = 0;
        errors = 0;

        repeat (2) @(posedge clk);
        #1;

        tx_ref_count = 0;
        rx_ref_count = 0;

        // Test 1: Normal periodic operation
        for (i = 0; i < 1800; i = i + 1)
            run_cycle(0, 1, 1, 0, 0);

        // Test 2: Disable both counters
        for (i = 0; i < 3; i = i + 1)
            run_cycle(0, 0, 0, 0, 0);

        // Test 3: Restart TX independently
        for (i = 0; i < 100; i = i + 1)
            run_cycle(0, 1, 1, 0, 0);

        run_cycle(0, 1, 1, 1, 0);

        // Test 4: Restart RX independently
        for (i = 0; i < 100; i = i + 1)
            run_cycle(0, 1, 1, 0, 0);

        run_cycle(0, 1, 1, 0, 1);

        // Test 5: Verify periodic operation after restarts
        for (i = 0; i < 1800; i = i + 1)
            run_cycle(0, 1, 1, 0, 0);

        // Test 6: Reset while the counters are active
        run_cycle(1, 1, 1, 0, 0);

        // Test 7: Verify operation after reset
        for (i = 0; i < 900; i = i + 1)
            run_cycle(0, 1, 1, 0, 0);

        run_cycle(0, 0, 0, 0, 0);

        $display("");
        $display("TX terminal count = %0d", TX_BPS);
        $display("RX terminal count = %0d", RX_BPS);
        $display("TX ticks observed = %0d", tx_tick_count);
        $display("RX ticks observed = %0d", rx_tick_count);

        if (errors == 0)
            $display("PASS: All baud tick checks passed.");
        else
            $display("FAIL: %0d errors detected.", errors);

        $finish;
    end

endmodule
