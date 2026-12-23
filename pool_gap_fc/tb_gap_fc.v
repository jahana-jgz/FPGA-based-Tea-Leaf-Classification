//==============================================================================
// tb_gap_fc.v - self-checking testbench for gap_fc.v
//
// Feeds pool3.mem (32 channels x 8x8, the output of the last max-pool for the
// test image) into gap_fc and checks against the Python reference:
//   gap_data for all 32 channels == gap.mem
//   score0, score1              == scores.mem   (int32 ACCEPT, REJECT)
//   class_id                    == argmax(scores.mem)  (the test image is REJECT)
// The image is sent TWICE, back to back with no reset in between, with
// random gaps between pixels, to show the block restarts on its own for
// each new image.
//==============================================================================
`timescale 1ns / 1ps

module tb_gap_fc;
    localparam C = 32, HW = 64, NIN = C*HW;

    reg clk = 0, rst = 1;
    always #5 clk = ~clk;                   // 100 MHz

    reg                in_valid = 0;
    reg  [10:0]        in_addr  = 0;
    reg   [7:0]        in_data  = 0;
    wire               gap_valid, out_valid, class_id;
    wire  [4:0]        gap_ch;
    wire  [7:0]        gap_data;
    wire signed [31:0] score0, score1;

    gap_fc #(.C(C), .HW(HW), .NCLS(2), .W_FILE("fc_w.mem"), .B_FILE("fc_b.mem")) dut (
        .clk(clk), .rst(rst),
        .in_valid(in_valid), .in_addr(in_addr), .in_data(in_data),
        .gap_valid(gap_valid), .gap_ch(gap_ch), .gap_data(gap_data),
        .out_valid(out_valid), .score0(score0), .score1(score1), .class_id(class_id)
    );

    reg  [7:0]  x_mem   [0:NIN-1];
    reg  [7:0]  gap_exp [0:C-1];
    reg  [31:0] sc_exp  [0:1];

    integer errors = 0, n_gap = 0, n_out = 0, i, pass, seed = 5;
    integer t_last;

    always @(posedge clk) begin
        if (gap_valid) begin
            if (gap_ch !== n_gap[4:0] || gap_data !== gap_exp[n_gap]) begin
                errors = errors + 1;
                $display("GAP MISMATCH: channel %0d (expected channel %0d): gap=%0d exp=%0d",
                         gap_ch, n_gap, gap_data, gap_exp[n_gap]);
            end
            n_gap = (n_gap + 1) % C;
        end
        if (out_valid) begin
            n_out = n_out + 1;
            $display("image %0d: score0 (ACCEPT) = %0d  score1 (REJECT) = %0d  class = %s  (%0d clocks after last pixel)",
                     n_out, score0, score1, class_id ? "REJECT" : "ACCEPT", ($time - t_last)/10);
            if (score0 !== $signed(sc_exp[0]) || score1 !== $signed(sc_exp[1]) ||
                class_id !== ($signed(sc_exp[1]) > $signed(sc_exp[0]))) begin
                errors = errors + 1;
                $display("SCORE MISMATCH: expected score0 = %0d  score1 = %0d",
                         $signed(sc_exp[0]), $signed(sc_exp[1]));
            end
        end
    end

    initial begin
        $readmemh("pool3.mem",  x_mem);
        $readmemh("gap.mem",    gap_exp);
        $readmemh("scores.mem", sc_exp);
        if (^x_mem[NIN-1] === 1'bx || ^gap_exp[C-1] === 1'bx || ^sc_exp[1] === 1'bx ||
            ^dut.w_rom[2*C-1] === 1'bx || ^dut.b_rom[1] === 1'bx) begin
            $display("ERROR: a .mem file did not load. Are all .mem files added to the project?");
            $display("*** TEST FAILED ***");
            $finish;
        end
        $display("==== gap_fc testbench: GAP (32 x 8x8) + FC (32 -> 2) ====");
        repeat (3) @(posedge clk);
        rst <= 0;
        @(posedge clk);
        for (pass = 0; pass < 2; pass = pass + 1) begin
            for (i = 0; i < NIN; i = i + 1) begin
                in_valid <= 1; in_addr <= i; in_data <= x_mem[i];
                @(posedge clk);
                t_last = $time;
                in_valid <= 0; in_data <= 8'hxx;
                if ($random(seed) & 1)
                    repeat ($random(seed) & 3) @(posedge clk);
            end
        end
        repeat (6) @(posedge clk);
        if (n_out != 2) begin
            errors = errors + 1;
            $display("ERROR: out_valid pulsed %0d times, expected 2", n_out);
        end
        $display("gap_fc: 2 images, %0d GAP values and %0d score sets checked, %0d errors",
                 2*C, n_out, errors);
        if (errors == 0) $display("*** TEST PASSED ***"); else $display("*** TEST FAILED ***");
        $finish;
    end

    initial begin
        #200_000;                            // 200 us safety net
        $display("ERROR: timeout");
        $display("*** TEST FAILED ***");
        $finish;
    end
endmodule
