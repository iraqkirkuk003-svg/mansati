import 'package:flutter/material.dart';

import '../../core/archive/archive_text.dart' show showNumber;
import '../../core/excel/excel_build.dart';
import '../../core/excel/excel_ops.dart' show AggFn, AggText;
import '../../core/excel/formula_refs.dart';
import '../common/output.dart';
import '../../core/ar_text.dart';
import '../common/ui.dart' show OnBar;

/// جدول إكسل جديد: عناوين وصفوف تكتبها مباشرة، وصف إجمالي بمعادلات حقيقية اختيارياً.
class ExcelNewScreen extends StatefulWidget {
  const ExcelNewScreen({super.key});
  @override
  State<ExcelNewScreen> createState() => _ExcelNewScreenState();
}

class _ExcelNewScreenState extends State<ExcelNewScreen> {
  final _name = TextEditingController(text: 'جدول جديد');
  final _sheet = TextEditingController(text: 'الورقة 1');
  int _rows = 6, _cols = 4;
  List<List<TextEditingController>> _cells = [];
  AggFn? _total;
  final _undo = <List<List<String>>>[];

  @override
  void initState() {
    super.initState();
    _resize();
    const heads = ['الاسم', 'العدد', 'السعر', 'المبلغ'];
    for (var c = 0; c < _cols; c++) {
      _cells[0][c].text = heads[c];
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _sheet.dispose();
    for (final r in _cells) {
      for (final c in r) {
        c.dispose();
      }
    }
    super.dispose();
  }

  void _resize() {
    final old = _cells;
    _cells = [
      for (var r = 0; r < _rows; r++) [for (var c = 0; c < _cols; c++) r < old.length && c < old[r].length ? old[r][c] : TextEditingController()]
    ];
  }

  List<List<String>> get _values => [for (final r in _cells) [for (final c in r) c.text.trim()]];

  void _snap() {
    _undo.add(_values);
    if (_undo.length > 30) _undo.removeAt(0);
  }

  void _restore() {
    final v = _undo.removeLast();
    setState(() {
      _rows = v.length;
      _cols = v.isEmpty ? 1 : v.first.length;
      _resize();
      for (var r = 0; r < _rows; r++) {
        for (var c = 0; c < _cols; c++) {
          _cells[r][c].text = v[r][c];
        }
      }
    });
  }

  Future<void> _save() async {
    final built = composeGridRows(_values, _total);
    if (built == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('اكتب العناوين والبيانات أولاً')));
      return;
    }
    final (rows, bold) = built;
    final bytes = buildStyledXlsx([XBuildSheet(_sheet.text.trim().isEmpty ? 'الورقة 1' : _sheet.text.trim(), rows, boldRows: bold)]);
    await deliverOutputs(context, [('${_name.text.trim().isEmpty ? 'جدول جديد' : _name.text.trim()}.xlsx', bytes)], op: 'إنشاء جدول إكسل', changes: ['${counted(rows.length, 'صف')}']);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('جدول سريع'), actions: [
        OnBar(child: IconButton(key: const Key('xnew_undo'), tooltip: 'تراجع خطوة واحدة', onPressed: _undo.isEmpty ? null : _restore, icon: const Icon(Icons.undo_rounded))),
        IconButton(key: const Key('xnew_save'), tooltip: 'حفظ ملف إكسل', onPressed: _save, icon: const Icon(Icons.save_rounded)),
      ]),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Row(children: [
          Expanded(child: TextField(key: const Key('xnew_name'), controller: _name, decoration: const InputDecoration(labelText: 'اسم الملف'))),
          const SizedBox(width: 10),
          Expanded(child: TextField(controller: _sheet, decoration: const InputDecoration(labelText: 'اسم الورقة'))),
        ]),
        const SizedBox(height: 10),
        Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 4, children: [
          const Text('الصفوف'),
          IconButton(tooltip: 'صف أقل', onPressed: _rows > 2 ? () => setState(() { _snap(); _rows--; _resize(); }) : null, icon: const Icon(Icons.remove_rounded)),
          Text(showNumber('$_rows')),
          IconButton(key: const Key('xnew_row_add'), tooltip: 'صف أكثر', onPressed: _rows < 200 ? () => setState(() { _snap(); _rows++; _resize(); }) : null, icon: const Icon(Icons.add_rounded)),
          const SizedBox(width: 12),
          const Text('الأعمدة'),
          IconButton(tooltip: 'عمود أقل', onPressed: _cols > 1 ? () => setState(() { _snap(); _cols--; _resize(); }) : null, icon: const Icon(Icons.remove_rounded)),
          Text(showNumber('$_cols')),
          IconButton(key: const Key('xnew_col_add'), tooltip: 'عمود أكثر', onPressed: _cols < 26 ? () => setState(() { _snap(); _cols++; _resize(); }) : null, icon: const Icon(Icons.add_rounded)),
        ]),
        const Text('الصف الأول عناوين الأعمدة. الأرقام تُحفظ أرقاماً، وما يبدأ بـ = يُحفظ معادلة (مثل =B2*C2).', style: TextStyle(fontSize: 12.5)),
        const SizedBox(height: 8),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Column(children: [
            for (var r = 0; r < _rows; r++)
              Row(children: [
                SizedBox(width: 28, child: Text(r == 0 ? '' : showNumber('$r'), textAlign: TextAlign.center)),
                for (var c = 0; c < _cols; c++)
                  Padding(
                    padding: const EdgeInsets.all(2),
                    child: SizedBox(
                      width: 130,
                      child: TextField(
                        key: Key('xcell_${r}_$c'),
                        controller: _cells[r][c],
                        style: TextStyle(fontWeight: r == 0 ? FontWeight.w700 : null),
                        decoration: InputDecoration(isDense: true, hintText: r == 0 ? 'عنوان ${colLetters(c)}' : '', filled: r == 0),
                      ),
                    ),
                  ),
              ]),
          ]),
        ),
        const SizedBox(height: 12),
        const Text('صف إجمالي في الأسفل:', style: TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 8, children: [
          ChoiceChip(label: const Text('بدون'), selected: _total == null, onSelected: (_) => setState(() => _total = null)),
          for (final f in AggFn.values) ChoiceChip(key: Key('xnew_total_${f.name}'), label: Text(f.label), selected: _total == f, onSelected: (_) => setState(() => _total = f)),
        ]),
        const SizedBox(height: 18),
        FilledButton.icon(onPressed: _save, icon: const Icon(Icons.save_rounded), label: const Text('حفظ ملف إكسل')),
      ]),
    );
  }
}

