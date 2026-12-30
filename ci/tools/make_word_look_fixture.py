"""يصنع test/fixtures/word_look.docx: كل ما يجب أن يظهر في طباعة وورد (بيانات وهمية)."""
import io, sys, zipfile
from docx import Document
from docx.enum.section import WD_ORIENT, WD_SECTION
from docx.enum.table import WD_TABLE_ALIGNMENT
from docx.enum.text import WD_ALIGN_PARAGRAPH as A, WD_BREAK, WD_TAB_ALIGNMENT, WD_TAB_LEADER
from docx.oxml import OxmlElement, parse_xml
from docx.oxml.ns import qn, nsdecls
from docx.shared import Pt, Cm, RGBColor
from PIL import Image, ImageDraw

W = nsdecls('w')
d = Document()
st = d.styles['Normal']; st.font.name = 'Calibri'; st.font.size = Pt(12)
rp = st.element.get_or_add_rPr(); rp.append(parse_xml(f'<w:szCs {W} w:val="28"/>')); rp.rFonts.set(qn('w:cs'), 'Arial')

def rtl(p):
    pr = p._p.get_or_add_pPr()
    pr.insert_element_before(OxmlElement('w:bidi'), 'w:adjustRightInd', 'w:spacing', 'w:ind', 'w:jc', 'w:outlineLvl', 'w:rPr', 'w:sectPr')
    for r in p.runs:
        r._r.get_or_add_rPr().append(OxmlElement('w:rtl'))
    return p
def para(t, style=None, align=None, **k):
    p = d.add_paragraph(style=style); r = p.add_run(t)
    for a, v in k.items(): setattr(r.font, a, v)
    if align is not None: p.alignment = align
    return rtl(p)
def field(p, code):
    for t, x in (('begin', None), (None, code), ('separate', None), ('t', '1'), ('end', None)):
        r = p.add_run()
        if t == 't': r.text = x
        elif t: e = OxmlElement('w:fldChar'); e.set(qn('w:fldCharType'), t); r._r.append(e)
        else: e = OxmlElement('w:instrText'); e.text = f' {x} '; r._r.append(e)

s = d.sections[0]
s.page_width, s.page_height = Cm(21), Cm(29.7); s.left_margin = s.right_margin = Cm(2.5); s.top_margin = s.bottom_margin = Cm(2.2)
s.different_first_page_header_footer = True
h = s.first_page_header.paragraphs[0]; h.add_run('جمهورية العراق / دائرة تجريبية').bold = True; h.alignment = A.CENTER; rtl(h)
h = s.header.paragraphs[0]; h.add_run('تقرير تجريبي — الرأس يتكرر'); rtl(h)
for ft in (s.first_page_footer, s.footer):
    p = ft.paragraphs[0]; p.add_run('صفحة '); field(p, 'PAGE'); p.add_run(' من '); field(p, 'NUMPAGES'); p.alignment = A.CENTER; rtl(p)

t = d.add_heading('تقرير عمل شهري', 0); t.alignment = A.CENTER; rtl(t)
rtl(d.add_heading('أولاً: المقدمة', 1))
long = ('هذا نص تجريبي طويل يوضح ضبط الأسطر والمسافات بين الكلمات في الفقرة العربية، وفيه رقم 2026 ونسبة 45% وكلمة Excel الإنجليزية '
        'وقوس (مثل هذا) وتاريخ 31/12/2026 حتى يظهر الترتيب الصحيح للاتجاهين. ')
p = para(long * 3, align=A.JUSTIFY); p.paragraph_format.first_line_indent = Cm(1); p.paragraph_format.line_spacing = 1.5
p = para('كلمة ')
for txt, k in (('عريضة ', dict(bold=True)), ('مائلة ', dict(italic=True)), ('مسطرة ', dict(underline=True)), ('مشطوبة ', dict(strike=True)), ('حمراء ', dict(color=1)), ('مظللة ', dict(hl=1)), ('س', {}), ('2', dict(superscript=True)), (' و H', {}), ('2', dict(subscript=True)), ('O', {})):
    r = p.add_run(txt); r._r.get_or_add_rPr().append(OxmlElement('w:rtl')) if not txt.isascii() else None
    for a, v in k.items():
        if a == 'color': r.font.color.rgb = RGBColor(0xC0, 0, 0)
        elif a == 'hl': r.font.highlight_color = 7
        else: setattr(r.font, a, v)
