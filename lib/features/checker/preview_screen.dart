import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/checker/checker.dart';
import '../../core/ooxml/package.dart' show startsRtl;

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

  bool _rowShown(int r) {
    final rr = _rowResults[r];
    return switch (_show) {
      _Show.all => true,
      _Show.diffs => rr != null && (rr.diffs.isNotEmpty || rr.status == RowStatus.missing),
      _Show.applied => rr != null && rr.diffs.any((d) => _isApplied(rr, d)),
      _Show.doubt => rr != null && rr.diffs.any((d) => d.doubtful),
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
    return (cs.surfaceContainerHighest.withValues(alpha: 0.5), cs.outline); // فرق ما يتصحح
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

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final rows = _s.sheet.rows;
    final visible = _visibleRows;
    final header = _s.sheet.frame.headerRow;
    final border = BorderSide(color: cs.outlineVariant.withValues(alpha: 0.6), width: 0.6);
    final total = _numW + _widths.fold<double>(0, (a, b) => a + b);
    final count = _applied.length;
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
        width: _widths[c],
        height: _rowH,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        alignment: AlignmentDirectional.centerStart,
        decoration: BoxDecoration(
          color: isHeader ? cs.surfaceContainerHighest : bg,
          border: hit != null
              ? Border.all(color: edge ?? cs.outline, width: 1.2)
              : Border(right: border, bottom: border),
        ),
        child: Text(
          text,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textDirection: startsRtl(text) ? TextDirection.rtl : TextDirection.ltr,
          style: TextStyle(
            fontSize: 13,
            fontWeight: isHeader ? FontWeight.w700 : null,
            decoration: hit != null && !_after && _isApplied(hit.$1, hit.$2) ? TextDecoration.lineThrough : null,
          ),
        ),
      );
      if (hit == null) return box;
      return InkWell(onTap: () => _cellSheet(hit.$1, hit.$2), child: box);
    }

    Widget rowNum(int r) {
      final rr = _rowResults[r];
      final color = switch (rr?.status) {
        RowStatus.missing => Colors.red.withValues(alpha: 0.35),
        RowStatus.conflict => Colors.orange.withValues(alpha: 0.30),
        RowStatus.diff => Colors.yellow.withValues(alpha: 0.30),
        RowStatus.match => Colors.green.withValues(alpha: 0.18),
        _ => cs.surfaceContainerHighest,
      };
      final box = Container(
        width: _numW,
        height: _rowH,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: color, border: Border(right: border, bottom: border)),
        child: Text('${r + 1}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
      );
      return rr == null ? box : InkWell(onTap: () => _rowSheet(rr), child: box);
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('معاينة الملف'),
        actions: [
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
                  DropdownMenuItem(value: i, child: Text('${_sheets[i].file.name} • ${_sheets[i].sheet.name}', overflow: TextOverflow.ellipsis)),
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
                child: ChoiceChip(label: Text(l), selected: _show == v, onSelected: (_) => setState(() => _show = v)),
              ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
          child: Wrap(spacing: 12, runSpacing: 4, children: [
            _Legend(color: Colors.yellow.withValues(alpha: 0.42), edge: Colors.amber.shade700, text: 'يتصحح'),
            _Legend(color: Colors.orange.withValues(alpha: 0.18), edge: Colors.orange, text: 'مشكوك / يحتاج قرارك'),
            _Legend(color: cs.surfaceContainerHighest.withValues(alpha: 0.5), edge: cs.outline, text: 'مختلف وما يتصحح'),
            _Legend(color: Colors.red.withValues(alpha: 0.35), text: 'رقم الصف: مو بالمرجع'),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Text('اضغط خلية مظللة حتى تشوف الملف والمرجع وتلغي أو تضيف تصحيحها، واضغط رقم الصف حتى تشوف الشخص كامل.',
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
        ),
        const SizedBox(height: 6),
        Expanded(
          child: Scrollbar(
            controller: _h,
            thumbVisibility: true,
            child: SingleChildScrollView(
              controller: _h,
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: total,
                child: ListView.builder(
                  key: const Key('preview_table'),
                  itemCount: visible.length,
                  itemExtent: _rowH,
                  itemBuilder: (context, i) {
                    final r = visible[i];
                    return Row(children: [
                      rowNum(r),
                      for (var c = 0; c < _widths.length; c++) cellBox(r, c),
                    ]);
                  },
                ),
              ),
            ),
          ),
        ),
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
