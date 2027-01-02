import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nexa/app_state.dart';
import 'package:nexa/core/file_kind.dart';
import 'package:nexa/core/app_trash.dart';
import 'package:nexa/core/file_store.dart';
import 'package:nexa/core/history/op_log.dart';
import 'package:nexa/features/excel_editor/excel_editor_screen.dart';
import 'package:nexa/features/pdf_edit/pdf_edit_screen.dart';
import 'package:nexa/features/pptx_editor/pptx_editor_screen.dart';
import 'package:nexa/features/print/print_options_screen.dart';
import 'package:nexa/features/word_editor/word_editor_screen.dart';
import 'package:nexa/main.dart';
import 'package:nexa/screens/home_screen.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:pdfrx/pdfrx.dart' show pdfrxInitialize, PdfDocument;
import 'package:shared_preferences/shared_preferences.dart';

import '../ooxml_check.dart';
import '../screens_test.dart' show loadFonts;
import 'contrast.dart';
import 'fake_paths.dart';

/// زاحف يضغط كل زر وخيار وقائمة في صفحة وكل ما يُفتح منها، بملفات حقيقية، كما يفعل مستخدم لا يترك شيئاً:
/// يسجّل كل استثناء، وتجاوز في الرسم، وانتظار لا ينتهي، ورسالة خطأ برمجية ظاهرة للمستخدم، وكل ملف ناتج غير سليم.
class Crawler {
  Crawler(this.t, this.tag);
  final WidgetTester t;
  final String tag;
  static late Directory tmp;
  static late FileStore store;
  static final _shotKey = GlobalKey();
  static final _shots = Directory('build/test_out/responsive')..createSync(recursive: true);

  final bad = <String>{}, said = <String>{}, made = <String>[];
  final _done = <String>{}, _routes = <String>{}, _seenFiles = <String>{};
  final _keys = <String>{};

  /// أسماء الملفات المطلوبة في كل نافذة اختيار بالترتيب (الأخير يتكرر)، أو أول ملفين.
  List<String>? pickOrder;
  var _picks = 0;
  final _clock = Stopwatch()..start(), _slow = Stopwatch()..start();
  /// ما قيس وضوحه: كل شكل للشاشة مرة (العنوان وكتاباتها).
  final _measured = <String>{};
  var presses = 0, _last = '', _page = '';

  static const _names = {
    'word_look.docx': 'تقرير الشهر.docx', 'matrix_source.docx': 'كتاب رسمي.docx', 'sheet_look.xlsx': 'كشف الرواتب.xlsx', 'matrix_source.xlsx': 'جدول.xlsx', //
    'slides_look.pptx': 'عرض الخطة.pptx', 'sample.pptx': 'عرض ثانٍ.pptx', 'matrix_source.pdf': 'مستند.pdf', 'libreoffice_letter.pdf': 'خطاب.pdf', //
    'matrix_source.csv': 'بيانات.csv', 'matrix_source.txt': 'ملاحظة.txt', 'photos/cat.jpg': 'قطة.jpg', 'photos/coffee.jpg': 'قهوة.jpg', 'photos/rocket مضيئة.png': 'صاروخ.png',
  };

