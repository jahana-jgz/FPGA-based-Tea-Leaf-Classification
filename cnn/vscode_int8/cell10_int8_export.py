# ===== Cell 10: full INT8 integer model + FPGA export =====
# Needs tea_int8_v2.py in the same folder as this notebook.
# Run after cells 0-8 (uses model, train_imgs, val_imgs, test_imgs, y_val, y_test).
import importlib, numpy as np, shutil
from sklearn.metrics import confusion_matrix
import tea_int8_v2 as Q
importlib.reload(Q)

EXPORT_DIR = 'fpga_export'
model.load_state_dict(torch.load(best_ckpt, map_location=DEVICE))
model.eval()
W = {k: v.detach().cpu().numpy() for k, v in model.state_dict().items()}

# 1) calibrate activation scales on 300 training images, quantize everything
calib = train_imgs[np.random.RandomState(SEED).choice(len(train_imgs), min(300, len(train_imgs)), replace=False)]
qm, qinfo = Q.build_int8_model(W, calib)

# 2) integer-only accuracy (exactly what the FPGA computes)
def int8_preds(imgs):
    return np.array([int(np.argmax(Q.forward_int(qm, Q.preprocess(im)))) for im in imgs])
p_val, p_test = int8_preds(val_imgs), int8_preds(test_imgs)
int_val_acc = float(np.mean(p_val == np.array(y_val)))
int_test_acc = float(np.mean(p_test == np.array(y_test)))
agree = float(np.mean(p_test == np.array(y_pred)))
print(f'FP32 test accuracy       : {test_acc*100:.2f}%')
print(f'INT8 integer test acc.   : {int_test_acc*100:.2f}%  ({int((p_test==np.array(y_test)).sum())}/{len(y_test)})')
print(f'INT8 integer val acc.    : {int_val_acc*100:.2f}%')
print(f'INT8 agrees with FP32 on : {agree*100:.2f}% of test images')
print('INT8 confusion matrix (rows = true healthy/infected):')
print(confusion_matrix(y_test, p_test))

# 3) export .mem files, test vectors, 100 test images, model + reference script
if os.path.exists(EXPORT_DIR):
    shutil.rmtree(EXPORT_DIR)
scores = Q.export_all(qm, qinfo, EXPORT_DIR, test_imgs, y_test, vector_index=0,
                      extra_info={'fp32_test_acc': test_acc, 'int8_test_acc': int_test_acc,
                                  'int8_val_acc': int_val_acc, 'int8_fp32_agreement': agree})
print(f'Test-vector image 0: true={CLASSES[y_test[0]]}, int8 scores={scores.tolist()} '
      f'-> {CLASSES[int(np.argmax(scores))]}')
shutil.make_archive(EXPORT_DIR, 'zip', EXPORT_DIR)
print(f'Exported to {EXPORT_DIR}/ and {EXPORT_DIR}.zip')
