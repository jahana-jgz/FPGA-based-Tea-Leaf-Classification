"""
tea_int8_v2.py - Full INT8 (integer-only) version of TeaLeafCNN + FPGA export.

Works with the network trained in cnn_train.ipynb:
  conv1 3->8  3x3 pad1, ReLU, maxpool2     64x64 -> 32x32
  conv2 8->16 3x3 pad1, ReLU, maxpool2     32x32 -> 16x16
  flatten (CHW order, 4096)
  fc1 4096->32, ReLU
  fc2 32->2  -> scores [healthy, infected]

Inference needs only NumPy (+ Pillow to load images), so this file also runs on
the PYNQ-Z2 ARM. It DEFINES the exact arithmetic the Verilog must reproduce:

  q0  = pixel >> 1                    int8 0..127, CHW 3x64x64  (real value = q0 * 2/255)
  every conv / fc1 output, per output channel oc:
     acc = bias[oc] + sum( x * w )                                   int32
     out = clamp( (acc * M[oc] + (1 << (S[oc]-1))) >>> S[oc], 0, 127 )   (clamp at 0 = ReLU)
  max-pool 2x2 is done on the int8 outputs
  fc2: scores = W2 @ fc1_out + b2  (int32), class = argmax, a tie gives 'healthy'

Symmetric quantization everywhere (zero point 0), so zero padding is a real 0.
Weights: per-output-channel int8 (-127..127). Activations: one scale per layer.
M is 15 bits (16384..32767), S is the right shift.
"""
import json
import os

import numpy as np

CLASSES = ["healthy", "infected"]
DECISION = {"healthy": "ACCEPT", "infected": "REJECT"}
S_IN = 2.0 / 255.0          # q0 = pixel >> 1, so pixel/255 ~= q0 * 2/255

# ----------------------------------------------------------------------------
# Shared building blocks
# ----------------------------------------------------------------------------

def preprocess(rgb_uint8_64x64):
    """HxWx3 uint8 RGB (already 64x64) -> 3x64x64 int8 (0..127)."""
    img = np.asarray(rgb_uint8_64x64, dtype=np.uint8)
    assert img.shape == (64, 64, 3), "resize the leaf image to 64x64 RGB first"
    return (img >> 1).astype(np.int8).transpose(2, 0, 1).copy()


def load_image(path):
    """Load any image and resize to 64x64 RGB exactly like training did."""
    from PIL import Image
    im = Image.open(path).convert("RGB").resize((64, 64), Image.BILINEAR)
    return np.asarray(im, dtype=np.uint8)


def _im2col(x, dtype):
    c, h, w = x.shape
    xp = np.zeros((c, h + 2, w + 2), dtype=dtype)
    xp[:, 1:-1, 1:-1] = x
    cols = np.empty((c, 3, 3, h, w), dtype=dtype)
    for ky in range(3):
        for kx in range(3):
            cols[:, ky, kx] = xp[:, ky:ky + h, kx:kx + w]
    return cols.reshape(c * 9, h * w)


def conv3x3(x, w, b, dtype):
    """x: ICxHxW, w: OCxICx3x3, b: OC -> OCxHxW (zero padding 1)."""
    _, h, wd = x.shape
    out = w.reshape(w.shape[0], -1).astype(dtype) @ _im2col(x, dtype)
    out += b.astype(dtype)[:, None]
    return out.reshape(w.shape[0], h, wd)


