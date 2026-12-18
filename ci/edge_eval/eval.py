"""تجربة نموذج على الجهاز (Gemma 4 عبر LiteRT-LM) على صورة بودرة رواتب مصنوعة.
تقيس دقة كل خلية مقابل الجدول الصحيح، والوقت. بيانات مصنوعة بالكامل."""
import json, re, sys, time, os, unicodedata

import litert_lm

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from score import *  # noqa

def image_content(path):
    C = litert_lm.Content
    for name in ('ImageFile', 'Image', 'ImagePath'):
        if hasattr(C, name):
            try:
                return getattr(C, name)(absolute_path=path)
            except TypeError:
                return getattr(C, name)(path)
    raise SystemExit('ما لگيت صنف صورة: ' + ', '.join(x for x in dir(C) if not x.startswith('_')))

def main(model, backend):
    be = litert_lm.Backend.GPU() if backend == 'gpu' else litert_lm.Backend.CPU()
    t0 = time.time()
    with litert_lm.Engine(model, backend=litert_lm.Backend.CPU(), vision_backend=be) as engine:
        load = time.time() - t0
        print(f'## {os.path.basename(model)} تحميل {load:.0f} ثانية')
        for img in ('payroll_clean.png', 'payroll_photo.jpg'):
            with engine.create_conversation() as conv:
                t1 = time.time()
                r = conv.send_message(litert_lm.Contents.of(PROMPT, image_content(os.path.join(HERE, img))))
                dt = time.time() - t1
            text = r['content'][0]['text'] if isinstance(r, dict) else str(r)
            report(img, dt, text)

if __name__ == '__main__':
    main(sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else 'cpu')
