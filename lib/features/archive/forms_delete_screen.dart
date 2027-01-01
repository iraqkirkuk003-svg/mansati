import 'package:flutter/material.dart';

import '../../core/archive/archive_store.dart';
import '../../core/archive/archive_text.dart';
import '../../core/archive/manual_doc.dart';
import 'archive_ctx.dart';
import '../common/search_box.dart';
import '../../core/ar_text.dart';
import '../common/danger.dart';

/// يحذف وثائق ويرجّع النماذج بدونها (سجل الترحيل، سجل أرقام الكتب، الفهرس)، ويه «تراجع».
/// الوثائق تروح للسلة (ترجع خلال 30 يوم) والتسلسل يتعاد.
Future<bool> deleteDocsFromForms(BuildContext context, ArchiveCtx c, List<ArchiveDoc> docs, {String? what, VoidCallback? onUndo}) async {
  if (docs.isEmpty) return false;
  final s = c.store;
  final inForms = docs.where((d) => d.status == DocStatus.approved).length;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: const DangerIcon(Icons.delete_sweep_rounded),
      title: Text(what ?? (docs.length == 1 ? 'حذف الوثيقة ${showNumber(docs.first.number)}؟' : 'حذف ${counted(docs.length, 'وثيقة', gen: true)}؟')),
      content: Text([
        if (inForms > 0) '${docs.length == 1 ? 'ستُحذف' : 'ستُحذف $inForms مرحّلة'} من كل النماذج: سجل الترحيل وسجل أرقام الكتب والفهرس، ويُعاد التسلسل.',
        'تُنقل إلى سلة المحذوفات ويمكنك استرجاعها خلال 30 يوماً.',
      ].join('\n')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
        FilledButton(
          key: const Key('forms_delete_ok'),
          style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error, foregroundColor: Theme.of(ctx).colorScheme.onError, iconColor: Theme.of(ctx).colorScheme.onError),
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('حذف'),
        ),
      ],
    ),
  );
  if (ok != true || !context.mounted) return false;
  // التراجع يرجّعها بنفس مكانها بالتسلسل (وقت اعتمادها الأصلي)
  final at = {for (final d in docs) d.id: d.approvedAt};
  final touched = clearDocs(s, docs);
  await c.commit(registers: touched);
  if (!context.mounted) return true;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      duration: const Duration(seconds: 8),
      content: Text(docs.length == 1 ? 'حُذفت ${showNumber(docs.first.number)} وأُزيلت من النماذج' : 'حُذفت ${counted(docs.length, 'وثيقة')} وأُزيلت من النماذج'),
      action: SnackBarAction(
        label: 'تراجع',
        onPressed: () async {
          for (final d in docs) {
            s.restore(d);
            d.approvedAt = at[d.id];
          }
          await c.commit(registers: touched);
          onUndo?.call();
        },
      ),
    ));
  return true;
}

/// «حذف من النماذج»: تكتب رقم الوثيقة وتحذفها هي بس، أو تفرّغ النماذج (سنة/قسم/اضبارة) للتجارب.
class FormsDeleteScreen extends StatefulWidget {
  const FormsDeleteScreen({super.key, required this.ctx, required this.yearId, this.folder});
  final ArchiveCtx ctx;
  final String yearId;
  final ArchiveFolder? folder;
  @override
  State<FormsDeleteScreen> createState() => _FormsDeleteScreenState();
}

class _FormsDeleteScreenState extends State<FormsDeleteScreen> {
  ArchiveStore get s => widget.ctx.store;
  late String _yearId = widget.yearId;
  final _q = TextEditingController();
  late String _scope = widget.folder != null ? 'folder' : 'year';
  String? _sectionId;
  late String? _folderId = widget.folder?.id;
  bool _manualOnly = false;
  DocKind? _kind; // null = الصادرة والواردة
  String? _grade; // null = كل الأصناف

  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  /// الوثائق الي رقمها نفس المكتوب (بالسنة، أو بالاضبارة إذا فتحتها منها)
  List<ArchiveDoc> get _hits {
    final k = numberKey(westernDigits(_q.text.trim()));
    if (k.isEmpty) return const [];
    return [
      for (final d in docsToClear(s, yearId: _yearId, folderId: widget.folder?.id))
        if (numberKey(d.number) == k) d,
    ]..sort((a, b) => b.date.compareTo(a.date));
  }

