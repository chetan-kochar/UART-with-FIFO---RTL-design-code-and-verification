# UART with FIFO Buffering

A parameterized, full-duplex UART implemented in Verilog, with separate
transmit and receive FIFOs. The project was developed and verified in
Vivado.

The UART moves data one bit at a time, while the logic connected to it
may produce or consume bytes much faster. The FIFOs sit between the
serial interface and user logic, buffering short bursts so that both
sides do not need to operate at exactly the same time.

## Features

-   Full-duplex UART with independent transmit and receive paths.
-   8N1 framing by default: one start bit, eight data bits (LSB first),
    one stop bit.
-   Parameterized clock frequency, baud rate, data width and FIFO depth.
-   16x oversampling and mid-bit sampling in the receiver.
-   Separate synchronous FIFOs for RX and TX.
-   Sticky FIFO overflow flags and receive framing-error reporting.
-   Optional internal echo mode.
-   Controller/datapath separation.
-   Self-checking Verilog testbenches with independent monitors and
    reference models.

## Architecture

``` text
                         RX PATH

 Serial RX
     |
     v
  +--------+       data_valid, data_out       +---------+
  | UART RX| --------------------------------> | RX FIFO |
  +--------+                                   +---------+
                                                    |
                                             rx_rdata / rx_rd_en
                                                    |
                                                    v
                                                User logic


                         TX PATH

                                                User logic
                                                    |
                                             tx_wdata / tx_wr_en
                                                    |
                                                    v
  +--------+       tx_fifo_dout, tx_pop       +---------+
  | UART TX| <-------------------------------- | TX FIFO |
  +--------+                                   +---------+
     |
     v
 Serial TX
```

The transmitter removes a byte from the TX FIFO only when it is idle and
the FIFO contains data:

``` verilog
tx_pop = !tx_busy && !tx_empty;
```

`tx_pop` drives both the FIFO read enable and UART TX `start`. This
works because the FIFO has a combinational read output: the front byte
is available in the same cycle that the read is accepted, so the
transmitter can capture it on that clock edge.

In echo mode, data is transferred from the RX FIFO to the TX FIFO. The
transfer is gated by `!tx_full`, allowing the RX FIFO to absorb
backpressure rather than silently dropping a byte at the TX side.

## Default configuration

  Parameter        Default Description
  -------------- --------- -----------------------------------------------
  `CLK_FREQ`       100 MHz System clock frequency
  `BAUD_RATE`       115200 Serial baud rate
  `DATA_WIDTH`           8 Number of data bits
  `FIFO_DEPTH`           8 Entries per FIFO; power of two and at least 2
  `ECHO_EN`              0 Enables internal RX-to-TX echo when set to 1

The default serial format is 8N1. Parity and configurable stop-bit
counts are not implemented.

## Timing

At 100 MHz and 115200 baud, the integer dividers produce:

  Item                          Clock cycles
  --------------------------- --------------
  TX bit period                          868
  RX oversampling tick                    54
  RX ticks per bit                        16
  Approximate RX bit period              864

The receiver re-checks the start bit near its midpoint, then samples
data and stop bits at their mid-bit positions. The RX pin passes through
a two-flip-flop synchronizer.

The measured receiver baud-mismatch tests passed for sender errors from
-5% to +5%, and failed at -6% and +6%. The derived limit for the tested
sampling scheme is approximately ±5.56%. This is a result for this
implementation and test setup, not a general guarantee for every UART.

## Verification

The testbenches are self-checking. Inputs are driven on the falling
clock edge and sampled on the rising edge to avoid testbench/DUT races.
Most directed and randomized verification was run at 625 kbaud, where
divider values are exact and simulation is faster. The complete
top-level testbench was also run at 115200 baud.

  -----------------------------------------------------------------------
  Testbench               Main checks             Result
  ----------------------- ----------------------- -----------------------
  `tb_uart_rx`            Reset, all 256 byte     Pass
                          values, back-to-back    
                          frames, random gaps,    
                          start glitches, framing 
                          errors, break, reset    
                          during a frame and baud 
                          mismatch                

  `tb_uart_tx`            All 256 byte values,    Pass
                          serial timing, start    
                          while busy, reset       
                          during a frame and busy 
                          duration                

  `tb_uart_loopback`      TX-to-RX loopback with  Pass
                          300 random bytes and    
                          mixed frame spacing     

  `tb_fifo`               Reference-model         Pass
                          comparison, fill/drain, 
                          overflow, underflow,    
                          simultaneous            
                          reads/writes, pointer   
                          wrap and reset cases    

  `tb_uart_fifo_top`      RX/TX scoreboards, FIFO Pass at 625 kbaud and
  (`ECHO_EN=0`)           behavior, full-duplex   115200 baud
                          traffic, overflow/clear 
                          and error handling      

  `tb_uart_fifo_top`      Echo of all byte        Data checks pass; one
  (`ECHO_EN=1`)           values, random echo     latency assertion
                          traffic, backpressure   remains open
                          and reset during echo   
  -----------------------------------------------------------------------

