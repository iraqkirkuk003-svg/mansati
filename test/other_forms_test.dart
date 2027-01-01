import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/other/other_analyze.dart';
import 'package:nexa/core/archive/other/other_forms.dart';
import 'package:nexa/core/excel/excel_build.dart';
import 'package:nexa/core/excel/xlsx_edit.dart';
import 'package:nexa/core/excel/xlsx_more.dart';
import 'package:nexa/core/excel/xlsx_pkg.dart';
import 'package:nexa/core/excel/xlsx_styles.dart';
import 'package:nexa/core/tables/table_source.dart';
import 'package:xml/xml.dart';

/// «نماذج أخرى»: فهم أي جدول أو استمارة، وملؤها بشكلها، والتراجع والدمج. بيانات وهمية كلها.
Uint8List xlsx(List<List<String>> rows, [void Function(XSheet s, XStyles st)? f]) {
  final pkg = XlsxPkg(buildStyledXlsx([XBuildSheet('ورقة1', rows)])), s = pkg.sheet(0);
  f?.call(s, XStyles(pkg));
  s.write();
  return pkg.save();
}

const _w = 'xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"';
String p(String t, {String pr = ''}) => '<w:p><w:pPr><w:bidi/></w:pPr><w:r>$pr<w:t xml:space="preserve">$t</w:t></w:r></w:p>';
String tc(String t, {int span = 1, String? merge, bool bold = false}) =>
    '<w:tc><w:tcPr>${span > 1 ? '<w:gridSpan w:val="$span"/>' : ''}${merge == null ? '' : (merge == 'r' ? '<w:vMerge w:val="restart"/>' : '<w:vMerge/>')}</w:tcPr>${p(t, pr: bold ? '<w:rPr><w:b/></w:rPr>' : '')}</w:tc>';
String tr(List<String> c) => '<w:tr>${c.join()}</w:tr>';
String tbl(List<String> r) => '<w:tbl><w:tblPr/>${r.join()}</w:tbl>';
Uint8List docx(String body) => Uint8List.fromList(ZipEncoder().encodeBytes(Archive()
  ..add(ArchiveFile.bytes('[Content_Types].xml', utf8.encode('<?xml version="1.0" encoding="UTF-8"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="xml" ContentType="application/xml"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/></Types>')))
  ..add(ArchiveFile.bytes('word/document.xml', utf8.encode('<?xml version="1.0" encoding="UTF-8"?><w:document $_w><w:body>$body<w:sectPr/></w:body></w:document>')))));
List<String> lines(Uint8List b) => [for (final x in XmlDocument.parse(utf8.decode(ZipDecoder().decodeBytes(b).findFile('word/document.xml')!.readBytes()!)).descendants.whereType<XmlElement>().where((e) => e.localName == 'p')) paraText(x)];

Map<String, OtherType> types(OtherDraft d) => {for (final f in d.fields) f.title: f.type};
String at(OtherForm f, String title) => f.fields.firstWhere((x) => x.title == title).id;

