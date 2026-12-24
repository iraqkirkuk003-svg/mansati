import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/scanner_inbox.dart';

/// استقبال أوراق السكنر من مجلده: الجديد بس، بعد ما يخلص كتابته، بالترتيب، وينتقل بعد الإضافة.
void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('scanner'));

  File put(String name, List<int> bytes, DateTime when) =>
      File('${dir.path}${Platform.pathSeparator}$name')
        ..writeAsBytesSync(bytes)
        ..setLastModifiedSync(when);

  test('القديم ما ينضاف إلا بطلب، والجديد يطلع بعد ما يثبت حجمه، بترتيب الحفظ', () async {
    final t = DateTime(2026, 12, 24, 10);
    put('old.jpg', [1, 2], t);
    final w = ScannerWatch(dir);
    await w.start(ignoreExisting: true);
    expect(w.oldCount, 1);
    put('scan_b.jpg', [1, 2, 3], t.add(const Duration(seconds: 2)));
    put('scan_a.tif', [1, 2, 3], t.add(const Duration(seconds: 1)));
    put('notes.txt', [1], t);
    put('~tmp.jpg', [1], t);
    expect(await w.poll(), isEmpty, reason: 'أول مرة نشوف الحجم: يمكن السكنر بعده يكتب');
    final got = await w.poll();
    expect(got.map((f) => f.path.split(Platform.pathSeparator).last), ['scan_a.tif', 'scan_b.jpg']);
    expect(await w.poll(), isEmpty, reason: 'ما تتكرر');
    // ملف بعده يكبر: ينتظر لحد ما يثبت
    final grow = put('scan_c.png', [1], t.add(const Duration(seconds: 3)));
    await w.poll();
    grow.writeAsBytesSync([1, 2, 3, 4]);
    expect(await w.poll(), isEmpty);
    expect((await w.poll()).single.path, grow.path);
    // فارغ ما ينضاف
    put('empty.jpg', [], t);
    await w.poll();
    expect(await w.poll(), isEmpty);
    w.includeOld();
    await w.poll();
    expect((await w.poll()).single.path, endsWith('old.jpg'));
  });

  test('افتراضياً الموجود بالمجلد ينسحب هم', () async {
    put('a.jpg', [1], DateTime(2026));
    final w = ScannerWatch(dir);
    await w.start();
    expect(w.oldCount, 0);
    await w.poll();
    expect((await w.poll()).single.path, endsWith('a.jpg'));
  });

  test('بعد الإضافة تنتقل لمجلد «تم نقلها لنيكسا» بدون ما تنمسح، والاسم المكرر ياخذ رقم', () async {
    final w = ScannerWatch(dir);
    await w.start();
    final a = put('1.jpg', [7, 7], DateTime(2026));
    final moved = await w.markDone([a]);
    expect(a.existsSync(), isFalse);
    expect(moved.single.path, endsWith('$scannerDoneDir${Platform.pathSeparator}1.jpg'));
    expect(moved.single.readAsBytesSync(), [7, 7]);
    final b = put('1.jpg', [8], DateTime(2026));
    expect((await w.markDone([b])).single.path, endsWith('1 (2).jpg'));
    // الي بمجلد «تم» ما يرجع يطلع
    await w.poll();
    expect(await w.poll(), isEmpty);
  });
}
