
`timescale 1ns / 1ps

module uart_rx #(
    parameter CLK_FREQ  = 100_000_000,
    parameter BAUD_RATE = 115200,
    parameter DATA_WIDTH = 8
) (
    input  wire clk,
    input  wire rst,

    input  wire rx,

    output wire [DATA_WIDTH-1:0] data_out,
    output wire data_valid,
    output wire busy,
    output wire frame_err
);

wire int_rx, shift_en, clear_count, last_bit;
wire rx_tick, timer_enable, timer_restart;
wire frame_ok;    
wire frame_err_c;
reg  frame_err_r;            
reg  data_valid_r;
reg ff0, ff1;

always @(posedge clk) begin
    if (rst) begin data_valid_r <= 1'b0; frame_err_r <= 1'b0; end
    else     begin data_valid_r <= frame_ok; frame_err_r <= frame_err_c; end
end
assign frame_err = frame_err_r;
assign data_valid = data_valid_r;


always @(posedge clk) begin
    if(rst) begin
        ff0 <= 1'b1;
        ff1 <= 1'b1;
    end
    else begin
        ff0 <= rx;
        ff1 <= ff0;
    end
end

assign int_rx = ff1;

uart_rx_datapath #(
    .D_WIDTH(DATA_WIDTH)
) rx_dp (
    .clk(clk),
    .rst(rst),

    .rx(int_rx),
    .shift_en(shift_en),
    .clear_count(clear_count),
    .data_valid(frame_ok),

    .last_bit(last_bit),
    .data_out(data_out)
);

uart_rx_controller rx_cnt (
    .clk(clk),
    .rst(rst),
    .frame_err(frame_err_c),
    .rx(int_rx),
    .rx_tick(rx_tick),

    .last_bit(last_bit),

    .shift_en(shift_en),
    .clear_count(clear_count),
    .data_valid(frame_ok),

    .timer_enable(timer_enable),
    .timer_restart(timer_restart),

    .busy(busy)
);

baud_tick_gen #(
    .CLK_FREQ(CLK_FREQ),
    .BAUD_RATE(BAUD_RATE),
    .OVERSAMPLING_FACTOR(16)
) btg2 (
    .clk(clk),
    .rst(rst),
    .enable(timer_enable),
    .restart(timer_restart),
    .tick(rx_tick)
);

endmodule
