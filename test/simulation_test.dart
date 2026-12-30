import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/app_state.dart';
import 'package:nexa/core/checker/checker.dart';
import 'package:nexa/core/tables/table_source.dart';
import 'package:image/image.dart' as img;
import 'package:nexa/features/checker/checker_screen.dart';
import 'package:nexa/features/ids/scanner_screen.dart';
import 'package:nexa/main.dart';
import 'package:nexa/features/search/search_screen.dart';
import 'package:nexa/screens/home_screen.dart';
import 'package:nexa/screens/settings_screen.dart';
import 'package:nexa/sections.dart';
import 'package:nexa/theme.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// محاكاة كاملة: نفتح كل قسم من الشاشة الرئيسية (هاتف ولابتوب، داكن وفاتح)،
/// ونتأكد ما يصير أي خطأ أو نص طالع برا الشاشة، ونمشي خطوات المدقق.

class _FakePath extends PathProviderPlatform with MockPlatformInterfaceMixin {
  final _dir = Directory.systemTemp.createTempSync('mansati_test');
  @override
  Future<String?> getApplicationSupportPath() async => _dir.path;
  @override
  Future<String?> getApplicationDocumentsPath() async => _dir.path;
  @override
  Future<String?> getTemporaryPath() async => _dir.path;
}

Future<void> _fonts() async {
  final t = FontLoader('IBMPlexArabic');
  for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
    t.addFont(Future.value(ByteData.sublistView(File('assets/fonts/IBMPlexSansArabic-$w.ttf').readAsBytesSync())));
  }
  await t.load();
  final n = FontLoader('NotoNaskh');
  for (final w in ['Regular', 'Bold']) {
    n.addFont(Future.value(ByteData.sublistView(File('assets/fonts/NotoNaskhArabic-$w.ttf').readAsBytesSync())));
  }
  await n.load();
  final icons = File('${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  if (icons.existsSync()) {
    final l = FontLoader('MaterialIcons')..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())));
    await l.load();
  }
}

final _key = GlobalKey();
final _out = Directory('build/test_out/screens');

