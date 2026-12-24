import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:nexa/core/ai/ai_features.dart';
import 'package:nexa/core/ai/groq_client.dart';
import 'package:nexa/core/translate/doc_translate.dart';

http.Response ok(String text) => http.Response.bytes(
    utf8.encode(jsonEncode({
      'choices': [
        {'message': {'content': text}}
      ]
    })),
    200);

void main() {
  test('مزحوم (429) ← ينتظر ويعيد ويرجع الجواب', () async {
    var n = 0;
    final c = MockClient((req) async {
      if (req.url.path.endsWith('/models')) return http.Response('{"data":[{"id":"${GroqClient.visionModels.first}"}]}', 200);
      n++;
      if (n == 1) return http.Response('busy', 429, headers: {'retry-after': '0.5'});
      if (n == 2) return http.Response('down', 503);
      return ok('تمام');
    });
    final g = GroqClient(apiKey: 'x', client: c);
    expect(await g.ask('هلو'), 'تمام');
    expect(n, 3);
  });

  test('النموذج انشال ← يجرب الي بعده', () async {
    final used = <String>[];
    final c = MockClient((req) async {
      if (req.url.path.endsWith('/models')) return http.Response('fail', 500);
      final m = (jsonDecode(req.body) as Map)['model'] as String;
      used.add(m);
      if (m == GroqClient.visionModels.first) {
        return http.Response('{"error":{"message":"The model has been decommissioned"}}', 400);
      }
      return ok('{"a":1}');
    });
    final g = GroqClient(apiKey: 'x', client: c);
    expect(await g.askJson('هلو'), {'a': 1});
    expect(used.last, GroqClient.visionModels[1]);
  });

  test('خطأ ثابت (401) ما يتعاد', () async {
    var n = 0;
    final c = MockClient((req) async {
      if (req.url.path.endsWith('/models')) return http.Response('{"data":[]}', 200);
      n++;
      return http.Response('no', 401);
    });
    final g = GroqClient(apiKey: 'x', client: c);
    await expectLater(g.ask('هلو'), throwsA(isA<GroqException>()));
    expect(n, 1);
  });

  test('JSON محاط بنص أو ``` ينفك، والتفكير ينشال', () {
    expect(decodeJsonLoose('اكيد:\n```json\n{"x": "ي"}\n```'), {'x': 'ي'});
    expect(stripThinking('<think>بس</think> الجواب'), 'الجواب');
  });

  test('صورة PNG شفافة تتحول JPG بخلفية بيضاء (مو سوده) وتتصغر', () {
    final im = img.Image(width: 3000, height: 1000, numChannels: 4);
    img.fill(im, color: img.ColorRgba8(0, 0, 0, 0));
    img.fillRect(im, x1: 100, y1: 100, x2: 400, y2: 400, color: img.ColorRgba8(0, 0, 0, 255));
    final out = img.decodeJpg(prepareImage(img.encodePng(im)))!;
    expect(out.width, 1800);
    expect(out.height, 600);
    final corner = out.getPixel(1700, 500);
    expect(corner.r, greaterThan(240), reason: 'الشفاف لازم يصير أبيض');
    final ink = out.getPixel(150, 150);
    expect(ink.r, lessThan(30));
  });

  test('الترجمة ما تضيّع حقول القوالب: إذا ضاع الرمز يبقى السطر الأصلي', () async {
    final c = MockClient((req) async {
      if (req.url.path.endsWith('/models')) return http.Response('{"data":[]}', 200);
      final items = jsonDecode(((jsonDecode(req.body)['messages'] as List).last['content'] as String).split('\n\n').last) as List;
      return ok(jsonEncode({'t': [for (final i in items) (i as String).contains('عزيزي') ? 'Dear' : 'Hello [[0]]']}));
    });
    final tr = groqTranslator(GroqClient(apiKey: 'x', client: c), toArabic: false);
    final out = await tr(['عزيزي {{الاسم}}', 'مرحبا {{الرتبة}}']);
    expect(out, ['عزيزي {{الاسم}}', 'Hello {{الرتبة}}']);
  });

  test('الترجمة: النت ينقطع بالنص ← تنتظر وتكمل من نفس الدفعة، والنسبة تبدي من الصفر وتوصل للكل', () async {
    translateNetWait = (_) => Duration.zero;
    var calls = 0, fails = 0;
    final c = MockClient((req) async {
      if (req.url.path.endsWith('/models')) return http.Response('{"data":[{"id":"${GroqClient.visionModels.first}"}]}', 200);
      calls++;
      // الدفعة الثانية: النت يطيح ٤ مرات ورا بعض (مثل ما يطلع المستخدم من البرنامج)
      if (calls >= 2 && fails < 4) {
        fails++;
        throw const SocketException('Connection reset');
      }
      final items = (jsonDecode(((jsonDecode(req.body) as Map)['messages'] as List).last['content'].toString().split('\n\n').last) as List);
      return ok(jsonEncode({'t': [for (final x in items) 'ترجمة $x']}));
    });
    final progress = <(int, int)>[];
    final tr = groqTranslator(GroqClient(apiKey: 'x', client: c), toArabic: true, onProgress: (d, t) => progress.add((d, t)));
    final lines = [for (var i = 0; i < 60; i++) 'Line number $i of the report'];
    final out = await tr(lines);
    expect(out.length, 60);
    for (var i = 0; i < 60; i++) {
      expect(out[i], contains('ترجمة'), reason: 'سطر $i');
    }
    expect(progress.first, (0, 60));
    expect(progress.last, (60, 60));
    expect(progress.length, greaterThan(2), reason: 'دفعات صغيرة: النسبة تتحرك');
    expect(fails, 4);
  });
}
