@Timeout(Duration(minutes: 10))
library;

import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_mirror.dart';
import 'package:nexa/core/archive/archive_store.dart';

/// السرعة بأرشيف كبير بصور بحجم حقيقي (٣٠٠٠ كتاب × ٤٠ KB بـ٢٠ اضبارة): الإضافة والاعتماد، تغيير رقم،
/// فتح الصورة، الفتح، التنظيف، والنسخة داخل نيكسا (الأولى كاملة، وبعدها الزيادة بس). بيانات وهمية.
void main() {
  test('السرعة بأرشيف كبير بصور حقيقية الحجم', () async {
    final base = Directory.systemTemp.createTempSync('speed');
    final sep = Platform.pathSeparator;
    final rnd = Random(1);
    final s = await ArchiveStore.open(Directory('${base.path}${sep}root'));
    final sec = s.addSection(s.addYear(2026).id, 'الإدارة');
    final folders = [for (var i = 0; i < 20; i++) s.addFolder(sec.id, 'اضبارة $i', '45/${i + 1}')];
    final imgs = [
      for (var i = 0; i < 8; i++) File('${base.path}${sep}img$i.jpg')..writeAsBytesSync(List<int>.generate(40000, (_) => rnd.nextInt(256))),
    ];
    final times = <String, int>{};
    Future<T> timed<T>(String k, Future<T> Function() f) async {
      final sw = Stopwatch()..start();
      final r = await f();
      times[k] = sw.elapsedMilliseconds;
      return r;
    }

    await timed('إضافة واعتماد ٣٠٠٠ (أول حفظ)', () async {
      for (var n = 0; n < 3000; n++) {
        final d = await s.addDoc(folders[n % 20], n.isEven ? DocKind.outgoing : DocKind.incoming, [imgs[n % 8], if (n % 5 == 0) imgs[(n + 1) % 8]],
            number: '${n + 1}', date: '2026/12/01', subject: 'موضوع $n', unit: 'جهة');
        s.approve(d);
      }
      await s.save();
    });
    final big = folders.first;
    final mirror = ArchiveMirror(s.root, Directory('${base.path}${sep}mirror'), guard: s.exclusive);
    await timed('النسخة داخل نيكسا (أول مرة كاملة)', () => mirror.sync());
    final zipRel = '${s.folderPath(big)}${sep}كتب مصورة صادرة صنف ج.zip';
    final mirrorBefore = mirror.fileAt(zipRel).lengthSync();
    await timed('دفعة ١٠ كتب باضبارة كبيرة (اعتماد + حفظ)', () async {
      for (var i = 0; i < 10; i++) {
        final d = await s.addDoc(big, DocKind.outgoing, [imgs[i % 8]], number: '${9000 + i}', date: '2026/12/02', subject: 'دفعة', unit: 'جهة');
        s.approve(d);
      }
      await s.save();
    });
    final r = await timed('النسخة داخل نيكسا بعد الدفعة', () => mirror.sync());
    expect(r.copied, lessThan(10), reason: 'تنسخ الي تغيّر بس');
    final grew = mirror.fileAt(zipRel).lengthSync() - mirrorBefore;
    expect(grew, lessThan(10 * 40000 + 200000), reason: 'zip الاضبارة: الزيادة بس انضافت للنسخة');
    expect(mirror.fileAt(zipRel).readAsBytesSync(), File('${s.root.path}$sep$zipRel').readAsBytesSync());
    final one = s.approvedOf(big)[5];
    await timed('تغيير رقم كتاب بأرشيف كبير (حفظ)', () async {
      await s.updateDoc(one, number: '77777');
      await s.save();
    });
    final p = s.approvedOf(big)[20].pages.first;
    await timed('فتح صورة من الـ zip (أول مرة)', () => s.pageFile(p));
    await timed('فتح نفس الصورة (مرة ثانية)', () => s.pageFile(p));
    await timed('فتح الأرشيف', () => ArchiveStore.open(s.root));
    await timed('تنظيف وقت الفتح (فحص كل الـ zip)', () => s.cleanOrphans());
    // ignore: avoid_print
    print('السرعة: $times');
    final limits = {
      'دفعة ١٠ كتب باضبارة كبيرة (اعتماد + حفظ)': 2500,
      'النسخة داخل نيكسا بعد الدفعة': 3000,
      'تغيير رقم كتاب بأرشيف كبير (حفظ)': 3000,
      'فتح صورة من الـ zip (أول مرة)': 500,
      'فتح نفس الصورة (مرة ثانية)': 100,
      'فتح الأرشيف': 1500,
      'تنظيف وقت الفتح (فحص كل الـ zip)': 3000,
    };
    for (final e in limits.entries) {
      expect(times[e.key], lessThan(e.value), reason: '${e.key} بطيء: ${times[e.key]} ms');
    }
  });
}
