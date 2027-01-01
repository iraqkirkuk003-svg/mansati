import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart' show Clipboard, ClipboardData, HardwareKeyboard, KeyEvent, KeyUpEvent, LogicalKeyboardKey;
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:xml/xml.dart';

import '../../core/archive/archive_text.dart' show showNumber, westernDigits;
import '../../core/ar_text.dart';
import '../../core/convert/fonts.dart' show wordLayout;
import '../../core/draw/chart_draw.dart' show roundRectPoints, shapePoints;
import '../../core/errors.dart';
import '../../core/excel/excel_chart.dart' show ChartKind;
import '../../core/file_kind.dart';
import '../../core/file_store.dart';
import '../../core/word/docx_model.dart';
import '../../core/word/docx_pkg.dart';
import '../../core/word/word_compose.dart' show WDocSpec, WPara, buildComposedDocx;
import '../../core/word/word_export.dart';
import '../../core/word/word_ops.dart';
import '../../theme.dart' show uiFont;
import '../common/editor_forms.dart' show pickSymbol;
import '../common/output.dart';
import '../common/pick.dart';
import '../common/ribbon.dart';
import '../print/print_options_screen.dart' show printBytes;
import 'drawing_screen.dart';
import 'rich_para_controller.dart';
import '../common/search_box.dart';
import '../fill/fill_screen.dart' show FillScreen;
import '../reader/reader_screen.dart' show shareStoredFile;
import '../reader/viewers.dart' show PdfFileView;
import '../word_tools/word_tools_screen.dart' show proofreadDocx;
import '../common/ui.dart' show OnBar;
import '../common/danger.dart';

part 'word_dialogs.dart';
part 'word_tabs.dart';

/// أنواع الخطوط المعروضة (يُكتب الاسم في الملف كما هو).
const editorFonts = ['Arial', 'Times New Roman', 'Calibri', 'Simplified Arabic', 'Traditional Arabic', 'Sakkal Majalla', 'Tahoma', 'Noto Naskh Arabic', 'Amiri', 'Courier New'];
const editorSizes = <double>[8, 9, 10, 11, 12, 14, 16, 18, 20, 24, 28, 32, 36, 48, 72];

/// لوحة الألوان (مثل وورد).
const paletteHex = [
  '000000', '404040', '808080', 'BFBFBF', 'FFFFFF', 'C00000', 'FF0000', 'FFC000', 'FFFF00', '92D050', //
  '00B050', '00B0F0', '0070C0', '002060', '7030A0', 'F4B183', 'FFE699', 'C5E0B4', 'BDD7EE', 'D9D2E9', //
];

const twPerCm = 567.0;

/// فتح محرر وورد لملف مخزّن، أو مستند جديد فارغ.
Future<void> openWordEditor(BuildContext context, {StoredFile? file}) async {
  final Uint8List bytes;
  final String name;
  if (file == null) {
    bytes = buildComposedDocx(const WDocSpec(blocks: [WPara('')]));
    name = 'مستند جديد.docx';
  } else {
    bytes = await File(file.path).readAsBytes();
    name = file.name;
  }
  if (!context.mounted) return;
  await Navigator.push(context, MaterialPageRoute(builder: (_) => WordEditorScreen(bytes: bytes, name: name)));
}

/// حالة للتراجع: الملف (يتبدّل بعد عمليات المستند كله)، والكتل، وحدود الصفحة، ومكان المؤشر.
typedef _Snap = (WordDoc, List<EBlock>, PageBorder?, bool, EdPos);

/// ما نُسخ من المحرر بتنسيقه. إذا نسخ المستخدم شيئاً آخر بعده يُلصق ذاك كنص.
class _WordClip {
  static List<EBlock> blocks = const [];
  static String text = '';

  /// المستند الذي نُسخ منه: الصور والحقول تُلصق داخله فقط (علاقاتها فيه).
  static Object? from;

  /// جزء من فقرة، لا فقرات كاملة.
  static bool inline = false;
}

/// صورة جاهزة للمستند: اتجاهها صحيح، وأكبر بُعد 1800 بكسل (يبقى الملف صغيراً). null إذا الصيغة غير مدعومة.
Uint8List? preparePicture(Uint8List raw) {
  var im = img.decodeImage(raw);
  if (im == null) return null;
  im = img.bakeOrientation(im);
  const max = 1800;
  if (im.width > max || im.height > max) {
    im = im.width >= im.height ? img.copyResize(im, width: max, interpolation: img.Interpolation.average) : img.copyResize(im, height: max, interpolation: img.Interpolation.average);
  }
  return im.hasAlpha ? img.encodePng(im) : img.encodeJpg(im, quality: 88);
}

/// موقع المؤشر: الكتلة، والخلية (للجداول، بالترتيب)، والفقرة داخل الخلية.
class EdPos {
  const EdPos(this.block, {this.cell = -1, this.para = 0});
  final int block, cell, para;
}

class WordEditorScreen extends StatefulWidget {
  const WordEditorScreen({super.key, required this.bytes, required this.name});
  final Uint8List bytes;
  final String name;

  @override
  State<WordEditorScreen> createState() => WordEditorScreenState();
}

class WordEditorScreenState extends State<WordEditorScreen> with SingleTickerProviderStateMixin {
  static const tabNames = ['ملف', 'الصفحة الرئيسية', 'إدراج', 'تصميم', 'تخطيط', 'مراجع', 'مراسلات', 'مراجعة', 'عرض'];
  late final _tabs = TabController(length: tabNames.length + 1, initialIndex: 1, vsync: this);
  late String name = widget.name;

  /// الملف المحفوظ من هذه الجلسة: الحفظ التالي فوقه.
  StoredFile? _saved;
  final Object _session = Object();
  WordDoc? doc;
  String? _err;
  List<EBlock> get blocks => doc!.blocks;

  final _ctrls = LinkedHashMap<EPara, RichParaController>.identity();
  final _focus = LinkedHashMap<EPara, FocusNode>.identity();
  final _keys = LinkedHashMap<Object, GlobalKey>.identity();
  final _scroll = ScrollController();
  EdPos _pos = const EdPos(0);
  bool _ruler = true;
  bool _search = false;
  bool _changed = false;
  double zoom = 1;
  bool _marksOn = false;
  bool _navOpen = false;

  /// كتل محددة معاً (من، إلى): التنسيق والنسخ والحذف عليها كلها. [_extend] اللمس يمدّ التحديد.
  (int, int)? _multi;
  bool _extend = false;

  /// التركيز أثناء تحديد عدة فقرات (لا حقل كتابة): اختصارات النسخ والحذف والأسهم تصل إليه.
  final _pageFocus = FocusNode(debugLabel: 'صفحة وورد');

  /// نسخ التنسيق (الفرشاة): شكل الحروف والفقرة.
  (RStyle, PStyle)? _brush;

  /// التعقّب: المستند كما كان عند تشغيله.
  Uint8List? _trackBase;
  /// اسم المعلّق (يبقى لهذه الجلسة)، وعدد الكلمات محسوباً مرة لكل تغيير.
  String? _author;
  ({int words, int chars, int solid, int paras}) _count = (words: 0, chars: 0, solid: 0, paras: 0);
  Timer? _countTimer;
  HeadFoot _head = const HeadFoot(), _foot = const HeadFoot();
  String? _pageColor, _water;

  // الصفحات كما تُطبع
  int _version = 0, _laidOut = -1, _pages = 0;
  List<int> _blockPages = const [];
  Timer? _layoutTimer;
  bool _layingOut = false, _slowLayout = false;

  // التراجع: نسخ كاملة من الكتل
  final _undo = <_Snap>[];
  final _redo = <_Snap>[];
  Timer? _typingSnap;
  bool _typingOpen = false;

  final _find = TextEditingController();
  final _repl = TextEditingController();
  List<(int, int, int, int)> _hits = const [];
  int _hit = -1;

  @override
  void initState() {
    super.initState();
    try {
      doc = WordDoc.parse(widget.bytes);
      _count = countWords(blocks);
      _readParts();
      if (isTracking(doc!.pkg)) _trackBase = widget.bytes;
      _touch();
    } catch (e) {
      _err = friendlyError(e);
    }
  }

  @override
  void dispose() {
    _typingSnap?.cancel();
    _layoutTimer?.cancel();
    _countTimer?.cancel();
    _tabs.dispose();
    for (final c in _ctrls.values) {
      c.dispose();
    }
    for (final f in _focus.values) {
      f.dispose();
    }
    _pageFocus.dispose();
    _scroll.dispose();
    _find.dispose();
    _repl.dispose();
    super.dispose();
  }

  // ---------------- التراجع ----------------

  _Snap _state() => (doc!, [for (final b in blocks) b.copy()], doc!.pageBorder, doc!.pageBorderChanged, _pos);

  void snapshot() => _push(_state());

