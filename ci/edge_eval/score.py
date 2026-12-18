"""مشترك: الجدول الصحيح والتقييم خلية خلية."""
import json, os, re, unicodedata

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


def report(name, secs, text):
    s = score(parse(text))
    print(f'### {name}: {secs:.0f} ثانية')
    if s is None:
        print('ما رجّع JSON صالح:\n' + text[:1500])
        return None
    print(json.dumps({k: v for k, v in s.items() if k != 'errors'}, ensure_ascii=False))
    for e in s['errors'][:40]:
        print('  ✗', e)
    print('النص:\n' + text[:3000])
    return s
