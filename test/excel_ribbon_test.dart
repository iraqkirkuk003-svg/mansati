import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/excel/excel_ops.dart';
import 'package:nexa/core/excel/formula_catalog.dart';
import 'package:nexa/core/excel/formula_engine.dart';
import 'package:nexa/core/excel/sheet_objects.dart';
import 'package:nexa/core/excel/workbook_calc.dart';
import 'package:nexa/core/excel/xlsx_edit.dart';
import 'package:nexa/core/excel/xlsx_more.dart';
import 'package:nexa/core/excel/xlsx_pkg.dart';
import 'package:nexa/core/excel/xlsx_styles.dart';
import 'package:nexa/features/excel_editor/excel_editor_screen.dart';
import 'package:nexa/features/excel_editor/excel_grid.dart';
import 'package:nexa/glass.dart';
import 'package:nexa/theme.dart';

import 'screens_test.dart' show loadFonts;
import 'package:shared_preferences/shared_preferences.dart';

/// كل أوامر تبويبات إكسل الثمانية من الشاشة نفسها، والنتيجة تُقرأ من الملف بعد حفظه. الملفات الناتجة تُفتح أيضاً
/// ببرنامج مستقل (ci/verify_outputs.py بـ openpyxl، وLibreOffice محلياً).
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  final look = File('test/fixtures/sheet_look.xlsx').readAsBytesSync();
  final ops = File('test/fixtures/excel_ops.xlsx').readAsBytesSync();
  final out = Directory('build/test_out/excel_editor')..createSync(recursive: true);
  final shots = Directory('build/test_out/responsive')..createSync(recursive: true);
  final shotKey = GlobalKey();
  var clip = '';

  setUpAll(loadFonts);

  Finder k(String key) => find.byKey(Key(key));

  Future<ExcelEditorScreenState> open(WidgetTester t, Uint8List b, {Size s = const Size(3400, 1300), bool gold = true, TargetPlatform platform = TargetPlatform.windows}) async {
    t.view
      ..physicalSize = s
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
      if (c.method == 'Clipboard.setData') clip = (c.arguments as Map)['text'] as String;
      if (c.method == 'Clipboard.getData') return {'text': clip};
      return null;
    });
    final base = gold ? buildTheme(Brightness.dark, gold: true) : buildTheme(Brightness.light);
    await t.pumpWidget(RepaintBoundary(
      key: shotKey,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: applyGlass(base.copyWith(platform: platform), 0.55, glassColors(dark: gold, gold: gold)),
        builder: (_, c) => Directionality(textDirection: TextDirection.rtl, child: GlassBackdrop(child: c!)),
        home: ExcelEditorScreen(bytes: ensureXlsx(b), name: 'كشف.xlsx'),
      ),
    ));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    return t.state(find.byType(ExcelEditorScreen));
  }

  Future<void> shot(WidgetTester t, String name) async {
    await t.runAsync(() async {
      final im = await (shotKey.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
      final b = await im.toByteData(format: ui.ImageByteFormat.png);
      File('${shots.path}/xl_$name.png').writeAsBytesSync(b!.buffer.asUint8List());
    });
  }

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

  Future<void> drop(WidgetTester t, String key, String item) => menu(t, key, item);

  Future<void> tab(WidgetTester t, String name) async {
    await t.tap(find.descendant(of: find.byType(TabBar), matching: find.text(name)));
    await t.pumpAndSettle();
  }

  /// ضغطة فأرة بوقتها الحقيقي (وقت الأحداث في الاختبار صفر دائماً فتُحسب كل ضغطتين مزدوجتين).
  var clock = 0;
  Duration later([int ms = 1000]) => Duration(milliseconds: clock += ms);
  Future<void> click(WidgetTester t, Offset p, {int after = 1000}) async {
    final g = await t.createGesture(kind: PointerDeviceKind.mouse);
    await g.down(p, timeStamp: later(after));
    await t.pump(const Duration(milliseconds: 20));
    await g.up(timeStamp: later(20));
  }

  Future<void> cell(WidgetTester t, int r, int c) async {
    await click(t, t.state<ExcelEditorScreenState>(find.byType(ExcelEditorScreen)).grid.cellCenter(r, c));
    await t.pump(const Duration(milliseconds: 400));
  }

  /// تحديد بسحب الفأرة كما يفعل المستخدم.
  Future<void> range(WidgetTester t, int r1, int c1, int r2, int c2) async {
    final g = t.state<ExcelEditorScreenState>(find.byType(ExcelEditorScreen)).grid;
    final p = await t.createGesture(kind: PointerDeviceKind.mouse);
    await p.down(g.cellCenter(r1, c1), timeStamp: later());
    await t.pump(const Duration(milliseconds: 30));
    await p.moveTo(Offset.lerp(g.cellCenter(r1, c1), g.cellCenter(r2, c2), 0.5)!);
    await p.moveTo(g.cellCenter(r2, c2));
    await t.pump(const Duration(milliseconds: 30));
    await p.up();
    await t.pump(const Duration(milliseconds: 400));
  }

  Future<void> type(WidgetTester t, String v) async {
    await t.enterText(k('xed_formula'), v);
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
  }

  /// الملف كما يُحفظ، مقروءاً من جديد.
  XlsxPkg saved(ExcelEditorScreenState s, [String? name]) {
    s.sheet.write();
    final b = Uint8List.fromList(s.pkg.save());
    if (name != null) File('${out.path}/ribbon_$name.xlsx').writeAsBytesSync(b);
    return XlsxPkg(b);
  }

  CellLook lookAt(XlsxPkg p, int sheet, int r, int c) => XStyles(p).look(p.sheet(sheet).cell(r, c)?.style ?? 0);

  testWidgets('شكل ملف حقيقي: ألوان السمة والحدود والدمج والتنسيق الشرطي والرسوم، وصور كل التبويبات', (t) async {
    for (final (tag, size, gold, platform) in const [('laptop', Size(1366, 768), true, TargetPlatform.windows), ('phone', Size(412, 915), true, TargetPlatform.android), ('light', Size(1366, 768), false, TargetPlatform.windows)]) {
      final s = await open(t, look, s: size, gold: gold, platform: platform);
      expect(s.sheet.text(14, 3), isNotEmpty, reason: 'معادلة بلا قيمة محفوظة تُحسب عند الفتح');
      for (final name in ['ملف', 'الصفحة الرئيسية', 'إدراج', 'تخطيط الصفحة', 'صيغ', 'بيانات', 'مراجعة', 'عرض']) {
        await t.ensureVisible(find.descendant(of: find.byType(TabBar), matching: find.text(name)));
        await t.pumpAndSettle();
        await tab(t, name);
        await shot(t, '${tag}_$name');
        expect(t.takeException(), isNull, reason: '$tag $name');
      }
      s.openSheet(2);
      await t.pumpAndSettle();
      await shot(t, '${tag}_رسوم');
      await t.pumpWidget(const SizedBox());
    }
  });

  testWidgets('الصفحة الرئيسية: الحدود كلها، المحاذاة، الاتجاه، المنازل، الأنماط، نسخ التنسيق، التعبئة والمسح', (t) async {
    final s = await open(t, ops);
    await range(t, 2, 2, 4, 3);
    expect(s.selRef, 'C3:D5');
    await menu(t, 'xed_border', 'حدود خارجية');
    var p = saved(s);
    expect((lookAt(p, 0, 2, 2).top, lookAt(p, 0, 2, 2).start, lookAt(p, 0, 3, 2).top), (('thin', '000000'), ('thin', '000000'), lookAt(XlsxPkg(ops), 0, 3, 2).top));
    await menu(t, 'xed_border', 'حد سفلي مزدوج');
    expect(lookAt(saved(s), 0, 4, 3).bottom, ('double', '000000'));
    await menu(t, 'xed_border', 'نوع الخط ولونه…');
    await press(t, 'xb_dashed');
    await press(t, 'xb_inner');
    await press(t, 'xdlg_ok');
    expect(lookAt(saved(s), 0, 3, 3).top, ('dashed', '000000'));
    await menu(t, 'xed_border', 'بدون حدود');
    expect(lookAt(saved(s), 0, 3, 3).border, isFalse);

    for (final (key, read) in <(String, bool Function(CellLook))>[
      ('xed_valign_top', (l) => l.vAlign == 'top'),
      ('xed_valign_center', (l) => l.vAlign == 'center'),
      ('xed_valign_bottom', (l) => l.vAlign == null),
      ('xed_indent', (l) => l.indent == 1),
      ('xed_outdent', (l) => l.indent == 0),
      ('xed_dunderline', (l) => l.doubleUnderline),
      ('xed_super', (l) => l.script == 'superscript'),
      ('xed_sub', (l) => l.script == 'subscript'),
      ('xed_percent', (l) => l.numFmt == '0%'),
      ('xed_dec_more', (l) => l.numFmt == '0.0%'),
      ('xed_comma', (l) => l.numFmt == '#,##0'),
      ('xed_dec_more', (l) => l.numFmt == '#,##0.0'),
      ('xed_dec_more', (l) => l.numFmt == '#,##0.00'),
      ('xed_dec_less', (l) => l.numFmt == '#,##0.0'),
    ]) {
      await press(t, key);
      p = saved(s);
      expect([read(lookAt(p, 0, 2, 2)), read(lookAt(p, 0, 4, 3))], [true, true], reason: key);
    }
    await menu(t, 'xed_rotate', 'مائل لأعلى');
    expect(lookAt(saved(s), 0, 2, 2).rotation, 45);
    await menu(t, 'xed_rotate', 'أفقي');
    final size = lookAt(saved(s), 0, 2, 2).size!;
    await press(t, 'xed_grow');
    expect(lookAt(saved(s), 0, 2, 2).size, greaterThan(size));
    await press(t, 'xed_shrink');
    expect(lookAt(saved(s), 0, 2, 2).size, size);

    // نمط جاهز، ثم نسخه بفرشاة التنسيق إلى مكان آخر
    await cell(t, 2, 2);
    await press(t, 'xed_styles');
    await press(t, 'xstyle_0');
    expect((lookAt(saved(s), 0, 2, 2).fill, lookAt(saved(s), 0, 2, 2).color), ('C6EFCE', '006100'));
    await press(t, 'xed_painter');
    await cell(t, 6, 3);
    await t.pumpAndSettle();
    expect(lookAt(saved(s), 0, 6, 3).fill, 'C6EFCE');

    // تنسيق الخلايا الكامل
    await press(t, 'xed_format_cells');
    await t.tap(find.text('تنسيق الخلايا…').last);
    await t.pumpAndSettle();
    await t.enterText(k('xcf_size'), '٢٢');
    await drop(t, 'xcf_h', 'يسار');
    await press(t, 'xcf_shrink');
    await press(t, 'xdlg_ok');
    final l = lookAt(saved(s), 0, 6, 3);
    expect((l.size, l.hAlign, l.shrink), (22, 'left', true));
    // تنسيق مخصص مع معاينة
    await press(t, 'xed_numfmt');
    await t.tap(find.text('تنسيق مخصص…').last);
    await t.pumpAndSettle();
    await t.enterText(k('xnf_field'), '00000');
    await t.pump();
    expect(t.widget<Text>(k('xnf_sample')).data, contains('0'));
    await press(t, 'xdlg_ok');
    expect(lookAt(saved(s), 0, 6, 3).numFmt, '00000');

    // التعبئة: معادلة وسلسلة
    s.setCell(2, 8, '5');
    s.setCell(3, 8, '10');
    s.setCell(2, 9, '=I3*2');
    await t.pump();
    await range(t, 2, 8, 6, 8);
    await menu(t, 'xed_fillmenu', 'سلسلة لأسفل (1، 2، 3…)');
    expect([for (var r = 2; r <= 6; r++) s.sheet.text(r, 8)], ['5', '10', '15', '20', '25']);
    await range(t, 2, 9, 6, 9);
    await menu(t, 'xed_fillmenu', 'لأسفل (Ctrl+D)');
    expect(s.sheet.cell(6, 9)!.formula, 'I7*2');
    expect(s.sheet.text(6, 9), '50');
    // لصق خاص: قيم، وتبديل
    await press(t, 'xed_copy');
    await cell(t, 2, 11);
    await menu(t, 'xed_paste_more', 'القيم فقط');
    expect((s.sheet.cell(6, 11)!.formula, s.sheet.text(6, 11)), (null, '50'));
    await cell(t, 8, 11);
    await menu(t, 'xed_paste_more', 'تبديل الصفوف والأعمدة');
    expect([for (var c = 11; c <= 15; c++) s.sheet.cell(8, c) != null], List.filled(5, true));
    // مسح التنسيق فقط
    await cell(t, 6, 3);
    final had = s.sheet.text(6, 3);
    await menu(t, 'xed_clearmenu', 'التنسيق فقط');
    await press(t, 'danger_yes');
    expect((s.sheet.text(6, 3), lookAt(saved(s), 0, 6, 3).fill), (had, null));
    saved(s, 'home');
  });

  testWidgets('التنسيق الشرطي: كل قاعدة تُكتب وتُلوّن، ثم تُمسح', (t) async {
    final s = await open(t, ops);
    // الملف فيه قاعدة من قبل: تُمسح أولاً من الشاشة نفسها
    expect(condLooks(s.sheet, s.st), isNotEmpty);
    await press(t, 'xed_cond');
    await press(t, 'xcond_clear_all');
    await press(t, 'xdlg_ok');
    expect(condLooks(s.sheet, s.st), isEmpty);
    Future<int> marked(String kind, {String? a, String? b}) async {
      await range(t, 2, 2, 8, 2);
      await press(t, 'xed_cond');
      await drop(t, 'xcond_kind', kind);
      if (a != null) await t.enterText(k('xcond_a'), a);
      if (b != null) await t.enterText(k('xcond_b'), b);
      await press(t, 'xdlg_ok');
      final p = saved(s);
      final n = condLooks(p.sheet(0), XStyles(p)).length;
      await press(t, 'xed_undo');
      expect(condLooks(s.sheet, s.st), isEmpty);
      return n;
    }

    final nums = [for (var r = 2; r <= 8; r++) s.sheet.cell(r, 2)?.number].whereType<num>().toList();
    expect(await marked('أكبر من', a: '٩٥٠'), nums.where((v) => v > 950).length);
    expect(await marked('أصغر من', a: '950'), nums.where((v) => v < 950).length);
    expect(await marked('بين', a: '900', b: '1200'), nums.where((v) => v >= 900 && v <= 1200).length);
    expect(await marked('يساوي', a: '900'), nums.where((v) => v == 900).length);
    expect(await marked('أعلى القيم', a: '2'), 2);
    expect(await marked('أدنى القيم', a: '1'), 1);
    final avg = nums.reduce((a, b) => a + b) / nums.length;
    expect(await marked('فوق المعدل'), nums.where((v) => v > avg).length);
    expect(await marked('تدرج ألوان'), nums.length);
    expect(await marked('أشرطة بيانات'), nums.length);
    // قيمة ناقصة: رسالة ولا تُغلق
    await press(t, 'xed_cond');
    await press(t, 'xdlg_ok');
    expect(k('xdlg_err'), findsOneWidget);
    await t.enterText(k('xcond_a'), '1000');
    await press(t, 'xdlg_ok');
    saved(s, 'cond');
    await press(t, 'xed_cond');
    await press(t, 'xcond_clear_all');
    await press(t, 'xdlg_ok');
    expect(condLooks(s.sheet, s.st), isEmpty);
    await t.pump(const Duration(seconds: 2));
  });

  testWidgets('إدراج: كل أنواع الرسوم وتحريكها وحذفها، رابط، تعليق، رمز، تاريخ، ملخص محوري', (t) async {
    final s = await open(t, ops);
    await tab(t, 'إدراج');
    await cell(t, 2, 2);
    for (final kind in ['column', 'stacked', 'bar', 'line', 'area', 'pie', 'doughnut']) {
      await press(t, 'xed_chart_$kind');
      expect(sheetObjects(s.sheet).length, 1, reason: kind);
      expect(sheetObjects(s.sheet).single.chart!.type.name, kind, reason: kind);
      if (kind != 'doughnut') await press(t, 'xed_undo');
    }
    await shot(t, 'insert_chart');
    final before = s.grid.render.objectRect(sheetObjects(s.sheet).single).width;
    await press(t, 'xobj_big');
    expect(s.grid.render.objectRect(sheetObjects(s.sheet).single).width, closeTo(before * 1.2, 1.5));
    await press(t, 'xobj_move');
    expect((sheetObjects(s.sheet).single.r1, sheetObjects(s.sheet).single.c1), (2, 2));
    final x = saved(s, 'chart');
    expect(sheetObjects(x.sheet(0)).single.chart, isNotNull);
    await press(t, 'xobj_del');
    await press(t, 'danger_yes');
    expect(sheetObjects(s.sheet), isEmpty);

    await cell(t, 2, 0);
    await press(t, 'xed_link');
    await t.enterText(k('xlink_url'), 'example.com/صفحة');
    await press(t, 'xdlg_ok');
    expect(linkAt(saved(s).sheet(0), 2, 0), startsWith('https://example.com/'));
    await cell(t, 3, 0);
    await press(t, 'xed_link');
    await t.enterText(k('xlink_url'), "Sheet2!A1");
    await press(t, 'xdlg_ok');
    expect(linkAt(saved(s).sheet(0), 3, 0), 'Sheet2!A1');
    await cell(t, 4, 0);
    await press(t, 'xed_link');
    await t.enterText(k('xlink_url'), 'ليس رابطاً');
    await press(t, 'xdlg_ok');
    expect(linkAt(s.sheet, 4, 0), isNull, reason: 'الرابط الخاطئ يُرفض');

    await cell(t, 2, 1);
    await press(t, 'xed_comment');
    await t.enterText(k('xcomment_field'), 'تعليق <أول> & مهم');
    await press(t, 'xdlg_ok');
    await cell(t, 5, 1);
    await press(t, 'xed_comment');
    await t.enterText(k('xcomment_field'), 'ثانٍ');
    await press(t, 'xdlg_ok');
    expect(commentsOf(saved(s, 'comments').sheet(0)), {(2, 1): 'تعليق <أول> & مهم', (5, 1): 'ثانٍ'});
    await tab(t, 'مراجعة');
    await cell(t, 0, 0);
    await press(t, 'xed_comment_next');
    expect(s.selRef, 'B3');
    await press(t, 'xed_comment_next');
    expect(s.selRef, 'B6');
    await press(t, 'xed_comment_prev');
    expect(s.selRef, 'B3');
    await press(t, 'xed_comment_del');
    expect(commentsOf(s.sheet).keys, [(5, 1)]);

    await tab(t, 'إدراج');
    await cell(t, 12, 0);
    await press(t, 'xed_symbol');
    await press(t, 'xsym_✓');
    expect(s.sheet.text(12, 0), '✓');
    await cell(t, 13, 0);
    await press(t, 'xed_date');
    expect(isDate(s, 13, 0), isTrue);
    await cell(t, 14, 0);
    await press(t, 'xed_time');
    expect(s.sheet.cell(14, 0)!.number, inInclusiveRange(0, 1));

    await cell(t, 2, 1);
    await press(t, 'xed_pivot');
    await press(t, 'xdlg_ok');
    expect(s.sheet.name, 'ملخص');
    final p = saved(s, 'pivot'), pv = p.sheet(s.sheetIndex);
    final src = p.sheet(0);
    for (var r = 1; pv.text(r, 0) != 'الإجمالي'; r++) {
      num want = 0;
      for (final q in dataRows(src)) {
        if (normCell(src.text(q, 0)) == normCell(pv.text(r, 0))) want += src.cell(q, 4)?.number ?? 0;
      }
      expect(num.parse(pv.text(r, 1)), want, reason: pv.text(r, 0));
    }
  });

  testWidgets('تخطيط الصفحة: كل أمر يُكتب في الملف', (t) async {
    final s = await open(t, ops);
    await tab(t, 'تخطيط الصفحة');
    XPageSetup now() => pageSetupOf(saved(s).sheet(0));
    await menu(t, 'xed_margins', 'ضيقة');
    expect(now().margins, (0.25, 0.25, 0.4, 0.4));
    await menu(t, 'xed_orient', 'أفقي');
    expect(now().landscape, isTrue);
    await menu(t, 'xed_paper', 'A3');
    expect(now().paper, 8);
    await range(t, 1, 0, 8, 4);
    await menu(t, 'xed_area', 'تعيين من التحديد');
    expect(now().printArea, 'A2:E9');
    await range(t, 1, 0, 1, 1);
    await menu(t, 'xed_titles', 'تكرار الصفوف المحددة');
    expect(now().titleRows, (2, 2));
    await menu(t, 'xed_fitw', 'صفحة واحدة');
    expect((now().fitWidth, now().fitHeight), (1, 0));
    await press(t, 'xed_pgrid');
    expect(now().gridLines, isTrue);
    await cell(t, 5, 0);
    await menu(t, 'xed_breaks', 'إدراج فاصل عند الخلية');
    expect(saved(s).sheet(0).doc.toXmlString(), contains('<brk id="5"'));
    await menu(t, 'xed_breaks', 'إزالة كل الفواصل');
    expect(saved(s).sheet(0).doc.toXmlString(), isNot(contains('<brk')));
    await press(t, 'xed_page');
    await t.enterText(k('xps_head'), 'دائرة & شعبة');
    await t.enterText(k('xps_foot'), 'صفحة {n} من {total}');
    await t.enterText(k('xps_m0'), '٢٫٥'.replaceAll('٫', '.'));
    await press(t, 'xdlg_ok');
    expect((now().header, now().footer), ('دائرة & شعبة', 'صفحة {n} من {total}'));
    expect(now().margins.$3, closeTo(2.5 / 2.54, 0.001));
    await press(t, 'xed_page');
    await t.enterText(k('xps_area'), 'خطأ');
    await press(t, 'xdlg_ok');
    expect(k('xdlg_err'), findsOneWidget);
    await t.tap(find.text('إلغاء'));
    await t.pumpAndSettle();
    final rtl = sheetRtl(s.sheet);
    await press(t, 'xed_rtl');
    expect(sheetRtl(saved(s, 'page').sheet(0)), !rtl);
    await press(t, 'xed_undo');
    expect(sheetRtl(s.sheet), rtl);
  });

  testWidgets('صيغ: الاختيار والبحث، الأسماء، إظهار الصيغ، الأخطاء، التحويل لقيم، والمعادلة الخاطئة تُشرح', (t) async {
    final s = await open(t, ops);
    await tab(t, 'صيغ');
    await cell(t, 12, 2);
    await press(t, 'xed_function');
    await t.enterText(k('xfn_search'), 'يطابق شرطاً واحداً');
    await t.pumpAndSettle();
    await press(t, 'xfn_SUMIF');
    expect(t.widget<TextField>(k('xed_formula')).controller!.text, '=SUMIF()');
    await type(t, '=SUM(C3:C9)');
    expect(s.sheet.text(12, 2), isNotEmpty);
    await type(t, '=SUM(C3');
    expect(find.textContaining('المعادلة غير صحيحة'), findsOneWidget);
    expect(s.sheet.cell(13, 2)?.formula, isNull);
    await t.enterText(k('xed_formula'), '');
    await t.pumpAndSettle(const Duration(seconds: 5));

    await range(t, 2, 2, 8, 2);
    await press(t, 'xed_names');
    await t.enterText(k('xname_name'), 'الرواتب');
    await press(t, 'xdlg_ok');
    expect(workbookNames(saved(s)).keys, contains('الرواتب'));
    await cell(t, 14, 2);
    await type(t, '=SUM(الرواتب)');
    expect(s.sheet.text(14, 2), s.sheet.text(9, 2));
    await press(t, 'xed_names');
    await t.enterText(k('xname_name'), 'A1');
    await press(t, 'xdlg_ok');
    expect(find.textContaining('الاسم يبدأ بحرف'), findsOneWidget);
    await t.pumpAndSettle(const Duration(seconds: 5));

    await press(t, 'xed_showf');
    await shot(t, 'show_formulas');
    await press(t, 'xed_showf');
    await cell(t, 15, 2);
    await type(t, '=1/0');
    await cell(t, 0, 0);
    await press(t, 'xed_errors');
    expect(s.selRef, 'C16');
    expect(find.textContaining('قسمة على صفر'), findsOneWidget);
    await cell(t, 9, 2);
    final v = s.sheet.text(9, 2);
    await press(t, 'xed_tovalues');
    expect((s.sheet.cell(9, 2)!.formula, s.sheet.text(9, 2)), (null, v));
    saved(s, 'formulas');
  });

  test('كل دالة في القائمة يعرفها المحرك فعلاً', () {
    final bad = [for (final f in formulaCatalog) if (!knownFunctions.contains(f.name)) f.name];
    expect(bad, isEmpty);
    expect({for (final f in formulaCatalog) f.group}, formulaGroups.toSet());
  });

  testWidgets('بيانات: فرز بمستويين، نص إلى أعمدة، إزالة المكرر، التحقق بأنواعه، الإجمالي', (t) async {
    final s = await open(t, ops);
    await tab(t, 'بيانات');
    await cell(t, 2, 1);
    await press(t, 'xed_sort_custom');
    await press(t, 'xsort_add');
    await drop(t, 'xsort_c1', s.sheet.text(headerRow(s.sheet), 2));
    await drop(t, 'xsort_d1', 'تنازلي');
    await press(t, 'xdlg_ok');
    final rows = [for (final r in dataRows(s.sheet)) if (s.sheet.text(r, 1).isNotEmpty && s.sheet.cell(r, 2)?.number != null) (s.sheet.text(r, 1), s.sheet.cell(r, 2)!.number!)];
    for (var i = 1; i < rows.length; i++) {
      expect(rows[i - 1].$1 != rows[i].$1 || rows[i - 1].$2 >= rows[i].$2, isTrue, reason: '$rows');
    }

    // التحقق: قائمة، ثم رقم بحدود
    await range(t, 2, 6, 4, 6);
    await press(t, 'xed_valid');
    await t.enterText(k('xval_items'), 'نعم\nلا');
    await press(t, 'xdlg_ok');
    await cell(t, 3, 6);
    expect(k('xed_list'), findsOneWidget);
    await press(t, 'xed_list');
    await t.tap(find.text('لا').last);
    await t.pumpAndSettle();
    expect(s.sheet.text(3, 6), 'لا');
    await type(t, 'ربما');
    expect(s.sheet.text(3, 6), 'لا', reason: 'قيمة خارج القائمة تُرفض');
    await t.pumpAndSettle(const Duration(seconds: 5));
    await cell(t, 4, 7);
    await press(t, 'xed_valid');
    await drop(t, 'xval_kind', 'عدد صحيح');
    await t.enterText(k('xval_min'), '١');
    await t.enterText(k('xval_max'), '١٠');
    await t.enterText(k('xval_msg'), 'من واحد إلى عشرة');
    await press(t, 'xdlg_ok');
    await type(t, '11');
    expect(find.text('من واحد إلى عشرة'), findsOneWidget);
    expect(s.sheet.text(4, 7), '');
    await cell(t, 4, 7);
    await type(t, '7');
    expect(s.sheet.text(4, 7), '7');
    saved(s, 'validation');
    await cell(t, 4, 7);
    await press(t, 'xed_valid');
    await press(t, 'xval_remove');
    await press(t, 'xdlg_ok');
    expect(validationAt(saved(s).sheet(0), 4, 7), isNull);
    await t.pumpAndSettle(const Duration(seconds: 5));

    // نص إلى أعمدة على الأسماء
    await cell(t, 2, 0);
    final last = s.sheet.maxCol;
    await press(t, 'xed_textcols');
    await press(t, 'xdlg_ok');
    expect(s.sheet.maxCol, greaterThan(last));
    await press(t, 'xed_undo');
    // المكرر حسب الاسم
    final n = dataRows(s.sheet).length;
    await press(t, 'xed_dedupe');
    for (var c = 1; c <= s.sheet.maxCol; c++) {
      if (t.widget<CheckboxListTile>(k('xdd_$c')).value!) await press(t, 'xdd_$c');
    }
    await press(t, 'xdlg_ok');
    expect(dataRows(s.sheet).length, lessThan(n));
    await press(t, 'xed_empty');
    await press(t, 'xed_undo');
  });

  testWidgets('مراجعة: حماية بكلمة سر تمنع الكتابة، الخلية المفتوحة تُكتب، والسر الخاطئ يُرفض', (t) async {
    final s = await open(t, ops);
    await tab(t, 'مراجعة');
    await cell(t, 3, 2);
    await press(t, 'xed_locked');
    await press(t, 'xed_protect');
    await t.enterText(k('xprot_pass'), 'سر123');
    await press(t, 'xdlg_ok');
    final p = saved(s, 'protected');
    expect(sheetProtected(p.sheet(0)), isTrue);
    await t.pumpAndSettle(const Duration(seconds: 5));
    await cell(t, 2, 2);
    final v = s.sheet.text(2, 2);
    await type(t, '1');
    expect(s.sheet.text(2, 2), v);
    await cell(t, 3, 2);
    await type(t, '4321');
    expect(s.sheet.text(3, 2), '4321');
    await press(t, 'xed_protect');
    await t.enterText(k('xprot_pass'), 'غلط');
    await press(t, 'xdlg_ok');
    expect(find.text('كلمة سر الورقة خاطئة'), findsOneWidget);
    await t.enterText(k('xprot_pass'), 'سر123');
    await press(t, 'xdlg_ok');
    expect(sheetProtected(saved(s).sheet(0)), isFalse);
    await press(t, 'xed_stats');
    expect(k('xinfo_ok'), findsOneWidget);
    await press(t, 'xinfo_ok');
  });

  testWidgets('عرض: التجميد يبقى ظاهراً عند التمرير، الشبكة، العناوين، التكبير، والأوراق كلها', (t) async {
    final s = await open(t, look, s: const Size(1200, 700));
    await tab(t, 'عرض');
    expect(frozen(s.sheet), (4, 2), reason: 'التجميد المحفوظ في الملف');
    await t.sendKeyEvent(LogicalKeyboardKey.home);
    for (var i = 0; i < 3; i++) {
      await t.drag(find.byKey(const Key('xed_formula')), Offset.zero, warnIfMissed: false);
    }
    s.select(60, 1);
    await t.pumpAndSettle();
    expect(s.grid.cellRect(3, 1).top, greaterThan(0));
    expect(s.grid.cellRect(3, 1).bottom, lessThan(300), reason: 'الصف المجمّد ما زال ظاهراً');
    await shot(t, 'frozen');
    await press(t, 'xed_unfreeze');
    expect(frozen(saved(s).sheet(0)), (0, 0));
    await press(t, 'xed_freeze_row');
    expect(frozen(saved(s).sheet(0)), (1, 0));
    await press(t, 'xed_freeze_col');
    expect(frozen(saved(s).sheet(0)), (0, 1));
    await press(t, 'xed_grid');
    expect(gridShown(saved(s).sheet(0)), isFalse);
    await press(t, 'xed_heads');
    await press(t, 'xed_heads');
    await press(t, 'xed_bar');
    expect(k('xed_formula'), findsNothing);
    await press(t, 'xed_bar');
    await press(t, 'xzoom_in');
    expect(s.zoom, greaterThan(1));
    await press(t, 'xzoom_100');
    expect(s.zoom, 1);

    // الأوراق: إضافة، تسمية (والمعادلات تتبعها)، نسخ، نقل، لون، إخفاء وإظهار، حذف، وتراجع
    s.openSheet(1);
    await t.pumpAndSettle();
    s.setCell(0, 6, "='كشف الرواتب'!D5");
    await t.pumpAndSettle();
    final v = s.sheet.text(0, 6);
    expect(v, isNotEmpty);
    await press(t, 'xsheet_0');
    await press(t, 'xsheet_0');
    await press(t, 'xsm_rename');
    await t.enterText(k('xsheet_name'), 'رواتب 2026');
    await press(t, 'xdlg_ok');
    var p = saved(s);
    expect(p.sheets.first.name, 'رواتب 2026');
    expect(p.sheet(1).cell(0, 6)!.formula, "'رواتب 2026'!D5");
    expect(WorkbookCalc(p).value(1, 0, 6), num.parse(v));
    await press(t, 'xsheet_0');
    await press(t, 'xsm_rename');
    await t.enterText(k('xsheet_name'), 'long');
    await press(t, 'xdlg_ok');
    expect(find.text('توجد ورقة بهذا الاسم'), findsOneWidget);
    await t.tap(find.text('إلغاء'));
    await t.pumpAndSettle();
    await press(t, 'xsheet_0');
    await press(t, 'xsm_copy');
    expect([for (final x in s.pkg.sheets) x.name], ['رواتب 2026', 'رواتب 2026 (2)', 'Long', 'رسوم']);
    await press(t, 'xsheet_1');
    await press(t, 'xsm_left');
    expect(s.pkg.sheets[2].name, 'رواتب 2026 (2)');
    await press(t, 'xsheet_2');
    await press(t, 'xsm_color');
    await press(t, 'xcolor_FFC000');
    expect(tabColor(saved(s).sheet(2)), 'FFC000');
    await press(t, 'xsheet_2');
    await press(t, 'xsm_hide');
    expect(k('xsheet_2'), findsNothing);
    await press(t, 'xed_sheets');
    await press(t, 'xsheets_2');
    expect(k('xsheet_2'), findsOneWidget);
    await press(t, 'xsheet_add');
    expect(s.pkg.sheets.length, 5);
    await press(t, 'xsheet_2'); // تنتقل إليها
    await press(t, 'xsheet_2'); // قائمتها
    await press(t, 'xsm_delete');
    await press(t, 'xsheet_del_ok');
    expect([for (final x in s.pkg.sheets) x.name].contains('رواتب 2026 (2)'), isFalse);
    await press(t, 'xed_undo');
    expect([for (final x in s.pkg.sheets) x.name].contains('رواتب 2026 (2)'), isTrue);
    saved(s, 'sheets');
  });

  testWidgets('حفظ بكل صيغة: المحتوى صحيح في كل ملف', (t) async {
    final s = await open(t, look);
    for (final ext in ['xlsx', 'xltx', 'pdf', 'csv', 'txt', 'html', 'docx']) {
      final f = (await t.runAsync(() => s.exportAs(ext, 'تجربة')))!.single;
      expect(f.$1, 'تجربة.$ext');
      expect(f.$2.length, greaterThan(200), reason: ext);
      File('${out.path}/saveas.$ext').writeAsBytesSync(f.$2);
      File('${shots.path}/saveas.$ext').writeAsBytesSync(f.$2);
    }
    expect(File('${out.path}/saveas.csv').readAsStringSync(), contains('650,000 د.ع'));
    expect(File('${out.path}/saveas.html').readAsStringSync(), contains('colspan="7"'));
    await tab(t, 'ملف');
    await press(t, 'xed_saveas');
    await t.enterText(k('xsaveas_name'), '');
    await press(t, 'xsaveas_ok');
    expect(find.text('اكتب اسم الملف'), findsOneWidget);
    await t.tap(find.text('إلغاء'));
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 2));
  });

  testWidgets('السحب: عرض العمود من حافته، والتحديد بدوائر الهاتف، والتكبير بإصبعين، والقائمة بضغطة مطوّلة', (t) async {
    final s = await open(t, ops, s: const Size(412, 915), platform: TargetPlatform.android);
    final a = s.grid.cellRect(2, 0);
    final edge = s.grid.colHeadCenter(0) - Offset(a.width / 2, 0);
    final g = await t.startGesture(edge);
    await g.moveBy(const Offset(-20, 0));
    await g.moveBy(const Offset(-20, 0));
    await g.up();
    await t.pumpAndSettle();
    expect(s.grid.cellRect(2, 0).width, closeTo(a.width + 40, 8), reason: 'العمود اتسع بمقدار السحب');
    expect(columnWidths(saved(s).sheet(0))[0]!, greaterThan(columnWidths(XlsxPkg(ops).sheet(0))[0] ?? 9));
    await press(t, 'xed_undo');
    expect(s.grid.cellRect(2, 0).width, closeTo(a.width, 0.5));

    s.select(2, 0);
    await t.pumpAndSettle();
    final r = s.grid.cellRect(2, 0), o = t.getTopLeft(find.byType(SheetGridView));
    final h = await t.startGesture(o + r.bottomLeft);
    await h.moveTo(s.grid.cellCenter(4, 1));
    await h.up();
    await t.pumpAndSettle();
    expect(s.selRef, 'A3:B5');
    await t.longPressAt(s.grid.cellCenter(3, 1));
    await t.pumpAndSettle();
    expect(find.text('لصق القيم فقط'), findsOneWidget);
    await shot(t, 'phone_menu');
    await t.tap(find.text('نسخ').last);
    await t.pumpAndSettle();
    expect(clip.split('\n').length, 3);
    final z = s.zoom;
    final c = t.getCenter(find.byType(SheetGridView));
    final f1 = await t.startGesture(c - const Offset(20, 0), pointer: 7), f2 = await t.startGesture(c + const Offset(20, 0), pointer: 8);
    for (var i = 0; i < 8; i++) {
      await f1.moveBy(const Offset(-8, 0));
      await f2.moveBy(const Offset(8, 0));
      await t.pump(const Duration(milliseconds: 16));
    }
    await f1.up();
    await f2.up();
    await t.pumpAndSettle();
    expect(s.zoom, greaterThan(z));
    expect(t.takeException(), isNull);
  });
}

bool isDate(ExcelEditorScreenState s, int r, int c) => s.look(s.sheet.cell(r, c)!.style).numFmt == 'yyyy/mm/dd' && (s.sheet.cell(r, c)!.number ?? 0) > 40000;
