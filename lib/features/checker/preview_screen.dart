import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/checker/checker.dart';
import '../../core/ooxml/docx_parser.dart';
import '../../core/ooxml/package.dart' show startsRtl;
import '../../core/ooxml/xlsx_parser.dart' show colName;
import '../../core/normalize.dart' show normalizeText;
import '../../core/tables/table_source.dart' show SourceKind;

/// معاينة الملف المدقق قبل التطبيق: الجدول كامل (من ت 1 لآخر صف وكل الأعمدة)، والخلايا المختلفة مظللة.
/// الضغط على خلية يعرض الملف والمرجع ويخليك تلغي أو تضيف تصحيحها هي بس؛
/// والضغط على رقم الصف يعرض الشخص كامل ويخليك تلغي كل تصحيحاته.
class CheckPreviewScreen extends StatefulWidget {
  const CheckPreviewScreen({
    super.key,
    required this.report,
    required this.applied,
    required this.excluded,
    required this.forced,
    required this.onChanged,
    required this.onApply,
    this.applyLabel = 'طبّق التصحيحات',
  });

  final CheckReport report;

  /// الخلايا الي راح تتصحح بالاختيارات الحالية (cellId).
  final Set<String> Function() applied;

  /// خلايا لغيت تصحيحها / خلايا اخترت تصححها بنفسك (تتعدل هنا وترجع لشاشة النتائج).
  final Set<String> excluded;
  final Set<String> forced;
  final VoidCallback onChanged;
  final Future<void> Function() onApply;
  final String applyLabel;

  @override
  State<CheckPreviewScreen> createState() => _CheckPreviewScreenState();
}

enum _Show { all, diffs, applied, doubt }

class _CheckPreviewScreenState extends State<CheckPreviewScreen> {
  int _sheet = 0;
  bool _after = false;
  _Show _show = _Show.all;
  String _query = '';
  final _h = ScrollController();
  late Set<String> _applied = widget.applied();

  static const _rowH = 44.0, _numW = 56.0;

  List<SheetResult> get _sheets => widget.report.sheets;
  SheetResult get _s => _sheets[_sheet];

  /// خلايا الفروقات بهذا الجدول: (صف، عمود) ← (نتيجة الصف، الفرق)
  late Map<(int, int), (RowResult, CellDiff)> _cells;
  late Map<int, RowResult> _rowResults;
  late List<double> _widths;

  @override
  void initState() {
    super.initState();
    _index();
  }

  @override
  void dispose() {
    _h.dispose();
    super.dispose();
  }

  void _index() {
    _cells = {
      for (final r in _s.rows)
        for (final d in r.diffs) (r.row, d.col): (r, d),
    };
    _rowResults = {for (final r in _s.rows) r.row: r};
    final rows = _s.sheet.rows;
    final cols = rows.fold<int>(0, (a, r) => math.max(a, r.length));
    _widths = List.generate(cols, (c) {
      var len = 2;
      for (var r = 0; r < math.min(rows.length, 400); r++) {
        if (c < rows[r].length && rows[r][c].length > len) len = rows[r][c].length;
        final cell = _cells[(r, c)];
        if (cell != null && cell.$2.reference.length > len) len = cell.$2.reference.length;
      }
      return (len * 8.5 + 24).clamp(64.0, 300.0);
    });
  }

  void _refresh() {
    widget.onChanged();
    setState(() => _applied = widget.applied());
  }

  bool _isApplied(RowResult r, CellDiff d) => _applied.contains(cellId(_s, r, d));

  void _setCell(RowResult r, CellDiff d, bool apply) {
    final id = cellId(_s, r, d);
    widget.excluded.remove(id);
    widget.forced.remove(id);
    _applied = widget.applied();
    // إذا الاختيارات أصلاً تسوي المطلوب ما نحفظ شي؛ وإلا نلغيها أو نجبرها
    if (_applied.contains(id) != apply) (apply ? widget.forced : widget.excluded).add(id);
    _refresh();
  }

