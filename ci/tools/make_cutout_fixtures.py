"""نتيجة نموذج عزل الخلفية الحقيقي (assets/models/u2netp.onnx) لصور الاختبار، حتى تُفحص المعالجة في Dart على مخرجات حقيقية."""
import os, sys, numpy as np, onnxruntime as ort
from PIL import Image
out='test/fixtures/cutout'; os.makedirs(out,exist_ok=True)
s=ort.InferenceSession('assets/models/u2netp.onnx',providers=['CPUExecutionProvider'])
def inp(im):
    a=np.asarray(im.convert('RGB').resize((320,320),Image.BOX),np.float32); a/=max(a.max(),1)
    return ((a-[.485,.456,.406])/[.229,.224,.225]).transpose(2,0,1)[None].astype(np.float32)
for n in ('astronaut','cat','coffee','rocket','camera'):
    x=inp(Image.open(f'test/fixtures/photos/{n}.jpg')); y=s.run(None,{s.get_inputs()[0].name:x})[0][0,0]
    print(n,y.shape,y.min(),y.max()); (y.clip(0,1)*255).round().astype(np.uint8).tofile(f'{out}/{n}.bin')
