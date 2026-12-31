import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/app_state.dart';
import 'package:nexa/features/excel_editor/excel_editor_screen.dart';
import 'package:nexa/features/pptx_editor/pptx_editor_screen.dart';
import 'package:nexa/features/word_editor/word_editor_screen.dart';
import 'package:nexa/main.dart';
import 'package:nexa/screens/home_screen.dart' show pageFor;
import 'package:nexa/sections.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_paths.dart';
import 'screens_test.dart' show loadFonts;

/// كل كتابة وأيقونة في الشريط العلوي تُقرأ فوق لونه، في كل قسم وكل شكل: العادي 3:1 على الأقل، والمعطّل يبقى مرئياً.
double _lum(Color c) {
  double f(double v) => v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * f(c.r) + 0.7152 * f(c.g) + 0.0722 * f(c.b);
}

double _ratio(Color a, Color b) {
  final x = _lum(Color.alphaBlend(a, b)), y = _lum(b);
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
}

void main() {
  setUpAll(() async {
    PathProviderPlatform.instance = FakePaths(Directory.systemTemp.createTempSync('nexa_bar').path);
    await loadFonts();
  });

  for (final (tag, mode, gold) in [('فحمي نهاري', ThemeMode.light, true), ('فحمي ليلي', ThemeMode.dark, true), ('بنفسجي نهاري', ThemeMode.light, false), ('بنفسجي ليلي', ThemeMode.dark, false)]) {
    testWidgets('الشريط العلوي مقروء في كل قسم ($tag)', (t) async {
      t.view.physicalSize = const Size(900, 915);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      SharedPreferences.setMockInitialValues({'onboarded': true, 'theme_mode': mode.index, 'theme_gold': gold});
      final prefs = await SharedPreferences.getInstance();
      await t.pumpWidget(MansatiApp(state: AppState(prefs)));
      Future<void> settle() async {
        for (var i = 0; i < 8; i++) {
          await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
          await t.pump(const Duration(milliseconds: 100));
        }
        t.takeException();
      }

      await settle();
      final bad = <String>[];
      var seen = 0;
      void check(String page) {
        for (final bar in find.byType(AppBar).evaluate()) {
          if (!TickerMode.of(bar)) continue; // شاشة مغطاة
          final theme = Theme.of(bar);
          final own = (bar.widget as AppBar).backgroundColor ?? theme.appBarTheme.backgroundColor ?? theme.colorScheme.surface;
          final bg = Color.alphaBlend(own, theme.colorScheme.surface);
          for (final e in find.descendant(of: find.byElementPredicate((x) => x == bar), matching: find.byType(RichText)).evaluate()) {
            final w = e.widget as RichText, c = w.text.style?.color, s = w.text.toPlainText().trim();
            if (c == null || s.isEmpty) continue;
            // المعطّل يكون باهتاً عمداً
            final btn = e.findAncestorWidgetOfExactType<IconButton>(), tb = e.findAncestorWidgetOfExactType<TextButton>();
            final off = btn != null && btn.onPressed == null || tb != null && tb.onPressed == null;
            // زر له خلفيته الخاصة
            if (e.findAncestorWidgetOfExactType<FilledButton>() != null || e.findAncestorWidgetOfExactType<Chip>() != null) continue;
            seen++;
            final r = _ratio(c, bg);
            if (r < (off ? 1.7 : 3)) bad.add('$page: «$s»${off ? ' (معطّل)' : ''} ${r.toStringAsFixed(1)} $c على $bg');
          }
        }
      }

      final nav = t.state<NavigatorState>(find.byType(Navigator).first);
      final pages = {for (final g in sectionGroups) for (final s in g.sections) ...(s.tabs.isEmpty ? [s.title] : s.tabs)};
      for (final p in pages) {
        nav.push(MaterialPageRoute<void>(builder: (_) => pageFor(p)));
        await settle();
        check(p);
        nav.popUntil((r) => r.isFirst);
        await settle();
      }
      for (final (n, open) in <(String, Future<void> Function(BuildContext))>[('محرر وورد', openWordEditor), ('محرر إكسل', openExcelEditor), ('محرر بوربوينت', openPptxEditor)]) {
        open(nav.context);
        await settle();
        await settle();
        expect(find.byType(TabBar), findsWidgets, reason: n);
        check(n);
        nav.popUntil((r) => r.isFirst);
        await settle();
      }
      expect(seen, greaterThan(60));
      expect(bad, isEmpty, reason: bad.join('\n'));
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 3));
    });
  }
}
