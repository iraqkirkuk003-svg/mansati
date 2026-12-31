import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/ai_reader.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/page_prep.dart';
import 'package:nexa/core/archive/reader.dart';

/// فحص حقيقي على Gemini (يشتغل بـ CI بسر GEMINI_API_KEY) بنفس نماذج التطبيق: كتب تجريبية (أسماء وهمية)،
/// نظيفة وبخط يد ومصوّرة مايلة. الشرط: كل حقل إما صحيح بالضبط، أو «مشكوك» — أبداً قيمة غلط بدون تنبيه.
void main() {
  final key = Platform.environment['GEMINI_API_KEY'] ?? '';
  final errors = <Object>[]; // قارئ لم يرد (زحمة الخدمة)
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

  Future<ReadResult> read(String file, DocKind kind, ArchiveFolder f, {bool picked = true}) async {
    final sw = Stopwatch()..start();
    Future<ReadResult?> once() async {
      errors.clear();
      final pages = await aiPages(File('test/fixtures/ai_letter_$file.jpg').readAsBytesSync());
      return aiReadDocument(s, AiReaders.reader(AiReaders.firstModels, apiKey: key), pages, kind, f,
          picked: picked,
          onFirst: (x) => print('$file أول قراءة ${sw.elapsedMilliseconds}ms: ${x.number} | ${x.fileRef} | ${x.inRef} | ${x.date} | ${x.subject}'),
          second: AiReaders.reader(AiReaders.secondModels, apiKey: key),
          judge: AiReaders.reader(AiReaders.judgeModels, thinking: 'minimal', apiKey: key),
          timeout: const Duration(seconds: 90),
          onError: errors.add);
    }

    var r = await once();
    // الخدمة مزحومة (قارئ لم يرد): نعيد مرة
    if (r == null || errors.isNotEmpty) {
      // ignore: avoid_print
      print('$file: قارئ لم يرد $errors، نعيد');
      await Future<void>.delayed(const Duration(seconds: 20));
      r = await once();
    }
    expect(r, isNotNull);
    // ignore: avoid_print
    print('$file ${sw.elapsed.inSeconds}s: read=${r!.readUnit} | ${r.number} | ${r.fileRef} | ${r.inRef} | ${r.date} | ${r.subject} | ${r.unit} | ${r.grade} | ${r.attachNames} | ${r.doubts}');
    return r;
  }

  void exact(ReadResult r, String field, String got, String want) {
    if (r.doubts.contains(field)) return; // مشكوك = المستخدم يتأكد (مقبول)
    expect(got, want, reason: '$field غلط بدون تنبيه');
  }

  // نفس شكل الكتب الحقيقية: ترويسة يسار، «ك١»، وهامش الوارد كسر بخط اليد
  test('واردة بهامش: الإضبارة ورقم الوارد والتاريخ بكانون الأول', () async {
    final r = await read('margin', DocKind.incoming, inc, picked: false);
    exact(r, 'number', r.number, '1352');
    exact(r, 'fileRef', r.fileRef, '7/23');
    exact(r, 'inRef', r.inRef, '7612');
    exact(r, 'date', r.date, '2026/12/05');
    exact(r, 'subject', r.subject, 'موقف حقوق المنتسبين');
    exact(r, 'unit', r.unit, 'لواء المثال السابع والعشرون قيادة فرقة الاختبار العاشرة');
    expect(r.doubts, contains('number'), reason: 'خط يد: يطلب تأكيداً');
  }, skip: key.isEmpty ? 'بدون GEMINI_API_KEY' : null, timeout: const Timeout(Duration(minutes: 8)));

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
      // قارئ واحد فقط ردّ = الرقم والتاريخ يطلبان تأكيداً (مقصود)، والقيم نفسها فُحصت أعلاه
      if (!hard && errors.isEmpty) expect(r.doubts, isEmpty, reason: 'الكتاب النظيف ينقرا كامل');
    }, skip: skip, timeout: t);

    test('صادرة${hard ? ' بخط اليد ومصوّرة' : ''}', () async {
      final r = await read(hard ? 'outgoing_hard' : 'outgoing', DocKind.outgoing, out);
      exact(r, 'number', r.number, '812');
      if (hard) expect(r.doubts, contains('number'), reason: 'الرقم بخط اليد لازم يطلب تأكيد');
      exact(r, 'fileRef', r.fileRef, '2/7');
      exact(r, 'date', r.date, '2026/12/20');
      exact(r, 'subject', r.subject, 'تعميم الدوام الرسمي خلال العطلة');
      expect(r.unit, 'فوج المثال الأول لواء المثال الرابع قيادة الفرقة التجريبية الخامسة');
      // قارئ واحد فقط ردّ = الرقم والتاريخ يطلبان تأكيداً (مقصود)، والقيم نفسها فُحصت أعلاه
      if (!hard && errors.isEmpty) expect(r.doubts, isEmpty, reason: 'الكتاب النظيف ينقرا كامل');
    }, skip: skip, timeout: t);
  }
}
