import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/archive/archive_text.dart' show screenDigits;
import '../../core/archive/template_transfer.dart' show TplLine;
import '../../core/errors.dart';
import '../common/output.dart';
import '../common/ui.dart';

/// نص سطر للعرض: بلا كشيدة ولا فراغات متكررة.
String showLine(String t) => t.replaceAll('ـ', '').replaceAll(RegExp(r'\s+'), ' ').trim();

/// معاينة حقيقية: الملف نفسه الذي سيُكتب، وأعلى ورقته، وأول صفوف جدوله.
typedef TransferPreview = ({String file, Uint8List bytes, List<String> lines, List<List<String>> rows});

/// ما اختاره المستخدم: الحقل ← العمود، والحقل ← السطر («» = لا يُنقل)، والاحتفاظ بنسخة من الملفات الحالية.
typedef TransferChoice = ({Map<String, int> cols, Map<String, String> lines, bool keepOld});

/// كل ما تحتاجه شاشة النقل لأي نموذج مرجعي.
class TransferSpec {
  const TransferSpec({
    required this.name,
    this.fields = const {},
    this.heads = const [],
    this.cols = const {},
    this.headFields = const {},
    this.lines = const [],
    this.lineMap = const {},
    this.now = const {},
    this.samples = const {},
    this.canKeep = false,
    this.editing = false,
    required this.preview,
  });
  final String name;

  /// حقول الجدول وعناوين أعمدة النموذج الجديد وربطها المقترح.
  final Map<String, String> fields;
  final List<String> heads;
  final Map<String, int> cols;

  /// حقول أعلى الورقة وأسطر النموذج الجديد وربطها المقترح.
  final Map<String, String> headFields;
  final List<TplLine> lines;
  final Map<String, String> lineMap;

  /// مكان الحقل في النموذج الحالي (عنوان عموده أو سطره). غير موجود = ليس فيه.
  final Map<String, String> now;

  /// مثال من وثائق الأرشيف نفسها.
  final Map<String, String> samples;

  /// توجد ملفات مكتوبة بالنموذج الحالي يمكن الاحتفاظ بنسخة منها.
  final bool canKeep;

  /// تعديل نقل النموذج الحالي نفسه (بلا تغيير الملف).
  final bool editing;
  final TransferPreview Function(Map<String, int> cols, Map<String, String> lines) preview;
}

/// نقل محتوى النموذج الحالي إلى نموذج جديد: لكل حقل يختار المستخدم العمود أو السطر، أو لا يُنقل.
class TemplateTransferScreen extends StatefulWidget {
  const TemplateTransferScreen({super.key, required this.spec});
  final TransferSpec spec;
  @override
  State<TemplateTransferScreen> createState() => _TemplateTransferScreenState();
}

class _TemplateTransferScreenState extends State<TemplateTransferScreen> {
  TransferSpec get x => widget.spec;
  late Map<String, int> cols = _startCols();
  late Map<String, String> lines = _startLines();
  bool _keep = true;

  Map<String, int> _startCols() => {for (final f in x.fields.keys) f: (x.cols[f] ?? -1) < x.heads.length ? x.cols[f] ?? -1 : -1};
  Map<String, String> _startLines() {
    final known = {for (final l in x.lines) l.key};
    return {for (final f in x.headFields.keys) f: known.contains(x.lineMap[f]) ? x.lineMap[f]! : ''};
  }

  /// نُقل بصيغة أخرى: اسم الإضبارة وحده بدل اسمها ورقمها، والوحدة بلا قسم.
  static const _covers = {'h.folder': 'h.folderName', 'h.unit': 'h.ownUnit'};

  /// حقول في النموذج الحالي لا مكان لها في الجديد.
  List<String> get _left => [
        for (final e in x.fields.entries)
          if (x.now.containsKey(e.key) && cols[e.key]! < 0) e.value,
        for (final e in x.headFields.entries)
          if (x.now.containsKey(e.key) && lines[e.key]!.isEmpty && (lines[_covers[e.key]] ?? '').isEmpty) e.value,
      ];
  bool get _empty => cols.values.every((c) => c < 0) && (x.fields.isNotEmpty || lines.values.every((l) => l.isEmpty));

  Map<String, int> get _cols => {for (final e in cols.entries) if (e.value >= 0) e.key: e.value};

