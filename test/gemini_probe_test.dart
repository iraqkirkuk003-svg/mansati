import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/ai/gemini_client.dart';
import 'package:nexa/core/archive/ai_reader.dart';
import 'package:nexa/core/archive/archive_store.dart';

/// قياس (تشخيص بس، ما يفشل): وقت ودقة كل نموذج Gemini بقراءة الكتب التجريبية.
void main() {
  final key = Platform.environment['GEMINI_API_KEY'] ?? '';
  test('قياس النماذج', () async {
    final s = await ArchiveStore.open(Directory.systemTemp.createTempSync('probe'));
    final y = s.addYear(2026);
    final sec = s.addSection(y.id, 'الادارة');
    final out = s.addFolder(sec.id, 'تعاميم', '2/7');
    final inc = s.addFolder(sec.id, 'نقل المنتسبين', '1/5');
    s.ownUnit = 'فوج المثال الأول';
    s.addUnit('السرية الثانية');
    for (final (m, t) in [
      ('gemini-flash-lite-latest', null),
      ('gemini-3.5-flash-lite', null),
      ('gemini-3.1-flash-lite', null),
      ('gemini-3.5-flash', 'minimal'),
    ]) {
      for (final (file, kind, f) in [('incoming', DocKind.incoming, inc), ('outgoing', DocKind.outgoing, out), ('incoming_hard', DocKind.incoming, inc), ('outgoing_hard', DocKind.outgoing, out)]) {
        final sw = Stopwatch()..start();
        Object? err;
        final r = await aiReadDocument(s, GeminiClient(apiKey: key, models: [m], thinkingLevel: t),
            File('test/fixtures/ai_letter_$file.jpg').readAsBytesSync(), kind, f,
            timeout: const Duration(seconds: 200), onError: (e) => err = e);
        // ignore: avoid_print
        print('PROBE $m/$t $file ${sw.elapsed.inMilliseconds}ms err=$err => '
            '${r == null ? '-' : '${r.number}|${r.fileRef}|${r.inRef}|${r.date}|${r.subject}|${r.unit}|${r.gradeText}|${r.attachNames}|${r.doubts}'}');
      }
    }
  }, skip: key.isEmpty ? 'بدون مفتاح' : null, timeout: const Timeout(Duration(minutes: 30)));
}
