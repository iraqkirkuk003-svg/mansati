import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:http/io_client.dart';
import 'package:nexa/core/license/backend.dart';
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

  // لابتوب عباس 1 يناير 2027: «يحتاج التفعيل إلى الإنترنت» والإنترنت يعمل (التفعيل لم يكن يستخدم الشهادات المضمّنة)
  test('التفعيل والحسابات: ويندوز ناقصته الشهادة ← يصل بالشهادات المضمّنة', () async {
    final be = FirebaseBackend('k', 'p',
        client: NexaHttpClient(
          primary: MockClient((_) async => throw const HandshakeException('CERTIFICATE_VERIFY_FAILED: unable to get local issuer certificate')),
          fallback: () async => MockClient((_) async => http.Response('{"idToken":"a.b.c","refreshToken":"r","localId":"u1"}', 200)),
        ));
    expect((await be.signUpAnon()).uid, 'u1');
  });

  test('كل سبب برسالته: التاريخ، الحماية، جدار الحماية، صفحة دخول الشبكة، بلا إنترنت', () async {
    Future<String> say(Object? error, [String body = '']) async {
      final c = MockClient((_) async => error == null ? http.Response(body, 200) : throw error);
      try {
        await FirebaseBackend('k', 'p', client: NexaHttpClient(primary: c, fallback: () async => c)).signUpAnon();
        return '';
      } on OfflineError catch (e) {
        return e.message;
      }
    }

    expect(await say(const HandshakeException('CERTIFICATE_VERIFY_FAILED: certificate is not yet valid')), contains('تاريخ'));
    expect(await say(const HandshakeException('CERTIFICATE_VERIFY_FAILED: self signed certificate in certificate chain')), contains('برنامج حماية'));
    expect(await say(const SocketException('Connection refused')), contains('جدار الحماية'));
    expect(await say(const SocketException("Failed host lookup: 'x'")), contains('خوادم Google'));
    expect(await say(http.ClientException('SocketException: Failed host lookup')), contains('خوادم Google'));
    expect(await say(const SocketException('no route')), 'لا يوجد اتصال بالإنترنت');
    expect(await say(null, '<html>login</html>'), contains('صفحة أخرى'));
  });

  test('رفع ملف يُعاد بالشهادات المضمّنة بمحتواه كاملاً', () async {
    final c = NexaHttpClient(
      primary: MockClient((_) async => throw const HandshakeException('CERTIFICATE_VERIFY_FAILED')),
      fallback: () async => MockClient((r) async => http.Response('${r.headers['content-type']!.startsWith('multipart/form-data')}|${r.body.contains('قيمة') || r.body.contains('hello')}', 200)),
    );
    final r = http.MultipartRequest('POST', Uri.parse('https://x.y/up'))..files.add(http.MultipartFile.fromBytes('file', 'hello'.codeUnits, filename: 'a.txt'));
    expect((await http.Response.fromStream(await c.send(r))).body, 'true|true');
  });

  test('خوادم Google الحقيقية: الشهادات المضمّنة وحدها تكفي لها (بلا أي تفعيل)', () async {
    final io = HttpOverrides.runZoned(() => HttpClient(context: bundledSecurityContext(File('assets/certs/cacert.pem').readAsBytesSync())), createHttpClient: null);
    final c = IOClient(io);
    for (final h in ['identitytoolkit', 'securetoken', 'firestore', 'oauth2', 'www']) {
      try {
        final r = await c.get(Uri.parse('https://$h.googleapis.com/')).timeout(const Duration(seconds: 20));
        expect(r.statusCode, lessThan(600));
        // ignore: avoid_print
        print('$h: وصل (${r.statusCode})');
      } on HandshakeException catch (e) {
        fail('$h: $e');
      } catch (e) {
        // ignore: avoid_print
        print('$h: لا شبكة هنا ($e)');
      }
    }
  });
}