  void _preview() {
    TransferPreview p;
    try {
      p = x.preview(_cols, {...lines});
    } catch (e) {
      (ScaffoldMessenger.of(context)..hideCurrentSnackBar()).showSnackBar(SnackBar(content: Text('تعذّرت المعاينة: ${friendlyError(e)}')));
      return;
    }
    Navigator.push(context, MaterialPageRoute<void>(builder: (_) => _PreviewScreen(p)));
  }

  String _colName(int i) => '${screenDigits('${i + 1}')}: ${x.heads[i].trim().isEmpty ? '(بلا عنوان)' : x.heads[i].replaceAll(RegExp(r'\s+'), ' ').trim()}';

  Widget _row(String field, String label, Widget pick, {String with_ = '', required bool on}) {
    final tt = Theme.of(context).textTheme, cs = Theme.of(context).colorScheme;
    final sample = (x.samples[field] ?? '').trim(), now = x.now[field];
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsetsDirectional.only(top: 12, end: 8),
        child: Icon(on ? Icons.check_circle_rounded : Icons.remove_circle_outline_rounded, size: 20, color: on ? cs.primary : cs.outline),
      ),
      Expanded(
        flex: 5,
        child: Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
            if (sample.isNotEmpty) Text('مثال: $sample', maxLines: 2, overflow: TextOverflow.ellipsis, style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            if (now != null && !x.editing)
              Text('في الحالي: $now', maxLines: 1, overflow: TextOverflow.ellipsis, style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
          ]),
        ),
      ),
      const SizedBox(width: 8),
      Expanded(
        flex: 6,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          pick,
          if (with_.isNotEmpty) Text('يُكتب معه: $with_', style: tt.bodySmall?.copyWith(color: cs.primary)),
        ]),
      ),
    ]);
  }

  Widget _pick<T>(String field, T value, T none, List<(T, String)> to, ValueChanged<T> set) => DropdownButton<T>(
        key: Key('archive_map_$field'),
        isExpanded: true,
        value: value,
        itemHeight: null,
        selectedItemBuilder: (_) => [
          for (final t in ['لا يُنقل', for (final e in to) e.$2])
            Align(alignment: AlignmentDirectional.centerStart, child: Text(t, maxLines: 1, overflow: TextOverflow.ellipsis)),
        ],
        items: [
          DropdownMenuItem(value: none, child: const Text('لا يُنقل')),
          for (final (v, t) in to)
            DropdownMenuItem(value: v, child: Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(t, maxLines: 2, overflow: TextOverflow.ellipsis))),
        ],
        onChanged: (v) => setState(() => set(v ?? none)),
      );

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, left = _left;
    final colItems = [for (var i = 0; i < x.heads.length; i++) (i, 'عمود ${_colName(i)}')];
    final lineItems = [for (final l in x.lines) (l.key, showLine(l.text))];
    String mates<T>(Map<String, T> m, Map<String, String> names, String f, bool used) =>
        used ? [for (final e in m.entries) if (e.key != f && e.value == m[f]) names[e.key]!].join('، ') : '';
    return Scaffold(
      appBar: AppBar(
        title: Text(x.editing ? 'تعديل النقل' : 'نقل المحتوى إلى النموذج الجديد'),
        actions: [
          IconButton(
            key: const Key('archive_map_suggest'),
            tooltip: 'إعادة الاقتراح',
            icon: const Icon(Icons.auto_fix_high_rounded),
            onPressed: () => setState(() {
              cols = _startCols();
              lines = _startLines();
            }),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 24), children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('«${x.name}»', style: const TextStyle(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 6),
                  const Text('اختر لكل معلومة مكانها في النموذج، أو «لا يُنقل» لما لا تحتاجه. وثائقك محفوظة كلها في الأرشيف: ما لا يُنقل يبقى فيه ويمكنك نقله لاحقاً من «تعديل النقل».',
                      style: TextStyle(height: 1.6)),
                ]),
              ),
            ),
            if (x.fields.isNotEmpty)
              FormGroup(
                title: 'أعمدة الجدول',
                icon: Icons.view_column_rounded,
                subtitle: 'تُكتب في كل صف. ويمكن وضع معلومتين في عمود واحد، مثل اسم الإضبارة ورقمها.',
                children: [
                  for (final e in x.fields.entries)
                    _row(e.key, e.value, _pick<int>(e.key, cols[e.key]!, -1, colItems, (v) => cols[e.key] = v),
                        with_: mates(cols, x.fields, e.key, cols[e.key]! >= 0), on: cols[e.key]! >= 0),
                ],
              ),
            if (x.headFields.isNotEmpty)
              FormGroup(
                title: x.fields.isEmpty ? 'أسطر الورقة' : 'أعلى الورقة',
                icon: Icons.short_text_rounded,
                subtitle: x.lines.isEmpty ? 'لا توجد أسطر مكتوبة خارج الجدول في هذا النموذج.' : 'تُكتب مرة واحدة في الورقة، في السطر الذي تختاره.',
                children: [
                  if (x.lines.isNotEmpty)
                    for (final e in x.headFields.entries)
                      _row(e.key, e.value, _pick<String>(e.key, lines[e.key]!, '', lineItems, (v) => lines[e.key] = v),
                          with_: mates(lines, x.headFields, e.key, lines[e.key]!.isNotEmpty), on: lines[e.key]!.isNotEmpty),
                ],
              ),
          ]),
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 900),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (_empty)
                  Text('اختر مكاناً لمعلومة واحدة على الأقل', style: TextStyle(color: cs.error, fontWeight: FontWeight.w700))
                else if (left.isNotEmpty)
                  Text('موجود في النموذج الحالي ولن يُنقل: ${left.join('، ')}',
                      key: const Key('archive_map_left'), maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(color: cs.error, fontWeight: FontWeight.w700)),
                if (x.canKeep)
                  CheckboxListTile(
                    key: const Key('archive_map_keep'),
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: _keep,
                    onChanged: (v) => setState(() => _keep = v ?? true),
                    title: const Text('احتفظ بنسخة من الملفات الحالية كما هي'),
                  ),
                const SizedBox(height: 4),
                Row(children: [
                  Expanded(
                      child: OutlinedButton.icon(
                          key: const Key('archive_map_preview'), icon: const Icon(Icons.visibility_rounded, size: 18), label: const Text('معاينة'), onPressed: _empty ? null : _preview)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      key: const Key('archive_map_ok'),
                      icon: const Icon(Icons.check_rounded, size: 18),
                      label: Text(x.editing ? 'حفظ' : 'اعتماد ونقل'),
                      onPressed: _empty ? null : () => Navigator.pop<TransferChoice>(context, (cols: _cols, lines: {...lines}, keepOld: x.canKeep && _keep)),
                    ),
                  ),
                ]),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