  /// الخلية تطابق الفلتر الحالي؟
  bool _cellMatches(RowResult rr, CellDiff d) => switch (_show) {
        _Show.all || _Show.diffs => true,
        _Show.applied => _isApplied(rr, d),
        _Show.doubt => d.doubtful || rr.status == RowStatus.conflict,
      };

  /// الأعمدة الظاهرة: بـ«الكل» كلها؛ وبباقي الفلاتر بس الأعمدة الي بيها خلايا تطابق الفلتر،
  /// ويبقى دايماً ت والرقم الإحصائي والرقم الوظيفي والاسم حتى تعرف الشخص.
  List<int> _visibleCols(List<int> rows) {
    final all = [for (var c = 0; c < _widths.length; c++) c];
    if (_show == _Show.all) return all;
    final fr = _s.sheet.frame;
    final keep = <int>{
      for (final f in const ['stat', 'jobno', 'name']) fr.col(f),
      // عمود التسلسل (ت) إذا موجود
      for (var c = 0; c < fr.headers.length; c++)
        if (const {'ت', 'تسلسل', 'التسلسل', 'م'}.contains(fr.headers[c].trim())) c,
    }..remove(-1);
    for (final r in rows) {
      final rr = _rowResults[r];
      if (rr == null) continue;
      for (final d in rr.diffs) {
        if (_cellMatches(rr, d)) keep.add(d.col);
      }
    }
    return [for (final c in all) if (keep.contains(c)) c];
  }

  bool _rowShown(int r) {
    final rr = _rowResults[r];
    return switch (_show) {
      _Show.all => true,
      _Show.diffs => rr != null && (rr.diffs.isNotEmpty || rr.status == RowStatus.missing),
      _Show.doubt => rr != null && (rr.status == RowStatus.conflict || rr.diffs.any((d) => _cellMatches(rr, d))),
      _Show.applied => rr != null && rr.diffs.any((d) => _cellMatches(rr, d)),
    };
  }

  List<int> get _visibleRows {
    final rows = _s.sheet.rows;
    final q = _query.trim();
    final header = _s.sheet.frame.headerRow;
    return [
      for (var r = 0; r < rows.length; r++)
        // صفوف العنوان تبقى دايماً فوك
        if (r <= header || (_rowShown(r) && (q.isEmpty || rows[r].any((c) => c.contains(q))))) r,
    ];
  }

  // ─── ألوان الخلية ───
  (Color?, Color?) _colors(RowResult r, CellDiff d, ColorScheme cs) {
    if (_isApplied(r, d)) {
      return (d.spellingOnly ? Colors.yellow.withValues(alpha: 0.18) : Colors.yellow.withValues(alpha: 0.42), Colors.amber.shade700);
    }
    if (d.doubtful || r.status == RowStatus.conflict) return (Colors.orange.withValues(alpha: 0.18), Colors.orange);
    return (const Color(0xFFE3E3E3), const Color(0xFF8A8A8A)); // فرق ما يتصحح
  }

