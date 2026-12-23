//==============================================================================
// tb_int8_mac.v  -  Self-checking testbench for int8_mac
//
// A "golden model" (plain integer math) runs alongside the hardware.
// After every clock edge the testbench compares the two and counts errors.
// At the end it prints  "*** TEST PASSED ***"  or  "*** TEST FAILED ***".
//==============================================================================
`timescale 1ns / 1ps

module tb_int8_mac;

    // ---- DUT signals ----
    reg               clk = 1'b0;
    reg               rst = 1'b1;
    reg               en  = 1'b0;
    reg               clr = 1'b0;
    reg  signed [7:0] a   = 8'sd0;
    reg  signed [7:0] b   = 8'sd0;
    wire signed [31:0] acc;

    // ---- golden model and counters ----
    integer expected = 0;
    integer errors   = 0;
    integer checks   = 0;
    integer i;

    // ---- device under test ----
    int8_mac dut (
        .clk(clk), .rst(rst), .en(en), .clr(clr),
        .a(a), .b(b), .acc(acc)
    );

    // 100 MHz clock (10 ns period)
    always #5 clk = ~clk;

    // Golden model: same rules as the hardware, evaluated on the same edge
    always @(posedge clk) begin
        if (rst)       expected <= 0;
        else if (clr)  expected <= 0;
        else if (en)   expected <= expected + a * b;
    end

    // Compare on the falling edge (half a cycle after acc has updated)
    always @(negedge clk) begin
        if (!rst) begin
            checks = checks + 1;
            if (acc !== expected) begin
                errors = errors + 1;
                $display("ERROR @%0t ns: a=%0d b=%0d en=%b clr=%b  acc=%0d expected=%0d",
                         $time, a, b, en, clr, acc, expected);
            end
        end
    end

    // Helper: apply one set of inputs for one clock cycle
    // (inputs change on the falling edge so they are stable at the rising edge)
    task drive(input en_i, input clr_i, input signed [7:0] a_i, input signed [7:0] b_i);
        begin
            @(negedge clk);
            #1;
            en = en_i; clr = clr_i; a = a_i; b = b_i;
        end
    endtask

    initial begin
        $display("==== int8_mac testbench start ====");

        // 1) Reset for a few cycles
        rst = 1'b1;
        repeat (3) @(posedge clk);
        @(negedge clk); #1 rst = 1'b0;

        // 2) Simple dot product: 1*2 + 3*4 + 5*6 + 7*8 = 100
        drive(1, 0,  8'sd1,  8'sd2);
        drive(1, 0,  8'sd3,  8'sd4);
        drive(1, 0,  8'sd5,  8'sd6);
        drive(1, 0,  8'sd7,  8'sd8);
        drive(0, 0,  8'sd0,  8'sd0);           // idle: acc should stay 100
        @(negedge clk);
        $display("Dot product test: acc = %0d (expected 100)", acc);

        // 3) Enable low: inputs change but acc must hold
        drive(0, 0,  8'sd50, 8'sd50);
        drive(0, 0, -8'sd9,  8'sd9);

        // 4) Clear, then negative numbers: (-3)*4 + 5*(-6) + (-7)*(-8) = 14
        drive(0, 1,  8'sd0,  8'sd0);
        drive(1, 0, -8'sd3,  8'sd4);
        drive(1, 0,  8'sd5, -8'sd6);
        drive(1, 0, -8'sd7, -8'sd8);
        drive(0, 0,  8'sd0,  8'sd0);
        @(negedge clk);
        $display("Signed test:      acc = %0d (expected 14)", acc);

        // 5) Corner cases: -128*-128 = 16384, -128*127 = -16256, 127*127 = 16129
        drive(0, 1,  8'sd0, 8'sd0);
        drive(1, 0, -8'sd128, -8'sd128);
        drive(1, 0, -8'sd128,  8'sd127);
        drive(1, 0,  8'sd127,  8'sd127);
        drive(0, 0,  8'sd0,    8'sd0);
        @(negedge clk);
        $display("Corner test:      acc = %0d (expected 16257)", acc);

        // 6) clr has priority over en
        drive(1, 1,  8'sd10, 8'sd10);
        drive(0, 0,  8'sd0,  8'sd0);
        @(negedge clk);
        $display("Clear priority:   acc = %0d (expected 0)", acc);

        // 7) Long accumulation: 1000 x (-128 * -128) = 16,384,000 (needs > 16 bits)
        for (i = 0; i < 1000; i = i + 1)
            drive(1, 0, -8'sd128, -8'sd128);
        drive(0, 0, 8'sd0, 8'sd0);
        @(negedge clk);
        $display("Long accumulate:  acc = %0d (expected 16384000)", acc);

        // 8) 2000 random cycles with random en / clr
        for (i = 0; i < 2000; i = i + 1)
            drive(($random % 4) != 0, ($random % 16) == 0, $random, $random);

        // 9) Synchronous reset in the middle of accumulating
        drive(1, 0, 8'sd20, 8'sd20);
        @(negedge clk); #1 rst = 1'b1;
        @(negedge clk); #1 rst = 1'b0; en = 1'b0;
        @(negedge clk);
        $display("After reset:      acc = %0d (expected 0)", acc);

        // ---- summary ----
        repeat (2) @(negedge clk);
        $display("==== %0d checks, %0d errors ====", checks, errors);
        if (errors == 0) $display("*** TEST PASSED ***");
        else             $display("*** TEST FAILED ***");
        $finish;
    end

endmodule
