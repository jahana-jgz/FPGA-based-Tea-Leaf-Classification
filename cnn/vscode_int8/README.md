# Full INT8 export for the VS Code model (cnn_train.ipynb)

| File | What it is |
|---|---|
| `cnn_train_int8.ipynb` | Your notebook, unchanged, with one new cell at the end (cell 10) |
| `cell10_int8_export.py` | The same cell as plain text, if you'd rather paste it into your own notebook |
| `tea_int8_v2.py` | Quantization, integer-only inference and `.mem` export. NumPy only, so it also runs on the PYNQ ARM |

## How to run (VS Code)

1. Put `tea_int8_v2.py` in the same folder as your notebook (next to `tea_leaf_dataset/` and `exported_model/`).
2. Open `cnn_train_int8.ipynb` and **Run All**. Training runs again exactly as before (same seed). To skip retraining, run
   cells 0 to 3, then add and run one line `best_ckpt = 'exported_model/best_cnn_fp32.pt'`, then cell 6, then cell 10.
3. Cell 10 prints the **integer** test accuracy and writes `fpga_export/` + `fpga_export.zip`.

## What cell 10 does

* Input `q0 = pixel >> 1` (0..127, fits the signed `int8_mac`), real value `q0 * 2/255`.
* Weights per output channel, symmetric int8. Biases int32. One activation scale per layer, from 300 training images
  (99.99th percentile).
* Every conv and fc1 output: `out = clamp((acc*M + 2^(S-1)) >>> S, 0, 127)`, the same rule as `tb_conv_layer.v`.
  Max-pool on the int8 outputs. fc2 gives int32 scores `[healthy, infected]`, argmax, a tie gives healthy.

## What `fpga_export/` holds

* `mem/conv1_*.mem`, `mem/conv2_*.mem`: same format as before (72-bit kernel lines, `line = oc*IC + ic`), plus `_b`, `_M`, `_S`.
* `mem/fc1_w.mem` (32 x 4096, `line = out*4096 + in`, `in = c*256 + y*16 + x`), `fc1_b/M/S.mem`, `fc2_w.mem`, `fc2_b.mem`.
* `test_vectors/`: `input_q0, conv1_acc, conv1_out, pool1, conv2_acc, conv2_out, pool2, fc1_acc, fc1_out, scores`, CHW, hex.
* `test_images/` (100 test-set images + `labels.csv` with the expected int8 class), `tea_int8_model.npz`, `model_info.json`.

## Check on your Verilog (Vivado 2022.1)

Use `cnn/rtl/tb_conv_layer.v` unchanged, with `DIR = "D:/fpga_export/"`:

* conv1: default parameters, `IN_FILE = "D:/fpga_export/test_vectors/input_q0.mem"`. Expect `32768 output pixels checked, 0 errors`.
* conv2: `IC=8, OC=16, H=32, L="conv2"`, `IN_FILE = ".../test_vectors/pool1.mem"`. Expect `16384 ... 0 errors`.

Checked here with Icarus Verilog 12 on an export from your `best_cnn_fp32.pt`: conv1 and conv2 both 0 errors.

## Hardware notes

* fc1 is 131,072 int8 weights (128 KB, about 29 BRAM36) and 131k MACs. Its accumulator can reach 27 bits
  (4096 x 127 x 127), so `acc * M` needs two DSPs or the ARM. Running fc1 + fc2 on the ARM first is the easy path.
* The conv layers are the same shapes as before (3->8, 8->16), so `conv3x3` and the controller plan don't change.
