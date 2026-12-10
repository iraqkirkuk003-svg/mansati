import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mansati/core/fill/mail_merge.dart';
import 'package:mansati/core/ooxml/docx_parser.dart';
import 'package:mansati/core/tables/table_source.dart';

void main() {
  final out = Directory('build/test_out')..createSync(recursive: true);
  final tpl = File('test/fixtures/template.docx').readAsBytesSync();

  test('اكتشاف الحقول بالقالب حتى لو متقطعة', () {
    expect(docxPlaceholders(tpl), ['الاسم', 'الرقم الاحصائي', 'الرتبة', 'غير موجود']);
  });

  test('ربط الحقول بأعمدة البيانات بالمعنى', () {
    final h = ['ت', 'الاسم الثلاثي', 'الرقم الإحصائي', 'الرتبه'];
    expect(matchColumn('الاسم', h), 1);
    expect(matchColumn('الرقم الاحصائي', h), 2);
    expect(matchColumn('الرتبة', h), 3);
    expect(matchColumn('غير موجود', h), -1);
  });

  test('تعبئة من إكسل: قيمة كل صف بملف', () {
    final data = loadTableFile('ref.xlsx', File('test/fixtures/ref.xlsx').readAsBytesSync()).sheets.first;
    final fr = data.frame;
    final row = data.rows[fr.headerRow + 1];
    final values = <String, String>{};
    for (final p in docxPlaceholders(tpl)) {
      final c = matchColumn(p, fr.headers);
      if (c >= 0) values[p] = row[c];
    }
    final filled = fillDocx(tpl, values);
    File('${out.path}/filled.docx').writeAsBytesSync(filled);
    final text = parseDocx(filled).plainText;
    expect(text, contains('السيد حمزة عطية جاسم المحترم'));
    expect(text, contains('رقمك الإحصائي 199012345678 ورتبتك نقيب.'));
    expect(text.contains('{{'), isFalse);
    final bold = parseDocx(filled).blocks.whereType<DocParagraph>().firstWhere((p) => p.plainText.startsWith('السيد'));
    expect(bold.runs.first.bold, isTrue); // التنسيق باقي
  });
}
