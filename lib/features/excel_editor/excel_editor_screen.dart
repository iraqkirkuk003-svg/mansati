import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:xml/xml.dart' show XmlElement;

import '../../core/archive/archive_text.dart' show showNumber;
import '../../core/batch/batch_edit.dart' show replaceNormalized;
import '../../core/errors.dart';
import '../../core/excel/excel_build.dart' show XBuildSheet, buildStyledXlsx;
import '../../core/excel/excel_ops.dart';
import '../../core/excel/formula_refs.dart';
import '../../core/excel/xlsx_edit.dart';
import '../../core/excel/xlsx_pkg.dart';
import '../../core/excel/xlsx_styles.dart';
import '../../core/file_kind.dart';
import '../../core/file_store.dart';
import '../common/output.dart';
import '../common/pick.dart';
import '../common/ribbon.dart';
import '../print/print_options_screen.dart' show printBytes;
import '../word_editor/rich_para_controller.dart' show docFontFallback, hexColor;
import '../word_editor/word_editor_screen.dart' show editorFonts, editorSizes, paletteHex;

/// فتح محرر إكسل لملف، أو جدول فارغ.
Future<void> openExcelEditor(BuildContext context, {StoredFile? file}) async {
  final Uint8List bytes;
  final String name;
  if (file == null) {
    bytes = buildStyledXlsx([
      XBuildSheet('الورقة 1', [for (var r = 0; r < 20; r++) List.filled(8, '')], header: false),
    ]);
    name = 'جدول جديد.xlsx';
  } else {
    bytes = ensureXlsx(await File(file.path).readAsBytes());
    name = file.name;
  }
  if (!context.mounted) return;
  await Navigator.push(context, MaterialPageRoute(builder: (_) => ExcelEditorScreen(bytes: bytes, name: name)));
}

/// خطوة تراجع: خلايا محددة بقيمها السابقة، أو الورقة كاملة.
class _Snap {
  _Snap(this.sheet, this.sel, {this.cells, this.rows, this.extras});
  final int sheet;
  final (int, int, int, int) sel;
  final Map<(int, int), XCell?>? cells;
  final Map<int, XRow>? rows;
  final List<XmlElement>? extras;
  late final int size = cells?.length ?? rows!.values.fold(0, (a, r) => a + r.cells.length + 1);
}

/// قياسات الجدول محسوبة مرة واحدة بعد كل تعديل، فالتمرير والتحديد لا يعيدان حسابها.
class _Layout {
  _Layout(XSheet s, CellLook Function(int?) look, double minWidth) {
    final maxCol = s.maxCol, maxRow = s.maxRow;
    lastRow = maxRow;
    lastCol = maxCol;
    final widths = columnWidths(s);
    // أعمدة فارغة بعد الجدول حتى تمتلئ الشاشة العريضة
    for (var c = 0, w = 0.0; c < 16384 && (c < math.max(8, maxCol + 4) || w < minWidth); c++) {
      colW.add(((widths[c] ?? 10) * 7.5 + 10).clamp(30.0, 600.0));
      w += colW[c];
    }
    cols = colW.length;
    var x = 0.0;
    for (final w in colW) {
      colX.add(x);
      x += w;
    }
    width = x;
    final total = math.max(40, maxRow + 21).clamp(40, 1048576);
    var y = 0.0;
    for (var r = 0; r < total; r++) {
      if (rowHidden(s, r)) {
        filtered = true;
        continue;
      }
      rows.add(r);
      rowY.add(y);
      final h = _height(s, r, look);
      rowH.add(h);
      y += h;
    }
    for (final ref in s.merges) {
      final m = parseRange(ref);
      if (m == null) continue;
      for (var r = m.$1; r <= math.min(m.$3, total); r++) {
        (merges[r] ??= []).add(m);
      }
    }
  }

  double _height(XSheet s, int r, CellLook Function(int?) look) {
    const base = 30.0;
    final row = s.rows[r];
    if (row == null) return base;
    for (final a in row.attrs) {
      if (a.name.local == 'ht') return ((double.tryParse(a.value) ?? 0) * 1.4).clamp(base, 420);
    }
    var h = base;
    for (final e in row.cells.entries) {
      final x = e.value;
      if (x.style == null || x.text.isEmpty) continue;
      final l = look(x.style);
      final line = (l.size ?? 11) * 1.15 * 1.5;
      final n = l.wrap && e.key < cols ? (x.text.length * (l.size ?? 11) * 0.62 / colW[e.key]).ceil().clamp(1, 8) : 1;
      h = math.max(h, line * n + 8);
    }
    return h;
  }

  late final int cols, lastRow, lastCol;
  final colW = <double>[], colX = <double>[];
  late final double width;
  final rows = <int>[], rowY = <double>[], rowH = <double>[];
  final merges = <int, List<(int, int, int, int)>>{};
  bool filtered = false;

  /// رقم العمود عند المسافة [x] من بداية الجدول.
  int colAt(double x) => _at(colX, x);
  int rowAt(double y) => rows[_at(rowY, y)];

  static int _at(List<num> a, num v) {
    var lo = 0, hi = a.length - 1;
    while (lo < hi) {
      final m = (lo + hi + 1) >> 1;
      if (a[m] <= v) {
        lo = m;
      } else {
        hi = m - 1;
      }
    }
    return lo;
  }
}

class ExcelEditorScreen extends StatefulWidget {
  const ExcelEditorScreen({super.key, required this.bytes, required this.name});
  final Uint8List bytes;
  final String name;

  @override
  State<ExcelEditorScreen> createState() => ExcelEditorScreenState();
}

