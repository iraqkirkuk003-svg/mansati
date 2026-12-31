import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:xml/xml.dart' show XmlElement;

import '../../core/archive/archive_text.dart' show showNumber, westernDigits;
import '../../core/batch/batch_edit.dart' show replaceNormalized;
import '../../core/convert/fonts.dart' show excelToPdf;
import '../../core/convert/office_convert.dart' show spreadsheetTables, tablesToDocx;
import '../../core/errors.dart';
import '../../core/excel/excel_build.dart' show XBuildSheet, buildStyledXlsx;
import '../../core/excel/excel_chart.dart';
import '../../core/excel/excel_ops.dart';
import '../../core/excel/formula_catalog.dart';
import '../../core/excel/formula_engine.dart' show formulaProblem;
import '../../core/excel/formula_refs.dart';
import '../../core/excel/number_format.dart';
import '../../core/excel/sheet_objects.dart';
import '../../core/excel/workbook_calc.dart';
import '../../core/excel/xlsx_edit.dart';
import '../../core/excel/xlsx_more.dart';
import '../../core/excel/xlsx_pkg.dart';
import '../../core/excel/xlsx_styles.dart';
import '../../core/file_kind.dart';
import '../../core/file_store.dart';
import '../../core/image/image_tools.dart' show convertImage, ImgFormat;
import '../../core/tables/table_writer.dart' show encodeCsv;
import '../common/output.dart';
import '../common/pick.dart';
import '../common/ribbon.dart';
import '../common/search_box.dart';
import '../print/print_options_screen.dart' show printBytes;
import '../reader/reader_screen.dart' show shareStoredFile;
import '../word_editor/rich_para_controller.dart' show hexColor;
import '../word_editor/word_editor_screen.dart' show editorFonts, editorSizes, paletteHex;
import 'excel_grid.dart';

part 'excel_dialogs.dart';
part 'excel_tabs.dart';

/// فتح محرر إكسل لملف، أو جدول فارغ.
Future<void> openExcelEditor(BuildContext context, {StoredFile? file}) async {
  final Uint8List bytes;
  final String name;
  if (file == null) {
    bytes = newWorkbook();
    name = 'جدول جديد.xlsx';
  } else {
    bytes = ensureXlsx(await File(file.path).readAsBytes());
    name = file.name;
  }
  if (!context.mounted) return;
  await Navigator.push(context, MaterialPageRoute(builder: (_) => ExcelEditorScreen(bytes: bytes, name: name)));
}

Uint8List newWorkbook() => buildStyledXlsx([
      XBuildSheet('الورقة 1', [for (var r = 0; r < 1; r++) List.filled(1, '')], header: false),
    ]);

/// خطوة تراجع: خلايا محددة بقيمها السابقة، أو الورقة كاملة، أو الملف كاملاً (إضافة ورقة، حذفها، رسم…).
class _Snap {
  _Snap(this.sheet, this.sel, {this.cells, this.rows, this.extras, this.book});
  final int sheet;
  final (int, int, int, int) sel;
  final Map<(int, int), XCell?>? cells;
  final Map<int, XRow>? rows;
  final List<XmlElement>? extras;
  final Uint8List? book;
  late final int size = book != null ? book!.length ~/ 60 : cells?.length ?? rows!.values.fold(0, (a, r) => a + r.cells.length + 1);
}

class ExcelEditorScreen extends StatefulWidget {
  const ExcelEditorScreen({super.key, required this.bytes, required this.name});
  final Uint8List bytes;
  final String name;

  @override
  State<ExcelEditorScreen> createState() => ExcelEditorScreenState();
}

const _tabs = ['ملف', 'الصفحة الرئيسية', 'إدراج', 'تخطيط الصفحة', 'صيغ', 'بيانات', 'مراجعة', 'عرض'];

class ExcelEditorScreenState extends State<ExcelEditorScreen> with SingleTickerProviderStateMixin {
  late XlsxPkg pkg;
  late XStyles st;
  late XSheet sheet;
  int sheetIndex = 0;
  late String name = widget.name;
  String? _err;
  bool _changed = false;

  /// الملف الذي حُفظ فيه من قبل: الحفظ التالي يحدّثه بدل نسخة جديدة.
  StoredFile? _saved;

  // التحديد: من (ar,ac) الخلية النشطة إلى (br,bc)
  int ar = 0, ac = 0, br = 0, bc = 0;
  bool _extend = false;
  final _formula = TextEditingController();
  final _formulaFocus = FocusNode();
  final _undo = <_Snap>[];
  final _redo = <_Snap>[];
  final _looks = <int, CellLook>{};
  Set<(int, int)> _dups = {};
  Map<(int, int), CondLook> _cond = const {};
  Set<(int, int)> _comments = const {}, _links = const {};
  List<SheetObject> _objects = const [];
  final _images = <SheetObject, ui.Image>{};
  final _imageCache = <int, ui.Image>{};
  SheetObject? _object;
  bool _search = false;
  final _find = TextEditingController();
  final _repl = TextEditingController();
  List<(int, int)> _hits = const [];
  int _hit = -1;

  // العرض
  double zoom = 1;
  bool _showFormulas = false, _showHeads = true, _showBar = true;

  /// نسخ التنسيق: التنسيقات المأخوذة، ويُطبَّق على ما يُحدد بعدها.
  List<List<int?>>? _painter;
  late final TabController _tab = TabController(length: _tabs.length, vsync: this, initialIndex: 1);

  GridLayout? _layout;
  GridLayout get layout => _layout ??= GridLayout(sheet, look, _view.width / zoom, _view.height / zoom);
  Size _view = const Size(1600, 900);
  final _gridFocus = FocusNode(debugLabel: 'جدول إكسل');
  final _gridKey = GlobalKey<SheetGridState>();
  final _vScroll = ScrollController();
  final _hScroll = ScrollController();

  int get r1 => math.min(ar, br);
  int get r2 => math.max(ar, br);
  int get c1 => math.min(ac, bc);
  int get c2 => math.max(ac, bc);
  String get selRef => rangeRef(r1, c1, r2, c2);
  bool get _many => r1 != r2 || c1 != c2;

  /// الجدول المرسوم (للاختبار: أماكن الخلايا على الشاشة).
  SheetGridState get grid => _gridKey.currentState!;

  @override
  void initState() {
    super.initState();
    try {
      _load(widget.bytes, 0);
    } catch (e) {
      _err = friendlyError(e);
    }
  }

