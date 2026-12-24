import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/ai/gemini_client.dart';
import 'package:nexa/core/archive/ai_reader.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/reader.dart';

/// فحص حقيقي على Gemini (يشتغل بـ CI بسر GEMINI_API_KEY) بنفس نماذج التطبيق: كتب تجريبية (أسماء وهمية)،
/// نظيفة وبخط يد ومصوّرة مايلة. الشرط: كل حقل إما صحيح بالضبط، أو «مشكوك» — أبداً قيمة غلط بدون تنبيه.
void main() {
  final key = Platform.environment['GEMINI_API_KEY'] ?? '';
  late ArchiveStore s;
  late ArchiveFolder out, inc;

  setUp(() async {
    s = await ArchiveStore.open(Directory.systemTemp.createTempSync('ai_live'));
    final y = s.addYear(2026);
    final sec = s.addSection(y.id, 'الادارة');
    out = s.addFolder(sec.id, 'تعاميم', '2/7');
    inc = s.addFolder(sec.id, 'نقل المنتسبين', '1/5');
    s.ownUnit = 'فوج المثال الأول لواء المثال الرابع قيادة الفرقة التجريبية الخامسة';
    s.addUnit('السرية الثانية فوج الاختبار الثالث لواء المثال الرابع قيادة الفرقة التجريبية الخامسة');
    s.learnGrade('محدود', 'ج');
  });

  Future<ReadResult> read(String file, DocKind kind, ArchiveFolder f) async {
    final sw = Stopwatch()..start();
    final r = await aiReadDocument(s, GeminiClient(apiKey: key, models: AiReaders.firstModels, thinkingLevel: null),
        File('test/fixtures/ai_letter_$file.jpg').readAsBytesSync(), kind, f,
        second: GeminiClient(apiKey: key, models: AiReaders.secondModels, thinkingLevel: null),
        judge: GeminiClient(apiKey: key, models: AiReaders.judgeModels, thinkingLevel: 'minimal'),
        timeout: const Duration(seconds: 120));
    expect(r, isNotNull);
    // ignore: avoid_print
    print('$file ${sw.elapsed.inSeconds}s: read=${r!.readUnit} | ${r.number} | ${r.fileRef} | ${r.inRef} | ${r.date} | ${r.subject} | ${r.unit} | ${r.grade} | ${r.attachNames} | ${r.doubts}');
    return r;
  }

  void exact(ReadResult r, String field, String got, String want) {
    if (r.doubts.contains(field)) return; // مشكوك = المستخدم يتأكد (مقبول)
    expect(got, want, reason: '$field غلط بدون تنبيه');
  }

  final skip = key.isEmpty ? 'بدون GEMINI_API_KEY' : null;
  const t = Timeout(Duration(minutes: 8));

  for (final hard in [false, true]) {
    test('واردة${hard ? ' بخط اليد ومصوّرة' : ''}', () async {
      final r = await read(hard ? 'incoming_hard' : 'incoming', DocKind.incoming, inc);
      exact(r, 'number', r.number, '456');
      if (hard) expect(r.doubts, contains('number'), reason: 'الرقم بخط اليد لازم يطلب تأكيد');
      exact(r, 'fileRef', r.fileRef, '1/5');
      if (hard) exact(r, 'inRef', r.inRef, '150');
      exact(r, 'date', r.date, '2026/12/15');
      exact(r, 'subject', r.subject, 'طلب نقل منتسب');
      exact(r, 'unit', r.unit, 'السرية الثانية فوج الاختبار الثالث لواء المثال الرابع قيادة الفرقة التجريبية الخامسة');
      expect(r.grade, 'ج');
      if (!hard) expect(r.doubts, isEmpty, reason: 'الكتاب النظيف ينقرا كامل');
    }, skip: skip, timeout: t);

    test('صادرة${hard ? ' بخط اليد ومصوّرة' : ''}', () async {
      final r = await read(hard ? 'outgoing_hard' : 'outgoing', DocKind.outgoing, out);
      exact(r, 'number', r.number, '812');
      if (hard) expect(r.doubts, contains('number'), reason: 'الرقم بخط اليد لازم يطلب تأكيد');
      exact(r, 'fileRef', r.fileRef, '2/7');
      exact(r, 'date', r.date, '2026/12/20');
      exact(r, 'subject', r.subject, 'تعميم الدوام الرسمي خلال العطلة');
      expect(r.unit, 'فوج المثال الأول لواء المثال الرابع قيادة الفرقة التجريبية الخامسة');
      if (!hard) expect(r.doubts, isEmpty, reason: 'الكتاب النظيف ينقرا كامل');
    }, skip: skip, timeout: t);
  }
}
