import 'package:flutter/material.dart';

import '../../core/ar_text.dart';
import '../../core/archive/archive_undo.dart';
import '../../core/errors.dart';
import '../common/pick.dart' show runWithProgress;
import 'archive_ctx.dart';

/// زر «تراجع» في شاشات الأرشفة: آخر العمليات، ولكل واحدة تراجع (والتراجع نفسه يُعاد).
class UndoButton extends StatelessWidget {
  const UndoButton({super.key, required this.ctx, required this.onDone});
  final ArchiveCtx ctx;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) => IconButton(
        key: const Key('archive_undo'),
        tooltip: 'تراجع: آخر العمليات',
        icon: const Icon(Icons.undo_rounded),
        onPressed: () async {
          final did = await showUndo(context, ctx);
          if (did) onDone();
        },
      );
}

String _when(DateTime t) {
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return 'الآن';
  if (d.inMinutes < 60) return 'قبل ${counted(d.inMinutes, 'دقيقة', gen: true)}';
  if (d.inHours < 24) return 'قبل ${counted(d.inHours, 'ساعة', gen: true)}';
  return 'قبل ${counted(d.inDays, 'يوم', gen: true)}';
}

String _title(UndoStep x) => x.redo ? 'إعادة: ${x.label}' : x.label;

/// يرجع true إذا تغيّر شيء.
Future<bool> showUndo(BuildContext context, ArchiveCtx c) async {
  final step = await showModalBottomSheet<UndoStep>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) {
      final list = c.undo.steps.reversed.toList(), cs = Theme.of(ctx).colorScheme;
      return SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.75),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: Text('آخر العمليات', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                list.isEmpty ? 'لا توجد عملية يمكن التراجع عنها بعد.' : 'التراجع يعيد ما غيّرته العملية فقط. ما عدّلته بعدها يبقى كما هو. تبقى العمليات أسبوعين.',
                key: const Key('undo_note'),
                textAlign: TextAlign.center,
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
            ),
            if (list.isNotEmpty)
              Flexible(
                child: ListView(shrinkWrap: true, children: [
                  for (final (i, x) in list.indexed)
                    ListTile(
                      key: Key('undo_row_$i'),
                      leading: Icon(x.redo ? Icons.redo_rounded : Icons.history_rounded, color: i == 0 ? cs.primary : null),
                      title: Text(_title(x), style: TextStyle(fontWeight: i == 0 ? FontWeight.w800 : FontWeight.w600)),
                      subtitle: Text([if (x.detail.isNotEmpty) x.detail, x.summary, _when(x.at)].where((t) => t.isNotEmpty).join('\n'), maxLines: 4, overflow: TextOverflow.ellipsis),
                      trailing: i == 0
                          ? FilledButton(key: const Key('undo_0'), onPressed: () => Navigator.pop(ctx, x), child: Text(x.redo ? 'إعادة' : 'تراجع'))
                          : OutlinedButton(key: Key('undo_$i'), onPressed: () => Navigator.pop(ctx, x), child: Text(x.redo ? 'إعادة' : 'تراجع')),
                    ),
                ]),
              ),
          ]),
        ),
      );
    },
  );
  if (step == null || !context.mounted) return false;
  // ليست الأخيرة، أو كبيرة: سؤال قبلها
  if (step != c.undo.steps.last || step.before.length > 20) {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${step.redo ? 'إعادة' : 'التراجع عن'} «${step.label}»؟'),
        content: SingleChildScrollView(child: Text('${step.detail.isEmpty ? '' : '${step.detail}\n\n'}غيّرت هذه العملية: ${step.summary}.\n\nيمكنك إعادتها بعد التراجع.', style: const TextStyle(height: 1.6))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(key: const Key('undo_yes'), onPressed: () => Navigator.pop(ctx, true), child: Text(step.redo ? 'إعادة' : 'تراجع')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return false;
  }
  return runUndo(context, c, step);
}

Future<bool> runUndo(BuildContext context, ArchiveCtx c, UndoStep step) async {
  final m = ScaffoldMessenger.of(context);
  final rep = await runWithProgress(context, step.redo ? 'جارٍ الإعادة…' : 'جارٍ التراجع…', () async {
    try {
      return await c.undoStep(step);
    } catch (e) {
      // ما رجع منها محفوظ، والباقي كما هو
      await c.commit();
      throw StateError('لم يكتمل التراجع: ${e is StateError ? e.message : friendlyError(e)}');
    }
  });
  if (rep == null) return true;
  final kept = rep.kept;
  m
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      duration: Duration(seconds: kept.isEmpty ? 4 : 10),
      content: Text(
        rep.done == 0
            ? 'لم يتغير شيء: ${kept.isEmpty ? 'رجعت من قبل' : kept.take(3).join('، ')}'
            : '${step.redo ? 'أُعيدت' : 'تم التراجع عن'}: ${step.label}${kept.isEmpty ? '' : '. بقي كما هو: ${kept.take(3).join('، ')}${kept.length > 3 ? ' و${kept.length - 3} غيرها' : ''}'}',
      ),
    ));
  return true;
}
