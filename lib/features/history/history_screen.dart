import 'package:flutter/material.dart';

import '../../core/file_store.dart';
import '../../core/history/op_log.dart';
import '../common/hint.dart';
import '../common/selection.dart';
import '../../core/ar_text.dart';
import '../common/danger.dart';
import '../../core/app_trash.dart';

/// التراجع عن عملية: تنحذف الملفات الي طلعت منها من نيكسا (الملفات الأصلية ما تتغير أصلاً).
Future<bool> undoEntry(BuildContext context, OpEntry e) async {
  if (e.undone) return false;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('التراجع عن العملية'),
      content: Text(
        'ستُحذف ${e.outputs.length == 1 ? 'النسخة الناتجة' : '${counted(e.outputs.length, 'نسخة', adj: 'ناتج')}'} عن "${e.title}" من نيكسا.\n'
        'ملفاتك الأصلية لم تتغير أصلاً وتبقى كما هي.\n'
        'إذا كنتَ حفظتَ النسخة في مكان آخر بالجهاز أو شاركتها، فتلك لا تُحذف.',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('تراجع')),
      ],
    ),
  );
  if (ok != true) return false;
  final store = await FileStore.instance();
  final ids = {for (final (id, _) in e.outputs) id};
  await store.removeAll([for (final f in store.files) if (ids.contains(f.id)) f]);
  await (await OpLog.instance()).markUndone(e);
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم التراجع عن العملية')));
  }
  return true;
}

String _when(DateTime t) {
  String two(int v) => v.toString().padLeft(2, '0');
  return '${t.year}/${two(t.month)}/${two(t.day)}  ${two(t.hour)}:${two(t.minute)}';
}

/// سجل العمليات: كل حفظ أو تصحيح أو تحويل، متى صار، وشنو تغيّر، مع زر تراجع.
class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key});
  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  List<OpEntry>? _list;
  final _sel = Selection<String>();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final l = await (await OpLog.instance()).entries();
    if (mounted) setState(() => _list = [...l]);
  }

  /// من السجل إلى سلة نيكسا ([ids] = null: السجل كله).
  Future<void> _toTrash(Set<String>? ids) async {
    final log = await OpLog.instance(), gone = [for (final e in await log.entries()) if (ids == null || ids.contains(e.id)) e];
    await (await AppTrash.instance()).put([
      TrashItem(
        id: 'log_${DateTime.now().microsecondsSinceEpoch}',
        type: 'log',
        title: '${counted(gone.length, 'عملية')} من السجل',
        note: gone.isEmpty ? '' : gone.first.title,
        at: DateTime.now(),
        data: {'entries': [for (final e in gone) e.toJson()]},
      ),
    ]);
    await log.removeIds({for (final e in gone) e.id});
  }

  @override
  Widget build(BuildContext context) {
    final list = _list;
    return Scaffold(
      appBar: _sel.active
          ? selectionBar(
              context: context,
              count: _sel.length,
              onCancel: () => setState(_sel.clear),
              onSelectAll: () => setState(() => _sel.all((list ?? const []).map((e) => e.id))),
              actions: [
                IconButton(
                  key: const Key('sel_delete'),
                  tooltip: 'مسح من السجل',
                  icon: const DangerIcon(Icons.delete_outline_rounded),
                  onPressed: () async {
                    if (!await confirmDelete(context, _sel.length, what: 'من السجل', note: 'تُحذف من السجل فقط، وتبقى الملفات في نيكسا.')) return;
                    await _toTrash({..._sel.ids});
                    _sel.clear();
                    await _load();
                  },
                ),
              ],
            )
          : AppBar(
        title: const Text('سجل العمليات'),
        actions: [
          if (list != null && list.isNotEmpty) selectButton(() => setState(_sel.start)),
          if (list != null && list.isNotEmpty)
            IconButton(
              tooltip: 'مسح السجل',
              icon: const DangerIcon(Icons.delete_sweep_rounded),
              onPressed: () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: const Text('مسح السجل'),
                    content: const Text('يُمسح السجل فقط، والملفات تبقى في نيكسا كما هي.'),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
                      FilledButton(style: dangerFilled(ctx), onPressed: () => Navigator.pop(ctx, true), child: const Text('امسح')),
                    ],
                  ),
                );
                if (ok == true) {
                  await _toTrash(null);
                  await _load();
                }
              },
            ),
        ],
      ),
      body: list == null
          ? const Center(child: CircularProgressIndicator())
          : list.isEmpty
              ? const EmptyState(
                  icon: Icons.history_rounded,
                  title: 'لا توجد عمليات بعد',
                  hint: 'كل تصحيح أو تحويل أو تعديل تحفظه يظهر هنا، مع تفاصيل ما تغيّر وزر للتراجع.',
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(8),
                  itemCount: list.length,
                  itemBuilder: (context, i) {
                    final e = list[i];
                    final picked = _sel.has(e.id);
                    return Card(
                      color: picked ? Theme.of(context).colorScheme.primaryContainer : null,
                      // ضغطة مطوّلة تحدد (مسح عدة عمليات)
                      child: GestureDetector(
                        onLongPress: () => setState(() => _sel.toggle(e.id)),
                        child: ExpansionTile(
                        key: ValueKey(e.id),
                        leading: _sel.active
                            ? Checkbox(value: picked, onChanged: (_) => setState(() => _sel.toggle(e.id)))
                            : Icon(e.undone ? Icons.undo_rounded : Icons.check_circle_rounded,
                                color: e.undone ? Theme.of(context).colorScheme.outline : Theme.of(context).colorScheme.primary),
                        title: Text(e.title, style: TextStyle(decoration: e.undone ? TextDecoration.lineThrough : null)),
                        subtitle: Text([
                          _when(e.time),
                          if (e.changes.isNotEmpty) '${counted(e.changes.length, 'تغيير')}',
                          if (e.undone) 'تم التراجع',
                        ].join(' • ')),
                        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final (_, name) in e.outputs) Text('📄 $name'),
                          if (e.changes.isNotEmpty) ...[
                            const Divider(),
                            for (final c in e.changes.take(200))
                              Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: Text(c)),
                            if (e.changes.length > 200) Text('… و${e.changes.length - 200} أخرى'),
                          ],
                          if (!e.undone && e.outputs.isNotEmpty)
                            Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: OutlinedButton.icon(
                                icon: const Icon(Icons.undo_rounded),
                                label: const Text('تراجع عن هذه العملية'),
                                onPressed: () async {
                                  if (await undoEntry(context, e)) await _load();
                                },
                              ),
                            ),
                        ],
                      ),
                      ),
                    );
                  },
                ),
    );
  }
}
