# Simulating the max-pool and GAP + FC blocks in Vivado 2022.1

Two new blocks finish the tea leaf CNN datapath:

- **`maxpool2`**: 2x2 max-pool, stride 2. It plugs straight onto `conv_layer`'s output
  (`out_valid / out_addr / out_data / done` go into `in_valid / in_addr / in_data / in_done`).
- **`gap_fc`**: global average pool (8x8 to 1 value per channel), the 32 -> 2 fully connected
  layer, and argmax. It plugs straight onto the layer-3 `maxpool2`'s output and gives
  `score0` (ACCEPT), `score1` (REJECT) and `class_id` (0 = ACCEPT, 1 = REJECT).

Both are checked bit-exact against the Python reference vectors. `maxpool2` uses no multipliers; `gap_fc` uses two small 8x8 multipliers (Vivado may put them in 2 DSP48s).

| Test | What it checks | Simulated time | **Run time to set** |
|------|----------------|----------------|---------------------|
| `tb_maxpool2` | pool1 (8192 px), pool2 (4096 px), pool3 (2048 px), all in one run | 0.575 ms | **`1ms`** |
| `tb_gap_fc`   | 32 GAP values + both scores + class, image sent twice | 72 us | **`100us`** |

## Files

In this folder (`pool_gap_fc/`):
- `maxpool2.v`, `gap_fc.v`: design sources
- `tb_maxpool2.v`, `tb_gap_fc.v`: self-checking testbenches (simulation sources)

From `cnn/tea_cnn_export/`:
- Design sources (ROM contents for `gap_fc`): `mem/fc_w.mem`, `mem/fc_b.mem`
- Simulation sources (test vectors): `test_vectors/conv1_out.mem`, `conv2_out.mem`, `conv3_out.mem`,
  `pool1.mem`, `pool2.mem`, `pool3.mem`, `gap.mem`, `scores.mem`

Some of these `.mem` files (like `conv1_out.mem`) may already be in your project from the conv
layer test. **Only add the ones that are missing.**

## 1. Open the project
**File > Project > Open...** and pick `tea_leaf_test.xpr`.

## 2. Add the design sources
1. **Flow Navigator > Add Sources** (Alt+A) > **Add or create design sources** > **Next**.
2. **Add Files** > select `maxpool2.v` and `gap_fc.v`.
3. **Add Files** again, set the file-type box to **All Files (\*.\*)**, select `fc_w.mem` and `fc_b.mem`.
4. Tick **Copy sources into project** > **Finish**.

## 3. Add the testbenches and test vectors
1. **Add Sources** > **Add or create simulation sources** > **Next**.
2. **Add Files** > select `tb_maxpool2.v` and `tb_gap_fc.v`.
3. **Add Files** again with **All Files (\*.\*)** and, from `cnn/tea_cnn_export/test_vectors/`, select these 7 files:
   `conv2_out.mem`, `conv3_out.mem`, `pool1.mem`, `pool2.mem`, `pool3.mem`, `gap.mem`, `scores.mem`.
   (`conv1_out.mem` is also needed, but it is already in the project from the conv layer test.
   If it is not, add it too.)
4. Tick **Copy sources into project** > **Finish**.

## 4. Test 1: max-pool

### Set top and run time
1. **Sources > Simulation Sources > sim_1**: right-click `tb_maxpool2` > **Set as Top**.
   Under it you see `t1`, `t2`, `t3 : pool_check`, each with a `dut : maxpool2`.
2. **Flow Navigator > Settings > Simulation > Simulation tab**, set **xsim.simulate.runtime** to **`1ms`** > **OK**.

### Run
**Flow Navigator > Simulation > Run Behavioral Simulation** (close any open simulation first).
It finishes in a few seconds.

### What you should see (Tcl Console)
```
==== maxpool2 testbench: pool1, pool2, pool3 ====
pool3: 32 -> 32 channels 16x16 -> 8x8, 2048 pooled pixels checked, 0 errors
pool2: 16 -> 16 channels 32x32 -> 16x16, 4096 pooled pixels checked, 0 errors
pool1: 8 -> 8 channels 64x64 -> 32x32, 8192 pooled pixels checked, 0 errors
*** TEST PASSED ***
$finish called at time : 574685 ns
```
The three layers run at the same time, so the smallest (pool3) finishes first.

