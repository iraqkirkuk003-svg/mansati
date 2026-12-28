import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_excel.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_text.dart';
import 'package:nexa/core/tables/table_source.dart';
import 'package:nexa/core/tables/xlsx_builder.dart';
import 'package:nexa/features/archive/folder_screen.dart' show routeAndApprove;

/// إضافة مجموعة كتب مرة وحدة (السكنر أو الإضافة الجماعية): كل كتاب ينحفظ باضبارته، والي مو لهاي
/// الاضبارة ينبّه وينتقل، والي اضبارته ما موجودة يوقف، والسليم يترحّل وحده. بيانات وهمية.
void main() {
  late Directory root;
  late ArchiveStore s;
  late ArchiveFolder f45, f46, other;
  late File page;

  setUp(() async {
    root = Directory.systemTemp.createTempSync('route');
    page = File('${root.parent.path}/rp_${DateTime.now().microsecondsSinceEpoch}.jpg')..writeAsBytesSync([1, 2, 3]);
    s = await ArchiveStore.open(root);
    final y = s.addYear(2026);
    final sec = s.addSection(y.id, 'الادارة');
    f45 = s.addFolder(sec.id, 'تعاميم', '٤٥');
    f46 = s.addFolder(sec.id, 'الإجازات', '٤٦');
    // نفس الرقم بسنة ثانية: ما ينخلط
    other = s.addFolder(s.addSection(s.addYear(2025).id, 'الادارة').id, 'قديمة', '٤٧');
    s.ownUnit = 'الفوج التجريبي الأول';
  });

  Future<ArchiveDoc> letter(String number, String fileRef, {String date = '2026/12/20', Set<String>? doubts}) =>
      s.addDoc(f45, DocKind.outgoing, [page], number: number, fileRef: fileRef, date: date, subject: 'موضوع $number', doubts: doubts);

  test('عشرة كتب على اضبارة وحدة: السليم يترحّل، الي لغير اضبارة ينتقل وينبّه، والي اضبارته ما موجودة يوقف', () async {
    final docs = <ArchiveDoc>[
      for (var i = 1; i <= 7; i++) await letter('${100 + i}', '٤٥'),
      await letter('201', '46'), // أرقام إنجليزية: نفس اضبارة ٤٦
      await letter('202', '٤٧'), // ٤٧ موجودة بس بسنة ثانية
      await letter('203', '٤٥', date: ''), // ناقص التاريخ
    ];
    final r = await routeAndApprove(s, f45, docs);
    expect(r.routed, 1);
    expect(s.folderOf(docs[7]).id, f46.id);
    expect(docs[7].status, DocStatus.approved, reason: 'انتقل لاضبارته وترحّل');
    await s.save();
    expect(await s.pageExists(docs[7].pages.first), isTrue, reason: 'الصورة انتقلت ويّاه');
    expect(docs[7].pages.first, contains('الإجازات'));

    expect(s.folderOf(docs[8]).id, f45.id, reason: 'اضبارة السنة الثانية ما تنحسب');
    expect(docs[8].doubts, contains('folder'));
    expect(docs[8].status, isNot(DocStatus.approved));
    expect(s.folderOf(docs[8]).id, isNot(other.id));

    expect(docs[9].status, isNot(DocStatus.approved), reason: 'ناقص التاريخ');
    for (var i = 0; i < 7; i++) {
      expect(docs[i].status, DocStatus.approved, reason: 'الكتاب ${docs[i].number}');
    }
    expect(r.approved, 8);
    expect(r.alerts.length, 2);
    expect(r.alerts.any((a) => a.contains('الإجازات')), isTrue);
    expect(r.touched.map((f) => f.id).toSet(), {f45.id, f46.id});

    // سجل كل اضبارة بيه كتبها بس، بالتسلسل
    final out = sectionBookRows(s, s.sectionOf(f45), DocKind.outgoing);
    expect(out.length, 1 + 8);
    expect([for (final row in out.skip(1)) westernDigits(plainNumber(row[2]))], [for (final d in docs.take(8)) westernDigits(d.number)]);
    expect(out.last[5], 'الإجازات');
  });

  test('كتاب مكرر بنفس الدفعة ما يترحّل مرتين، والمشكوك برقم اضبارته يبقى هنا للمراجعة', () async {
    final a = await letter('300', '٤٥');
    final b = await letter('300', '٤٥');
    final c = await letter('301', '٤٦', doubts: {'fileRef'});
    final r = await routeAndApprove(s, f45, [a, b, c]);
    expect(a.status, DocStatus.approved);
    expect(b.status, isNot(DocStatus.approved), reason: 'مكرر');
    expect(s.folderOf(c).id, f45.id, reason: 'رقم الاضبارة مشكوك: ما ينتقل');
    expect(c.status, isNot(DocStatus.approved));
    expect(r.approved, 1);
  });

  test('الصنف ينحسب من اضبارته الصحيحة إذا ما انقرى من الكتاب', () async {
    // اضبارة ٤٥ كتبها صنف ب، و٤٦ صنف أ
    final b = await s.addDoc(f45, DocKind.outgoing, [page], number: '2', fileRef: '٤٥', date: '2026/12/01', subject: 'قديم ب');
    b.grade = 'ب';
    s.approve(b);
    final old = await s.addDoc(f46, DocKind.outgoing, [page], number: '1', fileRef: '٤٦', date: '2026/12/01', subject: 'قديم');
    old.grade = 'أ';
    s.approve(old);
    final d = await letter('400', '٤٦');
    expect(d.grade, 'ب', reason: 'انضاف على ٤٥');
    await routeAndApprove(s, f45, [d]);
    expect(s.folderOf(d).id, f46.id);
    expect(d.grade, 'أ');
  });

  test('الوارد: نفس الرقم من جهتين مختلفتين مو تكرار (يترحّل)، ومن نفس الجهة يوقف؛ وصادر بنفس رقم وارد ما يوقف', () async {
    Future<ArchiveDoc> inc(String n, String unit, String date) =>
        s.addDoc(f45, DocKind.incoming, [page], number: n, fileRef: '٤٥', date: date, subject: 'موقف', unit: unit);
    final a = await inc('5', 'السرية م', '2026/12/01');
    final b = await inc('5', 'السرية ن', '2026/12/02');
    final c = await inc('5', 'السرية م', '2026/12/09');
    final out = await letter('5', '٤٥');
    await routeAndApprove(s, f45, [a, b, c, out]);
    expect(a.status, DocStatus.approved);
    expect(b.status, DocStatus.approved, reason: 'جهة ثانية');
    expect(c.status, isNot(DocStatus.approved), reason: 'نفس الجهة ونفس الرقم');
    expect(out.status, DocStatus.approved, reason: 'صادر، ترقيم منفصل');
    expect(s.duplicatesOf(out), isEmpty, reason: 'الصادر ترقيمه مستقل عن الوارد: ما ينبّه');
  });

  test('ملف الأرشيف تلف: يفتح من النسخة السابقة وما يضيع شي', () async {
    await letter('500', '٤٥');
    await s.save();
    await s.save(); // الحفظ الثاني يسوي النسخة السابقة (.bak)
    final db = File('${root.path}/.nexa_archive/archive.json');
    expect(db.existsSync(), isTrue);
    db.writeAsStringSync('{"years": [ مقطوع');
    final again = await ArchiveStore.open(root);
    expect(again.docs.map((d) => d.number), contains('500'));
    expect(again.folders.length, 3);
    expect(root.listSync(recursive: true).any((e) => e.path.contains('archive.json.broken_')), isTrue, reason: 'التالف ينحفظ جانب');
  });

  test('نموذج خاص لسجل أرقام الكتب: يتعلم أعمدته بأي ترتيب (اسم الاضبارة ما ينخلط ويه رقمها)، والرجوع للجاهز', () async {
    final a = await letter('600', '٤٥');
    s.approve(a);
    // نموذج المستخدم: أعمدة بترتيب ثاني، وبيه عنوان فوك الجدول
    final tpl = buildXlsx([
      ('السجل', [
        ['سجل الصادر لسنة ٢٠٢٦'],
        ['رقم الاضبارة', 'اسم الاضبارة', 'الموضوع', 'رقم الكتاب', 'تاريخ الكتاب', 'ت'],
      ])
    ]);
    final m = detectTemplate('سجلي.xlsx', tpl)!;
    expect(m.cols['folderName'], 1);
    expect(m.cols['fileRef'], 0);
    expect(m.cols['seq'], 5);
    await attachBookTemplate(s, DocKind.outgoing, 'سجلي.xlsx', tpl, m);
    final files = await writeSectionBooks(s, s.sectionOf(f45));
    final out = loadTableFile('x.xlsx', files.first.readAsBytesSync()).sheets.first.rows;
    expect(out[0][0], 'سجل الصادر لسنة ٢٠٢٦', reason: 'عنوان النموذج باقي');
    expect(out[2][1], 'تعاميم');
    expect(westernDigits(plainNumber(out[2][0])), '45');
    expect(out[2][2], 'موضوع 600');
    expect(westernDigits(plainNumber(out[2][3])), '600');
    expect(westernDigits(out[2][5]), '1');
    detachBookTemplate(s, DocKind.outgoing);
    final back = await writeSectionBooks(s, s.sectionOf(f45));
    expect(loadTableFile('x.xlsx', back.first.readAsBytesSync()).sheets.first.rows.first, sectionBookHeader);
  });
}
