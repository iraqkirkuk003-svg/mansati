"""يتأكد إن الملفات الي كتبها منصتي تنفتح ببرامج خارجية (openpyxl / python-docx) بدون أخطاء."""
import pathlib
import sys

import docx
import openpyxl
import pptx
import xlrd

out = pathlib.Path('build/test_out')
# ليبر أوفيس: كل الملفات بتشغيل واحد (تشغيله لكل ملف كان يأخذ أغلب وقت الفحص). اسم كل نسخة رقمها حتى لا تتشابه.
_lo_dir = None
_lo_map = {}
def _lo_pdf(f):
    """PDF الملف كما حوّله ليبر أوفيس، أو None إذا لم ينفتح."""
    global _lo_dir
    import tempfile, shutil, subprocess
    lo = shutil.which('soffice') or shutil.which('libreoffice')
    if _lo_dir is None:
        _lo_dir = pathlib.Path(tempfile.mkdtemp())
        files = [x for d in ('word', 'excel', 'word_editor', 'excel_editor') for x in sorted((out / d).glob('*.*')) if x.suffix in ('.docx', '.xlsx')]
        for i, x in enumerate(files):
            _lo_map[x] = _lo_dir / f'{i}{x.suffix}'
            shutil.copy(x, _lo_map[x])
        for ext in ('.docx', '.xlsx'):
            batch = [str(v) for v in _lo_map.values() if v.suffix == ext]
            if batch:
                subprocess.run([lo, '--headless', '--convert-to', 'pdf', '--outdir', str(_lo_dir)] + batch, capture_output=True, text=True, timeout=900)
    src = _lo_map[f]
    pdf = src.with_suffix('.pdf')
    if not pdf.exists():
        # محاولة لوحده قبل الحكم عليه
        subprocess.run([lo, '--headless', '--convert-to', 'pdf', '--outdir', str(_lo_dir), str(src)], capture_output=True, text=True, timeout=180)
    return pdf if pdf.exists() else None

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

# ───────── مصفوفة التحويل: كل تحويل لازم يطلع ملف ينفتح ببرنامج خارجي ومحتواه كامل ─────────
import json, re, unicodedata, zipfile, io, csv

def norm(t):
    t = unicodedata.normalize('NFKC', str(t))
    t = t.translate(str.maketrans('٠١٢٣٤٥٦٧٨٩۰۱۲۳۴۵۶۷۸۹٫٬', '01234567890123456789.,'))
    t = re.sub(r'[\u0640\u064B-\u065F\u200e\u200f\u202a-\u202e\u2066-\u2069]', '', t)
    t = t.replace(',', '')
    return re.sub(r'\s+', '', t).lower()

def num_variants(v):
    out = {norm(v)}
    try:
        f = float(str(v).replace(',', ''))
        out |= {norm(f'{f:g}'), norm(str(int(f))) if f == int(f) else norm(f)}
    except ValueError:
        pass
    return out

def source_cells(src, sheet=None):
    # matrix_source.pdf انعمل من matrix_source.docx (LibreOffice): نفس المحتوى
    if src == 'matrix_source.pdf':
        src = 'matrix_source.docx'
    p = pathlib.Path('test/fixtures') / src
    if src.endswith('.xlsx'):
        wb = openpyxl.load_workbook(p)
        wss = wb.worksheets if sheet is None else [wb.worksheets[sheet]]
        return [str(c) for ws in wss for r in ws.iter_rows(values_only=True) for c in r if c not in (None, '')]
    if src.endswith('.xls'):
        wb = xlrd.open_workbook(str(p))
        out = []
        for s in wb.sheets():
            if s.visibility != 0:
                continue
            for r in range(s.nrows):
                for c in s.row_values(r):
                    if c not in ('', None):
                        out.append(str(int(c)) if isinstance(c, float) and c == int(c) else str(c))
        return out
    if src.endswith('.docx'):
        d = docx.Document(p)
        cells = [c.text for t in d.tables for r in t.rows for c in r.cells]
        return [x.text for x in d.paragraphs if x.text.strip()] + [c for c in cells if c.strip()]
    if src.endswith('.pptx'):
        pr = pptx.Presentation(p)
        out = []
        for sl in pr.slides:
            for sh in sl.shapes:
                if sh.has_text_frame:
                    out += [pa.text for pa in sh.text_frame.paragraphs if pa.text.strip()]
                if sh.has_table:
                    out += [c.text for r in sh.table.rows for c in r.cells if c.text.strip()]
        return out
    if src.endswith('.csv'):
        return [c for r in csv.reader(io.StringIO(p.read_text(encoding='utf-8-sig'))) for c in r if c.strip()]
    if src.endswith('.txt'):
        return [l for l in p.read_text(encoding='utf-8').splitlines() if l.strip()]
    return []

