import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/file_kind.dart';
import 'package:nexa/features/pptx_editor/slide_show.dart';
import 'package:nexa/features/reader/viewers.dart';
import 'package:nexa/glass.dart';
import 'package:nexa/theme.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:pdfrx/pdfrx.dart' show PdfViewer;

import 'helpers/fake_paths.dart';
import 'screens_test.dart' show loadFonts;

/// القارئ يفتح ملفاً حقيقياً من كل نوع، والملف التالف يظهر له شرح لا شاشة خطأ.
void main() {
  final shotKey = GlobalKey(), shots = Directory('build/test_out/responsive')..createSync(recursive: true), tmp = Directory.systemTemp.createTempSync('viewers');
  setUpAll(loadFonts);
  setUpAll(() => PathProviderPlatform.instance = FakePaths(tmp.path));
  tearDownAll(() => tmp.deleteSync(recursive: true));

  Future<void> show(WidgetTester t, Widget w, {Size size = const Size(1100, 800)}) async {
    t.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final theme = applyGlass(buildTheme(Brightness.dark, gold: true), 0.55, glassColors(dark: true, gold: true));
    await t.pumpWidget(RepaintBoundary(key: shotKey, child: MaterialApp(key: UniqueKey(), debugShowCheckedModeBanner: false, theme: theme, builder: (_, c) => Directionality(textDirection: TextDirection.rtl, child: GlassBackdrop(child: c!)), home: Scaffold(body: w))));
    // القراءة في عامل منفصل: وقت حقيقي
    for (var i = 0; i < 40; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await t.pump(const Duration(milliseconds: 50));
      if (i > 5 && find.byType(CircularProgressIndicator).evaluate().isEmpty) break;
    }
    await t.pump(const Duration(milliseconds: 300));
    expect(t.takeException(), isNull);
  }

  Future<void> shot(WidgetTester t, String name) => t.runAsync(() async {
        final im = await (shotKey.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
        File('${shots.path}/vw_$name.png').writeAsBytesSync((await im.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
      });

  testWidgets('وورد: الصفحات كما تُطبع، والنص للنسخ', (t) async {
    await show(t, const WordFileView(path: 'test/fixtures/word_look.docx'));
    expect(find.byType(PdfViewer), findsOneWidget);
    await t.runAsync(() => Future<void>.delayed(const Duration(seconds: 1)));
    await t.pump(const Duration(milliseconds: 300));
    await shot(t, 'word_pages');
    await t.tap(find.byKey(const Key('word_view_mode')));
    for (var i = 0; i < 15; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(find.byType(SelectionArea), findsOneWidget);
    expect(t.takeException(), isNull);
    expect(find.textContaining('1.  البند الأول'), findsOneWidget, reason: 'رقم القائمة يظهر');
    await shot(t, 'word_text');
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('إكسل وبوربوينت وCSV ونص وصورة', (t) async {
    await show(t, const ExcelFileView(path: 'test/fixtures/sheet_look.xlsx'));
    await shot(t, 'excel');
    await show(t, const PowerPointFileView(path: 'test/fixtures/slides_look.pptx'));
    expect(find.text('1 / 6'), findsOneWidget);
    await t.tap(find.byTooltip('الشريحة التالية'));
    await t.pumpAndSettle();
    expect(find.textContaining('ابدأ بالمحور الأول'), findsOneWidget);
    await shot(t, 'pptx');
    await t.tap(find.byKey(const Key('read_text')));
    await t.pumpAndSettle();
    expect(find.textContaining('مراجعة الهيكل التنظيمي'), findsOneWidget);
    await t.tap(find.byKey(const Key('read_text')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('read_show')));
    // يقرأ الملف من القرص: وقت حقيقي
    for (var i = 0; i < 20 && find.byType(SlideShowScreen).evaluate().isEmpty; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await t.pump(const Duration(milliseconds: 100));
    }
    await t.pump(const Duration(seconds: 1));
    expect(find.byType(SlideShowScreen), findsOneWidget);
    await t.tap(find.byKey(const Key('show_exit')));
    await t.pump(const Duration(seconds: 4));
    await t.pumpAndSettle();
    expect(find.text('2 / 6'), findsOneWidget);
    final csv = File('${tmp.path}/a.csv')..writeAsStringSync('الاسم,العدد\nقلم,3\n"دفتر, كبير",5');
    await show(t, CsvFileView(path: csv.path));
    expect(find.text('دفتر, كبير'), findsOneWidget);
    final txt = File('${tmp.path}/a.txt')..writeAsStringSync('سطر أول\nسطر ثانٍ');
    await show(t, TextFileView(path: txt.path));
    expect(find.textContaining('سطر ثانٍ'), findsOneWidget);
  });

  testWidgets('ملف تالف أو فارغ من كل نوع: شرح مفهوم بلا انهيار', (t) async {
    final junk = Uint8List.fromList(List.generate(4000, (i) => (i * 37) % 251));
    final cut = File('test/fixtures/slides_look.pptx').readAsBytesSync().sublist(0, 9000);
    for (final (name, data) in [('junk', junk), ('empty', Uint8List(0)), ('cut', cut)]) {
      for (final (ext, view) in <(String, Widget Function(String p))>[('docx', (p) => WordFileView(path: p)), ('xlsx', (p) => ExcelFileView(path: p)), ('pptx', (p) => PowerPointFileView(path: p)), ('csv', (p) => CsvFileView(path: p)), ('txt', (p) => TextFileView(path: p)), ('png', (p) => ImageFileView(path: p))]) {
        final f = File('${tmp.path}/$name.$ext')..writeAsBytesSync(data);
        await show(t, view(f.path));
        if (const {'docx', 'xlsx', 'pptx'}.contains(ext)) expect(find.textContaining('تعذّرت قراءة الملف'), findsOneWidget, reason: '$name.$ext');
        expect(find.textContaining('Exception'), findsNothing, reason: '$name.$ext');
        expect(find.textContaining('Error'), findsNothing, reason: '$name.$ext');
      }
    }
    expect(FileKind.values, isNotEmpty);
  });
}
