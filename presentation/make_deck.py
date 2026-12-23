from reportlab.pdfgen import canvas
from reportlab.pdfbase import pdfmetrics
from reportlab.pdfbase.ttfonts import TTFont
from reportlab.lib.colors import HexColor, white
from reportlab.lib.utils import ImageReader
from reportlab.platypus import Paragraph
from reportlab.lib.styles import ParagraphStyle
import sys

F = "/usr/share/fonts/truetype/"
pdfmetrics.registerFont(TTFont("S", F + "dejavu/DejaVuSans.ttf"))
pdfmetrics.registerFont(TTFont("SB", F + "dejavu/DejaVuSans-Bold.ttf"))
pdfmetrics.registerFont(TTFont("M", F + "dejavu/DejaVuSansMono.ttf"))
from reportlab.lib.fonts import addMapping
addMapping("S", 0, 0, "S"); addMapping("S", 1, 0, "SB")

W, H = 1280, 720
DARK = HexColor("#1F3D2B"); GREEN = HexColor("#2E7D4F"); LIGHT = HexColor("#E8F3EC")
INK = HexColor("#222222"); GREY = HexColor("#666666"); AMBER = HexColor("#C98A1B")
LINE = HexColor("#C8D8CD"); BLUE = HexColor("#2B5C8A"); LBLUE = HexColor("#E6EEF6")

import os
P = os.path.dirname(os.path.dirname(os.path.abspath(__file__))) + "/"
UP = P + "screenshots/"
EXP = P + "cnn/tea_cnn_export/"
out = sys.argv[1]
c = canvas.Canvas(out, pagesize=(W, H))
c.setTitle("Tea Leaf Quality Inspection on PYNQ-Z2: Progress Review")
c.setAuthor("Tea Leaf FPGA project team")
page = [0]
TOTAL = 21


def para(text, x, y_top, w, size=20, color=INK, lead=None, font="S"):
    st = ParagraphStyle("p", fontName=font, fontSize=size, leading=lead or size * 1.35, textColor=color)
    p = Paragraph(text, st)
    _, h = p.wrap(w, 1000)
    p.drawOn(c, x, y_top - h)
    return y_top - h


def bullets(items, x, y, w, size=20, gap=10, color=INK):
    for it in items:
        c.setFillColor(GREEN)
        c.circle(x + 6, y - size * 0.55, 4.5, fill=1, stroke=0)
        y = para(it, x + 22, y, w - 22, size, color) - gap
    return y


def header(title, kicker=None):
    page[0] += 1
    c.setFillColor(white); c.rect(0, 0, W, H, fill=1, stroke=0)
    c.setFillColor(DARK); c.rect(0, H - 96, W, 96, fill=1, stroke=0)
    c.setFillColor(GREEN); c.rect(0, H - 102, W, 6, fill=1, stroke=0)
    if kicker:
        c.setFillColor(HexColor("#9FD3B2")); c.setFont("SB", 14); c.drawString(56, H - 34, kicker.upper())
    c.setFillColor(white); c.setFont("SB", 32); c.drawString(56, H - 74, title)
    c.setFillColor(GREY); c.setFont("S", 12)
    c.drawString(56, 22, "FPGA-based tea leaf quality inspection  ·  Progress review")
    c.drawRightString(W - 56, 22, f"{page[0]} / {TOTAL}")


def box(x, y, w, h, fill=LIGHT, stroke=LINE, r=10):
    c.setFillColor(fill); c.setStrokeColor(stroke); c.setLineWidth(1.2)
    c.roundRect(x, y, w, h, r, fill=1, stroke=1)


def table(x, y, cols, rows, widths, size=16, rowh=34, head_fill=DARK, zebra=True, bold_first=False):
    tw = sum(widths)
    c.setFillColor(head_fill); c.rect(x, y - rowh, tw, rowh, fill=1, stroke=0)
    cx = x
    c.setFont("SB", size); c.setFillColor(white)
    for t, wd in zip(cols, widths):
        c.drawString(cx + 10, y - rowh + (rowh - size) / 2 + 3, t); cx += wd
    y -= rowh
    for i, r in enumerate(rows):
        if zebra and i % 2 == 0:
            c.setFillColor(LIGHT); c.rect(x, y - rowh, tw, rowh, fill=1, stroke=0)
        cx = x
        for j, (t, wd) in enumerate(zip(r, widths)):
            bold = (bold_first and j == 0) or (isinstance(t, str) and t.startswith("**"))
            t = t.strip("*") if isinstance(t, str) else t
            c.setFont("SB" if bold else "S", size); c.setFillColor(INK)
            c.drawString(cx + 10, y - rowh + (rowh - size) / 2 + 3, t); cx += wd
        y -= rowh
    c.setStrokeColor(LINE); c.setLineWidth(1); c.line(x, y, x + tw, y)
    return y


def image(path, x, y, w, h, border=True):
    ir = ImageReader(path); iw, ih = ir.getSize()
    s = min(w / iw, h / ih); dw, dh = iw * s, ih * s
    ox, oy = x + (w - dw) / 2, y + (h - dh) / 2
    c.drawImage(ir, ox, oy, dw, dh, mask="auto")
    if border:
        c.setStrokeColor(LINE); c.setLineWidth(1); c.rect(ox, oy, dw, dh, fill=0, stroke=1)
    return ox, oy, dw, dh