def output_text(f):
    ext = f.suffix.lower()
    if ext == '.xlsx':
        wb = openpyxl.load_workbook(f)
        rtl = all(ws.sheet_view.rightToLeft for ws in wb.worksheets)
        return ' '.join(str(c) for ws in wb.worksheets for r in ws.iter_rows(values_only=True) for c in r if c is not None), rtl
    if ext == '.docx':
        d = docx.Document(f)
        xml = zipfile.ZipFile(f).read('word/document.xml').decode('utf8')
        # كل الفقرات، حتى الي بمربعات النص (شرائح محوّلة)، بدون بديل الإصدارات القديمة
        W = '{http://schemas.openxmlformats.org/wordprocessingml/2006/main}'
        t = [''.join(n.text or '' for n in p.iter(W + 't')) for p in d.element.body.iter(W + 'p')
             if not any(a.tag.endswith('}Fallback') for a in p.iterancestors())]
        t += [c.text for tb in d.tables for r in tb.rows for c in r.cells]
        return ' '.join(t), ('w:bidi' in xml or 'w:rtl' in xml)
    if ext == '.pptx':
        pr = pptx.Presentation(f)
        t = []
        for sl in pr.slides:
            for sh in sl.shapes:
                if sh.has_text_frame:
                    t.append(sh.text_frame.text)
                if sh.has_table:
                    t += [c.text for r in sh.table.rows for c in r.cells]
        z = zipfile.ZipFile(f)
        xml = ''.join(z.read(n).decode('utf8') for n in z.namelist() if n.startswith('ppt/slides/slide'))
        return ' '.join(t), 'rtl="1"' in xml
    if ext in ('.csv', '.txt'):
        return f.read_bytes().decode('utf-8-sig'), True
    if ext == '.pdf':
        # مو استخراج النص (يلخبط ترتيب العربي)، بل مكان كل حرف مرسوم فعلاً بالصفحة:
        # حروف كل سطر من اليمين لليسار = نفس ترتيب القراءة العربية
        import pdfplumber
        lines = []
        with pdfplumber.open(str(f)) as pdf:
            for pg in pdf.pages:
                rows = {}
                for ch in pg.chars:
                    key = round(ch['top'] / 3)
                    rows.setdefault(key, []).append(ch)
                for key in sorted(rows):
                    chars = sorted(rows[key], key=lambda c: -c['x0'])
                    lines.append(''.join(c['text'] for c in chars))
        return '\n'.join(lines), True
    return '', True

mdir = out / 'matrix'
mf = mdir / 'manifest.json'
if mf.exists():
    manifest = json.loads(mf.read_text(encoding='utf8'))
    failures = 0
    for name, info in sorted(manifest.items()):
        f = mdir / name
        src = info['source']
        try:
            if f.suffix == '.pdf' and src == 'images.png':
                from pypdf import PdfReader
                r = PdfReader(str(f))
                sizes = [(round(float(p.mediabox.width)), round(float(p.mediabox.height))) for p in r.pages]
                # A4: الصورة العمودية بصفحة عمودية والعرضية بصفحة عرضية
                good = len(r.pages) == 2 and (not info['conversion'].startswith('img_pdf_a4') or sizes == [(595, 842), (842, 595)])
                print('matrix', 'OK' if good else 'FAIL', name, sizes)
                failures += 0 if good else 1
                continue
            # PDF ← صور: صورة لكل صفحة، لازم تنفتح وبيها رسم (مو فارغة)
            if f.suffix == '.png':
                from PIL import Image
                im = Image.open(f).convert('L')
                good = im.width > 300 and im.height > 300 and im.getextrema()[0] < 128
                print('matrix', 'OK' if good else 'FAIL', name, im.size)
                failures += 0 if good else 1
                continue
            text, rtl = output_text(f)
            hay = norm(text)
            rev = hay[::-1]
            missing = []
            # إكسل ← CSV: ملف لكل ورقة، فكل ملف يتقارن بورقته بس
            sheet = int(name.rsplit('__', 1)[1].split('.')[0]) if info['conversion'] == 'xlsx_csv' and src.endswith('.xlsx') else None
            cells = source_cells(src, sheet) if sheet is not None else source_cells(src)
            for cell in cells:
                # PDF: النص المستخرج منه يرتّب الرموز المحايدة (/ : ( ) حسب اتجاه السطر،
                # فنفحص كل كلمة ورقم موجود بالخلية (الحروف والأرقام نفسها لازم تكون كاملة)
                # والمصدر PDF: الخلية الطويلة ممكن تنلف بسطور، فنفحص كلمة كلمة هم
                if f.suffix != '.pdf' and not src.endswith('.pdf'):
                    words = [cell]
                else:
                    words = []
                    for part in re.split(r'[^\w\s]+', cell):
                        part = part.strip()
                        if not part:
                            continue
                        words.append(part)
                def found(w):
                    return any(v in hay or v[::-1] in hay for v in num_variants(w) if v)
                for w in words:
                    if found(w):
                        continue
                    # PDF: الخلية الطويلة تنلف على أكثر من سطر، فكل كلمة لازم تكون مرسومة كاملة
                    # (نقبلها كلمة كلمة بس إذا كل كلماتها حرفين أو أكثر)
                    ws = w.split()
                    if (f.suffix == '.pdf' or src.endswith('.pdf')) and len(ws) > 1 and all(len(x) >= 2 for x in ws) and all(found(x) for x in ws):
                        continue
                    missing.append(w)
            arabic = any(re.search('[\u0600-\u06FF]', c) for c in source_cells(src))
            rtl_ok = rtl or not arabic or f.suffix in ('.csv', '.txt', '.pdf')
            good = not missing and rtl_ok
            failures += 0 if good else 1
            print('matrix', 'OK' if good else 'FAIL', name, '' if good else f'missing={missing[:6]} rtl={rtl} text={text[:600]!r}')
        except Exception as e:  # noqa
            failures += 1
            print('matrix FAIL', name, 'لا ينفتح:', e)
    print('matrix summary:', len(manifest), 'outputs,', failures, 'failures')
    ok &= failures == 0

