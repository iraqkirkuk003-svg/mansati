import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:xml/xml.dart';

import '../../core/archive/archive_text.dart' show showNumber, westernDigits;
import '../../core/ar_text.dart';
import '../../core/convert/fonts.dart' show pptxToPdfBytes;
import '../../core/errors.dart';
import '../../core/excel/excel_chart.dart' show ChartKind;
import '../../core/file_kind.dart';
import '../../core/file_store.dart';
import '../../core/pptx/new_deck.dart';
import '../../core/pptx/pptx_pkg.dart';
import '../../core/pptx/slide_draw.dart';
import '../../core/pptx/slide_edit.dart';
import '../../core/pptx/slide_model.dart';
import '../../core/word/docx_pkg.dart' show OpcPkg, child, elems, isRtlText;
import '../common/editor_forms.dart';
import '../common/output.dart';
import '../common/pick.dart';
import '../common/ribbon.dart';
import '../common/search_box.dart';
import '../print/print_options_screen.dart' show printBytes;
import '../reader/reader_screen.dart' show shareStoredFile;
import '../word_editor/drawing_screen.dart';
import '../word_editor/rich_para_controller.dart' show hexColor;
import '../word_editor/word_editor_screen.dart' show editorFonts, paletteHex, preparePicture;
import '../word_tools/word_tools_screen.dart' show proofreadTexts;
import 'slide_canvas.dart';
import 'slide_show.dart';
import '../common/ui.dart' show OnBar;
import '../common/danger.dart';

part 'pptx_dialogs.dart';
part 'pptx_tabs.dart';
part 'slide_stage.dart';

/// فتح محرر بوربوينت لملف، أو عرض جديد.
Future<void> openPptxEditor(BuildContext context, {StoredFile? file}) async {
  final bytes = file == null ? newDeck() : await File(file.path).readAsBytes();
  if (!context.mounted) return;
  await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => PptxEditorScreen(bytes: bytes, name: file?.name ?? 'عرض جديد.pptx')));
}

/// حالة محفوظة للتراجع: أجزاء الملف (غير المتغير منها مشترك)، والشريحة والتحديد.
class _Snap {
  _Snap(this.parts, this.cur, this.ids, this.edit, this.cell, this.caret);
  final Map<String, Uint8List> parts;
  final int cur;
  final List<int> ids;
  final int? edit;
  final (int, int)? cell;
  final int caret;

  /// ما لا يشترك مع حالة أخرى.
  int sizeBeside(_Snap? o) => parts.entries.fold(0, (a, e) => identical(o?.parts[e.key], e.value) ? a : a + e.value.length);
}

/// أشكال أو شرائح أو نص منسوخ (يبقى بين الملفات المفتوحة في نفس الجلسة).
class _Clip {
  _Clip(this.pkg, this.slide, {this.shapes = const [], this.slides = const [], this.runs = const [], required this.plain});
  final PptxPkg pkg;
  final String slide;
  final List<XmlElement> shapes;
  final List<int> slides;
  final List<(String, XmlElement?)> runs;
  final String plain;
}

_Clip? _clip;

/// تنسيق منسوخ بفرشاة التنسيق.
class _Look {
  _Look(this.run, this.para, this.fill, this.line);
  final XmlElement run;
  final XmlElement? para, fill, line;
}

class PptxEditorScreen extends StatefulWidget {
  const PptxEditorScreen({super.key, required this.bytes, required this.name});
  final Uint8List bytes;
  final String name;

  @override
  State<PptxEditorScreen> createState() => PptxEditorScreenState();
}

const _tabNames = ['ملف', 'الصفحة الرئيسية', 'إدراج', 'تصميم', 'انتقالات', 'حركات', 'عرض الشرائح', 'مراجعة', 'عرض'];
const deckFontSizes = <double>[8, 10, 12, 14, 16, 18, 20, 24, 28, 32, 36, 40, 44, 48, 54, 60, 66, 72, 80, 96];

class PptxEditorScreenState extends State<PptxEditorScreen> with TickerProviderStateMixin {
  PptxPkg? _pkg;
  PptxPkg get pkg => _pkg!;
  late SlideReader _rd;
  final images = SlideImages();
  final _cache = <String, PSlide>{};
  late String name = widget.name;
  String? _err;
  bool _changed = false;
  StoredFile? _saved;

  int cur = 0;

  /// الشرائح المحددة في اللوحة الجانبية.
  Set<int> picked = {0};
  bool _onPane = false;
  List<XmlElement> sel = const [];
  (int, int)? cellA, cellB;

  // الكتابة داخل شكل
  XmlElement? _body, editShape;
  final ed = TextEditingController();
  final edFocus = FocusNode(debugLabel: 'نص الشريحة');
  final _stageFocus = FocusNode(debugLabel: 'سطح الشريحة');
  String _last = '';
  TextSelection _lastSel = const TextSelection.collapsed(offset: 0);
  bool _sync = false;
  XmlElement? _typing;
  double? _wantX;
  DateTime _typedAt = DateTime(2000);
  _TextSpot? _spot;

  final _undo = <_Snap>[];
  final _redo = <_Snap>[];
  final _stale = <String>{};
  bool _staleAll = false;

  // العرض
  double zoom = 1;
  bool _notes = false, _sorter = false, _search = false;
  final _notesC = TextEditingController();
  final _notesFocus = FocusNode();
  int _notesFor = -1;
  final _find = TextEditingController();
  final _repl = TextEditingController();
  List<(int, XmlElement, int, int)> _hits = const [];
  int _hit = -1;
  _Look? painter;
  final _pane = ScrollController();
  final _stage = GlobalKey<SlideStageState>();
  late final TabController _tabs = TabController(length: _tabNames.length + 1, vsync: this, initialIndex: 1);

  /// سطح العمل (للاختبار: أماكن الأشكال على الشاشة).
  SlideStageState get stage => _stage.currentState!;

  /// قياس النص بلا رسم.
  late final CanvasSlideSink measure = CanvasSlideSink(Canvas(ui.PictureRecorder()), images);

  Size get page {
    final (w, h) = pkg.size;
    return Size(w, h);
  }

  int get count => pkg.slides.length;
  String get _path => pkg.slides[cur].path;
  XmlElement get _root => pkg.xml(_path)!.rootElement;
  PSlide slideAt(int i) => _cache[pkg.slides[i].path] ??= _rd.read(i);
  PSlide? get slide => count == 0 ? null : slideAt(cur);

  /// أشكال الشريحة نفسها (بلا ما يأتي من القالب).
  List<PShape> get shapes => [for (final s in slide?.shapes ?? const <PShape>[]) if (!s.fixed) s];

  @override
  void initState() {
    super.initState();
    try {
      _pkg = PptxPkg(widget.bytes);
      _rd = SlideReader(pkg);
      if (count > 0) slideAt(0);
    } catch (e) {
      _pkg = null;
      _err = friendlyError(e);
    }
    ed.addListener(_onEd);
    _notesFocus.addListener(() {
      if (!_notesFocus.hasFocus) _commitNotes();
    });
  }

  @override
  void dispose() {
    for (final c in [ed, _find, _repl, _notesC, edFocus, _stageFocus, _notesFocus, _pane, _tabs, images]) {
      c.dispose();
    }
    super.dispose();
  }

