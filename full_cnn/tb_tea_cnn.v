//==============================================================================
// tb_tea_cnn.v - self-checking testbench for the complete CNN (tea_cnn.v)
//
// 1. Writes the test image (input_q0.mem) into the CNN through its image
//    load port, exactly as the ARM / AXI wrapper will do on the PYNQ-Z2.
// 2. Pulses start and lets the whole network run on its own.
// 3. Checks EVERY value of EVERY layer against the Python reference
//    (tea_int8_ref.py), in the order it is produced:
//      conv1 acc + out (32,768)  pool1 (8,192)
//      conv2 acc + out (16,384)  pool2 (4,096)
//      conv3 acc + out  (8,192)  pool3 (2,048)
//      GAP (32)   scores + class (scores.mem; the test image is REJECT)
//    so if something is wrong you see the first layer where it goes wrong.
//
// All .mem files are found by name: add them to the Vivado project
// (see VIVADO_SIMULATION_STEPS.md).
// Simulated time: ~32.4 ms (3.24 M clocks at 100 MHz).
//==============================================================================
`timescale 1ns / 1ps

module tb_tea_cnn;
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

    // ---- one checker per layer output, tapped inside the design ----
    stream_check #(.N(32768), .AW(15), .HAS_ACC(1), .NAME("conv1"),
                   .OUT_FILE("conv1_out.mem"), .ACC_FILE("conv1_acc.mem")) chk_c1 (
        .clk(clk), .valid(dut.c1_ov), .addr(dut.c1_oa), .data(dut.c1_od), .acc(dut.c1_acc));
    stream_check #(.N(8192),  .AW(13), .HAS_ACC(0), .NAME("pool1"),
                   .OUT_FILE("pool1.mem")) chk_p1 (
        .clk(clk), .valid(dut.p1_ov), .addr(dut.p1_oa), .data(dut.p1_od), .acc(32'd0));
    stream_check #(.N(16384), .AW(14), .HAS_ACC(1), .NAME("conv2"),
                   .OUT_FILE("conv2_out.mem"), .ACC_FILE("conv2_acc.mem")) chk_c2 (
        .clk(clk), .valid(dut.c2_ov), .addr(dut.c2_oa), .data(dut.c2_od), .acc(dut.c2_acc));
    stream_check #(.N(4096),  .AW(12), .HAS_ACC(0), .NAME("pool2"),
                   .OUT_FILE("pool2.mem")) chk_p2 (
        .clk(clk), .valid(dut.p2_ov), .addr(dut.p2_oa), .data(dut.p2_od), .acc(32'd0));
    stream_check #(.N(8192),  .AW(13), .HAS_ACC(1), .NAME("conv3"),
                   .OUT_FILE("conv3_out.mem"), .ACC_FILE("conv3_acc.mem")) chk_c3 (
        .clk(clk), .valid(dut.c3_ov), .addr(dut.c3_oa), .data(dut.c3_od), .acc(dut.c3_acc));
    stream_check #(.N(2048),  .AW(11), .HAS_ACC(0), .NAME("pool3"),
                   .OUT_FILE("pool3.mem")) chk_p3 (
        .clk(clk), .valid(dut.p3_ov), .addr(dut.p3_oa), .data(dut.p3_od), .acc(32'd0));
    stream_check #(.N(32),    .AW(5),  .HAS_ACC(0), .NAME("gap"),
                   .OUT_FILE("gap.mem")) chk_g (
        .clk(clk), .valid(dut.g_valid), .addr(dut.g_ch), .data(dut.g_data), .acc(32'd0));

    // ---- stimulus ----
    reg  [7:0]  img     [0:12287];
    reg  [31:0] sc_exp  [0:1];
    integer i, errors = 0, n_done = 0;
    integer t_start, t_done;

    always @(posedge clk) begin
        if (done) n_done = n_done + 1;
        if (dut.p1_done) $display("  %t  layer 1 finished (conv1 + pool1)", $time);
        if (dut.p2_done) $display("  %t  layer 2 finished (conv2 + pool2)", $time);
        if (dut.p3_done) $display("  %t  layer 3 finished (conv3 + pool3)", $time);
    end

    initial begin
        $timeformat(-3, 2, " ms", 10);
        $readmemh("input_q0.mem", img);
        $readmemh("scores.mem",   sc_exp);
        if (^img[12287] === 1'bx || ^sc_exp[1] === 1'bx ||
            ^dut.u_conv1.w_rom[23]  === 1'bx || ^dut.u_conv1.s_rom[7]  === 1'bx ||
            ^dut.u_conv2.w_rom[127] === 1'bx || ^dut.u_conv2.s_rom[15] === 1'bx ||
            ^dut.u_conv3.w_rom[511] === 1'bx || ^dut.u_conv3.s_rom[31] === 1'bx ||
            ^dut.u_gapfc.w_rom[63]  === 1'bx || ^dut.u_gapfc.b_rom[1]  === 1'bx) begin
            $display("ERROR: a .mem file did not load. Are all .mem files added to the project?");
            $display("*** TEST FAILED ***");
            $finish;
        end
        $display("==== tea_cnn testbench: full CNN on input_q0.mem ====");
        repeat (3) @(posedge clk);
        rst <= 0;
        @(posedge clk);

        // load the image through the host port, one byte per clock
        for (i = 0; i < 12288; i = i + 1) begin
            img_we <= 1; img_waddr <= i; img_wdata <= img[i];
            @(posedge clk);
        end
        img_we <= 0;
        @(posedge clk);
        $display("  image loaded (12288 bytes), starting the CNN");

        start <= 1; t_start = $time;
        @(posedge clk);
        start <= 0;
        @(posedge done); t_done = $time;
        @(posedge clk);

        $display("  %t  done: score0 (ACCEPT) = %0d  score1 (REJECT) = %0d  class = %s",
                 $time, score0, score1, class_id ? "REJECT" : "ACCEPT");
        if (score0 !== $signed(sc_exp[0]) || score1 !== $signed(sc_exp[1]) ||
            class_id !== ($signed(sc_exp[1]) > $signed(sc_exp[0]))) begin
            errors = errors + 1;
            $display("SCORE MISMATCH: expected score0 = %0d  score1 = %0d",
                     $signed(sc_exp[0]), $signed(sc_exp[1]));
        end
        repeat (5) @(posedge clk);
        if (n_done != 1)  begin errors = errors + 1; $display("ERROR: done pulsed %0d times", n_done); end
        if (busy)         begin errors = errors + 1; $display("ERROR: busy still high after done"); end

        errors = errors + chk_c1.errors + chk_p1.errors + chk_c2.errors + chk_p2.errors
                        + chk_c3.errors + chk_p3.errors + chk_g.errors;
        $display("Summary:");
        chk_c1.report; chk_p1.report; chk_c2.report; chk_p2.report;
        chk_c3.report; chk_p3.report; chk_g.report;
        $display("  scores/class checked; %0d clock cycles from start to done (%0.2f ms at 100 MHz), cycles register = %0d",
                 (t_done - t_start)/10, (t_done - t_start)/1.0e6, cycles);
        $display("tea_cnn: %0d errors", errors);
        if (errors == 0) $display("*** TEST PASSED ***"); else $display("*** TEST FAILED ***");
        $finish;
    end

    initial begin
        #40_000_000;                            // 40 ms safety net
        $display("ERROR: timeout, done never pulsed (stage = %0d)", stage);
        $display("*** TEST FAILED ***");
        $finish;
    end
endmodule

//------------------------------------------------------------------------------
// stream_check: compares a valid/addr/data(/acc) stream with a .mem file.
// Values must come in address order 0, 1, 2, ... and each exactly once.
//------------------------------------------------------------------------------
module stream_check #(
    parameter N = 16,
    parameter AW = 4,
    parameter HAS_ACC = 0,
    parameter NAME = "layer",
    parameter OUT_FILE = "out.mem",
    parameter ACC_FILE = "acc.mem"
) (
    input wire               clk,
    input wire               valid,
    input wire [AW-1:0]      addr,
    input wire [7:0]         data,
    input wire signed [31:0] acc
);
    reg [7:0]  out_exp [0:N-1];
    reg [31:0] acc_exp [0:N-1];
    integer errors = 0, count = 0;

    initial begin
        $readmemh(OUT_FILE, out_exp);
        if (HAS_ACC) $readmemh(ACC_FILE, acc_exp);
        #1;
        if (^out_exp[N-1] === 1'bx || (HAS_ACC && ^acc_exp[N-1] === 1'bx)) begin
            $display("ERROR: %s: %s%s did not load. Is it added to the project?",
                     NAME, OUT_FILE, HAS_ACC ? " or its _acc.mem" : "");
            errors = errors + 1;
        end
    end

    always @(posedge clk) begin
        if (valid) begin
            if (count >= N || ^{addr, data} === 1'bx ||
                addr !== count[AW-1:0] || data !== out_exp[count] ||
                (HAS_ACC && acc !== $signed(acc_exp[count]))) begin
                errors = errors + 1;
                if (errors <= 10) begin
                    if (HAS_ACC)
                        $display("MISMATCH %s #%0d: addr=%0d data=%0d exp=%0d  acc=%0d exp=%0d",
                                 NAME, count, addr, data, out_exp[count], acc, $signed(acc_exp[count]));
                    else
                        $display("MISMATCH %s #%0d: addr=%0d data=%0d exp=%0d",
                                 NAME, count, addr, data, out_exp[count]);
                end
            end
            count = count + 1;
        end
    end

    task report;
        begin
            if (count != N) begin
                errors = errors + 1;
                $display("  %s: got %0d values, expected %0d  <-- ERROR", NAME, count, N);
            end else
                $display("  %s: %0d values checked%s, %0d errors", NAME, count,
                         HAS_ACC ? " (data + accumulator)" : "", errors);
        end
    endtask
endmodule
