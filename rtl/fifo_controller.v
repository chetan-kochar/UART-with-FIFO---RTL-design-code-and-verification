`timescale 1ns / 1ps
module fifo_controller #(
    parameter DEPTH = 8
    )
(
    input wire clk, rst,
    input wire w_en , r_en,
    input wire clr_flag,
    output wire full , empty,
    output wire wr_en,
    output wire rd_en,
    output wire [$clog2(DEPTH)-1:0] w_addr,
    output wire [$clog2(DEPTH)-1:0] r_addr,
    output reg overflow
    );

    localparam PTR_WIDTH = $clog2(DEPTH) + 1;

    reg [PTR_WIDTH-1 : 0] w_ptr;
    reg [PTR_WIDTH-1 : 0] r_ptr;
    
    assign empty = (w_ptr == r_ptr);
    assign full = ((w_ptr[PTR_WIDTH-2:0] == r_ptr[PTR_WIDTH-2:0]) && (w_ptr[PTR_WIDTH-1]!=r_ptr[PTR_WIDTH-1]) );

    assign wr_en = w_en && !full ;
    assign rd_en = r_en && !empty ;
    assign w_addr = w_ptr[PTR_WIDTH-2:0];
    assign r_addr = r_ptr[PTR_WIDTH-2:0];

    always @(posedge clk) begin
        if(rst) begin
            w_ptr <= 0;
        end
        else if(wr_en) begin
            w_ptr <= w_ptr + 1;
        end
    end

    always @(posedge clk) begin
        if(rst)
            r_ptr <= 0;
        else if(rd_en) begin
          r_ptr <= r_ptr + 1;
        end
    end

    always @ (posedge clk) begin
     if (rst || clr_flag) overflow <= 1'b0; 
     else if (w_en && full) overflow <= 1'b1;
    end
endmodule