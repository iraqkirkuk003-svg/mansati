"""نفس تجربة البودرة على Gemini (ونموذج Groq الحالي للمقارنة). المفاتيح من secrets فقط."""
import base64, json, os, sys, time, urllib.request

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from score import HERE, PROMPT, report  # noqa

IMAGES = ('payroll_clean.png', 'payroll_photo.jpg')

def post(url, body, headers):
    req = urllib.request.Request(url, data=json.dumps(body).encode(), headers={'Content-Type': 'application/json', 'User-Agent': 'nexa-eval/1.0', **headers})
    with urllib.request.urlopen(req, timeout=300) as r:
        return json.loads(r.read())

def b64(img):
    return base64.b64encode(open(os.path.join(HERE, img), 'rb').read()).decode()

def mime(img):
    return 'image/png' if img.endswith('.png') else 'image/jpeg'

def gemini(key):
    lst = json.loads(urllib.request.urlopen(f'https://generativelanguage.googleapis.com/v1beta/models?pageSize=200&key={key}', timeout=60).read())
    names = [m['name'].split('/')[-1] for m in lst.get('models', []) if 'generateContent' in m.get('supportedGenerationMethods', [])]
    print('نماذج Gemini المتاحة:', ', '.join(names))
    def pick(word):
        c = [n for n in names if word in n and 'gemini' in n and not any(x in n for x in ('tts', 'image', 'live', 'embedding', 'audio', 'lite'))]
        c.sort(key=lambda n: ('preview' in n or 'exp' in n, [-int(x) if x.isdigit() else 0 for x in n.replace('-', '.').split('.')]))
        return c[0] if c else None
    variants = [('gemini-3.8-flash', 'low'), ('gemini-3.8-flash', None), ('gemini-flash-latest', 'low')]
    for m, level in variants:
        if m not in names:
            print(f'## {m}: مو متاح')
            continue
        print(f'## Gemini {m} تفكير={level}')
        for img in IMAGES:
            attempt, fails = 0, 0
            while attempt < 2 and fails < 5:
                attempt += 1
                t = time.time()
                cfg = {'temperature': 0}
                if level:
                    cfg['thinkingConfig'] = {'thinkingLevel': level}
                try:
                    r = post(f'https://generativelanguage.googleapis.com/v1beta/models/{m}:generateContent',
                             {'contents': [{'parts': [{'text': PROMPT}, {'inline_data': {'mime_type': mime(img), 'data': b64(img)}}]}],
                              'generationConfig': cfg},
                             {'x-goog-api-key': key})
                    text = ''.join(p.get('text', '') for p in r['candidates'][0]['content']['parts'])
                except urllib.error.HTTPError as e:
                    print(f'### {img}: خطأ {e.code}: {e.read()[:300]!r}')
                    if e.code in (429, 500, 503):
                        fails += 1
                        attempt -= 1
                        time.sleep(30)
                        continue
                    break
                report(f'{img} (مرة {attempt})', time.time() - t, text)
            time.sleep(5)

def groq(key):
    for m in ('qwen/qwen3.8-27b', 'qwen/qwen3.6-27b'):
        print(f'## Groq {m}')
        ok = False
        for img in IMAGES:
            t = time.time()
            try:
                r = post('https://api.groq.com/openai/v1/chat/completions',
                         {'model': m, 'temperature': 0, 'messages': [{'role': 'user', 'content': [
                             {'type': 'text', 'text': PROMPT},
                             {'type': 'image_url', 'image_url': {'url': f'data:{mime(img)};base64,{b64(img)}'}}]}]},
                         {'Authorization': f'Bearer {key}'})
                ok = True
            except urllib.error.HTTPError as e:
                print(f'### {img}: خطأ {e.code}: {e.read()[:300]!r}')
                continue
            report(img, time.time() - t, r['choices'][0]['message']['content'])
        if ok:
            break

if __name__ == '__main__':
    if os.environ.get('GEMINI_API_KEY'):
        gemini(os.environ['GEMINI_API_KEY'])
    else:
        print('ماكو GEMINI_API_KEY')
    if False and os.environ.get('GROQ_API_KEY'):
        groq(os.environ['GROQ_API_KEY'])
    else:
        print('ماكو GROQ_API_KEY (المقارنة ويا Groq من تجربة اللابتوب)')
