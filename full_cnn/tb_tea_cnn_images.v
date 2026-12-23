//==============================================================================
// tb_tea_cnn_images.v - run several real leaf images through tea_cnn.v
//
// For each image in images_q0.mem (made by make_image_vectors.py):
//   write its 12,288 bytes through the image port, pulse start, wait for
//   done, and compare score0 / score1 / class_id with images_scores.mem
//   (the scores tea_int8_ref.py gives for the same image).
// Images run back to back with NO reset in between, like on the board.
//
// Default: 2 images (img010 -> ACCEPT, img050 -> REJECT), ~65 ms simulated.
// For more images, re-run make_image_vectors.py and change N_IMG.
//==============================================================================
`timescale 1ns / 1ps

module tb_tea_cnn_images;
    parameter N_IMG    = 2;
    parameter IMG_FILE = "images_q0.mem";
    parameter SC_FILE  = "images_scores.mem";

    reg clk = 0, rst = 1, start = 0;
    always #5 clk = ~clk;                       // 100 MHz

    reg         img_we = 0;
    reg  [13:0] img_waddr = 0;
    reg   [7:0] img_wdata = 0;
    wire        busy, done, class_id;
    wire  [1:0] stage;
    wire signed [31:0] score0, score1;
    wire [31:0] cycles;

    tea_cnn dut (
        .clk(clk), .rst(rst),
        .img_we(img_we), .img_waddr(img_waddr), .img_wdata(img_wdata),
        .start(start), .busy(busy), .done(done), .stage(stage),
        .score0(score0), .score1(score1), .class_id(class_id), .cycles(cycles)
    );

    reg  [7:0]  imgs   [0:N_IMG*12288-1];
    reg  [31:0] sc_exp [0:2*N_IMG-1];
    integer n, i, errors = 0, n_acc = 0;
    reg exp_cls;

    initial begin
        $timeformat(-3, 2, " ms", 10);
        $readmemh(IMG_FILE, imgs);
        $readmemh(SC_FILE,  sc_exp);
        if (^imgs[N_IMG*12288-1] === 1'bx || ^sc_exp[2*N_IMG-1] === 1'bx ||
            ^dut.u_conv3.w_rom[511] === 1'bx || ^dut.u_gapfc.b_rom[1] === 1'bx) begin
            $display("ERROR: a .mem file did not load (or N_IMG is larger than the files).");
            $display("*** TEST FAILED ***");
            $finish;
        end
        $display("==== tea_cnn testbench: %0d leaf images, back to back ====", N_IMG);
        repeat (3) @(posedge clk);
        rst <= 0;
        @(posedge clk);

        for (n = 0; n < N_IMG; n = n + 1) begin
            for (i = 0; i < 12288; i = i + 1) begin
                img_we <= 1; img_waddr <= i; img_wdata <= imgs[n*12288 + i];
                @(posedge clk);
            end
            img_we <= 0;
            start <= 1;
            @(posedge clk);
            start <= 0;
            @(posedge done);
            @(posedge clk);
            exp_cls = $signed(sc_exp[2*n+1]) > $signed(sc_exp[2*n]);
            if (score0 !== $signed(sc_exp[2*n]) || score1 !== $signed(sc_exp[2*n+1]) ||
                class_id !== exp_cls) begin
                errors = errors + 1;
                $display("image %0d: score0 = %0d  score1 = %0d  class = %s   EXPECTED %0d  %0d  %s   <-- MISMATCH",
                         n, score0, score1, class_id ? "REJECT" : "ACCEPT",
                         $signed(sc_exp[2*n]), $signed(sc_exp[2*n+1]), exp_cls ? "REJECT" : "ACCEPT");
            end else
                $display("image %0d: score0 (ACCEPT) = %0d  score1 (REJECT) = %0d  class = %s  ok  (%0d cycles, at %t)",
                         n, score0, score1, class_id ? "REJECT" : "ACCEPT", cycles, $time);
            if (!class_id) n_acc = n_acc + 1;
        end

        $display("tea_cnn: %0d images checked (%0d ACCEPT, %0d REJECT), %0d errors",
                 N_IMG, n_acc, N_IMG - n_acc, errors);
        if (errors == 0) $display("*** TEST PASSED ***"); else $display("*** TEST FAILED ***");
        $finish;
    end
endmodule
