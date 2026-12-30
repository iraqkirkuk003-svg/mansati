import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nexa/core/cloud/backup_service.dart';
import 'package:nexa/core/cloud/desktop_oauth.dart';
import 'package:nexa/core/cloud/drive_client.dart';
import 'package:nexa/core/cloud/google_config.dart';

final _dir = Directory.systemTemp.createTempSync('nexa_cloud');
var _n = 0;
File _file(List<int> b) => File('${_dir.path}/${_n++}.zip')..writeAsBytesSync(b);
Future<List<int>> _get(DriveClient d, String id) async {
  final f = File('${_dir.path}/${_n++}.out');
  await d.downloadTo(id, f);
  return f.readAsBytes();
}

void main() {
  group('تسجيل الدخول (لابتوب)', () {
    test('PKCE مطابق للمعيار', () {
      expect(codeChallenge('mansati-test-verifier-0123456789abcdefghijklmnopqrstuvwxyz'),
          'bzF8iEw5iFWayHNd1zKbquO0U6DQjv69_AQXELSnrxo');
      final v = randomVerifier();
      expect(v.length, greaterThanOrEqualTo(43));
      expect(RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(v), isTrue);
    });

    test('رابط Google بكل المتطلبات', () {
      final u = buildAuthUrl(
        clientId: GoogleConfig.desktopClientId,
        redirectUri: 'http://127.0.0.1:5555',
        scopes: GoogleConfig.scopes,
        state: 'st',
        challenge: 'ch',
      );
      expect(u.host, 'accounts.google.com');
      final q = u.queryParameters;
      expect(q['client_id'], GoogleConfig.desktopClientId);
      expect(q['redirect_uri'], 'http://127.0.0.1:5555');
      expect(q['scope'], 'openid email https://www.googleapis.com/auth/drive.file');
      expect(q['code_challenge_method'], 'S256');
      expect(q['access_type'], 'offline');
      expect(q['response_type'], 'code');
    });

    test('الإيميل من id_token', () {
      expect(emailFromIdToken('h.eyJlbWFpbCI6ICJ1c2VyQGV4YW1wbGUuY29tIiwgInN1YiI6ICIxIn0.s'),
          'user@example.com');
      expect(emailFromIdToken('broken'), isNull);
      expect(emailFromIdToken(null), isNull);
    });

    test('تبديل الرمز والتجديد', () async {
      final calls = <Map<String, String>>[];
      final mock = MockClient((r) async {
        calls.add(Uri.splitQueryString(r.body));
        final grant = calls.last['grant_type'];
        if (grant == 'authorization_code') {
          return http.Response(
              jsonEncode({
                'access_token': 'A1',
                'expires_in': 3599,
                'refresh_token': 'R1',
                'id_token': 'h.eyJlbWFpbCI6ICJ1c2VyQGV4YW1wbGUuY29tIiwgInN1YiI6ICIxIn0.s',
              }),
              200);
        }
        if (calls.last['refresh_token'] == 'bad') {
          return http.Response(jsonEncode({'error': 'invalid_grant'}), 400);
        }
        return http.Response(jsonEncode({'access_token': 'A2', 'expires_in': 3599}), 200);
      });
      final t = await exchangeCode(mock,
          code: 'C', verifier: 'V', redirectUri: 'http://127.0.0.1:1', clientId: 'id', clientSecret: 'sec');
      expect(t.accessToken, 'A1');
      expect(t.refreshToken, 'R1');
      expect(t.email, 'user@example.com');
      expect(t.expired, isFalse);
      expect(calls.first['code_verifier'], 'V');
      expect(calls.first['client_secret'], 'sec');

      final t2 = await refreshTokens(mock, refreshToken: 'R1', clientId: 'id', clientSecret: 'sec', email: 'x@y');
      expect(t2.accessToken, 'A2');
      expect(t2.refreshToken, 'R1', reason: 'يبقى المفتاح الدائم القديم');
      expect(t2.email, 'x@y');

      expect(
        () => refreshTokens(mock, refreshToken: 'bad', clientId: 'id', clientSecret: 'sec'),
        throwsA(isA<OAuthError>().having((e) => e.message, 'msg', contains('سجّل الدخول من جديد'))),
      );
    });

    test('الخادم المحلي يستلم الرمز من المتصفح', () async {
      final rx = await LoopbackReceiver.start();
      expect(rx.redirectUri, startsWith('http://127.0.0.1:'));
      final wait = rx.waitForCode('S1');
      final c = HttpClient();
      // طلب جانبي (مثل favicon) ينتجاهل
      final fav = await (await c.getUrl(Uri.parse('${rx.redirectUri}/favicon.ico'))).close();
      expect(fav.statusCode, 404);
      // رد بحالة مو مالتنا ينتجاهل وما يوقف الانتظار
      final bad = await (await c.getUrl(Uri.parse('${rx.redirectUri}/?state=BAD&code=X'))).close();
      expect(bad.statusCode, 404);
      final res = await (await c.getUrl(Uri.parse('${rx.redirectUri}/?state=S1&code=CODE9'))).close();
      final html = await res.transform(utf8.decoder).join();
      expect(html, contains('تم تسجيل الدخول'));
      expect(await wait, 'CODE9');
      c.close(force: true);
    });

    test('الخادم المحلي: رفض المستخدم', () async {
      final rx = await LoopbackReceiver.start();
      final wait = rx.waitForCode('S1');
      final c = HttpClient();
      final res = await (await c.getUrl(Uri.parse('${rx.redirectUri}/?error=access_denied&state=S1'))).close();
      await res.drain<void>();
      await expectLater(wait, throwsA(isA<OAuthError>().having((e) => e.message, 'm', 'أُلغي تسجيل الدخول')));
      c.close(force: true);
    });
  });

  group('Google Drive', () {
    test('مجلد + رفع + قائمة + تنزيل + حذف', () async {
      final log = <String>[];
      final store = <String, Uint8List>{};
      var created = false;
      final mock = MockClient((r) async {
        log.add('${r.method} ${r.url.path}');
        expect(r.headers['Authorization'], 'Bearer T');
        if (r.method == 'GET' && r.url.path == '/drive/v3/files' && r.url.queryParameters['q']!.contains('mimeType')) {
          expect(r.url.queryParameters['q'], contains("name = 'نيكسا - نسخ احتياطية'"));
          return http.Response(jsonEncode({'files': created ? [{'id': 'F1'}] : []}), 200);
        }
        if (r.method == 'POST' && r.url.path == '/drive/v3/files') {
          created = true;
          expect(jsonDecode(r.body)['mimeType'], 'application/vnd.google-apps.folder');
          return http.Response(jsonEncode({'id': 'F1'}), 200);
        }
        if (r.method == 'POST' && r.url.path == '/upload/drive/v3/files') {
          expect(r.url.queryParameters['uploadType'], 'resumable');
          expect(jsonDecode(r.body)['parents'], ['F1']);
          expect(r.headers['X-Upload-Content-Length'], '5');
          return http.Response('', 200, headers: {'location': 'https://www.googleapis.com/upload/drive/v3/files?upload_id=U1'});
        }
        if (r.method == 'PUT') {
          expect(r.headers['Content-Range'], 'bytes 0-4/5');
          store['B1'] = r.bodyBytes;
          return http.Response(
              jsonEncode({'id': 'B1', 'name': 'n.zip', 'size': '${r.bodyBytes.length}', 'modifiedTime': '2026-12-10T11:00:00Z'}),
              200);
        }
        if (r.method == 'GET' && r.url.path == '/drive/v3/files') {
          expect(r.url.queryParameters['q'], "'F1' in parents and trashed = false");
          return http.Response(
              jsonEncode({
                'files': [
                  {'id': 'B1', 'name': 'n.zip', 'size': '5', 'modifiedTime': '2026-12-10T11:00:00Z'},
                ]
              }),
              200);
        }
        if (r.method == 'GET' && r.url.path == '/drive/v3/files/B1') {
          expect(r.url.queryParameters['alt'], 'media');
          return http.Response.bytes(store['B1']!, 200);
        }
        if (r.method == 'DELETE') return http.Response('', 204);
        return http.Response('?', 500);
      });
      final d = DriveClient(({bool force = false}) async => 'T', client: mock);
      final folder = await d.ensureFolder(GoogleConfig.backupFolderName);
      expect(folder, 'F1');
      expect(await d.ensureFolder(GoogleConfig.backupFolderName), 'F1', reason: 'ما يسوي مجلد ثاني');
      final up = await d.uploadFile(folder, 'n.zip', _file([1, 2, 3, 4, 5]));
      expect(up.id, 'B1');
      expect(up.size, 5);
      final files = await d.list(folder);
      expect(files.single.name, 'n.zip');
      expect(files.single.modified, isNotNull);
      expect(await _get(d, 'B1'), [1, 2, 3, 4, 5]);
      await d.delete('B1');
      expect(log.where((l) => l.startsWith('POST /drive/v3/files')).length, 1);
    });

    test('401 يجدد المفتاح مرة وحدة، 403 مساحة', () async {
      final forces = <bool>[];
      var n = 0;
      final mock = MockClient((r) async {
        n++;
        if (r.url.path.endsWith('/Q')) {
          return http.Response(jsonEncode({'error': {'message': 'The user has exceeded their Drive storage quota'}}), 403);
        }
        if (n == 1) return http.Response('', 401);
        return http.Response.bytes([9], 200);
      });
      final d = DriveClient(({bool force = false}) async {
        forces.add(force);
        return force ? 'NEW' : 'OLD';
      }, client: mock);
      expect(await _get(d, 'X'), [9]);
      expect(forces, [false, true]);
      await expectLater(_get(d, 'Q'),
          throwsA(isA<DriveError>().having((e) => e.message, 'm', 'مساحة Google Drive ممتلئة')));
    });
  });

  test('رفع بقطع مع انقطاعات: يكمل من حيث وصل، والملف يطلع كامل بلا نقص ولا تكرار', () async {
    final data = [for (var i = 0; i < 1000; i++) (i * 7) & 0xFF];
    final got = <int>[];
    var puts = 0, asks = 0;
    final mock = MockClient((r) async {
      if (r.method == 'POST') return http.Response('', 200, headers: {'location': 'https://www.googleapis.com/upload/x?upload_id=1'});
      final range = r.headers['Content-Range']!;
      http.Response at() => got.length == data.length
          ? http.Response(jsonEncode({'id': 'OK', 'name': 'n', 'size': '1000'}), 200)
          : http.Response('', 308, headers: got.isEmpty ? {} : {'range': 'bytes=0-${got.length - 1}'});
      if (range.startsWith('bytes */')) {
        asks++;
        return at();
      }
      puts++;
      final from = int.parse(RegExp(r'bytes (\d+)-').firstMatch(range)![1]!);
      expect(from, got.length, reason: 'يكمل من نفس المكان');
      if (puts == 2) throw const SocketException('انقطع قبل الوصول');
      if (puts == 4) {
        got.addAll(r.bodyBytes.take(50)); // وصل نصف القطعة ثم انقطع
        throw const SocketException('انقطع بالنص');
      }
      if (puts == 5) return http.Response('', 503);
      got.addAll(r.bodyBytes);
      return at();
    });
    final d = DriveClient(({bool force = false}) async => 'T', client: mock, chunkSize: 256, retryWait: const Duration(milliseconds: 1));
    final seen = <int>[];
    final f = await d.uploadFile('F', 'n', _file(data), progress: (a, _) => seen.add(a));
    expect(f.id, 'OK');
    expect(got, data);
    expect(asks, greaterThanOrEqualTo(3));
    expect(seen.last, 1000);
  });

  test('رفع: خطأ نهائي يتوقف فوراً، والإنترنت المقطوع لا يعلق للأبد', () async {
    var n = 0;
    DriveClient c(int code) => DriveClient(({bool force = false}) async => 'T', retryWait: const Duration(milliseconds: 1), client: MockClient((r) async {
          if (r.method == 'POST') return http.Response('', 200, headers: {'location': 'https://www.googleapis.com/upload/x'});
          n++;
          if (code == 0) throw const SocketException('x');
          return http.Response(jsonEncode({'error': {'message': 'storage quota'}}), code);
        }));
    await expectLater(c(403).uploadFile('F', 'n', _file([1])), throwsA(isA<DriveError>().having((e) => e.message, 'm', contains('ممتلئة'))));
    expect(n, 1);
    n = 0;
    await expectLater(c(0).uploadFile('F', 'n', _file([1])), throwsA(isA<SocketException>()));
    expect(n, 7);
  });

  test('تنزيل ينقطع: يكمل من مكانه، وإذا فشل لا يبقى ملف ناقص', () async {
    final data = [for (var i = 0; i < 900; i++) i & 0xFF];
    var n = 0;
    final mock = MockClient.streaming((r, _) async {
      n++;
      final from = int.tryParse(RegExp(r'bytes=(\d+)-').firstMatch(r.headers['Range'] ?? '')?[1] ?? '') ?? 0;
      Stream<List<int>> cut() async* {
        yield data.sublist(from, from + 300);
        if (n < 3) throw const SocketException('انقطع');
      }

      return http.StreamedResponse(cut(), from == 0 ? 200 : 206, contentLength: 900 - from);
    });
    final d = DriveClient(({bool force = false}) async => 'T', client: mock, retryWait: const Duration(milliseconds: 1));
    expect(await _get(d, 'B'), data);
    expect(n, 3);
    final dead = DriveClient(({bool force = false}) async => 'T', client: MockClient((_) async => throw const SocketException('x')), retryWait: const Duration(milliseconds: 1));
    final out = File('${_dir.path}/dead.zip');
    await expectLater(dead.downloadTo('B', out), throwsA(isA<SocketException>()));
    expect(out.existsSync() || File('${out.path}.part').existsSync(), isFalse);
  });

  test('قائمة الدرايف تجيب كل الصفحات (أكثر من 100 نسخة)', () async {
    final mock = MockClient((r) async {
      final tok = r.url.queryParameters['pageToken'];
      if (tok == null) {
        return http.Response(jsonEncode({
          'nextPageToken': 'P2',
          'files': [for (var i = 0; i < 100; i++) {'id': 'a$i', 'name': 'n$i.zip'}],
        }), 200);
      }
      expect(tok, 'P2');
      return http.Response(jsonEncode({'files': [{'id': 'b0', 'name': 'last.zip'}]}), 200);
    });
    final d = DriveClient(({bool force = false}) async => 'T', client: mock);
    final files = await d.list('F');
    expect(files.length, 101);
    expect(files.last.name, 'last.zip');
  });

  test('اسم النسخة', () {
    final at = DateTime(2026, 12, 10, 9, 5);
    expect(backupName(at: at), 'نيكسا - نسخة احتياطية 2026-12-10 0905.zip');
    expect(backupName(auto: true, at: at), startsWith(autoPrefix));
  });
}
