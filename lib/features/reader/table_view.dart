import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/ooxml/package.dart' show startsRtl;
import '../../core/ooxml/xlsx_parser.dart' show colName;

/// عرض جدول كبير بسرعة: رؤوس أعمدة (A، B...)، أرقام صفوف، بحث، ونسخ خلية بالضغط.
class DataTableView extends StatefulWidget {
  const DataTableView({super.key, required this.rows, this.onEdit, this.edited = const {}});
  final List<List<String>> rows;

  /// إذا موجود: الضغط على خلية يعدلها (بدل النسخ).
  final void Function(int row, int col)? onEdit;

  /// خلايا معدلة تنعرض بلون مميز (row * 100000 + col).
  final Set<int> edited;

  @override
  State<DataTableView> createState() => _DataTableViewState();
}

class _DataTableViewState extends State<DataTableView> {
  final _hScroll = ScrollController();
  String _query = '';
  late List<double> _widths;
  late List<int> _visible; // أرقام الصفوف الظاهرة بعد البحث

  static const _rowH = 40.0;
  static const _numW = 52.0;

  @override
  void initState() {
    super.initState();
    _computeWidths();
    _applyFilter();
  }

  @override
  void didUpdateWidget(covariant DataTableView old) {
    super.didUpdateWidget(old);
    if (old.rows != widget.rows) {
      _computeWidths();
      _applyFilter();
    }
  }

  @override
  void dispose() {
    _hScroll.dispose();
    super.dispose();
  }

  int get _cols => widget.rows.isEmpty ? 0 : widget.rows.first.length;

  void _computeWidths() {
    final sample = math.min(widget.rows.length, 300);
    _widths = List.generate(_cols, (c) {
      var maxLen = 1;
      for (var r = 0; r < sample; r++) {
        final s = widget.rows[r][c];
        final len = s.contains('\n') ? s.split('\n').map((l) => l.length).reduce(math.max) : s.length;
        if (len > maxLen) maxLen = len;
      }
      return (maxLen * 8.5 + 24).clamp(64.0, 320.0);
    });
  }

  void _applyFilter() {
    final q = _query.trim().toLowerCase();
    _visible = [
      for (var r = 0; r < widget.rows.length; r++)
        if (q.isEmpty || widget.rows[r].any((c) => c.toLowerCase().contains(q))) r,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (widget.rows.isEmpty) {
      return const Center(child: Text('الورقة فارغة'));
    }
    final total = _numW + _widths.fold<double>(0, (a, b) => a + b);
    final border = BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.6), width: 0.6);

    Widget cell(String text, double w, {bool header = false, bool mark = false, VoidCallback? onTap}) {
      final child = Container(
        width: w,
        height: _rowH,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        alignment: AlignmentDirectional.centerStart,
        decoration: BoxDecoration(
          color: header ? scheme.surfaceContainerHighest : (mark ? Colors.yellow.withValues(alpha: 0.35) : null),
          border: Border(right: border, bottom: border),
        ),
        child: Text(
          text,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textDirection: startsRtl(text) ? TextDirection.rtl : TextDirection.ltr,
          style: header ? const TextStyle(fontWeight: FontWeight.w700) : null,
        ),
      );
      return onTap == null ? child : InkWell(onTap: onTap, child: child);
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: TextField(
            decoration: InputDecoration(
              isDense: true,
              prefixIcon: const Icon(Icons.search_rounded),
              hintText: 'بحث بالجدول...',
              suffixText: _query.isEmpty ? null : '${_visible.length} صف',
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            ),
            onChanged: (v) => setState(() {
              _query = v;
              _applyFilter();
            }),
          ),
        ),
        Expanded(
          child: Scrollbar(
            controller: _hScroll,
            thumbVisibility: true,
            child: SingleChildScrollView(
              controller: _hScroll,
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: total,
                child: Column(
                  children: [
                    Row(children: [
                      cell('', _numW, header: true),
                      for (var c = 0; c < _cols; c++) cell(colName(c), _widths[c], header: true),
                    ]),
                    Expanded(
                      child: ListView.builder(
                        itemCount: _visible.length,
                        itemExtent: _rowH,
                        itemBuilder: (context, i) {
                          final r = _visible[i];
                          final row = widget.rows[r];
                          return Row(children: [
                            cell('${r + 1}', _numW, header: true),
                            for (var c = 0; c < _cols; c++)
                              cell(row[c], _widths[c], mark: widget.edited.contains(r * 100000 + c), onTap: widget.onEdit != null
                                  ? () => widget.onEdit!(r, c)
                                  : row[c].isEmpty
                                  ? null
                                  : () {
                                      Clipboard.setData(ClipboardData(text: row[c]));
                                      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                                        duration: const Duration(seconds: 1),
                                        content: Text('نُسخت: ${colName(c)}${r + 1}'),
                                      ));
                                    }),
                          ]);
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