def caption(t, x, y, w):
    c.setFont("S", 13); c.setFillColor(GREY); c.drawCentredString(x + w / 2, y, t)


def arrow(x1, y1, x2, y2, col=GREY):
    import math
    c.setStrokeColor(col); c.setFillColor(col); c.setLineWidth(2.2); c.line(x1, y1, x2, y2)
    a = math.atan2(y2 - y1, x2 - x1); L = 11
    p = c.beginPath(); p.moveTo(x2, y2)
    p.lineTo(x2 - L * math.cos(a - 0.4), y2 - L * math.sin(a - 0.4))
    p.lineTo(x2 - L * math.cos(a + 0.4), y2 - L * math.sin(a + 0.4)); p.close()
    c.drawPath(p, fill=1, stroke=0)


def block(x, y, w, h, title, sub=None, fill=LIGHT, stroke=GREEN, tsize=17):
    box(x, y, w, h, fill, stroke)
    c.setFillColor(INK); c.setFont("SB", tsize)
    if sub:
        c.drawCentredString(x + w / 2, y + h / 2 + 4, title)
        c.setFont("S", 13); c.setFillColor(GREY); c.drawCentredString(x + w / 2, y + h / 2 - 16, sub)
    else:
        c.drawCentredString(x + w / 2, y + h / 2 - 6, title)


def stat(x, y, w, big, small, col=GREEN):
    box(x, y, w, 110, white, LINE)
    c.setFillColor(col); c.setFont("SB", 40); c.drawCentredString(x + w / 2, y + 50, big)
    c.setFillColor(GREY); c.setFont("S", 15); c.drawCentredString(x + w / 2, y + 22, small)


