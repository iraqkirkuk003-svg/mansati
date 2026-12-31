import 'package:flutter/material.dart';

import '../../core/ar_text.dart';
import '../../core/archive/archive_store.dart';
import '../../core/archive/archive_text.dart';
import 'archive_ctx.dart';
import 'doc_intake.dart';
import 'doc_screen.dart';

/// إضافة وثيقة من شاشة الأرشفة مباشرة، بلا فتح قسم أو إضبارة: كل كتاب (مصوّر أو مكتوب) يذهب إلى إضبارته
/// حسب رقمها في أي قسم من السنة، وتظهر هنا قائمة بما أُضيف ومكانه.
class QuickAddScreen extends StatefulWidget {
  const QuickAddScreen({super.key, required this.ctx, required this.yearId});
  final ArchiveCtx ctx;
  final String yearId;
  @override
  State<QuickAddScreen> createState() => _QuickAddScreenState();
}

class _QuickAddScreenState extends State<QuickAddScreen> with DocIntake<QuickAddScreen> {
  late String _yearId = widget.yearId;
  bool _busy = false;
  final _done = <ArchiveDoc>[];

  ArchiveStore get s => widget.ctx.store;

  @override
  ArchiveCtx get intakeCtx => widget.ctx;
  @override
  ArchiveFolder? get intakeFolder => null;
  @override
  String get intakeYearId => _yearId;
  @override
  void intakeBusy(bool on) {
    if (mounted) setState(() => _busy = on);
  }

  @override
  void intakeAdded(List<ArchiveDoc> docs) {
    if (mounted) setState(() => _done.insertAll(0, docs.reversed));
  }

  Future<void> _add(DocKind kind) async {
    if (s.foldersOfYear(_yearId).isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('لا توجد أضابير في هذه السنة بعد: أضف قسماً وإضبارة أولاً')));
      return;
    }
    final before = {for (final d in s.docs) d.id};
    await addDocs(kind);
    if (!mounted) return;
    // المكتوبة تُحفظ من شاشتها
    final shown = {for (final d in _done) d.id};
    setState(() => _done.insertAll(0, [for (final d in s.docs.reversed) if (!before.contains(d.id) && !shown.contains(d.id) && !d.isDeleted) d]));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, tt = Theme.of(context).textTheme;
    final list = [for (final d in _done) if (s.docs.contains(d) && !d.isDeleted) d];
    return Scaffold(
      appBar: AppBar(title: const Text('إضافة وثيقة')),
      body: AbsorbPointer(
        absorbing: _busy,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 900),
            child: ListView(padding: const EdgeInsets.all(14), children: [
              if (_busy) const Padding(padding: EdgeInsets.only(bottom: 10), child: LinearProgressIndicator()),
              Text('لا حاجة لفتح قسم أو إضبارة: يُقرأ رقم الإضبارة من الكتاب فيُحفظ في إضبارته وقسمه. وإذا لم يُقرأ الرقم بوضوح تُعرض لك صورة الكتاب لتختار إضبارته.',
                  style: tt.bodyMedium?.copyWith(height: 1.7)),
              const SizedBox(height: 12),
              if (s.years.length > 1) ...[
                Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  const Text('السنة:'),
                  for (final y in s.years)
                    ChoiceChip(key: Key('quick_year_${y.year}'), label: Text('${y.year}'), selected: y.id == _yearId, onSelected: (_) => setState(() => _yearId = y.id)),
                ]),
                const SizedBox(height: 12),
              ],
              Row(children: [
                Expanded(child: FilledButton.icon(key: const Key('quick_out'), icon: const Icon(Icons.call_made_rounded), label: const Text('كتب صادرة'), onPressed: () => _add(DocKind.outgoing))),
                const SizedBox(width: 10),
                Expanded(child: FilledButton.icon(key: const Key('quick_in'), icon: const Icon(Icons.call_received_rounded), label: const Text('كتب واردة'), onPressed: () => _add(DocKind.incoming))),
              ]),
              const SizedBox(height: 18),
              if (list.isNotEmpty) Text('أُضيفت الآن (${counted(list.length, 'وثيقة', gen: true)})', style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              for (final d in list)
                Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  clipBehavior: Clip.antiAlias,
                  child: ListTile(
                    key: Key('quick_doc_${d.id}'),
                    leading: Icon(d.status == DocStatus.approved ? Icons.check_circle_rounded : Icons.rate_review_rounded, color: d.status == DocStatus.approved ? cs.primary : cs.error),
                    title: Text('${d.kind.label} ${d.number.isEmpty ? 'بلا رقم' : showNumber(d.number)}${d.subject.isEmpty ? '' : ' — ${d.subject}'}', maxLines: 2, overflow: TextOverflow.ellipsis),
                    subtitle: Text(
                      '${s.sectionOf(s.folderOf(d)).name} ← ${s.folderOf(d).name} ${showNumber(s.folderOf(d).number)}\n${d.status == DocStatus.approved ? 'رُحّلت إلى النموذج (التسلسل ${s.seqOf(d)})' : 'تحتاج إلى مراجعتك: اضغط لتكملها وتعتمدها'}',
                      style: const TextStyle(height: 1.6),
                    ),
                    isThreeLine: true,
                    onTap: () async {
                      await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => DocScreen(ctx: widget.ctx, doc: d)));
                      if (mounted) setState(() {});
                    },
                  ),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}
