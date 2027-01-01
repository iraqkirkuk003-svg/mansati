import 'package:flutter/material.dart';

import '../../core/ar_text.dart';
import '../../core/archive/archive_excel.dart' show TemplateReach;
import '../../core/archive/archive_index.dart' show compareFolderNumbers;
import '../../core/archive/archive_store.dart';
import '../../core/archive/archive_text.dart';
import '../../core/archive/folder_refs.dart';
import '../../core/archive/refs_compare.dart';
import '../common/pick.dart' show runWithProgress;
import '../common/hint.dart';
import '../common/ui.dart';
import 'archive_ctx.dart';
import 'new_folder_fields.dart' show FolderNumberFormatter;

Color refDiffColor(RefDiff d, ColorScheme cs) => switch (d) {
      RefDiff.add => Colors.green.shade600,
      RefDiff.name || RefDiff.number || RefDiff.section => Colors.orange.shade700,
      RefDiff.same => cs.outline,
      RefDiff.onlyHere => Colors.purple.shade400,
    };

/// مقارنة مرجعي بمرجع آخر (مشروع، جهاز، سنة، يوم سابق، ملف): يُؤخذ المحدد فقط، بعد تعديله إذا أراد.
/// يرجع ملخص ما أُخذ، أو null إذا لم يتغير شيء.
class RefsCompareScreen extends StatefulWidget {
  const RefsCompareScreen({super.key, required this.ctx, required this.source, this.items = const [], this.takeNames = false});
  final ArchiveCtx ctx;
  final RefSource source;
  final List<RefItem> items;

  /// الأسماء المختلفة محددة من البداية (ملف راجعه المستخدم قبل لحظات).
  final bool takeNames;
  @override
  State<RefsCompareScreen> createState() => _RefsCompareScreenState();
}

class _RefsCompareScreenState extends State<RefsCompareScreen> {
  ArchiveStore get s => widget.ctx.store;
  late final _mine = folderRefsOf(s);
  late final List<RefRow> _rows = compareRefs(_mine, widget.source.refs, takeNames: widget.takeNames);
  late final _show = {...RefDiff.values}..remove(RefDiff.same);
  final _years = <String>{}, _closed = <String>{};
  var _reach = TemplateReach.nextYears;
  String? _error;

  int _count(RefDiff d) => _rows.where((r) => r.status == d).length;
  Iterable<RefRow> get _taken => _rows.where((r) => r.take);
  int get _picked => _taken.length + widget.items.where((x) => x.take).length;

  /// الأقسام بترتيب ظهورها، وأضابيرها المعروضة بترتيب أرقامها.
  List<(String, List<RefRow>)> get _groups {
    final out = <String, (String, List<RefRow>)>{};
    for (final r in _rows) {
      if (!_show.contains(r.status)) continue;
      (out[arabicKey(r.section)] ??= (r.section, [])).$2.add(r);
    }
    for (final g in out.values) {
      g.$2.sort((a, b) => compareFolderNumbers(a.number, b.number));
    }
    return out.values.toList();
  }

  void _pick(Iterable<RefRow> rows, bool v) => setState(() {
        _error = null;
        for (final r in rows) {
          if (r.status != RefDiff.same) r.take = v;
        }
      });

