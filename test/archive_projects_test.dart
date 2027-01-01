import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/folder_refs.dart';
import 'package:nexa/core/archive/manual_doc.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:nexa/features/archive/archive_screen.dart';
import 'package:nexa/features/archive/archive_transfer_ui.dart' show debugPickProject;
import 'package:nexa/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'screens_test.dart' show loadFonts;

/// المشاريع: مشروع جديد مستقل، التنقل بينها، جلب مشروع من أي مكان، ورجوع المشروع بعد حذف البرنامج. بيانات وهمية.
void main() {
  final sep = Platform.pathSeparator;
  late Directory docs;
  Finder k(String x) => find.byKey(Key(x));
  bool has(Finder f) => f.evaluate().isNotEmpty;

  Future<void> until(WidgetTester t, bool Function() ok, String why, {int max = 400}) async {
    final clock = Stopwatch()..start(); // جهاز الفحص البطيء يأخذ وقته: دقيقة على الأقل قبل الحكم
    for (var i = 0; (i < max || clock.elapsed < const Duration(seconds: 60)) && !ok(); i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await t.pump(const Duration(milliseconds: 60));
    }
    expect(ok(), isTrue, reason: '$why | ${[for (final e in find.byType(Text).evaluate()) (e.widget as Text).data].whereType<String>().join(' ‖ ')}');
  }

  Future<void> tap(WidgetTester t, String key) async {
    await until(t, () => has(k(key)), 'زر $key');
    await t.ensureVisible(k(key).first);
    await t.pump(const Duration(milliseconds: 350));
    await t.tap(k(key).first);
    await t.pump(const Duration(milliseconds: 60));
    await t.pump(const Duration(milliseconds: 400));
  }

  Future<void> fill(String root, String number, {bool keep = true}) async {
    final c = await ArchiveCtx.open(root);
    final s = c.store..ownUnit = 'الفوج التجريبي';
    final y = s.addYear(2027), f = s.addFolder(s.addSection(y.id, 'الإدارة').id, 'التعاميم', '1/47');
    await addManualDoc(s, f, DocKind.incoming, number: number, date: '2027/1/2', subject: 'كتاب $number', unit: 'اللواء التجريبي');
    await c.commit(registers: s.folders);
    if (!keep) ArchiveCtx.close();
  }

  List<String> numbers() => [for (final d in ArchiveCtx.current!.store.docs) d.number];
  final app = MaterialApp(theme: buildTheme(Brightness.light, gold: true), builder: (_, c) => Directionality(textDirection: TextDirection.rtl, child: c!), home: const ArchiveScreen());

  setUpAll(loadFonts);
  setUp(() {
    docs = Directory.systemTemp.createTempSync('proj');
    for (final ch in ['plugins.flutter.io/path_provider', 'plugins.flutter.io/path_provider_windows']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(ch), (_) async => docs.path);
    }
    SharedPreferences.setMockInitialValues({});
  });
  tearDown(() {
    debugPickProject = null;
    ArchiveCtx.close();
  });

  testWidgets('مشروع جديد ثم الرجوع إلى الأول، ثم جلب مشروع من قرص مستقلاً: كل مشروع بوثائقه والأصل لا يتغير', (t) async {
    t.view.physicalSize = const Size(412, 1600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final disk = Directory.systemTemp.createTempSync('usb');
    await t.runAsync(() async {
      await fill('${disk.path}$sepمشروع القرص', '900', keep: false);
      await fill('${docs.path}$sepالأرشفة والترحيل', '100');
    });
    final src = File('${disk.path}$sepمشروع القرص$sep.nexa_archive${sep}archive.json');
    final before = src.readAsStringSync();
    await t.pumpWidget(app);
    await until(t, () => has(k('archive_quick_add')), 'الأرشيف');
    expect(numbers(), ['100']);

    await tap(t, 'archive_menu');
    await tap(t, 'archive_menu_projects');
    await tap(t, 'project_new');
    await until(t, () => has(k('project_create')), 'مشروع جديد');
    await tap(t, 'project_create');
    expect(has(k('project_error')), isTrue, reason: 'بلا اسم');
    await t.enterText(k('project_name'), 'أرشيف ثانٍ');
    await tap(t, 'project_create');
    await until(t, () => has(k('setup_go')), 'بداية مشروع جديد');
    expect(numbers(), isEmpty);
    expect(ArchiveCtx.current!.store.root.path, endsWith('أرشيف ثانٍ'));
    await until(t, () => folderRefsOf(ArchiveCtx.current!.store).isNotEmpty, 'المراجع من المشروع الأول');
    await until(t, () => !has(find.byType(CircularProgressIndicator)), 'انتهى الإنشاء');
    await t.pump(const Duration(milliseconds: 400));
    expect(ArchiveCtx.current!.store.ownUnit, isNotEmpty);

    await tap(t, 'archive_menu');
    await tap(t, 'archive_menu_projects');
    await tap(t, 'project_الأرشفة والترحيل');
    await until(t, () => has(k('archive_quick_add')), 'الرجوع إلى الأول');
    expect(numbers(), ['100']);

    debugPickProject = () async => disk.path; // المجلد الذي فوق المشروع
    await tap(t, 'archive_menu');
    await tap(t, 'archive_menu_projects');
    await tap(t, 'project_bring');
    await tap(t, 'bring_apart');
    await until(t, () => has(k('archive_ask_field')), 'اسم المجلوب');
    await t.enterText(k('archive_ask_field'), 'من القرص');
    await tap(t, 'archive_ask_ok');
    await tap(t, 'move_in_folder');
    await tap(t, 'move_in_pick');
    await tap(t, 'move_in_go');
    await until(t, () => has(find.text('حسناً')) && find.textContaining('نُقل الأرشيف').evaluate().isNotEmpty, 'النتيجة');
    await t.tap(find.text('حسناً'));
    await until(t, () => !has(find.text('حسناً')) && has(k('archive_quick_add')), 'المشروع المجلوب');
    expect(numbers(), ['900']);
    expect(ArchiveCtx.current!.store.root.path, endsWith('من القرص'));
    expect(src.readAsStringSync(), before, reason: 'الأصل في القرص لم يتغير');
    final first = await t.runAsync(() => ArchiveStore.open(Directory('${docs.path}$sepالأرشفة والترحيل')));
    expect(first!.docs.single.number, '100', reason: 'المشروع الأول كما هو');
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  });

  testWidgets('حُذف البرنامج ونُصّب من جديد (الإعدادات ممسوحة): يعثر على المشروع ويفتحه وحده', (t) async {
    await t.runAsync(() => fill('${docs.path}$sepالأرشفة والترحيل', '100', keep: false));
    SharedPreferences.setMockInitialValues({});
    await t.pumpWidget(app);
    await until(t, () => has(k('archive_quick_add')), 'المشروع رجع');
    expect(numbers(), ['100']);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  });
}
