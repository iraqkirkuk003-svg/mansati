import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nexa/core/ai/gemini_client.dart';
import 'package:nexa/core/ai/groq_client.dart' show GroqException;

/// نموذج Gemini ما يرد بالوقت: ما ننتظر عليه ٣ مرات (كان ١٢ دقيقة للصفحة)؛
/// نروح للي بعده فوراً، والبطيء يتجنّب بالطلبات الجاية.
void main() {
  setUp(() {
    GeminiClient.requestTimeout = const Duration(milliseconds: 300);
    GeminiClient.resetSlow();
  });
  tearDown(() {
    GeminiClient.requestTimeout = const Duration(seconds: 180);
    GeminiClient.resetSlow();
  });

  http.Response ok(String text) => http.Response.bytes(
      utf8.encode(jsonEncode({
        'candidates': [
          {
            'content': {
              'parts': [
                {'text': text},
              ],
            },
          },
        ],
      })),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'});

  MockClient mock(Set<String> slow, Map<String, int> calls) => MockClient((req) async {
        if (req.method == 'GET') {
          return http.Response(jsonEncode({'models': [for (final m in ['a', 'b', 'c']) {'name': 'models/$m'}]}), 200);
        }
        final m = RegExp(r'/models/(\w+):').firstMatch(req.url.path)![1]!;
        calls[m] = (calls[m] ?? 0) + 1;
        if (slow.contains(m)) await Future<void>.delayed(const Duration(seconds: 2));
        return ok('جواب من $m');
      });

  test('الأول ما يرد: الجواب من الي بعده بطلب واحد، والطلب الجاي يروح للي بعده مباشرة', () async {
    final calls = <String, int>{};
    final g = GeminiClient(apiKey: 'k', client: mock({'a'}, calls), models: const ['a', 'b', 'c']);
    final sw = Stopwatch()..start();
    expect(await g.ask('سؤال'), 'جواب من b');
    expect(calls, {'a': 1, 'b': 1}, reason: 'ما يعيد على البطيء');
    expect(sw.elapsed, lessThan(const Duration(seconds: 2)));
    expect(await g.ask('سؤال ثاني'), 'جواب من b');
    expect(calls, {'a': 1, 'b': 2}, reason: 'البطيء يتجنّب');
  });

  test('الكل ما يرد: رسالة «انتهى الوقت» بعد ما جرّب كل نموذج مرة', () async {
    final calls = <String, int>{};
    final g = GeminiClient(apiKey: 'k', client: mock({'a', 'b', 'c'}, calls), models: const ['a', 'b', 'c']);
    await expectLater(g.ask('سؤال'), throwsA(isA<GroqException>().having((e) => e.message, 'msg', contains('انتهى الوقت'))));
    expect(calls, {'a': 1, 'b': 1, 'c': 1});
  });

  test('الأول متأخر (ولم يفشل): البديل يُسأل بالتوازي بعد مدة قصيرة وأول جواب يُؤخذ', () async {
    GeminiClient.requestTimeout = const Duration(seconds: 10);
    GeminiClient.hedgeAfter = const Duration(milliseconds: 150);
    addTearDown(() => GeminiClient.hedgeAfter = const Duration(seconds: 60));
    final calls = <String, int>{};
    final g = GeminiClient(apiKey: 'k', client: mock({'a'}, calls), models: const ['a', 'b', 'c']);
    final sw = Stopwatch()..start();
    expect(await g.ask('سؤال'), 'جواب من b');
    expect(sw.elapsed, lessThan(const Duration(milliseconds: 1500)), reason: 'لا ينتظر البطيء');
    expect(calls, {'a': 1, 'b': 1});
    expect(await g.ask('سؤال ثاني'), 'جواب من b');
    expect(calls, {'a': 1, 'b': 2}, reason: 'الذي سبقه البديل يُتجنّب');
  });

  test('الأول أبطأ قليلاً من البديل لكنه يسبقه: جوابه هو المأخوذ، ولا يُتجنّب', () async {
    GeminiClient.requestTimeout = const Duration(seconds: 10);
    GeminiClient.hedgeAfter = const Duration(milliseconds: 1500);
    addTearDown(() => GeminiClient.hedgeAfter = const Duration(seconds: 60));
    final calls = <String, int>{};
    final g = GeminiClient(apiKey: 'k', client: mock({'a', 'b', 'c'}, calls), models: const ['a', 'b', 'c']);
    expect(await g.ask('سؤال'), 'جواب من a');
    expect(calls, {'a': 1, 'b': 1});
  });

  test('الخدمة كلها متأخرة: تتوقف عند الحد الكلي حتى ينتقل البرنامج إلى Groq', () async {
    GeminiClient.requestTimeout = const Duration(seconds: 10);
    GeminiClient.hedgeAfter = const Duration(milliseconds: 100);
    GeminiClient.totalTimeout = const Duration(milliseconds: 500);
    addTearDown(() {
      GeminiClient.hedgeAfter = const Duration(seconds: 60);
      GeminiClient.totalTimeout = const Duration(seconds: 180);
    });
    final calls = <String, int>{};
    final g = GeminiClient(apiKey: 'k', client: mock({'a', 'b', 'c'}, calls), models: const ['a', 'b', 'c']);
    final sw = Stopwatch()..start();
    await expectLater(g.ask('سؤال'), throwsA(isA<GroqException>().having((e) => e.status, 'status', 504)));
    expect(sw.elapsed, lessThan(const Duration(milliseconds: 1500)));
  });

  test('بعد مدة التجنّب البطيء يرجع الأول', () async {
    GeminiClient.avoidSlowFor = const Duration(milliseconds: 100);
    addTearDown(() => GeminiClient.avoidSlowFor = const Duration(minutes: 10));
    final calls = <String, int>{};
    final slow = {'a'};
    final g = GeminiClient(apiKey: 'k', client: mock(slow, calls), models: const ['a', 'b', 'c']);
    expect(await g.ask('سؤال'), 'جواب من b');
    slow.clear();
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(await g.ask('سؤال'), 'جواب من a');
  });
}
