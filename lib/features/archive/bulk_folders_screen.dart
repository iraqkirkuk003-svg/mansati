import 'package:flutter/material.dart';

import '../../core/ar_text.dart';
import '../../core/archive/archive_delete.dart';
import '../../core/archive/archive_store.dart';
import '../../core/archive/archive_text.dart';
import '../../core/archive/folder_refs.dart';
import '../../core/errors.dart';
import '../common/hint.dart';
import '../common/pick.dart' show runWithProgress;
import '../common/selection.dart';
import 'archive_ctx.dart';
import 'undo_ui.dart';
import '../common/danger.dart';

/// تحديد عدة أضابير (أو أقسام كاملة، أو الكل) في سنة واحدة: نقلها إلى قسم آخر أو حذفها دفعة واحدة، مع تراجع.
class BulkFoldersScreen extends StatefulWidget {
  const BulkFoldersScreen({super.key, required this.ctx, required this.yearId});
  final ArchiveCtx ctx;
  final String yearId;
  @override
  State<BulkFoldersScreen> createState() => _BulkFoldersScreenState();
}

class _BulkFoldersScreenState extends State<BulkFoldersScreen> {
  final _sel = Selection<String>()..start();
  ArchiveCtx get c => widget.ctx;
  ArchiveStore get s => c.store;
  List<ArchiveFolder> get _picked => [for (final f in s.foldersOfYear(widget.yearId)) if (_sel.has(f.id)) f];
  int _docs(Iterable<ArchiveFolder> fs) {
    final ids = {for (final f in fs) f.id};
    return s.docs.where((d) => ids.contains(d.folderId)).length;
  }

