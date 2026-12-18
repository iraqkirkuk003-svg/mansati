"""نفس صورة البودرة بقراءة بدون ذكاء اصطناعي (Tesseract OCR، يشتغل بدون نت)."""
import os, subprocess, sys, time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from score import HERE, report  # noqa

for img in ('payroll_clean.png', 'payroll_photo.jpg'):
    for psm in ('6', '4'):
        t = time.time()
        out = subprocess.run(['tesseract', os.path.join(HERE, img), '-', '-l', 'ara+eng', '--psm', psm],
                             capture_output=True, text=True).stdout
        # Tesseract يطلع أسطر نص بدون أعمدة: نقسّم كل سطر على الفراغات الكبيرة/العادية ونقيّم كل سطر كصف
        rows = [[c for c in line.split('  ') if c.strip()] + line.split() for line in out.splitlines() if line.strip()]
        import json
        report(f'{img} psm{psm}', time.time() - t, json.dumps(rows, ensure_ascii=False))
