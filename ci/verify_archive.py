"""فحص الأرشيف المكتوب ببرامج مستقلة عن نيكسا: مكان كل مجلد ونموذج، ومحتوى كل سجل وفهرس وواجهة، وكل صورة.
المدخل: build/test_out/archive_full (يكتبه test/archive_delivery_test.dart)."""
import base64, glob, json, os, re, subprocess, sys, unicodedata
from openpyxl import load_workbook
from docx import Document

base = 'build/test_out/archive_full'
if not os.path.exists(base + '/truth.json'):
    print('لا يوجد أرشيف للفحص'); sys.exit(0)
T = json.load(open(base + '/truth.json', encoding='utf-8'))
root = f"{base}/{T['root']}"
bad = []
AR = str.maketrans('٠١٢٣٤٥٦٧٨٩', '0123456789')
def norm(x):
    s = '' if x is None else (x.strftime('%Y/%m/%d') if hasattr(x, 'strftime') else str(x))
    s = ''.join(c for c in unicodedata.normalize('NFKC', s) if not unicodedata.category(c).startswith('Cf'))
    return re.sub(r'\s+', ' ', s.translate(AR)).strip().removesuffix('.0')
def rows(p):
    wb = load_workbook(p)
    return [[norm(c) for c in r] for ws in wb for r in ws.iter_rows(values_only=True)]
def words(p):
    d = Document(p)
    return norm(' '.join(t.text or '' for t in d.element.body.iter('{http://schemas.openxmlformats.org/wordprocessingml/2006/main}t')))
def digits(s): return sorted(re.findall(r'\d+', norm(s)))
def date_ok(cell, want):
    a = re.findall(r'\d+', cell); b = re.findall(r'\d+', want)
    return len(a) == 3 and sorted(map(int, a)) == sorted(map(int, b))
subjects = {d['subject'] for f in T['folders'] for d in f['docs']} | set(T['gone'])
def data(rs): return [r for r in rs if any(c in subjects for c in r)]
def check(rs, docs, where):
    rs = data(rs)
    if len(rs) != len(docs):
        bad.append(f"{where}: {len(rs)} صف والصحيح {len(docs)}"); return
    for i, (r, d) in enumerate(zip(rs, docs), 1):
        for what, ok in (('الموضوع/الترتيب', d['subject'] in r), ('الرقم', any(digits(c) == digits(d['number']) for c in r)), ('التاريخ', any(date_ok(c, d['date']) for c in r)), ('الجهة', d['unit'] in r), ('التسلسل', str(i) in r)):
            if not ok: bad.append(f"{where} صف {i}: {what} لا يطابق {d['number']} {d['date']} {d['subject']} | {r}")

tree = {}
for dp, dn, fn in os.walk(root):
    tree[os.path.relpath(dp, root).replace('\\', '/')] = (sorted(dn), sorted(fn))
