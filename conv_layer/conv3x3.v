//==============================================================================
// conv3x3.v  -  3x3 convolution engine built from 9 int8_mac units
// Project : Tea Leaf sorter, INT8 CNN accelerator (PYNQ-Z2 / XC7Z020)
//
// Each cycle with in_valid = 1, all 9 MACs multiply one pixel by one weight
// in parallel and add it to their own accumulator. An adder tree then adds
// the 9 accumulators to give the convolution result.
//
// Packing of the 3x3 window / kernel (k = row*3 + col):
//      k=0 k=1 k=2        bits [8k+7 : 8k]
//      k=3 k=4 k=5
//      k=6 k=7 k=8
//
// How to use it (one output pixel):
//   1. Pulse clr for one cycle            -> all 9 accumulators = 0
//   2. Send one beat per input channel:   in_valid = 1, window, kernel
//      Set in_last = 1 on the final beat. (Single-channel image = 1 beat.)
//   3. Two cycles after the in_last beat, out_valid = 1 for one cycle and
//      result holds the signed sum over all channels and all 9 positions.
//
// Latency: in_last beat -> out_valid = 2 clock cycles.
// Uses 9 DSP48E1 slices (one per int8_mac).
//==============================================================================
`timescale 1ns / 1ps

module conv3x3 (
    input  wire               clk,
    input  wire               rst,        // synchronous reset, active high
    input  wire               clr,        // clear accumulators (start new output pixel)
    input  wire               in_valid,   // window/kernel valid this cycle
    input  wire               in_last,    // last channel for this output pixel
    input  wire        [71:0] window,     // 9 signed INT8 pixels
    input  wire        [71:0] kernel,     // 9 signed INT8 weights
    output reg  signed [31:0] result,     // convolution sum
    output reg                out_valid   // 1-cycle pulse: result is ready
);

    // ---- 9 parallel MAC units ----
    wire signed [31:0] acc [0:8];

    genvar k;
    generate
        for (k = 0; k < 9; k = k + 1) begin : g_mac
            int8_mac u_mac (
                .clk (clk),
                .rst (rst),
                .en  (in_valid),
                .clr (clr),
                .a   (window[8*k +: 8]),
                .b   (kernel[8*k +: 8]),
                .acc (acc[k])
            );
        end
    endgenerate

    // ---- adder tree: sum of the 9 accumulators ----
    wire signed [31:0] sum01   = acc[0] + acc[1];
    wire signed [31:0] sum23   = acc[2] + acc[3];
    wire signed [31:0] sum45   = acc[4] + acc[5];
    wire signed [31:0] sum67   = acc[6] + acc[7];
    wire signed [31:0] sum0123 = sum01 + sum23;
    wire signed [31:0] sum4567 = sum45 + sum67;
    wire signed [31:0] sum_all = sum0123 + sum4567 + acc[8];

    // ---- control: in_last -> (MACs update) -> result register ----
    reg last_d;   // in_last delayed by 1 cycle (lines up with the accumulators)

    always @(posedge clk) begin
        if (rst) begin
            last_d    <= 1'b0;
            out_valid <= 1'b0;
            result    <= 32'sd0;
        end else begin
            last_d    <= in_valid & in_last;
            out_valid <= last_d;
            if (last_d)
                result <= sum_all;   // capture the finished sum
        end
    end

endmodule
