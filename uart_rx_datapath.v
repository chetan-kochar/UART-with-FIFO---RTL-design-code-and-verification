`timescale 1ns / 1ps

module uart_rx_datapath #(
    parameter D_WIDTH = 8
) (
    input  wire clk,
    input  wire rst,

    input  wire rx,
    input  wire shift_en,
    input  wire clear_count,
    input  wire data_valid,

    output wire last_bit,
    output reg [D_WIDTH-1:0] data_out
);

localparam COUNT_WIDTH = $clog2(D_WIDTH+1);

reg [D_WIDTH-1:0] shift_reg;
reg [COUNT_WIDTH-1:0] bit_counter;

always @(posedge clk) begin
    if(rst) begin
        shift_reg <= 0;
        bit_counter <= 0;
        data_out <= 0;
    end
    else if(clear_count) begin
        shift_reg <= 0;
        bit_counter <= 0;
    end
    else if(shift_en) begin
        shift_reg <= {rx, shift_reg[D_WIDTH-1:1]};
        bit_counter <= bit_counter + 1'b1;
    end

    if(!rst && data_valid)
        data_out <= shift_reg;
end

assign last_bit = (bit_counter == D_WIDTH-1);

endmodule