  void _push(_Snap s) {
    _marksOld = true;
    _typingSnap?.cancel();
    _typingOpen = false;
    _undo.add(s);
    if (_undo.length > 80) _undo.removeAt(0);
    _redo.clear();
    _changed = true;
    _touch();
  }

  /// المستند تغيّر: عدد الصفحات يُحسب من جديد بعد توقف الكتابة.
  void _touch() {
    _version++;
    _countTimer?.cancel();
    _countTimer = Timer(const Duration(milliseconds: 350), () {
      if (mounted && doc != null) setState(() => _count = countWords(blocks));
    });
    _layoutTimer?.cancel();
    if (!_slowLayout) _layoutTimer = Timer(const Duration(milliseconds: 1500), _layoutNow);
  }

  /// يحسب الصفحات بخيط منفصل (نفس محرك الطباعة).
  Future<void> _layoutNow() async {
    if (!mounted || _layingOut || _laidOut == _version) return;
    setState(() => _layingOut = true);
    final v = _version, w = Stopwatch()..start();
    try {
      final r = await wordLayout(buildBytes());
      _slowLayout = w.elapsedMilliseconds > 5000;
      if (!mounted) return;
      setState(() {
        _pages = r.pages;
        _blockPages = r.blockPages;
        _laidOut = v;
      });
    } catch (_) {
      // عدد الصفحات معلومة إضافية: فشلها لا يعطل التحرير
    } finally {
      if (mounted) {
        setState(() => _layingOut = false);
        if (_version != v && !_slowLayout) _touch();
      }
    }
  }

  /// يبدّل المستند المعروض (بعد عملية على الملف كله أو تراجع عنها).
  void _clearFields() {
    for (final c in _ctrls.values) {
      c.dispose();
    }
    _ctrls.clear();
    for (final f in _focus.values) {
      f.dispose();
    }
    _focus.clear();
    _keys.clear();
  }

  void _readParts() {
    final p = doc!.pkg;
    _head = readHeadFoot(p, true);
    _foot = readHeadFoot(p, false);
    _pageColor = pageColorOf(p);
    _water = watermarkText(p);
  }

  /// عملية على ملف المستند كله (إعداد الصفحة، حاشية، علامة مائية…): خطوة تراجع واحدة. ترجع false إذا تعذّرت.
  bool docOp(void Function(DocxPkg pkg) f, {EdPos? pos}) {
    final before = _state(), at = pos ?? _pos;
    final sel = currentCtrl?.range ?? (0, 0);
    try {
      final pkg = DocxPkg(buildBytes());
      f(pkg);
      final next = WordDoc.parse(pkg.save());
      _push(before);
      _clearFields();
      setState(() {
        doc = next;
        _pos = at.block < blocks.length ? at : EdPos(blocks.length - 1);
        _multi = null;
        _hits = const [];
        _hit = -1;
        _readParts();
      });
      if (current case final p? when pos == null) _focusPara(p, sel.$1, end: sel.$2);
      return true;
    } catch (e) {
      _snack(friendlyError(e));
      return false;
    }
  }

