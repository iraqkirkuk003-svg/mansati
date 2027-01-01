import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/app_trash.dart';
import '../../core/archive/archive_text.dart' show showNumber;
import '../../core/ar_text.dart';
import '../../core/file_kind.dart';
import '../../core/file_store.dart';
import '../../core/history/op_log.dart';
import '../common/danger.dart';
import '../common/hint.dart';
import '../common/selection.dart';
import '../common/ui.dart' show OnBar;
import '../image_tools/duplicates_screen.dart' show dupTrash, restoreDup;
import '../persons/persons_screen.dart' show personsFromTrash;

/// سلة مهملات نيكسا: ملفاتي والأشخاص والسجل والصور المكررة، مع الاسترجاع والحذف النهائي. سلة الأرشفة منفصلة داخل الأرشفة.
class AppTrashScreen extends StatefulWidget {
  const AppTrashScreen({super.key});
  @override
  State<AppTrashScreen> createState() => _AppTrashScreenState();
}

/// سطر في السلة مهما كان مصدره.
typedef _Row = ({String id, String type, String title, String note, int size, DateTime at, File? image, Object item});

class _AppTrashScreenState extends State<AppTrashScreen> {
  List<_Row>? _all;
  String? _only;
  bool _busy = false;
  final _sel = Selection<String>();

