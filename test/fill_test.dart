import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/features/fill/fill_screen.dart' show fillChunk;
import 'package:nexa/core/fill/mail_merge.dart';
import 'package:nexa/core/ooxml/docx_parser.dart';
import 'package:nexa/core/tables/table_source.dart';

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

  test('ورقة بيها جدولين جنب بعض (الوجبة الأولى | الثانية) وعدة أوراق: كل شخص سجل، والصفوف الفارغة ما تطلع', () {
    // نفس شكل كشف الوجبات (أسماء وهمية): عنوان، سطر الوجبات، العناوين مكررة، والوجبة الثانية أطول
    List<List<String>> sheet(String a1, String b1, String b2) => [
          ['وجبات اجازات المراتب', '', '', '', '', '', '', ''],
          ['الوجبة الاولى', '', '', '', 'الوجبة الثانية', '', '', ''],
          ['ت', 'الرتبة', 'الرقم الاحصائي', 'الاسم الكامــــــــل', 'ت', 'الرتبة', 'الرقم الاحصائي', 'الاسم الكامــــــــل'],
          ['1', 'عريف', '11112222', a1, '1', 'ن ض/2', '33334444', b1],
          ['', '', '', '', '2', 'ر ع', '55556666', b2],
          ['', '', '', '', '', '', '', ''],
          ['', '', 'آمر السرية', '', '', '', '', ''],
        ];
    final sheets = [
      TableSheet(name: 'مقر', rows: sheet('سمير تجريبي أول', 'كريم تجريبي ثاني', 'نزار تجريبي ثالث'), index: 0),
      TableSheet(name: 'س1', rows: sheet('حسن تجريبي رابع', 'وليد تجريبي خامس', 'ماجد تجريبي سادس'), index: 1),
    ];
    final fields = ['ت', 'الرتبة', 'الرقم الاحصائي', 'الاسم الكامل'];
    final r = mergeRecords(sheets, fields);
    expect(r.map((x) => x.values['الاسم الكامل']).toList(),
        ['سمير تجريبي أول', 'كريم تجريبي ثاني', 'نزار تجريبي ثالث', 'حسن تجريبي رابع', 'وليد تجريبي خامس', 'ماجد تجريبي سادس'],
        reason: 'الوجبة الثانية ما تضيع، والصف الي بيه بس الوجبة الثانية ما يطلع فارغ، وسطر التوقيع ما يطلع');
    expect(r[2].values['الرقم الاحصائي'], '55556666');
    expect(r[2].values['الرتبة'], 'ر ع');
    expect(r[2].label, 'نزار تجريبي ثالث');
    expect(r[1].source, contains('الثانية'));
    expect(mergeRecords([sheets.first], fields).length, 3, reason: 'ورقة وحدة');
  });

  test('التعبئة بخيط منفصل بدفعات (وورد + PDF): نفس القيم بكل ملف وبالترتيب', () async {
    ByteData font(String n) => ByteData.sublistView(File('assets/fonts/$n.ttf').readAsBytesSync());
    final fonts = (regular: font('NexaSheet-Regular'), bold: font('NexaSheet-Bold'), fallback: font('NotoNaskhArabic-Regular'), fallbackBold: font('NotoNaskhArabic-Bold'));
    final values = [
      for (var i = 0; i < 25; i++) {'الاسم': 'شخص تجريبي $i', 'الرقم الاحصائي': '${7000 + i}', 'الرتبة': 'عريف'},
    ];
    final done = await compute(fillChunk, (tpl, values, fonts, false));
    expect(done.length, 25);
    for (var i = 0; i < 25; i++) {
      final text = parseDocx(done[i].$1).plainText;
      expect(text, contains('شخص تجريبي $i'), reason: 'ملف $i');
      expect(text, contains('${7000 + i}'));
      expect(done[i].$2, isNotNull);
      expect(String.fromCharCodes(done[i].$2!.take(5)), '%PDF-');
    }
    final wordOnly = await compute(fillChunk, (tpl, values.take(3).toList(), null, false));
    expect(wordOnly.every((e) => e.$2 == null), isTrue);
  });
}