  Future<void> _cellSheet(RowResult r, CellDiff d) async {
    final cs = Theme.of(context).colorScheme;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setS) {
        final on = _isApplied(r, d);
        final why = [
          if (d.doubtful) 'القراءة من الصورة مشكوك بيها (فرق حرف أو حرفين، أو القراءتين اختلفن)',
          if (d.fileMore) 'الملف أكمل من المرجع (التصحيح يقصّر القيمة)',
          if (d.spellingOnly) 'فرق كتابة بس، والمعنى نفسه',
          if (r.status == RowStatus.conflict && r.note.isNotEmpty) r.note,
          if (_s.fixFields != null && !_s.fixFields!.contains(d.field)) 'هذا الحقل مو مختار للتصحيح بهذا الملف',
        ];
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('${d.label} • ${r.key}', style: Theme.of(ctx).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            _ValueLine(label: 'بالملف', value: d.target, color: cs.error),
            const SizedBox(height: 6),
            _ValueLine(label: 'بالمرجع', value: d.reference, color: Colors.green.shade600),
            for (final w in why)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text('• $w', style: TextStyle(color: cs.onSurfaceVariant)),
              ),
            const SizedBox(height: 12),
            SwitchListTile(
              key: const Key('preview_cell_switch'),
              contentPadding: EdgeInsets.zero,
              value: on,
              title: Text(on ? 'تتصحح من المرجع' : 'تبقى مثل ما هي بالملف'),
              subtitle: const Text('يخص هاي الخلية بس'),
              onChanged: (v) {
                _setCell(r, d, v);
                setS(() {});
              },
            ),
          ]),
        );
      }),
    );
  }

  Future<void> _rowSheet(RowResult r) async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setS) {
        final anyOn = r.diffs.any((d) => _isApplied(r, d));
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('الصف ${r.row + 1} • ${r.key}', style: Theme.of(ctx).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              if (r.note.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(r.note)),
              if (r.diffs.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(r.status == RowStatus.missing ? 'هذا الشخص مو موجود بالمرجع، فما يتصحح.' : 'كل حقوله مطابقة للمرجع.'),
                ),
              Flexible(
                child: ListView(shrinkWrap: true, children: [
                  for (final d in r.diffs)
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: _isApplied(r, d),
                      title: Text(d.label),
                      subtitle: Text('${d.target.isEmpty ? '(فارغ)' : d.target}  ←  ${d.reference}'),
                      onChanged: (v) {
                        _setCell(r, d, v ?? false);
                        setS(() {});
                      },
                    ),
                ]),
              ),
              if (r.diffs.isNotEmpty)
                OutlinedButton.icon(
                  icon: Icon(anyOn ? Icons.block_rounded : Icons.check_rounded),
                  label: Text(anyOn ? 'لا تصحح أي شي لهذا الشخص' : 'صحّح كل حقوله من المرجع'),
                  onPressed: () {
                    for (final d in r.diffs) {
                      _setCell(r, d, !anyOn);
                    }
                    setS(() {});
                  },
                ),
            ]),
          ),
        );
      }),
    );
  }

  static const _gridLine = Color(0xFFD4D4D4);

  /// اسم ملف عربي ينتهي بـ "2.xlsx": نخلي "2.xlsx" قطعة وحدة يسار-يمين حتى ما ينقلب لـ "xlsx.2".
  static String _bidiName(String n) => n.replaceAllMapped(RegExp(r'(\S*\.[A-Za-z0-9]{1,5})$'), (m) => '\u2066${m[1]}\u2069');

  bool get _isWord => _s.file.kind == SourceKind.docx;

  // ─── شكل إكسل: شبكة بيضاء، حروف الأعمدة فوك، أرقام الصفوف، وتبويبات الأوراق جوه ───
  Widget _excelView(Widget Function(int, int) cellBox, Widget Function(int) rowNum, List<int> visible, List<int> cols) {
    final total = _numW + cols.fold<double>(0, (a, c) => a + _widths[c]);
    final sameFile = [
      for (var i = 0; i < _sheets.length; i++)
        if (_sheets[i].file == _s.file) i,
    ];
    Widget colHead(String t, double w) => Container(
          width: w,
          height: 26,
          alignment: Alignment.center,
          decoration: const BoxDecoration(
            color: Color(0xFFF2F2F2),
            border: Border(left: BorderSide(color: Color(0xFFBFBFBF), width: 0.6), bottom: BorderSide(color: Color(0xFFBFBFBF), width: 0.6)),
          ),
          child: Text(t, style: const TextStyle(color: Color(0xFF444444), fontSize: 12)),
        );
    return Container(
      color: Colors.white,
      child: Column(children: [
        // شريط إكسل الأخضر
        Container(
          height: 30,
          color: const Color(0xFF217346),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(children: [
            const Icon(Icons.grid_on_rounded, size: 16, color: Colors.white),
            const SizedBox(width: 8),
            Expanded(
              child: Text(_bidiName(_s.file.name), overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 13)),
            ),
          ]),
        ),
        Expanded(
          child: Scrollbar(
            controller: _h,
            thumbVisibility: true,
            child: SingleChildScrollView(
              controller: _h,
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: total,
                child: Column(children: [
                  Row(children: [
                    colHead('', _numW),
                    for (final c in cols) colHead(colName(_s.sheet.colOffset + c), _widths[c]),
                  ]),
                  Expanded(
                    child: ListView.builder(
                      key: const Key('preview_table'),
                      itemCount: visible.length,
                      itemExtent: _rowH,
                      itemBuilder: (context, i) {
                        final r = visible[i];
                        return Row(children: [
                          rowNum(r),
                          for (final c in cols) cellBox(r, c),
                        ]);
                      },
                    ),
                  ),
                ]),
              ),
            ),
          ),
        ),
        // تبويبات الأوراق مثل إكسل
        Container(
          height: 34,
          decoration: const BoxDecoration(color: Color(0xFFF2F2F2), border: Border(top: BorderSide(color: Color(0xFFBFBFBF)))),
          child: ListView(scrollDirection: Axis.horizontal, children: [
            for (final i in sameFile)
              InkWell(
                onTap: () => setState(() {
                  _sheet = i;
                  _index();
                }),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: i == _sheet ? Colors.white : null,
                    border: i == _sheet ? const Border(bottom: BorderSide(color: Color(0xFF217346), width: 3)) : null,
                  ),
                  child: Text(_sheets[i].sheet.name,
                      style: TextStyle(color: i == _sheet ? const Color(0xFF217346) : Colors.black87, fontWeight: i == _sheet ? FontWeight.w700 : null)),
                ),
              ),
          ]),
        ),
      ]),
    );
  }

  // ─── شكل وورد: صفحة بيضاء بيها فقرات المستند والجداول بخطوطها، والجدول المدقق بخلاياه المظللة ───
  final Map<String, DocxDocument?> _docs = {};
  DocxDocument? get _doc => _docs.putIfAbsent(_s.file.name, () {
        try {
          return parseDocx(_s.file.bytes);
        } catch (_) {
          return null;
        }
      });

  static String _sig(List<List<String>> rows) =>
      [for (final r in rows.take(3)) r.map((c) => normalizeText(c).replaceAll(RegExp(r'\s'), '')).join('|')].join('#');

  Widget _wordView(Widget Function(int, int) cellBox, List<int> visible, List<int> visCols) {
    final doc = _doc;
    final mine = _sig(_s.sheet.rows);
    var placed = false;
    Widget para(DocParagraph p) {
      final t = p.plainText;
      final bold = p.runs.any((r) => r.bold) || p.headingLevel > 0;
      final size = p.runs.map((r) => r.sizePt ?? 0).fold<double>(0, math.max);
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Text(
          t,
          textAlign: switch (p.align) {
            DocAlign.center => TextAlign.center,
            DocAlign.end => TextAlign.end,
            DocAlign.justify => TextAlign.justify,
            _ => TextAlign.start,
          },
          textDirection: (p.rtl ?? startsRtl(t)) ? TextDirection.rtl : TextDirection.ltr,
          style: TextStyle(color: Colors.black, fontWeight: bold ? FontWeight.w700 : null, fontSize: size > 0 ? (size * 1.1).clamp(10, 26).toDouble() : 13),
        ),
      );
    }

    Widget plainTable(DocTable t) => Table(
          border: TableBorder.all(color: Colors.black54, width: 0.7),
          defaultColumnWidth: const IntrinsicColumnWidth(),
          children: [
            for (final r in t.rows)
              TableRow(children: [
                for (var c = 0; c < t.gridCount; c++)
                  Padding(
                    padding: const EdgeInsets.all(4),
                    child: Text(
                      r.where((x) => x.gridStart == c).map((x) => x.plainText).join(),
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.black, fontSize: 12),
                    ),
                  ),
              ]),
          ],
        );

    Widget checkedTable() {
      placed = true;
      return Table(
        key: const Key('preview_table'),
        border: TableBorder.all(color: Colors.black54, width: 0.7),
        defaultColumnWidth: const IntrinsicColumnWidth(),
        defaultVerticalAlignment: TableCellVerticalAlignment.middle,
        children: [
          for (final r in visible)
            TableRow(children: [for (final c in visCols) cellBox(r, c)]),
        ],
      );
    }

    final blocks = <Widget>[];
    for (final b in doc?.blocks ?? const <DocBlock>[]) {
      switch (b) {
        case DocParagraph p:
          blocks.add(para(p));
        case DocTable t:
          final rows = [
            for (final r in t.rows)
              [
                for (var c = 0; c < t.gridCount; c++) r.where((x) => x.gridStart == c).map((x) => x.plainText).join(),
              ],
          ];
          blocks.add(Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: !placed && _sig(rows) == mine ? checkedTable() : plainTable(t),
          ));
      }
    }
    if (!placed) blocks.add(checkedTable()); // ما انطابق: الجدول المدقق بآخر الصفحة

    return Container(
      color: const Color(0xFFE7E9EE),
      child: Scrollbar(
        controller: _h,
        thumbVisibility: true,
        child: SingleChildScrollView(
          controller: _h,
          scrollDirection: Axis.horizontal,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Container(
              constraints: const BoxConstraints(minWidth: 595),
              padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 36),
              decoration: BoxDecoration(
                color: Colors.white,
                boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 8, offset: Offset(0, 2))],
                border: Border.all(color: const Color(0xFFD0D0D0)),
              ),
              child: IntrinsicWidth(
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: blocks),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final rows = _s.sheet.rows;
    final visible = _visibleRows;
    final header = _s.sheet.frame.headerRow;
    final cols = _visibleCols(visible);
    final shownRows = visible.where((r) => r > header).length;
    final count = _applied.length;
    // الهاتف أو شاشة قصيرة: نخفي سطر الشرح (موجود بزر ⓘ) حتى يبقى مكان للجدول
    final compact = MediaQuery.sizeOf(context).height < 760 || MediaQuery.sizeOf(context).width < 600;
    final missing = _s.rows.where((r) => r.status == RowStatus.missing).length;

    Widget cellBox(int r, int c) {
      final raw = c < rows[r].length ? rows[r][c] : '';
      final hit = _cells[(r, c)];
      final isHeader = r <= header;
      var text = raw;
      Color? bg, edge;
      if (hit != null) {
        (bg, edge) = _colors(hit.$1, hit.$2, cs);
        if (_after && _isApplied(hit.$1, hit.$2)) text = hit.$2.reference;
      }
      final box = Container(
        width: _isWord ? null : _widths[c],
        height: _isWord ? null : _rowH,
        constraints: _isWord ? const BoxConstraints(minHeight: 30) : null,
        padding: EdgeInsets.symmetric(horizontal: 6, vertical: _isWord ? 4 : 0),
        alignment: _isWord ? Alignment.center : AlignmentDirectional.centerStart,
        decoration: BoxDecoration(
          color: hit != null ? Color.alphaBlend(bg ?? Colors.transparent, Colors.white) : (isHeader && !_isWord ? const Color(0xFFF2F2F2) : null),
          border: hit != null
              ? Border.all(color: edge ?? _gridLine, width: 1.4)
              : (_isWord ? null : const Border(left: BorderSide(color: _gridLine, width: 0.6), bottom: BorderSide(color: _gridLine, width: 0.6))),
        ),
        child: Text(
          text,
          maxLines: _isWord ? null : 2,
          overflow: _isWord ? null : TextOverflow.ellipsis,
          textAlign: _isWord ? TextAlign.center : null,
          textDirection: startsRtl(text) ? TextDirection.rtl : TextDirection.ltr,
          style: TextStyle(
            color: Colors.black,
            fontSize: _isWord ? 12 : 13,
            fontWeight: isHeader ? FontWeight.w700 : null,
            decoration: hit != null && !_after && _isApplied(hit.$1, hit.$2) ? TextDecoration.lineThrough : null,
          ),
        ),
      );
      if (hit == null) {
        // بالوورد ماكو عمود أرقام صفوف: الضغط على أي خلية بالصف يعرض الشخص كامل
        final rr = _rowResults[r];
        return rr == null ? box : InkWell(onTap: () => _rowSheet(rr), child: box);
      }
      return InkWell(onTap: () => _cellSheet(hit.$1, hit.$2), onLongPress: () => _rowSheet(hit.$1), child: box);
    }

    Widget rowNum(int r) {
      final rr = _rowResults[r];
      final color = switch (rr?.status) {
        RowStatus.missing => const Color(0xFFF4B4B4),
        RowStatus.conflict => const Color(0xFFFAD7A8),
        RowStatus.diff => const Color(0xFFFFF1A8),
        RowStatus.match => const Color(0xFFD5EDD9),
        _ => const Color(0xFFF2F2F2),
      };
      final box = Container(
        width: _numW,
        height: _rowH,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: color, border: const Border(left: BorderSide(color: Color(0xFFBFBFBF), width: 0.6), bottom: BorderSide(color: Color(0xFFBFBFBF), width: 0.6))),
        child: Text('${r + 1}', style: const TextStyle(color: Color(0xFF444444), fontWeight: FontWeight.w600, fontSize: 12)),
      );
      return rr == null ? box : InkWell(onTap: () => _rowSheet(rr), child: box);
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(MediaQuery.sizeOf(context).width < 400 ? 'المعاينة' : 'معاينة الملف'),
        actions: [
          IconButton(
            tooltip: 'شلون أستخدمها',
            icon: const Icon(Icons.info_outline_rounded),
            onPressed: () => showDialog<void>(
              context: context,
              builder: (ctx) => AlertDialog(
                title: const Text('المعاينة'),
                content: const Text('• اضغط خلية مظللة: تشوف الملف والمرجع، وتلغي تصحيحها أو تضيفه.\n'
                    '• اضغط رقم الصف (بالوورد: أي خلية بالصف): تشوف الشخص كامل وتلغي كل تصحيحاته.\n'
                    '• «المختلفة بس»، «الي تتصحح»، «المشكوك بيها»: تفرز الصفوف والأعمدة، ويبقى ت والرقم والاسم.\n'
                    '• «قبل / بعد»: ملفك مثل ما هو، أو بعد التصحيح.'),
                actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('تمام'))],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 8),
            child: SegmentedButton<bool>(
              key: const Key('preview_before_after'),
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: false, label: Text('قبل')),
                ButtonSegment(value: true, label: Text('بعد')),
              ],
              selected: {_after},
              onSelectionChanged: (v) => setState(() => _after = v.first),
            ),
          ),
        ],
      ),
      body: Column(children: [
        if (_sheets.length > 1)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: DropdownButtonFormField<int>(
              initialValue: _sheet,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'الملف / الجدول', isDense: true),
              items: [
                for (var i = 0; i < _sheets.length; i++)
                  DropdownMenuItem(value: i, child: Text('${_bidiName(_sheets[i].file.name)} • ${_sheets[i].sheet.name}', overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (v) => setState(() {
                _sheet = v ?? 0;
                _index();
              }),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: TextField(
            decoration: InputDecoration(
              isDense: true,
              prefixIcon: const Icon(Icons.search_rounded),
              hintText: 'ابحث باسم أو رقم...',
              suffixText: _query.isEmpty ? null : '${visible.length - header - 1} صف',
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            ),
            onChanged: (v) => setState(() => _query = v),
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(children: [
            for (final (v, l) in const [
              (_Show.all, 'الكل'),
              (_Show.diffs, 'المختلفة بس'),
              (_Show.applied, 'الي تتصحح'),
              (_Show.doubt, 'المشكوك بيها'),
            ])
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 6),
                child: ChoiceChip(
                  key: Key('preview_filter_${v.name}'),
                  label: Text(_show == v ? '$l ($shownRows)' : l),
                  selected: _show == v,
                  onSelected: (_) => setState(() => _show = v),
                ),
              ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
          child: Wrap(spacing: compact ? 8 : 12, runSpacing: 2, children: [
            _Legend(color: Colors.yellow.withValues(alpha: 0.42), edge: Colors.amber.shade700, text: 'يتصحح'),
            _Legend(color: Colors.orange.withValues(alpha: 0.18), edge: Colors.orange, text: 'مشكوك / يحتاج قرارك'),
            _Legend(color: const Color(0xFFE3E3E3), edge: const Color(0xFF8A8A8A), text: 'مختلف وما يتصحح'),
            _Legend(color: Colors.red.withValues(alpha: 0.35), text: 'رقم الصف: مو بالمرجع'),
          ]),
        ),
        if (!compact)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Text(
              _isWord
                  ? 'اضغط خلية مظللة حتى تشوف الملف والمرجع وتلغي أو تضيف تصحيحها، واضغط أي خلية ثانية بالصف (أو اضغط مطولاً) حتى تشوف الشخص كامل.'
                  : 'اضغط خلية مظللة حتى تشوف الملف والمرجع وتلغي أو تضيف تصحيحها، واضغط رقم الصف حتى تشوف الشخص كامل.',
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
        ),
        const SizedBox(height: 6),
        Expanded(child: _isWord ? _wordView(cellBox, visible, cols) : _excelView(cellBox, rowNum, visible, cols)),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(
                'راح تتغير $count خلية بكل الملفات'
                '${widget.excluded.isEmpty ? '' : ' • لغيت ${widget.excluded.length}'}'
                '${widget.forced.isEmpty ? '' : ' • ضفت ${widget.forced.length}'}'
                '${missing == 0 ? '' : ' • $missing مو بالمرجع'}',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(
                  child: OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('رجوع للنتائج')),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: FilledButton.icon(
                    key: const Key('preview_apply'),
                    icon: const Icon(Icons.done_all_rounded),
                    label: Text(widget.applyLabel),
                    onPressed: () async {
                      Navigator.pop(context);
                      await widget.onApply();
                    },
                  ),
                ),
              ]),
            ]),
          ),
        ),
      ]),
    );
  }
}

class _ValueLine extends StatelessWidget {
  const _ValueLine({required this.label, required this.value, required this.color});
  final String label, value;
  final Color color;

  @override
  Widget build(BuildContext context) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: 64, child: Text('$label:', style: const TextStyle(fontWeight: FontWeight.w600))),
        Expanded(child: SelectableText(value.isEmpty ? '(فارغ)' : value, style: TextStyle(color: color, fontSize: 16))),
      ]);
}

class _Legend extends StatelessWidget {
  const _Legend({required this.color, this.edge, required this.text});
  final Color color;
  final Color? edge;
  final String text;

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: 14,
          height: 14,
          decoration: BoxDecoration(color: color, border: edge == null ? null : Border.all(color: edge!, width: 1.2), borderRadius: BorderRadius.circular(3)),
        ),
        const SizedBox(width: 4),
        Text(text, style: const TextStyle(fontSize: 12)),
      ]);
}