class ExcelEditorScreenState extends State<ExcelEditorScreen> {
  late XlsxPkg pkg;
  late XStyles st;
  late XSheet sheet;
  int sheetIndex = 0;
  String? _err;
  bool _changed = false;

  // التحديد: من (r1,c1) إلى (r2,c2)
  int ar = 0, ac = 0, br = 0, bc = 0;
  bool _extend = false;
  final _formula = TextEditingController();
  final _formulaFocus = FocusNode();
  final _undo = <_Snap>[];
  final _redo = <_Snap>[];
  final _looks = <int, CellLook>{};
  Set<(int, int)> _dups = {};
  bool _search = false;
  final _find = TextEditingController();
  final _repl = TextEditingController();
  List<(int, int)> _hits = const [];
  int _hit = -1;

  static const headH = 28.0, headW = 46.0;
  _Layout? _layout;
  _Layout get layout => _layout ??= _Layout(sheet, look, _hView - headW);
  final _gridFocus = FocusNode(debugLabel: 'جدول إكسل');
  final _vScroll = ScrollController();

  // الأعمدة الظاهرة فقط تُبنى (الجداول العريضة تبقى سلسة)
  final _hScroll = ScrollController();
  final _hOff = ValueNotifier<double>(0);
  double _hView = 1600;

  int get r1 => ar < br ? ar : br;
  int get r2 => ar < br ? br : ar;
  int get c1 => ac < bc ? ac : bc;
  int get c2 => ac < bc ? bc : ac;
  String get selRef => rangeRef(r1, c1, r2, c2);

  @override
  void initState() {
    super.initState();
    try {
      _load(widget.bytes, 0);
    } catch (e) {
      _err = friendlyError(e);
    }
  }

  void _load(Uint8List b, int i) {
    pkg = XlsxPkg(b);
    st = XStyles(pkg);
    sheetIndex = i.clamp(0, pkg.sheets.length - 1);
    sheet = pkg.sheet(sheetIndex);
    _looks.clear();
    _layout = null;
    _dups = duplicateCells(sheet);
    _syncFormula();
  }

  @override
  void dispose() {
    _hScroll.dispose();
    _vScroll.dispose();
    _hOff.dispose();
    _gridFocus.dispose();
    _formula.dispose();
    _formulaFocus.dispose();
    _find.dispose();
    _repl.dispose();
    super.dispose();
  }

  Uint8List _bytes() {
    sheet.write();
    return pkg.save();
  }

  /// حالة الورقة كاملة (للعمليات على البنية)، أو الخلايا [cells] فقط (للكتابة والتنسيق: فوري حتى بالجداول الكبيرة).
  _Snap _state([Iterable<(int, int)>? cells]) => cells != null
      ? _Snap(sheetIndex, (ar, ac, br, bc), cells: {for (final k in cells) k: sheet.cell(k.$1, k.$2)?.copy()})
      : _Snap(sheetIndex, (ar, ac, br, bc),
          rows: {for (final e in sheet.rows.entries) e.key: e.value.copy()}, extras: [for (final n in sheet.doc.rootElement.childElements) if (n.localName != 'sheetData') n.copy()]);

