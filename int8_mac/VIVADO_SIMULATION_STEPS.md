# Simulating the INT8 MAC in Vivado 2022.1

Files: `int8_mac.v` (the hardware) and `tb_int8_mac.v` (the testbench). Copy both to your PC first, for example to `D:\tea_leaf\rtl\`.

## 1. Open or create the project
1. Start Vivado 2022.1.
2. If `tea_leaf_test` already exists: **File > Project > Open...** and pick `tea_leaf_test.xpr`. Skip to step 2.
3. Otherwise: **Create Project > Next**, name it `tea_leaf_test`, choose a location, **Next**.
4. Choose **RTL Project**, tick **Do not specify sources at this time**, **Next**.
5. Click the **Boards** tab, search `pynq`, select **PYNQ-Z2**, **Next > Finish**.
   (If PYNQ-Z2 is not listed, pick the **Parts** tab and choose `xc7z020clg400-1` instead. It works the same for simulation.)

## 2. Add the MAC as a design source
1. In the **Flow Navigator** (left), click **Add Sources** (or press Alt+A).
2. Choose **Add or create design sources**, **Next**.
3. **Add Files**, select `int8_mac.v`.
4. Tick **Copy sources into project**, then **Finish**.

## 3. Add the testbench as a simulation source
1. **Add Sources** again.
2. This time choose **Add or create simulation sources**, **Next**.
3. **Add Files**, select `tb_int8_mac.v`, tick **Copy sources into project**, **Finish**.
4. In the **Sources** window, open **Simulation Sources > sim_1**. `tb_int8_mac` should be **bold** (that means it is the top). If not, right-click it and choose **Set as Top**.

## 4. Make the simulation run long enough
The test takes about **30.4 us**, but Vivado stops after 1000 ns by default.
1. **Flow Navigator > Settings** (or Tools > Settings) **> Simulation**.
2. Open the **Simulation** tab and set **xsim.simulate.runtime** to `all`.
3. Click **OK**.

(Alternative: leave the setting alone and type `run all` in the Tcl Console after the simulator opens.)

## 5. Run it
**Flow Navigator > Simulation > Run Simulation > Run Behavioral Simulation.**
It takes 10 to 30 seconds to compile and open.

## 6. What you should see

**Tcl Console (bottom of the window):**
```
==== int8_mac testbench start ====
Dot product test: acc = 100 (expected 100)
Signed test:      acc = 14 (expected 14)
Corner test:      acc = 16257 (expected 16257)
Clear priority:   acc = 0 (expected 0)
Long accumulate:  acc = 16384000 (expected 16384000)
After reset:      acc = 0 (expected 0)
==== 3029 checks, 0 errors ====
*** TEST PASSED ***
$finish called at time : 30340 ns
```
If anything is wrong you will see `ERROR @... ns:` lines and `*** TEST FAILED ***`.

**Waveform window:**
1. Click **Zoom Fit** (the magnifier icon with a square, or Ctrl+0) to see the whole run.
2. Right-click `acc` > **Radix > Signed Decimal** so you see real numbers instead of hex. Do the same for `a` and `b`.
3. Zoom into the first ~250 ns (drag a box around it). You should see:
   - `rst` high for the first 3 clocks, `acc` = 0.
   - `en` goes high for 4 clocks while `a,b` = (1,2), (3,4), (5,6), (7,8).
   - `acc` steps 0 > 2 > 14 > 44 > 100, one step per rising clock edge, then holds at 100.
   - A one-clock pulse on `clr` drops `acc` back to 0, then it steps -12 > -42 > 14.
4. From about 0.3 us to 10.3 us `acc` climbs steadily to 16,384,000 (the long accumulation test).
5. After that, the random test makes `acc` jump around, with `clr` pulses resetting it to 0.

## Common problems
- **Console stops at 1000 ns with no PASS/FAIL**: step 4 was skipped. Type `run all` in the Tcl Console.
- **"module int8_mac not found"**: `int8_mac.v` was not added, or was added only to a different simulation set. Re-do step 2.
- **The wrong top module simulates**: re-do step 3.4 (Set as Top).
- After editing a file, click **Relaunch Simulation** (circular arrow in the simulation toolbar) to recompile.