  void _snack(String t) => messengerOf(mounted ? context : null)
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(t)));

  void _typingSnapshot() {
    if (!_typingOpen) {
      snapshot();
      _typingOpen = true;
    }
    _typingSnap?.cancel();
    _typingSnap = Timer(const Duration(milliseconds: 900), () => _typingOpen = false);
  }

  void _restore(_Snap s) {
    _clearFields();
    _marksOld = true;
    setState(() {
      doc = s.$1;
      doc!.blocks = s.$2;
      doc!.pageBorder = s.$3;
      doc!.pageBorderChanged = s.$4;
      _pos = s.$5.block < blocks.length ? s.$5 : EdPos(blocks.length - 1);
      _multi = null;
      _changed = true;
      _readParts();
      _typingOpen = false;
      _hits = const [];
      _hit = -1;
    });
    _touch();
  }

  void undo() {
    if (_undo.isEmpty) return;
    _redo.add(_state());
    _restore(_undo.removeLast());
  }

  void redo() {
    if (_redo.isEmpty) return;
    _undo.add(_state());
    _restore(_redo.removeLast());
  }

  // ---------------- الفقرة الحالية ----------------

  EPara? paraAt(EdPos p) {
    if (p.block < 0 || p.block >= blocks.length) return null;
    final b = blocks[p.block];
    return switch (b) {
      EPara() => b,
      ETextBox() => b.para,
      ETable() => () {
          final cells = [for (final r in b.rows) ...r];
          if (p.cell < 0 || p.cell >= cells.length) return null;
          final ps = cells[p.cell].paras;
          return p.para < ps.length ? ps[p.para] : null;
        }(),
      _ => null,
    };
  }

  EPara? get current => paraAt(_pos);
  RichParaController? get currentCtrl => current == null ? null : _ctrls[current!];

  RichParaController ctrl(EPara p) => _ctrls[p] ??= RichParaController(p, doc: doc!, lead: () => _lead(p), scale: () => ptScale * zoom, onBefore: (_) => _typingSnapshot(), onEnter: _onEnter, onJoinPrev: _onJoinPrev, onEdited: _onEdited, onSelect: (_) {
        if (mounted) setState(() => _multi = null);
      });
  FocusNode node(EPara p) => _focus[p] ??= FocusNode();

  EdPos? _posOf(EPara p) {
    for (var i = 0; i < blocks.length; i++) {
      final b = blocks[i];
      if (b is EPara && identical(b, p)) return EdPos(i);
      if (b is ETextBox && identical(b.para, p)) return EdPos(i);
      if (b is ETable) {
        var k = 0;
        for (final r in b.rows) {
          for (final c in r) {
            final j = c.paras.indexWhere((x) => identical(x, p));
            if (j >= 0) return EdPos(i, cell: k, para: j);
            k++;
          }
        }
      }
    }
    return null;
  }

  void _markContainer(EdPos p) {
    if (p.block < blocks.length) blocks[p.block].dirty = true;
  }

  void _onEdited(RichParaController c) {
    final p = _posOf(c.para);
    if (p != null) _markContainer(p);
    _changed = true;
    _multi = null;
    _touch();
    setState(() {});
  }

  void _focusPara(EPara p, int offset, {int? end}) {
    final pos = _posOf(p);
    if (pos == null) return;
    // الفقرة تصير نشطة أولاً (خلايا الجدول غير النشطة نص ثابت)، وبعد بنائها يدخل المؤشر
    setState(() => _pos = pos);
    // نافذة أُغلقت للتو ترجّع المؤشر للفقرة القديمة: نتجاهلها حتى لا يخرج المؤشر من المكان الجديد
    _want = p;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final c = ctrl(p);
      c.selectRange(offset.clamp(0, p.text.length), (end ?? offset).clamp(0, p.text.length));
      node(p).requestFocus();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (identical(_want, p)) _want = null;
      });
      WidgetsBinding.instance.scheduleFrame();
    });
  }

  EPara? _want;

  void _onEnter(RichParaController c, List<int> cuts) {
    final pos = _posOf(c.para);
    if (pos == null) return;
    // الحالة قبل Enter محفوظة (onBefore)، والكتابة بعده خطوة تراجع مستقلة
    _typingSnap?.cancel();
    _typingOpen = false;
    final blk = blocks[pos.block];
    if (cuts.length == 1 && c.para.text.isEmpty && c.para.p.list != PList.none) {
      // Enter في بند فارغ ينهي القائمة
      c.para
        ..p = c.para.p.copyWith(list: PList.none, indStart: 0, firstLine: 0)
        ..dirty = true;
      _markContainer(pos);
      c.sync(sel: const TextSelection.collapsed(offset: 1));
      setState(() {});
      return;
    }
    if (blk is ETextBox) {
      // مربع النص فقرة واحدة: السطر الجديد داخل نفس الفقرة
      for (final cut in cuts.reversed) {
        final t = c.para.text;
        applyTextChange(c.para, t, t.replaceRange(cut, cut, '\u2028'));
      }
      blk.dirty = true;
      c.sync(sel: TextSelection.collapsed(offset: cuts.last + cuts.length + 1));
      setState(() {});
      return;
    }
    EPara? last;
    for (final cut in cuts.reversed) {
      final (a, b) = splitPara(c.para, cut);
      c.para
        ..segs = a.segs
        ..basePr = a.basePr
        ..dirty = true;
      last ??= b;
      if (blk is ETable) {
        [for (final r in blk.rows) ...r][pos.cell].paras.insert(pos.para + 1, b);
        blk.dirty = true;
      } else {
        blocks.insert(pos.block + 1, b);
      }
    }
    c.sync(sel: TextSelection.collapsed(offset: c.para.text.length + 1));
    setState(() {});
    _focusPara(last!, 0);
  }

  void _onJoinPrev(RichParaController c) {
    final pos = _posOf(c.para);
    if (pos == null) return;
    final blk = blocks[pos.block];
    if (blk is ETable) {
      if (pos.para == 0) return;
      final cell = [for (final r in blk.rows) ...r][pos.cell];
      final prev = cell.paras[pos.para - 1];
      snapshot();
      final at = prev.text.length;
      final j = joinParas(prev, c.para);
      prev
        ..segs = j.segs
        ..dirty = true;
      setState(() {
        cell.paras.removeAt(pos.para);
        blk.dirty = true;
      });
      ctrl(prev).sync();
      _focusPara(prev, at);
      return;
    }
    if (blk is! EPara || pos.block == 0) return;
    final prevB = blocks[pos.block - 1];
    if (prevB is EPara) {
      snapshot();
      final at = prevB.text.length;
      final j = joinParas(prevB, c.para);
      prevB
        ..segs = j.segs
        ..basePr = j.basePr
        ..dirty = true;
      setState(() => blocks.removeAt(pos.block));
      ctrl(prevB).sync();
      _focusPara(prevB, at);
    } else if (c.para.text.isEmpty) {
      snapshot();
      setState(() {
        blocks.removeAt(pos.block);
        _pos = EdPos(pos.block - 1);
      });
    }
  }

  // ---------------- التنسيق ----------------

  /// يطبق [f] على التحديد، أو على الكتابة القادمة إذا لا تحديد.
  void styleSel(RStyle Function(RStyle) f) {
    if (_multi != null) {
      snapshot();
      for (final p in selectedParas()) {
        styleRange(p, 0, p.text.length, f);
        if (p.text.isEmpty) p.segs = [RSeg('', f(p.segs.first.style))];
        p.dirty = true;
      }
      _afterMulti();
      return;
    }
    final p = current, c = currentCtrl;
    if (p == null || c == null) return;
    final (a, b) = c.range;
    if (a == b) {
      c.typing = f(c.typing ?? styleAt(p, a));
      setState(() {});
      return;
    }
    snapshot();
    final sel = c.selection;
    styleRange(p, a, b, f);
    _markContainer(_pos);
    c.sync(sel: sel);
    setState(() {});
  }

  RStyle get curStyle {
    final p = current, c = currentCtrl;
    if (p == null || c == null) return const RStyle();
    final (a, b) = c.range;
    if (a == b) return c.typing ?? styleAt(p, a);
    return styleAt(p, a + 1);
  }

  void paraStyle(PStyle Function(PStyle) f) {
    if (_multi != null) {
      snapshot();
      for (final p in selectedParas()) {
        p
          ..p = f(p.p)
          ..dirty = true;
      }
      _afterMulti();
      return;
    }
    final p = current;
    if (p == null) return;
    snapshot();
    setState(() {
      p.p = f(p.p);
      p.dirty = true;
      _markContainer(_pos);
    });
  }

  /// فقرات التحديد المتعدد (بما فيها فقرات الجداول)، أو الفقرة الحالية.
  List<EPara> selectedParas() {
    final m = _multi;
    if (m == null) return [if (current case final p?) p];
    return [
      for (var i = m.$1; i <= m.$2 && i < blocks.length; i++)
        ...switch (blocks[i]) { final EPara p => [p], final ETable t => tableParas(t), final ETextBox b => [b.para], _ => const <EPara>[] },
    ];
  }

  void _afterMulti() {
    final m = _multi!;
    for (var i = m.$1; i <= m.$2 && i < blocks.length; i++) {
      if (blocks[i] is! EImage) blocks[i].dirty = true;
    }
    for (final p in selectedParas()) {
      _ctrls[p]?.sync();
    }
    setState(() {});
  }

  /// هل التنسيق ظاهر فعلاً (من الجزء نفسه أو من نمط فقرته).
  bool get boldNow {
    final s = curStyle;
    return s.bold || (doc!.styleLook(current?.p.styleId).bold && !s.offBold);
  }

  bool get italicNow {
    final s = curStyle;
    return s.italic || (doc!.styleLook(current?.p.styleId).italic && !s.offItalic);
  }

  void toggleBold() {
    final on = boldNow;
    styleSel((x) => on ? x.copyWith(bold: false, offBold: doc!.styleLook(current?.p.styleId).bold) : x.copyWith(bold: true));
  }

  void toggleItalic() {
    final on = italicNow;
    styleSel((x) => on ? x.copyWith(italic: false, offItalic: doc!.styleLook(current?.p.styleId).italic) : x.copyWith(italic: true));
  }

  Future<String?> pickColor(String title, {bool allowNone = true, String? now}) => pickHexColor(context, title, paletteHex, allowNone: allowNone, current: now);

  // ---------------- الإدراج ----------------

  int get _insertAt => (_pos.block + 1).clamp(0, blocks.length);

  void insertBlock(EBlock b) {
    snapshot();
    setState(() {
      final at = _insertAt;
      blocks.insert(at, b);
      // فقرة فارغة بعد الكائن حتى يكمل الكتابة
      if (b is! EPara && (at + 1 >= blocks.length || blocks[at + 1] is! EPara)) blocks.insert(at + 1, EPara.empty(p: PStyle(rtl: doc!.rtlDefault)));
      _pos = EdPos(at);
    });
    if (b is EPara) _focusPara(b, 0);
    if (b is ETable) _focusPara(b.rows.first.first.paras.first, 0);
    if (b is EImage) _tabs.animateTo(tabNames.length);
    if (b is ETextBox) _focusPara(b.para, 0);
  }

  Future<void> insertTable() async {
    var rows = 3, cols = 3;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: const Text('إدراج جدول'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            for (final (label, get, put) in [('الصفوف', () => rows, (int v) => rows = v), ('الأعمدة', () => cols, (int v) => cols = v)])
              Row(children: [
                Expanded(child: Text(label)),
                IconButton(onPressed: get() > 1 ? () => set(() => put(get() - 1)) : null, icon: const Icon(Icons.remove_rounded)),
                Text(showNumber('${get()}'), key: Key('tbl_$label')),
                IconButton(key: Key('tbl_${label}_add'), onPressed: get() < 30 ? () => set(() => put(get() + 1)) : null, icon: const Icon(Icons.add_rounded)),
              ]),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            FilledButton(key: const Key('tbl_ok'), onPressed: () => Navigator.pop(ctx, true), child: const Text('إدراج')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final rtl = doc!.rtlDefault;
    insertBlock(ETable([
      for (var r = 0; r < rows; r++) [for (var c = 0; c < cols; c++) ECell([EPara.empty(p: PStyle(rtl: rtl), st: RStyle(bold: r == 0))], shade: r == 0 ? 'D9E2F3' : null)],
    ], rtl: rtl)
      ..dirty = true);
  }

  void insertTextBox() => insertBlock(ETextBox(EPara.empty(p: PStyle(rtl: doc!.rtlDefault, align: PAlign.center)))..dirty = true);

  Future<void> insertDrawing({EImage? edit}) async {
    final r = await Navigator.push<DrawingResult>(context, MaterialPageRoute(builder: (_) => DrawingScreen(initial: edit?.strokes as List<InkStroke>?)));
    if (r == null || !mounted) return;
    if (edit != null) {
      snapshot();
      setState(() => blocks[_pos.block] = EImage(r.png, widthCm: edit.widthCm, align: edit.align, strokes: r.strokes));
      return;
    }
    insertBlock(EImage(r.png, widthCm: 8, strokes: r.strokes));
  }

  Future<void> insertPicture() async {
    try {
      final x = await ImagePicker().pickImage(source: ImageSource.gallery);
      if (x == null || !mounted) return;
      final raw = await x.readAsBytes();
      final data = await compute(preparePicture, raw);
      if (!mounted) return;
      if (data == null) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('صيغة الصورة غير مدعومة. استخدم JPG أو PNG.')));
        return;
      }
      insertBlock(EImage(data, widthCm: 12));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذّر إدراج الصورة: ${friendlyError(e)}')));
    }
  }

  void insertPageBreak() {
    final br = EPara([RSeg(objChar, const RStyle(), obj: WordDoc.parseEl('<w:r><w:br w:type="page"/></w:r>'))], const PStyle())..dirty = true;
    insertBlock(br);
  }

  void deleteCurrentBlock() {
    if (blocks.length <= 1) return;
    snapshot();
    setState(() {
      blocks.removeAt(_pos.block);
      _pos = EdPos((_pos.block - 1).clamp(0, blocks.length - 1));
    });
    if (current case final p?) _focusPara(p, p.text.length);
  }

  // ---------------- الجداول ----------------

  (ETable, int, int)? get _cell {
    final b = _pos.block < blocks.length ? blocks[_pos.block] : null;
    if (b is! ETable || _pos.cell < 0) return null;
    var k = 0;
    for (var r = 0; r < b.rows.length; r++) {
      for (var c = 0; c < b.rows[r].length; c++) {
        if (k++ == _pos.cell) return (b, r, c);
      }
    }
    return null;
  }

  /// عملية على بنية الجدول، والمؤشر يبقى في خلية قريبة.
  void tableOp(void Function(ETable t, int r, int g) f) {
    final x = _cell;
    if (x == null) return;
    snapshot();
    final (t, r, c) = x;
    final g = gridStart(t.rows[r], c);
    setState(() {
      f(t, r, g);
      final nr = r.clamp(0, t.rows.length - 1);
      final at = cellAtGrid(t.rows[nr], g.clamp(0, t.cols - 1));
      _pos = EdPos(_pos.block, cell: t.rows.take(nr).fold(0, (a, e) => a + e.length) + (at?.$1 ?? 0));
    });
    // الخلية القديمة لم تعد حقل كتابة: بلا هذا يرجع المؤشر لفقرة خارج الجدول وتختفي أدواته
    if (current case final p?) _focusPara(p, p.text.length);
  }

  void addRow(bool below) => tableOp((t, r, g) => tableInsertRow(t, below ? r + 1 : r, r));
  void addCol(bool after) => tableOp((t, r, g) {
        final cell = t.rows[r][cellAtGrid(t.rows[r], g)!.$1];
        tableInsertCol(t, after ? g + cell.span : g, g);
      });
  void delRow() => tableOp((t, r, g) => tableDeleteRow(t, r));
  void delCol() => tableOp((t, r, g) => tableDeleteCol(t, g));

  Future<void> shadeCell() async {
    final x = _cell;
    if (x == null) return;
    final h = await pickColor('تظليل الخلية');
    if (h == null) return;
    snapshot();
    if (mounted) setState(() {
      x.$1.rows[x.$2][x.$3].shade = h.isEmpty ? null : h;
      x.$1.dirty = true;
    });
  }

  // ---------------- الحفظ ----------------

  Uint8List buildBytes() {
    for (final b in blocks) {
      if (b is ETable && tableParas(b).any((p) => p.dirty)) b.dirty = true;
      if (b is ETextBox && b.para.dirty) b.dirty = true;
    }
    return doc!.save();
  }

  /// الملف كما يُحفظ: ومعه التعديلات المتعقّبة إذا كان التعقّب مشغّلاً.
  Uint8List finalBytes() {
    final b = buildBytes(), base = _trackBase;
    if (base == null) return b;
    final now = DocxPkg(b), skipped = markChanges(DocxPkg(base), now, author);
    setTracking(now, true);
    if (skipped > 0) _snack('حُفظ ${countAr(skipped, one: 'تغيير واحد', two: 'تغييران', few: 'تغييرات', many: 'تغييراً')} بلا علامة تعقّب (صور أو حقول أو بنية جدول)');
    return now.save();
  }

  /// اسم كاتب التعليقات والتعديلات.
  String get author {
    final a = propsOf(doc!.pkg)['lastModifiedBy'] ?? '';
    return a.isNotEmpty && a != 'python-docx' ? a : 'نيكسا';
  }

  /// أول حفظ ينشئ نسخة «(معدّل)»، وما بعده يحفظ فوقها. الملف الأصلي لا يتغير.
  Future<void> save() async {
    try {
      final b = finalBytes();
      final store = await FileStore.instance();
      if (!mounted) return;
      final had = _saved == null ? null : store.files.where((f) => f.id == _saved!.id).firstOrNull;
      if (had != null) {
        _saved = await store.overwrite(had, b);
        if (mounted) _snack('حُفظ في «${prettyName(had.name)}»');
      } else {
        final out = await deliverOutputs(context, [('${widget.name == name ? editedName(name) : baseName(name)}.docx', b)], op: 'تحرير مستند وورد', changes: ['${counted(blocks.length, 'عنصر')}']);
        _saved = out.firstOrNull;
      }
      // إعادة البناء ضرورية: وإلا يبقى سؤال «تغييرات غير محفوظة» عند الخروج بعد الحفظ
      if (mounted) setState(() => _changed = false);
    } catch (e) {
      if (mounted) _snack('تعذّر الحفظ: ${friendlyError(e)}');
    }
  }

  /// محتوى المستند بالصيغة [ext].
  Future<Uint8List> exportAs(String ext, String title) async {
    final b = finalBytes();
    return switch (ext) {
      'dotx' => wordToTemplate(b),
      'pdf' => (await wordLayout(b)).pdf,
      'html' => Uint8List.fromList(utf8.encode(wordToHtml(WordDoc.parse(b), title))),
      'rtf' => wordToRtf(WordDoc.parse(b)),
      'txt' => Uint8List.fromList([0xEF, 0xBB, 0xBF, ...utf8.encode(wordToText(WordDoc.parse(b)).replaceAll('\n', '\r\n'))]),
      _ => b,
    };
  }

  Future<void> shareFile() async {
    await save();
    final f = _saved;
    if (f != null && mounted) await shareStoredFile(context, f);
  }

  Future<bool> _mayLeave() async {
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

  /// يستبدل المحرر بمستند آخر (جديد أو من الجهاز) بعد السؤال عن غير المحفوظ.
  Future<void> openOther({required bool blank}) async {
    if (!await _mayLeave() || !mounted) return;
    StoredFile? f;
    if (!blank) {
      final l = await pickStoredFiles(context, kinds: {FileKind.word}, multiple: false, title: 'اختر مستند وورد');
      if (l.isEmpty || !mounted) return;
      f = l.first;
    }
    try {
      final b = f == null ? buildComposedDocx(const WDocSpec(blocks: [WPara('')])) : await File(f.path).readAsBytes();
      WordDoc.parse(b);
      if (!mounted) return;
      await Navigator.pushReplacement(context, MaterialPageRoute<void>(builder: (_) => WordEditorScreen(bytes: b, name: f?.name ?? 'مستند جديد.docx')));
    } catch (e) {
      if (mounted) _snack('تعذّر فتح الملف: ${friendlyError(e)}');
    }
  }

  /// طباعة المستند بحالته الحالية، أو النص المحدد.
  Future<void> printDoc() async {
    final p = current, c = currentCtrl;
    final (a, b) = c?.range ?? (0, 0);
    try {
      await printBytes(context, buildBytes(), FileKind.word, name, selection: p != null && b > a ? p.text.substring(a, b).replaceAll(objChar, '') : null);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذّرت الطباعة: ${friendlyError(e)}')));
    }
  }

  Future<void> pageBorders() async {
    final cur = doc!.pageBorder;
    var style = cur?.style ?? 'single';
    var width = cur?.widthPt ?? 1.5;
    var color = cur?.color ?? '000000';
    var on = cur != null;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: const Text('حدود الصفحة'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SwitchListTile(key: const Key('border_on'), contentPadding: EdgeInsets.zero, value: on, title: const Text('إطار حول كل صفحة'), onChanged: (v) => set(() => on = v)),
              if (on) ...[
                Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final (v, l) in const [('single', 'خط'), ('double', 'مزدوج'), ('dashed', 'متقطع'), ('dotted', 'منقّط'), ('thick', 'سميك'), ('thinThickSmallGap', 'مزخرف')])
                    ChoiceChip(key: Key('border_$v'), label: Text(l), selected: style == v, onSelected: (_) => set(() => style = v)),
                ]),
                const SizedBox(height: 8),
                Text('السُمك: ${width.toStringAsFixed(1)} نقطة'),
                Slider(value: width, min: 0.5, max: 6, divisions: 11, onChanged: (v) => set(() => width = v)),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final h in const ['000000', '1F3864', 'C00000', '00B050', '0070C0', 'FFC000', '7030A0', '808080'])
                    InkWell(
                      onTap: () => set(() => color = h),
                      child: Container(width: 30, height: 30, decoration: BoxDecoration(color: hexColor(h), shape: BoxShape.circle, border: Border.all(width: color == h ? 3 : 1, color: color == h ? Theme.of(ctx).colorScheme.primary : Colors.black26))),
                    ),
                ]),
              ],
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            FilledButton(key: const Key('border_ok'), onPressed: () => Navigator.pop(ctx, true), child: const Text('تطبيق')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    snapshot();
    if (mounted) setState(() {
      doc!.pageBorder = on ? PageBorder(style: style, widthPt: width, color: color) : null;
      doc!.pageBorderChanged = true;
    });
  }

  // ---------------- البحث ----------------

  void find(String q) {
    _find.text = q;
    runFind();
  }

  void runFind() {
    setState(() {
      _hits = findInDoc(blocks, _find.text);
      _hit = _hits.isEmpty ? -1 : 0;
    });
    _goHit();
  }

  void nextHit(int d) {
    if (_hits.isEmpty) return;
    setState(() => _hit = (_hit + d) % _hits.length);
    _goHit();
  }

  Future<void> _goHit() async {
    if (_hit < 0 || _hit >= _hits.length) return;
    final (bi, sub, a, b) = _hits[_hit];
    final blk = blocks[bi];
    EPara? p;
    Object target = blk;
    switch (blk) {
      case EPara():
        p = blk;
      case ETextBox():
        p = blk.para;
      case ETable():
        final all = tableParas(blk);
        if (sub >= 0 && sub < all.length) {
          p = all[sub];
          target = blk.rows.firstWhere((r) => r.any((c) => c.paras.any((x) => identical(x, p))));
        }
      default:
    }
    if (p == null) return;
    await _scrollTo(target);
    if (mounted) _focusPara(p, a, end: b);
  }

  /// يمرّر الصفحة إلى عنصر حتى لو كان بعيداً ولم يُبنَ بعد (المستندات الطويلة).
  Future<void> _scrollTo(Object target) async {
    final items = _items;
    final ti = items.indexWhere((x) => identical(x.key, target));
    if (ti < 0) return;
    for (var k = 0; k < 30 && mounted && _scroll.hasClients; k++) {
      final ctx = _keys[target]?.currentContext;
      if (ctx != null && ctx.mounted) {
        await Scrollable.ensureVisible(ctx, duration: k == 0 ? const Duration(milliseconds: 200) : Duration.zero, alignment: 0.3);
        return;
      }
      final built = [for (var i = 0; i < items.length; i++) if (_keys[items[i].key]?.currentContext != null) i];
      final pos = _scroll.position;
      if (built.isEmpty) return;
      final avg = pos.viewportDimension / built.length;
      final near = ti < built.first ? built.first : built.last;
      final to = (pos.pixels + (ti - near) * avg + (ti < near ? -1 : 1) * avg).clamp(0.0, pos.maxScrollExtent);
      if (to == pos.pixels) return;
      pos.jumpTo(to);
      await WidgetsBinding.instance.endOfFrame;
    }
  }

  /// الانتقال إلى الكتلة [i] (من جزء التنقل والقوائم).
  void jumpTo(int i) => _goBlock(i);

  void replaceOne() {
    if (_hit < 0 || _hit >= _hits.length) return;
    final (bi, sub, a, b) = _hits[_hit];
    final blk = blocks[bi];
    final EPara? p = switch (blk) {
      EPara() => blk,
      ETextBox() => blk.para,
      ETable() => tableParas(blk)[sub],
      _ => null,
    };
    if (p == null) return;
    snapshot();
    final t = p.text;
    final st = styleAt(p, a + 1);
    final removed = t.replaceRange(a, b, '');
    applyTextChange(p, t, removed);
    applyTextChange(p, removed, removed.replaceRange(a, a, _repl.text), typing: st);
    blk.dirty = true;
    ctrl(p).sync();
    runFind();
  }

  void replaceAll() {
    snapshot();
    final n = replaceAllInDoc(blocks, _find.text, _repl.text);
    for (final c in _ctrls.values) {
      c.sync();
    }
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(n == 0 ? 'لا يوجد هذا النص في المستند' : 'استُبدل ${counted(n, 'موضع')}')));
    runFind();
  }

  // ---------------- الواجهة ----------------

  @override
  Widget build(BuildContext context) {
    if (doc == null) {
      return Scaffold(appBar: AppBar(title: const Text('محرر وورد')), body: Center(child: Text(_err ?? 'تعذّر فتح الملف')));
    }
    final narrow = MediaQuery.sizeOf(context).width < 480;
    return PopScope(
      canPop: !_changed,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (_multi != null || _extend) {
          // أول رجوع يلغي التحديد
          setState(() {
            _multi = null;
            _extend = false;
          });
          return;
        }
        if (await _mayLeave() && context.mounted) {
          _changed = false;
          Navigator.pop(context);
        }
      },
      child: CallbackShortcuts(
        bindings: {
          for (final (k, f) in <(LogicalKeyboardKey, VoidCallback)>[
            (LogicalKeyboardKey.keyZ, undo),
            (LogicalKeyboardKey.keyY, redo),
            (LogicalKeyboardKey.keyS, save),
            (LogicalKeyboardKey.keyF, () => setState(() => _search = !_search)),
            (LogicalKeyboardKey.keyH, () => setState(() => _search = true)),
            (LogicalKeyboardKey.keyB, toggleBold),
            (LogicalKeyboardKey.keyI, toggleItalic),
            (LogicalKeyboardKey.keyP, printDoc),
            (LogicalKeyboardKey.keyN, () => openOther(blank: true)),
            (LogicalKeyboardKey.keyO, () => openOther(blank: false)),
            (LogicalKeyboardKey.keyA, selectAll),
            (LogicalKeyboardKey.keyC, copySel),
            (LogicalKeyboardKey.keyX, () => copySel(cut: true)),
            (LogicalKeyboardKey.keyV, paste),
            (LogicalKeyboardKey.keyK, linkDialog),
            (LogicalKeyboardKey.keyE, () => paraStyle((x) => x.copyWith(align: PAlign.center))),
            (LogicalKeyboardKey.keyL, () => paraStyle((x) => x.copyWith(align: _rtlNow ? PAlign.end : PAlign.start))),
            (LogicalKeyboardKey.keyR, () => paraStyle((x) => x.copyWith(align: _rtlNow ? PAlign.start : PAlign.end))),
            (LogicalKeyboardKey.keyJ, () => paraStyle((x) => x.copyWith(align: PAlign.justify))),
            (LogicalKeyboardKey.keyD, fontDialog),
            (LogicalKeyboardKey.enter, insertPageBreak),
            (LogicalKeyboardKey.bracketRight, () => growFont(1)),
            (LogicalKeyboardKey.bracketLeft, () => growFont(-1)),
            (LogicalKeyboardKey.equal, () => styleSel((x) => x.copyWith(script: curStyle.script == 'subscript' ? '' : 'subscript'))),
            (LogicalKeyboardKey.home, () => _goBlock(0)),
            (LogicalKeyboardKey.end, () => _goBlock(blocks.length - 1)),
            (LogicalKeyboardKey.keyU, () => styleSel((x) => x.copyWith(underline: !curStyle.underline))),
          ])
            SingleActivator(k, control: true): f,
          const SingleActivator(LogicalKeyboardKey.f12): saveAsDialog,
          const SingleActivator(LogicalKeyboardKey.equal, control: true, shift: true): () => styleSel((x) => x.copyWith(script: curStyle.script == 'superscript' ? '' : 'superscript')),
          const SingleActivator(LogicalKeyboardKey.tab): () => _tab(false),
          const SingleActivator(LogicalKeyboardKey.tab, shift: true): () => _tab(true),
          if (_multi != null) ...{
            const SingleActivator(LogicalKeyboardKey.delete): deleteMulti,
            const SingleActivator(LogicalKeyboardKey.backspace): deleteMulti,
            const SingleActivator(LogicalKeyboardKey.escape): () => setState(() => _multi = null),
            const SingleActivator(LogicalKeyboardKey.arrowDown, shift: true): () => _growMulti(1),
            const SingleActivator(LogicalKeyboardKey.arrowUp, shift: true): () => _growMulti(-1),
          },
        },
        child: Scaffold(
          appBar: AppBar(
            // الشاشة الضيقة: الاسم بلا صيغته، وإلا انقطع قبل أن يُقرأ
            title: Text(narrow ? name.replaceFirst(RegExp(r'\.[A-Za-z0-9]{1,5}$'), '') : prettyName(name), maxLines: 1, overflow: TextOverflow.ellipsis),
            actions: [
              OnBar(child: IconButton(key: const Key('wed_undo'), tooltip: 'تراجع', onPressed: _undo.isEmpty ? null : undo, icon: const Icon(Icons.undo_rounded))),
              if (!narrow) OnBar(child: IconButton(key: const Key('wed_redo'), tooltip: 'إعادة', onPressed: _redo.isEmpty ? null : redo, icon: const Icon(Icons.redo_rounded))),
              IconButton(key: const Key('wed_search'), tooltip: 'بحث واستبدال', onPressed: () => setState(() => _search = !_search), icon: const Icon(Icons.search_rounded)),
              if (!narrow) IconButton(key: const Key('wed_print'), tooltip: 'طباعة (المستند أو النص المحدد)', onPressed: printDoc, icon: const Icon(Icons.print_rounded)),
              IconButton(key: const Key('wed_save'), tooltip: 'حفظ', onPressed: save, icon: const Icon(Icons.save_rounded)),
              if (narrow) EditorMore([(Icons.redo_rounded, 'إعادة', _redo.isEmpty ? null : redo), (Icons.print_rounded, 'طباعة', printDoc), (Icons.save_as_rounded, 'حفظ باسم', saveAsDialog), (Icons.share_rounded, 'مشاركة', shareFile)]),
            ],
            bottom: TabBar(controller: _tabs, isScrollable: true, tabAlignment: TabAlignment.start, tabs: [for (final t in [...tabNames, _selTitle]) Tab(text: t, height: 38)]),
          ),
          body: Focus(focusNode: _pageFocus, child: Column(children: [
            // الضغط على الأدوات لا يُخرج المؤشر من الفقرة (حتى يبقى التحديد)
            TextFieldTapRegion(child: SizedBox(height: RibbonBar.heightOf(context), child: TabBarView(controller: _tabs, physics: const NeverScrollableScrollPhysics(), children: [for (final f in [_fileBar, _homeBar, _insertBar, _designBar, _layoutBar, _refBar, _mailBar, _reviewBar, _viewBar, _selBar]) Builder(builder: (_) => f())]))),
            const Divider(height: 1),
            if (_search) _searchBar(),
            Expanded(
              child: LayoutBuilder(builder: (context, box) {
                final side = _navOpen && box.maxWidth >= 760;
                _measure(box.maxWidth - (side ? 260 : 0));
                final page = Column(children: [if (_ruler) _rulerBar(), Expanded(child: _page())]);
                return side ? Row(children: [SizedBox(width: 260, child: _navPane()), const VerticalDivider(width: 1), Expanded(child: page)]) : page;
              }),
            ),
            if (_multi != null || _extend) _multiBar(),
            _statusBar(),
          ])),
        ),
      ),
    );
  }

  String get _selTitle => switch (_pos.block < blocks.length ? blocks[_pos.block] : null) {
        ETable() => 'الجدول',
        ETextBox() => 'مربع النص',
        EImage() => 'الصورة',
        _ => 'الفقرة',
      };

  Widget _sizeSlider(String label, double v, double min, double max, void Function(double) set) => SizedBox(
        width: 190,
        child: Row(children: [
          Text('$label ${showNumber(v.toStringAsFixed(1))} سم', style: const TextStyle(fontSize: 12)),
          Expanded(
            child: Slider(
              value: v.clamp(min, max),
              min: min,
              max: max,
              onChangeStart: (_) => snapshot(),
              onChanged: (x) => setState(() {
                set(x);
                blocks[_pos.block].dirty = true;
              }),
            ),
          ),
        ]),
      );

  Widget _searchBar() => EditorSearchBar(
        find: [
          Expanded(child: SearchBox(compact: true, fieldKey: const Key('find_field'), controller: _find, hint: 'ابحث في المستند', onChanged: (_) => setState(() {}), onSubmitted: (_) => runFind())),
          const SizedBox(width: 6),
          Text(_hits.isEmpty ? '' : '${_hit + 1}/${_hits.length}', key: const Key('find_count')),
          IconButton(key: const Key('find_prev'), tooltip: 'السابق', onPressed: _hits.isEmpty ? null : () => nextHit(-1), icon: const Icon(Icons.keyboard_arrow_up_rounded)),
          IconButton(key: const Key('find_next'), tooltip: 'التالي', onPressed: _hits.isEmpty ? () => runFind() : () => nextHit(1), icon: const Icon(Icons.keyboard_arrow_down_rounded)),
        ],
        replace: [
          Expanded(child: TextField(key: const Key('repl_field'), controller: _repl, decoration: const InputDecoration(isDense: true, hintText: 'استبدل بـ…'))),
          TextButton(key: const Key('repl_one'), onPressed: _hits.isEmpty ? null : replaceOne, child: const Text('استبدال')),
          TextButton(key: const Key('repl_all'), onPressed: _find.text.isEmpty ? null : replaceAll, child: const Text('الكل')),
        ],
      );

  // ---------------- المسطرة ----------------

  /// بكسل لكل توِب على الورقة المعروضة، وهامشها الجانبي.
  double _k = 1 / 15, _pad = 18, _paper = 0;

  int get _textTw => (doc!.pageWidthTw - doc!.marginsTw.$1 - doc!.marginsTw.$2).clamp(2000, 30000);

  void _measure(double width) {
    _paper = math.min(width, doc!.pageWidthTw / 15 * zoom);
    // على الهاتف هامش صغير حتى تبقى الكتابة بعرض مريح
    _pad = _paper < 600 ? 16 : doc!.marginsTw.$1 * _paper / doc!.pageWidthTw;
    _k = (_paper - 2 * _pad) / _textTw;
  }

  Widget _rulerBar() {
    final p = current;
    final textTw = _textTw;
    final rtl = p == null ? doc!.rtlDefault : (p.p.rtl ?? isRtlText(p.text));
    final cs = Theme.of(context).colorScheme;
    final ps = p?.p ?? const PStyle();
    final w = _paper;
    double x(int tw) => rtl ? w - _pad - tw * _k : _pad + tw * _k;
    int snap(int tw) => ((tw / (twPerCm / 4)).round() * (twPerCm / 4)).round();
    Widget marker(String key, String tip, double at, IconData icon, void Function(int tw) onDrag) => Positioned(
          left: at - 16,
          top: key == 'first' ? 0 : 12,
          child: GestureDetector(
            key: Key('ruler_$key'),
            behavior: HitTestBehavior.opaque,
            onHorizontalDragStart: p == null ? null : (_) => snapshot(),
            onHorizontalDragUpdate: p == null
                ? null
                : (d) {
                    final box = _rulerKey.currentContext?.findRenderObject() as RenderBox?;
                    if (box == null) return;
                    final dx = box.globalToLocal(d.globalPosition).dx;
                    final tw = ((rtl ? w - _pad - dx : dx - _pad) / _k).round().clamp(0, textTw);
                    setState(() {
                      onDrag(snap(tw));
                      p.dirty = true;
                      _markContainer(_pos);
                    });
                  },
            child: Tooltip(message: tip, child: SizedBox(width: 32, height: key == 'first' ? 16 : 20, child: Icon(icon, size: 18, color: cs.primary))),
          ),
        );
    return Container(
      color: cs.surfaceContainerHigh,
      alignment: Alignment.center,
      child: SizedBox(
        key: _rulerKey,
        width: w,
        height: 32,
        child: Stack(clipBehavior: Clip.none, children: [
          Positioned.fill(child: CustomPaint(painter: _RulerPainter(textTw, _k, _pad, rtl, cs.onSurfaceVariant, cs.surface))),
          marker('end', 'المسافة البادئة من نهاية السطر', x(textTw - ps.indEnd), Icons.arrow_drop_up_rounded, (tw) => p!.p = p.p.copyWith(indEnd: (textTw - tw).clamp(0, math.max(0, textTw - p.p.indStart - 567)))),
          marker('start', 'المسافة البادئة', x(ps.indStart), Icons.arrow_drop_up_rounded, (tw) => p!.p = p.p.copyWith(indStart: tw.clamp(0, math.max(0, textTw - p.p.indEnd - 567)))),
          marker('first', 'بداية السطر الأول', x(ps.indStart + ps.firstLine), Icons.arrow_drop_down_rounded, (tw) => p!.p = p.p.copyWith(firstLine: tw - p.p.indStart)),
        ]),
      ),
    );
  }

  final _rulerKey = GlobalKey();

  // ---------------- الصفحة ----------------

  /// عناصر الصفحة بالترتيب: كل كتلة عنصر، وكل صف جدول عنصر مستقل (الجداول الطويلة تُبنى على قدر الشاشة).
  List<({int block, int row, Object key})> get _items => [
        for (var i = 0; i < blocks.length; i++)
          if (blocks[i] case final ETable t)
            for (var r = 0; r < t.rows.length; r++) (block: i, row: r, key: t.rows[r])
          else
            (block: i, row: -1, key: blocks[i]),
      ];

  Widget _page() {
    final border = doc!.pageBorder;
    final side = border == null ? BorderSide.none : BorderSide(color: hexColor(border.color), width: border.widthPt.clamp(1, 6));
    final items = _items;
    if (_marksOld) {
      _marks = doc!.markers();
      _marksOld = false;
    }
    final cs = Theme.of(context).colorScheme, paper = _pageColor == null ? Colors.white : hexColor(_pageColor!);
    final view = ColoredBox(
      color: cs.surfaceContainerHigh,
      child: Scrollbar(
        controller: _scroll,
        child: CustomScrollView(controller: _scroll, slivers: [
          const SliverToBoxAdapter(child: SizedBox(height: 10)),
          SliverList.builder(
          itemCount: items.length,
          itemBuilder: (context, n) {
            final it = items[n];
            final b = blocks[it.block];
            final first = n == 0;
            return Center(
              key: _keys[it.key] ??= GlobalKey(),
              child: Container(
                width: _paper,
                // الظل الأبيض يسد الخيط الرفيع بين عناصر الصفحة
                decoration: BoxDecoration(color: paper, boxShadow: [BoxShadow(color: paper, spreadRadius: 0.7)]),
                foregroundDecoration: _multi != null && it.block >= _multi!.$1 && it.block <= _multi!.$2 ? BoxDecoration(color: cs.primary.withValues(alpha: 0.18)) : null,
                padding: EdgeInsets.symmetric(horizontal: border == null ? 0 : 5),
                child: Container(
                  margin: EdgeInsets.only(top: border != null && first ? 5 : 0, bottom: 0),
                  foregroundDecoration: border == null ? null : _PageSides(side, top: first, bottom: false),
                  padding: EdgeInsets.fromLTRB(math.max(0, _pad - (border == null ? 0 : 5)), first ? 22 : 0, math.max(0, _pad - (border == null ? 0 : 5)), 0),
                  child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    if (first && (!_head.isEmpty || _water != null)) _headFootStrip(true),
                    if (it.row <= 0)
                      if (_pageLine(it.block) case final w?) w,
                    _tapToExtend(it.block, b is ETable ? _tableRow(it.block, b, it.row) : _blockView(it.block, b)),
                    if (b is EPara)
                      if (_sectionLine(b) case final w?) w,
                  ]),
                ),
              ),
            );
          },
          ),
          // بقية الورقة بيضاء حتى آخر الشاشة، وفي أسفلها التذييل. لمسها يضع المؤشر في آخر المستند
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: GestureDetector(
                key: const Key('page_rest'),
                behavior: HitTestBehavior.opaque,
                onTap: _toEnd,
                child: Container(
                  width: _paper,
                  margin: const EdgeInsets.only(bottom: 10),
                  constraints: const BoxConstraints(minHeight: 60),
                  decoration: BoxDecoration(color: paper, boxShadow: [BoxShadow(color: paper, spreadRadius: 0.7)]),
                  padding: EdgeInsets.fromLTRB(border == null ? 0 : 5, 0, border == null ? 0 : 5, border == null ? 0 : 5),
                  child: Container(
                    foregroundDecoration: border == null ? null : _PageSides(side, top: false, bottom: true),
                    alignment: Alignment.bottomCenter,
                    padding: EdgeInsets.fromLTRB(math.max(0, _pad - (border == null ? 0 : 5)), 24, math.max(0, _pad - (border == null ? 0 : 5)), 14),
                    child: _foot.isEmpty ? null : _headFootStrip(false),
                  ),
                ),
              ),
            ),
          ),
        ]),
      ),
    );
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerUp: (_) {
        if (_brush != null) WidgetsBinding.instance.addPostFrameCallback((_) => _useBrush());
      },
      child: view,
    );
  }

  Widget _objFrame(int i, Widget child) {
    final on = _pos.block == i;
    return GestureDetector(
      onTap: () => _selectBlock(i),
      child: Container(
        foregroundDecoration: BoxDecoration(border: Border.all(color: on ? Theme.of(context).colorScheme.primary : Colors.transparent, width: 2), borderRadius: BorderRadius.circular(3)),
        child: child,
      ),
    );
  }

  /// المؤشر في آخر فقرة من المستند.
  void _toEnd() {
    final i = blocks.lastIndexWhere((b) => b is EPara);
    if (i < 0) return;
    setState(() => _pos = EdPos(i));
    _focusPara(blocks[i] as EPara, (blocks[i] as EPara).text.length);
  }

  void _selectBlock(int i) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _pos = EdPos(i));
    // أدوات العنصر المحدد (حجم الصورة، ألوان المربع…) تظهر مباشرة
    _tabs.animateTo(tabNames.length);
  }

  /// علامات القوائم: تُحسب من جديد بعد أي أمر، لا مع كل حرف يُكتب.
  Map<EPara, ({String text, int start, int hang})> _marks = const {};
  bool _marksOld = true;

  Widget _blockView(int i, EBlock b) => switch (b) {
        EPara() => _paraView(b, EdPos(i)),
        ETable() => const SizedBox(),
        ETextBox() => Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Align(
              child: _objFrame(
                i,
                Container(
                  key: Key('textbox_$i'),
                  width: b.widthCm * twPerCm * _k,
                  constraints: BoxConstraints(minHeight: b.heightCm * twPerCm * _k),
                  padding: EdgeInsets.symmetric(horizontal: b.shape == 'rect' || b.shape == 'roundRect' ? 6 : b.widthCm * twPerCm * _k * 0.16, vertical: 6),
                  alignment: b.shape == 'rect' ? null : Alignment.center,
                  decoration: ShapeDecoration(color: hexColor(b.fill), shape: _DocShape(b.shape, BorderSide(color: hexColor(b.border), width: 1.3))),
                  child: _paraView(b.para, EdPos(i)),
                ),
              ),
            ),
          ),
        EImage() => Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Align(
              alignment: switch (b.align) { PAlign.start => AlignmentDirectional.centerStart, PAlign.end => AlignmentDirectional.centerEnd, _ => Alignment.center },
              child: _objFrame(i, Image.memory(b.png, key: Key('image_$i'), width: b.widthCm * twPerCm * _k, gaplessPlayback: true)),
            ),
          ),
        EOpaque() => Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: _objFrame(
              i,
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(color: const Color(0x0A000000), borderRadius: BorderRadius.circular(4)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(children: [
                    const Icon(Icons.lock_outline_rounded, size: 14, color: Colors.black54),
                    const SizedBox(width: 4),
                    Text('${b.label}، يبقى كما هو', style: const TextStyle(fontSize: 11.5, color: Colors.black54)),
                  ]),
                  for (final t in elems(b.xml, 'p').map(paraText).where((t) => t.trim().isNotEmpty).take(40)) Text(t, style: const TextStyle(color: Colors.black87, fontSize: 14)),
                ]),
              ),
            ),
          ),
      };

  bool _isPageBreak(EPara p) => p.segs.length == 1 && p.segs.first.obj != null && WordDoc.objLabel(p.segs.first.obj!) == 'فاصل صفحة';

  /// مسافة بداية السطر الأول بالبكسل (للفقرات العادية، القوائم لها مسافتها).
  double _lead(EPara p) => p.p.list == PList.none && p.p.firstLine > 0 ? p.p.firstLine * _k : 0;

  Widget _paraView(EPara p, EdPos pos) {
    if (_isPageBreak(p)) {
      return _objFrame(
        pos.block,
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 8),
          child: Row(children: [
            Expanded(child: Divider(color: Colors.black26)),
            Text('  صفحة جديدة  ', style: TextStyle(color: Colors.black54, fontSize: 12)),
            Expanded(child: Divider(color: Colors.black26)),
          ]),
        ),
      );
    }
    final rtl = p.p.rtl ?? doc!.paraLook(p.p.styleId).p.rtl ?? (p.text.isEmpty ? doc!.rtlDefault : isRtlText(p.text));
    final dir = rtl ? TextDirection.rtl : TextDirection.ltr;
    final pl = doc!.paraLook(p.p.styleId).p;
    final align = switch (p.p.align ?? pl.align) {
      PAlign.center => TextAlign.center,
      PAlign.end => TextAlign.end,
      PAlign.justify => TextAlign.justify,
      _ => TextAlign.start,
    };
    final look = doc!.styleLook(p.p.styleId);
    final scale = ptScale * zoom;
    final base = TextStyle(fontSize: (look.size ?? 12) * scale, color: Colors.black, height: (p.p.line ?? pl.line ?? 1.0).clamp(0.8, 5) * 1.25, fontWeight: FontWeight.w400, fontFamily: look.font, fontFamilyFallback: docFontFallback);
    final Widget text;
    // خلايا الجدول غير النشطة نص ثابت خفيف: جدول بمئات الخلايا يبقى سلساً
    final editable = pos.cell < 0 || (_pos.block == pos.block && _pos.cell == pos.cell && _pos.para == pos.para);
    if (editable) {
      text = TextField(
        key: ObjectKey(p),
        controller: ctrl(p),
        focusNode: node(p),
        maxLines: null,
        textAlign: align,
        textDirection: dir,
        style: base,
        // ارتفاع السطر حسب أكبر خط فيه (الافتراضي يقص الخطوط الكبيرة)
        strutStyle: StrutStyle.disabled,
        cursorColor: const Color(0xFF1565C0),
        decoration: null, // بلا إطار ولا حشو: الكتابة على الورقة مباشرة
        onTap: () {
          if (HardwareKeyboard.instance.isShiftPressed && _pos.block != pos.block) {
            extendTo(pos.block);
            return;
          }
          if (_multi != null) setState(() => _multi = null);
          if (_pos.block != pos.block || _pos.cell != pos.cell || _pos.para != pos.para) setState(() => _pos = pos);
        },
      );
    } else {
      text = _StaticPara(spans: [leadSpan(_lead(p)), ...paraSpans(p, doc!, base, scale: scale)], style: base, align: align, dir: dir, onTap: (o) => _focusPara(p, o));
    }
    final m = _marks[p], list = m != null;
    final marker = m?.text;
    // مسافة القائمة من تعريفها، إلا إذا غيّرها المستخدم للفقرة نفسها
    final start = list && p.p.indStart == 0 ? m.start : (p.p.indStart == 0 ? pl.indStart : p.p.indStart);
    final hang = list ? math.min(start, m.hang == 0 ? 360 : m.hang) : 0;
    return Directionality(
      textDirection: dir,
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: (_, e) => _paraKey(p, pos, e),
        onFocusChange: (f) {
          if (_want != null && !identical(_want, p)) return;
          if (f && (_pos.block != pos.block || _pos.cell != pos.cell || _pos.para != pos.para)) setState(() => _pos = pos);
        },
        child: Container(
          margin: EdgeInsetsDirectional.only(
            start: (list ? start - hang : start) * _k,
            end: p.p.indEnd * _k,
            top: (p.p.before ?? pl.before ?? 0) * scale,
            bottom: (p.p.after ?? pl.after ?? (pos.cell >= 0 ? 0 : 4)) * scale,
          ),
          decoration: _paraBox(p.p.fill ?? pl.fill, p.p.borders ?? pl.borders, rtl),
          child: marker == null
              ? (_marksOn ? Stack(children: [text, const PositionedDirectional(end: 0, bottom: 0, child: Text('¶', style: TextStyle(color: Color(0xFF7A8AA0), fontSize: 13)))]) : text)
              : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  SizedBox(width: math.max(hang * _k, 18), child: Text(marker, style: base, softWrap: false, overflow: TextOverflow.visible)),
                  Expanded(child: text),
                ]),
        ),
      ),
    );
  }

  Widget _tableRow(int i, ETable t, int r) {
    final row = t.rows[r];
    var idx = t.rows.take(r).fold(0, (a, e) => a + e.length);
    final cols = t.cols;
    final widths = t.widths.length == cols ? t.widths : List.filled(cols, 1000);
    const line = BorderSide(color: Color(0xFF8A8A8A), width: 0.8);
    var g = 0;
    final cells = <Widget>[];
    for (var c = 0; c < row.length; c++) {
      final cell = row[c];
      final k = idx++;
      var w = 0;
      for (var x = g; x < g + cell.span && x < cols; x++) {
        w += widths[x];
      }
      g += cell.span;
      final on = _pos.block == i && _pos.cell == k;
      cells.add(Expanded(
        flex: math.max(1, w),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _focusPara(cell.paras.last, cell.paras.last.text.length),
          child: Container(
            key: Key('cell_${i}_$k'),
            decoration: BoxDecoration(
              color: cell.shade == null ? null : hexColor(cell.shade!),
              border: BorderDirectional(
                start: line,
                top: cell.vMerge == 'continue' ? BorderSide.none : line,
                end: c == row.length - 1 ? line : BorderSide.none,
                bottom: r == t.rows.length - 1 ? line : BorderSide.none,
              ),
            ),
            foregroundDecoration: on ? BoxDecoration(border: Border.all(color: Theme.of(context).colorScheme.primary, width: 1.6)) : null,
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (var j = 0; j < cell.paras.length; j++) _paraView(cell.paras[j], EdPos(i, cell: k, para: j)),
            ]),
          ),
        ),
      ));
    }
    return Padding(
      padding: EdgeInsets.only(top: r == 0 ? 6 : 0, bottom: r == t.rows.length - 1 ? 6 : 0),
      child: Directionality(
        textDirection: t.rtl ? TextDirection.rtl : TextDirection.ltr,
        child: IntrinsicHeight(child: Row(key: r == 0 ? Key('table_$i') : null, crossAxisAlignment: CrossAxisAlignment.stretch, children: cells)),
      ),
    );
  }
}

