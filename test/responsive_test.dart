import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/app_state.dart';
import 'package:nexa/core/checker/checker.dart';
import 'package:nexa/core/tables/table_source.dart';
import 'package:nexa/features/checker/checker_screen.dart';
import 'package:nexa/features/checker/preview_screen.dart';
import 'package:nexa/main.dart';
import 'package:nexa/screens/home_screen.dart';
import 'package:nexa/sections.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'screens_test.dart' show loadFonts;

/// كل قسم وكل تبويب بخمس شاشات (هاتف صغير، هاتف، آيباد عمودي وبالعرض، لابتوب): صورة لكل وحدة حتى تنراجع بالعين،
/// وأي محتوى ينكص أو يطلع برة الشاشة (overflow) يفشّل الاختبار ويكول وين بالضبط.
const _sizes = [
  ('phone_small', Size(360, 740)),
  ('phone', Size(412, 915)),
  ('tablet', Size(820, 1180)), // آيباد / تابلت عمودي
  ('tablet_land', Size(1180, 820)), // آيباد / تابلت بالعرض
  ('laptop', Size(1366, 768)),
];

final _out = Directory('build/test_out/responsive');
final _key = GlobalKey();

Future<void> _shot(WidgetTester tester, String name) async {
  final rb = _key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await tester.runAsync(() => rb.toImage(pixelRatio: 1.0));
  final bytes = await tester.runAsync(() => image!.toByteData(format: ui.ImageByteFormat.png));
  _out.createSync(recursive: true);
  File('${_out.path}/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
}

String _safe(String s) => s.replaceAll(RegExp(r'[\\/:*?"<>| ]'), '_');

void main() {
  late Directory tmp;
  setUpAll(() async {
    await loadFonts();
    tmp = Directory.systemTemp.createTempSync('nexa_resp');
    for (final ch in ['plugins.flutter.io/path_provider', 'plugins.flutter.io/path_provider_windows']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannel(ch), (call) async => tmp.path);
    }
  });

  for (final (tag, size) in _sizes) {
    testWidgets('كل الأقسام والتبويبات تناسب الشاشة ($tag)', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final overflows = <String>[];
      final old = FlutterError.onError;
      var where = '';
      FlutterError.onError = (d) {
        final m = d.exceptionAsString();
        if (m.contains('overflowed') || m.contains('OVERFLOWING')) {
          overflows.add('$where: ${m.split('\n').first}');
        }
      };
      addTearDown(() => FlutterError.onError = old);

      SharedPreferences.setMockInitialValues({'onboarded': true, 'theme_mode': ThemeMode.dark.index});
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(RepaintBoundary(key: _key, child: MansatiApp(state: AppState(prefs))));
      await _settle(tester);

      for (var gi = 0; gi < sectionGroups.length; gi++) {
        final g = sectionGroups[gi];
        where = 'الرئيسية ${g.title}';
        final sheet = find.byKey(Key('sheet_$gi'));
        if (sheet.evaluate().isNotEmpty) {
          await tester.tap(sheet.first, warnIfMissed: false);
          await _settle(tester);
        }
        await _shot(tester, '${tag}_home_${gi}_${_safe(g.title)}');
        tester.takeException();

        for (final s in g.sections) {
          for (final tab in s.tabs.isEmpty ? [s.title] : s.tabs) {
            where = '${s.title} / $tab';
            final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
            nav.push(MaterialPageRoute<void>(builder: (_) => pageFor(tab)));
            await _settle(tester);
            await _shot(tester, '${tag}_${_safe(s.title)}_${_safe(tab)}');
            tester.takeException(); // أخطاء الإضافات (مو موجودة بالاختبار) ما تهمنا هنا
            nav.pop();
            await _settle(tester);
            tester.takeException();
          }
        }
      }

      // المدقق: النتائج والمعاينة (إكسل ووورد)
      final ref = loadTableFile('ref.xlsx', File('test/fixtures/ref.xlsx').readAsBytesSync());
      final target = loadTableFile('target.xlsx', File('test/fixtures/target.xlsx').readAsBytesSync());
      final rep = runCheck([ref], [target]);
      final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
      where = 'نتائج التدقيق';
      nav.push(MaterialPageRoute<void>(builder: (_) => CheckResultsScreen(report: rep, refs: [ref])));
      await _settle(tester);
      await _shot(tester, '${tag}_checker_results');
      tester.takeException();
      nav.pop();
      await _settle(tester);
      final excluded = <String>{}, forced = <String>{};
      Set<String> applied() => {for (final (s, r, d) in selectCorrections(rep, excluded: excluded, forced: forced)) cellId(s, r, d)};
      where = 'معاينة الملف';
      nav.push(MaterialPageRoute<void>(
        builder: (_) => CheckPreviewScreen(
          report: rep,
          applied: applied,
          excluded: excluded,
          forced: forced,
          onChanged: () {},
          onApply: () async {},
        ),
      ));
      await _settle(tester);
      await _shot(tester, '${tag}_checker_preview');
      final diffs = find.byKey(const Key('preview_filter_diffs'));
      if (diffs.evaluate().isNotEmpty) {
        await tester.tap(diffs, warnIfMissed: false);
        await _settle(tester);
        await _shot(tester, '${tag}_checker_preview_diffs');
      }
      tester.takeException();
      nav.pop();
      await _settle(tester);

      FlutterError.onError = old;
      expect(overflows, isEmpty, reason: 'محتوى ينكص على شاشة $tag:\n${overflows.toSet().join('\n')}');
    });
  }
}
