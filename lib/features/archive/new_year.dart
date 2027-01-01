import 'package:flutter/material.dart';

import '../../core/ar_text.dart';
import '../../core/archive/archive_store.dart';
import '../../core/archive/folder_refs.dart';

/// ساعة الأرشفة (الاختبار يبدّلها ليجرّب أول يوم في السنة).
DateTime Function() archiveClock = DateTime.now;

/// بدأت سنة جديدة ولا توجد في الأرشيف: زر واحد ينشئها بأقسام السنة السابقة وأضابيرها.
class NewYearBanner extends StatelessWidget {
  const NewYearBanner({super.key, required this.store, required this.onCreate});
  final ArchiveStore store;
  final void Function(int year) onCreate;

  /// السنة الناقصة، أو null.
  static int? missingYear(ArchiveStore s) {
    final now = archiveClock().year;
    return s.years.isEmpty || s.years.any((y) => y.year >= now) ? null : now;
  }

  @override
  Widget build(BuildContext context) {
    final y = missingYear(store);
    if (y == null) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme, from = yearToCopy(store, y);
    final n = from == null ? 0 : store.foldersOfYear(from.id).length;
    return Card(
      key: const Key('new_year_banner'),
      color: cs.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('بدأت سنة $y', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: cs.onPrimaryContainer)),
          const SizedBox(height: 4),
          Text(
            from == null ? 'أنشئ سنتها لتبدأ أرشفة كتبها.' : 'أنشئ سنتها من أقسام ${from.year} وأضابيرها (${counted(n, 'إضبارة')})، بلا كتب. تراها وتعدّلها قبل الإنشاء، وسنة ${from.year} تبقى كما هي.',
            style: TextStyle(color: cs.onPrimaryContainer, height: 1.6),
          ),
          const SizedBox(height: 10),
          FilledButton.icon(key: const Key('new_year_go'), icon: const Icon(Icons.event_available_rounded), label: Text('إنشاء سنة $y'), onPressed: () => onCreate(y)),
        ]),
      ),
    );
  }
}

enum LaterYear { keep, move, back }

/// كتاب سنته بعد سنة الإضبارة: يُسأل قبل الحفظ. [moveTo]: وصف مكانه الصحيح إن وُجدت سنته.
Future<LaterYear> askLaterYear(BuildContext context, {required int docYear, required int folderYear, String? moveTo}) async =>
    await showDialog<LaterYear>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const Key('later_year_dialog'),
        title: Text('الكتاب بتاريخ سنة $docYear'),
        content: SingleChildScrollView(
          child: Text(
            'هذه الإضبارة لسنة $folderYear، وتاريخ الكتاب في سنة $docYear.\n${moveTo == null ? 'إن كان التاريخ صحيحاً فأنشئ سنة $docYear أولاً، أو صحّح التاريخ.' : 'مكانه الصحيح: $moveTo.'}',
            style: const TextStyle(height: 1.7),
          ),
        ),
        actions: [
          TextButton(key: const Key('later_year_back'), onPressed: () => Navigator.pop(ctx, LaterYear.back), child: const Text('رجوع')),
          TextButton(key: const Key('later_year_keep'), onPressed: () => Navigator.pop(ctx, LaterYear.keep), child: Text('ابقِه في $folderYear')),
          if (moveTo != null) FilledButton(key: const Key('later_year_move'), onPressed: () => Navigator.pop(ctx, LaterYear.move), child: Text('احفظه في سنة $docYear')),
        ],
      ),
    ) ??
    LaterYear.back;
