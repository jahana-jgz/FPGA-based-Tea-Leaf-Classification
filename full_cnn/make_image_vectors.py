"""
make_image_vectors.py - build test vectors for tb_tea_cnn_images.v

Takes leaf images, preprocesses them exactly like tea_int8_ref.py
(64x64 bilinear, pixel >> 1, CHW) and writes
  images_q0.mem      N x 12288 bytes (image after image), hex, one per line
  images_scores.mem  N x 2 int32 scores [ACCEPT, REJECT] from tea_int8_ref.forward

Usage (from this folder):
  python make_image_vectors.py                          # default 2 images for Vivado
  python make_image_vectors.py img000.png img010.png ...  # names in test_images/
  python make_image_vectors.py --all                    # all 100 test images
Then set N_IMG in tb_tea_cnn_images.v (or pass -P / generic) to the number of images.
"""
import os, sys, csv
import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
EXPORT = os.path.join(HERE, "..", "cnn", "tea_cnn_export")
sys.path.insert(0, EXPORT)
import tea_int8_ref as ref

DEFAULT = ["img010.png", "img050.png"]   # one ACCEPT and one REJECT prediction


def main(argv):
    img_dir = os.path.join(EXPORT, "test_images")
    if argv == ["--all"]:
        names = sorted(f for f in os.listdir(img_dir) if f.endswith(".png"))
    else:
        names = argv or DEFAULT
    out_dir = os.environ.get("OUT_DIR", HERE)
    model = ref.load_model(os.path.join(EXPORT, "tea_int8_model.npz"))
    labels = {}
    with open(os.path.join(img_dir, "labels.csv")) as f:
        for r in csv.DictReader(f):
            labels[r["file"]] = r["true_label"]

    with open(os.path.join(out_dir, "images_q0.mem"), "w") as fq, \
         open(os.path.join(out_dir, "images_scores.mem"), "w") as fs:
        fq.write(f"// {len(names)} images, q0 int8 3x64x64 CHW each: {' '.join(names)}\n")
        fs.write(f"// int32 scores [ACCEPT, REJECT] per image: {' '.join(names)}\n")
        for n in names:
            q0 = ref.preprocess(ref.load_image(os.path.join(img_dir, n)))
            s = ref.forward(model, q0)
            fq.write("\n".join(f"{v & 0xFF:02X}" for v in q0.reshape(-1).tolist()) + "\n")
            fs.write(f"{int(s[0]) & 0xFFFFFFFF:08X}\n{int(s[1]) & 0xFFFFFFFF:08X}\n")
            cls = ref.CLASS_NAMES[int(np.argmax(s))]
            print(f"{n}: scores {s.tolist()}  -> {cls}   (true label {labels.get(n, '?')})")
    print(f"wrote {len(names)} images to {out_dir}")


if __name__ == "__main__":
    main(sys.argv[1:])
