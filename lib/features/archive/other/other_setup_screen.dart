import 'package:flutter/material.dart';

import '../../../core/ar_text.dart';
import '../../../core/archive/other/other_analyze.dart';
import '../../../core/archive/other/other_forms.dart';
import '../../../core/errors.dart';
import '../../common/actions_ui.dart';
import '../../common/pick.dart' show disposeSoon;
import '../../common/ui.dart';
import 'other_ui.dart';

/// مراجعة ما فهمه البرنامج من النموذج قبل اعتماده، أو تعديل خانات نموذج موجود ([form]):
/// الأسماء والأنواع والترتيب، والمطلوب والمخفي، والقوائم، وما يُكتب وحده.
class OtherSetupScreen extends StatefulWidget {
  const OtherSetupScreen({super.key, this.draft, this.form, this.fileName = ''});
  final OtherDraft? draft;
  final OtherForm? form;
  final String fileName;
  @override
  State<OtherSetupScreen> createState() => _OtherSetupScreenState();
}

class _OtherSetupScreenState extends State<OtherSetupScreen> {
  late OtherDraft? _d = widget.draft;
  late final _name = TextEditingController(text: widget.form?.name ?? widget.draft!.name);
  late List<OtherField> _f = [for (final x in widget.form?.fields ?? widget.draft!.fields) x.copy()];
  late final List<(int, String)> _sheets = widget.draft == null ? const [] : otherSheets(widget.draft!.bytes);
  final _past = <List<OtherField>>[];
  bool _take = true, _touched = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _say(String m) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(m)));

  void _change(VoidCallback f) => setState(() {
        _past.add([for (final x in _f) x.copy()]);
        _touched = true;
        f();
      });

  void _again({bool? table, int? sheet}) {
    try {
      final d = analyzeOther(widget.fileName, widget.draft!.bytes, asTable: table ?? (sheet == null ? null : _d!.table ? null : false), sheet: sheet);
      setState(() {
        _d = d;
        _f = [for (final x in d.fields) x.copy()];
        _past.clear();
      });
    } catch (e) {
      _say(friendlyError(e));
    }
  }

  Future<void> _edit(OtherField f) async {
    final title = TextEditingController(text: f.title), preset = TextEditingController(text: f.preset), options = TextEditingController(text: f.options.join('\n'));
    var type = f.type, required = f.required;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          scrollable: true,
          title: const Text('تعديل الخانة'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            TextField(key: const Key('other_field_title'), controller: title, decoration: InputDecoration(labelText: 'اسم الخانة', helperText: f.original.isEmpty || f.original == title.text ? null : 'في النموذج: ${f.original}')),
            const SizedBox(height: 14),
            const Text('نوعها', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Wrap(spacing: 7, runSpacing: 6, children: [
              for (final t in OtherType.values)
                if (t != OtherType.seq || f.col >= 0)
                  ChoiceChip(key: Key('other_type_${t.name}'), label: Text(t.label), selected: type == t, onSelected: (_) => set(() => type = t)),
            ]),
            if (type == OtherType.choice) ...[
              const SizedBox(height: 14),
              TextField(key: const Key('other_field_options'), controller: options, minLines: 3, maxLines: 8, decoration: const InputDecoration(labelText: 'الاختيارات: كل واحد في سطر')),
            ],
            if (type != OtherType.seq) ...[
              const SizedBox(height: 14),
              TextField(key: const Key('other_field_preset'), controller: preset, decoration: const InputDecoration(labelText: 'يُكتب وحده إذا تُركت فارغة (اختياري)')),
              if (!f.head) SwitchListTile(key: const Key('other_field_required'), contentPadding: EdgeInsets.zero, title: const Text('مطلوبة'), value: required, onChanged: (v) => set(() => required = v)),
            ],
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
            FilledButton(key: const Key('other_field_ok'), onPressed: () => Navigator.pop(ctx, true), child: const Text('تم')),
          ],
        ),
      ),
    );
    final o = [for (final x in options.text.split('\n')) if (x.trim().isNotEmpty) x.trim()], n = title.text.trim(), p = preset.text.trim();
    for (final c in [title, preset, options]) {
      disposeSoon(c);
    }
    if (ok != true || !mounted) return;
    if (type == OtherType.choice && o.length < 2) return _say('اكتب اختيارين على الأقل، أو غيّر النوع');
    _change(() {
      f
        ..title = n.isEmpty ? f.title : n
        ..type = type
        ..required = required && type != OtherType.seq
        ..preset = p
        ..options = type == OtherType.choice ? o.toSet().toList() : [];
    });
  }

  Future<bool> _leave() async =>
      !_touched ||
      await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('خروج بلا حفظ؟'),
              content: const Text('تعديلاتك على الخانات لم تُعتمد بعد.'),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('خروج')),
                FilledButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('أكمل')),
              ],
            ),
          ) ==
          true;

  void _ok() {
    final n = _name.text.trim();
    if (n.isEmpty) return _say('اكتب اسم النموذج');
    if (!_f.any((x) => !x.hidden && !x.head && x.type != OtherType.seq)) return _say('أبقِ خانة واحدة على الأقل للإملاء');
    if (widget.form != null) return Navigator.pop(context, (n, _f));
    final d = _d!;
    Navigator.pop(
      context,
      (
        OtherDraft(name: n, bytes: d.bytes, word: d.word, table: d.table, sheet: d.sheet, headerRow: d.headerRow, rows: d.rows, fields: _f, existing: d.existing, head: d.head, notes: d.notes),
        _take,
      ),
    );
  }

  Widget _row(OtherField f, int i) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      key: ValueKey('other_field_${f.id}'),
      margin: const EdgeInsets.only(bottom: 7),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        contentPadding: const EdgeInsetsDirectional.fromSTEB(12, 2, 4, 2),
        enabled: !f.hidden,
        leading: Icon(otherIcon(f.type), color: f.hidden ? null : cs.primary),
        title: Text(f.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w700, decoration: f.hidden ? TextDecoration.lineThrough : null)),
        subtitle: Text([
          f.type.label,
          if (f.required) 'مطلوبة',
          if (f.options.isNotEmpty) f.options.take(4).join('، ') + (f.options.length > 4 ? '…' : ''),
          if (f.preset.isNotEmpty) 'وحدها: ${f.preset}',
          if (f.hidden) 'مخفية',
        ].join(' • '), maxLines: 2, overflow: TextOverflow.ellipsis),
        onTap: f.hidden ? null : () => _edit(f),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          IconButton(
            key: Key('other_hide_${f.id}'),
            tooltip: f.hidden ? 'إظهار' : 'إخفاء (تبقى فارغة في النموذج)',
            icon: Icon(f.hidden ? Icons.visibility_off_rounded : Icons.visibility_rounded),
            onPressed: () => _change(() => f.hidden = !f.hidden),
          ),
          ReorderableDragStartListener(index: i, child: const Padding(padding: EdgeInsets.all(12), child: Icon(Icons.drag_indicator_rounded))),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final d = _d, cs = Theme.of(context).colorScheme, inputs = [for (final x in _f) if (!x.head) x], heads = [for (final x in _f) if (x.head) x];
    void move(List<OtherField> part, int a, int b) => _change(() {
          final x = part.removeAt(a);
          part.insert(b > a ? b - 1 : b, x);
          _f = identical(part, inputs) ? [...part, ...heads] : [...inputs, ...part];
        });
    Widget list(List<OtherField> part) => ReorderableListView(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          // ignore: deprecated_member_use
          onReorder: (a, b) => move(part, a, b),
          children: [for (final (i, x) in part.indexed) _row(x, i)],
        );
    return PopScope(
      canPop: !_touched,
      onPopInvokedWithResult: (done, _) async {
        if (done || !await _leave() || !context.mounted) return;
        setState(() => _touched = false);
        WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? Navigator.of(this.context).maybePop() : null);
      },
      child: Scaffold(
        appBar: AppBar(title: Text(widget.form == null ? 'مراجعة النموذج' : 'خانات النموذج'), actions: [
          OnBar(
            child: IconButton(
              key: const Key('other_setup_undo'),
              tooltip: 'تراجع',
              icon: const Icon(Icons.undo_rounded),
              onPressed: _past.isEmpty ? null : () => setState(() => _f = _past.removeLast()),
            ),
          ),
        ]),
        bottomNavigationBar: SaveBar(
          button: FilledButton.icon(key: const Key('other_setup_ok'), style: saveFilled(context), icon: const Icon(Icons.check_rounded), label: Text(widget.form == null ? 'اعتماد النموذج' : 'حفظ الخانات'), onPressed: _ok),
        ),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 24), children: [
              FormGroup(title: 'النموذج', icon: Icons.dynamic_form_rounded, children: [
                TextField(key: const Key('other_name'), controller: _name, decoration: const InputDecoration(labelText: 'اسم النموذج'), onChanged: (_) => _touched ? null : setState(() => _touched = true)),
                if (d != null) ...[
                  SegmentedButton<bool>(
                    key: const Key('other_kind'),
                    segments: const [
                      ButtonSegment(value: true, icon: Icon(Icons.table_rows_rounded), label: Text('جدول: كل إدخال صف')),
                      ButtonSegment(value: false, icon: Icon(Icons.description_rounded), label: Text('استمارة: كل إدخال ورقة')),
                    ],
                    selected: {d.table},
                    onSelectionChanged: (v) => _again(table: v.first, sheet: d.sheet),
                  ),
                  if (_sheets.length > 1)
                    DropdownButtonFormField<int>(
                      key: const Key('other_sheet'),
                      isExpanded: true,
                      initialValue: d.sheet,
                      decoration: InputDecoration(labelText: d.word ? 'الجدول' : 'الورقة'),
                      items: [for (final (i, n) in _sheets) DropdownMenuItem(value: i, child: Text(n, maxLines: 1, overflow: TextOverflow.ellipsis))],
                      onChanged: (v) => v == null ? null : _again(sheet: v),
                    ),
                  if (d.existing.isNotEmpty)
                    SwitchListTile(
                      key: const Key('other_take'),
                      contentPadding: EdgeInsets.zero,
                      title: Text('في النموذج ${counted(d.existing.length, 'سطر', adj: 'مكتوب')}'),
                      subtitle: Text(_take ? 'تدخل مع النموذج وتُعدَّل كغيرها' : 'يبدأ النموذج فارغاً (ملفك الأصلي لا يتغير)'),
                      value: _take,
                      onChanged: (v) => setState(() => _take = v),
                    ),
                  for (final n in d.notes)
                    Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Icon(Icons.info_outline_rounded, size: 18, color: cs.primary), const SizedBox(width: 7), Expanded(child: Text(n, style: const TextStyle(height: 1.5)))]),
                ],
              ]),
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 12, 6, 8),
                child: Text('${d == null ? '' : 'فهم البرنامج '}${counted(inputs.length, 'خانة')}${d == null ? '' : ': راجعها'}. اضغط الخانة لتعديلها، واسحبها لترتيبها.', key: const Key('other_understood'), style: const TextStyle(fontWeight: FontWeight.w700, height: 1.5)),
              ),
              list(inputs),
              if (heads.isNotEmpty) ...[
                const Padding(
                  padding: EdgeInsets.fromLTRB(6, 12, 6, 8),
                  child: Text('خارج الجدول: تُملأ مرة واحدة للنموذج كله', style: TextStyle(fontWeight: FontWeight.w700, height: 1.5)),
                ),
                list(heads),
              ],
            ]),
          ),
        ),
      ),
    );
  }
}
