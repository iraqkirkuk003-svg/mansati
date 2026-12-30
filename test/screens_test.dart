import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/app_state.dart';
import 'package:nexa/core/checker/checker.dart';
import 'package:nexa/core/tables/table_source.dart';
import 'package:nexa/features/converter/converter_screen.dart';
import 'package:nexa/features/pdf_tools/pdf_tools_screen.dart';
import 'package:nexa/features/checker/checker_screen.dart';
import 'package:nexa/features/reader/table_view.dart';
import 'package:nexa/main.dart';
import 'package:nexa/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// محاكاة الشاشات: كل شاشة تنرسم بالخط العربي الحقيقي وتنحفظ صورة حتى تنراجع بالعين.
Future<void> loadFonts() async {
  final loader = FontLoader('IBMPlexArabic');
  for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
    loader.addFont(Future.value(ByteData.sublistView(File('assets/fonts/IBMPlexSansArabic-$w.ttf').readAsBytesSync())));
  }
  await loader.load();
  final naskh = FontLoader('NotoNaskh');
  for (final w in ['Regular', 'Bold']) {
    naskh.addFont(Future.value(ByteData.sublistView(File('assets/fonts/NotoNaskhArabic-$w.ttf').readAsBytesSync())));
  }
  await naskh.load();
  // خطوط أوفيس غير موجودة على جهاز الاختبار: بديل يُظهر الأرقام واللاتيني بالصور بدل المربعات
  for (final n in ['Arial', 'Calibri', 'Times New Roman', 'Simplified Arabic', 'Tahoma']) {
    final l = FontLoader(n);
    for (final w in ['Regular', 'Bold']) {
      l.addFont(Future.value(ByteData.sublistView(File('assets/fonts/IBMPlexSansArabic-$w.ttf').readAsBytesSync())));
    }
    await l.load();
  }
  // خط الأيقونات
  final icons = File('${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  if (icons.existsSync()) {
    final l2 = FontLoader('MaterialIcons')..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())));
    await l2.load();
  }
}

final _shots = Directory('build/test_out/screens');

final _key = GlobalKey();

Widget boxed(Widget w) => RepaintBoundary(key: _key, child: w);

Future<void> shot(WidgetTester tester, String name) async {
  await tester.pumpAndSettle();
  final rb = _key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await tester.runAsync(() => rb.toImage(pixelRatio: 1.0));
  final bytes = await tester.runAsync(() => image!.toByteData(format: ui.ImageByteFormat.png));
  _shots.createSync(recursive: true);
  File('${_shots.path}/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
}

Widget wrap(Widget child, {Brightness b = Brightness.dark}) => MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildTheme(b),
      builder: (c, w) => Directionality(textDirection: TextDirection.rtl, child: w!),
      home: child,
    );

void main() {
  setUpAll(loadFonts);

  for (final size in [const Size(400, 860), const Size(1280, 800)]) {
    final tag = size.width < 600 ? 'phone' : 'laptop';

    testWidgets('الرئيسية ($tag)', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      SharedPreferences.setMockInitialValues({'onboarded': true, 'theme_mode': ThemeMode.dark.index});
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(boxed(MansatiApp(state: AppState(prefs))));
      await shot(tester, 'home_dark_$tag');
      SharedPreferences.setMockInitialValues({'onboarded': true, 'theme_mode': ThemeMode.light.index});
      final prefs2 = await SharedPreferences.getInstance();
      await tester.pumpWidget(boxed(MansatiApp(state: AppState(prefs2))));
      await shot(tester, 'home_light_$tag');
      addTearDown(tester.view.reset);
    });

    testWidgets('المحوّل وأدوات PDF والمدقق ($tag)', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(boxed(wrap(const ConverterScreen())));
      await shot(tester, 'converter_$tag');
      await tester.pumpWidget(boxed(wrap(const PdfToolsScreen())));
      await shot(tester, 'pdf_tools_$tag');
      await tester.pumpWidget(boxed(wrap(const CheckerScreen())));
      await shot(tester, 'checker_$tag');
      addTearDown(tester.view.reset);
    });

    testWidgets('جدول بيانات ($tag)', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      final t = loadTableFile('ref.xlsx', File('test/fixtures/ref.xlsx').readAsBytesSync());
      await tester.pumpWidget(boxed(wrap(Scaffold(body: DataTableView(rows: t.sheets.first.rows)))));
      await shot(tester, 'table_$tag');
      addTearDown(tester.view.reset);
    });
  }

  test('نتائج التدقيق محسوبة (للمحاكاة)', () {
    final r = runCheck(
      [loadTableFile('ref.xlsx', File('test/fixtures/ref.xlsx').readAsBytesSync())],
      [loadTableFile('target.xlsx', File('test/fixtures/target.xlsx').readAsBytesSync())],
    );
    expect(r.sheets.single.rows.length, 4);
  });
}