# ───────── المدقق الاصطناعي: الملف المصحح ينفتح ببرامج خارجية، والخلايا المصححة مظللة، والاتجاه محفوظ ─────────
cs = out / 'checker_synth'
if (cs / 'corrected_synth.xlsx').exists():
    wb = openpyxl.load_workbook(cs / 'corrected_synth.xlsx'); ws = wb.active
    yellow = sorted(c.coordinate for r in ws.iter_rows() for c in r
                    if c.fill and c.fill.fgColor and str(c.fill.fgColor.rgb).upper().endswith('FFFF00'))
    want = ['C3','E3','F3','C4','E4','F5','D6','F6','G7']
    good = yellow == sorted(want) and ws.sheet_view.rightToLeft
    print('checker_synth xlsx', 'OK' if good else 'FAIL', yellow, 'rtl', ws.sheet_view.rightToLeft)
    ok &= good
if (cs / 'corrected_synth.docx').exists():
    d = docx.Document(cs / 'corrected_synth.docx')
    t = d.tables[0]
    good = t.cell(3, 4).text == 'رئيس عرفاء' and t.cell(5, 5).text == 'نينوى' and d.paragraphs[0].text == 'قائمة الأفراد للتدقيق'
    print('checker_synth docx', 'OK' if good else 'FAIL', t.cell(3, 4).text, t.cell(5, 5).text)
    ok &= good

# ───────── فحص ثاني بطريقة مختلفة: مو "موجود بأي مكان"، بل كل خلية بنفس صفها وعمودها ─────────
def cellnorm(v):
    if v is None:
        return ''
    if isinstance(v, float) and v == int(v):
        v = int(v)
    t = norm(v)
    try:
        f = float(t)
        t = f'{f:g}' if f != int(f) else str(int(f))
    except ValueError:
        pass
    return t

RAW = False

def rawcell(v):
    if v is None:
        return ''
    if isinstance(v, float) and v == int(v):
        v = int(v)
    return str(v).strip()

def trim(grid):
    g = [[(rawcell if RAW else cellnorm)(c) for c in r] for r in grid]
    g = [r for r in g if any(r)]
    w = max((max((i + 1 for i, c in enumerate(r) if c), default=0) for r in g), default=0)
    return [r[:w] + [''] * (w - len(r[:w])) for r in g]

def grids(path):
    path = pathlib.Path(path)
    ext = path.suffix.lower()
    if ext == '.xlsx':
        return [trim(ws.iter_rows(values_only=True)) for ws in openpyxl.load_workbook(path).worksheets]
    if ext == '.xls':
        wb = xlrd.open_workbook(str(path))
        return [trim(sh.row_values(r) for r in range(sh.nrows)) for sh in wb.sheets() if sh.visibility == 0]
    if ext == '.csv':
        return [trim(csv.reader(io.StringIO(path.read_bytes().decode('utf-8-sig'))))]
    if ext == '.docx':
        return [trim([c.text for c in r.cells] for r in t.rows) for t in docx.Document(path).tables]
    if ext == '.pptx':
        out = []
        for sl in pptx.Presentation(path).slides:
            for sh in sl.shapes:
                if sh.has_table:
                    out.append(trim([c.text for c in r.cells] for r in sh.table.rows))
        return out
    return []