def maxpool2(x):
    c, h, w = x.shape
    return x.reshape(c, h // 2, 2, w // 2, 2).max(axis=(2, 4))


def requant_relu(acc, M, S):
    """int32 acc (channel first) -> int8 0..127."""
    a = acc.astype(np.int64)
    shape = (-1,) + (1,) * (acc.ndim - 1)
    M = M.astype(np.int64).reshape(shape)
    S = S.astype(np.int64).reshape(shape)
    y = (a * M + (np.int64(1) << (S - 1))) >> S
    return np.clip(y, 0, 127).astype(np.int8)

# ----------------------------------------------------------------------------
# Float reference (same maths as the PyTorch model, in NumPy)
# ----------------------------------------------------------------------------

def forward_float(W, x_chw):
    """W: dict of float arrays from model.state_dict(). x: 3x64x64 float. Returns dict of activations."""
    t = {}
    y = np.maximum(conv3x3(x_chw, W["conv1.weight"], W["conv1.bias"], np.float64), 0)
    t["conv1_out"] = y
    y = maxpool2(y)
    y = np.maximum(conv3x3(y, W["conv2.weight"], W["conv2.bias"], np.float64), 0)
    t["conv2_out"] = y
    y = maxpool2(y).reshape(-1)
    y = np.maximum(W["fc1.weight"] @ y + W["fc1.bias"], 0)
    t["fc1_out"] = y
    t["scores"] = W["fc2.weight"] @ y + W["fc2.bias"]
    return t

# ----------------------------------------------------------------------------
# Quantization
# ----------------------------------------------------------------------------

def _quant_weight_per_channel(w):
    wf = w.reshape(w.shape[0], -1)
    s = np.abs(wf).max(axis=1) / 127.0
    s[s == 0] = 1.0
    q = np.clip(np.round(wf / s[:, None]), -127, 127).astype(np.int8)
    return q.reshape(w.shape), s


def _multiplier(m):
    """real multiplier m -> (M 15-bit, S) with m ~= M / 2^S."""
    M = np.zeros(len(m), dtype=np.int64)
    S = np.zeros(len(m), dtype=np.int64)
    for i, v in enumerate(m):
        e = int(np.floor(np.log2(v)))
        s = 14 - e
        mm = int(round(v * (1 << s)))
        if mm >= 32768:
            mm //= 2
            s -= 1
        assert 16384 <= mm <= 32767 and 1 <= s <= 62, (v, mm, s)
        M[i], S[i] = mm, s
    return M.astype(np.uint16), S.astype(np.uint8)


def build_int8_model(W, calib_imgs_uint8, percentile=99.99):
    """
    W: {name: float ndarray} from model.state_dict().
    calib_imgs_uint8: N x 64 x 64 x 3 uint8 training images (a few hundred is plenty).
    Returns (qmodel dict of int arrays, info dict of scales).
    """
    W = {k: np.asarray(v, dtype=np.float64) for k, v in W.items()}
    acts = {"conv1_out": [], "conv2_out": [], "fc1_out": []}
    for img in calib_imgs_uint8:
        x = preprocess(img).astype(np.float64) * S_IN
        t = forward_float(W, x)
        for k in acts:
            acts[k].append(t[k].reshape(-1))
    s_act = {}
    for k, v in acts.items():
        v = np.concatenate(v)
        s_act[k] = max(float(np.percentile(v, percentile)), 1e-6) / 127.0

    q, info = {}, {"s_in": S_IN, "percentile": percentile, "layers": {}}
    s_prev = S_IN
    for name, key, out in (("conv1", "conv1", "conv1_out"),
                           ("conv2", "conv2", "conv2_out"),
                           ("fc1", "fc1", "fc1_out")):
        wq, s_w = _quant_weight_per_channel(W[key + ".weight"])
        b = np.round(W[key + ".bias"] / (s_prev * s_w)).astype(np.int32)
        M, S = _multiplier(s_prev * s_w / s_act[out])
        q[name + "_w"], q[name + "_b"], q[name + "_M"], q[name + "_S"] = wq, b, M, S
        info["layers"][name] = {"s_in": s_prev, "s_out": s_act[out], "s_w": s_w.tolist(),
                                "shape": list(wq.shape)}
        s_prev = s_act[out]
    wq, s_w = _quant_weight_per_channel(W["fc2.weight"])
    q["fc2_w"] = wq
    q["fc2_b"] = np.round(W["fc2.bias"] / (s_prev * s_w)).astype(np.int32)
    info["layers"]["fc2"] = {"s_in": s_prev, "s_w": s_w.tolist(), "shape": list(wq.shape)}
    return q, info

# ----------------------------------------------------------------------------
# Integer-only inference (what the FPGA computes)
# ----------------------------------------------------------------------------

def forward_int(q, q0, return_all=False):
    """q0: 3x64x64 int8. Returns int32 scores (2,) [healthy, infected]."""
    t = {"input_q0": q0}
    x = q0
    for i in (1, 2):
        acc = conv3x3(x, q[f"conv{i}_w"], q[f"conv{i}_b"], np.int32)
        y = requant_relu(acc, q[f"conv{i}_M"], q[f"conv{i}_S"])
        x = maxpool2(y)
        t[f"conv{i}_acc"], t[f"conv{i}_out"], t[f"pool{i}"] = acc, y, x
    v = x.reshape(-1).astype(np.int32)                        # CHW flatten = PyTorch flatten
    acc = q["fc1_w"].astype(np.int32) @ v + q["fc1_b"]
    y = requant_relu(acc, q["fc1_M"], q["fc1_S"])
    scores = q["fc2_w"].astype(np.int32) @ y.astype(np.int32) + q["fc2_b"]
    t["fc1_acc"], t["fc1_out"], t["scores"] = acc, y, scores
    return (scores, t) if return_all else scores


def load_model(path="tea_int8_model.npz"):
    d = np.load(path)
    return {k: d[k] for k in d.files}


def predict(q, rgb_uint8_64x64):
    s = forward_int(q, preprocess(rgb_uint8_64x64))
    cls = CLASSES[int(np.argmax(s))]
    return cls, DECISION[cls], s

# ----------------------------------------------------------------------------
# Export (.mem files in the same format as tb_conv_layer.v reads)
# ----------------------------------------------------------------------------

def _hex(v, bits):
    return format(int(v) & ((1 << bits) - 1), "0%dX" % (bits // 4))


def _write_mem(path, header, values, bits):
    with open(path, "w") as f:
        for h in header.split("\n"):
            f.write("// " + h + "\n")
        for v in np.asarray(values).reshape(-1):
            f.write(_hex(v, bits) + "\n")


def _write_kernels(path, name, w):
    oc, ic = w.shape[:2]
    with open(path, "w") as f:
        f.write(f"// {name} weights int8, shape {tuple(w.shape)}\n")
        f.write(f"// one line per (oc, ic): line = oc*{ic} + ic ; 72 bits = w[k=8]..w[k=0], k = row*3+col\n")
        for o in range(oc):
            for c in range(ic):
                k = w[o, c].reshape(-1)
                f.write("".join(_hex(k[j], 8) for j in range(8, -1, -1)) + "\n")


def export_all(q, info, out_dir, test_imgs_uint8, test_labels, vector_index=0, n_test_images=100,
               extra_info=None):
    from PIL import Image
    mem = os.path.join(out_dir, "mem")
    tv = os.path.join(out_dir, "test_vectors")
    ti = os.path.join(out_dir, "test_images")
    for d in (mem, tv, ti):
        os.makedirs(d, exist_ok=True)

    for L in ("conv1", "conv2"):
        _write_kernels(os.path.join(mem, f"{L}_w.mem"), L, q[f"{L}_w"])
    for L in ("conv1", "conv2", "fc1"):
        _write_mem(os.path.join(mem, f"{L}_b.mem"), f"{L} bias int32, one per output channel", q[f"{L}_b"], 32)
        _write_mem(os.path.join(mem, f"{L}_M.mem"), f"{L} requant multiplier M (unsigned 15-bit)", q[f"{L}_M"], 16)
        _write_mem(os.path.join(mem, f"{L}_S.mem"), f"{L} requant shift S", q[f"{L}_S"], 8)
    _write_mem(os.path.join(mem, "fc1_w.mem"),
               "fc1 weights int8, shape (32, 4096), line = out*4096 + in\n"
               "in = c*256 + y*16 + x  (CHW flatten of pool2, same as PyTorch)", q["fc1_w"], 8)
    _write_mem(os.path.join(mem, "fc2_w.mem"), "fc2 weights int8, shape (2, 32), line = class*32 + in",
               q["fc2_w"], 8)
    _write_mem(os.path.join(mem, "fc2_b.mem"), "fc2 bias int32 [healthy, infected]", q["fc2_b"], 32)

    # one test image with every intermediate tensor
    img = test_imgs_uint8[vector_index]
    Image.fromarray(img).save(os.path.join(tv, "image.png"))
    scores, t = forward_int(q, preprocess(img), return_all=True)
    desc = {
        "input_q0": ("input int8, shape (3,64,64), CHW", 8),
        "conv1_acc": ("conv1 accumulator incl. bias, int32, (8, 64, 64)", 32),
        "conv1_out": ("conv1 after requant+ReLU, int8, (8, 64, 64)", 8),
        "pool1": ("pool1 int8, (8, 32, 32)", 8),
        "conv2_acc": ("conv2 accumulator incl. bias, int32, (16, 32, 32)", 32),
        "conv2_out": ("conv2 after requant+ReLU, int8, (16, 32, 32)", 8),
        "pool2": ("pool2 int8, (16, 16, 16) = fc1 input in CHW order", 8),
        "fc1_acc": ("fc1 accumulator incl. bias, int32, (32,)", 32),
        "fc1_out": ("fc1 after requant+ReLU, int8, (32,)", 8),
        "scores": ("final scores int32 [healthy, infected]", 32),
    }
    for k, (h, bits) in desc.items():
        _write_mem(os.path.join(tv, k + ".mem"), h, t[k], bits)
    np.savez(os.path.join(tv, "all_tensors.npz"), **t)

    # 100 test images for the CPU-vs-FPGA check on PYNQ
    with open(os.path.join(ti, "labels.csv"), "w") as f:
        f.write("file,label,class,expected_int8_class\n")
        for i in range(min(n_test_images, len(test_imgs_uint8))):
            fn = "img%03d.png" % i
            Image.fromarray(test_imgs_uint8[i]).save(os.path.join(ti, fn))
            pred = int(np.argmax(forward_int(q, preprocess(test_imgs_uint8[i]))))
            f.write(f"{fn},{int(test_labels[i])},{CLASSES[int(test_labels[i])]},{CLASSES[pred]}\n")

    np.savez(os.path.join(out_dir, "tea_int8_model.npz"), **q)
    meta = dict(info)
    meta["classes"] = CLASSES
    meta["test_vector_image_index"] = int(vector_index)
    meta["test_vector_scores"] = scores.tolist()
    if extra_info:
        meta.update(extra_info)
    with open(os.path.join(out_dir, "model_info.json"), "w") as f:
        json.dump(meta, f, indent=1)
    import shutil
    shutil.copy(os.path.abspath(__file__), os.path.join(out_dir, "tea_int8_v2.py"))
    return scores


if __name__ == "__main__":
    import sys, time
    m = load_model(sys.argv[1] if len(sys.argv) > 1 else "tea_int8_model.npz")
    for p in sys.argv[2:]:
        t0 = time.time()
        cls, dec, s = predict(m, load_image(p))
        print(f"{p}: {cls.upper()} ({dec})  scores={s.tolist()}  ({(time.time()-t0)*1000:.1f} ms)")
