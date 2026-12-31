"""يصنع test/fixtures/pdf_tables.pdf: جداول كما تأتي في الكتب الرسمية (دمج، تعبئة، شعار داخل خلية، امتداد على صفحتين، وجدول بلا خطوط). بيانات وهمية."""
import os, subprocess, sys, tempfile
from docx import Document
from docx.enum.section import WD_ORIENT
from docx.enum.text import WD_ALIGN_PARAGRAPH as A
from docx.oxml import OxmlElement
from docx.oxml.ns import qn
from docx.shared import Cm, Pt
from PIL import Image, ImageDraw

out = os.path.join(os.path.dirname(__file__), '..', '..', 'test', 'fixtures', 'pdf_tables.pdf')
tmp = tempfile.mkdtemp()
im = Image.new('RGB', (160, 160), 'white'); d = ImageDraw.Draw(im)
d.ellipse((8, 8, 152, 152), fill=(15, 118, 110)); d.rectangle((60, 50, 100, 110), fill=(240, 200, 60)); im.save(tmp + '/logo.png')
doc = Document(); s = doc.sections[0]; s.page_width, s.page_height = Cm(21), Cm(29.7)
for m in ('left_margin', 'right_margin', 'top_margin', 'bottom_margin'): setattr(s, m, Cm(2))
doc.styles['Normal'].font.name = 'DejaVu Sans'; doc.styles['Normal'].font.size = Pt(10)

def para(p, text, bold=False, size=None, align=None):
    pr = p._p.get_or_add_pPr(); b = OxmlElement('w:bidi'); pr.append(b)
    r = p.add_run(text); r.bold = bold; rp = r._r.get_or_add_rPr(); rp.append(OxmlElement('w:rtl'))
    if size: r.font.size = Pt(size); e = OxmlElement('w:szCs'); e.set(qn('w:val'), str(int(size * 2))); rp.append(e)
    if align is not None: p.alignment = align
    p.paragraph_format.space_after = Pt(0)

def table(rows, cols, style='Table Grid'):
    t = doc.add_table(rows, cols, style=style); t._tbl.tblPr.append(OxmlElement('w:bidiVisual')); return t

def shade(c, hx):
    e = OxmlElement('w:shd'); e.set(qn('w:val'), 'clear'); e.set(qn('w:fill'), hx); c._tc.get_or_add_tcPr().append(e)

h = table(1, 3)
para(h.cell(0, 0).paragraphs[0], 'جمهورية العراق', True); para(h.cell(0, 0).add_paragraph(), 'مديرية التجربة الوهمية')
h.cell(0, 1).paragraphs[0].add_run().add_picture(tmp + '/logo.png', width=Cm(1.8)); h.cell(0, 1).paragraphs[0].alignment = A.CENTER
para(h.cell(0, 2).paragraphs[0], 'العدد: 145'); para(h.cell(0, 2).add_paragraph(), 'التاريخ: 2026/12/31')
para(doc.add_paragraph(), 'كشف رواتب شهر كانون الأول', True, 16, A.CENTER)
para(doc.add_paragraph(), 'ندرج في أدناه أسماء الموظفين المشمولين بالصرف مع مبالغهم.')
t = table(2, 6)
for i, x in enumerate(['ت', 'الاسم', 'القسم', 'المبالغ', '', 'الملاحظات']): para(t.cell(0, i).paragraphs[0], x, True, align=A.CENTER)
para(t.cell(1, 3).paragraphs[0], 'الراتب', True, align=A.CENTER); para(t.cell(1, 4).paragraphs[0], 'المخصصات', True, align=A.CENTER)
for i in (0, 1, 2, 5): t.cell(0, i).merge(t.cell(1, i))
t.cell(0, 3).merge(t.cell(0, 4))
for r in t.rows:
    for c in r.cells: shade(c, 'D9E2F3')
names = ['سعد حسن علي', 'مريم كاظم جواد', 'عمر خالد إبراهيم', 'زينب محمد رضا', 'حيدر فاضل عبد الأمير الموسوي']
secs = ['الحسابات', 'المخازن', 'الإدارة', 'الصيانة']
for i in range(45):
    r = t.add_row().cells
    for j, x in enumerate([str(i + 1), names[i % 5], secs[i % 4], str(650000 + i * 12500), str(75000 + i * 500), 'مستمر بالخدمة لغاية نهاية السنة المالية' if i % 11 == 3 else '']):
        para(r[j].paragraphs[0], x, align=A.CENTER if j in (0, 3, 4) else None)
for r in t.rows[:2]:
    e = OxmlElement('w:tblHeader'); r._tr.get_or_add_trPr().append(e)
for r in t.rows:
    for w, c in zip((1, 4.2, 2.6, 2.6, 2.6, 4), r.cells): c.width = Cm(w)
para(doc.add_paragraph(), '')
para(doc.add_paragraph(), 'التواقيع', True, 13)
g = table(3, 3, 'Normal Table')
for r, row in enumerate([['سعد حسن', 'مريم كاظم', 'عمر خالد'], ['المحاسب', 'المدقق', 'مدير القسم'], ['2026/12/30', '2026/12/30', '2026/12/31']]):
    for c, x in enumerate(row): para(g.cell(r, c).paragraphs[0], x, align=A.CENTER)
doc.save(tmp + '/pdf_tables.docx')
subprocess.run(['soffice', '--headless', '--convert-to', 'pdf', '--outdir', tmp, tmp + '/pdf_tables.docx'], check=True, capture_output=True)
os.replace(tmp + '/pdf_tables.pdf', out) if os.stat(tmp).st_dev == os.stat(os.path.dirname(out)).st_dev else __import__('shutil').copy(tmp + '/pdf_tables.pdf', out)
print(out)
