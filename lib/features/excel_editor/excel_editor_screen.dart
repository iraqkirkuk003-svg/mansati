import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/archive/archive_text.dart' show showNumber;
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
import '../word_editor/rich_para_controller.dart' show hexColor;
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
  final _undo = <(Uint8List, int)>[];
  final _redo = <(Uint8List, int)>[];
  final _looks = <int, CellLook>{};
  Set<(int, int)> _dups = {};
  bool _search = false;
  final _find = TextEditingController();
  final _repl = TextEditingController();
  List<(int, int)> _hits = const [];
  int _hit = -1;

  static const rowH = 30.0, headW = 44.0;

  // الأعمدة الظاهرة فقط تُبنى (الجداول العريضة تبقى سلسة)
  final _hScroll = ScrollController();
  double _hOff = 0, _hView = 1600;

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
    _dups = duplicateCells(sheet);
    _syncFormula();
  }

  @override
  void dispose() {
    _hScroll.dispose();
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

  void snapshot() {
    _undo.add((_bytes(), sheetIndex));
    if (_undo.length > 40) _undo.removeAt(0);
    _redo.clear();
    _changed = true;
  }

  void undo() {
    if (_undo.isEmpty) return;
    _redo.add((_bytes(), sheetIndex));
    final (b, i) = _undo.removeLast();
    setState(() => _load(b, i));
  }

  void redo() {
    if (_redo.isEmpty) return;
    _undo.add((_bytes(), sheetIndex));
    final (b, i) = _redo.removeLast();
    setState(() => _load(b, i));
  }

  /// بعد أي تعديل: القيم المحسوبة والتمييز.
  void _after() {
    refreshCachedValues(sheet);
    _dups = duplicateCells(sheet);
    _looks.clear();
    _syncFormula();
  }

  void _syncFormula() {
    final c = sheet.cell(ar, ac);
    _formula.text = c == null ? '' : (c.formula != null ? '=${c.formula}' : c.text);
  }

  CellLook look(int? xf) => _looks[xf ?? 0] ??= st.look(xf ?? 0);

  void select(int r, int c, {bool extend = false}) {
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
  }

  /// كتابة قيمة أو معادلة (تبدأ بـ =) في الخلية النشطة.
  void setCell(int r, int c, String v) {
    snapshot();
    final old = sheet.cell(r, c);
    final t = v.trim();
    XCell cell;
    if (t.startsWith('=') && t.length > 1) {
      cell = XCell(XKind.num, '', formula: t.substring(1), style: old?.style);
    } else if (t.isEmpty) {
      cell = XCell(XKind.empty, '', style: old?.style);
    } else {
      final n = num.tryParse(t.replaceAllMapped(RegExp('[٠-٩]'), (m) => '${m[0]!.codeUnitAt(0) - 0x660}').replaceAll(',', ''));
      final looksId = RegExp(r'^0\d').hasMatch(t) || t.replaceAll(RegExp(r'\D'), '').length > 15;
      cell = n != null && !looksId ? XCell.ofNum(n, style: old?.style) : XCell.ofText(v, style: old?.style);
    }
    setState(() {
      sheet.set(r, c, cell);
      _after();
    });
  }

  /// تطبيق تنسيق على كل خلايا التحديد.
  void restyleSel({bool? bold, bool? italic, bool? underline, bool? strike, String? font, double? size, String? color, String? fill, String? border, String? hAlign, bool? wrap, String? numFmt}) {
    snapshot();
    final cache = <int, int>{};
    setState(() {
      for (var r = r1; r <= r2; r++) {
        for (var c = c1; c <= c2; c++) {
          final cell = sheet.cell(r, c);
          final base = cell?.style ?? 0;
          final ns = cache[base] ??= st.restyle(base, bold: bold, italic: italic, underline: underline, strike: strike, font: font, size: size, color: color, fill: fill, border: border, hAlign: hAlign, wrap: wrap, numFmt: numFmt);
          if (cell == null) {
            sheet.set(r, c, XCell(XKind.empty, '', style: ns));
          } else {
            cell.style = ns;
          }
        }
      }
      _looks.clear();
    });
  }

  Future<String?> pickColor(String title) => showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: SizedBox(
            width: 300,
            child: Wrap(spacing: 8, runSpacing: 8, children: [
              for (final h in paletteHex)
                InkWell(key: Key('xcolor_$h'), onTap: () => Navigator.pop(ctx, h), child: Container(width: 34, height: 34, decoration: BoxDecoration(color: hexColor(h), border: Border.all(color: Colors.black26)))),
            ]),
          ),
          actions: [
            TextButton(key: const Key('xcolor_none'), onPressed: () => Navigator.pop(ctx, ''), child: const Text('بدون')),
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
          ],
        ),
      );

  // ---------------- البيانات ----------------

  void sortBy(bool asc) {
    snapshot();
    setState(() {
      final n = sortRows(sheet, [(ac, asc)]);
      _after();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('رُتّب ${showNumber('$n')} صف')));
    });
  }

  Future<void> filter() async {
    final h = headerRow(sheet);
    final data = dataRows(sheet);
    if (data.isEmpty) return;
    final seen = <String>{};
    final values = <String>[
      for (final r in data)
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
    snapshot();
    setState(() {
      final n = applyFilter(sheet, h, data.last, 0, sheet.maxCol, ac, keep);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('أُخفي ${showNumber('$n')} صف')));
    });
  }

  void unfilter() {
    snapshot();
    setState(() => clearFilter(sheet));
  }

  void markDuplicates() {
    snapshot();
    setState(() {
      final n = highlightDuplicates(sheet, st, r1 == r2 && c1 == c2 ? rangeRef(dataRows(sheet).firstOrNull ?? 0, ac, sheet.maxRow, ac) : selRef);
      _after();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${showNumber('$n')} خلية مكررة مميّزة')));
    });
  }

  void unmarkDuplicates() {
    snapshot();
    setState(() {
      clearDuplicateRules(sheet);
      _after();
    });
  }

  void autoSum(AggFn f) {
    // تحت التحديد: معادلة لكل عمود
    final r = r2 + 1;
    snapshot();
    setState(() {
      for (var c = c1; c <= c2; c++) {
        final top = r1 == r2 ? (dataRows(sheet).firstOrNull ?? 0) : r1;
        sheet.set(r, c, XCell(XKind.num, '', formula: '${f.fn}(${rangeRef(top, c, r2, c)})', style: sheet.cell(r2, c)?.style));
      }
      _after();
    });
  }

  void rowsOp(String op) {
    snapshot();
    setState(() {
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
          deleteRows(sheet, {for (var r = r1; r <= r2; r++) r});
        case 'del_cols':
          deleteCols(sheet, {for (var c = c1; c <= c2; c++) c});
        case 'merge':
          if (r1 != r2 || c1 != c2) mergeRange(sheet, selRef);
        case 'unmerge':
          sheet.setMerges([
            for (final m in sheet.merges)
              if (parseRange(m) case final x? when x.$3 < r1 || x.$1 > r2 || x.$4 < c1 || x.$2 > c2) m,
          ]);
        case 'clear':
          for (var r = r1; r <= r2; r++) {
            for (var c = c1; c <= c2; c++) {
              final x = sheet.cell(r, c);
              if (x != null) sheet.set(r, c, XCell(XKind.empty, '', style: x.style));
            }
          }
      }
      _after();
    });
  }

  // ---------------- البحث ----------------

  void runFind() {
    final q = normCell(_find.text);
    final hits = <(int, int)>[];
    if (q.isNotEmpty) {
      final rows = sheet.rows.keys.toList()..sort();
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
  }

  void nextHit(int d) {
    if (_hits.isEmpty) return;
    setState(() {
      _hit = (_hit + d) % _hits.length;
      ar = br = _hits[_hit].$1;
      ac = bc = _hits[_hit].$2;
      _syncFormula();
    });
  }

  void replaceAll() {
    if (_find.text.isEmpty) return;
    snapshot();
    var n = 0;
    setState(() {
      for (final row in sheet.rows.values) {
        for (final c in row.cells.values) {
          if (c.formula != null || c.kind == XKind.num || !c.text.contains(_find.text)) continue;
          c.text = c.text.replaceAll(_find.text, _repl.text);
          n++;
        }
      }
      _after();
    });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('استُبدل في ${showNumber('$n')} خلية')));
    runFind();
  }

  Future<void> save() async {
    try {
      pkg.invalidateCalc();
      final b = _bytes();
      await deliverOutputs(context, [('${baseName(widget.name)} (معدّل).xlsx', b)], op: 'تحرير جدول إكسل');
      _changed = false;
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذّر الحفظ: ${friendlyError(e)}')));
    }
  }

  // ---------------- الواجهة ----------------

  @override
  Widget build(BuildContext context) {
    if (_err != null) return Scaffold(appBar: AppBar(title: const Text('محرر إكسل')), body: Center(child: Text(_err!)));
    final l = look(sheet.cell(ar, ac)?.style);
    return PopScope(
      canPop: !_changed,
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
      child: DefaultTabController(
        length: 4,
        child: Scaffold(
          appBar: AppBar(
            title: Text(prettyName(widget.name), maxLines: 1, overflow: TextOverflow.ellipsis),
            actions: [
              IconButton(key: const Key('xed_undo'), tooltip: 'تراجع', onPressed: _undo.isEmpty ? null : undo, icon: const Icon(Icons.undo_rounded)),
              IconButton(key: const Key('xed_redo'), tooltip: 'إعادة', onPressed: _redo.isEmpty ? null : redo, icon: const Icon(Icons.redo_rounded)),
              IconButton(key: const Key('xed_search'), tooltip: 'بحث واستبدال', onPressed: () => setState(() => _search = !_search), icon: const Icon(Icons.search_rounded)),
              IconButton(key: const Key('xed_save'), tooltip: 'حفظ', onPressed: save, icon: const Icon(Icons.save_rounded)),
            ],
            bottom: const TabBar(isScrollable: true, tabs: [Tab(text: 'الرئيسية'), Tab(text: 'البيانات'), Tab(text: 'الصفوف والأعمدة'), Tab(text: 'المعادلات')]),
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
    );
  }

  Widget _bar(List<Widget> items) => ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 6), children: [for (final w in items) Center(child: w)]);

  Widget _toggle(String key, IconData icon, String tip, bool on, VoidCallback f) => IconButton(
        key: Key(key),
        tooltip: tip,
        style: IconButton.styleFrom(backgroundColor: on ? Theme.of(context).colorScheme.primaryContainer : null),
        onPressed: f,
        icon: Icon(icon),
      );

  Widget _homeBar(CellLook l) => _bar([
        PopupMenuButton<String>(
          key: const Key('xed_font'),
          tooltip: 'نوع الخط',
          onSelected: (f) => restyleSel(font: f),
          itemBuilder: (_) => [for (final f in editorFonts) PopupMenuItem(value: f, child: Text(f))],
          child: Chip(label: Text(l.font ?? 'الخط')),
        ),
        PopupMenuButton<double>(
          key: const Key('xed_size'),
          tooltip: 'حجم الخط',
          onSelected: (v) => restyleSel(size: v),
          itemBuilder: (_) => [for (final v in editorSizes) PopupMenuItem(value: v.toDouble(), child: Text(showNumber('${v.round()}')))],
          child: Chip(label: Text(l.size == null ? 'الحجم' : showNumber('${l.size!.round()}'))),
        ),
        _toggle('xed_bold', Icons.format_bold_rounded, 'عريض', l.bold, () => restyleSel(bold: !l.bold)),
        _toggle('xed_italic', Icons.format_italic_rounded, 'مائل', l.italic, () => restyleSel(italic: !l.italic)),
        _toggle('xed_underline', Icons.format_underline_rounded, 'تسطير', l.underline, () => restyleSel(underline: !l.underline)),
        _toggle('xed_strike', Icons.format_strikethrough_rounded, 'يتوسطه خط', l.strike, () => restyleSel(strike: !l.strike)),
        IconButton(
          key: const Key('xed_color'),
          tooltip: 'لون الكتابة',
          onPressed: () async {
            final h = await pickColor('لون الكتابة');
            if (h != null) restyleSel(color: h);
          },
          icon: Icon(Icons.format_color_text_rounded, color: l.color == null ? null : hexColor(l.color!)),
        ),
        IconButton(
          key: const Key('xed_fill'),
          tooltip: 'تظليل الخلايا',
          onPressed: () async {
            final h = await pickColor('لون التظليل');
            if (h != null) restyleSel(fill: h);
          },
          icon: Icon(Icons.format_color_fill_rounded, color: l.fill == null ? null : hexColor(l.fill!)),
        ),
        PopupMenuButton<String>(
          key: const Key('xed_border'),
          tooltip: 'الحدود',
          onSelected: (b) => restyleSel(border: b),
          itemBuilder: (_) => const [
            PopupMenuItem(value: 'all', child: Text('كل الحدود')),
            PopupMenuItem(value: 'thick', child: Text('حدود سميكة')),
            PopupMenuItem(value: 'none', child: Text('بدون حدود')),
          ],
          child: const Padding(padding: EdgeInsets.all(8), child: Icon(Icons.border_all_rounded)),
        ),
        for (final (a, icon) in const [('right', Icons.format_align_right_rounded), ('center', Icons.format_align_center_rounded), ('left', Icons.format_align_left_rounded)])
          _toggle('xed_align_$a', icon, 'محاذاة', l.hAlign == a, () => restyleSel(hAlign: l.hAlign == a ? 'general' : a)),
        _toggle('xed_wrap', Icons.wrap_text_rounded, 'التفاف النص', l.wrap, () => restyleSel(wrap: !l.wrap)),
        PopupMenuButton<String>(
          key: const Key('xed_numfmt'),
          tooltip: 'تنسيق الأرقام',
          onSelected: (f) => restyleSel(numFmt: f),
          itemBuilder: (_) => [for (final (code, label) in numberFormats) PopupMenuItem(value: code, child: Text(label))],
          child: Chip(label: Text(numberFormats.where((x) => x.$1 == l.numFmt).firstOrNull?.$2 ?? 'تنسيق')),
        ),
        _toggle('xed_merge', Icons.call_merge_rounded, 'دمج الخلايا', false, () => rowsOp('merge')),
        _toggle('xed_unmerge', Icons.call_split_rounded, 'إلغاء الدمج', false, () => rowsOp('unmerge')),
      ]);

  Widget _dataBar() => _bar([
        TextButton.icon(key: const Key('xed_sort_asc'), onPressed: () => sortBy(true), icon: const Icon(Icons.arrow_upward_rounded), label: const Text('فرز تصاعدي')),
        TextButton.icon(key: const Key('xed_sort_desc'), onPressed: () => sortBy(false), icon: const Icon(Icons.arrow_downward_rounded), label: const Text('فرز تنازلي')),
        TextButton.icon(key: const Key('xed_filter'), onPressed: filter, icon: const Icon(Icons.filter_alt_rounded), label: const Text('تصفية')),
        TextButton.icon(key: const Key('xed_unfilter'), onPressed: unfilter, icon: const Icon(Icons.filter_alt_off_rounded), label: const Text('إلغاء التصفية')),
        TextButton.icon(key: const Key('xed_dups'), onPressed: markDuplicates, icon: const Icon(Icons.content_copy_rounded), label: const Text('تمييز المكرر')),
        TextButton.icon(key: const Key('xed_undups'), onPressed: unmarkDuplicates, icon: const Icon(Icons.layers_clear_rounded), label: const Text('إزالة التمييز')),
      ]);

  Widget _rowsBar() => _bar([
        for (final (k, icon, label) in const [
          ('row_above', Icons.vertical_align_top_rounded, 'صف فوق'),
          ('row_below', Icons.vertical_align_bottom_rounded, 'صف تحت'),
          ('col_before', Icons.keyboard_double_arrow_right_rounded, 'عمود قبل'),
          ('col_after', Icons.keyboard_double_arrow_left_rounded, 'عمود بعد'),
          ('del_rows', Icons.table_rows_outlined, 'حذف الصفوف'),
          ('del_cols', Icons.view_column_outlined, 'حذف الأعمدة'),
          ('clear', Icons.backspace_outlined, 'مسح المحتوى'),
        ])
          TextButton.icon(key: Key('xed_$k'), onPressed: () => rowsOp(k), icon: Icon(icon), label: Text(label)),
      ]);

  Widget _funcBar() => _bar([
        for (final f in AggFn.values) TextButton(key: Key('xed_fn_${f.name}'), onPressed: () => autoSum(f), child: Text('${f.label} (${f.fn})')),
      ]);

  Widget _searchBar() => Padding(
        padding: const EdgeInsets.fromLTRB(10, 6, 10, 4),
        child: Row(children: [
          Expanded(child: TextField(key: const Key('xfind_field'), controller: _find, decoration: const InputDecoration(isDense: true, hintText: 'ابحث…'), onSubmitted: (_) => runFind())),
          Text(_hits.isEmpty ? '' : '${showNumber('${_hit + 1}')}/${showNumber('${_hits.length}')}', key: const Key('xfind_count')),
          IconButton(onPressed: _hits.isEmpty ? null : () => nextHit(-1), icon: const Icon(Icons.keyboard_arrow_up_rounded)),
          IconButton(key: const Key('xfind_next'), onPressed: _hits.isEmpty ? runFind : () => nextHit(1), icon: const Icon(Icons.keyboard_arrow_down_rounded)),
          SizedBox(width: 120, child: TextField(key: const Key('xrepl_field'), controller: _repl, decoration: const InputDecoration(isDense: true, hintText: 'استبدل بـ…'))),
          TextButton(key: const Key('xrepl_all'), onPressed: replaceAll, child: const Text('الكل')),
        ]),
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
              decoration: const InputDecoration(isDense: true, hintText: 'القيمة أو المعادلة (مثل =SUM(B2:B9))', border: OutlineInputBorder()),
              onSubmitted: (v) {
                setCell(ar, ac, v);
                select((ar + 1).clamp(0, 1048575), ac);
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
                onSelected: (_) => setState(() {
                  sheet.write();
                  sheetIndex = i;
                  sheet = pkg.sheet(i);
                  ar = br = ac = bc = 0;
                  _after();
                }),
              ),
            ),
        ]),
      );

  double _colW(int c, Map<int, double> widths) => ((widths[c] ?? 10) * 7.5 + 10).clamp(40, 600);

  Widget _grid() {
    final widths = columnWidths(sheet);
    final cols = (sheet.maxCol + 3).clamp(8, 16384);
    final rows = (sheet.maxRow + 15).clamp(30, 1048576);
    final visibleRows = [for (var r = 0; r < rows; r++) if (!rowHidden(sheet, r)) r];
    final colW = [for (var c = 0; c < cols; c++) _colW(c, widths)];
    final starts = <double>[];
    var acc = 0.0;
    for (final w in colW) {
      starts.add(acc);
      acc += w;
    }
    final totalW = headW + acc;
    // نطاق الأعمدة الظاهرة مع هامش
    final from = (_hOff - headW - 400).clamp(0.0, acc), to = _hOff + _hView + 400;
    var cA = 0;
    while (cA < cols - 1 && starts[cA] + colW[cA] < from) {
      cA++;
    }
    var cB = cA;
    while (cB < cols - 1 && starts[cB + 1] < to) {
      cB++;
    }
    final before = starts[cA], after = acc - (starts[cB] + colW[cB]);
    final cs = Theme.of(context).colorScheme;
    final merges = [for (final m in sheet.merges) parseRange(m)].whereType<(int, int, int, int)>().toList();
    bool hiddenByMerge(int r, int c) => merges.any((m) => r >= m.$1 && r <= m.$3 && c >= m.$2 && c <= m.$4 && (r != m.$1 || c != m.$2));
    final filtered = visibleRows.length < rows;
    return Directionality(
      textDirection: TextDirection.rtl,
      child: LayoutBuilder(builder: (context, box) {
        _hView = box.maxWidth;
        return NotificationListener<ScrollNotification>(
          onNotification: (n) {
            if (n.metrics.axis == Axis.horizontal) {
              final o = n.metrics.pixels;
              // نعيد البناء فقط إذا تحرك أكثر من عمود تقريباً
              if ((o - _hOff).abs() > 120) setState(() => _hOff = o);
            }
            return false;
          },
          child: Scrollbar(
            controller: _hScroll,
            child: SingleChildScrollView(
              controller: _hScroll,
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: totalW,
                child: Column(children: [
                  Row(children: [
                    SizedBox(width: headW, height: rowH, child: filtered ? const Icon(Icons.filter_alt_rounded, size: 16) : null),
                    SizedBox(width: before),
                    for (var c = cA; c <= cB; c++)
                      GestureDetector(
                        onTap: () => setState(() {
                          ar = dataRows(sheet).isEmpty ? 0 : headerRow(sheet);
                          br = sheet.maxRow.clamp(0, 1048575);
                          ac = bc = c;
                          _syncFormula();
                        }),
                        child: Container(
                          key: Key('xcol_$c'),
                          width: colW[c],
                          height: rowH,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(color: c >= c1 && c <= c2 ? cs.primaryContainer : cs.surfaceContainerHighest, border: Border.all(color: cs.outlineVariant, width: 0.5)),
                          child: Text(colLetters(c), style: const TextStyle(fontSize: 12)),
                        ),
                      ),
                    SizedBox(width: after),
                  ]),
                  Expanded(
                    child: ListView.builder(
                      itemExtent: rowH,
                      itemCount: visibleRows.length,
                      itemBuilder: (context, i) {
                        final r = visibleRows[i];
                        return Row(children: [
                          GestureDetector(
                            onTap: () => setState(() {
                              ar = br = r;
                              ac = 0;
                              bc = (sheet.maxCol).clamp(0, 16383);
                              _syncFormula();
                            }),
                            child: Container(
                              width: headW,
                              height: rowH,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(color: r >= r1 && r <= r2 ? cs.primaryContainer : cs.surfaceContainerHighest, border: Border.all(color: cs.outlineVariant, width: 0.5)),
                              child: Text(showNumber('${r + 1}'), style: const TextStyle(fontSize: 11)),
                            ),
                          ),
                          SizedBox(width: before),
                          for (var c = cA; c <= cB; c++) _cellView(r, c, colW[c], merges.isNotEmpty && hiddenByMerge(r, c)),
                          SizedBox(width: after),
                        ]);
                      },
                    ),
                  ),
                ]),
              ),
            ),
          ),
        );
      }),
    );
  }

  Widget _cellView(int r, int c, double w, bool mergedAway) {
    final cell = sheet.cell(r, c);
    final l = look(cell?.style);
    final sel = r >= r1 && r <= r2 && c >= c1 && c <= c2;
    final active = r == ar && c == ac;
    final dup = _dups.contains((r, c));
    final hit = _hits.isNotEmpty && _hit >= 0 && _hits[_hit] == (r, c);
    final text = mergedAway || cell == null ? '' : formatValue(cell.text, l.numFmt);
    final numeric = cell?.kind == XKind.num;
    final align = switch (l.hAlign) {
      'center' => Alignment.center,
      'left' => Alignment.centerLeft,
      'right' => Alignment.centerRight,
      _ => numeric ? Alignment.centerLeft : AlignmentDirectional.centerStart,
    };
    return GestureDetector(
      key: Key('xcell_${r}_$c'),
      // لمسة واحدة تحدد فوراً (بدون انتظار لمسة ثانية)، ولمس الخلية المحددة يفتح تعديلها
      onTap: () {
        if (active && !_extend) {
          _formulaFocus.requestFocus();
        } else {
          select(r, c);
        }
      },
      onLongPress: () => select(r, c, extend: true),
      child: Container(
        width: w,
        height: rowH,
        alignment: align,
        padding: const EdgeInsets.symmetric(horizontal: 4),
        decoration: BoxDecoration(
          color: hit ? const Color(0xFFFFF59D) : (dup ? const Color(0xFFFFC7CE) : (l.fill == null ? Colors.white : hexColor(l.fill!))),
          border: Border.all(color: active ? Theme.of(context).colorScheme.primary : (l.border ? Colors.black87 : const Color(0xFFDDDDDD)), width: active ? 2 : (l.border ? 1 : 0.5)),
        ),
        foregroundDecoration: sel && !active ? BoxDecoration(color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.12)) : null,
        child: Text(
          text,
          maxLines: l.wrap ? 2 : 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: ((l.size ?? 11) * 1.15).clamp(8, 40),
            fontWeight: l.bold ? FontWeight.w700 : null,
            fontStyle: l.italic ? FontStyle.italic : null,
            decoration: TextDecoration.combine([if (l.underline) TextDecoration.underline, if (l.strike) TextDecoration.lineThrough]),
            color: dup ? const Color(0xFF9C0006) : (l.color == null ? Colors.black : hexColor(l.color!)),
            fontFamily: l.font,
          ),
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
