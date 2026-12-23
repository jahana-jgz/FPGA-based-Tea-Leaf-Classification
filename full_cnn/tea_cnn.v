//==============================================================================
// tea_cnn.v  -  Complete Tea Leaf INT8 CNN: image in, ACCEPT/REJECT out
// Project : Tea Leaf sorter, INT8 CNN accelerator (PYNQ-Z2 / XC7Z020)
//
// Chains the blocks that were already verified on their own:
//
//   img_buf  --conv1-->  pool1 --> buf1 --conv2--> pool2 --> buf2 --conv3--> pool3 --> gap_fc
//   3x64x64   (3->8)    8x32x32           (8->16) 16x16x16           (16->32) 32x8x8   scores
//
// It does exactly what forward() in tea_int8_ref.py does, bit for bit.
//
// Memories (all simple dual port: one write port, one read port with 1-clock
// read latency, so Vivado maps them to block RAM):
//   img_buf : 12,288 x 8  input image, CHW, written by the host (later: AXI)
//   buf1    :  8,192 x 8  pool1 output = conv2 input
//   buf2    :  4,096 x 8  pool2 output = conv3 input
//   Total 24.5 KB = 7 BRAM36 (the XC7Z020 has 140). Pool3 is not stored:
//   it streams straight into gap_fc.
//
// Layers run one after the other, each started by the previous layer's done:
//   start -> conv1 ... pool1 done -> conv2 ... pool2 done -> conv3 ... gap_fc
//   out_valid -> done. One image takes ~3.24 M clocks = 32.4 ms at 100 MHz.
//
// Host interface (kept simple so an AXI4-Lite / AXI-Stream wrapper can sit
// on top for the PYNQ-Z2 in step 4):
//   1. While busy = 0, write the 12,288 image bytes (q0 = pixel >> 1, CHW
//      order, address = c*4096 + y*64 + x) with img_we / img_waddr / img_wdata.
//   2. Pulse start for one clock. busy goes high.
//   3. Wait for done (1-clock pulse, busy drops at the same time).
//      score0 (ACCEPT), score1 (REJECT), class_id (0 = ACCEPT, 1 = REJECT)
//      and cycles (clocks from start to done) then hold until the next start.
//   The image buffer is only read by conv1, so a new image may already be
//   written once stage >= 2 (conv2 running) - handy for overlapping DMA later.
//   No reset is needed between images.
//
// stage: 0 = idle, 1 = conv1, 2 = conv2, 3 = conv3 + GAP/FC  (for debugging)
//
// DSPs: 3 x (9 MAC + 2 requant) + 2 (FC) = up to 35 of the 220 DSP48E1.
// (The three conv layers never run at the same time, so a later version could
//  share one conv engine; kept separate here because each one is already
//  verified and there are plenty of DSPs.)
//==============================================================================
`timescale 1ns / 1ps

module tea_cnn (
    input  wire               clk,
    input  wire               rst,          // synchronous, active high

    // image load port (host side)
    input  wire               img_we,
    input  wire        [13:0] img_waddr,    // 0 .. 12287
    input  wire         [7:0] img_wdata,    // int8 0..127

    // control
    input  wire               start,        // 1-clock pulse
    output reg                busy,
    output reg                done,         // 1-clock pulse
    output reg          [1:0] stage,

    // result (valid after done, held until the next start)
    output reg  signed [31:0] score0,       // ACCEPT score
    output reg  signed [31:0] score1,       // REJECT score
    output reg                class_id,     // 0 = ACCEPT, 1 = REJECT
    output reg         [31:0] cycles        // clocks from start to done
);

    // ------------------------------------------------------------------
    // Layer sizes
    // ------------------------------------------------------------------
    localparam C0 = 3,  H0 = 64;            // input image
    localparam C1 = 8,  H1 = 64;            // conv1 out (pool1 -> 32x32)
    localparam C2 = 16, H2 = 32;            // conv2 out (pool2 -> 16x16)
    localparam C3 = 32, H3 = 16;            // conv3 out (pool3 -> 8x8)

    localparam N_IMG = C0*H0*H0;            // 12288
    localparam N_B1  = C1*(H1/2)*(H1/2);    //  8192
    localparam N_B2  = C2*(H2/2)*(H2/2);    //  4096

    // ------------------------------------------------------------------
    // Wires between the blocks
    // ------------------------------------------------------------------
    wire c1_start, c2_start, c3_start;
    wire c1_busy, c2_busy, c3_busy, c1_done, c2_done, c3_done;

    wire [13:0] c1_in_addr;   reg [7:0] c1_in_data;
    wire [12:0] c2_in_addr;   reg [7:0] c2_in_data;
    wire [11:0] c3_in_addr;   reg [7:0] c3_in_data;

    wire        c1_ov, c2_ov, c3_ov;
    wire [14:0] c1_oa;  wire [13:0] c2_oa;  wire [12:0] c3_oa;
    wire  [7:0] c1_od,  c2_od,  c3_od;
    wire signed [31:0] c1_acc, c2_acc, c3_acc;

    wire        p1_ov, p2_ov, p3_ov, p1_done, p2_done, p3_done;
    wire [12:0] p1_oa;  wire [11:0] p2_oa;  wire [10:0] p3_oa;
    wire  [7:0] p1_od,  p2_od,  p3_od;

    wire        g_valid, fc_valid, fc_class;
    wire  [4:0] g_ch;
    wire  [7:0] g_data;
    wire signed [31:0] fc_s0, fc_s1;

    // ------------------------------------------------------------------
    // Feature-map memories (block RAM, 1-clock read latency)
    // ------------------------------------------------------------------
    (* ram_style = "block" *) reg [7:0] img_buf [0:N_IMG-1];
    (* ram_style = "block" *) reg [7:0] buf1    [0:N_B1-1];
    (* ram_style = "block" *) reg [7:0] buf2    [0:N_B2-1];

    always @(posedge clk) begin
        if (img_we) img_buf[img_waddr] <= img_wdata;
        c1_in_data <= img_buf[c1_in_addr];
    end
    always @(posedge clk) begin
        if (p1_ov) buf1[p1_oa] <= p1_od;
        c2_in_data <= buf1[c2_in_addr];
    end
    always @(posedge clk) begin
        if (p2_ov) buf2[p2_oa] <= p2_od;
        c3_in_data <= buf2[c3_in_addr];
    end

    // ------------------------------------------------------------------
    // Sequencing: each layer starts when the previous pool has finished
    // ------------------------------------------------------------------
    assign c1_start = start && !busy;
    assign c2_start = p1_done;
    assign c3_start = p2_done;

    always @(posedge clk) begin
        if (rst) begin
            busy <= 0; done <= 0; stage <= 0; cycles <= 0;
            score0 <= 0; score1 <= 0; class_id <= 0;
        end else begin
            done <= 0;
            if (busy) cycles <= cycles + 1;
            if (start && !busy) begin
                busy <= 1; stage <= 1; cycles <= 1;
            end
            if (p1_done) stage <= 2;
            if (p2_done) stage <= 3;
            if (busy && fc_valid) begin
                busy <= 0; done <= 1; stage <= 0;
                score0 <= fc_s0; score1 <= fc_s1; class_id <= fc_class;
            end
        end
    end

    // ------------------------------------------------------------------
    // Layer 1: conv 3->8 @64x64, pool -> 8x32x32 into buf1
    // ------------------------------------------------------------------
    conv_layer #(.IC(C0), .OC(C1), .H(H1),
        .W_FILE("conv1_w.mem"), .B_FILE("conv1_b.mem"),
        .M_FILE("conv1_M.mem"), .S_FILE("conv1_S.mem")
    ) u_conv1 (
        .clk(clk), .rst(rst), .start(c1_start), .busy(c1_busy), .done(c1_done),
        .in_addr(c1_in_addr), .in_data(c1_in_data),
        .out_valid(c1_ov), .out_addr(c1_oa), .out_data(c1_od), .out_acc(c1_acc)
    );
    maxpool2 #(.C(C1), .H(H1)) u_pool1 (
        .clk(clk), .rst(rst),
        .in_valid(c1_ov), .in_addr(c1_oa), .in_data(c1_od), .in_done(c1_done),
        .out_valid(p1_ov), .out_addr(p1_oa), .out_data(p1_od), .out_done(p1_done)
    );

    // ------------------------------------------------------------------
    // Layer 2: conv 8->16 @32x32, pool -> 16x16x16 into buf2
    // ------------------------------------------------------------------
    conv_layer #(.IC(C1), .OC(C2), .H(H2),
        .W_FILE("conv2_w.mem"), .B_FILE("conv2_b.mem"),
        .M_FILE("conv2_M.mem"), .S_FILE("conv2_S.mem")
    ) u_conv2 (
        .clk(clk), .rst(rst), .start(c2_start), .busy(c2_busy), .done(c2_done),
        .in_addr(c2_in_addr), .in_data(c2_in_data),
        .out_valid(c2_ov), .out_addr(c2_oa), .out_data(c2_od), .out_acc(c2_acc)
    );
    maxpool2 #(.C(C2), .H(H2)) u_pool2 (
        .clk(clk), .rst(rst),
        .in_valid(c2_ov), .in_addr(c2_oa), .in_data(c2_od), .in_done(c2_done),
        .out_valid(p2_ov), .out_addr(p2_oa), .out_data(p2_od), .out_done(p2_done)
    );

    // ------------------------------------------------------------------
    // Layer 3: conv 16->32 @16x16, pool -> 32x8x8 streamed into GAP + FC
    // ------------------------------------------------------------------
    conv_layer #(.IC(C2), .OC(C3), .H(H3),
        .W_FILE("conv3_w.mem"), .B_FILE("conv3_b.mem"),
        .M_FILE("conv3_M.mem"), .S_FILE("conv3_S.mem")
    ) u_conv3 (
        .clk(clk), .rst(rst), .start(c3_start), .busy(c3_busy), .done(c3_done),
        .in_addr(c3_in_addr), .in_data(c3_in_data),
        .out_valid(c3_ov), .out_addr(c3_oa), .out_data(c3_od), .out_acc(c3_acc)
    );
    maxpool2 #(.C(C3), .H(H3)) u_pool3 (
        .clk(clk), .rst(rst),
        .in_valid(c3_ov), .in_addr(c3_oa), .in_data(c3_od), .in_done(c3_done),
        .out_valid(p3_ov), .out_addr(p3_oa), .out_data(p3_od), .out_done(p3_done)
    );
    gap_fc #(.C(C3), .HW(64), .NCLS(2), .W_FILE("fc_w.mem"), .B_FILE("fc_b.mem")) u_gapfc (
        .clk(clk), .rst(rst),
        .in_valid(p3_ov), .in_addr(p3_oa), .in_data(p3_od),
        .gap_valid(g_valid), .gap_ch(g_ch), .gap_data(g_data),
        .out_valid(fc_valid), .score0(fc_s0), .score1(fc_s1), .class_id(fc_class)
    );

endmodule
