import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nexa/app_state.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_sync.dart';
import 'package:nexa/core/pin_lock.dart';
import 'package:nexa/core/prefs_guard.dart';
import 'package:nexa/core/safe_path.dart';
import 'package:nexa/core/safe_zip.dart';
import 'package:nexa/core/secure_text.dart';
import 'package:nexa/core/update/installer.dart';
import 'package:nexa/core/update/update_check.dart';
import 'package:nexa/screens/lock_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('الرمز السري', () {
    test('بصمة بملح عشوائي: الرمز نفسه يعطي بصمتين مختلفتين، وكلتاهما صحيحة', () async {
      final a = await PinHash.create('1234'), b = await PinHash.create('1234');
      expect(a, isNot(b));
      expect(await PinHash.verify('1234', a), isTrue);
      expect(await PinHash.verify('1234', b), isTrue);
      expect(await PinHash.verify('1235', a), isFalse);
      expect(a.contains('1234'), isFalse);
    });

    test('رمز من إصدار سابق يبقى يعمل ويتحول إلى البصمة الجديدة', () async {
      // sha256('mansati::4321')
      SharedPreferences.setMockInitialValues({'pin_hash': _old('4321')});
      final p = await SharedPreferences.getInstance();
      final s = AppState(p);
      expect(await s.checkPin('1111'), isFalse);
      expect(await s.checkPin('4321'), isTrue);
      expect(p.getString('pin_hash'), startsWith('v2:'));
      expect(await s.checkPin('4321'), isTrue);
    });

    test('بعد 5 محاولات خاطئة: انتظار يبقى بعد إعادة التشغيل، ولا يقبل حتى الرمز الصحيح خلاله', () async {
      SharedPreferences.setMockInitialValues({});
      final p = await SharedPreferences.getInstance();
      final s = AppState(p);
      await s.setPin('2580');
      for (var i = 0; i < 4; i++) {
        expect(await s.checkPin('0000'), isFalse);
      }
      expect(s.pinWait(), Duration.zero);
      expect(await s.checkPin('0000'), isFalse);
      expect(s.pinWait().inSeconds, inInclusiveRange(28, 30));
      final again = AppState(p);
      expect(again.pinWait() > Duration.zero, isTrue);
      expect(await again.checkPin('2580'), isFalse);
      // انتهى الانتظار
      await p.setInt('pin_until', 0);
      expect(await again.checkPin('2580'), isTrue);
      expect(p.getInt('pin_fails'), isNull);
      expect(pinDelay(6).inSeconds, 60);
      expect(pinDelay(40).inSeconds, 3600);
    });

    testWidgets('شاشة القفل: العدّ التنازلي يظهر والأزرار تتوقف', (t) async {
      SharedPreferences.setMockInitialValues({
        'pin_hash': _old('4321'),
        'pin_fails': 5,
        'pin_until': DateTime.now().millisecondsSinceEpoch + 25000,
      });
      final s = AppState(await SharedPreferences.getInstance());
      await t.pumpWidget(AppScope(state: s, child: const MaterialApp(home: LockScreen())));
      await t.pump();
      await t.pump();
      expect(find.textContaining('محاولات خاطئة كثيرة'), findsOneWidget);
      for (final d in ['4', '3', '2', '1']) {
        await t.tap(find.text(d));
        await t.pump();
      }
      expect(s.locked, isTrue);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    });
  });

  test('المسارات: ما يخرج من المجلد يُرفض', () {
    for (final x in ['../a', r'..\a', 'a/../../b', '/etc/x', r'\\srv\x', r'C:\x', 'C:x', '', 'a/.. /b']) {
      expect(isInsidePath(x), isFalse, reason: x);
    }
    for (final x in ['a.docx', 'النماذج/كتاب.docx', r'2026\الإدارة\1.jpg', 'a..b/c']) {
      expect(isInsidePath(x), isTrue, reason: x);
    }
  });

  test('حزمة أرشيف خبيثة: لا تكتب خارج مجلد الأرشيف', () async {
    final tmp = Directory.systemTemp.createTempSync('nexa_sec');
    final root = Directory('${tmp.path}/arch')..createSync();
    final s = await ArchiveStore.open(root);
    final evil = {
      'years': [],
      'extra': {
        'indexTemplates': {'x': '../../evil.docx', 'y': '/evil2.docx', 'ok': 'templates/ok.docx'},
      },
    };
    await mergeArchiveData(s, evil, (_) => Uint8List.fromList([1, 2, 3]));
    expect(File('${tmp.path}/evil.docx').existsSync(), isFalse);
    expect(File('${tmp.parent.path}/evil.docx').existsSync(), isFalse);
    expect(File('/evil2.docx').existsSync(), isFalse);
    expect(File('${root.path}/templates/ok.docx').existsSync(), isTrue);
    tmp.deleteSync(recursive: true);
  });

  test('قنبلة ضغط تُرفض برسالة واضحة، والملف العادي يُفتح', () {
    expect(isZipBomb(1 << 20, 2 << 30), isTrue);
    expect(isZipBomb(5 << 20, 100 << 20), isFalse, reason: 'إكسل كبير عادي');
    expect(isZipBomb(900 << 20, 1000 << 20), isFalse, reason: 'أرشيف كبير من صور');
    final a = Archive()..add(ArchiveFile.bytes('a.txt', utf8.encode('سلام')));
    expect(openZip(ZipEncoder().encodeBytes(a)).files.single.name, 'a.txt');
  });

  test('التحديث: ملف لا يطابق البصمة المنشورة يُرفض ويُحذف', () async {
    final tmp = Directory.systemTemp.createTempSync('nexa_upd');
    final f = File('${tmp.path}/u.zip')..writeAsBytesSync(utf8.encode('abc'));
    const good = 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad';
    await verifyUpdate(f, good);
    await verifyUpdate(f, null);
    expect(f.existsSync(), isTrue);
    await expectLater(verifyUpdate(f, good.replaceFirst('b', 'c')), throwsA(isA<FormatException>()));
    expect(f.existsSync(), isFalse);
    tmp.deleteSync(recursive: true);
    final u = await checkForUpdate('0.3.1',
        client: MockClient((_) async => http.Response(
            jsonEncode({
              'tag_name': 'v0.3.2',
              'assets': [
                {'name': 'nexa-0.3.2.apk', 'browser_download_url': 'u1', 'digest': 'sha256:$good'},
                {'name': 'nexa-windows-0.3.2.zip', 'browser_download_url': 'u2'},
              ],
            }),
            200)));
    expect(u!.apkSha, good);
    expect(u.windowsSha, isNull);
  });

  test('ملف إعدادات تالف بعد انقطاع الكهرباء: تُعاد آخر نسخة سليمة', () async {
    final tmp = Directory.systemTemp.createTempSync('nexa_prefs');
    final f = File('${tmp.path}/shared_preferences.json');
    expect(await guardPrefsFile(f), isFalse, reason: 'أول تشغيل');
    f.writeAsStringSync('{"flutter.a":"عباس"}');
    expect(await guardPrefsFile(f), isFalse);
    for (final bad in ['', '{"flutter.a":"عب', '\x00\x00\x00\x00']) {
      f.writeAsStringSync(bad);
      expect(await guardPrefsFile(f), isTrue, reason: bad);
      expect(f.readAsStringSync(), '{"flutter.a":"عباس"}');
    }
    tmp.deleteSync(recursive: true);
  });

  test('مفاتيح الدخول: على ويندوز تُشفَّر وترجع كما هي، وقيمة من جهاز آخر لا تُقرأ', () {
    const v = 'مفتاح-تجريبي-123';
    final p = protectText(v);
    expect(unprotectText(p), v);
    expect(isProtected(p), Platform.isWindows);
    // النص المشفَّر عشوائي، فقد يصادف فيه «123»: نبحث عن المفتاح كاملاً أو بترميزه
    if (Platform.isWindows) expect(p.contains(v) || utf8.decode(base64Decode(p.split(':').last), allowMalformed: true).contains('تجريبي'), isFalse);
    expect(unprotectText('dpapi1:AAAA'), isNull);
    expect(unprotectText(null), isNull);
  });
}

String _old(String pin) => pin == '4321' ? '83621c7c2852624a4cd23a1290dd8275d53f319b7682f2b7f01783f87c0362c2' : throw ArgumentError(pin);
