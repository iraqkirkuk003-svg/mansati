import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nexa/core/update/installer.dart';
import 'package:nexa/core/update/update_check.dart';

void main() {
  test('مقارنة الإصدارات', () {
    expect(compareVersions('0.3.24', '0.3.9'), greaterThan(0));
    expect(compareVersions('v0.3.24', '0.3.24'), 0);
    expect(compareVersions('0.4.0', '0.3.99'), greaterThan(0));
    expect(compareVersions('0.3.2', '0.3.10'), lessThan(0));
  });

  http.Client fake(int status, Map<String, Object?> body) =>
      MockClient((_) async => http.Response.bytes(utf8.encode(jsonEncode(body)), status));

  final release = {
    'tag_name': 'v0.3.30',
    'html_url': 'https://github.com/x/y/releases/tag/v0.3.30',
    'assets': [
      {'name': 'nexa-0.3.30.apk', 'browser_download_url': 'https://d/apk'},
      {'name': 'nexa-windows-0.3.30.zip', 'browser_download_url': 'https://d/zip'},
    ],
  };

  test('يوجد إصدار أحدث: يرجع روابط الهاتف واللابتوب', () async {
    final u = await checkForUpdate('0.3.24', client: fake(200, release));
    expect(u!.version, '0.3.30');
    expect(u.apk, 'https://d/apk');
    expect(u.windowsZip, 'https://d/zip');
  });

  test('البرنامج محدّث: لا شيء', () async {
    expect(await checkForUpdate('0.3.30', client: fake(200, release)), isNull);
    expect(await checkForUpdate('0.3.31', client: fake(200, release)), isNull);
  });

  test('واجهة GitHub ما تشتغل: يرجع لصفحة الإصدارات ويطلع الروابط', () async {
    final c = MockClient((req) async {
      if (req.url.host == 'api.github.com') return http.Response('rate limited', 403);
      return http.Response('', 302, headers: {'location': 'https://github.com/x/y/releases/tag/v0.3.40'});
    });
    final u = await checkForUpdate('0.3.28', client: c);
    expect(u!.version, '0.3.40');
    expect(u.apk, endsWith('/releases/download/v0.3.40/nexa-0.3.40.apk'));
    expect(u.windowsZip, endsWith('/releases/download/v0.3.40/nexa-windows-0.3.40.zip'));
    expect(await checkForUpdate('0.3.40', client: c), isNull);
  });

  test('ماكو إنترنت أبد: رسالة واضحة بيها السبب', () async {
    final c = MockClient((_) async => throw const SocketException('Failed host lookup'));
    expect(() => checkForUpdate('0.3.24', client: c), throwsA(isA<UpdateUnavailable>()));
  });

  test('المستودع خاص: رسالة واضحة', () async {
    expect(() => checkForUpdate('0.3.24', client: fake(404, {'message': 'Not Found'})), throwsA(isA<UpdateUnavailable>()));
  });

  test('تنزيل التحديث: تقدّم، اكتمال، وإلغاء يمسح الملف', () async {
    final data = List<int>.generate(300000, (i) => i % 251);
    http.Client streaming() => MockClient.streaming((req, _) async {
          final chunks = [for (var i = 0; i < data.length; i += 50000) data.sublist(i, (i + 50000).clamp(0, data.length))];
          return http.StreamedResponse(Stream.fromIterable(chunks), 200, contentLength: data.length);
        });
    final dir = Directory.systemTemp.createTempSync('upd');
    final seen = <int>[];
    final f = await downloadUpdate('https://x/a.apk', File('${dir.path}/a.apk'),
        client: streaming(), onProgress: (got, total) {
      expect(total, data.length);
      seen.add(got);
    });
    expect(f.lengthSync(), data.length);
    expect(seen.last, data.length);
    var n = 0;
    final t2 = File('${dir.path}/b.apk');
    await expectLater(
      downloadUpdate('https://x/b.apk', t2, client: streaming(), cancelled: () => ++n > 2),
      throwsA(predicate(isDownloadCancelled)),
    );
    // الإيقاف يخلي الجزء النازل حتى "استئناف" يكمل منه
    expect(t2.existsSync(), isTrue);
    final again = await downloadUpdate('https://x/b.apk', t2, client: streaming(), retryDelay: Duration.zero);
    expect(again.lengthSync(), data.length, reason: 'السيرفر رجّع الملف كامل (200): يبدي من جديد بدون تكرار');
    await expectLater(
      downloadUpdate('https://x/c.apk', File('${dir.path}/c.apk'),
          client: MockClient((_) async => http.Response('no', 404))),
      throwsA(isA<HttpException>()),
    );
  });

  test('انقطاع وسط التنزيل (طلع من البرنامج): يعيد بروحه ويكمل من حيث وقف', () async {
    final data = List<int>.generate(200000, (i) => (i * 7) % 256);
    final ranges = <String?>[];
    var calls = 0;
    final c = MockClient.streaming((req, _) async {
      calls++;
      ranges.add(req.headers['Range']);
      if (calls == 1) {
        // يرسل نص الملف وبعدين ينقطع
        final ctrl = StreamController<List<int>>();
        ctrl.add(data.sublist(0, 80000));
        ctrl.addError(http.ClientException('Connection closed while receiving data'));
        ctrl.close();
        return http.StreamedResponse(ctrl.stream, 200, contentLength: data.length);
      }
      final from = int.parse(RegExp(r'bytes=(\d+)-').firstMatch(req.headers['Range']!)!.group(1)!);
      return http.StreamedResponse(Stream.value(data.sublist(from)), 206,
          contentLength: data.length - from, headers: {'content-range': 'bytes $from-${data.length - 1}/${data.length}'});
    });
    final dir = Directory.systemTemp.createTempSync('resume');
    final f = await downloadUpdate('https://x/a.apk', File('${dir.path}/a.apk'), client: c, retryDelay: Duration.zero);
    expect(f.readAsBytesSync(), data);
    expect(ranges, [null, 'bytes=80000-']);
  });

  test('ملف نازل من محاولة سابقة والسيرفر يرد 416: يمسحه وينزّل من البداية', () async {
    final data = List<int>.generate(50000, (i) => (i * 3) % 256);
    final ranges = <String?>[];
    final c = MockClient.streaming((req, _) async {
      ranges.add(req.headers['Range']);
      if (req.headers['Range'] != null) return http.StreamedResponse(const Stream.empty(), 416);
      return http.StreamedResponse(Stream.value(data), 200, contentLength: data.length);
    });
    final dir = Directory.systemTemp.createTempSync('r416');
    final target = File('${dir.path}/a.apk')..writeAsBytesSync(List<int>.filled(60000, 1)); // قديم/مختلف
    final f = await downloadUpdate('https://x/a.apk', target, client: c, retryDelay: Duration.zero);
    expect(f.readAsBytesSync(), data);
    expect(ranges, ['bytes=60000-', null]);
  });

  test('فك zip التحديث حتى لو داخل zip ثاني، ومسار خارج المجلد يتجاهل', () async {
    final inner = Archive()
      ..add(ArchiveFile.bytes('NEXA.exe', [1, 2, 3]))
      ..add(ArchiveFile.bytes('data/app.so', [4]))
      ..add(ArchiveFile.bytes('../evil.txt', [9]));
    final innerZip = ZipEncoder().encodeBytes(inner);
    final outer = Archive()..add(ArchiveFile.bytes('nexa-windows-0.3.30.zip', innerZip));
    final dir = Directory.systemTemp.createTempSync('unz');
    final z = File('${dir.path}/w.zip')..writeAsBytesSync(ZipEncoder().encodeBytes(outer));
    final out = await extractUpdateZip(z, Directory('${dir.path}/x'));
    expect(File('${out.path}/NEXA.exe').readAsBytesSync(), [1, 2, 3]);
    expect(File('${out.path}/data/app.so').existsSync(), isTrue);
    expect(File('${dir.path}/evil.txt').existsSync(), isFalse);
  });

  test('سكربت تحديث الويندوز: ينتظر نيكسا بالرقم والاسم، يسكّره إذا علگ، ينسخ، ويفتح من جديد', () {
    final s = windowsUpdaterScript(pid: 4242, from: r'C:\T\new', to: r'C:\Users\dell\Desktop\NEXA');
    expect(s, contains(r'$p = Get-Process -Id 4242'));
    expect(s, contains(r"$p.ProcessName -ieq 'NEXA'"));
    expect(s, contains(r'WaitForExit(20000)'));
    expect(s, contains(r'Stop-Process -Id 4242 -Force'));
    expect(s, contains(r"robocopy 'C:\T\new' 'C:\Users\dell\Desktop\NEXA' /E /IS /IT"));
    expect(s, contains(r"Start-Process -FilePath 'C:\Users\dell\Desktop\NEXA\NEXA.exe'"));
    expect(s, isNot(contains('tasklist')), reason: 'tasklist كان يعلگ بالتشغيل المنفصل');
    // مسار بيه علامة '
    expect(windowsUpdaterScript(pid: 1, from: "C:\\a'b", to: 'C:\\x'), contains("'C:\\a''b'"));
  });
}
