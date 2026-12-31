import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/archive/archive_store.dart';
import '../../core/archive/archive_text.dart';
import '../../core/archive/manual_doc.dart';
import '../../core/archive/section_keys.dart';
import 'new_folder_fields.dart' show NumeralsFormatter;

/// إضبارة جديدة في قسم: رقمها واسمها معاً في نافذة واحدة، وكلاهما مطلوب. الرقم الموجود في المرجع يكتب اسمه وحده.
/// يرجع (الرقم، الاسم) أو null.
Future<(String number, String name)?> askNewFolder(BuildContext context, ArchiveStore s, ArchiveSection sec, {bool first = false}) =>
    showDialog<(String, String)>(context: context, builder: (_) => _AddFolderDialog(store: s, section: sec, first: first));

class _AddFolderDialog extends StatefulWidget {
  const _AddFolderDialog({required this.store, required this.section, required this.first});
  final ArchiveStore store;
  final ArchiveSection section;

  /// بعد إنشاء القسم مباشرة: أول إضبارة فيه (يمكن تأجيلها).
  final bool first;
  @override
  State<_AddFolderDialog> createState() => _AddFolderDialogState();
}

class _AddFolderDialogState extends State<_AddFolderDialog> {
  late final _keys = SectionKeys.of(widget.store);
  late final _key = TextEditingController(text: screenDigits(_keys.keyOf(widget.section.name) ?? ''));
  final _no = TextEditingController(), _spec = TextEditingController(), _name = TextEditingController();
  String _autoName = '', _numberError = '', _nameError = '';

  @override
  void dispose() {
    for (final c in [_key, _no, _spec, _name]) {
      c.dispose();
    }
    super.dispose();
  }

  String get _number {
    final p = [for (final c in [_key, _no, _spec]) westernDigits(c.text.trim())];
    return p[0].isEmpty || p[1].isEmpty ? '' : _keys.write(p[0], p[1], p[2]);
  }

  void _changed() {
    final n = _number, t = n.isEmpty ? null : folderTargetFor(widget.store, widget.section.yearId, n);
    final auto = n.isEmpty || t!.folder != null ? '' : (t.refName ?? siblingName(widget.store, widget.section.yearId, n) ?? '');
    setState(() {
      if (_name.text == _autoName) _name.text = auto;
      _autoName = auto;
      _numberError = t?.folder == null ? '' : 'الرقم ${showNumber(n)} مستخدم لـ «${t!.folder!.name}» في قسم «${widget.store.sectionOf(t.folder!).name}»';
      _nameError = '';
    });
  }

  void _ok() {
    final n = _number, name = _name.text.trim();
    _changed();
    setState(() {
      if (n.isEmpty) _numberError = 'اكتب رقم الإضبارة: مفتاح القسم ثم رقمها';
      _nameError = folderNameProblem(name) ?? '';
    });
    if (_numberError.isEmpty && _nameError.isEmpty) Navigator.pop(context, (n, name));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    Widget box(String key, String label, TextEditingController c, {bool focus = false}) => Expanded(
          child: TextField(
            key: Key(key),
            controller: c,
            autofocus: focus,
            textAlign: TextAlign.center,
            keyboardType: TextInputType.number,
            textInputAction: TextInputAction.next,
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9\u0660-\u0669\u06F0-\u06F9]')), NumeralsFormatter()],
            decoration: InputDecoration(labelText: label, contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 14)),
            onChanged: (_) => _changed(),
          ),
        );
    const slash = Text(' / ', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800));
    final hasKey = _key.text.isNotEmpty;
    return AlertDialog(
      icon: const Icon(Icons.create_new_folder_rounded),
      title: Text(widget.first ? 'أول إضبارة في قسم «${widget.section.name}»' : 'إضبارة جديدة في قسم «${widget.section.name}»'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('رقم الإضبارة', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 10),
            Row(children: [
              box('add_folder_key', 'القسم', _key, focus: !hasKey),
              slash,
              box('add_folder_no', 'الإضبارة', _no, focus: hasKey),
              slash,
              box('add_folder_spec', 'التخصيص', _spec),
            ]),
            if (_numberError.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(_numberError, key: const Key('add_folder_number_error'), style: TextStyle(color: cs.error, height: 1.5))),
            const SizedBox(height: 14),
            TextField(
              key: const Key('add_folder_name'),
              controller: _name,
              textInputAction: TextInputAction.done,
              decoration: InputDecoration(
                labelText: 'اسم الإضبارة',
                hintText: 'مثل: نقل وتعيين المراتب',
                floatingLabelBehavior: FloatingLabelBehavior.always,
                helperText: _autoName.isNotEmpty && _name.text == _autoName ? 'من المرجع' : null,
                errorText: _nameError.isEmpty ? null : _nameError,
              ),
              onChanged: (_) => setState(() => _nameError = ''),
              onSubmitted: (_) => _ok(),
            ),
          ]),
        ),
      ),
      actions: [
        TextButton(key: const Key('add_folder_cancel'), onPressed: () => Navigator.pop(context), child: Text(widget.first ? 'لاحقاً' : 'إلغاء')),
        FilledButton(key: const Key('add_folder_ok'), onPressed: _ok, child: const Text('إضافة')),
      ],
    );
  }
}
