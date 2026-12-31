import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xml/xml.dart';
import 'package:nexa/core/archive/archive_cover.dart';
import 'package:nexa/core/archive/archive_excel.dart';
import 'package:nexa/core/archive/archive_import_years.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_text.dart';
import 'package:nexa/core/archive/zip_box.dart';

/// واجهة الاضبارة: نموذج وورد بمربعات نص (عنوان : قيمة) ينملي لكل اضبارة بمجلدها،
/// ويتحدّث ويه كل حفظ وتغيير اسم. بيانات وهمية.
Uint8List coverDocx() {
  String run(String t) => '<w:r><w:rPr><w:b/></w:rPr><w:t xml:space="preserve">$t</w:t></w:r>';
  String p(List<String> runs) => '<w:p>${runs.map(run).join()}</w:p>';
  final box = [
    p(['اســـم الـــدائرة', ' ', ':', '  ', 'وحدة قديمة']),
    p(['القـســـم ', ':', ' ', 'قسم قديم']),
    p(['اســم الاضبــارة', ' ', ': ', 'اسم قديم']),
    p(['رقــم الاضبــارة ', ':', ' ', '9/9']),
    p(['عـــدد الـوثــائــق', ' ', ':', ' ', '99']),
    p(['عدد الوثائق صنـف', '(', 'أ', ') ', ': ', 'ــــــ']),
    p(['عدد الوثائق صنف', '(', 'ب', ')', ':', ' ', 'ــــــ']),
    p(['عدد الوثائق صنف', '(', 'ج', ')', ':', ' (', '99', ')']),
  ].join();
  final doc = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>'
      '<w:tbl><w:tr><w:tc>${p(['ترويسة ثابتة'])}<w:p><w:r><w:txbxContent>$box</w:txbxContent></w:r></w:p></w:tc></w:tr></w:tbl>'
      '</w:body></w:document>';
  final a = Archive()
    ..add(ArchiveFile.bytes('[Content_Types].xml', utf8.encode(
        '<?xml version="1.0" encoding="UTF-8"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="xml" ContentType="application/xml"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/></Types>')))
    ..add(ArchiveFile.bytes('word/document.xml', utf8.encode(doc)));
  return Uint8List.fromList(ZipEncoder().encodeBytes(a));
}

String textOf(Uint8List docx) {
  final x = XmlDocument.parse(utf8.decode(ZipDecoder().decodeBytes(docx).findFile('word/document.xml')!.content as List<int>));
  // كل فقرة (بدون الفقرات الي جوّاها مربع نص بفقرات): نصها
  return [
    for (final p in x.descendants.whereType<XmlElement>().where((e) => e.name.local == 'p'))
      if (!p.descendants.whereType<XmlElement>().any((e) => e.name.local == 'p'))
        p.descendants.whereType<XmlElement>().where((e) => e.name.local == 't').map((e) => e.innerText).join(),
  ].join('\n');
}