/// حد الصفحة حول عنصر منها: الخطان الجانبيان يمتدان قليلاً فوق العنصر وتحته حتى لا تظهر فجوات بين العناصر.
class _PageSides extends Decoration {
  const _PageSides(this.side, {required this.top, required this.bottom});
  final BorderSide side;
  final bool top, bottom;
  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) => _PageSidesPainter(this);
}

class _PageSidesPainter extends BoxPainter {
  _PageSidesPainter(this.d);
  final _PageSides d;
  @override
  void paint(Canvas canvas, Offset o, ImageConfiguration c) {
    final s = c.size!, w = d.side.width, p = Paint()..color = d.side.color;
    final y = d.top ? 0.0 : -1.0, b = d.bottom ? s.height : s.height + 1;
    canvas
      ..drawRect(Rect.fromLTRB(o.dx, o.dy + y, o.dx + w, o.dy + b), p)
      ..drawRect(Rect.fromLTRB(o.dx + s.width - w, o.dy + y, o.dx + s.width, o.dy + b), p);
    if (d.top) canvas.drawRect(Rect.fromLTWH(o.dx, o.dy, s.width, w), p);
    if (d.bottom) canvas.drawRect(Rect.fromLTWH(o.dx, o.dy + s.height - w, s.width, w), p);
  }
}

