import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nexa/core/word/docx_model.dart';
import 'package:nexa/core/word/docx_pkg.dart';
import 'package:nexa/core/word/word_compose.dart';
import 'package:nexa/core/word/word_ops.dart';
import 'package:nexa/features/word_editor/rich_para_controller.dart';
import 'package:nexa/features/word_editor/word_editor_screen.dart';
import 'package:nexa/glass.dart';
import 'package:nexa/theme.dart';

import 'screens_test.dart' show loadFonts;
import 'package:shared_preferences/shared_preferences.dart';

/// كل أمر في تبويبات وورد يُضغط من الشاشة، ثم يُقرأ الملف كما يُحفظ. الملفات في build/test_out/word_editor
/// تُفتح بـ python-docx و LibreOffice، والصور بالعين.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  setUpAll(loadFonts);
  final out = Directory('build/test_out/word_editor')..createSync(recursive: true), shots = Directory('build/test_out/responsive')..createSync(recursive: true);
  final look = File('test/fixtures/word_look.docx').readAsBytesSync();
  final shotKey = GlobalKey();
  var clip = '';
  Finder k(String key) => find.byKey(Key(key));

  Future<WordEditorScreenState> open(WidgetTester t, Uint8List b, {Size s = const Size(1366, 900), bool gold = true, TargetPlatform platform = TargetPlatform.windows}) async {
    t.view.physicalSize = s;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    clip = '';
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
      if (c.method == 'Clipboard.setData') clip = (c.arguments as Map)['text'] as String;
      if (c.method == 'Clipboard.getData') return {'text': clip};
      return null;
    });
    final base = gold ? buildTheme(Brightness.dark, gold: true) : buildTheme(Brightness.light);
    await t.pumpWidget(RepaintBoundary(
      key: shotKey,
      child: MaterialApp(
        key: UniqueKey(),
        debugShowCheckedModeBanner: false,
        theme: applyGlass(base.copyWith(platform: platform), 0.55, glassColors(dark: gold, gold: gold)),
        builder: (_, c) => Directionality(textDirection: TextDirection.rtl, child: GlassBackdrop(child: c!)),
        home: WordEditorScreen(bytes: b, name: 'تجربة.docx'),
      ),
    ));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    return t.state(find.byType(WordEditorScreen));
  }

  Future<void> shot(WidgetTester t, String name) async {
    await t.runAsync(() async {
      final im = await (shotKey.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
      final b = await im.toByteData(format: ui.ImageByteFormat.png);
      File('${shots.path}/wd_$name.png').writeAsBytesSync(b!.buffer.asUint8List());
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
    await t.ensureVisible(find.text(item).last);
    await t.pumpAndSettle();
    await t.tap(find.text(item).last);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull, reason: '$key ← $item');
  }

  Future<void> tab(WidgetTester t, String name) async {
    final f = find.descendant(of: find.byType(TabBar), matching: find.text(name));
    await t.ensureVisible(f);
    await t.pumpAndSettle();
    await t.tap(f);
    await t.pumpAndSettle();
  }

  /// المستند كما يُحفظ، مقروءاً من جديد.
  WordDoc saved(WordEditorScreenState s, [String? name]) {
    final b = s.finalBytes();
    if (name != null) {
      File('${out.path}/ribbon_$name.docx').writeAsBytesSync(b);
      File('${shots.path}/wr_$name.docx').writeAsBytesSync(b);
    }
    return WordDoc.parse(b);
  }

  EPara para(WordEditorScreenState s, String text) => s.blocks.whereType<EPara>().firstWhere((p) => p.text.contains(text));
  Future<void> sel(WidgetTester t, WordEditorScreenState s, EPara p, int a, int b) async {
    final f = find.byWidgetPredicate((w) => w is TextField && w.controller == s.ctrl(p));
    await t.ensureVisible(f);
    await t.pumpAndSettle();
    await t.tap(f);
    await t.pumpAndSettle();
    s.ctrl(p).selectRange(a, b);
    await t.pumpAndSettle();
  }

  Future<void> key(WidgetTester t, LogicalKeyboardKey x, {bool ctrl = false, bool shift = false}) async {
    if (ctrl) await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    if (shift) await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyEvent(x);
    if (shift) await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    if (ctrl) await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  }

  Uint8List simple(List<WBlock> l) => buildComposedDocx(WDocSpec(blocks: l));
  final three = simple(const [WPara('الفقرة الأولى للتجربة'), WPara('الفقرة الثانية hello world'), WPara('الفقرة الثالثة'), WPara('الفقرة الرابعة')]);

  testWidgets('صور كل التبويبات: لابتوب وهاتف وفاتح', (t) async {
    for (final (tag, size, gold, platform) in const [('laptop', Size(1366, 768), true, TargetPlatform.windows), ('phone', Size(412, 915), true, TargetPlatform.android), ('light', Size(1366, 768), false, TargetPlatform.windows)]) {
      final s = await open(t, look, s: size, gold: gold, platform: platform);
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await t.pumpAndSettle();
      for (final n in WordEditorScreenState.tabNames) {
        await tab(t, n);
        await shot(t, '${tag}_$n');
      }
      expect(s.blocks.length, greaterThan(20));
      expect(t.takeException(), isNull);
    }
  });

  testWidgets('الصفحة الرئيسية: الخط بكل أوامره على التحديد، ويبقى بعد الحفظ', (t) async {
    final s = await open(t, three);
    final p = para(s, 'hello');
    final a = p.text.indexOf('hello'), b = a + 5;
    RStyle now() => (saved(s).blocks.whereType<EPara>().firstWhere((x) => x.text.contains('الثانية'))).segs.firstWhere((x) => x.text.toLowerCase().contains('hello')).style;
    for (final (key, test) in <(String, bool Function(RStyle))>[
      ('wed_super', (x) => x.script == 'superscript'),
      ('wed_sub', (x) => x.script == 'subscript'),
      ('wed_dunderline', (x) => x.dbl && x.underline),
      ('wed_grow', (x) => x.size == 14),
      ('wed_shrink', (x) => x.size == 12),
    ]) {
      await sel(t, s, p, a, b);
      await press(t, key);
      expect(test(now()), isTrue, reason: '$key: ${now().script} ${now().size}');
    }
    await sel(t, s, p, a, b);
    await press(t, 'wed_sub');
    expect(now().script, isNull);
    for (final (item, want) in const [('UPPERCASE', 'HELLO'), ('lowercase', 'hello'), ('Capitalize Each Word', 'Hello')]) {
      await sel(t, s, p, a, b);
      await menu(t, 'wed_case', item);
      expect(p.text.substring(a, b), want);
    }
    // نافذة الخط
    await sel(t, s, p, a, b);
    await press(t, 'wed_fontdlg');
    await t.enterText(k('wfont_size'), '٢٢');
    await press(t, 'wfont_bold');
    await press(t, 'wdlg_ok');
    expect((now().size, now().bold), (22.0, true));
    // رقم خارج الحد: رسالة ولا تُغلق
    await sel(t, s, p, a, b);
    await press(t, 'wed_fontdlg');
    await t.enterText(k('wfont_size'), '900');
    await press(t, 'wdlg_ok');
    expect(k('wdlg_err'), findsOneWidget);
    await press(t, 'wdlg_cancel');
    // كلمة عادية داخل عنوان عريض
    await menu(t, 'wed_style', 'عنوان 1');
    await sel(t, s, p, 0, 6);
    expect(s.boldNow, isTrue);
    await press(t, 'wed_bold');
    expect(s.boldNow, isFalse);
    final q = saved(s, 'home').blocks.whereType<EPara>().firstWhere((x) => x.text.contains('الثانية'));
    expect((q.p.styleId, q.segs.first.style.offBold), ('Heading1', true));
    // الفرشاة: تنسيق كلمة إلى كلمة
    await sel(t, s, p, a, b);
    await press(t, 'wed_painter');
    final o = para(s, 'الثالثة');
    await sel(t, s, o, 7, 14);
    final f = find.byWidgetPredicate((w) => w is TextField && w.controller == s.ctrl(o));
    await t.tap(f);
    await t.pumpAndSettle();
    expect(o.segs.any((x) => x.style.size == 22 && x.style.bold), isTrue, reason: '${[for (final x in o.segs) (x.text, x.style.size)]}');
  });

  testWidgets('القوائم والفقرة: الأشكال والمستويات وإعادة الترقيم، وEnter وTab، ونافذة الفقرة والحدود', (t) async {
    final s = await open(t, three);
    await press(t, 'wed_select');
    await t.tap(find.text('تحديد الكل (Ctrl+A)').last);
    await t.pumpAndSettle();
    expect(k('wmulti_text'), findsOneWidget);
    for (final (item, mark) in const [('✓ علامة صح', '✓'), ('أ) ب) ت)', 'أ)'), ('I. II. III.', 'I.'), ('1.1 متعدد المستويات', '1.'), ('1. 2. 3.', '1.')]) {
      await menu(t, 'wed_listkind', item);
      final d = saved(s);
      expect(d.markers()[d.blocks.first]?.text, mark, reason: item);
    }
    final p2 = para(s, 'الثانية'), p3 = para(s, 'الثالثة');
    await sel(t, s, p2, 0, 0);
    await key(t, LogicalKeyboardKey.tab);
    expect(p2.p.lvl, 1);
    expect(find.text('أ.'), findsOneWidget, reason: 'المستوى الثاني بحرف');
    await key(t, LogicalKeyboardKey.tab, shift: true);
    expect(p2.p.lvl, 0);
    await sel(t, s, p3, 0, 0);
    await menu(t, 'wed_listmore', 'بدء الترقيم من 1 هنا');
    var d = saved(s, 'lists');
    List<String?> marks(WordDoc d) => [for (final b in d.blocks.take(4)) d.markers()[b]?.text];
    expect(marks(d), ['1.', '2.', '1.', '2.']);
    await menu(t, 'wed_listmore', 'متابعة القائمة السابقة');
    expect(marks(saved(s)).take(3), ['1.', '2.', '3.']);
    await press(t, 'wed_listmore');
    await t.tap(find.text('بدء الترقيم من رقم…').last);
    await t.pumpAndSettle();
    await t.enterText(k('wlist_from'), '٩');
    await press(t, 'wdlg_ok');
    expect(marks(saved(s))[2], '9.');
    // بند فارغ وEnter: تنتهي القائمة
    final n = s.blocks.length, p4 = para(s, 'الرابعة');
    await sel(t, s, p4, p4.text.length, p4.text.length);
    final c = s.ctrl(p4);
    c.value = TextEditingValue(text: '${c.text}\n', selection: TextSelection.collapsed(offset: c.text.length + 1));
    await t.pumpAndSettle();
    expect(s.blocks.length, n + 1);
    final empty = s.current!, ec = s.ctrl(empty);
    expect((empty.text, empty.p.list), ('', PList.number));
    ec.value = TextEditingValue(text: '${ec.text}\n', selection: TextSelection.collapsed(offset: ec.text.length + 1));
    await t.pumpAndSettle();
    expect((s.blocks.length, s.current!.p.list), (n + 1, PList.none));

    // نافذة الفقرة
    await sel(t, s, p2, 0, 0);
    await press(t, 'wed_paradlg');
    await t.enterText(k('wpara_before'), '6');
    await t.enterText(k('wpara_after'), '١٢');
    await t.enterText(k('wpara_line'), '1.5');
    await t.enterText(k('wpara_end'), '1');
    await press(t, 'wpara_page');
    await press(t, 'wdlg_ok');
    d = saved(s);
    final q = (d.blocks[1] as EPara).p;
    expect((q.before, q.after, q.line, q.indEnd, q.pageBefore), (6.0, 12.0, 1.5, 567, true));
    await press(t, 'wed_pborder');
    await press(t, 'wdlg_ok');
    await press(t, 'wed_pfill');
    await press(t, 'color_FFE699');
    final r = (saved(s, 'para').blocks[1] as EPara).p;
    expect((r.borders?.contains('w:top'), r.fill), (true, 'FFE699'));
    await press(t, 'wed_undo');
    expect(para(s, 'الثانية').p.fill, isNull);
  });

  testWidgets('الحافظة: نسخ بتنسيق ولصقه، وقص عدة فقرات ولصقها، ولصق نص فقط، والتحديد باللمس', (t) async {
    final s = await open(t, three);
    final p = para(s, 'hello'), a = p.text.indexOf('hello');
    await sel(t, s, p, a, a + 5);
    await press(t, 'wed_bold');
    await sel(t, s, p, a, a + 5);
    await key(t, LogicalKeyboardKey.keyC, ctrl: true);
    expect(clip, 'hello');
    final o = para(s, 'الثالثة');
    await sel(t, s, o, 0, 0);
    await key(t, LogicalKeyboardKey.keyV, ctrl: true);
    expect(o.text, startsWith('hello'));
    expect(o.segs.first.style.bold, isTrue);
    await press(t, 'wed_paste_plain');
    expect(o.text, startsWith('hellohello'));
    // نص من برنامج آخر بأسطر: فقرات
    clip = 'سطر أ\nسطر ب';
    final n = s.blocks.length;
    await sel(t, s, para(s, 'الرابعة'), 0, 0);
    await press(t, 'wed_paste');
    expect(s.blocks.length, n + 1);
    // تحديد باللمس ثم قص ولصق في الآخر
    await menu(t, 'wed_select', 'تحديد عدة فقرات باللمس');
    await t.tap(k('wext_0'));
    await t.pumpAndSettle();
    await t.tap(k('wext_1'));
    await t.pumpAndSettle();
    expect(find.text('محدد: فقرتان'), findsOneWidget);
    await shot(t, 'multi');
    await press(t, 'wmulti_cut');
    expect(s.blocks.whereType<EPara>().any((x) => x.text.contains('الأولى')), isFalse);
    final last = s.blocks.whereType<EPara>().last;
    await sel(t, s, last, 0, 0);
    await press(t, 'wed_paste');
    expect([for (final b in s.blocks.whereType<EPara>()) b.text].sublist(s.blocks.length - 2).first, contains('الأولى'));
    expect((s.blocks.last as EPara).segs.any((x) => x.text.contains('hello') && x.style.bold), isTrue);
    // Ctrl+A ثم حذف ثم تراجع
    await key(t, LogicalKeyboardKey.keyA, ctrl: true);
    await key(t, LogicalKeyboardKey.delete);
    expect(s.blocks.length, 1);
    await press(t, 'wed_undo');
    expect(s.blocks.length, greaterThan(3));
    saved(s, 'clipboard');
  });

  testWidgets('لوحة المفاتيح: الأسهم تعبر الفقرات، وDelete يدمج التالية، وShift مع الأسهم يحدد', (t) async {
    final s = await open(t, three);
    final a = para(s, 'الأولى'), b = para(s, 'الثانية');
    await sel(t, s, a, 3, 3);
    await key(t, LogicalKeyboardKey.arrowDown);
    expect(identical(s.current, b), isTrue);
    await key(t, LogicalKeyboardKey.arrowUp);
    expect(identical(s.current, a), isTrue);
    s.ctrl(a).selectRange(a.text.length, a.text.length);
    await t.pumpAndSettle();
    await key(t, LogicalKeyboardKey.arrowLeft);
    expect(identical(s.current, b), isTrue, reason: 'اليسار في نهاية فقرة عربية ينتقل للتالية');
    await sel(t, s, a, a.text.length, a.text.length);
    final n = s.blocks.length;
    await key(t, LogicalKeyboardKey.delete);
    expect((s.blocks.length, (s.blocks.first as EPara).text.contains('hello')), (n - 1, true));
    await press(t, 'wed_undo');
    await sel(t, s, para(s, 'الأولى'), 0, 0);
    await key(t, LogicalKeyboardKey.arrowDown, shift: true);
    await key(t, LogicalKeyboardKey.arrowDown, shift: true);
    expect(find.text('محدد: 3 فقرات'), findsOneWidget);
    await key(t, LogicalKeyboardKey.escape);
    expect(k('wmulti_text'), findsNothing);
  });

  testWidgets('إدراج: أشكال، رسم بياني، رابط، إشارة، رمز، تاريخ، رأس وتذييل ورقم صفحة، خط أفقي', (t) async {
    final s = await open(t, three);
    await tab(t, 'إدراج');
    final p = para(s, 'الأولى');
    await sel(t, s, p, 0, 6);
    await press(t, 'wed_link');
    await t.enterText(k('wlink_url'), 'مو رابط');
    await press(t, 'wdlg_ok');
    expect(k('wdlg_err'), findsOneWidget);
    await t.enterText(k('wlink_url'), 'example.com/a?b=1');
    await press(t, 'wdlg_ok');
    var d = saved(s);
    var q = d.blocks.first as EPara;
    expect((q.text, q.segs.first.wrap?.localName, q.segs.first.text), (p.text, 'hyperlink', 'الفقرة'));
    expect(d.pkg.relMap('word/document.xml').values.any((r) => r.$2 == 'https://example.com/a?b=1' && r.$3), isTrue);
    await sel(t, s, p, 2, 2);
    await press(t, 'wed_link');
    expect(t.widget<TextField>(k('wlink_url')).controller!.text, 'https://example.com/a?b=1');
    await press(t, 'wlink_remove');
    await press(t, 'wdlg_ok');
    expect((saved(s).blocks.first as EPara).segs.every((x) => x.wrap == null), isTrue);
    // إشارة، ثم رابط إليها
    await sel(t, s, para(s, 'الرابعة'), 0, 0);
    await press(t, 'wed_bookmark');
    await t.enterText(k('wmark_name'), 'الخاتمة');
    await press(t, 'wdlg_ok');
    expect(bookmarksOf(saved(s).pkg), ['الخاتمة']);
    await sel(t, s, para(s, 'الثانية'), 0, 0);
    await press(t, 'wed_symbol');
    await press(t, 'wsym_✓');
    expect(para(s, 'الثانية').text, startsWith('✓'));
    await press(t, 'wed_date');
    await press(t, 'wdate_2');
    await press(t, 'wdlg_ok');
    expect(para(s, 'الثانية').text, contains('${DateTime.now().year}'));
    await press(t, 'wed_date');
    await press(t, 'wdate_auto');
    await press(t, 'wdlg_ok');
    expect(utf8.decode(saved(s).pkg.parts['word/document.xml']!), contains(' DATE '));
    for (final (name, prst) in const [('سهم لليمين', 'rightArrow'), ('نجمة', 'star5'), ('بيضوي', 'ellipse')]) {
      await menu(t, 'wed_ins_shape', name);
      expect(saved(s).blocks.whereType<ETextBox>().last.shape, prst);
      await tab(t, 'إدراج');
    }
    await press(t, 'wed_line_h');
    expect(saved(s).blocks.whereType<EPara>().any((x) => x.p.borders?.contains('w:bottom') ?? false), isTrue);
    // رسم بياني: بيانات خاطئة ثم صحيحة
    await press(t, 'wed_ins_chart');
    await t.enterText(k('wchart_data'), 'أ;ب\nج;نص');
    await press(t, 'wdlg_ok');
    expect(k('wdlg_err'), findsOneWidget);
    await t.enterText(k('wchart_data'), 'الشهر;بيع\nكانون;١٢٠\nشباط;150');
    await t.enterText(k('wchart_title'), 'المبيعات');
    await press(t, 'wdlg_ok');
    expect(saved(s).pkg.has('word/charts/chart1.xml'), isTrue);
    // الرأس والتذييل
    await tab(t, 'إدراج');
    await press(t, 'wed_header');
    await t.enterText(k('whead_0'), 'دائرة تجريبية');
    await t.tap(k('wfoot_1'));
    await t.pumpAndSettle();
    await press(t, 'whf_{n}');
    await press(t, 'wdlg_ok');
    d = saved(s);
    expect((readHeadFoot(d.pkg, true).start, readHeadFoot(d.pkg, false).center), ('دائرة تجريبية', '{n}'));
    expect(find.text('دائرة تجريبية'), findsOneWidget, reason: 'الرأس يظهر في الورقة');
    await press(t, 'wed_pagenum');
    await press(t, 'wpn_style');
    await t.tap(find.text('صفحة 1 من 5').last);
    await t.pumpAndSettle();
    await t.enterText(k('wpn_start'), '3');
    await press(t, 'wdlg_ok');
    d = saved(s, 'insert');
    expect(readHeadFoot(d.pkg, false).center, 'صفحة {n} من {total}');
    expect(utf8.decode(d.pkg.parts['word/document.xml']!), contains('w:start="3"'));
    q = d.blocks.first as EPara;
    expect(q.text, 'الفقرة الأولى للتجربة', reason: 'النص لم يتغير بعد كل العمليات');
    await shot(t, 'insert_all');
    await t.pump(const Duration(seconds: 2));
  });

  testWidgets('تصميم وتخطيط: السمات، العلامة المائية، لون الصفحة، الهوامش، الاتجاه، الورق، الأعمدة، الفواصل', (t) async {
    final s = await open(t, three);
    await tab(t, 'تصميم');
    await press(t, 'wed_theme');
    await t.tap(find.textContaining('حديث —').last);
    await t.pumpAndSettle();
    expect(saved(s).styleLook(null).font, 'Calibri');
    await press(t, 'wed_docfont');
    await t.enterText(k('wdoc_size'), '14');
    await press(t, 'wdlg_ok');
    expect(saved(s).styleLook(null).size, 14);
    await press(t, 'wed_water');
    await t.enterText(k('wwater_text'), 'سري');
    await press(t, 'wdlg_ok');
    expect(watermarkText(saved(s).pkg), 'سري');
    await press(t, 'wed_pagecolor');
    await press(t, 'color_FFE699');
    expect(pageColorOf(saved(s).pkg), 'FFE699');
    await tab(t, 'تخطيط');
    PageSetup now() => PageSetup.of(sectionOf(saved(s).pkg, 1 << 20));
    await menu(t, 'wed_margins', 'ضيقة 1.27 سم');
    expect(now().left, closeTo(1.27, 0.01));
    await menu(t, 'wed_orient', 'أفقي');
    expect(now().landscape, isTrue);
    await menu(t, 'wed_paper', 'A5  14.8 × 21.0 سم');
    expect([now().width, now().height], [closeTo(21, 0.02), closeTo(14.8, 0.02)]);
    await menu(t, 'wed_cols', 'عمودان');
    expect(now().columns, 2);
    await press(t, 'wed_pagedlg');
    await t.enterText(k('wpage_left'), '30');
    await press(t, 'wdlg_ok');
    expect(k('wdlg_err'), findsOneWidget, reason: 'هامش أكبر من الصفحة يُرفض');
    await t.enterText(k('wpage_left'), '٢٫٥');
    await press(t, 'wdlg_ok');
    expect(now().left, closeTo(2.5, 0.01));
    await sel(t, s, para(s, 'الثانية'), 0, 0);
    await menu(t, 'wed_breaks', 'قسم جديد في صفحة تالية');
    expect(elems(saved(s).pkg.body, 'sectPr').length, 2);
    await menu(t, 'wed_breaks', 'عمود جديد');
    expect(utf8.decode(saved(s).pkg.parts['word/document.xml']!), contains('w:type="column"'));
    await menu(t, 'wed_lines', 'كل 5 أسطر');
    saved(s, 'layout');
    for (var i = 0; i < 12; i++) {
      await press(t, 'wed_undo');
    }
    expect([now().landscape, watermarkText(saved(s).pkg)], [false, isNull], reason: 'التراجع يرجع كل شيء');
  });

  testWidgets('مراجع ومراجعة: حاشية، تسمية، فهرس، تعليق، تعقّب وقبول ورفض، عدد الكلمات، حماية، حقول الدمج', (t) async {
    final s = await open(t, simple(const [WPara('مقدمة المستند'), WPara('الراتب خمسون ألف'), WPara('الخاتمة')]));
    await sel(t, s, para(s, 'مقدمة'), 0, 0);
    await menu(t, 'wed_style', 'عنوان 1');
    await tab(t, 'مراجع');
    await sel(t, s, para(s, 'الراتب'), 6, 6);
    await press(t, 'wed_footnote');
    await t.enterText(k('wnote_text'), 'حسب الجدول');
    await press(t, 'wdlg_ok');
    expect(notesOf(saved(s).pkg).single.text, 'حسب الجدول');
    await press(t, 'wed_notes');
    await press(t, 'witem_edit_0');
    await t.enterText(k('wnote_text'), 'حسب الجدول الجديد');
    await press(t, 'wdlg_ok');
    expect(notesOf(saved(s).pkg).single.text, 'حسب الجدول الجديد');
    await sel(t, s, para(s, 'الخاتمة'), 0, 0);
    await press(t, 'wed_caption');
    await t.enterText(k('wcap_text'), 'هيكل الدائرة');
    await press(t, 'wdlg_ok');
    expect(saved(s).blocks.whereType<EPara>().any((p) => p.p.styleId == 'Caption'), isTrue);
    // الفهرس يحسب الصفحات بخيط منفصل
    await t.tap(k('wed_toc'));
    await t.pumpAndSettle();
    await t.runAsync(() async {
      await t.tap(k('wdlg_ok'));
      for (var i = 0; i < 200 && !hasToc(s.doc!.pkg); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await t.pump(const Duration(milliseconds: 50));
      }
    });
    await t.pumpAndSettle();
    expect(hasToc(saved(s, 'refs').pkg), isTrue);

    await tab(t, 'مراجعة');
    final p = para(s, 'الراتب');
    await sel(t, s, p, 0, 6);
    await press(t, 'wed_comment2');
    await t.enterText(k('wcom_text'), 'تأكد من الرقم');
    await t.enterText(k('wcom_who'), 'عباس');
    await press(t, 'wdlg_ok');
    final c = commentsOf(saved(s).pkg).single;
    expect((c.author, c.text, c.about), ('عباس', 'تأكد من الرقم', 'الراتب'));
    await press(t, 'wed_comments');
    expect(find.text('تأكد من الرقم'), findsOneWidget);
    await press(t, 'witem_del_0');
    await press(t, 'danger_yes');
    await press(t, 'wlist_close');
    expect(commentsOf(saved(s).pkg), isEmpty);

    await press(t, 'wed_track');
    final e = para(s, 'الخاتمة'), ec = s.ctrl(e);
    await sel(t, s, e, e.text.length, e.text.length);
    ec.value = TextEditingValue(text: '${ec.text} والتوقيع', selection: TextSelection.collapsed(offset: ec.text.length + 9));
    await t.pumpAndSettle();
    expect(revisionsOf(saved(s, 'tracked').pkg).map((r) => (r.kind, r.text.trim())), contains(('ins', 'والتوقيع')));
    await press(t, 'wed_revs');
    expect(find.textContaining('إضافة'), findsWidgets);
    await press(t, 'wlist_close');
    await press(t, 'wed_reject');
    expect(s.blocks.whereType<EPara>().any((x) => x.text.contains('والتوقيع')), isFalse);
    await press(t, 'wed_undo');
    await press(t, 'wed_accept');
    expect(s.blocks.whereType<EPara>().any((x) => x.text.contains('والتوقيع')), isTrue);
    await menu(t, 'wed_protect', 'قراءة فقط');
    expect(protectionOf(saved(s).pkg), 'readOnly');
    await menu(t, 'wed_protect', 'بلا تقييد');
    expect(protectionOf(saved(s).pkg), isNull);

    await tab(t, 'مراسلات');
    await sel(t, s, para(s, 'الخاتمة'), 0, 0);
    await press(t, 'wed_field');
    await t.enterText(k('wfield_name'), 'الاسم');
    await press(t, 'wdlg_ok');
    expect(para(s, 'الخاتمة').text, contains('{{الاسم}}'));
    await press(t, 'wed_fields');
    expect(find.text('الاسم'), findsWidgets);
    await press(t, 'winfo_ok');
  });

  testWidgets('الجدول: دمج وتقسيم وأنماط وحدود وفرز ومجموع وتحويل، وTab بين الخلايا', (t) async {
    final s = await open(t, simple(const [WPara('قبل'), WTable([['الاسم', 'العدد', 'السعر'], ['قلم', '3', '250'], ['دفتر', '12', '100'], ['مسطرة', '5', '500']]), WPara('بعد')]));
    ETable tb() => s.blocks.whereType<ETable>().single;
    final ti = s.blocks.indexWhere((b) => b is ETable);
    Future<void> cell(int i) async {
      await t.tap(k('cell_${ti}_$i'));
      await t.pumpAndSettle();
    }

    await cell(4);
    await tab(t, 'الجدول');
    await press(t, 'tbl_sort');
    await press(t, 'wsort_dir');
    await t.tap(find.text('تنازلي').last);
    await t.pumpAndSettle();
    await press(t, 'wdlg_ok');
    expect([for (final r in tb().rows) r[1].paras.first.text], ['العدد', '12', '5', '3']);
    await cell(9);
    await key(t, LogicalKeyboardKey.tab);
    await key(t, LogicalKeyboardKey.tab);
    await key(t, LogicalKeyboardKey.tab);
    expect(tb().rows.length, 5, reason: 'Tab من آخر خلية يضيف صفاً');
    await cell(13);
    await press(t, 'tbl_sum');
    var again = saved(s).blocks.whereType<ETable>().single;
    expect(utf8.decode(saved(s).pkg.parts['word/document.xml']!), allOf(contains('=SUM(ABOVE)'), contains('<w:t xml:space="preserve">20</w:t>')));
    await menu(t, 'tbl_look', 'أخضر');
    again = saved(s).blocks.whereType<ETable>().single;
    expect((again.rows[0][0].shade, again.rows[2][0].shade), ('548235', 'E2EFD9'));
    await cell(3);
    await press(t, 'tbl_merge_side');
    expect(tb().rows[1][0].span, 2);
    await press(t, 'tbl_split');
    expect(tb().rows[1].length, 3);
    await cell(3);
    await press(t, 'tbl_merge_down');
    expect(tb().rows[1][0].vMerge, 'restart');
    await press(t, 'tbl_split');
    await cell(3);
    await press(t, 'tbl_split');
    await press(t, 'wdlg_ok');
    expect(tb().rows[1].length, 4);
    await press(t, 'wed_undo');
    await cell(3);
    await press(t, 'tbl_borders');
    await press(t, 'wtb_kind');
    await t.tap(find.text('الخارجية فقط').last);
    await t.pumpAndSettle();
    await press(t, 'wdlg_ok');
    expect(elems(saved(s).pkg.body, 'insideH').first.attributes.first.value, 'nil');
    await press(t, 'tbl_v_center');
    await menu(t, 'tbl_fit', 'أعمدة متساوية');
    expect(tb().widths.toSet().length, 1);
    await press(t, 'tbl_size');
    await t.enterText(k('wts_w'), '4');
    await t.enterText(k('wts_h'), '1.5');
    await press(t, 'wdlg_ok');
    expect(tb().widths.first, closeTo(4 * 567, 3));
    await press(t, 'tbl_props');
    await press(t, 'wtp_head');
    await t.tap(find.text('الصف الأول').last);
    await t.pumpAndSettle();
    await press(t, 'wdlg_ok');
    final x = saved(s, 'table').pkg.body.childElements.firstWhere((e) => e.localName == 'tbl');
    expect(headerRowsOf(x), 1);
    await shot(t, 'table');
    await press(t, 'tbl_text');
    expect(s.blocks.whereType<ETable>(), isEmpty);
    expect(s.blocks.whereType<EPara>().any((p) => p.text.contains('قلم\t3')), isTrue);
  });

  testWidgets('صورة موجودة في الملف: حجم ومحاذاة ووصف، وتبقى كما هي بلا تعديل', (t) async {
    final s = await open(t, look);
    final i = s.blocks.indexWhere((b) => b is EImage);
    expect(i, greaterThan(0));
    final im = s.blocks[i] as EImage;
    expect(im.widthCm, closeTo(8, 0.05));
    s.jumpTo(i);
    await t.pumpAndSettle();
    await t.tap(k('image_$i'));
    await t.pumpAndSettle();
    await press(t, 'img_size');
    await t.enterText(k('wimg_w'), '5');
    await t.enterText(k('wimg_alt'), 'علم تجريبي');
    await press(t, 'wdlg_ok');
    await press(t, 'img_align_start');
    final again = saved(s, 'image').blocks.whereType<EImage>().single;
    expect([again.widthCm, again.align, again.alt], [closeTo(5, 0.02), PAlign.start, 'علم تجريبي']);
    expect(img.decodePng(again.png)!.width, 600, reason: 'بيانات الصورة نفسها');
  });

  testWidgets('عرض: جزء التنقل، التكبير، العلامات، والحفظ بكل صيغة', (t) async {
    final s = await open(t, look);
    await tab(t, 'عرض');
    await press(t, 'wed_nav');
    expect(k('wed_navlist'), findsOneWidget);
    await press(t, 'wnav_2');
    expect(s.current!.text, 'الجداول');
    await press(t, 'wed_marks2');
    await press(t, 'wed_zoomin');
    expect(s.zoom, closeTo(1.15, 0.01));
    await shot(t, 'view_nav');
    await press(t, 'wed_zoom100');
    final sizes = <String, int>{};
    for (final ext in ['docx', 'dotx', 'pdf', 'html', 'rtf', 'txt']) {
      final b = (await t.runAsync(() => s.exportAs(ext, 'تجربة')))!;
      sizes[ext] = b.length;
      File('${shots.path}/wsaveas.$ext').writeAsBytesSync(b);
    }
    expect(sizes.values.every((v) => v > 500), isTrue, reason: '$sizes');
    await tab(t, 'ملف');
    await press(t, 'wed_info');
    await t.enterText(k('wprop_title'), 'عنوان الملف');
    await press(t, 'wdlg_ok');
    expect(propsOf(saved(s).pkg)['title'], 'عنوان الملف');
    await press(t, 'wed_saveas');
    await t.enterText(k('wsaveas_name'), '');
    await press(t, 'wdlg_ok');
    expect(find.text('اكتب اسم الملف'), findsOneWidget);
    await press(t, 'wdlg_cancel');
    await t.pump(const Duration(seconds: 2));
  });
  test('علامة الفقرة المخفية', () => expect(sentinel.length, 1));
}
