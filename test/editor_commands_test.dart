import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/excel/excel_ops.dart';
import 'package:nexa/core/excel/xlsx_edit.dart';
import 'package:nexa/core/excel/xlsx_pkg.dart';
import 'package:nexa/core/excel/xlsx_styles.dart';
import 'package:nexa/core/file_store.dart';
import 'package:nexa/core/word/docx_model.dart';
import 'package:nexa/core/word/word_compose.dart';
import 'package:nexa/features/excel_editor/excel_editor_screen.dart';
import 'package:nexa/features/print/print_options_screen.dart';
import 'package:nexa/features/word_editor/drawing_screen.dart';
import 'package:nexa/features/word_editor/word_editor_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// كل زر في محرر وورد ومحرر إكسل يُضغط فعلاً من الشاشة، وتُفحص نتيجته في النموذج وفي الملف بعد الحفظ وإعادة الفتح.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  late Directory tmp;
  String clip = '';
  setUpAll(() async {
    tmp = Directory.systemTemp.createTempSync('nexa_cmd');
    final m = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    for (final ch in ['plugins.flutter.io/path_provider', 'plugins.flutter.io/path_provider_windows']) {
      m.setMockMethodCallHandler(MethodChannel(ch), (call) async => tmp.path);
    }
    await FileStore.instance();
  });

  void size(WidgetTester t, [Size s = const Size(2600, 1500)]) {
    t.view.physicalSize = s;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    clip = '';
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
      if (c.method == 'Clipboard.setData') clip = (c.arguments as Map)['text'] as String;
      if (c.method == 'Clipboard.getData') return {'text': clip};
      return null;
    });
  }

  Finder k(String key) => find.byKey(Key(key));
  Future<void> press(WidgetTester t, String key) async {
    expect(k(key), findsOneWidget, reason: key);
    final at = t.element(k(key)), bar = Scrollable.maybeOf(at);
    // الشريط نفسه فقط: ensureVisible العامة تحرّك صفحة التبويب أيضاً
    if (bar != null) await bar.position.ensureVisible(at.renderObject!, alignment: 0.5);
    await t.pumpAndSettle();
    await t.tap(k(key));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull, reason: key);
  }

  Future<void> menu(WidgetTester t, String key, String item) async {
    await press(t, key);
    await t.tap(find.text(item).last);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull, reason: '$key ← $item');
  }

  /// شاشة قبلها حتى يُفحص الخروج بزر الرجوع.
  Future<void> host(WidgetTester t, Widget page) async {
    await t.pumpWidget(MaterialApp(
      builder: (_, c) => Directionality(textDirection: TextDirection.rtl, child: c!),
      home: Builder(builder: (c) => TextButton(onPressed: () => Navigator.push<void>(c, MaterialPageRoute(builder: (_) => page)), child: const Text('افتح'))),
    ));
    await t.tap(find.text('افتح'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  }

  Future<void> back(WidgetTester t) async {
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
  }

  group('وورد', () {
    Future<WordEditorScreenState> open(WidgetTester t, {List<WPara>? paras, Size s = const Size(2600, 1500)}) async {
      size(t, s);
      final b = buildComposedDocx(WDocSpec(blocks: paras ?? const [WPara('كلمة أولى وثانية'), WPara('الفقرة الثانية'), WPara('الفقرة الثالثة')]));
      await host(t, WordEditorScreen(bytes: b, name: 'تجربة.docx'));
      return t.state<WordEditorScreenState>(find.byType(WordEditorScreen));
    }

    EPara para(WordEditorScreenState s, String text) => s.blocks.whereType<EPara>().firstWhere((p) => p.text == text);
    Future<void> sel(WidgetTester t, WordEditorScreenState s, EPara p, int a, int b) async {
      final c = s.ctrl(p);
      await t.tap(find.byWidgetPredicate((w) => w is TextField && w.controller == c));
      await t.pump();
      c.selectRange(a, b);
      await t.pump();
    }

    Future<void> tab(WidgetTester t, String name) async {
      await t.tap(find.descendant(of: find.byType(TabBar), matching: find.text(name)));
      await t.pumpAndSettle();
    }

    RStyle styleOf(EPara p, String w) => p.segs.firstWhere((x) => x.text.contains(w)).style;
    EPara saved(WordEditorScreenState s, String text) => WordDoc.parse(s.buildBytes()).blocks.whereType<EPara>().firstWhere((p) => p.text == text);

    testWidgets('الرئيسية: كل أزرار الخط على التحديد، وتبقى بعد الحفظ، ومسح التنسيق', (t) async {
      final s = await open(t);
      final p = para(s, 'كلمة أولى وثانية');
      for (final key in ['wed_bold', 'wed_italic', 'wed_underline', 'wed_strike']) {
        await sel(t, s, p, 0, 4);
        await press(t, key);
      }
      await sel(t, s, p, 0, 4);
      await menu(t, 'wed_font', 'Tahoma');
      await sel(t, s, p, 0, 4);
      await menu(t, 'wed_size', '20');
      await sel(t, s, p, 0, 4);
      await press(t, 'wed_color');
      await press(t, 'color_FF0000');
      await sel(t, s, p, 0, 4);
      await press(t, 'wed_highlight');
      await press(t, 'color_FFFF00');
      for (final q in [p, saved(s, p.text)]) {
        final x = styleOf(q, 'كلمة');
        expect([x.bold, x.italic, x.underline, x.strike, x.font, x.size, x.color, x.highlight], [true, true, true, true, 'Tahoma', 20.0, 'FF0000', 'FFFF00']);
        final y = styleOf(q, 'ثانية');
        expect([y.bold, y.color, y.highlight], [false, isNot('FF0000'), null], reason: 'الباقي لم يتغير');
      }
      // إطفاء كل زر يرجّع
      for (final key in ['wed_bold', 'wed_italic', 'wed_underline', 'wed_strike']) {
        await sel(t, s, p, 0, 4);
        await press(t, key);
      }
      var x = styleOf(saved(s, p.text), 'كلمة');
      expect([x.bold, x.italic, x.underline, x.strike], [false, false, false, false]);
      // بلا لون
      await sel(t, s, p, 0, 4);
      await press(t, 'wed_highlight');
      await press(t, 'color_none');
      expect(styleOf(saved(s, p.text), 'كلمة').highlight, isNull);
      await sel(t, s, p, 0, 4);
      await press(t, 'wed_clear');
      x = styleOf(saved(s, p.text), 'كلمة');
      expect([x.color, x.size, x.font], [isNot('FF0000'), isNot(20.0), isNot('Tahoma')]);
    });

    testWidgets('زر عريض بلا تحديد: الكتابة القادمة فقط، واختصارات لوحة المفاتيح', (t) async {
      final s = await open(t);
      final p = para(s, 'الفقرة الثانية');
      await sel(t, s, p, 14, 14);
      await press(t, 'wed_bold');
      final c = s.ctrl(p);
      c.value = TextEditingValue(text: '${c.text}غامق', selection: TextSelection.collapsed(offset: c.text.length + 4));
      await t.pump();
      expect(styleOf(p, 'غامق').bold, isTrue);
      expect(p.segs.first.style.bold, isFalse);
      Future<void> ctrl(LogicalKeyboardKey key) async {
        await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await t.sendKeyEvent(key);
        await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await t.pumpAndSettle();
      }

      await sel(t, s, p, 0, 6);
      await ctrl(LogicalKeyboardKey.keyI);
      expect(p.segs.first.style.italic, isTrue);
      await ctrl(LogicalKeyboardKey.keyU);
      expect(p.segs.first.style.underline, isTrue);
      await ctrl(LogicalKeyboardKey.keyF);
      expect(k('find_field'), findsOneWidget);
    });

    testWidgets('الأنماط والفقرة: كل زر وقائمة، وتبقى بعد الحفظ', (t) async {
      final s = await open(t);
      final p = para(s, 'الفقرة الثانية');
      await sel(t, s, p, 0, 3);
      await menu(t, 'wed_style', 'عنوان 1');
      expect(saved(s, p.text).p.styleId, 'Heading1');
      await menu(t, 'wed_style', 'عادي');
      expect(saved(s, p.text).p.styleId, isNull);
      for (final a in PAlign.values) {
        await press(t, 'wed_align_${a.name}');
        expect(p.p.align, a);
        if (a != PAlign.start) expect(saved(s, p.text).p.align, a, reason: a.name);
      }
      await press(t, 'wed_bullets');
      expect(saved(s, p.text).p.list, PList.bullet);
      await press(t, 'wed_numbers');
      expect(saved(s, p.text).p.list, PList.number);
      await press(t, 'wed_numbers');
      expect(saved(s, p.text).p.list, PList.none);
      await press(t, 'wed_indent_more');
      await press(t, 'wed_indent_more');
      expect(saved(s, p.text).p.indStart, 1134);
      await press(t, 'wed_indent_less');
      expect(saved(s, p.text).p.indStart, 567);
      await press(t, 'wed_indent_less');
      await press(t, 'wed_indent_less');
      expect(saved(s, p.text).p.indStart, 0, reason: 'لا ينزل عن الصفر');
      await menu(t, 'wed_line', '1.5');
      expect(saved(s, p.text).p.line, 1.5);
      await menu(t, 'wed_spacing', 'قبل 6، بعد 6');
      expect([saved(s, p.text).p.before, saved(s, p.text).p.after], [6.0, 6.0]);
      await press(t, 'wed_ltr');
      expect(saved(s, p.text).p.rtl, isFalse);
      await press(t, 'wed_rtl');
      expect(saved(s, p.text).p.rtl, isTrue);
      expect(para(s, 'الفقرة الثالثة').p.align, isNot(PAlign.justify), reason: 'فقرة ثانية لم تتغير');
    });

    testWidgets('المسطرة: السحب يغيّر المسافات، والإخفاء والإظهار', (t) async {
      final s = await open(t);
      final p = para(s, 'الفقرة الثانية');
      await sel(t, s, p, 0, 0);
      await t.drag(k('ruler_start'), const Offset(-80, 0));
      await t.pumpAndSettle();
      expect(p.p.indStart, greaterThan(400));
      await t.drag(k('ruler_end'), const Offset(80, 0));
      await t.pumpAndSettle();
      expect(p.p.indEnd, greaterThan(400));
      await t.drag(k('ruler_first'), const Offset(-60, 0));
      await t.pumpAndSettle();
      expect(p.p.firstLine, greaterThan(200));
      final q = saved(s, p.text).p;
      expect([q.indStart, q.indEnd, q.firstLine], [p.p.indStart, p.p.indEnd, p.p.firstLine]);
      await tab(t, 'عرض');
      await press(t, 'wed_ruler');
      expect(k('ruler_start'), findsNothing);
      await press(t, 'wed_ruler');
      expect(k('ruler_start'), findsOneWidget);
    });

    testWidgets('إدراج: جدول وكل أوامر الصفوف والأعمدة والتظليل، ثم الحذف والتراجع والإعادة', (t) async {
      final s = await open(t);
      await sel(t, s, para(s, 'الفقرة الثانية'), 0, 0);
      await tab(t, 'إدراج');
      await press(t, 'wed_ins_table');
      await press(t, 'tbl_الصفوف_add');
      await press(t, 'tbl_ok');
      ETable tb() => s.blocks.whereType<ETable>().single;
      expect([tb().rows.length, tb().cols], [4, 3]);
      final c0 = s.ctrl(tb().rows[0][0].paras.first);
      c0.value = TextEditingValue(text: '${c0.text}الاسم', selection: TextSelection.collapsed(offset: c0.text.length + 5));
      await t.pumpAndSettle();
      await tab(t, 'الجدول');
      for (final (key, rows, cols) in const [('tbl_row_below', 5, 3), ('tbl_row_above', 6, 3), ('tbl_col_after', 6, 4), ('tbl_col_before', 6, 5), ('tbl_del_row', 5, 5), ('tbl_del_col', 5, 4)]) {
        await press(t, key);
        expect([tb().rows.length, tb().cols], [rows, cols], reason: key);
        final again = WordDoc.parse(s.buildBytes()).blocks.whereType<ETable>().single;
        expect([again.rows.length, again.cols], [rows, cols], reason: '$key بعد الحفظ');
        expect(again.rows.every((r) => r.length == cols), isTrue);
      }
      expect(tableParas(tb()).map((p) => p.text), contains('الاسم'), reason: 'المحتوى بقي بعد كل العمليات');
      await press(t, 'tbl_shade');
      await press(t, 'color_92D050');
      expect(WordDoc.parse(s.buildBytes()).blocks.whereType<ETable>().single.rows.expand((r) => r).where((c) => c.shade == '92D050').length, 1);
      final n = s.blocks.length;
      await press(t, 'wed_delete_block');
      await press(t, 'danger_yes');
      expect(s.blocks.whereType<ETable>(), isEmpty);
      await press(t, 'wed_undo');
      expect(s.blocks.length, n);
      await press(t, 'wed_redo');
      expect(s.blocks.whereType<ETable>(), isEmpty);
    });

    testWidgets('إدراج: مربع نص بألوانه وحجمه، فقرة، فاصل صفحة، ورسم باليد بقلم وممحاة وتراجع وإعادة تعديل', (t) async {
      final s = await open(t);
      await sel(t, s, para(s, 'الفقرة الثانية'), 0, 0);
      await tab(t, 'إدراج');
      await press(t, 'wed_ins_textbox');
      final box = s.blocks.whereType<ETextBox>().single;
      final bc = s.ctrl(box.para);
      bc.value = TextEditingValue(text: '${bc.text}ملاحظة', selection: TextSelection.collapsed(offset: bc.text.length + 6));
      await t.pumpAndSettle();
      await tab(t, 'مربع النص');
      await press(t, 'box_border');
      await press(t, 'color_C00000');
      await press(t, 'box_fill');
      await press(t, 'color_FFE699');
      final w = box.widthCm;
      await t.drag(find.byType(Slider).first, const Offset(40, 0));
      await t.pumpAndSettle();
      final now = s.blocks.whereType<ETextBox>().single;
      expect(now.widthCm, isNot(w));
      final again = WordDoc.parse(s.buildBytes()).blocks.whereType<ETextBox>().single;
      expect([again.border, again.fill, again.para.text], ['C00000', 'FFE699', 'ملاحظة']);
      expect(again.widthCm, closeTo(now.widthCm, 0.05));

      await tab(t, 'إدراج');
      final n = s.blocks.length;
      await press(t, 'wed_ins_para');
      expect(s.blocks.length, n + 1);
      await press(t, 'wed_ins_break');
      expect(find.text('  صفحة جديدة  '), findsOneWidget);

      await press(t, 'wed_ins_draw');
      expect(find.byType(DrawingScreen), findsOneWidget);
      // بلا رسم: رسالة ولا يخرج
      await press(t, 'draw_done');
      expect(find.text('ارسم شيئاً أولاً'), findsOneWidget);
      final at = t.getCenter(k('draw_canvas'));
      Future<void> stroke(Offset a, Offset b) async {
        final g = await t.startGesture(a);
        await g.moveTo(Offset.lerp(a, b, 0.5)!);
        await g.moveTo(b);
        await g.up();
        await t.pump();
      }

      await stroke(at - const Offset(200, 0), at + const Offset(200, 0));
      await stroke(at - const Offset(200, 120), at + const Offset(200, -120));
      await press(t, 'draw_eraser');
      await stroke(at - const Offset(5, 125), at - const Offset(-5, 115));
      await press(t, 'draw_undo'); // يرجع الممسوح
      await press(t, 'draw_pen');
      await t.runAsync(() async {
        await t.tap(k('draw_done'));
        for (var i = 0; i < 40 && find.byType(DrawingScreen).evaluate().isNotEmpty; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          await t.pump(const Duration(milliseconds: 100));
        }
      });
      await t.pumpAndSettle();
      final im = s.blocks.whereType<EImage>().single;
      expect((im.strokes! as List).length, 2, reason: 'الخطان بعد التراجع عن المسح');
      expect(im.png.sublist(1, 4), 'PNG'.codeUnits);
      for (final a in ['start', 'end', 'center']) {
        await press(t, 'img_align_$a');
        expect(s.blocks.whereType<EImage>().single.align.name, a);
      }
      await press(t, 'img_edit_draw');
      expect(find.byType(DrawingScreen), findsOneWidget);
      await back(t);
      expect(WordDoc.parse(s.buildBytes()).blocks.whereType<EImage>().single.png.length, greaterThan(500), reason: 'الرسم داخل الملف');
    });

    testWidgets('البحث: التالي والسابق والعدد، واستبدال واحد ثم الكل، والتراجع', (t) async {
      final s = await open(t);
      await press(t, 'wed_search');
      await t.enterText(k('find_field'), 'الفقرة');
      await press(t, 'find_next');
      String count() => t.widget<Text>(k('find_count')).data!;
      expect(count(), '1/2');
      await press(t, 'find_next');
      expect(count(), '2/2');
      await press(t, 'find_prev');
      expect(count(), '1/2');
      await t.enterText(k('repl_field'), 'البند');
      await press(t, 'repl_one');
      expect(s.blocks.whereType<EPara>().map((p) => p.text), containsAll(['البند الثانية', 'الفقرة الثالثة']));
      expect(count(), '1/1');
      await press(t, 'repl_all');
      expect(s.blocks.whereType<EPara>().map((p) => p.text), containsAll(['البند الثانية', 'البند الثالثة']));
      await press(t, 'wed_undo');
      await press(t, 'wed_undo');
      expect(s.blocks.whereType<EPara>().map((p) => p.text), containsAll(['الفقرة الثانية', 'الفقرة الثالثة']));
    });

    testWidgets('الطباعة تفتح شاشتها، والخروج: يسأل قبل الحفظ ولا يسأل بعده', (t) async {
      final s = await open(t);
      await sel(t, s, para(s, 'الفقرة الثانية'), 0, 6);
      await press(t, 'wed_bold');
      await t.tap(k('wed_print'));
      for (var i = 0; i < 20 && find.byType(PrintOptionsScreen).evaluate().isEmpty; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(find.byType(PrintOptionsScreen), findsOneWidget);
      t.state<NavigatorState>(find.byType(Navigator).first).pop();
      await t.pump(const Duration(milliseconds: 100));
      await t.pump(const Duration(seconds: 1));
      await t.pump(const Duration(seconds: 1));
      await back(t);
      expect(find.text('تغييرات غير محفوظة'), findsOneWidget);
      await t.tap(find.text('البقاء'));
      await t.pumpAndSettle();
      expect(find.byType(WordEditorScreen), findsOneWidget);
      // حفظ
      await t.runAsync(() async {
        await t.tap(k('wed_save'));
        for (var i = 0; i < 60 && find.text('تم ✅').evaluate().isEmpty; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          await t.pump(const Duration(milliseconds: 100));
        }
      });
      expect(find.text('تم ✅'), findsOneWidget);
      await t.pumpAndSettle();
      await back(t); // نافذة النتيجة
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await t.pumpAndSettle();
      await back(t);
      expect(find.text('تغييرات غير محفوظة'), findsNothing, reason: 'محفوظ: يخرج مباشرة');
      expect(find.byType(WordEditorScreen), findsNothing);
      await t.pump(const Duration(seconds: 5));
    });

    testWidgets('الهاتف: قائمة «المزيد» فيها الإعادة والطباعة', (t) async {
      final s = await open(t, s: const Size(412, 915));
      final p = para(s, 'الفقرة الثانية');
      await sel(t, s, p, 0, 6);
      s.styleSel((x) => x.copyWith(bold: true));
      await t.pump();
      await press(t, 'wed_undo');
      await menu(t, 'editor_more', 'إعادة');
      expect(para(s, 'الفقرة الثانية').segs.first.style.bold, isTrue);
    });
  });

  group('إكسل', () {
    final src = File('test/fixtures/excel_ops.xlsx').readAsBytesSync();
    Future<ExcelEditorScreenState> open(WidgetTester t, {Size s = const Size(2600, 1500)}) async {
      size(t, s);
      await host(t, ExcelEditorScreen(bytes: ensureXlsx(src), name: 'كشف.xlsx'));
      return t.state<ExcelEditorScreenState>(find.byType(ExcelEditorScreen));
    }

    Future<void> cell(WidgetTester t, int r, int c) async {
      await t.tapAt(t.state<ExcelEditorScreenState>(find.byType(ExcelEditorScreen)).grid.cellCenter(r, c));
      await t.pump();
    }

    Future<void> range(WidgetTester t, int r1, int c1, int r2, int c2) async {
      await cell(t, r1, c1);
      await press(t, 'xed_extend');
      await cell(t, r2, c2);
      await press(t, 'xed_extend');
    }

    Future<void> tab(WidgetTester t, String name) async {
      await t.tap(find.descendant(of: find.byType(TabBar), matching: find.text(name)));
      await t.pumpAndSettle();
    }

    (XSheet, XStyles) saved(ExcelEditorScreenState s) {
      s.sheet.write();
      final p = XlsxPkg(Uint8List.fromList(s.pkg.save()));
      return (p.sheet(s.sheetIndex), XStyles(p));
    }

    CellLook lookOf(ExcelEditorScreenState s, int r, int c) {
      final (sh, st) = saved(s);
      return st.look(sh.cell(r, c)?.style ?? 0);
    }

    testWidgets('الرئيسية: كل أزرار التنسيق على نطاق، وتبقى بعد الحفظ', (t) async {
      final s = await open(t);
      await range(t, 2, 0, 3, 1);
      expect(t.widget<Text>(k('xed_ref')).data, 'A3:B4');
      for (final key in ['xed_bold', 'xed_italic', 'xed_underline', 'xed_strike', 'xed_wrap', 'xed_align_center']) {
        await press(t, key);
      }
      await menu(t, 'xed_font', 'Tahoma');
      await menu(t, 'xed_size', '16');
      await press(t, 'xed_color');
      await press(t, 'xcolor_C00000');
      await press(t, 'xed_fill');
      await press(t, 'xcolor_FFE699');
      await menu(t, 'xed_border', 'كل الحدود');
      for (final (r, c) in [(2, 0), (3, 1)]) {
        final l = lookOf(s, r, c);
        expect([l.bold, l.italic, l.underline, l.strike, l.wrap, l.hAlign, l.font, l.size, l.color, l.fill], [true, true, true, true, true, 'center', 'Tahoma', 16.0, 'C00000', 'FFE699'], reason: '$r,$c');
      }
      expect(lookOf(s, 5, 0).bold, isFalse, reason: 'خارج النطاق لم يتغير');
      for (final key in ['xed_bold', 'xed_italic', 'xed_underline', 'xed_strike', 'xed_wrap']) {
        await press(t, key);
      }
      final l = lookOf(s, 2, 0);
      expect([l.bold, l.italic, l.underline, l.strike, l.wrap], [false, false, false, false, false]);
      await press(t, 'xed_fill');
      await press(t, 'xcolor_none');
      expect(lookOf(s, 2, 0).fill, isNull);
      for (final a in ['right', 'left']) {
        await press(t, 'xed_align_$a');
        expect(lookOf(s, 2, 0).hAlign, a);
      }
      await menu(t, 'xed_border', 'بدون حدود');
      // تنسيق الأرقام: كل صيغة
      await cell(t, 2, 2);
      for (final (code, label) in numberFormats) {
        await menu(t, 'xed_numfmt', label);
        expect(lookOf(s, 2, 2).numFmt, code, reason: label);
      }
      expect(s.sheet.text(2, 2), '900', reason: 'القيمة نفسها لم تتغير');
    });

    testWidgets('دمج وإلغاء، والتراجع والإعادة', (t) async {
      final s = await open(t);
      await range(t, 11, 0, 11, 2);
      await press(t, 'xed_merge');
      expect(saved(s).$1.merges, contains('A12:C12'));
      await press(t, 'xed_unmerge');
      expect(saved(s).$1.merges, isNot(contains('A12:C12')));
      expect(saved(s).$1.merges, contains('A1:G1'), reason: 'دمج العنوان بقي');
      await press(t, 'xed_undo');
      expect(s.sheet.merges, contains('A12:C12'));
      await press(t, 'xed_redo');
      expect(s.sheet.merges, isNot(contains('A12:C12')));
    });

    testWidgets('نسخ ولصق (المعادلة تتبع مكانها)، وقص ولصق (المعادلة تبقى كما هي)، ولصق من خارج البرنامج', (t) async {
      final s = await open(t);
      await range(t, 2, 2, 2, 4);
      await press(t, 'xed_copy');
      expect(clip, '900\t100\t1000');
      await cell(t, 12, 2);
      await press(t, 'xed_paste');
      expect([s.sheet.text(12, 2), s.sheet.text(12, 3), s.sheet.cell(12, 4)!.formula], ['900', '100', 'C13+D13']);
      expect(s.sheet.cell(2, 4)!.formula, 'C3+D3');
      await cell(t, 3, 4);
      await press(t, 'xed_cut');
      expect(s.sheet.text(3, 4), '');
      await cell(t, 14, 4);
      await press(t, 'xed_paste');
      expect(s.sheet.cell(14, 4)!.formula, 'C4+D4', reason: 'القص لا يغيّر المراجع (مثل إكسل)');
      clip = 'سعد\t٥٠٠\nمنى\t007\n';
      await cell(t, 16, 0);
      await press(t, 'xed_paste');
      expect([s.sheet.text(16, 0), s.sheet.cell(16, 1)!.kind, s.sheet.text(16, 1), s.sheet.text(17, 1)], ['سعد', XKind.num, '500', '007']);
      expect(s.sheet.cell(17, 1)!.kind, isNot(XKind.num), reason: 'الأصفار بالبداية تبقى');
      expect(saved(s).$1.text(17, 0), 'منى');
    });

    testWidgets('الفرز والتصفية وإظهار الكل وإزالة تمييز المكرر', (t) async {
      final s = await open(t);
      await cell(t, 2, 2);
      await tab(t, 'بيانات');
      List<String> col() => [for (final r in dataRows(s.sheet)) s.sheet.text(r, 2)];
      await press(t, 'xed_sort_asc');
      expect(col().where((x) => x.isNotEmpty).map(num.parse).toList(), [700, 900, 900, 1100, 1200, 1500]);
      await press(t, 'xed_sort_desc');
      expect(col().where((x) => x.isNotEmpty).map(num.parse).toList(), [1500, 1200, 1100, 900, 900, 700]);
      for (final r in dataRows(s.sheet)) {
        if (s.sheet.text(r, 0).isEmpty) continue;
        expect(num.parse(s.sheet.text(r, 4)), num.parse(s.sheet.text(r, 2)) + num.parse(s.sheet.text(r, 3)), reason: 'معادلة الصف ${r + 1} تتبع صفها');
      }
      await cell(t, 2, 1);
      await press(t, 'xed_filter');
      await press(t, 'xf_الصيانة');
      await press(t, 'xf_ok');
      expect([for (final r in dataRows(s.sheet)) if (rowHidden(s.sheet, r)) s.sheet.text(r, 1)], ['الصيانة']);
      expect([for (final r in s.sheet.rows.keys) if (rowHidden(saved(s).$1, r)) r].length, 1);
      expect(saved(s).$1.doc.toXmlString(), contains('blank="1"'));
      // زر التصفية على عنوان عمود آخر، بشرط رقمي: الشرطان معاً
      final head = filtersOf(s.sheet)!.area.$1;
      await t.tapAt(s.grid.filterCenter(head, 2));
      await t.pumpAndSettle();
      await t.tap(find.text('شرط'));
      await t.pumpAndSettle();
      await press(t, 'xf_op1');
      await t.tap(find.text('أكبر من').last);
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const Key('xf_val1')), '1000');
      await press(t, 'xf_ok');
      final left = [for (final r in dataRows(s.sheet)) if (!rowHidden(s.sheet, r)) r];
      expect(left, isNotEmpty);
      expect(left.every((r) => num.parse(s.sheet.text(r, 2)) > 1000 && s.sheet.text(r, 1) != 'الصيانة'), isTrue);
      await press(t, 'xed_unfilter');
      expect(s.sheet.rows.keys.where((r) => rowHidden(s.sheet, r)), isEmpty);
      await cell(t, 2, 0);
      await press(t, 'xed_dups');
      expect(duplicateCells(s.sheet).length, 2);
      await press(t, 'xed_undups');
      expect(duplicateCells(s.sheet), isEmpty);
    });

    testWidgets('الصفوف والأعمدة: إضافة وحذف، والمعادلات تتعدّل، ومسح المحتوى', (t) async {
      final s = await open(t);
      await cell(t, 3, 2);
      await tab(t, 'بيانات');
      final total = s.sheet.cell(9, 2)!.text;
      await press(t, 'xed_row_above');
      expect(s.sheet.cell(10, 2)!.formula, 'SUM(C3:C10)');
      await press(t, 'xed_row_below');
      expect(s.sheet.cell(11, 2)!.formula, 'SUM(C3:C11)');
      await press(t, 'xed_col_before');
      expect(s.sheet.cell(11, 3)!.formula, 'SUM(D3:D11)');
      await press(t, 'xed_col_after');
      expect(s.sheet.cell(11, 4)!.formula, 'SUM(E3:E11)');
      expect(s.sheet.cell(11, 4)!.text, total, reason: 'الإجمالي نفسه');
      await press(t, 'xed_del_cols');
      await press(t, 'xed_del_rows');
      expect(saved(s).$1.cell(10, 3)!.text, total);
      for (var i = 0; i < 6; i++) {
        await press(t, 'xed_undo');
      }
      expect([s.sheet.cell(9, 2)!.formula, s.sheet.text(3, 0)], ['SUM(C3:C9)', 'سارة حسن'], reason: 'التراجع يرجّع كل شيء');
      await cell(t, 2, 6);
      await press(t, 'xed_clear');
      expect(s.sheet.text(2, 6), '');
    });

    testWidgets('المعادلات التلقائية الخمس على عمود محدد', (t) async {
      final s = await open(t);
      await tab(t, 'صيغ');
      // عمود جديد بقيم معروفة في I
      for (final (i, v) in const [4, 8, 6].indexed) {
        s.setCell(2 + i, 8, '$v');
      }
      await t.pump();
      const want = {'SUM': '18', 'AVERAGE': '6', 'COUNT': '3', 'MIN': '4', 'MAX': '8'};
      for (final f in AggFn.values) {
        await range(t, 2, 8, 4, 8);
        await press(t, 'xed_fn_${f.name}');
        expect(s.sheet.cell(5, 8)!.formula, '${f.fn}(I3:I5)');
        expect(double.parse(s.sheet.cell(5, 8)!.text), double.parse(want[f.fn]!), reason: f.fn);
        await press(t, 'xed_undo');
      }
    });

    testWidgets('البحث والاستبدال يتجاهلان الهمزات، والتبديل بين الأوراق يحفظ التعديل', (t) async {
      final s = await open(t);
      await press(t, 'xed_search');
      await t.enterText(k('xfind_field'), 'احمد');
      await press(t, 'xfind_next');
      expect(t.widget<Text>(k('xfind_count')).data, '1/2');
      await press(t, 'xfind_next');
      expect(t.widget<Text>(k('xfind_count')).data, '2/2');
      await t.enterText(k('xrepl_field'), 'حامد');
      await press(t, 'xrepl_all');
      expect([s.sheet.text(2, 0), s.sheet.text(6, 0)], ['حامد علي', 'حامد علي']);
      await press(t, 'xed_undo');
      expect(s.sheet.text(2, 0), 'أحمد علي');
      await press(t, 'xed_redo');
      await t.pump(const Duration(seconds: 6)); // رسالة الاستبدال تختفي
      await t.pumpAndSettle();
      await press(t, 'xsheet_1');
      expect(s.sheet.text(1, 0), 'خالد نوري');
      await cell(t, 1, 2);
      await t.enterText(k('xed_formula'), '٨٥٠');
      // بلا ضغط إدخال: الانتقال لورقة أخرى يُدخلها
      await press(t, 'xsheet_0');
      expect(s.sheet.text(2, 0), 'حامد علي');
      await press(t, 'xsheet_1');
      expect([s.sheet.text(1, 2), s.sheet.cell(1, 2)!.kind], ['850', XKind.num]);
    });

    testWidgets('تحديد عمود كامل من رأسه، والطباعة، والخروج قبل الحفظ وبعده، وكتابة لم تُدخل', (t) async {
      final s = await open(t);
      await t.tapAt(s.grid.colHeadCenter(2));
      await t.pump();
      await press(t, 'xed_italic');
      expect([lookOf(s, 2, 2).italic, lookOf(s, 8, 2).italic, lookOf(s, 2, 1).italic], [true, true, false]);
      await press(t, 'xed_undo');
      await cell(t, 2, 2);
      await t.tap(k('xed_print'));
      for (var i = 0; i < 20 && find.byType(PrintOptionsScreen).evaluate().isEmpty; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(find.byType(PrintOptionsScreen), findsOneWidget);
      t.state<NavigatorState>(find.byType(Navigator).first).pop();
      await t.pump(const Duration(milliseconds: 100));
      await t.pump(const Duration(seconds: 1));
      await t.pump(const Duration(seconds: 1));
      Future<void> save() async {
        await t.runAsync(() async {
          await t.tap(k('xed_save'));
          for (var i = 0; i < 60 && find.text('تم ✅').evaluate().isEmpty; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 50));
            await t.pump(const Duration(milliseconds: 100));
          }
        });
        await t.pumpAndSettle();
        expect(find.text('تم ✅'), findsOneWidget);
        await back(t);
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await t.pumpAndSettle();
      }

      await save();
      // كتابة في الشريط بلا إدخال: الخروج يسأل ولا يضيّعها
      await t.enterText(k('xed_formula'), '777');
      await t.pump();
      await back(t);
      expect(find.text('تغييرات غير محفوظة'), findsOneWidget);
      await t.tap(find.text('البقاء'));
      await t.pumpAndSettle();
      // الحفظ الثاني يحدّث الملف نفسه بلا نسخة جديدة
      final count = (await FileStore.instance()).files.where((f) => f.name.startsWith('كشف')).length;
      await t.runAsync(() async {
        await t.tap(k('xed_save'));
        for (var i = 0; i < 60 && find.textContaining('حُفظ في').evaluate().isEmpty; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          await t.pump(const Duration(milliseconds: 100));
        }
      });
      expect(find.textContaining('حُفظ في'), findsOneWidget);
      expect((await FileStore.instance()).files.where((f) => f.name.startsWith('كشف')).length, count);
      final last = (await t.runAsync(() async => XlsxPkg(await File((await FileStore.instance()).files.firstWhere((f) => f.name.startsWith('كشف')).path).readAsBytes())))!;
      expect(last.sheet(0).text(2, 2), '777');
      await back(t);
      expect(find.text('تغييرات غير محفوظة'), findsNothing);
      expect(find.byType(ExcelEditorScreen), findsNothing);
      await t.pump(const Duration(seconds: 5));
    });

    testWidgets('لوحة المفاتيح: الأسهم وShift وEnter وDelete والنسخ والتراجع', (t) async {
      final s = await open(t);
      final g = await t.startGesture(s.grid.cellCenter(2, 2), kind: PointerDeviceKind.mouse);
      await g.up();
      await t.pumpAndSettle();
      expect(s.selRef, 'C3');
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.pump();
      expect(s.selRef, 'C4');
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await t.pump();
      expect(s.selRef, 'B4', reason: 'الجدول من اليمين لليسار');
      await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await t.pump();
      expect(s.selRef, 'B4:C4');
      await t.sendKeyEvent(LogicalKeyboardKey.delete);
      await t.pump();
      expect([s.sheet.text(3, 1), s.sheet.text(3, 2)], ['', '']);
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await t.pump();
      expect([s.sheet.text(3, 1), s.sheet.text(3, 2)], ['الإدارة', '1200']);
    });
  });
}
