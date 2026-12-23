# Tea Leaf project: summary for the new Claude account

Written 23 December 2026, from the earlier project chat (18 to 23 December 2026) and its files.
**Claude: read this file first.** It replaces the old chat, which cannot be opened from this account.

## 1. The project in short

- **Goal:** an FPGA-based tea leaf quality inspection and sorting system. A camera looks at a leaf, a small CNN decides ACCEPT or REJECT, and later an air jet blows rejected leaves off a conveyor.
- **Main idea:** run the same INT8 CNN in two ways on a PYNQ-Z2 board (Python on the ARM, and our own Verilog accelerator in the FPGA), then compare accuracy, speed and hardware cost. The accelerator is our own RTL, not a ready-made overlay.
- **Status:** the full CNN runs on the real board and its scores match Python exactly. The open work is mainly the presentation, plus the camera and sorter, which have not been started.
- **The user is new to FPGA boards** and works step by step, often by sending Vivado screenshots or console output. Short numbered steps in simple English have worked well.

## 2. Setup

| Item | Value |
|---|---|
| Board | PYNQ-Z2 (Zynq XC7Z020, part `xc7z020clg400-1`) |
| Vivado | 2022.1 ML Standard, in `D:\Xilinx`, on Windows |
| Simulation project | `D:\Xilinx\tea_leaf_test` |
| Bitstream project | `D:\Xilinx\tea_cnn_pynq` (block design `tea_bd`) |
| Bitstream files | `D:\Xilinx\tea_cnn_board\tea_cnn.bit` and `tea_cnn.hwh`. **They are only on the PC and the board, not in this ZIP.** |
| SD card | Already had PYNQ on it. Its REVISION file says 2022_10_07 (PYNQ 3.0.1), while Python prints 3.0.0. |
| Jupyter on the board | `http://192.168.2.99:9090`, password `xilinx` (PYNQ default). PC Ethernet set to `192.168.2.1`. |
| Board folder | `/home/xilinx/jupyter_notebooks/Tea_Leaf_FPGA` (the web terminal runs as root, so use the full path, not `~`) |

## 3. What is done

| Step | Result | Where it was checked |
|---|---|---|
| INT8 MAC (`int8_mac.v`) | 3,029 checks, 0 errors | Vivado |
| 3x3 convolution (`conv3x3.v`, 9 MACs) | 321 results, 0 errors | Vivado |
| CNN training and INT8 export | 96.4% on 881 test images | Python |
| Conv layer (`conv_layer.v`) | conv1: 32,768 pixels, 0 errors | Vivado |
| Conv layer, conv2 and conv3 on their own | 0 errors | Icarus Verilog (both also pass in Vivado inside the full CNN test) |
| Max-pool and GAP + FC (`maxpool2.v`, `gap_fc.v`) | 0 errors | Vivado |
| Full CNN (`tea_cnn.v`), layer by layer, 1 image | 0 errors, 3,244,065 clocks | Vivado |
| Full CNN, all 100 test images | 100/100 same scores as Python (21 ACCEPT, 79 REJECT) | Icarus Verilog |
| AXI wrapper (`tea_cnn_axi.v`) | 2 images, 0 errors | Icarus. In Vivado, only image 0 was seen to pass. |
| Bitstream at 100 MHz | Timing met | Vivado |
| Running on the board | Matches Python exactly | Real PYNQ-Z2 |
| Presentation v2 (21 slides) and code explanation PDF (65 pages) | Made | See section 5 |

`tb_tea_cnn_images` was never reported as run in Vivado.

## 4. Key results

**Model** (the one we use, in `cnn/tea_cnn_export/`)
- Dataset: 5,867 public photos, Project-AgML/tea_leaf_disease_classification (CC BY-NC 4.0). Healthy = ACCEPT, the 5 disease classes = REJECT.
- INT8 accuracy 96.4%, balanced accuracy 96.0% (float32: 96.1%).
- 25 of 731 bad leaves pass as good; 7 of 150 good leaves are rejected.
- 3 conv layers (8, 16, 32 channels), max-pool after each, average pool, dense 32 to 2. Input 64x64 RGB, `q = pixel >> 1`. About 6 KB of weights.

**FPGA build** (Vivado, 100 MHz)
- WNS +0.379 ns, WHS +0.049 ns, 0 failing endpoints.
- LUT 9%, FF 3%, BRAM 7%, DSP 3% (about 6 or 7 of 220).
- Power 1.428 W in total, of which 1.256 W is the ARM side and 0.136 W is static.

**On the board** (img010)
- FPGA 32.44 ms, or 33.34 ms including the image transfer. Python on the ARM 132.41 ms. The FPGA is about 4.1 times faster.
- Scores [5013, -8759], ACCEPT, the same in FPGA and Python.
- The first 20 test images were seen: all match Python and all match their labels.

## 5. What is left

