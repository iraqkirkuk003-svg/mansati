import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/ai/gemini_client.dart';
import 'package:nexa/core/archive/ai_reader.dart';
import 'package:nexa/core/archive/archive_store.dart';

/// فحص حقيقي على Gemini (يشتغل بـ CI بسر GEMINI_API_KEY): يقرا كتابين تجريبيين (أسماء وهمية)
/// ويتأكد كل حقل يطلع مطابق بالضبط وبدون شك.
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
    s.ownUnit = 'فوج المثال الأول';
    s.addUnit('السرية الثانية');
    s.learnGrade('محدود', 'ج');
  });

  test('واردة تجريبية: العدد والتاريخ والموضوع والجهة والصنف والمرفقات', () async {
    final r = await aiReadDocument(s, GeminiClient(apiKey: key), File('test/fixtures/ai_letter_incoming.jpg').readAsBytesSync(),
        DocKind.incoming, inc, onError: (e) => fail('$e'));
    expect(r, isNotNull);
    // ignore: avoid_print
    print('incoming: ${r!.number} | ${r.fileRef} | ${r.date} | ${r.subject} | ${r.unit} | ${r.grade} | ${r.attachNames} | ${r.doubts}');
    expect(r.number, '456');
    expect(r.fileRef, '1/5', reason: 'ماكو رقم بخط اليد: الاضبارة المختارة');
    expect(r.date, '2026/12/15');
    expect(r.subject, 'طلب نقل منتسب');
    expect(r.unit, 'السرية الثانية');
    expect(r.grade, 'ج');
    expect(r.attachNames?.length, 1);
    expect(r.doubts, isEmpty);
  }, skip: key.isEmpty ? 'بدون GEMINI_API_KEY' : null, timeout: const Timeout(Duration(minutes: 3)));

  test('صادرة تجريبية: رقم الاضبارة يطابق اضبارتك ورقم الكتاب', () async {
    final r = await aiReadDocument(s, GeminiClient(apiKey: key), File('test/fixtures/ai_letter_outgoing.jpg').readAsBytesSync(),
        DocKind.outgoing, out, onError: (e) => fail('$e'));
    expect(r, isNotNull);
    // ignore: avoid_print
    print('outgoing: ${r!.number} | ${r.fileRef} | ${r.date} | ${r.subject} | ${r.unit} | ${r.attachNames} | ${r.doubts}');
    expect(r.fileRef, '2/7');
    expect(r.number, '812');
    expect(r.date, '2026/12/20');
    expect(r.subject, 'تعميم الدوام الرسمي خلال العطلة');
    expect(r.unit, 'فوج المثال الأول');
    expect(r.doubts, isEmpty);
  }, skip: key.isEmpty ? 'بدون GEMINI_API_KEY' : null, timeout: const Timeout(Duration(minutes: 3)));
}
