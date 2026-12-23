Tea Leaf INT8 CNN export
========================
tea_int8_model.npz   integer weights (load with tea_int8_ref.load_model)
tea_int8_ref.py      bit-exact integer inference in NumPy (PYNQ ARM baseline)
model_info.json      shapes, scales, requant rule, accuracy
mem/convN_w.mem      72-bit kernels for conv3x3 'kernel' port, line = oc*IN_CH + ic
mem/convN_b.mem      32-bit bias per output channel
mem/convN_M.mem      16-bit requant multiplier per output channel
mem/convN_S.mem      8-bit requant shift per output channel
mem/fc_w.mem, fc_b   dense layer (ARM for now)
test_vectors/        one image + expected tensors of every layer (CHW, one value per line)
test_images/         64x64 test images + labels.csv

On PYNQ:  python3 tea_int8_ref.py tea_int8_model.npz test_images/img000.png
