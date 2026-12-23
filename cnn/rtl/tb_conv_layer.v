//==============================================================================
// tb_conv_layer.v - checks one REAL CNN layer of the trained tea leaf model
//                   on the conv3x3 engine, for every output pixel.
//
// Reads the files exported by tea_cnn_int8.ipynb (tea_cnn_export/):
//   input  : test_vectors/input_q0.mem  (layer 1)  or poolN.mem (layer N+1)
//   weights: mem/convN_w.mem (72-bit kernels), mem/convN_b.mem (bias),
//            mem/convN_M.mem, mem/convN_S.mem (requantization)
//   expect : test_vectors/convN_acc.mem and convN_out.mem
//
// For each output channel oc and pixel (y,x) it feeds IC beats (one per input
// channel) with the zero-padded 3x3 window, then checks
//   acc = conv3x3.result + bias                       == convN_acc
//   out = clamp((acc*M + 2^(S-1)) >>> S, 0, 127)      == convN_out
// Default parameters = layer 1 (3 -> 8 channels, 64x64).
// Layer 2: IC=8, OC=16, H=32, IN_FILE=".../pool1.mem", L="conv2"
// Layer 3: IC=16, OC=32, H=16, IN_FILE=".../pool2.mem", L="conv3"
//==============================================================================
`timescale 1ns / 1ps

module tb_conv_layer;
    parameter IC = 3, OC = 8, H = 64;
    parameter DIR     = "tea_cnn_export/";            // use an absolute path in Vivado
    parameter IN_FILE = "tea_cnn_export/test_vectors/input_q0.mem";
    parameter L       = "conv1";

    reg clk = 0, rst = 1, clr = 0, in_valid = 0, in_last = 0;
    reg  [71:0] window, kernel;
    wire signed [31:0] result;
    wire out_valid;

    conv3x3 dut (.clk(clk), .rst(rst), .clr(clr), .in_valid(in_valid), .in_last(in_last),
                 .window(window), .kernel(kernel), .result(result), .out_valid(out_valid));
    always #5 clk = ~clk;

    reg  [7:0]  x_mem   [0:IC*H*H-1];
    reg  [71:0] w_mem   [0:OC*IC-1];
    reg  [31:0] b_mem   [0:OC-1];
    reg  [15:0] m_mem   [0:OC-1];
    reg  [7:0]  s_mem   [0:OC-1];
    reg  [31:0] acc_exp [0:OC*H*H-1];
    reg  [7:0]  out_exp [0:OC*H*H-1];

    function [7:0] px(input integer c, input integer yy, input integer xx);
        px = (yy < 0 || yy >= H || xx < 0 || xx >= H) ? 8'd0 : x_mem[c*H*H + yy*H + xx];
    endfunction

    integer oc, y, x, c, k, errors = 0, checked = 0;
    reg signed [31:0] acc;
    reg signed [63:0] t;
    reg [7:0] q;

    initial begin
        $readmemh(IN_FILE, x_mem);
        $readmemh({DIR, "mem/", L, "_w.mem"}, w_mem);
        $readmemh({DIR, "mem/", L, "_b.mem"}, b_mem);
        $readmemh({DIR, "mem/", L, "_M.mem"}, m_mem);
        $readmemh({DIR, "mem/", L, "_S.mem"}, s_mem);
        $readmemh({DIR, "test_vectors/", L, "_acc.mem"}, acc_exp);
        $readmemh({DIR, "test_vectors/", L, "_out.mem"}, out_exp);
        repeat (3) @(posedge clk);
        rst <= 0;
        for (oc = 0; oc < OC; oc = oc + 1)
          for (y = 0; y < H; y = y + 1)
            for (x = 0; x < H; x = x + 1) begin
                @(posedge clk) clr <= 1;
                @(posedge clk) clr <= 0;
                for (c = 0; c < IC; c = c + 1) begin
                    for (k = 0; k < 9; k = k + 1)
                        window[8*k +: 8] = px(c, y + k/3 - 1, x + k%3 - 1);
                    kernel   <= w_mem[oc*IC + c];
                    in_valid <= 1;
                    in_last  <= (c == IC-1);
                    @(posedge clk);
                end
                in_valid <= 0; in_last <= 0;
                @(posedge out_valid); #1;
                acc = result + $signed(b_mem[oc]);
                t   = ($signed({{32{acc[31]}}, acc}) * $signed({48'd0, m_mem[oc]})
                       + (64'sd1 <<< (s_mem[oc] - 1))) >>> s_mem[oc];
                q   = (t < 0) ? 8'd0 : (t > 127) ? 8'd127 : t[7:0];
                checked = checked + 1;
                if (acc !== $signed(acc_exp[oc*H*H + y*H + x]) || q !== out_exp[oc*H*H + y*H + x]) begin
                    errors = errors + 1;
                    if (errors <= 10)
                        $display("MISMATCH oc=%0d y=%0d x=%0d: acc=%0d exp=%0d  out=%0d exp=%0d",
                                 oc, y, x, acc, $signed(acc_exp[oc*H*H + y*H + x]), q, out_exp[oc*H*H + y*H + x]);
                end
            end
        $display("%s: %0d output pixels checked, %0d errors", L, checked, errors);
        if (errors == 0) $display("*** TEST PASSED ***"); else $display("*** TEST FAILED ***");
        $finish;
    end
endmodule
