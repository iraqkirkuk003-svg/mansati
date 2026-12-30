import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/glass.dart';
import 'package:nexa/theme.dart';

void main() {
  for (final b in Brightness.values) {
    testWidgets('الخيار المختار كتابته تبين (${b.name})', (t) async {
      final theme = buildTheme(b);
      await t.pumpWidget(MaterialApp(
        theme: theme,
        home: Scaffold(
          body: Row(children: [
            FilterChip(label: const Text('مختار'), selected: true, onSelected: (_) {}),
            FilterChip(label: const Text('عادي'), selected: false, onSelected: (_) {}),
          ]),
        ),
      ));
      Color colorOf(String s) => t
          .widget<RichText>(find.descendant(of: find.widgetWithText(FilterChip, s), matching: find.byType(RichText)).first)
          .text
          .style!
          .color!;
      expect(colorOf('مختار'), Colors.white);
      expect(theme.chipTheme.selectedColor, isNot(theme.colorScheme.surface));
      expect(colorOf('عادي'), theme.colorScheme.onSurface);
    });
  }

  test('رسائل الشريط السفلي (SnackBar) كتابتها واضحة بالوضعين', () {
    for (final b in Brightness.values) {
      final t = buildTheme(b);
      expect(t.snackBarTheme.backgroundColor, t.colorScheme.inverseSurface);
      expect(t.snackBarTheme.contentTextStyle!.color, t.colorScheme.onInverseSurface);
      final bg = t.colorScheme.inverseSurface.computeLuminance();
      final fg = t.colorScheme.onInverseSurface.computeLuminance();
      final ratio = (bg > fg ? (bg + 0.05) / (fg + 0.05) : (fg + 0.05) / (bg + 0.05));
      expect(ratio, greaterThan(4.5), reason: 'تباين كافي للقراءة');
    }
  });

  test('الشكل الخاكي (بيج وبني): الكتابة والأزرار تنقرا زين (تباين ٤.٥ وأكثر)، والليلي ما يتغير', () {
    double lum(Color c) {
      double ch(double v) => v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
      return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b);
    }

    double ratio(Color a, Color b) {
      final x = lum(a), y = lum(b);
      return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
    }

    final k = buildTheme(Brightness.light, warm: true);
    final s = k.colorScheme;
    expect(s.surface, const Color(0xFFFAF4E8));
    expect(ratio(s.onSurface, s.surface), greaterThanOrEqualTo(7));
    expect(ratio(s.onSurfaceVariant, s.surface), greaterThanOrEqualTo(4.5));
    expect(ratio(s.onPrimary, s.primary), greaterThanOrEqualTo(4.5));
    expect(ratio(Colors.white, k.filledButtonTheme.style!.backgroundColor!.resolve({})!), greaterThanOrEqualTo(4.5));
    expect(ratio(s.error, s.surface), greaterThanOrEqualTo(4.5), reason: 'التنبيهات واضحة');
    expect(buildTheme(Brightness.dark, warm: true).colorScheme.surface, buildTheme(Brightness.dark).colorScheme.surface);
    expect(buildTheme(Brightness.light).colorScheme.surface, isNot(s.surface));
  });

  test('الفحمي والذهبي (ليلي ونهاري): الكتابة والأزرار والرسائل تنقرا (تباين ٤.٥ وأكثر)', () {
    double lum(Color c) {
      double ch(double v) => v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
      return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b);
    }

    double ratio(Color a, Color b) {
      final x = lum(a), y = lum(b);
      return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
    }

    for (final b in Brightness.values) {
      final g = buildTheme(b, gold: true);
      final s = g.colorScheme;
      final tag = b.name;
      expect(ratio(s.onSurface, s.surface), greaterThanOrEqualTo(7), reason: tag);
      expect(ratio(s.onSurfaceVariant, s.surface), greaterThanOrEqualTo(4.5), reason: tag);
      expect(ratio(s.onSurface, s.surfaceContainer), greaterThanOrEqualTo(7), reason: '$tag البطاقات');
      expect(ratio(s.primary, s.surface), greaterThanOrEqualTo(3), reason: '$tag الأيقونات');
      expect(ratio(s.onPrimary, s.primary), greaterThanOrEqualTo(4.5), reason: tag);
      final btn = g.filledButtonTheme.style!;
      expect(ratio(btn.foregroundColor!.resolve({})!, btn.backgroundColor!.resolve({})!), greaterThanOrEqualTo(4.5), reason: '$tag الأزرار');
      expect(ratio(s.onInverseSurface, s.inverseSurface), greaterThanOrEqualTo(4.5), reason: '$tag الرسائل');
      expect(ratio(s.error, s.surface), greaterThanOrEqualTo(3), reason: tag);
    }
    final light = buildTheme(Brightness.light, gold: true);
    expect(light.appBarTheme.backgroundColor, isNot(light.colorScheme.surface), reason: 'الشريط العلوي فحمي بالنهاري');
  });

  test('الشكل الزجاجي: الكتابة واضحة مع كل الألوان وكل درجات الشفافية (٤.٥ وأكثر)', () {
    double lum(Color c) {
      double ch(double v) => v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
      return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b);
    }

    double ratio(Color a, Color b) {
      final x = lum(a), y = lum(b);
      return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
    }

    for (final (dark, warm, gold) in const [(true, false, false), (false, false, false), (false, true, false), (true, false, true), (false, false, true)]) {
      final b = dark ? Brightness.dark : Brightness.light;
      final colors = glassColors(dark: dark, warm: warm, gold: gold);
      final base = buildTheme(b, warm: warm, gold: gold);
      for (var t = 0.0; t <= 1.0; t += 0.1) {
        final g = applyGlass(base, t, colors);
        final cs = g.colorScheme;
        expect(cs.surfaceContainer.a, 1, reason: 'القوائم المنبثقة ورؤوس الجداول تبقى معتمة');
        // أسوأ خلفية: لونا الأساس تحت بقعتين متداخلتين
        for (final bg0 in colors.take(2)) {
          for (final blobs in const [[2], [3], [4], [2, 4], [2, 3]]) {
            var bg = bg0;
            for (final k in blobs) {
              bg = Color.alphaBlend(colors[k], bg);
            }
            final card = Color.alphaBlend(g.cardTheme.color!, bg);
            for (final under in [bg, card]) {
              expect(ratio(cs.onSurface, under), greaterThanOrEqualTo(7), reason: 'dark=$dark warm=$warm gold=$gold t=$t');
              expect(ratio(cs.onSurfaceVariant, under), greaterThanOrEqualTo(4.5), reason: 'dark=$dark warm=$warm gold=$gold t=$t');
            }
          }
        }
      }
      expect(applyGlass(base, 1, colors).cardTheme.color!.a, lessThan(applyGlass(base, 0, colors).cardTheme.color!.a), reason: 'الشريط يغيّر الشفافية فعلاً');
    }
  });
}
