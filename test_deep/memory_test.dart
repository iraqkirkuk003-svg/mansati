import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/convert/fonts.dart' show loadDrawFonts;
import 'package:nexa/features/excel_editor/excel_editor_screen.dart';
import 'package:nexa/features/pptx_editor/pptx_editor_screen.dart';
import 'package:nexa/features/word_editor/word_editor_screen.dart';
import 'package:nexa/glass.dart';
import 'package:nexa/theme.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import '../test/helpers/fake_paths.dart';
import '../test/screens_test.dart' show loadFonts;

/// فتح المحرر وإغلاقه مرات كثيرة: كل ما أُغلق يخرج من الذاكرة (لا شيء يمسكه)، والاستعمال لا يزيد بلا نهاية.
void main() {
  setUpAll(() async {
    PathProviderPlatform.instance = FakePaths(Directory.systemTemp.createTempSync('mem').path);
    await loadFonts();
    await loadDrawFonts();
  });

  Future<void> run(WidgetTester t, String app, Widget Function() screen, State Function() state) async {
    t.view
      ..physicalSize = const Size(1366, 768)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final nav = GlobalKey<NavigatorState>(), alive = <WeakReference<State>>[], rss = <int>[];
    await t.pumpWidget(MaterialApp(navigatorKey: nav, theme: applyGlass(buildTheme(Brightness.dark, gold: true), 0.55, glassColors(dark: true, gold: true)), home: const Scaffold()));

    Future<void> gc() => t.runAsync(() async {
          for (var k = 0; k < 12; k++) {
            final junk = [for (var i = 0; i < 40; i++) List<int>.filled(1 << 17, i)];
            expect(junk.length, 40);
            await Future<void>.delayed(const Duration(milliseconds: 15));
          }
        });

    for (var i = 0; i < 30; i++) {
      nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => Directionality(textDirection: TextDirection.rtl, child: screen()))).ignore();
      await t.pumpAndSettle();
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 120)));
      await t.pumpAndSettle();
      alive.add(WeakReference(state()));
      nav.currentState!.pop();
      await t.pumpAndSettle();
      await t.pump(const Duration(seconds: 5));
      if (i % 5 == 4) {
        await gc();
        rss.add(ProcessInfo.currentRss >> 20);
      }
    }
    await gc();
    final left = alive.where((w) => w.target != null).length;
    debugPrint('$app: الذاكرة كل 5 مرات: $rss ميغا، باقٍ في الذاكرة $left من 30');
    expect(t.takeException(), isNull);
    expect(left, lessThan(4), reason: 'محررات مغلقة ما زالت في الذاكرة');
    expect(rss.last - rss[1], lessThan(250), reason: 'الذاكرة تزيد مع كل فتح: $rss');
  }

  final doc = File('test/fixtures/word_look.docx').readAsBytesSync(), book = File('test/fixtures/sheet_look.xlsx').readAsBytesSync(), deck = File('test/fixtures/slides_look.pptx').readAsBytesSync();
  testWidgets('وورد', (t) => run(t, 'وورد', () => WordEditorScreen(bytes: doc, name: 'أ.docx'), () => t.state(find.byType(WordEditorScreen))));
  testWidgets('إكسل', (t) => run(t, 'إكسل', () => ExcelEditorScreen(bytes: book, name: 'أ.xlsx'), () => t.state(find.byType(ExcelEditorScreen))));
  testWidgets('بوربوينت', (t) => run(t, 'بوربوينت', () => PptxEditorScreen(bytes: deck, name: 'أ.pptx'), () => t.state(find.byType(PptxEditorScreen))));
}
