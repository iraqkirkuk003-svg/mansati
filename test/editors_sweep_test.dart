import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/convert/fonts.dart' show loadDrawFonts;
import 'package:nexa/features/common/ribbon.dart';
import 'package:nexa/features/excel_editor/excel_editor_screen.dart';
import 'package:nexa/features/pptx_editor/pptx_editor_screen.dart';
import 'package:nexa/features/word_editor/word_editor_screen.dart';
import 'package:nexa/glass.dart';
import 'package:nexa/theme.dart';

import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'helpers/crawl.dart' show NoPicker;
import 'helpers/fake_paths.dart';
import 'ooxml_check.dart';
import 'screens_test.dart' show loadFonts;

/// كنس شامل: كل زر وكل خيار في كل قائمة وكل نافذة في محررات وورد وإكسل وبوربوينت يُضغط على ملف حقيقي مفتوح من جديد،
/// مرة «إلغاء» ومرة «موافق»، وبعد كل ضغطة: لا استثناء، والملف الناتج سليم بالفحص الصارم (ooxmlProblems).
/// نتائج الأوامر نفسها مفحوصة أمراً أمراً في word_ribbon_test وexcel_ribbon_test وpptx_editor_test.
void main() => editorsSweep();

/// [deep]: ومع كل نافذة، كل عنصر فيها وحده بكل قيمة (test_deep/، طويل، لا يعمل مع الفحص العادي).
/// [part] من [parts]: التبويبات موزعة على عدة تشغيلات.
void editorsSweep({String? only, bool deep = false, int part = 0, int parts = 1}) {
  final shotKey = GlobalKey(), shots = Directory('build/test_out/responsive')..createSync(recursive: true);
  setUpAll(() async {
    final tmp = Directory.systemTemp.createTempSync('sweep');
    PathProviderPlatform.instance = FakePaths(tmp.path);
    FilePickerPlatform.instance = NoPicker();
    await loadFonts();
    await loadDrawFonts();
  });
  // يفتح شاشة أخرى أو نافذة نظام: مفحوصة وحدها
  const skip = {'new', 'open', 'close', 'print', 'print2', 'share', 'save', 'save2', 'pdf', 'ins_file', 'ink', 'draw', 'proof', 'merge_mail', 'show_start', 'show_cur', 'show_presenter', 'trans_play', 'anim_play', 'pages', 'fields_fill', 'preview'};

  Future<void> sweep(WidgetTester t, String app, Widget Function() screen, Uint8List Function(State s) bytes, List<String> tabs, {Map<String, Future<void> Function(State s)> prepare = const {}, required State Function() state}) async {
    t.view
      ..physicalSize = const Size(2600, 1300)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    var clip = 'نص منسوخ';
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
      if (c.method == 'Clipboard.setData') clip = (c.arguments as Map)['text'] as String;
      if (c.method == 'Clipboard.getData') return {'text': clip};
      return null;
    });
    final theme = applyGlass(buildTheme(Brightness.dark, gold: true).copyWith(platform: TargetPlatform.windows), 0.55, glassColors(dark: true, gold: true));
    Future<State> open(String tab) async {
      await t.pumpWidget(RepaintBoundary(key: shotKey, child: MaterialApp(key: UniqueKey(), debugShowCheckedModeBanner: false, theme: theme, builder: (_, c) => Directionality(textDirection: TextDirection.rtl, child: GlassBackdrop(child: c!)), home: screen())));
      await t.pumpAndSettle();
      final s = state();
      await prepare[tab]?.call(s);
      await t.pumpAndSettle();
      final f = find.descendant(of: find.byType(TabBar), matching: find.text(tab));
      expect(f, findsOneWidget, reason: '$app: تبويب $tab');
      await t.ensureVisible(f);
      await t.tap(f);
      await t.pumpAndSettle();
      return s;
    }

    final bad = <String>[];
    var presses = 0, changes = 0, now = '';
    final pressed = <String>{};
    // شيء يدور بلا نهاية (مؤشر انتظار مثلاً): ننتظر عمله الحقيقي، وإن لم ينتهِ فهو خطأ باسم أمره
    Future<void> calm() async {
      for (var i = 0; i < 30; i++) {
        for (var k = 0; k < 40; k++) {
          await t.pump(const Duration(milliseconds: 100));
          if (!t.binding.hasScheduledFrame) return;
        }
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 400)));
      }
      bad.add('$app/$now: لا يهدأ');
    }

    bool dialog() => find.byType(AlertDialog).evaluate().isNotEmpty || find.byType(SimpleDialog).evaluate().isNotEmpty || find.byType(BottomSheet).evaluate().isNotEmpty;
    Future<void> show(Finder f) async {
      final at = t.element(f), bar = Scrollable.maybeOf(at);
      if (bar != null) await bar.position.ensureVisible(at.renderObject!, alignment: 0.5);
      await calm();
    }

    Future<void> check(State s, String what) async {
      final x = t.takeException();
      if (x != null) bad.add('$app/$what: ${'$x'.split('\n').take(3).join(' ')}');
      try {
        final p = ooxmlProblems(bytes(s));
        if (p.isNotEmpty) bad.add('$app/$what: ${p.take(3).join(' | ')}');
      } catch (e) {
        bad.add('$app/$what: تعذّر بناء الملف: ${'$e'.split('\n').first}');
      }
    }

    /// كل ما يُغيَّر داخل النافذة العليا: مفاتيح، خيارات، قوائم، ألوان، خانات (مرة لكل قيمة مختبرة).
    List<(Widget, String?)> controls() {
      final top = find.byWidgetPredicate((w) => w is AlertDialog || w is SimpleDialog || w is BottomSheet).last;
      final out = <(Widget, String?)>[], inside = <Element>{};
      bool named(Widget w) => w.key is ValueKey<String>;
      for (final e in find.descendant(of: top, matching: find.byWidgetPredicate((w) => true)).evaluate()) {
        final w = e.widget;
        if (w is TextField) {
          if (w.readOnly || w.enabled == false) continue;
          out.addAll([for (final v in const ['', '0', '-7', '99999', 'نص & <ب>']) (w, v)]);
          continue;
        }
        final hit = w is SwitchListTile && w.onChanged != null || w is CheckboxListTile && w.onChanged != null || w is Switch && w.onChanged != null || w is Checkbox && w.onChanged != null || //
            w is ChoiceChip || w is FilterChip || w is ActionChip || w is DropdownButton || w is SimpleDialogOption || w is IconButton && w.onPressed != null || w is RadioListTile || w is ListTile && w.onTap != null || //
            w is OutlinedButton && w.onPressed != null || w is FilledButton && w.onPressed != null || w is TextButton && w.onPressed != null || w is InkWell && w.onTap != null && named(w) || w is GestureDetector && w.onTap != null && named(w);
        if (!hit) continue;
        // ما يحوي غيره مما يُضغط يُحسب مرة
        var nested = false;
        e.visitAncestorElements((a) {
          nested = inside.contains(a);
          return !nested && a.widget is! AlertDialog && a.widget is! SimpleDialog && a.widget is! BottomSheet;
        });
        if (nested) continue;
        inside.add(e);
        out.add((w, null));
      }
      return out;
    }

    /// يغيّر عنصراً واحداً (رقمه [k]) في النافذة المفتوحة.
    Future<void> change(int k, String what) async {
      final (w, v) = controls()[k];
      final f = find.byWidget(w);
      if (w.key case ValueKey(:final value)) pressed.add('$value');
      await t.ensureVisible(f.first);
      await calm();
      if (w is TextField) {
        final num = w.keyboardType != TextInputType.text && w.keyboardType != TextInputType.multiline;
        if (num && v!.startsWith('نص')) return;
        await t.enterText(f.first, v!);
        await calm();
        return;
      }
      await t.tap(f.first, warnIfMissed: false);
      await calm();
      if (w is DropdownButton) {
        final all = find.byWidgetPredicate((x) => x is DropdownMenuItem).hitTestable();
        if (all.evaluate().isNotEmpty) await t.tap(all.last, warnIfMissed: false);
        await calm();
      }
    }

    /// يغلق كل ما انفتح. [ok] يوافق أولاً.
    Future<void> settle(bool ok, String what) async {
      for (var i = 0; i < 6 && dialog(); i++) {
        final top = find.byWidgetPredicate((w) => w is AlertDialog || w is SimpleDialog || w is BottomSheet).last;
        Finder? go;
        if (ok && i < 3) {
          final f = find.descendant(of: top, matching: find.byType(FilledButton));
          if (f.evaluate().isNotEmpty && t.widget<FilledButton>(f.last).onPressed != null) go = f.last;
          final o = find.descendant(of: top, matching: find.byType(SimpleDialogOption));
          if (go == null && o.evaluate().isNotEmpty) go = o.first;
          final c = find.descendant(of: top, matching: find.byWidgetPredicate((w) => w is InkWell && w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('color_')));
          if (go == null && c.evaluate().isNotEmpty) go = c.at(c.evaluate().length ~/ 2);
        }
        if (go == null) {
          final named = find.descendant(of: top, matching: find.byWidgetPredicate((w) => w is Text && const {'إلغاء', 'إغلاق', 'تم', 'حسناً'}.contains(w.data)));
          final c = named.evaluate().isNotEmpty ? named : find.descendant(of: top, matching: find.byWidgetPredicate((w) => w is TextButton));
          if (c.evaluate().isNotEmpty) go = c.first;
        }
        if (go != null) {
          await t.ensureVisible(go);
          await calm();
          await t.tap(go, warnIfMissed: false);
        } else {
          t.state<NavigatorState>(find.byType(Navigator).first).maybePop().ignore();
        }
        await calm();
      }
      if (dialog()) {
        bad.add('$app/$what: نافذة لا تُغلق');
        t.state<NavigatorState>(find.byType(Navigator).first).popUntil((r) => r.isFirst);
        await calm();
      }
    }

    for (final (n, tab) in tabs.indexed) {
      if (n % parts != part) continue;
      await open(tab);
      final items = find.byWidgetPredicate((w) => (w is RibbonIcon || w is RibbonAction || w is RibbonMenu) && w.key is ValueKey<String>);
      final counts = [for (final e in items.evaluate()) (((e.widget.key!) as ValueKey<String>).value, switch (e.widget) { final RibbonMenu<dynamic> m => m.items.length, _ => 0 })];
      final keys = [for (final c in counts) c.$1];
      expect(keys, isNotEmpty, reason: '$app: $tab');
      expect(keys.toSet().length, keys.length, reason: '$app/$tab: مفاتيح مكررة');
      for (final (key, n) in counts) {
        if (skip.contains(key.substring(key.indexOf('_') + 1))) continue;
        pressed.add(key);
        final what = now = '$tab/$key';
        if (n == 0) {
          for (final ok in [false, true]) {
            final s = await open(tab);
            await show(find.byKey(Key(key)));
            await t.tap(find.byKey(Key(key)), warnIfMissed: false);
            await calm();
            presses++;
            final had = dialog();
            await settle(ok, what);
            await check(s, '$what${ok ? ' (موافق)' : ''}');
            if (!had) break;
            if (!ok || !deep) continue;
            // كل عنصر في النافذة وحده ثم موافق: الملف سليم مهما كانت القيمة
            await open(tab);
            await show(find.byKey(Key(key)));
            await t.tap(find.byKey(Key(key)), warnIfMissed: false);
            await calm();
            final many = dialog() ? controls().length : 0, step = many <= 60 ? 1 : (many / 60).ceil();
            for (var k = 0; k < many; k += step) {
              final s = await open(tab);
              await show(find.byKey(Key(key)));
              await t.tap(find.byKey(Key(key)), warnIfMissed: false);
              await calm();
              if (k >= controls().length) break;
              final (w, v) = controls()[k];
              final name = now = '$what › ${w.key ?? w.runtimeType} $k${v == null ? '' : ' = «$v»'}';
              await change(k, name);
              // المحررات المغلقة تُجمع من الذاكرة بين التجارب (test_deep/memory_test يثبت أن لا شيء يمسكها)
              if (changes % 8 == 7) {
                await t.runAsync(() async {
                  for (var k = 0; k < 5; k++) {
                    expect([for (var i = 0; i < 40; i++) List<int>.filled(1 << 17, i)].length, 40);
                    await Future<void>.delayed(const Duration(milliseconds: 12));
                  }
                });
              }
              if (++changes % 50 == 0) debugPrint('$app: $changes تغييراً، الذاكرة ${ProcessInfo.currentRss >> 20} ميغا، $name');
              await settle(true, name);
              await check(s, name);
              await t.pump(const Duration(seconds: 5));
            }
          }
        } else {
          // القوائم الطويلة: أولها ووسطها وآخرها، والقصيرة كلها
          for (final i in n <= 9 ? [for (var i = 0; i < n; i++) i] : [0, n ~/ 2, n - 1]) {
            final s = await open(tab);
            await show(find.byKey(Key(key)));
            await t.tap(find.byKey(Key(key)));
            await calm();
            final all = find.byWidgetPredicate((w) => w is PopupMenuItem);
            if (all.evaluate().length != n) {
              bad.add('$app/$what: القائمة لم تفتح (${all.evaluate().length} من $n)');
              break;
            }
            await t.ensureVisible(all.at(i));
            await calm();
            await t.tap(all.at(i));
            await calm();
            presses++;
            await settle(true, what);
            await check(s, '$what[$i]');
          }
        }
        // المؤقتات (رسائل، إغلاق حقول النوافذ) تنتهي قبل التالي
        await t.pump(const Duration(seconds: 5));
      }
    }
    debugPrint('$app: $presses ضغطة، $changes تغييراً في النوافذ، ${bad.length} مشكلة');
    File('${shots.path}/keys_محرر_${app}_$part.txt').writeAsStringSync(pressed.join('\n'));
    if (bad.isNotEmpty) {
      await t.runAsync(() async {
        final im = await (shotKey.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
        File('${shots.path}/sweep_$app.png').writeAsBytesSync((await im.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
      });
    }
    expect(bad, isEmpty, reason: bad.join('\n'));
  }

  final deck = File('test/fixtures/slides_look.pptx').readAsBytesSync();
  if (only == null || only == 'بوربوينت') testWidgets('بوربوينت', (t) async {
    PptxEditorScreenState st() => t.state(find.byType(PptxEditorScreen));
    Future<void> on(PptxEditorScreenState s, int slide, bool Function(dynamic x) f, {bool edit = false}) async {
      s.go(slide);
      final x = s.shapes.firstWhere(f);
      edit ? s.startEdit(x) : s.select([x.el]);
      if (edit) s.selectText(0, 5);
    }

    await sweep(
      t,
      'بوربوينت',
      () => PptxEditorScreen(bytes: deck, name: 'عرض.pptx'),
      (s) => (s as PptxEditorScreenState).finalBytes(),
      ['ملف', 'الصفحة الرئيسية', 'إدراج', 'تصميم', 'انتقالات', 'حركات', 'عرض الشرائح', 'مراجعة', 'عرض', 'الشكل', 'الصورة', 'الجدول', 'الرسم البياني', 'المجموعة', 'الخط', 'الشريحة'],
      state: st,
      prepare: {
        'الصفحة الرئيسية': (s) => on(s as PptxEditorScreenState, 1, (x) => x.ph == 'body', edit: true),
        'إدراج': (s) => on(s as PptxEditorScreenState, 2, (x) => x.geom == 'rect' && x.ph == null),
        'حركات': (s) => on(s as PptxEditorScreenState, 2, (x) => x.geom == 'ellipse'),
        'الشكل': (s) => on(s as PptxEditorScreenState, 2, (x) => x.geom == 'ellipse'),
        'الصورة': (s) => on(s as PptxEditorScreenState, 3, (x) => x.image != null),
        'الجدول': (s) async {
          final e = s as PptxEditorScreenState;
          await on(e, 3, (x) => x.table != null);
          e.selectCells((1, 1), (2, 2));
        },
        'الرسم البياني': (s) => on(s as PptxEditorScreenState, 4, (x) => x.chart != null),
        'المجموعة': (s) => on(s as PptxEditorScreenState, 5, (x) => x.children.isNotEmpty as bool),
        'الخط': (s) => on(s as PptxEditorScreenState, 2, (x) => '${x.kind}' == 'PKind.line'),
      },
    );
  }, timeout: const Timeout(Duration(minutes: 40)));

  final doc = File('test/fixtures/word_look.docx').readAsBytesSync();
  if (only == null || only == 'وورد') testWidgets('وورد', (t) async {
    WordEditorScreenState st() => t.state(find.byType(WordEditorScreen));
    Future<void> press(Finder f) async {
      await t.ensureVisible(f);
      await t.pumpAndSettle();
      await t.tap(f, warnIfMissed: false);
      await t.pumpAndSettle();
    }

    Future<void> text(State s) async {
      final e = s as WordEditorScreenState, f = find.byWidgetPredicate((w) => w is TextField && w.controller != null && w.controller!.text.length > 12).first;
      await press(f);
      final c = t.widget<TextField>(f).controller!;
      c.selection = const TextSelection(baseOffset: 2, extentOffset: 9);
      expect(e.current, isNotNull);
    }

    Future<void> block(State s, String type) async {
      final e = s as WordEditorScreenState, i = e.blocks.indexWhere((b) => '${b.runtimeType}' == type);
      expect(i, greaterThanOrEqualTo(0), reason: type);
      e.jumpTo(i);
      await t.pumpAndSettle();
    }

    await sweep(
      t,
      'وورد',
      () => WordEditorScreen(bytes: doc, name: 'مستند.docx'),
      (s) => (s as WordEditorScreenState).finalBytes(),
      ['ملف', 'الصفحة الرئيسية', 'إدراج', 'تصميم', 'تخطيط', 'مراجع', 'مراسلات', 'مراجعة', 'عرض', 'الفقرة', 'الجدول', 'الصورة'],
      state: st,
      prepare: {
        for (final n in ['الصفحة الرئيسية', 'إدراج', 'تخطيط', 'مراجع', 'مراسلات', 'مراجعة', 'الفقرة']) n: text,
        'الجدول': (s) => block(s, 'ETable'),
        'الصورة': (s) => block(s, 'EImage'),
      },
    );
  }, timeout: const Timeout(Duration(minutes: 40)));

  final book = File('test/fixtures/sheet_look.xlsx').readAsBytesSync();
  if (only == null || only == 'إكسل') testWidgets('إكسل', (t) async {
    ExcelEditorScreenState st() => t.state(find.byType(ExcelEditorScreen));
    Future<void> cells(State s) async {
      final e = s as ExcelEditorScreenState;
      e
        ..select(1, 1)
        ..select(3, 2, extend: true);
    }

    const tabs = ['ملف', 'الصفحة الرئيسية', 'إدراج', 'تخطيط الصفحة', 'صيغ', 'بيانات', 'مراجعة', 'عرض'];
    await sweep(t, 'إكسل', () => ExcelEditorScreen(bytes: book, name: 'كشف.xlsx'), (s) => (s as ExcelEditorScreenState).currentBytes, tabs, state: st, prepare: {for (final n in tabs) n: cells});
  }, timeout: const Timeout(Duration(minutes: 40)));
}