  void _say(String m) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(m)));

  Future<void> _move() async {
    final fs = _picked, secs = s.sectionsOf(widget.yearId).toList();
    final to = await showDialog<ArchiveSection>(
      context: context,
      builder: (ctx) => SimpleDialog(title: Text('نقل ${counted(fs.length, 'إضبارة', gen: true)} إلى قسم'), children: [
        for (final x in secs)
          SimpleDialogOption(
            key: Key('bulk_to_${x.name}'),
            onPressed: () => Navigator.pop(ctx, x),
            child: Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Text('${x.name}  (${counted(s.foldersOf(x.id).length, 'إضبارة')})')),
          ),
      ]),
    );
    if (to == null || !mounted) return;
    final why = <String>[];
    final n = await runWithProgress(context, 'جارٍ نقل الأضابير بوثائقها ونماذجها…', () => s.exclusive(() => c.undo.group('نقل ${counted(fs.length, 'إضبارة', gen: true)}', () async {
          final done = <ArchiveFolder>[];
          for (final f in fs) {
            final from = s.sectionOf(f);
            if (from.id == to.id) continue;
            try {
              await s.renameFolder(f, f.name, f.number, section: to);
            } catch (e) {
              why.add('«${f.name}»: ${e is StateError ? e.message : friendlyError(e)}');
              continue;
            }
            // مرجعها معها
            final old = folderRefsFor(s, from.name), k = numberKey(f.number);
            if (old.any((r) => numberKey(r.number) == k)) {
              setFolderRefs(s, from.name, [for (final r in old) if (numberKey(r.number) != k) r]);
              setFolderRefs(s, to.name, [for (final r in folderRefsFor(s, to.name)) if (numberKey(r.number) != k) r, FolderRef(f.name, f.number)]);
            }
            c.rewrite(from);
            done.add(f);
          }
          await c.commit(registers: done);
          return done.length;
        }, detail: 'إلى قسم «${to.name}»')));
    if (!mounted) return;
    setState(() => _sel
      ..clear()
      ..start());
    _say('نُقلت ${counted(n ?? 0, 'إضبارة')} إلى «${to.name}»${why.isEmpty ? '' : '. لم تُنقل: ${why.take(2).join('، ')}'}');
  }

  Future<void> _delete() async {
    final fs = _picked, docs = _docs(fs), word = TextEditingController();
    final full = [for (final x in s.sectionsOf(widget.yearId)) if (s.foldersOf(x.id).isNotEmpty && s.foldersOf(x.id).every((f) => _sel.has(f.id))) x];
    var secs = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
        final cs = Theme.of(ctx).colorScheme, typed = docs == 0 || arabicKey(word.text) == arabicKey('حذف');
        return AlertDialog(
          icon: DangerIcon(Icons.delete_outline_rounded),
          title: Text('حذف ${counted(fs.length, 'إضبارة', gen: true)}؟'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(docs == 0 ? 'لا وثائق فيها. تُحذف نماذجها ومجلداتها الفارغة.' : 'فيها ${counted(docs, 'وثيقة')} تُحذف مع صورها. للتأكيد اكتب: حذف', style: const TextStyle(height: 1.6)),
              if (docs > 0) TextField(key: const Key('delete_word'), controller: word, textAlign: TextAlign.center, onChanged: (_) => set(() {})),
              if (full.isNotEmpty)
                CheckboxListTile(
                  key: const Key('bulk_sections'),
                  contentPadding: EdgeInsets.zero,
                  value: secs,
                  onChanged: (v) => set(() => secs = v ?? false),
                  title: Text('وحذف الأقسام التي تفرغ: ${full.map((x) => x.name).join('، ')}'),
                ),
              const SizedBox(height: 6),
              Text('يمكنك التراجع خلال أسبوعين من زر «تراجع». ومرجع الأضابير يبقى.', style: Theme.of(ctx).textTheme.bodySmall),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
            FilledButton(
              key: const Key('bulk_delete_yes'),
              style: FilledButton.styleFrom(backgroundColor: cs.error, foregroundColor: cs.onError),
              onPressed: typed ? () => Navigator.pop(ctx, true) : null,
              child: const Text('حذف'),
            ),
          ],
        );
      }),
    );
    if (ok != true || !mounted) return;
    await runWithProgress(context, 'جارٍ الحذف…', () => s.exclusive(() => c.undo.group('حذف ${counted(fs.length, 'إضبارة', gen: true)}', () async {
          final touched = {for (final f in fs) s.sectionOf(f)};
          await removeFromArchive(s, folders: fs, sections: secs ? full : const []);
          for (final x in touched) {
            if (s.sections.contains(x)) c.rewrite(x);
          }
          c.rewriteYear(widget.yearId);
          await c.commit();
          return true;
        }, detail: docs == 0 ? '' : counted(docs, 'وثيقة'))));
    if (!mounted) return;
    setState(() => _sel
      ..clear()
      ..start());
    _say('حُذفت ${counted(fs.length, 'إضبارة')}');
  }

  @override
  Widget build(BuildContext context) {
    final all = s.foldersOfYear(widget.yearId).toList(), year = s.years.where((y) => y.id == widget.yearId).firstOrNull;
    return Scaffold(
      appBar: selectionBar(
        context: context,
        count: _picked.length,
        onCancel: () => Navigator.pop(context),
        onSelectAll: () => setState(() => _sel.all(all.map((f) => f.id))),
        actions: [
          IconButton(key: const Key('bulk_move'), tooltip: 'نقل إلى قسم', icon: const Icon(Icons.drive_file_move_rounded), onPressed: _move),
          IconButton(key: const Key('bulk_delete'), tooltip: 'حذف', icon: const DangerIcon(Icons.delete_outline_rounded), onPressed: _delete),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('bulk_undo'),
        icon: const Icon(Icons.undo_rounded),
        label: const Text('تراجع'),
        onPressed: () async {
          await showUndo(context, c);
          if (!context.mounted) return;
          if (!s.years.any((y) => y.id == widget.yearId)) return Navigator.pop(context);
          setState(() {});
        },
      ),
      body: all.isEmpty
          ? const EmptyState(icon: Icons.folder_off_rounded, title: 'لا توجد أضابير في هذه السنة', hint: 'أضف أضابير من شاشة الأرشفة.')
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 900),
                child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 96), children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                    child: Text('سنة ${year?.year ?? ''}: حدّد أضابير أو أقساماً كاملة، ثم انقلها أو احذفها من الأعلى.', style: Theme.of(context).textTheme.bodySmall),
                  ),
                  for (final x in s.sectionsOf(widget.yearId))
                    if (s.foldersOf(x.id).toList() case final fs when fs.isNotEmpty)
                      Card(
                        child: Column(children: [
                          CheckboxListTile(
                            key: Key('bulk_sec_${x.name}'),
                            tristate: true,
                            controlAffinity: ListTileControlAffinity.leading,
                            value: fs.every((f) => _sel.has(f.id)) ? true : (fs.any((f) => _sel.has(f.id)) ? null : false),
                            title: Text(x.name, style: const TextStyle(fontWeight: FontWeight.w800)),
                            subtitle: Text('${counted(fs.length, 'إضبارة')} • ${counted(_docs(fs), 'وثيقة')}'),
                            onChanged: (_) => setState(() => _sel.all(fs.map((f) => f.id))),
                          ),
                          for (final f in fs)
                            CheckboxListTile(
                              key: Key('bulk_${numberKey(f.number)}'),
                              dense: true,
                              controlAffinity: ListTileControlAffinity.leading,
                              contentPadding: const EdgeInsetsDirectional.only(start: 36, end: 16),
                              value: _sel.has(f.id),
                              title: Text('${f.name}  ${showNumber(f.number)}'),
                              secondary: Text(counted(_docs([f]), 'وثيقة')),
                              onChanged: (_) => setState(() => _sel.toggle(f.id)),
                            ),
                        ]),
                      ),
                ]),
              ),
            ),
    );
  }
}