  /// يُستدعى مرة لكل ملف اختبار.
  static void setUp({Map<String, String>? files}) {
    setUpAll(() async {
      final m = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
      tmp = Directory.systemTemp.createTempSync('nexa_crawl');
      PathProviderPlatform.instance = FakePaths(tmp.path);
      for (final c in ['plugins.flutter.io/path_provider', 'plugins.flutter.io/path_provider_windows']) {
        m.setMockMethodCallHandler(MethodChannel(c), (_) async => tmp.path);
      }
      // ما يفتح شيئاً خارج البرنامج (متصفح، مشاركة، طابعة، كاميرا): يعود بلا نتيجة كأن المستخدم ألغى
      for (final c in ['plugins.flutter.io/url_launcher', 'plugins.flutter.io/share', 'dev.fluttercommunity.plus/share', 'plugins.flutter.io/image_picker', 'miguelruivo.flutter.plugins.filepicker', 'nexa/storage', 'nexa/ocr', 'nexa/work', 'flutter_tts']) {
        m.setMockMethodCallHandler(MethodChannel(c), (_) async => null);
      }
      m.setMockMethodCallHandler(const MethodChannel('net.nfet.printing'), (c) async => c.method == 'printingInfo' ? {'canPrint': true, 'canShare': true, 'canRaster': false, 'canListPrinters': false, 'directPrint': false, 'dynamicLayout': true} : null);
      FilePickerPlatform.instance = NoPicker();
      await loadFonts();
      await pdfrxInitialize();
      store = await FileStore.instance();
      for (final e in (files ?? _names).entries) {
        await store.add(e.value, File('test/fixtures/${e.key}').readAsBytesSync());
      }
    });
    tearDownAll(() {
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    });
  }

  Future<void> _pump([int ms = 100]) => t.pump(Duration(milliseconds: ms));
  Future<void> _real(int ms) => t.runAsync(() => Future<void>.delayed(Duration(milliseconds: ms)));

  /// ما يُكتب الآن يكتمل. يُنادى أيضاً بعد إغلاق الشاشة: حفظ بدأ عند إغلاقها ولم يكتمل يبقى معلّقاً في زمن الاختبار
  /// المنتهي، فيُسقط كل ما بعده.
  Future<void> drain() async {
    final wait = Stopwatch()..start();
    while (wait.elapsed.inSeconds < 90 && (store.saving || OpLog.saving || AppTrash.busy)) {
      await _real(20);
      await _pump(20);
    }
  }

  /// ينتظر العمل الحقيقي حتى يهدأ. فوق [seconds] ثانية = عمل لا ينتهي.
  Future<void> calm({int seconds = 40}) async {
    final sw = Stopwatch()..start();
    var quiet = 0;
    while (quiet < 3) {
      await _real(20);
      await _pump(80);
      // «بانتظار الماسح الضوئي» انتظار مقصود لا نهاية له
      final busy = find.byWidgetPredicate((w) => w is ProgressIndicator && w.value == null).hitTestable().evaluate().isNotEmpty && find.byKey(const Key('scanner_waiting')).evaluate().isEmpty;
      quiet = busy || t.binding.hasScheduledFrame && sw.elapsedMilliseconds < 2500 ? 0 : quiet + 1;
      if (sw.elapsed.inSeconds > seconds) {
        bad.add('$_last: لا ينتهي (${sw.elapsed.inSeconds} ثانية)');
        debugPrint('!! $_page: لا ينتهي بعد: $_last');
        return;
      }
    }
  }

  static String _text(Element e) {
    final out = <String>[];
    void walk(Element x) {
      final w = x.widget;
      if (w is Text) out.add(w.data ?? w.textSpan?.toPlainText() ?? '');
      if (w is Icon && w.icon != null && out.isEmpty) out.add('i${w.icon!.codePoint.toRadixString(16)}');
      if (out.join().length < 60) x.visitChildren(walk);
    }

    walk(e);
    return out.join(' ');
  }

  /// عنوان النافذة أو الصفحة العليا.
  String _where() {
    for (final type in [AlertDialog, SimpleDialog, BottomSheet]) {
      final f = find.byType(type).hitTestable();
      if (f.evaluate().isNotEmpty) {
        final w = f.evaluate().last.widget;
        final title = w is AlertDialog ? w.title : (w is SimpleDialog ? w.title : null);
        return title is Text ? 'نافذة ${title.data}' : 'نافذة ${_text(f.evaluate().last).split(' ').take(4).join(' ')}';
      }
    }
    final bar = find.byType(AppBar).hitTestable();
    if (bar.evaluate().isEmpty) return 'صفحة';
    final title = (bar.evaluate().last.widget as AppBar).title;
    return title is Text ? title.data ?? '' : _text(bar.evaluate().last).split(' ').take(4).join(' ');
  }

