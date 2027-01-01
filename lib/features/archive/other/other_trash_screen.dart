import 'package:flutter/material.dart';

import '../../../core/ar_text.dart';
import '../../../core/archive/other/other_forms.dart';
import '../../common/danger.dart';
import '../../common/hint.dart';
import '../archive_ctx.dart';
import 'other_ui.dart';

/// سلة «نماذج أخرى»: النماذج والإدخالات المحذوفة، 30 يوماً.
class OtherTrashScreen extends StatefulWidget {
  const OtherTrashScreen({super.key, required this.ctx, required this.store});
  final ArchiveCtx ctx;
  final OtherStore store;
  @override
  State<OtherTrashScreen> createState() => _OtherTrashScreenState();
}

class _OtherTrashScreenState extends State<OtherTrashScreen> {
  OtherStore get s => widget.store;

  Future<void> _back(Future<String> Function() f) async {
    await otherDo(context, widget.ctx, f, said: 'رجع إلى مكانه');
    if (mounted) setState(() {});
  }

  Future<void> _purge(String what, {List<OtherForm> forms = const [], Map<OtherForm, List<OtherEntry>> entries = const {}}) async {
    if (!await confirmDanger(context, title: '$what نهائياً؟', note: 'لا يمكن إرجاعه بعد ذلك، ولا يعود من جهاز آخر.', yes: 'حذف نهائي') || !mounted) return;
    await otherDo(context, widget.ctx, () async {
      await s.purge(forms_: forms, entries: entries);
      return '';
    }, said: 'حُذف نهائياً');
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final forms = [for (final f in s.forms) if (f.deleted) f], rows = [for (final f in s.live) for (final e in f.entries) if (e.deleted) (f, e)]..sort((a, b) => b.$2.deletedAt!.compareTo(a.$2.deletedAt!));
    String left(int at) => 'يُحذف نهائياً بعد ${counted((OtherStore.trashDays - DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(at)).inDays).clamp(0, OtherStore.trashDays), 'يوم', gen: true)}';
    Widget row(String id, IconData icon, String title, String sub, VoidCallback back, VoidCallback purge) => Card(
          margin: const EdgeInsets.only(bottom: 7),
          child: ListTile(
            leading: Icon(icon),
            title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text(sub),
            contentPadding: const EdgeInsetsDirectional.fromSTEB(14, 2, 4, 2),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(key: Key('other_back_$id'), tooltip: 'استرجاع', icon: const Icon(Icons.restore_rounded), onPressed: back),
              IconButton(key: Key('other_purge_$id'), tooltip: 'حذف نهائي', icon: const DangerIcon(Icons.delete_forever_rounded), onPressed: purge),
            ]),
          ),
        );
    return Scaffold(
      appBar: AppBar(title: const Text('سلة النماذج الأخرى')),
      body: forms.isEmpty && rows.isEmpty
          ? const EmptyState(icon: Icons.restore_from_trash_rounded, title: 'السلة فارغة', hint: 'ما تحذفه من النماذج الأخرى يبقى هنا 30 يوماً. سلة كتب الأرشفة منفصلة.')
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 900),
                child: ListView(padding: const EdgeInsets.all(12), children: [
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: FilledButton.icon(
                      key: const Key('other_trash_empty'),
                      style: dangerFilled(context),
                      icon: const Icon(Icons.delete_sweep_rounded),
                      label: const Text('إفراغ السلة'),
                      onPressed: () => _purge('إفراغ السلة', forms: forms, entries: {
                        for (final f in s.live)
                          if (f.entries.any((e) => e.deleted)) f: [for (final e in f.entries) if (e.deleted) e]
                      }),
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (final f in forms) row(f.id, f.table ? Icons.table_rows_rounded : Icons.description_rounded, 'النموذج «${f.name}»', '${otherAbout(f)}\n${left(f.deletedAt!)}', () => _back(() => s.restoreForm(f)), () => _purge('حذف النموذج «${f.name}»', forms: [f])),
                  for (final (f, e) in rows) row(e.id, Icons.short_text_rounded, f.titleOf(e), '${f.name} • ${left(e.deletedAt!)}', () => _back(() => s.restoreEntries(f, [e])), () => _purge('حذف «${f.titleOf(e)}»', entries: {f: [e]})),
                ]),
              ),
            ),
    );
  }
}
