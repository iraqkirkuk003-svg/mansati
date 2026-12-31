import 'package:flutter/material.dart';

import '../../core/ar_text.dart';
import '../../core/archive/archive_text.dart' show arabicKey;
import '../../surfaces.dart';
import '../common/hint.dart';
import '../common/search_box.dart';
import 'content_tree.dart';

/// تفاصيل نسخة، واختيار ما يُرفع أو يُستعاد: كل مجموعة تُفتح، وكل ملف وإضبارة له مربع، مع بحث وعدد وحجم المحدد.
/// ترجع مفاتيح المختار، أو null إذا رجع المستخدم. بلا [action] تعرض فقط (تقرير).
class BackupContentScreen extends StatefulWidget {
  const BackupContentScreen({super.key, required this.title, required this.tree, this.action, this.actionIcon = Icons.check_rounded, this.selected = const {}, this.note, this.head, this.empty = 'لا يوجد شيء هنا', this.open = const {}});
  final String title;
  final List<PickNode> tree;

  /// نص زر التنفيذ، مثل «رفع المحدد».
  final String? action;
  final IconData actionIcon;

  /// المحدد عند الفتح.
  final Set<String> selected;

  /// شرح فوق القائمة، و[head] سطر نتيجة بارز (تقرير).
  final String? note, head;
  final String empty;

  /// مجموعات مفتوحة من البداية.
  final Set<String> open;

  @override
  State<BackupContentScreen> createState() => BackupContentScreenState();
}

class BackupContentScreenState extends State<BackupContentScreen> {
  late final _sel = {...widget.selected};
  late final _open = {...widget.open};
  final _find = TextEditingController();
  bool _onlyPicked = false;

  bool get _pick => widget.action != null;
  Iterable<PickNode> get _leaves => widget.tree.expand((n) => n.leaves);

  @override
  void dispose() {
    _find.dispose();
    super.dispose();
  }

  bool? _state(PickNode n) {
    var on = false, off = false;
    for (final l in n.leaves) {
      if (l.locked) continue;
      _sel.contains(l.key) ? on = true : off = true;
      if (on && off) return null;
    }
    return on;
  }

  void _toggle(PickNode n) => setState(() {
        final all = [for (final l in n.leaves) if (!l.locked) l.key];
        all.every(_sel.contains) ? _sel.removeAll(all) : _sel.addAll(all);
      });

