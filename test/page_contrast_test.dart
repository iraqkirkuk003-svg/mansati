import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/app_state.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/manual_doc.dart';
import 'package:nexa/core/file_store.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:nexa/features/excel_editor/excel_editor_screen.dart';
import 'package:nexa/features/pptx_editor/pptx_editor_screen.dart';
import 'package:nexa/features/word_editor/word_editor_screen.dart';
import 'package:nexa/main.dart';
import 'package:nexa/screens/home_screen.dart' show pageFor;
import 'package:nexa/screens/settings_screen.dart';
import 'package:nexa/sections.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/contrast.dart';
import 'helpers/fake_paths.dart';
import 'screens_test.dart' show loadFonts;

/// كل كتابة وأيقونة في كل صفحة وكل تبويب للمحررات والأرشيف مقروءة، في الأشكال كلها وعلى الهاتف واللابتوب.
final _key = GlobalKey();

void main() {
  late Directory tmp;
  setUpAll(() async {
    tmp = Directory.systemTemp.createTempSync('nexa_contrast');
    PathProviderPlatform.instance = FakePaths(tmp.path);
    for (final ch in ['plugins.flutter.io/path_provider', 'plugins.flutter.io/path_provider_windows']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(ch), (_) async => tmp.path);
    }
    await loadFonts();
    final s = await FileStore.instance();
    for (final n in ['كشف.xlsx', 'كتاب.docx', 'تقرير.pdf', 'صورة.jpg', 'مقطع.mp4', 'صوت.mp3', 'عرض.pptx', 'نص.txt', 'بيانات.csv']) {
      await s.add(n, Uint8List.fromList([1, 2, 3]));
    }
  });

  testWidgets('المقياس نفسه يكشف الكتابة غير المقروءة', (t) async {
    t.view.physicalSize = const Size(412, 300);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(RepaintBoundary(
      key: _key,
      child: const MaterialApp(
        home: ColoredBox(
          color: Color(0xFF18191D),
          child: Column(children: [
            Padding(padding: EdgeInsets.all(14), child: Text('الصفحة الرئيسية', style: TextStyle(color: Color(0xFF5C4100), fontSize: 16))),
            Padding(padding: EdgeInsets.all(14), child: Text('إدراج', style: TextStyle(color: Color(0xFF2E3138), fontSize: 16))),
            Padding(padding: EdgeInsets.all(14), child: Text('واضح', style: TextStyle(color: Colors.white, fontSize: 16))),
          ]),
        ),
      ),
    ));
    final bad = await contrastProblems(t, _key);
    expect(bad.length, 2, reason: '$bad');
  });

  for (final (tag, size, prefs) in <(String, Size, Map<String, Object>)>[
    ('فحمي نهاري هاتف', const Size(412, 915), {'theme_mode': ThemeMode.light.index, 'theme_gold': true}),
    ('فحمي ليلي هاتف', const Size(412, 915), {'theme_mode': ThemeMode.dark.index, 'theme_gold': true}),
    ('بنفسجي نهاري هاتف', const Size(412, 915), {'theme_mode': ThemeMode.light.index, 'theme_gold': false}),
    ('بنفسجي ليلي هاتف', const Size(412, 915), {'theme_mode': ThemeMode.dark.index, 'theme_gold': false}),
    ('دافئ هاتف', const Size(412, 915), {'theme_mode': ThemeMode.light.index, 'theme_gold': false, 'theme_warm': true}),
    ('فحمي نهاري لابتوب', const Size(1366, 768), {'theme_mode': ThemeMode.light.index, 'theme_gold': true}),
  ]) {
    testWidgets('كل كتابة مقروءة ($tag)', timeout: const Timeout(Duration(minutes: 8)), (t) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      SharedPreferences.setMockInitialValues({'onboarded': true, ...prefs});
      await t.runAsync(() async {
        final root = Directory('${Directory.systemTemp.createTempSync('ca').path}/الأرشفة والترحيل');
        final a = await ArchiveStore.open(root), y = a.addYear(2026), sec = a.addSection(y.id, 'الإدارة'), f = a.addFolder(sec.id, 'التعاميم', '45/2');
        await addManualDoc(a, f, DocKind.incoming, number: '600', date: '2026/12/01', subject: 'كتاب تجريبي', unit: 'اللواء التجريبي');
        await a.save();
        await ArchiveCtx.forget();
        await ArchiveCtx.open(root.path);
      });
      addTearDown(() => t.runAsync(ArchiveCtx.forget));
      final p = await SharedPreferences.getInstance();
      await t.pumpWidget(RepaintBoundary(key: _key, child: MansatiApp(state: AppState(p))));
      Future<void> settle([int n = 10]) async {
        for (var i = 0; i < n; i++) {
          await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
          await t.pump(const Duration(milliseconds: 100));
        }
        t.takeException();
      }

      final bad = <String>{};
      Future<void> check(String page) async {
        // الصفحة كلها: من أعلاها إلى آخرها
        for (var i = 0; i < 12; i++) {
          bad.addAll([for (final x in await contrastProblems(t, _key)) '$page: $x']);
          ScrollPosition? next;
          for (final e in find.byType(Scrollable).hitTestable().evaluate()) {
            final q = ((e as StatefulElement).state as ScrollableState).position;
            if (q.axis == Axis.vertical && q.hasContentDimensions && q.extentAfter > 4 && q.viewportDimension > 160) next = q;
          }
          if (next == null) return;
          next.jumpTo((next.pixels + next.viewportDimension * 0.8).clamp(0, next.maxScrollExtent));
          await settle(3);
        }
      }

      await settle();
      for (var g = 0; g < sectionGroups.length; g++) {
        final s = find.byKey(Key('sheet_$g'));
        if (s.evaluate().isNotEmpty) {
          await t.tap(s.first, warnIfMissed: false);
          await settle();
        }
        await check('الرئيسية ${sectionGroups[g].title}');
      }
      final nav = t.state<NavigatorState>(find.byType(Navigator).first);
      for (final (name, build) in <(String, Widget Function())>[
        for (final x in {for (final g in sectionGroups) for (final s in g.sections) ...(s.tabs.isEmpty ? [s.title] : s.tabs)}) (x, () => pageFor(x)),
        ('الإعدادات', () => const SettingsScreen()),
      ]) {
        nav.push(MaterialPageRoute<void>(builder: (_) => build()));
        await settle();
        await check(name);
        nav.popUntil((r) => r.isFirst);
        await settle(6);
      }
      for (final (n, open) in <(String, Future<void> Function(BuildContext))>[('محرر وورد', openWordEditor), ('محرر إكسل', openExcelEditor), ('محرر بوربوينت', openPptxEditor)]) {
        open(nav.context);
        await settle(16);
        final bar = t.widget<TabBar>(find.byType(TabBar).first), count = bar.tabs.length;
        for (var i = 0; i < count; i++) {
          bar.controller!.animateTo(i);
          await settle();
          // الشريط الأفقي كله
          for (var k = 0; k < 8; k++) {
            bad.addAll([for (final x in await contrastProblems(t, _key)) '$n › ${(bar.tabs[i] as Tab).text}: $x']);
            var moved = false;
            for (final e in find.byType(Scrollable).hitTestable().evaluate()) {
              final q = ((e as StatefulElement).state as ScrollableState).position;
              if (q.axis == Axis.horizontal && q.hasContentDimensions && q.extentAfter > 4 && q.viewportDimension > 200 && e.findAncestorWidgetOfExactType<TabBar>() == null) {
                q.jumpTo((q.pixels + q.viewportDimension * 0.8).clamp(0, q.maxScrollExtent));
                moved = true;
              }
            }
            if (!moved) break;
            await settle(3);
          }
        }
        nav.popUntil((r) => r.isFirst);
        await settle();
      }
      debugPrint('【وضوح $tag】 ${bad.length}');
      expect(bad, isEmpty, reason: bad.join('\n'));
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 3));
    });
  }
}
