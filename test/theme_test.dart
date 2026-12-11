import 'package:flutter/material.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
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
}
