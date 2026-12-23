//==============================================================================
// conv_layer.v  -  One full INT8 conv layer: conv3x3 + bias + requant + ReLU
// Project : Tea Leaf sorter, INT8 CNN accelerator (PYNQ-Z2 / XC7Z020)
//
// Computes, for every output channel oc and pixel (y,x) (3x3, stride 1, pad 1):
//   acc = bias[oc] + sum_{ic,ky,kx} in[ic, y+ky-1, x+kx-1] * w[oc,ic,ky,kx]
//   out = clamp((acc * M[oc] + 2^(S[oc]-1)) >>> S[oc], 0, 127)   (clamp at 0 = ReLU)
// exactly like tea_int8_ref.py.
//
// Weights, bias, M and S live in ROMs filled from the exported .mem files.
// The input feature map is read from an external memory (BRAM, 1-cycle read
// latency), CHW order: in_addr = ic*H*H + y*H + x. One 8-bit pixel per clock.
//
// Outputs come out one per pixel, in CHW order (oc, y, x), as
//   out_valid pulse + out_addr (= oc*H*H + y*H + x) + out_data (int8 0..127)
//   + out_acc (the int32 accumulator incl. bias, handy for debugging).
//
// How to use it:
//   1. Hold the input feature map in a memory that answers in_addr with
//      in_data one clock later.
//   2. Pulse start for one clock.
//   3. Collect out_valid/out_addr/out_data. done pulses after the last pixel.
//
// Timing: one conv3x3 beat (one input channel of one output pixel) every
// 9 clocks (9 pixel reads). Cycles per layer ~ 9 * OC * H * H * IC:
//   conv1 (IC 3,  OC 8,  64x64)  884,736 cycles = 8.8 ms @ 100 MHz
//   conv2 (IC 8,  OC 16, 32x32) 1,179,648 cycles = 11.8 ms
//   conv3 (IC 16, OC 32, 16x16) 1,179,648 cycles = 11.8 ms
// Requantization runs in its own 4-stage pipeline, so it costs no extra time.
// Uses 9 DSP48E1 for the MACs + 2 for the 32x16 requant multiply (11 total).
//==============================================================================
`timescale 1ns / 1ps

module conv_layer #(
    parameter IC = 3,                        // input channels
    parameter OC = 8,                        // output channels
    parameter H  = 64,                       // image is H x H
    parameter W_FILE = "conv1_w.mem",        // 72-bit kernels, line = oc*IC + ic
    parameter B_FILE = "conv1_b.mem",        // int32 bias per oc
    parameter M_FILE = "conv1_M.mem",        // requant multiplier per oc
    parameter S_FILE = "conv1_S.mem",        // requant shift per oc
    parameter AW_IN  = $clog2(IC*H*H),       // input address width
    parameter AW_OUT = $clog2(OC*H*H)        // output address width
) (
    input  wire               clk,
    input  wire               rst,           // synchronous, active high
    input  wire               start,         // 1-clock pulse: run the layer
    output reg                busy,
    output reg                done,          // 1-clock pulse when finished

    // input feature map memory (read data 1 clock after the address)
    output wire  [AW_IN-1:0]  in_addr,
    input  wire        [7:0]  in_data,

    // output pixels
    output reg                out_valid,
    output reg  [AW_OUT-1:0]  out_addr,
    output reg         [7:0]  out_data,
    output reg  signed [31:0] out_acc
);

    // ------------------------------------------------------------------
    // ROMs (filled at elaboration / bitstream time from the .mem files)
    // ------------------------------------------------------------------
    reg [71:0] w_rom [0:OC*IC-1];
    reg [31:0] b_rom [0:OC-1];
    reg [15:0] m_rom [0:OC-1];
    reg  [7:0] s_rom [0:OC-1];
    initial begin
        $readmemh(W_FILE, w_rom);
        $readmemh(B_FILE, b_rom);
        $readmemh(M_FILE, m_rom);
        $readmemh(S_FILE, s_rom);
    end

    // ------------------------------------------------------------------
    // Loop counters: oc -> y -> x -> ic -> (ky,kx)
    // ------------------------------------------------------------------
    localparam CW = $clog2(OC*IC*H + 1) + 1;   // generous counter width
    reg [CW-1:0] oc, y, x, c;
    reg [1:0]    ky, kx;
    reg          fetching;                     // address generator running

    wire last_k  = (ky == 2) && (kx == 2);
    wire last_c  = (c  == IC-1);
    wire last_x  = (x  == H-1);
    wire last_y  = (y  == H-1);
    wire last_oc = (oc == OC-1);

    // pixel being read: (yy, xx) = (y + ky - 1, x + kx - 1), zero outside the image
    wire signed [CW:0] yy = $signed({1'b0, y}) + $signed({{(CW-1){1'b0}}, ky}) - 1;
    wire signed [CW:0] xx = $signed({1'b0, x}) + $signed({{(CW-1){1'b0}}, kx}) - 1;
    wire pad = (yy < 0) || (yy >= H) || (xx < 0) || (xx >= H);
    wire [CW+16:0] addr_full = c * (H*H) + yy[CW-1:0] * H + xx[CW-1:0];
    assign in_addr = pad ? {AW_IN{1'b0}} : addr_full[AW_IN-1:0];

    // ------------------------------------------------------------------
    // Read pipeline: info about the read issued last clock
    // ------------------------------------------------------------------
    reg       rd_v, rd_pad, rd_lastk, rd_lastc;
    reg [3:0] rd_k;
    reg [71:0] window;
    reg [71:0] kernel;
    reg        mac_valid, mac_last, mac_clr;

    // metadata of the output pixel now inside conv3x3
    reg [CW-1:0]     cur_oc;
    reg [AW_OUT-1:0] cur_addr;
    reg [CW-1:0]     res_oc;    // latched for the pixel whose result is coming
    reg [AW_OUT-1:0] res_addr;
    reg              all_issued;
    reg [71:0]       kernel_nx;   // weights for the beat being fetched

    // 3x3 engine outputs
    wire signed [31:0] cv_result;
    wire               cv_valid;

    // requant pipeline registers
    reg                q1_v, q2_v, q3_v, q_valid;
    reg signed [31:0]  q1_acc, q2_acc, q3_acc;
    reg        [15:0]  q1_m;
    reg         [7:0]  q1_s, q2_s;
    reg signed [47:0]  q2_prod;
    reg signed [47:0]  q3_t;
    reg [AW_OUT-1:0]   q1_a, q2_a, q3_a;

    always @(posedge clk) begin
        if (rst) begin
            busy <= 0; fetching <= 0; done <= 0;
            oc <= 0; y <= 0; x <= 0; c <= 0; ky <= 0; kx <= 0;
            rd_v <= 0; rd_pad <= 0; rd_lastk <= 0; rd_lastc <= 0; rd_k <= 0;
            window <= 0; kernel <= 0; kernel_nx <= 0;
            mac_valid <= 0; mac_last <= 0; mac_clr <= 0;
            res_oc <= 0; res_addr <= 0; all_issued <= 0;
        end else begin
            done    <= 0;
            mac_clr <= 0;

            // ---- address generator ----
            if (start && !busy) begin
                busy <= 1; fetching <= 1; all_issued <= 0;
                oc <= 0; y <= 0; x <= 0; c <= 0; ky <= 0; kx <= 0;
                mac_clr <= 1;
            end else if (fetching) begin
                if (kx == 2) begin
                    kx <= 0;
                    if (ky == 2) begin
                        ky <= 0;
                        if (last_c) begin
                            c <= 0;
                            if (last_x) begin
                                x <= 0;
                                if (last_y) begin
                                    y <= 0;
                                    if (last_oc) fetching <= 0;
                                    else oc <= oc + 1;
                                end else y <= y + 1;
                            end else x <= x + 1;
                        end else c <= c + 1;
                    end else ky <= ky + 1;
                end else kx <= kx + 1;
            end

            rd_v     <= fetching;
            rd_pad   <= pad;
            rd_k     <= ky * 3 + kx;
            rd_lastk <= last_k;
            rd_lastc <= last_c;
            if (fetching && kx == 0 && ky == 0) begin
                kernel_nx <= w_rom[oc*IC + c];    // weights for this beat
                cur_oc   <= oc;
                cur_addr <= oc*H*H + y*H + x;
            end

            // ---- capture read data into the 3x3 window ----
            if (rd_v)
                window[8*rd_k +: 8] <= rd_pad ? 8'd0 : in_data;
            if (rd_v && rd_lastk)
                kernel <= kernel_nx;      // window and kernel change together

            // ---- fire one conv3x3 beat when the window is full ----
            mac_valid <= rd_v && rd_lastk;
            mac_last  <= rd_v && rd_lastk && rd_lastc;
            if (rd_v && rd_lastk && rd_lastc) begin
                res_oc   <= cur_oc;      // result of this pixel arrives 2 clocks later
                res_addr <= cur_addr;
                if (!fetching) all_issued <= 1;
            end
            // clear accumulators in the clock after the last beat of a pixel
            if (mac_valid && mac_last) mac_clr <= 1;

            // ---- finish when the final pixel leaves the requant pipeline ----
            if (busy && all_issued && q_valid && !q1_v && !q2_v && !q3_v && !cv_valid) begin
                busy <= 0; done <= 1; all_issued <= 0;
            end
        end
    end

    // ------------------------------------------------------------------
    // The 3x3 engine (9 MACs + adder tree)
    // ------------------------------------------------------------------
    conv3x3 u_conv (
        .clk(clk), .rst(rst), .clr(mac_clr),
        .in_valid(mac_valid), .in_last(mac_last),
        .window(window), .kernel(kernel),
        .result(cv_result), .out_valid(cv_valid)
    );

    // ------------------------------------------------------------------
    // Requant + ReLU pipeline (4 stages)
    // ------------------------------------------------------------------
    always @(posedge clk) begin
        if (rst) begin
            q1_v <= 0; q2_v <= 0; q3_v <= 0; q_valid <= 0; out_valid <= 0;
            out_addr <= 0; out_data <= 0; out_acc <= 0;
        end else begin
            // S1: add bias, fetch M and S
            q1_v   <= cv_valid;
            q1_acc <= cv_result + $signed(b_rom[res_oc]);
            q1_m   <= m_rom[res_oc];
            q1_s   <= s_rom[res_oc];
            q1_a   <= res_addr;
            // S2: multiply (one DSP48)
            q2_v    <= q1_v;
            q2_prod <= q1_acc * $signed({1'b0, q1_m});
            q2_s    <= q1_s;
            q2_acc  <= q1_acc;
            q2_a    <= q1_a;
            // S3: round half up and arithmetic shift right
            q3_v   <= q2_v;
            q3_t   <= (q2_prod + (48'sd1 <<< (q2_s - 1))) >>> q2_s;
            q3_acc <= q2_acc;
            q3_a   <= q2_a;
            // S4: clamp to 0..127 (ReLU + saturate)
            q_valid   <= q3_v;
            out_valid <= q3_v;
            out_data  <= (q3_t < 0) ? 8'd0 : (q3_t > 127) ? 8'd127 : q3_t[7:0];
            out_acc   <= q3_acc;
            out_addr  <= q3_a;
        end
    end

endmodule