  List<ArchiveDoc> get _scopeDocs => docsToClear(s,
      yearId: _yearId,
      sectionId: _scope == 'section' ? _sectionId : null,
      folderId: _scope == 'folder' ? _folderId : null,
      manualOnly: _manualOnly,
      kind: _kind,
      grade: _grade);

  bool get _scopeReady => _scope == 'year' || (_scope == 'section' && _sectionId != null) || (_scope == 'folder' && _folderId != null);

  String get _scopeName {
    final y = s.years.firstWhere((x) => x.id == _yearId).year;
    return switch (_scope) {
      'section' => 'قسم «${s.sections.firstWhere((x) => x.id == _sectionId).name}»',
      'folder' => 'إضبارة «${s.folders.firstWhere((x) => x.id == _folderId).name}»',
      _ => 'سنة $y كلها',
    };
  }

  List<String> get _filters => [
        if (_kind != null) '${_kind!.label} فقط',
        if (_grade != null) 'صنف $_grade',
        if (_manualOnly) 'المكتوبة فقط',
      ];

  Widget _docTile(ArchiveDoc d) {
    final f = s.folderOf(d);
    return Card(
      child: ListTile(
        key: Key('forms_hit_${d.id}'),
        leading: Icon(d.pages.isEmpty ? Icons.edit_note_rounded : Icons.description_rounded),
        title: Text('${d.kind.label} ${showNumber(d.number)} • ${d.date}'),
        subtitle: Text('${d.subject}\nإضبارة «${f.name}» ${showNumber(f.number)} • ${d.status == DocStatus.approved ? 'مرحّلة في النماذج' : 'جديدة (ليست في النماذج)'}',
            maxLines: 3, overflow: TextOverflow.ellipsis),
        isThreeLine: true,
        trailing: IconButton(
          key: Key('forms_delete_${d.id}'),
          tooltip: 'حذف',
          icon: const DangerIcon(Icons.delete_outline_rounded),
          onPressed: () async {
            await deleteDocsFromForms(context, widget.ctx, [d], onUndo: _refresh);
            _refresh();
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final hits = _hits;
    final secs = s.sectionsOf(_yearId).toList();
    final folders = s.foldersOfYear(_yearId).toList();
    final scopeDocs = _scopeReady ? _scopeDocs : const <ArchiveDoc>[];
    final inForms = scopeDocs.where((d) => d.status == DocStatus.approved).length;
    return Scaffold(
      appBar: AppBar(title: const Text('حذف من النماذج')),
      body: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 24), children: [
        if (widget.folder == null)
          Wrap(spacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
            const Text('السنة:'),
            for (final y in s.years)
              ChoiceChip(
                label: Text('${y.year}'),
                selected: y.id == _yearId,
                onSelected: (_) => setState(() {
                  _yearId = y.id;
                  _sectionId = null;
                  _folderId = null;
                }),
              ),
          ]),
        const SizedBox(height: 8),
        Text('وثيقة برقمها', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 6),
        SearchBox(fieldKey: const Key('forms_search'), controller: _q, hint: 'رقم الوثيقة', onChanged: (_) => setState(() {})),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
          child: Text(widget.folder == null ? 'تُحذف هي فقط، وتُزال من كل النماذج' : 'في إضبارة «${widget.folder!.name}»', style: Theme.of(context).textTheme.bodySmall),
        ),
        const SizedBox(height: 6),
        if (_q.text.trim().isNotEmpty && hits.isEmpty)
          Padding(padding: const EdgeInsets.all(8), child: Text('لا توجد وثيقة بهذا الرقم', style: TextStyle(color: cs.error))),
        for (final d in hits) _docTile(d),
        const Divider(height: 32),
        Text('إفراغ النماذج', style: Theme.of(context).textTheme.titleMedium),
        Text('للتجارب أو لتصحيح الأخطاء: تُحذف كل الوثائق في ما تختاره وتُزال من النماذج (ويمكن استرجاعها من السلة خلال 30 يوماً).',
            style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 8),
        if (widget.folder == null) ...[
          Wrap(spacing: 6, children: [
            ChoiceChip(key: const Key('forms_scope_year'), label: const Text('السنة كلها'), selected: _scope == 'year', onSelected: (_) => setState(() => _scope = 'year')),
            ChoiceChip(key: const Key('forms_scope_section'), label: const Text('قسم'), selected: _scope == 'section', onSelected: (_) => setState(() => _scope = 'section')),
            ChoiceChip(key: const Key('forms_scope_folder'), label: const Text('إضبارة'), selected: _scope == 'folder', onSelected: (_) => setState(() => _scope = 'folder')),
          ]),
          if (_scope == 'section')
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: DropdownButtonFormField<String>(
                key: const Key('forms_section'),
                initialValue: _sectionId,
                decoration: const InputDecoration(labelText: 'القسم'),
                items: [for (final x in secs) DropdownMenuItem(value: x.id, child: Text(x.name))],
                onChanged: (v) => setState(() => _sectionId = v),
              ),
            ),
          if (_scope == 'folder')
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: DropdownButtonFormField<String>(
                key: const Key('forms_folder'),
                initialValue: _folderId,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'الإضبارة'),
                items: [for (final f in folders) DropdownMenuItem(value: f.id, child: Text('${f.name} ${showNumber(f.number)}', overflow: TextOverflow.ellipsis))],
                onChanged: (v) => setState(() => _folderId = v),
              ),
            ),
        ],
        const SizedBox(height: 10),
        Text('النموذج', style: Theme.of(context).textTheme.labelLarge),
        const SizedBox(height: 4),
        Wrap(spacing: 6, runSpacing: 4, children: [
          ChoiceChip(key: const Key('forms_kind_all'), label: const Text('الصادرة والواردة'), selected: _kind == null, onSelected: (_) => setState(() => _kind = null)),
          ChoiceChip(key: const Key('forms_kind_out'), label: const Text('الصادرة فقط'), selected: _kind == DocKind.outgoing, onSelected: (_) => setState(() => _kind = DocKind.outgoing)),
          ChoiceChip(key: const Key('forms_kind_in'), label: const Text('الواردة فقط'), selected: _kind == DocKind.incoming, onSelected: (_) => setState(() => _kind = DocKind.incoming)),
        ]),
        const SizedBox(height: 4),
        Wrap(spacing: 6, runSpacing: 4, children: [
          ChoiceChip(key: const Key('forms_grade_all'), label: const Text('كل الأصناف'), selected: _grade == null, onSelected: (_) => setState(() => _grade = null)),
          for (final g in ArchiveStore.grades)
            ChoiceChip(key: Key('forms_grade_$g'), label: Text('صنف $g'), selected: _grade == g, onSelected: (_) => setState(() => _grade = g)),
        ]),
        SwitchListTile(
          key: const Key('forms_manual_only'),
          contentPadding: EdgeInsets.zero,
          title: const Text('المكتوبة فقط (بدون صورة)'),
          subtitle: const Text('الوثائق المصوّرة تبقى'),
          value: _manualOnly,
          onChanged: (v) => setState(() => _manualOnly = v),
        ),
        const SizedBox(height: 4),
        FilledButton.icon(
          key: const Key('forms_clear'),
          style: FilledButton.styleFrom(backgroundColor: cs.error, foregroundColor: cs.onError, iconColor: cs.onError),
          icon: const Icon(Icons.delete_sweep_rounded),
          label: Text(!_scopeReady
              ? 'اختر ${_scope == 'section' ? 'القسم' : 'الإضبارة'}'
              : scopeDocs.isEmpty
                  ? 'لا توجد وثائق'
                  : 'إفراغ: ${counted(scopeDocs.length, 'وثيقة', gen: true)} ($inForms في النماذج)'),
          onPressed: !_scopeReady || scopeDocs.isEmpty
              ? null
              : () async {
                  // نحسبها وقت الضغط (مو من آخر رسم): وثيقة رجعت بـ«تراجع» تنحسب
                  final now = _scopeDocs;
                  await deleteDocsFromForms(context, widget.ctx, now,
                      what: 'إفراغ النماذج: $_scopeName${_filters.isEmpty ? '' : ' (${_filters.join('، ')})'} — ${counted(now.length, 'وثيقة')}؟', onUndo: _refresh);
                  _refresh();
                },
        ),
      ]),
    );
  }
}
