import 'package:flutter/material.dart';

import '../../../core/ar_text.dart';
import '../../../core/archive/archive_text.dart';
import '../../../core/archive/other/other_forms.dart';
import '../../common/actions_ui.dart';
import '../../common/danger.dart';
import '../../common/hint.dart';
import '../../common/output.dart';
import '../../common/pick.dart' show disposeSoon;
import '../../common/search_box.dart';
import '../../common/selection.dart';
import '../../common/ui.dart' show OnBar;
import '../archive_ctx.dart';
import 'other_fill_screen.dart';
import 'other_setup_screen.dart';
import 'other_ui.dart';

/// إدخالات نموذج واحد: إملاء وبحث وتعديل وحذف ونقل، والملف الناتج بشكل النموذج نفسه.
class OtherEntriesScreen extends StatefulWidget {
  const OtherEntriesScreen({super.key, required this.ctx, required this.store, required this.form});
  final ArchiveCtx ctx;
  final OtherStore store;
  final OtherForm form;
  @override
  State<OtherEntriesScreen> createState() => _OtherEntriesScreenState();
}

class _OtherEntriesScreenState extends State<OtherEntriesScreen> {
  OtherForm get f => widget.form;
  OtherStore get s => widget.store;
  final _sel = Selection<String>();
  String _q = '';

  void _refresh() {
    if (!mounted) return;
    if (f.deleted || !s.forms.contains(f)) return Navigator.pop(context);
    setState(() {});
  }

  Future<void> _fill({OtherEntry? e, bool heads = false}) async {
    await Navigator.push(context, MaterialPageRoute<bool>(builder: (_) => OtherFillScreen(ctx: widget.ctx, store: s, form: f, entry: e, heads: heads)));
    _refresh();
  }

  Future<void> _delete(List<OtherEntry> l) async {
    if (!await confirmDanger(context, title: l.length == 1 ? 'حذف «${f.titleOf(l.single)}»؟' : 'حذف ${counted(l.length, f.table ? 'سطر' : 'ورقة', gen: true)}؟', note: 'ينتقل إلى سلة النماذج الأخرى 30 يوماً، ويمكنك التراجع فوراً.') || !mounted) return;
    await otherDo(context, widget.ctx, () => s.deleteEntries(f, l), said: 'حُذف ${counted(l.length, f.table ? 'سطر' : 'ورقة')}', onUndo: () async {
      if (mounted) await otherDo(context, widget.ctx, () => s.undo(s.steps.last));
      _refresh();
    });
    _sel.clear();
    _refresh();
  }

  Future<void> _share(List<OtherEntry> l) async {
    final files = f.table ? [f.file] : [for (final e in l) e.file];
    final ready = [for (final r in files) if (r.isNotEmpty && await s.fileAt(r).exists()) r];
    if (!mounted) return;
    if (ready.isEmpty) {
      await otherDo(context, widget.ctx, () => s.write([f.id]), said: 'كُتب الملف من جديد');
      return;
    }
    await deliverOutputs(context, [for (final r in ready) (r.split('/').last, await s.fileAt(r).readAsBytes())], title: f.name);
  }

