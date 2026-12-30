"""يصنع test/fixtures/slides_look.pptx: كل ما يجب أن يظهر في الشرائح (بيانات وهمية)."""
import io, sys
from pptx import Presentation
from pptx.chart.data import CategoryChartData
from pptx.dml.color import RGBColor
from pptx.enum.chart import XL_CHART_TYPE, XL_LEGEND_POSITION
from pptx.enum.dml import MSO_THEME_COLOR
from pptx.enum.shapes import MSO_CONNECTOR, MSO_SHAPE as S
from pptx.enum.text import MSO_ANCHOR, PP_ALIGN
from pptx.oxml.ns import qn
from pptx.util import Cm, Pt, Inches
from lxml import etree
from PIL import Image, ImageDraw

p = Presentation(); p.slide_width, p.slide_height = Inches(13.333), Inches(7.5)
# القالب الافتراضي 4:3: تُمدّد خاناته لعرض الشريحة
for m in [p.slide_master, *p.slide_layouts]:
    for s in m.placeholders:
        if s.element.spPr.find(qn('a:xfrm')) is not None: s.left, s.width = int(s.left * 4 / 3), int(s.width * 4 / 3)
def ar(tf, al='r'):
    for q in tf.paragraphs:
        pr = q._p.get_or_add_pPr(); pr.set('algn', al); pr.set('rtl', '1')
def txt(shape, t, al='r', **k):
    tf = shape.text_frame; tf.text = t; ar(tf, al)
    for q in tf.paragraphs:
        for r in q.runs:
            for a, v in k.items():
                if a == 'color': r.font.color.rgb = RGBColor.from_string(v)
                else: setattr(r.font, a, v)
    return tf

s = p.slides.add_slide(p.slide_layouts[0])
txt(s.shapes.title, 'تقرير الإنجاز السنوي 2026', 'ctr'); txt(s.placeholders[1], 'دائرة تجريبية — قسم المتابعة\nنسبة الإنجاز 87%', 'ctr')
bg = s.background.fill; bg.gradient(); bg.gradient_angle = 90
bg.gradient_stops[0].color.rgb = RGBColor(0xDD, 0xEB, 0xF7); bg.gradient_stops[1].color.rgb = RGBColor(0xFF, 0xFF, 0xFF)

s = p.slides.add_slide(p.slide_layouts[1]); txt(s.shapes.title, 'محاور العمل', 'r', bold=True)
tf = s.placeholders[1].text_frame; tf.text = 'المحور الأول: التنظيم الإداري'
for t, l in (('مراجعة الهيكل التنظيمي وتحديثه حسب الحاجة الفعلية للأقسام والشعب', 1), ('أتمتة البريد الصادر والوارد', 1), ('المحور الثاني: التدريب (Training 2026)', 0), ('ثلاث دورات في Excel و Word', 1), ('تفاصيل أدق', 2)):
    q = tf.add_paragraph(); q.text = t; q.level = l
ar(tf)
s.notes_slide.notes_text_frame.text = 'ملاحظة للمتحدث: ابدأ بالمحور الأول.\nالوقت: 5 دقائق.'

