`timescale 1ns / 1ps

module uart_fifo_top #(
    parameter CLK_FREQ   = 100_000_000,
    parameter BAUD_RATE  = 115200,
    parameter DATA_WIDTH = 8,
    parameter ECHO_EN = 0, 
    parameter FIFO_DEPTH = 8          // must be a power of 2
) (
    input  wire                  clk,
    input  wire                  rst,

    // Serial pins
    input  wire                  rx,
    output wire                  tx,

    // User side: transmit (write into TX FIFO)
    input  wire [DATA_WIDTH-1:0] tx_wdata,
    input  wire                  tx_wr_en,
    output wire                  tx_full,
    output wire                  tx_overflow,

    // User side: receive (read from RX FIFO)
    output wire [DATA_WIDTH-1:0] rx_rdata,
    input  wire                  rx_rd_en,
    output wire                  rx_empty,
    output wire                  rx_full,
    output wire                  rx_overflow,
    output wire                 rx_frame_err,

    // Sticky-flag clear
    input  wire                  clr_flags,

    // Status
    output wire                  tx_busy,
    output wire                  rx_busy
);

    // ---------------- internal signals ----------------
    wire [DATA_WIDTH-1:0] rx_data;       // uart_rx -> RX FIFO din
    wire                  rx_valid;      // uart_rx -> RX FIFO w_en

    wire [DATA_WIDTH-1:0] tx_fifo_dout;  // TX FIFO -> uart_tx data_in
    wire                  tx_empty;
    wire                  tx_pop;        // single pop/start signal
    wire  rd_en_int ; wire wr_en_int ; wire [DATA_WIDTH-1:0] wdata_int;
    wire rx_frame_err_pulse;
    reg  frame_err_sticky;
    // TODO 1: parameter sanity check (power-of-2 FIFO_DEPTH).
    //         Use an initial block with $error, or a generate-if.
    initial if (FIFO_DEPTH < 2 || (FIFO_DEPTH & (FIFO_DEPTH-1)) != 0) begin
        $display("FATAL: FIFO_DEPTH must be a power of 2 and >= 2"); $finish;
    end
    // TODO 2: instantiate uart_rx (pass CLK_FREQ, BAUD_RATE, DATA_WIDTH).
    //         Connect data_out -> rx_data, data_valid -> rx_valid.
    uart_rx #(
    .CLK_FREQ(CLK_FREQ)  ,
    .BAUD_RATE(BAUD_RATE) ,
    .DATA_WIDTH(DATA_WIDTH) 
    )    receiver (
    .clk(clk),
    .rst(rst),

    .rx(rx),

    .data_out(rx_data),
    .data_valid(rx_valid),
    .busy(rx_busy),
    .frame_err(rx_frame_err_pulse)
);
    // TODO 3: instantiate RX FIFO.
    //         w_en = rx_valid, din = rx_data, r_en = rx_rd_en.
    //         Expose full (unused or flag), empty -> rx_empty,
    //         dout -> rx_rdata, overflow -> rx_overflow, clr_flag -> clr_flags.
    //         Question: rx_rd_en when empty - what does your FIFO do?
    fifo #(
    .DATA_WIDTH(DATA_WIDTH),
    .DEPTH(FIFO_DEPTH)
    ) rx_fifo
(
    .din(rx_data),
    .clk(clk),
    .rst(rst),
    .w_en(rx_valid) ,
    .r_en(rd_en_int),
    .clr_flag(clr_flags),
    .full(rx_full) ,
    .empty(rx_empty),
    .dout(rx_rdata),
    .overflow(rx_overflow)
    );

    // TODO 4: define tx_pop = !tx_busy && !tx_empty;
    assign tx_pop = !tx_busy && !tx_empty;
    // TODO 5: instantiate TX FIFO.
    //         w_en = tx_wr_en, din = tx_wdata, r_en = tx_pop,
    //         full -> tx_full, empty -> tx_empty, dout -> tx_fifo_dout,
    //         overflow -> tx_overflow, clr_flag -> clr_flags.
    fifo #(
    .DATA_WIDTH(DATA_WIDTH),
    .DEPTH(FIFO_DEPTH)
    ) tx_fifo
(
    .din(wdata_int),
    .clk(clk),
    .rst(rst),
    .w_en(wr_en_int) ,
    .r_en(tx_pop),
    .clr_flag(clr_flags),
    .full(tx_full) ,
    .empty(tx_empty),
    .dout(tx_fifo_dout),
    .overflow(tx_overflow)
    );    


    // TODO 6: instantiate uart_tx.
    //         start = tx_pop, data_in = tx_fifo_dout, busy -> tx_busy.
    uart_tx #(
        .CLK_FREQ(CLK_FREQ),
        .BAUD_RATE(BAUD_RATE), 
        .DATA_WIDTH(DATA_WIDTH)
        ) transmitter (
        .clk(clk), 
        .rst(rst), 
        .data_in(tx_fifo_dout), 
        .start(tx_pop), 
        .tx(tx), 
        .busy(tx_busy)
        );


    // TODO 7: decide and document the reset strategy
    //         (single synchronous rst for everything? what if rst is a button?).

    // TODO 8 (optional): an echo-mode parameter or wrapper that connects
    //         rx_rd_en/rx_rdata to tx_wr_en/tx_wdata. Consider whether
    //         rx_rd_en should be !rx_empty && !tx_full, and why.
    
    assign rd_en_int = ECHO_EN ? (!rx_empty && !tx_full) : rx_rd_en;
    assign                 wr_en_int = ECHO_EN ? rd_en_int               : tx_wr_en;
    assign  wdata_int = ECHO_EN ? rx_rdata                : tx_wdata;
    
    
    always @(posedge clk) begin
        if (rst)                     frame_err_sticky <= 1'b0;
        else if (rx_frame_err_pulse) frame_err_sticky <= 1'b1;   // set wins
        else if (clr_flags)          frame_err_sticky <= 1'b0;
    end
assign rx_frame_err = frame_err_sticky;
endmodule