1. **100-image summary from the board.** Only the first 20 rows were sent. It is the notebook output that starts with `images : 100`, from the cell that begins with `labels = {}`. The slides and the explanation PDF say 20 images until it arrives.
2. **Corrections for the slides** (`presentation/Tea_Leaf_FPGA_Progress_Review_v2.pdf`). None have been made:
   - Slides 5, 8 and 9 say each MAC uses one DSP and conv3x3 uses 9. Vivado reports only about 6 or 7 DSPs for the whole design, so most multipliers were built from LUTs.
   - Slide 11 says average pool and dense run on the ARM. They now run in the FPGA.
   - Slide 15 says `tea_cnn_axi` was tested on 100 images. That test was on `tea_cnn`, without the AXI wrapper.
   - Slide 15 says the full CNN was checked on 2 images in Vivado. Only 1 was confirmed.
   - Slide 6 says the PYNQ image was flashed. The card already had PYNQ on it.
   - The title slide has no student, guide or college names. The user was asked but has not sent them.
3. **Vivado pictures for the slides.** The user wants graphs from Vivado.
   - Already in `screenshots/`: utilization graph (09), power graph (09, 10), chip layout (11), timing summary (07), block design (06), and waveforms of GAP + FC (04) and the AXI test (05).
   - Still to capture: slack histogram, and waveforms of `tb_int8_mac`, `tb_conv3x3` and `tb_tea_cnn`.
   - MAC: `restart`, then `run 230 ns`. With signed decimal, `acc` should go 0, 2, 14, 44, 100.
   - conv3x3: `restart`, then `run 220 ns`. `result` should show 9, 8, 147456, -146304, 54.
4. **The user's own leaf photos.** A healthy-looking leaf on a black background came out as REJECT (scores [-10931, 4947], the same in Python). The training photos are on white, so the background is the likely cause, but this is not proven. Code to test 4 photos with transparent areas turned white was given (section 7); no result has been seen. More varied training photos would help.
5. **Later stages, not started:** camera, conveyor and air-jet control, and a faster accelerator (most of the chip is free). A Raspberry Pi was mentioned, but its role was never decided.

## 6. Decisions and lessons

- **Model choice:** the user also trained a model in VS Code (98.0% float accuracy on its own 255 test images). They chose to stay with the 96.4% INT8 model. On the 100 public test images, the VS Code model called all 23 healthy leaves infected. It is still unanswered whether GL_A, GL_S and GL_W are photos of the same leaf, which would make 98% too high. Files: `cnn/vscode_original/` and `cnn/vscode_int8/`.
- **AXI fix:** `tea_cnn_axi.v` first used `aximm:2.0`, which Vivado rejected. The file here has the correct `aximm:1.0`.
- **Weight `.mem` files must be added as design sources** for the bitstream, or the ROMs are empty.
- **Simulation run times:** int8_mac 31us, conv3x3 35us, conv_layer 10ms, maxpool2 1ms, gap_fc 100us, tea_cnn 35ms, tea_cnn_images 70ms, AXI wrapper 70ms. Run `close_sim` before a new run if `simulate.log` is locked.

## 7. Code given for testing 4 photos

It replaces the section 5 cell of `tea_cnn_pynq.ipynb`:

```python
from PIL import Image
photos = ["leaf1.jpg", "leaf2.jpg", "leaf3.jpg", "leaf4.jpg"]   # your file names
plt.figure(figsize=(10, 3))
for i, name in enumerate(photos):
    im = Image.open(name).convert("RGBA")
    bg = Image.new("RGBA", im.size, (255, 255, 255, 255))   # transparent areas become white
    rgb = np.asarray(Image.alpha_composite(bg, im).convert("RGB").resize((64, 64), Image.BILINEAR))
    hw = fpga_predict(rgb)
    sw_scores, sw_cls, _ = cpu_predict(rgb)
    result = ref.CLASS_NAMES[hw["cls"]]
    match = np.array_equal(hw["scores"], sw_scores) and hw["cls"] == sw_cls
    plt.subplot(1, len(photos), i + 1)
    plt.imshow(rgb); plt.axis("off"); plt.title(f"{name}\n{result}")
    print(f"{name}: FPGA {hw['scores'].tolist()} -> {result}, matches Python: {match}, {hw['hw_ms']:.2f} ms")
plt.show()
```

## 8. Folders in this ZIP

| Folder | Contents |
|---|---|
| `int8_mac/`, `conv3x3/`, `conv_layer/`, `pool_gap_fc/`, `full_cnn/` | Verilog, testbenches and Vivado steps for each block |
| `pynq/` | AXI wrapper, board notebook and `PYNQ_Z2_STEPS.md` |
| `cnn/` | Training notebook, INT8 model, `.mem` weights, test vectors, 100 test images. `README.md` was written before the full hardware existed, so its speed estimate and "what the hardware needs next" are out of date. |
| `presentation/` | Both slide PDFs and `make_deck.py`, which builds v2: `python3 make_deck.py out.pdf` (needs reportlab and the DejaVu fonts on Linux) |
| `explanation/` | 65-page PDF explaining all the code and steps |
| `project_guide/` | The original project guide |
| `screenshots/` | The useful Vivado and board screenshots, renamed |