/// صفوف الجدول الجديد للحفظ: تُترك الصفوف الفارغة في الآخر، ويُضاف صف إجمالي بمعادلة لكل عمود أغلبه أرقام.
/// ترجع null إذا الجدول فارغ كله.
(List<List<String>>, Set<int>)? composeGridRows(List<List<String>> values, AggFn? totalFn) {
  final rows = [for (final r in values) [...r]];
  while (rows.length > 1 && rows.last.every((x) => x.isEmpty)) {
    rows.removeLast();
  }
  if (rows.every((r) => r.every((x) => x.isEmpty))) return null;
  final cols = rows.first.length;
  final bold = <int>{0};
  if (totalFn != null && rows.length > 1) {
    final total = <String>[];
    var labelDone = false;
    for (var c = 0; c < cols; c++) {
      final data = [for (final r in rows.skip(1)) r[c]].where((x) => x.isNotEmpty).toList();
      final numeric = data.isNotEmpty && data.where((x) => isNumberText(x.replaceAllMapped(RegExp('[٠-٩]'), (m) => '${m[0]!.codeUnitAt(0) - 0x660}'))).length >= data.length * 0.6;
      if (numeric) {
        total.add('=${totalFn.fn}(${rangeRef(1, c, rows.length - 1, c)})');
      } else {
        total.add(labelDone ? '' : totalFn.label);
        labelDone = true;
      }
    }
    bold.add(rows.length);
    rows.add(total);
  }
  return (rows, bold);
}