rtl(d.add_heading('القوائم', 2))
for x in ('البند الأول من القائمة', 'البند الثاني وهو أطول قليلاً حتى ينزل إلى سطر ثانٍ ويظهر أن السطر الثاني يبدأ تحت النص وليس تحت الرقم نفسه', 'البند الثالث'): para(x, 'List Number')
for x in ('نقطة أولى', 'نقطة ثانية'): para(x, 'List Bullet')
para('نقطة فرعية', 'List Bullet 2')
p = para('الفصل الأول\t5'); p.paragraph_format.tab_stops.add_tab_stop(Cm(16), WD_TAB_ALIGNMENT.RIGHT, WD_TAB_LEADER.DOTS)
p = d.add_paragraph(); r = p.add_run('An English paragraph, left to right, with '); r = p.add_run('bold'); r.bold = True; p.add_run(' and '); r = p.add_run('italic'); r.italic = True; p.add_run(' words. ' + 'The quick brown fox jumps over the lazy dog. ' * 3); p.alignment = A.JUSTIFY

rtl(d.add_heading('الجداول', 1))
t = d.add_table(rows=1, cols=4); t.style = 'Table Grid'; t.alignment = WD_TABLE_ALIGNMENT.CENTER
t._tbl.tblPr.append(OxmlElement('w:bidiVisual'))
def cell(c, x, bold=False, fill=None, align=A.CENTER):
    p = c.paragraphs[0]; r = p.add_run(x); r.bold = bold; p.alignment = align; rtl(p); p.paragraph_format.space_after = Pt(0)
    if fill: c._tc.get_or_add_tcPr().append(parse_xml(f'<w:shd {W} w:val="clear" w:color="auto" w:fill="{fill}"/>'))
for c, x in zip(t.rows[0].cells, ('ت', 'الاسم الثلاثي', 'القسم', 'الملاحظات')): cell(c, x, True, 'D9E2F3')
t.rows[0]._tr.get_or_add_trPr().append(OxmlElement('w:tblHeader'))
names = ['سعد حسن علي', 'محمد جاسم كريم', 'علي عباس ناصر', 'حيدر كاظم جواد', 'زينب محمد حسين']
for i in range(40):
    c = t.add_row().cells
    cell(c[0], str(i + 1)); cell(c[1], names[i % 5], align=A.LEFT); cell(c[2], ['الإدارة', 'الحسابات', 'المخزن'][i % 3]); cell(c[3], 'ملاحظة طويلة تجعل الصف سطرين في هذه الخلية' if i % 7 == 3 else '')
t.cell(1, 2).merge(t.cell(3, 2)); t.cell(5, 2).merge(t.cell(5, 3))
for w, col in zip((1.2, 6, 3.5, 5), t.columns):
    for c in col.cells: c.width = Cm(w)
d.add_paragraph()
t = d.add_table(rows=4, cols=3); t.style = 'Light Grid Accent 1'
for r in range(4):
    for c in range(3): t.cell(r, c).text = ['Item', 'Q1', 'Q2'][c] if r == 0 else f'{r * 10 + c}'

