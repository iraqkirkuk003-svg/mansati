import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_excel.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_text.dart';
import 'package:nexa/core/tables/docx_builder.dart';
import 'package:nexa/core/tables/table_source.dart';

/// قسم الأرشفة والترحيل: السنة والأقسام والاضبارات، الوثائق الصادرة والواردة بنفس الاضبارة،
/// التسلسل بعد الحذف، منع الخلط بين الاضبارات، التكرار، المرجع، وسجل الإكسل.
void main() {
  late Directory root;
  late File page1, page2;

  setUp(() {
    root = Directory.systemTemp.createTempSync('archive');
    page1 = File('${root.parent.path}/p1_${DateTime.now().microsecondsSinceEpoch}.jpg')..writeAsBytesSync([1, 2, 3]);
    page2 = File('${root.parent.path}/p2_${DateTime.now().microsecondsSinceEpoch}.jpg')..writeAsBytesSync([4, 5]);
  });

  test('العدد من اليمين: «٤٥/٢» يبقى بترتيب الورقة، ورقم الوثيقة بعد الشرطات', () {
    final r = splitIssueNumber('العدد/ ٤٥/٢/ -------/٨١٢');
    expect(r.fileRef, '٤٥/٢');
    expect(r.docNumber, '٨١٢');
    expect(rtlNumber('٤٥/٢'), '٤٥\u200F/\u200F٢');
    expect(plainNumber(rtlNumber('٤٥/٢')), '٤٥/٢');
    expect(numberKey('٤٥ / ٢'), numberKey('45/2'));
  });

  test('التاريخ الموحد من أي شكل', () {
    expect(normalizeDate('٢٠٢٦/١٢/٢٢'), '2026/12/22');
    expect(normalizeDate('22/12/2026'), '2026/12/22');
    expect(normalizeDate('2026-1-5'), '2026/01/05');
    expect(normalizeDate('٢٢/١٣/٢٠٢٦'), '', reason: 'شهر غلط: ما يخمن');
    expect(normalizeDate('١٢/٢٢'), '');
  });

  test('الهيكل: السنة ← القسم ← الاضبارة، ورقم الاضبارة ما يتكرر بنفس السنة', () async {
    final s = await ArchiveStore.open(root);
    final y = s.addYear(2026);
    final sec = s.addSection(y.id, 'الادارة');
    final f = s.addFolder(sec.id, 'تعاميم', '٤٥/٢');
    expect(() => s.addFolder(sec.id, 'غيرها', '45/2'), throwsStateError, reason: 'نفس الرقم بأرقام إنجليزية');
    expect(() => s.addSection(y.id, 'الادارة'), throwsStateError);
    // سنة ثانية مستقلة: نفس الرقم مسموح
    final y2 = s.addYear(2027);
    final f2 = s.addFolder(s.addSection(y2.id, 'الادارة').id, 'تعاميم', '٤٥/٢');
    expect(s.folderByNumber(y.id, '45/2'), f);
    expect(s.folderByNumber(y2.id, '٤٥/٢'), f2);
    expect(s.folderByNumber(y.id, '٤٥/٧'), isNull, reason: 'بالرقم بالضبط مو بالتشابه');
    expect(s.folderPath(f), '2026${Platform.pathSeparator}الادارة${Platform.pathSeparator}تعاميم - ٤٥-٢');
    await s.save();
    final again = await ArchiveStore.open(root);
    expect(again.folders.length, 2);
    expect(again.describe(again.folders.first), contains('2026'));
  });

  test('الوثائق: صادرة وواردة بنفس الاضبارة، الصادرة تاخذ اسم الوحدة من المرجع، والاعتماد صريح', () async {
    final s = await ArchiveStore.open(root);
    s.ownUnit = 'وحدة الاختبار الأولى';
    final f = s.addFolder(s.addSection(s.addYear(2026).id, 'الادارة').id, 'تعاميم', '٤٥/٢');
    final out = await s.addDoc(f, DocKind.outgoing, [page1, page2], number: '٨١٢', date: '2026/12/22', subject: 'تعميم اداري');
    expect(out.unit, 'وحدة الاختبار الأولى');
    expect(out.pages.length, 2);
    expect(File('${root.path}/${out.pages.first}').existsSync(), isTrue);
    expect(out.pages.first, contains('الصفحة الأولى'));
    expect(out.pages[1], contains('مرفق 1'));
    expect(page1.existsSync(), isTrue, reason: 'الأصل ما يتغير');
    final inc = await s.addDoc(f, DocKind.incoming, [page1], number: '٥٣٠', subject: 'طلب', unit: 'دائرة الخدمات', doubts: {'date'});
    expect(s.seqOf(out), 0, reason: 'ما معتمدة بعد');
    expect(() => s.approve(inc), throwsStateError, reason: 'التاريخ ناقص');
    await s.updateDoc(inc, date: '2026/12/20');
    s.approve(out);
    s.approve(inc);
    expect(s.seqOf(out), 1);
    expect(s.seqOf(inc), 2);
  });

  test('التسلسل يتعاد بعد الحذف، وسلة المحذوفات 30 يوم مع الاسترجاع', () async {
    final s = await ArchiveStore.open(root);
    final f = s.addFolder(s.addSection(s.addYear(2026).id, 'الادارة').id, 'تعاميم', '٤٥/٢');
    final list = <ArchiveDoc>[];
    for (var i = 1; i <= 4; i++) {
      final d = await s.addDoc(f, DocKind.outgoing, [page1], number: '$i', date: '2026/12/0$i', subject: 'موضوع $i', unit: 'و');
      s.approve(d);
      list.add(d);
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    s.trash(list[1]);
    expect([for (final d in s.approvedOf(f)) s.seqOf(d)], [1, 2, 3]);
    expect(s.seqOf(list[2]), 2);
    expect(await s.purge(now: DateTime.now().add(const Duration(days: 29))), 0);
    s.restore(list[1]);
    expect(s.seqOf(list[1]), 4, reason: 'ترجع بآخر التسلسل');
    s.trash(list[0]);
    final folder = Directory('${root.path}/${s.docPath(list[0])}');
    expect(folder.existsSync(), isTrue);
    expect(await s.purge(now: DateTime.now().add(const Duration(days: 31))), 1);
    expect(folder.existsSync(), isFalse);
    expect(s.docs.length, 3);
  });

  test('تغيير رقم الوثيقة أو اضبارتها ينقل مجلدها معها، والسجل يحفظ التغيير', () async {
    final s = await ArchiveStore.open(root);
    final sec = s.addSection(s.addYear(2026).id, 'الادارة');
    final a = s.addFolder(sec.id, 'تعاميم', '٤٥/٢'), b = s.addFolder(sec.id, 'تنقلات', '٤٥/٧');
    final d = await s.addDoc(a, DocKind.incoming, [page1], number: '١');
    await s.updateDoc(d, number: '١٥', folder: b);
    expect(s.docPath(d), contains('تنقلات'));
    expect(File('${root.path}/${d.pages.first}').existsSync(), isTrue);
    expect(s.log.last.details, contains('الاضبارة'));
  });

  test('التكرار: نفس الرقم والنوع بنفس السنة تنبيه، وسنة ثانية مو تكرار', () async {
    final s = await ArchiveStore.open(root);
    final f = s.addFolder(s.addSection(s.addYear(2026).id, 'الادارة').id, 'تعاميم', '٤٥/٢');
    final f27 = s.addFolder(s.addSection(s.addYear(2027).id, 'الادارة').id, 'تعاميم', '٤٥/٢');
    final a = await s.addDoc(f, DocKind.outgoing, [page1], number: '٨١٢', date: '2026/12/22', subject: 'تعاميم');
    final b = await s.addDoc(f, DocKind.outgoing, [page1], number: '812', date: '2026/12/22', subject: 'تعاميم');
    final c = await s.addDoc(f, DocKind.incoming, [page1], number: '٨١٢');
    final d = await s.addDoc(f27, DocKind.outgoing, [page1], number: '٨١٢', date: '2026/12/22');
    expect(s.duplicatesOf(b).map((h) => h.doc), contains(a));
    expect(s.duplicatesOf(b).first.reason, contains('نفس الرقم والتاريخ'));
    expect(s.duplicatesOf(c).first.reason, contains('النوع مختلف'));
    expect(s.duplicatesOf(d), isEmpty);
  });

  test('المرجع: رمز أو اختصار يطابق الاسم الرسمي، والاسم الناقص يطلع اقتراح مو تطابق', () async {
    final s = await ArchiveStore.open(root);
    s.addUnit('دائرة الخدمات العامة فرع الصيانة', ['د خ ع', 'دائرة الخدمات']);
    s.addUnit('وحدة الاختبار الأولى', ['و أ ١']);
    expect(s.matchUnit('دائرة الخدمات').exact?.name, startsWith('دائرة الخدمات العامة'));
    expect(s.matchUnit('و أ ١').exact?.name, 'وحدة الاختبار الأولى');
    final part = s.matchUnit('دائرة الخدمات العامة');
    expect(part.exact, isNull);
    expect(part.suggestions.first.name, startsWith('دائرة الخدمات العامة'));
  });

  test('سجل الإكسل: النموذج يتعرف على أعمدته، الصفوف بالتسلسل، والعدد من اليمين، والحذف يعيد الترتيب', () async {
    final s = await ArchiveStore.open(root);
    final f = s.addFolder(s.addSection(s.addYear(2026).id, 'الادارة').id, 'تعاميم', '٤٥/٢');
    final tpl = defaultTemplate();
    final m = detectTemplate('t.xlsx', tpl)!;
    expect(m.cols['seq'], 0);
    expect(m.cols['unit'], 1);
    expect(m.cols['number'], 2);
    expect(m.cols['date'], 3);
    expect(m.cols['subject'], 4);
    expect(m.cols['kind'], 5);
    await attachTemplate(s, f, 'نموذج.xlsx', tpl, m);
    final docs = <ArchiveDoc>[];
    for (final (n, k) in [('٨١٢', DocKind.outgoing), ('٥٣٠/٤٥/٢', DocKind.incoming), ('٣٠٠', DocKind.outgoing)]) {
      final d = await s.addDoc(f, k, [page1], number: n, date: '2026/12/22', subject: 'موضوع $n كامل بدون تلخيص', unit: 'الوحدة');
      s.approve(d);
      docs.add(d);
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    var rows = loadTableFile('r.xlsx', (await writeRegister(s, f)).readAsBytesSync()).sheets.first.rows;
    expect(rows.length, 4);
    expect(rows[1].first, anyOf('1', '١'));
    expect(rows[2][5], 'واردة');
    expect(plainNumber(rows[2][2]), anyOf('٥٣٠/٤٥/٢', '530/45/2'));
    expect(rows[2][2], contains('\u200F'), reason: 'من اليمين لليسار مثل الورقة');
    expect(rows[3][4], 'موضوع ٣٠٠ كامل بدون تلخيص');
    s.trash(docs[1]);
    rows = loadTableFile('r.xlsx', (await writeRegister(s, f)).readAsBytesSync()).sheets.first.rows;
    expect(rows.length, 3, reason: 'الصف المحذوف ما يبقى');
    expect(rows[2].first, anyOf('2', '٢'));
    expect(plainNumber(rows[2][2]), anyOf('٣٠٠', '300'));
  });

  test('نموذج وورد: الجدول يتوسع بصف لكل وثيقة بنفس التنسيق، والسجل ينحفظ وورد', () async {
    final s = await ArchiveStore.open(root);
    final f = s.addFolder(s.addSection(s.addYear(2026).id, 'الادارة').id, 'تعاميم', '٤٥/٢');
    final tpl = buildDocx(table: [
      ['ت', 'الجهة', 'رقم الكتاب', 'التاريخ', 'الموضوع'],
    ]);
    final m = detectTemplate('t.docx', tpl)!;
    expect(m.cols['seq'], 0);
    expect(m.cols['unit'], 1);
    expect(m.cols['number'], 2);
    expect(m.cols['date'], 3);
    expect(m.cols['subject'], 4);
    await attachTemplate(s, f, 'نموذج.docx', tpl, m);
    for (final n in ['١', '٢', '٣']) {
      s.approve(await s.addDoc(f, DocKind.incoming, [page1], number: n, date: '2026/12/22', subject: 'موضوع $n', unit: 'جهة $n'));
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    final out = await writeRegister(s, f);
    expect(out.path, endsWith('.docx'));
    final rows = loadTableFile('r.docx', out.readAsBytesSync()).sheets.first.rows;
    expect(rows.length, 4);
    expect(rows[3][4], 'موضوع ٣');
    expect(rows[1][1], 'جهة ١');
  });
}