if mf.exists():
    sfail = 0
    checked = 0
    for name, info in sorted(manifest.items()):
        src = info['source']
        f = mdir / name
        if src == 'images.png' or src.endswith('.txt'):
            continue
        sg = [g for g in grids(pathlib.Path('test/fixtures') / src) if g]
        if f.suffix == '.pdf':
            # كل صف من الجدول: أول كلمة من كل خلية مرسومة على نفس السطر ويه رقم الصف
            # (الخلية الطويلة تنلف لسطر ثاني داخل خليتها، بس بدايتها لازم تبقى بصفها)
            text, _ = output_text(f)
            lines = [norm(l) for l in text.split('\n')]
            RAW = True
            rg = [g for g in grids(pathlib.Path('test/fixtures') / src) if g]
            RAW = False
            bad = []
            for g in rg:
                for row in g:
                    firsts = []
                    for c in row:
                        if not c:
                            continue
                        w = norm(re.split(r'[^\w]+', c.split()[0])[0] if re.split(r'[^\w]+', c.split()[0])[0] else c.split()[0])
                        if w:
                            firsts.append(w)
                    if len(firsts) < 2:
                        continue
                    if not any(all(w in l or w[::-1] in l for w in firsts) for l in lines):
                        bad.append(row)
            checked += 1
            sfail += bool(bad)
            print('structure', 'OK' if not bad else 'FAIL', name, '' if not bad else f'rows split={bad[:2]}')
            continue
        if f.suffix not in ('.xlsx', '.csv', '.docx', '.pptx'):
            continue
        og = [g for g in grids(f) if g]
        # الشرائح بالمصدر: ورقة النص مالتها مو جدول، ونقارن الجداول بس
        if info['conversion'].startswith('xlsx_csv') and src.endswith('.xlsx'):
            idx = int(name.rsplit('__', 1)[1].split('.')[0])
            sg = [sg[idx]]
        if src.endswith('.docx') and f.suffix in ('.pptx',) :
            pass
        missing = []
        for g in sg:
            if not any(o == g or (len(o) >= len(g) and any(o[i:i + len(g)] == g for i in range(len(o) - len(g) + 1))) for o in og):
                # أول خلية مختلفة بأقرب جدول، حتى نعرف وين بالضبط
                best = max(og, key=lambda o: sum(a == b for ra, rb in zip(o, g) for a, b in zip(ra, rb)), default=[])
                diff = next(((r, c, best[r][c] if r < len(best) and c < len(best[r]) else None, g[r][c])
                             for r in range(len(g)) for c in range(len(g[r]))
                             if not (r < len(best) and c < len(best[r]) and best[r][c] == g[r][c])), None)
                missing.append(diff)
        # ملفات بلا جداول (مثلاً وورد ← بوربوينت بنص بس) ما تنطبق
        if not og and f.suffix in ('.docx', '.pptx') and not any(len(g[0]) > 1 for g in sg):
            continue
        checked += 1
        sfail += bool(missing)
        print('structure', 'OK' if not missing else 'FAIL', name, '' if not missing else f'first diff (row, col, got, want)={missing[:3]}')
    print('structure summary:', checked, 'outputs,', sfail, 'failures')
    ok &= sfail == 0
