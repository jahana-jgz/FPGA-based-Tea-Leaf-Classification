//==============================================================================
// tea_cnn_axi.v  -  AXI4-Lite wrapper around tea_cnn for the PYNQ-Z2
// Project : Tea Leaf sorter, INT8 CNN accelerator (PYNQ-Z2 / XC7Z020)
//
// Lets the Zynq ARM (PYNQ / Python) drive the CNN through 32-bit register
// reads and writes on M_AXI_GP0. Plain Verilog-2001, so it can be dropped into
// a block design with "Add Module" (no IP packaging needed).
//
// Address map (byte offsets from the base address, 32 KB window):
//
//   0x0000  CTRL     W   bit0 = 1 -> start one inference (ignored while busy)
//   0x0004  STATUS   R   bit0 busy, bit1 done (sticky: set when the CNN
//                        finishes, cleared by the next start), bits 3:2 stage
//   0x0008  SCORE0   R   int32 ACCEPT score
//   0x000C  SCORE1   R   int32 REJECT score
//   0x0010  CLASS    R   bit0: 0 = ACCEPT, 1 = REJECT
//   0x0014  CYCLES   R   clocks from start to done (32.44 ms = 3,244,065 at 100 MHz)
//   0x0018  ID       R   0x7EA1_0001 (check that the right bitstream is loaded)
//   0x001C  COUNT    R   number of images finished since reset
//
//   0x4000 - 0x6FFF  IMAGE  W   the 12,288 input bytes, 4 per 32-bit word,
//                        little endian: the word at 0x4000 + 4*i holds image
//                        bytes 4i (bits 7:0) .. 4i+3 (bits 31:24).
//                        Byte order = q0 in CHW order (c*4096 + y*64 + x),
//                        q0 = pixel >> 1, exactly as tea_int8_ref.preprocess.
//                        WSTRB is honoured. Reads of this window return 0.
//
// Usage from the ARM: write 3,072 image words, write CTRL = 1, poll STATUS
// until bit1 (done) is 1, read SCORE0 / SCORE1 / CLASS / CYCLES.
//
// Every AXI write is acknowledged with OKAY. A write to the image window takes
// 5 extra clocks (the 4 bytes go into tea_cnn's 8-bit image port one by one).
//==============================================================================
`timescale 1ns / 1ps

module tea_cnn_axi #(
    parameter C_S_AXI_ADDR_WIDTH = 15,      // 32 KB
    parameter C_S_AXI_DATA_WIDTH = 32
) (
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 s_axi_aclk CLK" *)
    (* X_INTERFACE_PARAMETER = "ASSOCIATED_BUSIF s_axi, ASSOCIATED_RESET s_axi_aresetn" *)
    input  wire                              s_axi_aclk,
    (* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 s_axi_aresetn RST" *)
    (* X_INTERFACE_PARAMETER = "POLARITY ACTIVE_LOW" *)
    input  wire                              s_axi_aresetn,

    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi AWADDR" *)
    (* X_INTERFACE_PARAMETER = "PROTOCOL AXI4LITE, DATA_WIDTH 32, ADDR_WIDTH 15" *)
    input  wire [C_S_AXI_ADDR_WIDTH-1:0]     s_axi_awaddr,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi AWPROT" *)
    input  wire [2:0]                        s_axi_awprot,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi AWVALID" *)
    input  wire                              s_axi_awvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi AWREADY" *)
    output reg                               s_axi_awready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi WDATA" *)
    input  wire [C_S_AXI_DATA_WIDTH-1:0]     s_axi_wdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi WSTRB" *)
    input  wire [C_S_AXI_DATA_WIDTH/8-1:0]   s_axi_wstrb,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi WVALID" *)
    input  wire                              s_axi_wvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi WREADY" *)
    output reg                               s_axi_wready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi BRESP" *)
    output wire [1:0]                        s_axi_bresp,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi BVALID" *)
    output reg                               s_axi_bvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi BREADY" *)
    input  wire                              s_axi_bready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi ARADDR" *)
    input  wire [C_S_AXI_ADDR_WIDTH-1:0]     s_axi_araddr,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi ARPROT" *)
    input  wire [2:0]                        s_axi_arprot,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi ARVALID" *)
    input  wire                              s_axi_arvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi ARREADY" *)
    output reg                               s_axi_arready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi RDATA" *)
    output reg  [C_S_AXI_DATA_WIDTH-1:0]     s_axi_rdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi RRESP" *)
    output wire [1:0]                        s_axi_rresp,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi RVALID" *)
    output reg                               s_axi_rvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 s_axi RREADY" *)
    input  wire                              s_axi_rready
);

    localparam [31:0] ID_VALUE = 32'h7EA1_0001;
    localparam        N_IMG    = 12288;

    wire clk = s_axi_aclk;
    wire rst = ~s_axi_aresetn;

    assign s_axi_bresp = 2'b00;   // OKAY
    assign s_axi_rresp = 2'b00;

    // ------------------------------------------------------------------
    // The CNN
    // ------------------------------------------------------------------
    reg         img_we;
    reg  [13:0] img_waddr;
    reg   [7:0] img_wdata;
    reg         cnn_start;
    wire        cnn_busy, cnn_done, cnn_class;
    wire  [1:0] cnn_stage;
    wire signed [31:0] cnn_s0, cnn_s1;
    wire [31:0] cnn_cycles;

    tea_cnn u_cnn (
        .clk(clk), .rst(rst),
        .img_we(img_we), .img_waddr(img_waddr), .img_wdata(img_wdata),
        .start(cnn_start), .busy(cnn_busy), .done(cnn_done), .stage(cnn_stage),
        .score0(cnn_s0), .score1(cnn_s1), .class_id(cnn_class), .cycles(cnn_cycles)
    );

    reg        done_flag;
    reg [31:0] count;

    // ------------------------------------------------------------------
    // Write channel: take AW and W together (either may come first),
    // then do the register write or push up to 4 image bytes, then B.
    // ------------------------------------------------------------------
    reg                          aw_got, w_got;
    reg [C_S_AXI_ADDR_WIDTH-1:0] aw_addr;
    reg [31:0]                   w_data;
    reg  [3:0]                   w_strb;
    reg                          wr_exec;   // one clock: decode the write
    reg                          img_push;  // pushing bytes into img_buf
    reg  [1:0]                   byte_k;
    reg                          img_last;  // last byte written -> respond

    wire is_img = aw_addr[14];                     // 0x4000 .. 0x7FFF
    wire [13:0] img_base = {aw_addr[13:2], 2'b00}; // byte address of word

    always @(posedge clk) begin
        if (rst) begin
            s_axi_awready <= 0; s_axi_wready <= 0; s_axi_bvalid <= 0;
            aw_got <= 0; w_got <= 0; wr_exec <= 0; img_push <= 0; byte_k <= 0; img_last <= 0;
            aw_addr <= 0; w_data <= 0; w_strb <= 0;
            img_we <= 0; img_waddr <= 0; img_wdata <= 0;
            cnn_start <= 0;
        end else begin
            s_axi_awready <= 0;
            s_axi_wready  <= 0;
            img_we        <= 0;
            cnn_start     <= 0;
            wr_exec       <= 0;
            img_last      <= 0;

            // address and data handshakes (one cycle READY pulses)
            if (!aw_got && s_axi_awvalid && !s_axi_awready) begin
                s_axi_awready <= 1; aw_got <= 1; aw_addr <= s_axi_awaddr;
            end
            if (!w_got && s_axi_wvalid && !s_axi_wready) begin
                s_axi_wready <= 1; w_got <= 1; w_data <= s_axi_wdata; w_strb <= s_axi_wstrb;
            end

            // both halves in, nothing in progress -> execute
            if (aw_got && w_got && !wr_exec && !img_push && !img_last && !s_axi_bvalid) begin
                wr_exec <= 1;
            end

            if (wr_exec) begin
                if (is_img) begin
                    img_push <= 1; byte_k <= 0;
                end else begin
                    if (aw_addr[7:2] == 6'd0 && w_strb[0] && w_data[0])
                        cnn_start <= 1;        // tea_cnn ignores it if busy
                    s_axi_bvalid <= 1;
                end
            end

            if (img_push) begin
                img_waddr <= img_base + byte_k;
                img_wdata <= w_data[8*byte_k +: 8];
                img_we    <= w_strb[byte_k] && (img_base + byte_k < N_IMG);
                byte_k    <= byte_k + 1;
                if (byte_k == 2'd3) begin
                    img_push <= 0; img_last <= 1;
                end
            end
            // respond one clock later, when the last byte is in the BRAM
            if (img_last) s_axi_bvalid <= 1;

            if (s_axi_bvalid && s_axi_bready) begin
                s_axi_bvalid <= 0; aw_got <= 0; w_got <= 0;
            end
        end
    end

    // ------------------------------------------------------------------
    // Status bookkeeping
    // ------------------------------------------------------------------
    always @(posedge clk) begin
        if (rst) begin
            done_flag <= 0; count <= 0;
        end else begin
            if (cnn_start && !cnn_busy) done_flag <= 0;
            if (cnn_done) begin
                done_flag <= 1; count <= count + 1;
            end
        end
    end

    // ------------------------------------------------------------------
    // Read channel
    // ------------------------------------------------------------------
    always @(posedge clk) begin
        if (rst) begin
            s_axi_arready <= 0; s_axi_rvalid <= 0; s_axi_rdata <= 0;
        end else begin
            s_axi_arready <= 0;
            if (s_axi_arvalid && !s_axi_arready && !s_axi_rvalid) begin
                s_axi_arready <= 1;
                s_axi_rvalid  <= 1;
                if (s_axi_araddr[14])
                    s_axi_rdata <= 32'd0;
                else case (s_axi_araddr[7:2])
                    6'd0: s_axi_rdata <= 32'd0;
                    6'd1: s_axi_rdata <= {28'd0, cnn_stage, done_flag, cnn_busy};
                    6'd2: s_axi_rdata <= cnn_s0;
                    6'd3: s_axi_rdata <= cnn_s1;
                    6'd4: s_axi_rdata <= {31'd0, cnn_class};
                    6'd5: s_axi_rdata <= cnn_cycles;
                    6'd6: s_axi_rdata <= ID_VALUE;
                    6'd7: s_axi_rdata <= count;
                    default: s_axi_rdata <= 32'd0;
                endcase
            end else if (s_axi_rvalid && s_axi_rready) begin
                s_axi_rvalid <= 0;
            end
        end
    end

endmodule
