"""محتوى ملف APK للهواتف: المكتبات اللازمة لكل معالج، وبلا مكتبات المحاكيات."""
import sys, zipfile, collections
z = zipfile.ZipFile(sys.argv[1]); size = collections.Counter(); libs = collections.defaultdict(set)
for i in z.infolist():
    a = i.filename.split('/')
    if a[0] == 'lib': size[a[1]] += i.compress_size; libs[a[1]].add(a[-1])
    else: size[a[0]] += i.compress_size
for k, v in size.most_common(8): print(f'{k}: {v/1048576:.1f} MB')
assert set(libs) == {'arm64-v8a', 'armeabi-v7a'}, set(libs)
for abi, l in libs.items():
    for need in ('libapp.so', 'libflutter.so', 'libpdfium.so'): assert need in l, (abi, need)
    assert any('avcodec' in x or 'ffmpeg' in x for x in l), (abi, 'ffmpeg')
    assert any('tesseract' in x for x in l), (abi, 'tesseract')
print('APK سليم')