### Verification item still open

In the last echo-mode run, all echoed data comparisons passed. One
end-to-end latency assertion (`E1`) failed because the testbench
measured the last falling edge on TX rather than the first falling edge
corresponding to the start bit. Data bytes can contain additional
falling edges, so the measurement can select an edge inside the data
field. The testbench measurement needs correction and a rerun; this
assertion is not being reported as passed.

## FPGA synthesis

The complete design was synthesized and implemented in Vivado. The
recorded resource use was:

  Resource                         Used
  ------------------------------ ------
  Slice LUTs                         88
  Slice registers                    80
  Bonded IOBs                        31
  BUFGCTRL                            1
  Block RAM                           0
  LUTs used as distributed RAM       12

The FIFOs mapped to distributed RAM. Their combinational read interface
is why this implementation does not infer block RAM. A BRAM-based
version would need a registered read path and a corresponding change to
the TX pop/start timing.

Timing slack (WNS/TNS) has not yet been recorded. Vivado reported
methodology warnings, and the clock and I/O constraints need to be
reviewed before reporting timing results. No timing-closure claim is
made here.

## Design decisions

-   **Controller and datapath are separate.** Controllers handle state
    transitions and control strobes; datapaths contain shift registers,
    counters and FIFO storage.
-   **RX uses 16x oversampling.** This allows the receiver to re-check
    the start bit and sample near the center of each bit.
-   **`data_valid` is registered with the received data.** This keeps
    the valid pulse aligned with the byte presented to the RX FIFO.
-   **TX output is registered.** This avoids glitches from combinational
    state decoding on the serial output.
-   **FIFO pointers include an extra wrap bit.** For power-of-two
    depths, pointer comparison distinguishes full from empty while
    allowing all entries to be used.
-   **Overflow and frame-error indications are sticky.** They remain
    visible until cleared.
-   **TX pop is gated by transmitter busy status.** The FIFO must not
    discard a byte when the UART cannot accept a new start request.

## Bugs found during development

Some issues found and fixed during review and verification:

-   RX `data_valid` was out of phase with registered `data_out`, which
    could make the FIFO capture the previous byte.
-   The TX serial output was combinationally decoded and could glitch;
    it was changed to a registered output.
-   RX start detection based only on the line being low could retrigger
    on a stuck-low or malformed frame; falling-edge detection and
    framing-error handling were added.
-   A baud-divider parameter was applied incorrectly when TX and RX
    timing were combined into a shared generator, making TX run at the
    wrong rate.
-   FIFO integration issues involving port mismatches, overflow flag
    handling, clear connections and TX busy logic were corrected.
-   Echo mode initially allowed user-side TX signals to interfere with
    the internal echo path; the top-level signals were separated for
    echo operation.

## Repository layout

``` text
.
├── rtl/
│   ├── baud_tick_gen.v
│   ├── uart_rx.v
│   ├── uart_rx_controller.v
│   ├── uart_rx_datapath.v
│   ├── uart_tx.v
│   ├── uart_tx_controller.v
│   ├── uart_tx_datapath.v
│   ├── fifo.v
│   ├── fifo_controller.v
│   ├── fifo_datapath.v
│   └── uart_fifo_top.v
├── tb/
│   ├── tb_uart_rx.v
│   ├── tb_uart_tx.v
│   ├── tb_uart_loopback.v
│   ├── tb_fifo.v
│   └── tb_uart_fifo_top.v
├── constraints/
│   └── ...
└── README.md
```

## Running the project

The RTL and testbenches were developed for Vivado using Verilog.

1.  Open Vivado and create or open a simulation project.
2.  Add the RTL files as design sources.
3.  Add the required testbench as a simulation source.
4.  Select that testbench as the simulation top.
5.  Run behavioral simulation and check the self-checking test summary.
6.  For synthesis, set `uart_fifo_top` as the top module and add the
    required timing constraints.

Use the actual filenames and any Tcl scripts included in the repository.
No board-specific pin assignments are included in the reported results,
so assign I/O pins before programming a physical FPGA board.

## Limitations and possible next steps

-   No parity bit or configurable stop-bit count.
-   No hardware flow control.
-   Synchronous reset is used throughout; a physical push-button reset
    needs suitable conditioning and synchronization.
-   A FIFO write is rejected when full even if a read is accepted in the
    same cycle. This is simple and safe, but conservative.
-   A malformed frame with no idle-high interval before the next start
    edge can prevent detection of that immediately following frame.
-   The echo-mode latency measurement assertion needs to be corrected
    and rerun.
-   Add clock and I/O constraints, review Vivado methodology warnings,
    and record WNS/TNS.
-   Possible extensions include a registered-read FIFO for BRAM, parity,
    configurable stop bits, programmable baud settings, an almost-full
    flag and SystemVerilog-based constrained-random verification.

## Tools

-   Verilog
-   AMD Vivado
-   Self-checking Verilog testbenches

------------------------------------------------------------------------

This README describes the current implementation and the results
recorded during verification. Open verification and timing items are
listed explicitly rather than presented as completed work.