  static const _types = {
    'file': ('الملفات', Icons.insert_drive_file_rounded),
    'image': ('الصور المكررة', Icons.photo_library_rounded),
    'person': ('الأشخاص', Icons.person_rounded),
    'log': ('السجل', Icons.history_rounded),
  };

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final t = await AppTrash.instance(), dup = await dupTrash();
    final rows = <_Row>[
      for (final i in await t.items()) (id: i.id, type: i.type, title: i.title, note: i.note, size: i.size, at: i.at, image: i.type == 'file' && i.data['kind'] == FileKind.image.name ? t.fileOf(i) : null, item: i),
      for (final e in await dup.items())
        (id: 'dup_${e['id']}', type: 'image', title: '${e['name']}', note: '', size: (e['size'] as num? ?? 0).toInt(), at: DateTime.tryParse('${e['at']}') ?? DateTime.now(), image: dup.fileOf(e), item: e),
    ]..sort((a, b) => b.at.compareTo(a.at));
    if (!mounted) return;
    setState(() {
      _all = rows;
      if (_only != null && !rows.any((r) => r.type == _only)) _only = null;
    });
  }

  void _say(String m) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(m)));

  Future<void> _do(Future<void> Function() f) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await f();
    } catch (_) {
      if (mounted) _say('تعذّر إكمال العملية، وبقي المتبقي في السلة');
    } finally {
      _sel.clear();
      await _load();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restore(List<_Row> l) => _do(() async {
        final t = await AppTrash.instance();
        var ok = 0, bad = 0;
        void sum((int, int) r) {
          ok += r.$1;
          bad += r.$2;
        }

        List<TrashItem> of(String type) => [for (final r in l) if (r.type == type && r.item is TrashItem) r.item as TrashItem];
        if (of('file') case final x when x.isNotEmpty) sum(await (await FileStore.instance()).restoreItems(t, x));
        if (of('person') case final x when x.isNotEmpty) sum(await personsFromTrash(t, x));
        if (of('log') case final x when x.isNotEmpty) {
          final log = await OpLog.instance();
          final (a, b) = await t.takeBack(x, (i) => log.putBack([for (final e in i.data['entries'] as List) OpEntry.fromJson((e as Map).cast<String, dynamic>())]));
          sum((a.length, b));
        }
        for (final r in l.where((r) => r.type == 'image')) {
          await restoreDup(r.item as Map<String, dynamic>) ? ok++ : bad++;
        }
        if (mounted) _say('رجع ${counted(ok, 'عنصر')} إلى مكانه${bad == 0 ? '' : '، وتعذّر ${counted(bad, 'عنصر')} وبقي في السلة'}');
      });

  Future<void> _purge(List<_Row> l, {bool all = false}) async {
    final ok = await confirmDanger(
      context,
      title: all ? 'إفراغ السلة؟' : 'حذف ${counted(l.length, 'عنصر', gen: true)} نهائياً؟',
      note: 'يُحذف ${counted(l.length, 'عنصر')} (${formatSize(l.fold(0, (a, r) => a + r.size))}) من الجهاز نهائياً، ولا يمكن إرجاعه بعد ذلك.',
      yes: 'حذف نهائي',
      yesKey: const Key('trash_purge_yes'),
    );
    if (!ok || !mounted) return;
    await _do(() async {
      await (await AppTrash.instance()).purge([for (final r in l) if (r.item is TrashItem) r.item as TrashItem]);
      final dup = await dupTrash();
      for (final r in l.where((r) => r.type == 'image')) {
        final e = r.item as Map<String, dynamic>;
        try {
          await dup.fileOf(e).delete();
        } on FileSystemException {
          // محذوف من قبل
        }
        await dup.forget(e);
      }
      if (mounted) _say('حُذف ${counted(l.length, 'عنصر')} نهائياً');
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, all = _all ?? const <_Row>[];
    final shown = [for (final r in all) if (_only == null || r.type == _only) r], picked = [for (final r in all) if (_sel.has(r.id)) r];
    final kinds = [for (final t in _types.keys) if (all.any((r) => r.type == t)) t];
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
                onSelectAll: () => setState(() => _sel.all(shown.map((r) => r.id))),
                actions: [
                  OnBar(child: IconButton(key: const Key('sel_restore'), tooltip: 'استرجاع المحدد', icon: const Icon(Icons.restore_rounded), onPressed: _busy || picked.isEmpty ? null : () => _restore(picked))),
                  OnBar(child: IconButton(key: const Key('sel_delete'), tooltip: 'حذف المحدد نهائياً', icon: const DangerIcon(Icons.delete_forever_rounded), onPressed: _busy || picked.isEmpty ? null : () => _purge(picked))),
                ],
              )
            : AppBar(title: const Text('سلة المهملات'), actions: [if (all.isNotEmpty) selectButton(() => setState(_sel.start))], bottom: _busy ? const PreferredSize(preferredSize: Size.fromHeight(4), child: LinearProgressIndicator()) : null),
        body: _all == null
            ? const Center(child: CircularProgressIndicator())
            : all.isEmpty
                ? const EmptyState(icon: Icons.restore_from_trash_rounded, title: 'السلة فارغة', hint: 'ما تحذفه من نيكسا يبقى هنا 30 يوماً ويمكنك استرجاعه. وثائق الأرشفة لها سلتها داخل الأرشفة.')
                : Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 900),
                      child: ListView(padding: const EdgeInsets.fromLTRB(12, 10, 12, 24), children: [
                        Row(children: [
                          Expanded(
                            child: Text('${counted(all.length, 'عنصر')} • ${formatSize(all.fold(0, (a, r) => a + r.size))}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                          ),
                          FilledButton.icon(key: const Key('trash_empty'), style: dangerFilled(context), icon: const Icon(Icons.delete_sweep_rounded), label: const Text('إفراغ السلة'), onPressed: _busy ? null : () => _purge(all, all: true)),
                        ]),
                        if (kinds.length > 1) ...[
                          const SizedBox(height: 10),
                          Wrap(spacing: 8, runSpacing: 6, children: [
                            for (final t in [null, ...kinds])
                              ChoiceChip(
                                key: Key('trash_kind_${t ?? 'all'}'),
                                label: Text(t == null ? 'الكل' : '${_types[t]!.$1} (${showNumber('${all.where((r) => r.type == t).length}')})'),
                                selected: _only == t,
                                onSelected: (_) => setState(() => _only = t),
                              ),
                          ]),
                        ],
                        const SizedBox(height: 8),
                        for (final r in shown)
                          Card(
                            margin: const EdgeInsets.only(bottom: 7),
                            clipBehavior: Clip.antiAlias,
                            child: ListTile(
                              key: Key('trash_${r.id}'),
                              selected: _sel.has(r.id),
                              contentPadding: const EdgeInsetsDirectional.fromSTEB(14, 4, 6, 4),
                              leading: _sel.active
                                  ? Checkbox(value: _sel.has(r.id), onChanged: (_) => setState(() => _sel.toggle(r.id)))
                                  : r.image == null
                                      ? _icon(r)
                                      : ClipRRect(borderRadius: BorderRadius.circular(9), child: Image.file(r.image!, width: 44, height: 44, cacheWidth: 120, fit: BoxFit.cover, errorBuilder: (_, __, ___) => _icon(r))),
                              title: Text(r.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                              subtitle: Text([
                                if (r.note.isNotEmpty) r.note,
                                if (r.size > 0) formatSize(r.size),
                                'يُحذف نهائياً بعد ${counted((AppTrash.keepDays - DateTime.now().difference(r.at).inDays).clamp(0, AppTrash.keepDays), 'يوم', gen: true)}',
                              ].join(' • '), style: TextStyle(color: cs.onSurfaceVariant, height: 1.5)),
                              onLongPress: () => setState(() => _sel.toggle(r.id)),
                              onTap: _sel.active ? () => setState(() => _sel.toggle(r.id)) : null,
                              trailing: _sel.active
                                  ? null
                                  : Row(mainAxisSize: MainAxisSize.min, children: [
                                      IconButton(key: Key('trash_back_${r.id}'), tooltip: 'استرجاع', icon: const Icon(Icons.restore_rounded), onPressed: _busy ? null : () => _restore([r])),
                                      IconButton(key: Key('trash_del_${r.id}'), tooltip: 'حذف نهائي', icon: const DangerIcon(Icons.delete_forever_rounded), onPressed: _busy ? null : () => _purge([r])),
                                    ]),
                            ),
                          ),
                      ]),
                    ),
                  ),
      ),
    );
  }

  Widget _icon(_Row r) {
    final k = r.type != 'file' ? null : FileKind.values.where((x) => x.name == (r.item as TrashItem).data['kind']).firstOrNull;
    return SizedBox(width: 44, height: 44, child: Icon(k?.icon ?? _types[r.type]!.$2, color: k?.color, size: 30));
  }
}
