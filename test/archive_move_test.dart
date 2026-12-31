import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_move.dart';
import 'package:nexa/core/archive/archive_store.dart';

void main() {
  test('نقل الأرشيف لمجلد عمل بالجهاز: كل الملفات تنتقل ويا الاضابير والوثائق، والقديم ينمسح', () async {
    final base = Directory.systemTemp.createTempSync('mv');
    final from = Directory('${base.path}/داخل البرنامج/أرشيف نيكسا');
    final s = await ArchiveStore.open(from);
    final f = s.addFolder(s.addSection(s.addYear(2026).id, 'الادارة').id, 'اضبارة الاختبار', '١/٢/١');
    final p = File('${base.path}/p.jpg')..writeAsBytesSync(List.filled(5000, 7));
    final d = await s.addDoc(f, DocKind.outgoing, [p], number: '٩', date: '2026/12/01', subject: 'م', unit: 'و');
    s.approve(d);
    await s.save();
    final to = Directory('${base.path}/Documents/${safeFolderName('شغلي: الأرشيف*')}');
    expect(to.path, endsWith('شغلي الأرشيف'));
    final n = await moveArchiveTree(from, to);
    expect(n, greaterThan(1));
    expect(from.existsSync(), isFalse);
    final s2 = await ArchiveStore.open(to);
    expect(s2.folders.single.name, 'اضبارة الاختبار');
    final d2 = s2.docs.single;
    expect((await s2.pageBytes(d2.pages.first))!.length, 5000);
    // المجلد الجديد لازم فارغ
    final other = Directory('${base.path}/x')..createSync();
    File('${other.path}/a.txt').writeAsStringSync('a');
    expect(() => moveArchiveTree(to, other), throwsStateError);
    expect(() => moveArchiveTree(to, Directory('${to.path}/داخل')), throwsStateError);
    expect(await s2.pageExists(d2.pages.first), isTrue, reason: 'ما تضرّر شي');
  });

  test('بعد إعادة التنصيب: يلكى الأرشيف القديم بالمستندات (الأحدث أول) بدون ما يمسح شي', () async {
    final docs = Directory.systemTemp.createTempSync('docs');
    final a = await ArchiveStore.open(Directory('${docs.path}/الأرشفة والترحيل'));
    a.addYear(2026);
    await a.save();
    File('${docs.path}/الأرشفة والترحيل/.nexa_archive/archive.json').setLastModifiedSync(DateTime(2026, 12, 1));
    final b = await ArchiveStore.open(Directory('${docs.path}/أرشيف ثاني'));
    await b.save();
    Directory('${docs.path}/مجلد عادي').createSync();
    String n(String p) => p.replaceAll('\\', '/');
    expect([for (final x in await findExistingArchives([docs, Directory('${docs.path}/ماكو')])) n(x)], [
      n(Directory('${docs.path}/أرشيف ثاني').absolute.path),
      n(Directory('${docs.path}/الأرشفة والترحيل').absolute.path),
    ]);
    expect(Directory('${docs.path}/الأرشفة والترحيل').existsSync(), isTrue);
    expect(await findExistingArchives([Directory('${docs.path}/الأرشفة والترحيل')]), [Directory('${docs.path}/الأرشفة والترحيل').absolute.path],
        reason: 'المجلد نفسه أرشيف');
  });
}
