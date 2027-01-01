import 'package:flutter/material.dart';

import '../../core/ar_text.dart';
import '../../core/cloud/drive_client.dart';
import '../../core/errors.dart';
import '../../core/file_kind.dart';
import '../../core/history/op_log.dart';
import '../common/hint.dart';
import '../common/pick.dart';
import '../common/selection.dart' show savePackage;
import 'backup_actions.dart';
import '../common/ui.dart' show OnBar;
import '../common/danger.dart';

enum _Do { edit, rename, save, delete }

/// النسخ المرفوعة إلى Google Drive: عرض المحتوى، واستعادة الكل أو جزء، وتعديل، وتسمية، وتنزيل، وحذف واحدة أو عدة.
class DriveCopiesScreen extends StatefulWidget {
  const DriveCopiesScreen({super.key, required this.drive});
  final DriveClient drive;
  @override
  State<DriveCopiesScreen> createState() => _DriveCopiesScreenState();
}

class _DriveCopiesScreenState extends State<DriveCopiesScreen> {
  List<DriveCopy>? _all;
  String? _error;

  /// null = الكل، true = الأرشيف، false = الملفات.
  bool? _only;
  final _sel = <String>{};
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final l = await listCopies(widget.drive);
      if (!mounted) return;
      setState(() {
        _all = l;
        _error = null;
        _sel.retainAll({for (final c in l) c.file.id});
      });
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    }
  }

  void _msg(String t) => messengerOf(mounted ? context : null)?.showSnackBar(SnackBar(content: Text(t)));

  /// عملية واحدة في الوقت نفسه، ثم تُقرأ القائمة من جديد.
  Future<void> _run(Future<void> Function() job) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await job();
    } catch (e) {
      _msg(friendlyError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (mounted) await _load();
  }

  Future<void> _open(DriveCopy c) => _run(() => withCopy(context, widget.drive, c, (ctx, zip) => restoreFlow(ctx, zip, archive: c.archive, title: 'محتوى النسخة')));

  Future<void> _save(DriveCopy c) => _run(() => withCopy(context, widget.drive, c, (ctx, zip) async => _msg(await savePackage(ctx, zip, title: 'أين تحفظ النسخة؟') ? 'حُفظت النسخة ✅' : 'أُلغي الحفظ')));

  Future<void> _rename(DriveCopy c) async {
    final field = TextEditingController(text: c.label.label);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تسمية النسخة'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            TextField(key: const Key('copy_name'), controller: field, autofocus: true, maxLength: 60, decoration: const InputDecoration(labelText: 'اسم النسخة', hintText: 'مثال: قبل تبديل الهاتف'), onSubmitted: (v) => Navigator.pop(ctx, v)),
            const Text('يبقى تاريخ النسخة ظاهراً مع الاسم. النسخة التي تسمّيها لا يحذفها التنظيف التلقائي.', style: TextStyle(height: 1.6)),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
          FilledButton(key: const Key('copy_name_ok'), onPressed: () => Navigator.pop(ctx, field.text), child: const Text('حفظ')),
        ],
      ),
    );
    if (name == null || !mounted) return;
    await _run(() async {
      final to = copyNameFor(c, name);
      if (to == c.file.name) return;
      await widget.drive.rename(c.file.id, to);
      _msg('حُفظ الاسم ✅');
    });
  }

  Future<void> _delete(List<DriveCopy> l) async {
    final last = l.length == _all!.length;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l.length == 1 ? 'حذف هذه النسخة؟' : 'حذف ${counted(l.length, 'نسخة', gen: true)}؟'),
        content: SingleChildScrollView(
          child: Text([
            for (final c in l.take(5)) '• ${copyTitle(c)} — ${c.label.kind}',
            if (l.length > 5) 'و${counted(l.length - 5, 'نسخة')} غيرها',
            '',
            if (last) 'انتبه: لن تبقى لك أي نسخة على Google Drive.',
            'تُنقل إلى سلة محذوفات Google Drive، ويمكنك استرجاعها من هناك خلال 30 يوماً. ملفاتك في نيكسا لا تتأثر.',
          ].join('\n'), style: const TextStyle(height: 1.7)),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(style: dangerFilled(ctx), key: const Key('copy_delete_ok'), onPressed: () => Navigator.pop(ctx, true), child: const Text('حذف')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _run(() async {
      var n = 0;
      try {
        for (final c in l) {
          await widget.drive.trash(c.file.id);
          n++;
          _sel.remove(c.file.id);
        }
      } finally {
        if (n > 0) {
          await (await OpLog.instance()).add('حذف نسخ من Google Drive', const [], changes: [for (final c in l.take(n)) '${copyTitle(c)} — ${c.label.kind}']);
          _msg('نُقلت ${counted(n, 'نسخة')} إلى سلة محذوفات Google Drive');
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, tt = Theme.of(context).textTheme;
    final all = _all, shown = [for (final c in all ?? const <DriveCopy>[]) if (_only == null || c.archive == _only) c];
    final bytes = shown.fold(0, (a, c) => a + (c.file.size ?? 0));
    return Scaffold(
      appBar: AppBar(
        leading: _sel.isEmpty ? null : IconButton(key: const Key('copies_clear'), tooltip: 'إلغاء التحديد', icon: const Icon(Icons.close_rounded), onPressed: () => setState(_sel.clear)),
        title: Text(_sel.isEmpty ? 'النسخ المرفوعة' : 'المحدد: ${_sel.length}'),
        actions: _sel.isEmpty
            ? [OnBar(child: IconButton(tooltip: 'تحديث', icon: const Icon(Icons.refresh_rounded), onPressed: _busy ? null : _load))]
            : [
                IconButton(key: const Key('copies_all'), tooltip: 'تحديد الكل', icon: const Icon(Icons.select_all_rounded), onPressed: () => setState(() => _sel.addAll([for (final c in shown) c.file.id]))),
                OnBar(child: IconButton(
                  key: const Key('copies_delete'),
                  tooltip: 'حذف المحدد',
                  icon: const DangerIcon(Icons.delete_outline_rounded),
                  onPressed: _busy ? null : () => _delete([for (final c in all!) if (_sel.contains(c.file.id)) c]),
                )),
              ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1000),
            child: all == null
                ? (_error == null
                    ? const Center(child: CircularProgressIndicator())
                    : EmptyState(icon: Icons.cloud_off_rounded, title: 'تعذّر عرض النسخ', hint: _error, action: 'إعادة المحاولة', onAction: () {
                        setState(() => _error = null);
                        _load();
                      }))
                : all.isEmpty
                    ? const EmptyState(icon: Icons.cloud_queue_rounded, title: 'لا توجد نسخ في Google Drive بعد', hint: 'ارفع أول نسخة من شاشة «النسخ الاحتياطي»')
                    : ListView(padding: const EdgeInsets.all(12), children: [
                        if (_busy) const LinearProgressIndicator(),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
                          child: Text('${counted(shown.length, 'نسخة')} • ${formatSize(bytes)}', key: const Key('copies_total'), style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
                        ),
                        if (all.any((c) => c.archive) && all.any((c) => !c.archive))
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Wrap(spacing: 8, children: [
                              for (final (v, t) in const [(null, 'الكل'), (false, 'الملفات'), (true, 'الأرشيف')])
                                ChoiceChip(label: Text(t), selected: _only == v, onSelected: (_) => setState(() => _only = v)),
                            ]),
                          ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                          child: Text('اضغط على نسخة لترى ما فيها وتستعيد ما تختاره. اضغط مطولاً لتحديد عدة نسخ.', style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.6)),
                        ),
                        for (final c in shown) _card(context, c),
                      ]),
          ),
        ),
      ),
    );
  }

  Widget _card(BuildContext context, DriveCopy c) {
    final cs = Theme.of(context).colorScheme, tt = Theme.of(context).textTheme, on = _sel.contains(c.file.id), l = c.label;
    void toggle() => setState(() => on ? _sel.remove(c.file.id) : _sel.add(c.file.id));
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      color: on ? cs.secondaryContainer : null,
      child: InkWell(
        key: Key('copy_${c.file.id}'),
        onLongPress: toggle,
        onSecondaryTap: toggle,
        onTap: _busy ? null : (_sel.isEmpty ? () => _open(c) : toggle),
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(12, 10, 4, 10),
          child: Row(children: [
            Icon(on ? Icons.check_circle_rounded : (c.archive ? Icons.inventory_2_rounded : Icons.cloud_done_rounded), color: cs.primary, size: 28),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(copyTitle(c), style: const TextStyle(fontWeight: FontWeight.w800, height: 1.4)),
                Text([if (l.label.isNotEmpty && l.when != null) ltr(l.when!), l.kind, if (c.file.size != null) formatSize(c.file.size!), if (l.who.isNotEmpty) l.who].join(' • '),
                    style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.6)),
                if (c.file.description.isNotEmpty) Text(c.file.description, style: tt.bodySmall?.copyWith(height: 1.6)),
              ]),
            ),
            if (_sel.isEmpty)
              PopupMenuButton<_Do>(
                key: Key('copy_menu_${c.file.id}'),
                enabled: !_busy,
                tooltip: 'خيارات',
                onSelected: (v) => switch (v) {
                  _Do.edit => _run(() => editCopy(context, widget.drive, c)),
                  _Do.rename => _rename(c),
                  _Do.save => _save(c),
                  _Do.delete => _delete([c]),
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: _Do.edit, child: ListTile(leading: Icon(Icons.edit_note_rounded), title: Text('تعديل المحتوى'))),
                  PopupMenuItem(value: _Do.rename, child: ListTile(leading: Icon(Icons.drive_file_rename_outline_rounded), title: Text('تسمية'))),
                  PopupMenuItem(value: _Do.save, child: ListTile(leading: Icon(Icons.download_rounded), title: Text('تنزيل إلى الجهاز'))),
                  PopupMenuItem(value: _Do.delete, child: ListTile(leading: DangerIcon(Icons.delete_outline_rounded), title: DangerText('حذف'))),
                ],
              ),
          ]),
        ),
      ),
    );
  }
}
