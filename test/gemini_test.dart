import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nexa/core/ai/gemini_client.dart';
import 'package:nexa/core/ai/groq_client.dart';

http.Response _gem(String text) => http.Response(
    jsonEncode({
      'candidates': [
        {
          'content': {
            'parts': [
              {'text': 'أفكر...', 'thought': true},
              {'text': text},
            ],
          },
          'finishReason': 'STOP',
        },
      ],
    }),
    200,
    headers: {'content-type': 'application/json; charset=utf-8'});

http.Response _groq(String text) => http.Response(
    jsonEncode({
      'choices': [
        {
          'message': {'content': text},
        },
      ],
    }),
    200,
    headers: {'content-type': 'application/json; charset=utf-8'});

final _img = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3]);

void main() {
  test('Gemini: الصورة تنبعث inline، والتفكير ما يدخل بالجواب، وJSON يطلب صح', () async {
    late Map<String, dynamic> sent;
    final c = MockClient((r) async {
      if (r.method == 'GET') return http.Response(jsonEncode({'models': [{'name': 'models/gemini-3.8-flash'}]}), 200);
      expect(r.url.path, endsWith('/models/gemini-3.8-flash:generateContent'));
      expect(r.headers['x-goog-api-key'], 'k');
      sent = jsonDecode(r.body) as Map<String, dynamic>;
      return _gem('{"rows": [["1001"]]}');
    });
    final g = GeminiClient(apiKey: 'k', client: c);
    final t = await g.ask('اقرا', images: [_img], system: 'دقيق', json: true);
    expect(t, '{"rows": [["1001"]]}');
    final parts = (sent['contents'] as List).first['parts'] as List;
    expect(parts[1]['inline_data']['mime_type'], 'image/jpeg');
    expect(sent['generationConfig']['responseMimeType'], 'application/json');
    expect(sent['generationConfig']['thinkingConfig']['thinkingLevel'], GeminiClient.defaultThinking);
    expect(sent['systemInstruction']['parts'][0]['text'], 'دقيق');
  });

  test('Gemini: النموذج ما يقبل درجة التفكير ← يعيد بدونها؛ النموذج انشال ← الي بعده', () async {
    final calls = <String>[];
    final c = MockClient((r) async {
      if (r.method == 'GET') return http.Response(jsonEncode({'models': []}), 200);
      final b = jsonDecode(r.body) as Map<String, dynamic>;
      final thinking = (b['generationConfig'] as Map).containsKey('thinkingConfig');
      calls.add('${r.url.pathSegments.last}${thinking ? '+t' : ''}');
      if (thinking) return http.Response('{"error":{"message":"thinking_level not supported"}}', 400);
      if (r.url.path.contains(GeminiClient.models.first)) return http.Response('{"error":{"message":"model not found"}}', 404);
      return _gem('تمام');
    });
    expect(await GeminiClient(apiKey: 'k', client: c).ask('هلو'), 'تمام');
    expect(calls, [
      '${GeminiClient.models.first}:generateContent+t',
      '${GeminiClient.models.first}:generateContent',
      '${GeminiClient.models[1]}:generateContent',
    ]);
  });

  test('Gemini: رد محجوب أو فارغ = خطأ واضح', () {
    expect(() => GeminiClient.textOf({'candidates': [], 'promptFeedback': {'blockReason': 'SAFETY'}}),
        throwsA(isA<GroqException>().having((e) => e.message, 'm', contains('SAFETY'))));
    expect(() => GeminiClient.textOf({'candidates': [{'content': {'parts': []}, 'finishReason': 'MAX_TOKENS'}]}),
        throwsA(isA<GroqException>().having((e) => e.message, 'm', contains('MAX_TOKENS'))));
  });

  group('ذكاء نيكسا: منو يجاوب', () {
    late List<String> hits;
    late bool geminiDown, groqDown;
    MockClient gem() => MockClient((r) async {
          if (r.method == 'GET') return http.Response(jsonEncode({'models': [{'name': 'models/gemini-3.8-flash'}]}), 200);
          hits.add('gemini');
          return geminiDown ? http.Response('{"error":{}}', 500) : _gem('من Gemini');
        });
    MockClient groq() => MockClient((r) async {
          if (r.method == 'GET') return http.Response(jsonEncode({'data': [{'id': 'qwen/qwen3.8-27b'}]}), 200);
          hits.add('groq');
          return groqDown ? http.Response('{}', 500) : _groq('من Groq');
        });
    setUp(() {
      hits = [];
      geminiDown = false;
      groqDown = false;
    });
    GroqClient ai() => GroqClient(apiKey: 'g', client: groq(), gemini: GeminiClient(apiKey: 'k', client: gem()));

    test('صورة ← Gemini', () async {
      final a = ai();
      expect(await a.ask('اقرا', images: [_img]), 'من Gemini');
      expect(a.lastProvider, 'Gemini');
      expect(hits, ['gemini']);
    });

    test('صورة وGemini عطلان ← Groq يكمّل', () async {
      geminiDown = true;
      final a = ai();
      expect(await a.ask('اقرا', images: [_img]), 'من Groq');
      expect(a.lastProvider, 'Groq');
    });

    test('نص ← Groq، وإذا عطلان ← Gemini', () async {
      final a = ai();
      expect(await a.ask('ترجم'), 'من Groq');
      groqDown = true;
      expect(await a.ask('ترجم'), 'من Gemini');
      expect(a.lastProvider, 'Gemini');
    });

    test('بالاختبارات ما يتصل بـ Gemini بدون ما ينطى', () {
      expect(GroqClient(apiKey: 'x', client: groq()).hasKey, isTrue);
    });
  });
}
