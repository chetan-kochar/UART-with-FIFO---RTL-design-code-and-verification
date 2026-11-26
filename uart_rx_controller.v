`timescale 1ns / 1ps

module uart_rx_controller (
    input  wire clk,
    input  wire rst,

    input  wire rx,
    input  wire rx_tick,

    input  wire last_bit,

    output reg  shift_en,
    output reg  clear_count,
    output reg  data_valid,

    output reg  timer_enable,
    output reg  timer_restart,

    output reg  busy,
    output reg  frame_err
);

localparam IDLE  = 2'b00,
           START = 2'b01,
           DATA  = 2'b10,
           STOP  = 2'b11;

reg [1:0] curr, next;
reg [3:0] rx_tick_counter;
reg rx_d;
wire start_edge;
always @(posedge clk) begin
    if(rst)
        curr <= IDLE;
    else
        curr <= next;
end

always @(*) begin
    next = curr;

    case(curr)
        IDLE: begin
            if(start_edge) next = START;
        end

        START: begin
            if(rx_tick && rx_tick_counter == 7) begin
                if(rx == 0) next = DATA;
                else next = IDLE;
            end
        end

        DATA: begin
            if(rx_tick && rx_tick_counter == 15 && last_bit) next = STOP;
        end

        STOP: begin
            if(rx_tick && rx_tick_counter == 15) next = IDLE;
        end

        default: next = IDLE;

    endcase
end

always @(posedge clk) begin
    if(rst || timer_restart)
        rx_tick_counter <= 0;

    else if(rx_tick) begin
        if((curr == START && rx_tick_counter == 7) ||
           ((curr == DATA || curr == STOP) && rx_tick_counter == 15))
            rx_tick_counter <= 0;
        else
            rx_tick_counter <= rx_tick_counter + 1'b1;
    end
end

always @(*) begin
    shift_en = 0;
    clear_count = 0;
    data_valid = 0;
    timer_enable = 0;
    timer_restart = 0;
    busy = 0;
    frame_err = 0;
    case(curr)

        IDLE: begin
            timer_restart = start_edge;
        end

        START: begin
            busy = 1;
            timer_enable = 1;

            if(rx_tick && rx_tick_counter == 7 && rx == 0)
                clear_count = 1;
        end

        DATA: begin
            busy = 1;
            timer_enable = 1;

            if(rx_tick && rx_tick_counter == 15)
                shift_en = 1;
        end

        STOP: begin
            busy = 1;
            timer_enable = 1;

            if(rx_tick && rx_tick_counter == 15 && rx == 1)
                data_valid = 1;
                
            if (rx_tick && rx_tick_counter == 15 && rx == 0)
                frame_err = 1;
        end

        default: begin
            timer_restart = start_edge;
        end

    endcase
end
always @(posedge clk) begin
    if (rst) rx_d <= 1'b1;
    else     rx_d <= rx;
end
assign start_edge = rx_d & ~rx;
endmodule