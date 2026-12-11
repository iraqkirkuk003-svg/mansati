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
      expect(colorOf('مختار'), theme.colorScheme.onPrimary);
      expect(colorOf('عادي'), theme.colorScheme.onSurface);
    });
  }
}
