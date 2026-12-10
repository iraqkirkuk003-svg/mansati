"""يتأكد إن الملفات الي كتبها منصتي تنفتح ببرامج خارجية (openpyxl / python-docx) بدون أخطاء."""
import pathlib
import sys

import docx
import openpyxl
import pptx

out = pathlib.Path('build/test_out')
ok = True
for f in sorted(out.glob('*.xlsx')):
    try:
        wb = openpyxl.load_workbook(f)
        print('xlsx OK', f.name, [ws.title for ws in wb.worksheets])
    except Exception as e:  # noqa
        ok = False
        print('xlsx FAIL', f.name, e)
for f in sorted(out.glob('*.docx')):
    try:
        d = docx.Document(f)
        print('docx OK', f.name, len(d.tables), 'tables')
    except Exception as e:  # noqa
        ok = False
        print('docx FAIL', f.name, e)
for f in sorted(out.glob('*.pptx')):
    try:
        p = pptx.Presentation(f)
        texts = [sh.has_text_frame and sh.text_frame.text for s in p.slides for sh in s.shapes]
        tables = sum(1 for s in p.slides for sh in s.shapes if sh.has_table)
        print('pptx OK', f.name, len(p.slides), 'slides', tables, 'tables')
    except Exception as e:  # noqa
        ok = False
        print('pptx FAIL', f.name, e)
for f in sorted(out.glob('*.pdf')):
    data = f.read_bytes()
    good = data.startswith(b'%PDF') and b'%%EOF' in data[-1024:]
    ok &= good
    print('pdf', 'OK' if good else 'FAIL', f.name, len(data))
sys.exit(0 if ok else 1)
