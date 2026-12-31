"""كتاب وهمي بنفس شكل الكتب الحقيقية: الترويسة يسار، «ك١ / ٢٠٢٦»، عدد مكتوب بخط اليد، وهامش الوارد (الإضبارة، والرقم فوق التاريخ)، مصوَّر مايل بضوء ضعيف.
كل الأسماء وهمية. الناتج: test/fixtures/ai_letter_margin.jpg"""
import math, random, sys
from PIL import Image, ImageDraw, ImageFont, ImageFilter

random.seed(7)
W, H = 1654, 2339
im = Image.new('RGB', (W, H), (238, 238, 234))
d = ImageDraw.Draw(im)
B, R = 'assets/fonts/NotoNaskhArabic-Bold.ttf', 'assets/fonts/NotoNaskhArabic-Regular.ttf'
ink, pen, blue = (38, 38, 40), (60, 60, 66), (62, 70, 150)


def text(x, y, s, size, f=B, anchor='ra', fill=ink):
    d.text((x, y), s, font=ImageFont.truetype(f, size), fill=fill, anchor=anchor, direction='rtl', language='ar')


# أرقام بخط اليد: خطوط داخل مربع 1×1 (٢ تُكتب مثل «c»)
S = {
    '0': [[(.45, .55), (.55, .6), (.48, .66), (.45, .55)]],
    '1': [[(.5, .05), (.55, .5), (.52, 1)]],
    '2': [[(.85, .25), (.55, .12), (.3, .35), (.35, .7), (.6, .85), (.95, .8)]],
    '3': [[(.95, .05), (.9, .35), (.7, .38), (.62, .1), (.6, .35), (.42, .4), (.3, .1), (.36, .6), (.42, 1)]],
    '5': [[(.55, .2), (.25, .5), (.4, .85), (.75, .8), (.85, .5), (.55, .2)]],
    '6': [[(.2, .12), (.8, .08), (.7, .5), (.72, 1)]],
    '7': [[(.1, .1), (.5, 1), (.9, .05)]],
    '9': [[(.75, .45), (.4, .5), (.3, .25), (.6, .08), (.78, .3), (.72, 1)]],
}


def hand(x, y, digits, size, color, w=5, gap=.78):
    """يكتب من اليسار إلى اليمين كما تظهر على الورقة."""
    for c in digits:
        if c == '/':
            d.line([(x + size * .55, y - 4), (x + size * .1, y + size * 1.05)], fill=color, width=w)
            x += size * .7
            continue
        for st in S[c]:
            pts = [(x + (px + random.uniform(-.03, .03)) * size * .8, y + (py + random.uniform(-.03, .03)) * size) for px, py in st]
            smooth = []
            for a, b in zip(pts, pts[1:]):
                smooth += [(a[0] + (b[0] - a[0]) * t / 6, a[1] + (b[1] - a[1]) * t / 6) for t in range(6)]
            d.line(smooth + [pts[-1]], fill=color, width=w, joint='curve')
        x += size * gap
    return x


d.rectangle([90, 120, W - 90, H - 300], outline=ink, width=9)
text(W // 2, 190, 'بسم الله الرحمن الرحيم', 34, anchor='ma')
text(W // 2, 245, 'محدود', 32, anchor='ma')
d.rectangle([1090, 300, 1560, 362], fill=ink)
text(1545, 304, 'الاشارة الى رقم الاضبارة بالكامل', 32, fill=(230, 230, 230))
text(1500, 385, 'شعار تجريبي للوحدة', 32)
text(1500, 435, 'ودرع التجربة', 32)
d.ellipse([690, 330, 990, 520], outline=ink, width=8)
text(840, 390, 'شعار', 40, anchor='ma')
for i, s in enumerate(['قيادة عمليات التجربة', 'قيادة فرقة الاختبار العاشرة', 'لواء المثال السابع والعشرون']):
    text(500, 330 + i * 62, s, 36)
text(440, 520, '(المشاور القانوني)', 32, R)
text(560, 585, 'العدد ٢٣/٧/', 34, R)
hand(200, 588, '1352', 46, pen, 4)
text(560, 645, 'التاريخ', 34, R)
hand(385, 660, '5', 34, pen, 4)
text(350, 645, '/ ك١ / ٢٠٢٦', 34, R)
d.line([90, 720, W - 90, 710], fill=ink, width=5)
# هامش الوارد: رقم الإضبارة وبجانبه الرقم فوق التاريخ
hand(1200, 520, '7612', 62, blue, 5)
d.line([(1190, 600), (1420, 592)], fill=blue, width=5)
hand(1215, 618, '10/29', 50, blue, 5)
hand(1435, 560, '23/7', 50, blue, 5)
text(1240, 745, 'إلـــى/ كافة الوحدات (          ) لوائنا', 38)
text(1240, 805, 'الموضوع/ موقف حقوق المنتسبين', 38)
body = ['لوحظ في الآونة الأخيرة عدم إرسال (موقف حقوق المنتسبين) بموعده المحدد (١٨) من كل شهر', 'نرجو عدم تكرار ذلك مستقبلاً وتزويدنا بالموقف المطلوب بالموعد المحدد', 'لاتخاذ ما يلزم وإعلامنا.']
for i, s in enumerate(body):
    text(1540, 880 + i * 62, s, 36)
for k in range(3):  # تواقيع
    x0, y0 = 300 + k * 380, 1300 + k * 40
    d.line([(x0 + 130 * math.cos(t / 6) + t * 3, y0 + 70 * math.sin(t / 4)) for t in range(60)], fill=blue if k else pen, width=5)
text(420, 1480, 'العميد الركن', 36)
text(420, 1530, 'آمر لواء المثال السابع والعشرين', 36)

# تصوير: إمالة، ضوء ضعيف متدرج، خلفية مكتب، تشويش خفيف
bg = Image.new('RGB', (1900, 2700), (96, 92, 86))
rot = im.convert('RGBA').rotate(1.8, expand=True, resample=Image.BICUBIC)
bg.paste(rot, (110, 200), rot)
g = Image.linear_gradient('L').resize(bg.size)
dark = Image.new('RGB', bg.size, (20, 20, 24))
bg = Image.composite(dark, bg, g.point(lambda v: 60 + int(v * .28)))
n = Image.effect_noise(bg.size, 14).convert('L')
bg = Image.blend(bg, Image.merge('RGB', (n, n, n)), .06).filter(ImageFilter.GaussianBlur(1.1))
bg.save(sys.argv[1] if len(sys.argv) > 1 else 'test/fixtures/ai_letter_margin.jpg', quality=80)
