import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/archive/archive_index.dart' show compareFolderNumbers;
import '../../core/archive/archive_store.dart';
import '../../core/archive/archive_text.dart';
import '../../core/archive/manual_doc.dart';
import '../../core/archive/reader.dart';
import '../../core/errors.dart';
import '../common/search_box.dart';

/// كتاب لم تُعرف إضبارته بيقين: صورته وما قُرئ منه، والمستخدم يكتب رقم الإضبارة أو يختارها. ترجع الإضبارة، أو null = تُخطّي.
class PlaceDocScreen extends StatefulWidget {
  const PlaceDocScreen({super.key, required this.store, required this.yearId, required this.page, required this.kind, required this.title, this.read});
  final ArchiveStore store;
  final String yearId;
  final File page;
  final DocKind kind;
  final String title;
  final ReadResult? read;
  @override
  State<PlaceDocScreen> createState() => _PlaceDocScreenState();
}

class _PlaceDocScreenState extends State<PlaceDocScreen> {
  late final _ref = TextEditingController(text: widget.read == null || widget.read!.fileRef.isEmpty ? '' : showNumber(widget.read!.fileRef));
  final _name = TextEditingController();
  String? _section;

  ArchiveStore get s => widget.store;
  FolderTarget get _target => folderTargetFor(s, widget.yearId, westernDigits(_ref.text.trim()));

  @override
  void dispose() {
    _ref.dispose();
    _name.dispose();
    super.dispose();
  }

  void _done(ArchiveFolder f) => Navigator.pop(context, f);

  /// الإضبارة غير موجودة: تُنشأ من المرجع أو بالاسم والقسم المكتوبين.
  void _create(FolderTarget t) {
    try {
      final f = ensureFolder(s, widget.yearId, folderNumberOnly(plainNumber(westernDigits(_ref.text.trim()))), section: t.refSection ?? _section ?? '', name: t.refName ?? _name.text);
      _done(f);
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e is StateError ? e.message : friendlyError(e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, tt = Theme.of(context).textTheme, r = widget.read, t = _target;
    final typed = RegExp(r'\d').hasMatch(westernDigits(_ref.text)), q = arabicKey(_ref.text);
    // تُكتب أرقام أو اسم: القائمة تُصفّى بأي منهما
    final all = s.foldersOfYear(widget.yearId).toList()..sort((a, b) => compareFolderNumbers(a.number, b.number));
    final list = _ref.text.trim().isEmpty
        ? all
        : [for (final f in all) if ((typed && numberKey(f.number).contains(numberKey(westernDigits(_ref.text)))) || (q.isNotEmpty && arabicKey(f.name).contains(q))) f];
    final facts = [
      if (r != null && r.number.isNotEmpty) 'العدد ${showNumber(r.number)}',
      if (r != null && r.date.isNotEmpty) 'بتاريخ ${showNumber(r.date)}',
      if (r != null && r.subject.isNotEmpty) r.subject,
    ];
    final form = ListView(padding: const EdgeInsets.all(14), children: [
      Text(widget.kind == DocKind.incoming ? 'كتاب وارد' : 'كتاب صادر', style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
      if (facts.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(facts.join(' • '), style: const TextStyle(height: 1.6))),
      const SizedBox(height: 10),
      SearchBox(fieldKey: const Key('place_ref'), controller: _ref, hint: 'اكتب رقم الإضبارة أو اسمها', onChanged: (_) => setState(() {})),
      const SizedBox(height: 10),
      if (typed && t.folder != null)
        FilledButton.icon(
          key: const Key('place_ok'),
          icon: const Icon(Icons.check_rounded),
          label: Text('حفظ في «${t.folder!.name}» ${showNumber(t.folder!.number)} — ${s.sectionOf(t.folder!).name}'),
          onPressed: () => _done(t.folder!),
        )
      else if (typed && t.refSection != null)
        FilledButton.icon(
          key: const Key('place_create_ref'),
          icon: const Icon(Icons.create_new_folder_rounded),
          label: Text('إنشاء «${t.refName}» في قسم «${t.refSection}» والحفظ فيها'),
          onPressed: () => _create(t),
        )
      else if (typed && list.isEmpty) ...[
        Text('لا توجد إضبارة بهذا الرقم. اكتب اسمها واختر قسمها لإنشائها:', style: TextStyle(color: cs.error, height: 1.6)),
        const SizedBox(height: 8),
        TextField(key: const Key('place_name'), controller: _name, decoration: const InputDecoration(labelText: 'اسم الإضبارة الجديدة')),
        const SizedBox(height: 8),
        Wrap(spacing: 6, runSpacing: 4, children: [
          for (final x in s.sectionsOf(widget.yearId)) ChoiceChip(key: Key('place_sec_${x.name}'), label: Text(x.name), selected: _section == x.name, onSelected: (_) => setState(() => _section = x.name)),
        ]),
        const SizedBox(height: 8),
        FilledButton.icon(key: const Key('place_create'), icon: const Icon(Icons.create_new_folder_rounded), label: const Text('إنشاء الإضبارة والحفظ فيها'), onPressed: () => _create(t)),
      ],
      const SizedBox(height: 8),
      for (final f in list)
        if (f != t.folder)
          Card(
            margin: const EdgeInsets.only(bottom: 6),
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              key: Key('place_folder_${f.number}'),
              leading: const Icon(Icons.folder_rounded),
              title: Text('${f.name} — ${showNumber(f.number)}'),
              subtitle: Text('قسم ${s.sectionOf(f).name}'),
              onTap: () => _done(f),
            ),
          ),
    ]);
    final image = ColoredBox(
      color: cs.surfaceContainerHighest,
      child: InteractiveViewer(
        maxScale: 6,
        child: Center(child: Image.file(widget.page, fit: BoxFit.contain, cacheWidth: 1600, errorBuilder: (_, __, ___) => const Text('تعذّر عرض الصورة'))),
      ),
    );
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 4, 14, 8),
          child: TextButton(key: const Key('place_skip'), onPressed: () => Navigator.pop(context), child: const Text('تخطَّ هذا الكتاب (لا يُضاف)')),
        ),
      ),
      body: LayoutBuilder(
        builder: (context, box) => box.maxWidth >= 800
            ? Row(children: [SizedBox(width: 420, child: form), Expanded(child: image)])
            : Column(children: [Expanded(flex: 2, child: image), Expanded(flex: 3, child: form)]),
      ),
    );
  }
}
