"""يتأكد إن الملفات الي كتبها منصتي تنفتح ببرامج خارجية (openpyxl / python-docx) بدون أخطاء."""
import pathlib
import sys

import docx
import openpyxl
import pptx
import xlrd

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
for f in sorted(out.glob('*.xls')):
    # الإكسل القديم المعدّل بمكانه: ينقرا، والتنسيق (الخطوط والحدود والدمج) باقي، والمعدّل مظلل
    try:
        wb = xlrd.open_workbook(str(f), formatting_info=True)
        fills = sum(1 for x in wb.xf_list if x.background.fill_pattern == 1 and x.background.pattern_colour_index == 13)
        print('xls OK', f.name, [s.name for s in wb.sheets()], 'xf', len(wb.xf_list), 'yellow', fills)
        src = pathlib.Path('test/fixtures') / f.name.split('__')[0]
        if src.exists():
            a = xlrd.open_workbook(str(src), formatting_info=True)
            for i in range(a.nsheets):
                sa, sb = a.sheet_by_index(i), wb.sheet_by_index(i)
                assert sa.merged_cells == sb.merged_cells, 'الدمج تغير'
                assert sa.colinfo_map.keys() == sb.colinfo_map.keys(), 'عرض الأعمدة تغير'
                for r in range(min(sa.nrows, sb.nrows)):
                    for c in range(min(sa.ncols, sb.ncols)):
                        fa = a.xf_list[sa.cell_xf_index(r, c)]
                        fb = wb.xf_list[sb.cell_xf_index(r, c)]
                        assert a.font_list[fa.font_index].name == wb.font_list[fb.font_index].name, f'الخط تغير {r},{c}'
                        assert fa.border.left_line_style == fb.border.left_line_style, f'الحدود تغيرت {r},{c}'
            print('   same formatting as', src.name)
    except Exception as e:  # noqa
        ok = False
        print('xls FAIL', f.name, e)
for f in sorted(out.glob('*.pdf')):
    data = f.read_bytes()
    good = data.startswith(b'%PDF') and b'%%EOF' in data[-1024:]
    ok &= good
    print('pdf', 'OK' if good else 'FAIL', f.name, len(data))
sys.exit(0 if ok else 1)
