import 'package:flutter/material.dart';

import '../../core/archive/archive_text.dart' show arabicKey, showNumber;
import '../../core/file_kind.dart';
import '../../app_state.dart';
import '../../sections.dart' show sectionGroups;
import 'fill_layout.dart';
import 'recent_files.dart';
import 'ui.dart' show wideLayoutWidth;
import 'search_box.dart';

/// أداة داخل صفحة قسم (صور، فيديو، صوت، PDF، وورد، إكسل، وما يُضاف لاحقاً).
class ToolItem {
  const ToolItem({required this.key, required this.icon, required this.title, required this.help, required this.onTap, this.batch = false, this.online = false});
  final Key key;
  final IconData icon;
  final String title, help;
  final void Function(BuildContext context) onTap;

  /// تعمل على عدة ملفات دفعة واحدة.
  final bool batch;

  /// تحتاج إنترنت.
  final bool online;
}

/// أدوات المستندات التي تحتاج إنترنت (تظهر عليها إشارة).
const onlineTools = {'translate', 'summary', 'aloud', 'proof', 'ai', 'images_ai'};

/// أدوات تفتح قسماً آخر: تختفي مع ذلك القسم إذا أغلقه المطور على هذا الجهاز.
const toolNeeds = {
  'pdftool_to_pdf': 'convert', 'pdftool_from_pdf': 'convert', 'pdftool_text': 'convert', 'pdftool_translate': 'ai', //
  'wordtool_from_pdf': 'convert', 'wordtool_convert': 'convert', 'wordtool_translate': 'ai',
  'exceltool_convert': 'convert', 'exceltool_images': 'convert',
  'pptxtool_convert': 'convert', 'pptxtool_translate': 'ai',
  'imgtool_pdf': 'convert', 'imgtool_ocr': 'ai',
};

/// مجموعة أدوات بعنوان.
class ToolSet {
  const ToolSet(this.title, this.items);
  final String title;
  final List<ToolItem> items;
}

/// الشكل الموحّد لصفحات الأدوات في كل الأقسام: بحث عن أداة، مجموعات تُصفّى بضغطة، وبطاقات تملأ الشاشة
/// (الهاتف: لوحات بأسطر، والحاسبة: شبكة كاملة وبجانبها ملفات القسم).
class ToolsPage extends StatefulWidget {
  const ToolsPage({super.key, required this.section, required this.title, required this.sets, required this.kinds, this.filesTitle});

  /// اسم القسم في [sectionGroups]: يحدد لون الصفحة.
  final String section;
  final String title;
  final List<ToolSet> sets;

  /// أنواع الملفات التي تظهر في لوحة الحاسبة.
  final Set<FileKind> kinds;
  final String? filesTitle;

  @override
  State<ToolsPage> createState() => _ToolsPageState();
}

Color sectionColor(String title) {
  for (final g in sectionGroups) {
    for (final s in g.sections) {
      if (s.title == title) return s.color;
    }
  }
  return const Color(0xFF5B5BF0);
}

