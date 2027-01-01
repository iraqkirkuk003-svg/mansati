import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/features/common/danger.dart';
import 'package:nexa/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// طلب عباس 1 يناير 2027: كل زر أو خيار حذف أحمر وقبله تأكيد، في كل التطبيق.
void main() {
  test('لا أيقونة حذف بلونها العادي في أي شاشة', () {
    // ليست أوامر حذف: فتح السلة، أو رسم توضيحي، أو داخل زر أحمر أصلاً
    const fine = ['سلة', 'EmptyState(', 'Badge(', '_line(Icons.delete', 'deleteIcons', 'DangerIcon', 'RibbonIcon(', 'RibbonAction(', "act('old_delete", "('delete', Icons", "'حذف', () =>", 'on ? Icons.delete_rounded'];
    final bad = <String>[];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      final l = f.readAsLinesSync();
      for (var i = 0; i < l.length; i++) {
        if (!l[i].contains(RegExp(r'Icons\.delete\w*'))) continue;
        final near = l.sublist(i < 3 ? 0 : i - 3, i + 2 > l.length ? l.length : i + 2).join();
        if (fine.any(l[i].contains) || near.contains('dangerFilled') || near.contains('backgroundColor: cs.error') || l.sublist(i < 5 ? 0 : i - 5, i).join().contains('RibbonMenu') || near.contains('سلة') || l[i].contains('cs.error')) continue;
        bad.add('${f.path}:${i + 1}: ${l[i].trim()}');
      }
    }
    expect(bad, isEmpty, reason: bad.join('\n'));
  });

  Widget host(Widget child, Brightness b) => MaterialApp(theme: buildTheme(b, gold: true), home: child);

  for (final b in Brightness.values) {
    testWidgets('الأحمر مقروء فوق الشريط الداكن وفوق الصفحة، والمعطّل باهت (${b.name})', (t) async {
      await t.pumpWidget(host(
          Scaffold(
            appBar: AppBar(actions: [IconButton(onPressed: () {}, icon: const DangerIcon(Icons.delete_outline_rounded, key: Key('bar')))]),
            body: Row(children: [
              IconButton(onPressed: () {}, icon: const DangerIcon(Icons.delete_outline_rounded, key: Key('page'))),
              IconButton(onPressed: null, icon: const DangerIcon(Icons.delete_outline_rounded, key: Key('off'))),
            ]),
          ),
          b));
      Color? c(String k) => t.widget<Icon>(find.descendant(of: find.byKey(Key(k)), matching: find.byType(Icon))).color;
      double contrast(Color a, Color z) {
        final x = a.computeLuminance() + 0.05, y = z.computeLuminance() + 0.05;
        return x > y ? x / y : y / x;
      }

      final theme = buildTheme(b, gold: true);
      for (final k in ['bar', 'page']) {
        expect(c(k)!.r, greaterThan(c(k)!.b), reason: k);
      }
      expect(contrast(c('bar')!, theme.appBarTheme.backgroundColor ?? Colors.black), greaterThan(3));
      expect(contrast(c('page')!, theme.scaffoldBackgroundColor.withValues(alpha: 1)), greaterThan(3));
      expect(c('off'), isNull);
    });
  }

  testWidgets('حذف داخل محرر: يُسأل، والإلغاء لا يحذف، و«لا تسألني» تُحفظ', (t) async {
    SharedPreferences.setMockInitialValues({});
    var n = 0;
    await t.pumpWidget(host(Scaffold(body: Builder(builder: (c) => FilledButton(onPressed: () => askEditorDelete(c, 'الشريحة', () => n++), child: const Text('x')))), Brightness.dark));
    Future<void> ask() async {
      await t.tap(find.text('x'));
      await t.pumpAndSettle();
    }

    await ask();
    expect(find.text('حذف الشريحة؟'), findsOneWidget);
    await t.tap(find.byKey(const Key('danger_no')));
    await t.pumpAndSettle();
    expect(n, 0);
    await ask();
    await t.tap(find.byKey(const Key('danger_no_more')));
    await t.pump();
    await t.tap(find.byKey(const Key('danger_yes')));
    await t.pumpAndSettle();
    expect(n, 1);
    await ask();
    expect((find.byType(AlertDialog).evaluate().length, n), (0, 2));
  });
}