Future<void> _shot(WidgetTester tester, String name) async {
  final rb = _key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await tester.runAsync(() => rb.toImage(pixelRatio: 1));
  final bytes = await tester.runAsync(() => image!.toByteData(format: ui.ImageByteFormat.png));
  _out.createSync(recursive: true);
  File('${_out.path}/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
}

TableFile _load(String n) => loadTableFile(n, File('test/fixtures/$n').readAsBytesSync());

void main() {
  setUpAll(() async {
    PathProviderPlatform.instance = _FakePath();
    await _fonts();
  });

  final titles = [
    for (var i = 0; i < sectionGroups.length; i++)
      for (final s in sectionGroups[i].sections) (i, s.title),
  ];

  for (final size in [const Size(390, 844), const Size(1280, 800)]) {
    for (final mode in [ThemeMode.dark, ThemeMode.light]) {
      final tag = '${size.width < 600 ? 'phone' : 'laptop'}_${mode.name}';
      testWidgets('فتح كل الأقسام ($tag)', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        SharedPreferences.setMockInitialValues({'onboarded': true, 'theme_mode': mode.index});
        final prefs = await SharedPreferences.getInstance();
        await tester.pumpWidget(RepaintBoundary(key: _key, child: MansatiApp(state: AppState(prefs))));
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('الإصدار تجريبي'), findsOneWidget, reason: 'رقم الإصدار بالرئيسية');
        var sheet = -1;
        for (final (si, t) in titles) {
          // نفتح ورقة المجموعة من الأوراق الي تحت (مثل الإكسل)
          if (si != sheet) {
            await tester.tap(find.byKey(Key('sheet_$si')));
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 400));
            sheet = si;
            expect(find.text(sectionGroups[si].title), findsWidgets, reason: 'ورقة ${sectionGroups[si].title}');
          }
          // نضغط بطاقة القسم نفسها (مو عنوان المجموعة الي ممكن يحمل نفس الاسم)
          final finder = find.descendant(of: find.byType(Card), matching: find.text(t));
          if (finder.evaluate().isEmpty) {
            await tester.scrollUntilVisible(finder, 150,
                scrollable: find.descendant(of: find.byType(PageView), matching: find.byType(Scrollable)).at(1));
          }
          expect(finder, findsWidgets, reason: 'القسم $t ما موجود بالرئيسية');
          // نجيب القسم لنص الشاشة حتى ما ينغطى بالشريط العلوي
          Scrollable.ensureVisible(tester.element(finder.first), alignment: 0.5);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));
          await tester.tap(finder.first);
          await tester.pump(const Duration(milliseconds: 500));
          await tester.pump(const Duration(milliseconds: 500));
          expect(tester.takeException(), isNull, reason: 'خطأ بقسم $t');
          await _shot(tester, '${tag}_${titles.indexWhere((x) => x.$2 == t).toString().padLeft(2, '0')}');
          // القسم المدموج: نفتح كل تبويب بيه ونتأكد ينبني بدون خطأ وبشاشته الصح
          final sec = sectionGroups[si].sections.firstWhere((x) => x.title == t);
          if (sec.tabs.isNotEmpty) {
            expect(find.byType(SectionHub), findsOneWidget, reason: '$t لازم ينفتح كتبويبات');
            for (var j = 0; j < sec.tabs.length; j++) {
              await tester.tap(find.byKey(Key('hub_tab_$j')));
              await tester.pump();
              await tester.pump(const Duration(milliseconds: 400));
              expect(tester.takeException(), isNull, reason: 'خطأ بتبويب ${sec.tabs[j]} داخل $t');
              expect(find.byType(pageFor(sec.tabs[j]).runtimeType, skipOffstage: true), findsWidgets,
                  reason: 'تبويب ${sec.tabs[j]} ما ظهر');
              await _shot(tester, '${tag}_${titles.indexWhere((x) => x.$2 == t).toString().padLeft(2, '0')}_tab$j');
            }
          } else {
            expect(find.byType(SectionHub), findsNothing);
          }
          // رجوع للرئيسية
          final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
          expect(nav.canPop(), isTrue, reason: 'قسم $t ما انفتح');
          nav.pop();
          await tester.pump(const Duration(milliseconds: 500));
          await tester.pump(const Duration(milliseconds: 500));
        }
        // البحث الشامل من شريط البحث بالرئيسية
        await tester.tap(find.byKey(const Key('sheet_0')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        // الورقة الأولى ممكن تبقى نازلة لتحت بعد فتح أقسامها: نرجع لفوك لحد ما يبين شريط البحث
        final hero = find.byKey(const Key('hero_search'));
        final up = find.descendant(of: find.byType(PageView), matching: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down)).hitTestable();
        for (var k = 0; k < 40 && hero.hitTestable().evaluate().isEmpty && up.evaluate().isNotEmpty; k++) {
          await tester.drag(up.first, const Offset(0, 300));
          await tester.pump(const Duration(milliseconds: 100));
        }
        await tester.tap(hero.hitTestable().first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        expect(tester.takeException(), isNull);
        expect(find.byType(SearchScreen), findsOneWidget, reason: 'البحث الشامل ما انفتح من الرئيسية');
        tester.state<NavigatorState>(find.byType(Navigator).first).pop();
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.byType(SearchScreen), findsNothing, reason: 'الرجوع من البحث');
        // الإعدادات
        await tester.tap(find.byTooltip('الإعدادات'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        expect(tester.takeException(), isNull);
        expect(find.byType(SettingsScreen), findsOneWidget, reason: 'الإعدادات ما انفتحت');
        expect(find.textContaining('الإصدار تجريبي'), findsWidgets, reason: 'رقم الإصدار بأعلى الإعدادات');
        await _shot(tester, '${tag}_settings');
      });
    }
  }

  testWidgets('محاكاة المدقق: الإعداد ← النتائج', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final refs = [_load('ref.xlsx')];
    final targets = [_load('target.xlsx'), _load('legacy.xls'), _load('target.docx')];
    CheckOptions? got;
    await tester.pumpWidget(RepaintBoundary(
      key: _key,
      child: MaterialApp(
        theme: buildTheme(Brightness.dark),
        builder: (c, w) => Directionality(textDirection: TextDirection.rtl, child: w!),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () async {
                  got = await Navigator.push<CheckOptions>(
                    context,
                    MaterialPageRoute(builder: (_) => CheckSetupScreen(refs: refs, targets: targets)),
                  );
                },
                child: const Text('افتح'),
              ),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('افتح'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await _shot(tester, 'checker_setup');
    // الرقم الإحصائي مختار تلقائياً، نضيف الاسم كحقل مطابقة ثاني ثم نشيله
    expect(find.widgetWithText(FilterChip, 'الرقم الاحصائي'), findsWidgets);
    await tester.tap(find.widgetWithText(FilterChip, 'الاسم الثلاثي').first);
    await tester.pump();
    expect(find.textContaining('يجب أن تتطابق كلها معاً'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilterChip, 'الاسم الثلاثي').first);
    await tester.pump();
    // نشيل الرقم الإحصائي: لازم يطلع سبب واضح والزر يتعطل
    await tester.tap(find.widgetWithText(FilterChip, 'الرقم الاحصائي').first);
    await tester.pump();
    expect(find.text('اختر حقل المطابقة في الخطوة ٢ (مثلاً الرقم الإحصائي)'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byWidgetPredicate((w) => w is FilledButton).last).onPressed, isNull);
    await tester.tap(find.widgetWithText(FilterChip, 'الرقم الاحصائي').first);
    await tester.pump();
    expect(find.text('اختر حقل المطابقة في الخطوة ٢ (مثلاً الرقم الإحصائي)'), findsNothing);
    await tester.tap(find.text('دقّق'));
    await tester.pumpAndSettle();
    expect(got, isNotNull);
    expect(got!.keyFields, ['stat']);
    expect(got!.compareFields, containsAll(['name', 'rank']));

    final report = runCheck(refs, targets, options: got!);
    expect(report.sheets.where((s) => s.keyField == 'stat').length, 3); // إكسل + xls + وورد
    await tester.pumpWidget(RepaintBoundary(
      key: _key,
      child: MaterialApp(
        theme: buildTheme(Brightness.dark),
        builder: (c, w) => Directionality(textDirection: TextDirection.rtl, child: w!),
        home: CheckResultsScreen(report: report, refs: refs),
      ),
    ));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await _shot(tester, 'checker_results');
    expect(find.textContaining('مختلف ('), findsOneWidget);
    await tester.tap(find.byType(ExpansionTile).first);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await _shot(tester, 'checker_results_open');
  });

  testWidgets('محاكاة: مطابقة على عدة حقول ← زر المطابقة على الرقم الإحصائي بس', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final refs = [_load('ref.xlsx')];
    final targets = [_load('target.xlsx'), _load('legacy.xls'), _load('target.docx')];
    CheckReport rerun(List<String> keys) => runCheck(refs, targets, options: CheckOptions(keyFields: keys));
    final composite = rerun(['stat', 'name', 'rank']);
    final changed = composite.sheets.fold<int>(0, (a, s) => a + s.count(RowStatus.diff));
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.dark),
      builder: (c, w) => Directionality(textDirection: TextDirection.rtl, child: w!),
      home: CheckResultsScreen(report: composite, refs: refs, rerunWith: (k) async => rerun(k)),
    ));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final btn = find.textContaining('طابق على الرقم الإحصائي فقط');
    expect(btn, findsOneWidget);
    await tester.tap(btn);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    // بعد إعادة التدقيق: يطلع زر التطبيق والفروقات أكثر من قبل
    expect(btn, findsNothing);
    expect(find.text('طبّق التصحيحات'), findsOneWidget);
    expect(find.text('ماذا تريد أن تأخذ من المرجع وتطبّقه على الملفات؟'), findsOneWidget);
    final single = rerun(['stat']);
    expect(single.sheets.fold<int>(0, (a, s) => a + s.count(RowStatus.diff)), greaterThan(changed));
  });

  testWidgets('آخر سطر بالإعدادات ما ينغطى بشريط التنقل السفلي', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(bottom: 48);
    tester.view.viewPadding = const FakeViewPadding(bottom: 48);
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({'onboarded': true});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(MansatiApp(state: AppState(prefs)));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byTooltip('الإعدادات'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    final last = find.text('الإصدار تجريبي');
    await tester.scrollUntilVisible(last, 300, scrollable: find.byType(Scrollable).last);
    await tester.drag(find.byType(Scrollable).last, const Offset(0, -2000));
    await tester.pump(const Duration(milliseconds: 600));
    final r = tester.getRect(last);
    expect(r.bottom, lessThanOrEqualTo(844 - 48), reason: 'رقم الإصدار تحت شريط التنقل');
  });

  testWidgets('الماسح: أزرار المسح والإضافة والمشاركة', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Widget app(List<Uint8List> pages) => RepaintBoundary(
          key: _key,
          child: MaterialApp(
            theme: buildTheme(Brightness.dark),
            builder: (c, w) => Directionality(textDirection: TextDirection.rtl, child: w!),
            home: ScannerScreen(key: ValueKey(pages.length), initialPages: pages),
          ),
        );
    await tester.pumpWidget(app(const []));
    await tester.pump();
    expect(find.text('مسح صفحة'), findsOneWidget);
    expect(find.text('إضافة صورة'), findsOneWidget);
    expect(find.byKey(const Key('scan_share')), findsNothing);
    final png = Uint8List.fromList(img.encodePng(img.Image(width: 20, height: 28)));
    await tester.pumpWidget(app([png, png]));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('مسح جديد'), findsOneWidget);
    expect(find.text('إضافة صورة'), findsOneWidget);
    expect(find.text('مشاركة PDF'), findsOneWidget);
    expect(find.byTooltip('مشاركة'), findsOneWidget);
    expect(find.text('حفظ PDF'), findsOneWidget);
    // نختار صورة عادية: الأزرار تتغير
    await tester.tap(find.text('صورة عادية'));
    await tester.pump();
    expect(find.text('مشاركة الصور'), findsOneWidget);
    expect(find.text('حفظ الصور'), findsOneWidget);
    expect(find.text('صفحة 2'), findsOneWidget);
    await _shot(tester, 'scanner_pages');
  }, semanticsEnabled: false); // خطأ معروف بإطار فلاتر (شجرة القراءة الصوتية) وقت فك صور الذاكرة بالاختبار
}
