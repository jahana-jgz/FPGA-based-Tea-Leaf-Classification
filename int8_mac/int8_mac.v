//==============================================================================
// int8_mac.v  -  Signed INT8 Multiply-Accumulate unit
// Project : Tea Leaf sorter, INT8 CNN accelerator (PYNQ-Z2 / XC7Z020)
//
// Every rising clock edge:
//   rst = 1           -> acc <= 0            (synchronous reset, highest priority)
//   clr = 1           -> acc <= 0            (clear accumulator, e.g. new output pixel)
//   en  = 1           -> acc <= acc + a * b  (multiply-accumulate)
//   otherwise         -> acc holds its value
//
// a, b : signed 8-bit  (-128 .. 127)
// acc  : signed 32-bit (product is 16-bit, so >65,000 worst-case MACs fit
//        before overflow; a 3x3x64 conv window is only 576 MACs)
//
// Vivado maps the multiply + add onto a single DSP48E1 slice.
//==============================================================================
`timescale 1ns / 1ps

module int8_mac (
    input  wire               clk,
    input  wire               rst,   // synchronous reset, active high
    input  wire               en,    // 1 = accumulate a*b this cycle
    input  wire               clr,   // 1 = clear accumulator this cycle
    input  wire signed [7:0]  a,     // activation (signed INT8)
    input  wire signed [7:0]  b,     // weight     (signed INT8)
    output reg  signed [31:0] acc    // running sum
);

    // 8x8 signed multiply -> 16-bit signed product
    wire signed [15:0] product = a * b;

    always @(posedge clk) begin
        if (rst)
            acc <= 32'sd0;
        else if (clr)
            acc <= 32'sd0;
        else if (en)
            acc <= acc + {{16{product[15]}}, product};  // sign-extend to 32 bits
    end

endmodule
