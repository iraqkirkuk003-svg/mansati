import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/archive/archive_index.dart' show compareFolderNumbers;
import '../../core/archive/archive_store.dart';
import '../../core/archive/archive_text.dart';
import '../../core/archive/manual_doc.dart';
import '../../core/archive/reader.dart';
import '../../core/errors.dart';
import '../common/search_box.dart';
import 'new_folder_fields.dart';
import '../../core/archive/folder_refs.dart' show learnFolderRef;
import '../../core/archive/folder_suggest.dart';
import '../common/actions_ui.dart';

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
  final _new = NewFolderInput();
  bool _fromSender = false;

  ArchiveStore get s => widget.store;
  FolderTarget get _target => folderTargetFor(s, widget.yearId, westernDigits(_ref.text.trim()));

  String get _number => folderNumberOnly(plainNumber(westernDigits(_ref.text.trim())));

  @override
  void initState() {
    super.initState();
    // بلا رقم مكتوب باليد: رقم إضبارة الجهة المرسلة إذا كان معروفاً عندك (الترقيم موحّد)، وأنت تؤكد
    final from = widget.read?.senderRef ?? '';
    if (_ref.text.isEmpty && from.isNotEmpty) {
      final t = folderTargetFor(s, widget.yearId, from);
      if (t.folder != null || t.refSection != null) {
        _ref.text = showNumber(from);
        _fromSender = true;
      }
    }
    _new.suggest(s, widget.yearId, _target, _number);
  }

  @override
  void dispose() {
    _ref.dispose();
    _new.dispose();
    super.dispose();
  }

  void _done(ArchiveFolder f) => Navigator.pop(context, f);

  /// الإضبارة غير موجودة: تُنشأ من المرجع أو بالاسم والقسم المكتوبين.
  void _create(FolderTarget t) {
    try {
      if (_new.section.text.trim().isEmpty) throw StateError('اكتب اسم القسم');
      final bad = _new.keepKey(s);
      if (bad != null) throw StateError(bad);
      final noName = folderNameProblem(_new.name.text);
      if (noName != null) throw StateError('$noName ${showNumber(_number)}');
      final f = ensureFolder(s, widget.yearId, t.refNumber ?? _number, section: _new.section.text, name: _new.name.text);
      learnFolderRef(s, s.sectionOf(f).name, f.name, f.number);
      _done(f);
    } catch (e) {
      (ScaffoldMessenger.of(context)..hideCurrentSnackBar()).showSnackBar(SnackBar(content: Text(e is StateError ? e.message : friendlyError(e))));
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
    final near = r == null || _ref.text.trim().isNotEmpty ? const <ArchiveFolder>[] : suggestFolders(s, widget.yearId, subject: r.subject, unit: r.unit, kind: widget.kind);
    final facts = [
      if (r != null && r.number.isNotEmpty) 'العدد ${showNumber(r.number)}',
      if (r != null && r.date.isNotEmpty) 'بتاريخ ${showNumber(r.date)}',
      if (r != null && r.subject.isNotEmpty) r.subject,
    ];
    final create = t.folder == null && RegExp(r'^\d+(/\d+)+$').hasMatch(numberKey(_number));
    // الزر الرئيسي ثابت أسفل الشاشة: لا يختفي تحت الخانات في الهاتف
    final main = typed && t.folder != null
        ? FilledButton.icon(
            key: const Key('place_ok'), style: saveFilled(context),
            icon: const Icon(Icons.check_rounded),
            label: Text('حفظ في «${t.folder!.name}» ${showNumber(t.folder!.number)} — ${s.sectionOf(t.folder!).name}'),
            onPressed: () => _done(t.folder!),
          )
        : create
            ? FilledButton.icon(key: const Key('place_create'), style: saveFilled(context), icon: const Icon(Icons.create_new_folder_rounded), label: Text('إنشاء الإضبارة ${showNumber(_number)} والحفظ فيها'), onPressed: () => _create(t))
            : null;
    final form = ListView(padding: const EdgeInsets.all(14), children: [
      Text(widget.kind == DocKind.incoming ? 'كتاب وارد' : 'كتاب صادر', style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
      if (facts.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(facts.join(' • '), style: const TextStyle(height: 1.6))),
      const SizedBox(height: 10),
      SearchBox(fieldKey: const Key('place_ref'), controller: _ref, hint: 'اكتب رقم الإضبارة أو اسمها', onChanged: (_) => setState(() => _new.suggest(s, widget.yearId, _target, _number)), formatters: [FolderNumberFormatter()]),
      const SizedBox(height: 10),
      if (_fromSender && numberKey(_number) == numberKey(widget.read!.senderRef)) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text('من عدد الجهة المرسلة: تأكد أنها إضبارتك', key: const Key('place_from_sender'), style: TextStyle(color: cs.error, fontWeight: FontWeight.w700))),
      if (create) NewFolderFields(store: s, yearId: widget.yearId, input: _new, target: t, number: _number, onChanged: () => setState(() {})),
      const SizedBox(height: 8),
      if (near.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 6), child: Text('المقترح من الموضوع ومما حفظته من قبل ✨ في الأعلى', style: TextStyle(color: cs.onSurfaceVariant))),
      for (final f in [...near, for (final f in list) if (!near.contains(f)) f])
        if (f != t.folder)
          Card(
            margin: const EdgeInsets.only(bottom: 6),
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              key: Key('place_folder_${f.number}'),
              leading: Icon(near.contains(f) ? Icons.auto_awesome_rounded : Icons.folder_rounded),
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
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (main != null) main,
            TextButton(key: const Key('place_skip'), onPressed: () => Navigator.pop(context), child: const Text('تخطَّ هذا الكتاب (لا يُضاف)')),
          ]),
        ),
      ),
      body: LayoutBuilder(
        builder: (context, box) => box.maxWidth >= 800
            ? Row(children: [SizedBox(width: 420, child: form), Expanded(child: image)])
            : Column(children: [Expanded(flex: create ? 1 : 2, child: image), Expanded(flex: 3, child: form)]),
      ),
    );
  }
}
