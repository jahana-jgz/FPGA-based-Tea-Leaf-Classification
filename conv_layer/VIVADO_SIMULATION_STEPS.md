# Simulating the full conv layer in Vivado 2022.1

`conv_layer` is one complete layer of the tea leaf CNN: the conv3x3 engine plus
weight/bias ROMs, per-channel requantization (M, S) and ReLU. The testbench runs
**layer 1 of the trained model on the real test image** and checks all
32,768 output pixels (8 channels x 64 x 64) against the Python reference.

## Files

In this folder (`conv_layer/`):
- `conv_layer.v`: the new layer module (design source)
- `tb_conv_layer.v`: the self-checking testbench (simulation source)
- `conv3x3.v`, `int8_mac.v`: unchanged copies. **Only add them if they are not already in your project.**

From `cnn/tea_cnn_export/` (the model you picked):
- `mem/conv1_w.mem`, `mem/conv1_b.mem`, `mem/conv1_M.mem`, `mem/conv1_S.mem`: weights, bias, multiplier, shift
- `test_vectors/input_q0.mem`, `test_vectors/conv1_acc.mem`, `test_vectors/conv1_out.mem`: input image and expected answers

Copy them to your PC first, for example to `D:\tea_leaf\rtl\` and `D:\tea_leaf\mem\`.

## 1. Open the project
**File > Project > Open...** and pick `tea_leaf_test.xpr`.

## 2. Add the layer and its ROM files as design sources
1. **Flow Navigator > Add Sources** (Alt+A) > **Add or create design sources** > **Next**.
2. **Add Files** > select `conv_layer.v`.
3. **Add Files** again, set the file-type box at the bottom to **All Files (\*.\*)**, and select
   `conv1_w.mem`, `conv1_b.mem`, `conv1_M.mem`, `conv1_S.mem`.
4. Tick **Copy sources into project** > **Finish**.

The `.mem` files show up under **Design Sources > Memory Initialization Files**. Vivado then
finds them by name, both in simulation and later in synthesis (they become the ROM contents).

## 3. Add the testbench and the test vectors as simulation sources
1. **Add Sources** > **Add or create simulation sources** > **Next**.
2. **Add Files** > select `tb_conv_layer.v`.
3. **Add Files** again with **All Files (\*.\*)** and select
   `input_q0.mem`, `conv1_acc.mem`, `conv1_out.mem`.
4. Tick **Copy sources into project** > **Finish**.

## 4. Make the new testbench the simulation top
1. **Sources > Simulation Sources > sim_1**: right-click `tb_conv_layer` > **Set as Top** (it turns bold).
2. Under it you should see `dut : conv_layer` > `u_conv : conv3x3` > nine `g_mac[..].u_mac`.

## 5. Set the run time
This test simulates **8.85 ms** (884,745 clocks at 100 MHz). It takes a minute or two of real time.
1. **Flow Navigator > Settings > Simulation > Simulation tab**.
2. Set **xsim.simulate.runtime** to `10ms`.
3. **OK**.

## 6. Run it
**Flow Navigator > Simulation > Run Behavioral Simulation.** (Close any open simulation first.)

Tip: the waveform for 885k clocks is large. If it feels slow, in the **Scope** panel keep only
the top-level signals in the wave window, or uncheck **xsim.simulate.log_all_signals** in the settings.

## 7. What you should see

**Tcl Console:**
```
==== conv_layer testbench: conv1  (3 -> 8 channels, 64x64) ====
conv1: 32768 output pixels checked, 0 errors, 884745 clock cycles (8.85 ms at 100 MHz)
*** TEST PASSED ***
$finish called at time : 8847535 ns
```
If a pixel is wrong you see up to 10 `MISMATCH ...` lines with the channel, row, column, the
value from the hardware and the expected value, then `*** TEST FAILED ***`.

If you see `ERROR: a .mem file did not load`, one of the seven `.mem` files is missing from
the project (go back to steps 2 and 3).

**Waveform** (zoom to the first ~1 us):
- `start` pulses once, then `busy` goes high and stays high for the whole layer.
- `in_addr` steps through the 9 pixels of a 3x3 window for each input channel
  (address 0 is shown for the zero-padding pixels around the border).
- Inside `dut > u_conv`: `in_valid` pulses once every 9 clocks (one per input channel),
  `in_last` is high on every 3rd one, and `out_valid` follows 2 clocks later.
- 4 clocks after that, `out_valid` of `dut` pulses with `out_addr`, `out_acc`
  (set radix to **Signed Decimal**) and `out_data`. The first pixel is `out_acc = 626`, `out_data = 1`.
- At the very end `done` pulses once.

## Checking layer 2 or layer 3 (optional)
The same module and testbench work for the other layers. Edit the parameter lines at the
top of `tb_conv_layer.v`:

| Layer | `IC` | `OC` | `H` | `IN_FILE`     | `L`       | Run time |
|-------|------|------|-----|---------------|-----------|----------|
| 1     | 3    | 8    | 64  | `"input_q0.mem"` | `"conv1"` | 10ms |
| 2     | 8    | 16   | 32  | `"pool1.mem"` | `"conv2"` | 12ms |
| 3     | 16   | 32   | 16  | `"pool2.mem"` | `"conv3"` | 12ms |

and add that layer's 4 ROM files (`convN_w/b/M/S.mem`) plus `poolN.mem`, `convN_acc.mem`,
`convN_out.mem` to the project the same way. All three layers pass (checked with Icarus Verilog:
16,384 pixels for conv2 and 8,192 for conv3, 0 errors).

## How the layer works (in one paragraph)
A counter walks over output channel, row, column and input channel. For each input channel it
reads the 9 pixels of the 3x3 window from the input memory, one per clock (pixels outside the
image are zero, which is the padding). It then sends that window and the matching kernel from
the weight ROM to conv3x3 as one beat. After the last input channel, conv3x3's sum goes through
a 4-stage pipeline: add the bias, multiply by `M`, add the rounding half and shift right by `S`,
then clamp to 0..127 (the clamp at 0 is the ReLU). Results come out in the same CHW order as the
Python `.mem` files, so `out_addr` can be the write address of the next layer's memory.

Speed: one beat every 9 clocks, so conv1 takes 8.8 ms, conv2 and conv3 11.8 ms each at 100 MHz
(about 32 ms for all three conv layers). A line buffer could later cut this by up to 9x, but it is
fast enough for sorting leaves and keeps the design simple.

## Common problems
- **"module int8_mac / conv3x3 is already declared"**: a file was added twice. Remove the second copy in Sources.
- **`ERROR: a .mem file did not load`**: add the missing `.mem` file (steps 2 and 3).
  Make sure the file-type box says **All Files**, or the `.mem` files stay hidden in the file picker.
- **The old test runs instead**: re-do step 4.
- **Console stops before PASS/FAIL**: the run time is too short. Type `run 2ms` in the Tcl Console.
