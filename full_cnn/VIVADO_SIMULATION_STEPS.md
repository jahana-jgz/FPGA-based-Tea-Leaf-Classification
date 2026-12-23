# Simulating the complete CNN in Vivado 2022.1

`tea_cnn` is the whole tea leaf network in one module: image in, ACCEPT/REJECT out.
It chains the blocks that already pass on their own:

```
img_buf --conv1--> pool1 --> buf1 --conv2--> pool2 --> buf2 --conv3--> pool3 --> gap_fc --> score0, score1, class_id
3x64x64  (3->8)    8x32x32          (8->16)  16x16x16        (16->32)  32x8x8
```

- Three block RAMs hold the feature maps between layers: `img_buf` (12,288 B, the input image),
  `buf1` (8,192 B, pool1) and `buf2` (4,096 B, pool2). Pool3 streams straight into GAP + FC.
  That is 24.5 KB, about 7 of the 140 BRAM36 on the XC7Z020.
- Each layer starts by itself when the previous pool is done. One image takes
  **3,244,065 clocks = 32.4 ms at 100 MHz**.
- Host side (ready for the AXI wrapper in step 4): write the 12,288 image bytes with
  `img_we / img_waddr / img_wdata`, pulse `start`, wait for `done`, read `score0`, `score1`,
  `class_id` and `cycles`. No reset is needed between images.

| Testbench | What it checks | Simulated time | **Run time to set** |
|-----------|----------------|----------------|---------------------|
| `tb_tea_cnn` | Every value of every layer for the test image: conv1/2/3 accumulators and outputs, pool1/2/3, GAP, scores, class | 32.6 ms | **`35ms`** |
| `tb_tea_cnn_images` | Two more leaf images back to back, no reset: img010 (ACCEPT) and img050 (REJECT), scores and class | 65.1 ms | **`70ms`** |

Each one takes a few minutes of real time in xsim (the conv1-only test, 8.8 ms, took about 1 to 2 minutes).

## Files

New, in this folder (`full_cnn/`):
- `tea_cnn.v`: the top-level CNN (**design source**)
- `tb_tea_cnn.v`, `tb_tea_cnn_images.v`: testbenches (**simulation sources**)
- `images_q0.mem`, `images_scores.mem`: the two extra images and their Python scores (**simulation sources**)
- `make_image_vectors.py`: makes those two files for any images you choose (not added to Vivado)

Already in your project from the earlier tests (do **not** add again):
`conv_layer.v`, `conv3x3.v`, `int8_mac.v`, `maxpool2.v`, `gap_fc.v`,
`conv1_w/b/M/S.mem`, `fc_w.mem`, `fc_b.mem`,
`input_q0.mem`, `conv1_acc.mem`, `conv1_out.mem`, `conv2_out.mem`, `conv3_out.mem`,
`pool1.mem`, `pool2.mem`, `pool3.mem`, `gap.mem`, `scores.mem`.

New `.mem` files from `cnn/tea_cnn_export/`:
- Design sources (ROMs of layers 2 and 3), from `mem/`:
  `conv2_w.mem`, `conv2_b.mem`, `conv2_M.mem`, `conv2_S.mem`,
  `conv3_w.mem`, `conv3_b.mem`, `conv3_M.mem`, `conv3_S.mem`
- Simulation sources, from `test_vectors/`: `conv2_acc.mem`, `conv3_acc.mem`

If you are not sure whether a file is already there, look under **Sources > Design Sources >
Memory Initialization Files** and **Simulation Sources > sim_1**. Vivado warns if you add a
duplicate; just skip it.

## 1. Open the project
**File > Project > Open...** and pick `D:/Xilinx/tea_leaf_test/tea_leaf_test.xpr`.

## 2. Add the design sources
1. **Flow Navigator > Add Sources** (Alt+A) > **Add or create design sources** > **Next**.
2. **Add Files** > select `tea_cnn.v`.
3. **Add Files** again, set the file-type box to **All Files (\*.\*)**, and select the 8 files
   `conv2_w.mem`, `conv2_b.mem`, `conv2_M.mem`, `conv2_S.mem`,
   `conv3_w.mem`, `conv3_b.mem`, `conv3_M.mem`, `conv3_S.mem`.
4. Tick **Copy sources into project** > **Finish**.
5. Under **Design Sources**, right-click `tea_cnn` > **Set as Top**. (Not needed for simulation,
   but it is the module we will synthesize in step 4.) Under it you should see
   `u_conv1`, `u_conv2`, `u_conv3 : conv_layer`, `u_pool1..3 : maxpool2` and `u_gapfc : gap_fc`.

## 3. Add the testbenches and test vectors
1. **Add Sources** > **Add or create simulation sources** > **Next**.
2. **Add Files** > select `tb_tea_cnn.v` and `tb_tea_cnn_images.v`.
3. **Add Files** again with **All Files (\*.\*)** and select
   `conv2_acc.mem`, `conv3_acc.mem` (from `test_vectors/`) and
   `images_q0.mem`, `images_scores.mem` (from `full_cnn/`).
