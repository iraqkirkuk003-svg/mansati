import 'package:flutter/material.dart';

import '../../core/archive/archive_diff.dart';
import '../../core/archive/archive_sync.dart' show MergeChoice;
import '../../core/ar_text.dart';

/// ما قرره المستخدم بعد المقارنة: 'merge' أو 'replace'، وما أزاله أو اختاره من الوارد.
typedef DiffDecision = ({String act, MergeChoice choice});

/// مقارنة الأرشيف الوارد بالموجود قبل أي تغيير: كل سنة وقسم وإضبارة ووثيقة وحالتها. المحدد يُؤخذ:
/// يمكن إزالة ما لا تريده، واختيار الوارد بدل الموجود عند الاختلاف. يرجع القرار، أو null (إلغاء).
class ArchiveDiffScreen extends StatefulWidget {
  const ArchiveDiffScreen({super.key, required this.diff, required this.source, this.canReplace = true, this.linked = false, this.auto = false});
  final ArchiveDiff diff;

  /// من وين جاي (اسم الحزمة أو المجلد)
  final String source;

  /// «استبدال بالوارد» معروض.
  final bool canReplace;

  /// جهاز يتزامن مع هذا المشروع: ما فيه يصل كله في كل مزامنة، فلا يُزال منه شيء هنا؛ والاختلاف تحسمه أنت.
  final bool linked;

  /// المشروع نفسه، والمزامنة التلقائية تعمل: ما يتركه هنا يصل لاحقاً، فيُقال له.
  final bool auto;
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
  final _skip = <String>{}, _force = <String>{}, _flipped = <DiffNode>{};
  bool _settings = true;

  ArchiveDiff get d => widget.diff;

  bool _visible(DiffNode n) => _show.contains(n.status) || n.children.any(_visible);
  bool _canPick(DiffNode n) => n.canPick && (!widget.linked || n.status == DiffStatus.keep);
  bool _taken(DiffNode n) => n.status == DiffStatus.keep ? _force.contains(n.key) : !_skip.contains(n.key);
  Iterable<DiffNode> _all(DiffNode n) sync* {
    yield n;
    for (final c in n.children) {
      yield* _all(c);
    }
  }

  void _set(DiffNode n, bool v) => n.status == DiffStatus.keep ? (v ? _force.add(n.key) : _force.remove(n.key)) : (v ? _skip.remove(n.key) : _skip.add(n.key));

  /// الضغط على سنة أو قسم أو إضبارة: كل الجديد والمحدَّث تحتها. المختلف يُختار وحده، حتى لا يُبدَّل عملك بضغطة.
  void _toggle(DiffNode n, List<DiffNode> up, bool v) => setState(() {
        if (_canPick(n)) _set(n, v);
        // المختلف: اسمها أو حقولها وحدها، وما تحتها كما اختاره
        for (final c in n.status == DiffStatus.keep ? const <DiffNode>[] : _all(n).skip(1)) {
          if (_canPick(c) && c.status != DiffStatus.keep) _set(c, v);
        }
        // وثيقة داخل إضبارة جديدة: الإضبارة والقسم والسنة معها
        if (v) {
          for (final p in up) {
            if (p.status == DiffStatus.add) _skip.remove(p.key);
          }
        }
      });

  bool? _state(DiffNode n) {
    if (n.children.isEmpty || n.status == DiffStatus.keep) return _taken(n);
    final under = _all(n).where((x) => _canPick(x) && x.status != DiffStatus.keep).toList(), on = under.where(_taken).length;
    return on == 0 ? false : (on == under.length ? true : null);
  }

  /// مفتوحة من البداية إذا كان فيها فرق. آلاف الوثائق: الإضبارة تبدأ مطوية.
  bool _open(DiffNode n) => (n.level != 'folder' || (n.children.length <= 40 && (n.status != DiffStatus.same || n.docs.any((x) => x.status != DiffStatus.same)))) != _flipped.contains(n);

  /// الشجرة سطوراً: لا يُرسم إلا ما على الشاشة.
  void _flat(DiffNode n, int depth, List<DiffNode> up, List<(DiffNode, int, List<DiffNode>)> out) {
    if (!_visible(n)) return;
    out.add((n, depth, up));
    if (!_open(n)) return;
    for (final c in n.children) {
      _flat(c, depth + 1, [...up, n], out);
    }
  }