/// فقرة معروضة بلا تحرير، واللمسة ترجع مكان الحرف الملموس حتى يدخل المؤشر بمكانه من أول لمسة.
class _StaticPara extends StatefulWidget {
  const _StaticPara({required this.spans, required this.style, required this.align, required this.dir, required this.onTap});
  final List<InlineSpan> spans;
  final TextStyle style;
  final TextAlign align;
  final TextDirection dir;
  final void Function(int offset) onTap;

  @override
  State<_StaticPara> createState() => _StaticParaState();
}

class _StaticParaState extends State<_StaticPara> {
  final _k = GlobalKey();

  @override
  Widget build(BuildContext context) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (d) {
          final o = _k.currentContext?.findRenderObject();
          var at = 0;
          if (o is RenderParagraph) at = o.getPositionForOffset(o.globalToLocal(d.globalPosition)).offset - 1;
          widget.onTap(at < 0 ? 0 : at);
        },
        child: RichText(
          key: _k,
          textAlign: widget.align,
          textDirection: widget.dir,
          textScaler: MediaQuery.textScalerOf(context),
          strutStyle: StrutStyle.disabled,
          text: TextSpan(style: widget.style, children: widget.spans),
        ),
      );
}

class _RulerPainter extends CustomPainter {
  _RulerPainter(this.textTw, this.k, this.pad, this.rtl, this.color, this.bg);
  final int textTw;
  final double k, pad;
  final bool rtl;
  final Color color, bg;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..strokeWidth = 0.8;
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(pad, 9, textTw * k, 14), const Radius.circular(3)), Paint()..color = bg);
    final cm = (textTw / twPerCm).floor();
    // على الشاشات الضيقة: رقم لكل سنتيمترين
    final step = twPerCm * k < 14 ? 2 : 1;
    for (var i = 1; i < cm * 2 + 2; i++) {
      final tw = i * twPerCm / 2;
      if (tw > textTw) break;
      final x = rtl ? size.width - pad - tw * k : pad + tw * k;
      if (i.isEven && (i ~/ 2) % step == 0) {
        final tp = TextPainter(text: TextSpan(text: '${i ~/ 2}', style: TextStyle(fontSize: 9, color: color, fontFamily: uiFont)), textDirection: TextDirection.ltr)..layout();
        tp.paint(canvas, Offset(x - tp.width / 2, 16 - tp.height / 2));
        tp.dispose();
      } else {
        canvas.drawLine(Offset(x, 14), Offset(x, 18), p);
      }
    }
  }

  @override
  bool shouldRepaint(_RulerPainter o) => o.textTw != textTw || o.k != k || o.pad != pad || o.rtl != rtl || o.color != color || o.bg != bg;
}

/// حدّ شكل جاهز (سهم، معيّن، نجمة…) من نفس النقاط المستعملة في الطباعة.
class _DocShape extends ShapeBorder {
  const _DocShape(this.prst, this.side);
  final String prst;
  final BorderSide side;

  Path _path(Rect r) {
    if (prst == 'ellipse') return Path()..addOval(r);
    final pts = prst == 'roundRect'
        ? [for (final (x, y) in roundRectPoints(r.left, r.top, r.width, r.height, math.min(r.width, r.height) / 6)) Offset(x, y)]
        : [for (final (x, y) in shapePoints(prst) ?? const [(0.0, 0.0), (1.0, 0.0), (1.0, 1.0), (0.0, 1.0)]) Offset(r.left + x * r.width, r.top + y * r.height)];
    return Path()..addPolygon(pts, true);
  }

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.all(side.width);
  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) => _path(rect);
  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) => _path(rect);
  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) => canvas.drawPath(_path(rect), side.toPaint());
  @override
  ShapeBorder scale(double t) => _DocShape(prst, side.scale(t));
}
