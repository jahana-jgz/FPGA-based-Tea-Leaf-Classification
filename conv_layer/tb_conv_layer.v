//==============================================================================
// tb_conv_layer.v - self-checking testbench for conv_layer.v
//
// Runs one real layer of the trained tea leaf model through conv_layer and
// compares EVERY output pixel with the Python reference (tea_int8_ref.py):
//   out_acc  (int32 accumulator incl. bias) == convN_acc.mem
//   out_data (after requant + ReLU)         == convN_out.mem
//   out_addr comes in order 0,1,2,... and every pixel appears exactly once.
//
// Default = layer 1 (3 -> 8 channels, 64x64, input = input_q0.mem).
// Layer 2: IC=8,  OC=16, H=32, IN_FILE="pool1.mem", L="conv2"
// Layer 3: IC=16, OC=32, H=16, IN_FILE="pool2.mem", L="conv3"
//
// File names have no folder: in Vivado add all the .mem files to the project
// (see VIVADO_SIMULATION_STEPS.md) and Vivado copies them next to the
// simulator. With another simulator, run it from a folder holding the files.
//==============================================================================
`timescale 1ns / 1ps

module tb_conv_layer;
    parameter IC = 3, OC = 8, H = 64;
    parameter IN_FILE = "input_q0.mem";
    parameter L       = "conv1";

    localparam NIN  = IC*H*H;
    localparam NOUT = OC*H*H;

    reg clk = 0, rst = 1, start = 0;
    always #5 clk = ~clk;                // 100 MHz

    wire                      busy, done, out_valid;
    wire [$clog2(NIN)-1:0]    in_addr;
    reg  [7:0]                in_data;
    wire [$clog2(NOUT)-1:0]   out_addr;
    wire [7:0]                out_data;
    wire signed [31:0]        out_acc;

    conv_layer #(
        .IC(IC), .OC(OC), .H(H),
        .W_FILE({L, "_w.mem"}), .B_FILE({L, "_b.mem"}),
        .M_FILE({L, "_M.mem"}), .S_FILE({L, "_S.mem"})
    ) dut (
        .clk(clk), .rst(rst), .start(start), .busy(busy), .done(done),
        .in_addr(in_addr), .in_data(in_data),
        .out_valid(out_valid), .out_addr(out_addr), .out_data(out_data), .out_acc(out_acc)
    );

    // ---- input feature map: a BRAM with 1-clock read latency ----
    reg [7:0]  x_mem   [0:NIN-1];
    reg [31:0] acc_exp [0:NOUT-1];
    reg [7:0]  out_exp [0:NOUT-1];
    always @(posedge clk) in_data <= x_mem[in_addr];

    integer errors = 0, count = 0, n_done = 0;
    integer t_start, t_done;

    // ---- check every output pixel as it comes out ----
    always @(posedge clk) begin
        if (out_valid) begin
            if (^{out_addr, out_acc, out_data} === 1'bx ||
                out_addr !== count[$clog2(NOUT)-1:0] ||
                out_acc  !== $signed(acc_exp[count]) ||
                out_data !== out_exp[count]) begin
                errors = errors + 1;
                if (errors <= 10)
                    $display("MISMATCH #%0d (oc=%0d y=%0d x=%0d): addr=%0d acc=%0d exp=%0d  out=%0d exp=%0d",
                             count, count/(H*H), (count/H)%H, count%H, out_addr,
                             out_acc, $signed(acc_exp[count]), out_data, out_exp[count]);
            end
            count = count + 1;
        end
        if (done) n_done = n_done + 1;
    end

    initial begin
        $readmemh(IN_FILE, x_mem);
        $readmemh({L, "_acc.mem"}, acc_exp);
        $readmemh({L, "_out.mem"}, out_exp);
        if (^x_mem[0] === 1'bx || ^acc_exp[NOUT-1] === 1'bx || ^out_exp[NOUT-1] === 1'bx ||
            ^dut.w_rom[OC*IC-1] === 1'bx || ^dut.s_rom[OC-1] === 1'bx) begin
            $display("ERROR: a .mem file did not load. Are all .mem files added to the project?");
            $display("*** TEST FAILED ***");
            $finish;
        end
        $display("==== conv_layer testbench: %s  (%0d -> %0d channels, %0dx%0d) ====", L, IC, OC, H, H);
        repeat (3) @(posedge clk);
        rst <= 0;
        @(posedge clk);
        start <= 1; t_start = $time;
        @(posedge clk);
        start <= 0;
        @(posedge done); t_done = $time;
        repeat (5) @(posedge clk);
        if (count != NOUT) begin
            errors = errors + 1;
            $display("ERROR: got %0d output pixels, expected %0d", count, NOUT);
        end
        if (n_done != 1) begin
            errors = errors + 1;
            $display("ERROR: done pulsed %0d times", n_done);
        end
        $display("%s: %0d output pixels checked, %0d errors, %0d clock cycles (%0.2f ms at 100 MHz)",
                 L, count, errors, (t_done - t_start)/10, (t_done - t_start)/1.0e6);
        if (errors == 0) $display("*** TEST PASSED ***"); else $display("*** TEST FAILED ***");
        $finish;
    end

    // safety net: stop if done never comes
    initial begin
        #(20 * 10 * 9 * IC * OC * H * H);
        $display("ERROR: timeout, done never pulsed (%0d pixels seen)", count);
        $display("*** TEST FAILED ***");
        $finish;
    end
endmodule
