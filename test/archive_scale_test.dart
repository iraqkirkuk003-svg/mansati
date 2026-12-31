import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_excel.dart';
import 'package:nexa/core/archive/archive_index.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/features/archive/folder_screen.dart' show routeAndApprove;

/// أرشيف كبير (سنوات من الشغل): آلاف الكتب بعشرات الاضابير. كل عملية تخلص بسرعة (بدون لاك)،
/// والسجلات والفهارس تنكتب صحيحة. بيانات وهمية.
void main() {
  test('٣٠٠٠ كتاب بـ٦٠ اضبارة: الحفظ والفتح والسجلات والفهرس والتكرار بسرعة وبدون غلط', () async {
    final root = Directory.systemTemp.createTempSync('scale');
    final page = File('${root.parent.path}/sc_${DateTime.now().microsecondsSinceEpoch}.jpg')..writeAsBytesSync([1, 2, 3]);
    final s = await ArchiveStore.open(root);
    await installBuiltinTemplates(s, File('assets/templates/register_c.xlsx').readAsBytesSync(), File('assets/templates/index.docx').readAsBytesSync());
    s.ownUnit = 'الفوج التجريبي الأول';
    final y = s.addYear(2026);
    final folders = <ArchiveFolder>[];
    for (var sec = 0; sec < 3; sec++) {
      final section = s.addSection(y.id, 'القسم $sec');
      for (var i = 0; i < 20; i++) {
        folders.add(s.addFolder(section.id, 'اضبارة $sec-$i', '${sec + 1}/${i + 1}'));
      }
    }
    final times = <String, int>{};
    Future<T> timed<T>(String k, Future<T> Function() f) async {
      final sw = Stopwatch()..start();
      final r = await f();
      times[k] = sw.elapsedMilliseconds;
      return r;
    }

    await timed('إضافة ٣٠٠٠', () async {
      for (var n = 0; n < 3000; n++) {
        final f = folders[n % folders.length];
        final kind = n.isEven ? DocKind.outgoing : DocKind.incoming;
        final d = await s.addDoc(f, kind, [page],
            number: '${n + 1}', fileRef: f.number, date: '2026/${1 + n % 12}/${1 + n % 28}', subject: 'موضوع $n', unit: kind == DocKind.incoming ? 'السرية ${n % 7}' : '');
        s.approve(d);
      }
      // الصور تنتقل لمجلد كتب كل اضبارة (نوع وصنف) وقت الحفظ
      await s.save();
    });
    // حفظ عادي بعد تعديل بأرشيف كبير
    s.approve(await s.addDoc(folders[3], DocKind.outgoing, [page], number: '8888', fileRef: folders[3].number, date: '2026/12/01', subject: 'م', unit: 'و'));
    await timed('حفظ', s.save);
    final again = await timed('فتح', () => ArchiveStore.open(root));
    expect(again.docs.length, 3001);
    expect(again.docs.where((d) => ArchiveStore.photoSlot(d.pages.single) != null).length, 3001, reason: 'كلها بمجلدات الكتب');
    expect(again.folders.length, 60);

    // الترحيل التلقائي لدفعة عشرة كتب بأرشيف كبير
    final batch = [
      for (var i = 0; i < 10; i++)
        await s.addDoc(folders.first, DocKind.outgoing, [page], number: '${9000 + i}', fileRef: folders.first.number, date: '2026/12/24', subject: 'دفعة $i'),
    ];
    final r = await timed('دفعة ١٠ بأرشيف كبير', () => routeAndApprove(s, folders.first, batch));
    expect(r.approved, 10);

    await timed('سجلات كل الاضابير', () async {
      for (final f in folders) {
        await writeRegisters(s, f);
      }
    });
    await timed('سجلات أرقام الكتب', () async {
      for (final sec in s.sections) {
        await writeSectionBooks(s, sec);
      }
    });
    await timed('الفهرس', () => writeIndex(s, y));
    await timed('كشف التكرار لكل الدفعة', () async {
      for (final d in batch) {
        s.duplicatesOf(d);
      }
    });
    await timed('تسلسل ٥٠ كتاب (شاشة الاضبارة)', () async {
      for (final d in s.approvedOf(folders.first).take(50)) {
        s.seqOf(d);
      }
    });

    // السجل: كل كتب الاضبارة بالتسلسل
    final rows = sectionBookRows(s, s.sectionOf(folders.first), DocKind.outgoing);
    expect(rows.length, 1 + s.docs.where((d) => d.kind == DocKind.outgoing && s.sectionOf(s.folderOf(d)).id == s.sectionOf(folders.first).id).length);
    // ignore: avoid_print
    print('أرشيف كبير: $times');
    for (final e in times.entries) {
      expect(e.value, lessThan(e.key.startsWith('إضافة') || e.key.startsWith('سجلات كل') ? (Platform.isWindows ? 240000 : 60000) : 3000), reason: '${e.key} بطيء: ${e.value} ms');
    }
  }, timeout: const Timeout(Duration(minutes: 6)));
}
