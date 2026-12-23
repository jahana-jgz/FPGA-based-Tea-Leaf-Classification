//==============================================================================
// gap_fc.v  -  Global average pool + fully connected layer + argmax (INT8)
// Project : Tea Leaf sorter, INT8 CNN accelerator (PYNQ-Z2 / XC7Z020)
//
// Does exactly what the end of forward() in tea_int8_ref.py does:
//   gap[c]    = (sum_{y,x} in[c,y,x] + 32) >> 6          (8x8 map -> int8 0..127)
//   score[k]  = fc_b[k] + sum_c fc_w[k][c] * gap[c]       (int32)
//   class_id  = argmax(score)  (ties go to class 0 = ACCEPT)
//
// Input port = the output port of maxpool2.v (layer 3), so they connect wire
// to wire: in_valid / in_addr (= c*HW + pixel) / in_data (int8 0..127),
// CHW order, any gaps allowed. HW (pixels per channel) must be a power of 2.
// A pixel with in_addr == 0 starts a new image, so no reset is needed between
// images.
//
// Outputs:
//   gap_valid / gap_ch / gap_data : each channel's average, as it is finished
//                                   (handy for debugging, matches gap.mem)
//   out_valid (1-clock pulse)      : score0, score1, class_id are ready
//                                   (they stay valid until the next image)
// out_valid comes 3 clocks after the last input pixel.
//
// The FC weights (fc_w.mem, line = k*C + c) and biases (fc_b.mem) sit in
// small ROMs. The FC needs only NCLS multiplies per channel, so it reuses
// them while the next channel is being summed: no extra time, NCLS small
// 8x8 multipliers.
//==============================================================================
`timescale 1ns / 1ps

module gap_fc #(
    parameter C    = 32,                    // channels coming in
    parameter HW   = 64,                    // pixels per channel (8x8)
    parameter NCLS = 2,                     // output classes
    parameter W_FILE = "fc_w.mem",          // int8, line = k*C + c
    parameter B_FILE = "fc_b.mem",          // int32 per class
    parameter AW_IN  = $clog2(C*HW)
) (
    input  wire               clk,
    input  wire               rst,          // synchronous, active high

    input  wire               in_valid,
    input  wire [AW_IN-1:0]   in_addr,
    input  wire         [7:0] in_data,

    output reg                gap_valid,
    output reg  [$clog2(C)-1:0] gap_ch,
    output reg          [7:0] gap_data,

    output reg                out_valid,
    output reg  signed [31:0] score0,
    output reg  signed [31:0] score1,
    output reg                class_id      // 0 = ACCEPT, 1 = REJECT
);
    localparam LP = $clog2(HW);             // pixel-index bits
    localparam SW = LP + 8;                 // width of a channel sum
    localparam CW = $clog2(C);

    reg [7:0]  w_rom [0:NCLS*C-1];
    reg [31:0] b_rom [0:NCLS-1];
    initial begin
        $readmemh(W_FILE, w_rom);
        $readmemh(B_FILE, b_rom);
    end

    wire [LP-1:0] pix   = in_addr[LP-1:0];
    wire [CW-1:0] ch    = in_addr[LP+CW-1:LP];
    wire          first = (pix == 0);
    wire          last  = (pix == HW-1);

    // ---- stage 1: sum the pixels of one channel ----
    reg  [SW-1:0] sum;
    wire [SW-1:0] sum_now = (first ? {SW{1'b0}} : sum) + in_data;

    // ---- stage 2: multiply-accumulate into the scores ----
    reg signed [31:0] acc [0:NCLS-1];
    reg               fc_go, fc_last, fin;
    reg        [CW-1:0] fc_ch;
    reg         [7:0] fc_g;
    integer k;

    always @(posedge clk) begin
        if (rst) begin
            sum <= 0; gap_valid <= 0; gap_ch <= 0; gap_data <= 0;
            fc_go <= 0; fc_last <= 0; fc_ch <= 0; fc_g <= 0; fin <= 0;
            out_valid <= 0; score0 <= 0; score1 <= 0; class_id <= 0;
            for (k = 0; k < NCLS; k = k + 1) acc[k] <= 0;
        end else begin
            gap_valid <= 0;
            fc_go     <= 0;
            fin       <= 0;
            out_valid <= 0;

            // S1: channel sum, average at the last pixel
            if (in_valid) begin
                sum <= sum_now;
                if (last) begin
                    gap_valid <= 1;
                    gap_ch    <= ch;
                    gap_data  <= (sum_now + (HW/2)) >> LP;   // round half up
                    fc_go     <= 1;
                    fc_ch     <= ch;
                    fc_g      <= (sum_now + (HW/2)) >> LP;
                    fc_last   <= (ch == C-1);
                end
            end

            // S2: score[k] += w[k][c] * gap[c]  (start from the bias at c = 0)
            if (fc_go) begin
                for (k = 0; k < NCLS; k = k + 1)
                    acc[k] <= ((fc_ch == 0) ? $signed(b_rom[k]) : acc[k])
                              + $signed(w_rom[k*C + fc_ch]) * $signed({1'b0, fc_g});
                fin <= fc_last;
            end

            // S3: results + argmax (ties -> class 0)
            if (fin) begin
                out_valid <= 1;
                score0    <= acc[0];
                score1    <= acc[1];
                class_id  <= (acc[1] > acc[0]);
            end
        end
    end
endmodule
