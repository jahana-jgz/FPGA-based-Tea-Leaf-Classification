# Running the Tea Leaf CNN on the PYNQ-Z2

This is step 4: the verified `tea_cnn` goes onto the board behind an AXI4-Lite wrapper, and a
Jupyter notebook on the board sends it leaf images and reads back ACCEPT / REJECT.

```
 ARM (PYNQ, Python)  --M_AXI_GP0-->  AXI interconnect  -->  tea_cnn_axi  -->  tea_cnn
   notebook writes image bytes, CTRL=1, polls STATUS, reads SCORE0/1, CLASS, CYCLES
```

## Files

| File | What it is |
|------|------------|
| `pynq/rtl/tea_cnn_axi.v` | AXI4-Lite wrapper (new **design source**, the top of the PL logic) |
| `pynq/rtl/tb_tea_cnn_axi.v` | testbench that drives the wrapper through AXI like the ARM does (**simulation source**) |
| `pynq/board/` | everything for the board except the bitstream: `tea_cnn_pynq.ipynb`, `tea_int8_ref.py`, `tea_int8_model.npz`, `test_images.zip` |
| `pynq/sim/tb_tea_cnn_axi_iverilog.log` | the passing simulation log |

Register map (byte offsets from the base address, normally `0x4000_0000`):

| Offset | Name | Access | Meaning |
|--------|------|--------|---------|
| 0x00 | CTRL | W | bit0 = 1 starts one image (ignored while busy) |
| 0x04 | STATUS | R | bit0 busy, bit1 done (set at the end, cleared by the next start), bits 3:2 stage |
| 0x08 | SCORE0 | R | int32 ACCEPT score |
| 0x0C | SCORE1 | R | int32 REJECT score |
| 0x10 | CLASS | R | 0 = ACCEPT, 1 = REJECT |
| 0x14 | CYCLES | R | clocks from start to done (3,244,065) |
| 0x18 | ID | R | `0x7EA10001`, to check the right bitstream is loaded |
| 0x1C | COUNT | R | images finished since reset |
| 0x4000-0x6FFF | IMAGE | W | 12,288 image bytes, 4 per word, little endian, CHW order (q0 = pixel >> 1) |

---

## Part A. (Optional) simulate the wrapper in your existing project

You can do this in `D:/Xilinx/tea_leaf_test`, where everything else already simulates.

1. **Add Sources > Add or create design sources** > `tea_cnn_axi.v`.
2. **Add Sources > Add or create simulation sources** > `tb_tea_cnn_axi.v`.
   (`images_q0.mem` and `images_scores.mem` are already there from `tb_tea_cnn_images`.)
3. Right-click `tb_tea_cnn_axi` under Simulation Sources > **Set as Top**.
4. **Run Simulation > Run Behavioral Simulation**, then in the Tcl console: `run 70ms`.
5. Expected end of the log:

```
  image 0: score0 (ACCEPT) = 5013  score1 (REJECT) = -8759  class = ACCEPT  ok  (3244065 cycles, ...)
  image 1: score0 (ACCEPT) = -2364  score1 (REJECT) = 454  class = REJECT  ok  (3244065 cycles, ...)
tea_cnn_axi: 2 images through AXI (1 ACCEPT, 1 REJECT), ... 0 errors
*** TEST PASSED ***
```

---

## Part B. Build the bitstream (Vivado 2022.1)

Use a **new project** for the hardware build, so the simulation project stays as it is.

### B1. Create the project for the PYNQ-Z2 board

1. **File > Project > New** > Next > name `tea_cnn_pynq`, location e.g. `D:/Xilinx` > **RTL Project**,
   tick *Do not specify sources at this time* > Next.
