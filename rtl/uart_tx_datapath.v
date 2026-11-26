`timescale 1ns / 1ps

module uart_tx_datapath #(parameter D_WIDTH = 8)(
    input  wire       clk,
    input  wire       rst,

    input  wire [D_WIDTH-1:0] data_in,

    input  wire       load_data,
    input  wire       shift_en,

    output wire       serial_bit,
    output wire       last_bit
);
    localparam data_bit_count = $clog2(D_WIDTH);
    reg [D_WIDTH-1:0] shift_reg;
    reg [data_bit_count-1:0] bit_count;

    always @ (posedge clk) begin
        if(rst) begin shift_reg<=0;  bit_count <= 0; end
        else if(load_data) begin shift_reg <= data_in; bit_count <= 0; end
        else if(shift_en) begin shift_reg <= shift_reg >> 1;  bit_count<= bit_count+1; end
    end

    assign serial_bit = shift_reg[0];
    assign last_bit = (bit_count==D_WIDTH-1);

endmodule