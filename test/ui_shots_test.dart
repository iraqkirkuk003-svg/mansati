import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nexa/app_state.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/checker/checker.dart';
import 'package:nexa/core/tables/table_source.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:nexa/features/archive/folder_screen.dart';
import 'package:nexa/features/archive/reference_screen.dart';
import 'package:nexa/features/checker/checker_screen.dart';
import 'package:nexa/screens/settings_screen.dart';
import 'package:nexa/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'screens_test.dart' show loadFonts;

/// صور شاشات الأرشفة والمرجع والإعدادات وقائمة أسماء المدقق، بالأشكال الثلاثة (ليلي، الحالي، خاكي)
/// وبحجم هاتف: حتى ينراجع الترتيب بالعين، وأي شي ينكص (overflow) يفشّل الاختبار.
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

File _page(Directory dir, String t) {
  final im = img.Image(width: 300, height: 420)..clear(img.ColorRgb8(255, 255, 255));
  img.fillRect(im, x1: 20, y1: 20, x2: 200, y2: 40, color: img.ColorRgb8(0, 0, 0));
  return File('${dir.path}/page_$t.jpg')..writeAsBytesSync(Uint8List.fromList(img.encodeJpg(im)));
}

const _themes = [('dark', Brightness.dark, false, false), ('light', Brightness.light, false, false), ('khaki', Brightness.light, true, false), ('gold', Brightness.dark, false, true), ('goldLight', Brightness.light, false, true)];

void main() {
  late Directory tmp;
  setUpAll(() async {
    await loadFonts();
    tmp = Directory.systemTemp.createTempSync('nexa_ui');
    for (final ch in ['plugins.flutter.io/path_provider', 'plugins.flutter.io/path_provider_windows']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannel(ch), (call) async => tmp.path);
    }
  });

  testWidgets('شاشات الأرشفة والمرجع والإعدادات وأسماء المدقق بالأشكال الثلاثة', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({'onboarded': true});

    final overflows = <String>[];
    final old = FlutterError.onError;
    var where = '';
    FlutterError.onError = (d) {
      final m = d.exceptionAsString();
      if (m.contains('overflowed') || m.contains('OVERFLOWING')) overflows.add('$where: ${m.split('\n').first}');
    };
    addTearDown(() => FlutterError.onError = old);

    // أرشيف تجريبي (أسماء وهمية)
    final ctx = (await tester.runAsync(() async {
      final root = Directory('${tmp.path}/الأرشفة والترحيل')..createSync(recursive: true);
      final s = await ArchiveStore.open(root);
      final y = s.addYear(2026);
      final sec = s.addSection(y.id, 'الادارة');
      final f = s.addFolder(sec.id, 'تعاميم', '٤٥');
      s.addFolder(sec.id, 'الإجازات', '٤٦');
      s.addUnit('السرية م فوج ل لواء ع قيادة الفرقة ص', ['س م', 'ف ل']);
      s.changeOwnUnit('الفوج التجريبي الثاني اللواء التجريبي السابع قيادة الفرقة التجريبية العاشرة');
      s.ownCodes = ['الفوج التجريبي الثاني', 'ف ت٢'];
      await s.addDoc(f, DocKind.outgoing, [_page(tmp, '812')], number: '٨١٢', date: '2026/12/22', subject: 'تعميم اداري');
      await s.save();
      return ArchiveCtx.open(root.path);
    }))!;
    final folder = ctx.store.folders.first;

    final ref = loadTableFile('ref.xlsx', File('test/fixtures/ref.xlsx').readAsBytesSync());
    final target = loadTableFile('target.xlsx', File('test/fixtures/target.xlsx').readAsBytesSync());
    final rep = runCheck([ref], [target]);

    final prefs = await SharedPreferences.getInstance();
    for (final (tag, b, warm, gold) in _themes) {
      Future<void> page(String name, Widget w) async {
        where = '$tag / $name';
        await tester.pumpWidget(RepaintBoundary(
          key: _key,
          child: AppScope(
            state: AppState(prefs),
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: buildTheme(b, warm: warm, gold: gold),
              locale: const Locale('ar'),
              builder: (c, child) => Directionality(textDirection: TextDirection.rtl, child: child!),
              home: w,
            ),
          ),
        ));
        await _settle(tester);
        await _shot(tester, 'ui_${tag}_$name');
        tester.takeException();
      }

      await page('reference', ReferenceScreen(ctx: ctx));
      // نص المرجع لتحت (النماذج والوحدات والأقسام)
      await tester.drag(find.byType(ListView).first, const Offset(0, -700));
      await _settle(tester);
      await _shot(tester, 'ui_${tag}_reference_2');
      await tester.drag(find.byType(ListView).first, const Offset(0, -900));
      await _settle(tester);
      await _shot(tester, 'ui_${tag}_reference_3');

      await page('folder', FolderScreen(ctx: ctx, folder: folder));
      await page('settings', const SettingsScreen());
      await page('checker_results', CheckResultsScreen(report: rep, refs: [ref]));
      // قائمة أسماء «مطابق»
      final chip = find.byKey(const Key('checker_status_match'));
      if (chip.evaluate().isNotEmpty) {
        await tester.tap(chip);
        await _settle(tester);
        await _shot(tester, 'ui_${tag}_checker_names');
        Navigator.of(tester.element(find.byKey(const Key('checker_names_list')))).pop();
        await _settle(tester);
      }
    }

    FlutterError.onError = old;
    expect(overflows, isEmpty, reason: 'محتوى ينكص:\n${overflows.toSet().join('\n')}');
  });
}