  Widget _row(DiffNode n, int depth, List<DiffNode> up, ColorScheme cs) {
    final c = diffColor(n.status, cs), kids = n.children.any(_visible), soft = Theme.of(context).textTheme.bodySmall, force = n.status == DiffStatus.keep;
    final picks = _canPick(n) || (!widget.linked && !force && _all(n).any((x) => _canPick(x) && x.status != DiffStatus.keep));
    final docs = n.level == 'doc' ? const <DiffNode>[] : n.docs.toList();
    final sub = [
      for (final s in DiffStatus.values)
        if (docs.where((x) => x.status == s).isNotEmpty) '${docs.where((x) => x.status == s).length} ${s.label}',
    ].join(' • ');
    final off = (n.status == DiffStatus.add || n.status == DiffStatus.update) && !_taken(n);
    return InkWell(
      key: ValueKey('diff_${n.level}_${n.title}'),
      onTap: kids ? () => setState(() => _flipped.contains(n) ? _flipped.remove(n) : _flipped.add(n)) : (picks ? () => _toggle(n, up, _state(n) != true) : null),
      child: Padding(
        padding: EdgeInsetsDirectional.only(start: 12.0 * depth, top: 4, bottom: 4, end: 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (picks)
            SizedBox(width: 40, height: 32, child: Checkbox(key: ValueKey('diff_pick_${n.key}'), tristate: true, value: _state(n), onChanged: (_) => _toggle(n, up, _state(n) != true)))
          else
            SizedBox(width: 40, height: 32, child: Icon(diffIcon(n.status), color: c, size: 20)),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 5),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(n.title, style: TextStyle(fontWeight: n.level == 'doc' ? FontWeight.w500 : FontWeight.w700, decoration: off ? TextDecoration.lineThrough : null)),
                if (n.notes.isNotEmpty) Text(n.notes.join('\n'), style: soft),
                if (sub.isNotEmpty) Text('وثائق: $sub', style: soft),
                if (force && _canPick(n)) Text(_taken(n) ? 'يُؤخذ الوارد بدل الموجود' : 'يبقى الموجود. حدّده لأخذ الوارد', style: soft?.copyWith(color: cs.primary, fontWeight: FontWeight.w700)),
              ]),
            ),
          ),
          const SizedBox(width: 6),
          Container(
            margin: const EdgeInsets.only(top: 5),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(color: c.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(10)),
            child: Text(force && _taken(n) ? 'يُؤخذ الوارد' : n.status.label, style: TextStyle(color: c, fontSize: 12, fontWeight: FontWeight.w600)),
          ),
          if (kids) Padding(padding: const EdgeInsets.only(top: 4), child: Icon(_open(n) ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 22)),
        ]),
      ),
    );
  }

  void _done(String act) => Navigator.pop<DiffDecision>(context, (act: act, choice: MergeChoice(skip: {..._skip}, force: {..._force}, settings: _settings)));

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
    final localOnlyDocs = d.count('doc', DiffStatus.localOnly), nodes = <(DiffNode, int, List<DiffNode>)>[];
    for (final y in d.years) {
      _flat(y, 0, const [], nodes);
    }
    final custom = _skip.isNotEmpty || _force.isNotEmpty || !_settings;
    return Scaffold(
      appBar: AppBar(title: const Text('مقارنة الأرشيف')),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            FilledButton.icon(
              key: const Key('diff_merge'),
              icon: const Icon(Icons.merge_rounded),
              label: Text(widget.linked
                  ? 'زامن الآن'
                  : custom
                      ? 'ادمج المحدد فقط، ولا يُحذف شيء'
                      : 'دمج: يُضاف الجديد ويُحدَّث الأحدث، ولا يُحذف شيء'),
              onPressed: () => _done('merge'),
            ),
            if (widget.canReplace) const SizedBox(height: 6),
            if (widget.canReplace) OutlinedButton.icon(
              key: const Key('diff_replace'),
              icon: const Icon(Icons.swap_horiz_rounded),
              label: Text(localOnlyDocs > 0
                  ? 'استبدال بالوارد (يُحفظ الموجود نسخةً، و${counted(localOnlyDocs, 'وثيقة', adj: 'موجود')} هنا فقط ستذهب معها)'
                  : 'استبدال بالوارد (يُحفظ الموجود نسخةً قديمة)'),
              onPressed: () => _done('replace'),
            ),
            TextButton(key: const Key('diff_cancel'), onPressed: () => Navigator.pop(context), child: const Text('إلغاء (لن يتغير شيء)')),
          ]),
        ),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1000),
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
            itemCount: nodes.length + 1,
            itemBuilder: (_, i) => i > 0 ? _row(nodes[i - 1].$1, nodes[i - 1].$2, nodes[i - 1].$3, cs) : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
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
              _countRow('الأضابير', 'folder', cs),
              _countRow('الوثائق', 'doc', cs),
            ]),
          ),
        ),
        const SizedBox(height: 6),
        Wrap(spacing: 6, runSpacing: 4, children: [
          for (final s in DiffStatus.values.where((s) => d.counts.values.any((m) => m[s]! > 0)))
            FilterChip(
              key: Key('diff_filter_${s.name}'),
              avatar: Icon(diffIcon(s), size: 16, color: diffColor(s, cs)),
              label: Text(s.label),
              showCheckmark: false,
              selected: _show.contains(s),
              onSelected: (v) => setState(() => v ? _show.add(s) : _show.remove(s)),
            ),
        ]),
        if (!widget.linked)
          CheckboxListTile(
            key: const Key('diff_settings'),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: _settings,
            onChanged: (v) => setState(() => _settings = v ?? true),
            title: const Text('المرجع والوحدات والنماذج وما تعلّمه البرنامج'),
            subtitle: const Text('يُضاف الناقص فقط. للاختيار منها: المرجع ← من مشروع أو جهاز آخر'),
          ),
        Text(widget.linked ? 'كل ما رفعه الجهاز الآخر يصل بالمزامنة. المختلف يبقى كما هو هنا، إلا إذا حددته فيُؤخذ الوارد.' : 'المحدد يُؤخذ. أزل ما لا تريده، وحدّد «مختلف» إذا أردت الوارد بدل الموجود. يمكنك التراجع بعد الدمج.${widget.auto ? '\nالمزامنة التلقائية تعمل لهذا المشروع: ما تتركه هنا يصل في المزامنة القادمة. أوقفها من «النسخ والمزامنة» إذا لم ترده.' : ''}', style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 6),
      ]),
          ),
        ),
      ),
    );
  }
}