  void _snack(String t) => messengerOf(mounted ? context : null)
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(t)));

  // ───────────── التراجع والعمليات ─────────────

  int _idOf(XmlElement e) => int.tryParse(elems(e, 'cNvPr').firstOrNull?.getAttribute('id') ?? '') ?? -1;

  void _flush() {
    pkg.flush(_staleAll ? null : _stale);
    _stale.clear();
    _staleAll = false;
  }

  _Snap _snap() {
    _flush();
    return _Snap(Map.of(pkg.parts), cur, [for (final e in sel) _idOf(e)], editShape == null ? null : _idOf(editShape!), cellA, caret);
  }

  void _push(_Snap s) {
    _undo.add(s);
    _redo.clear();
    _changed = true;
    // الحد بالحجم أيضاً حتى لا تمتلئ ذاكرة الهاتف
    var total = 0;
    for (var i = _undo.length - 1; i >= 0; i--) {
      total += _undo[i].sizeBeside(i + 1 < _undo.length ? _undo[i + 1] : null);
      if (_undo.length - i > 100 || (total > 80 << 20 && i < _undo.length - 1)) {
        _undo.removeRange(0, i + 1);
        break;
      }
    }
  }

  void _thaw(_Snap s) {
    pkg.thaw(s.parts, flushed: true);
    _refreshAll();
    cur = s.cur.clamp(0, math.max(0, count - 1));
    picked = {cur};
    _leaveText();
    sel = [for (final id in s.ids) if (shapes.where((x) => x.id == id).firstOrNull case final x?) x.el];
    cellA = cellB = sel.length == 1 ? s.cell : null;
    final e = s.edit == null ? null : shapes.where((x) => x.id == s.edit).firstOrNull;
    if (e != null) startEdit(e, cell: s.cell, caretAt: s.caret);
    _notesFor = -1;
    _hits = const [];
  }

  void undo() {
    _commitNotes();
    if (_undo.isEmpty) return;
    setState(() {
      final now = _snap();
      _redo.add(now);
      _thaw(_undo.removeLast());
      _changed = true;
    });
  }

  void redo() {
    if (_redo.isEmpty) return;
    setState(() {
      final now = _snap();
      _undo.add(now);
      _thaw(_redo.removeLast());
      _changed = true;
    });
  }

  void _refreshAll() {
    _rd = SlideReader(pkg);
    _cache.clear();
    _spot = null;
  }

  void _refresh() {
    if (count > 0) _cache.remove(_path);
    _spot = null;
  }

  void _dirtySlide() => _stale.addAll([_path, OpcPkg.relsOf(_path)]);

  /// عملية بخطوة تراجع واحدة. [deck] تمس أجزاء أخرى من الملف (إضافة شريحة، صورة، سمة…).
  /// إذا تعذّرت يرجع كل شيء كما كان مع شرح السبب.
  bool op(void Function() f, {bool deck = false}) {
    _commitNotes();
    final before = _snap();
    try {
      f();
    } catch (e) {
      pkg
        ..forget()
        ..thaw(before.parts, flushed: true);
      setState(() => _thaw(before));
      _snack(friendlyError(e));
      return false;
    }
    _push(before);
    if (deck) {
      _staleAll = true;
      cur = cur.clamp(0, math.max(0, count - 1));
      picked = {for (final i in picked) if (i < count) i, if (picked.every((i) => i >= count)) cur};
    } else {
      _dirtySlide();
    }
    setState(() {
      deck ? _refreshAll() : _refresh();
      sel = [for (final e in sel) if (_alive(e)) e];
      if (editShape != null && !_alive(editShape!)) _leaveText();
    });
    if (editing) _stage.currentState?.caretMoved();
    return true;
  }

  bool _alive(XmlElement e) {
    for (XmlElement? p = e; p != null; p = p.parentElement) {
      if (identical(p, _root)) return true;
    }
    return false;
  }

  // ───────────── الشريحة الحالية ─────────────

  void go(int i, {bool pane = false}) {
    if (count == 0) return;
    final n = i.clamp(0, count - 1);
    _commitNotes();
    if (n == cur && !pane) return;
    setState(() {
      _leaveText();
      cur = n;
      picked = {n};
      sel = const [];
      cellA = cellB = null;
      _spot = null;
    });
    _stage.currentState?.caretMoved();
    _showThumb();
  }

  void _showThumb() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_pane.hasClients || !mounted) return;
        final step = _thumbExtent, at = cur * step, p = _pane.position;
        if (at < p.pixels || at + step > p.pixels + p.viewportDimension) {
          p.animateTo((at - (p.viewportDimension - step) / 2).clamp(0, p.maxScrollExtent), duration: const Duration(milliseconds: 180), curve: Curves.easeOut);
        }
      });
  double _thumbExtent = 120;

  // ───────────── التحديد ─────────────

  PShape? shapeOf(XmlElement e) {
    PShape? look(List<PShape> l) {
      for (final s in l) {
        if (identical(s.el, e)) return s;
        final k = look(s.children);
        if (k != null) return k;
      }
      return null;
    }

    return look(shapes);
  }

  List<PShape> get selected => [for (final e in sel) if (shapeOf(e) case final s?) s];

  /// المحدد عنصر داخل مجموعة: يُنسّق ويُكتب فيه، ومكانه يتبع المجموعة.
  bool get inGroup => sel.any((e) => e.parentElement?.localName == 'grpSp');

  /// إطار الشكل الظاهر (الجدول يطول إذا احتاج نصه).
  PBox frame(PShape s) => s.table == null ? s.box : PBox(s.box.x, s.box.y, s.box.w, tableHeights(measure, s.table!, s.box.w).fold(0.0, (a, b) => a + b));

  void select(List<XmlElement> l) {
    if (editing) endEdit();
    setState(() {
      sel = l;
      cellA = cellB = null;
      _onPane = false;
    });
    _stage.currentState?.caretMoved();
  }

  void selectAll() => editing ? selectText(0, ed.text.length) : select([for (final s in shapes) s.el]);

  /// أعلى شكل تحت النقطة.
  PShape? hit(Offset p, double pad) {
    for (final s in shapes.reversed) {
      if (s.kind == PKind.line) {
        final (a, b) = lineEnds(s.box);
        final u = Offset(a.$1, a.$2), v = Offset(b.$1, b.$2), d = v - u, len2 = d.distanceSquared;
        final t = len2 == 0 ? 0.0 : (((p - u).dx * d.dx + (p - u).dy * d.dy) / len2).clamp(0.0, 1.0);
        if ((u + d * t - p).distance <= pad + 3) return s;
        continue;
      }
      if (s.kind == PKind.group ? s.children.any((k) => k.box.hit(p.dx, p.dy, pad)) : frame(s).hit(p.dx, p.dy, pad)) {
        // شكل بلا تعبئة فوق آخر: يُختار من حافته أو نصه فقط
        final hollow = s.kind == PKind.shape && s.fill == null && s.image == null && s.ph == null;
        if (hollow && !sel.contains(s.el) && frame(s).hit(p.dx, p.dy, -8) && !onText(s, p) && shapes.any((o) => !identical(o, s) && frame(o).hit(p.dx, p.dy))) continue;
        return s;
      }
    }
    return null;
  }

  /// هل النقطة على كتابة الشكل نفسها.
  bool onText(PShape s, Offset p) {
    final t = s.text;
    if (t == null || t.isEmpty) return false;
    final x = _spotOf(s, null), q = x.toText(p);
    return q.dy >= -4 && q.dy <= x.layout.height + 4 && x.layout.boxes(0, x.layout.length).any((r) => r.inflate(6).contains(q));
  }

  _TextSpot _spotOf(PShape s, (int, int)? cell) {
    final b = s.box;
    if (cell != null) {
      final (_, _, l, y, w, h) = tableRects(measure, s.table!, b.w).firstWhere((x) => (x.$1, x.$2) == cell);
      final f = frame(s);
      return _TextSpot(f.cx, f.cy, b.rot, l - f.w / 2, y - f.h / 2, w, h, s.table!.rows[cell.$1][cell.$2].text);
    }
    final f = textFrame(s);
    return _TextSpot(b.cx, b.cy, f.angle, f.x, f.y, f.w, f.h, s.text!);
  }

  (int, int)? cellAt(PShape s, Offset p) {
    final f = frame(s), x = p.dx - f.x, y = p.dy - f.y;
    for (final (r, c, l, t, w, h) in tableRects(measure, s.table!, f.w)) {
      if (x >= l && x <= l + w && y >= t && y <= t + h) return (r, c);
    }
    return null;
  }

  void selectCells((int, int) a, (int, int) b) {
    if (editing) endEdit(keep: true);
    setState(() {
      cellA = a;
      cellB = b;
    });
  }

  /// نافذة أو زر أعاد التركيز إلى سطح العمل.
  void focusStage() {
    _onPane = false;
    if (!editing && !_stageFocus.hasFocus) _stageFocus.requestFocus();
    if (editing && !edFocus.hasFocus) edFocus.requestFocus();
  }

  // ───────────── الكتابة ─────────────

  bool get editing => _body != null;
  int get caret => ed.selection.isValid ? ed.selection.extentOffset : 0;
  (int, int) get range => ed.selection.isValid ? (ed.selection.start, ed.selection.end) : (0, 0);

  _TextSpot? get textSpot {
    if (_body == null || editShape == null) return null;
    final s = shapeOf(editShape!);
    if (s == null || (cellA == null ? s.text == null : s.table == null)) return null;
    return _spot ??= _spotOf(s, s.table == null ? null : cellA);
  }

  void startEdit(PShape s, {(int, int)? cell, Offset? at, int? caretAt}) {
    if (s.kind == PKind.picture || s.kind == PKind.line || s.kind == PKind.chart || s.kind == PKind.group || s.kind == PKind.other) return;
    if (s.table != null) cell ??= cellA ?? (0, 0);
    if (s.text == null && s.table == null) {
      // شكل بلا نص: يُنشأ له مكان نص
      op(() => bodyOf(s.el));
      s = shapeOf(s.el)!;
    }
    _sync = true;
    editShape = s.el;
    sel = [s.el];
    cellA = cellB = cell;
    _body = cell == null ? child(s.el, 'txBody') : child(s.table!.rows[cell.$1][cell.$2].el, 'txBody');
    if (_body == null) {
      _sync = false;
      return _leaveText();
    }
    _spot = null;
    final t = bodyText(_body!), spot = textSpot!, o = caretAt ?? (at == null ? t.length : spot.layout.hit(spot.toText(at)));
    ed.value = TextEditingValue(text: t, selection: TextSelection.collapsed(offset: o.clamp(0, t.length)));
    _last = t;
    _lastSel = ed.selection;
    _typing = null;
    _wantX = null;
    _typedAt = DateTime(2000);
    _sync = false;
    _onPane = false;
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && editing) edFocus.requestFocus();
    });
    _stage.currentState?.caretMoved();
  }

  void _leaveText() {
    _body = null;
    editShape = null;
    _typing = null;
    _spot = null;
  }

  /// ينهي الكتابة. مربع نص أُضيف ولم يُكتب فيه شيء يُحذف كما في بوربوينت.
  void endEdit({bool keep = false}) {
    final e = editShape, b = _body;
    if (e == null) return;
    setState(() {
      _leaveText();
      if (!keep) cellA = cellB = null;
    });
    if (b != null && bodyText(b).isEmpty && elems(e, 'cNvSpPr').firstOrNull?.getAttribute('txBox') == '1' && _alive(e)) {
      e.parent!.children.remove(e);
      _dirtySlide();
      setState(() {
        sel = [for (final x in sel) if (x != e) x];
        _refresh();
      });
    }
    _stage.currentState?.caretMoved();
    if (edFocus.hasFocus) _stageFocus.requestFocus();
  }

  void showKeyboard() {
    if (edFocus.hasFocus) {
      SystemChannels.textInput.invokeMethod<void>('TextInput.show');
    } else {
      edFocus.requestFocus();
    }
  }

  void setCaret(int o, {bool extend = false}) {
    _wantX = null;
    final n = o.clamp(0, ed.text.length);
    ed.selection = extend && ed.selection.isValid ? TextSelection(baseOffset: ed.selection.baseOffset, extentOffset: n) : TextSelection.collapsed(offset: n);
  }

  void selectText(int a, int b) => ed.selection = TextSelection(baseOffset: a.clamp(0, ed.text.length), extentOffset: b.clamp(0, ed.text.length));

  void _onEd() {
    final b = _body;
    if (b == null || _sync) return;
    if (ed.text != _last) {
      final t = ed.text, now = DateTime.now(), one = (t.length - _last.length).abs() == 1;
      // كتابة متصلة = خطوة تراجع واحدة
      if (!one || now.difference(_typedAt).inMilliseconds > 1500 || t.endsWith('\n') != _last.endsWith('\n')) {
        _push(_snapAt(_lastSel.isValid ? _lastSel.extentOffset : 0));
      } else {
        _redo.clear();
        _changed = true;
      }
      _typedAt = now;
      final was = _last;
      _last = t;
      replaceBodyText(b, t, typing: _typing);
      _direction(b, was, t);
      _typing = null;
      _wantX = null;
      _dirtySlide();
      _refresh();
      _fit();
      // حقل حُذف حرفه أو نص لُصق بحروف لا تُكتب: يتطابق المعروض مع المكتوب
      final real = bodyText(b);
      if (real != t) {
        _sync = true;
        ed.value = TextEditingValue(text: real, selection: TextSelection.collapsed(offset: ed.selection.extentOffset.clamp(0, real.length)));
        _last = real;
        _sync = false;
      }
      setState(() {});
      _stage.currentState?.reveal();
    } else if (ed.selection != _lastSel) {
      _typing = null;
      setState(() {});
      _stage.currentState?.reveal();
    }
    _lastSel = ed.selection;
    _stage.currentState?.caretMoved();
  }

  _Snap _snapAt(int caret) {
    _flush();
    return _Snap(Map.of(pkg.parts), cur, [for (final e in sel) _idOf(e)], editShape == null ? null : _idOf(editShape!), cellA, caret);
  }

  /// أول كتابة في فقرة فارغة تحدد اتجاهها: العربي من اليمين والإنجليزي من اليسار.
  void _direction(XmlElement b, String was, String now) {
    final o = caret, s = now.lastIndexOf('\n', math.max(0, o - 1)) + 1, e = now.indexOf('\n', s), line = now.substring(s, e < 0 ? now.length : e);
    if (line.isEmpty || !RegExp(r'[A-Za-z\u0590-\u08FF]').hasMatch(line)) return;
    if (now.length - was.length != line.length && line.trim().length > 1) return;
    _refresh();
    final spot = textSpot;
    if (spot == null) return;
    final p = spot.layout.paraAt(o), rtl = isRtlText(line);
    if (p.rtl == rtl) return;
    parasBody(b, s, s, (x) {
      x.setAttribute('rtl', rtl ? '1' : '0');
      if (p.align != 'ctr') x.setAttribute('algn', rtl ? 'r' : 'l');
    });
  }

  /// ملاءمة النص للشكل: يصغر الخط، أو يكبر الشكل، حسب إعداد الشكل.
  void _fit([XmlElement? el]) {
    final e = el ?? editShape;
    var s = e == null ? null : shapeOf(e);
    final t = s?.text;
    if (s == null || t == null || s.table != null || t.fit == 'none') return;
    double need(PShape s) => measure.textHeight(s.text!, textFrame(s).w);
    if (t.fit == 'shape') {
      final f = textFrame(s), h = need(s) + s.box.h - f.h, b = s.box, d = h - b.h;
      if (t.vert != 'horz' || d.abs() < 0.5 || inGroup) return;
      final y = switch (t.anchor) { 'ctr' => b.y - d / 2, 'b' => b.y - d, _ => b.y };
      setBox(s.el, PBox(b.x, y, b.w, h, rot: b.rot, flipH: b.flipH, flipV: b.flipV));
      _refresh();
      return;
    }
    if (t.scale >= 0.999 && need(s) <= textFrame(s).h + 0.5) return;
    final body = child(s.el, 'txBody')!;
    // التصغير مكتوب في التخطيط لا في الشكل: يُكتب في الشكل
    if (child(child(body, 'bodyPr')!, 'normAutofit') == null) setTextBox(body, fit: 'norm');
    for (final k in const [1.0, 0.925, 0.85, 0.775, 0.7, 0.625, 0.55, 0.475, 0.4, 0.325, 0.25]) {
      setFitScale(body, k);
      _refresh();
      s = shapeOf(e!)!;
      if (need(s) <= textFrame(s).h + 0.5) break;
    }
  }

  /// يكتب نصاً مكان التحديد (رمز، تاريخ، لصق).
  void insertText(String t) {
    final (a, b) = range;
    ed.value = TextEditingValue(text: ed.text.replaceRange(a, b, t), selection: TextSelection.collapsed(offset: a + t.length));
  }

  // ───────────── أهداف التنسيق ─────────────

  /// نصوص تُنسّق الآن: النص قيد الكتابة، أو خلايا الجدول المحددة، أو كل نص الأشكال المحددة.
  List<XmlElement> get _bodies {
    if (_body != null) return [_body!];
    final out = <XmlElement>[];
    void add(PShape s) {
      if (s.table != null) {
        final (r1, r2, c1, c2) = cells(s);
        for (var r = r1; r <= r2; r++) {
          for (var c = c1; c <= c2; c++) {
            final x = s.table!.rows[r][c];
            if (!x.covered && child(x.el, 'txBody') != null) out.add(child(x.el, 'txBody')!);
          }
        }
      } else if (child(s.el, 'txBody') case final b?) {
        out.add(b);
      }
      s.children.forEach(add);
    }

    selected.forEach(add);
    return out;
  }

  /// نطاق الخلايا المحددة (أو كل الجدول).
  (int, int, int, int) cells(PShape s) {
    final a = cellA, b = cellB ?? cellA, t = s.table!;
    if (a == null || b == null) return (0, t.rows.length - 1, 0, t.cols.length - 1);
    return (math.min(a.$1, b.$1), math.max(a.$1, b.$1), math.min(a.$2, b.$2), math.max(a.$2, b.$2));
  }

  bool get canFormat => editing || _bodies.isNotEmpty;

  /// تنسيق الحروف على المحدد. بلا تحديد أثناء الكتابة: للكتابة القادمة.
  void styleText(void Function(XmlElement r) f) {
    final b = _body;
    if (b != null) {
      final (x, y) = range;
      if (x == y && ed.text.isNotEmpty) {
        setState(() => _typing = f2(_typing ?? runPropsAt(b, x), f));
        focusStage();
        return;
      }
      op(() => styleBody(b, x, y, f));
      _afterStyle();
      return;
    }
    final l = _bodies;
    if (l.isEmpty) return _snack('حدد نصاً أو شكلاً أولاً');
    op(() {
      for (final b in l) {
        styleBody(b, 0, 0, f);
      }
    });
    _afterStyle();
  }

  static XmlElement f2(XmlElement e, void Function(XmlElement) f) {
    f(e);
    return e;
  }

  /// بعد تغيير الحجم أو التباعد: الملاءمة لكل شكل تغيّر.
  void _afterStyle() {
    for (final e in [...sel]) {
      _fit(e);
    }
    if (editing) edFocus.requestFocus();
    setState(() {});
  }

  void paraText(void Function(XmlElement p) f) {
    final b = _body;
    if (b != null) {
      final (x, y) = range;
      op(() => parasBody(b, x, y, f));
      return _afterStyle();
    }
    final l = _bodies;
    if (l.isEmpty) return _snack('حدد نصاً أو شكلاً أولاً');
    op(() {
      for (final b in l) {
        parasBody(b, 0, 1 << 30, f);
      }
    });
    _afterStyle();
  }

  PText? get _text {
    final s = selected.firstOrNull;
    if (s == null) return null;
    if (s.table != null) {
      final (r, _, c, _) = cells(s);
      return s.table!.rows[r][c].text;
    }
    if (s.text != null) return s.text;
    return s.children.map((k) => k.text).whereType<PText>().firstOrNull;
  }

  /// تنسيق الحرف الحالي كما يظهر في الشريط.
  PRun? get look {
    if (editing) return textSpot?.layout.runAt(range.$1 == range.$2 ? caret : range.$1 + 1);
    final t = _text;
    return t?.paras.expand((p) => p.runs).firstOrNull;
  }

  PPara? get para => editing ? textSpot?.layout.paraAt(range.$1) : _text?.paras.firstOrNull;

  bool _flag(String attr, bool Function(PRun r) f) {
    final t = _typing;
    if (t != null && t.getAttribute(attr) != null) return !const {'0', 'none', 'noStrike'}.contains(t.getAttribute(attr));
    final r = look;
    return r != null && f(r);
  }

  bool get bold => _flag('b', (r) => r.bold);
  bool get italic => _flag('i', (r) => r.italic);
  bool get underline => _flag('u', (r) => r.underline);
  bool get strike => _flag('strike', (r) => r.strike);

  /// الحجم المكتوب (قبل تصغير الملاءمة).
  double get fontSize {
    final t = double.tryParse(_typing?.getAttribute('sz') ?? '');
    if (t != null) return t / 100;
    final r = look, k = _text?.scale ?? 1;
    final s = r?.size ?? para?.endSize ?? 18;
    return double.parse((s / (k <= 0 ? 1 : k)).toStringAsFixed(1));
  }

  Color get caretColor {
    final r = look;
    return r == null ? Colors.black : hexColor(r.color.hex);
  }

  void _attr(String n, String v) => styleText((r) => r.setAttribute(n, v));
  void toggleBold() => _attr('b', bold ? '0' : '1');
  void toggleItalic() => _attr('i', italic ? '0' : '1');
  void toggleUnderline() => _attr('u', underline ? 'none' : 'sng');
  void toggleStrike() => _attr('strike', strike ? 'noStrike' : 'sngStrike');

  void setSize(double v) => styleText((r) => r.setAttribute('sz', '${(v.clamp(1, 400) * 100).round()}'));
  void growFont(int d) {
    final s = fontSize, i = d > 0 ? deckFontSizes.where((x) => x > s + 0.01).firstOrNull : deckFontSizes.where((x) => x < s - 0.01).lastOrNull;
    setSize(i ?? math.max(1, s + d * 10));
  }

  void script(int v) {
    final on = (look?.baseline ?? 0).sign == v.sign;
    styleText((r) => on ? r.removeAttribute('baseline') : r.setAttribute('baseline', v > 0 ? '30000' : '-25000'));
  }

  void clearFormat() => styleText((r) {
        for (final a in ['b', 'i', 'u', 'strike', 'sz', 'baseline', 'spc', 'cap']) {
          r.removeAttribute(a);
        }
        r.children.removeWhere((e) => e is XmlElement && e.localName != 'hlinkClick');
      });

  void align(String a) => paraText((p) => p.setAttribute('algn', a));
  void setRtl(bool rtl) => paraText((p) {
        p.setAttribute('rtl', rtl ? '1' : '0');
        if (p.getAttribute('algn') != 'ctr') p.setAttribute('algn', rtl ? 'r' : 'l');
      });
  void level(int d) => paraText((p) {
        final now = int.tryParse(p.getAttribute('lvl') ?? '') ?? 0, n = (now + d).clamp(0, 8);
        n == 0 ? p.removeAttribute('lvl') : p.setAttribute('lvl', '$n');
        // المسافة المكتوبة يدوياً تتبع المستوى
        final m = double.tryParse(p.getAttribute('marL') ?? '');
        if (m != null && n != now) p.setAttribute('marL', '${math.max(0, m + (n - now) * 457200).round()}');
      });

  // ───────────── الأشكال ─────────────

  void _shapesOp(void Function(PShape s) f, {bool deck = false}) {
    final l = selected;
    if (l.isEmpty) return _snack('حدد شكلاً أولاً');
    op(() => l.forEach(f), deck: deck);
  }

  /// الأشكال المحددة وما داخل المجموعات.
  void _leaves(void Function(PShape s) f, bool Function(PShape s) ok) => _shapesOp((s) {
        void walk(PShape x) {
          x.children.isEmpty ? (ok(x) ? f(x) : null) : x.children.forEach(walk);
        }

        walk(s);
      });

  void moveSel(double dx, double dy) {
    if (inGroup) return;
    op(() {
      for (final s in selected) {
        final b = s.box;
        setBox(s.el, PBox(b.x + dx, b.y + dy, b.w, b.h, rot: b.rot, flipH: b.flipH, flipV: b.flipV));
      }
    });
  }

  // سحب مباشر: يُطبق كل حركة على الشريحة نفسها، وخطوة التراجع من بدايته
  _Snap? _live;
  void beginLive() => _live = _snap();
  void liveBox(XmlElement el, PBox b) {
    setBox(el, b);
    _dirtySlide();
    setState(_refresh);
  }

  void endLive() {
    final s = _live;
    _live = null;
    if (s != null) _push(s);
    for (final e in sel) {
      _fit(e);
    }
    setState(() {});
  }

  void duplicateSel({double shift = 14}) {
    if (_onPane || (sel.isEmpty && !editing)) return duplicateSlides();
    final out = <XmlElement>[];
    op(() {
      for (final s in selected) {
        final e = copyShape(pkg, _path, s.el, _path, shift: shift);
        // الخانة المنسوخة: لها مكانها الخاص
        if (shift != 0 || s.ph != null) setBox(e, PBox(s.box.x + shift, s.box.y + shift, s.box.w, s.box.h, rot: s.box.rot, flipH: s.box.flipH, flipV: s.box.flipV));
        out.add(e);
      }
    });
    select(out);
  }

  void deleteSel() {
    if (editing) {
      final (a, b) = range;
      if (a != b) insertText('');
      return;
    }
    if (_onPane || sel.isEmpty) return deleteSlides();
    final l = [...sel];
    op(() {
      for (final e in l) {
        e.parent?.children.remove(e);
      }
      // حركات الأشكال المحذوفة تُحذف معها
      final gone = {for (final e in l) _idOf(e)}, a = animsOf(_root);
      if (a.any((x) => gone.contains(x.shape))) setAnims(_root, [for (final x in a) if (!gone.contains(x.shape)) x]);
    });
    select(const []);
  }

  void order(String how) {
    final l = selected;
    if (l.isEmpty) return _snack('حدد شكلاً أولاً');
    op(() {
      for (final s in how == 'back' || how == 'up' ? l.reversed : l) {
        orderShape(s.el, how);
      }
    });
  }

  void group() {
    if (sel.length < 2 || inGroup) return _snack('حدد شكلين أو أكثر');
    XmlElement? g;
    if (op(() => g = groupShapes(_root, selected))) select([g!]);
  }

  void ungroupSel() {
    final l = selected.where((s) => s.kind == PKind.group).toList();
    if (l.isEmpty) return _snack('حدد مجموعة أولاً');
    final out = <XmlElement>[];
    if (op(() {
      for (final g in l) {
        out.addAll(ungroup(g));
      }
    })) {
      select(out);
    }
  }

  void rotateSel(double d) => _shapesOp((s) => setBox(s.el, PBox(s.box.x, s.box.y, s.box.w, s.box.h, rot: (s.box.rot + d + 360) % 360, flipH: s.box.flipH, flipV: s.box.flipV)));
  void flipSel({required bool h}) => _shapesOp((s) => setBox(s.el, PBox(s.box.x, s.box.y, s.box.w, s.box.h, rot: s.box.rot, flipH: s.box.flipH != h, flipV: s.box.flipV == h)));

  /// محاذاة الأشكال: لبعضها إذا أكثر من واحد، وإلا للشريحة. والتوزيع بمسافات متساوية.
  void arrange(String how) {
    final l = selected;
    if (l.isEmpty) return _snack('حدد شكلاً أولاً');
    if (inGroup) return;
    final f = {for (final s in l) s: frame(s)}, one = l.length == 1;
    final x0 = one ? 0.0 : f.values.map((b) => b.x).reduce(math.min), x1 = one ? page.width : f.values.map((b) => b.x + b.w).reduce(math.max);
    final y0 = one ? 0.0 : f.values.map((b) => b.y).reduce(math.min), y1 = one ? page.height : f.values.map((b) => b.y + b.h).reduce(math.max);
    op(() {
      void put(PShape s, double x, double y) => setBox(s.el, PBox(x, y, s.box.w, s.box.h, rot: s.box.rot, flipH: s.box.flipH, flipV: s.box.flipV));
      if (how == 'hspace' || how == 'vspace') {
        final h = how == 'hspace', k = [...l]..sort((a, b) => (h ? f[a]!.x.compareTo(f[b]!.x) : f[a]!.y.compareTo(f[b]!.y)));
        final used = k.fold(0.0, (a, s) => a + (h ? f[s]!.w : f[s]!.h)), room = (h ? x1 - x0 : y1 - y0) - used, gap = one ? room / 2 : room / (k.length - 1);
        var at = (h ? x0 : y0) + (one ? gap : 0);
        for (final s in k) {
          h ? put(s, at, s.box.y) : put(s, s.box.x, at);
          at += (h ? f[s]!.w : f[s]!.h) + gap;
        }
        return;
      }
      for (final s in l) {
        final b = f[s]!;
        switch (how) {
          case 'left':
            put(s, x0, b.y);
          case 'hcenter':
            put(s, (x0 + x1 - b.w) / 2, b.y);
          case 'right':
            put(s, x1 - b.w, b.y);
          case 'top':
            put(s, b.x, y0);
          case 'vcenter':
            put(s, b.x, (y0 + y1 - b.h) / 2);
          case 'bottom':
            put(s, b.x, y1 - b.h);
        }
      }
    });
  }

  // ───────────── الإدراج ─────────────

  /// مكان في وسط الشريحة، يتزحزح قليلاً إذا كان مشغولاً بشكل بنفس المكان.
  PBox _place(double w, double h) {
    final k = math.min(1.0, math.min(page.width * 0.9 / w, page.height * 0.9 / h));
    var x = (page.width - w * k) / 2, y = (page.height - h * k) / 2;
    while (shapes.any((s) => (s.box.x - x).abs() < 2 && (s.box.y - y).abs() < 2) && x < page.width * 0.8) {
      x += 14;
      y += 14;
    }
    return PBox(x, y, w * k, h * k);
  }

  bool isSlot(PShape s) => s.kind == PKind.shape && s.phIdx != null && !const {'title', 'ctrTitle', 'subTitle', 'dt', 'ftr', 'sldNum'}.contains(s.ph) && (s.text?.isEmpty ?? true) && elems(s.el, 'ph').first.getAttribute('type') != 'body';

  /// خانة محتوى فارغة يأخذها الجدول أو الرسم أو الصورة بدل وضعها فوقها.
  PShape? _slot(XmlElement? el) => el != null ? shapeOf(el) : (sel.length == 1 && selected.isNotEmpty && isSlot(selected.single) ? selected.single : shapes.where(isSlot).firstOrNull);

  void _insert(XmlElement Function() f, {bool deck = false, XmlElement? drop, bool edit = false}) {
    XmlElement? e;
    if (count == 0) return _snack('أضف شريحة أولاً');
    if (editing) endEdit();
    if (!op(() {
      e = f();
      drop?.parent?.children.remove(drop);
    }, deck: deck)) return;
    select([e!]);
    if (edit) startEdit(shapeOf(e!)!);
  }

  void insertShape(String prst) => _insert(() {
        final sq = const {'ellipse', 'star5', 'heart', 'plus', 'donut', 'octagon', 'pentagon', 'cube', 'sun', 'smileyFace'}.contains(prst);
        return addShape(_root, prst, _place(sq ? 150 : 220, sq ? 150 : 110));
      });
  void insertTextBox() => _insert(() => addShape(_root, 'rect', _place(300, 40), textBox: true), edit: true);
  void insertLine({required bool arrow}) => _insert(() {
        final b = _place(260, 90);
        return addLine(_root, b.x, b.y + 45, b.x + b.w, b.y + 45, arrow: arrow, color: _accent);
      });

  String get _accent => _rd.themeColors.length > 4 ? _rd.themeColors[4] : '4472C4';

  Future<void> insertPicture({XmlElement? slot, Uint8List? data}) async {
    try {
      var d = data;
      if (d == null) {
        final x = await ImagePicker().pickImage(source: ImageSource.gallery);
        if (x == null || !mounted) return;
        d = await compute(preparePicture, await x.readAsBytes());
      }
      if (!mounted) return;
      if (d == null) return _snack('صيغة الصورة غير مدعومة. استخدم JPG أو PNG.');
      final s = _slot(slot), im = await decodeImageFromList(d), w = im.width.toDouble(), h = im.height.toDouble();
      im.dispose();
      if (!mounted) return;
      PBox b;
      if (s != null) {
        // تملأ عرض الخانة أو ارتفاعها بنسبتها
        final k = math.min(s.box.w / w, s.box.h / h);
        b = PBox(s.box.cx - w * k / 2, s.box.cy - h * k / 2, w * k, h * k);
      } else {
        final k = math.min(page.width * 0.6 / w, page.height * 0.6 / h);
        b = _place(w * k, h * k);
      }
      _insert(() => addPicture(pkg, _path, d!, box: b), deck: true, drop: s?.el);
    } catch (e) {
      if (mounted) _snack('تعذّر إدراج الصورة: ${friendlyError(e)}');
    }
  }

  // ───────────── الشرائح ─────────────

  void addSlide([String? layout]) {
    final l = pkg.layouts;
    if (l.isEmpty) return _snack('الملف بلا تخطيطات');
    // مثل بوربوينت: بعد شريحة العنوان «عنوان ومحتوى»، وغيرها بنفس تخطيط الحالية
    final now = count == 0 ? null : pkg.layoutOf(_path), type = l.where((x) => x.$1 == now).firstOrNull?.$3;
    final use = layout ?? (count > 0 && type != 'title' && type != null ? now! : (count == 0 ? l.first : l.where((x) => x.$3 == 'obj').firstOrNull ?? l.first).$1);
    final at = count == 0 ? 0 : cur + 1;
    if (op(() => pkg.addSlide(use, at), deck: true)) go(at, pane: true);
  }

  List<int> get _picks => ([...picked.where((i) => i < count)]..sort());

  void duplicateSlides() {
    if (count == 0) return;
    final l = _picks, at = l.last + 1;
    if (op(() {
      for (final (k, i) in l.indexed) {
        pkg.duplicate(i);
        pkg.moveSlide(i + 1, at + k);
      }
    }, deck: true)) go(at, pane: true);
  }

  void deleteSlides() {
    if (count == 0) return;
    final l = _picks;
    if (op(() {
      for (final i in l.reversed) {
        pkg.removeSlide(i);
      }
    }, deck: true)) {
      go(l.first, pane: true);
      _onPane = true;
      _snack(l.length == 1 ? 'حُذفت الشريحة. التراجع يعيدها' : 'حُذفت ${countAr(l.length, one: 'شريحة', two: 'شريحتان', few: 'شرائح', many: 'شريحة')}. التراجع يعيدها');
    }
  }

  void moveSlide(int from, int to) {
    if (from == to) return;
    if (op(() => pkg.moveSlide(from, to), deck: true)) go(to, pane: true);
  }

  void toggleHidden() {
    if (count == 0) return;
    final l = _picks, on = !pkg.hidden(l.first);
    op(() {
      for (final i in l) {
        pkg.setHidden(i, on);
      }
    }, deck: true);
  }

  // ───────────── الحافظة ─────────────

  Future<void> copySel({bool cut = false}) async {
    if (editing) {
      final (a, b) = range;
      if (a == b) return;
      final t = ed.text.substring(a, b).replaceAll(fieldChar, '');
      _clip = _Clip(pkg, _path, runs: copyRuns(_body!, a, b), plain: t.replaceAll('\u2028', '\n'));
      await Clipboard.setData(ClipboardData(text: _clip!.plain));
      if (cut && mounted) insertText('');
      return;
    }
    _flush();
    // نسخة ثابتة من الملف: التعديل أو الحذف بعد النسخ لا يغيّر المنسوخ
    final own = PptxPkg(pkg.save());
    if (_onPane || sel.isEmpty) {
      if (count == 0) return;
      final l = _picks;
      _clip = _Clip(own, '', slides: l, plain: 'شرائح (${l.length})');
      await Clipboard.setData(ClipboardData(text: _clip!.plain));
      if (cut) {
        deleteSlides();
      } else {
        _snack(l.length == 1 ? 'نُسخت الشريحة' : 'نُسخت ${countAr(l.length, one: 'شريحة', two: 'شريحتان', few: 'شرائح', many: 'شريحة')}');
      }
      return;
    }
    final ids = {for (final e in sel) _idOf(e)}, root = own.xml(_path)!.rootElement;
    final els = [for (final e in treeOf(root).childElements) if (e.localName != 'nvGrpSpPr' && ids.contains(_idOf(e))) e];
    final words = [for (final b in _bodies) bodyText(b).replaceAll('\u2028', '\n')].where((t) => t.trim().isNotEmpty).join('\n');
    _clip = _Clip(own, _path, shapes: els, plain: words.isEmpty ? 'شكل من نيكسا' : words);
    await Clipboard.setData(ClipboardData(text: _clip!.plain));
    if (cut && mounted) deleteSel();
  }

  Future<void> paste({bool plain = false}) async {
    final t = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
    if (!mounted) return;
    final c = _clip, mine = c != null && t.trim() == c.plain.trim();
    if (editing) {
      if (t.isEmpty) return;
      final (a, _) = range;
      // الجدول من إكسل داخل خلية: كل قيمة في خليتها
      if (cellA != null && t.contains('\t')) return _pasteCells(t);
      insertText(t.replaceAll('\r', '').trimRight());
      if (mine && !plain && c.runs.isNotEmpty) {
        var at = a;
        final b = _body!;
        for (final (s, p) in c.runs) {
          setRunProps(b, at, at + s.length, p);
          at += s.length;
        }
        _dirtySlide();
        setState(_refresh);
        _fit();
      }
      return;
    }
    if (mine && !plain && c.slides.isNotEmpty) {
      final at = count == 0 ? 0 : _picks.last + 1, seen = <String, String>{};
      if (op(() {
        for (final (k, i) in c.slides.indexed) {
          importSlide(pkg, c.pkg, i, at + k, keepLook: false, seen: seen);
        }
      }, deck: true)) go(at, pane: true);
      return;
    }
    if (count == 0) return;
    if (mine && !plain && c.shapes.isNotEmpty) {
      final out = <XmlElement>[];
      if (op(() {
        for (final e in c.shapes) {
          final n = importShape(pkg, _path, c.pkg, c.slide, e);
          out.add(n);
        }
      }, deck: true)) {
        // فوق الأصل في نفس الشريحة: يُزاح قليلاً
        final now = [for (final e in out) if (shapeOf(e) case final s?) s], clash = now.any((s) => shapes.any((o) => !out.contains(o.el) && (o.box.x - s.box.x).abs() < 1 && (o.box.y - s.box.y).abs() < 1));
        if (clash) {
          for (final s in now) {
            setBox(s.el, PBox(s.box.x + 14, s.box.y + 14, s.box.w, s.box.h, rot: s.box.rot, flipH: s.box.flipH, flipV: s.box.flipV));
          }
          _dirtySlide();
          _refresh();
        }
        select(out);
      }
      return;
    }
    if (t.trim().isEmpty) return _snack('لا يوجد نص منسوخ');
    if (cellA != null && sel.length == 1) return _pasteCells(t);
    final rows = [for (final l in t.replaceAll('\r', '').trimRight().split('\n')) l.split('\t')];
    if (rows.length > 1 && rows.first.length > 1 && rows.every((r) => r.length == rows.first.length)) {
      return _insert(() => addTable(_root, rows, _place(page.width * 0.8, math.min(page.height * 0.7, rows.length * 28)), rtl: isRtlText(t)));
    }
    _insert(() {
      final e = addShape(_root, 'rect', _place(page.width * 0.5, 40), text: ' ', textBox: true);
      replaceBodyText(child(e, 'txBody')!, t.replaceAll('\r', '').trimRight());
      return e;
    });
    _fit(sel.firstOrNull);
    setState(() {});
  }

  void _pasteCells(String t) {
    final (r0, c0) = cellA!;
    final s = selected.single, rows = [for (final l in t.replaceAll('\r', '').trimRight().split('\n')) l.split('\t')];
    if (editing) endEdit(keep: true);
    op(() {
      for (final (i, r) in rows.indexed) {
        for (final (k, v) in r.indexed) {
          if (r0 + i >= s.table!.rows.length || c0 + k >= s.table!.cols.length) continue;
          final x = s.table!.rows[r0 + i][c0 + k];
          if (!x.covered) replaceBodyText(child(x.el, 'txBody')!, v);
        }
      }
    });
  }

  // ───────────── فرشاة التنسيق ─────────────

  void pickLook() {
    if (painter != null) return setState(() => painter = null);
    final s = selected.firstOrNull, b = _bodies.firstOrNull;
    if (s == null) return _snack('حدد نصاً أو شكلاً لنسخ تنسيقه');
    final pr = child(s.el, 'spPr');
    XmlElement? of(Set<String> n) => pr?.childElements.where((e) => n.contains(e.localName)).firstOrNull?.copy();
    final at = editing ? range.$1 + (range.$1 == range.$2 ? 0 : 1) : 1;
    setState(() => painter = _Look(b == null ? pEl('<a:rPr lang="ar-IQ"/>') : runPropsAt(b, at), b == null ? null : paraPropsAt(b, at), of(const {'noFill', 'solidFill', 'gradFill'}), of(const {'ln'})));
    if (editing) endEdit();
    _snack('المس الشكل أو النص الذي يأخذ التنسيق');
  }

  void paintOn(PShape s) {
    final p = painter!;
    painter = null;
    select([s.el]);
    op(() {
      for (final b in _bodies) {
        setRunProps(b, 0, bodyText(b).length, p.run);
        final a = p.para;
        if (a != null) {
          parasBody(b, 0, 1 << 30, (x) {
            for (final n in ['algn', 'rtl']) {
              final v = a.getAttribute(n);
              if (v != null) x.setAttribute(n, v);
            }
          });
        }
      }
      if (s.kind == PKind.shape && s.ph == null) putLook(s.el, p.fill, p.line);
    });
    _afterStyle();
  }

  // ───────────── الملاحظات ─────────────

  void _loadNotes() {
    if (_notesFor == cur || count == 0) return;
    _notesFor = cur;
    _notesC.text = pkg.notesText(cur);
  }

  void _commitNotes() {
    if (_notesFor < 0 || _notesFor >= count || _notesC.text == pkg.notesText(_notesFor)) return;
    final i = _notesFor, before = _snap();
    pkg.setNotes(i, _notesC.text);
    _staleAll = true;
    _push(before);
    if (mounted) setState(() {});
  }

  // ───────────── الحفظ ─────────────

  Uint8List finalBytes([String ext = 'pptx']) {
    _commitNotes();
    return saveDeckAs(pkg, ext);
  }

  /// أول حفظ ينشئ نسخة «(معدّل)»، وما بعده يحفظ فوقها. الملف الأصلي لا يتغير.
  Future<void> save() async {
    try {
      final b = finalBytes(), store = await FileStore.instance();
      if (!mounted) return;
      final had = _saved == null ? null : store.files.where((f) => f.id == _saved!.id).firstOrNull;
      if (had != null) {
        _saved = await store.overwrite(had, b);
        if (mounted) _snack('حُفظ في «${prettyName(had.name)}»');
      } else {
        final out = await deliverOutputs(context, [('${widget.name == name ? editedName(name) : baseName(name)}.pptx', b)], op: 'تحرير عرض بوربوينت', changes: [showNumber(countAr(count, one: 'شريحة واحدة', two: 'شريحتان', few: 'شرائح', many: 'شريحة'))]);
        _saved = out.firstOrNull;
      }
      if (mounted) setState(() => _changed = false);
    } catch (e) {
      if (mounted) _snack('تعذّر الحفظ: ${friendlyError(e)}');
    }
  }

  /// ملفات الحفظ بالصيغة [ext].
  Future<List<(String, Uint8List)>> exportAs(String ext, String title) async {
    switch (ext) {
      case 'pdf':
        return [('$title.pdf', await pptxToPdfBytes(finalBytes()))];
      case 'txt':
        _commitNotes();
        return [('$title.txt', Uint8List.fromList([0xEF, 0xBB, 0xBF, ...utf8.encode(slidesOutline(pkg).replaceAll('\n', '\r\n'))]))];
      case 'png':
        final out = <(String, Uint8List)>[];
        for (var i = 0; i < count; i++) {
          final im = await slideImage(slideAt(i), page.width, page.height, images);
          final d = await im.toByteData(format: ui.ImageByteFormat.png);
          im.dispose();
          out.add(('$title - شريحة ${i + 1}.png', d!.buffer.asUint8List()));
        }
        return out;
      default:
        return [('$title.$ext', finalBytes(ext))];
    }
  }

  Future<void> shareFile() async {
    await save();
    final f = _saved;
    if (f != null && mounted) await shareStoredFile(context, f);
  }

  Future<void> printDeck() async {
    try {
      if (count == 0) return _snack('لا توجد شرائح للطباعة');
      final now = pkg.hidden(cur) ? null : [for (var i = 0; i < cur; i++) if (!pkg.hidden(i)) i].length;
      await printBytes(context, finalBytes(), FileKind.powerpoint, name, current: now);
    } catch (e) {
      if (mounted) _snack('تعذّرت الطباعة: ${friendlyError(e)}');
    }
  }

  Future<bool> _mayLeave() async {
    _commitNotes();
    if (!_changed) return true;
    final what = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(title: const Text('تغييرات غير محفوظة'), content: const Text('هل تريد الحفظ قبل الخروج؟'), actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('البقاء')),
        TextButton(key: const Key('leave_no'), onPressed: () => Navigator.pop(ctx, 'no'), child: const Text('خروج بدون حفظ')),
        FilledButton(key: const Key('leave_save'), onPressed: () => Navigator.pop(ctx, 'save'), child: const Text('حفظ')),
      ]),
    );
    if (what == 'save' && mounted) {
      await save();
      return !_changed;
    }
    return what == 'no';
  }

  Future<void> openOther({required bool blank}) async {
    if (!await _mayLeave() || !mounted) return;
    StoredFile? f;
    if (!blank) {
      final l = await pickStoredFiles(context, kinds: {FileKind.powerpoint}, multiple: false, title: 'اختر عرضاً تقديمياً');
      if (l.isEmpty || !mounted) return;
      f = l.first;
    }
    try {
      final b = f == null ? newDeck() : await File(f.path).readAsBytes();
      PptxPkg(b);
      if (!mounted) return;
      await Navigator.pushReplacement(context, MaterialPageRoute<void>(builder: (_) => PptxEditorScreen(bytes: b, name: f?.name ?? 'عرض جديد.pptx')));
    } catch (e) {
      if (mounted) _snack('تعذّر فتح الملف: ${friendlyError(e)}');
    }
  }

  // ───────────── العرض ─────────────

  Future<void> play({bool fromStart = false, bool presenter = false}) async {
    if (count == 0) return _snack('لا توجد شرائح');
    if (editing) endEdit();
    _commitNotes();
    _flush();
    final at = await Navigator.push<int>(
      context,
      PageRouteBuilder<int>(
        transitionDuration: const Duration(milliseconds: 150),
        pageBuilder: (_, __, ___) => SlideShowScreen(pkg: pkg, images: images, start: fromStart ? 0 : cur, presenter: presenter, loop: _loop),
        transitionsBuilder: (_, a, __, c) => FadeTransition(opacity: a, child: c),
      ),
    );
    if (at != null && mounted) go(at);
  }

  bool _loop = false;

  void setZoom(double z) => setState(() => zoom = z.clamp(0.4, 8.0));

  // ───────────── البحث ─────────────

  void runFind() {
    _hits = findSlides(pkg, _find.text);
    _hit = _hits.isEmpty ? -1 : math.max(0, _hits.indexWhere((h) => h.$1 >= cur));
    _goHit();
  }

  void nextHit(int d) {
    if (_hits.isEmpty) return runFind();
    _hit = (_hit + d) % _hits.length;
    _goHit();
  }

  void _goHit() {
    if (_hit < 0) {
      setState(() {});
      return;
    }
    final (i, b, x, y) = _hits[_hit];
    if (editing) endEdit();
    go(i);
    for (final s in shapes) {
      if (s.table != null) {
        for (final (r, row) in s.table!.rows.indexed) {
          for (final (c, cell) in row.indexed) {
            if (identical(child(cell.el, 'txBody'), b)) startEdit(s, cell: (r, c));
          }
        }
      } else if (identical(child(s.el, 'txBody'), b)) {
        startEdit(s);
      } else if (s.children.isNotEmpty) {
        void walk(PShape k) {
          if (identical(child(k.el, 'txBody'), b)) startEdit(k);
          k.children.forEach(walk);
        }

        s.children.forEach(walk);
      }
    }
    if (editing) selectText(x, y);
    setState(() {});
  }

  void replaceOne() {
    if (_hit < 0) return;
    final (_, b, x, y) = _hits[_hit];
    final at = _hit;
    if (editing) endEdit();
    if (op(() => replaceBodyText(b, bodyText(b).replaceRange(x, y, _repl.text)))) {
      _hits = findSlides(pkg, _find.text);
      _hit = _hits.isEmpty ? -1 : at % _hits.length;
      _goHit();
    }
  }

  void replaceAll() {
    if (_find.text.isEmpty) return;
    if (editing) endEdit();
    var n = 0;
    if (findSlides(pkg, _find.text).isEmpty) return _snack('لا توجد نتائج');
    if (op(() => n = replaceInSlides(pkg, _find.text, _repl.text), deck: true)) {
      _hits = const [];
      _hit = -1;
      _snack('استُبدلت ${showNumber(countAr(n, one: 'مرة واحدة', two: 'مرتان', few: 'مرات', many: 'مرة'))}');
    }
  }

  // ───────────── لوحة المفاتيح ─────────────

  KeyEventResult _onKey(FocusNode node, KeyEvent ev) {
    if (ev is KeyUpEvent) return KeyEventResult.ignored;
    final hk = HardwareKeyboard.instance, k = ev.logicalKey, ctrl = hk.isControlPressed && !hk.isAltPressed, shift = hk.isShiftPressed;
    if (k == LogicalKeyboardKey.f5) {
      play(fromStart: !shift);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.f12) {
      saveAsDialog();
      return KeyEventResult.handled;
    }
    final typing = editing && edFocus.hasFocus, mine = typing || _stageFocus.hasFocus;
    if (ctrl) {
      final all = <LogicalKeyboardKey, VoidCallback>{
        LogicalKeyboardKey.keyS: save,
        LogicalKeyboardKey.keyP: printDeck,
        LogicalKeyboardKey.keyF: () => setState(() => _search = !_search),
        LogicalKeyboardKey.keyH: () => setState(() => _search = true),
        LogicalKeyboardKey.keyN: () => openOther(blank: true),
        LogicalKeyboardKey.keyO: () => openOther(blank: false),
        LogicalKeyboardKey.keyM: addSlide,
      };
      final f = all[k] ??
          (!mine
              ? null
              : <LogicalKeyboardKey, VoidCallback>{
                  LogicalKeyboardKey.keyZ: shift ? redo : undo,
                  LogicalKeyboardKey.keyY: redo,
                  LogicalKeyboardKey.keyA: selectAll,
                  LogicalKeyboardKey.keyC: copySel,
                  LogicalKeyboardKey.keyX: () => copySel(cut: true),
                  LogicalKeyboardKey.keyV: () => paste(plain: shift),
                  LogicalKeyboardKey.keyD: duplicateSel,
                  LogicalKeyboardKey.keyG: shift ? ungroupSel : group,
                  LogicalKeyboardKey.keyB: toggleBold,
                  LogicalKeyboardKey.keyI: toggleItalic,
                  LogicalKeyboardKey.keyU: toggleUnderline,
                  LogicalKeyboardKey.keyK: linkDialog,
                  LogicalKeyboardKey.keyE: () => align('ctr'),
                  LogicalKeyboardKey.keyL: () => align('l'),
                  LogicalKeyboardKey.keyR: () => align('r'),
                  LogicalKeyboardKey.keyJ: () => align('just'),
                  LogicalKeyboardKey.bracketRight: () => growFont(1),
                  LogicalKeyboardKey.bracketLeft: () => growFont(-1),
                  LogicalKeyboardKey.equal: () => script(shift ? 1 : -1),
                  LogicalKeyboardKey.space: clearFormat,
                }[k]);
      if (f != null) {
        f();
        return KeyEventResult.handled;
      }
    }
    if (typing) return _textKey(k, ctrl, shift);
    if (!_stageFocus.hasFocus) return KeyEventResult.ignored;
    if (_onPane && count > 0) {
      if (k == LogicalKeyboardKey.arrowDown || k == LogicalKeyboardKey.arrowUp) {
        final to = (cur + (k == LogicalKeyboardKey.arrowDown ? 1 : -1)).clamp(0, count - 1);
        ctrl ? moveSlide(cur, to) : go(to);
        _onPane = true;
        return KeyEventResult.handled;
      }
    }
    final arrows = {LogicalKeyboardKey.arrowUp: (0, -1), LogicalKeyboardKey.arrowDown: (0, 1), LogicalKeyboardKey.arrowLeft: (-1, 0), LogicalKeyboardKey.arrowRight: (1, 0)}, d = arrows[k];
    if (d != null) {
      if (sel.isEmpty) {
        go(cur + (d.$1 < 0 || d.$2 > 0 ? 1 : -1));
      } else {
        final by = ctrl ? 1.0 : 7.0;
        moveSel(d.$1 * by, d.$2 * by);
      }
      return KeyEventResult.handled;
    }
    final keys = <LogicalKeyboardKey, VoidCallback>{
      LogicalKeyboardKey.delete: deleteSel,
      LogicalKeyboardKey.backspace: deleteSel,
      LogicalKeyboardKey.escape: () {
        painter != null ? setState(() => painter = null) : select(const []);
      },
      LogicalKeyboardKey.pageDown: () => go(cur + 1),
      LogicalKeyboardKey.pageUp: () => go(cur - 1),
      LogicalKeyboardKey.home: () => go(0),
      LogicalKeyboardKey.end: () => go(count - 1),
      LogicalKeyboardKey.tab: () {
        final l = shapes;
        if (l.isEmpty) return;
        final i = sel.isEmpty ? -1 : l.indexWhere((s) => s.el == sel.last);
        select([l[(i + (shift ? -1 : 1) + l.length) % l.length].el]);
      },
      LogicalKeyboardKey.enter: () => selected.length == 1 ? startEdit(selected.single) : null,
      LogicalKeyboardKey.f2: () => selected.length == 1 ? startEdit(selected.single) : null,
    }[k];
    if (keys != null) {
      keys();
      return KeyEventResult.handled;
    }
    // الكتابة مباشرة على شكل محدد
    final ch = ev.character ?? '';
    if (!ctrl && !hk.isAltPressed && ch.isNotEmpty && ch.codeUnitAt(0) >= 32 && selected.length == 1) {
      startEdit(selected.single);
      if (editing) insertText(ch);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  KeyEventResult _textKey(LogicalKeyboardKey k, bool ctrl, bool shift) {
    final spot = textSpot;
    if (spot == null || !ed.selection.isValid) return KeyEventResult.ignored;
    final (a, b) = range;
    final l = spot.layout, o = caret, len = ed.text.length;
    if (k == LogicalKeyboardKey.escape) {
      final e = editShape!;
      endEdit(keep: true);
      setState(() => sel = _alive(e) ? [e] : const []);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowLeft || k == LogicalKeyboardKey.arrowRight) {
      final fwd = (k == LogicalKeyboardKey.arrowLeft) == l.rtlAt(o);
      if (a != b && !shift) {
        setCaret(fwd ? b : a);
      } else if (ctrl) {
        setCaret(_wordEdge(o, fwd), extend: shift);
      } else {
        final ch = ed.text;
        var n = o + (fwd ? 1 : -1);
        // حرف من نصفين (رموز تعبيرية) يُعبر كاملاً
        if (n > 0 && n < len && ch.codeUnitAt(n) >= 0xDC00 && ch.codeUnitAt(n) <= 0xDFFF) n += fwd ? 1 : -1;
        setCaret(n, extend: shift);
      }
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowUp || k == LogicalKeyboardKey.arrowDown) {
      final x = _wantX ?? l.caret(o).left, n = l.vertical(o, k == LogicalKeyboardKey.arrowUp ? -1 : 1, x);
      if (n == null && cellA != null) {
        _nextCell(k == LogicalKeyboardKey.arrowUp ? -1 : 1, column: true);
      } else {
        setCaret(n ?? (k == LogicalKeyboardKey.arrowUp ? 0 : len), extend: shift);
        _wantX = x;
      }
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.home || k == LogicalKeyboardKey.end) {
      final (s, e) = ctrl ? (0, len) : l.line(o);
      setCaret(k == LogicalKeyboardKey.home ? s : e, extend: shift);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.tab) {
      if (cellA != null) {
        _nextCell(shift ? -1 : 1);
      } else if (shift) {
        level(-1);
      } else if (l.paragraph(o).$1 == o || a != b) {
        level(1);
      } else {
        insertText('\t');
      }
      return KeyEventResult.handled;
    }
    if (shift && (k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter)) {
      insertText('\u2028');
      return KeyEventResult.handled;
    }
    // المسح من أول فقرة لها علامة: يزيل العلامة أولاً ثم المستوى
    if (k == LogicalKeyboardKey.backspace && a == b && l.paragraph(o).$1 == o && l.paraAt(o).bullet != null) {
      paraText((p) => paraBullet(p, ''));
      return KeyEventResult.handled;
    }
    if (ctrl && k == LogicalKeyboardKey.backspace && a == b) {
      selectText(_wordEdge(o, false), o);
      insertText('');
      return KeyEventResult.handled;
    }
    if (ctrl && k == LogicalKeyboardKey.delete && a == b) {
      selectText(o, _wordEdge(o, true));
      insertText('');
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  int _wordEdge(int o, bool fwd) {
    final t = ed.text;
    bool sp(int i) => RegExp(r'\s').hasMatch(t[i]);
    if (fwd) {
      while (o < t.length && !sp(o)) {
        o++;
      }
      while (o < t.length && sp(o)) {
        o++;
      }
    } else {
      while (o > 0 && sp(o - 1)) {
        o--;
      }
      while (o > 0 && !sp(o - 1)) {
        o--;
      }
    }
    return o;
  }

  /// الخلية التالية أو السابقة، وبعد آخر خلية صف جديد كما في بوربوينت.
  void _nextCell(int d, {bool column = false}) {
    final s = shapeOf(editShape!)!, t = s.table!, list = [for (final (r, row) in t.rows.indexed) for (final (c, x) in row.indexed) if (!x.covered) (r, c)];
    if (column) {
      final r = cellA!.$1 + d;
      if (r < 0 || r >= t.rows.length) return;
      final to = list.contains((r, cellA!.$2)) ? (r, cellA!.$2) : null;
      if (to != null) startEdit(s, cell: to, caretAt: d > 0 ? 0 : null);
      return;
    }
    final i = list.indexOf(cellA!) + d;
    if (i < 0) return;
    if (i >= list.length) {
      op(() => tableRowAdd(s.el, t.rows.length - 1, below: true));
      return startEdit(shapeOf(s.el)!, cell: (t.rows.length, 0));
    }
    startEdit(s, cell: list[i]);
    selectText(0, ed.text.length);
  }

  // ───────────── البناء ─────────────

  @override
  Widget build(BuildContext context) {
    if (_pkg == null) return Scaffold(appBar: AppBar(title: const Text('محرر بوربوينت')), body: Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_err ?? 'تعذّر فتح الملف', textAlign: TextAlign.center))));
    final width = MediaQuery.sizeOf(context).width, narrow = width < 480, wide = width >= 760;
    if (_notes) _loadNotes();
    return PopScope(
      canPop: !_changed,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _mayLeave() && context.mounted) {
          _changed = false;
          Navigator.pop(context);
        }
      },
      child: Focus(
        onKeyEvent: _onKey,
        skipTraversal: true,
        child: Scaffold(
          appBar: AppBar(
            // الشاشة الضيقة: الاسم بلا صيغته، وإلا انقطع قبل أن يُقرأ
            title: Text(narrow ? name.replaceFirst(RegExp(r'\.[A-Za-z0-9]{1,5}$'), '') : prettyName(name), maxLines: 1, overflow: TextOverflow.ellipsis),
            actions: [
              OnBar(child: IconButton(key: const Key('ped_undo'), tooltip: 'تراجع', onPressed: _undo.isEmpty ? null : undo, icon: const Icon(Icons.undo_rounded))),
              if (!narrow) OnBar(child: IconButton(key: const Key('ped_redo'), tooltip: 'إعادة', onPressed: _redo.isEmpty ? null : redo, icon: const Icon(Icons.redo_rounded))),
              if (!narrow) IconButton(key: const Key('ped_search'), tooltip: 'بحث واستبدال', onPressed: () => setState(() => _search = !_search), icon: const Icon(Icons.search_rounded)),
              IconButton(key: const Key('ped_play'), tooltip: 'عرض من الشريحة الحالية', onPressed: play, icon: const Icon(Icons.slideshow_rounded)),
              if (!narrow) IconButton(key: const Key('ped_print'), tooltip: 'طباعة', onPressed: printDeck, icon: const Icon(Icons.print_rounded)),
              IconButton(key: const Key('ped_save'), tooltip: 'حفظ', onPressed: save, icon: const Icon(Icons.save_rounded)),
              if (narrow) EditorMore([(Icons.redo_rounded, 'إعادة', _redo.isEmpty ? null : redo), (Icons.search_rounded, 'بحث واستبدال', () => setState(() => _search = !_search)), (Icons.print_rounded, 'طباعة', printDeck), (Icons.save_as_rounded, 'حفظ باسم', saveAsDialog), (Icons.share_rounded, 'مشاركة', shareFile)]),
            ],
            bottom: TabBar(controller: _tabs, isScrollable: true, tabAlignment: TabAlignment.start, tabs: [for (final t in [..._tabNames, _selTitle]) Tab(text: t, height: 38)]),
          ),
          body: Column(children: [
            // الضغط على الأدوات لا يُخرج المؤشر من النص
            TextFieldTapRegion(
              child: ExcludeFocus(
                child: SizedBox(
                  height: RibbonBar.heightOf(context),
                  child: TabBarView(controller: _tabs, physics: const NeverScrollableScrollPhysics(), children: [
                    for (final f in [_fileBar, _homeBar, _insertBar, _designBar, _transBar, _animBar, _showBar, _reviewBar, _viewBar, _selBar]) Builder(builder: (_) => f()),
                  ]),
                ),
              ),
            ),
            const Divider(height: 1),
            if (_search) _searchBar(),
            Expanded(
              child: _sorter
                  ? _sorterView()
                  : (wide
                      ? Row(children: [SizedBox(width: 196, child: _paneView(false)), const VerticalDivider(width: 1), Expanded(child: _center())])
                      : Column(children: [Expanded(child: _center()), const Divider(height: 1), SizedBox(height: 88, child: _paneView(true))])),
            ),
            _statusBar(),
          ]),
        ),
      ),
    );
  }

  Widget _center() => Column(children: [
        Expanded(
          child: Focus(
            focusNode: _stageFocus,
            autofocus: true,
            child: count == 0
                ? Center(child: FilledButton.icon(key: const Key('ped_first'), onPressed: addSlide, icon: const Icon(Icons.add_rounded), label: const Text('إضافة شريحة')))
                : SlideStage(this, key: _stage),
          ),
        ),
        if (_notes && count > 0)
          Container(
            constraints: const BoxConstraints(maxHeight: 130, minHeight: 74),
            decoration: BoxDecoration(border: Border(top: BorderSide(color: Theme.of(context).colorScheme.outlineVariant))),
            child: TextField(
              key: const Key('ped_notes'),
              controller: _notesC,
              focusNode: _notesFocus,
              maxLines: null,
              minLines: 3,
              decoration: const InputDecoration(border: InputBorder.none, enabledBorder: InputBorder.none, focusedBorder: InputBorder.none, filled: false, contentPadding: EdgeInsets.all(12), hintText: 'اكتب ملاحظات المتحدث لهذه الشريحة…'),
            ),
          ),
      ]);

  Widget _thumb(int i, {required double width}) {
    final cs = Theme.of(context).colorScheme, on = picked.contains(i), h = width * page.height / page.width, hidden = pkg.hidden(i);
    final (trans, _, _) = transitionOf(pkg.xml(pkg.slides[i].path)!.rootElement);
    return Semantics(
      label: 'شريحة ${i + 1}',
      selected: on,
      child: GestureDetector(
        key: Key('thumb_$i'),
        behavior: HitTestBehavior.opaque,
        onTap: () => _tapThumb(i),
        onSecondaryTapUp: (d) => _slideMenu(i, d.globalPosition),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: width + 4,
            height: h + 4,
            decoration: BoxDecoration(border: Border.all(color: on ? cs.primary : cs.outlineVariant, width: on ? 2.5 : 1), borderRadius: BorderRadius.circular(5)),
            clipBehavior: Clip.antiAlias,
            child: Opacity(opacity: hidden ? 0.45 : 1, child: SlideView(slide: slideAt(i), size: page, images: images)),
          ),
          SizedBox(
            height: 18,
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Text(showNumber('${i + 1}'), style: TextStyle(fontSize: 11.5, height: 1.2, fontWeight: on ? FontWeight.w700 : null, color: on ? cs.primary : cs.onSurfaceVariant)),
              if (hidden) Padding(padding: const EdgeInsetsDirectional.only(start: 4), child: Icon(Icons.visibility_off_rounded, size: 13, color: cs.onSurfaceVariant)),
              if (trans.isNotEmpty || animsOf(pkg.xml(pkg.slides[i].path)!.rootElement).isNotEmpty) Padding(padding: const EdgeInsetsDirectional.only(start: 4), child: Icon(Icons.star_rounded, size: 13, color: cs.onSurfaceVariant)),
            ]),
          ),
        ]),
      ),
    );
  }

  void _tapThumb(int i) {
    final hk = HardwareKeyboard.instance, many = hk.isControlPressed, span = hk.isShiftPressed;
    if (many || span) {
      setState(() {
        if (span) {
          picked = {for (var k = math.min(cur, i); k <= math.max(cur, i); k++) k};
        } else {
          picked = picked.contains(i) && picked.length > 1 ? ({...picked}..remove(i)) : {...picked, i};
        }
      });
    } else {
      go(i, pane: true);
    }
    setState(() => _onPane = true);
    _stageFocus.requestFocus();
  }

  Widget _paneView(bool strip) => LayoutBuilder(builder: (context, box) {
        final cs = Theme.of(context).colorScheme;
        final w = strip ? (box.maxHeight - 34) * page.width / page.height : box.maxWidth - 34;
        _thumbExtent = strip ? w + 14 : w * page.height / page.width + 32;
        return ColoredBox(
          color: cs.surfaceContainerLow,
          child: ReorderableListView.builder(
            key: const Key('ped_pane'),
            scrollController: _pane,
            scrollDirection: strip ? Axis.horizontal : Axis.vertical,
            buildDefaultDragHandles: false,
            padding: const EdgeInsets.all(5),
            itemExtent: _thumbExtent,
            itemCount: count,
            onReorderItem: moveSlide,
            footer: strip ? Padding(padding: const EdgeInsets.symmetric(horizontal: 6), child: Center(child: IconButton(key: const Key('ped_add_strip'), tooltip: 'شريحة جديدة', onPressed: addSlide, icon: const Icon(Icons.add_box_outlined)))) : null,
            itemBuilder: (_, i) {
              final t = Center(child: _thumb(i, width: math.max(20, w)));
              return KeyedSubtree(key: ValueKey(pkg.slides[i].path), child: strip ? ReorderableDelayedDragStartListener(index: i, child: t) : ReorderableDragStartListener(index: i, child: t));
            },
          ),
        );
      });

  /// فارز الشرائح: كلها أمامك، والسحب يغيّر الترتيب.
  Widget _sorterView() => LayoutBuilder(builder: (context, box) {
        final w = box.maxWidth < 500 ? 150.0 : 220.0;
        return SingleChildScrollView(
          key: const Key('ped_sorter'),
          padding: const EdgeInsets.all(14),
          child: Wrap(spacing: 14, runSpacing: 10, children: [
            for (var i = 0; i < count; i++)
              DragTarget<int>(
                onWillAcceptWithDetails: (d) => d.data != i,
                onAcceptWithDetails: (d) => moveSlide(d.data, i),
                builder: (_, over, __) {
                  final t = GestureDetector(
                    onDoubleTap: () {
                      go(i, pane: true);
                      setState(() => _sorter = false);
                    },
                    child: _thumb(i, width: w),
                  );
                  return DecoratedBox(
                    decoration: BoxDecoration(borderRadius: BorderRadius.circular(8), color: over.isEmpty ? null : Theme.of(context).colorScheme.primaryContainer),
                    child: LongPressDraggable<int>(delay: const Duration(milliseconds: 180), data: i, feedback: Material(color: Colors.transparent, child: Opacity(opacity: 0.8, child: _thumb(i, width: w))), child: t),
                  );
                },
              ),
          ]),
        );
      });

  String get _selTitle => switch (selected.firstOrNull?.kind) {
        null => 'الشريحة',
        PKind.table => 'الجدول',
        PKind.picture => 'الصورة',
        PKind.chart => 'الرسم البياني',
        PKind.group => 'المجموعة',
        PKind.line => 'الخط',
        _ => 'الشكل',
      };

  Widget _searchBar() => EditorSearchBar(
        find: [
          Expanded(child: SearchBox(compact: true, fieldKey: const Key('find_field'), controller: _find, hint: 'ابحث في الشرائح', onChanged: (_) => setState(() {}), onSubmitted: (_) => runFind())),
          const SizedBox(width: 6),
          Text(_hits.isEmpty ? '' : '${_hit + 1}/${_hits.length}', key: const Key('find_count')),
          IconButton(key: const Key('find_prev'), tooltip: 'السابق', onPressed: _hits.isEmpty ? null : () => nextHit(-1), icon: const Icon(Icons.keyboard_arrow_up_rounded)),
          IconButton(key: const Key('find_next'), tooltip: 'التالي', onPressed: _hits.isEmpty ? runFind : () => nextHit(1), icon: const Icon(Icons.keyboard_arrow_down_rounded)),
        ],
        replace: [
          Expanded(child: TextField(key: const Key('repl_field'), controller: _repl, decoration: const InputDecoration(isDense: true, hintText: 'استبدل بـ…'))),
          TextButton(key: const Key('repl_one'), onPressed: _hits.isEmpty ? null : replaceOne, child: const Text('استبدال')),
          TextButton(key: const Key('repl_all'), onPressed: _find.text.isEmpty ? null : replaceAll, child: const Text('الكل')),
        ],
      );

  String hintOf(PShape s) => switch (s.ph) { 'title' || 'ctrTitle' => 'انقر لإضافة عنوان', 'subTitle' => 'انقر لإضافة عنوان فرعي', 'pic' => 'انقر لإضافة صورة', _ => 'انقر لإضافة نص' };
}