# ---------------- 1. Title ----------------
page[0] += 1
c.setFillColor(DARK); c.rect(0, 0, W, H, fill=1, stroke=0)
c.setFillColor(GREEN); c.rect(0, 250, W, 8, fill=1, stroke=0)
c.setFillColor(HexColor("#9FD3B2")); c.setFont("SB", 20); c.drawString(80, 560, "PROGRESS REVIEW")
c.setFillColor(white); c.setFont("SB", 42)
c.drawString(80, 480, "FPGA-Based Real-Time Tea Leaf")
c.drawString(80, 426, "Quality Inspection and Sorting")
c.setFont("S", 24); c.setFillColor(HexColor("#D6EADD"))
c.drawString(80, 350, "Custom Verilog INT8 CNN accelerator on the PYNQ-Z2 (Zynq-7020)")
c.setFont("S", 18); c.setFillColor(HexColor("#B9D7C4"))
c.drawString(80, 200, "Status: full INT8 CNN running on the PYNQ-Z2 FPGA, bit-exact with Python, 4× faster than the ARM")
c.drawString(80, 168, "December 2026")
x0 = 960
for i, f in enumerate(["img010.png", "img011.png", "img001.png", "img002.png"]):
    xx = x0 + (i % 2) * 150; yy = 470 - (i // 2) * 150
    c.drawImage(ImageReader(EXP + "test_images/" + f), xx, yy, 136, 136)
c.setFont("S", 13); c.setFillColor(HexColor("#B9D7C4"))
c.drawString(x0, 300, "Top: ACCEPT (healthy)   Bottom: REJECT")
c.showPage()

# ---------------- 2. Problem & objective ----------------
header("Problem and objective", "Introduction")
y = bullets([
    "<b>Problem:</b> manual tea leaf grading is slow and inconsistent. Diseased or damaged leaves lower the quality of the batch.",
    "<b>Idea:</b> a camera looks at each leaf, a small CNN decides <b>ACCEPT</b> or <b>REJECT</b>, and an air jet blows rejected leaves off the conveyor.",
    "<b>Main objective:</b> run the same INT8 CNN two ways on the PYNQ-Z2, as ARM-only software and on our own <b>custom Verilog accelerator</b> in the FPGA fabric, and compare accuracy, latency and hardware cost.",
    "<b>Our contribution:</b> the accelerator (MAC, convolution engine, requantisation, pooling, control) is designed by us in RTL. No prebuilt CNN overlay is used.",
], 60, 590, 1160, 22, 18)
box(60, 70, 1160, 120, LBLUE, HexColor("#BCD0E4"))
para("<b>Approach:</b> build up in small, verified steps. First a correct MAC, then a 3×3 convolution engine, then one full CNN layer, "
     "then the full network with AXI/DMA, and only then the camera and sorter. Each step is proven in simulation before the next.",
     84, 172, 1110, 19, INK)
c.showPage()

# ---------------- 3. System architecture (as built) ----------------
UPL = UP
header("System architecture (as built)", "Design")
box(50, 170, 520, 400, HexColor("#F4F7FB"), HexColor("#BCD0E4"))
c.setFillColor(BLUE); c.setFont("SB", 18); c.drawString(70, 540, "Processing System (PS): ARM Cortex-A9")
block(80, 430, 210, 80, "Leaf image", "test set / camera later", LBLUE, BLUE)
block(330, 430, 210, 80, "Preprocess", "64×64 RGB, q = px >> 1", LBLUE, BLUE)
block(330, 300, 210, 80, "PYNQ Python driver", "MMIO writes + polling", LBLUE, BLUE)
block(80, 300, 210, 80, "Result + timing", "ACCEPT / REJECT", LBLUE, BLUE)
block(80, 190, 460, 70, "NumPy INT8 reference (CPU baseline)", "same integer maths, used to check the FPGA", white, BLUE, 15)
arrow(290, 470, 330, 470); arrow(435, 430, 435, 380); arrow(330, 340, 290, 340)
box(690, 170, 540, 400, HexColor("#F2F8F4"), LINE)
c.setFillColor(GREEN); c.setFont("SB", 18); c.drawString(710, 540, "Programmable Logic (PL): our Verilog")
block(720, 430, 480, 80, "tea_cnn_axi: AXI4-Lite registers + image window", "CTRL, STATUS, SCORE0/1, CLASS, CYCLES, ID", HexColor("#D5EBDD"))
block(720, 300, 480, 90, "tea_cnn: complete INT8 CNN", "conv1 → pool → conv2 → pool → conv3 → pool → GAP → FC", HexColor("#D5EBDD"))
block(720, 190, 480, 70, "Block RAM", "image 12 KB + feature maps 12 KB + weights", white, GREEN, 15)
arrow(960, 430, 960, 390); arrow(960, 300, 960, 260)
arrow(540, 355, 690, 455, AMBER); arrow(690, 440, 540, 340, AMBER)
c.setFillColor(AMBER); c.setFont("SB", 14); c.drawCentredString(630, 330, "AXI GP0")
c.setFont("S", 12); c.drawCentredString(630, 313, "100 MHz")
block(80, 70, 340, 70, "Conveyor + air-jet valve", "GPIO → MOSFET driver (later stage)", HexColor("#FFF5E3"), AMBER, 16)
para("The <b>whole CNN now runs in the FPGA</b>. The ARM only prepares the image, writes it over AXI, "
     "starts the accelerator and reads back the class.", 470, 140, 760, 16, GREY)
c.showPage()


# ---------------- 4. PYNQ-Z2 board ----------------
header("PYNQ-Z2 development board", "Hardware platform")
rows = [
    ("SoC", "Xilinx Zynq-7000 XC7Z020-1CLG400C"),
    ("Processor (PS)", "Dual-core ARM Cortex-A9, up to 650 MHz"),
    ("FPGA fabric (PL)", "Artix-7 class logic, 85K logic cells"),
    ("Memory", "512 MB DDR3 (16-bit), 16 MB Quad-SPI flash"),
    ("Storage / boot", "microSD card slot (boot from SD)"),
    ("Network / USB", "Gigabit Ethernet, USB host, USB-JTAG + UART"),
    ("Video / audio", "HDMI in + HDMI out, ADAU1761 audio codec"),
    ("User I/O", "4 LEDs, 2 RGB LEDs, 4 buttons, 2 switches"),
    ("Expansion", "Arduino shield header, Raspberry Pi 40-pin header, 2 × Pmod"),
    ("Power", "Micro-USB or external 7–15 V DC (jumper selected)"),
    ("Software", "PYNQ Linux image: Python + Jupyter running on the ARM"),
]
table(56, 590, ["Feature", "PYNQ-Z2 specification"], rows, [230, 640], 16, 40, bold_first=True)
box(960, 150, 270, 440, LIGHT, LINE)
c.setFillColor(DARK); c.setFont("SB", 19); c.drawString(980, 555, "Why PYNQ-Z2?")
bullets(["ARM + FPGA on one chip, sharing DDR memory",
         "Python/Jupyter makes the CPU baseline and test bench easy",
         "Enough DSP and BRAM for a small INT8 CNN",
         "Low cost, good university support"], 980, 530, 235, 16, 10)
c.showPage()

# ---------------- 5. Zynq-7020 resources (actual) ----------------
header("XC7Z020 FPGA resources: what our design uses", "Hardware platform")
rows = [
    ("Look-up tables (LUTs)", "53,200", "9%"),
    ("Flip-flops", "106,400", "3%"),
    ("Block RAM (36 Kb)", "140  (4.9 Mb)", "7%"),
    ("DSP48E1 slices (25×18 mult)", "220", "3%"),
    ("Clock", "—", "100 MHz, timing met (WNS +0.379 ns)"),
]
table(56, 590, ["Resource", "Available on XC7Z020", "Used by our design (Vivado, implemented)"], rows, [380, 300, 480], 18, 46, bold_first=True)
bullets([
    "Each INT8 multiply-accumulate maps onto <b>one DSP48E1</b> slice.",
    "All weights (≈ 6 KB) and all feature maps fit in on-chip BRAM. No DDR access is needed during inference.",
    "Over <b>90% of the chip is still free</b>, so there is plenty of room to add parallel engines and make it faster.",
], 56, 300, 1160, 19, 12)
c.setFont("S", 13); c.setFillColor(GREY)
c.drawString(56, 60, "Figures from the Vivado 2022.1 implementation report of the tea_cnn block design.")
c.showPage()


# ---------------- 6. Board bring-up ----------------
header("Done: PYNQ-Z2 board bring-up", "Progress")
bullets([
    "Flashed the PYNQ image to microSD and set the boot jumper to <b>SD</b>, power jumper to <b>USB</b>.",
    "Board boots, Jupyter reached over Ethernet at <b>192.168.2.99:9090</b>.",
    "Live hardware test passed:<br/>Python 3.10.4, <b>PYNQ 3.0.0</b>, PYNQ hardware library working, FPGA overlay support available.",
    "PYNQ 3.0.0 pairs with <b>Vivado 2022.1</b>, the version we installed.",
], 56, 590, 470, 18, 14)
ox, oy, dw, dh = image(UP + "01_board_hardware_test_jupyter.png", 560, 150, 670, 440)
caption("Hardware test notebook running on the board (Jupyter)", 560, 125, 670)
c.showPage()

# ---------------- 7. Toolchain ----------------
header("Done: Vivado 2022.1 toolchain set up", "Progress")
bullets([
    "Installed <b>Vivado ML Standard 2022.1</b> (free edition) to D:\\Xilinx with Zynq-7000 device support and cable drivers.",
    "Installed the <b>PYNQ-Z2 board files</b> from the Vivado Store.",
    "Created RTL project <b>tea_leaf_test</b> targeting part <b>xc7z020clg400-1</b> (pynq-z2).",
    "Behavioural simulation flow working in the Vivado simulator (xsim).",
], 56, 590, 470, 18, 14)
image(UP + "02_vivado_project_mac_conv3x3.png", 560, 150, 670, 440)
caption("Vivado project: pynq-z2 part, int8_mac and conv3x3 sources", 560, 125, 670)
c.showPage()

# ---------------- 8. INT8 MAC ----------------
header("Done: INT8 multiply-accumulate (MAC) unit", "RTL design")
para("<b>int8_mac.v</b>: the basic building block of the accelerator.", 56, 590, 600, 19)
bullets([
    "Inputs <b>a</b> (activation) and <b>b</b> (weight): signed 8-bit.",
    "Every clock with <b>en</b>: acc ← acc + a × b (32-bit signed accumulator).",
    "<b>clr</b> starts a new sum. <b>rst</b> is a synchronous reset.",
    "Vivado maps the multiply + add onto <b>one DSP48E1</b> slice.",
    "32-bit accumulator holds over 65,000 worst-case products, far more than one 3×3×16 window (144).",
], 56, 545, 590, 17, 10)
box(680, 330, 550, 260, HexColor("#1E1E1E"), HexColor("#1E1E1E"))
c.setFillColor(HexColor("#9FE3B0")); c.setFont("M", 15)
log = ["==== int8_mac testbench start ====",
       "Dot product test: acc = 100 (expected 100)",
       "Signed test:      acc = 14 (expected 14)",
       "Corner test:      acc = 16257 (expected 16257)",
       "Clear priority:   acc = 0 (expected 0)",
       "Long accumulate:  acc = 16384000",
       "After reset:      acc = 0 (expected 0)",
       "==== 3029 checks, 0 errors ====",
       "*** TEST PASSED ***"]
for i, l in enumerate(log):
    c.drawString(700, 560 - i * 25, l)
caption("Vivado xsim output (behavioural simulation, 30.3 µs)", 680, 305, 550)
stat(680, 120, 170, "3,029", "checks")
stat(870, 120, 170, "0", "errors")
stat(1060, 120, 170, "1", "DSP48E1")
c.showPage()

# ---------------- 9. conv3x3 ----------------
header("Done: 3×3 convolution engine", "RTL design")
# diagram: 9 MACs -> adder tree
c.setFillColor(INK); c.setFont("SB", 16); c.drawString(56, 585, "conv3x3.v  =  9 parallel int8_mac units + adder tree")
for k in range(9):
    xx = 70 + (k % 3) * 120; yy = 470 - (k // 3) * 70
    block(xx, yy, 105, 52, f"MAC {k}", None, HexColor("#D5EBDD"), GREEN, 15)
block(450, 400, 140, 90, "Adder", "tree (9 → 1)", LIGHT, GREEN, 17)
arrow(405, 445, 450, 445)
arrow(590, 445, 630, 445)
c.setFont("SB", 15); c.setFillColor(INK); c.drawString(600, 460, "result")
c.setFont("S", 14); c.setFillColor(GREY)
c.drawString(70, 310, "window: 9 pixels × 8 bit,  kernel: 9 weights × 8 bit (72-bit buses)")
bullets([
    "One beat per input channel; all 9 MACs keep adding across channels.",
    "<b>in_last</b> on the final channel → <b>out_valid</b> 2 cycles later.",
    "Uses <b>9 DSP48E1</b> slices.",
], 56, 290, 600, 17, 8)
box(700, 290, 530, 300, HexColor("#1E1E1E"), HexColor("#1E1E1E"))
c.setFillColor(HexColor("#9FE3B0")); c.setFont("M", 14)
log = ["Test 1 all ones:       result = 9",
       "Test 2 Sobel-X:        result = 8",
       "Test 3 max positive:   result = 147456",
       "Test 4 max negative:   result = -146304",
       "Test 5 three channels: result = 54",
       "Test 6 Sobel-X on 6x6 image:",
       "     64   64   64   64",
       "     96   96   96   96",
       "    128  128  128  128",
       "    160  160  160  160",
       "Test 7 random: 300 pixels, 1-16 channels",
       "==== 321 results checked, 0 errors ====",
       "*** TEST PASSED ***"]
for i, l in enumerate(log):
    c.drawString(718, 565 - i * 21, l)
caption("Vivado xsim output (31.7 µs). Test 6 is a real edge detector.", 700, 268, 530)
stat(700, 120, 160, "321", "results checked")
stat(885, 120, 160, "0", "errors")
stat(1070, 120, 160, "9", "DSP48E1")
c.showPage()

# ---------------- 10. Dataset ----------------
header("Dataset and labelling", "Machine learning")
bullets([
    "Public dataset: <b>tea_leaf_disease_classification</b> (Project-AgML on Hugging Face, from the Kaggle tea-leaf-disease set, CC BY-NC 4.0).",
    "<b>5,867</b> tea leaf photos in 6 classes.",
    "Mapping to our two classes: <b>healthy → ACCEPT</b> (1,000); algal spot, brown blight, gray blight, helopeltis, red spot → <b>REJECT</b> (4,867).",
    "Split 70 / 15 / 15 with the same class balance: <b>4,106 train, 880 validation, 881 test</b>.",
    "Augmentation (flips, small rotations, brightness) on the training set only.",
], 56, 590, 640, 18, 12)
c.setFont("SB", 16); c.setFillColor(GREEN); c.drawString(740, 585, "ACCEPT (healthy)")
for i, f in enumerate(["img010.png", "img011.png", "img013.png"]):
    c.drawImage(ImageReader(EXP + "test_images/" + f), 740 + i * 160, 410, 145, 145)
c.setFont("SB", 16); c.setFillColor(HexColor("#B03A2E")); c.drawString(740, 375, "REJECT (diseased / damaged)")
for i, f in enumerate(["img001.png", "img002.png", "img003.png"]):
    c.drawImage(ImageReader(EXP + "test_images/" + f), 740 + i * 160, 200, 145, 145)
caption("64 × 64 test images as seen by the network", 740, 175, 465)
c.setFont("S", 13); c.setFillColor(GREY)
c.drawString(56, 60, "Later: add photos from our own camera and lighting, and confirm the ACCEPT/REJECT rule with a tea-quality rubric.")
c.showPage()

# ---------------- 11. CNN architecture ----------------
header("CNN designed to fit the hardware", "Machine learning")
rows = [
    ("Preprocess", "RGB → 3×64×64, q = pixel >> 1", "–", "–", "ARM"),
    ("Conv1 3×3 + ReLU + max-pool", "3×64×64 → 8×32×32", "216 + 8", "884,736", "FPGA"),
    ("Conv2 3×3 + ReLU + max-pool", "8×32×32 → 16×16×16", "1,152 + 16", "1,179,648", "FPGA"),
    ("Conv3 3×3 + ReLU + max-pool", "16×16×16 → 32×8×8", "4,608 + 32", "1,179,648", "FPGA"),
    ("Global average pool", "32×8×8 → 32", "–", "–", "ARM (first)"),
    ("Dense", "32 → 2 scores", "64 + 2", "64", "ARM (first)"),
]
y = table(56, 590, ["Layer", "Shape", "Weights", "MACs", "Runs on"], rows, [370, 300, 170, 170, 150], 16, 42, bold_first=True)
bullets([
    "Every convolution is 3×3, stride 1, zero padding 1, so <b>one conv3x3 engine runs all three layers</b>.",
    "Total: <b>6,040 weights (≈ 6 KB)</b> and <b>3.24 million MACs</b> per image.",
    "Tried and rejected: a wider 16/32/64 network (94.4%, 4× more FPGA cycles) and 40 epochs only (92.2%).",
], 56, y - 25, 1160, 18, 10)
c.showPage()

# ---------------- 12. INT8 quantization ----------------
header("INT8 quantisation: an integer-only rule the hardware can match", "Machine learning")
bullets([
    "Quantisation-aware training, then export to <b>symmetric INT8</b> (no zero points, so padding is a real 0).",
    "Per-channel weight scales. Each layer's rescale is turned into an integer multiplier <b>M</b> (15-bit) and shift <b>S</b> (21–24).",
    "A NumPy reference (<b>tea_int8_ref.py</b>) does the whole network with integers only. It is the golden model for the RTL and the ARM-only baseline.",
], 56, 590, 1160, 18, 10)
box(56, 230, 1168, 175, HexColor("#1E1E1E"), HexColor("#1E1E1E"))
c.setFillColor(HexColor("#9FE3B0")); c.setFont("M", 18)
c.drawString(80, 370, "acc = bias[oc] + Σ  x[ic][y+ky-1][x+kx-1] · w[oc][ic][ky][kx]      (int32)")
c.drawString(80, 330, "out = clamp( (acc · M[oc] + 2^(S-1)) >>> S[oc] , 0, 127 )   (ReLU = clamp)")
c.drawString(80, 290, "pool = max of 2×2     gap = (Σ 8×8 + 32) >> 6     class = argmax(scores)")
c.setFillColor(HexColor("#BBBBBB")); c.setFont("S", 14)
c.drawString(80, 250, "acc stays inside 25 bits, so acc · M fits one DSP48E1 (25 × 18).")
c.setFillColor(INK)
para("Exported for the FPGA: <b>.mem</b> files (weights packed exactly like the conv3x3 kernel port, bias, M, S) and test vectors "
     "with the expected output of <b>every</b> layer for one image.", 56, 200, 1160, 18)
c.showPage()

# ---------------- 13. Results ----------------
header("Results: INT8 model accuracy on 881 test images", "Machine learning")
stat(56, 470, 260, "96.4%", "INT8 accuracy")
stat(336, 470, 260, "96.0%", "balanced accuracy")
stat(56, 340, 260, "96.1%", "float32 accuracy", GREY)
stat(336, 340, 260, "≈ 6 KB", "total weights", BLUE)
c.setFillColor(INK); c.setFont("SB", 18); c.drawString(660, 585, "INT8 confusion matrix")
# matrix
mx, my, cw, ch = 860, 395, 170, 70
c.setFont("SB", 15); c.setFillColor(GREY)
c.drawCentredString(mx + cw / 2, my + 2 * ch + 12, "pred ACCEPT"); c.drawCentredString(mx + cw * 1.5, my + 2 * ch + 12, "pred REJECT")
c.drawRightString(mx - 12, my + ch + 28, "true ACCEPT (150)"); c.drawRightString(mx - 12, my + 28, "true REJECT (731)")
vals = [[143, 7], [25, 706]]
for i in range(2):
    for j in range(2):
        good = i == j
        c.setFillColor(HexColor("#CFE8D7") if good else HexColor("#F8E1DD"))
        c.setStrokeColor(white); c.setLineWidth(3)
        c.rect(mx + j * cw, my + (1 - i) * ch, cw, ch, fill=1, stroke=1)
        c.setFillColor(INK); c.setFont("SB", 26); c.drawCentredString(mx + j * cw + cw / 2, my + (1 - i) * ch + 25, str(vals[i][j]))
para("ACCEPT: precision 85.1%, recall 95.3%. REJECT: precision 99.0%, recall 96.6%.<br/>"
     "25 of 731 bad leaves (3.4%) would pass; 7 of 150 good leaves (4.7%) would be rejected.",
     660, 382, 570, 15, GREY)
image(EXP + "training_curves.png", 56, 55, 1168, 245)
c.showPage()

# ---------------- 14. Accelerator RTL block diagram ----------------
header("Accelerator block diagram (Verilog RTL)", "RTL design")
# row 1
G2 = HexColor("#D5EBDD"); MEM = HexColor("#FFFFFF")
def mem(x, y, w, h, t, s):
    block(x, y, w, h, t, s, HexColor("#EEF2F7"), BLUE, 15)
block(56, 470, 200, 90, "AXI4-Lite", "registers + image window", HexColor("#FFF5E3"), AMBER, 16)
mem(296, 470, 170, 90, "img_buf", "3×64×64, 12 KB")
block(506, 470, 200, 90, "conv_layer 1", "3 → 8 ch, 64×64", G2)
block(746, 470, 170, 90, "maxpool2", "64 → 32", G2)
mem(956, 470, 170, 90, "buf1", "8×32×32, 8 KB")
arrow(256, 515, 296, 515); arrow(466, 515, 506, 515); arrow(706, 515, 746, 515); arrow(916, 515, 956, 515)
# row 2
block(56, 320, 200, 90, "conv_layer 2", "8 → 16 ch, 32×32", G2)
block(296, 320, 170, 90, "maxpool2", "32 → 16", G2)
mem(506, 320, 170, 90, "buf2", "16×16×16, 4 KB")
block(716, 320, 200, 90, "conv_layer 3", "16 → 32 ch, 16×16", G2)
block(956, 320, 170, 90, "maxpool2", "16 → 8 (streamed)", G2)
# connector from buf1 down to conv2
c.setStrokeColor(GREY); c.setLineWidth(2.2)
c.line(1041, 470, 1041, 440); c.line(1041, 440, 156, 440); arrow(156, 440, 156, 410)
arrow(256, 365, 296, 365); arrow(466, 365, 506, 365); arrow(676, 365, 716, 365); arrow(916, 365, 956, 365)
block(1150, 320, 90, 90, "GAP+FC", "argmax", G2, GREEN, 14)
arrow(1126, 365, 1150, 365)
c.setStrokeColor(AMBER); c.setLineWidth(2.2)
c.line(1195, 410, 1195, 590); c.line(1195, 590, 156, 590); arrow(156, 590, 156, 560, AMBER)
c.setFillColor(AMBER); c.setFont("SB", 13); c.drawString(600, 597, "SCORE0, SCORE1, CLASS, CYCLES → registers")
# inside conv_layer
box(56, 70, 640, 220, LIGHT, LINE)
c.setFillColor(DARK); c.setFont("SB", 17); c.drawString(76, 262, "Inside each conv_layer")
block(76, 150, 170, 80, "Weight ROMs", "w, bias, M, S (.mem)", MEM, GREEN, 15)
block(276, 150, 170, 80, "conv3x3", "9 × int8_mac", G2, GREEN, 16)
block(476, 150, 200, 80, "Requant + ReLU", "(acc·M + r) >> S, 0..127", G2, GREEN, 15)
arrow(246, 190, 276, 190); arrow(446, 190, 476, 190)
c.setFont("S", 13); c.setFillColor(GREY)
c.drawString(76, 100, "3×3 window with zero padding read from BRAM, one channel per beat.")
c.drawString(76, 82, "Requant runs in its own 4-stage pipeline, so it adds no time.")
rows = [("conv1 + pool1", "≈ 0.88 M", "8.85 ms"), ("conv2 + pool2", "≈ 1.18 M", "11.8 ms"),
        ("conv3 + pool3 + GAP/FC", "≈ 1.18 M", "11.8 ms"), ("**Whole image**", "**3,244,065**", "**32.44 ms**")]
table(730, 290, ["Stage", "Clock cycles", "@ 100 MHz"], rows, [250, 150, 110], 15, 40)
c.showPage()

# ---------------- 15. Verification ----------------
header("Verification: every block checked against the Python golden model", "Verification")
rows = [
    ("int8_mac", "3,029 checks", "0", "Vivado xsim"),
    ("conv3x3", "321 results", "0", "Vivado xsim"),
    ("conv_layer (conv1)", "32,768 output pixels", "0", "Vivado xsim"),
    ("conv_layer (conv2, conv3)", "16,384 + 8,192 pixels", "0", "Icarus Verilog"),
    ("maxpool2 (pool1, 2, 3)", "14,336 pooled pixels", "0", "Vivado xsim"),
    ("gap_fc", "64 GAP values + 2 score sets", "0", "Vivado xsim"),
    ("tea_cnn (full CNN)", "every layer's tensor, 2 images", "0", "Vivado xsim"),
    ("tea_cnn_axi (AXI wrapper)", "registers + image 0 (ACCEPT)", "0", "Vivado xsim"),
    ("tea_cnn_axi on 100 images", "FPGA = Python, 100 / 100", "0", "Icarus Verilog"),
]
y = table(56, 590, ["Block", "What was checked", "Errors", "Simulator"], rows, [380, 420, 120, 240], 17, 42, bold_first=True)
para("Golden model: <b>tea_int8_ref.py</b> (integer-only NumPy). Test vectors hold the expected output of every layer, "
     "so a mismatch points straight to the failing block.", 56, y - 20, 1160, 17, GREY)
c.showPage()

# ---------------- 16. Vivado block design ----------------
header("Vivado block design on the PYNQ-Z2", "System integration")
image(UPL + "06_block_design_tea_bd.png", 40, 150, 760, 440)
caption("Block design tea_bd in Vivado 2022.1 (IP Integrator)", 40, 125, 760)
bullets([
    "<b>ZYNQ7 Processing System</b> with the PYNQ-Z2 board preset (DDR, MIO).",
    "<b>M_AXI_GP0 → AXI Interconnect → tea_cnn_axi_0</b> (our RTL, added with Add Module).",
    "<b>FCLK_CLK0 = 100 MHz</b> clocks the PS port, interconnect and CNN.",
    "<b>rst_ps7_0_100M</b> gives the synchronised peripheral_aresetn.",
    "Base address <b>0x4000_0000</b>, 32 KB window.",
], 830, 590, 400, 16, 8)
rows = [("0x00", "CTRL (start)"), ("0x04", "STATUS"), ("0x08/0C", "SCORE0/1"), ("0x10", "CLASS"),
        ("0x14", "CYCLES"), ("0x18", "ID 0x7EA10001"), ("0x4000", "IMAGE 12,288 B")]
table(830, 300, ["Offset", "Register"], rows, [130, 270], 13, 27)
c.showPage()

# ---------------- 17. Implementation results ----------------
header("Implementation results (Vivado, 100 MHz)", "System integration")
stat(56, 470, 180, "+0.379", "WNS (ns), setup met")
stat(250, 470, 180, "+0.049", "WHS (ns), hold met")
stat(444, 470, 180, "0", "failing endpoints")
stat(638, 470, 180, "9%", "LUTs", BLUE)
stat(832, 470, 180, "7%", "BRAM", BLUE)
stat(1026, 470, 180, "3%", "DSP · 3% FF", BLUE)
image(P + "presentation/img/timing_crop.png", 56, 140, 560, 300)
caption("Design Timing Summary: all user timing constraints met", 56, 115, 560)
image(P + "presentation/img/power_crop.png", 660, 140, 560, 300)
caption("Power: 1.428 W total, 1.256 W is the ARM (PS7); CNN logic ≈ 0.03 W", 660, 115, 560)
c.showPage()

# ---------------- 18. Board results ----------------
header("Running on the real PYNQ-Z2 board", "Board results")
stat(56, 470, 270, "32.44 ms", "FPGA accelerator per image")
stat(346, 470, 270, "132.41 ms", "Python on the ARM", GREY)
stat(636, 470, 270, "≈ 4.1×", "faster on the FPGA", BLUE)
stat(926, 470, 290, "bit-exact", "FPGA scores = Python scores", GREEN)
box(56, 150, 640, 290, HexColor("#1E1E1E"), HexColor("#1E1E1E"))
c.setFillColor(HexColor("#9FE3B0")); c.setFont("M", 15)
log = ["overlay loaded, tea_cnn_axi_0 @ 0x40000000, 100 MHz",
       "ID register = 0x7EA10001",
       "",
       "img010.png",
       "FPGA   scores [ACCEPT, REJECT] = [5013, -8759] -> ACCEPT",
       "Python scores [ACCEPT, REJECT] = [5013, -8759] -> ACCEPT",
       "bit exact: True",
       "",
       "FPGA accelerator : 3,244,065 cycles = 32.44 ms",
       "FPGA end to end  : 33.34 ms (image load 0.66 ms)",
       "Python on the ARM: 132.41 ms"]
for i, l in enumerate(log):
    c.drawString(74, 410 - i * 23, l)
caption("Jupyter notebook output on the board (PYNQ 3.0.1)", 56, 125, 640)
bullets([
    "Same cycle count on the board as in simulation: <b>3,244,065</b>.",
    "Loading the image over AXI adds only <b>0.66 ms</b>.",
    "First 20 test images on the board: all <b>bit-exact with Python</b> and all match their labels (≈ 33.3 ms vs ≈ 132 ms each).",
    "The full 100-image board summary is being recorded for the report.",
], 730, 430, 490, 16, 10)
c.showPage()

# ---------------- 19. Own photo test ----------------
header("Testing with our own leaf photo", "Board results")
image(UPL + "14_own_leaf_photo_reject.png", 56, 170, 520, 400)
caption("Own photo, leaf on a black background", 56, 145, 520)
bullets([
    "FPGA and Python gave <b>identical scores</b> [-10931, 4947] → REJECT, in 32.44 ms. The hardware is correct.",
    "The REJECT comes from the model, not the hardware: every training image shows a leaf on a <b>white background</b>, so a black background is new to it.",
    "<b>Lesson:</b> the model must see photos from our own camera, background and lighting before it can be trusted on the conveyor.",
    "<b>Fix:</b> fixed white background in the inspection area, plus our own labelled photos added to training. New weights only need a re-export and rebuild.",
], 620, 570, 600, 18, 14)
c.showPage()

# ---------------- 20. Progress summary ----------------
header("Progress summary", "Status")
items = [
    ("done", "PYNQ-Z2 bring-up, Vivado 2022.1 + board files"),
    ("done", "INT8 MAC and 3×3 convolution engine, verified"),
    ("done", "Dataset mapped to ACCEPT/REJECT, CNN trained, INT8 model 96.4%"),
    ("done", "conv_layer, maxpool2, gap_fc and full tea_cnn in RTL, 0 errors"),
    ("done", "AXI4-Lite wrapper + Vivado block design, timing met at 100 MHz"),
    ("done", "Bitstream running on the board: bit-exact, 32.44 ms vs 132.41 ms"),
    ("next", "Record the full 100-image board summary for the report"),
    ("next", "Own camera photos + retraining for real backgrounds"),
    ("next", "Speed-up: line buffer, parallel channels, AXI DMA"),
    ("later", "Camera capture, conveyor and air-jet sorting prototype"),
]
y = 590
for st, t in items:
    col = {"done": GREEN, "next": AMBER, "later": GREY}[st]
    c.setFillColor(col); c.roundRect(70, y - 30, 90, 30, 6, fill=1, stroke=0)
    c.setFillColor(white); c.setFont("SB", 14); c.drawCentredString(115, y - 20, st.upper())
    c.setFillColor(INK); c.setFont("S", 19); c.drawString(180, y - 22, t)
    y -= 48
c.showPage()

# ---------------- 21. Next steps ----------------
header("Next steps", "Plan")
cols = [
    ("Faster accelerator", GREEN, [
        "Line buffer: full 3×3 window each clock (today 9 reads per beat)",
        "Several output channels in parallel (DSPs 97% free)",
        "AXI DMA for image transfer",
        "Re-measure latency and power",
    ]),
    ("Better on real leaves", BLUE, [
        "Photos from our own camera and lighting",
        "Fixed white background in the inspection area",
        "Retrain, re-export weights, rebuild bitstream",
        "Report precision / recall on our own photos",
    ]),
    ("Sorting system", AMBER, [
        "USB camera + leaf crop on the ARM",
        "Conveyor + position sensor",
        "Solenoid valve via MOSFET driver",
        "End-to-end throughput test",
    ]),
]
for i, (t, col, its) in enumerate(cols):
    x = 56 + i * 395
    box(x, 120, 375, 470, white, LINE)
    c.setFillColor(col); c.rect(x, 545, 375, 45, fill=1, stroke=0)
    c.setFillColor(white); c.setFont("SB", 19); c.drawString(x + 18, 560, t)
    bullets(its, x + 18, 520, 340, 17, 14)
c.setFont("S", 15); c.setFillColor(GREY)
c.drawString(56, 80, "Final report: CPU vs FPGA accuracy (bit-exact), latency, throughput, LUT/BRAM/DSP use and power, on the board.")
c.showPage()


c.save()
