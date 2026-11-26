
// Datapath and controller architecture
`timescale 1ns / 1ps

module fifo #(
    parameter DATA_WIDTH = 8,
    parameter DEPTH = 8
    )
(
    input wire [DATA_WIDTH-1:0] din,
    input wire clk, rst,
    input wire w_en , r_en,
    input wire clr_flag,
    output wire full , empty,
    output wire [DATA_WIDTH-1:0] dout,
    output wire overflow
    );

    wire wr_en , rd_en;
    wire [$clog2(DEPTH)-1:0] w_addr;
    wire [$clog2(DEPTH)-1:0] r_addr;

    fifo_controller #(
        .DEPTH(DEPTH)
    ) ctrl (
        .clk(clk),
        .rst(rst),
        .w_en(w_en),
        .r_en(r_en),
        .full(full),
        .empty(empty),
        .wr_en(wr_en),
        .rd_en(rd_en),
        .w_addr(w_addr),
        .r_addr(r_addr),
        .clr_flag(clr_flag),
        .overflow(overflow)
    );

    fifo_datapath #(
        .DATA_WIDTH(DATA_WIDTH),
        .DEPTH(DEPTH)
    ) dp (
        .din(din),
        .clk(clk),
        .rst(rst),
        .wr_en(wr_en),
        .rd_en(rd_en),
        .w_addr(w_addr),
        .r_addr(r_addr),
        .dout(dout)
    );

endmodule