  void snapshot([Iterable<(int, int)>? cells]) {
    _undo.add(_state(cells));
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

  void _apply(_Snap x) {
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
    ar = x.sel.$1;
    ac = x.sel.$2;
    br = x.sel.$3;
    bc = x.sel.$4;
    _after();
  }

  _Snap _reverse(_Snap x) {
    if (x.sheet != sheetIndex) _openSheet(x.sheet);
    return _state(x.cells?.keys);
  }

  void undo() {
    if (_undo.isEmpty) return;
    setState(() {
      final x = _undo.removeLast();
      _redo.add(_reverse(x));
      _apply(x);
    });
  }

  void redo() {
    if (_redo.isEmpty) return;
    setState(() {
      final x = _redo.removeLast();
      _undo.add(_reverse(x));
      _apply(x);
    });
  }

  void _openSheet(int i) {
    sheet.write();
    sheetIndex = i;
    sheet = pkg.sheet(i);
    ar = br = ac = bc = 0;
    _hits = const [];
    _hit = -1;
  }

  void _snack(String t) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(t)));

  /// عملية على الورقة: خطوة تراجع واحدة، وإذا تعذّرت ترجع الورقة كما كانت مع شرح السبب.
  T? _op<T>(T Function() f) {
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
    _dups = duplicateCells(sheet);
    _layout = null;
    _syncFormula();
  }

  void _syncFormula() {
    final c = sheet.cell(ar, ac);
    _formula.text = c == null ? '' : (c.formula != null ? '=${c.formula}' : c.text);
  }

  CellLook look(int? xf) => _looks[xf ?? 0] ??= st.look(xf ?? 0);

  /// ما كُتب في شريط المعادلات ولم يُدخل بعد يُدخل (مثل إكسل) عند الانتقال أو الحفظ.
  void _commit() {
    final c = sheet.cell(ar, ac);
    final was = c == null ? '' : (c.formula != null ? '=${c.formula}' : c.text);
    if (_formula.text != was) setCell(ar, ac, _formula.text);
  }

  /// كتابة في شريط المعادلات لم تُدخل بعد.
  bool get _pending {
    final c = sheet.cell(ar, ac);
    return _formula.text != (c == null ? '' : (c.formula != null ? '=${c.formula}' : c.text));
  }

  void select(int r, int c, {bool extend = false}) {
    // أثناء كتابة معادلة: لمس خلية يضيف مرجعها
    final f = _formula.text;
    if (_formulaFocus.hasFocus && f.startsWith('=') && RegExp(r'[=+\-*/(,;:<>&^]$').hasMatch(f.trimRight()) && (r != ar || c != ac)) {
      final t = '$f${a1(r, c)}';
      _formula.value = TextEditingValue(text: t, selection: TextSelection.collapsed(offset: t.length));
      return;
    }
    _commit();
    setState(() {
      if (extend || _extend) {
        br = r;
        bc = c;
      } else {
        ar = br = r;
        ac = bc = c;
      }
      _syncFormula();
    });
    _show(br, bc);
  }

  /// يمرّر الجدول حتى تظهر الخلية.
  void _show(int r, int c) {
    final l = layout;
    if (_vScroll.hasClients) {
      final i = _Layout._at(l.rows, r);
      final p = _vScroll.position, y = l.rowY[i], h = l.rowH[i];
      if (y < p.pixels) {
        p.jumpTo(y);
      } else if (y + h > p.pixels + p.viewportDimension) {
        p.jumpTo((y + h - p.viewportDimension).clamp(0, p.maxScrollExtent));
      }
    }
    if (_hScroll.hasClients && c < l.cols) {
      final p = _hScroll.position, x = headW + l.colX[c], w = l.colW[c];
      if (x - headW < p.pixels) {
        p.jumpTo((x - headW).clamp(0, p.maxScrollExtent));
      } else if (x + w > p.pixels + p.viewportDimension) {
        p.jumpTo((x + w - p.viewportDimension).clamp(0, p.maxScrollExtent));
      }
    }
  }

  bool get _desktop => const {TargetPlatform.windows, TargetPlatform.linux, TargetPlatform.macOS}.contains(Theme.of(context).platform);

  /// لوحة مفاتيح اللابتوب: الأسهم، Enter، Tab، Delete، والكتابة مباشرة فوق الخلية.
  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final hk = HardwareKeyboard.instance;
    final k = e.logicalKey;
    if (hk.isControlPressed && !hk.isAltPressed) {
      final f = {
        LogicalKeyboardKey.keyC: copySel,
        LogicalKeyboardKey.keyX: () => copySel(cut: true),
        LogicalKeyboardKey.keyV: paste,
        LogicalKeyboardKey.keyZ: undo,
        LogicalKeyboardKey.keyY: redo,
      }[k];
      if (f == null) return KeyEventResult.ignored;
      f();
      return KeyEventResult.handled;
    }
    if (hk.isAltPressed || hk.isMetaPressed) return KeyEventResult.ignored;
    void go(int dr, int dc) {
      final l = layout;
      final ext = hk.isShiftPressed;
      final r0 = ext ? br : ar, c0 = ext ? bc : ac;
      final i = _Layout._at(l.rows, r0);
      select(l.rows[(i + dr).clamp(0, l.rows.length - 1)], (c0 + dc).clamp(0, l.cols - 1), extend: ext);
    }

    if (k == LogicalKeyboardKey.arrowUp) {
      go(-1, 0);
    } else if (k == LogicalKeyboardKey.arrowDown || (k == LogicalKeyboardKey.enter && !hk.isShiftPressed)) {
      go(1, 0);
    } else if (k == LogicalKeyboardKey.arrowRight) {
      go(0, -1); // الجدول من اليمين لليسار
    } else if (k == LogicalKeyboardKey.arrowLeft || k == LogicalKeyboardKey.tab) {
      go(0, 1);
    } else if (k == LogicalKeyboardKey.delete || k == LogicalKeyboardKey.backspace) {
      clearSel();
    } else if (k == LogicalKeyboardKey.f2) {
      _formulaFocus.requestFocus();
    } else if ((e.character ?? '').isNotEmpty && e.character!.codeUnitAt(0) >= 32) {
      _formula.value = TextEditingValue(text: e.character!, selection: TextSelection.collapsed(offset: e.character!.length));
      _formulaFocus.requestFocus();
      WidgetsBinding.instance.addPostFrameCallback((_) => _formula.selection = TextSelection.collapsed(offset: _formula.text.length));
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  /// خلية من نص مكتوب: معادلة (=…)، رقم، تاريخ (2026/12/30)، نسبة (15%)، أو نص. الأرقام الطويلة وما يبدأ بصفر تبقى نصاً.
  XCell _parse(String v, XCell? old) {
    final t = v.trim();
    if (old != null && old.formula == null && old.text == v) return old.copy();
    if (t.startsWith('=') && t.length > 1) return XCell(XKind.num, '', formula: t.substring(1), style: old?.style, array: old?.formula == t.substring(1) ? old?.array : null);
    if (t.isEmpty) return XCell(XKind.empty, '', style: old?.style);
    final w = t.replaceAllMapped(RegExp('[٠-٩]'), (m) => '${m[0]!.codeUnitAt(0) - 0x660}');
    final general = look(old?.style).numFmt == 'General';
    int styled(String fmt) => general ? st.restyle(old?.style ?? 0, numFmt: fmt) : old!.style!;
    final d = RegExp(r'^(\d{4})[/-](\d{1,2})[/-](\d{1,2})$').firstMatch(w);
    if (d != null) {
      final y = int.parse(d[1]!), m = int.parse(d[2]!), day = int.parse(d[3]!);
      final dt = DateTime.utc(y, m, day);
      if (y >= 1901 && dt.month == m && dt.day == day) return XCell.ofNum(dt.difference(DateTime.utc(1899, 12, 30)).inDays, style: styled('yyyy/mm/dd'));
    }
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
    snapshot([(r, c)]);
    setState(() {
      sheet.set(r, c, now);
      _after();
    });
  }

  /// تطبيق تنسيق على كل خلايا التحديد.
  void restyleSel({bool? bold, bool? italic, bool? underline, bool? strike, String? font, double? size, String? color, String? fill, String? border, String? hAlign, bool? wrap, String? numFmt}) {
    // عمود أو ورقة كاملة: ضمن حدود الجدول
    final sel = _selCells.take(200000).toList();
    snapshot(sel);
    final cache = <int, int>{};
    setState(() {
      for (final (r, c) in sel) {
        final cell = sheet.cell(r, c);
        final base = cell?.style ?? 0;
        final ns = cache[base] ??= st.restyle(base, bold: bold, italic: italic, underline: underline, strike: strike, font: font, size: size, color: color, fill: fill, border: border, hAlign: hAlign, wrap: wrap, numFmt: numFmt);
        if (cell == null) {
          sheet.set(r, c, XCell(XKind.empty, '', style: ns));
        } else {
          cell.style = ns;
        }
      }
      _layout = null;
    });
  }

  // ---------------- النسخ واللصق ----------------

  /// آخر نسخة: نصها، وخلاياها بتنسيقها ومعادلاتها ومكانها الأصلي، وهل هي قص (المقصوص تبقى مراجع معادلاته كما هي، مثل إكسل).
  (String, List<List<XCell?>>, int, int, bool)? _clip;

  void copySel({bool cut = false}) {
    final rows = [
      for (var r = r1; r <= math.min(r2, math.max(sheet.maxRow, r1)); r++) [for (var c = c1; c <= c2; c++) sheet.cell(r, c)?.copy()],
    ];
    final t = [for (final row in rows) [for (final x in row) (x?.text ?? '').replaceAll(RegExp('[\t\n]'), ' ')].join('\t')].join('\n');
    Clipboard.setData(ClipboardData(text: t));
    _clip = (t, rows, r1, c1, cut);
    if (cut) {
      clearSel();
    } else {
      _snack('نُسخت ${showNumber('${rows.length * (c2 - c1 + 1)}')} خلية');
    }
  }

  Future<void> paste() async {
    final t = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
    if (t.isEmpty || !mounted) return;
    final own = _clip != null && _clip!.$1.trimRight() == t.replaceAll('\r\n', '\n').trimRight() ? _clip : null;
    final lines = t.replaceAll('\r\n', '\n').split('\n');
    if (lines.length > 1 && lines.last.isEmpty) lines.removeLast();
    final grid = own != null ? null : [for (final l in lines) l.split('\t')];
    final h = own?.$2.length ?? grid!.length;
    final w = own != null ? own.$2.first.length : grid!.fold(0, (m, r) => math.max(m, r.length));
    final top = r1, left = c1;
    snapshot([for (var r = 0; r < h; r++) for (var c = 0; c < w; c++) (top + r, left + c)]);
    setState(() {
      for (var r = 0; r < h; r++) {
        for (var c = 0; c < w; c++) {
          final old = sheet.cell(top + r, left + c);
          if (own != null) {
            final x = own.$2[r][c]?.copy() ?? XCell(XKind.empty, '', style: old?.style);
            // المراجع النسبية تتبع المكان الجديد
            if (x.formula != null && !own.$5) x.formula = shiftFormula(x.formula!, top - own.$3, left - own.$4);
            sheet.set(top + r, left + c, x);
          } else if (c < grid![r].length) {
            sheet.set(top + r, left + c, _parse(grid[r][c], XCell(XKind.empty, '', style: old?.style)));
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

  void clearSel() {
    final sel = [for (final k in _selCells.take(200000)) if (sheet.cell(k.$1, k.$2) != null) k];
    if (sel.isEmpty) return;
    snapshot(sel);
    setState(() {
      for (final (r, c) in sel) {
        sheet.set(r, c, XCell(XKind.empty, '', style: sheet.cell(r, c)!.style));
      }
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

  void rowsOp(String op) {
    if (op == 'clear') return clearSel();
    final lastR = math.min(r2, math.max(sheet.maxRow, r1));
    _op(() {
      switch (op) {
        case 'row_above':
          insertRows(sheet, r1, 1);
        case 'row_below':
          insertRows(sheet, r2 + 1, 1);
        case 'col_before':
          insertCols(sheet, c1, 1);
        case 'col_after':
          insertCols(sheet, c2 + 1, 1);
        case 'del_rows':
          deleteRows(sheet, {for (var r = r1; r <= lastR; r++) r});
          br = ar = r1;
        case 'del_cols':
          deleteCols(sheet, {for (var c = c1; c <= c2; c++) c});
        case 'merge':
          if (r1 != r2 || c1 != c2) mergeRange(sheet, selRef);
        case 'unmerge':
          sheet.setMerges([
            for (final m in sheet.merges)
              if (parseRange(m) case final x? when x.$3 < r1 || x.$1 > r2 || x.$4 < c1 || x.$2 > c2) m,
          ]);
      }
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

  Future<void> printSheet() async {
    _commit();
    try {
      final many = r1 != r2 || c1 != c2;
      await printBytes(context, _bytes(), FileKind.excel, widget.name, sheet: sheetIndex, cells: many ? selRef : null);
    } catch (e) {
      if (mounted) _snack('تعذّرت الطباعة: ${friendlyError(e)}');
    }
  }

  Future<void> save() async {
    try {
      _commit();
      pkg.invalidateCalc();
      final b = _bytes();
      await deliverOutputs(context, [('${baseName(widget.name)} (معدّل).xlsx', b)], op: 'تحرير جدول إكسل');
      // إعادة البناء ضرورية: وإلا يبقى سؤال «تغييرات غير محفوظة» عند الخروج بعد الحفظ
      if (mounted) setState(() => _changed = false);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذّر الحفظ: ${friendlyError(e)}')));
    }
  }

  // ---------------- الواجهة ----------------

  @override
  Widget build(BuildContext context) {
    if (_err != null) return Scaffold(appBar: AppBar(title: const Text('محرر إكسل')), body: Center(child: Text(_err!)));
    final l = look(sheet.cell(ar, ac)?.style);
    final narrow = MediaQuery.sizeOf(context).width < 480;
    return PopScope(
      canPop: !_changed && !_pending,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final leave = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(title: const Text('تغييرات غير محفوظة'), content: const Text('تخرج بدون حفظ؟'), actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('البقاء')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('خروج بدون حفظ')),
          ]),
        );
        if (leave == true && context.mounted) {
          _changed = false;
          Navigator.pop(context);
        }
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyS, control: true): save,
          const SingleActivator(LogicalKeyboardKey.keyF, control: true): () => setState(() => _search = !_search),
          const SingleActivator(LogicalKeyboardKey.keyB, control: true): () => restyleSel(bold: !l.bold),
          const SingleActivator(LogicalKeyboardKey.keyI, control: true): () => restyleSel(italic: !l.italic),
          const SingleActivator(LogicalKeyboardKey.keyU, control: true): () => restyleSel(underline: !l.underline),
        },
        child: DefaultTabController(
        length: 4,
        child: Scaffold(
          appBar: AppBar(
            title: Text(prettyName(widget.name), maxLines: 1, overflow: TextOverflow.ellipsis),
            actions: [
              IconButton(key: const Key('xed_undo'), tooltip: 'تراجع', onPressed: _undo.isEmpty ? null : undo, icon: const Icon(Icons.undo_rounded)),
              if (!narrow) IconButton(key: const Key('xed_redo'), tooltip: 'إعادة', onPressed: _redo.isEmpty ? null : redo, icon: const Icon(Icons.redo_rounded)),
              IconButton(key: const Key('xed_search'), tooltip: 'بحث واستبدال', onPressed: () => setState(() => _search = !_search), icon: const Icon(Icons.search_rounded)),
              if (!narrow) IconButton(key: const Key('xed_print'), tooltip: 'طباعة الورقة أو النطاق المحدد', onPressed: printSheet, icon: const Icon(Icons.print_rounded)),
              IconButton(key: const Key('xed_save'), tooltip: 'حفظ', onPressed: save, icon: const Icon(Icons.save_rounded)),
              if (narrow) EditorMore([(Icons.redo_rounded, 'إعادة', _redo.isEmpty ? null : redo), (Icons.print_rounded, 'طباعة', printSheet)]),
            ],
            bottom: const TabBar(isScrollable: true, tabAlignment: TabAlignment.start, tabs: [Tab(text: 'الرئيسية', height: 40), Tab(text: 'البيانات', height: 40), Tab(text: 'الصفوف والأعمدة', height: 40), Tab(text: 'المعادلات', height: 40)]),
          ),
          body: Column(children: [
            SizedBox(height: 52, child: TabBarView(physics: const NeverScrollableScrollPhysics(), children: [_homeBar(l), _dataBar(), _rowsBar(), _funcBar()])),
            const Divider(height: 1),
            if (_search) _searchBar(),
            _formulaBar(),
            Expanded(child: _grid()),
            if (pkg.sheets.length > 1) _sheetTabs(),
          ]),
        ),
        ),
      ),
    );
  }

  Widget _homeBar(CellLook l) => RibbonBar([
        RibbonIcon(key: const Key('xed_copy'), Icons.content_copy_rounded, 'نسخ', copySel),
        RibbonIcon(key: const Key('xed_cut'), Icons.content_cut_rounded, 'قص', () => copySel(cut: true)),
        RibbonIcon(key: const Key('xed_paste'), Icons.content_paste_rounded, 'لصق', paste),
        const RibbonSep(),
        RibbonMenu<String>(key: const Key('xed_font'), tip: 'نوع الخط', text: l.font ?? 'الخط', onPick: (f) => restyleSel(font: f), items: [for (final f in editorFonts) (f, Text(f, style: TextStyle(fontFamily: f)))]),
        RibbonMenu<double>(
          key: const Key('xed_size'),
          tip: 'حجم الخط',
          text: l.size == null ? 'الحجم' : l.size!.toStringAsFixed(l.size! % 1 == 0 ? 0 : 1),
          onPick: (v) => restyleSel(size: v),
          items: [for (final v in editorSizes) (v, Text('${v.round()}'))],
        ),
        const RibbonSep(),
        RibbonIcon(key: const Key('xed_bold'), Icons.format_bold_rounded, 'عريض (Ctrl+B)', () => restyleSel(bold: !l.bold), on: l.bold),
        RibbonIcon(key: const Key('xed_italic'), Icons.format_italic_rounded, 'مائل (Ctrl+I)', () => restyleSel(italic: !l.italic), on: l.italic),
        RibbonIcon(key: const Key('xed_underline'), Icons.format_underline_rounded, 'تسطير (Ctrl+U)', () => restyleSel(underline: !l.underline), on: l.underline),
        RibbonIcon(key: const Key('xed_strike'), Icons.format_strikethrough_rounded, 'يتوسطه خط', () => restyleSel(strike: !l.strike), on: l.strike),
        const RibbonSep(),
        RibbonIcon(key: const Key('xed_color'), Icons.format_color_text_rounded, 'لون الكتابة', () async {
          final h = await pickColor('لون الكتابة', l.color);
          if (h != null) restyleSel(color: h);
        }, color: l.color == null ? Colors.black : hexColor(l.color!)),
        RibbonIcon(key: const Key('xed_fill'), Icons.format_color_fill_rounded, 'تظليل الخلايا', () async {
          final h = await pickColor('لون التظليل', l.fill);
          if (h != null) restyleSel(fill: h);
        }, color: l.fill == null ? Colors.white : hexColor(l.fill!)),
        RibbonMenu<String>(key: const Key('xed_border'), tip: 'الحدود', text: 'الحدود', icon: Icons.border_all_rounded, onPick: (b) => restyleSel(border: b), items: const [('all', Text('كل الحدود')), ('thick', Text('حدود سميكة')), ('none', Text('بدون حدود'))]),
        const RibbonSep(),
        for (final (a, icon, tip) in const [('right', Icons.format_align_right_rounded, 'محاذاة لليمين'), ('center', Icons.format_align_center_rounded, 'توسيط'), ('left', Icons.format_align_left_rounded, 'محاذاة لليسار')])
          RibbonIcon(key: Key('xed_align_$a'), icon, tip, () => restyleSel(hAlign: l.hAlign == a ? 'general' : a), on: l.hAlign == a),
        RibbonIcon(key: const Key('xed_wrap'), Icons.wrap_text_rounded, 'التفاف النص', () => restyleSel(wrap: !l.wrap), on: l.wrap),
        RibbonIcon(key: const Key('xed_merge'), Icons.call_merge_rounded, 'دمج الخلايا', () => rowsOp('merge')),
        RibbonIcon(key: const Key('xed_unmerge'), Icons.call_split_rounded, 'إلغاء الدمج', () => rowsOp('unmerge')),
        const RibbonSep(),
        RibbonMenu<String>(
          key: const Key('xed_numfmt'),
          tip: 'تنسيق الأرقام',
          text: numberFormats.where((x) => x.$1 == l.numFmt).firstOrNull?.$2 ?? 'تنسيق خاص',
          onPick: (f) => restyleSel(numFmt: f),
          items: [for (final (code, label) in numberFormats) (code, Text(label))],
        ),
      ]);

  Widget _dataBar() => RibbonBar([
        RibbonAction(key: const Key('xed_sort_asc'), Icons.arrow_upward_rounded, 'فرز تصاعدي', () => sortBy(true)),
        RibbonAction(key: const Key('xed_sort_desc'), Icons.arrow_downward_rounded, 'فرز تنازلي', () => sortBy(false)),
        const RibbonSep(),
        RibbonAction(key: const Key('xed_filter'), Icons.filter_alt_rounded, 'تصفية', filter, on: layout.filtered),
        RibbonAction(key: const Key('xed_unfilter'), Icons.filter_alt_off_rounded, 'إظهار الكل', layout.filtered ? unfilter : null),
        const RibbonSep(),
        RibbonAction(key: const Key('xed_dups'), Icons.difference_outlined, 'تمييز المكرر', markDuplicates, on: _dups.isNotEmpty),
        RibbonAction(key: const Key('xed_undups'), Icons.layers_clear_rounded, 'إزالة التمييز', _dups.isEmpty ? null : unmarkDuplicates),
      ]);

  Widget _rowsBar() => RibbonBar([
        for (final (k, icon, label) in const [
          ('row_above', Icons.vertical_align_top_rounded, 'صف فوق'),
          ('row_below', Icons.vertical_align_bottom_rounded, 'صف تحت'),
          ('col_before', Icons.keyboard_double_arrow_right_rounded, 'عمود قبل'),
          ('col_after', Icons.keyboard_double_arrow_left_rounded, 'عمود بعد'),
          ('', Icons.remove, ''),
          ('del_rows', Icons.table_rows_outlined, 'حذف الصفوف'),
          ('del_cols', Icons.view_column_outlined, 'حذف الأعمدة'),
          ('clear', Icons.backspace_outlined, 'مسح المحتوى'),
        ])
          k.isEmpty ? const RibbonSep() : RibbonAction(key: Key('xed_$k'), icon, label, () => rowsOp(k)),
      ]);

  Widget _funcBar() => RibbonBar([
        for (final f in AggFn.values) RibbonAction(key: Key('xed_fn_${f.name}'), Icons.functions_rounded, '${f.label} (${f.fn})', () => autoSum(f)),
      ]);

  Widget _searchBar() => EditorSearchBar(
        find: [
          Expanded(child: TextField(key: const Key('xfind_field'), controller: _find, decoration: const InputDecoration(isDense: true, hintText: 'ابحث في الورقة…', prefixIcon: Icon(Icons.search_rounded)), onChanged: (_) => setState(() {}), onSubmitted: (_) => runFind())),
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

  Widget _formulaBar() => Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
        child: Row(children: [
          Container(
            width: 84,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
            decoration: BoxDecoration(border: Border.all(color: Theme.of(context).colorScheme.outlineVariant), borderRadius: BorderRadius.circular(6)),
            child: Text(selRef, key: const Key('xed_ref'), textDirection: TextDirection.ltr, textAlign: TextAlign.center),
          ),
          const SizedBox(width: 6),
          IconButton(
            key: const Key('xed_extend'),
            tooltip: 'تحديد نطاق: المس خلية البداية ثم خلية النهاية',
            style: IconButton.styleFrom(backgroundColor: _extend ? Theme.of(context).colorScheme.primaryContainer : null),
            onPressed: () => setState(() => _extend = !_extend),
            icon: const Icon(Icons.select_all_rounded),
          ),
          Expanded(
            child: TextField(
              key: const Key('xed_formula'),
              controller: _formula,
              focusNode: _formulaFocus,
              decoration: const InputDecoration(isDense: true, hintText: 'قيمة أو =معادلة', hintMaxLines: 1),
              onChanged: (_) {
                if (!_changed) setState(() {});
              },
              onSubmitted: (v) {
                setCell(ar, ac, v);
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
          IconButton(key: const Key('xed_enter'), tooltip: 'إدخال', onPressed: () => setCell(ar, ac, _formula.text), icon: const Icon(Icons.check_rounded)),
        ]),
      );

  Widget _sheetTabs() => SizedBox(
        height: 44,
        child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 8), children: [
          for (var i = 0; i < pkg.sheets.length; i++)
            Padding(
              padding: const EdgeInsets.all(4),
              child: ChoiceChip(
                key: Key('xsheet_$i'),
                label: Text(pkg.sheets[i].name),
                selected: i == sheetIndex,
                onSelected: (_) {
                  if (i == sheetIndex) return;
                  _commit();
                  setState(() {
                    _openSheet(i);
                    _after();
                  });
                  if (_vScroll.hasClients) _vScroll.jumpTo(0);
                  if (_hScroll.hasClients) _hScroll.jumpTo(0);
                },
              ),
            ),
        ]),
      );

  Widget _grid() {
    var l = layout;
    final cs = Theme.of(context).colorScheme;
    void drag(Offset p, {bool start = false}) {
      final box = _bodyKey.currentContext?.findRenderObject() as RenderBox?;
      if (box == null) return;
      final o = box.globalToLocal(p);
      final r = l.rowAt((o.dy + _vScroll.offset).clamp(0, double.infinity)), c = _colAtTap(o.dx, l);
      if (!start && r == br && c == bc) return;
      select(r, c, extend: !start);
    }

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Focus(
        focusNode: _gridFocus,
        onKeyEvent: _onKey,
        child: LayoutBuilder(builder: (context, box) {
          if (box.maxWidth > _hView + 1 || l.width + headW < box.maxWidth) {
            // الشاشة اتسعت (تدوير أو تكبير النافذة)
            _hView = box.maxWidth;
            _layout = null;
            l = layout;
          }
          _hView = box.maxWidth;
          _rowW = math.max(headW + l.width, box.maxWidth) - headW;
          return Scrollbar(
            controller: _hScroll,
            child: NotificationListener<ScrollNotification>(
              onNotification: (n) {
                // بناء الأعمدة الجديدة فقط عند الاقتراب منها، بدون إعادة بناء الشاشة كلها
                if (n.metrics.axis == Axis.horizontal && (n.metrics.pixels - _hOff.value).abs() > 160) _hOff.value = n.metrics.pixels;
                return false;
              },
              child: SingleChildScrollView(
                controller: _hScroll,
                scrollDirection: Axis.horizontal,
                child: SizedBox(
                  width: math.max(headW + l.width, box.maxWidth),
                  child: ValueListenableBuilder<double>(
                    valueListenable: _hOff,
                    builder: (context, off, _) {
                      final cA = l.colAt(math.max(0, off - headW - 400)), cB = l.colAt(off + _hView + 400);
                      final before = SizedBox(width: l.colX[cA]);
                      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          _corner(l, cs),
                          before,
                          for (var c = cA; c <= cB; c++) _colHead(c, l, cs),
                        ]),
                        Expanded(
                          child: GestureDetector(
                            key: _bodyKey,
                            supportedDevices: const {PointerDeviceKind.mouse},
                            onPanStart: (d) => drag(d.globalPosition, start: true),
                            onPanUpdate: (d) => drag(d.globalPosition),
                            child: ListView.builder(
                              controller: _vScroll,
                              itemCount: l.rows.length,
                              itemExtentBuilder: (i, _) => i < l.rowH.length ? l.rowH[i] : null,
                              itemBuilder: (context, i) => _row(l.rows[i], l.rowH[i], l, cA, cB, before, cs),
                            ),
                          ),
                        ),
                      ]);
                    },
                  ),
                ),
              ),
            ),
          );
        }),
      ),
    );
  }

  final _bodyKey = GlobalKey();

  Widget _headBox(Widget child, {required double w, required double h, required bool on, required ColorScheme cs, Key? key}) => Container(
        key: key,
        width: w,
        height: h,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: on ? cs.primaryContainer : cs.surfaceContainerHigh, border: BorderDirectional(end: BorderSide(color: cs.outlineVariant, width: 0.6), bottom: BorderSide(color: cs.outlineVariant, width: 0.6))),
        child: child,
      );

  Widget _corner(_Layout l, ColorScheme cs) => Tooltip(
        message: 'تحديد الجدول كله',
        child: GestureDetector(
          onTap: () {
            _commit();
            setState(() {
              ar = ac = 0;
              br = math.max(0, l.lastRow);
              bc = math.max(0, l.lastCol);
              _syncFormula();
            });
          },
          child: _headBox(Icon(l.filtered ? Icons.filter_alt_rounded : Icons.select_all_rounded, size: 15, color: cs.onSurfaceVariant), w: headW, h: headH, on: false, cs: cs),
        ),
      );

  Widget _colHead(int c, _Layout l, ColorScheme cs) => GestureDetector(
        onTap: () {
          _commit();
          setState(() {
            final data = dataRows(sheet);
            ar = data.isEmpty ? 0 : headerRow(sheet);
            br = math.max(ar, l.lastRow);
            ac = bc = c;
            _syncFormula();
          });
          _gridFocus.requestFocus();
        },
        child: _headBox(Text(colLetters(c), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)), key: Key('xcol_$c'), w: l.colW[c], h: headH, on: c >= c1 && c <= c2, cs: cs),
      );

  Widget _row(int r, double h, _Layout l, int cA, int cB, Widget before, ColorScheme cs) {
    final merges = l.merges[r];
    final cells = <Widget>[];
    for (var c = cA; c <= cB; c++) {
      final m = merges?.where((m) => c >= m.$2 && c <= m.$4).firstOrNull;
      if (m == null) {
        cells.add(_cellView(r, c, l.colW[c], h, cs));
        continue;
      }
      // الخلية المدمجة تظهر بعرضها كاملاً، ونصها في أول صف منها
      final end = math.min(m.$4, cB);
      cells.add(_cellView(r, c, l.colX[end] + l.colW[end] - l.colX[c], h, cs, merge: m));
      c = end;
    }
    return Row(children: [
      GestureDetector(
        onTap: () {
          _commit();
          setState(() {
            ar = br = r;
            ac = 0;
            bc = math.max(0, l.lastCol);
            _syncFormula();
          });
          _gridFocus.requestFocus();
        },
        child: _headBox(Text('${r + 1}', style: const TextStyle(fontSize: 11)), w: headW, h: h, on: r >= r1 && r <= r2, cs: cs),
      ),
      Expanded(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          // لمسة واحدة تحدد فوراً، ولمس الخلية المحددة يفتح تعديلها
          onTapUp: (d) {
            final c = _colAtTap(d.localPosition.dx, l);
            if (r == ar && c == ac && r1 == r2 && c1 == c2 && !_extend) {
              _formulaFocus.requestFocus();
            } else {
              select(r, c, extend: HardwareKeyboard.instance.isShiftPressed);
              if (!_formulaFocus.hasFocus || !_formula.text.startsWith('=')) _gridFocus.requestFocus();
            }
          },
          onLongPressStart: (d) {
            HapticFeedback.selectionClick();
            select(r, _colAtTap(d.localPosition.dx, l), extend: true);
          },
          child: Row(children: [before, ...cells]),
        ),
      ),
    ]);
  }

  double _rowW = 0;

  /// العمود عند لمسة في الصف (الصف من اليمين لليسار)، والخلية المدمجة ترجع بدايتها.
  int _colAtTap(double dx, _Layout l) => l.colAt((_rowW - dx).clamp(0, l.width));

  Widget _cellView(int r, int c, double w, double h, ColorScheme cs, {(int, int, int, int)? merge}) {
    final src = merge == null ? sheet.cell(r, c) : sheet.cell(merge.$1, merge.$2);
    final l = look(src?.style);
    final sel = merge == null ? r >= r1 && r <= r2 && c >= c1 && c <= c2 : merge.$1 <= r2 && merge.$3 >= r1 && merge.$2 <= c2 && merge.$4 >= c1;
    final active = merge == null ? r == ar && c == ac : ar >= merge.$1 && ar <= merge.$3 && ac >= merge.$2 && ac <= merge.$4;
    final dup = _dups.contains((r, c));
    final hit = _hit >= 0 && _hit < _hits.length && _hits[_hit] == (r, c);
    var text = src == null || (merge != null && r != merge.$1) ? '' : formatValue(src.text, l.numFmt);
    if (src?.kind == XKind.bool) text = src!.text == '1' ? 'صح' : 'خطأ';
    final pending = src?.formula != null && src!.text.isEmpty;
    final numeric = src?.kind == XKind.num;
    final align = switch (l.hAlign) {
      'center' => Alignment.center,
      'left' => Alignment.centerLeft,
      'right' => Alignment.centerRight,
      _ => numeric ? Alignment.centerLeft : Alignment.centerRight,
    };
    final joined = merge != null && r > merge.$1;
    const grid = BorderSide(color: Color(0xFFD9D9D9), width: 0.6), solid = BorderSide(color: Color(0xDD000000), width: 1);
    final line = l.border ? solid : grid;
    return Container(
      key: Key('xcell_${r}_$c'),
      width: w,
      height: h,
      alignment: align,
      padding: const EdgeInsets.symmetric(horizontal: 5),
      decoration: BoxDecoration(
        color: hit ? const Color(0xFFFFF59D) : (dup ? const Color(0xFFFFC7CE) : (l.fill == null ? Colors.white : hexColor(l.fill!))),
        border: BorderDirectional(
          start: l.border ? solid : BorderSide.none,
          top: l.border && !joined ? solid : BorderSide.none,
          end: line,
          bottom: merge != null && r < merge.$3 ? BorderSide.none : line,
        ),
      ),
      foregroundDecoration: active
          ? BoxDecoration(border: Border.all(color: cs.primary, width: 2.2))
          : (sel ? BoxDecoration(color: cs.primary.withValues(alpha: 0.14)) : null),
      child: text.isEmpty && !pending
          ? null
          : Text(
              pending ? 'تُحسب في إكسل' : text,
              maxLines: l.wrap ? 8 : 1,
              softWrap: l.wrap,
              overflow: TextOverflow.ellipsis,
              textAlign: switch (align) { Alignment.center => TextAlign.center, Alignment.centerLeft => TextAlign.left, _ => TextAlign.right },
              textDirection: numeric ? TextDirection.ltr : null,
              style: TextStyle(
                fontSize: pending ? 10 : ((l.size ?? 11) * 1.2).clamp(8, 60),
                height: 1.35,
                fontWeight: l.bold ? FontWeight.w700 : FontWeight.w400,
                fontStyle: l.italic || pending ? FontStyle.italic : null,
                decoration: TextDecoration.combine([if (l.underline) TextDecoration.underline, if (l.strike) TextDecoration.lineThrough]),
                color: pending ? Colors.black45 : (dup ? const Color(0xFF9C0006) : (l.color == null ? Colors.black : hexColor(l.color!))),
                fontFamily: l.font,
                fontFamilyFallback: docFontFallback,
              ),
            ),
    );
  }
}

/// شكل الخلية مكشوف للاختبار.
CellLook lookOf(Uint8List xlsx, int sheet, String a1Ref) {
  final pkg = XlsxPkg(xlsx);
  final s = pkg.sheet(sheet);
  final p = parseA1(a1Ref)!;
  return XStyles(pkg).look(s.cell(p.$1, p.$2)?.style ?? 0);
}
