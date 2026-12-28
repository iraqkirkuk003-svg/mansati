import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_cover.dart';
import 'package:nexa/core/archive/archive_excel.dart';
import 'package:nexa/core/archive/archive_import_years.dart';
import 'package:nexa/core/archive/archive_store.dart';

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

String textOf(File f) {
  final x = utf8.decode(ZipDecoder().decodeBytes(f.readAsBytesSync()).findFile('word/document.xml')!.content as List<int>);
  return [for (final m in RegExp(r'<w:p>(.*?)</w:p>').allMatches(x)) RegExp(r'<w:t[^>]*>([^<]*)</w:t>').allMatches(m[1]!).map((t) => t[1]).join()].join('\n');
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
    expect(File('${s.root.path}$sep${coverPath(s, f)}').existsSync(), isFalse);
    await attachCoverTemplate(s, 'واجهة.docx', coverDocx());
    await writeRegisters(s, f);
    final cf = File('${s.root.path}$sep${coverPath(s, f)}');
    expect(cf.existsSync(), isTrue);
    final t = textOf(cf);
    expect(t, contains('ترويسة ثابتة'), reason: 'الباقي ما يتغير');
    expect(t, contains('اســـم الـــدائرة : الفوج التجريبي'));
    expect(t, contains('القـســـم : الإدارة'));
    expect(t, contains('اســم الاضبــارة : التعاميم'));
    expect(t, contains('رقــم الاضبــارة : 1/47'));
    expect(t, contains('عـــدد الـوثــائــق : 4'));
    expect(t, contains('عدد الوثائق صنـف(أ) : ــــــــــــ'));
    expect(t, contains('عدد الوثائق صنف(ب): (1)'));
    expect(t, contains('عدد الوثائق صنف(ج): (3)'));
    expect(t, isNot(contains('99')));
    // تغيير اسم الاضبارة: الواجهة القديمة تنشال والجديدة تنكتب
    await s.renameFolder(f, 'التعاميم العامة', '1/48');
    await writeRegisters(s, f);
    final files = Directory('${s.root.path}$sep${s.folderPath(f)}').listSync().map((e) => e.uri.pathSegments.last).where((n) => n.startsWith('واجهة')).toList();
    expect(files.length, 1);
    expect(textOf(File('${s.root.path}$sep${coverPath(s, f)}')), contains('رقــم الاضبــارة : 1/48'));
    // ملف مو وورد يرفض
    expect(() => attachCoverTemplate(s, 'x.docx', Uint8List.fromList([1, 2, 3])), throwsA(anything));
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
