import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_cover.dart';
import 'package:nexa/core/archive/archive_excel.dart';
import 'package:nexa/core/archive/archive_index.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_text.dart';
import 'package:nexa/core/archive/template_transfer.dart';
import 'package:nexa/core/tables/table_source.dart';
import 'package:nexa/core/tables/xlsx_builder.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:nexa/features/archive/folder_screen.dart';
import 'package:nexa/features/archive/reference_screen.dart';
import 'package:nexa/features/archive/template_specs.dart';
import 'package:nexa/features/common/pick_files.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/archive_ui.dart';
import 'helpers/crawl.dart' show NoPicker;
import 'screens_test.dart' show loadFonts;

/// نقل محتوى كل نموذج مرجعي إلى نموذج جديد (طلب عباس 1 يناير 2027): من الشاشة، ثم قراءة الملفات المكتوبة. بيانات وهمية.
Uint8List docx(List<String> paras, [List<List<String>> table = const []]) {
  String p(String t) => '<w:p><w:r><w:t xml:space="preserve">$t</w:t></w:r></w:p>';
  final body = StringBuffer(paras.map(p).join());
  if (table.isNotEmpty) {
    body.write('<w:tbl><w:tblPr/><w:tblGrid>${table.first.map((_) => '<w:gridCol w:w="1200"/>').join()}</w:tblGrid>');
    for (final r in table) {
      body.write('<w:tr>${r.map((c) => '<w:tc><w:tcPr><w:tcW w:w="1200" w:type="dxa"/></w:tcPr>${p(c)}</w:tc>').join()}</w:tr>');
    }
    body.write('</w:tbl><w:p/>');
  }
  final a = Archive();
  void add(String n, String c) => a.add(ArchiveFile.bytes(n, utf8.encode('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>$c')));
  add('[Content_Types].xml',
      '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/></Types>');
  add('_rels/.rels',
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>');
  add('word/document.xml', '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>$body<w:sectPr/></w:body></w:document>');
  return Uint8List.fromList(ZipEncoder().encodeBytes(a));
}

String clean(String t) => westernDigits(t.replaceAll(RegExp('[\u200e\u200f\u202a-\u202e\u2066-\u2069]'), '')).replaceAll(RegExp(r'\s+'), ' ').trim();
List<List<String>> table(File f) => [for (final r in loadTableFile(f.path.split(sep).last, f.readAsBytesSync()).sheets.first.rows) [for (final v in r) clean(v)]];
List<String> texts(File f) => [for (final l in templateLines('x.docx', f.readAsBytesSync())) clean(l.text)];

void main() {
  late ArchiveCtx c;
  ArchiveStore st() => c.store;
  setUpAll(loadFonts);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    NoPicker.pickDir = null;
    FilePickerPlatform.instance = NoPicker();
  });
  tearDown(() {
    debugPickFiles = null;
    screenIndic = false;
    ArchiveCtx.close();
  });

  Future<void> start(WidgetTester t, [Size sz = const Size(412, 1500)]) async {
    size(t, sz);
    c = (await t.runAsync(openCorner))!;
    await t.pumpWidget(app(ReferenceScreen(ctx: c, part: RefPart.templates)));
    await t.pump(const Duration(milliseconds: 400));
  }

  File give(String name, Uint8List b) {
    final f = File('${docs.path}$sep$name')..writeAsBytesSync(b);
    debugPickFiles = (_) async => [f.path];
    return f;
  }

  Future<void> choose(WidgetTester t, String field, String to) async {
    await tap(t, 'archive_map_$field');
    await tapF(t, find.text(to).hitTestable(), '$field ← $to');
  }

  List<File> filesIn(String dir) => Directory('${st().root.path}$sep$dir').listSync(recursive: true).whereType<File>().toList();
  File registerOf(String n) => filesIn(st().folderPath(byNum(c, n))).firstWhere((f) => f.path.split(sep).last.startsWith('اضبارة '));
  File inSection(String start) => Directory('${st().root.path}${sep}2027$sepالإدارة').listSync().whereType<File>().firstWhere((f) => f.path.split(sep).last.startsWith(start));

  test('الكتابة في السطر: مكان كل قيمة، وما بعدها يبقى', () {
    String w(String line, List<(String, String)> v) => composeLine(line, v);
    expect(w('اسم الاضبارة: ........ لسنة 2020', [('h.folderName', 'خطة 2025'), ('h.year', '٢٠٢٧')]), 'اسم الاضبارة: خطة 2025 لسنة ٢٠٢٧');
    expect(w('اسم الاضبارة: قديم لسنة 2020', [('h.folderName', 'خطة 2025'), ('h.year', '٢٠٢٧')]), 'اسم الاضبارة: خطة 2025 لسنة ٢٠٢٧');
    expect(w('الاسم: ...... الرقم: ......', [('h.folderName', 'س'), ('h.folderNumber', '١/٢')]), 'الاسم: س الرقم: ١/٢');
    expect(w('فهرس الأضابير للصنف (ج ) لعام (2019)', [('h.grade', 'أ'), ('h.year', '2027')]), 'فهرس الأضابير للصنف (أ) لعام (2027)');
    expect(w('الوحدة :', [('h.ownUnit', 'الفوج'), ('h.section', 'الإدارة')]), 'الوحدة : الفوج - الإدارة');
    expect(w('العنوان', [('h.section', 'الإدارة')]), 'العنوان الإدارة');
    expect(w('ساعة العمل: قديم', [('h.section', 'الإدارة')]), 'ساعة العمل: الإدارة');
  });

  testWidgets('سجل الترحيل: نموذج بعناوين مختلفة، وكل حقل إلى عموده أو سطره، ومعلومتان في عمود، ثم تعديل النقل', (t) async {
    await start(t);
    final before = table(registerOf('1/2/1')), count = st().docs.length;
    give('نموذج الدائرة الجديد.xlsx',
        buildXlsx([
          ('سجل', [
            ['الوحدة : '],
            ['سجل الوثائق لسنة 2020'],
            ['الصنف: (  )'],
            ['اسم الاضبارة: ........'],
            ['م', 'جهة الإصدار', 'العدد والتاريخ', 'الخلاصة', 'درجة السرية', 'الملف', 'الرمز السنوي', 'الجهة المالكة', 'هامش'],
          ])
        ]));
    await tap(t, 'tpl_reg_ج');
    await until(t, () => has(k('archive_map_ok')), 'شاشة النقل');
    await shot(t, 'transfer_register_start');
    expect(has(k('archive_map_left')), isTrue, reason: 'حقول في الحالي لم يعرف البرنامج مكانها: يُخبر بها');
    await choose(t, 'unit', 'عمود 2: جهة الإصدار');
    await choose(t, 'number', 'عمود 3: العدد والتاريخ');
    await choose(t, 'date', 'عمود 3: العدد والتاريخ');
    await choose(t, 'subject', 'عمود 4: الخلاصة');
    await choose(t, 'grade', 'عمود 5: درجة السرية');
    await choose(t, 'folderName', 'عمود 6: الملف');
    await choose(t, 'fileRef', 'عمود 6: الملف');
    await choose(t, 'year', 'عمود 7: الرمز السنوي');
    await choose(t, 'ownUnit', 'عمود 8: الجهة المالكة');
    await shot(t, 'transfer_register_done');
    await tap(t, 'archive_map_preview');
    await until(t, () => has(k('archive_map_preview_table')), 'المعاينة');
    await shot(t, 'transfer_register_preview');
    expect(find.descendant(of: k('archive_map_preview_table'), matching: find.textContaining('كتاب مصور عشرة')), findsOneWidget);
    await t.pump(const Duration(milliseconds: 600));
    await t.pageBack();
    await t.pump(const Duration(milliseconds: 500));
    await tap(t, 'archive_map_ok');
    await tap(t, 'tpl_scope_ج');
    await tap(t, 'tpl_reach_all');
    await until(t, () => '${gradeTemplates(st())['ج']?.file}'.contains('نموذج الدائرة الجديد'), 'النموذج');
    await settle(t, c);
    var rows = table(registerOf('1/2/1'));
    expect(rows[0].first, 'الوحدة : الفوج التجريبي (الإدارة)');
    expect(rows[1].first, 'سجل الوثائق لسنة 2027');
    expect(rows[2].first, 'الصنف: (ج)');
    expect(rows[3].first, 'اسم الاضبارة: نقل وتعيين الضباط');
    expect(rows[5].take(8), ['1', 'الفوج التجريبي', '10 - 2027/01/02', 'كتاب مصور عشرة', 'ج', 'نقل وتعيين الضباط (1/2/1)', '2027', 'الفوج التجريبي']);
    expect(rows[6].take(4), ['2', 'اللواء التجريبي', '11 - 2027/01/03', 'كتاب مكتوب']);
    expect(rows.where((r) => r.length > 3 && r[3].startsWith('كتاب')).length, 3);
    // لا وثيقة نقصت، والسجل القديم محفوظ كما كان
    expect(st().docs.length, count);
    final old = filesIn('نماذج${sep}قبل التغيير').where((f) => f.path.contains('1-2-1') || f.path.contains('١-٢-١')).toList();
    expect(old.length, 1);
    expect(table(old.single), before);
    // وثيقة جديدة بعد التغيير تنزل بنفس الربط
    await t.runAsync(() async {
      final d = await st().addDoc(byNum(c, '1/2/1'), DocKind.incoming, [page(7)], number: '99', fileRef: '1/2/1', date: '2027/2/2', subject: 'بعد التغيير', unit: 'لواء آخر');
      st().approve(d);
      await c.commit(registers: [byNum(c, '1/2/1')]);
    });
    expect(table(registerOf('1/2/1')).any((r) => r.contains('99 - 2027/2/2') && r.contains('بعد التغيير')), isTrue);

    // تعديل النقل: السنة لا تُنقل، ورقم الإضبارة إلى الهامش
    await tap(t, 'tpl_reg_ج_map');
    await until(t, () => has(k('archive_map_ok')), 'تعديل النقل');
    await choose(t, 'year', 'لا يُنقل');
    await choose(t, 'fileRef', 'عمود 9: هامش');
    await tap(t, 'archive_map_keep');
    await tap(t, 'archive_map_ok');
    await until(t, () => !gradeTemplates(st())['ج']!.cols.containsKey('year'), 'الربط الجديد');
    await settle(t, c);
    rows = table(registerOf('1/2/1'));
    expect(rows[5], ['1', 'الفوج التجريبي', '10 - 2027/01/02', 'كتاب مصور عشرة', 'ج', 'نقل وتعيين الضباط', '', 'الفوج التجريبي', '1/2/1']);
    expect(rows[1].first, 'سجل الوثائق لسنة 2027', reason: 'أعلى الورقة بقي على اختياره');
    // يبقى بعد إعادة فتح الأرشيف
    final again = (await t.runAsync(() => ArchiveStore.open(st().root)))!;
    expect(gradeTemplates(again)['ج']!.cols, gradeTemplates(st())['ج']!.cols);
    expect(gradeTemplates(again)['ج']!.lines, isNotNull);
    await close(t);
  });

  testWidgets('سجل الترحيل وورد، وسجل أرقام الكتب، والفهرس، والواجهة: نماذج بعناوين لا يعرفها البرنامج', (t) async {
    await start(t);
    give('سجل وورد.docx', docx(['الجهة: ', 'الملف رقم (    )', 'للعام 2021'], [
      ['حقل أول', 'حقل ثان', 'حقل ثالث'],
      ['', '', ''],
    ]));
    await tap(t, 'tpl_reg_ج');
    await until(t, () => has(k('archive_map_ok')), 'وورد');
    await choose(t, 'subject', 'عمود 1: حقل أول');
    await choose(t, 'number', 'عمود 3: حقل ثالث');
    await choose(t, 'h.ownUnit', 'الجهة:');
    await choose(t, 'h.folderNumber', 'الملف رقم ( )');
    await choose(t, 'h.year', 'للعام 2021');
    await tap(t, 'archive_map_ok');
    await tap(t, 'tpl_scope_ج');
    await tap(t, 'tpl_reach_all');
    await until(t, () => '${gradeTemplates(st())['ج']?.file}'.contains('سجل وورد'), 'وورد');
    await settle(t, c);
    final w = registerOf('1/2/1');
    expect(w.path, endsWith('.docx'));
    expect(texts(w).take(3), ['الجهة: الفوج التجريبي', 'الملف رقم (1/2/1)', 'للعام 2027']);
    expect(table(w).skip(1), [
      ['كتاب مصور عشرة', '', '10'],
      ['كتاب مكتوب', '', '11'],
      ['كتاب ثالث', '', '13'],
    ]);

    give('سجل الصادر الجديد.xlsx',
        buildXlsx([
          ('س', [
            ['سجل القسم: '],
            ['رمز أ', 'رمز ب', 'رمز ج', 'رمز د'],
          ])
        ]));
    await tap(t, 'tpl_book_outgoing');
    await until(t, () => has(k('archive_map_ok')), 'سجل الكتب');
    await choose(t, 'number', 'عمود 4: رمز د');
    await choose(t, 'subject', 'عمود 2: رمز ب');
    await choose(t, 'folderName', 'عمود 1: رمز أ');
    await choose(t, 'h.section', 'سجل القسم:');
    await tap(t, 'archive_map_ok');
    await until(t, () => bookTemplate(st(), DocKind.outgoing) != null, 'سجل الكتب');
    await settle(t, c);
    final b = table(inSection('سجل أرقام الكتب الصادرة'));
    expect(b[0].first, 'سجل القسم: الإدارة');
    expect(b[2], ['نقل وتعيين الضباط', 'كتاب مصور عشرة', '', '10']);
    expect(b[3], ['نقل وتعيين الضباط', 'كتاب ثالث', '', '13']);
    expect(table(inSection('سجل أرقام الكتب الواردة')).any((r) => r.contains('كتاب مكتوب')), isTrue, reason: 'الواردة على نموذجها');

    give('فهرس جديد.docx', docx(['جدول الملفات للعام 2019', 'الشعبة : '], [
      ['خانة ١', 'خانة ٢', 'خانة ٣', 'خانة ٤'],
      ['', '', '', ''],
    ]));
    await tap(t, 'tpl_idx_all');
    await until(t, () => has(k('archive_map_ok')), 'الفهرس');
    expect(t.widget<FilledButton>(k('archive_map_ok')).onPressed, isNull, reason: 'لا شيء مختار بعد');
    await choose(t, 'name', 'عمود 1: خانة ١');
    await choose(t, 'number', 'عمود 1: خانة ١');
    await choose(t, 'count', 'عمود 2: خانة ٢');
    await choose(t, 'out', 'عمود 3: خانة ٣');
    await choose(t, 'in', 'عمود 4: خانة ٤');
    await choose(t, 'h.section', 'الشعبة :');
    await tap(t, 'archive_map_preview');
    await until(t, () => has(k('archive_map_preview_table')), 'معاينة الفهرس');
    await shot(t, 'transfer_index_preview');
    await t.pump(const Duration(milliseconds: 600));
    await t.pageBack();
    await t.pump(const Duration(milliseconds: 500));
    await tap(t, 'archive_map_ok');
    await until(t, () => '${indexTemplates(st())['all']}'.contains('فهرس جديد'), 'الفهرس');
    await settle(t, c);
    final idx = inSection('فهرس أضابير');
    expect(texts(idx).take(2), ['جدول الملفات للعام 2027', 'الشعبة : الإدارة']);
    expect(table(idx).skip(1), [
      ['نقل وتعيين الضباط (1/2/1)', '3', '2', '1'],
      ['عام (1/47)', '0', '0', '0'],
    ]);

    give('واجهة جديدة.docx', docx(['الجهة : ', 'الملف (    ) لسنة 2020', 'العدد الكلي ........', 'عنوانه: قديم']));
    await tap(t, 'tpl_cover');
    await until(t, () => has(k('archive_map_ok')), 'الواجهة');
    await choose(t, 'unit', 'الجهة :');
    await choose(t, 'number', 'الملف ( ) لسنة 2020');
    await choose(t, 'year', 'الملف ( ) لسنة 2020');
    await choose(t, 'total', 'العدد الكلي ........');
    await choose(t, 'name', 'عنوانه: قديم');
    await shot(t, 'transfer_cover');
    await tap(t, 'archive_map_ok');
    await until(t, () => '${coverTemplate(st())}'.contains('واجهة جديدة'), 'الواجهة');
    await settle(t, c);
    final cover = filesIn(st().folderPath(byNum(c, '1/2/1'))).firstWhere((f) => f.path.split(sep).last.startsWith(coverPrefix));
    expect(texts(cover), ['الجهة : الفوج التجريبي', 'الملف (1/2/1) لسنة 2027', 'العدد الكلي 3', 'عنوانه: نقل وتعيين الضباط']);

    // نسخ الأربعة محفوظة، والرجوع إلى الافتراضي يعيد النماذج الأصلية
    final kept = [for (final f in filesIn('نماذج${sep}قبل التغيير')) f.path.split(sep).last];
    for (final x in ['اضبارة ', 'سجل أرقام الكتب الصادرة', 'فهرس أضابير', coverPrefix]) {
      expect(kept.any((n) => n.startsWith(x)), isTrue, reason: x);
    }
    for (final x in ['tpl_reg_ج_reset', 'tpl_book_outgoing_reset', 'tpl_idx_all_reset']) {
      await tap(t, x);
      await until(t, () => !has(k(x)), x);
      await settle(t, c);
    }
    expect(inRegister(c, byNum(c, '1/2/1'), 'كتاب مصور عشرة'), isTrue);
    expect(table(inSection('فهرس أضابير')).any((r) => r.contains('نقل وتعيين الضباط') && r.contains('1/2/1')), isTrue);
    await shot(t, 'transfer_templates_panel');
    await close(t);
  });

  testWidgets('نموذج إضبارة خاص بها ونموذج سنة واحدة: تعديل النقل والرجوع إلى نموذج الصنف من مكانهما', (t) async {
    size(t, const Size(412, 1500));
    c = (await t.runAsync(openCorner))!;
    final f = byNum(c, '1/2/1'), mine = buildXlsx([
      ('س', [
        ['ت', 'الموضوع', 'رقم الوثيقة', 'خانة'],
      ])
    ]);
    final m = detectTemplate('خاص.xlsx', mine)!;
    await t.runAsync(() async {
      await attachTemplate(st(), f, 'خاص.xlsx', mine, m);
      await attachGradeTemplateFor(st(), 'ج', 'سنة.xlsx', mine, TemplateMap(headerRow: 0, cols: {...m.cols}), reach: TemplateReach.oneYear, year: 2027);
      await c.commit(registers: st().folders);
    });
    await t.pumpWidget(app(FolderScreen(ctx: c, folder: f)));
    await tap(t, 'archive_template');
    await tap(t, 'folder_tpl_map');
    await until(t, () => has(k('archive_map_ok')), 'تعديل النقل');
    await choose(t, 'grade', 'عمود 4: خانة');
    await tap(t, 'archive_map_ok');
    await until(t, () => f.template.cols['grade'] == 3, 'الربط');
    await settle(t, c);
    expect(table(registerOf('1/2/1'))[1], ['1', 'كتاب مصور عشرة', '10', 'ج']);
    await tap(t, 'archive_template');
    await tap(t, 'folder_tpl_reset');
    await until(t, () => f.template.file.isEmpty, 'الرجوع');
    await settle(t, c);
    expect(table(registerOf('1/2/1'))[1], ['1', 'كتاب مصور عشرة', '10', ''], reason: 'نموذج السنة، وخانته بلا حقل');

    await t.pumpWidget(app(ReferenceScreen(ctx: c, part: RefPart.templates)));
    final general = gradeTemplates(st())['ج']!.toJson().toString();
    await tap(t, 'tpl_reg_ج_2027_map');
    await until(t, () => has(k('archive_map_ok')), 'نموذج السنة');
    await choose(t, 'date', 'عمود 4: خانة');
    await tap(t, 'archive_map_ok');
    await until(t, () => yearGradeTemplates(st())['2027']!['ج']!.cols['date'] == 3, 'ربط السنة');
    await settle(t, c);
    expect(table(registerOf('1/2/1'))[1], ['1', 'كتاب مصور عشرة', '10', '2027/01/02']);
    expect(gradeTemplates(st())['ج']!.toJson().toString(), general, reason: 'العام كما هو');
    await tap(t, 'tpl_reg_ج_2027_reset');
    await until(t, () => !has(k('tpl_reg_ج_2027_reset')), 'رجوع السنة');
    await settle(t, c);
    expect(registerOf('1/2/1').readAsBytesSync().length, greaterThan(8000), reason: 'النموذج الرسمي');
    expect(inRegister(c, byNum(c, '1/2/1'), 'كتاب مصور عشرة'), isTrue);
    await close(t);
  });

  testWidgets('الكمبيوتر: شاشة النقل بعرض كامل، و«إعادة الاقتراح»', (t) async {
    await start(t, const Size(1366, 768));
    give('نموذج.xlsx', File('assets/templates/register_c.xlsx').readAsBytesSync());
    await tap(t, 'tpl_reg_ب');
    await until(t, () => has(k('archive_map_ok')), 'النقل');
    await shot(t, 'transfer_wide');
    await choose(t, 'subject', 'لا يُنقل');
    expect(t.widget<DropdownButton<int>>(k('archive_map_subject')).value, -1);
    await tap(t, 'archive_map_suggest');
    expect(t.widget<DropdownButton<int>>(k('archive_map_subject')).value, greaterThan(0));
    await close(t);
  });

  testWidgets('النماذج الرسمية: القبول بلا تغيير لا يحفظ أي ربط خاص، فتبقى الملفات كما هي حرفياً', (t) async {
    await start(t);
    await t.runAsync(() async {
      final s = st();
      final reg = File('assets/templates/register_c.xlsx').readAsBytesSync(), m = detectTemplate('r.xlsx', reg)!;
      final a = await registerSpec(s, 'r.xlsx', reg, m, grade: 'ج');
      expect(registerChoice('r.xlsx', reg, m, (cols: a.cols, lines: a.lineMap, keepOld: false)).lines, isNull, reason: '${a.lineMap}');
      final idx = File('assets/templates/index.docx').readAsBytesSync(), i = (await indexSpec(s, 'all', 'i.docx', idx))!;
      expect(indexChoice(idx, (cols: i.cols, lines: i.lineMap, keepOld: false)), isNull, reason: '${i.cols} ${i.lineMap}');
      final cov = File('assets/templates/cover.docx').readAsBytesSync(), v = await coverSpec(s, 'c.docx', cov);
      expect(coverChoice('c.docx', cov, (cols: const {}, lines: v.lineMap, keepOld: false)), isNull, reason: '${v.lineMap}');
      // المعاينة هي الملف المكتوب نفسه
      final p = a.preview(a.cols, a.lineMap);
      expect(p.rows.skip(1).first.join('|'), contains('كتاب مصور عشرة'));
      expect(p.lines.map(clean), contains(contains('نقل وتعيين الضباط')));
    });
    await close(t);
  });
}
