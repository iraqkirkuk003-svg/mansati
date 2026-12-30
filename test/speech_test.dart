import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nexa/core/ai/speech.dart';

/// النص ← صوت عند الوصول إلى الحد المجاني: الانتقال إلى النموذج التالي، والانتظار، والرسائل.
void main() {
  final waits = <int>[];
  setUp(() {
    waits.clear();
    ttsWait = (d) async => waits.add(d.inSeconds);
  });
  tearDown(() => ttsWait = Future<void>.delayed);

  http.Response audio(int samples) => http.Response(
      jsonEncode({
        'steps': [
          {
            'type': 'model_output',
            'content': [
              {'type': 'audio', 'data': base64Encode(pcmToWav(Uint8List(samples * 2), 24000))}
            ]
          }
        ]
      }),
      200);
  http.Response limit(int s) => http.Response('{"error":{"code":"too_many_requests"}}', 429, headers: {'retry-after': '$s'});
  String modelOf(http.Request r) => (jsonDecode(r.body) as Map)['model'] as String;
  final long = List.filled(60, 'هذه جملة طويلة للتجربة على النص المقسّم إلى أجزاء.').join(' ');

  test('الأول وصل حده: الثاني يكمل كل الأجزاء الباقية بلا ضياع ولا انتظار', () async {
    final used = <String>[];
    var first = 0;
    final c = MockClient((r) async {
      final m = modelOf(r);
      used.add(m);
      if (m == ttsModels[0]) return first++ == 0 ? audio(100) : limit(30);
      return audio(100);
    });
    final n = splitForTts(long).length;
    expect(n, greaterThan(2));
    final wav = await synthesize(long, client: c, key: 'k');
    expect(wavPcm(wav).length, n * 200, reason: 'كل الأجزاء موجودة');
    expect(used, [ttsModels[0], ttsModels[0], for (var i = 1; i < n; i++) ttsModels[1]]);
    expect(waits, isEmpty);
  });

  test('كل النماذج على حد الدقيقة: ينتظر أقصر مدة ثم ينجح', () async {
    var calls = 0;
    final c = MockClient((r) async => calls++ < ttsModels.length ? limit(10 + calls) : audio(50));
    expect(wavPcm(await synthesize('مرحباً', client: c, key: 'k')).length, 100);
    expect(waits, [11]);
  });

  test('الحد اليومي: رسالة واضحة فوراً بلا انتظار', () async {
    final c = MockClient((r) async => limit(41581));
    await expectLater(synthesize('مرحباً', client: c, key: 'k'), throwsA(isA<SpeechError>().having((e) => e.message, 'm', contains('لهذا اليوم'))));
    expect(waits, isEmpty);
  });

  test('مفتاح غير صالح: لا يجرب الباقي', () async {
    var calls = 0;
    final c = MockClient((r) async {
      calls++;
      return http.Response('{}', 403);
    });
    await expectLater(synthesize('مرحباً', client: c, key: 'k'), throwsA(isA<SpeechError>().having((e) => e.status, 's', 403)));
    expect(calls, 1);
  });
}
