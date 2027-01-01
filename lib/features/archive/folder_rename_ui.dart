import 'package:flutter/material.dart';

import '../../core/archive/archive_store.dart';
import '../../core/archive/archive_text.dart';
import '../../core/archive/folder_refs.dart';
import '../common/pick.dart';
import 'archive_ctx.dart';
import '../../core/ar_text.dart';
import 'new_folder_fields.dart' show FolderNumberFormatter;
import 'archive_edit_ui.dart' show deleteFromArchive;
import '../common/danger.dart';

/// تعديل اسم الإضبارة ورقمها بكل مكان: مجلدها، رقمها بكل وثائقها، سجل الترحيل، سجل أرقام الكتب،
/// فهرس الأضابير، ومرجع الأضابير. يرجع true إذا تعدّلت.
Future<bool> renameFolderEverywhere(BuildContext context, ArchiveCtx c, ArchiveFolder f) async {
  final s = c.store;
  final sec = s.sectionOf(f);
  final docs = s.docs.where((d) => d.folderId == f.id && !d.isDeleted).length;
  final inRef = folderRefsFor(s, sec.name).any((r) => numberKey(r.number) == numberKey(f.number));
  final secs = s.sectionsOf(sec.yearId).toList();
  final res = await showDialog<(String, String, String)>(
    context: context,
    builder: (_) => _RenameDialog(
      // بلا اسم حقيقي (أو رقم مكان الاسم): الخانة فارغة، أو اسمها من المرجع
      name: isUnnamedFolder(f.name) ? (folderRefsOf(s).values.expand((l) => l).where((r) => numberKey(r.number) == numberKey(f.number) && !isUnnamedFolder(r.name)).firstOrNull?.name ?? '') : f.name,
      number: showNumber(f.number),
      sectionId: sec.id,
      sections: [for (final x in secs) (x.id, x.name)],
      what: 'يُعدَّل في كل مكان: سجل الترحيل، سجل أرقام الكتب، فهرس الأضابير'
          '${docs > 0 ? '، ورقم الإضبارة في ${counted(docs, 'وثيقة', gen: true)}' : ''}'
          '${inRef ? '، ومرجع أضابير قسم «${sec.name}»' : ''}.',
    ),
  );
  if (res == null || !context.mounted) return false;
  if (res.$3 == '') return deleteFromArchive(context, c, folder: f);
  final to = secs.firstWhere((x) => x.id == res.$3);
  final (newName, newNumber) = (res.$1.trim(), indicDigits(res.$2.trim())); // مجلدها يبقى بأرقام عربية «عام - ١-٤٧»
  if (newName == f.name && numberKey(newNumber) == numberKey(f.number) && to.id == sec.id) return false;
  final oldNumber = f.number;
  // تدقيق قبل أي تغيير: الاسم والرقم موجودين، والرقم مو مستخدم لاضبارة ثانية بنفس السنة
  final n = folderNumberOnly(plainNumber(newNumber));
  final clash = s.foldersOfYear(sec.yearId).where((o) => o.id != f.id && numberKey(o.number) == numberKey(n)).firstOrNull;
  final problem = newName.isEmpty || numberKey(n).isEmpty
      ? 'اكتب اسم الإضبارة ورقمها'
      : clash != null
          ? 'الرقم ${showNumber(n)} مستخدم لـ «${clash.name}» في قسم «${s.sectionOf(clash).name}»'
          : null;
  if (problem != null) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(problem)));
    return false;
  }
  final done = await runWithProgress(context, 'جارٍ تعديل الإضبارة في كل النماذج…', () async {
    await s.renameFolder(f, newName, newNumber, section: to);
    renameFolderRef(s, sec.name, oldNumber, f.name, f.number);
    learnFolderRef(s, to.name, f.name, f.number);
    if (to.id != sec.id) {
      // انتقلت إلى قسم آخر: مرجعها معها، وسجلات القسم القديم تُكتب بدونها
      final old = folderRefsFor(s, sec.name), k = numberKey(f.number);
      if (old.any((r) => numberKey(r.number) == k)) {
        setFolderRefs(s, sec.name, [for (final r in old) if (numberKey(r.number) != k) r]);
        setFolderRefs(s, to.name, [for (final r in folderRefsFor(s, to.name)) if (numberKey(r.number) != k) r, FolderRef(f.name, f.number)]);
      }
      c.rewrite(sec);
    }
    await c.commit(registers: [f]);
    return true;
  });
  if (done != true) return false;
  if (context.mounted) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('عُدّلت: «${f.name}» ${showNumber(f.number)} في كل النماذج')));
  }
  return true;
}

/// النافذة تملك حقولها (تنشال بعد ما تختفي النافذة كلياً، مو بنص أنيميشن السكر).
class _RenameDialog extends StatefulWidget {
  const _RenameDialog({required this.name, required this.number, required this.what, required this.sectionId, required this.sections});
  final String name, number, what, sectionId;
  final List<(String, String)> sections;
  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final _name = TextEditingController(text: widget.name);
  late final _number = TextEditingController(text: widget.number);
  late String _sec = widget.sectionId;
  String? _bad;

  @override
  void dispose() {
    _name.dispose();
    _number.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        icon: const Icon(Icons.drive_file_rename_outline_rounded),
        title: const Text('تعديل الإضبارة'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            TextField(key: const Key('rename_name'), controller: _name, autofocus: widget.name.isEmpty, onChanged: (_) => setState(() => _bad = null), decoration: InputDecoration(labelText: 'اسم الإضبارة', hintText: 'اكتب اسم الإضبارة', floatingLabelBehavior: FloatingLabelBehavior.always, errorText: _bad)),
            const SizedBox(height: 10),
            TextField(
              key: const Key('rename_number'),
              controller: _number,
              textAlign: TextAlign.center,
              inputFormatters: [FolderNumberFormatter()],
              decoration: const InputDecoration(labelText: 'رقم الإضبارة', helperText: 'كما هو مكتوب في العدد'),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              key: const Key('rename_section'),
              initialValue: _sec,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'القسم'),
              items: [for (final (id, n) in widget.sections) DropdownMenuItem(value: id, child: Text(n))],
              onChanged: (v) => setState(() => _sec = v ?? _sec),
            ),
            const SizedBox(height: 12),
            Text(widget.what, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 8),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                key: const Key('rename_delete'),
                style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
                icon: const DangerIcon(Icons.delete_outline_rounded),
                label: const Text('حذف الإضبارة'),
                onPressed: () => Navigator.pop(context, ('', '', '')),
              ),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء')),
          FilledButton(key: const Key('rename_ok'), onPressed: () {
            setState(() => _bad = folderNameProblem(_name.text));
            if (_bad == null) Navigator.pop(context, (_name.text, _number.text, _sec));
          }, child: const Text('تعديل')),
        ],
      );
}