class _PreviewScreen extends StatelessWidget {
  const _PreviewScreen(this.p);
  final TransferPreview p;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final n = p.rows.fold<int>(0, (a, r) => r.length > a ? r.length : a);
    // أعمدة فارغة كلها في آخر الجدول لا تُعرض
    var last = n;
    while (last > 0 && p.rows.every((r) => r.length < last || r[last - 1].trim().isEmpty)) {
      last--;
    }
    double width(int c) {
      final long = p.rows.fold<int>(0, (a, r) => c < r.length && r[c].length > a ? r[c].length : a);
      return (long * 7.5 + 20).clamp(48, 190).toDouble();
    }

    return Scaffold(
      appBar: AppBar(title: const Text('معاينة النموذج بعد النقل')),
      body: ListView(padding: const EdgeInsets.all(12), children: [
        if (p.lines.isNotEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                for (final l in p.lines) Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: Text(showLine(l))),
              ]),
            ),
          ),
        if (last > 0)
          Card(
            clipBehavior: Clip.antiAlias,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Table(
                key: const Key('archive_map_preview_table'),
                border: TableBorder.all(color: cs.outlineVariant),
                columnWidths: {for (var c = 0; c < last; c++) c: FixedColumnWidth(width(c))},
                children: [
                  for (var r = 0; r < p.rows.length; r++)
                    TableRow(decoration: r == 0 ? BoxDecoration(color: cs.primaryContainer) : null, children: [
                      for (var c = 0; c < last; c++)
                        Padding(
                          padding: const EdgeInsets.all(6),
                          child: Text(c < p.rows[r].length ? p.rows[r][c] : '',
                              textAlign: TextAlign.center,
                              style: r == 0 ? TextStyle(fontWeight: FontWeight.w800, color: cs.onPrimaryContainer) : null),
                        ),
                    ]),
                ],
              ),
            ),
          ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          key: const Key('archive_map_preview_open'),
          icon: const Icon(Icons.open_in_new_rounded, size: 18),
          label: const Text('افتح الملف كاملاً (بتنسيقه)'),
          onPressed: () => deliverOutputs(context, [(p.file, p.bytes)], title: 'معاينة النموذج'),
        ),
      ]),
    );
  }
}