2. In **Default Part** click the **Boards** tab, click **Refresh** (bottom left) if the list is old,
   search `pynq`, select **PYNQ-Z2** (vendor tul.com.tw) and click the download icon next to it if it
   shows one. Next > Finish.
   - If PYNQ-Z2 does not appear: download the PYNQ-Z2 board files from TUL (link on
     https://www.pynq.io/boards.html), unzip the `pynq-z2` folder into
     `<Vivado install>/2022.1/data/boards/board_files/`, restart Vivado, and repeat.
   - The board files give the correct DDR, clock and MIO settings for the Zynq. Without them the
     board will not boot the design, so do not pick the bare `xc7z020clg400-1` part.

### B2. Add the sources

**Add Sources > Add or create design sources > Add Files**, tick **Copy sources into project**, and add:

- RTL: `tea_cnn_axi.v`, `tea_cnn.v`, `conv_layer.v`, `conv3x3.v`, `int8_mac.v`, `maxpool2.v`, `gap_fc.v`
- Weights (from `cnn/tea_cnn_export/mem/`), all 14 files:
  `conv1_w.mem conv1_b.mem conv1_M.mem conv1_S.mem conv2_w.mem conv2_b.mem conv2_M.mem conv2_S.mem
  conv3_w.mem conv3_b.mem conv3_M.mem conv3_S.mem fc_w.mem fc_b.mem`

The weight files **must be design sources** (not only simulation sources), because synthesis reads
them with `$readmemh` to fill the weight ROMs. In the Sources window they appear under
*Memory Initialization Files*.

### B3. Block design

1. **IP INTEGRATOR > Create Block Design**, name `tea_bd` > OK.
2. Add the Zynq: in the **Diagram** tab, click the **+** button in the small toolbar along the
   top of the diagram (or the blue **+** in the middle of the empty canvas, or right-click the
   canvas > **Add IP...**, or press **Ctrl+I**). Type `zynq` in the search box and double-click
   **ZYNQ7 Processing System**.
3. Click **Run Block Automation** (green banner) > OK. This applies the PYNQ-Z2 preset
   (DDR, UART, Ethernet, SD) and connects DDR and FIXED_IO.
4. Right-click on the empty canvas > **Add Module...** > select `tea_cnn_axi` > OK.
   A block `tea_cnn_axi_0` appears with an `s_axi` port, `s_axi_aclk` and `s_axi_aresetn`.
5. Click **Run Connection Automation**, tick **All Automation** > OK. Vivado connects `s_axi` to
   `M_AXI_GP0` through an AXI interconnect, the clock to `FCLK_CLK0` (100 MHz) and adds a
   Processor System Reset for `s_axi_aresetn`.
6. Open the **Address Editor** tab: `tea_cnn_axi_0 / s_axi` should be at **0x4000_0000**, range 32K (64K is also fine).
   If it says *unassigned*, right-click > **Assign**. (The notebook reads the address from the
   `.hwh`, so a different address also works.)
7. **Validate Design** (F6). It should report no errors.
8. In the Sources window right-click `tea_bd` > **Create HDL Wrapper** > *Let Vivado manage* > OK.
   Right-click `tea_bd_wrapper` > **Set as Top**.
9. Right-click `tea_bd` > **Generate Output Products** > set *Synthesis Options* to **Global** >
   Generate. (Global synthesis keeps the `.mem` files visible to the CNN's ROMs.)

### B4. Generate the bitstream

1. **PROGRAM AND DEBUG > Generate Bitstream** > Yes (runs synthesis and implementation). Expect
   10 to 30 minutes.
2. When it finishes, check three things before going to the board:
   - **Synthesis messages**: there must be **no** warning like *could not open $readmem data file*
     or *Synth 8-4445*. If there is, the weight ROMs would be empty and every score wrong: go back
     to B2 and add the `.mem` files as design sources.
   - **Report Timing Summary**: *WNS* must be **0 or positive** (all timing met at 100 MHz).
     If WNS is negative, open the ZYNQ7 block > **Clock Configuration > PL Fabric Clocks** and set
     `FCLK_CLK0` to **50 MHz**, then regenerate. The notebook reads the real clock and converts
     cycles to ms for you, so nothing else changes (one image then takes about 65 ms).
   - **Report Utilization**: expect roughly 7 to 10 BRAM36 and up to about 35 DSP48 out of 140 and 220.

### B5. Collect the two overlay files

| Vivado output | Copy to the board as |
|---------------|----------------------|
| `tea_cnn_pynq.runs/impl_1/tea_bd_wrapper.bit` | `tea_cnn.bit` |
| `tea_cnn_pynq.gen/sources_1/bd/tea_bd/hw_handoff/tea_bd.hwh` | `tea_cnn.hwh` |

The two files **must have the same base name** and sit in the same folder: PYNQ reads the `.hwh`
to learn the address of `tea_cnn_axi_0` and the clock settings.

---

## Part C. Set up the PYNQ-Z2 board

1. **SD card image.** Download the latest **PYNQ-Z2** image from https://www.pynq.io/boards.html
   (v3.1 at the time of writing; v3.0.1 also works). Write it to a micro SD card (8 GB or more)
   with balenaEtcher or Win32 Disk Imager.
2. **Jumpers.** Boot jumper on **SD**. Power jumper on **USB** (or on **REG** if you use a 12 V
   barrel supply).
3. **Cables.** Micro USB into the **PROG/UART** port. Ethernet cable from the board to your PC
   (or to your router).
4. **Power on.** Red LED comes on, then the green DONE LED. After about a minute the two blue LEDs
   and four green LEDs flash: the board has booted.
5. **Network.**
   - *Direct to the PC:* give the PC's Ethernet adapter a static IP. In Windows: Settings >
     Network > Ethernet > Edit IP > Manual, IPv4 address `192.168.2.1`, subnet mask
     `255.255.255.0`, no gateway. The board is at **192.168.2.99**.
   - *Through a router:* the board gets an address by DHCP; look it up in the router's client
     list (host name `pynq`).
6. **Jupyter.** Open `http://192.168.2.99:9090` in a browser (or the board's DHCP address).
   Password: `xilinx`.
7. **Copy the files.** Make a folder `tea_cnn` in Jupyter (New Folder, rename) and upload into it:
   - `tea_cnn.bit`, `tea_cnn.hwh` (from B5)
   - everything in `pynq/board/`: `tea_cnn_pynq.ipynb`, `tea_int8_ref.py`, `tea_int8_model.npz`,
     `test_images.zip`
   - unzip the test images in a Jupyter terminal (New > Terminal) with `cd ~/jupyter_notebooks/tea_cnn && unzip test_images.zip`.

   Alternative: in Windows File Explorer open `\\192.168.2.99\xilinx` (user `xilinx`,
   password `xilinx`) and drag the files into `jupyter_notebooks/tea_cnn`.

---

## Part D. Run it

Open `tea_cnn_pynq.ipynb` in Jupyter and **Run > Run All Cells**. It:

1. loads the overlay (programs the FPGA) and checks the ID register reads `0x7EA10001`,
2. runs `img010.png` on the FPGA and in Python and prints both, with `bit exact: True`,
3. runs all 100 test images, and prints how many match Python bit for bit (should be 100 / 100),
   the accuracy against the labels, and the timing,
4. classifies your own leaf photo if you upload one as `my_leaf.jpg`.

Timing the notebook reports:

- **FPGA accelerator**: `CYCLES / FCLK` = 32.44 ms at 100 MHz.
- **FPGA end to end**: image transfer over AXI + start + polling + reading results.
- **Python on the ARM**: `tea_int8_ref.forward` on the Cortex-A9.

## If something goes wrong

| Symptom | Likely cause |
|---------|--------------|
| `tea_cnn_axi not found in the overlay` | `.hwh` missing or named differently from the `.bit` |
| ID reads something other than `0x7EA10001` | old bitstream, or the address in the Address Editor was not assigned |
| `TimeoutError: CNN did not finish` | the block is held in reset: check `s_axi_aresetn` goes to `peripheral_aresetn` of the Processor System Reset |
| Scores wrong but the same for every image (e.g. all 0) | weight `.mem` files were not added as design sources (see B2 and the synthesis warning in B4) |
| Scores differ from Python on some images | timing not met (WNS < 0): use 50 MHz as in B4 |