# ───────── محرر PDF: نفحص الملف المعدّل ببرنامج ثاني (pdfplumber) مستقل عن نيكسا ─────────
pe = out / 'pdf_edit'
if (pe / 'edited.pdf').exists():
    t_src = norm(output_text(pe / 'source.pdf')[0])
    t = norm(output_text(pe / 'edited.pdf')[0])
    def has(x):
        x = norm(x)
        return x in t or x[::-1] in t
    checks = {
        'العنوان الجديد موجود': has('تقرير الجرد السنوي'),
        'العنوان القديم انحذف': not has('الشهري'),
        'الإنجليزي الجديد': has('AnnualReport2027'),
        'الإنجليزي القديم انحذف': not has('Monthly'),
        'النص المضاف': has('ملاحظة مضافة'),
        'السطر الممسوح انحذف': not has('يجب أن'),
        'السطر الباقي': has('سطر يبقى كما هو'),
        'الأصل كان بيه العنوان': norm('تقرير الجرد الشهري') in t_src or norm('تقرير الجرد الشهري')[::-1] in t_src,
    }
    import pdfplumber
    with pdfplumber.open(str(pe / 'edited.pdf')) as pdf:
        checks['الصورة المضافة'] = len(pdf.pages[0].images) >= 1
    if (pe / 'libreoffice_edited.pdf').exists():
        lt = norm(output_text(pe / 'libreoffice_edited.pdf')[0])
        h2 = lambda x: norm(x) in lt or norm(x)[::-1] in lt
        checks['ليبر أوفيس: الرتبة الجديدة'] = h2('رئيس عرفاء')
        checks['ليبر أوفيس: القديمة انحذفت'] = not h2('عريف')
        checks['ليبر أوفيس: الباقي سليم'] = h2('سامر عطية نوري') and h2('نائب ضابط') and h2('94512077')
    if (pe / 'libreoffice_covered.pdf').exists():
        lt = norm(output_text(pe / 'libreoffice_covered.pdf')[0])
        h3 = lambda x: norm(x) in lt or norm(x)[::-1] in lt
        checks['تغطية: النص الجديد'] = h3('رئيس عرفاء')
        checks['تغطية: الباقي سليم'] = h3('سامر عطية نوري') and h3('نائب ضابط') and h3('94512077')
        import pypdfium2 as pdfium
        a = pdfium.PdfDocument('test/fixtures/libreoffice_letter.pdf')[0].render(scale=1).to_pil().convert('RGB')
        b = pdfium.PdfDocument(str(pe / 'libreoffice_covered.pdf'))[0].render(scale=1).to_pil().convert('RGB')
        same = a.size == b.size
        if same:
            pa, pb_ = a.load(), b.load()
            diff = sum(1 for y in range(0, a.size[1], 2) for x in range(0, a.size[0], 2)
                       if max(abs(pa[x, y][i] - pb_[x, y][i]) for i in range(3)) > 48)
            frac = diff / ((a.size[0] // 2) * (a.size[1] // 2))
            print('pdf_edit covered diff', round(frac, 5))
            same = frac < 0.01
        checks['تغطية: الصفحة ما تخربت'] = same
    for k, v in checks.items():
        print('pdf_edit', 'OK' if v else 'FAIL', k)
    ok &= all(checks.values())

# مراجعة المدقق: الملفات المصححة تنقرا ببرامج خارجية وكل خلية بمكانها
import json as _json
rexp = _json.load(open('test/fixtures/review_expected.json', encoding='utf-8'))
if (out / 'review_fixed.xlsx').exists():
    import openpyxl as _ox
    ws = _ox.load_workbook(out / 'review_fixed.xlsx').active
    bad = []
    for k, v in rexp['xlsx']['fixed'].items():
        r, c = map(int, k.split(','))
        got = ws.cell(r + 1, c + 1).value
        if str(got if got is not None else '') != v:
            bad.append((k, got, v))
    # الصفوف المتعارضة ما تنمس
    if (ws.cell(4, 2).value or '') != '': bad.append(('3,1', ws.cell(4, 2).value, ''))
    if ws.cell(7, 6).value != 'بغداد': bad.append(('6,5', ws.cell(7, 6).value, 'بغداد'))
    print('checker_review xlsx', 'OK' if not bad else 'FAIL', bad)
    ok &= not bad
if (out / 'review_fixed.docx').exists():
    import docx as _dx
    t = _dx.Document(out / 'review_fixed.docx').tables[0]
    bad = []
    for k, v in rexp['docx']['fixed'].items():
        r, c = map(int, k.split(','))
        got = t.rows[r].cells[c].text
        if got != v:
            bad.append((k, got, v))
    # الاسم المدموج ما انمس
    if t.rows[1].cells[2].text != 'احمد علي حسين كاظم': bad.append(('1,2', t.rows[1].cells[2].text))
    print('checker_review docx', 'OK' if not bad else 'FAIL', bad)
    ok &= not bad

# مثال المستخدم (مرجع بملفين + 3 ملفات): الملفات المصححة تنقرا بـ openpyxl وكل خلية بمكانها
mexp = _json.load(open('test/fixtures/multi_expected.json', encoding='utf-8'))
for name in ['multi_jard.xlsx', 'multi_mawqi.xlsx', 'multi_wajbat.xlsx']:
    f = out / ('fixed_' + name)
    if not f.exists():
        continue
    wb = openpyxl.load_workbook(f)
    bad = []
    for kind in ('fixed', 'same'):
        for k, v in mexp[name][kind].items():
            si = int(k.split('|')[0]) if '|' in k else 0
            r, c = map(int, k.split('|')[-1].split(','))
            got = wb.worksheets[si].cell(r + 1, c + 1).value
            if str(got if got is not None else '') != v:
                bad.append((kind, k, got, v))
    print('checker_multi', name, 'OK' if not bad else 'FAIL', bad)
    ok &= not bad
# أدوات PDF: الملفات المحمية تنفتح بكلمة المرور ببرنامج مستقل (pypdf) ونصها مطابق للأصل، وبكلمة خاطئة ما تنفتح
import json as _js, os as _os, shutil as _sh, subprocess as _sp
import pypdf as _pp
pt = out / 'pdf_tools'
if (pt / 'passwords.json').exists():
    for name, pwd in _js.load(open(pt / 'passwords.json', encoding='utf-8')).items():
        enc, plain = pt / (name + '.enc.pdf'), pt / (name + '.plain.pdf')
        bad = []
        try:
            r = _pp.PdfReader(str(enc))
            if not r.is_encrypted: bad.append('not encrypted')
            if r.decrypt('wrong-password') != 0: bad.append('wrong password accepted')
            r = _pp.PdfReader(str(enc))
            if r.decrypt(pwd) == 0: bad.append('password rejected')
            a = _pp.PdfReader(str(plain))
            if len(a.pages) != len(r.pages): bad.append(('pages', len(a.pages), len(r.pages)))
            for i, (x, y) in enumerate(zip(a.pages, r.pages)):
                if (x.extract_text() or '') != (y.extract_text() or ''): bad.append(('text', i))
            if r.metadata is not None and a.metadata is not None and r.metadata.get('/Producer') != a.metadata.get('/Producer'):
                bad.append('metadata')
        except Exception as e:  # noqa
            bad.append(repr(e))
        if _sh.which('qpdf'):
            q = _sp.run(['qpdf', '--password=' + pwd, '--check', str(enc)], capture_output=True, text=True)
            if q.returncode not in (0, 3): bad.append(('qpdf', q.stdout[-300:], q.stderr[-300:]))
        print('pdf_encrypt', name, 'OK' if not bad else 'FAIL', bad)
        ok &= not bad
    nf = pt / 'notes.pdf'
    if nf.exists():
        r = _pp.PdfReader(str(nf))
        notes = [a.get_object() for p in r.pages for a in (p.get('/Annots') or [])]
        texts = [str(n.get('/Contents')) for n in notes if n.get('/Subtype') == '/Text']
        good = any('ملاحظة تجريبية' in t for t in texts)
        print('pdf_notes', 'OK' if good else 'FAIL', texts)
        ok &= good
# أدوات وورد: كل ملف ينفتح بـ python-docx، وأجزاؤه وعلاقاته سليمة، وليبر أوفيس يحوّله PDF
import zipfile as _zf, tempfile as _tf
wd = out / 'word'
if wd.exists():
    lo = _sh.which('soffice') or _sh.which('libreoffice')
    for f in sorted(wd.glob('*.docx')):
        bad = []
        try:
            d = docx.Document(str(f))
            n = len(d.paragraphs)
            z = _zf.ZipFile(f)
            names = set(z.namelist())
            ct = z.read('[Content_Types].xml').decode('utf-8')
            import re as _re
            for pn in _re.findall(r'PartName="/([^"]+)"', ct):
                if pn not in names: bad.append(('override without part', pn))
            for rel in [x for x in names if x.endswith('.rels')]:
                base = rel.replace('_rels/', '').rsplit('.rels', 1)[0]
                bdir = base.rsplit('/', 1)[0] if '/' in base else ''
                for tgt, mode in _re.findall(r'Target="([^"]+)"(?: TargetMode="([^"]+)")?', z.read(rel).decode('utf-8')):
                    if mode == 'External': continue
                    full = tgt[1:] if tgt.startswith('/') else _os.path.normpath(_os.path.join(bdir, tgt)).replace('\\', '/')
                    if full not in names: bad.append(('missing target', rel, tgt))
        except Exception as e:  # noqa
            bad.append(repr(e))
        if lo and not bad:
            pdf = _lo_pdf(f)
            if pdf is None: bad.append('libreoffice')
            else:
                pages = len(_pp.PdfReader(str(pdf)).pages)
                if pages < 1: bad.append('no pages')
                print('  libreoffice', f.name, pages, 'pages')
        print('word', f.name, 'OK' if not bad else 'FAIL', bad)
        ok &= not bad
# أدوات إكسل: كل ملف ينفتح بـ openpyxl، وأجزاؤه وعلاقاته سليمة، والقيم المحفوظة للمعادلات البسيطة تطابق حسابها من جديد،
# وليبر أوفيس يحوّله PDF.
import re as _re2
xd = out / 'excel'
if xd.exists():
    import openpyxl as _ox
    lo = _sh.which('soffice') or _sh.which('libreoffice')
    _ref = _re2.compile(r"^(\$?)([A-Z]{1,3})(\$?)(\d+)$")
    def _cell(ws, a):
        v = ws[a.replace('$', '')].value
        return float(v) if isinstance(v, (int, float)) else 0.0
    def _calc(ws, f):
        m = _re2.fullmatch(r'(SUM|AVERAGE|MIN|MAX|COUNT)\((\$?[A-Z]+\$?\d+):(\$?[A-Z]+\$?\d+)\)', f)
        if m:
            vals = [c.value for row in ws[m[2].replace('$', '') + ':' + m[3].replace('$', '')] for c in row]
            nums = [float(v) for v in vals if isinstance(v, (int, float))]
            fn = m[1]
            if fn == 'SUM': return sum(nums)
            if fn == 'COUNT': return float(len(nums))
            if not nums: return None
            return {'AVERAGE': sum(nums) / len(nums), 'MIN': min(nums), 'MAX': max(nums)}[fn]
        m = _re2.fullmatch(r'(\$?[A-Z]+\$?\d+)([+\-*])(\$?[A-Z]+\$?\d+)', f)
        if m:
            a, b = _cell(ws, m[1]), _cell(ws, m[3])
            return a + b if m[2] == '+' else (a - b if m[2] == '-' else a * b)
        return None
    for f in sorted(xd.glob('*.xlsx')):
        bad = []
        checked = 0
        try:
            z = _zf.ZipFile(f)
            names = set(z.namelist())
            ct = z.read('[Content_Types].xml').decode('utf-8')
            for pn in _re2.findall(r'PartName="/([^"]+)"', ct):
                if pn not in names: bad.append(('override without part', pn))
            for rel in [x for x in names if x.endswith('.rels')]:
                base = rel.replace('_rels/', '').rsplit('.rels', 1)[0]
                bdir = base.rsplit('/', 1)[0] if '/' in base else ''
                for tgt, mode in _re2.findall(r'Target="([^"]+)"(?: TargetMode="([^"]+)")?', z.read(rel).decode('utf-8')):
                    if mode == 'External': continue
                    full = tgt[1:] if tgt.startswith('/') else _os.path.normpath(_os.path.join(bdir, tgt)).replace('\\', '/')
                    if full not in names: bad.append(('missing target', rel, tgt))
            wf = _ox.load_workbook(str(f))
            wv = _ox.load_workbook(str(f), data_only=True)
            for ws in wf.worksheets:
                wsv = wv[ws.title]
                for row in ws.iter_rows():
                    for c in row:
                        if isinstance(c.value, str) and c.value.startswith('='):
                            if '#REF!' in c.value: bad.append(('#REF!', ws.title, c.coordinate, c.value))
                            want = _calc(wsv, c.value[1:])
                            if want is None: continue
                            got = wsv[c.coordinate].value
                            checked += 1
                            if not isinstance(got, (int, float)) or abs(float(got) - want) > 1e-6:
                                bad.append(('cached value', ws.title, c.coordinate, c.value, got, want))
        except Exception as e:  # noqa
            bad.append(repr(e))
        if lo and not bad:
            pdf = _lo_pdf(f)
            if pdf is None: bad.append('libreoffice')
            elif len(_pp.PdfReader(str(pdf)).pages) < 1: bad.append('no pages')
        print('excel', f.name, f'{checked} formulas', 'OK' if not bad else 'FAIL', bad[:5])
        ok &= not bad
    # قيم معروفة من ملف الاختبار
    import openpyxl as _ox
    def _v(name, sheet, a):
        return _ox.load_workbook(str(xd / name), data_only=True)[sheet][a].value
    known = [
        ('remove_empty.xlsx', 'الموظفين', 'C9', 6300), ('sorted.xlsx', 'الموظفين', 'A3', 'زينب محمد'),
        ('totals.xlsx', 'الفرع الثاني', 'C4', 1750), ('stacked.xlsx', 'الدمج', 'B2', 'أحمد علي'),
    ]
    for name, sheet, a, want in known:
        if not (xd / name).exists(): continue
        got = _v(name, sheet, a)
        good = got == want or (isinstance(got, (int, float)) and isinstance(want, (int, float)) and abs(got - want) < 1e-9)
        print('excel value', name, sheet, a, got, 'OK' if good else f'FAIL want {want}')
        ok &= good
# الطباعة: مقاسات الأوراق وعددها، والنص (يبقى نصاً) بالترتيب، وكل الكلمات داخل الهوامش
pr = out / 'print'
if (pr / 'expected.json').exists():
    import pdfplumber as _plb
    for name, e in _js.load(open(pr / 'expected.json', encoding='utf-8')).items():
        bad = []
        f = pr / name
        r = _pp.PdfReader(str(f))
        if len(r.pages) != e['pages']: bad.append(('pages', len(r.pages)))
        for i, pg in enumerate(r.pages):
            w, h = float(pg.mediabox.width), float(pg.mediabox.height)
            ew, eh = e['sizes'][i]
            if abs(w - ew) > 1 or abs(h - eh) > 1: bad.append(('size', i, w, h))
            t = (pg.extract_text() or '').strip()
            if e['texts'][i] not in t: bad.append(('text', i, t[:40]))
        with _plb.open(str(f)) as pd:
            m = e['margin']
            for i, pg in enumerate(pd.pages):
                for wd in pg.extract_words():
                    if wd['x0'] < m - 1 or wd['x1'] > pg.width - m + 1 or wd['top'] < m - 1 or wd['bottom'] > pg.height - m + 1:
                        bad.append(('outside margin', i, wd['text']))
        q = _sp.run(['qpdf', '--check', str(f)], capture_output=True, text=True)
        if q.returncode not in (0, 3): bad.append(('qpdf', q.stdout[-200:]))
        print('print', name, 'OK' if not bad else 'FAIL', bad[:5])
        ok &= not bad
# محرر وورد: python-docx يفتح الملف، والتنسيق والجداول والنصوص والأنماط والترقيم والصور وحدود الصفحة كما هو متوقع،
# وليبر أوفيس يحوّله PDF.
we = out / 'word_editor'
if (we / 'expected.json').exists():
    import zipfile as _zf3, re as _re3, tempfile as _tf3
    W3 = '{http://schemas.openxmlformats.org/wordprocessingml/2006/main}'
    lo = _sh.which('soffice') or _sh.which('libreoffice')
    for name, e in _js.load(open(we / 'expected.json', encoding='utf-8')).items():
        bad = []
        f = we / name
        try:
            d = docx.Document(str(f))
            z = _zf3.ZipFile(f)
            names = set(z.namelist())
            ct = z.read('[Content_Types].xml').decode('utf-8')
            for pn in _re3.findall(r'PartName="/([^"]+)"', ct):
                if pn not in names: bad.append(('override without part', pn))
            for rel in [x for x in names if x.endswith('.rels')]:
                base = rel.replace('_rels/', '').rsplit('.rels', 1)[0]
                bdir = base.rsplit('/', 1)[0] if '/' in base else ''
                for tgt, mode in _re3.findall(r'Target="([^"]+)"(?: TargetMode="([^"]+)")?', z.read(rel).decode('utf-8')):
                    if mode == 'External': continue
                    full = tgt[1:] if tgt.startswith('/') else _os.path.normpath(_os.path.join(bdir, tgt)).replace('\\', '/')
                    if full not in names: bad.append(('missing target', rel, tgt))
            body = d.element.body
            ptexts = [''.join(t.text or '' for t in p.iter(W3 + 't')) for p in body.iter(W3 + 'p')]
            for t in e.get('texts', []) + e.get('paras', []) + e.get('cell', []):
                if not any(t == x or t in x for x in ptexts): bad.append(('text', t))
            if 'tables' in e:
                want = e['tables']
                if isinstance(want, int):
                    if len(d.tables) != want: bad.append(('tables', len(d.tables)))
                else:
                    got = [[len(t.rows), len(t.columns)] for t in d.tables]
                    if got != want: bad.append(('tables', got))
            if 'shade' in e:
                if ('w:fill="%s"' % e['shade']) not in z.read('word/document.xml').decode('utf-8'): bad.append('shade')
            for r in e.get('runs', []):
                found = [x for p in d.paragraphs for x in p.runs if x.text == r['text']]
                if not found: bad.append(('run', r['text'])); continue
                x = found[0]
                rpr = x._r.rPr
                fonts = rpr.find(W3 + 'rFonts') if rpr is not None else None
                shd = rpr.find(W3 + 'shd') if rpr is not None else None
                got = {
                    'bold': bool(x.bold), 'color': str(x.font.color.rgb) if x.font.color and x.font.color.rgb else None,
                    'font': fonts.get(W3 + 'cs') if fonts is not None else None, 'size': x.font.size.pt if x.font.size else None,
                    'fill': shd.get(W3 + 'fill') if shd is not None else None,
                }
                for k in ('bold', 'color', 'font', 'size', 'fill'):
                    if k in r and got[k] != r[k]: bad.append(('run', r['text'], k, got[k]))
            if 'styles' in e:
                ids = {s.style_id for s in d.styles}
                for sid in e['styles']:
                    if sid not in ids: bad.append(('style', sid))
            if e.get('numbering') and 'word/numbering.xml' not in names: bad.append('numbering')
            if 'images' in e:
                n = len([x for x in names if x.startswith('word/media/')])
                if n != e['images']: bad.append(('images', n))
            if 'pageBorder' in e:
                sect = body.find(W3 + 'sectPr')
                pb = sect.find(W3 + 'pgBorders') if sect is not None else None
                top = pb.find(W3 + 'top') if pb is not None else None
                if top is None or top.get(W3 + 'val') != e['pageBorder']: bad.append('pageBorder')
        except Exception as ex:  # noqa
            bad.append(repr(ex))
        if lo and not bad:
            pdf = _lo_pdf(f)
            if pdf is None: bad.append('libreoffice')
            else:
                pages = len(_pp.PdfReader(str(pdf)).pages)
                if pages < e.get('minPages', 1): bad.append(('pages', pages))
                print('  libreoffice', name, pages, 'pages')
        print('word_editor', name, 'OK' if not bad else 'FAIL', bad[:6])
        ok &= not bad
# محرر إكسل: openpyxl يقرأ التنسيقات والمعادلات والصفوف المخفية والتصفية والتنسيق الشرطي كما كُتبت، وليبر أوفيس يفتحه
xe = out / 'excel_editor'
if (xe / 'expected.json').exists():
    import openpyxl as _ox2
    lo = _sh.which('soffice') or _sh.which('libreoffice')
    for name, e in _js.load(open(xe / 'expected.json', encoding='utf-8')).items():
        bad = []
        f = xe / name
        try:
            wb = _ox2.load_workbook(str(f))
            for c in e.get('cells', []):
                x = wb[c['sheet']][c['ref']]
                got = {'bold': bool(x.font.b), 'italic': bool(x.font.i), 'font': x.font.name, 'size': x.font.sz,
                       'color': (x.font.color.rgb or '')[-6:] if x.font.color is not None and isinstance(x.font.color.rgb, str) else None,
                       'fill': (x.fill.fgColor.rgb or '')[-6:] if x.fill is not None and x.fill.fill_type == 'solid' else None,
                       'halign': x.alignment.horizontal, 'numfmt': x.number_format}
                for k, v in c.items():
                    if k in ('sheet', 'ref'): continue
                    if got.get(k) != v and not (isinstance(v, (int, float)) and got.get(k) is not None and abs(float(got[k]) - v) < 1e-9):
                        bad.append((c['ref'], k, got.get(k)))
            for c in e.get('values', []):
                x = wb[c['sheet']][c['ref']].value
                if 'formula' in c and x != c['formula']: bad.append((c['ref'], x))
                if 'value' in c and x != c['value']: bad.append((c['ref'], x))
            ws = wb.worksheets[0]
            for r in e.get('hidden', []):
                if not ws.row_dimensions[r].hidden: bad.append(('not hidden', r))
            if 'autofilter' in e and ws.auto_filter.ref != e['autofilter']: bad.append(('autofilter', ws.auto_filter.ref))
            if 'cf' in e:
                found = False
                for rng in ws.conditional_formatting:
                    if str(rng.sqref) == e['cf'] and any(rule.type == 'duplicateValues' for rule in rng.rules): found = True
                if not found: bad.append('cf')
        except Exception as ex:  # noqa
            bad.append(repr(ex))
        if lo and not bad:
            if _lo_pdf(f) is None: bad.append('libreoffice')
        print('excel_editor', name, 'OK' if not bad else 'FAIL', bad[:6])
        ok &= not bad
sys.exit(0 if ok else 1)
