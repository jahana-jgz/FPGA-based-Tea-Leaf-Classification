# Tea leaf CNN (INT8) for the PYNQ-Z2 accelerator

## What's in this folder

| File | What it is |
|---|---|
| `tea_cnn_int8.ipynb` | Google Colab notebook: downloads the dataset, trains, converts to INT8, exports |
| `tea_cnn_export.zip` | The trained model, ready to use (the same files the notebook makes) |
| `tea_cnn_export/` | The same zip, already unpacked |
| `tea_int8_ref.py` | Integer-only inference in NumPy (runs on the PYNQ ARM, defines the exact maths) |
| `rtl/tb_conv_layer.v` | Testbench: runs a real trained layer through your `conv3x3` and checks every pixel |

## Results (trained here, seed 42, 80 + 10 epochs)

Dataset: [Project-AgML/tea_leaf_disease_classification](https://huggingface.co/datasets/Project-AgML/tea_leaf_disease_classification)
(5,867 tea leaf photos, CC BY-NC 4.0, from the Kaggle "tea-leaf-disease" set).
Label mapping: `healthy` → **ACCEPT** (1,000); `algal_spot`, `brown_blight`, `gray_blight`, `helopeltis`, `red_spot` → **REJECT** (4,867).
Split 70/15/15 with the same class balance in each part: 4,106 train, 880 val, 881 test.

| Model on the 881 test images | Accuracy | Balanced accuracy |
|---|---|---|
| Float32 | 96.1% | 95.8% |
| **INT8 integer model (what the FPGA computes)** | **96.4%** | **96.0%** |

INT8 confusion matrix (rows = true, columns = predicted):

|  | ACCEPT | REJECT |
|---|---|---|
| **true ACCEPT** (150) | 143 | 7 |
| **true REJECT** (731) | 25 | 706 |

ACCEPT: precision 85.1%, recall 95.3%. REJECT: precision 99.0%, recall 96.6%.
So 25 of 731 bad leaves (3.4%) would be let through, and 7 of 150 good leaves (4.7%) would be blown off.

Tried and rejected: 40 epochs only (92.2%), and a wider network 16/32/64 channels (94.4%, and 4× more FPGA cycles).

## Network

All convolutions are 3×3, stride 1, padding 1 (zero), no zero points (symmetric INT8), so padding is a real 0.

| Layer | Input → output | Weights | MACs | Beats on conv3x3 engine | Runs on |
|---|---|---|---|---|---|
| Preprocess: resize to 64×64 RGB, `q = pixel >> 1` | → 3×64×64 | – | – | – | ARM |
| Conv1 + ReLU, maxpool 2×2 | 3×64×64 → 8×32×32 | 216 + 8 bias | 884,736 | 98,304 | FPGA |
| Conv2 + ReLU, maxpool 2×2 | 8×32×32 → 16×16×16 | 1,152 + 16 bias | 1,179,648 | 131,072 | FPGA |
| Conv3 + ReLU, maxpool 2×2 | 16×16×16 → 32×8×8 | 4,608 + 32 bias | 1,179,648 | 131,072 | FPGA |
| Global average pool | 32×8×8 → 32 | – | – | – | ARM for now |
| Dense | 32 → 2 scores | 64 + 2 bias | 64 | – | ARM for now |

Total 6,040 weights (about 6 KB) and 3.24 million MACs per image.

### The exact integer rule (hardware must match this)

For every output channel `oc` and pixel:

```
acc = bias[oc] + sum over ic, ky, kx of  x[ic][y+ky-1][x+kx-1] * w[oc][ic][ky][kx]      (int32)
out = clamp( (acc * M[oc] + (1 << (S[oc]-1))) >>> S[oc] , 0, 127 )                      (ReLU is the clamp at 0)
```

* `M` is 15 bits unsigned (16384..32767), `S` is 21..24. `>>>` is an arithmetic (signed) shift.
* `acc` stays well inside 25 bits (worst case 144·127·127 + bias ≈ 2.4 M), so `acc * M` fits one DSP48E1 (25×18).
* Max-pool is done on the int8 outputs (after requant), taking the max of each 2×2 block.
* Average pool: `avg = (sum of 8×8 + 32) >> 6`. Class = index of the larger score (0 = ACCEPT, 1 = REJECT; a tie gives ACCEPT).

## Exported file formats (`tea_cnn_export/`)

* `mem/convN_w.mem`: one 72-bit line per (output channel, input channel), **line = oc × IN_CH + ic**, packed exactly like the
  `kernel` port of `conv3x3` (weight k = row·3+col in bits [8k+7:8k]). So for one output pixel you send lines `oc*IN_CH` … `oc*IN_CH+IN_CH-1`.
* `mem/convN_b.mem` 32-bit bias, `mem/convN_M.mem` 16-bit, `mem/convN_S.mem` 8-bit: one line per output channel.
* `mem/fc_w.mem` (order [class][channel]) and `mem/fc_b.mem`: the dense layer.
* `test_vectors/`: one test image (`image.png`, a REJECT leaf) and the expected tensor after **every** step
  (`input_q0`, `convN_acc`, `convN_out`, `poolN`, `gap`, `scores`), CHW order, one value per line, hex two's complement.
* `test_images/`: 100 test images (64×64) with `labels.csv`, for the CPU-vs-FPGA comparison on PYNQ.
* `tea_int8_model.npz` + `tea_int8_ref.py` + `model_info.json` (all scales, shapes and results).

All `.mem` files start with a `//` comment line, which `$readmemh` skips.

## Run the notebook in Google Colab

1. Go to https://colab.research.google.com → **File → Upload notebook** → choose `tea_cnn_int8.ipynb`.
2. **Runtime → Change runtime type → T4 GPU → Save** (CPU also works, about 15 minutes).
3. **Runtime → Run all**. If Colab asks "Warning: This notebook was not authored by Google", click **Run anyway**.
4. After 5–10 minutes the last cell downloads `tea_cnn_export.zip`. Results may differ by about ±1% from the table above.

To use your own photos later: put them in Google Drive as `tea_dataset/ACCEPT/` and `tea_dataset/REJECT/`, and in cell 1 set
`DATA_SOURCE = "folder"`.

## Check the trained layers on your Verilog (Vivado 2022.1)

This proves your `conv3x3` gives exactly the trained model's numbers, and also checks the requant rule.

1. Unzip `tea_cnn_export.zip` to `D:\tea_cnn_export\`.
2. In your `tea_leaf_test` project: **Add Sources → Add or create simulation sources → Add Files →** `tb_conv_layer.v`.
3. Open `tb_conv_layer.v` and change the two paths at the top to forward slashes, with the trailing `/` on DIR:
   ```verilog
   parameter DIR     = "D:/tea_cnn_export/";
   parameter IN_FILE = "D:/tea_cnn_export/test_vectors/input_q0.mem";
   ```
4. Right-click `tb_conv_layer` → **Set as Top**. In **Settings → Simulation → Simulation** set `xsim.simulate.runtime` to **2.1ms**.
5. **Run Simulation → Run Behavioral Simulation**. Expected end of the Tcl console:
   ```
   conv1: 32768 output pixels checked, 0 errors
   *** TEST PASSED ***
   ```
6. Optional, layers 2 and 3: change the parameters to
   `IC=8, OC=16, H=32, IN_FILE=".../test_vectors/pool1.mem", L="conv2"` or
   `IC=16, OC=32, H=16, IN_FILE=".../test_vectors/pool2.mem", L="conv3"` (same 2.1ms runtime).

Checked here with Icarus Verilog 12: conv1 32,768, conv2 16,384, conv3 8,192 pixels, 0 errors each.
As a sanity check, changing one bias value made the testbench report 4,096 errors.

## What the hardware needs next

1. **`relu_requant`**: `acc + bias`, multiply by `M`, add rounding, arithmetic shift by `S`, clamp 0..127. One DSP.
   The testbench already contains a reference version of this maths.
2. **`maxpool2x2`**: max of 4 int8 values. Can be done on the fly as output rows come out.
3. **Line buffer / window generator**: produces the 3×3 window with zero padding from a feature map stored in CHW order.
4. **Buffers**: weights + bias + M + S ≈ 6.2 KB (2 BRAM36), input image 12 KB, feature maps up to 8 KB (ping-pong).
   Roughly 8–10 of the 140 BRAM36 and about 10 of the 220 DSPs.
5. **`conv_controller` FSM**: loops oc → y → x → ic, issues `clr` / `in_valid` / `in_last`, writes results.
   About 360,000 engine beats per image, so roughly **4–6 ms at 100 MHz** with one conv3x3 engine.
6. Then the AXI4-Lite registers + AXI DMA, as in section 8 of your guide. Average pool and the 32→2 dense layer stay on the ARM at first.
