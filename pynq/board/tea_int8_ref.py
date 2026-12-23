"""
tea_int8_ref.py  -  Integer-only reference inference for the Tea Leaf INT8 CNN.

Needs only NumPy (and Pillow for loading images), so it runs on the PYNQ-Z2 ARM.
This file DEFINES the exact arithmetic the Verilog accelerator must reproduce.

Network (input 64x64 RGB):
  q0  = pixel >> 1                         -> int8 0..127, shape 3x64x64
  L1  conv3x3 pad1  3->C1  + bias, requant+ReLU -> C1x64x64, maxpool2 -> C1x32x32
  L2  conv3x3 pad1 C1->C2  + bias, requant+ReLU -> C2x32x32, maxpool2 -> C2x16x16
  L3  conv3x3 pad1 C2->C3  + bias, requant+ReLU -> C3x16x16, maxpool2 -> C3x8x8
  GAP sum over 8x8 (int32), avg = (sum + 32) >> 6           -> C3 int8 0..127
  FC  int8 weights, int32 bias -> 2 int32 scores; class = argmax

Per conv layer, for every output channel oc and pixel:
  acc  = bias[oc] + sum_{ic,ky,kx} x[ic, y+ky-1, x+kx-1] * w[oc,ic,ky,kx]   (int32, zero padding)
  out  = clamp( (acc * M[oc] + (1 << (S[oc]-1))) >> S[oc], 0, 127 )        (arithmetic shift)
The clamp at 0 is the ReLU. Max-pooling is done on the int8 outputs.
All zero points are 0 (symmetric quantization), so zero padding is real zero.
"""
import numpy as np

CLASS_NAMES = ["ACCEPT", "REJECT"]


def load_model(path="tea_int8_model.npz"):
    d = np.load(path)
    return {k: d[k] for k in d.files}


def preprocess(rgb_uint8_64x64):
    """HxWx3 uint8 RGB image (already 64x64) -> 3x64x64 int8 tensor (0..127)."""
    img = np.asarray(rgb_uint8_64x64, dtype=np.uint8)
    assert img.shape == (64, 64, 3), "resize the leaf image to 64x64 RGB first"
    return (img >> 1).astype(np.int8).transpose(2, 0, 1).copy()


def load_image(path):
    """Load any image file and resize it to 64x64 RGB exactly like training did."""
    from PIL import Image
    im = Image.open(path).convert("RGB").resize((64, 64), Image.BILINEAR)
    return np.asarray(im, dtype=np.uint8)


def conv3x3_acc(x, w, b):
    """x: ICxHxW int8, w: OCxICx3x3 int8, b: OC int32 -> OCxHxW int32 accumulators."""
    ic, h, wd = x.shape
    xp = np.zeros((ic, h + 2, wd + 2), dtype=np.int32)
    xp[:, 1:-1, 1:-1] = x
    # im2col: (IC*9) x (H*W)
    cols = np.empty((ic, 3, 3, h, wd), dtype=np.int32)
    for ky in range(3):
        for kx in range(3):
            cols[:, ky, kx] = xp[:, ky:ky + h, kx:kx + wd]
    cols = cols.reshape(ic * 9, h * wd)
    acc = w.reshape(w.shape[0], -1).astype(np.int32) @ cols
    acc += b.astype(np.int32)[:, None]
    return acc.reshape(w.shape[0], h, wd)


def requant_relu(acc, M, S):
    """int32 acc -> int8 0..127 using per-channel multiplier M and shift S."""
    a = acc.astype(np.int64)
    M = M.astype(np.int64).reshape(-1, *([1] * (acc.ndim - 1)))
    S = S.astype(np.int64).reshape(-1, *([1] * (acc.ndim - 1)))
    y = (a * M + (np.int64(1) << (S - 1))) >> S
    return np.clip(y, 0, 127).astype(np.int8)


def maxpool2(x):
    c, h, w = x.shape
    return x.reshape(c, h // 2, 2, w // 2, 2).max(axis=(2, 4))


def forward(model, q0, return_all=False):
    """q0: 3x64x64 int8. Returns int32 scores (2,) and optionally all intermediates."""
    t = {"q0": q0}
    x = q0
    for i in (1, 2, 3):
        acc = conv3x3_acc(x, model[f"conv{i}_w"], model[f"conv{i}_b"])
        y = requant_relu(acc, model[f"conv{i}_M"], model[f"conv{i}_S"])
        x = maxpool2(y)
        t[f"conv{i}_acc"], t[f"conv{i}_out"], t[f"pool{i}"] = acc, y, x
    gsum = x.astype(np.int32).sum(axis=(1, 2))
    g = ((gsum + 32) >> 6).astype(np.int8)
    scores = model["fc_w"].astype(np.int32) @ g.astype(np.int32) + model["fc_b"].astype(np.int32)
    t["gap"], t["scores"] = g, scores
    return (scores, t) if return_all else scores


def predict(model, rgb_uint8_64x64):
    scores = forward(model, preprocess(rgb_uint8_64x64))
    return CLASS_NAMES[int(np.argmax(scores))], scores


if __name__ == "__main__":
    import sys, time
    m = load_model(sys.argv[1] if len(sys.argv) > 1 else "tea_int8_model.npz")
    for p in sys.argv[2:]:
        img = load_image(p)
        t0 = time.time()
        cls, s = predict(m, img)
        print(f"{p}: {cls}  scores={s.tolist()}  ({(time.time()-t0)*1000:.1f} ms)")