  Future<void> _edit(RefRow r) async {
    final name = TextEditingController(text: r.name), number = TextEditingController(text: showNumber(r.number));
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تعديل قبل الأخذ'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(key: const Key('refs_edit_name'), controller: name, decoration: const InputDecoration(labelText: 'اسم الإضبارة')),
            const SizedBox(height: 10),
            TextField(key: const Key('refs_edit_number'), controller: number, textAlign: TextAlign.center, inputFormatters: [FolderNumberFormatter()], decoration: const InputDecoration(labelText: 'الرقم')),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(key: const Key('refs_edit_ok'), onPressed: () => Navigator.pop(ctx, true), child: const Text('حفظ')),
        ],
      ),
    );
    if (ok != true || !mounted || name.text.trim().isEmpty || numberKey(number.text).isEmpty) return;
    setState(() {
      r
        ..name = name.text.trim()
        ..number = westernDigits(number.text.trim())
        ..take = true;
      _error = null;
    });
  }

  Future<void> _go() async {
    try {
      mergedRefs(_mine, _rows);
    } on StateError catch (e) {
      return setState(() => _error = e.message);
    }
    final c = widget.ctx;
    final rep = await runWithProgress(context, 'جارٍ أخذ المحدد…', () => c.undo.group('مرجع من «${widget.source.title}»', () async {
          final rep = await applyRefs(s, _rows, widget.items, years: _years, reach: _reach);
          rep.left.forEach(c.rewrite);
          await s.ensureFolders();
          for (final y in _years) {
            c.rewriteYear(y);
          }
          await c.commit(registers: rep.touched.where(s.folders.contains).toList());
          return rep;
        }));
    if (rep == null || !mounted) return;
    Navigator.pop(
      context,
      [
        if (rep.added > 0) 'أُضيفت ${counted(rep.added, 'إضبارة')} إلى المرجع',
        if (rep.changed > 0) 'عُدّلت ${counted(rep.changed, 'إضبارة')}',
        if (rep.removed > 0) 'حُذفت ${counted(rep.removed, 'إضبارة')} من المرجع',
        if (rep.folders > 0) 'وفي السنوات المختارة: ${counted(rep.folders, 'إضبارة')}',
        if (rep.items > 0) 'ومن النماذج والإعدادات: ${rep.items}',
        if (rep.skipped.isNotEmpty) 'لم يتم: ${rep.skipped.take(3).join('، ')}${rep.skipped.length > 3 ? ' و${rep.skipped.length - 3} غيرها' : ''}',
      ].join('. '),
    );
  }

  Widget _row(RefRow r, ColorScheme cs) {
    final c = refDiffColor(r.status, cs), h = r.here;
    final edited = r.status != RefDiff.onlyHere && r.status != RefDiff.same;
    final sub = switch (r.status) {
      RefDiff.name => 'عندك: «${h!.name}»',
      RefDiff.number => 'رقمها عندك: ${showNumber(h!.number)}',
      RefDiff.section => 'عندك في قسم «${r.hereSection}»',
      RefDiff.onlyHere => r.take ? 'تُحذف من المرجع. الأضابير والوثائق لا تتغير' : 'تبقى. حدّدها إذا أردت حذفها من المرجع',
      _ => '',
    };
    return ListTile(
      key: ValueKey('refs_row_${numberKey(h?.number ?? r.number)}'),
      dense: true,
      contentPadding: const EdgeInsetsDirectional.only(start: 4, end: 4),
      leading: Checkbox(
        key: ValueKey('refs_take_${numberKey(h?.number ?? r.number)}'),
        value: r.take || r.status == RefDiff.same,
        onChanged: r.status == RefDiff.same ? null : (v) => _pick([r], v ?? false),
      ),
      title: Text('${r.name}  ${showNumber(r.number)}', style: TextStyle(fontWeight: FontWeight.w700, decoration: r.take && r.status == RefDiff.onlyHere ? TextDecoration.lineThrough : null)),
      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(r.status.label, style: TextStyle(color: c, fontWeight: FontWeight.w700)),
        if (sub.isNotEmpty) Text(sub),
      ]),
      trailing: !edited ? null : IconButton(key: ValueKey('refs_edit_${numberKey(h?.number ?? r.number)}'), tooltip: 'تعديل الاسم أو الرقم قبل الأخذ', icon: const Icon(Icons.edit_rounded, size: 20), onPressed: () => _edit(r)),
      onTap: r.status == RefDiff.same ? null : () => _pick([r], !r.take),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, soft = Theme.of(context).textTheme.bodySmall, groups = _groups, items = widget.items;
    final visible = [for (final g in groups) ...g.$2.where((r) => r.status != RefDiff.same)], all = visible.isNotEmpty && visible.every((r) => r.take);
    final nothing = items.isEmpty && _rows.every((r) => r.status == RefDiff.same);
    final tiles = <Widget Function()>[
      for (final (name, rows) in groups) ...[
        () {
          final live = rows.where((r) => r.status != RefDiff.same), on = live.where((r) => r.take).length, k = arabicKey(name);
          return Padding(
            padding: const EdgeInsets.only(top: 10),
            child: ListTile(
              key: ValueKey('refs_group_$k'),
              contentPadding: const EdgeInsetsDirectional.only(start: 4, end: 4),
              tileColor: cs.surfaceContainerHighest,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              leading: Checkbox(
                key: ValueKey('refs_group_take_$k'),
                tristate: true,
                value: live.isEmpty || on == 0 ? false : (on == live.length ? true : null),
                onChanged: live.isEmpty ? null : (_) => _pick(live, on < live.length),
              ),
              title: Text('قسم «$name»', style: const TextStyle(fontWeight: FontWeight.w800)),
              subtitle: Text('${counted(rows.length, 'إضبارة')}${on > 0 ? '، المحدد $on' : ''}'),
              trailing: Icon(_closed.contains(k) ? Icons.expand_more_rounded : Icons.expand_less_rounded),
              onTap: () => setState(() => _closed.contains(k) ? _closed.remove(k) : _closed.add(k)),
            ),
          );
        },
        if (!_closed.contains(arabicKey(name)))
          for (final r in rows) () => _row(r, cs),
      ],
    ];
    final head = <Widget>[
      Text('الوارد من: ${widget.source.title}. لا يتغير شيء في مرجعك إلا ما تحدده.', style: soft),
      const SizedBox(height: 8),
      if (nothing)
        const EmptyState(icon: Icons.verified_rounded, title: 'المرجعان متطابقان', hint: 'لا جديد في الوارد: كل ما فيه عندك.')
      else
        Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
          for (final d in RefDiff.values)
            if (_count(d) > 0)
              FilterChip(
                key: Key('refs_show_${d.name}'),
                label: Text('${d.label} ${_count(d)}'),
                selected: _show.contains(d),
                onSelected: (v) => setState(() => v ? _show.add(d) : _show.remove(d)),
              ),
          if (visible.isNotEmpty)
            TextButton.icon(
              key: const Key('refs_all'),
              icon: Icon(all ? Icons.deselect_rounded : Icons.select_all_rounded, size: 20),
              label: Text(all ? 'إلغاء التحديد' : 'تحديد الكل'),
              onPressed: () => _pick(visible, !all),
            ),
        ]),
      if (items.isNotEmpty)
        FormGroup(title: 'النماذج والإعدادات', icon: Icons.description_rounded, subtitle: 'خذ جزءاً منها أو كلها. نموذجك الحالي يُحفظ قبل تبديله.', children: [
          for (final x in items)
            CheckboxListTile(
              key: Key('refs_item_${x.key}'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: x.take,
              onChanged: (v) => setState(() => x.take = v ?? false),
              title: Text(x.title, style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text('${x.isNew ? 'جديد' : 'مختلف'}: ${x.detail}'),
            ),
          if (items.any((x) => x.form && x.take))
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text('نموذج سجل الترحيل الجديد يُكتب به:'),
              const SizedBox(height: 6),
              SegmentedButton<TemplateReach>(
                key: const Key('refs_reach'),
                segments: const [
                  ButtonSegment(value: TemplateReach.nextYears, label: Text('السنوات القادمة')),
                  ButtonSegment(value: TemplateReach.allYears, label: Text('كل السنوات')),
                ],
                selected: {_reach},
                onSelectionChanged: (v) => setState(() => _reach = v.first),
              ),
            ]),
        ]),
      if (s.years.isNotEmpty && _rows.any((r) => r.status != RefDiff.same && r.status != RefDiff.onlyHere))
        FormGroup(title: 'أضابير السنوات', icon: Icons.calendar_month_rounded, subtitle: 'المرجع وحده يتغير، إلا إذا اخترت سنة: تُضاف إليها الجديدة، ويُعدَّل فيها اسم المحددة ورقمها وقسمها مع سجلاتها.', children: [
          Wrap(spacing: 6, runSpacing: 4, children: [
            for (final y in s.years)
              FilterChip(key: Key('refs_year_${y.year}'), label: Text('${y.year}'), selected: _years.contains(y.id), onSelected: (v) => setState(() => v ? _years.add(y.id) : _years.remove(y.id))),
          ]),
        ]),
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('مقارنة المرجعين')),
      bottomNavigationBar: nothing
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 6), child: Text(_error!, key: const Key('refs_error'), style: TextStyle(color: cs.error, fontWeight: FontWeight.w700))),
                  FilledButton.icon(key: const Key('refs_take_go'), icon: const Icon(Icons.check_rounded), label: Text(_picked == 0 ? 'حدّد ما تريد أخذه' : 'خذ المحدد ($_picked)'), onPressed: _picked == 0 ? null : _go),
                ]),
              ),
            ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: ListView.builder(
            key: const Key('refs_compare_list'),
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
            itemCount: head.length + tiles.length,
            itemBuilder: (_, i) => i < head.length ? head[i] : tiles[i - head.length](),
          ),
        ),
      ),
    );
  }
}
