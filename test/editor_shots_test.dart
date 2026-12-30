import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nexa/core/excel/excel_build.dart';
import 'package:nexa/core/word/docx_model.dart';
import 'package:nexa/core/word/word_compose.dart';
import 'package:nexa/features/excel_editor/excel_editor_screen.dart';
import 'package:nexa/features/excel_editor/excel_grid.dart';
import 'package:nexa/features/word_editor/drawing_screen.dart';
import 'package:nexa/features/word_editor/word_editor_screen.dart';
import 'package:nexa/theme.dart';

import 'screens_test.dart' show loadFonts;

/// صور المحررين بالهاتف واللابتوب، ليلي ونهاري، بكل تبويب (تُراجع بالعين)، وأي شيء يخرج عن الشاشة يفشّل الاختبار.
/// وبعدها سرعة المحررين على ملفات كبيرة.
final _key = GlobalKey();
Future<void> _shot(WidgetTester t, String name) async {
  final rb = _key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final im = await t.runAsync(() => rb.toImage());
  final b = await t.runAsync(() => im!.toByteData(format: ui.ImageByteFormat.png));
  final d = Directory('build/test_out/responsive')..createSync(recursive: true);
  File('${d.path}/editor_$name.png').writeAsBytesSync(b!.buffer.asUint8List());
}