  /// قائمة منسدلة أو نافذة مفتوحة فوق الصفحة.
  bool get _overlay => find.byWidgetPredicate((w) => w is PopupMenuItem || w is DropdownMenuItem || w is AlertDialog || w is SimpleDialog || w is BottomSheet).hitTestable().evaluate().isNotEmpty;

  static bool _tappable(Widget w) => switch (w) {
        ButtonStyleButton(:final onPressed) => onPressed != null,
        IconButton(:final onPressed) => onPressed != null,
        FloatingActionButton(:final onPressed) => onPressed != null,
        InkWell(:final onTap) => onTap != null,
        InkResponse(:final onTap) => onTap != null,
        ListTile(:final onTap, :final enabled) => onTap != null && enabled,
        SwitchListTile(:final onChanged) => onChanged != null,
        CheckboxListTile(:final onChanged) => onChanged != null,
        Switch(:final onChanged) => onChanged != null,
        Checkbox(:final onChanged) => onChanged != null,
        ChoiceChip(:final onSelected) => onSelected != null,
        FilterChip(:final onSelected) => onSelected != null,
        ActionChip(:final onPressed) => onPressed != null,
        PopupMenuItem(:final enabled) => enabled,
        // نوع الدالة عام (T?)، فلا تُقرأ إلا ديناميكياً
        DropdownButton() => (w as dynamic).onChanged != null,
        GestureDetector(:final onTap, :final key) => onTap != null && key != null,
        Slider(:final onChanged) => onChanged != null,
        _ => false,
      };

  /// كل ما يمكن ضغطه الآن: (التوقيع، العنصر، الأولوية: الخيارات ثم الأوامر ثم الحذف والإغلاق).
  List<(String, Element, int)> _items(String where) {
    final out = <(String, Element, int)>[], rects = <Rect>[];
    for (final e in find.byWidgetPredicate(_tappable).hitTestable().evaluate()) {
      final box = e.renderObject;
      if (box is! RenderBox || !box.hasSize) continue;
      final r = box.localToGlobal(Offset.zero) & box.size;
      // الزر يحوي InkWell داخله: مرة واحدة
      if (rects.any((x) => (x.center - r.center).distance < 3 && x.size.width >= r.size.width - 30)) continue;
      rects.add(r);
      final w = e.widget, text = _text(e).trim(), tip = w is IconButton ? w.tooltip ?? '' : '';
      final key = w.key is ValueKey ? '${(w.key! as ValueKey).value}' : '';
      final name = '$key ${tip.isEmpty ? text : tip}'.trim();
      if (name.isEmpty && w is! Slider) continue;
      if (RegExp('من الجهاز|من ملفات الجهاز|الكاميرا|المعرض|مجلد من الجهاز|فتح الموقع').hasMatch(name)) continue;
      final close = w is BackButton || RegExp(r'^(رجوع|إلغاء|إغلاق|تم|لا|Back|Close|i5834e|ie5cd)$').hasMatch(tip.isEmpty ? text : tip);
      final risky = RegExp('حذف|مسح|إزالة|تفريغ|إعادة ضبط|خروج|استعادة|أفرغ').hasMatch(name);
      final run = w is FilledButton || w is FloatingActionButton || w is ElevatedButton;
      out.add(('$where › $name', e, close ? 9 : (risky ? 6 : (run ? 4 : 1))));
    }
    out.sort((a, b) => a.$3.compareTo(b.$3));
    return out;
  }

