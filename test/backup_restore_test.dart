import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/cloud/backup_service.dart';
import 'package:nexa/core/file_store.dart';
import 'package:nexa/core/temp_files.dart';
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
    final zip = File('${tmp.path}/in.zip')..writeAsBytesSync(ZipEncoder().encodeBytes(a));
    expect((await store.importFrom(zip)).added, 1);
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
    final legacy = await makeBackup();
    expect(backupOwner(legacy), isNull);
    expect(autoDriveKey, kAutoDrive);

    // الحساب أ
    backupOwnerUid = 'uA';
    backupOwnerLabel = 'عباس';
    expect(backupName(at: at), 'نيكسا - نسخة احتياطية 2026-12-29 0805 - عباس.zip');
    expect(backupName(auto: true, at: at), startsWith(autoPrefix));
    final zipA = await makeBackup();
    expect(backupOwner(zipA), 'uA');
    expect(autoDriveKey, '${kAutoDrive}_uA');
    expect(lastDriveKey, '${kLastDrive}_uA');
    backupOwnerLabel = 'a/b@x.com';
    expect(backupName(at: at), isNot(contains('/')), reason: 'الإيميل ما يخرب اسم الملف');

    // الحساب ب: نسخة أ مرفوضة، والقديمة (بدون صاحب) تنسترجع
    backupOwnerUid = 'uB';
    await expectLater(restoreBackup(zipA), throwsA(isA<ForeignBackupError>()));
    expect((await restoreBackup(legacy)).damaged, 0);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('${kAutoDrive}_uA', true);
    expect(prefs.getBool(autoDriveKey), isNull, reason: 'تفعيل النسخ التلقائي لحساب أ ما يفعّله لحساب ب');

    // نفس الحساب: تنسترجع
    backupOwnerUid = 'uA';
    expect((await restoreBackup(zipA)).damaged, 0);
  });

  test('عرض النسخ: وقت واضح ونوع وصاحب، والأسماء القديمة وغير المعروفة', () {
    expect(copyLabel('نيكسا - نسخة احتياطية 2026-12-31 1152 - Abo Ali.zip'), (when: '2026/12/31 - 11:52', kind: 'ملفات', who: 'Abo Ali', label: ''));
    expect(copyLabel('$autoPrefix 2026-12-31 0805.zip'), (when: '2026/12/31 - 08:05', kind: 'ملفات، تلقائية', who: '', label: ''));
    expect(copyLabel('منصتي - نسخة احتياطية 2026-12-10 1740.zip').when, '2026/12/10 - 17:40');
    expect(copyLabel('ملف آخر.zip'), (when: null, kind: 'ملفات', who: '', label: 'ملف آخر'));
    expect(copyLabel('نيكسا - أرشيف 2026-12-31 1152.zip', archive: true).kind, 'أرشيف');
    // التسمية: الوقت والصاحب يبقيان، والاسم الذي يشبه أسماء نيكسا لا يدخل في تنظيف القديم، وفارغ = الاسم الأصلي
    final named = renamedCopy('$autoPrefix 2026-12-31 0805 - Abo Ali.zip', ' قبل/تبديل:الهاتف ');
    expect(named, 'قبل تبديل الهاتف 2026-12-31 0805 - Abo Ali.zip');
    expect(copyLabel(named), (when: '2026/12/31 - 08:05', kind: 'ملفات', who: 'Abo Ali', label: 'قبل تبديل الهاتف'));
    expect(renamedCopy(named, ''), 'نيكسا - نسخة احتياطية 2026-12-31 0805 - Abo Ali.zip');
    expect(renamedCopy(named, '$autoPrefix مهمة').startsWith(autoPrefix), isFalse);
    expect(renamedCopy('نيكسا - أرشيف 2026-12-31 1152.zip', '', archive: true, part: true), '$archivePartPrefix 2026-12-31 1152.zip');
    expect(restoredText(const RestoreResult(0, 0, {})), 'لا توجد ملفات في هذه النسخة');
    expect(restoredText(const RestoreResult(0, 1, {}, kept: 3)), contains('تالف'));
  });

  test('نسخة ثم حذف ثم استرجاع: كل ملف يرجع بنفس محتواه، والتالف داخل النسخة يُتجاوز ويُعدّ', () async {
    SharedPreferences.setMockInitialValues({'persons_v1': jsonEncode([{'id': 'p1', 'name': 'هنا'}])});
    final store = await FileStore.instance();
    final big = Uint8List.fromList([for (var i = 0; i < 3 << 20; i++) (i * 31 + (i >> 9)) & 0xFF]);
    final video = await store.add('مقطع.mp4', big);
    final text = await store.add('نص.txt', Uint8List.fromList(utf8.encode('سطر متكرر\n' * 5000)));
    final zip = await makeBackup();
    expect(await zip.length(), greaterThan(big.length), reason: 'الفيديو يُخزن كما هو');
    await store.remove(video);
    await store.remove(text);
    final r = await restoreBackup(zip);
    expect((r.added, r.damaged), (2, 0));
    // استعادة ثانية: كلها موجودة، والرسالة تقول ذلك لا «أُضيف 0 ملف»
    final twice = await restoreBackup(zip);
    expect((twice.added, twice.damaged), (0, 0));
    expect(twice.kept, greaterThanOrEqualTo(2));
    expect(restoredText(twice), allOf(contains('موجودة كلها'), isNot(contains('0 ملف'))));
    expect(restoredText(r), contains('أُضيف ملفان'));
    final back = store.files.firstWhere((f) => f.id == video.id);
    expect(await File(back.path).readAsBytes(), big);
    expect(await File(store.files.firstWhere((f) => f.id == text.id).path).readAsString(), 'سطر متكرر\n' * 5000);

    // بايت واحد تغيّر بنص الفيديو داخل النسخة: ينكشف ولا يُضاف ملف خربان، والباقي يرجع
    await store.remove(back);
    await store.remove(store.files.firstWhere((f) => f.id == text.id));
    final b = await zip.readAsBytes();
    final at = _indexOf(b, big.sublist(1 << 20, (1 << 20) + 64));
    expect(at, greaterThan(0));
    b[at + 5] ^= 0xFF;
    final bad = File('${tmp.path}/bad.zip')..writeAsBytesSync(b);
    final r2 = await restoreBackup(bad);
    expect((r2.added, r2.damaged), (1, 1));
    expect(store.files.any((f) => f.id == video.id), isFalse);
    expect(File(video.path).existsSync(), isFalse, reason: 'لا يبقى ملف ناقص');

    // مقطوعة أو ليست نسخة: رسالة عربية، ولا انهيار
    for (final x in [b.sublist(0, b.length ~/ 2), utf8.encode('مو zip'), <int>[]]) {
      final f = File('${tmp.path}/cut.zip')..writeAsBytesSync(x);
      await expectLater(restoreBackup(f), throwsA(isA<FormatException>()));
    }
    await dropSendFile(zip);
    expect(zip.existsSync(), isFalse, reason: 'النسخة المؤقتة تُحذف');
  });

  test('الإعدادات: القوالب والأشخاص تُدمج بلا مسح، وباقي الإعدادات تُؤخذ إذا لم تُضبط هنا', () async {
    SharedPreferences.setMockInitialValues({
      'persons_v1': jsonEncode([{'id': 'p1', 'name': 'الاسم هنا'}]),
      'theme_gold': false,
    });
    await restoreBackupSettings({
      'persons_v1': jsonEncode([{'id': 'p1', 'name': 'من النسخة'}, {'id': 'p2', 'name': 'سعد'}]),
      'id_templates_v1': jsonEncode([{'id': 'c1', 'name': 'قالب'}]),
      'theme_gold': true,
      'theme_mode': 2,
      'theme_glass_level': 0.8,
      'pin_hash': 'x',
    });
    final p = await SharedPreferences.getInstance();
    expect([for (final x in jsonDecode(p.getString('persons_v1')!) as List) (x as Map)['name']], ['الاسم هنا', 'سعد']);
    expect(p.getString('id_templates_v1'), contains('قالب'));
    expect(p.getBool('theme_gold'), isFalse, reason: 'ما ضبطه المستخدم هنا يبقى');
    expect(p.getInt('theme_mode'), 2);
    expect(p.getDouble('theme_glass_level'), 0.8);
    expect(p.getString('pin_hash'), isNull, reason: 'الرمز السري لا يأتي من نسخة');
    expect(mergeById('خربان', jsonEncode([{'id': 'a'}])), contains('a'));
    expect(mergeById('[]', 'خربان'), isNull);
  });
}

int _indexOf(List<int> hay, List<int> needle) {
  outer:
  for (var i = 0; i + needle.length <= hay.length; i++) {
    for (var k = 0; k < needle.length; k++) {
      if (hay[i + k] != needle[k]) continue outer;
    }
    return i;
  }
  return -1;
}
