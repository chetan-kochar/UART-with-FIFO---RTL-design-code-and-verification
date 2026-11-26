`timescale 1ns / 1ps

module uart_tx #(
    parameter CLK_FREQ  = 100_000_000,
    parameter BAUD_RATE = 115200,
    parameter DATA_WIDTH = 8
)
(
    input wire clk,
    input wire rst,

    // Parallel data interface
    input wire [DATA_WIDTH-1:0] data_in,
    input wire start,

    // UART serial output
    output wire tx,

    // Status
    output wire busy
);

wire load_data , shift_en , last_bit , serial_bit , tx_tick , timer_enable , timer_restart;

baud_tick_gen #(
    .CLK_FREQ(CLK_FREQ),
    .BAUD_RATE(BAUD_RATE),
    .OVERSAMPLING_FACTOR(1)
)btg1 (
    .clk(clk),
    .rst(rst),
    .enable(timer_enable),
    .restart(timer_restart),
    .tick(tx_tick)
);

uart_tx_controller ctrl(
    .clk(clk),
    .rst(rst),

    .start(start),
    .baud_tick(tx_tick),

    .serial_bit(serial_bit),
    .last_bit(last_bit),

    .load_data(load_data),
    .shift_en(shift_en),
    .timer_enable(timer_enable),
    .timer_restart(timer_restart),

    .tx(tx),
    .busy(busy)
);


uart_tx_datapath #(.D_WIDTH(DATA_WIDTH))dp(
    .clk(clk),
    .rst(rst),

    .data_in(data_in),

    .load_data(load_data),
    .shift_en(shift_en),

    .serial_bit(serial_bit),
    .last_bit(last_bit)
);


endmodule