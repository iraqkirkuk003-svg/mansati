import 'package:flutter/material.dart';

import '../../core/ar_text.dart';
import '../../core/archive/archive_import_years.dart';
import '../../core/archive/archive_store.dart';
import '../common/hint.dart';
import '../common/ui.dart';
import 'archive_ctx.dart';
import 'undo_ui.dart';

/// قسم «السنوات القديمة» وحده: إضافتها واختيار مكانها، وفتح كل سنة بكل ما في الأرشفة، وتعديلها والنقل إليها وحذفها.
class OldYearsScreen extends StatefulWidget {
  const OldYearsScreen({super.key, required this.ctx, required this.onAddFolder, required this.onAddFiles, required this.onEdit, required this.onFill, required this.onDelete});

  /// المشروع المفتوح (قد يتبدّل إذا أُضيفت إلى مشروع مستقل).
  final ArchiveCtx Function() ctx;
  final Future<String?> Function() onAddFolder, onAddFiles;
  final Future<void> Function(ArchiveYear y) onEdit, onFill, onDelete;
  @override
  State<OldYearsScreen> createState() => _OldYearsScreenState();
}

class _OldYearsScreenState extends State<OldYearsScreen> {
  Future<void> _add(Future<String?> Function() f) async {
    await f();
    if (mounted) setState(() {});
  }

  Future<void> _mark(ArchiveYear y, bool on) async {
    setOldYear(widget.ctx().store, y, on);
    await widget.ctx().commit();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.ctx(), s = c.store, ids = oldYearIds(s);
    final old = [for (final y in s.years) if (ids.contains(y.id)) y]..sort((a, b) => a.year.compareTo(b.year));
    final rest = [for (final y in s.years) if (!ids.contains(y.id)) y];
    Widget act(String key, IconData i, String t, VoidCallback f, {Color? color}) =>
        TextButton.icon(key: Key(key), icon: Icon(i, size: 18, color: color), label: Text(t, style: TextStyle(color: color, fontWeight: color == null ? null : FontWeight.w700)), onPressed: f);
    return Scaffold(
      key: const Key('old_years'),
      appBar: AppBar(title: const Text('السنوات القديمة'), actions: [UndoButton(ctx: c, onDone: () => setState(() {}))]),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 24), children: [
            FormGroup(
              title: 'إضافة سنوات قديمة',
              icon: Icons.history_edu_rounded,
              subtitle: 'سجلات الترحيل المعمولة قبل نيكسا، مثل 2015 إلى 2019. يقرأ البرنامج السنة والقسم والإضبارة وكتبها، وتختار مكانها: مع مشروعك أو في مشروع مستقل.',
              children: [
                Wrap(spacing: 8, runSpacing: 8, children: [
                  FilledButton.icon(key: const Key('old_add_folder'), icon: const Icon(Icons.folder_open_rounded), label: const Text('من مجلد (كل السنوات)'), onPressed: () => _add(widget.onAddFolder)),
                  OutlinedButton.icon(key: const Key('old_add_files'), icon: const Icon(Icons.note_add_rounded), label: const Text('ملفات محددة'), onPressed: () => _add(widget.onAddFiles)),
                ]),
              ],
            ),
            if (old.isEmpty) const EmptyState(icon: Icons.history_rounded, title: 'لا توجد سنوات قديمة بعد', hint: 'أضفها من الأعلى، أو انقل إلى هنا سنة موجودة من الأسفل.'),
            for (final y in old)
              Card(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Text('سنة ${y.year}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                    Text(_counts(s, y), style: Theme.of(context).textTheme.bodySmall),
                    Wrap(spacing: 2, children: [
                      act('old_open_${y.year}', Icons.folder_open_rounded, 'فتح', () => Navigator.pop(context, y.id)),
                      act('old_edit_${y.year}', Icons.edit_calendar_rounded, 'تعديل السنة', () async {
                        await widget.onEdit(y);
                        if (mounted) setState(() {});
                      }),
                      act('old_fill_${y.year}', Icons.playlist_add_rounded, 'نقل أقسام وأضابير إليها', () async {
                        await widget.onFill(y);
                        if (mounted) setState(() {});
                      }),
                      act('old_back_${y.year}', Icons.drive_file_move_rounded, 'إلى السنوات الحالية', () => _mark(y, false)),
                      act('old_delete_${y.year}', Icons.delete_outline_rounded, 'حذف', () async {
                        await widget.onDelete(y);
                        if (mounted) setState(() {});
                      }, color: Theme.of(context).colorScheme.error),
                    ]),
                  ]),
                ),
              ),
            if (rest.isNotEmpty)
              FormGroup(title: 'السنوات الحالية', icon: Icons.calendar_month_rounded, subtitle: 'انقل سنة انتهى العمل فيها إلى السنوات القديمة. لا يتغير فيها شيء، وتبقى كل خياراتها.', children: [
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final y in rest) OutlinedButton.icon(key: Key('old_take_${y.year}'), icon: const Icon(Icons.history_rounded, size: 18), label: Text('نقل سنة ${y.year}'), onPressed: () => _mark(y, true)),
                ]),
              ]),
          ]),
        ),
      ),
    );
  }

  static String _counts(ArchiveStore s, ArchiveYear y) {
    final fs = s.foldersOfYear(y.id).toList(), ids = {for (final f in fs) f.id};
    final n = s.docs.where((d) => !d.isDeleted && ids.contains(d.folderId)).length;
    return '${counted(s.sectionsOf(y.id).length, 'قسم')} • ${counted(fs.length, 'إضبارة')} • ${counted(n, 'كتاب')}${s.yearUnits['${y.year}'] == null ? '' : '\nباسم: ${s.yearUnits['${y.year}']}'}';
  }
}
