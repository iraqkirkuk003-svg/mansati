import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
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

  test('المستودع خاص: رسالة واضحة', () async {
    expect(() => checkForUpdate('0.3.24', client: fake(404, {'message': 'Not Found'})), throwsA(isA<UpdateUnavailable>()));
  });
}
