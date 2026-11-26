`timescale 1ns / 1ps

module uart_tx_controller (
    input  wire clk,
    input  wire rst,

    input  wire start,
    input  wire baud_tick,

    input  wire serial_bit,
    input  wire last_bit,

    output reg  load_data,
    output reg  shift_en,
    output reg  timer_enable,
    output reg  timer_restart,

    output reg  tx,
    output reg  busy
);
    localparam IDLE  = 2'b00,
               START = 2'b01,
               DATA  = 2'b10,
               STOP  = 2'b11;

    reg [1:0] curr, next;
    reg tx_c; 
    always @(posedge clk) begin
        if (rst)
            curr <= IDLE;
        else
            curr <= next;
    end

    // Next-state logic
    always @(*) begin
        next = curr;

        case (curr)
            IDLE: begin
                if (start)
                    next = START;
            end

            START: begin
                if (baud_tick)
                    next = DATA;
            end

            DATA: begin
                if (baud_tick && last_bit)
                    next = STOP;
            end

            STOP: begin
                if (baud_tick)
                    next = IDLE;
            end

            default: next = IDLE;
        endcase
    end

    // Output and control logic
    always @(*) begin
    tx_c          = 1'b1;
    busy          = 1'b0;
    load_data     = 1'b0;
    shift_en      = 1'b0;
    timer_enable  = 1'b0;
    timer_restart = 1'b0;

    case (curr)
        IDLE: begin
            if (start) begin
                load_data     = 1'b1;
                timer_restart = 1'b1;
            end
        end
        START: begin
            tx_c = 1'b0; busy = 1'b1; timer_enable = 1'b1;
        end
        DATA: begin
            tx_c = serial_bit; busy = 1'b1; timer_enable = 1'b1;
            if (baud_tick && !last_bit) shift_en = 1'b1;
        end
        STOP: begin
            tx_c = 1'b1; busy = 1'b1; timer_enable = 1'b1;
        end
    endcase
end

always @(posedge clk) begin
    if (rst) tx <= 1'b1;
    else     tx <= tx_c;
end

endmodule