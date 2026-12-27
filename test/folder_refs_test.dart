import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_text.dart';
import 'package:nexa/core/archive/folder_refs.dart';
import 'package:nexa/core/archive/folder_refs_import.dart';
import 'package:nexa/core/tables/docx_builder.dart';
import 'package:nexa/core/tables/xlsx_builder.dart';

/// مرجع الأضابير لكل قسم: قراءة القائمة من ملف، الحفظ لكل السنين، والإضافة (الناقصة بس).
/// كل الأسماء والأرقام وهمية.
void main() {
  List<(String, String)> pairs(List<ParsedFolderRef> r) => [for (final x in r) (x.ref.name, westernDigits(x.ref.number))];

  group('قراءة القائمة من جدول', () {
    test('فهرس بعناوين (مثل فهرس نيكسا): الاسم والرقم، والتسلسل والتاريخ والعدد والمجموع ما يدخلون', () {
      final rows = [
        ['فهرس الأضابير لعام (2026)', '', '', '', ''],
        ['ت', 'اسم الاضبارة', 'رقم الاضبارة', 'تاريخ الاضبارة', 'عدد الوثائق'],
        ['١', 'التعاميم', '٤٥/٢', '2026/01/01', '12'],
        ['٢', 'الإجازات', '٤٥/٣', '2026/01/01', '4'],
        ['٣', 'الدورات', '46', '', '0'],
        ['', 'المجموع', '', '', '16'],
      ];
      final r = folderRefsFromRows(rows);
      expect(pairs(r), [('التعاميم', '45/2'), ('الإجازات', '45/3'), ('الدورات', '46')]);
      expect(r.every((x) => x.note.isEmpty), isTrue);
    });

    test('بلا عناوين: عمود التسلسل (١، ٢، ٣) مو هو الرقم، الرقم الي بي «/»، والاسم أطول كلام', () {
      final rows = [
        ['1', 'الادارة العامة', '12/1'],
        ['2', 'الذاتية', '١٢/٢'],
        ['3', 'المالية والحسابات', '12/3'],
        ['4', 'التدريب', '12/4'],
      ];
      expect(pairs(folderRefsFromRows(rows)), [('الادارة العامة', '12/1'), ('الذاتية', '12/2'), ('المالية والحسابات', '12/3'), ('التدريب', '12/4')]);
    });

    test('عمود قسم (خلايا مدموجة: القسم بأول صف بس)، ورقم مكتوب ويه الاسم، ورقم مكرر، ورقم صار تاريخ', () {
      final rows = [
        ['القسم', 'اسم الاضبارة', 'رقم الاضبارة'],
        ['قسم الإدارة', 'التعاميم', '7/1'],
        ['', 'الإجازات', '7/2'],
        ['قسم التدريب', 'الدورات ٨/١', ''],
        ['', 'الدورات مكررة', '8/1'],
        ['', 'الامتحانات', '2026-02-08'],
      ];
      final r = folderRefsFromRows(rows);
      expect([for (final x in r) x.section], ['قسم الإدارة', 'قسم الإدارة', 'قسم التدريب', 'قسم التدريب']);
      expect(pairs(r).take(3).toList(), [('التعاميم', '7/1'), ('الإجازات', '7/2'), ('الدورات', '8/1')]);
      expect(r.last.ref.name, 'الامتحانات');
      expect(r.last.ref.number, '');
      expect(r.last.note, contains('تاريخ'));
    });

    test('ملف وورد وإكسل حقيقيين (بدون إنترنت)', () async {
      final table = [
        ['ت', 'اسم الاضبارة', 'رقم الاضبارة'],
        ['١', 'الأوامر', '٣٠/١'],
        ['٢', 'البريد', '٣٠/٢'],
      ];
      final docx = buildDocx(title: 'قائمة الأضابير', table: table);
      expect(pairs(await folderRefsFromFile('قائمة.docx', docx)), [('الأوامر', '30/1'), ('البريد', '30/2')]);
      final xlsx = buildXlsx([('الأضابير', table)]);
      expect(pairs(await folderRefsFromFile('قائمة.xlsx', xlsx)), [('الأوامر', '30/1'), ('البريد', '30/2')]);
    });

    test('ملف ما بي جدول أضابير: قائمة فارغة', () async {
      final docx = buildDocx(title: 'مذكرة', paragraphs: ['كلام بس']);
      expect(await folderRefsFromFile('مذكرة.docx', docx), isEmpty);
    });
  });

  group('الحفظ والإضافة', () {
    late Directory root;
    late ArchiveStore s;
    setUp(() async {
      root = Directory.systemTemp.createTempSync('refs');
      s = await ArchiveStore.open(root);
    });

    test('المرجع ينحفظ ويرجع بعد فتح الأرشيف، ويطابق اسم القسم حتى لو اختلف الهمز', () async {
      setFolderRefs(s, 'القسم الإداري', [FolderRef('التعاميم', '٤٥/٢'), FolderRef('الإجازات', '45/3'), FolderRef('', '9'), FolderRef('بلا رقم', '')]);
      await s.save();
      final again = await ArchiveStore.open(root);
      final r = folderRefsFor(again, 'القسم الاداري');
      expect([for (final x in r) (x.name, westernDigits(x.number))], [('التعاميم', '45/2'), ('الإجازات', '45/3')], reason: 'الناقص (بلا اسم أو رقم) ما ينحفظ');
      setFolderRefs(again, 'القسم الاداري', []);
      expect(folderRefsOf(again), isEmpty);
    });

    test('زر القسم: يضيف الناقصة بس؛ الموجودة برقمها ما تتغير حتى لو اسمها مختلف، ورقم بقسم ثاني ما ينضاف', () {
      final y = s.addYear(2026);
      final adm = s.addSection(y.id, 'الإدارة');
      final trn = s.addSection(y.id, 'التدريب');
      final kept = s.addFolder(adm.id, 'تعاميم قديمة', '45/2');
      s.addFolder(trn.id, 'الدورات', '45/9');
      setFolderRefs(s, 'الادارة', [FolderRef('التعاميم', '45/2'), FolderRef('الإجازات', '45/3'), FolderRef('الأوامر', '45/4'), FolderRef('خطأ', '45/9')]);
      final res = applyFolderRefs(s, adm);
      expect([for (final f in res.added) f.name], ['الإجازات', 'الأوامر']);
      expect(res.existing, 1);
      expect(kept.name, 'تعاميم قديمة', reason: 'الموجودة ما تتغير');
      expect(res.skipped.single, contains('التدريب'));
      // مرة ثانية: ماكو شي جديد
      final again = applyFolderRefs(s, adm);
      expect(again.added, isEmpty);
      expect(again.existing, 3);
    });

    test('سنة جديدة: كل أقسام المرجع وأضابيرها تنعمل وحدها، وكل سنة لحالها', () {
      setFolderRefs(s, 'الإدارة', [FolderRef('التعاميم', '1/1'), FolderRef('الإجازات', '1/2')]);
      setFolderRefs(s, 'التدريب', [FolderRef('الدورات', '2/1')]);
      final y26 = s.addYear(2026);
      final r26 = applyFolderRefsToYear(s, y26.id);
      expect([for (final x in r26.addedSections) x.name], ['الإدارة', 'التدريب']);
      expect(r26.added.length, 3);
      final y27 = s.addYear(2027);
      s.addSection(y27.id, 'الادارة'); // القسم موجود (همز مختلف): ما يتكرر
      final r27 = applyFolderRefsToYear(s, y27.id);
      expect([for (final x in r27.addedSections) x.name], ['التدريب']);
      expect(s.sectionsOf(y27.id).length, 2);
      expect(s.foldersOfYear(y27.id).length, 3);
      expect(s.foldersOfYear(y26.id).length, 3, reason: 'السنة السابقة ما تتأثر');
    });
  });

  test('تغيير اسم القسم: مرجع أضابيره يمشي وياه، ويبقى للاسم القديم إذا قسم بسنة ثانية لساته بيه', () async {
    final s = await ArchiveStore.open(Directory.systemTemp.createTempSync('refren'));
    final a = s.addSection(s.addYear(2026).id, 'الإدارة');
    s.addSection(s.addYear(2025).id, 'الإدارة');
    setFolderRefs(s, 'الإدارة', [FolderRef('التعاميم', '45/2')]);
    await s.renameSection(a, 'الإدارة والقلم');
    expect(renameSectionRefs(s, 'الإدارة', 'الإدارة والقلم'), isTrue);
    expect(folderRefsFor(s, 'الإدارة والقلم').single.number, '45/2');
    expect(folderRefsFor(s, 'الإدارة').single.number, '45/2', reason: 'قسم 2025 لساته بالاسم القديم');
    // ما بقى أحد بالاسم القديم: ينتقل كلياً
    final b = s.sections.firstWhere((x) => x.name == 'الإدارة');
    await s.renameSection(b, 'الأفراد');
    expect(renameSectionRefs(s, 'الإدارة', 'الأفراد'), isTrue);
    expect(folderRefsFor(s, 'الإدارة'), isEmpty);
    expect(folderRefsFor(s, 'الأفراد').single.name, 'التعاميم');
    // الاسم الجديد عنده مرجع: ما ينكتب فوقه
    setFolderRefs(s, 'الأرشيف', [FolderRef('ثانية', '9')]);
    expect(renameSectionRefs(s, 'الأفراد', 'الأرشيف'), isFalse);
    expect(folderRefsFor(s, 'الأرشيف').single.name, 'ثانية');
  });
}
