import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nexa/core/app_trash.dart';
import 'package:nexa/core/file_store.dart';
import 'package:nexa/core/history/op_log.dart';
import 'package:nexa/core/image/duplicates.dart';
import 'package:nexa/features/image_tools/duplicates_screen.dart' show dupTrash;
import 'package:nexa/features/persons/persons_screen.dart';
import 'package:nexa/features/trash/app_trash_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/archive_ui.dart' show app, has, k, shot, size, tap, until;
import 'screens_test.dart' show loadFonts;

/// سلة مهملات نيكسا (طلب عباس 1 يناير 2027). بيانات وهمية.
void main() {
  final root = Directory.systemTemp.createTempSync('app_trash');
  late FileStore store;
  late AppTrash trash;
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    for (final ch in ['plugins.flutter.io/path_provider', 'plugins.flutter.io/path_provider_windows']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(ch), (_) async => root.path);
    }
    await loadFonts();
    store = await FileStore.instance();
    trash = await AppTrash.instance();
  });
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await trash.purge(await trash.items());
  });

  Uint8List bytes(String s) => Uint8List.fromList(utf8.encode(s));

  test('الملف المحذوف يبقى في السلة بعد إغلاق البرنامج، ويرجع نفسه باسمه ومحتواه ورقمه', () async {
    final a = await store.add('كشف الرواتب.txt', bytes('أ' * 300)), b = await store.add('قائمة.txt', bytes('ب'));
    await store.removeAll([a, b]);
    expect(store.files.any((f) => f.id == a.id || f.id == b.id), isFalse);
    expect(File(a.path).existsSync(), isFalse);
    // كأن البرنامج أُغلق وفُتح: يُقرأ من القرص من جديد
    final again = AppTrash(Directory(trash.dir.path)), l = await again.items();
    expect({for (final i in l) i.title}, {'كشف الرواتب.txt', 'قائمة.txt'});
    expect(l.first.daysLeft(), AppTrash.keepDays);
    expect(await store.restoreItems(again, [l.firstWhere((i) => i.id == a.id)]), (1, 0));
    final back = store.files.firstWhere((f) => f.id == a.id);
    expect((back.name, File(back.path).readAsStringSync()), ('كشف الرواتب.txt', 'أ' * 300));
    expect([for (final i in await again.items()) i.title], ['قائمة.txt']);
    // زر «تراجع» بعد الحذف
    expect(await store.putBack([b]), 1);
    expect(await again.items(), isEmpty);
    await store.removeAll([a, b]);
  });

  test('رقمه رجع من نسخة احتياطية قبل استرجاعه: يبقى الاثنان، ولا يُكتب أحدهما فوق الآخر', () async {
    final a = await store.add('عقد.txt', bytes('الأصل'));
    await store.removeAll([a]);
    File(a.path).writeAsStringSync('ملف آخر في المكان نفسه');
    expect(await store.restoreItems(trash, await trash.items()), (1, 0));
    expect(File(a.path).readAsStringSync(), 'ملف آخر في المكان نفسه');
    final back = store.files.firstWhere((f) => f.name == 'عقد.txt');
    expect(File(back.path).readAsStringSync(), 'الأصل');
    await store.remove(back);
  });

  test('بعد 30 يوماً يُحذف وحده، وقبلها لا', () async {
    final a = await store.add('قديم.txt', bytes('x'));
    await store.removeAll([a]);
    expect(await trash.sweep(DateTime.now().add(const Duration(days: 29))), 0);
    expect(await trash.items(), hasLength(1));
    expect(await trash.sweep(DateTime.now().add(const Duration(days: 31))), 1);
    expect((await trash.items()).length, 0);
    expect(trash.dir.listSync().where((e) => e.path.endsWith('.txt')), isEmpty);
  });

  test('انقطاع أثناء الحذف، وفهرس تالف، وعشرون حذفاً معاً: لا يضيع شيء', () async {
    final l = [for (var i = 0; i < 20; i++) await store.add('م$i.txt', bytes('محتوى $i'))];
    await Future.wait([for (final f in l) store.removeAll([f])]);
    expect(await trash.items(), hasLength(20));
    // سُجّل في السلة ولم يُنقل ملفه: لا يظهر محذوفاً
    await trash.put([TrashItem(id: 'x', type: 'file', title: 'لم يصل', at: DateTime.now(), data: const {}, file: 'none.txt')]);
    expect((await trash.items()).any((i) => i.id == 'x'), isFalse);
    File('${trash.dir.path}${Platform.pathSeparator}index.json').writeAsStringSync('تالف{');
    expect(await trash.items(), hasLength(20), reason: 'من النسخة السابقة للفهرس');
    expect(await store.restoreItems(trash, await trash.items()), (20, 0));
    for (final (i, f) in l.indexed) {
      expect(File(f.path).readAsStringSync(), 'محتوى $i');
    }
    await store.removeAll(l);
  });

  testWidgets('الشاشة: ملف وشخص وسجل وصورة مكررة، استرجاع كل نوع إلى مكانه، وحذف نهائي بتأكيد أحمر، وإفراغ', (t) async {
    size(t, const Size(412, 1100));
    late String imgPath;
    await t.runAsync(() async {
      final f = await store.add('تقرير.txt', bytes('تقرير'));
      await store.removeAll([f]);
      final p = Person(id: '7', name: 'شخص تجريبي', stat: '123');
      await personsToTrash([p]);
      final log = await OpLog.instance(), e = await log.add('تحويل تجريبي', const []);
      await trash.put([TrashItem(id: 'log_1', type: 'log', title: 'عملية واحدة من السجل', at: DateTime.now(), data: {'entries': [e.toJson()]})]);
      await log.removeIds({e.id});
      imgPath = '${root.path}${Platform.pathSeparator}صورة.jpg';
      File(imgPath).writeAsBytesSync(img.encodeJpg(img.Image(width: 20, height: 20)));
      await (await dupTrash()).put(DupFile(imgPath, 500, DateTime(2026)));
    });
    await t.pumpWidget(app(const AppTrashScreen()));
    await until(t, () => has(k('trash_person_7')), 'السلة');
    expect(has(find.textContaining('يُحذف نهائياً بعد 30 يوماً')), isTrue);
    await shot(t, 'app_trash');
    await tap(t, 'trash_kind_person');
    expect(has(k('trash_log_1')), isFalse);
    await tap(t, 'trash_back_person_7');
    await until(t, () => has(k('trash_log_1')) && !has(k('trash_person_7')), 'رجع الشخص');
    expect((await t.runAsync(loadPersons))!.single.name, 'شخص تجريبي');
    await tap(t, 'trash_back_log_1');
    await until(t, () => !has(k('trash_log_1')), 'رجع السجل');
    expect((await t.runAsync(() async => (await OpLog.instance()).entries()))!.any((e) => e.title == 'تحويل تجريبي'), isTrue);
    final dup = find.byWidgetPredicate((w) => w is IconButton && w.key is ValueKey && '${(w.key! as ValueKey).value}'.startsWith('trash_back_dup_'));
    await t.tap(dup);
    await until(t, () => !has(dup), 'رجعت الصورة');
    expect(File(imgPath).existsSync(), isTrue);
    // النهائي: الإلغاء لا يحذف
    await tap(t, 'trash_empty');
    await shot(t, 'app_trash_empty');
    await tap(t, 'danger_no');
    expect((await t.runAsync(trash.items))!, hasLength(1));
    await tap(t, 'trash_empty');
    await tap(t, 'trash_purge_yes');
    await until(t, () => has(find.text('السلة فارغة')), 'الإفراغ');
    expect((await t.runAsync(trash.items))!, isEmpty);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 10));
  });
}