  Future<void> _place(OtherEntry e) async {
    final l = f.live, c = TextEditingController(text: '${l.indexOf(e) + 1}');
    final to = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('نقل إلى التسلسل'),
        content: TextField(key: const Key('other_place'), controller: c, autofocus: true, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: 'من 1 إلى ${l.length}')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
          FilledButton(key: const Key('other_place_ok'), onPressed: () => Navigator.pop(ctx, int.tryParse(westernDigits(c.text.trim()))), child: const Text('نقل')),
        ],
      ),
    );
    disposeSoon(c);
    if (to == null || !mounted) return;
    await otherDo(context, widget.ctx, () => s.moveEntry(f, e, to - 1));
    _refresh();
  }

  Future<void> _menu(String v) async {
    if (v == 'fields') {
      final r = await Navigator.push<(String, List<OtherField>)>(context, MaterialPageRoute(builder: (_) => OtherSetupScreen(form: f)));
      if (r == null || !mounted) return;
      await otherDo(context, widget.ctx, () => s.change('تعديل خانات ${f.name}', () {
            f
              ..name = s.freeName(r.$1, except: f.id)
              ..fields = r.$2;
          }), said: 'حُفظت الخانات، وكُتب الملف من جديد');
    }
    if (v == 'select') return setState(_sel.start);
    if (v == 'delete') {
      if (!await confirmDanger(context, title: 'حذف النموذج «${f.name}»؟', note: 'ينتقل مع ${counted(f.live.length, f.table ? 'سطر' : 'ورقة', gen: true)} إلى سلة النماذج الأخرى 30 يوماً. كتب الأرشفة لا تتأثر.') || !mounted) return;
      await otherDo(context, widget.ctx, () => s.deleteForm(f), said: 'انتقل «${f.name}» إلى السلة');
    }
    _refresh();
  }

  String _shown(OtherField x, String v) => x.type == OtherType.text || x.type == OtherType.long ? v : showNumber(v);

  /// الهاتف: بطاقة بأهم خاناته.
  Widget _card(OtherEntry e, int n) {
    final cs = Theme.of(context).colorScheme, rest = [for (final x in f.inputs) if ((e.values[x.id] ?? '').isNotEmpty) x];
    final title = f.titleOf(e), on = _sel.has(e.id);
    return Card(
      margin: const EdgeInsets.only(bottom: 7),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        key: Key('other_entry_${n - 1}'),
        selected: on,
        contentPadding: const EdgeInsetsDirectional.fromSTEB(12, 4, 2, 4),
        leading: _sel.active ? Checkbox(value: on, onChanged: (_) => setState(() => _sel.toggle(e.id))) : CircleAvatar(radius: 17, backgroundColor: cs.primaryContainer, child: Text(screenDigits('$n'), style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: cs.onPrimaryContainer))),
        title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: rest.length < 2
            ? null
            : Text([for (final x in rest) if (!title.contains(e.values[x.id]!)) '${x.title}: ${_shown(x, e.values[x.id]!)}'].take(4).join(' • '), maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: cs.onSurfaceVariant, height: 1.5)),
        onTap: () => _sel.active ? setState(() => _sel.toggle(e.id)) : _fill(e: e),
        onLongPress: () => setState(() => _sel.toggle(e.id)),
        trailing: _sel.active ? null : _entryMenu(e),
      ),
    );
  }

  Widget _entryMenu(OtherEntry e) => PopupMenuButton<String>(
        key: Key('other_entry_menu_${f.live.indexOf(e)}'),
        tooltip: 'خيارات',
        onSelected: (v) async {
          final i = f.live.indexOf(e);
          if (v == 'up') await otherDo(context, widget.ctx, () => s.moveEntry(f, e, i - 1));
          if (v == 'down') await otherDo(context, widget.ctx, () => s.moveEntry(f, e, i + 1));
          if (v == 'place') return _place(e);
          if (v == 'copy') await otherDo(context, widget.ctx, () => s.putEntry(f, e.values, after: e), said: 'أُضيفت نسخة تحته');
          if (v == 'share') return _share([e]);
          if (v == 'delete') return _delete([e]);
          _refresh();
        },
        itemBuilder: (_) => [
          if (!f.table) const PopupMenuItem(value: 'share', child: ListTile(leading: Icon(Icons.open_in_new_rounded), title: Text('فتح الورقة أو مشاركتها'))),
          const PopupMenuItem(key: Key('other_copy'), value: 'copy', child: ListTile(leading: Icon(Icons.copy_rounded), title: Text('تكرار'))),
          if (f.live.first != e) const PopupMenuItem(key: Key('other_up'), value: 'up', child: ListTile(leading: Icon(Icons.arrow_upward_rounded), title: Text('نقل لأعلى'))),
          if (f.live.last != e) const PopupMenuItem(key: Key('other_down'), value: 'down', child: ListTile(leading: Icon(Icons.arrow_downward_rounded), title: Text('نقل لأسفل'))),
          const PopupMenuItem(key: Key('other_move'), value: 'place', child: ListTile(leading: Icon(Icons.swap_vert_rounded), title: Text('نقل إلى تسلسل…'))),
          const PopupMenuItem(key: Key('other_delete'), value: 'delete', child: ListTile(leading: DangerIcon(Icons.delete_outline_rounded), title: DangerText('حذف'))),
        ],
      );

  /// الحاسوب: جدول بكل الخانات.
  Widget _grid(List<(int, OtherEntry)> l) {
    final cs = Theme.of(context).colorScheme, cols = f.inputs;
    Widget cell(String t, {bool head = false}) => Padding(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11), child: Text(t, maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: head ? FontWeight.w800 : FontWeight.w500, height: 1.4)));
    return LayoutBuilder(builder: (context, box) {
      final need = 60.0 + 56 + [for (final x in cols) x.type == OtherType.long ? 240.0 : 150.0].fold(0.0, (a, b) => a + b), w = need < box.maxWidth ? box.maxWidth : need;
      Widget row(List<Widget> c, {VoidCallback? onTap, Key? key, Color? color}) => Material(
            color: color ?? Colors.transparent,
            child: InkWell(
              key: key,
              onTap: onTap,
              child: DecoratedBox(
                decoration: BoxDecoration(border: Border(bottom: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.5)))),
                child: Row(children: c),
              ),
            ),
          );
      return Card(
        clipBehavior: Clip.antiAlias,
        child: Scrollbar(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: w,
              child: Column(children: [
                row([SizedBox(width: 60, child: cell('ت', head: true)), for (final x in cols) Expanded(flex: x.type == OtherType.long ? 24 : 15, child: cell(x.title, head: true)), const SizedBox(width: 56)], color: cs.surfaceContainerHigh),
                Expanded(
                  child: ListView.builder(
                    itemCount: l.length,
                    itemBuilder: (_, i) {
                      final (n, e) = l[i];
                      final on = _sel.has(e.id);
                      return row([
                        SizedBox(width: 60, child: _sel.active ? Checkbox(value: on, onChanged: (_) => setState(() => _sel.toggle(e.id))) : cell(screenDigits('$n'))),
                        for (final x in cols) Expanded(flex: x.type == OtherType.long ? 24 : 15, child: cell(_shown(x, e.values[x.id] ?? ''))),
                        SizedBox(width: 56, child: _sel.active ? null : _entryMenu(e)),
                      ], key: Key('other_entry_${n - 1}'), onTap: () => _sel.active ? setState(() => _sel.toggle(e.id)) : _fill(e: e), color: on ? cs.primaryContainer.withValues(alpha: 0.5) : null);
                    },
                  ),
                ),
              ]),
            ),
          ),
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, live = f.live, wide = MediaQuery.sizeOf(context).width >= 1000;
    final l = [
      for (final (i, e) in live.indexed)
        if (_q.isEmpty || e.values.values.any((v) => arabicKey(v).contains(_q))) (i + 1, e)
    ];
    final picked = [for (final e in live) if (_sel.has(e.id)) e];
    final actions = ActionTiles(children: [
      ActionTile(key: const Key('other_new'), icon: Icons.add_circle_rounded, label: f.table ? 'إملاء سطر' : 'إملاء ورقة', onPressed: _fill),
      ActionTile(quiet: true, key: const Key('other_file'), icon: Icons.open_in_new_rounded, label: f.table ? 'فتح الملف' : 'فتح الأوراق', onPressed: live.isEmpty && !f.table ? null : () => _share(live)),
      if (f.heads.isNotEmpty) ActionTile(quiet: true, key: const Key('other_heads'), icon: Icons.vertical_align_top_rounded, label: 'أعلى الورقة', onPressed: () => _fill(heads: true)),
    ]);
    final missing = [for (final x in f.heads) if ((f.head[x.id] ?? x.preset).isEmpty) x.title];
    final top = <Widget>[
      actions,
      if (missing.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text('أعلى الورقة ينقصه: ${missing.take(4).join('، ')}${missing.length > 4 ? '…' : ''}', key: const Key('other_heads_missing'), style: TextStyle(color: cs.error, fontWeight: FontWeight.w600)),
        ),
      if (live.length > 5 || _q.isNotEmpty) ...[const SizedBox(height: 8), SearchBox(fieldKey: const Key('other_search'), hint: 'ابحث في كل الخانات', onChanged: (v) => setState(() => _q = arabicKey(v)))],
      const SizedBox(height: 10),
    ];
    final none = live.isEmpty
        ? EmptyState(icon: f.table ? Icons.table_rows_rounded : Icons.description_rounded, title: f.table ? 'لا توجد سطور بعد' : 'لا توجد أوراق بعد', hint: f.table ? 'كل إملاء يُكتب سطراً في النموذج نفسه.' : 'كل إملاء يصنع ورقة مستقلة من النموذج.')
        : (l.isEmpty ? const Padding(padding: EdgeInsets.all(24), child: Text('لا توجد نتائج لهذا البحث', textAlign: TextAlign.center)) : null);
    return PopScope(
      canPop: !_sel.active,
      onPopInvokedWithResult: (done, _) {
        if (!done) setState(_sel.clear);
      },
      child: Scaffold(
        appBar: _sel.active
            ? selectionBar(
                context: context,
                count: picked.length,
                onCancel: () => setState(_sel.clear),
                onSelectAll: () => setState(() => _sel.all(l.map((x) => x.$2.id))),
                actions: [
                  if (!f.table) OnBar(child: IconButton(tooltip: 'فتح أو مشاركة', icon: const Icon(Icons.share_rounded), onPressed: picked.isEmpty ? null : () => _share(picked))),
                  OnBar(child: IconButton(key: const Key('sel_delete'), tooltip: 'حذف المحدد', icon: const DangerIcon(Icons.delete_outline_rounded), onPressed: picked.isEmpty ? null : () => _delete(picked))),
                ],
              )
            : AppBar(title: Text(f.name), actions: [
                OtherUndoButton(ctx: widget.ctx, store: s, onDone: _refresh),
                PopupMenuButton<String>(
                  key: const Key('other_menu'),
                  tooltip: 'المزيد',
                  onSelected: _menu,
                  itemBuilder: (_) => [
                    const PopupMenuItem(key: Key('other_edit_fields'), value: 'fields', child: ListTile(leading: Icon(Icons.tune_rounded), title: Text('الاسم والخانات'), subtitle: Text('ترتيب، أنواع، قوائم، مطلوب، إخفاء'))),
                    if (live.isNotEmpty) const PopupMenuItem(value: 'select', child: ListTile(leading: Icon(Icons.checklist_rounded), title: Text('تحديد'))),
                    const PopupMenuItem(key: Key('other_delete_form'), value: 'delete', child: ListTile(leading: DangerIcon(Icons.delete_outline_rounded), title: DangerText('حذف النموذج'))),
                  ],
                ),
              ]),
        body: wide && none == null
            ? Padding(
                padding: const EdgeInsets.all(14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  ...top,
                  Expanded(child: _grid(l)),
                ]),
              )
            : Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 900),
                  child: ListView.builder(
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 90),
                    itemCount: 1 + (none == null ? l.length : 1),
                    itemBuilder: (_, i) => i == 0 ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: top) : none ?? _card(l[i - 1].$2, l[i - 1].$1),
                  ),
                ),
              ),
      ),
    );
  }
}
