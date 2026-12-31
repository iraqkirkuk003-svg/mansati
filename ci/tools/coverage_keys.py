"""جرد الأوامر: كل مفتاح (Key) لزر أو خانة بالبرنامج، وهل ضغطه أي اختبار. التشغيل: python3 ci/tools/coverage_keys.py [-v]"""
import re, glob, sys, collections
tests = '\n'.join(open(f, encoding='utf-8').read() for f in glob.glob('test/**/*.dart', recursive=True) + glob.glob('integration_test/*.dart'))
e2e = '\n'.join(open(f, encoding='utf-8').read() for f in glob.glob('integration_test/*.dart'))
rx = re.compile(r"(?:ValueKey|Key)(?:<String>)?\(\s*'([^']+)'\s*\)|\b\w*[kK]ey:\s*'([a-z_0-9$]+)'")
def seen(k, text):
    stem = re.split(r'\$', k)[0]
    return (k in text) if stem == k else (len(stem) > 2 and stem in text)
# --pressed <مجلد>: ما ضغطه الزاحف فعلاً (keys_*.txt)
if '--pressed' in sys.argv:
    d = sys.argv[sys.argv.index('--pressed') + 1]
    tests += '\n' + '\n'.join(open(f, encoding='utf-8').read() for f in glob.glob(d + '/keys_*.txt'))
tot = collections.Counter(); miss = {}
for f in sorted(glob.glob('lib/**/*.dart', recursive=True)):
    ks = {a or b for a, b in rx.findall(open(f, encoding='utf-8').read())}
    m = sorted(k for k in ks if not seen(k, tests)); w = sorted(k for k in ks if seen(k, tests) and not seen(k, e2e))
    if ks: tot['all'] += len(ks); tot['none'] += len(m); tot['widget_only'] += len(w); miss[f] = (len(ks), m, w)
print(dict(tot))
for f, (n, m, w) in miss.items():
    if m or ('-v' in sys.argv and w): print(f'{f} [{n}] بلا اختبار: {" ".join(m)}' + (f'\n    بلا جهاز: {" ".join(w)}' if '-v' in sys.argv else ''))
