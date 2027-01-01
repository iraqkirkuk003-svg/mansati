import 'package:flutter/material.dart';

import '../core/license/section_rule.dart';
import '../features/common/actions_ui.dart';
import '../features/common/fill_layout.dart' show accentOn;
import '../sections.dart';

Set<String> _openOf(SectionRule r) => {for (final i in allSectionIds) if (r.shows(i)) i};

/// وصف قصير لما يظهر على الجهاز.
String ruleText(SectionRule r) {
  final open = _openOf(r), all = allSectionIds;
  if (open.length == all.length) return 'كل الأقسام';
  final names = {for (final g in sectionGroups) for (final s in g.sections) s.id: s.title};
  if (open.length == 1 && open.first == 'archive') return 'الأرشفة فقط';
  if (open.length == all.length - 1 && !open.contains('archive')) return 'الكل ما عدا الأرشفة';
  if (open.length <= 3) return [for (final i in all) if (open.contains(i)) names[i]].join('، ');
  final shut = [for (final i in all) if (!open.contains(i)) names[i]];
  return shut.length <= 3 ? 'الكل ما عدا ${shut.join('، ')}' : '${open.length} من ${all.length}';
}

/// المطور يفتح الأقسام ويغلقها على جهاز واحد. يرجع [SectionRule] عند الحفظ.
class DeviceSectionsScreen extends StatefulWidget {
  const DeviceSectionsScreen({super.key, required this.name, required this.rule, this.newDevices = false});
  final String name;
  final SectionRule rule;
  final bool newDevices;

  @override
  State<DeviceSectionsScreen> createState() => _DeviceSectionsScreenState();
}

class _DeviceSectionsScreenState extends State<DeviceSectionsScreen> {
  late Set<String> _open = _openOf(widget.rule);

  void _put(Iterable<String> ids, bool on) => setState(() => _open = on ? _open.union({...ids}) : _open.difference({...ids}));

  Widget _quick(String id, IconData icon, String label, Set<String> open) {
    final cs = Theme.of(context).colorScheme;
    final on = _open.length == open.length && _open.containsAll(open);
    return Expanded(
      child: Material(
        color: on ? cs.primaryContainer : cs.surfaceContainerHigh,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: on ? cs.primary : cs.outlineVariant, width: on ? 1.8 : 1)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: Key('sections_$id'),
          onTap: () => setState(() => _open = {...open}),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 14),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, color: on ? cs.onPrimaryContainer : cs.onSurfaceVariant),
              const SizedBox(height: 6),
              Text(label, textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.w800, color: on ? cs.onPrimaryContainer : cs.onSurface)),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _group(SectionGroup g) {
    final ids = [for (final s in g.sections) s.id];
    final cs = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (ids.length > 1)
          Material(
            color: cs.surfaceContainerHigh,
            child: SwitchListTile(
              key: Key('group_${ids.first}'),
              title: Text(g.title, style: const TextStyle(fontWeight: FontWeight.w800)),
              subtitle: Text('${ids.where(_open.contains).length} من ${ids.length}'),
              value: ids.any(_open.contains),
              onChanged: (v) => _put(ids, v),
            ),
          ),
        for (final s in g.sections)
          SwitchListTile(
            key: Key('section_${s.id}'),
            secondary: Icon(s.icon, color: _open.contains(s.id) ? accentOn(context, s.color) : cs.onSurfaceVariant.withValues(alpha: 0.6)),
            title: Text(s.title, style: const TextStyle(fontWeight: FontWeight.w600)),
            value: _open.contains(s.id),
            onChanged: (v) => _put([s.id], v),
          ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final all = {...allSectionIds};
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text('أقسام ${widget.name}', maxLines: 1, overflow: TextOverflow.ellipsis)),
      bottomNavigationBar: SaveBar(
        maxWidth: MediaQuery.sizeOf(context).width >= 860 ? 900 : double.infinity,
        info: Text(_open.isEmpty ? 'اترك قسماً واحداً ظاهراً على الأقل' : 'يظهر: ${ruleText(SectionRule.pick(allSectionIds, _open))}',
            maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w700, color: _open.isEmpty ? cs.error : null)),
        button: FilledButton.icon(
          key: const Key('sections_save'),
          style: saveFilled(context),
          onPressed: _open.isEmpty ? null : () => Navigator.pop(context, SectionRule.pick(allSectionIds, _open)),
          icon: const Icon(Icons.check_rounded),
          label: const Text('حفظ'),
        ),
      ),
      body: LayoutBuilder(builder: (context, box) {
        final wide = box.maxWidth >= 860;
        final quick = [
          _quick('all', Icons.apps_rounded, 'كل الأقسام', all),
          const SizedBox(width: 10),
          _quick('only_archive', Icons.inventory_2_rounded, 'الأرشفة فقط', {'archive'}),
          const SizedBox(width: 10),
          _quick('no_archive', Icons.visibility_off_rounded, 'بلا أرشفة', all.difference({'archive'})),
        ];
        return SingleChildScrollView(
          padding: const EdgeInsets.all(14),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1200),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: quick)),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
                  child: Text(
                    widget.newDevices
                        ? 'كل جهاز يُفعَّل بعد الآن يبدأ بهذه الأقسام. الأجهزة الموجودة لا تتغيّر.'
                        : 'لهذا الجهاز وحده. القسم المغلق يختفي منه كاملاً ولا يقدر صاحبه على إظهاره، وبياناته تبقى محفوظة وتعود بفتحه.',
                    style: TextStyle(color: cs.onSurfaceVariant, height: 1.5),
                  ),
                ),
                if (wide)
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(child: _group(sectionGroups.first)),
                    const SizedBox(width: 12),
                    Expanded(child: Column(children: [for (final g in sectionGroups.skip(1)) _group(g)])),
                  ])
                else
                  for (final g in sectionGroups) _group(g),
              ]),
            ),
          ),
        );
      }),
    );
  }
}
