import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:nexa/core/transfer/lan.dart';

void main() {
  test('نقل ملف بالشبكة المحلية برمز، ورفض الرمز الغلط', () async {
    final got = <String, Uint8List>{};
    final rx = LanReceiver(onFile: (n, f, p) async => got[n] = await f.readAsBytes());
    await rx.start(port: 0);
    final addr = '127.0.0.1:${rx.port}';
    expect(await ping(addr), isTrue);
    final data = Uint8List.fromList(utf8.encode('محتوى تجريبي'));
    await sendFile(addr, rx.pin, 'ملف عربي.txt', data);
    expect(utf8.decode(got['ملف عربي.txt']!), 'محتوى تجريبي');
    await expectLater(sendFile(addr, '0000', 'x.txt', data), throwsA(isA<String>()));
    await rx.stop();
  });

  test('اسم فيه ../ ينحفظ كاسم بس، و10 رموز غلط توقف الاستلام', () async {
    final got = <String>[];
    final rx = LanReceiver(onFile: (n, b, p) async => got.add(n));
    await rx.start(port: 0);
    final addr = '127.0.0.1:${rx.port}';
    final data = Uint8List.fromList([1]);
    await sendFile(addr, rx.pin, '../../خارج.txt', data);
    expect(got, ['خارج.txt']);
    expect(safeFileName(r'..\..\a:b.txt'), 'a_b.txt');
    expect(safeFileName(null), 'ملف');
    final wrong = rx.pin == '1111' ? '2222' : '1111';
    for (var i = 0; i < LanReceiver.maxWrongPins; i++) {
      await expectLater(sendFile(addr, wrong, 'x.txt', data), throwsA('الرمز خاطئ'));
    }
    // حتى الرمز الصح بعدها مرفوض لحد ما يعيد فتح الاستقبال
    await expectLater(sendFile(addr, rx.pin, 'y.txt', data), throwsA(contains('أوقف الجهاز الآخر الاستقبال')));
    expect(got, ['خارج.txt']);
    await rx.stop();
  });

  test('حماية الاستقبال: رمز ٦ أرقام، يقبل الأرقام العربية، الرمز بالرأس، 5 محاولات غلط، ويتوقف وحده بدون إرسال', () async {
    final got = <String>[];
    var idled = false;
    final rx = LanReceiver(onFile: (n, b, p) async => got.add(n), idle: const Duration(milliseconds: 600), onIdle: () => idled = true);
    await rx.start(port: 0);
    expect(rx.pin.length, 6);
    final addr = '127.0.0.1:${rx.port}';
    final arabic = String.fromCharCodes(rx.pin.codeUnits.map((c) => c - 0x30 + 0x0660));
    await sendFile(addr, arabic, 'a.txt', Uint8List.fromList([1]));
    expect(got, ['a.txt'], reason: 'الرمز بالأرقام العربية يشتغل');
    // الرأس بس (بدون الرابط) هم يشتغل
    final r = await http.post(Uri.parse('http://$addr/upload?name=b.txt'), headers: {'x-nexa-pin': rx.pin}, body: [2]);
    expect(r.statusCode, 200);
    // رمز ناقص/أطول ما ينقبل
    final r2 = await http.post(Uri.parse('http://$addr/upload?name=c.txt&pin=${rx.pin.substring(1)}'), body: [3]);
    expect(r2.statusCode, 403);
    expect(got, ['a.txt', 'b.txt']);
    // بدون إرسال: يتوقف وحده
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    expect(idled, isTrue);
    expect(await ping(addr), isFalse, reason: 'ما يبقى مفتوح على الشبكة');
    expect(LanReceiver.maxWrongPins, 5);
  });

  test('الرقم القصير: آخر رقم من العنوان، والمرسل يكمله من شبكته (واي فاي أو نقطة اتصال)', () async {
    expect(shortCode('192.168.43.57', defaultPort), '57');
    expect(shortCode('192.168.43.57', 9000), '57:9000');
    // اللابتوب على هوتسبوت الهاتف (192.168.43.x) والهاتف رقمه 1
    expect(await resolveTargets('1', mine: ['192.168.43.57']), ['192.168.43.1:8787']);
    expect(await resolveTargets('٥٧', mine: ['10.0.0.4', '192.168.1.9']), ['10.0.0.57:8787', '192.168.1.57:8787']);
    expect(await resolveTargets('192.168.1.5:9000', mine: ['10.0.0.4']), ['192.168.1.5:9000']);
    expect(await resolveTargets('1.20', mine: ['10.5.7.9']), ['10.5.1.20:8787']);
  });

  test('البحث يلگى جهاز فاتح الاستقبال ويطلع اسمه', () async {
    final rx = LanReceiver(onFile: (n, b, p) async {});
    await rx.start(port: 0);
    final r = await HttpClient().getUrl(Uri.parse('http://127.0.0.1:${rx.port}/ping')).then((q) => q.close());
    final body = await r.transform(utf8.decoder).join();
    expect(body, contains('mansati'));
    expect(body, contains('name'));
    await rx.stop();
  });

  test('مسار آمن: ما يطلع برا مجلد الاستلام', () {
    expect(safeRelativePath('../../etc/passwd'), 'etc/passwd');
    expect(safeRelativePath('/abs/x.txt'), 'abs/x.txt');
    expect(safeRelativePath(r'C:\Users\a\b.txt'), 'C_/Users/a/b.txt');
    expect(safeRelativePath('الأوراق/2026/كشف?.xlsx'), 'الأوراق/2026/كشف_.xlsx');
    expect(safeRelativePath(''), isNull);
    expect(safeRelativePath(null), isNull);
  });

  test('إرسال مجلد كامل بملفاته ومجلداته الداخلية', () async {
    final tmp = Directory.systemTemp.createTempSync('mansati_send');
    final src = Directory('${tmp.path}/أوراق الدائرة')..createSync();
    File('${src.path}/كشف.xlsx').writeAsBytesSync([1, 2, 3]);
    Directory('${src.path}/2026/كانون')..createSync(recursive: true);
    File('${src.path}/2026/تقرير.docx').writeAsBytesSync([4, 5]);
    File('${src.path}/2026/كانون/صورة.jpg').writeAsBytesSync(List.filled(300000, 7));
    final files = await listFolder(src.path);
    expect(files.map((f) => f.$1), [
      'أوراق الدائرة/2026/تقرير.docx',
      'أوراق الدائرة/2026/كانون/صورة.jpg',
      'أوراق الدائرة/كشف.xlsx',
    ]);

    final dest = Directory('${tmp.path}/استلام')..createSync();
    final rx = LanReceiver(onFile: (n, b, p) async {
      final f = File('${dest.path}/${p ?? n}');
      await f.parent.create(recursive: true);
      await b.copy(f.path);
    });
    await rx.start(port: 0);
    final addr = '127.0.0.1:${rx.port}';
    for (final (rel, f) in files) {
      await sendFile(addr, rx.pin, rel.split('/').last, await f.readAsBytes(), folderPath: rel);
    }
    await rx.stop();
    expect(File('${dest.path}/أوراق الدائرة/كشف.xlsx').readAsBytesSync(), [1, 2, 3]);
    expect(File('${dest.path}/أوراق الدائرة/2026/تقرير.docx').readAsBytesSync(), [4, 5]);
    expect(File('${dest.path}/أوراق الدائرة/2026/كانون/صورة.jpg').lengthSync(), 300000);
    tmp.deleteSync(recursive: true);
  });

  test('ملف كبير: يُستلم ويُرسل من القرص مباشرة بمحتواه نفسه، ولا يبقى ملف مؤقت', () async {
    final tmp = Directory.systemTemp.createTempSync('nexa_lan_big');
    final rxTmp = Directory('${tmp.path}/rx')..createSync();
    final src = File('${tmp.path}/كبير.bin');
    final block = Uint8List.fromList([for (var i = 0; i < 1 << 20; i++) (i * 31 + (i >> 9)) & 255]);
    final w = src.openWrite();
    for (var i = 0; i < 80; i++) {
      w.add(block);
    }
    await w.close();
    String? sum;
    var size = 0;
    final rx = LanReceiver(
        tempDir: rxTmp,
        onFile: (n, f, p) async {
          size = await f.length();
          sum = '${await sha256.bind(f.openRead()).first}';
        });
    await rx.start(port: 0);
    final addr = '127.0.0.1:${rx.port}';
    await sendFilePath(addr, rx.pin, 'كبير.bin', src);
    expect(size, 80 << 20);
    expect(sum, '${await sha256.bind(src.openRead()).first}');
    // رمز خاطئ مع ملف كبير: رسالة واضحة، ولا يُكتب شيء
    await expectLater(sendFilePath(addr, rx.pin == '111111' ? '222222' : '111111', 'x.bin', src), throwsA(anything));
    expect(rxTmp.listSync(), isEmpty, reason: 'لا ملفات مؤقتة باقية');
    await rx.stop();
    tmp.deleteSync(recursive: true);
  });

  test('ضغط عالٍ: 60 إرسالاً معاً، لا انهيار، والاستقبال يبقى يعمل', () async {
    final got = <String>[];
    final rx = LanReceiver(onFile: (n, f, p) async {
      await Future<void>.delayed(const Duration(milliseconds: 5));
      got.add(n);
    });
    await rx.start(port: 0);
    final addr = '127.0.0.1:${rx.port}';
    final data = Uint8List(200000);
    var ok = 0, busy = 0;
    await Future.wait([
      for (var i = 0; i < 60; i++)
        () async {
          try {
            await sendFile(addr, rx.pin, 'f$i.bin', data);
            ok++;
          } catch (e) {
            expect('$e', contains('يستقبل ملفات كثيرة'));
            busy++;
          }
        }(),
    ]);
    expect(ok + busy, 60);
    expect(got.length, ok);
    await sendFile(addr, rx.pin, 'بعد الضغط.bin', data);
    expect(got.last, 'بعد الضغط.bin');
    await rx.stop();
  });
}