  static final _raw = RegExp(r"Exception|Null check|RangeError|Bad state|NoSuchMethod|Instance of|type '|LateInit|Invalid argument|StateError|FormatException|\bnull\b|undefined|NaN\b|Infinity");
  void _look() {
    final x = t.takeException();
    if (x != null) {
      final s = '$x';
      if (!s.contains('MissingPluginException')) bad.add('$_last: ${s.split('\n').where((l) => l.trim().isNotEmpty).take(4).join(' ')}');
    }
    for (final e in find.byType(Text).hitTestable().evaluate()) {
      final w = e.widget as Text, s = w.data ?? w.textSpan?.toPlainText() ?? '';
      if (_raw.hasMatch(s) && !s.contains('MissingPlugin')) bad.add('$_last: نص برمجي ظاهر: «${s.split('\n').first}»');
    }
    // اسم خانة أو زر مقطوع بنقاط: المستخدم لا يعرف ما المطلوب
    for (final e in find.byType(RichText).hitTestable().evaluate()) {
      final p = e.renderObject;
      if (p is! RenderParagraph || !p.hasSize || !p.didExceedMaxLines) continue;
      Widget? holder;
      e.visitAncestorElements((a) {
        final w = a.widget;
        if (w is InputDecorator || w is ButtonStyleButton || w is AlertDialog) holder = w;
        return holder == null;
      });
      if (holder is InputDecorator || holder is ButtonStyleButton) bad.add('$_page: نص مقطوع: «${p.text.toPlainText()}»');
    }
    for (final e in find.byType(AlertDialog).hitTestable().evaluate()) {
      final title = (e.widget as AlertDialog).title;
      if (title is Text && RegExp('خطأ|تعذّر|لم يكتمل').hasMatch(title.data ?? '')) said.add('$_last ⇒ نافذة خطأ: ${[for (final x in find.descendant(of: find.byWidget(e.widget), matching: find.byType(Text)).evaluate()) (x.widget as Text).data ?? ''].join(' | ')}');
    }
    for (final e in find.byType(SnackBar).evaluate()) {
      said.add('$_last ⇐ ${_text(e)}');
    }
  }

  /// كل ملف جديد في المخزن: سليم فعلاً حسب نوعه.
  Future<void> _checkFiles() async {
    for (final f in [...store.files]) {
      if (!_seenFiles.add(f.id)) continue;
      final b = await t.runAsync(() => File(f.path).readAsBytes());
      if (b == null) continue;
      made.add('$_last → ${f.name} (${formatSize(f.size)})');
      try {
        switch (f.kind) {
          case FileKind.word || FileKind.excel || FileKind.powerpoint when b.length > 4 && b[0] == 0x50:
            final p = ooxmlProblems(b);
            if (p.isNotEmpty) bad.add('$_last: ملف ${f.name}: ${p.take(3).join(' | ')}');
          case FileKind.pdf:
            final n = await t.runAsync(() async {
              try {
                final d = await PdfDocument.openData(b, passwordProvider: () => '1234');
                final n = d.pages.length;
                await d.dispose();
                return n;
              } catch (e) {
                return -1;
              }
            });
            if ((n ?? 0) < 1) bad.add('$_last: ملف ${f.name}: PDF لا يُفتح');
          case FileKind.image:
            if (img.decodeImage(b) == null) bad.add('$_last: ملف ${f.name}: صورة لا تُقرأ');
          default:
            if (b.isEmpty) bad.add('$_last: ملف ${f.name}: فارغ');
        }
      } catch (e) {
        bad.add('$_last: ملف ${f.name}: $e');
      }
    }
  }

