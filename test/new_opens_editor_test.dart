import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/app_state.dart';
import 'package:nexa/core/file_kind.dart';
import 'package:nexa/features/excel_editor/excel_editor_screen.dart';
import 'package:nexa/features/pptx_editor/pptx_editor_screen.dart';
import 'package:nexa/features/word_editor/word_editor_screen.dart';
import 'package:nexa/main.dart';
import 'package:nexa/screens/home_screen.dart' show pageFor;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_paths.dart';
import 'screens_test.dart' show loadFonts;

/// «جديد» في وورد وإكسل وبوربوينت يفتح المحرر الكامل بتبويباته كلها، من أول القائمة، على الهاتف واللابتوب.
final _key = GlobalKey();

void main() {
  setUpAll(() async {
    PathProviderPlatform.instance = FakePaths(Directory.systemTemp.createTempSync('nexa_new').path);
    await loadFonts();
  });

  const word = ['ملف', 'الصفحة الرئيسية', 'إدراج', 'تصميم', 'تخطيط', 'مراجع', 'مراسلات', 'مراجعة', 'عرض'];
  const excel = ['ملف', 'الصفحة الرئيسية', 'إدراج', 'تخطيط الصفحة', 'صيغ', 'بيانات', 'مراجعة', 'عرض'];
  const pptx = ['ملف', 'الصفحة الرئيسية', 'إدراج', 'تصميم'];

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 14; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump(const Duration(milliseconds: 80));
    }
  }

  Future<void> shot(WidgetTester t, String name) async {
    final im = await t.runAsync(() => (_key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage());
    final b = await t.runAsync(() => im!.toByteData(format: ui.ImageByteFormat.png));
    Directory('build/test_out/responsive').createSync(recursive: true);
    File('build/test_out/responsive/new_$name.png').writeAsBytesSync(b!.buffer.asUint8List());
  }

  for (final (tag, size) in [('phone', const Size(412, 915)), ('laptop', const Size(1366, 768))]) {
    testWidgets('جديد يفتح المحرر الكامل ($tag)', (t) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      SharedPreferences.setMockInitialValues({'onboarded': true, 'theme_mode': ThemeMode.light.index, 'theme_gold': true});
      final prefs = await SharedPreferences.getInstance();
      await t.pumpWidget(RepaintBoundary(key: _key, child: MansatiApp(state: AppState(prefs))));
      await settle(t);
      final nav = t.state<NavigatorState>(find.byType(Navigator).first);
      for (final (page, button, screen, tabs) in <(String, String, Type, List<String>)>[
        ('وورد', 'wordtool_blank', WordEditorScreen, word),
        ('إكسل', 'exceltool_blank', ExcelEditorScreen, excel),
        ('بوربوينت', 'pptxtool_blank', PptxEditorScreen, pptx),
        ('المحرر', 'new_word', WordEditorScreen, word),
        ('المحرر', 'new_excel', ExcelEditorScreen, excel),
        ('المحرر', 'new_pptx', PptxEditorScreen, pptx),
      ]) {
        nav.push(MaterialPageRoute<void>(builder: (_) => pageFor(page)));
        await settle(t);
        expect(find.byKey(Key(button)).hitTestable(), findsOneWidget, reason: '$page: «جديد» ظاهر بلا تمرير');
        await shot(t, '${tag}_${button}_list');
        await t.tap(find.byKey(Key(button)));
        await settle(t);
        expect(find.byType(screen), findsOneWidget);
        for (final x in tabs) {
          expect(find.descendant(of: find.byType(TabBar), matching: find.text(x, skipOffstage: false), skipOffstage: false), findsWidgets, reason: '$page: تبويب $x');
        }
        await shot(t, '${tag}_$button');
        nav.popUntil((r) => r.isFirst);
        await settle(t);
        expect(t.takeException(), isNull);
      }
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 3));
    });
  }

  test('ملف وسائط بلا امتداد يُعرف من محتواه', () {
    Uint8List b(List<int> l) => Uint8List.fromList([...l, ...List.filled(32, 0)]);
    expect(detectKind('1000012345', b([0, 0, 0, 24, ...'ftypmp42'.codeUnits])), FileKind.video);
    expect(detectKind('clip', b([0, 0, 0, 24, ...'ftypqt  '.codeUnits])), FileKind.video);
    expect(detectKind('x', b([0, 0, 0, 24, ...'ftypheic'.codeUnits])), FileKind.image);
    expect(detectKind('x', b([0, 0, 0, 24, ...'ftypM4A '.codeUnits])), FileKind.audio);
    expect(detectKind('x', b([0x1A, 0x45, 0xDF, 0xA3])), FileKind.video);
    expect(detectKind('x', b('ID3'.codeUnits)), FileKind.audio);
    expect(detectKind('x', b('RIFF0000WAVE'.codeUnits)), FileKind.audio);
    expect(detectKind('x', b('RIFF0000WEBP'.codeUnits)), FileKind.image);
    expect(detectKind('x', b([0xFF, 0xD8, 0xFF, 0xE0])), FileKind.image);
    expect(detectKind('x', b([0xFF, 0xFE, 0x41])), FileKind.unknown, reason: 'نص UTF-16 ليس صوتاً');
    expect(detectKind('x', b([1, 2, 3])), FileKind.unknown);
  });
}