  bool _sized = false;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // الهاتف: أكبر قليلاً حتى تُلمس الخلايا بسهولة
    if (!_sized && !_desktop) zoom = 1.25;
    _sized = true;
  }

  void _load(Uint8List b, int i) {
    pkg = XlsxPkg(b);
    _peeked.clear();
    st = XStyles(pkg);
    sheetIndex = i.clamp(0, pkg.sheets.length - 1);
    // أول ورقة ظاهرة
    if (sheetHidden(pkg, sheetIndex)) sheetIndex = [for (var k = 0; k < pkg.sheets.length; k++) if (!sheetHidden(pkg, k)) k].firstOrNull ?? sheetIndex;
    sheet = pkg.sheet(sheetIndex);
    _looks.clear();
    _object = null;
    if (pkg.uncached.contains(sheetIndex)) refreshCachedValues(sheet);
    _refresh();
  }

  @override
  void dispose() {
    for (final c in [_hScroll, _vScroll, _gridFocus, _formula, _formulaFocus, _find, _repl, _tab]) {
      c.dispose();
    }
    for (final i in _imageCache.values) {
      i.dispose();
    }
    super.dispose();
  }

  /// الملف كما يُحفظ الآن (للاختبار).
  Uint8List get currentBytes => _bytes();

  /// الملف بكل تعديلاته، وقيم معادلات كل الأوراق محدّثة (الأوراق الأخرى قد تعتمد على هذه).
  Uint8List _bytes() {
    sheet.write();
    if (_changed && pkg.sheets.length > 1) {
      final live = {for (var i = 0; i < pkg.sheets.length; i++) if (pkg.xml(pkg.sheets[i].path) != null) i: i == sheetIndex ? sheet : pkg.sheet(i)};
      final calc = WorkbookCalc(pkg, live: live);
      for (final e in live.entries) {
        if (e.key != sheetIndex && calc.recalc(e.key) > 0) e.value.write();
      }
    }
    return pkg.save();
  }

  /// حالة الورقة كاملة (للعمليات على البنية)، أو الخلايا [cells] فقط (للكتابة والتنسيق: فوري حتى بالجداول الكبيرة).
  _Snap _state([Iterable<(int, int)>? cells]) => cells != null
      ? _Snap(sheetIndex, (ar, ac, br, bc), cells: {for (final k in cells) k: sheet.cell(k.$1, k.$2)?.copy()})
      : _Snap(sheetIndex, (ar, ac, br, bc),
          rows: {for (final e in sheet.rows.entries) e.key: e.value.copy()}, extras: [for (final n in sheet.doc.rootElement.childElements) if (n.localName != 'sheetData') n.copy()]);

  _Snap _bookState() {
    sheet.write();
    return _Snap(sheetIndex, (ar, ac, br, bc), book: pkg.save());
  }

  void _push(_Snap s) {
    _undo.add(s);
    // الحد حسب الحجم لا العدد فقط، حتى لا تمتلئ ذاكرة الهاتف
    var total = 0;
    for (var i = _undo.length - 1; i >= 0; i--) {
      total += _undo[i].size;
      if (_undo.length - i > 100 || (total > 600000 && i < _undo.length - 1)) {
        _undo.removeRange(0, i + 1);
        break;
      }
    }
    _redo.clear();
    _changed = true;
  }

  void snapshot([Iterable<(int, int)>? cells]) => _push(_state(cells));

  void _apply(_Snap x) {
    if (x.book != null) {
      _load(x.book!, x.sheet);
    } else {
      if (x.sheet != sheetIndex) _openSheet(x.sheet);
      if (x.cells != null) {
        for (final e in x.cells!.entries) {
          if (e.value == null) {
            sheet.rows[e.key.$1]?.cells.remove(e.key.$2);
          } else {
            sheet.set(e.key.$1, e.key.$2, e.value!.copy());
          }
        }
      } else {
        sheet.rows
          ..clear()
          ..addAll({for (final e in x.rows!.entries) e.key: e.value.copy()});
        final root = sheet.doc.rootElement;
        final data = root.childElements.firstWhere((e) => e.localName == 'sheetData');
        root.children.removeWhere((n) => n is XmlElement && !identical(n, data));
        var before = true;
        for (final n in x.extras!) {
          if (before && worksheetOrder.indexOf(n.localName) > worksheetOrder.indexOf('sheetData')) before = false;
          if (before) {
            root.children.insert(root.children.indexOf(data), n.copy());
          } else {
            root.children.add(n.copy());
          }
        }
      }
    }
    ar = x.sel.$1;
    ac = x.sel.$2;
    br = x.sel.$3;
    bc = x.sel.$4;
    _after();
  }

  _Snap _reverse(_Snap x) {
    if (x.book != null) return _bookState();
    if (x.sheet != sheetIndex) _openSheet(x.sheet);
    return _state(x.cells?.keys);
  }

  void undo() {
    if (_undo.isEmpty) return;
    setState(() {
      final x = _undo.removeLast();
      _redo.add(_reverse(x));
      _apply(x);
      _changed = true;
    });
  }

  void redo() {
    if (_redo.isEmpty) return;
    setState(() {
      final x = _redo.removeLast();
      _undo.add(_reverse(x));
      _apply(x);
      _changed = true;
    });
  }

  void _openSheet(int i) {
    sheet.write();
    sheetIndex = i;
    sheet = pkg.sheet(i);
    ar = br = ac = bc = 0;
    _hits = const [];
    _hit = -1;
    _object = null;
    _painter = null;
  }

  void openSheet(int i) {
    if (i == sheetIndex) return;
    _commit();
    setState(() {
      _openSheet(i);
      _after();
    });
    if (_vScroll.hasClients) _vScroll.jumpTo(0);
    if (_hScroll.hasClients) _hScroll.jumpTo(0);
  }

  void _snack(String t) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(t)));

  /// الورقة المحمية: يُسمح بالخلايا غير المقفلة فقط، كما في إكسل.
  bool _blocked([Iterable<(int, int)>? cells]) {
    if (!sheetProtected(sheet)) return false;
    if (cells != null && cells.every((k) => !look(sheet.cell(k.$1, k.$2)?.style).locked)) return false;
    _snack('الورقة محمية. أزل الحماية من تبويب «مراجعة» أولاً');
    return true;
  }

  /// عملية على الورقة: خطوة تراجع واحدة، وإذا تعذّرت ترجع الورقة كما كانت مع شرح السبب.
  T? _op<T>(T Function() f) {
    if (_blocked()) return null;
    snapshot();
    try {
      late T r;
      setState(() {
        r = f();
        _after();
      });
      return r;
    } catch (e) {
      setState(() => _apply(_undo.removeLast()));
      _snack(friendlyError(e));
      return null;
    }
  }

  void _setSel((int, int, int, int) s) {
    ar = s.$1;
    ac = s.$2;
    br = s.$3;
    bc = s.$4;
  }

  /// عملية على الملف كله (الأوراق، الرسوم، التعليقات، إعداد الصفحة). [f] ترجع رقم الورقة التي تُفتح بعدها.
  bool _book(int Function() f) {
    _commit();
    final before = _bookState();
    try {
      final at = f();
      setState(() {
        final keep = at == sheetIndex, sel = (ar, ac, br, bc);
        sheetIndex = at;
        sheet = pkg.sheet(at);
        st = XStyles(pkg);
        _looks.clear();
        _peeked.clear();
        _object = null;
        _push(before);
        if (!keep) {
          ar = br = ac = bc = 0;
        } else {
          _setSel(sel);
        }
        _after();
      });
      return true;
    } catch (e) {
      setState(() {
        _load(before.book!, before.sheet);
        _setSel(before.sel);
        _syncFormula();
      });
      _snack(friendlyError(e));
      return false;
    }
  }

  Iterable<(int, int)> get _selCells sync* {
    for (var r = r1; r <= r2; r++) {
      for (var c = c1; c <= c2; c++) {
        yield (r, c);
      }
    }
  }

  /// بعد أي تعديل: القيم المحسوبة والتمييز.
  void _after() {
    refreshCachedValues(sheet);
    _refresh();
  }

  void _refresh() {
    _dups = duplicateCells(sheet);
    _cond = condLooks(sheet, st);
    _comments = commentsOf(sheet).keys.toSet();
    final hl = sheet.doc.rootElement.childElements.where((e) => e.localName == 'hyperlinks').firstOrNull;
    _links = {
      for (final h in hl?.childElements ?? const <XmlElement>[])
        if (parseRange(h.getAttribute('ref') ?? '') case final r?) (r.$1, r.$2),
    };
    _objects = sheetObjects(sheet);
    _object = null;
    _loadImages();
    _layout = null;
    _syncFormula();
  }

  void _loadImages() {
    _images.clear();
    for (final o in _objects) {
      final b = o.image;
      if (b == null) continue;
      final k = identityHashCode(b);
      final have = _imageCache[k];
      if (have != null) {
        _images[o] = have;
        continue;
      }
      ui.decodeImageFromList(b, (im) {
        if (!mounted) return im.dispose();
        _imageCache[k] = im;
        setState(() => _images[o] = im);
      });
    }
  }

  String _source(int r, int c) {
    final x = sheet.cell(r, c);
    if (x == null) return '';
    if (x.formula != null) return '=${x.formula}';
    if (x.kind == XKind.bool) return x.text == '1' ? 'TRUE' : 'FALSE';
    // التاريخ والنسبة يظهران للتعديل بشكلهما لا برقمهما الداخلي
    if (x.kind == XKind.num) {
      final f = look(x.style).numFmt, v = x.number;
      if (v != null && isDateFormat(f) && v >= 1 && v == v.roundToDouble()) return formatValue(x.text, 'yyyy/mm/dd');
      if (v != null && f.contains('%')) return '${numText(double.parse((v * 100).toStringAsPrecision(12)))}%';
    }
    return x.text;
  }

  void _syncFormula() => _formula.text = _source(ar, ac);

  CellLook look(int? xf) => _looks[xf ?? 0] ??= st.look(xf ?? 0);

  /// ما كُتب في شريط المعادلات ولم يُدخل بعد يُدخل (مثل إكسل) عند الانتقال أو الحفظ.
  void _commit() {
    if (_pending) setCell(ar, ac, _formula.text);
  }

  /// كتابة في شريط المعادلات لم تُدخل بعد.
  bool get _pending => _formula.text != _source(ar, ac);

  void select(int r, int c, {bool extend = false}) {
    // أثناء كتابة معادلة: لمس خلية يضيف مرجعها
    final f = _formula.text;
    if (_formulaFocus.hasFocus && f.startsWith('=') && RegExp(r'[=+\-*/(,;:<>&^]$').hasMatch(f.trimRight()) && (r != ar || c != ac)) {
      final t = '$f${a1(r, c)}';
      _formula.value = TextEditingValue(text: t, selection: TextSelection.collapsed(offset: t.length));
      setState(() {});
      return;
    }
    _commit();
    setState(() {
      _object = null;
      if (extend || _extend) {
        br = r;
        bc = c;
      } else {
        final m = layout.mergeOf(r, c);
        ar = r;
        ac = c;
        br = m == null ? r : math.min(m.$3, 1048575);
        bc = m == null ? c : m.$4;
      }
      _syncFormula();
    });
    if (_painter != null && !extend) _paintFormat();
    _show(br, bc);
  }

  /// يمرّر الجدول حتى تظهر الخلية.
  void _show(int r, int c) {
    final l = layout;
    final (fr, fc) = frozen(sheet);
    if (r >= l.rows || c >= l.cols) {
      // خارج ما رُسم (الذهاب إلى خلية بعيدة)
      return;
    }
    void to(ScrollController s, double from, double size, double head, double lockedPart) {
      if (!s.hasClients) return;
      final p = s.position, a = from * zoom, b = (from + size) * zoom + head;
      if (a - lockedPart < p.pixels) {
        p.jumpTo((a - lockedPart).clamp(0, p.maxScrollExtent));
      } else if (b > p.pixels + p.viewportDimension) {
        p.jumpTo((b - p.viewportDimension).clamp(0, p.maxScrollExtent));
      }
    }

    if (r >= fr) to(_vScroll, l.rowY[r], l.rowH[r], gridHeadH, fr == 0 ? 0 : l.rowY[math.min(fr, l.rows - 1)] * zoom);
    if (c >= fc) to(_hScroll, l.colX[c], l.colW[c], gridHeadW, fc == 0 ? 0 : l.colX[math.min(fc, l.cols - 1)] * zoom);
  }

  bool get _desktop => const {TargetPlatform.windows, TargetPlatform.linux, TargetPlatform.macOS}.contains(Theme.of(context).platform);

  void _setZoom(double z) {
    final n = z.clamp(0.4, 4.0);
    if ((n - zoom).abs() < 0.005) return;
    setState(() {
      zoom = n;
      _layout = null;
    });
  }

  /// لوحة مفاتيح اللابتوب كما في إكسل: الأسهم، Ctrl مع الأسهم، Home وEnd، Enter، Tab، F2، والكتابة مباشرة فوق الخلية.
  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final hk = HardwareKeyboard.instance;
    final k = e.logicalKey, ctrl = hk.isControlPressed && !hk.isAltPressed, shift = hk.isShiftPressed;
    void go(int dr, int dc, {bool jump = false}) {
      final l = layout;
      var r = shift ? br : ar, c = shift ? bc : ac;
      if (!shift) {
        // من خلية مدمجة: بعد حافتها
        final m = l.mergeOf(ar, ac);
        if (m != null) {
          if (dr > 0) r = m.$3;
          if (dc > 0) c = m.$4;
        }
      }
      if (jump) {
        (r, c) = _edge(r, c, dr, dc);
      } else {
        r += dr;
        while (r > 0 && r < l.rows - 1 && l.rowH[r] == 0) {
          r += dr;
        }
        c += dc;
        while (c > 0 && c < l.cols - 1 && l.colW[c] == 0) {
          c += dc;
        }
      }
      select(r.clamp(0, 1048575), c.clamp(0, 16383), extend: shift);
    }

    final side = sheetRtl(sheet) ? -1 : 1;
    if (k == LogicalKeyboardKey.arrowUp) {
      go(-1, 0, jump: ctrl);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowDown) {
      go(1, 0, jump: ctrl);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowRight || k == LogicalKeyboardKey.arrowLeft) {
      go(0, k == LogicalKeyboardKey.arrowRight ? side : -side, jump: ctrl);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.home) {
      select(ctrl ? 0 : ar, 0, extend: shift);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.end && ctrl) {
      select(math.max(0, layout.lastRow), math.max(0, layout.lastCol), extend: shift);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.pageDown || k == LogicalKeyboardKey.pageUp) {
      final n = math.max(1, (_view.height / (20 * zoom)).floor() - 3);
      if (ctrl) {
        final vis = [for (var i = 0; i < pkg.sheets.length; i++) if (!sheetHidden(pkg, i)) i], at = vis.indexOf(sheetIndex) + (k == LogicalKeyboardKey.pageDown ? 1 : -1);
        if (at >= 0 && at < vis.length) openSheet(vis[at]);
      } else {
        select((ar + (k == LogicalKeyboardKey.pageDown ? n : -n)).clamp(0, layout.rows - 1), ac, extend: shift);
      }
      return KeyEventResult.handled;
    }
    if (ctrl) {
      final f = <LogicalKeyboardKey, VoidCallback>{
        LogicalKeyboardKey.keyC: copySel,
        LogicalKeyboardKey.keyX: () => copySel(cut: true),
        LogicalKeyboardKey.keyV: paste,
        LogicalKeyboardKey.keyZ: undo,
        LogicalKeyboardKey.keyY: redo,
        LogicalKeyboardKey.keyA: selectAll,
        LogicalKeyboardKey.keyD: () => fill(down: true),
        LogicalKeyboardKey.keyR: () => fill(down: false),
        LogicalKeyboardKey.keyK: linkDialog,
        LogicalKeyboardKey.semicolon: () => _put(DateTime.now(), time: shift),
        LogicalKeyboardKey.digit1: cellFormatDialog,
        LogicalKeyboardKey.backquote: () => setState(() => _showFormulas = !_showFormulas),
      }[k];
      if (f == null) return KeyEventResult.ignored;
      f();
      return KeyEventResult.handled;
    }
    if (hk.isAltPressed || hk.isMetaPressed) return KeyEventResult.ignored;
    if (k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter) {
      select((ar + (shift ? -1 : 1)).clamp(0, 1048575), ac);
    } else if (k == LogicalKeyboardKey.tab) {
      select(ar, (ac + (shift ? -1 : 1)).clamp(0, 16383));
    } else if (k == LogicalKeyboardKey.delete || k == LogicalKeyboardKey.backspace) {
      _object != null ? deleteObject() : clearSel();
    } else if (k == LogicalKeyboardKey.escape) {
      setState(() {
        _painter = null;
        _clipFrom = null;
        _object = null;
      });
    } else if (k == LogicalKeyboardKey.f2) {
      if (shift) {
        commentDialog();
      } else {
        _formulaFocus.requestFocus();
      }
    } else if ((e.character ?? '').isNotEmpty && e.character!.codeUnitAt(0) >= 32) {
      _formula.value = TextEditingValue(text: e.character!, selection: TextSelection.collapsed(offset: e.character!.length));
      _formulaFocus.requestFocus();
      setState(() {});
      WidgetsBinding.instance.addPostFrameCallback((_) => _formula.selection = TextSelection.collapsed(offset: _formula.text.length));
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  /// Ctrl مع السهم: إلى طرف البيانات المتصلة.
  (int, int) _edge(int r, int c, int dr, int dc) {
    bool full(int y, int x) => !(sheet.cell(y, x)?.isBlank ?? true);
    final maxR = math.max(sheet.maxRow, 0), maxC = math.max(sheet.maxCol, 0);
    bool inside(int y, int x) => y >= 0 && x >= 0 && y <= maxR && x <= maxC;
    var y = r + dr, x = c + dc;
    if (!inside(y, x)) return (dr < 0 ? 0 : (dr > 0 ? math.max(r, maxR) : r), dc < 0 ? 0 : (dc > 0 ? math.max(c, maxC) : c));
    if (full(r, c) && full(y, x)) {
      while (inside(y + dr, x + dc) && full(y + dr, x + dc)) {
        y += dr;
        x += dc;
      }
    } else {
      while (inside(y + dr, x + dc) && !full(y, x)) {
        y += dr;
        x += dc;
      }
    }
    return (y, x);
  }

  /// خلية من نص مكتوب: معادلة (=…)، رقم، تاريخ (2026/12/30)، نسبة (15%)، أو نص. الأرقام الطويلة وما يبدأ بصفر تبقى نصاً.
  XCell _parse(String v, XCell? old) {
    final t = v.trim();
    if (old != null && old.formula == null && old.text == v && old.kind != XKind.bool) return old.copy();
    if (t.startsWith('=') && t.length > 1) return XCell(XKind.num, '', formula: t.substring(1), style: old?.style, array: old?.formula == t.substring(1) ? old?.array : null);
    if (t.isEmpty) return XCell(XKind.empty, '', style: old?.style);
    final w = t.replaceAllMapped(RegExp('[٠-٩]'), (m) => '${m[0]!.codeUnitAt(0) - 0x660}');
    // تنسيق «نص»: يبقى ما كُتب كما هو
    if (look(old?.style).numFmt == '@') return XCell.ofText(v, style: old?.style);
    final general = look(old?.style).numFmt == 'General';
    int styled(String fmt) => general ? st.restyle(old?.style ?? 0, numFmt: fmt) : old!.style!;
    final d = RegExp(r'^(\d{4})[/-](\d{1,2})[/-](\d{1,2})$').firstMatch(w);
    if (d != null) {
      final y = int.parse(d[1]!), m = int.parse(d[2]!), day = int.parse(d[3]!);
      final dt = DateTime.utc(y, m, day);
      if (y >= 1901 && dt.month == m && dt.day == day) return XCell.ofNum(dt.difference(DateTime.utc(1899, 12, 30)).inDays, style: styled('yyyy/mm/dd'));
    }
    // 31/12/2026 يوم ثم شهر ثم سنة
    final d2 = RegExp(r'^(\d{1,2})[/-](\d{1,2})[/-](\d{4})$').firstMatch(w);
    if (d2 != null) {
      final day = int.parse(d2[1]!), m = int.parse(d2[2]!), y = int.parse(d2[3]!);
      final dt = DateTime.utc(y, m, day);
      if (y >= 1901 && dt.month == m && dt.day == day) return XCell.ofNum(dt.difference(DateTime.utc(1899, 12, 30)).inDays, style: styled('dd/mm/yyyy'));
    }
    final tm = RegExp(r'^(\d{1,2}):(\d{2})(?::(\d{2}))?$').firstMatch(w);
    if (tm != null) {
      final h = int.parse(tm[1]!), mi = int.parse(tm[2]!), sec = int.parse(tm[3] ?? '0');
      if (h < 24 && mi < 60 && sec < 60) return XCell.ofNum((h * 3600 + mi * 60 + sec) / 86400, style: styled(tm[3] == null ? 'h:mm' : 'h:mm:ss'));
    }
    if (const {'TRUE', 'FALSE'}.contains(w.toUpperCase())) return XCell(XKind.bool, w.toUpperCase() == 'TRUE' ? '1' : '0', style: old?.style);
    final pc = RegExp(r'^(-?\d+(\.\d+)?)%$').firstMatch(w);
    if (pc != null) return XCell.ofNum(num.parse(pc[1]!) / 100, style: styled(pc[2] == null ? '0%' : '0.00%'));
    if (RegExp(r'^-?(\d+|\d{1,3}(,\d{3})+)(\.\d+)?$').hasMatch(w) && !RegExp(r'^-?0\d').hasMatch(w) && w.replaceAll(RegExp(r'\D'), '').length <= 11) {
      return XCell.ofNum(num.parse(w.replaceAll(',', '')), style: old?.style);
    }
    return XCell.ofText(v, style: old?.style);
  }

  void setCell(int r, int c, String v) {
    final old = sheet.cell(r, c);
    final now = _parse(v, old);
    if (old != null && old.text == now.text && old.formula == now.formula && old.kind == now.kind) return;
    if (old == null && now.kind == XKind.empty) return;
    if (_blocked([(r, c)])) {
      _syncFormula();
      return;
    }
    if (now.formula != null) {
      final p = formulaProblem(now.formula!);
      if (p != null) {
        _snack('المعادلة غير صحيحة: $p');
        return;
      }
    }
    final rule = validationAt(sheet, r, c);
    if (rule != null) {
      final p = validationProblem(sheet, rule, v);
      if (p != null) {
        _snack(p);
        setState(_syncFormula);
        return;
      }
    }
    snapshot([(r, c)]);
    setState(() {
      sheet.set(r, c, now);
      _after();
    });
  }

  /// تطبيق تنسيق على كل خلايا التحديد.
  void restyleSel(
      {bool? bold, bool? italic, bool? underline, bool? doubleUnderline, bool? strike, String? script, String? font, double? size, String? color, String? fill, String? border, String? hAlign, String? vAlign, int? indent, int? rotation, bool? wrap, bool? shrink, bool? locked, String? numFmt}) {
    restyleWith((base) => st.restyle(base,
        bold: bold, italic: italic, underline: underline, doubleUnderline: doubleUnderline, strike: strike, script: script, font: font, size: size, color: color, fill: fill, border: border, hAlign: hAlign, vAlign: vAlign, indent: indent, rotation: rotation, wrap: wrap, shrink: shrink, locked: locked, numFmt: numFmt));
  }

  /// يغيّر تنسيق كل خلية من التحديد حسب تنسيقها الحالي (و[cell] مكانها، للحدود الخارجية).
  void restyleWith(int Function(int base) f, {int Function(int base, int r, int c)? cell}) {
    // عمود أو ورقة كاملة: ضمن حدود الجدول
    final sel = _selCells.take(200000).toList();
    if (_blocked()) return;
    snapshot(sel);
    final cache = <int, int>{};
    setState(() {
      for (final (r, c) in sel) {
        final x = sheet.cell(r, c);
        final base = x?.style ?? 0;
        final ns = cell != null ? cell(base, r, c) : (cache[base] ??= f(base));
        if (x == null) {
          sheet.set(r, c, XCell(XKind.empty, '', style: ns));
        } else {
          x.style = ns;
        }
      }
      _cond = condLooks(sheet, st);
      _layout = null;
      _syncFormula();
    });
  }

  /// الحدود كما في قائمة إكسل: الكل، الخارجية، ضلع واحد، بلا حدود…
  void borderSel(String kind, {String color = '000000'}) {
    final XSide thin = ('thin', color), thick = ('medium', color), dbl = ('double', color);
    if (kind == 'all' || kind == 'none') {
      final s = kind == 'all' ? thin : null;
      return restyleWith((b) => b, cell: (b, r, c) => st.restyle(b, sides: {'start': s, 'end': s, 'top': s, 'bottom': s}));
    }
    restyleWith((b) => b, cell: (b, r, c) {
      final top = r == r1, bottom = r == r2, start = c == c1, end = c == c2;
      final m = switch (kind) {
        'outer' => {if (top) 'top': thin, if (bottom) 'bottom': thin, if (start) 'start': thin, if (end) 'end': thin},
        'thick' => {if (top) 'top': thick, if (bottom) 'bottom': thick, if (start) 'start': thick, if (end) 'end': thick},
        'inner' => {if (!top) 'top': thin, if (!bottom) 'bottom': thin, if (!start) 'start': thin, if (!end) 'end': thin},
        'top' => {if (top) 'top': thin},
        'bottom' => {if (bottom) 'bottom': thin},
        'start' => {if (start) 'start': thin},
        'end' => {if (end) 'end': thin},
        'top_bottom' => {if (top) 'top': thin, if (bottom) 'bottom': thin},
        'bottom_double' => {if (bottom) 'bottom': dbl},
        'top_double' => {if (top) 'top': thin, if (bottom) 'bottom': dbl},
        _ => <String, XSide?>{},
      };
      return m.isEmpty ? b : st.restyle(b, sides: m);
    });
  }

  /// زيادة أو تقليل المنازل العشرية.
  void decimals(int d) => restyleWith((b) {
        final f = look(b).numFmt;
        final base = f == 'General' ? '0' : f;
        final next = base.split(';').map((s) {
          final m = RegExp(r'(0|#)(\.0+)?(?=[^0#.]*$)').allMatches(s).lastOrNull;
          if (m == null) return s;
          final n = ((m[2]?.length ?? 1) - 1 + d).clamp(0, 15);
          return s.replaceRange(m.start, m.end, '${m[1]}${n == 0 ? '' : '.${'0' * n}'}');
        }).join(';');
        return st.restyle(b, numFmt: next);
      });

  // ---------------- النسخ واللصق ----------------

  /// آخر نسخة: نصها، وخلاياها بتنسيقها ومعادلاتها ومكانها الأصلي، وهل هي قص (المقصوص تبقى مراجع معادلاته كما هي، مثل إكسل).
  (String, List<List<XCell?>>, int, int, bool)? _clip;
  (int, int, int, int)? _clipFrom;
  int _clipSheet = -1;

  void copySel({bool cut = false}) {
    _commit();
    final end = math.min(r2, math.max(sheet.maxRow, r1));
    // المخفي بالتصفية لا يُنسخ
    final src = [for (var r = r1; r <= end; r++) if (!rowHidden(sheet, r) || r1 == r2) r];
    final rows = [
      for (final r in src) [for (var c = c1; c <= c2; c++) sheet.cell(r, c)?.copy()],
    ];
    if (rows.isEmpty) return;
    String shown(XCell? x) => x == null ? '' : (x.kind == XKind.num ? formatValue(x.text, look(x.style).numFmt) : x.text);
    final t = [for (final row in rows) [for (final x in row) shown(x).replaceAll(RegExp('[\t\n]'), ' ')].join('\t')].join('\n');
    Clipboard.setData(ClipboardData(text: t));
    _clip = (t, rows, r1, c1, cut);
    if (cut) {
      _clipFrom = null;
      clearSel();
    } else {
      setState(() {
        _clipFrom = (r1, c1, end, c2);
        _clipSheet = sheetIndex;
      });
      _snack('نُسخت ${showNumber('${rows.length * (c2 - c1 + 1)}')} خلية');
    }
  }

  /// [what]: كل شيء، أو قيم، أو تنسيق، أو معادلات. [flip] تبديل الصفوف والأعمدة.
  Future<void> paste({String what = 'all', bool flip = false}) async {
    final t = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
    if (t.isEmpty || !mounted) return;
    final own = _clip != null && _clip!.$1.trimRight() == t.replaceAll('\r\n', '\n').trimRight() ? _clip : null;
    if (own == null && what == 'format') return _snack('انسخ خلايا من الجدول أولاً');
    final lines = t.replaceAll('\r\n', '\n').split('\n');
    if (lines.length > 1 && lines.last.isEmpty) lines.removeLast();
    final grid = own != null ? null : [for (final l in lines) l.split('\t')];
    final h0 = own?.$2.length ?? grid!.length, w0 = own != null ? own.$2.first.length : grid!.fold(0, (m, r) => math.max(m, r.length));
    var h = flip ? w0 : h0, w = flip ? h0 : w0;
    // خلية أو كتلة واحدة على تحديد أكبر: تتكرر فيه كما في إكسل
    final th = r2 - r1 + 1, tw = c2 - c1 + 1;
    if (own != null && !own.$5 && _many && th % h == 0 && tw % w == 0 && th * tw <= 200000) {
      h = th;
      w = tw;
    }
    final ph = flip ? w0 : h0, pw = flip ? h0 : w0;
    final top = r1, left = c1;
    if (top + h > 1048576 || left + w > 16384) return _snack('المكان لا يسع ما نُسخ');
    final cells = [for (var r = 0; r < h; r++) for (var c = 0; c < w; c++) (top + r, left + c)];
    if (_blocked(cells)) return;
    snapshot(cells);
    setState(() {
      for (var r = 0; r < h; r++) {
        for (var c = 0; c < w; c++) {
          final sr = flip ? c % pw : r % ph, sc = flip ? r % ph : c % pw;
          final old = sheet.cell(top + r, left + c);
          if (own != null) {
            final src = own.$2[sr][sc];
            final x = src?.copy() ?? XCell(XKind.empty, '', style: what == 'all' ? null : old?.style);
            if (what == 'format') {
              final n = old?.copy() ?? XCell(XKind.empty, '');
              n.style = src?.style;
              sheet.set(top + r, left + c, n);
              continue;
            }
            if (what == 'values') {
              sheet.set(top + r, left + c, XCell(x.kind, x.text, style: old?.style));
              continue;
            }
            // المراجع النسبية تتبع المكان الجديد
            if (x.formula != null && !own.$5) x.formula = shiftFormula(x.formula!, top + r - own.$3 - sr, left + c - own.$4 - sc);
            if (what == 'formulas') x.style = old?.style;
            sheet.set(top + r, left + c, x);
          } else if (sr < grid!.length && sc < grid[sr].length) {
            sheet.set(top + r, left + c, _parse(grid[sr][sc], XCell(XKind.empty, '', style: old?.style)));
          }
        }
      }
      ar = top;
      ac = left;
      br = top + h - 1;
      bc = left + w - 1;
      _after();
    });
  }

  void copyFormat() {
    setState(() => _painter = _painter != null ? null : [for (var r = r1; r <= math.min(r2, r1 + 200); r++) [for (var c = c1; c <= math.min(c2, c1 + 200); c++) sheet.cell(r, c)?.style]]);
    if (_painter != null) _snack('المس الخلية أو النطاق لتطبيق التنسيق عليه');
  }

  void _paintFormat() {
    final p = _painter!;
    _painter = null;
    if (!_many) {
      br = r1 + p.length - 1;
      bc = c1 + p.first.length - 1;
    }
    final r0 = r1, c0 = c1;
    restyleWith((b) => b, cell: (b, r, c) => p[(r - r0) % p.length][(c - c0) % p.first.length] ?? 0);
  }

  void selectAll() {
    _commit();
    setState(() {
      ar = ac = 0;
      br = math.max(0, layout.lastRow);
      bc = math.max(0, layout.lastCol);
      _syncFormula();
    });
  }

  void clearSel() {
    final sel = [for (final k in _selCells.take(200000)) if (sheet.cell(k.$1, k.$2) != null) k];
    if (sel.isEmpty || _blocked(sel)) return;
    snapshot(sel);
    setState(() {
      for (final (r, c) in sel) {
        sheet.set(r, c, XCell(XKind.empty, '', style: sheet.cell(r, c)!.style));
      }
      _after();
    });
  }

  /// مسح التنسيق فقط، أو كل شيء (مع التعليقات والروابط).
  void clearMore(String what) {
    if (_blocked()) return;
    if (what == 'content') return clearSel();
    if (what == 'format') return restyleWith((_) => 0);
    if (what == 'links') {
      _book(() {
        for (final k in _selCells.where(_links.contains).toList()) {
          setLink(sheet, k.$1, k.$2, null);
        }
        return _keep();
      });
      return;
    }
    if (what == 'comments' || what == 'all') {
      _book(() {
        for (final k in _comments.where((k) => k.$1 >= r1 && k.$1 <= r2 && k.$2 >= c1 && k.$2 <= c2).toList()) {
          setComment(sheet, k.$1, k.$2, '');
        }
        if (what == 'all') {
          for (final k in _links.where((k) => k.$1 >= r1 && k.$1 <= r2 && k.$2 >= c1 && k.$2 <= c2).toList()) {
            setLink(sheet, k.$1, k.$2, null);
          }
          clearValidation(sheet, selRef);
          clearCondRules(sheet, selRef);
          for (final (r, c) in _selCells.take(200000)) {
            if (sheet.cell(r, c) != null) sheet.set(r, c, XCell(XKind.empty, ''));
          }
        }
        return _keep();
      });
    }
  }

  /// بعد تعديل الورقة المفتوحة داخل [_book]: تُكتب وتبقى مفتوحة.
  int _keep() {
    sheet.write();
    return sheetIndex;
  }

  void fill({required bool down, bool series = false}) {
    if (!_many) return _snack('حدّد الخلية الأولى مع الخلايا التي تُعبّأ بعدها');
    if (_blocked()) return;
    final sel = _selCells.take(200000).toList();
    snapshot(sel);
    setState(() {
      fillRange(sheet, r1, c1, r2, c2, down: down, series: series);
      _after();
    });
  }

  Future<String?> pickColor(String title, String? now) => pickHexColor(context, title, paletteHex, keyPrefix: 'xcolor', current: now);

  // ---------------- البيانات ----------------

  void sortBy(bool asc) {
    final n = _op(() => sortRows(sheet, [(ac, asc)]));
    if (n != null) _snack('رُتّب ${showNumber('$n')} صف حسب العمود ${colLetters(ac)}');
  }

  Future<void> filter() async {
    final h = headerRow(sheet);
    final data = dataRows(sheet);
    if (data.isEmpty) return _snack('لا توجد بيانات للتصفية');
    final col = ac;
    final seen = <String>{};
    final values = <String>[
      // الصفوف الفارغة بين البيانات ضمن النطاق أيضاً: تظهر «(فارغ)» ولا تختفي بلا علم المستخدم
      for (var r = h + 1; r <= data.last; r++)
        if (seen.add(normCell(sheet.text(r, ac)))) sheet.text(r, ac).trim(),
    ]..sort();
    final keep = values.toSet();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text('تصفية «${sheet.text(h, ac).isEmpty ? colLetters(ac) : sheet.text(h, ac)}»'),
          content: SizedBox(
            width: 320,
            height: 360,
            child: Column(children: [
              Row(children: [
                TextButton(onPressed: () => set(() => keep.addAll(values)), child: const Text('الكل')),
                TextButton(onPressed: () => set(keep.clear), child: const Text('لا شيء')),
              ]),
              Expanded(
                child: ListView(children: [
                  for (final v in values)
                    CheckboxListTile(
                      key: Key('xf_$v'),
                      dense: true,
                      value: keep.contains(v),
                      title: Text(v.isEmpty ? '(فارغ)' : v),
                      onChanged: (x) => set(() => x! ? keep.add(v) : keep.remove(v)),
                    ),
                ]),
              ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            FilledButton(key: const Key('xf_ok'), onPressed: () => Navigator.pop(ctx, true), child: const Text('تطبيق')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final n = _op(() => applyFilter(sheet, h, data.last, 0, sheet.maxCol, col, keep));
    if (n != null) _snack('أُخفي ${showNumber('$n')} صف');
  }

  void unfilter() => _op(() => clearFilter(sheet));

  void markDuplicates() {
    final one = r1 == r2 && c1 == c2;
    final n = _op(() {
      final data = dataRows(sheet);
      if (one && data.isEmpty) throw const FormatException('لا توجد بيانات في العمود');
      return highlightDuplicates(sheet, st, one ? rangeRef(data.first, ac, data.last, ac) : selRef);
    });
    if (n != null) _snack(n == 0 ? 'لا توجد قيم مكررة' : '${showNumber('$n')} خلية مكررة مميّزة');
  }

  void unmarkDuplicates() => _op(() => clearDuplicateRules(sheet));

  /// معادلة تحت التحديد لكل عمود. خلية واحدة: على كل بيانات عمودها.
  void autoSum(AggFn f) {
    final one = r1 == r2;
    _op(() {
      final data = dataRows(sheet);
      final top = one ? (data.firstOrNull ?? r1) : r1, bottom = one ? (data.lastOrNull ?? r1) : math.min(r2, math.max(sheet.maxRow, r1));
      final r = bottom + 1;
      for (var c = c1; c <= c2; c++) {
        if (!(sheet.cell(r, c)?.isBlank ?? true)) throw FormatException('الخلية ${a1(r, c)} تحت الجدول غير فارغة. حدّد الخلايا المطلوبة أو أفرغها أولاً.');
      }
      for (var c = c1; c <= c2; c++) {
        sheet.set(r, c, XCell(XKind.num, '', formula: '${f.fn}(${rangeRef(top, c, bottom, c)})', style: sheet.cell(bottom, c)?.style));
      }
      ar = br = r;
      ac = c1;
      bc = c2;
      return true;
    });
  }

  // ---------------- البحث ----------------

  void runFind() {
    final q = normCell(_find.text);
    final hits = <(int, int)>[];
    if (q.isNotEmpty) {
      final rows = [for (final r in sheet.rows.keys) if (!rowHidden(sheet, r)) r]..sort();
      for (final r in rows) {
        final cs = sheet.rows[r]!.cells.keys.toList()..sort();
        for (final c in cs) {
          if (normCell(sheet.text(r, c)).contains(q)) hits.add((r, c));
        }
      }
    }
    setState(() {
      _hits = hits;
      _hit = hits.isEmpty ? -1 : 0;
      if (hits.isNotEmpty) {
        ar = br = hits.first.$1;
        ac = bc = hits.first.$2;
        _syncFormula();
      }
    });
    if (hits.isNotEmpty) _show(ar, ac);
    if (hits.isEmpty && q.isNotEmpty) _snack('لا توجد نتائج');
  }

  void nextHit(int d) {
    if (_hits.isEmpty) return;
    setState(() {
      _hit = (_hit + d) % _hits.length;
      ar = br = _hits[_hit].$1;
      ac = bc = _hits[_hit].$2;
      _syncFormula();
    });
    _show(ar, ac);
  }

  void replaceAll() {
    if (_find.text.isEmpty) return;
    // نفس قواعد البحث (الهمزات والتشكيل والأرقام العربية)، فما يجده البحث يُستبدل
    final hits = <(int, int), String>{
      for (final r in sheet.rows.entries)
        for (final c in r.value.cells.entries)
          if (c.value.formula == null && c.value.kind != XKind.empty)
            if (replaceNormalized(c.value.text, _find.text, _repl.text) case final t?) (r.key, c.key): t,
    };
    if (hits.isEmpty) return _snack('لا توجد نتائج');
    snapshot(hits.keys);
    setState(() {
      for (final MapEntry(key: (r, c), value: t) in hits.entries) {
        final old = sheet.cell(r, c)!;
        // الرقم يبقى رقماً إذا بقي الناتج رقماً
        sheet.set(r, c, old.kind == XKind.num && num.tryParse(t) != null ? XCell(XKind.num, t, style: old.style) : XCell.ofText(t, style: old.style));
      }
      _after();
    });
    _snack('استُبدل في ${showNumber('${hits.length}')} خلية');
    runFind();
  }


  void rowsOp(String op) {
    if (op == 'clear') return clearSel();
    final lastR = math.min(r2, math.max(sheet.maxRow, r1));
    final n = math.min(r2 - r1 + 1, 1000), m = math.min(c2 - c1 + 1, 200);
    _op(() {
      switch (op) {
        case 'row_above':
          insertRows(sheet, r1, n);
        case 'row_below':
          insertRows(sheet, r2 + 1, n);
        case 'col_before':
          insertCols(sheet, c1, m);
        case 'col_after':
          insertCols(sheet, c2 + 1, m);
        case 'del_rows':
          deleteRows(sheet, {for (var r = r1; r <= lastR; r++) r});
          br = ar = r1;
        case 'del_cols':
          deleteCols(sheet, {for (var c = c1; c <= c2; c++) c});
          bc = ac = c1;
        case 'merge' || 'merge_center':
          if (_many) {
            mergeRange(sheet, selRef);
            if (op == 'merge_center') sheet.cell(r1, c1)?.style = st.restyle(sheet.cell(r1, c1)?.style ?? 0, hAlign: 'center');
          }
        case 'merge_across':
          for (var r = r1; r <= math.min(r2, r1 + 5000); r++) {
            if (c1 != c2) mergeRange(sheet, rangeRef(r, c1, r, c2));
          }
        case 'unmerge':
          sheet.setMerges([
            for (final m in sheet.merges)
              if (parseRange(m) case final x? when x.$3 < r1 || x.$1 > r2 || x.$4 < c1 || x.$2 > c2) m,
          ]);
        case 'hide_rows':
          setRowsHidden(sheet, r1, math.min(r2, 1048574), true);
        case 'show_rows':
          setRowsHidden(sheet, math.max(0, r1 - 1), r2 + 1, false);
        case 'hide_cols':
          if (c1 == 0 && c2 >= layout.cols - 1) throw const FormatException('لا يمكن إخفاء كل الأعمدة');
          setColsHidden(sheet, c1, c2, true);
        case 'show_cols':
          setColsHidden(sheet, math.max(0, c1 - 1), c2 + 1, false);
        case 'fit_cols':
          autoFitCols(sheet, c1, c2, (r, c) {
            final x = sheet.cell(r, c)!;
            return x.kind == XKind.num ? formatValue(x.text, look(x.style).numFmt) : x.text;
          });
        case 'fit_rows':
          setRowHeight(sheet, r1, math.min(r2, math.max(sheet.maxRow, r1)), null);
      }
      return true;
    });
  }

  // ---------------- الأوراق ----------------

  void sheetOp(String op, int i) {
    switch (op) {
      case 'add':
        _book(() => addSheet(pkg, freeSheetName(pkg, 'الورقة ${pkg.sheets.length + 1}'), after: i, rtl: sheetRtl(sheet)));
      case 'copy':
        _book(() => duplicateSheet(pkg, i));
      case 'delete':
        _book(() {
          deleteSheet(pkg, i);
          return math.min(i, pkg.sheets.length - 1);
        });
      case 'right' || 'left':
        // الأوراق مرتبة من اليمين: «يمين» = قبل
        _book(() {
          final to = op == 'right' ? i - 1 : i + 1;
          moveSheet(pkg, i, to);
          return to.clamp(0, pkg.sheets.length - 1);
        });
      case 'hide':
        _book(() {
          setSheetHidden(pkg, i, true);
          return [for (var k = 0; k < pkg.sheets.length; k++) if (!sheetHidden(pkg, k)) k].reduce((a, b) => (a - i).abs() <= (b - i).abs() ? a : b);
        });
    }
  }

  // ---------------- الرسوم والصور ----------------

  void insertChart(ChartKind kind) {
    // التحديد: أول عمود للتسميات وبقية الأعمدة الرقمية قيم. خلية واحدة: الجدول كله.
    int h, last, cat;
    List<int> vals;
    if (_many) {
      h = r1;
      last = math.min(r2, sheet.maxRow);
      cat = c1;
      final cols = [for (var c = c1; c <= math.min(c2, sheet.maxCol); c++) c];
      vals = [for (final c in cols) if ([for (var r = h + 1; r <= last; r++) sheet.cell(r, c)?.number].whereType<num>().isNotEmpty) c];
      if (vals.length > 1 && vals.first == cat) vals = vals.sublist(1);
    } else {
      h = headerRow(sheet);
      last = dataRows(sheet).lastOrNull ?? h;
      final nums = numericColumns(sheet);
      cat = [for (var c = 0; c <= sheet.maxCol; c++) c].firstWhere((c) => !nums.contains(c), orElse: () => 0);
      vals = [for (final c in nums) if (c != cat) c].take(6).toList();
    }
    if (vals.isEmpty || last <= h) return _snack('حدّد جدولاً فيه أسماء وأرقام مع عناوينه');
    _changed = true;
    final before = _bookState();
    try {
      final b = addChart(before.book!, sheetIndex, kind, cat, vals, rows: (h, last), at: (math.max(0, r1), (_many ? c2 : sheet.maxCol) + 2));
      final sel = (ar, ac, br, bc);
      setState(() {
        _push(before);
        _load(b, sheetIndex);
        _setSel(sel);
        _object = _objects.lastOrNull;
      });
      final o = _object;
      if (o != null) _show(o.r1 + 2, math.min(o.c1 + 1, layout.cols - 1));
      _snack('أُضيف الرسم. المسه لتحريكه أو تغيير حجمه أو حذفه');
    } catch (e) {
      _snack(friendlyError(e));
    }
  }

  Future<void> insertImage() async {
    final f = await pickStoredFiles(context, kinds: {FileKind.image}, multiple: false, title: 'اختر الصورة');
    if (f.isEmpty || !mounted) return;
    try {
      var b = await File(f.first.path).readAsBytes();
      final ok = b.length > 4 && ((b[0] == 0x89 && b[1] == 0x50) || (b[0] == 0xFF && b[1] == 0xD8));
      if (!ok) b = await compute(convertImage, (bytes: b, to: ImgFormat.png, quality: 92));
      final im = await decodeImageFromList(b);
      final k = math.min(1.0, 320 / math.max(im.width, im.height));
      final w = im.width * k, h = im.height * k;
      im.dispose();
      if (!mounted) return;
      if (_book(() {
        addSheetImage(sheet, b, r1, c1, w * 0.75, h * 0.75);
        return _keep();
      })) {
        setState(() => _object = _objects.lastOrNull);
      }
    } catch (e) {
      if (mounted) _snack('تعذّر إدراج الصورة: ${friendlyError(e)}');
    }
  }

  void deleteObject() {
    final i = _object == null ? -1 : _objects.indexOf(_object!);
    if (i < 0) return;
    _book(() {
      removeSheetObject(sheet, sheetObjects(sheet)[i]);
      return _keep();
    });
  }

  /// يغيّر حجم الرسم المحدد أو ينقله إلى الخلية النشطة.
  void changeObject({double scale = 1, bool toCell = false}) {
    final o = _object, i = o == null ? -1 : _objects.indexOf(o);
    if (i < 0) return;
    final rect = grid.render.objectRect(o!), k = zoom * 4 / 3;
    if (_book(() {
      final q = sheetObjects(sheet)[i];
      toCell ? placeSheetObject(q, ar, ac, 0, 0, rect.width / k, rect.height / k) : placeSheetObject(q, o.r1, o.c1, o.dx1, o.dy1, rect.width / k * scale, rect.height / k * scale);
      return _keep();
    })) {
      setState(() => _object = i < _objects.length ? _objects[i] : null);
    }
  }

  void _put(DateTime t, {bool time = false}) => setCell(ar, ac, time ? '${t.hour}:${'${t.minute}'.padLeft(2, '0')}' : '${t.year}/${t.month}/${t.day}');

  // ---------------- الملف ----------------

  Future<void> printSheet() async {
    _commit();
    try {
      await printBytes(context, _bytes(), FileKind.excel, name, sheet: sheetIndex, cells: _many ? selRef : null);
    } catch (e) {
      if (mounted) _snack('تعذّرت الطباعة: ${friendlyError(e)}');
    }
  }

  /// أول حفظ ملف جديد «(معدّل)» والأصل يبقى كما هو، وما بعده يحدّث الملف نفسه.
  Future<void> save() async {
    try {
      _commit();
      pkg.invalidateCalc();
      final b = _bytes();
      final store = await FileStore.instance();
      if (!mounted) return;
      final had = _saved == null ? null : store.files.where((f) => f.id == _saved!.id).firstOrNull;
      if (had != null) {
        _saved = await store.overwrite(had, b);
        if (mounted) _snack('حُفظ في «${prettyName(had.name)}»');
      } else {
        final out = await deliverOutputs(context, [('${baseName(name)}${widget.name == name ? ' (معدّل)' : ''}.xlsx', b)], op: 'تحرير جدول إكسل');
        _saved = out.firstOrNull;
      }
      // إعادة البناء ضرورية: وإلا يبقى سؤال «تغييرات غير محفوظة» عند الخروج بعد الحفظ
      if (mounted) setState(() => _changed = false);
    } catch (e) {
      if (mounted) _snack('تعذّر الحفظ: ${friendlyError(e)}');
    }
  }

  /// محتوى الملف بالصيغة [ext].
  Future<List<(String, Uint8List)>> exportAs(String ext, String title) async {
    pkg.invalidateCalc();
    final b = _bytes();
    Uint8List text(String s, {bool bom = true}) => Uint8List.fromList([if (bom) ...[0xEF, 0xBB, 0xBF], ...utf8.encode(s)]);
    List<List<String>> rows(XSheet s) => [
          for (var r = 0; r <= s.maxRow; r++)
            [
              for (var c = 0; c <= s.maxCol; c++)
                if (s.cell(r, c) case final x?) x.kind == XKind.num ? formatValue(x.text, st.look(x.style ?? 0).numFmt) : x.text else '',
            ],
        ];
    switch (ext) {
      case 'xltx':
        final p = XlsxPkg(b);
        for (final e in p.xml('[Content_Types].xml')!.rootElement.childElements) {
          if (e.getAttribute('PartName') == '/xl/workbook.xml') e.setAttribute('ContentType', 'application/vnd.openxmlformats-officedocument.spreadsheetml.template.main+xml');
        }
        return [('$title.xltx', p.save())];
      case 'pdf':
        return [('$title.pdf', await excelToPdf(b))];
      case 'csv':
        return [('$title.csv', encodeCsv(rows(sheet)))];
      case 'txt':
        return [('$title.txt', text([for (final r in rows(sheet)) r.map((x) => x.replaceAll(RegExp('[\t\n]'), ' ')).join('\t')].join('\r\n')))];
      case 'html':
        return [('$title.html', text(sheetToHtml(sheet, st, title), bom: false))];
      case 'docx':
        return [('$title.docx', tablesToDocx(title, await compute(spreadsheetTables, b)))];
      default:
        return [('$title.xlsx', b)];
    }
  }

  Future<void> shareFile() async {
    await save();
    final f = _saved;
    if (f != null && mounted) await shareStoredFile(context, f);
  }

  /// يستبدل المحرر بملف آخر (جديد أو من الجهاز) بعد السؤال عن غير المحفوظ.
  Future<void> openOther({required bool blank}) async {
    if (!await _mayLeave()) return;
    if (!mounted) return;
    StoredFile? f;
    if (!blank) {
      final l = await pickStoredFiles(context, kinds: {FileKind.excel, FileKind.csv}, multiple: false, title: 'اختر ملف إكسل');
      if (l.isEmpty || !mounted) return;
      f = l.first;
    }
    try {
      final b = f == null ? newWorkbook() : ensureXlsx(await File(f.path).readAsBytes());
      if (!mounted) return;
      await Navigator.pushReplacement(context, MaterialPageRoute<void>(builder: (_) => ExcelEditorScreen(bytes: b, name: f?.name ?? 'جدول جديد.xlsx')));
    } catch (e) {
      if (mounted) _snack('تعذّر فتح الملف: ${friendlyError(e)}');
    }
  }

  Future<bool> _mayLeave() async {
    if (!_changed && !_pending) return true;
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

  // ---------------- الواجهة ----------------

  @override
  Widget build(BuildContext context) {
    if (_err != null) return Scaffold(appBar: AppBar(title: const Text('محرر إكسل')), body: Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_err!, textAlign: TextAlign.center))));
    final l = look(sheet.cell(ar, ac)?.style);
    final narrow = MediaQuery.sizeOf(context).width < 480;
    return PopScope(
      canPop: !_changed && !_pending,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _mayLeave() && context.mounted) {
          _changed = false;
          Navigator.pop(context);
        }
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyS, control: true): save,
          const SingleActivator(LogicalKeyboardKey.f12): saveAsDialog,
          const SingleActivator(LogicalKeyboardKey.keyP, control: true): printSheet,
          const SingleActivator(LogicalKeyboardKey.keyN, control: true): () => openOther(blank: true),
          const SingleActivator(LogicalKeyboardKey.keyO, control: true): () => openOther(blank: false),
          const SingleActivator(LogicalKeyboardKey.keyG, control: true): goToDialog,
          const SingleActivator(LogicalKeyboardKey.keyF, control: true): () => setState(() => _search = !_search),
          const SingleActivator(LogicalKeyboardKey.keyH, control: true): () => setState(() => _search = !_search),
          const SingleActivator(LogicalKeyboardKey.keyB, control: true): () => restyleSel(bold: !l.bold),
          const SingleActivator(LogicalKeyboardKey.keyI, control: true): () => restyleSel(italic: !l.italic),
          const SingleActivator(LogicalKeyboardKey.keyU, control: true): () => restyleSel(underline: !l.underline),
        },
        child: Scaffold(
          appBar: AppBar(
            title: Text(prettyName(name), maxLines: 1, overflow: TextOverflow.ellipsis),
            actions: [
              IconButton(key: const Key('xed_undo'), tooltip: 'تراجع (Ctrl+Z)', onPressed: _undo.isEmpty ? null : undo, icon: const Icon(Icons.undo_rounded)),
              if (!narrow) IconButton(key: const Key('xed_redo'), tooltip: 'إعادة (Ctrl+Y)', onPressed: _redo.isEmpty ? null : redo, icon: const Icon(Icons.redo_rounded)),
              IconButton(key: const Key('xed_search'), tooltip: 'بحث واستبدال (Ctrl+F)', onPressed: () => setState(() => _search = !_search), icon: const Icon(Icons.search_rounded)),
              if (!narrow) IconButton(key: const Key('xed_print'), tooltip: 'طباعة الورقة أو النطاق المحدد (Ctrl+P)', onPressed: printSheet, icon: const Icon(Icons.print_rounded)),
              IconButton(key: const Key('xed_save'), tooltip: 'حفظ (Ctrl+S)', onPressed: save, icon: const Icon(Icons.save_rounded)),
              if (narrow) EditorMore([(Icons.redo_rounded, 'إعادة', _redo.isEmpty ? null : redo), (Icons.print_rounded, 'طباعة', printSheet), (Icons.save_as_rounded, 'حفظ باسم', saveAsDialog), (Icons.share_rounded, 'مشاركة', shareFile)]),
            ],
            bottom: TabBar(controller: _tab, isScrollable: true, tabAlignment: TabAlignment.start, tabs: [for (final t in _tabs) Tab(text: t, height: 38)]),
          ),
          body: Column(children: [
            SizedBox(
              height: RibbonBar.heightOf(context),
              child: TabBarView(controller: _tab, physics: const NeverScrollableScrollPhysics(), children: [_fileBar(), _homeBar(l), _insertBar(), _pageBar(), _formulaTab(), _dataBar(), _reviewBar(), _viewBar()]),
            ),
            const Divider(height: 1),
            if (_search) _searchBar(),
            if (_showBar) _formulaBar(),
            Expanded(child: _gridView()),
            if (_object != null) _objectBar(),
            _statusBar(),
          ]),
        ),
      ),
    );
  }

  Widget _gridView() => LayoutBuilder(builder: (context, box) {
        if (box.maxWidth > _view.width + 1 || box.maxHeight > _view.height + 1 || layout.width * zoom + gridHeadW < box.maxWidth || layout.height * zoom + gridHeadH < box.maxHeight) {
          // الشاشة اتسعت (تدوير أو تكبير النافذة)
          _view = box.biggest;
          _layout = null;
        }
        _view = box.biggest;
        return SheetGrid(
          key: _gridKey,
          vertical: _vScroll,
          horizontal: _hScroll,
          focusNode: _gridFocus,
          onKey: _onKey,
          onZoom: (f) => _setZoom(zoom * f),
          model: GridModel(
            sheet: sheet,
            layout: layout,
            look: look,
            sel: (r1, c1, r2, c2),
            active: (ar, ac),
            zoom: zoom,
            rtl: sheetRtl(sheet),
            frozen: frozen(sheet),
            grid: gridShown(sheet),
            heads: _showHeads,
            formulas: _showFormulas,
            cond: _cond,
            dups: _dups,
            hits: _search ? _hits.toSet() : const {},
            hit: _search && _hit >= 0 && _hit < _hits.length ? _hits[_hit] : null,
            comments: _comments,
            links: _links,
            objects: _objects,
            images: _images,
            object: _object,
            typing: _formulaFocus.hasFocus && _pending ? _formula.text : null,
            clip: _clipSheet == sheetIndex ? _clipFrom : null,
            handles: !_desktop,
          ),
          onTap: _tapGrid,
          onDoubleTap: (h) {
            if (h.zone == GridZone.cell) _formulaFocus.requestFocus();
            if (h.zone == GridZone.colEdge) {
              select(0, h.c);
              rowsOp('fit_cols');
            }
            if (h.zone == GridZone.rowEdge) {
              select(h.r, 0);
              rowsOp('fit_rows');
            }
          },
          onExtend: (r, c, start) {
            if (start) {
              // السحب من الطرف الأول: الطرف الآخر يبقى مكانه
              final (a, b) = (r2, c2);
              setState(() {
                ar = r;
                ac = c;
                br = a;
                bc = b;
                _syncFormula();
              });
            } else if (r != br || c != bc) {
              setState(() {
                br = r;
                bc = c;
              });
            }
          },
          onMenu: _gridMenu,
          onResize: _resize,
        );
      });

  _Snap? _resizing;
  void _resize(GridZone z, int i, double px, bool done) {
    if (_resizing == null) {
      if (_blocked()) return;
      _resizing = _state();
    }
    setState(() {
      // إذا كان ضمن أعمدة أو صفوف محددة كاملة تتغير كلها
      if (z == GridZone.colEdge) {
        final many = i >= c1 && i <= c2 && r1 == 0 && r2 >= layout.lastRow;
        setColWidth(sheet, many ? c1 : i, many ? c2 : i, pxToChars(px));
      } else {
        final many = i >= r1 && i <= r2 && c1 == 0 && c2 >= layout.lastCol;
        setRowHeight(sheet, many ? r1 : i, many ? r2 : i, px * 0.75);
      }
      _layout = null;
      if (done) {
        _push(_resizing!);
        _resizing = null;
      }
    });
  }

  void _tapGrid(GridHit h, bool shift) {
    switch (h.zone) {
      case GridZone.corner:
        selectAll();
        _gridFocus.requestFocus();
      case GridZone.colHead || GridZone.colEdge:
        _commit();
        setState(() {
          final data = dataRows(sheet);
          if (!shift) ac = h.c;
          ar = data.isEmpty ? 0 : headerRow(sheet);
          br = math.max(ar, layout.lastRow);
          bc = h.c;
          _syncFormula();
        });
        if (_painter != null) _paintFormat();
        _gridFocus.requestFocus();
      case GridZone.rowHead || GridZone.rowEdge:
        _commit();
        setState(() {
          if (!shift) ar = h.r;
          br = h.r;
          ac = 0;
          bc = math.max(0, layout.lastCol);
          _syncFormula();
        });
        if (_painter != null) _paintFormat();
        _gridFocus.requestFocus();
      case GridZone.object:
        _commit();
        setState(() => _object = h.object);
        _gridFocus.requestFocus();
      case GridZone.cell || GridZone.startHandle || GridZone.endHandle:
        // لمسة واحدة تحدد فوراً، ولمس الخلية المحددة يفتح تعديلها
        final m = layout.mergeOf(h.r, h.c), r = m?.$1 ?? h.r, c = m?.$2 ?? h.c;
        final same = r == ar && c == ac && (m != null || !_many) && !_extend && !shift && _object == null;
        if (same && !_desktop) {
          _formulaFocus.requestFocus();
        } else {
          select(r, c, extend: shift);
          if (!_formulaFocus.hasFocus || !_formula.text.startsWith('=')) _gridFocus.requestFocus();
        }
    }
  }

  Future<void> _gridMenu(GridHit h, Offset at) async {
    if (h.zone == GridZone.object) {
      setState(() => _object = h.object);
      return;
    }
    if (h.zone == GridZone.corner) return selectAll();
    final inside = switch (h.zone) {
      GridZone.colHead || GridZone.colEdge => h.c >= c1 && h.c <= c2 && r2 >= layout.lastRow && r1 <= headerRow(sheet),
      GridZone.rowHead || GridZone.rowEdge => h.r >= r1 && h.r <= r2 && c1 == 0 && c2 >= layout.lastCol,
      _ => h.r >= r1 && h.r <= r2 && h.c >= c1 && h.c <= c2,
    };
    if (!inside) _tapGrid(h, false);
    final col = h.zone == GridZone.colHead || h.zone == GridZone.colEdge, row = h.zone == GridZone.rowHead || h.zone == GridZone.rowEdge;
    final o = Overlay.of(context).context.findRenderObject()! as RenderBox;
    final pick = await showMenu<VoidCallback>(
      context: context,
      position: RelativeRect.fromRect(at & const Size(1, 1), Offset.zero & o.size),
      items: [
        for (final (icon, label, f) in <(IconData, String, VoidCallback)>[
          (Icons.content_copy_rounded, 'نسخ', copySel),
          (Icons.content_cut_rounded, 'قص', () => copySel(cut: true)),
          (Icons.content_paste_rounded, 'لصق', paste),
          (Icons.content_paste_go_rounded, 'لصق القيم فقط', () => paste(what: 'values')),
          if (col) ...[
            (Icons.keyboard_double_arrow_right_rounded, 'إدراج عمود', () => rowsOp('col_before')),
            (Icons.view_column_outlined, 'حذف الأعمدة', () => rowsOp('del_cols')),
            (Icons.straighten_rounded, 'عرض العمود…', () => sizeDialog(cols: true)),
            (Icons.fit_screen_rounded, 'عرض يناسب المحتوى', () => rowsOp('fit_cols')),
            (Icons.visibility_off_rounded, 'إخفاء', () => rowsOp('hide_cols')),
            (Icons.visibility_rounded, 'إظهار المخفي', () => rowsOp('show_cols')),
          ] else if (row) ...[
            (Icons.vertical_align_top_rounded, 'إدراج صف', () => rowsOp('row_above')),
            (Icons.table_rows_outlined, 'حذف الصفوف', () => rowsOp('del_rows')),
            (Icons.height_rounded, 'ارتفاع الصف…', () => sizeDialog(cols: false)),
            (Icons.visibility_off_rounded, 'إخفاء', () => rowsOp('hide_rows')),
            (Icons.visibility_rounded, 'إظهار المخفي', () => rowsOp('show_rows')),
          ] else ...[
            (Icons.vertical_align_top_rounded, 'إدراج صف', () => rowsOp('row_above')),
            (Icons.keyboard_double_arrow_right_rounded, 'إدراج عمود', () => rowsOp('col_before')),
            (Icons.comment_outlined, _comments.contains((ar, ac)) ? 'تعديل التعليق' : 'تعليق', commentDialog),
            (Icons.link_rounded, 'رابط', linkDialog),
          ],
          (Icons.backspace_outlined, 'مسح المحتوى', clearSel),
          (Icons.format_shapes_rounded, 'تنسيق الخلايا…', cellFormatDialog),
        ])
          PopupMenuItem(value: f, height: 40, child: Row(children: [Icon(icon, size: 19), const SizedBox(width: 12), Text(label)])),
      ],
    );
    pick?.call();
  }

  Widget _searchBar() => EditorSearchBar(
        find: [
          Expanded(child: SearchBox(compact: true, fieldKey: const Key('xfind_field'), controller: _find, hint: 'ابحث في الورقة', onChanged: (_) => setState(() {}), onSubmitted: (_) => runFind())),
          const SizedBox(width: 6),
          Text(_hits.isEmpty ? '' : '${_hit + 1}/${_hits.length}', key: const Key('xfind_count')),
          IconButton(tooltip: 'السابق', onPressed: _hits.isEmpty ? null : () => nextHit(-1), icon: const Icon(Icons.keyboard_arrow_up_rounded)),
          IconButton(key: const Key('xfind_next'), tooltip: 'التالي', onPressed: _hits.isEmpty ? runFind : () => nextHit(1), icon: const Icon(Icons.keyboard_arrow_down_rounded)),
        ],
        replace: [
          Expanded(child: TextField(key: const Key('xrepl_field'), controller: _repl, decoration: const InputDecoration(isDense: true, hintText: 'استبدل بـ…'))),
          TextButton(key: const Key('xrepl_all'), onPressed: _find.text.isEmpty ? null : replaceAll, child: const Text('استبدال الكل')),
        ],
      );

  Widget _formulaBar() {
    final cs = Theme.of(context).colorScheme;
    final rule = validationAt(sheet, ar, ac);
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
      child: Row(children: [
        InkWell(
          key: const Key('xed_goto'),
          onTap: goToDialog,
          borderRadius: BorderRadius.circular(8),
          child: Container(
            constraints: const BoxConstraints(minWidth: 62, maxWidth: 104),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
            decoration: BoxDecoration(border: Border.all(color: cs.outlineVariant), borderRadius: BorderRadius.circular(8)),
            child: Text(selRef, key: const Key('xed_ref'), textDirection: TextDirection.ltr, textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ),
        IconButton(
          key: const Key('xed_extend'),
          tooltip: 'تحديد نطاق: المس خلية البداية ثم خلية النهاية',
          style: IconButton.styleFrom(backgroundColor: _extend ? cs.primaryContainer : null),
          onPressed: () => setState(() => _extend = !_extend),
          icon: const Icon(Icons.select_all_rounded),
        ),
        IconButton(key: const Key('xed_fx'), tooltip: 'إدراج دالة', onPressed: () => functionDialog(), icon: const Icon(Icons.functions_rounded)),
        Expanded(
          child: TextField(
            key: const Key('xed_formula'),
            controller: _formula,
            focusNode: _formulaFocus,
            decoration: const InputDecoration(isDense: true, hintText: 'قيمة أو =معادلة', hintMaxLines: 1),
            onChanged: (_) => setState(() {}),
            onSubmitted: (v) {
              final before = _source(ar, ac);
              setCell(ar, ac, v);
              // معادلة خاطئة: تبقى الكتابة لتصحيحها
              if (_formula.text != before && _pending) {
                _formulaFocus.requestFocus();
                return;
              }
              setState(() {
                ar = br = (r1 + 1).clamp(0, 1048575);
                bc = ac;
                _syncFormula();
              });
              _show(ar, ac);
              // إدخال متتابع نزولاً: على الهاتف تبقى لوحة المفاتيح مفتوحة، وعلى اللابتوب ترجع الأسهم للجدول
              (_desktop ? _gridFocus : _formulaFocus).requestFocus();
            },
          ),
        ),
        if (rule?.kind == ValidKind.list)
          PopupMenuButton<String>(
            key: const Key('xed_list'),
            tooltip: 'اختر من القائمة',
            icon: const Icon(Icons.arrow_drop_down_circle_outlined),
            onSelected: (v) => setCell(ar, ac, v),
            itemBuilder: (_) => [for (final v in validationItems(sheet, rule!).take(200)) PopupMenuItem(value: v, height: 40, child: Text(v))],
          ),
        IconButton(key: const Key('xed_enter'), tooltip: 'إدخال', onPressed: () => setCell(ar, ac, _formula.text), icon: const Icon(Icons.check_rounded)),
      ]),
    );
  }

  Widget _objectBar() => Material(
        color: Theme.of(context).colorScheme.surfaceContainerHigh,
        child: SizedBox(
          height: 48,
          child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 8), children: [
            RibbonAction(key: const Key('xobj_del'), Icons.delete_outline_rounded, 'حذف', deleteObject),
            RibbonAction(key: const Key('xobj_big'), Icons.zoom_in_rounded, 'تكبير', () => changeObject(scale: 1.2)),
            RibbonAction(key: const Key('xobj_small'), Icons.zoom_out_rounded, 'تصغير', () => changeObject(scale: 1 / 1.2)),
            RibbonAction(key: const Key('xobj_move'), Icons.open_with_rounded, 'نقل إلى ${a1(ar, ac)}', () => changeObject(toCell: true)),
            RibbonAction(key: const Key('xobj_close'), Icons.close_rounded, 'تم', () => setState(() => _object = null)),
          ]),
        ),
      );

  /// شريط الحالة: أوراق الملف، وحساب التحديد، والتكبير.
  Widget _statusBar() {
    final cs = Theme.of(context).colorScheme;
    final wide = MediaQuery.sizeOf(context).width >= 760;
    final sums = _selectionStats();
    final tabs = SizedBox(
      height: 42,
      child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 6), children: [
        IconButton(key: const Key('xsheet_add'), tooltip: 'ورقة جديدة', visualDensity: VisualDensity.compact, onPressed: () => sheetOp('add', sheetIndex), icon: const Icon(Icons.add_rounded)),
        for (var i = 0; i < pkg.sheets.length; i++)
          if (!sheetHidden(pkg, i))
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 4),
              child: GestureDetector(
                onLongPress: () => sheetMenu(i),
                onSecondaryTap: () => sheetMenu(i),
                child: ChoiceChip(
                  key: Key('xsheet_$i'),
                  visualDensity: VisualDensity.compact,
                  avatar: tabColor(i == sheetIndex ? sheet : _peek(i)) == null ? null : CircleAvatar(backgroundColor: hexColor(tabColor(i == sheetIndex ? sheet : _peek(i))!)),
                  label: Text(pkg.sheets[i].name),
                  selected: i == sheetIndex,
                  onSelected: (_) => i == sheetIndex ? sheetMenu(i) : openSheet(i),
                ),
              ),
            ),
      ]),
    );
    final info = Row(mainAxisSize: MainAxisSize.min, children: [
      Flexible(child: Text(sums, key: const Key('xed_status'), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant))),
      const SizedBox(width: 6),
      IconButton(key: const Key('xzoom_out'), tooltip: 'تصغير', visualDensity: VisualDensity.compact, onPressed: () => _setZoom(zoom / 1.15), icon: const Icon(Icons.remove_rounded, size: 18)),
      InkWell(key: const Key('xzoom_100'), onTap: () => _setZoom(1), child: Padding(padding: const EdgeInsets.all(4), child: Text('${(zoom * 100).round()}%', style: const TextStyle(fontSize: 12)))),
      IconButton(key: const Key('xzoom_in'), tooltip: 'تكبير', visualDensity: VisualDensity.compact, onPressed: () => _setZoom(zoom * 1.15), icon: const Icon(Icons.add_rounded, size: 18)),
    ]);
    return SafeArea(
      top: false,
      child: DecoratedBox(
        decoration: BoxDecoration(color: cs.surfaceContainer, border: Border(top: BorderSide(color: cs.outlineVariant, width: 0.8))),
        child: wide
            ? Row(children: [Expanded(child: tabs), ConstrainedBox(constraints: const BoxConstraints(maxWidth: 520), child: info), const SizedBox(width: 8)])
            : Column(mainAxisSize: MainAxisSize.min, children: [tabs, SizedBox(height: 34, child: Padding(padding: const EdgeInsets.symmetric(horizontal: 10), child: Row(children: [Expanded(child: info)])))]),
      ),
    );
  }

  final _peeked = <String, XSheet>{};

  /// ورقة أخرى للقراءة فقط (لون تبويبها) بلا قراءتها مرة بعد مرة.
  XSheet _peek(int i) => _peeked[pkg.sheets[i].path] ??= XSheet(pkg, i, pkg.xml(pkg.sheets[i].path)!, {});

  String _selectionStats() {
    var n = 0, filled = 0;
    num sum = 0;
    num? lo, hi;
    if (_many) {
      final last = math.min(r2, sheet.maxRow);
      for (var r = r1; r <= last; r++) {
        final cells = sheet.rows[r]?.cells;
        if (cells == null || rowHidden(sheet, r)) continue;
        for (final e in cells.entries) {
          if (e.key < c1 || e.key > c2 || e.value.isBlank) continue;
          filled++;
          final v = e.value.number;
          if (v == null) continue;
          n++;
          sum += v;
          lo = lo == null || v < lo ? v : lo;
          hi = hi == null || v > hi ? v : hi;
        }
      }
    }
    if (filled == 0) return sheetProtected(sheet) ? 'ورقة محمية' : '';
    String f(num v) => formatNumber(v, v == v.roundToDouble() ? '#,##0' : '#,##0.##') ?? '$v';
    return showNumber([if (n > 0) 'المجموع ${f(sum)}', if (n > 0) 'المعدل ${f(sum / n)}', 'العدد $filled', if (n > 1) 'الأصغر ${f(lo!)}', if (n > 1) 'الأكبر ${f(hi!)}'].join('  •  '));
  }
}

/// شكل الخلية مكشوف للاختبار.
CellLook lookOf(Uint8List xlsx, int sheet, String a1Ref) {
  final pkg = XlsxPkg(xlsx);
  final s = pkg.sheet(sheet);
  final p = parseA1(a1Ref)!;
  return XStyles(pkg).look(s.cell(p.$1, p.$2)?.style ?? 0);
}