### Waveform (zoom on `t1 > dut`, first ~200 ns)
- `in_valid` pulses with irregular gaps (the testbench adds random idle clocks, like the
  real conv layer, which only gives a pixel every 27 clocks or more).
- `in_addr` counts 0, 1, 2, ... For the first 64 pixels (row 0) `out_valid` stays low:
  the pair maxima are just stored.
- From pixel 65 (row 1, column 1) on, `out_valid` pulses once every 2 input pixels on odd rows,
  with `out_addr` counting 0, 1, 2, ... The first pooled pixel is `out_data = 18` (0x12).

## 5. Test 2: GAP + FC

### Set top and run time
1. Right-click `tb_gap_fc` > **Set as Top**.
2. **Settings > Simulation**, set **xsim.simulate.runtime** to **`100us`** > **OK**.

### Run
**Run Behavioral Simulation.** (Close the previous simulation first.)

### What you should see (Tcl Console)
```
==== gap_fc testbench: GAP (32 x 8x8) + FC (32 -> 2) ====
image 1: score0 (ACCEPT) = -4578  score1 (REJECT) = 1931  class = REJECT  (3 clocks after last pixel)
image 2: score0 (ACCEPT) = -4578  score1 (REJECT) = 1931  class = REJECT  (3 clocks after last pixel)
gap_fc: 2 images, 64 GAP values and 2 score sets checked, 0 errors
*** TEST PASSED ***
$finish called at time : 72035 ns
```
`-4578` and `1931` are exactly `scores.mem` (`FFFFEE1E`, `0000078B`) from the Python model,
and the test image is labelled REJECT. The image is sent twice without a reset to show the
block starts over on its own for every new image.

### Waveform
- `gap_valid` pulses once every 64 input pixels with `gap_ch` 0..31 and `gap_data`
  (first values: 2, 2, 2, 5, 4, ...: the same as `gap.mem`).
- At the end `out_valid` pulses once; set `score0` and `score1` to **Signed Decimal**.

## If something goes wrong
- **`ERROR: ... did not load`**: a `.mem` file is missing from the project (steps 2 and 3).
  Make sure the file-type box says **All Files**.
- **`MISMATCH` lines**: up to 10 are printed with the channel, row, column, the hardware value
  and the expected value. Send the console text over.
- **Console stops before PASS/FAIL**: the run time is too short. Type `run 1ms` in the Tcl Console.
- **The old test runs instead**: re-do "Set as Top".

## How the blocks work

**maxpool2.** Pixels arrive in CHW order (one row after another), so the two pixels of a
horizontal pair arrive one after the other. The block keeps the even-column pixel, and on the
odd-column pixel takes the max of the pair. On even rows that pair max goes into a line buffer
(H/2 bytes); on odd rows it is compared with the stored value from the row above, and the result
is the pooled pixel. Row, column and channel come from `in_addr`, so gaps in the stream don't
matter. Output appears 1 clock after the 4th pixel of each window, so pooling adds no time to the layer.

**gap_fc.** It sums the 64 pixels of a channel. On the 64th it computes
`gap = (sum + 32) >> 6` (round half up, like the Python code) and, in the next clock, adds
`fc_w[k][c] * gap` to both scores (the scores start from `fc_b` at channel 0). After channel 31
it outputs both scores and `class_id = score1 > score0`, so a tie goes to ACCEPT.

## Extra check done here
Besides these two tests, `maxpool2` (layer 3) feeding `gap_fc` was run on **all 100 images in
`test_images/`** with Icarus Verilog: all 100 score pairs and classes match `tea_int8_ref.py`
exactly (79 REJECT, 21 ACCEPT).

## Next step (chaining)
The ports already line up: `conv_layer.out_*` -> `maxpool2.in_*`, and `maxpool2.out_addr/out_data`
is the write port of the next layer's input BRAM. After layer 3, `maxpool2.out_*` goes straight
into `gap_fc.in_*`.
