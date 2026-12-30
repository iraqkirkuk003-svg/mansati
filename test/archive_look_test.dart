import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/app_state.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:nexa/features/archive/archive_screen.dart';
import 'package:nexa/glass.dart';
import 'package:nexa/surfaces.dart';
import 'package:nexa/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'accounts_test.dart' show FakeAccounts;
import 'screens_test.dart' show loadFonts;

/// شاشة الأرشفة بالشكل الفحمي (ليلي ونهاري) كما في التصميم المختار، وبباقي الأشكال، على أحجام الهواتف واللابتوب:
/// صورة لكل حالة، ولا شيء يخرج عن الشاشة، والقسم ينطوي وينفتح، وكل زر بمكانه.
void main() {
  late Directory tmp;
  final key = GlobalKey();
  setUpAll(() async {
    await loadFonts();
    tmp = Directory.systemTemp.createTempSync('nexa_look');
    for (final ch in ['plugins.flutter.io/path_provider', 'plugins.flutter.io/path_provider_windows']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(ch), (call) async => tmp.path);
    }
  });
  tearDown(ArchiveCtx.close);

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 12; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
      await t.pump(const Duration(milliseconds: 120));
    }
  }

  Future<void> shot(WidgetTester t, String name) async {
    final rb = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await t.runAsync(() => rb.toImage(pixelRatio: 1.5));
    final bytes = await t.runAsync(() => image!.toByteData(format: ui.ImageByteFormat.png));
    final out = Directory('build/test_out/responsive')..createSync(recursive: true);
    File('${out.path}/look_$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  }

  testWidgets('الأرشفة بالشكل الفحمي وباقي الأشكال', timeout: const Timeout(Duration(minutes: 5)), (t) async {
    addTearDown(t.view.reset);
    t.view.devicePixelRatio = 1;
    final overflows = <String>[];
    final old = FlutterError.onError;
    var where = '';
    FlutterError.onError = (d) {
      final m = d.exceptionAsString();
      if (m.contains('overflowed')) overflows.add('$where: ${m.split('\n').first}');
    };
    addTearDown(() => FlutterError.onError = old);

    SharedPreferences.setMockInitialValues({'onboarded': true});
    final state = AppState(await SharedPreferences.getInstance());
    await t.runAsync(() async {
      state.initAccounts(backend: FakeAccounts());
      await state.accounts!.register('saad@example.com', 'pass12345', name: 'سعد حسن');
      state.applyAccount();
      final c = await ArchiveCtx.open('${tmp.path}${Platform.pathSeparator}الأرشفة والترحيل');
      final s = c.store;
      final y = s.addYear(2026);
      final a = s.addSection(y.id, 'الإدارة');
      for (final (n, x) in const [
        ('١/٢/١', 'نقل وتعيين الضباط'),
        ('٢/٢/١', 'نقل وتعيين المراتب'),
        ('٢/١٩/١', 'الإجازات للمراتب'),
        ('٢/٢١/١', 'التقارير واللجان الطبية للمراتب'),
        ('٣/١٠٥/٢٢١', 'إضبارة باسم طويل جداً حتى ينزل على سطرين ولا يتداخل مع زر التعديل'),
      ]) {
        s.addFolder(a.id, x, n);
      }
      await s.addDoc(s.folders.first, DocKind.outgoing, const [], number: '7', date: '2026/12/01', subject: 'كتاب تجريبي', unit: 'و');
      await s.save();
    });

    for (final (tag, b, warm, gold) in const [
      ('gold', Brightness.dark, false, true),
      ('goldLight', Brightness.light, false, true),
      ('dark', Brightness.dark, false, false),
      ('light', Brightness.light, false, false),
      ('khaki', Brightness.light, true, false),
    ]) {
      for (final (dev, size) in const [('tiny', Size(320, 640)), ('phone', Size(412, 915)), ('laptop', Size(1366, 768))]) {
        where = '$tag/$dev';
        t.view.physicalSize = size;
        final colors = glassColors(dark: b == Brightness.dark, warm: warm, gold: gold);
        await t.pumpWidget(RepaintBoundary(
          key: key,
          child: AppScope(
            state: state,
            child: MaterialApp(
              key: ValueKey(where),
              debugShowCheckedModeBanner: false,
              theme: applyGlass(buildTheme(b, warm: warm, gold: gold), 0.55, colors),
              builder: (c, child) => Directionality(textDirection: TextDirection.rtl, child: GlassBackdrop(child: child!)),
              home: const Scaffold(),
            ),
          ),
        ));
        t.state<NavigatorState>(find.byType(Navigator).first).push(MaterialPageRoute<void>(builder: (_) => const ArchiveScreen()));
        await settle(t);
        expect(find.byKey(const Key('archive_year_2026')), findsOneWidget, reason: where);
        expect(find.byKey(const Key('archive_account')), findsOneWidget, reason: where);
        final el = t.element(find.byKey(const Key('archive_year_summary')));
        expect(Surfaces.of(el).gold, gold, reason: 'أسطح الفحمي للشكل الفحمي فقط: $where');
        await shot(t, '${tag}_$dev');
        if (dev == 'phone') {
          // القسم ينطوي وينفتح
          final sec = find.byKey(const Key('archive_section_الإدارة'));
          expect(find.byKey(const Key('archive_folder_١/٢/١')), findsOneWidget);
          await t.tap(sec);
          await settle(t);
          expect(find.byKey(const Key('archive_folder_١/٢/١')), findsNothing, reason: 'ينطوي');
          await t.tap(sec);
          await settle(t);
          expect(find.byKey(const Key('archive_folder_١/٢/١')), findsOneWidget, reason: 'ينفتح');
          // البحث يفتح القسم على المطابق فقط
          await t.enterText(find.byKey(const Key('archive_search')), 'الاجازات');
          await settle(t);
          expect(find.text('الإجازات للمراتب'), findsOneWidget);
          expect(find.text('نقل وتعيين الضباط'), findsNothing);
          await t.enterText(find.byKey(const Key('archive_search')), '');
          await settle(t);
          await t.drag(find.byType(ListView).first, const Offset(0, -900));
          await settle(t);
          await shot(t, '${tag}_${dev}_end');
        }
      }
    }
    FlutterError.onError = old;
    expect(overflows, isEmpty, reason: overflows.toSet().join('\n'));
  });
}
