//==============================================================================
// tb_conv3x3.v  -  Self-checking testbench for conv3x3
//
// For every output pixel the testbench computes the expected answer itself
// (plain integer math), drives the engine, waits for out_valid and compares.
// Ends with "*** TEST PASSED ***" or "*** TEST FAILED ***".
//
// Run time needed: about 31.7 us. In Vivado set xsim.simulate.runtime = 35us.
//==============================================================================
`timescale 1ns / 1ps

module tb_conv3x3;

    reg         clk = 1'b0;
    reg         rst = 1'b1;
    reg         clr = 1'b0;
    reg         in_valid = 1'b0;
    reg         in_last  = 1'b0;
    reg  [71:0] window   = 72'd0;
    reg  [71:0] kernel   = 72'd0;
    wire signed [31:0] result;
    wire        out_valid;

    conv3x3 dut (
        .clk(clk), .rst(rst), .clr(clr),
        .in_valid(in_valid), .in_last(in_last),
        .window(window), .kernel(kernel),
        .result(result), .out_valid(out_valid)
    );

    always #5 clk = ~clk;   // 100 MHz

    integer errors = 0;
    integer tests  = 0;
    integer pulses = 0;     // how many out_valid pulses we saw
    integer expected;
    integer i, j, r, c, ch, nch, t;

    // count every out_valid pulse (catches extra / missing pulses)
    always @(posedge clk) if (out_valid) pulses = pulses + 1;

    // ---- small 6x6 test image and Sobel-X kernel ----
    reg signed [7:0] img [0:35];
    reg signed [7:0] sobel_x [0:8];

    // ---- helpers ----
    // dot product of one window and one kernel (golden model)
    function integer dot9(input [71:0] w, input [71:0] kk);
        integer n;
        begin
            dot9 = 0;
            for (n = 0; n < 9; n = n + 1)
                dot9 = dot9 + $signed(w[8*n +: 8]) * $signed(kk[8*n +: 8]);
        end
    endfunction

    // inputs change just after the falling edge so they are stable at the rising edge
    task step; begin @(negedge clk); #1; end endtask

    task pulse_clr;
        begin
            step; clr = 1; in_valid = 0; in_last = 0;
            step; clr = 0;
        end
    endtask

    // send one channel beat (call right after pulse_clr or another send_beat)
    task send_beat(input [71:0] w, input [71:0] kk, input last);
        begin
            window = w; kernel = kk; in_valid = 1; in_last = last;
            step;
            in_valid = 0; in_last = 0;
        end
    endtask

    // wait for out_valid and compare to 'expected'
    task check_result(input [8*24-1:0] name);
        begin
            t = 0;
            while (!out_valid && t < 10) begin @(posedge clk); #1; t = t + 1; end
            tests = tests + 1;
            if (!out_valid) begin
                errors = errors + 1;
                $display("ERROR %0s: out_valid never came", name);
            end else if (result !== expected) begin
                errors = errors + 1;
                $display("ERROR %0s: result=%0d expected=%0d", name, result, expected);
            end
        end
    endtask

    // pack 9 values into a 72-bit bus
    function [71:0] pack9(input integer v0, v1, v2, v3, v4, v5, v6, v7, v8);
        begin
            pack9 = {v8[7:0], v7[7:0], v6[7:0], v5[7:0], v4[7:0],
                     v3[7:0], v2[7:0], v1[7:0], v0[7:0]};
        end
    endfunction

    // grab the 3x3 window of img whose top-left is (r, c)
    function [71:0] img_window(input integer rr, input integer cc);
        integer n;
        begin
            for (n = 0; n < 9; n = n + 1)
                img_window[8*n +: 8] = img[(rr + n/3) * 6 + (cc + n%3)];
        end
    endfunction

    reg [71:0] w, kk, sob;

    initial begin
        $display("==== conv3x3 testbench start ====");
        repeat (3) @(posedge clk);
        step; rst = 0;

        // ---- Test 1: all ones x all ones = 9 ----
        w  = pack9(1,1,1,1,1,1,1,1,1);
        kk = pack9(1,1,1,1,1,1,1,1,1);
        expected = 9;
        pulse_clr; send_beat(w, kk, 1); check_result("ones");
        $display("Test 1 all ones:        result = %0d (expected 9)", result);

        // ---- Test 2: known window, Sobel-X kernel ----
        //  window 1 2 3    kernel -1 0 1
        //         4 5 6           -2 0 2   -> (3-1) + 2*(6-4) + (9-7) = 8
        //         7 8 9           -1 0 1
        w   = pack9( 1,2,3, 4,5,6, 7,8,9);
        sob = pack9(-1,0,1, -2,0,2, -1,0,1);
        expected = 8;
        pulse_clr; send_beat(w, sob, 1); check_result("sobel");
        $display("Test 2 Sobel-X:         result = %0d (expected 8)", result);

        // ---- Test 3: extremes: 9 x (-128 * -128) = 147456 ----
        w  = pack9(-128,-128,-128,-128,-128,-128,-128,-128,-128);
        expected = 147456;
        pulse_clr; send_beat(w, w, 1); check_result("extreme+");
        $display("Test 3 max positive:    result = %0d (expected 147456)", result);

        // ---- Test 4: 9 x (-128 * 127) = -146304 ----
        kk = pack9(127,127,127,127,127,127,127,127,127);
        expected = -146304;
        pulse_clr; send_beat(w, kk, 1); check_result("extreme-");
        $display("Test 4 max negative:    result = %0d (expected -146304)", result);

        // ---- Test 5: 3 channels: ones*1 + ones*2 + ones*3 = 54 ----
        w = pack9(1,1,1,1,1,1,1,1,1);
        expected = 54;
        pulse_clr;
        send_beat(w, pack9(1,1,1,1,1,1,1,1,1), 0);
        send_beat(w, pack9(2,2,2,2,2,2,2,2,2), 0);
        send_beat(w, pack9(3,3,3,3,3,3,3,3,3), 1);
        check_result("3 channels");
        $display("Test 5 three channels:  result = %0d (expected 54)", result);

        // ---- Test 6: slide Sobel-X over a 6x6 image -> 4x4 output ----
        // image: brightness ramps left-to-right, ramping faster on lower rows
        // (values -60 .. 60), so the horizontal edge strength grows downwards.
        for (i = 0; i < 36; i = i + 1)
            img[i] = (i % 6) * ((i / 6) + 1) * 4 - 60;
        $display("Test 6 Sobel-X on 6x6 image (4x4 output):");
        for (r = 0; r < 4; r = r + 1) begin
            for (c = 0; c < 4; c = c + 1) begin
                w = img_window(r, c);
                expected = dot9(w, sob);
                pulse_clr; send_beat(w, sob, 1); check_result("image");
                $write("%6d", result);
            end
            $write("\n");
        end

        // ---- Test 7: 300 random output pixels, 1..16 random channels each ----
        for (i = 0; i < 300; i = i + 1) begin
            nch = 1 + ({$random} % 16);
            expected = 0;
            pulse_clr;
            for (ch = 0; ch < nch; ch = ch + 1) begin
                w  = {$random, $random, $random};
                kk = {$random, $random, $random};
                expected = expected + dot9(w, kk);
                send_beat(w, kk, ch == nch - 1);
            end
            check_result("random");
        end
        $display("Test 7 random:          300 pixels with 1-16 channels done");

        // ---- summary ----
        repeat (5) @(posedge clk);
        $display("==== %0d results checked, %0d out_valid pulses, %0d errors ====",
                 tests, pulses, errors);
        if (errors == 0 && pulses == tests) $display("*** TEST PASSED ***");
        else                                $display("*** TEST FAILED ***");
        $finish;
    end

endmodule
