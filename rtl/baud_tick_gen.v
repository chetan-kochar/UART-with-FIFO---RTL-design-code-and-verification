`timescale 1ns / 1ps
module baud_tick_gen #(
    parameter CLK_FREQ  = 100_000_000,
    parameter BAUD_RATE = 115200,
    parameter OVERSAMPLING_FACTOR = 1
) (
    input  wire clk,
    input  wire rst,
    input  wire enable,
    input  wire restart,
    output wire tick
);
    localparam TICK_RATE = BAUD_RATE * OVERSAMPLING_FACTOR;
    localparam BPS = ((CLK_FREQ + (TICK_RATE / 2)) / TICK_RATE) - 1;
    
    reg [$clog2(BPS+1)-1:0] counter;

    assign tick = (counter == BPS) && enable && !rst && !restart;
    
    always @ (posedge clk) begin
        if(rst || restart)  counter <= 0;    
        else if(enable) begin
            if(counter == BPS)  counter <= 0;
            else counter <= counter + 1'b1;
        end
        else counter<=0; 
    end

endmodule