s = p.slides.add_slide(p.slide_layouts[5]); txt(s.shapes.title, 'أشكال وأسهم')
for i, (k, t) in enumerate(((S.RECTANGLE, 'مستطيل'), (S.ROUNDED_RECTANGLE, 'دائري الزوايا'), (S.OVAL, 'بيضوي'), (S.DIAMOND, 'معيّن'), (S.RIGHT_ARROW, 'سهم'), (S.CHEVRON, 'خطوة'), (S.STAR_5_POINT, ''), (S.CLOUD, 'سحابة'), (S.RECTANGULAR_CALLOUT, 'ملاحظة'), (S.HEXAGON, 'سداسي'), (S.HEART, ''), (S.DONUT, ''))):
    x = s.shapes.add_shape(k, Cm(1.5 + (i % 6) * 5.2), Cm(5 + i // 6 * 4.6), Cm(4.4), Cm(3.4)); txt(x, t, 'ctr', size=Pt(16))
    if i % 3 == 1: x.fill.solid(); x.fill.fore_color.rgb = RGBColor(0xF2, 0xC1, 0x4E); x.line.color.rgb = RGBColor(0x7F, 0x60, 0)
    if i % 3 == 2: x.fill.solid(); x.fill.fore_color.theme_color = MSO_THEME_COLOR.ACCENT_2; x.fill.fore_color.brightness = 0.4
    if i == 4: x.rotation = -20
c = s.shapes.add_connector(MSO_CONNECTOR.STRAIGHT, Cm(3), Cm(15.5), Cm(30), Cm(16.8)); c.line.width = Pt(3); c.line.color.rgb = RGBColor(0xC0, 0, 0)
c.line._get_or_add_ln().append(etree.SubElement(c.line._get_or_add_ln(), qn('a:tailEnd'), type='triangle'))

s = p.slides.add_slide(p.slide_layouts[5]); txt(s.shapes.title, 'جدول ومقارنة')
t = s.shapes.add_table(5, 4, Cm(2), Cm(5), Cm(20), Cm(6)).table; t._tbl.tblPr.set('rtl', '1')
for r, row in enumerate((('القسم', 'المخطط', 'المنفذ', 'النسبة'), ('الإدارة', '120', '110', '92%'), ('الحسابات', '80', '75', '94%'), ('المخازن', '60', '41', '68%'), ('المجموع', '260', '226', '87%'))):
    for k, v in enumerate(row): cl = t.cell(r, k); cl.text = v; ar(cl.text_frame, 'ctr'); cl.vertical_anchor = MSO_ANCHOR.MIDDLE
t.cell(4, 0).fill.solid(); t.cell(4, 0).fill.fore_color.rgb = RGBColor(0xFF, 0xE6, 0x99)
im = Image.new('RGB', (600, 400), '#1f7a5c'); g = ImageDraw.Draw(im); g.ellipse((180, 80, 420, 320), fill='#f2c14e'); b = io.BytesIO(); im.save(b, 'PNG'); b.seek(0)
pic = s.shapes.add_picture(b, Cm(23.5), Cm(5), Cm(8)); pic.crop_left = 0.2; pic.crop_right = 0.1
x = s.shapes.add_textbox(Cm(23.5), Cm(12), Cm(8), Cm(2)); tf = x.text_frame; tf.word_wrap = True
q = tf.paragraphs[0]
for w, k in (('عريض ', dict(bold=True)), ('مائل ', dict(italic=True)), ('مسطر ', dict(underline=True)), ('H', {}), ('2', dict(sub=1)), ('O', {})):
    r = q.add_run(); r.text = w; r.font.size = Pt(20)
    for a, v in k.items():
        if a == 'sub': r.font._element.set('baseline', '-25000')
        else: setattr(r.font, a, v)
ar(tf)

s = p.slides.add_slide(p.slide_layouts[5]); txt(s.shapes.title, 'رسوم بيانية')
d = CategoryChartData(); d.categories = ['كانون الثاني', 'شباط', 'آذار', 'نيسان']; d.add_series('2025', (12, 19, 14, 22)); d.add_series('2026', (15, 17, 21, 26))
ch = s.shapes.add_chart(XL_CHART_TYPE.COLUMN_CLUSTERED, Cm(1.5), Cm(4.5), Cm(15), Cm(12), d).chart; ch.has_legend = True; ch.legend.position = XL_LEGEND_POSITION.BOTTOM; ch.legend.include_in_layout = False
d = CategoryChartData(); d.categories = ['الإدارة', 'الحسابات', 'المخازن']; d.add_series('الحصة', (45, 30, 25))
ch = s.shapes.add_chart(XL_CHART_TYPE.PIE, Cm(17.5), Cm(4.5), Cm(15), Cm(12), d).chart; ch.has_legend = True
s = p.slides.add_slide(p.slide_layouts[6])
gr = s.shapes.add_group_shape()
for k in range(3):
    x = gr.shapes.add_shape(S.ROUNDED_RECTANGLE, Cm(3 + k * 9), Cm(7), Cm(8), Cm(4)); txt(x, f'المرحلة {k + 1}', 'ctr', size=Pt(24), bold=True)
x = s.shapes.add_textbox(Cm(3), Cm(13), Cm(26), Cm(2)); txt(x, 'شكراً لاستماعكم', 'ctr', size=Pt(40), color='1F4E79', bold=True)
s.element.set('show', '0')
p.save(sys.argv[1])
