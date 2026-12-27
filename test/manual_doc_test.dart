import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_excel.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_text.dart';
import 'package:nexa/core/archive/folder_refs.dart';
import 'package:nexa/core/archive/manual_doc.dart';
import 'package:nexa/core/tables/table_source.dart';

/// وثيقة بالكتابة (بدون صورة): الاضبارة برقمها (موجودة، أو من المرجع، أو جديدة باسمها وقسمها)،
/// الحفظ بدون صورة، الترحيل الفوري للنموذج، والمكررة توكف. كل الأسماء والأرقام وهمية.
void main() {
  late Directory root;
  late ArchiveStore s;
  late ArchiveYear y;
  late ArchiveFolder f45;

  setUp(() async {
    root = Directory.systemTemp.createTempSync('manual');
    s = await ArchiveStore.open(root);
    s.ownUnit = 'الفوج التجريبي الأول';
    s.addUnit('اللواء التجريبي السابع', ['ل ت٧']);
    y = s.addYear(2026);
    f45 = s.addFolder(s.addSection(y.id, 'الإدارة').id, 'التعاميم', '45/2');
    setFolderRefs(s, 'التدريب', [FolderRef('الدورات', '8/1')]);
  });

  test('رقم الاضبارة: موجودة، أو بالمرجع (اسمها وقسمها منه)، أو ماكو', () {
    final a = folderTargetFor(s, y.id, '٤٥/٢');
    expect(a.folder, f45);
    final b = folderTargetFor(s, y.id, '8/1');
    expect(b.folder, isNull);
    expect((b.refSection, b.refName), ('التدريب', 'الدورات'));
    final c = folderTargetFor(s, y.id, '99/9');
    expect((c.folder, c.refSection), (null, null));
    expect(folderTargetFor(s, y.id, '').folder, isNull);
  });

  test('واردة كاملة: تنحفظ بدون صورة، بتاريخ موحد ووحدة من المرجع، وتنعتمد وتترحّل للنموذج', () async {
    final r = await addManualDoc(s, f45, DocKind.incoming, number: '1234', date: '27/12/2026', subject: 'طلب إجازة تجريبي', unit: 'ل ت٧', inRef: '٥٥');
    expect(r.approved, isTrue, reason: r.why);
    final d = r.doc;
    expect(d.pages, isEmpty, reason: 'بدون صورة');
    expect(d.date, '2026/12/27');
    expect(d.unit, 'اللواء التجريبي السابع', reason: 'الرمز يتحول لاسم الوحدة');
    expect(numberKey(d.fileRef), numberKey('45/2'));
    expect(westernDigits(d.inRef), '55');
    expect(d.status, DocStatus.approved);
    expect(s.seqOf(d), 1);

    // النموذج يتعبّى منها مثل الوثيقة المصوّرة
    final files = await writeRegisters(s, f45);
    final cells = [
      for (final f in files)
        for (final t in loadTableFile('r.xlsx', f.readAsBytesSync()).sheets)
          for (final row in t.rows) ...row,
    ].map((c) => westernDigits(plainNumber(c))).join(' | ');
    expect(cells, contains('1234'));
    expect(cells, contains('طلب إجازة تجريبي'));
    expect(cells, contains('اللواء التجريبي السابع'));

    // بعد إعادة الفتح بعدها موجودة ومعتمدة
    await s.save();
    final again = await ArchiveStore.open(root);
    final back = again.docs.single;
    expect((back.number, back.status, back.pages.isEmpty), ('1234', DocStatus.approved, true));
  });

  test('صادرة بلا وحدة: تاخذ وحدتك، وتنعتمد', () async {
    final r = await addManualDoc(s, f45, DocKind.outgoing, number: '٧٧', date: '2026/12/01', subject: 'تعميم تجريبي');
    expect(r.approved, isTrue, reason: r.why);
    expect(r.doc.unit, 'الفوج التجريبي الأول');
  });

  test('مكررة (نفس الرقم والتاريخ): تنحفظ بس توكف للمراجعة وتنذكر وين الأولى', () async {
    await addManualDoc(s, f45, DocKind.incoming, number: '500', date: '2026/12/10', subject: 'كتاب تجريبي', unit: 'اللواء التجريبي السابع');
    final r = await addManualDoc(s, f45, DocKind.incoming, number: '500', date: '2026/12/10', subject: 'كتاب تجريبي', unit: 'اللواء التجريبي السابع');
    expect(r.approved, isFalse);
    expect(r.why, contains('مكررة'));
    expect(r.why, contains('التعاميم'));
    expect(r.doc.status, DocStatus.pending);
  });

  test('تاريخ ما ينفهم: ما تنحفظ', () async {
    expect(() => addManualDoc(s, f45, DocKind.incoming, number: '1', date: 'أمس', subject: 'س', unit: 'و'), throwsStateError);
    expect(s.docs, isEmpty);
  });

  test('اضبارة مو موجودة: من المرجع تنعمل بقسمها (القسم ينعمل)، أو جديدة باسمها وقسمها؛ وبسنة ثانية لحالها', () async {
    final b = folderTargetFor(s, y.id, '8/1');
    final f = ensureFolder(s, y.id, '8/1', section: b.refSection!, name: b.refName!);
    expect((f.name, s.sectionOf(f).name), ('الدورات', 'التدريب'));
    // قسم موجود بهمز مختلف: ما يتكرر
    final g = ensureFolder(s, y.id, '99/1', section: 'الادارة', name: 'المخازن');
    expect(s.sectionOf(g).name, 'الإدارة');
    expect(s.sectionsOf(y.id).length, 2);
    expect(ensureFolder(s, y.id, '45/2', section: 'أي شي', name: 'أي شي'), f45, reason: 'الموجودة ترجع نفسها');
    expect(() => ensureFolder(s, y.id, '77/7', section: '', name: 'س'), throwsStateError);
    final r = await addManualDoc(s, g, DocKind.incoming, number: '9', date: '2026/12/27', subject: 'طلب مواد', unit: 'اللواء التجريبي السابع');
    expect(r.approved, isTrue, reason: r.why);
    expect(s.folderOf(r.doc), g);
  });
}
