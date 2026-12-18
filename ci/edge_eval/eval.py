"""تجربة نموذج على الجهاز (Gemma 4 عبر LiteRT-LM) على صورة بودرة رواتب مصنوعة.
تقيس دقة كل خلية مقابل الجدول الصحيح، والوقت. بيانات مصنوعة بالكامل."""
import json, re, sys, time, os, unicodedata

import litert_lm

HERE = os.path.dirname(os.path.abspath(__file__))
truth = json.load(open(os.path.join(HERE, 'truth.json'), encoding='utf-8'))
hdr, rows = truth[0], [r for r in truth[1:] if r[0]]

PROMPT = (
    'انقل الجدول الي بالصورة حرفياً كـ JSON فقط: قائمة صفوف، كل صف قائمة نصوص بالترتيب من اليمين لليسار. '
    'أول صف عناوين الأعمدة. لا تكتب أي شي غير JSON. انقل الأسماء العربية حرف حرف بدون تخمين، '
    'والنص الملفوف داخل الخلية على أكثر من سطر اجمعه بقيمة وحدة. الأرقام كما مكتوبة.'
)

def norm(s):
    s = unicodedata.normalize('NFKC', str(s)).strip()
    s = re.sub('[أإآ]', 'ا', s).replace('ة', 'ه').replace('ى', 'ي').replace('ئ', 'ي')
    s = s.translate(str.maketrans('٠١٢٣٤٥٦٧٨٩', '0123456789'))
    return re.sub(r'\s+', ' ', s.replace(',', '').replace('٬', ''))

def parse(text):
    m = re.search(r'\[\s*\[.*\]\s*\]', text, re.S)
    if not m:
        return None
    try:
        return json.loads(m.group(0))
    except Exception:
        return None

def image_content(path):
    C = litert_lm.Content
    for name in ('ImageFile', 'Image', 'ImagePath'):
        if hasattr(C, name):
            try:
                return getattr(C, name)(absolute_path=path)
            except TypeError:
                return getattr(C, name)(path)
    raise SystemExit('ما لگيت صنف صورة: ' + ', '.join(x for x in dir(C) if not x.startswith('_')))

def score(table):
    if not table:
        return None
    by_stat = {}
    for r in table:
        for c in r:
            if norm(c) in {norm(x[3]) for x in rows}:
                by_stat[norm(c)] = r
                break
    res = {'rows_found': len(by_stat), 'rows': len(rows), 'num_ok': 0, 'num': 0, 'name_ok': 0, 'name': 0, 'text_ok': 0, 'text': 0, 'errors': []}
    for t in rows:
        got = by_stat.get(norm(t[3]))
        cells = [norm(c) for c in (got or [])]
        for i, v in enumerate(t):
            if i == 0:
                continue
            kind = 'name' if i == 1 else ('num' if re.fullmatch(r'[\d,]+', v) else 'text')
            res[kind] += 1
            if norm(v) in cells:
                res[kind + '_ok'] += 1
            else:
                res['errors'].append(f'{t[3]} {hdr[i]}: الصحيح «{v}»')
    return res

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
            s = score(parse(text))
            print(f'### {img}: {dt:.0f} ثانية')
            if s is None:
                print('ما رجّع JSON صالح:\n' + text[:1500])
                continue
            print(json.dumps({k: v for k, v in s.items() if k != 'errors'}, ensure_ascii=False))
            for e in s['errors'][:40]:
                print('  ✗', e)
            print('النص:\n' + text[:3000])

if __name__ == '__main__':
    main(sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else 'cpu')