void main() {
  late Directory dir;
  late OtherStore s;
  setUp(() async {
    dir = Directory.systemTemp.createTempSync('other');
    s = await OtherStore.open(dir);
  });
  Uint8List out(OtherForm f) => s.fileAt(f.file).readAsBytesSync();
  Uint8List sheetOf(OtherEntry e) => s.fileAt(e.file).readAsBytesSync();

  Uint8List leaves() => xlsx([
        ['سجل الإجازات الاعتيادية', '', '', '', '', '', ''],
        ['الوحدة: ................', '', '', '', 'الشهر:', '', ''],
        ['ت', 'الاسم الكامل', 'الرقم الإحصائي', 'نوع الإجازة', 'تاريخ الانفكاك', 'عدد الأيام', 'الملاحظات'],
        for (var i = 1; i <= 5; i++) ['$i', '', '', '', '', '', ''],
        ['المجموع', '', '', '', '', '=SUM(F4:F8)', ''],
        ['', '', '', '', '', '', ''],
        ['توقيع المسؤول', '', '', '', 'توقيع الآمر', '', ''],
      ], (s, st) {
        s.setMerges(['A1:G1', 'A2:C2']);
        final box = st.restyle(0, border: 'all', bold: true);
        for (var r = 2; r <= 7; r++) {
          for (var c = 0; c < 7; c++) {
            final x = s.cell(r, c) ?? XCell(XKind.empty, '');
            s.set(r, c, x..style = box);
          }
        }
        setValidation(s, 'D4:D8', const XValidation(ValidKind.list, items: ['اعتيادية', 'مرضية', 'طارئة']));
      });

  test('جدول إكسل لا يعرفه البرنامج: خاناته وأنواعها وقائمته المنسدلة، وما فوق الجدول يُملأ مرة واحدة', () {
    final d = analyzeOther('سجل_الإجازات.xlsx', leaves());
    expect((d.name, d.table, d.headerRow, d.rows, d.existing.length), ('سجل الإجازات', true, 2, 5, 0));
    expect(types(d), {
      'ت': OtherType.seq, 'الاسم الكامل': OtherType.text, 'الرقم الإحصائي': OtherType.text, 'نوع الإجازة': OtherType.choice, //
      'تاريخ الانفكاك': OtherType.date, 'عدد الأيام': OtherType.number, 'الملاحظات': OtherType.long, 'الوحدة': OtherType.text, 'الشهر': OtherType.text,
    });
    expect(d.fields.firstWhere((f) => f.title == 'نوع الإجازة').options, ['اعتيادية', 'مرضية', 'طارئة']);
    expect([for (final f in d.fields) if (f.head) f.title], ['الوحدة', 'الشهر']);
  });

  test('إملاء أكثر من صفوف النموذج: الصفوف تزيد بالشكل نفسه، والمجموع يحسبها كلها، والتواقيع تنزل، ثم النقصان يرجعها', () async {
    final (f, why) = await s.add(analyzeOther('سجل الإجازات.xlsx', leaves()));
    expect(why, '');
    final name = at(f, 'الاسم الكامل'), no = at(f, 'الرقم الإحصائي'), days = at(f, 'عدد الأيام'), kind = at(f, 'نوع الإجازة');
    f.head[at(f, 'الوحدة')] = 'الفوج التجريبي';
    for (var i = 0; i < 9; i++) {
      await s.putEntry(f, {name: 'شخص تجريبي $i', no: '00$i', days: '${i + 1}', kind: 'مرضية'});
    }
    final x = XlsxPkg(out(f)).sheet(0);
    expect(x.text(1, 0), 'الوحدة: الفوج التجريبي');
    for (var i = 0; i < 9; i++) {
      expect([for (var c = 0; c < 4; c++) x.text(3 + i, c)], ['${i + 1}', 'شخص تجريبي $i', '00$i', 'مرضية'], reason: 'صف $i، والرقم الإحصائي بأصفاره');
      expect(x.cell(3 + i, 5)!.kind, XKind.num);
      expect(x.cell(3 + i, 1)!.style, x.cell(3, 1)!.style, reason: 'الحدود والخط نفسها');
    }
    expect((x.text(12, 0), x.cell(12, 5)!.formula, x.text(12, 5)), ('المجموع', 'SUM(F4:F12)', '45'));
    expect(x.text(14, 0), 'توقيع المسؤول');
    expect(validationAt(x, 11, 3)?.items, ['اعتيادية', 'مرضية', 'طارئة'], reason: 'القائمة المنسدلة للصفوف الجديدة أيضاً');
    await s.deleteEntries(f, f.live.skip(2));
    final y = XlsxPkg(out(f)).sheet(0);
    expect((y.text(4, 1), y.text(5, 1), y.text(5, 0), y.text(8, 0), y.text(8, 5)), ('شخص تجريبي 1', '', '3', 'المجموع', '3'));
  });

  test('عناوين من صفين ومدموجة، وصف أرقام الأعمدة، وصفوف مكتوبة من قبل تصير إدخالات', () {
    final d = analyzeOther('موقف.xlsx', xlsx([
      ['الموقف اليومي للعجلات', '', '', '', '', ''],
      ['ت', 'نوع العجلة', 'العدد', '', '', 'الملاحظات'],
      ['', '', 'صالح', 'عاطل', 'المجموع', ''],
      ['1', '2', '3', '4', '5', '6'],
      ['1', 'حوضية', '4', '1', '', 'لا يوجد'],
      ['2', 'إسعاف', '2', '0', '', ''],
      ['3', '', '', '', '', ''],
    ], (s, _) {
      s.setMerges(['A1:F1', 'A2:A3', 'B2:B3', 'C2:E2', 'F2:F3']);
      for (final r in [4, 5, 6]) {
        s.set(r, 4, XCell(XKind.num, '0', formula: 'C${r + 1}+D${r + 1}'));
      }
    }));
    expect((d.table, d.headerRow, d.rows), (true, 3, 3));
    expect([for (final f in d.fields) f.title], ['ت', 'نوع العجلة', 'العدد - صالح', 'العدد - عاطل', 'الملاحظات']);
    expect(d.notes.single, contains('العدد - المجموع'), reason: 'المعادلة يحسبها إكسل');
    expect([for (final e in d.existing) e.values.join('|')], ['حوضية|4|1|لا يوجد', 'إسعاف|2|0']);
  });

  test('عمود المعادلة يُنسخ للصفوف الجديدة ويُحسب', () async {
    final (f, _) = await s.add(analyzeOther('كشف.xlsx', xlsx([
      ['ت', 'المادة', 'الكمية', 'السعر', 'المبلغ'],
      ['1', '', '', '', '=C2*D2'],
      ['', '', '', 'المجموع الكلي', '=SUM(E2:E2)'],
    ])));
    expect(f.rows, 1);
    for (var i = 1; i <= 4; i++) {
      await s.putEntry(f, {at(f, 'المادة'): 'مادة $i', at(f, 'الكمية'): '$i', at(f, 'السعر'): '١٠'});
    }
    final x = XlsxPkg(out(f)).sheet(0);
    expect([for (var r = 1; r <= 5; r++) x.text(r, 4)], ['10', '20', '30', '40', '100']);
    expect(x.cell(4, 4)!.formula, 'C5*D5');
  });

  test('جدول وورد: يتسع بنفس الشكل، والمجموع والتوقيع تحته في مكانهما', () async {
    final b = docx(p('كشف أسماء المشتركين في دورة ............ لعام 2027') +
        tbl([
          tr([tc('ت', merge: 'r', bold: true), tc('الاسم', merge: 'r'), tc('التولد', merge: 'r'), tc('التحصيل', span: 2)]),
          tr([tc('', merge: 'c'), tc('', merge: 'c'), tc('', merge: 'c'), tc('الشهادة'), tc('السنة')]),
          tr([for (var i = 0; i < 5; i++) tc('')]),
          tr([for (var i = 0; i < 5; i++) tc('')]),
          tr([tc('ملاحظة: يُرسل الكشف إلى المقر قبل نهاية الشهر', span: 5)]),
        ]) +
        p('مدير الدورة'));
    final d = analyzeOther('كشف دورة.docx', b);
    expect((d.word, d.table, d.headerRow, d.rows), (true, true, 1, 2));
    expect([for (final f in d.fields) f.title], ['ت', 'الاسم', 'التولد', 'التحصيل - الشهادة', 'التحصيل - السنة', 'كشف أسماء المشتركين في دورة']);
    final (f, _) = await s.add(d);
    f.head[f.heads.single.id] = 'الحاسوب';
    for (var i = 0; i < 6; i++) {
      await s.putEntry(f, {at(f, 'الاسم'): 'متدرب $i', at(f, 'التحصيل - السنة'): '201$i'});
    }
    final rows = docxTables(out(f)).single.rows;
    expect(rows.length, 2 + 6 + 1);
    expect(rows[7], ['6', 'متدرب 5', '', '', '2015']);
    expect(rows.last.first, startsWith('ملاحظة'));
    expect(lines(out(f)).first, 'كشف أسماء المشتركين في دورة الحاسوب لعام 2027');
    expect(lines(out(f)).last, 'مدير الدورة');
  });

  test('استمارة وورد: نقاط وخلايا فارغة وتاريخ ومربعات اختيار، وورقة مستقلة لكل إدخال باسم صاحبها', () async {
    final b = docx(p('استمارة طلب') +
        p('الاسم الثلاثي: ........................ رقم الهاتف: ..................') +
        p('تاريخ الطلب:   /   / 2027') +
        p('الجنس: □ ذكر □ أنثى') +
        p('إني الموقع أدناه ____________ أتعهد بصحة المعلومات.') +
        tbl([tr([tc('عنوان السكن'), tc(''), tc('المهنة'), tc('')]), tr([tc('الحالة الزوجية'), tc(''), tc('عدد الأطفال'), tc('')])]) +
        p('التوقيع:'));
    final d = analyzeOther('استمارة.docx', b);
    expect((d.table, d.word), (false, true));
    expect(types(d), {
      'الاسم الثلاثي': OtherType.text, 'رقم الهاتف': OtherType.text, 'تاريخ الطلب': OtherType.date, 'الجنس': OtherType.choice, 'إني الموقع أدناه': OtherType.text, //
      'عنوان السكن': OtherType.long, 'المهنة': OtherType.text, 'الحالة الزوجية': OtherType.choice, 'عدد الأطفال': OtherType.number, 'التوقيع': OtherType.text,
    });
    final (f, _) = await s.add(d);
    await s.putEntry(f, {at(f, 'الاسم الثلاثي'): 'شخص تجريبي أول', at(f, 'رقم الهاتف'): '0770', at(f, 'تاريخ الطلب'): '2027/01/05', at(f, 'الجنس'): 'أنثى', at(f, 'المهنة'): 'نجار', at(f, 'إني الموقع أدناه'): 'شخص'});
    await s.putEntry(f, {at(f, 'الاسم الثلاثي'): 'شخص تجريبي ثانٍ'});
    final e = f.live.first, l = lines(sheetOf(e));
    expect(e.file, 'نماذج أخرى/استمارة/شخص تجريبي أول — 0770.docx');
    expect(l, containsAll(['الاسم الثلاثي: شخص تجريبي أول رقم الهاتف: 0770', 'تاريخ الطلب: 2027/01/05', 'الجنس: □ ذكر ☑ أنثى', 'إني الموقع أدناه شخص أتعهد بصحة المعلومات.']));
    expect(docxTables(sheetOf(e)).single.rows.first, ['عنوان السكن', '', 'المهنة', 'نجار']);
    expect(lines(sheetOf(f.live.last)), contains('الجنس: □ ذكر □ أنثى'), reason: 'ما لم يُكتب يبقى كما في النموذج');
    // تعديل الاسم: ملفه يتبعه ولا يبقى القديم
    await s.putEntry(f, {...e.values, at(f, 'الاسم الثلاثي'): 'اسم معدّل'}, edit: e);
    expect(Directory('${dir.path}/نماذج أخرى/استمارة').listSync().map((x) => x.path.split(Platform.pathSeparator).last).toSet(), {'اسم معدّل — 0770.docx', 'شخص تجريبي ثانٍ.docx'});
    await s.deleteEntries(f, [e]);
    expect(Directory('${dir.path}/نماذج أخرى/استمارة').listSync(), hasLength(1));
  });

  test('استمارة إكسل: كل عنوان بجانبه خلية فارغة يصير خانة، والملء في خليته بتنسيقها', () async {
    final d = analyzeOther('بطاقة.xlsx', xlsx([
      ['بطاقة معلومات عجلة', '', '', ''],
      ['نوع العجلة', '', 'رقم اللوحة', ''],
      ['سنة الصنع', '', 'اللون', ''],
      ['اسم السائق:', '', 'تاريخ التسلم:', ''],
    ], (s, _) => s.setMerges(['A1:D1'])));
    expect(d.table, isFalse);
    expect([for (final f in d.fields) f.title], ['نوع العجلة', 'رقم اللوحة', 'سنة الصنع', 'اللون', 'اسم السائق', 'تاريخ التسلم']);
    final (f, _) = await s.add(d);
    await s.putEntry(f, {at(f, 'نوع العجلة'): 'حوضية', at(f, 'رقم اللوحة'): '0123', at(f, 'تاريخ التسلم'): '2027/1/1'});
    final x = XlsxPkg(sheetOf(f.live.single)).sheet(0);
    expect((x.text(1, 1), x.text(1, 3), x.text(3, 3), x.text(2, 1)), ('حوضية', '0123', '2027/1/1', ''));
  });

  test('ملف ليس فيه ما يُملأ، وملف ليس إكسل ولا وورد: رسالة واضحة', () {
    expect(() => analyzeOther('خطاب.docx', docx(p('هذا نص عادي بلا فراغات.'))), throwsA(isA<FormatException>().having((e) => e.message, 'السبب', contains('لم يجد البرنامج'))));
    expect(() => analyzeOther('صورة.png', Uint8List.fromList([1, 2, 3, 4, 5, 6])), throwsFormatException);
  });

  test('النماذج المرجعية الحقيقية للبرنامج تُفهم أيضاً', () {
    for (final f in Directory('assets/templates').listSync().whereType<File>()) {
      if (!f.path.endsWith('.xlsx') && !f.path.endsWith('.docx')) continue;
      final d = analyzeOther(f.uri.pathSegments.last, f.readAsBytesSync());
      // ignore: avoid_print
      print('${d.name}: ${d.table ? 'جدول صفوفه ${d.rows}' : 'استمارة'} ← ${[for (final x in d.fields) '${x.title} (${x.type.label}${x.head ? '، أعلى الورقة' : ''})'].join('، ')}');
      expect(d.fields.length, greaterThan(2), reason: f.path);
      if (d.name == 'cover') expect([for (final x in d.fields) x.title], containsAll(['اسم الدائرة', 'القسم', 'اسم الاضبارة', 'رقم الاضبارة', 'عدد الوثائق']), reason: 'التطويل «اســم» ليس فراغاً');
    }
  });

  test('التراجع والإعادة لأي عملية: ما غيّرته فقط يرجع، وكل شيء يبقى بعد إعادة الفتح', () async {
    final (f, _) = await s.add(analyzeOther('سجل.xlsx', leaves()));
    final name = at(f, 'الاسم الكامل');
    await s.putEntry(f, {name: 'أول'});
    await s.putEntry(f, {name: 'ثانٍ'});
    final a = f.live.first, b = f.live.last;
    await s.putEntry(f, {name: 'أول معدّل'}, edit: a);
    await s.moveEntry(f, b, 0);
    expect([for (final e in f.live) e.values[name]], ['ثانٍ', 'أول معدّل']);
    // التراجع عن التعديل لا يمس النقل الذي بعده
    await s.undo(s.steps[s.steps.length - 2]);
    expect([for (final e in f.live) e.values[name]], ['ثانٍ', 'أول']);
    await s.undo(s.steps.last);
    expect([for (final e in f.live) e.values[name]], ['ثانٍ', 'أول معدّل'], reason: 'إعادة');
    await s.change('تغيير الخانات', () => f.fields.firstWhere((x) => x.id == name).title = 'اسم المجاز');
    await s.undo(s.steps.last);
    expect(f.fields.firstWhere((x) => x.id == name).title, 'الاسم الكامل');
    await s.deleteForm(f);
    expect((s.live.length, Directory('${dir.path}/نماذج أخرى').existsSync()), (0, false));
    await s.undo(s.steps.last);
    expect(s.fileAt(f.file).existsSync(), isTrue);
    final again = await OtherStore.open(dir);
    expect(jsonEncode(again.toJson()), jsonEncode(s.toJson()));
    expect(again.steps.length, s.steps.length);
  });

  test('مئتا عملية عشوائية ثم التراجع عنها كلها: يرجع الأصل، والملف المكتوب يطابق البيانات دائماً', () async {
    final (f, _) = await s.add(analyzeOther('سجل.xlsx', leaves()));
    final name = at(f, 'الاسم الكامل'), r = Random(7);
    for (var i = 0; i < 4; i++) {
      await s.putEntry(f, {name: 'أصل $i'});
    }
    final first = [for (final e in f.live) e.values[name]];
    s.steps.clear();
    for (var k = 0; k < 4; k++) {
      final n = 10 + r.nextInt(40);
      for (var i = 0; i < n; i++) {
        final l = f.live;
        switch (r.nextInt(5)) {
          case 0 || 1:
            await s.putEntry(f, {name: 'جديد $k $i'}, after: l.isEmpty || r.nextBool() ? null : l[r.nextInt(l.length)]);
          case 2 when l.isNotEmpty:
            await s.deleteEntries(f, [l[r.nextInt(l.length)]]);
          case 3 when l.isNotEmpty:
            await s.moveEntry(f, l[r.nextInt(l.length)], r.nextInt(l.length + 1));
          case 4 when l.isNotEmpty:
            await s.putEntry(f, {name: 'معدّل $k $i'}, edit: l[r.nextInt(l.length)]);
        }
      }
      final x = XlsxPkg(out(f)).sheet(0);
      expect([for (var i = 0; i < f.live.length; i++) x.text(3 + i, 1)], [for (final e in f.live) e.values[name]], reason: 'جولة $k');
      for (final st in s.steps.reversed.toList()) {
        await s.undo(st);
      }
      expect([for (final e in f.live) e.values[name]], first, reason: 'جولة $k بعد التراجع');
      s.steps.clear();
    }
  });

  test('جهازان: الأحدث يبقى، والإضافات من الاثنين، والمحذوف نهائياً لا يعود', () async {
    final (f, _) = await s.add(analyzeOther('سجل.xlsx', leaves()));
    final name = at(f, 'الاسم الكامل');
    await s.putEntry(f, {name: 'مشترك'});
    await s.putEntry(f, {name: 'سيُمحى'});
    final other = Directory.systemTemp.createTempSync('other_b'), t = await OtherStore.open(other);
    Future<Uint8List?> from(Directory d, String rel) async => File('${d.path}/$rel').readAsBytes();
    var rep = await t.merge(s.toJson(), (rel) => from(dir, rel));
    expect((rep.forms, rep.entries), (1, 2));
    final g = t.live.single;
    expect(XlsxPkg(t.fileAt(g.file).readAsBytesSync()).sheet(0).text(3, 1), 'مشترك');
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await t.putEntry(g, {name: 'مشترك معدّل هناك'}, edit: g.live.first);
    await t.putEntry(g, {name: 'من الجهاز الثاني'});
    await s.putEntry(f, {name: 'من الأول'});
    final dead = f.live[1];
    await s.deleteEntries(f, [dead]);
    await s.purge(entries: {f: [dead]});
    await s.merge(t.toJson(), (rel) => from(other, rel));
    rep = await t.merge(s.toJson(), (rel) => from(dir, rel));
    for (final x in [f, g]) {
      expect({for (final e in x.live) e.values[name]}, {'مشترك معدّل هناك', 'من الجهاز الثاني', 'من الأول'});
    }
    expect((await t.merge(s.toJson(), (rel) => from(dir, rel))).any, isFalse, reason: 'الدمج مرة ثانية لا يغيّر شيئاً');
    // والتراجع عن الدمج نفسه
    expect(t.steps.last.label, 'دمج من جهاز آخر');
    await t.undo(t.steps.last);
    expect({for (final e in g.live) e.values[name]}, {'مشترك معدّل هناك', 'من الجهاز الثاني', 'سيُمحى'});
  });

  test('عدّل المستخدم الملف في إكسل: نسخته تبقى بجانبه. وبيانات تالفة تُفتح من نسختها. والسلة 30 يوماً', () async {
    final (f, _) = await s.add(analyzeOther('سجل.xlsx', leaves()));
    final name = at(f, 'الاسم الكامل');
    await s.putEntry(f, {name: 'أ'});
    final x = XlsxPkg(out(f)), sh = x.sheet(0);
    sh.set(12, 1, XCell.ofText('كتبته بيدي'));
    sh.write();
    s.fileAt(f.file).writeAsBytesSync(x.save());
    await s.putEntry(f, {name: 'ب'});
    final kept = Directory('${dir.path}/نماذج أخرى/سجل').listSync().whereType<File>().firstWhere((x) => x.path.contains('معدّل باليد'));
    expect(XlsxPkg(kept.readAsBytesSync()).sheet(0).text(12, 1), 'كتبته بيدي');
    File('${dir.path}/.nexa_archive/other/forms.json').writeAsStringSync('{تالف');
    final again = await OtherStore.open(dir);
    expect(again.live.single.live.length, greaterThanOrEqualTo(1));
    await s.save();
    await s.deleteEntries(f, [f.live.first]);
    await s.sweep(DateTime.now().add(const Duration(days: 29)).millisecondsSinceEpoch);
    expect(f.entries.length, 2);
    await s.sweep(DateTime.now().add(const Duration(days: 31)).millisecondsSinceEpoch);
    expect((f.entries.length, s.gone.length), (1, 1));
  });

  test('ألفا إدخال: الإضافة والكتابة بوقت مقبول، والملف صحيح من أوله إلى آخره', () async {
    final d = analyzeOther('سجل.xlsx', leaves());
    final (f, _) = await s.add(d);
    final name = at(f, 'الاسم الكامل'), days = at(f, 'عدد الأيام');
    await s.change('دفعة', () {
      for (var i = 0; i < 2000; i++) {
        f.entries.add(OtherEntry(id: 'e$i', values: {name: 'شخص $i', days: '1'}, pos: i + 1, created: 1));
      }
    });
    final w = Stopwatch()..start();
    await s.putEntry(f, {name: 'الأخير', days: '1'});
    // ignore: avoid_print
    print('إضافة فوق 2000: ${w.elapsedMilliseconds} م.ث');
    final x = XlsxPkg(out(f)).sheet(0);
    expect((x.text(3, 1), x.text(2003, 1), x.text(2004, 0), x.text(2004, 5)), ('شخص 0', 'الأخير', 'المجموع', '2001'));
    expect(w.elapsed.inSeconds, lessThan(20));
  }, timeout: const Timeout(Duration(minutes: 3)));
}
