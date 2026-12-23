# Simulating the 3x3 convolution engine in Vivado 2022.1

Files in this folder:
- `conv3x3.v`: the convolution engine (uses 9 copies of `int8_mac`)
- `tb_conv3x3.v`: the self-checking testbench
- `int8_mac.v`: the same MAC as before (unchanged). **Only add it if it is not already in your project.**

Copy the files to your PC first, for example to `D:\tea_leaf\rtl\`.

## 1. Open the project
Start Vivado 2022.1, then **File > Project > Open...** and pick `tea_leaf_test.xpr`.

## 2. Add the engine as a design source
1. **Flow Navigator > Add Sources** (Alt+A) > **Add or create design sources** > **Next**.
2. **Add Files** > select `conv3x3.v`.
   `int8_mac.v` is already in the project from last time, so do **not** add it again (two copies give a "module already declared" error).
3. Tick **Copy sources into project** > **Finish**.

## 3. Add the testbench as a simulation source
1. **Add Sources** > **Add or create simulation sources** > **Next**.
2. **Add Files** > select `tb_conv3x3.v` > tick **Copy sources into project** > **Finish**.

## 4. Make the new testbench the simulation top
1. In the **Sources** window, expand **Simulation Sources > sim_1**.
2. Right-click `tb_conv3x3` > **Set as Top**. It turns **bold**, and `tb_int8_mac` goes back to normal text.
   (To re-run the old MAC test later, right-click `tb_int8_mac` > Set as Top.)
3. Under **Design Sources**, `conv3x3` should now show `int8_mac` nine times under it (`g_mac[0].u_mac` ... `g_mac[8].u_mac`). That means Vivado found the MAC file.

## 5. Set the run time
This test takes about **31.7 us**.
1. **Flow Navigator > Settings > Simulation > Simulation tab**.
2. Set **xsim.simulate.runtime** to `35us` (replacing the `31us` you used for the MAC test).
3. **OK**.

## 6. Run it
**Flow Navigator > Simulation > Run Simulation > Run Behavioral Simulation.**
If a simulation is already open, close it first (or use **Relaunch Simulation**).

## 7. What you should see

**Tcl Console:**
```
==== conv3x3 testbench start ====
Test 1 all ones:        result = 9 (expected 9)
Test 2 Sobel-X:         result = 8 (expected 8)
Test 3 max positive:    result = 147456 (expected 147456)
Test 4 max negative:    result = -146304 (expected -146304)
Test 5 three channels:  result = 54 (expected 54)
Test 6 Sobel-X on 6x6 image (4x4 output):
    64    64    64    64
    96    96    96    96
   128   128   128   128
   160   160   160   160
Test 7 random:          300 pixels with 1-16 channels done
==== 321 results checked, 321 out_valid pulses, 0 errors ====
*** TEST PASSED ***
$finish called at time : 31655 ns
```
Test 6 is a real edge detector (Sobel-X) sliding over a tiny 6x6 image. The image gets brighter left-to-right, and more steeply on lower rows, so the edge strength grows from 64 to 160 going down.

If anything is wrong you see `ERROR ...` lines and `*** TEST FAILED ***`.

**Waveform:**
1. **Zoom Fit** (Ctrl+0), then drag a box around the first ~200 ns.
2. Right-click `result` > **Radix > Signed Decimal**.
3. For each output pixel you will see this pattern:
   - `clr` high for 1 clock (accumulators reset to 0)
   - `in_valid` high for 1 clock per channel, with `in_last` high on the final one
   - 2 clocks after the `in_last` clock, `out_valid` pulses high for 1 clock and `result` changes to the answer (9 for the first pixel, then 8, then 147456 ...)
4. To see inside, in the **Scope** panel expand `tb_conv3x3 > dut > g_mac[0] > u_mac`, right-click `acc` > **Add to Wave Window**, then Relaunch Simulation.

## How the engine works (in one paragraph)
`window` holds the 9 pixels of a 3x3 patch and `kernel` holds the 9 weights, each 8 bits, packed as `[7:0]` = top-left ... `[71:64]` = bottom-right. Each of the 9 MACs multiplies one pixel by one weight. For an image with several channels (e.g. RGB = 3), you send one beat per channel and every MAC keeps adding. An adder tree sums the 9 MAC outputs into `result`.

## Common problems
- **"module int8_mac is already declared"**: `int8_mac.v` was added twice. In Sources, right-click the second copy > **Remove File from Project**.
- **"module int8_mac not found"**: the MAC file is missing. Add `int8_mac.v` as a design source.
- **The old MAC test runs instead**: re-do step 4.
- **Console stops before PASS/FAIL**: the run time is too short. Type `run 10us` in the Tcl Console, or raise the setting in step 5.
