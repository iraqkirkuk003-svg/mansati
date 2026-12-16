import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nexa/core/net/http_client.dart';

/// اللابتوب طلع بيه "CERTIFICATE_VERIFY_FAILED" وقت التحقق من التحديث (ويندوز ناقصته شهادة جذر).
/// الحل: إذا فشلت الشهادة، نفس الطلب ينعاد بشهادات موزيلا المضمّنة بالبرنامج.
void main() {
  test('الشهادات المضمّنة تنقرا وبيها جذور GitHub', () {
    final pem = File('assets/certs/cacert.pem').readAsBytesSync();
    final text = String.fromCharCodes(pem);
    expect('BEGIN CERTIFICATE'.allMatches(text).length, greaterThan(100));
    for (final root in ['USERTrust ECC Certification Authority', 'DigiCert Global Root G2', 'USERTrust RSA Certification Authority']) {
      expect(text, contains(root), reason: root);
    }
    // تنضاف لسياق اتصال بدون خطأ
    expect(() => bundledSecurityContext(pem), returnsNormally);
  });

  test('فشل الشهادة ← نفس الطلب بالشهادات المضمّنة، وبعدها مباشرة', () async {
    var primaryCalls = 0, fallbackCalls = 0;
    final primary = MockClient((r) async {
      primaryCalls++;
      throw const HandshakeException('CERTIFICATE_VERIFY_FAILED: unable to get local issuer certificate');
    });
    final fallback = MockClient((r) async {
      fallbackCalls++;
      expect(r.headers['User-Agent'], 'NEXA-app', reason: 'الطلب ينعاد بنفس الرؤوس');
      return http.Response('{"tag_name":"v9.9.9"}', 200);
    });
    final c = NexaHttpClient(primary: primary, fallback: () async => fallback);
    final r = await c.get(Uri.parse('https://api.github.com/x'), headers: {'User-Agent': 'NEXA-app'});
    expect(r.statusCode, 200);
    expect(r.body, contains('9.9.9'));
    await c.get(Uri.parse('https://api.github.com/y'), headers: {'User-Agent': 'NEXA-app'});
    expect(primaryCalls, 1);
    expect(fallbackCalls, 2);
  });

  test('أخطاء ثانية (مو شهادة) ما تتغطى', () async {
    final primary = MockClient((r) async => throw const SocketException('no internet'));
    var used = false;
    final c = NexaHttpClient(primary: primary, fallback: () async {
      used = true;
      return MockClient((r) async => http.Response('', 200));
    });
    await expectLater(c.get(Uri.parse('https://x.y')), throwsA(isA<SocketException>()));
    expect(used, isFalse);
  });
}
