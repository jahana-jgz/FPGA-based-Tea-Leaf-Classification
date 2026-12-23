//==============================================================================
// tb_tea_cnn_axi.v - test the AXI4-Lite wrapper the way the PYNQ ARM uses it
//
// Acts as the AXI master (like the Zynq M_AXI_GP0 port) and, for each image in
// images_q0.mem:
//   - writes the 12,288 bytes as 3,072 32-bit words to 0x4000..0x6FFF
//   - writes CTRL = 1, polls STATUS until done, reads SCORE0/1, CLASS, CYCLES
//   - compares with images_scores.mem (tea_int8_ref.py scores)
// Also checks: ID register, WSTRB byte masking into the image buffer, that a
// start while busy is ignored, the done flag clearing, and the COUNT register.
// The AW and W channels are driven in a different order on every write
// (AW first, W first, both together) and BREADY / RREADY are sometimes late,
// to exercise the handshakes.
//
// Default: 2 images (img010 -> ACCEPT, img050 -> REJECT), ~66 ms simulated.
// Vivado: set as top, Run Simulation, then "run 70ms".
//==============================================================================
`timescale 1ns / 1ps

module tb_tea_cnn_axi;
    parameter N_IMG    = 2;
    parameter IMG_FILE = "images_q0.mem";
    parameter SC_FILE  = "images_scores.mem";

    localparam CTRL = 15'h0000, STATUS = 15'h0004, SCORE0 = 15'h0008, SCORE1 = 15'h000C,
               CLASS = 15'h0010, CYCLES = 15'h0014, ID = 15'h0018, COUNT = 15'h001C,
               IMAGE = 15'h4000;

    reg clk = 0, aresetn = 0;
    always #5 clk = ~clk;                       // 100 MHz, like FCLK_CLK0

    reg  [14:0] awaddr = 0, araddr = 0;
    reg         awvalid = 0, wvalid = 0, bready = 0, arvalid = 0, rready = 0;
    reg  [31:0] wdata = 0;
    reg   [3:0] wstrb = 0;
    wire        awready, wready, bvalid, arready, rvalid;
    wire  [1:0] bresp, rresp;
    wire [31:0] rdata;

    tea_cnn_axi dut (
        .s_axi_aclk(clk), .s_axi_aresetn(aresetn),
        .s_axi_awaddr(awaddr), .s_axi_awprot(3'b000), .s_axi_awvalid(awvalid), .s_axi_awready(awready),
        .s_axi_wdata(wdata), .s_axi_wstrb(wstrb), .s_axi_wvalid(wvalid), .s_axi_wready(wready),
        .s_axi_bresp(bresp), .s_axi_bvalid(bvalid), .s_axi_bready(bready),
        .s_axi_araddr(araddr), .s_axi_arprot(3'b000), .s_axi_arvalid(arvalid), .s_axi_arready(arready),
        .s_axi_rdata(rdata), .s_axi_rresp(rresp), .s_axi_rvalid(rvalid), .s_axi_rready(rready)
    );

    integer errors = 0, wr_count = 0, rd_count = 0;

    // ---------------- AXI master tasks ----------------
    task axi_write(input [14:0] addr, input [31:0] data, input [3:0] strb);
        reg aw_done, w_done; integer mode;
        begin
            mode = wr_count % 3; wr_count = wr_count + 1;
            aw_done = 0; w_done = 0;
            @(posedge clk);
            if (mode != 1) begin awaddr <= addr; awvalid <= 1; end      // AW first or together
            if (mode != 0) begin wdata <= data; wstrb <= strb; wvalid <= 1; end
            if (mode == 0) begin
                @(posedge clk); while (!awready) @(posedge clk);
                awvalid <= 0; aw_done = 1;
                wdata <= data; wstrb <= strb; wvalid <= 1;
            end else if (mode == 1) begin
                @(posedge clk); while (!wready) @(posedge clk);
                wvalid <= 0; w_done = 1;
                awaddr <= addr; awvalid <= 1;
            end
            while (!(aw_done && w_done)) begin
                @(posedge clk);
                if (awvalid && awready) begin awvalid <= 0; aw_done = 1; end
                if (wvalid  && wready)  begin wvalid  <= 0; w_done  = 1; end
            end
            if (wr_count % 5 == 0) repeat (2) @(posedge clk);          // late BREADY
            bready <= 1;
            @(posedge clk); while (!bvalid) @(posedge clk);
            if (bresp !== 2'b00) begin
                errors = errors + 1; $display("ERROR: BRESP = %b at addr %h", bresp, addr);
            end
            bready <= 0;
        end
    endtask

    task axi_read(input [14:0] addr, output [31:0] data);
        begin
            rd_count = rd_count + 1;
            @(posedge clk);
            araddr <= addr; arvalid <= 1;
            @(posedge clk); while (!arready) @(posedge clk);
            arvalid <= 0;
            if (rd_count % 4 == 0) repeat (3) @(posedge clk);          // late RREADY
            rready <= 1;
            while (!rvalid) @(posedge clk);
            @(posedge clk);          // handshake happens on this edge
            data = rdata;
            rready <= 0;
            if (rresp !== 2'b00) begin
                errors = errors + 1; $display("ERROR: RRESP = %b at addr %h", rresp, addr);
            end
        end
    endtask

    task expect_reg(input [14:0] addr, input [31:0] exp, input [8*8-1:0] name);
        reg [31:0] v;
        begin
            axi_read(addr, v);
            if (v !== exp) begin
                errors = errors + 1;
                $display("ERROR: %0s = %h, expected %h", name, v, exp);
            end
        end
    endtask

    // ---------------- test ----------------
    reg  [7:0]  imgs   [0:N_IMG*12288-1];
    reg  [31:0] sc_exp [0:2*N_IMG-1];
    reg  [31:0] v, s0, s1, cls, cyc, st;
    integer n, i, polls, n_acc = 0;
    reg exp_cls;

    initial begin
        $timeformat(-3, 2, " ms", 10);
        $readmemh(IMG_FILE, imgs);
        $readmemh(SC_FILE,  sc_exp);
        if (^imgs[N_IMG*12288-1] === 1'bx || ^sc_exp[2*N_IMG-1] === 1'bx ||
            ^dut.u_cnn.u_conv3.w_rom[511] === 1'bx || ^dut.u_cnn.u_gapfc.b_rom[1] === 1'bx) begin
            $display("ERROR: a .mem file did not load (or N_IMG is larger than the files).");
            $display("*** TEST FAILED ***");
            $finish;
        end
        $display("==== tea_cnn_axi testbench: AXI4-Lite wrapper, %0d leaf images ====", N_IMG);
        repeat (5) @(posedge clk);
        aresetn <= 1;
        repeat (2) @(posedge clk);

        // 1. ID / idle status / count
        expect_reg(ID,     32'h7EA1_0001, "ID");
        expect_reg(STATUS, 32'h0,         "STATUS");
        expect_reg(COUNT,  32'h0,         "COUNT");
        $display("  ID, STATUS and COUNT after reset ok");

        // 2. WSTRB: only bytes 0 and 2 of the first word may change
        axi_write(IMAGE, 32'h11223344, 4'b1111);
        axi_write(IMAGE, 32'hAABBCCDD, 4'b0101);
        if (dut.u_cnn.img_buf[0] !== 8'hDD || dut.u_cnn.img_buf[1] !== 8'h33 ||
            dut.u_cnn.img_buf[2] !== 8'hBB || dut.u_cnn.img_buf[3] !== 8'h11) begin
            errors = errors + 1;
            $display("ERROR: WSTRB test, img_buf[0..3] = %h %h %h %h, expected DD 33 BB 11",
                     dut.u_cnn.img_buf[0], dut.u_cnn.img_buf[1], dut.u_cnn.img_buf[2], dut.u_cnn.img_buf[3]);
        end else
            $display("  WSTRB byte masking ok");
        // last word of the image window lands on bytes 12284..12287
        axi_write(IMAGE + 15'h2FFC, 32'h0A0B0C0D, 4'b1111);
        if (dut.u_cnn.img_buf[12284] !== 8'h0D || dut.u_cnn.img_buf[12287] !== 8'h0A) begin
            errors = errors + 1; $display("ERROR: last image word not written correctly");
        end else
            $display("  image byte order (little endian, CHW) ok");

        // 3. real images through AXI only
        for (n = 0; n < N_IMG; n = n + 1) begin
            for (i = 0; i < 3072; i = i + 1)
                axi_write(IMAGE + 4*i, {imgs[n*12288 + 4*i + 3], imgs[n*12288 + 4*i + 2],
                                        imgs[n*12288 + 4*i + 1], imgs[n*12288 + 4*i]}, 4'b1111);
            axi_write(CTRL, 32'h1, 4'b1111);
            axi_read(STATUS, st);
            if (st[0] !== 1'b1 || st[1] !== 1'b0 || st[3:2] !== 2'd1) begin
                errors = errors + 1; $display("ERROR: STATUS after start = %h (want busy, not done, stage 1)", st);
            end
            if (n == 0) begin
                axi_write(CTRL, 32'h1, 4'b1111);            // start while busy: must be ignored
                axi_read(CYCLES, v);
                if (v > 32'd200) begin
                    errors = errors + 1; $display("ERROR: start while busy restarted the CNN");
                end
            end
            // poll like the notebook does (every 100 us here to keep the log small)
            polls = 0;
            st = 0;
            while (!st[1]) begin
                #100000;
                axi_read(STATUS, st);
                polls = polls + 1;
            end
            axi_read(SCORE0, s0);
            axi_read(SCORE1, s1);
            axi_read(CLASS,  cls);
            axi_read(CYCLES, cyc);
            if (st[0] !== 1'b0) begin
                errors = errors + 1; $display("ERROR: STATUS = %h at done (busy still set)", st);
            end
            exp_cls = $signed(sc_exp[2*n+1]) > $signed(sc_exp[2*n]);
            if (s0 !== sc_exp[2*n] || s1 !== sc_exp[2*n+1] || cls !== {31'd0, exp_cls}) begin
                errors = errors + 1;
                $display("  image %0d: score0 = %0d  score1 = %0d  class = %0d   EXPECTED %0d  %0d  %0d   <-- MISMATCH",
                         n, $signed(s0), $signed(s1), cls, $signed(sc_exp[2*n]), $signed(sc_exp[2*n+1]), exp_cls);
            end else
                $display("  image %0d: score0 (ACCEPT) = %0d  score1 (REJECT) = %0d  class = %s  ok  (%0d cycles, %0d polls, at %t)",
                         n, $signed(s0), $signed(s1), cls[0] ? "REJECT" : "ACCEPT", cyc, polls, $time);
            if (cyc !== 32'd3244065) begin
                errors = errors + 1; $display("ERROR: CYCLES = %0d, expected 3244065", cyc);
            end
            if (!cls[0]) n_acc = n_acc + 1;
        end
        expect_reg(COUNT, N_IMG, "COUNT");
        expect_reg(STATUS, 32'h2, "STATUS");     // idle, done still set until next start

        $display("tea_cnn_axi: %0d images through AXI (%0d ACCEPT, %0d REJECT), %0d AXI writes, %0d AXI reads, %0d errors",
                 N_IMG, n_acc, N_IMG - n_acc, wr_count, rd_count, errors);
        if (errors == 0) $display("*** TEST PASSED ***"); else $display("*** TEST FAILED ***");
        $finish;
    end
endmodule
