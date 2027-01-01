import 'package:flutter/material.dart';

import '../../../core/ar_text.dart';
import '../../../core/archive/other/other_forms.dart';
import '../../../core/errors.dart';
import '../../common/ui.dart' show OnBar;
import '../archive_ctx.dart';

/// تشغيل أي تغيير في «نماذج أخرى»: بقفل المشروع (لا يتزاحم مع الحفظ والمزامنة)، ثم تُحدَّث نسخة نيكسا.
/// يرجع true إذا تم. التنبيه يقول ما لم يُكتب ولماذا.
Future<bool> otherDo(BuildContext context, ArchiveCtx c, Future<String> Function() f, {String said = '', VoidCallback? onUndo}) async {
  final m = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
  try {
    final why = await c.store.exclusive(f);
    c.mirror.schedule();
    final t = [if (said.isNotEmpty) said, if (why.isNotEmpty) why].join('\n');
    if (t.isNotEmpty) m.showSnackBar(SnackBar(content: Text(t), action: onUndo == null ? null : SnackBarAction(label: 'تراجع', onPressed: onUndo)));
    return true;
  } catch (e) {
    m.showSnackBar(SnackBar(content: Text('تعذّر: ${friendlyError(e)}')));
    return false;
  }
}

IconData otherIcon(OtherType t) => switch (t) {
      OtherType.text => Icons.short_text_rounded,
      OtherType.long => Icons.notes_rounded,
      OtherType.number => Icons.numbers_rounded,
      OtherType.date => Icons.calendar_month_rounded,
      OtherType.choice => Icons.arrow_drop_down_circle_rounded,
      OtherType.seq => Icons.format_list_numbered_rounded,
    };

/// زر «تراجع» لنماذج أخرى وحدها (تراجع الأرشفة لا يشملها، وتراجعها لا يمس الأرشفة).
class OtherUndoButton extends StatelessWidget {
  const OtherUndoButton({super.key, required this.ctx, required this.store, required this.onDone});
  final ArchiveCtx ctx;
  final OtherStore store;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) => OnBar(
          child: IconButton(
        key: const Key('other_undo'),
        tooltip: 'تراجع: آخر العمليات',
        icon: const Icon(Icons.undo_rounded),
        onPressed: store.steps.isEmpty
            ? null
            : () async {
                final x = await showModalBottomSheet<OtherStep>(
                  context: context,
                  showDragHandle: true,
                  isScrollControlled: true,
                  builder: (ctx) => SafeArea(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.7),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        const Text('آخر العمليات في النماذج الأخرى', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                          child: Text('التراجع يعيد ما غيّرته العملية فقط، ويمكن إعادتها. تبقى العمليات أسبوعين.', textAlign: TextAlign.center, style: Theme.of(ctx).textTheme.bodySmall),
                        ),
                        Flexible(
                          child: ListView(shrinkWrap: true, children: [
                            for (final (i, s) in store.steps.reversed.indexed)
                              ListTile(
                                leading: Icon(s.redo ? Icons.redo_rounded : Icons.history_rounded),
                                title: Text(s.redo ? 'إعادة: ${s.label}' : s.label, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: i == 0 ? FontWeight.w800 : FontWeight.w600)),
                                subtitle: Text(_when(s.at)),
                                trailing: FilledButton.tonal(key: Key('other_undo_$i'), onPressed: () => Navigator.pop(ctx, s), child: Text(s.redo ? 'إعادة' : 'تراجع')),
                              ),
                          ]),
                        ),
                      ]),
                    ),
                  ),
                );
                if (x == null || !context.mounted) return;
                if (await otherDo(context, ctx, () => store.undo(x), said: x.redo ? 'أُعيد: ${x.label}' : 'تم التراجع عن: ${x.label}')) onDone();
              },
      ));
}

String _when(DateTime t) {
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return 'الآن';
  if (d.inMinutes < 60) return 'قبل ${counted(d.inMinutes, 'دقيقة', gen: true)}';
  if (d.inHours < 24) return 'قبل ${counted(d.inHours, 'ساعة', gen: true)}';
  return 'قبل ${counted(d.inDays, 'يوم', gen: true)}';
}

/// وصف قصير للنموذج: «جدول • 12 سطراً».
String otherAbout(OtherForm f) => f.table ? 'جدول • ${counted(f.live.length, 'سطر')}' : 'استمارة • ${counted(f.live.length, 'ورقة')}';
