import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_transfer.dart' show archiveFolderName;
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:nexa/features/archive/archive_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// الشاشة الرئيسية للأرشفة خطوة خطوة مثل المستخدم: تنفتح من المجلد المحفوظ، «توحيد اسم المجلد»،
/// المجلد الي تغيّر اسمه من مدير الملفات ينلگه (وما ينسوى أرشيف فارغ)، والنسخ اليومية تنفتح. بيانات وهمية.
void main() {
  late Directory docs;
  final sep = Platform.pathSeparator;
  setUp(() {
    docs = Directory.systemTemp.createTempSync('screen_flow');
    for (final ch in ['plugins.flutter.io/path_provider', 'plugins.flutter.io/path_provider_windows']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(ch), (call) async => docs.path);
    }
  });
  tearDown(ArchiveCtx.close);

  Future<void> until(WidgetTester t, bool Function() ok, {int max = 1500}) async {
    for (var i = 0; i < max && !ok(); i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  bool has(Finder f) => f.evaluate().isNotEmpty;

  /// كل النصوص الظاهرة (للتشخيص إذا الخطوة فشلت).
  String screen() => [for (final e in find.byType(Text).evaluate()) (e.widget as Text).data ?? (e.widget as Text).textSpan?.toPlainText() ?? ''].join(' ‖ ');

  /// أرشيف وهمي بمجلد [root]: سنة، قسم، اضبارة، وكتاب معتمد بصورة.
  Future<String> make(String root) async {
    final s = await ArchiveStore.open(Directory(root));
    final f = s.addFolder(s.addSection(s.addYear(2026).id, 'الإدارة').id, 'التعاميم التجريبية', '45/2');
    final p = File('${docs.path}${sep}p.jpg')..writeAsBytesSync([5, 5, 5]);
    final d = await s.addDoc(f, DocKind.outgoing, [p], number: '812', date: '2026/12/01', subject: 'م', unit: 'و');
    s.approve(d);
    await s.save();
    return d.id;
  }

  Future<void> openScreen(WidgetTester t) async {
    await t.pumpWidget(const MaterialApp(home: ArchiveScreen()));
    await until(t, () => has(find.byKey(const Key('archive_year_2026'))));
    expect(find.byKey(const Key('archive_year_2026')), findsOneWidget, reason: 'الأرشيف انفتح: ${screen()}');
  }

  testWidgets('«توحيد اسم المجلد»: «أرشيف نيكسا» يصير «الأرشفة والترحيل» ويه كل شغله، والبرنامج يتذكر المكان', (t) async {
    t.view.physicalSize = const Size(412, 915);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final old = '${docs.path}${sep}أرشيف نيكسا';
    final id = (await t.runAsync(() => make(old)))!;
    SharedPreferences.setMockInitialValues({'archive_root': old});
    await openScreen(t);
    expect(find.textContaining('التعاميم التجريبية'), findsWidgets);
    await t.tap(find.byKey(const Key('archive_menu')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('archive_menu_unify')), findsOneWidget, reason: 'الاسم مو الثابت: الزر يبين');
    await t.ensureVisible(find.byKey(const Key('archive_menu_unify')));
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.byKey(const Key('archive_menu_unify')));
    await until(t, () => has(find.byKey(const Key('archive_unify_go'))));
    expect(find.byKey(const Key('archive_unify_go')), findsOneWidget, reason: 'نافذة التوحيد: ${screen()}');
    await t.tap(find.byKey(const Key('archive_unify_go')));
    final target = '${docs.path}$sep$archiveFolderName';
    // ينتظر لحد ما الشاشة تكمل الفتح بالمكان الجديد (رسالة النجاح)
    await until(t, () => has(find.textContaining('أصبح اسم المجلد')) && has(find.byKey(const Key('archive_year_2026'))));
    expect(find.textContaining('أصبح اسم المجلد'), findsOneWidget, reason: screen());
    expect(ArchiveCtx.current!.store.root.path, target);
    expect(Directory(old).existsSync(), isFalse, reason: 'القديم انتقل (ما بقى نسختين)');
    final s = ArchiveCtx.current!.store;
    final d = s.docs.single;
    expect(d.id, id);
    expect(await t.runAsync(() => s.pageBytes(d.pages.single)), [5, 5, 5], reason: 'الصورة انتقلت وياه');
    expect((await SharedPreferences.getInstance()).getString('archive_root'), target);
    // الاسم صار الثابت: الزر ما يبين
    await t.tap(find.byKey(const Key('archive_menu')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('archive_menu_unify')), findsNothing, reason: 'المجلد: ${ArchiveCtx.current!.store.root.path}');
    // النسخ اليومية تنفتح
    await t.ensureVisible(find.byKey(const Key('archive_menu_versions')));
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.byKey(const Key('archive_menu_versions')));
    await until(t, () => has(find.text('النسخ اليومية (آخر 30 يوماً)')));
    expect(find.text('النسخ اليومية (آخر 30 يوماً)'), findsOneWidget);
    for (var i = 0; i < 12; i++) {
      await t.pump(const Duration(seconds: 1));
    }
  });

  testWidgets('المجلد تغيّر اسمه من مدير الملفات: الشاشة تلگاه وتفتحه، وما تسوي أرشيف فارغ بالمكان القديم', (t) async {
    t.view.physicalSize = const Size(412, 915);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final old = '${docs.path}$sep$archiveFolderName';
    await t.runAsync(() => make(old));
    SharedPreferences.setMockInitialValues({'archive_root': old});
    final renamed = '${docs.path}${sep}أرشيفي';
    await t.runAsync(() async => Directory(old).renameSync(renamed));
    await openScreen(t);
    expect(Directory(old).existsSync(), isFalse, reason: 'ما انسوى أرشيف فارغ');
    expect(ArchiveCtx.current!.store.root.absolute.path, Directory(renamed).absolute.path);
    expect(ArchiveCtx.current!.store.docs.length, 1);
    expect(find.textContaining('التعاميم التجريبية'), findsWidgets);
    for (var i = 0; i < 12; i++) {
      await t.pump(const Duration(seconds: 1));
    }
  });

  testWidgets('المجلد انمسح وماكو نسخة: الشاشة ما تسوي أرشيف فارغ، وتنفتح شاشة البداية', (t) async {
    t.view.physicalSize = const Size(412, 915);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final old = '${docs.path}$sep$archiveFolderName';
    SharedPreferences.setMockInitialValues({'archive_root': old});
    await t.pumpWidget(const MaterialApp(home: ArchiveScreen()));
    await until(t, () => has(find.byKey(const Key('archive_move_in'))));
    expect(find.byKey(const Key('archive_move_in')), findsOneWidget, reason: 'شاشة البداية');
    expect(Directory(old).existsSync(), isFalse);
    expect(ArchiveCtx.current, isNull);
    for (var i = 0; i < 12; i++) {
      await t.pump(const Duration(seconds: 1));
    }
  });
}
