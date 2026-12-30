import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/temp_files.dart';
import 'package:nexa/core/zip_stream.dart';

/// حزم النسخ الاحتياطي ونقل الأرشيف: ما يكتبه نيكسا يفتحه أي برنامج zip، وما تكتبه البرامج يقرأه نيكسا،
/// والتالف ينكشف دائماً بخطأ واضح.
void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('zs'));
  tearDown(() => dir.deleteSync(recursive: true));
  File f(String n) => File('${dir.path}/$n');
  final rnd = Random(7);
  Uint8List noise(int n) => Uint8List.fromList([for (var i = 0; i < n; i++) rnd.nextInt(256)]);

  Map<String, Uint8List> sample() => {
        'manifest.json': Uint8List.fromList(utf8.encode('{"app":"nexa"}')),
        'فارغ.txt': Uint8List(0),
        'مجلد/نص عربي طويل.txt': Uint8List.fromList(utf8.encode('كتاب رسمي رقم 812\n' * 90000)),
        'مجلد/صورة.jpg': noise(3 << 20),
        'x/ضوضاء.bin': noise((1 << 20) + 1),
        'x/قطعة.bin': noise(1 << 20),
      };

  File write(Map<String, Uint8List> m, String n) {
    final out = f(n);
    final w = ZipFileWriter(out);
    var i = 0;
    for (final e in m.entries) {
      if ((i++).isEven) {
        w.addBytes(e.key, e.value);
      } else {
        final src = f('src_$i')..writeAsBytesSync(e.value);
        expect(w.addFile(e.key, src), isTrue);
      }
    }
    expect(w.addFile('مو موجود', f('no')), isFalse);
    w.finish();
    return out;
  }

  test('يكتب ويقرأ كل الأحجام، ويفتحه برنامج zip آخر (archive وPython) ببصمات صحيحة', () async {
    final m = sample();
    final z = write(m, 'a.zip');
    final r = ZipFileReader.open(z);
    expect(r.items.map((e) => e.name).toList(), m.keys.toList());
    for (final e in m.entries) {
      expect(r.read(e.key), e.value, reason: e.key);
      final o = f('out');
      r.extract(r.find(e.key)!, o);
      expect(o.readAsBytesSync(), e.value);
    }
    expect(r.verifyAll(), m.length);
    expect(r.read('غير موجود'), isNull);
    r.close();
    expect(z.lengthSync(), lessThan(m.values.fold<int>(0, (a, b) => a + b.length)), reason: 'النص ينضغط');
    final a = ZipDecoder().decodeBytes(z.readAsBytesSync(), verify: true);
    for (final e in m.entries) {
      expect(a.find(e.key)!.readBytes() ?? Uint8List(0), e.value, reason: e.key);
    }
    final py = await Process.run('python3', [
      '-c',
      'import zipfile,sys;z=zipfile.ZipFile(sys.argv[1]);assert z.testzip() is None;print(len(z.namelist()),sum(i.file_size for i in z.infolist()))',
      z.path,
    ]);
    expect(py.exitCode, 0, reason: '${py.stderr}');
    expect('${py.stdout}'.trim(), '${m.length} ${m.values.fold<int>(0, (a, b) => a + b.length)}');
  }, testOn: 'linux');

  test('يقرأ zip من برامج أخرى، وzip داخل zip (مخزون ومضغوط)', () {
    final inner = write({'صورة ١.jpg': noise(5000), 'ب.txt': Uint8List.fromList(utf8.encode('ب' * 900))}, 'inner.zip').readAsBytesSync();
    final outer = write({'كتب.zip': inner, 'أ.txt': Uint8List.fromList([1])}, 'outer.zip');
    final r = ZipFileReader.open(outer);
    final n = r.nested('كتب.zip', () => throw StateError('مخزون: يُقرأ من مكانه'))!;
    expect(n.verifyAll(), 2);
    expect(utf8.decode(n.read('ب.txt')!), 'ب' * 900);
    expect(r.nested('لا.zip', () => f('t')), isNull);
    r.close();

    final other = f('other.zip')
      ..writeAsBytesSync(ZipEncoder().encodeBytes(Archive()
        ..add(ArchiveFile.bytes('كتب.zip', inner))
        ..add(ArchiveFile.bytes('نص.txt', utf8.encode('سلام' * 400)))));
    final r2 = ZipFileReader.open(other);
    expect(utf8.decode(r2.read('نص.txt')!), 'سلام' * 400);
    final n2 = r2.nested('كتب.zip', () => f('tmp.zip'))!;
    expect(n2.verifyAll(), 2);
    n2.close();
    r2.close();
  });

  test('zip64: عدد ملفات أكثر من 65535', () {
    final out = f('many.zip');
    final w = ZipFileWriter(out);
    for (var i = 0; i < 66000; i++) {
      w.addBytes('$i', const [7]);
    }
    w.finish();
    final r = ZipFileReader.open(out);
    expect(r.items.length, 66000);
    expect(r.read('65999'), [7]);
    r.close();
    expect(ZipDecoder().decodeBytes(out.readAsBytesSync()).files.length, 66000);
  });

  test('تلف عشوائي (400 نسخة): إما خطأ واضح أو نفس المحتوى، ولا انهيار أبداً', () {
    final m = {'a.txt': Uint8List.fromList(utf8.encode('محتوى ' * 300)), 'b.jpg': noise(700), 'c/d.json': Uint8List.fromList(utf8.encode('{}'))};
    final good = write(m, 'g.zip').readAsBytesSync();
    var caught = 0;
    for (var i = 0; i < 400; i++) {
      var b = Uint8List.fromList(good);
      switch (i % 4) {
        case 0:
          b[rnd.nextInt(b.length)] ^= 1 << rnd.nextInt(8);
        case 1:
          b = b.sublist(0, rnd.nextInt(b.length));
        case 2:
          for (var k = 0; k < 20; k++) {
            b[rnd.nextInt(b.length)] = rnd.nextInt(256);
          }
        case 3:
          b = noise(rnd.nextInt(3000));
      }
      final x = f('x.zip')..writeAsBytesSync(b);
      ZipFileReader? r;
      try {
        r = ZipFileReader.open(x);
        for (final e in r.items.toList()) {
          final got = r.read(e.name);
          if (m.containsKey(e.name) && e.isFile) {
            expect(got, m[e.name]);
          }
        }
      } on FormatException {
        caught++;
      } finally {
        r?.close();
      }
    }
    expect(caught, greaterThan(250));
  });

  test('قنبلة ضغط: تُرفض قبل الفك', () {
    final z = ZLibEncoder(raw: true, level: 9).convert(Uint8List(8 << 20));
    final w = BytesBuilder();
    // حجم معلن 2 غيغابايت داخل ملف صغير
    final name = utf8.encode('bomb.bin');
    Uint8List h(int sig, int len) => Uint8List(len)..buffer.asByteData().setUint32(0, sig, Endian.little);
    final l = h(0x04034b50, 30);
    l.buffer.asByteData()
      ..setUint16(8, 8, Endian.little)
      ..setUint32(18, z.length, Endian.little)
      ..setUint32(22, 2 << 30, Endian.little)
      ..setUint16(26, name.length, Endian.little);
    w
      ..add(l)
      ..add(name)
      ..add(z);
    final cd = w.length;
    final c = h(0x02014b50, 46);
    c.buffer.asByteData()
      ..setUint16(10, 8, Endian.little)
      ..setUint32(20, z.length, Endian.little)
      ..setUint32(24, 2 << 30, Endian.little)
      ..setUint16(28, name.length, Endian.little);
    w
      ..add(c)
      ..add(name);
    final e = h(0x06054b50, 22);
    e.buffer.asByteData()
      ..setUint16(8, 1, Endian.little)
      ..setUint16(10, 1, Endian.little)
      ..setUint32(12, 46 + name.length, Endian.little)
      ..setUint32(16, cd, Endian.little);
    w.add(e);
    final x = f('bomb.zip')..writeAsBytesSync(w.toBytes());
    expect(() => ZipFileReader.open(x), throwsA(isA<FormatException>().having((x) => x.message, 'm', contains('حجمه بعد الفك'))));
  });

  test('الملفات المؤقتة: تُحذف بعد الاستعمال، وما بقي ينظف عند الفتح التالي، وملفات غيرنا لا تُمس', () async {
    final a = await writeSendFile('نيكسا - نسخة.zip', Uint8List.fromList([1]));
    expect(a.uri.pathSegments.last, 'نيكسا - نسخة.zip');
    await dropSendFile(a);
    expect(a.parent.existsSync(), isFalse);
    final b = await writeSendFile('b.zip', Uint8List.fromList([1]));
    final mine = Directory('${Directory.systemTemp.path}/nexa_media_123')..createSync();
    final theirs = File('${Directory.systemTemp.path}/filling_list.txt')..writeAsStringSync('x');
    await cleanTempFiles();
    expect(b.existsSync(), isTrue, reason: 'جديدة: قد تكون قيد الإرسال');
    await cleanTempFiles(now: DateTime.now().add(const Duration(hours: 2)));
    expect(b.existsSync(), isFalse);
    expect(mine.existsSync(), isFalse);
    expect(theirs.existsSync(), isTrue);
    theirs.deleteSync();
    final outside = f('keep.zip')..writeAsBytesSync([1]);
    await dropSendFile(outside);
    expect(outside.existsSync(), isTrue, reason: 'ملف المستخدم الأصلي لا يُحذف');
  });
}
