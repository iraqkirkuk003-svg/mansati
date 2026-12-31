import 'package:flutter/material.dart';

import '../../core/archive/archive_index.dart' show formationOf;
import '../../core/archive/archive_text.dart';
import '../../core/archive/folder_refs.dart' show folderRefsOf;
import '../../core/archive/section_keys.dart';
import '../common/ui.dart';
import 'archive_ctx.dart';
import 'folder_refs_ui.dart';
import 'new_folder_fields.dart' show NumeralsFormatter;
import 'new_year.dart' show archiveClock;

/// ما اختاره المستخدم لبداية العمل.
typedef ArchiveSetup = ({String unit, String formation, int year, List<String> sections});

/// أرشيف جديد بلا سنوات: الوحدة، السنة، الأقسام (بمفاتيحها)، والمرجع، بخطوة واحدة.
class ArchiveSetupCard extends StatefulWidget {
  const ArchiveSetupCard({super.key, required this.ctx, required this.onCreate});
  final ArchiveCtx ctx;
  final Future<void> Function(ArchiveSetup v) onCreate;
  @override
  State<ArchiveSetupCard> createState() => _ArchiveSetupCardState();
}

class _ArchiveSetupCardState extends State<ArchiveSetupCard> {
  late final _unit = TextEditingController(text: widget.ctx.store.ownUnit), _formation = TextEditingController(text: formationOf(widget.ctx.store));
  late final _year = TextEditingController(text: screenDigits('${archiveClock().year}'));
  final _more = TextEditingController(), _moreKey = TextEditingController();
  final _off = <String>{}, _extra = <String>[];
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    for (final c in [_unit, _formation, _year, _more, _moreKey]) {
      c.dispose();
    }
    super.dispose();
  }

  List<String> get _names {
    final out = <String>[];
    for (final n in [for (final (n, _) in SectionKeys.of(widget.ctx.store).all) n, ...folderRefsOf(widget.ctx.store).keys, ..._extra]) {
      if (!out.any((x) => sectionNameKey(x) == sectionNameKey(n))) out.add(n);
    }
    return out;
  }

  void _addSection() {
    final n = _more.text.trim(), k = westernDigits(_moreKey.text.trim()), s = widget.ctx.store;
    if (n.isEmpty) return setState(() => _error = 'اكتب اسم القسم');
    final taken = SectionKeys.of(s).all.where((x) => x.$2 == k && sectionNameKey(x.$1) != sectionNameKey(n)).firstOrNull;
    if (k.isNotEmpty && taken != null && !_off.contains(taken.$1)) return setState(() => _error = 'المفتاح $k لقسم «${taken.$1}»: لكل قسم مفتاح واحد');
    setState(() {
      _error = null;
      if (k.isNotEmpty) setSectionKey(s, n, k);
      _extra.add(n);
      _off.remove(n);
      _more.clear();
      _moreKey.clear();
    });
  }

  Future<void> _go() async {
    if (_busy) return; // ضغطتان متتاليتان
    final y = int.tryParse(westernDigits(_year.text.trim())) ?? 0;
    if (y < 1900 || y > 2200) return setState(() => _error = 'اكتب السنة بأربعة أرقام، مثل ${archiveClock().year}');
    if (_unit.text.trim().isEmpty) return setState(() => _error = 'اكتب اسم وحدتك: يُطبع في النماذج والواجهات');
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onCreate((unit: _unit.text.trim(), formation: _formation.text.trim(), year: y, sections: [for (final n in _names) if (!_off.contains(n)) n]));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, keys = SectionKeys.of(widget.ctx.store), refs = folderRefsOf(widget.ctx.store);
    return FormGroup(
      title: 'بداية العمل',
      icon: Icons.rocket_launch_rounded,
      subtitle: 'املأها مرة واحدة: تُنشأ السنة والأقسام بسجلاتها ونماذجها. ويمكنك تعديل كل شيء لاحقاً.',
      children: [
        TextField(key: const Key('setup_unit'), controller: _unit, decoration: const InputDecoration(labelText: 'اسم وحدتك (يُطبع في النماذج)', prefixIcon: Icon(Icons.apartment_rounded))),
        TextField(key: const Key('setup_formation'), controller: _formation, decoration: const InputDecoration(labelText: 'التشكيل (اختياري)', prefixIcon: Icon(Icons.account_tree_rounded))),
        TextField(
          key: const Key('setup_year'),
          controller: _year,
          keyboardType: TextInputType.number,
          inputFormatters: [NumeralsFormatter()],
          decoration: const InputDecoration(labelText: 'سنة الأرشفة', prefixIcon: Icon(Icons.calendar_month_rounded)),
        ),
        const Text('الأقسام ومفاتيحها:', style: TextStyle(fontWeight: FontWeight.w700)),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final n in _names)
            FilterChip(
              key: Key('setup_sec_$n'),
              label: Text(keys.keyOf(n) == null ? n : '$n ${screenDigits(keys.keyOf(n)!)}'),
              selected: !_off.contains(n),
              onSelected: (v) => setState(() => v ? _off.remove(n) : _off.add(n)),
            ),
        ]),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: TextField(key: const Key('setup_more'), controller: _more, decoration: const InputDecoration(labelText: 'قسم آخر'))),
          const SizedBox(width: 8),
          SizedBox(width: 86, child: TextField(key: const Key('setup_more_key'), controller: _moreKey, textAlign: TextAlign.center, keyboardType: TextInputType.number, inputFormatters: [NumeralsFormatter()], decoration: const InputDecoration(labelText: 'مفتاحه'))),
          IconButton.filledTonal(key: const Key('setup_more_add'), tooltip: 'إضافة القسم', icon: const Icon(Icons.add_rounded), onPressed: _addSection),
        ]),
        Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          OutlinedButton.icon(
            key: const Key('setup_refs_file'),
            icon: const Icon(Icons.upload_file_rounded),
            label: const Text('مرجع الأضابير من ملف'),
            onPressed: () async {
              await importFolderRefs(context, widget.ctx);
              if (mounted) setState(() {});
            },
          ),
          OutlinedButton.icon(
            key: const Key('setup_refs_hand'),
            icon: const Icon(Icons.edit_note_rounded),
            label: const Text('أو بالكتابة'),
            onPressed: () async {
              await writeFolderRefs(context, widget.ctx);
              if (mounted) setState(() {});
            },
          ),
          if (refs.isNotEmpty) Text('المرجع: ${refs.values.fold(0, (a, r) => a + r.length)} إضبارة', style: TextStyle(color: cs.primary, fontWeight: FontWeight.w700)),
        ]),
        if (_error != null) Text(_error!, key: const Key('setup_error'), style: TextStyle(color: cs.error, height: 1.6)),
        FilledButton.icon(key: const Key('setup_go'), icon: const Icon(Icons.check_rounded), label: const Text('إنشاء الأرشيف'), onPressed: _busy ? null : _go),
      ],
    );
  }
}