void main() {
  final sep = Platform.pathSeparator;
  test('الواجهة تنملي لكل اضبارة وتتحدّث', () async {
    final s = await ArchiveStore.open(Directory.systemTemp.createTempSync('cover'));
    s.ownUnit = 'الفوج التجريبي';
    final f = s.addFolder(s.addSection(s.addYear(2026).id, 'الإدارة').id, 'التعاميم', '1/47');
    for (var i = 0; i < 3; i++) {
      final d = await s.addDoc(f, DocKind.incoming, const [], number: '$i', date: '2026/01/0${i + 1}', subject: 'كتابنا $i', unit: 'جهة');
      s.approve(d);
    }
    final b = await s.addDoc(f, DocKind.incoming, const [], number: '9', date: '2026/02/01', subject: 'كتابنا ب', unit: 'جهة');
    b.grade = 'ب';
    s.approve(b);
    // بدون نموذج: ماكو واجهة
    await writeRegisters(s, f);
    final dir = Directory('${s.root.path}$sep${s.folderPath(f)}');
    List<String> covers() => [for (final e in dir.listSync().whereType<File>()) e.uri.pathSegments.last].where((n) => n.startsWith(coverPrefix) || n.endsWith('.zip')).toList();
    expect(covers(), isEmpty);
    // zip الواجهة من الإصدار القديم: ينشال بأول كتابة
    final oldZip = File('${dir.path}$sep$coverZipName');
    await ZipBox.createEmpty(oldZip);
    await ZipBox.update(oldZip, add: {'١-٤٧.docx': coverDocx()});
    await attachCoverTemplate(s, 'واجهة.docx', coverDocx());
    await writeRegisters(s, f);
    final file = File('${s.root.path}$sep${coverPath(s, f)}');
    expect(covers(), [coverName(f)], reason: 'الواجهة ملف وورد عادي بمجلد الاضبارة (مو zip)، والـ zip القديم انشال');
    expect(coverName(f), 'واجهة اضبارة التعاميم ١-٤٧.docx', reason: 'مثل اسم السجل');
    final t = textOf(file.readAsBytesSync());
    expect(t, contains('ترويسة ثابتة'), reason: 'الباقي ما يتغير');
    expect(t, contains('اســـم الـــدائرة : الفوج التجريبي'));
    expect(t, contains('القـســـم : الإدارة'));
    expect(t, contains('اســم الاضبــارة : التعاميم'));
    expect(t, contains('رقــم الاضبــارة : ${rtlNumber('1/47')}'));
    expect(t, contains('عـــدد الـوثــائــق : 4'));
    expect(t, contains('عدد الوثائق صنـف(أ) : ــــــــــــ'));
    expect(t, contains('عدد الوثائق صنف(ب): (1)'));
    expect(t, contains('عدد الوثائق صنف(ج): (3)'));
    expect(t, isNot(contains('99')));
    // تغيير اسم الاضبارة: الواجهة القديمة تنشال والجديدة تنكتب
    await s.renameFolder(f, 'التعاميم العامة', '1/48');
    await writeRegisters(s, f);
    final f2 = File('${s.root.path}$sep${coverPath(s, f)}');
    final dir2 = Directory('${s.root.path}$sep${s.folderPath(f)}');
    expect([for (final e in dir2.listSync().whereType<File>()) e.uri.pathSegments.last].where((n) => n.startsWith(coverPrefix)).toList(), [coverName(f)], reason: 'القديمة انشالت');
    expect(textOf(f2.readAsBytesSync()), contains('رقــم الاضبــارة : ${rtlNumber('1/48')}'));
    // نفس الأعداد: ما ينكتب من جديد
    final before = f2.lastModifiedSync();
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    await writeRegisters(s, f);
    expect(f2.lastModifiedSync(), before);
    // كتاب جديد: الأعداد تتحدّث
    final n = await s.addDoc(f, DocKind.incoming, const [], number: '50', date: '2026/03/01', subject: 'جديد', unit: 'جهة');
    s.approve(n);
    await writeRegisters(s, f);
    expect(textOf(f2.readAsBytesSync()), contains('عدد الوثائق صنف(ج): (4)'));
    // النموذج انشال: الواجهة تنشال
    detachCoverTemplate(s);
    await writeRegisters(s, f);
    expect(f2.existsSync(), isFalse);
    // ملف مو وورد يرفض
    expect(() => attachCoverTemplate(s, 'x.docx', Uint8List.fromList([1, 2, 3])), throwsA(anything));
  });

  test('أسطر الترويسة من اسم الوحدة: من الأكبر للأصغر', () {
    expect(unitLines('الفوج التجريبي الثاني لواء التجربة الأول قيادة فرقة التجربة'), ['قيادة فرقة التجربة', 'لواء التجربة الأول', 'الفوج التجريبي الثاني']);
    expect(unitLines('السرية الأولى اللواء الخامس'), ['اللواء الخامس', 'السرية الأولى', '']);
    expect(unitLines('مستشفى تجريبي'), ['مستشفى تجريبي', '', '']);
    expect(unitLines(''), ['', '', '']);
    expect(unitLines('قيادة فرقة التجربة'), ['قيادة فرقة التجربة', '', ''], reason: 'بالبداية ما ينقسم');
  });

  test('النموذج الجاهز: ينضاف مرة وحدة، كل اضبارة (حتى الفارغة وبكل الأقسام) إلها واجهة وورد بترويستها، ونموذج المستخدم يبقى', () async {
    final asset = File('assets/templates/cover.docx').readAsBytesSync();
    final s = await ArchiveStore.open(Directory.systemTemp.createTempSync('cover_builtin'));
    s.ownUnit = 'الفوج التجريبي الثاني لواء التجربة الأول قيادة فرقة التجربة';
    final y = s.addYear(2026);
    final a = s.addFolder(s.addSection(y.id, 'الإدارة').id, 'التعاميم', '1/47');
    final b = s.addFolder(s.addSection(y.id, 'الحسابات').id, 'الرواتب', '3/2');
    final d = await s.addDoc(a, DocKind.outgoing, const [], number: '5', date: '2026/01/02', subject: 'م', unit: '');
    s.approve(d);
    expect(await installBuiltinCover(s, asset), isTrue);
    expect(coverTemplate(s), isNotNull);
    expect(await installBuiltinCover(s, asset), isFalse, reason: 'مرة وحدة');
    for (final f in [a, b]) {
      await writeRegisters(s, f);
      final file = File('${s.root.path}$sep${coverPath(s, f)}');
      expect(file.existsSync(), isTrue, reason: 'واجهة ${f.name}');
      final t = textOf(file.readAsBytesSync());
      expect(t, contains('قيادة فرقة التجربة'));
      expect(t, contains('لواء التجربة الأول'));
      expect(t, contains('الفوج التجريبي الثاني'));
      expect(t, isNot(contains('[[وحدة')));
      expect(t, contains(': ${rtlNumber(f.number)}'));
    }
    expect(textOf(File('${s.root.path}$sep${coverPath(s, a)}').readAsBytesSync()), contains('(1)'), reason: 'كتاب صنف ج واحد');
    // نموذج المستخدم قبل الجاهز: يبقى
    final s2 = await ArchiveStore.open(Directory.systemTemp.createTempSync('cover_user'));
    await attachCoverTemplate(s2, 'واجهتي.docx', coverDocx());
    await installBuiltinCover(s2, asset);
    expect(coverTemplate(s2), contains('واجهتي'));
  });

  test('أرشيف بيه النموذج الجاهز القديم (مربعه طالع عن الورقة) يتبدّل نموذجه، والمعدّل من المستخدم ما ينلمس', () async {
    final asset = File('assets/templates/cover.docx').readAsBytesSync(), old = File('test/fixtures/cover_v1.docx').readAsBytesSync();
    for (final (mine, want) in [(old, asset), (coverDocx(), coverDocx())]) {
      final s = await ArchiveStore.open(Directory.systemTemp.createTempSync('cover_up'));
      await attachCoverTemplate(s, 'نموذج واجهة الاضبارة.docx', mine);
      s.extra['builtinCover'] = 1;
      expect(await installBuiltinCover(s, asset), isTrue);
      expect(File('${s.root.path}$sep${coverTemplate(s)}').readAsBytesSync().length, want.length);
      expect(await installBuiltinCover(s, asset), isFalse);
    }
    // المستخدم شال الواجهة: ما ترجع وحدها
    final s = await ArchiveStore.open(Directory.systemTemp.createTempSync('cover_none'));
    s.extra['builtinCover'] = 1;
    await installBuiltinCover(s, asset);
    expect(coverTemplate(s), isNull);
  });

  test('وحدتي من السجلات القديمة: نفس الوحدة بأكثر من شكل', () async {
    final s = await ArchiveStore.open(Directory.systemTemp.createTempSync('own'));
    final units = [
      const MapEntry('الفوج التجريبي الثاني لواء قيادة أ', 25),
      const MapEntry('الفوج التجريبي الثاني لواء قيادة ب', 16),
      const MapEntry('الفوج التجريبي الثاني  اللواء', 2),
      const MapEntry('مستشفى تجريبي', 4),
    ];
    final own = suggestOwn(s, units);
    expect(own, {'الفوج التجريبي الثاني لواء قيادة أ', 'الفوج التجريبي الثاني لواء قيادة ب', 'الفوج التجريبي الثاني  اللواء'});
  });
}
