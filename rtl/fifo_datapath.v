`timescale 1ns / 1ps
module fifo_datapath #(
    parameter DATA_WIDTH = 8,
    parameter DEPTH = 8
    )
(
    input wire [DATA_WIDTH-1:0] din,
    input wire clk, rst,
    input wire rd_en,
    input wire wr_en,
    input wire [$clog2(DEPTH)-1:0] w_addr,
    input wire [$clog2(DEPTH)-1:0] r_addr,
    output wire [DATA_WIDTH-1:0] dout
    );

    reg [DATA_WIDTH-1 : 0] fifo_mem [DEPTH-1 : 0];

    always @(posedge clk) begin
        if(wr_en) begin
            fifo_mem[w_addr] <= din;
        end
    end

    assign dout = (rd_en) ? fifo_mem[r_addr] : {DATA_WIDTH{1'b0}} ;

endmodule