class _ToolsPageState extends State<ToolsPage> {
  final _q = TextEditingController();
  int? _set;

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  List<ToolSet> _open = const [];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _readOpen();
  }

  @override
  void didUpdateWidget(ToolsPage old) {
    super.didUpdateWidget(old);
    _readOpen();
  }

  void _readOpen() {
    final st = AppScope.maybeRead(context);
    bool ok(ToolItem t) {
      final k = t.key, need = k is ValueKey<String> ? toolNeeds[k.value] : null;
      return need == null || st == null || st.shows(need);
    }

    _open = [
      for (final s in widget.sets)
        if (s.items.every(ok)) s else if (s.items.any(ok)) ToolSet(s.title, [for (final t in s.items) if (ok(t)) t]),
    ];
  }

  List<ToolSet> get _shown {
    final q = arabicKey(_q.text);
    final out = <ToolSet>[];
    for (var i = 0; i < _open.length; i++) {
      final s = _open[i];
      if (q.isEmpty) {
        if (_set == null || _set == i) out.add(s);
        continue;
      }
      // البحث في كل المجموعات مهما كانت المجموعة المختارة
      final hit = [for (final t in s.items) if (arabicKey('${t.title} ${t.help}').contains(q)) t];
      if (hit.isNotEmpty) out.add(ToolSet(s.title, hit));
    }
    return out;
  }

  Widget _search() => SearchBox(fieldKey: const Key('tools_search'), controller: _q, onChanged: (_) => setState(() {}), hint: 'ابحث عن أداة');

  Widget _chip(int? i, String label, int count) => ChoiceChip(
        key: Key('toolset_${i ?? 'all'}'),
        showCheckmark: false,
        label: Text('$label ${showNumber('$count')}'),
        selected: _q.text.trim().isEmpty && _set == i,
        onSelected: (_) => setState(() {
          _q.clear();
          _set = i;
        }),
      );

  @override
  Widget build(BuildContext context) {
    final color = sectionColor(widget.section);
    final total = _open.fold<int>(0, (n, s) => n + s.items.length);
    final chips = [
      _chip(null, 'الكل', total),
      if (_open.length > 1)
        for (var i = 0; i < _open.length; i++) _chip(i, _open[i].title, _open[i].items.length),
    ];
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: LayoutBuilder(builder: (context, box) => box.maxWidth >= wideLayoutWidth ? _wide(context, box.maxWidth, color, chips) : _narrow(context, box.maxWidth, color, chips)),
    );
  }

  Widget _none(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 48),
        child: Text('لا توجد أداة بهذا الاسم', textAlign: TextAlign.center, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
      );

  Widget _heading(BuildContext context, String t, Color color) => Padding(
        padding: const EdgeInsetsDirectional.only(start: 2, top: 16, bottom: 10),
        child: Row(children: [
          Container(width: 4, height: 18, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3))),
          const SizedBox(width: 8),
          Expanded(child: Text(t, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800))),
        ]),
      );

  // ───── الهاتف والتابلت ─────
  Widget _narrow(BuildContext context, double width, Color color, List<Widget> chips) {
    final sets = _shown;
    final cols = columnsFor(width - 28, 330, max: 2);
    return Column(children: [
      Padding(padding: const EdgeInsets.fromLTRB(14, 10, 14, 4), child: _search()),
      if (chips.length > 1)
        SizedBox(
          height: 52,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            itemCount: chips.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (_, i) => Center(child: chips[i]),
          ),
        ),
      Expanded(
        child: FillPage(
          key: ValueKey('tools_${widget.section}_$_set'),
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 20),
          children: [
            if (sets.isEmpty) _none(context),
            for (final s in sets) ...[
              _heading(context, s.title, color),
              if (cols == 1)
                _Panel(children: [for (final t in s.items) _ToolRow(t, color, () => t.onTap(this.context))])
              else
                Expanded(
                  flex: balancedRows(s.items.length, cols).length,
                  child: Column(children: fillRows(count: s.items.length, cols: cols, builder: (i, _) => _ToolCard(s.items[i], color, () => s.items[i].onTap(this.context)))),
                ),
            ],
          ],
        ),
      ),
    ]);
  }

  // ───── الحاسبة ─────
  Widget _wide(BuildContext context, double width, Color color, List<Widget> chips) {
    final sets = _shown;
    const side = 300.0;
    final cols = columnsFor(width - side - 40, 300, max: 6);
    return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 280, child: _search()),
              const SizedBox(width: 14),
              if (chips.length > 1) Expanded(child: Padding(padding: const EdgeInsets.only(top: 4), child: Wrap(spacing: 8, runSpacing: 6, children: chips))),
            ]),
          ),
          Expanded(
            child: FillPage(
              key: ValueKey('tools_${widget.section}_$_set'),
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
              children: [
                if (sets.isEmpty) _none(context),
                for (final s in sets) ...[
                  _heading(context, s.title, color),
                  Expanded(
                    flex: balancedRows(s.items.length, cols).length,
                    child: Column(children: fillRows(count: s.items.length, cols: cols, builder: (i, _) => _ToolCard(s.items[i], color, () => s.items[i].onTap(this.context)))),
                  ),
                ],
              ],
            ),
          ),
        ]),
      ),
      RecentFilesPanel(kinds: widget.kinds, title: widget.filesTitle ?? 'آخر ملفات ${widget.section}', color: color, width: side),
    ]);
  }
}

/// لوحة واحدة تجمع أسطر المجموعة بخطوط فاصلة.
class _Panel extends StatelessWidget {
  const _Panel({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) Divider(height: 1, indent: 66, color: cs.outlineVariant.withValues(alpha: 0.4)),
          children[i],
        ],
      ]),
    );
  }
}

/// إشارتا «عدة ملفات» و«يحتاج إنترنت»: أيقونة صغيرة بشرحها.
Widget _badges(BuildContext context, ToolItem t, Color color) {
  final c = accentOn(context, color).withValues(alpha: 0.85);
  return Row(mainAxisSize: MainAxisSize.min, children: [
    if (t.online) Tooltip(message: 'يحتاج إنترنت', child: Icon(Icons.wifi_rounded, size: 16, color: c)),
    if (t.online && t.batch) const SizedBox(width: 6),
    if (t.batch) Tooltip(message: 'ملف أو عدة ملفات دفعة واحدة', child: Icon(Icons.library_add_check_rounded, size: 16, color: c)),
  ]);
}

class _ToolRow extends StatelessWidget {
  const _ToolRow(this.t, this.color, this.onTap);
  final ToolItem t;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      key: t.key,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(14, 12, 12, 12),
        child: Row(children: [
          AccentIcon(t.icon, color),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(t.title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
              const SizedBox(height: 2),
              Text(t.help, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.45)),
            ]),
          ),
          if (t.batch || t.online) ...[const SizedBox(width: 8), _badges(context, t, color)],
          const SizedBox(width: 4),
          Icon(Icons.chevron_left_rounded, size: 20, color: cs.onSurfaceVariant.withValues(alpha: 0.7), textDirection: TextDirection.ltr),
        ]),
      ),
    );
  }
}

class _ToolCard extends StatelessWidget {
  const _ToolCard(this.t, this.color, this.onTap);
  final ToolItem t;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      key: t.key,
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        hoverColor: color.withValues(alpha: 0.08),
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(14, 12, 12, 12),
          child: Row(children: [
            AccentIcon(t.icon, color, size: 24),
            const SizedBox(width: 12),
            Expanded(
              child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15))),
                  if (t.batch || t.online) ...[const SizedBox(width: 6), _badges(context, t, color)],
                ]),
                const SizedBox(height: 3),
                Text(t.help, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.45)),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}