  Future<void> _shot(String name) => t.runAsync(() async {
        final im = await (_shotKey.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
        final n = '${tag}_${_page}_$name'.replaceAll(RegExp(r'[^\p{L}\p{N}_]+', unicode: true), '-');
        File('${_shots.path}/swp_${n.length > 70 ? n.substring(0, 70) : n}.png').writeAsBytesSync((await im.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
      });

  NavigatorState get _nav => t.state<NavigatorState>(find.byType(Navigator).first);

  Future<void> start(Size size, {Map<String, Object> prefs = const {}, Future<void> Function()? before, Future<void> Function(AppState state)? account}) async {
    t.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({'onboarded': true, 'theme_mode': (const bool.fromEnvironment('dark') ? ThemeMode.dark : ThemeMode.light).index, 'theme_gold': true, ...prefs});
    OpLog.resetForTest();
    AppTrash.resetForTest();
    store.resetForTest();
    if (before != null) await t.runAsync(before);
    final p = await SharedPreferences.getInstance();
    final state = AppState(p);
    if (account != null) await t.runAsync(() => account(state));
    await t.pumpWidget(RepaintBoundary(key: _shotKey, child: MansatiApp(state: state)));
    await calm();
    _seenFiles.addAll([for (final f in store.files) f.id]);
  }

  /// ملفات من «ملفاتي في نيكسا»: كل نوع معروض منه ملف أو ملفان.
  Future<void> _pick() async {
    await t.tap(find.byKey(const Key('pick_store')));
    await calm();
    final rows = find.byWidgetPredicate((w) => w is CheckboxListTile && '${(w.key as ValueKey?)?.value}'.startsWith('pick_') && (w.key as ValueKey?)?.value != 'pick_all').hitTestable();
    final n = rows.evaluate().length, order = pickOrder;
    if (order != null) {
      // المطلوب بالدور: المرجع ثم الملفات
      final want = order[(_picks++).clamp(0, order.length - 1)], search = find.byKey(const Key('pick_search'));
      if (search.evaluate().isNotEmpty) {
        await t.enterText(search, want);
        await calm();
      }
      final row = find.ancestor(of: find.textContaining('$want ('), matching: rows);
      if (row.evaluate().isNotEmpty) await t.tap(row.last);
      await _pump();
    }
    for (final i in order != null ? const <int>{} : {if (n > 0) 0, if (n > 1) 1}) {
      if (i < rows.evaluate().length) await t.tap(rows.at(i));
      await _pump();
    }
    final ok = find.byKey(const Key('pick_ok'));
    if (ok.evaluate().isNotEmpty && t.widget<FilledButton>(ok).onPressed != null) {
      await t.tap(ok);
    } else {
      _nav.pop();
    }
  }

  /// صفحة كاملة: كل ما فيها وما يُفتح منها.
  Future<void> page(String title, Widget Function() build, {int limit = 900}) async {
    _page = title;
    final home = _nav.canPop();
    expect(home, isFalse, reason: 'نبدأ من الرئيسية');
    _nav.push(MaterialPageRoute<void>(builder: (_) => build())).ignore();
    var stuck = 0;
    // قائمة تُغلق عند أول اختيار: يُعاد فتحها حتى تُختار كل بنودها
    var opener = '', left = 0, was = false;
    final again = <String, int>{};
    for (var i = 0; i < limit; i++) {
      await calm();
      _look();
      if (_measured.length < 400 && _measured.add('${_where()}|${[for (final e in find.byType(Text).hitTestable().evaluate()) (e.widget as Text).data ?? ''].join('|').hashCode}')) {
        var faint = (await contrastProblems(t, _shotKey)).toSet();
        if (faint.isNotEmpty) {
          // نافذة كانت تُفتح أو تُغلق (ظلها على الشاشة): يُقاس ثانية بعد أن تستقر
          await _pump(700);
          await _pump(300);
          faint = faint.intersection((await contrastProblems(t, _shotKey)).toSet());
        }
        for (final x in faint) {
          bad.add('$_page › ${_where()}: لا يُقرأ: $x (بعد: $_last)');
        }
        if (faint.isNotEmpty) await _shot('باهت_${_routes.length}_${_where()}');
      }
      await _checkFiles();
      final now = _overlay;
      if (now && !was) opener = _last;
      if (!now && was && left > 0 && opener.isNotEmpty && (again[opener] = (again[opener] ?? 0) + 1) <= 14) _done.remove(opener);
      was = now;
      if (find.byKey(const Key('pick_store')).hitTestable().evaluate().isNotEmpty) {
        await _pick();
        continue;
      }
      if (!_nav.canPop()) break;
      final where = _where();
      // المحررات والقارئ لها زاحفها الخاص: صورة ثم رجوع، حتى تُضغط كل أدوات القسم
      if (_page != 'القارئ' && _page != 'المحرر' && find.byWidgetPredicate((w) => w is WordEditorScreen || w is ExcelEditorScreen || w is PptxEditorScreen || w is PrintOptionsScreen || w is PdfEditScreen).hitTestable().evaluate().isNotEmpty) {
        if (_routes.add(where) && _routes.length < 40) await _shot('${_routes.length}_$where');
        _nav.pop();
        continue;
      }
      if (_routes.add(where) && _routes.length < 40) await _shot('${_routes.length}_$where');
      // الخانات الفارغة تُملأ أولاً بقيمة مقبولة لنوعها
      for (final e in find.byType(TextField).hitTestable().evaluate().toList()) {
        final w = e.widget as TextField, k = '$where › خانة ${w.key ?? w.decoration?.labelText ?? w.decoration?.hintText}';
        if (w.key case ValueKey(:final value)) _keys.add('$value');
        if (find.byWidget(w).evaluate().isEmpty) continue; // أُعيد بناؤها بعد كتابة ما قبلها: في الدورة التالية
        if (!_done.add(k) || w.readOnly || w.enabled == false || (w.controller?.text.isNotEmpty ?? false)) continue;
        final num = w.keyboardType == TextInputType.number || w.keyboardType == TextInputType.datetime || '${w.keyboardType}'.contains('number');
        _last = k;
        await t.enterText(find.byWidget(w), w.obscureText ? '1234' : (num ? '2' : 'نص ١٢'));
        await calm();
        _look();
      }
      final open = _items(where).where((x) => !_done.contains(x.$1)).toList(), next = open.firstOrNull;
      if (now) left = open.where((x) => x.$3 < 9).length - 1;
      if (next != null && next.$3 < 9) {
        _done.add(next.$1);
        _last = next.$1;
        presses++;
        if (_slow.elapsed.inSeconds > 6) debugPrint('⏱ $_page: ${_slow.elapsed.inSeconds} ثانية قبل: ${next.$1}');
        _slow.reset();
        if (presses % 60 == 0) debugPrint('… $_page: $presses ضغطة، ${_clock.elapsed.inSeconds} ثانية: $_last');
        if (next.$2.widget.key case ValueKey(:final value)) _keys.add('$value');
        final box = next.$2.renderObject! as RenderBox;
        await t.tapAt(box.localToGlobal(box.size.center(Offset.zero)));
        stuck = 0;
        continue;
      }
      // لا جديد ظاهراً: ننزل، وإلا نرجع
      Element? list;
      for (final e in find.byType(Scrollable).hitTestable().evaluate()) {
        final p = (e as StatefulElement).state as ScrollableState;
        if (p.position.axis == Axis.vertical && p.position.hasContentDimensions && p.position.extentAfter > 4 && p.context.size!.height > 160) list = e;
      }
      if (list != null) {
        final p = ((list as StatefulElement).state as ScrollableState).position;
        p.jumpTo((p.pixels + p.viewportDimension * 0.75).clamp(0, p.maxScrollExtent));
        continue;
      }
      final from = where;
      _last = '$where › رجوع';
      // شاشة فُتحت للتو ولم تُبنَ بعد: ننتظر بناءها ثم نرجع
      await _pump(400);
      try {
        await _nav.maybePop();
      } on AssertionError {
        await calm();
        await _nav.maybePop();
      }
      await calm();
      _look();
      if (_nav.canPop() && _where() == from && ++stuck > 2) {
        bad.add('$from: لا يُغلق بزر الرجوع');
        _nav.pop();
        stuck = 0;
      }
    }
    for (var i = 0; i < 12 && _nav.canPop(); i++) {
      _nav.pop();
      await calm(seconds: 10);
    }
    // ما بقي يُكتب يكتمل قبل الاختبار التالي (الكتابة تتقدم فقط مع الضخ)
    // (بالوقت لا بالعدد: قرص جهاز الفحص قد يكون بطيئاً، وتركه هنا يُسقط كل ما بعده)
    final wait = Stopwatch()..start();
    await drain();
    expect(store.saving || OpLog.saving || AppTrash.busy, isFalse, reason: 'حفظ لا ينتهي: الملفات ${store.saving} (${store.saveStage}، ${Directory(store.baseDir).existsSync() ? 'المجلد موجود' : 'المجلد محذوف'})، السجل ${OpLog.saving}، السلة ${AppTrash.busy}');
    if (wait.elapsed.inSeconds > 2) debugPrint('حفظ أخير: ${wait.elapsedMilliseconds} ms');
    t.takeException();
  }

  void report() {
    debugPrint('【$_page $tag】 $presses ضغطة في ${_clock.elapsed.inSeconds} ثانية، ${_routes.length} نافذة وصفحة، ${made.length} ملف ناتج، ${bad.length} مشكلة');
    // ما ضُغط فعلاً: يقارنه ci/tools/coverage_keys.py بكل مفاتيح الواجهة
    File('${_shots.path}/keys_${_page}_$tag.txt').writeAsStringSync(_keys.join('\n'));
    for (final x in made) {
      debugPrint('  ملف: $x');
    }
    for (final x in said) {
      debugPrint('  رسالة: $x');
    }
    expect(bad, isEmpty, reason: bad.join('\n'));
  }
}

/// نافذة اختيار الملفات التي ألغاها المستخدم.
class NoPicker extends FilePickerPlatform {
  /// المجلد الذي «يختاره» المستخدم.
  static String? pickDir;
  @override
  Future<List<PlatformFile>> pickFiles({String? dialogTitle, String? initialDirectory, FileType type = FileType.any, List<String>? allowedExtensions, dynamic Function(FilePickerStatus)? onFileLoading, int compressionQuality = 0, AndroidOptions androidOptions = const AndroidOptions(), DarwinOptions darwinOptions = const DarwinOptions(), WindowsOptions windowsOptions = const WindowsOptions(), LinuxOptions linuxOptions = const LinuxOptions(), WebOptions webOptions = const WebOptions()}) async => const [];
  @override
  Future<Uri?> saveFile({required String fileName, required Uint8List bytes, required String mimeType, String? dialogTitle, String? initialDirectory, List<String>? allowedExtensions, dynamic Function(FilePickerStatus)? onFileSaving, DarwinOptions darwinOptions = const DarwinOptions(), WindowsOptions windowsOptions = const WindowsOptions(), LinuxOptions linuxOptions = const LinuxOptions(), WebOptions webOptions = const WebOptions()}) async => null;
  @override
  Future<String?> getDirectoryPath({String? dialogTitle, String? initialDirectory, AndroidOptions androidOptions = const AndroidOptions(), WindowsOptions windowsOptions = const WindowsOptions(), LinuxOptions linuxOptions = const LinuxOptions(), WebOptions webOptions = const WebOptions()}) async => pickDir;
}

/// اختبار لكل صفحة بمقاس محدد.
void crawlPages(List<String> pages, {bool phone = true}) {
  Crawler.setUp();
  final size = phone ? const Size(412, 915) : const Size(1366, 768);
  for (final p in pages) {
    testWidgets('$p (${phone ? 'هاتف' : 'لابتوب'})', (t) async {
      final c = Crawler(t, phone ? 'هاتف' : 'لابتوب');
      await c.start(size);
      await c.page(p, () => pageFor(p));
      c.report();
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 10));
    }, timeout: const Timeout(Duration(minutes: 30)));
  }
}

/// صفحات ليست أقساماً (الإعدادات، السجل، الحساب…).
void crawlScreens(Map<String, Widget Function()> screens, {bool phone = true}) {
  Crawler.setUp();
  for (final MapEntry(key: name, value: build) in screens.entries) {
    testWidgets('$name (${phone ? 'هاتف' : 'لابتوب'})', (t) async {
      final c = Crawler(t, phone ? 'هاتف' : 'لابتوب');
      await c.start(phone ? const Size(412, 915) : const Size(1366, 768));
      await c.page(name, build);
      c.report();
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 10));
    }, timeout: const Timeout(Duration(minutes: 30)));
  }
}
