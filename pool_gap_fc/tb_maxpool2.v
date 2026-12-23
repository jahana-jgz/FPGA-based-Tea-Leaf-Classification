//==============================================================================
// tb_maxpool2.v - self-checking testbench for maxpool2.v
//
// Checks all three pooling layers of the tea leaf model in one run, each
// against the Python reference (tea_int8_ref.py):
//   pool1: conv1_out.mem (8 x 64x64)  -> pool1.mem (8 x 32x32)
//   pool2: conv2_out.mem (16 x 32x32) -> pool2.mem (16 x 16x16)
//   pool3: conv3_out.mem (32 x 16x16) -> pool3.mem (32 x 8x8)
// Every pooled pixel's out_data must match, and out_addr must come in
// order 0,1,2,... (same CHW order as the .mem files and as conv_layer).
//
// Pixels are fed in CHW order like conv_layer sends them, but with random
// gaps between them (sometimes back-to-back, sometimes idle clocks), so the
// block is tested with irregular timing too.
//
// File names have no folder: add all .mem files to the Vivado project
// (see VIVADO_SIMULATION_STEPS.md).
//==============================================================================
`timescale 1ns / 1ps

module tb_maxpool2;
    reg clk = 0, rst = 1;
    always #5 clk = ~clk;                   // 100 MHz

    wire [2:0] finished, passed;

    pool_check #(.C(8),  .H(64), .ID(1), .IN_FILE("conv1_out.mem"), .EXP_FILE("pool1.mem"), .SEED(11))
        t1 (.clk(clk), .rst(rst), .finished(finished[0]), .passed(passed[0]));
    pool_check #(.C(16), .H(32), .ID(2), .IN_FILE("conv2_out.mem"), .EXP_FILE("pool2.mem"), .SEED(22))
        t2 (.clk(clk), .rst(rst), .finished(finished[1]), .passed(passed[1]));
    pool_check #(.C(32), .H(16), .ID(3), .IN_FILE("conv3_out.mem"), .EXP_FILE("pool3.mem"), .SEED(33))
        t3 (.clk(clk), .rst(rst), .finished(finished[2]), .passed(passed[2]));

    initial begin
        $display("==== maxpool2 testbench: pool1, pool2, pool3 ====");
        repeat (3) @(posedge clk);
        rst <= 0;
        wait (&finished);
        repeat (2) @(posedge clk);
        if (&passed) $display("*** TEST PASSED ***"); else $display("*** TEST FAILED ***");
        $finish;
    end

    initial begin
        #2_000_000;                          // 2 ms safety net
        $display("ERROR: timeout (finished = %b)", finished);
        $display("*** TEST FAILED ***");
        $finish;
    end
endmodule

// One pooling layer: feeds IN_FILE through a maxpool2 and checks against EXP_FILE.
module pool_check #(
    parameter C = 8, H = 64, ID = 1, SEED = 1,
    parameter IN_FILE = "conv1_out.mem", EXP_FILE = "pool1.mem"
) (
    input  wire clk, rst,
    output reg  finished = 0,
    output reg  passed = 0
);
    localparam NIN  = C*H*H;
    localparam NOUT = C*(H/2)*(H/2);
    localparam AWI  = $clog2(NIN);
    localparam AWO  = $clog2(NOUT);

    reg  [7:0] x_mem   [0:NIN-1];
    reg  [7:0] out_exp [0:NOUT-1];

    reg            in_valid = 0, in_done = 0;
    reg  [AWI-1:0] in_addr  = 0;
    reg      [7:0] in_data  = 0;
    wire           out_valid, out_done;
    wire [AWO-1:0] out_addr;
    wire     [7:0] out_data;

    maxpool2 #(.C(C), .H(H)) dut (
        .clk(clk), .rst(rst),
        .in_valid(in_valid), .in_addr(in_addr), .in_data(in_data), .in_done(in_done),
        .out_valid(out_valid), .out_addr(out_addr), .out_data(out_data), .out_done(out_done)
    );

    integer errors = 0, count = 0, i, seed = SEED, n_done = 0;

    always @(posedge clk) begin
        if (out_valid) begin
            if (^{out_addr, out_data} === 1'bx ||
                out_addr !== count[AWO-1:0] || out_data !== out_exp[count]) begin
                errors = errors + 1;
                if (errors <= 10)
                    $display("pool%0d MISMATCH #%0d (c=%0d y=%0d x=%0d): addr=%0d out=%0d exp=%0d",
                             ID, count, count/((H/2)*(H/2)), (count/(H/2))%(H/2), count%(H/2),
                             out_addr, out_data, out_exp[count]);
            end
            count = count + 1;
        end
        if (out_done) begin
            n_done = n_done + 1;
            if (count != NOUT) begin
                errors = errors + 1;
                $display("pool%0d ERROR: out_done came after %0d pixels, expected %0d", ID, count, NOUT);
            end
        end
    end

    initial begin
        $readmemh(IN_FILE, x_mem);
        $readmemh(EXP_FILE, out_exp);
        if (^x_mem[NIN-1] === 1'bx || ^out_exp[NOUT-1] === 1'bx) begin
            $display("pool%0d ERROR: %s or %s did not load. Are all .mem files added to the project?",
                     ID, IN_FILE, EXP_FILE);
            errors = errors + 1;
        end
        @(negedge rst);
        @(posedge clk);
        for (i = 0; i < NIN; i = i + 1) begin
            in_valid <= 1; in_addr <= i; in_data <= x_mem[i];
            @(posedge clk);
            in_valid <= 0; in_data <= 8'hxx;            // data is junk between pixels
            if ($random(seed) & 1)                       // random 0..3 idle clocks
                repeat ($random(seed) & 3) @(posedge clk);
        end
        in_done <= 1;
        @(posedge clk);
        in_done <= 0;
        repeat (3) @(posedge clk);
        if (count != NOUT) begin
            errors = errors + 1;
            $display("pool%0d ERROR: got %0d output pixels, expected %0d", ID, count, NOUT);
        end
        if (n_done != 1) begin
            errors = errors + 1;
            $display("pool%0d ERROR: out_done pulsed %0d times", ID, n_done);
        end
        $display("pool%0d: %0d -> %0d channels %0dx%0d -> %0dx%0d, %0d pooled pixels checked, %0d errors",
                 ID, C, C, H, H, H/2, H/2, count, errors);
        passed   = (errors == 0);
        finished = 1;
    end
endmodule
