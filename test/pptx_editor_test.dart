import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nexa/core/pptx/new_deck.dart';
import 'package:nexa/core/pptx/pptx_pkg.dart';
import 'package:nexa/core/pptx/slide_edit.dart';
import 'package:nexa/core/pptx/slide_model.dart';
import 'package:nexa/core/word/docx_pkg.dart' show elems;
import 'package:nexa/features/pptx_editor/pptx_editor_screen.dart';
import 'package:nexa/features/pptx_editor/slide_show.dart';
import 'package:nexa/glass.dart';
import 'package:nexa/theme.dart';

import 'screens_test.dart' show loadFonts;
import 'package:shared_preferences/shared_preferences.dart';

/// محرر بوربوينت كما يستعمله المستخدم: ضغط على الأزرار والشرائح والأشكال فعلاً، وما يُحفظ يُقرأ من جديد ويُقارن.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  final shotKey = GlobalKey();
  final shots = Directory('build/test_out/responsive')..createSync(recursive: true);
  setUpAll(loadFonts);
  final look = File('test/fixtures/slides_look.pptx').readAsBytesSync();
  final png = Uint8List.fromList(img.encodePng(img.fill(img.Image(width: 160, height: 90), color: img.ColorRgb8(30, 120, 90))));
  String clip = '';

  setUp(() {
    clip = '';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
      if (c.method == 'Clipboard.setData') clip = (c.arguments as Map)['text'] as String;
      if (c.method == 'Clipboard.getData') return {'text': clip};
      return null;
    });
  });

  Finder k(String s) => find.byKey(Key(s));

  Future<PptxEditorScreenState> open(WidgetTester t, Uint8List b, {Size size = const Size(1366, 900), Brightness mode = Brightness.dark, TargetPlatform platform = TargetPlatform.windows}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final gold = mode == Brightness.dark, theme = gold ? buildTheme(Brightness.dark, gold: true) : buildTheme(Brightness.light);
    await t.pumpWidget(RepaintBoundary(
      key: shotKey,
      child: MaterialApp(key: UniqueKey(), debugShowCheckedModeBanner: false, theme: applyGlass(theme.copyWith(platform: platform), 0.55, glassColors(dark: gold, gold: gold)), builder: (_, c) => Directionality(textDirection: TextDirection.rtl, child: GlassBackdrop(child: c!)), home: PptxEditorScreen(bytes: b, name: 'عرض.pptx')),
    ));
    await t.pumpAndSettle();
    final s = t.state<PptxEditorScreenState>(find.byType(PptxEditorScreen));
    await t.runAsync(s.images.settle);
    await t.pumpAndSettle();
    return s;
  }

  Future<void> shot(WidgetTester t, String name) => t.runAsync(() async {
        final im = await (shotKey.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
        final b = await im.toByteData(format: ui.ImageByteFormat.png);
        File('${shots.path}/pe_$name.png').writeAsBytesSync(b!.buffer.asUint8List());
      });

  Future<void> press(WidgetTester t, String key) async {
    expect(k(key), findsOneWidget, reason: key);
    final at = t.element(k(key)), bar = Scrollable.maybeOf(at);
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

  PptxPkg saved(PptxEditorScreenState s, [String? name]) {
    final b = s.finalBytes();
    if (name != null) File('${shots.path}/ps_$name.pptx').writeAsBytesSync(b);
    return PptxPkg(b);
  }

  List<PShape> read(PptxEditorScreenState s, int i) => [for (final x in SlideReader(saved(s)).read(i).shapes) if (!x.fixed) x];
  PShape by(PptxEditorScreenState s, String text) => s.shapes.firstWhere((x) => x.text?.paras.any((p) => p.text.contains(text)) ?? false);
  Offset at(PptxEditorScreenState s, PShape x, [double fx = 0.5, double fy = 0.5]) => s.stage.globalOf(Offset(s.frame(x).x + s.frame(x).w * fx, s.frame(x).y + s.frame(x).h * fy));
  Future<void> click(WidgetTester t, Offset p, {int times = 1}) async {
    for (var i = 0; i < times; i++) {
      await t.tapAt(p, kind: PointerDeviceKind.mouse);
      await t.pump(const Duration(milliseconds: 40));
    }
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  }

  Future<void> later(WidgetTester t) => t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 450)));
  Future<void> drag(WidgetTester t, Offset a, Offset by, {PointerDeviceKind kind = PointerDeviceKind.mouse}) async {
    final g = await t.startGesture(a, kind: kind);
    for (var i = 1; i <= 8; i++) {
      await g.moveTo(a + by * (i / 8));
      await t.pump(const Duration(milliseconds: 16));
    }
    await g.up();
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  }

  Future<void> key(WidgetTester t, LogicalKeyboardKey k, {bool ctrl = false, bool shift = false}) async {
    if (ctrl) await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    if (shift) await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyEvent(k);
    if (shift) await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    if (ctrl) await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull, reason: '$k');
  }

  Future<void> type(WidgetTester t, PptxEditorScreenState s, String text) async {
    final (a, b) = s.range;
    final v = TextEditingValue(text: s.ed.text.replaceRange(a, b, text), selection: TextSelection.collapsed(offset: a + text.length));
    t.testTextInput.updateEditingValue(v);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  }

  testWidgets('صور كل التبويبات والشرائح: لابتوب وهاتف وفاتح', (t) async {
    var s = await open(t, look);
    await shot(t, 'home');
    for (final (i, n) in const ['ملف', 'إدراج', 'تصميم', 'انتقالات', 'حركات', 'عرض الشرائح', 'مراجعة', 'عرض'].indexed) {
      await tab(t, n);
      if (i < 5) s.go(i);
      await t.runAsync(s.images.settle);
      await t.pumpAndSettle();
      await shot(t, 'tab_$i');
    }
    await press(t, 'ped_notes_on');
    s.go(1);
    await t.pumpAndSettle();
    expect(find.textContaining('ابدأ بالمحور الأول'), findsOneWidget);
    await shot(t, 'notes');
    await press(t, 'ped_sort');
    await shot(t, 'sorter');
    s = await open(t, look, size: const Size(400, 860), platform: TargetPlatform.android);
    s.go(3);
    await t.runAsync(s.images.settle);
    await t.pumpAndSettle();
    await shot(t, 'phone');
    s = await open(t, look, mode: Brightness.light);
    s.go(2);
    await t.pumpAndSettle();
    await shot(t, 'light');
    expect(t.takeException(), isNull);
  });

  testWidgets('عرض جديد: الكتابة في الخانات وتنسيقها ولوحة المفاتيح، وتبقى بعد الحفظ', (t) async {
    final s = await open(t, newDeck());
    await click(t, at(s, s.shapes.first));
    expect(s.editing, isTrue, reason: 'الخانة الفارغة تُكتب فيها بنقرة واحدة');
    await type(t, s, 'خطة العمل 2027');
    expect(by(s, 'خطة العمل').text!.paras.single.rtl, isTrue);
    await key(t, LogicalKeyboardKey.arrowLeft); // في آخر النص: يبقى
    expect(s.caret, 14);
    await key(t, LogicalKeyboardKey.home);
    expect(s.caret, 0);
    await key(t, LogicalKeyboardKey.arrowLeft, shift: true);
    await key(t, LogicalKeyboardKey.arrowLeft, ctrl: true, shift: true);
    expect(s.range, (0, 4), reason: 'خطة + المسافة');
    await key(t, LogicalKeyboardKey.keyB, ctrl: true);
    expect((s.bold, s.range), (true, (0, 4)), reason: 'التحديد يبقى بعد التنسيق');
    await press(t, 'ped_color');
    await press(t, 'color_C00000');
    await key(t, LogicalKeyboardKey.end);
    expect((s.caret, s.bold), (14, false));
    // بلا تحديد: التنسيق للكتابة القادمة فقط
    await press(t, 'ped_italic');
    expect(s.italic, isTrue);
    await type(t, s, ' نهائي');
    await key(t, LogicalKeyboardKey.enter, shift: true);
    await type(t, s, 'سطر ثانٍ');
    await key(t, LogicalKeyboardKey.escape);
    expect((s.editing, s.sel.length), (false, 1));
    final r = read(s, 0).first.text!.paras.single.runs;
    expect([for (final x in r) (x.text, x.bold, x.italic, x.color.hex)], [('خطة ', true, false, 'C00000'), ('العمل 2027', false, false, '000000'), (' نهائي', false, true, '000000'), ('\n', false, true, '000000'), ('سطر ثانٍ', false, true, '000000')]);

    await press(t, 'ped_addslide');
    expect((s.count, s.cur), (2, 1));
    final body = s.shapes.last;
    await click(t, at(s, body, 0.5, 0.15));
    await type(t, s, 'النقطة الأولى');
    await type(t, s, '\n');
    await type(t, s, 'English line');
    expect((s.para!.rtl, s.para!.align), (false, 'l'), reason: 'السطر الإنجليزي من اليسار تلقائياً');
    await type(t, s, '\n');
    await type(t, s, 'فرعية');
    expect(s.para!.rtl, isTrue);
    await key(t, LogicalKeyboardKey.home);
    await key(t, LogicalKeyboardKey.tab);
    expect(s.para!.level, 1);
    await key(t, LogicalKeyboardKey.tab, shift: true);
    expect(s.para!.level, 0);
    await menu(t, 'ped_numbers', '1. 2. 3.');
    expect(s.para!.bullet, '1.');
    await key(t, LogicalKeyboardKey.backspace);
    expect(s.para!.bullet, isNull, reason: 'المسح من أول الفقرة يزيل العلامة');
    await key(t, LogicalKeyboardKey.arrowUp);
    expect(s.para!.text, 'English line');
    await key(t, LogicalKeyboardKey.keyA, ctrl: true);
    await press(t, 'ped_center');
    await menu(t, 'ped_spacing', '1.5');
    await menu(t, 'ped_size', '40');
    expect(s.look!.size, 40);
    await key(t, LogicalKeyboardKey.escape);
    final p = read(s, 1).last.text!.paras;
    expect([for (final x in p) (x.text, x.align, x.line, x.runs.first.size)], [('النقطة الأولى', 'ctr', 1.5, 40), ('English line', 'ctr', 1.5, 40), ('فرعية', 'ctr', 1.5, 40)]);
    // التراجع خطوة خطوة حتى البداية، والإعادة
    var n = 0;
    while (t.widget<IconButton>(k('ped_undo')).onPressed != null && n < 60) {
      await press(t, 'ped_undo');
      n++;
    }
    expect((s.count, s.shapes.first.text!.isEmpty), (1, true));
    while (t.widget<IconButton>(k('ped_redo')).onPressed != null && n > 0) {
      await press(t, 'ped_redo');
      n--;
    }
    expect((n, s.count), (0, 2));
    expect([for (final x in read(s, 1).last.text!.paras) x.text], ['النقطة الأولى', 'English line', 'فرعية']);
    saved(s, 'e_text');
    await shot(t, 'typed');
  });

  testWidgets('النص الطويل يصغر ليبقى داخل الخانة، ومربع النص يكبر مع الكتابة', (t) async {
    final s = await open(t, newDeck());
    await press(t, 'ped_addslide');
    await click(t, at(s, s.shapes.last, 0.5, 0.2));
    await type(t, s, List.filled(14, 'سطر من النص في الشريحة').join('\n'));
    final x = s.shapes.last;
    expect(x.text!.scale, lessThan(1));
    expect(s.stage.e.textSpot!.layout.height, lessThanOrEqualTo(x.box.h));
    await t.runAsync(() async {});
    await key(t, LogicalKeyboardKey.escape);
    await tab(t, 'إدراج');
    await press(t, 'ped_ins_text');
    expect(s.editing, isTrue);
    final h0 = s.selected.single.box.h;
    await type(t, s, 'أول\nثاني\nثالث');
    expect(s.selected.single.box.h, greaterThan(h0 * 1.8));
    await key(t, LogicalKeyboardKey.keyA, ctrl: true);
    await type(t, s, '');
    await key(t, LogicalKeyboardKey.escape);
    expect(s.shapes.length, 2, reason: 'مربع نص فارغ لا يبقى');
    await shot(t, 'fit');
  });

  testWidgets('الأشكال: إدراج، سحب بمحاذاة، حجم، تدوير، ترتيب، تجميع، تكرار، حذف، وقائمة النقر الأيمن', (t) async {
    final s = await open(t, newDeck());
    await press(t, 'ped_layout');
    await press(t, 'layout_6');
    expect(s.shapes, isEmpty, reason: 'الخانات الفارغة تذهب مع التخطيط الفارغ');
    await tab(t, 'إدراج');
    await press(t, 'ped_ins_shape');
    await press(t, 'pshape_roundRect');
    expect((s.shapes.length, s.selected.single.geom), (1, 'roundRect'));
    var b = s.selected.single.box;
    // سحب قريب من الوسط يلتصق به
    await drag(t, at(s, s.selected.single), Offset(-200 * s.stage.scale, -100 * s.stage.scale));
    expect(s.selected.single.box.x, closeTo(b.x - 200, 8));
    await later(t);
    await drag(t, at(s, s.selected.single), Offset(198 * s.stage.scale, 0));
    expect(s.selected.single.box.cx, closeTo(480, 0.01), reason: 'التصق بوسط الشريحة');
    // مقبض الزاوية
    b = s.selected.single.box;
    await later(t);
    await drag(t, s.stage.globalOf(Offset(b.x + b.w, b.y + b.h)), const Offset(60, 45));
    expect(s.selected.single.box.w, greaterThan(b.w + 20));
    expect(s.selected.single.box.x, closeTo(b.x, 0.01));
    // التدوير
    b = s.selected.single.box;
    await later(t);
    final top = s.stage.globalOf(Offset(b.cx, b.y)) - const Offset(0, 26), c = s.stage.globalOf(Offset(b.cx, b.cy));
    await drag(t, top, Offset(c.dx + 100 - top.dx, c.dy - top.dy));
    expect(s.selected.single.box.rot, closeTo(90, 0.5));
    await key(t, LogicalKeyboardKey.keyZ, ctrl: true);
    expect(s.selected.single.box.rot, 0);
    // الكتابة مباشرة على الشكل
    await key(t, LogicalKeyboardKey.f2);
    await type(t, s, 'مرحلة');
    await key(t, LogicalKeyboardKey.escape);
    expect(s.selected.single.text!.paras.single.text, 'مرحلة');
    await key(t, LogicalKeyboardKey.keyD, ctrl: true);
    expect(s.shapes.length, 2);
    await key(t, LogicalKeyboardKey.arrowRight);
    await tab(t, 'الشكل');
    await press(t, 'psh_fill');
    await press(t, 'color_FFC000');
    await press(t, 'psh_line');
    await t.enterText(k('pline_width'), '4');
    await press(t, 'form_ok');
    await press(t, 'psh_shadow');
    await press(t, 'psh_geom');
    await press(t, 'pshape_star5');
    var x = read(s, 0).last;
    expect((x.fill!.color!.hex, x.line!.width, x.shadow, x.geom), ('FFC000', 4, true, 'star5'));
    await press(t, 'psh_back');
    expect(read(s, 0).first.geom, 'star5');
    await press(t, 'psh_size');
    await t.enterText(k('psize_w'), '10');
    await t.enterText(k('psize_h'), '5');
    await t.enterText(k('psize_x'), '2');
    await t.enterText(k('psize_y'), '3');
    await t.enterText(k('psize_r'), '30');
    await press(t, 'form_ok');
    x = read(s, 0).first;
    expect((x.box.w / 28.3465).toStringAsFixed(2), '10.00');
    expect((x.box.rot, (x.box.y / 28.3465).round()), (30, 3));
    await key(t, LogicalKeyboardKey.keyA, ctrl: true);
    expect(s.sel.length, 2);
    await menu(t, 'psh_arrange', 'محاذاة للأعلى');
    expect(s.shapes[0].box.y, closeTo(s.shapes[1].box.y, 0.01));
    await key(t, LogicalKeyboardKey.keyG, ctrl: true);
    expect((s.shapes.length, s.shapes.single.children.length), (1, 2));
    await shot(t, 'group');
    await key(t, LogicalKeyboardKey.keyG, ctrl: true, shift: true);
    expect(s.shapes.length, 2);
    // النقر الأيمن
    await key(t, LogicalKeyboardKey.escape);
    await t.tapAt(at(s, s.shapes.last), buttons: 2, kind: PointerDeviceKind.mouse);
    await t.pumpAndSettle();
    await t.tap(find.text('حذف').last);
    await t.pumpAndSettle();
    await press(t, 'danger_yes');
    expect(s.shapes.length, 1);
    await key(t, LogicalKeyboardKey.keyZ, ctrl: true);
    expect(s.shapes.length, 2);
    // خط وسهم وطرفه
    await tab(t, 'إدراج');
    await press(t, 'ped_ins_arrow');
    final l = s.selected.single;
    expect(l.line!.tail, 'triangle');
    await later(t);
    await drag(t, s.stage.globalOf(Offset(l.box.x + l.box.w, l.box.y)), const Offset(-40, 120));
    expect(s.selected.single.box.h, greaterThan(60));
    // تحديد بالسحب
    await click(t, s.stage.globalOf(const Offset(950, 530)));
    expect(s.sel, isEmpty);
    await later(t);
    await drag(t, s.stage.globalOf(const Offset(958, 538)), s.stage.globalOf(const Offset(1, 1)) - s.stage.globalOf(const Offset(958, 538)));
    expect(s.sel.length, 3);
    await key(t, LogicalKeyboardKey.delete);
    expect(s.shapes, isEmpty);
    await key(t, LogicalKeyboardKey.keyZ, ctrl: true);
    saved(s, 'e_shapes');
  });

  testWidgets('الجدول: إدراج في الخانة، كتابة وتنقل، صفوف وأعمدة ودمج وألوان، وسحب الحدود', (t) async {
    final s = await open(t, newDeck());
    await press(t, 'ped_addslide');
    final slot = s.shapes.last;
    await press(t, 'slot_table_${slot.id}');
    await press(t, 'ptable_cols_less');
    await press(t, 'form_ok');
    expect(s.shapes.length, 2, reason: 'الجدول أخذ مكان الخانة الفارغة');
    PTable tb() => s.shapes.last.table!;
    expect((tb().rows.length, tb().cols.length, s.cellA), (4, 3, (0, 0)));
    for (final v in ['القسم', 'العدد', 'النسبة', 'الإدارة', '12', '80%']) {
      await type(t, s, v);
      await key(t, LogicalKeyboardKey.tab);
    }
    expect([for (final r in tb().rows.take(2)) [for (final c in r) c.text.paras.first.text]], [['القسم', 'العدد', 'النسبة'], ['الإدارة', '12', '80%']]);
    expect(s.cellA, (2, 0));
    await tab(t, 'الجدول');
    await press(t, 'ptb_row_below');
    await press(t, 'ptb_col_after');
    expect((tb().rows.length, tb().cols.length), (5, 4));
    await key(t, LogicalKeyboardKey.keyZ, ctrl: true);
    expect(tb().cols.length, 3);
    // تحديد خلايا ودمجها
    s.selectCells((3, 0), (4, 1));
    await t.pumpAndSettle();
    await press(t, 'ptb_merge');
    expect((tb().rows[3][0].span, tb().rows[3][0].rows), (2, 2));
    await press(t, 'ptb_split');
    expect((tb().rows[3][0].span, tb().rows[3][0].rows), (1, 1));
    s.selectCells((1, 0), (1, 2));
    await t.pumpAndSettle();
    await press(t, 'ptb_shade');
    await press(t, 'color_FFE699');
    expect([for (final c in tb().rows[1]) c.fill!.color!.hex], List.filled(3, 'FFE699'));
    await menu(t, 'ptb_style', 'متوسط، لون 2');
    await press(t, 'ptb_total');
    expect(tb().rows.last.first.text.paras.first.runs, isEmpty);
    // حد العمود
    final f = s.shapes.last, w0 = tb().cols[0], edge = f.box.x + f.box.w - w0;
    await later(t);
    await drag(t, s.stage.globalOf(Offset(edge, s.frame(f).y + 10)), Offset(-50 * s.stage.scale, 0));
    expect(tb().cols[0], closeTo(w0 + 50, 1.5), reason: 'الجدول من اليمين: السحب لليسار يوسّع العمود الأول');
    expect(tb().cols.reduce((a, b) => a + b), closeTo(f.box.w, 1));
    await menu(t, 'ptb_del', 'حذف الصف');
    await press(t, 'danger_yes');
    expect(tb().rows.length, 4);
    await shot(t, 'table');
    saved(s, 'e_table');
    await menu(t, 'ptb_del', 'حذف الجدول');
    await press(t, 'danger_yes');
    expect(s.shapes.where((x) => x.table != null), isEmpty);
  });

  testWidgets('صورة ورسم بياني ورابط ورمز وتاريخ وتذييل وتعليق', (t) async {
    final s = await open(t, newDeck());
    await press(t, 'ped_addslide');
    await t.runAsync(() => s.insertPicture(data: png));
    await t.pumpAndSettle();
    await t.runAsync(s.images.settle);
    final p = s.selected.single;
    expect((p.kind, s.shapes.length), (PKind.picture, 2));
    expect(p.box.w / p.box.h, closeTo(160 / 90, 0.01));
    await tab(t, 'الصورة');
    await press(t, 'psh_crop');
    await t.drag(k('pcrop_l'), const Offset(-80, 0));
    await t.pumpAndSettle();
    await shot(t, 'crop');
    await press(t, 'form_ok');
    expect(s.selected.single.crop, isNot((0.0, 0.0, 0.0, 0.0)));
    await tab(t, 'إدراج');
    await press(t, 'ped_chart');
    await t.enterText(k('pchart_title'), 'المبيعات');
    await press(t, 'form_ok');
    expect(s.selected.single.chart!.series.length, 2);
    await tab(t, 'الرسم البياني');
    await press(t, 'psh_chart');
    await press(t, 'pchart_kind');
    await t.tap(find.text('دائرة').last);
    await t.pumpAndSettle();
    await press(t, 'form_ok');
    expect((s.selected.single.chart!.type.name, s.shapes.where((x) => x.chart != null).length), ('pie', 1));
    await tab(t, 'إدراج');
    await press(t, 'ped_symbol');
    await press(t, 'wsym_★');
    expect((s.editing, s.ed.text), (true, '★'));
    await press(t, 'ped_date');
    await press(t, 'form_ok');
    expect(s.ed.text, contains('${DateTime.now().year}'));
    await key(t, LogicalKeyboardKey.keyA, ctrl: true);
    await press(t, 'ped_link');
    await t.enterText(k('plink_url'), 'example.com');
    await press(t, 'form_ok');
    expect(s.look!.link, 'https://example.com');
    await key(t, LogicalKeyboardKey.escape);
    await press(t, 'ped_footer');
    await press(t, 'pfoot_num');
    await press(t, 'pfoot_text_on');
    await t.enterText(k('pfoot_text'), 'دائرة تجريبية');
    await press(t, 'form_ok');
    expect(read(s, 1).map((x) => x.ph), containsAll(['sldNum', 'ftr']));
    await press(t, 'ped_ins_comment');
    await t.enterText(k('pcomment_text'), 'راجع');
    await press(t, 'form_ok');
    await tab(t, 'مراجعة');
    await press(t, 'ped_comments');
    expect(find.text('راجع'), findsOneWidget);
    await press(t, 'pcomment_del_0');
    await press(t, 'danger_yes');
    await press(t, 'pcomment_close');
    await press(t, 'ped_words');
    await press(t, 'info_ok');
    await shot(t, 'insert');
    saved(s, 'e_insert');
    await t.pump(const Duration(seconds: 2));
  });

  testWidgets('الشرائح: إضافة وتكرار ونقل وإخفاء وحذف، ونسخ أشكال وشرائح ولصقها', (t) async {
    final s = await open(t, look);
    expect(s.count, 6);
    await click(t, t.getCenter(k('thumb_2')));
    expect(s.cur, 2);
    await press(t, 'ped_dupslide');
    expect((s.count, s.cur), (7, 3));
    expect(s.shapes.length, s.slideAt(2).shapes.where((x) => !x.fixed).length);
    await press(t, 'ped_delslide');
    await press(t, 'danger_yes');
    expect(s.count, 6);
    await key(t, LogicalKeyboardKey.keyZ, ctrl: true);
    expect(s.count, 7);
    s.moveSlide(0, 2);
    await t.pumpAndSettle();
    expect(SlideReader(saved(s)).read(2).shapes.first.text!.paras.first.text, contains('الإنجاز السنوي'));
    await tab(t, 'عرض الشرائح');
    await press(t, 'ped_hide');
    expect(saved(s).hidden(2), isTrue);
    // نسخ شكل إلى شريحة أخرى
    s.go(4);
    await t.pumpAndSettle();
    final pic = s.shapes.firstWhere((x) => x.kind == PKind.picture);
    await click(t, at(s, pic));
    await key(t, LogicalKeyboardKey.keyC, ctrl: true);
    s.go(6);
    await t.pumpAndSettle();
    final n = s.shapes.length;
    s.focusStage();
    await t.pumpAndSettle();
    await key(t, LogicalKeyboardKey.keyV, ctrl: true);
    expect((s.shapes.length, s.selected.single.kind, s.selected.single.image != null), (n + 1, PKind.picture, true));
    // نسخ شريحة
    await click(t, t.getCenter(k('thumb_5')));
    await key(t, LogicalKeyboardKey.keyC, ctrl: true);
    await key(t, LogicalKeyboardKey.keyV, ctrl: true);
    expect((s.count, s.cur), (8, 6));
    expect(s.shapes.where((x) => x.chart != null).length, 2);
    // لصق جدول من إكسل
    clip = 'الاسم\tالعدد\nقلم\t3\nدفتر\t5';
    await click(t, s.stage.globalOf(const Offset(5, 5)));
    await key(t, LogicalKeyboardKey.keyV, ctrl: true);
    expect(s.selected.single.table!.rows.length, 3);
    saved(s, 'e_slides');
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('التصميم والانتقالات والحركات وحجم الشريحة والتخطيط', (t) async {
    final s = await open(t, look);
    s.go(1);
    await tab(t, 'تصميم');
    await press(t, 'ped_theme_2');
    expect(s.slide!.background.color!.hex, slideThemes[2].$2[1]);
    await shot(t, 'theme');
    await key(t, LogicalKeyboardKey.keyZ, ctrl: true);
    await press(t, 'ped_bg');
    await press(t, 'pbg_color');
    await press(t, 'color_BDD7EE');
    await press(t, 'pall_yes');
    expect([for (var i = 0; i < s.count; i++) s.slideAt(i).background.color?.hex], List.filled(6, 'BDD7EE'));
    await press(t, 'ped_slidesize');
    await press(t, 'pss_4:3');
    await press(t, 'form_ok');
    expect(s.page, const Size(720, 540));
    await press(t, 'ped_layout2');
    await shot(t, 'layouts');
    await press(t, 'layout_3');
    final ph = read(s, 1).where((x) => x.ph != null).toList();
    expect(ph.length, 3, reason: 'العنوان والمحتوى بقيا وأُضيفت خانة ثانية');
    expect(ph[1].text!.paras.first.text, contains('المحور الأول'));
    await tab(t, 'انتقالات');
    await menu(t, 'ped_trans', 'دفع');
    await menu(t, 'ped_speed', 'سريع');
    await press(t, 'ped_auto');
    await press(t, 'pauto_on');
    await t.enterText(k('pauto_sec'), '3');
    await press(t, 'form_ok');
    await press(t, 'ped_trans_all');
    expect([for (var i = 0; i < 6; i++) transitionOf(saved(s).xml(saved(s).slides[i].path)!.rootElement)], List.filled(6, ('push', 'fast', 3.0)));
    await tab(t, 'حركات');
    await click(t, at(s, s.shapes.first, 0.9));
    await key(t, LogicalKeyboardKey.escape);
    await press(t, 'ped_anim_fly');
    await key(t, LogicalKeyboardKey.tab);
    await press(t, 'ped_anim_fade');
    await menu(t, 'ped_anim_start', 'مع السابق');
    await menu(t, 'ped_anim_time', 'ثانية');
    await press(t, 'ped_anim_list');
    await press(t, 'panim_up_1');
    await press(t, 'panim_close');
    final a = animsOf(saved(s).xml(saved(s).slides[1].path)!.rootElement);
    expect([for (final x in a) (x.effect, x.click, x.seconds)], [('fade', false, 1.0), ('fly', true, 0.5)]);
    saved(s, 'e_design');
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('بحث واستبدال في كل الشرائح، والملاحظات، والحفظ بكل الصيغ', (t) async {
    final s = await open(t, look);
    await press(t, 'ped_search');
    await t.enterText(k('find_field'), 'المحور');
    await t.testTextInput.receiveAction(TextInputAction.search);
    await t.pumpAndSettle();
    await press(t, 'find_next');
    expect((s.cur, s.editing), (1, true));
    expect(s.ed.text.substring(s.range.$1, s.range.$2), 'المحور');
    await t.enterText(k('repl_field'), 'البند');
    await press(t, 'repl_one');
    await press(t, 'repl_all');
    expect(slidesOutline(saved(s)), allOf(contains('البند الأول'), contains('البند الثاني'), isNot(contains('المحور الثاني'))));
    await press(t, 'ped_search');
    await tab(t, 'عرض');
    await press(t, 'ped_notes_on');
    await t.enterText(k('ped_notes'), 'ملاحظة جديدة');
    s.go(2);
    await t.pumpAndSettle();
    expect(saved(s).notesText(1), 'ملاحظة جديدة');
    await key(t, LogicalKeyboardKey.keyZ, ctrl: true).catchError((_) {});
    await t.runAsync(() async {
      for (final e in ['pptx', 'ppsx', 'potx', 'txt', 'png']) {
        final f = await s.exportAs(e, 'عرض');
        expect(f, hasLength(e == 'png' ? 6 : 1), reason: e);
        for (final (i, (_, b)) in f.indexed) {
          File('${shots.path}/pe_saveas_$i.$e').writeAsBytesSync(b);
          expect(b.length, greaterThan(200), reason: e);
        }
      }
    });
    expect(elems(saved(s).pres, 'sldId').length, 6);
  });

  testWidgets('عرض الشرائح: التنقل والحركات والقلم والشاشة السوداء والمخفية وطريقة المقدّم', (t) async {
    final s = await open(t, look);
    final root = s.pkg.xml(s.pkg.slides[1].path)!.rootElement;
    s.op(() => setAnims(root, [SlideAnim(s.slideAt(1).shapes.first.id, 'fly'), SlideAnim(s.slideAt(1).shapes.last.id, 'zoom')]), deck: true);
    s.op(() => setTransition(s.pkg.xml(s.pkg.slides[1].path)!.rootElement, 'circle'), deck: true);
    await t.pumpAndSettle();
    await tab(t, 'عرض الشرائح');
    await press(t, 'ped_show_start');
    final w = t.state<SlideShowScreenState>(find.byType(SlideShowScreen));
    await t.runAsync(s.images.settle);
    await t.pumpAndSettle();
    await shot(t, 'show_0');
    await key(t, LogicalKeyboardKey.space);
    expect((w.slideIndex, w.step, w.groups.length), (1, 0, 2));
    await shot(t, 'show_1a');
    await key(t, LogicalKeyboardKey.space);
    await key(t, LogicalKeyboardKey.space);
    expect(w.step, 2);
    await shot(t, 'show_1b');
    await key(t, LogicalKeyboardKey.pageDown);
    expect(w.slideIndex, 2);
    await key(t, LogicalKeyboardKey.pageUp);
    expect((w.slideIndex, w.step), (1, 2), reason: 'الرجوع يعرض الشريحة كاملة');
    await key(t, LogicalKeyboardKey.keyB);
    expect(w.black, isTrue);
    await key(t, LogicalKeyboardKey.keyB);
    await press(t, 'show_pen');
    await drag(t, const Offset(500, 400), const Offset(200, 60));
    await shot(t, 'show_pen');
    expect(w.slideIndex, 1, reason: 'القلم لا ينقل الشريحة');
    await press(t, 'show_pen');
    await key(t, LogicalKeyboardKey.end);
    expect(w.slideIndex, 4, reason: 'الشريحة المخفية لا تُعرض');
    await key(t, LogicalKeyboardKey.space);
    expect(w.ended, isTrue);
    await key(t, LogicalKeyboardKey.space);
    await t.pump(const Duration(seconds: 4));
    expect(find.byType(SlideShowScreen), findsNothing);
    expect(s.cur, 4);
    s.go(1);
    await t.pumpAndSettle();
    s.play(presenter: true);
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    expect(find.textContaining('ابدأ بالمحور الأول'), findsOneWidget);
    await shot(t, 'presenter');
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pump(const Duration(seconds: 4));
    await t.pumpAndSettle();
  });

  testWidgets('الهاتف: لمسة تحدد ولمستان للكتابة، وضغطة مطوّلة، وقرصة تكبير، وسحب للشريحة التالية', (t) async {
    final s = await open(t, look, size: const Size(400, 860), platform: TargetPlatform.android);
    s.go(1);
    await t.pumpAndSettle();
    final x = s.shapes.first;
    await t.tapAt(at(s, x, 0.8));
    await t.pumpAndSettle();
    expect((s.sel.length, s.editing), (1, false));
    await later(t);
    await t.tapAt(at(s, x, 0.8));
    await t.pumpAndSettle();
    expect(s.editing, isTrue);
    expect(t.testTextInput.isVisible, isTrue);
    await type(t, s, 'x');
    await later(t);
    await t.longPressAt(at(s, x, 0.95));
    await t.pumpAndSettle();
    expect(find.text('تحديد الكل'), findsOneWidget);
    await t.tap(find.text('تحديد الكل'));
    await t.pumpAndSettle();
    expect(s.range, (0, s.ed.text.length));
    await shot(t, 'phone_text');
    await key(t, LogicalKeyboardKey.escape);
    final c = t.getCenter(k('slide_stage'));
    final a = await t.startGesture(c - const Offset(40, 0), pointer: 11), b = await t.startGesture(c + const Offset(40, 0), pointer: 12);
    await a.moveTo(c - const Offset(120, 0));
    await b.moveTo(c + const Offset(120, 0));
    await t.pump();
    await a.up();
    await b.up();
    await t.pumpAndSettle();
    expect(s.zoom, greaterThan(1.8));
    await press(t, 'pst_zoom_fit');
    expect(s.zoom, 1);
    await click(t, s.stage.globalOf(const Offset(3, 3)));
    await later(t);
    await drag(t, t.getCenter(k('slide_stage')) + const Offset(-60, 170), const Offset(120, 0), kind: PointerDeviceKind.touch);
    expect(s.cur, 2);
    expect(t.takeException(), isNull);
  });

  testWidgets('السرعة: عرض من 150 شريحة يفتح ويُكتب فيه ويُحفظ بسرعة', (t) async {
    final big = PptxPkg(look);
    for (var i = 0; i < 144; i++) {
      big.duplicate(i % 6 * (i ~/ 6 + 2)); // 25 نسخة من كل شريحة
    }
    final bytes = big.save(), sw = Stopwatch()..start();
    final s = await open(t, bytes);
    final opened = sw.elapsedMilliseconds;
    expect(s.count, 150);
    s.go(25);
    await t.pumpAndSettle();
    s.startEdit(s.shapes.firstWhere((x) => x.ph == 'body'));
    await t.pumpAndSettle();
    sw.reset();
    for (var i = 0; i < 40; i++) {
      await type(t, s, 'ا');
    }
    final typed = sw.elapsedMilliseconds;
    sw.reset();
    for (var i = 0; i < 20; i++) {
      s.go(i * 7);
      await t.pumpAndSettle();
    }
    final moved = sw.elapsedMilliseconds;
    sw.reset();
    final b = s.finalBytes();
    debugPrint('150 شريحة (${bytes.length ~/ 1024} KB): فتح $opened، 40 حرفاً $typed، 20 تنقلاً $moved، حفظ ${sw.elapsedMilliseconds} مللي ثانية (${b.length ~/ 1024} KB)');
    expect(opened, lessThan(6000));
    expect(typed, lessThan(6000));
    expect(moved, lessThan(6000));
  });
}
