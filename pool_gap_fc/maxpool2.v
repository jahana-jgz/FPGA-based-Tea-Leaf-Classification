//==============================================================================
// maxpool2.v  -  2x2 max-pool, stride 2, streaming (INT8)
// Project : Tea Leaf sorter, INT8 CNN accelerator (PYNQ-Z2 / XC7Z020)
//
// Does exactly what maxpool2() in tea_int8_ref.py does:
//   out[c, y, x] = max(in[c,2y,2x], in[c,2y,2x+1], in[c,2y+1,2x], in[c,2y+1,2x+1])
//
// Input port = the output port of conv_layer.v, so they connect wire to wire:
//   in_valid / in_addr (= c*H*H + y*H + x) / in_data (int8 0..127)
// Pixels must arrive in CHW order (as conv_layer sends them), any gaps allowed.
// The row/column/channel are taken from in_addr, so H must be a power of 2.
//
// Output, also in CHW order, with the same style of port:
//   out_valid / out_addr (= c*(H/2)*(H/2) + y*(H/2) + x) / out_data
// One output pixel for every 4 input pixels, 1 clock after the last of the 4
// (the bottom-right pixel of the 2x2 window) arrives.
// in_done (e.g. conv_layer's done) is passed to out_done 1 clock later, so it
// stays behind the last out_valid.
//
// How it works: pixels of a row come one after the other, so the max of each
// horizontal pair (x even, x odd) is ready on the odd pixel. On even rows that
// pair-max is stored in a line buffer of H/2 bytes; on odd rows it is compared
// with the stored value and the result is the pooled pixel.
// Cost: an H/2 x 8-bit line buffer (LUT RAM), two 8-bit comparators, no DSP.
//==============================================================================
`timescale 1ns / 1ps

module maxpool2 #(
    parameter C  = 8,                       // channels
    parameter H  = 64,                      // input is H x H (power of 2)
    parameter AW_IN  = $clog2(C*H*H),
    parameter AW_OUT = $clog2(C*(H/2)*(H/2))
) (
    input  wire              clk,
    input  wire              rst,           // synchronous, active high

    input  wire              in_valid,
    input  wire [AW_IN-1:0]  in_addr,
    input  wire        [7:0] in_data,
    input  wire              in_done,

    output reg               out_valid,
    output reg [AW_OUT-1:0]  out_addr,
    output reg         [7:0] out_data,
    output reg               out_done
);
    localparam LH = $clog2(H);              // bits for x or y
    localparam HO = H / 2;                  // output size

    // split the input address into channel / row / column
    wire [LH-1:0]        xi = in_addr[LH-1:0];
    wire [LH-1:0]        yi = in_addr[2*LH-1:LH];
    wire [AW_IN-2*LH:0]  ci = in_addr >> (2*LH);   // channel (wide enough)

    reg  [7:0] hold;                        // pixel at even x, waiting for its pair
    reg  [7:0] line [0:HO-1];               // pair-max of the even row

    wire [7:0] pair_max = (in_data > hold) ? in_data : hold;
    wire [7:0] up       = line[xi[LH-1:1]];
    wire [7:0] win_max  = (pair_max > up) ? pair_max : up;

    always @(posedge clk) begin
        if (rst) begin
            hold <= 0; out_valid <= 0; out_addr <= 0; out_data <= 0; out_done <= 0;
        end else begin
            out_valid <= 0;
            out_done  <= in_done;
            if (in_valid) begin
                if (!xi[0])
                    hold <= in_data;                 // left pixel of the pair
                else if (!yi[0])
                    line[xi[LH-1:1]] <= pair_max;    // even row: remember pair max
                else begin                           // odd row, odd column: emit
                    out_valid <= 1;
                    out_data  <= win_max;
                    out_addr  <= (ci << (2*(LH-1))) | (yi[LH-1:1] << (LH-1)) | xi[LH-1:1];
                end
            end
        end
    end
endmodule
