import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/cloud/backup_service.dart';
import 'package:nexa/core/file_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;

  setUpAll(() {
    tmp = Directory.systemTemp.createTempSync('nexa_store');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => tmp.path,
    );
  });

  test('استرجاع نسخة: الملف السليم ينضاف، واسم بي .. أو مجلد ما يكتب برة مجلد نيكسا', () async {
    final store = await FileStore.instance();
    final a = Archive()
      ..add(ArchiveFile.bytes('manifest.json', utf8.encode(jsonEncode({'app': 'nexa', 'format': 1}))))
      ..add(ArchiveFile.bytes('files/index.json', utf8.encode(jsonEncode([
            {'id': 'good1', 'name': 'جيد.txt', 'kind': 'text', 'size': 2, 'added': '2026-12-17T10:00:00', 'file': 'good1.txt'},
            {'id': 'evil1', 'name': 'x.txt', 'kind': 'text', 'size': 2, 'added': '2026-12-17T10:00:00', 'file': '../evil.txt'},
          ]))))
      ..add(ArchiveFile.bytes('files/good1.txt', utf8.encode('ok')))
      ..add(ArchiveFile.bytes('files/../evil.txt', utf8.encode('no')));
    final (added, _) = await store.importZip(ZipEncoder().encodeBytes(a));
    expect(added, 1);
    expect(store.files.any((f) => f.name == 'جيد.txt'), isTrue);
    expect(File('${tmp.path}${Platform.pathSeparator}evil.txt').existsSync(), isFalse);
    // اسم بامتداد غريب ما يصير مجلد
    final f = await store.add('تقرير.x/y', Uint8List.fromList([1, 2]));
    expect(File(f.path).parent.path, store.baseDir);
  });

  test('كل حساب نسخه: اسم الحساب بالنسخة، صاحبها بداخلها، نسخة حساب ثاني ما تنسترجع، والنسخ التلقائي لكل حساب', () async {
    SharedPreferences.setMockInitialValues({});
    addTearDown(() {
      backupOwnerUid = null;
      backupOwnerLabel = '';
    });
    final store = await FileStore.instance();
    await store.add('ملف الحساب أ.txt', Uint8List.fromList(utf8.encode('أ')));
    final at = DateTime(2026, 12, 29, 8, 5);

    // بدون حساب: مثل قبل
    expect(backupName(at: at), 'نيكسا - نسخة احتياطية 2026-12-29 0805.zip');
    final legacy = await makeBackupZip();
    expect(backupOwner(legacy), isNull);
    expect(autoDriveKey, kAutoDrive);

    // الحساب أ
    backupOwnerUid = 'uA';
    backupOwnerLabel = 'عباس';
    expect(backupName(at: at), 'نيكسا - نسخة احتياطية 2026-12-29 0805 - عباس.zip');
    expect(backupName(auto: true, at: at), startsWith(autoPrefix));
    final zipA = await makeBackupZip();
    expect(backupOwner(zipA), 'uA');
    expect(autoDriveKey, '${kAutoDrive}_uA');
    expect(lastDriveKey, '${kLastDrive}_uA');
    backupOwnerLabel = 'a/b@x.com';
    expect(backupName(at: at), isNot(contains('/')), reason: 'الإيميل ما يخرب اسم الملف');

    // الحساب ب: نسخة أ مرفوضة، والقديمة (بدون صاحب) تنسترجع
    backupOwnerUid = 'uB';
    await expectLater(restoreBackupZip(zipA), throwsA(isA<ForeignBackupError>()));
    expect(await restoreBackupZip(legacy), greaterThanOrEqualTo(0));
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('${kAutoDrive}_uA', true);
    expect(prefs.getBool(autoDriveKey), isNull, reason: 'تفعيل النسخ التلقائي لحساب أ ما يفعّله لحساب ب');

    // نفس الحساب: تنسترجع
    backupOwnerUid = 'uA';
    expect(await restoreBackupZip(zipA), greaterThanOrEqualTo(0));
  });
}