4. Tick **Copy sources into project** > **Finish**.

## 4. Test 1: full CNN, every layer checked

### Set top and run time
1. **Sources > Simulation Sources > sim_1**: right-click `tb_tea_cnn` > **Set as Top**.
2. **Flow Navigator > Settings > Simulation > Simulation tab**:
   - **xsim.simulate.runtime** = **`35ms`**
   - Untick **xsim.simulate.log_all_signals** (3.2 M clocks of every signal makes the
     simulation much slower and the waveform database huge).
   - **OK**.

### Run
**Flow Navigator > Simulation > Run Behavioral Simulation** (close any open simulation first).
Wait a few minutes; the console prints a line as each layer finishes.

### What you should see (Tcl Console)
```
==== tea_cnn testbench: full CNN on input_q0.mem ====
  image loaded (12288 bytes), starting the CNN
     8.97 ms  layer 1 finished (conv1 + pool1)
    20.76 ms  layer 2 finished (conv2 + pool2)
    32.56 ms  layer 3 finished (conv3 + pool3)
    32.56 ms  done: score0 (ACCEPT) = -4578  score1 (REJECT) = 1931  class = REJECT
Summary:
  conv1: 32768 values checked (data + accumulator), 0 errors
  pool1: 8192 values checked, 0 errors
  conv2: 16384 values checked (data + accumulator), 0 errors
  pool2: 4096 values checked, 0 errors
  conv3: 8192 values checked (data + accumulator), 0 errors
  pool3: 2048 values checked, 0 errors
  gap: 32 values checked, 0 errors
  scores/class checked; 3244065 clock cycles from start to done (32.44 ms at 100 MHz), cycles register = 3244065
tea_cnn: 0 errors
*** TEST PASSED ***
$finish called at time : 32563635 ns
```
`-4578` and `1931` are exactly `scores.mem` from the Python model, the same as the GAP + FC
test gave, but now computed by the hardware from the raw image.

### Waveform (top-level signals of `dut`)
- `img_we` is high for the first 12,288 clocks (~123 us) while the image is loaded.
- `start` pulses, `busy` goes high and stays high for 32.4 ms.
- `stage` steps 1 -> 2 -> 3 (at about 9.0 ms and 20.8 ms), then back to 0.
- `done` pulses once at the end; set `score0` / `score1` to **Signed Decimal**.

## 5. Test 2: two more leaf images, back to back

1. Right-click `tb_tea_cnn_images` > **Set as Top**.
2. **Settings > Simulation**: **xsim.simulate.runtime** = **`70ms`** > **OK**.
3. **Run Behavioral Simulation** (close the previous one first).

You should see:
```
==== tea_cnn testbench: 2 leaf images, back to back ====
image 0: score0 (ACCEPT) = 5013  score1 (REJECT) = -8759  class = ACCEPT  ok  (3244065 cycles, at   32.56 ms)
image 1: score0 (ACCEPT) = -2364  score1 (REJECT) = 454  class = REJECT  ok  (3244065 cycles, at   65.12 ms)
tea_cnn: 2 images checked (1 ACCEPT, 1 REJECT), 0 errors
*** TEST PASSED ***
```
Image 0 is `test_images/img010.png`, image 1 is `img050.png`. To try other images run
`python make_image_vectors.py img003.png img042.png img077.png` in `full_cnn/`, re-add (or
refresh) the two `.mem` files, set `N_IMG` in `tb_tea_cnn_images.v` to the number of images,
and allow about 33 ms of run time per image.

## If something goes wrong
- **`ERROR: a .mem file did not load`** (or `ERROR: conv2: conv2_out.mem ... did not load`):
  that file is missing from the project. Check the file-type box says **All Files**.
- **`MISMATCH conv2 #...` lines**: the first layer that shows mismatches is where it breaks.
  Send the console text over.
- **Console stops before PASS/FAIL**: the run time is too short. Type `run 5ms` in the Tcl Console.
- **The old test runs instead**: re-do **Set as Top** on the new testbench.

## Extra check done here
With Icarus Verilog, `tea_cnn` was run on **all 100 images in `test_images/`**, starting from
the PNG files (preprocessed exactly like `tea_int8_ref.py`), 25 images per run with no reset
in between. **All 100 score pairs and classes match `tea_int8_ref.py` exactly** (21 ACCEPT,
79 REJECT), 3,244,065 clocks per image every time. Log: `all_100_images_iverilog.log`.

A trial synthesis for the 7-series (Yosys, not Vivado, so only a rough guide) gives
7 RAMB36E1, 35 DSP48E1, about 3.5k LUTs and 1.5k flip-flops: well inside the XC7Z020
(140 BRAM36, 220 DSP, 53k LUT).

## Next step (PYNQ-Z2)
Wrap `tea_cnn` in an AXI4-Lite slave: registers for control (start), status (busy/done),
score0, score1, class_id and cycles, plus an image window that drives
`img_we / img_waddr / img_wdata` (or an AXI-Stream / DMA input for speed). Then build the
block design with the Zynq PS, generate the bitstream, and drive it from a Jupyter notebook.
