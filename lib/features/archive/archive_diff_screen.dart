import 'package:flutter/material.dart';

import '../../core/archive/archive_diff.dart';
import '../../core/ar_text.dart';

/// مقارنة الأرشيف الجاي ويه الموجود (قبل أي تغيير): كل سنة وقسم واضبارة ووثيقة وحالتها،
/// وبالآخر تختار: دمج، تبديل (الموجود ينحفظ نسخة)، أو إلغاء. يرجع 'merge' أو 'replace' أو null.
class ArchiveDiffScreen extends StatefulWidget {
  const ArchiveDiffScreen({super.key, required this.diff, required this.source});
  final ArchiveDiff diff;

  /// من وين جاي (اسم الحزمة أو المجلد)
  final String source;
  @override
  State<ArchiveDiffScreen> createState() => _ArchiveDiffScreenState();
}

Color diffColor(DiffStatus s, ColorScheme cs) => switch (s) {
      DiffStatus.add => Colors.green.shade600,
      DiffStatus.update => Colors.blue.shade600,
      DiffStatus.same => cs.outline,
      DiffStatus.keep => Colors.orange.shade700,
      DiffStatus.skip => cs.error,
      DiffStatus.localOnly => Colors.purple.shade400,
    };

IconData diffIcon(DiffStatus s) => switch (s) {
      DiffStatus.add => Icons.add_circle_rounded,
      DiffStatus.update => Icons.sync_rounded,
      DiffStatus.same => Icons.check_circle_outline_rounded,
      DiffStatus.keep => Icons.compare_arrows_rounded,
      DiffStatus.skip => Icons.block_rounded,
      DiffStatus.localOnly => Icons.phone_android_rounded,
    };

class _ArchiveDiffScreenState extends State<ArchiveDiffScreen> {
  /// الحالات الي تبين (افتراضياً كل شي إلا المطابق، حتى الفروقات تبين أول)
  final _show = {...DiffStatus.values}..remove(DiffStatus.same);

  ArchiveDiff get d => widget.diff;

  bool _visible(DiffNode n) => _show.contains(n.status) || n.children.any(_visible);

  Widget _node(DiffNode n, ColorScheme cs, int depth) {
    final kids = [for (final c in n.children) if (_visible(c)) c];
    final c = diffColor(n.status, cs);
    final title = Row(children: [
      Icon(diffIcon(n.status), color: c, size: 20),
      const SizedBox(width: 8),
      Expanded(child: Text(n.title, style: TextStyle(fontWeight: n.level == 'doc' ? FontWeight.w500 : FontWeight.w700))),
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(color: c.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(10)),
        child: Text(n.status.label, style: TextStyle(color: c, fontSize: 12, fontWeight: FontWeight.w600)),
      ),
    ]);
    final notes = n.notes.isEmpty
        ? null
        : Padding(
            padding: const EdgeInsetsDirectional.only(start: 28, top: 2),
            child: Text(n.notes.join('\n'), style: Theme.of(context).textTheme.bodySmall),
          );
    if (kids.isEmpty) {
      return Padding(
        key: ValueKey('diff_${n.level}_${n.title}'),
        padding: EdgeInsetsDirectional.only(start: 12.0 * depth, top: 6, bottom: 6, end: 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [title, if (notes != null) notes]),
      );
    }
    final docs = n.docs.toList();
    final sub = n.level == 'doc'
        ? null
        : [
            for (final s in DiffStatus.values)
              if (docs.where((x) => x.status == s).isNotEmpty) '${docs.where((x) => x.status == s).length} ${s.label}',
          ].join(' • ');
    return Padding(
      padding: EdgeInsetsDirectional.only(start: 12.0 * depth),
      child: ExpansionTile(
        key: ValueKey('diff_${n.level}_${n.title}'),
        // الاضبارة المطابقة تنفتح وحدها إذا جوّاها شي ينضاف أو يتغير (حتى ما يختفي)
        initiallyExpanded: n.level != 'folder' || n.status != DiffStatus.same || docs.any((x) => x.status != DiffStatus.same),
        tilePadding: const EdgeInsetsDirectional.only(start: 4, end: 8),
        title: title,
        subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (notes != null) notes,
          if (sub != null && sub.isNotEmpty) Padding(padding: const EdgeInsetsDirectional.only(start: 28), child: Text('وثائق: $sub', style: Theme.of(context).textTheme.bodySmall)),
        ]),
        children: [for (final k in kids) _node(k, cs, depth + 1)],
      ),
    );
  }

  Widget _countRow(String label, String level, ColorScheme cs) {
    final parts = [
      for (final s in DiffStatus.values)
        if (d.count(level, s) > 0) (s, d.count(level, s)),
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: 70, child: Text(label, style: const TextStyle(fontWeight: FontWeight.w700))),
        Expanded(
          child: Wrap(spacing: 10, runSpacing: 2, children: [
            if (parts.isEmpty) const Text('—'),
            for (final (s, n) in parts) Text('$n ${s.label}', style: TextStyle(color: diffColor(s, cs), fontWeight: FontWeight.w600)),
          ]),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final localOnlyDocs = d.count('doc', DiffStatus.localOnly);
    return Scaffold(
      appBar: AppBar(title: const Text('مقارنة الأرشيف')),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            FilledButton.icon(
              key: const Key('diff_merge'),
              icon: const Icon(Icons.merge_rounded),
              label: const Text('دمج: يُضاف الجديد ويُحدَّث الأحدث، ولا يُحذف شيء'),
              onPressed: () => Navigator.pop(context, 'merge'),
            ),
            const SizedBox(height: 6),
            OutlinedButton.icon(
              key: const Key('diff_replace'),
              icon: const Icon(Icons.swap_horiz_rounded),
              label: Text(localOnlyDocs > 0
                  ? 'استبدال بالوارد (يُحفظ الموجود نسخةً، و${counted(localOnlyDocs, 'وثيقة', adj: 'موجود')} هنا فقط ستذهب معها)'
                  : 'استبدال بالوارد (يُحفظ الموجود نسخةً قديمة)'),
              onPressed: () => Navigator.pop(context, 'replace'),
            ),
            TextButton(key: const Key('diff_cancel'), onPressed: () => Navigator.pop(context), child: const Text('إلغاء (لن يتغير شيء)')),
          ]),
        ),
      ),
      body: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 16), children: [
        Text('من: ${widget.source}', style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 6),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (d.identical)
                Text('الأرشيفان متطابقان: لا يوجد ما يُضاف أو يتغير ✓', style: TextStyle(color: cs.primary, fontWeight: FontWeight.w700))
              else
                const Text('الخلاصة (قبل أي تغيير):', style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              _countRow('السنوات', 'year', cs),
              _countRow('الأقسام', 'section', cs),
              _countRow('الاضابير', 'folder', cs),
              _countRow('الوثائق', 'doc', cs),
            ]),
          ),
        ),
        const SizedBox(height: 6),
        Wrap(spacing: 6, runSpacing: 4, children: [
          for (final s in DiffStatus.values)
            FilterChip(
              key: Key('diff_filter_${s.name}'),
              avatar: Icon(diffIcon(s), size: 16, color: diffColor(s, cs)),
              label: Text(s.label),
              selected: _show.contains(s),
              onSelected: (v) => setState(() => v ? _show.add(s) : _show.remove(s)),
            ),
        ]),
        const SizedBox(height: 6),
        for (final y in d.years)
          if (_visible(y)) Card(child: _node(y, cs, 0)),
      ]),
    );
  }
}