  /// الأسطر الظاهرة: ما فُتح، أو نتائج البحث بمجموعاتها.
  List<(PickNode, int)> _rows() {
    final q = arabicKey(_find.text.trim()), out = <(PickNode, int)>[];
    bool hit(PickNode n) => (q.isEmpty || n.searchKey.contains(q)) && (!_onlyPicked || _sel.contains(n.key));
    void walk(PickNode n, int depth, bool all) {
      final filtering = q.isNotEmpty || _onlyPicked;
      if (!n.isGroup) {
        if (all && (!_onlyPicked || _sel.contains(n.key)) || hit(n)) out.add((n, depth));
        return;
      }
      // اسم المجموعة نفسه يطابق: كل ما فيها
      final whole = q.isNotEmpty && n.searchKey.contains(q);
      if (filtering && !(all || whole ? n.leaves.any((l) => !_onlyPicked || _sel.contains(l.key)) : n.leaves.any(hit))) return;
      out.add((n, depth));
      if (filtering || _open.contains(n.key)) {
        for (final c in n.children) {
          walk(c, depth + 1, all || whole);
        }
      }
    }

    for (final n in widget.tree) {
      walk(n, 0, false);
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, tt = Theme.of(context).textTheme;
    final rows = _rows(), total = PickTotals(_leaves);
    final free = [for (final l in _leaves) if (!l.locked) l.key], allOn = free.isNotEmpty && free.every(_sel.contains);
    final chosen = PickTotals(_leaves.where((l) => _sel.contains(l.key)));
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1000),
            child: widget.tree.isEmpty
                ? EmptyState(icon: Icons.inbox_rounded, title: widget.empty)
                : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    // ثابت فوق القائمة: البحث والتحديد بمتناول اليد مهما نزلت
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                      child: SearchBox(compact: true, fieldKey: const Key('content_search'), controller: _find, hint: 'ابحث باسم ملف أو إضبارة', onChanged: (_) => setState(() {})),
                    ),
                    if (_pick)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
                        child: Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, spacing: 8, children: [
                          TextButton.icon(
                            key: const Key('content_all'),
                            icon: Icon(allOn ? Icons.remove_done_rounded : Icons.done_all_rounded, size: 20),
                            label: Text(allOn ? 'إلغاء التحديد' : 'تحديد الكل'),
                            onPressed: free.isEmpty ? null : () => setState(() => allOn ? _sel.clear() : _sel.addAll(free)),
                          ),
                          FilterChip(key: const Key('content_only'), label: const Text('المحدد فقط'), selected: _onlyPicked, onSelected: (v) => setState(() => _onlyPicked = v)),
                        ]),
                      ),
                    Expanded(
                      child: ListView.builder(
                        key: const Key('content_list'),
                        padding: const EdgeInsets.fromLTRB(12, 12, 12, 16),
                        itemCount: rows.length + 1,
                        itemBuilder: (context, i) {
                          if (i == 0) {
                            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                              if (widget.head != null)
                                Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(widget.head!, key: const Key('content_head'), style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w800, height: 1.5))),
                              Wrap(key: const Key('content_totals'), spacing: 8, runSpacing: 8, children: [
                                for (final (icon, t) in total.parts) Chip(avatar: Icon(icon, size: 18), label: Text(t), visualDensity: VisualDensity.compact),
                              ]),
                              if (widget.note != null)
                                Padding(padding: const EdgeInsets.only(top: 8), child: Text(widget.note!, style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.6))),
                              const SizedBox(height: 10),
                              if (rows.isEmpty) Padding(padding: const EdgeInsets.all(24), child: Text(_onlyPicked && _find.text.isEmpty ? 'لم تحدد شيئاً' : 'لا توجد نتيجة', textAlign: TextAlign.center)),
                            ]);
                          }
                          final (n, depth) = rows[i - 1];
                          return _row(context, n, depth);
                        },
                      ),
                    ),
                    if (_pick)
                      Material(
                        color: Surfaces.of(context).gold ? cs.surfaceContainerLow : cs.surfaceContainer,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
                            Text(
                              free.isEmpty
                                  ? 'كل ما في هذه النسخة موجود عندك'
                                  : (chosen.items == 0 ? 'لم تحدد شيئاً بعد' : 'المحدد: ${[if (chosen.parts.isNotEmpty) '$chosen', if (_sel.contains('s') || _sel.contains('+s')) 'الإعدادات'].join(' • ')}'),
                              key: const Key('content_chosen'),
                              textAlign: TextAlign.center,
                              style: tt.bodyMedium?.copyWith(fontWeight: FontWeight.w700, height: 1.5),
                            ),
                            const SizedBox(height: 8),
                            FilledButton.icon(
                              key: const Key('content_go'),
                              icon: Icon(widget.actionIcon),
                              label: Text(widget.action!),
                              onPressed: chosen.items == 0 ? null : () => Navigator.pop(context, {..._sel}),
                            ),
                          ]),
                        ),
                      ),
                  ]),
          ),
        ),
      ),
    );
  }

  Widget _row(BuildContext context, PickNode n, int depth) {
    final cs = Theme.of(context).colorScheme, tt = Theme.of(context).textTheme;
    final group = n.isGroup, open = _open.contains(n.key) || _find.text.trim().isNotEmpty || _onlyPicked;
    final sub = group ? '${PickTotals(n.leaves)}' : n.subtitle;
    void tap() {
      if (group) {
        setState(() => _open.contains(n.key) ? _open.remove(n.key) : _open.add(n.key));
      } else if (_pick && !n.locked) {
        _toggle(n);
      }
    }

    return Padding(
      padding: EdgeInsetsDirectional.only(start: depth * 16.0, bottom: 6),
      child: Material(
        color: group ? cs.surfaceContainerHigh.withValues(alpha: 0.7) : cs.surfaceContainerLow.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: Key('node_${n.key}'),
          onTap: group || _pick && !n.locked ? tap : null,
          child: Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(4, 6, 10, 6),
            child: Row(children: [
              if (_pick)
                Checkbox(
                  key: Key('pick_${n.key}'),
                  tristate: true,
                  value: _state(n),
                  onChanged: n.leaves.every((l) => l.locked) ? null : (_) => _toggle(n),
                )
              else
                const SizedBox(width: 8),
              Icon(n.icon, size: 22, color: n.color ?? cs.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(n.title, style: TextStyle(fontWeight: group ? FontWeight.w800 : FontWeight.w600, height: 1.4)),
                  if (sub.isNotEmpty) Text(sub, style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.5)),
                ]),
              ),
              if (n.tag.isNotEmpty)
                Container(
                  margin: const EdgeInsetsDirectional.only(start: 6),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(color: n.tagGood ? cs.primaryContainer : cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(10)),
                  child: Text(n.tag, style: tt.labelSmall?.copyWith(color: n.tagGood ? cs.onPrimaryContainer : cs.onSurfaceVariant, fontWeight: FontWeight.w700)),
                ),
              if (group) Icon(open ? Icons.expand_less_rounded : Icons.expand_more_rounded, color: cs.onSurfaceVariant),
            ]),
          ),
        ),
      ),
    );
  }
}

/// تقرير ما بعد الاستعادة بالأسماء: ما أُضيف، وما كان موجوداً، والتالف.
List<PickNode> namesTree(List<(String title, IconData icon, List<String> names)> groups) => [
      for (final (i, (title, icon, names)) in groups.indexed)
        if (names.isNotEmpty)
          PickNode(key: 'g$i', title: '$title (${names.length})', icon: icon, children: [
            for (final (k, n) in names.indexed) PickNode(key: 'g$i:$k', title: n, icon: icon),
          ]),
    ];

String shortNames(List<String> names, {int max = 3}) => names.length <= max ? names.join('، ') : '${names.take(max).join('، ')} و${counted(names.length - max, 'ملف')} غيرها';