void main() {
  setUpAll(() async {
    await loadFonts();
    // Arial غير موجود في بيئة الاختبار (يظهر مربعات للأرقام): مكانه خط الواجهة حتى تُراجع الصور
    final a = FontLoader('Arial')..addFont(Future.value(ByteData.sublistView(File('assets/fonts/IBMPlexSansArabic-Regular.ttf').readAsBytesSync())));
    await a.load();
  });
  final photo = () {
    final im = img.Image(width: 300, height: 160);
    for (final p in im) {
      p.setRgb(40 + p.x ~/ 3, 90 + p.y ~/ 2, 160);
    }
    return img.encodePng(im);
  }();

  Future<void> pump(WidgetTester t, Size size, Brightness b, Widget w) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(RepaintBoundary(
      key: _key,
      child: MaterialApp(debugShowCheckedModeBanner: false, theme: buildTheme(b), home: Directionality(textDirection: TextDirection.rtl, child: w)),
    ));
    await t.pumpAndSettle();
  }

  for (final (tag, size, b) in const [('phone', Size(360, 740), Brightness.dark), ('laptop', Size(1366, 768), Brightness.light)]) {
    testWidgets('محرر وورد ($tag)', (t) async {
      final bytes = buildComposedDocx(WDocSpec(blocks: [
        const WHeading('كشف جرد المخازن'),
        const WPara('هذه فقرة تجريبية طويلة بعض الشيء حتى يظهر التفاف السطور داخل الصفحة وتباعدها على الشاشات المختلفة.'),
        const WList(['البند الأول', 'البند الثاني'], numbered: true),
        const WTable([
          ['الاسم', 'القسم', 'العدد'],
          ['أحمد علي', 'المخازن', '15'],
          ['سارة حسن', 'الإدارة', '22'],
        ]),
        WImage(photo, widthPct: 40),
      ]));
      await pump(t, size, b, WordEditorScreen(bytes: bytes, name: 'كشف جرد المخازن.docx'));
      final s = t.state<WordEditorScreenState>(find.byType(WordEditorScreen));
      final p = s.blocks.whereType<EPara>().firstWhere((x) => x.text.startsWith('هذه'));
      styleRange(p, 0, 8, (x) => x.copyWith(bold: true, color: 'C00000', size: 20));
      styleRange(p, 9, 15, (x) => x.copyWith(highlight: 'FFFF00'));
      p.p = p.p.copyWith(firstLine: 567, line: 1.5);
      s.blocks.add(ETextBox(EPara([RSeg('ملاحظة داخل مربع نص', const RStyle())], const PStyle(rtl: true, align: PAlign.center))..dirty = true, widthCm: 6, heightCm: 1.5, border: 'C00000', fill: 'FFF4CC')..dirty = true);
      s.ctrl(p).sync();
      await t.tap(find.byWidgetPredicate((w) => w is TextField && w.controller == s.ctrl(p)));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      await _shot(t, 'word_${tag}_home');
      for (final (name, tab) in const [('file', 'ملف'), ('insert', 'إدراج'), ('design', 'تصميم'), ('layout', 'تخطيط'), ('refs', 'مراجع'), ('mail', 'مراسلات'), ('review', 'مراجعة'), ('view', 'عرض')]) {
        final f = find.descendant(of: find.byType(TabBar), matching: find.text(tab));
        await t.ensureVisible(f);
        await t.pumpAndSettle();
        await t.tap(f);
        await t.pumpAndSettle();
        await _shot(t, 'word_${tag}_$name');
      }
      final ti = s.blocks.indexWhere((x) => x is ETable);
      await t.tap(find.byKey(Key('cell_${ti}_4')));
      await t.pumpAndSettle();
      await t.ensureVisible(find.descendant(of: find.byType(TabBar), matching: find.text('الجدول')));
      await t.pumpAndSettle();
      await t.tap(find.descendant(of: find.byType(TabBar), matching: find.text('الجدول')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('tbl_row_below')), findsOneWidget);
      await t.tap(find.byKey(const Key('wed_search')));
      await t.pumpAndSettle();
      await _shot(t, 'word_${tag}_table_search');
      await t.tap(find.byKey(const Key('wed_search')));
      await t.drag(find.byType(Scrollable).last, const Offset(0, -500), warnIfMissed: false);
      await t.pumpAndSettle();
      await _shot(t, 'word_${tag}_end');
      expect(t.takeException(), isNull);
    });

    testWidgets('محرر إكسل ($tag)', (t) async {
      final bytes = buildStyledXlsx([
        XBuildSheet('الموظفين', [
          ['الاسم', 'القسم', 'الراتب', 'المخصصات', 'المجموع'],
          for (var i = 0; i < 14; i++) ['موظف ${i % 9 + 1}', ['المالية', 'الإدارة', 'الصيانة'][i % 3], '${500000 + i * 25000}', '${i * 5000}', '=C${i + 2}+D${i + 2}'],
        ]),
        XBuildSheet('ملاحظات', const [['أ', 'ب'], ['1', '2']]),
      ]);
      await pump(t, size, b, ExcelEditorScreen(bytes: bytes, name: 'كشف الرواتب.xlsx'));
      final s = t.state<ExcelEditorScreenState>(find.byType(ExcelEditorScreen));
      s.select(1, 2);
      s.select(14, 2, extend: true);
      s.restyleSel(numFmt: '#,##0', fill: 'E2EFDA');
      await t.pumpAndSettle();
      await _shot(t, 'excel_${tag}_home');
      s.select(1, 0);
      s.markDuplicates();
      await t.tap(find.text('بيانات'));
      await t.tap(find.byKey(const Key('xed_search')));
      await t.pumpAndSettle();
      await _shot(t, 'excel_${tag}_data');
      for (final (name, tab) in const [('file', 'ملف'), ('insert', 'إدراج'), ('page', 'تخطيط الصفحة'), ('fn', 'صيغ'), ('review', 'مراجعة'), ('view', 'عرض')]) {
        await t.ensureVisible(find.text(tab));
        await t.tap(find.text(tab));
        await t.pumpAndSettle(const Duration(seconds: 5));
        await _shot(t, 'excel_${tag}_$name');
      }
      expect(t.takeException(), isNull);
    });

    testWidgets('الرسم ($tag)', (t) async {
      await pump(t, size, b, DrawingScreen(initial: [InkStroke(Colors.red, 6, [for (var i = 0; i < 60; i++) Offset(60.0 + i * 4, 200 + 60 * math.sin(i / 8))])]));
      await _shot(t, 'draw_$tag');
      expect(t.takeException(), isNull);
    });
  }

  group('السرعة على ملفات كبيرة', () {
    void under(String what, int ms, int limit) {
      // ignore: avoid_print
      print('SPEED $what: ${ms}ms (الحد $limit)');
      expect(ms, lessThan(limit), reason: what);
    }

    testWidgets('وورد: 3000 فقرة وجدول 400 صف', (t) async {
      final bytes = buildComposedDocx(WDocSpec(blocks: [
        for (var i = 0; i < 3000; i++) WPara('الفقرة رقم $i من المستند الطويل للتجربة'),
        WTable([for (var r = 0; r < 400; r++) ['اسم $r', 'قسم', '$r', 'ملاحظة']]),
      ]));
      final w = Stopwatch()..start();
      await pump(t, const Size(412, 915), Brightness.light, WordEditorScreen(bytes: bytes, name: 'طويل.docx'));
      under('فتح وورد', w.elapsedMilliseconds, 15000);
      final s = t.state<WordEditorScreenState>(find.byType(WordEditorScreen));
      final p = s.blocks.whereType<EPara>().elementAt(2);
      final c = s.ctrl(p);
      w.reset();
      for (var i = 0; i < 30; i++) {
        c.value = TextEditingValue(text: '${c.text}ا', selection: TextSelection.collapsed(offset: c.text.length + 1));
        await t.pump(const Duration(milliseconds: 16));
      }
      under('كتابة 30 حرفاً', w.elapsedMilliseconds, 3000);
      expect(t.widgetList(find.byType(TextField)).length, lessThan(80), reason: 'ما يظهر فقط يُبنى');
      // البحث عن فقرة بعيدة يصل إليها
      s.find('الفقرة رقم 2900 ');
      await t.pumpAndSettle();
      final far = s.blocks.whereType<EPara>().firstWhere((x) => x.text.startsWith('الفقرة رقم 2900 '));
      expect(find.byWidgetPredicate((x) => x is TextField && x.controller == s.ctrl(far)), findsOneWidget);
      w.reset();
      s.undo();
      await t.pump();
      under('تراجع', w.elapsedMilliseconds, 1500);
      expect(p.text.length + 0, isPositive);
      expect(s.blocks.whereType<EPara>().elementAt(2).text, 'الفقرة رقم 2 من المستند الطويل للتجربة', reason: 'التراجع يرجع كل ما كُتب متتابعاً');
      expect(t.takeException(), isNull);
    });

    testWidgets('إكسل: 5000 صف × 20 عموداً', (t) async {
      final bytes = buildStyledXlsx([
        XBuildSheet('كبير', [
          [for (var c = 0; c < 20; c++) 'عمود $c'],
          for (var r = 0; r < 5000; r++) [for (var c = 0; c < 20; c++) c == 0 ? 'اسم $r' : '${r * c % 977}'],
        ]),
      ]);
      final w = Stopwatch()..start();
      await pump(t, const Size(412, 915), Brightness.light, ExcelEditorScreen(bytes: bytes, name: 'كبير.xlsx'));
      under('فتح إكسل', w.elapsedMilliseconds, 25000);
      final s = t.state<ExcelEditorScreenState>(find.byType(ExcelEditorScreen));
      w.reset();
      for (var i = 0; i < 20; i++) {
        s.select(i + 1, 1);
        await t.pump(const Duration(milliseconds: 16));
      }
      under('تحديد 20 خلية', w.elapsedMilliseconds, 2500);
      w.reset();
      for (var i = 0; i < 10; i++) {
        s.setCell(i + 1, 2, '${i + 5}');
        await t.pump(const Duration(milliseconds: 16));
      }
      under('كتابة 10 خلايا', w.elapsedMilliseconds, 5000);
      w.reset();
      s.select(4900, 19);
      await t.pumpAndSettle();
      final at = s.grid.cellCenter(4900, 19);
      expect(t.getRect(find.byType(SheetGridView)).contains(at), isTrue, reason: 'القفز لخلية بعيدة يُظهرها: $at');
      under('قفز لآخر الجدول', w.elapsedMilliseconds, 2000);
      s.undo();
      expect(s.sheet.text(10, 2), '${9 * 2 % 977}');
      expect(t.takeException(), isNull);
    });
  });
}
