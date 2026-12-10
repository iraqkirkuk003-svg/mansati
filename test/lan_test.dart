import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mansati/core/transfer/lan.dart';

void main() {
  test('نقل ملف بالشبكة المحلية برمز، ورفض الرمز الغلط', () async {
    final got = <String, Uint8List>{};
    final rx = LanReceiver(onFile: (n, b) async => got[n] = b);
    await rx.start(port: 0);
    final addr = '127.0.0.1:${rx.port}';
    expect(await ping(addr), isTrue);
    final data = Uint8List.fromList(utf8.encode('محتوى تجريبي'));
    await sendFile(addr, rx.pin, 'ملف عربي.txt', data);
    expect(utf8.decode(got['ملف عربي.txt']!), 'محتوى تجريبي');
    await expectLater(sendFile(addr, '0000', 'x.txt', data), throwsA(isA<String>()));
    await rx.stop();
  });
}