im = Image.new('RGB', (600, 300), '#1f7a5c'); g = ImageDraw.Draw(im); g.ellipse((180, 30, 420, 270), fill='#f2c14e')
b = io.BytesIO(); im.save(b, 'PNG'); b.seek(0)
rtl(d.add_heading('صورة وشكل', 1)); d.add_picture(b, width=Cm(8)); d.paragraphs[-1].alignment = A.CENTER
p = d.add_paragraph()
p._p.append(parse_xml(f'''<w:r {nsdecls('w','wp','a')} xmlns:wps="http://schemas.microsoft.com/office/word/2010/wordprocessingShape"><w:drawing><wp:inline distT="0" distB="0" distL="0" distR="0"><wp:extent cx="2880000" cy="720000"/><wp:docPr id="77" name="box"/><a:graphic><a:graphicData uri="http://schemas.microsoft.com/office/word/2010/wordprocessingShape"><wps:wsp><wps:cNvSpPr txBox="1"/><wps:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="2880000" cy="720000"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom><a:solidFill><a:srgbClr val="FFF2CC"/></a:solidFill><a:ln w="12700"><a:solidFill><a:srgbClr val="BF9000"/></a:solidFill></a:ln></wps:spPr><wps:txbx><w:txbxContent><w:p><w:pPr><w:bidi/><w:jc w:val="center"/></w:pPr><w:r><w:rPr><w:rtl/></w:rPr><w:t>نص داخل مربع</w:t></w:r></w:p></w:txbxContent></wps:txbx><wps:bodyPr anchor="ctr"/></wps:wsp></a:graphicData></a:graphic></wp:inline></w:drawing></w:r>'''))
p = para('فقرة بحدود وتظليل'); p._p.get_or_add_pPr().insert_element_before(parse_xml(f'<w:pBdr {W}><w:top w:val="single" w:sz="8" w:space="4" w:color="C00000"/><w:left w:val="single" w:sz="8" w:space="4" w:color="C00000"/><w:bottom w:val="double" w:sz="8" w:space="4" w:color="C00000"/><w:right w:val="single" w:sz="8" w:space="4" w:color="C00000"/></w:pBdr>'), 'w:shd', 'w:tabs', 'w:suppressAutoHyphens', 'w:bidi', 'w:adjustRightInd', 'w:spacing', 'w:ind', 'w:jc')
p = para('نص فيه حاشية سفلية')
r = p.add_run(); r._r.append(parse_xml(f'<w:footnoteReference {W} w:id="2"/>')); r.font.superscript = True

s2 = d.add_section(WD_SECTION.CONTINUOUS); s2._sectPr.find(qn('w:cols')).set(qn('w:num'), '2'); s2._sectPr.append(OxmlElement('w:bidi'))
para('عمودان: ' + long * 4, align=A.JUSTIFY)
s3 = d.add_section(WD_SECTION.NEW_PAGE); s3.orientation = WD_ORIENT.LANDSCAPE; s3.page_width, s3.page_height = Cm(29.7), Cm(21); s3._sectPr.find(qn('w:cols')).set(qn('w:num'), '1')
s3._sectPr.find(qn('w:cols')).addprevious(parse_xml(f'<w:pgBorders {W} w:offsetFrom="page"><w:top w:val="double" w:sz="12" w:space="24" w:color="1F4E79"/><w:left w:val="double" w:sz="12" w:space="24" w:color="1F4E79"/><w:bottom w:val="double" w:sz="12" w:space="24" w:color="1F4E79"/><w:right w:val="double" w:sz="12" w:space="24" w:color="1F4E79"/></w:pgBorders>'))
rtl(d.add_heading('صفحة أفقية بحدود', 1)); para(long)
b = io.BytesIO(); d.save(b)
z = zipfile.ZipFile(b); o = zipfile.ZipFile(sys.argv[1], 'w', zipfile.ZIP_DEFLATED)
for n in z.namelist():
    x = z.read(n)
    if n == '[Content_Types].xml': x = x.replace(b'</Types>', b'<Override PartName="/word/footnotes.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.footnotes+xml"/></Types>')
    if n == 'word/_rels/document.xml.rels': x = x.replace(b'</Relationships>', b'<Relationship Id="rIdFn" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/footnotes" Target="footnotes.xml"/></Relationships>')
    o.writestr(n, x)
o.writestr('word/footnotes.xml', f'<?xml version="1.0" encoding="UTF-8"?><w:footnotes {W}><w:footnote w:type="separator" w:id="0"><w:p><w:r><w:separator/></w:r></w:p></w:footnote><w:footnote w:type="continuationSeparator" w:id="1"><w:p><w:r><w:continuationSeparator/></w:r></w:p></w:footnote><w:footnote w:id="2"><w:p><w:pPr><w:bidi/></w:pPr><w:r><w:rPr><w:vertAlign w:val="superscript"/></w:rPr><w:footnoteRef/></w:r><w:r><w:rPr><w:rtl/><w:szCs w:val="20"/></w:rPr><w:t xml:space="preserve"> نص الحاشية أسفل الصفحة.</w:t></w:r></w:p></w:footnote></w:footnotes>')
o.close()