years = sorted({f['year'] for f in T['folders']})
if [d for d in tree['.'][0] if d.isdigit()] != [str(y) for y in years]: bad.append(f"مجلدات السنين: {tree['.'][0]}")
n = shown = 0
for y in years:
    secs = {f['section'] for f in T['folders'] if f['year'] == y}
    if set(tree[str(y)][0]) != secs or tree[str(y)][1]: bad.append(f"مجلد {y}: {tree[str(y)]}")
    for s in secs:
        fs = [f for f in T['folders'] if f['year'] == y and f['section'] == s]; p = f'{y}/{s}'
        dirs, files = tree[p]
        if set(dirs) != {f['path'].split('/')[-1] for f in fs}: bad.append(f"أضابير {p}: {dirs}")
        print(p, files)
        for kind, word in (('outgoing', 'صادر'), ('incoming', 'وارد')):
            book = [x for x in files if x.endswith('.xlsx') and word in x]
            if len(book) != 1: bad.append(f"{p}: سجل {word}: {files}"); continue
            got = data(rows(f'{root}/{p}/{book[0]}')); want = [d for f in fs for d in f['docs'] if d['kind'] == kind]; n += 1
            if sorted(c for r in got for c in r if c in subjects) != sorted(d['subject'] for d in want): bad.append(f"{p}/{book[0]}: {len(got)} صف والصحيح {len(want)}")
            for d in want:
                r = [r for r in got if d['subject'] in r]
                if r and not (any(digits(c) == digits(d['number']) for c in r[0]) and any(date_ok(c, d['date']) for c in r[0])): bad.append(f"{p}/{book[0]}: {d['number']} {d['date']} | {r[0]}")
        idx = [x for x in files if x.endswith('.docx')]
        if len(idx) != 1 or len(files) != 3: bad.append(f"{p}: ملفات القسم {files}")
        for x in idx:
            w = words(f'{root}/{p}/{x}'); n += 1
            for f in T['folders']:
                has = norm(f['name']) in w
                if f['section'] == s and f['year'] == y and not has: bad.append(f"فهرس {p}: ناقص {f['name']}")
                if f['section'] != s and has: bad.append(f"فهرس {p}: فيه إضبارة قسم آخر {f['name']}")
            if str(y) not in w: bad.append(f"فهرس {p}: بلا سنة {y}")
        for f in fs:
            dirs, files = tree[f['path']]
            reg = [x for x in files if x.endswith('.xlsx')]; cover = [x for x in files if x.endswith('.docx')]
            if len(reg) != 2 or len(cover) != 1 or len(files) != 3: bad.append(f"{f['path']}: ملفات {files}"); continue
            n += 3
            for g in ('أ', 'ج'):
                one = [x for x in reg if x.endswith(f'صنف {g}.xlsx')]
                if len(one) != 1: bad.append(f"{f['path']}: سجل صنف {g}: {reg}"); continue
                check(rows(f"{root}/{f['path']}/{one[0]}"), [d for d in f['docs'] if d['grade'] == g], f"{f['path']}/{one[0]}")
                want = {f'كتب مصورة {k} صنف {g}' for k in ('صادرة', 'واردة')}
                if not want <= set(dirs): bad.append(f"{f['path']}: مجلدات صنف {g}: {dirs}")
            if len(dirs) != 4: bad.append(f"{f['path']}: مجلدات زائدة: {dirs}")
            rr = rows(f"{root}/{f['path']}/{reg[0]}")
            head = ' '.join(c for r in rr for c in r)
            for txt in [ws for ws in [norm(f['name'])]]:
                import zipfile
                z = zipfile.ZipFile(f"{root}/{f['path']}/{reg[0]}")
                allx = norm(' '.join(re.sub(r'<[^>]+>', ' ', z.read(m).decode('utf8', 'ignore')) for m in z.namelist() if m.endswith('.xml')))
                if txt not in allx and txt not in head: bad.append(f"{f['path']}/{reg[0]}: بلا اسم الإضبارة")
                if str(y) not in allx: bad.append(f"{f['path']}/{reg[0]}: بلا سنة {y}")
            w = words(f"{root}/{f['path']}/{cover[0]}")
            for what, x in (('اسم الإضبارة', norm(f['name'])), ('القسم', s), ('اسم الوحدة', T['own'])):
                if x not in w: bad.append(f"واجهة {f['path']}: بلا {what}: {w[:300]}")
            if not all(q in digits(w) for q in digits(f['number'])): bad.append(f"واجهة {f['path']}: بلا رقمها: {w[:300]}")
            # أعداد الواجهة: المجموع ثم صنف أ ثم ج
            flat = re.sub(r'ـ', '', w)
            total = re.search(r'عدد الوثائق\s*:\s*\(?\s*(\d+)', flat)
            if len(f['docs']) and (not total or int(total[1]) != len(f['docs'])): bad.append(f"واجهة {f['path']}: العدد {total and total[1]} والصحيح {len(f['docs'])}: {flat[-260:]}")
            for g in ('أ', 'ج'):
                c = sum(d['grade'] == g for d in f['docs']); m = re.search(r'صنف \( ?%s ?\)\s*:\s*\(?\s*(\d+)?' % g, flat)
                if not m or int(m[1] or 0) != c: bad.append(f"واجهة {f['path']}: صنف {g}: {m and m[1]} والصحيح {c}")
            for g in dirs:
                if not re.search('صادر|وارد', g): bad.append(f"{f['path']}: مجلد غريب {g}")
            known = {q for d in f['docs'] for q in d['pages']}
            for d in f['docs']:
                word = 'صادر' if d['kind'] == 'outgoing' else 'وارد'
                if len(d['pages']) != len(d['images']): bad.append(f"{d['subject']}: {len(d['pages'])} صورة والصحيح {len(d['images'])}")
                # الأصل باسم رقم الكتاب؛ ومع المرفقات مجلد باسم رقمه فيه الأصل أولاً ثم المرفقات بالتسلسل
                tail = [q.split('/')[4:] for q in d['pages']]
                if not all(q.split('/')[3] == f"كتب مصورة {word}ة صنف {d['grade']}" for q in d['pages']): bad.append(f"{d['subject']}: مجلد الصنف أو النوع: {d['pages']}")
                num = digits(d['number'])
                if len(tail) == 1:
                    if len(tail[0]) != 1 or digits(tail[0][0].rsplit('.', 1)[0]) != num: bad.append(f"اسم صورة الكتاب: {d['pages']}")
                elif not all(len(x) == 2 and digits(x[0]) == num for x in tail) or digits(tail[0][1].rsplit('.', 1)[0]) != num or len({x[1] for x in tail}) != len(tail): bad.append(f"مجلد الكتاب ومرفقاته: {d['pages']}")
                if len(tail) == 3 and shown < 2: shown += 1; print('مثال كتاب بمرفقين:', d['pages'])
                for q, b in zip(d['pages'], d['images']):
                    if not q.startswith(f['path'] + '/') or word not in q.split('/')[3]: bad.append(f"صورة في غير مكانها: {q}")
                    elif not os.path.exists(f'{root}/{q}') or open(f'{root}/{q}', 'rb').read() != base64.b64decode(b): bad.append(f"صورة ناقصة أو مختلفة: {q}")
                    n += 1
print(f'فُحص {n} ملف في {len(T["folders"])} إضبارة: {len(bad)} مشكلة')
for b in bad[:60]: print('❌', b)
# صور للمراجعة بالعين
shots = 'build/test_out/archive_forms'; os.makedirs(shots, exist_ok=True)
f0 = next(f for f in T['folders'] if f['year'] == years[0] and f['docs']); f1 = next(f for f in T['folders'] if f['year'] == years[-1] and f['docs'])
pick = []
for i, f in enumerate((f0, f1)):
    pick += [(f'{i}_{k}', x) for k, x in enumerate(sorted(glob.glob(f"{glob.escape(root)}/{f['path']}/*.*")) + sorted(glob.glob(f"{glob.escape(root)}/{f['year']}/{f['section']}/*.*")))]
for name, x in pick:
    subprocess.run(['soffice', '--headless', '--convert-to', 'pdf', '--outdir', '/tmp/af', x], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=120)
    pdf = '/tmp/af/' + os.path.splitext(os.path.basename(x))[0] + '.pdf'
    if os.path.exists(pdf): subprocess.run(['pdftoppm', '-png', '-r', '60', '-f', '1', '-l', '1', pdf, f'{shots}/{name}'])
    else: print('لم يُفتح ببرنامج ثان:', x); bad.append(x)
subprocess.run(['rm', '-rf', base])
sys.exit(1 if bad else 0)
