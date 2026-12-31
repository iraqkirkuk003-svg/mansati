import 'package:flutter/material.dart';

import '../../core/archive/archive_store.dart';
import '../../core/archive/archive_text.dart';
import '../../core/archive/folder_refs.dart';
import '../common/pick.dart';
import 'archive_ctx.dart';
import '../../core/ar_text.dart';
import 'new_folder_fields.dart' show FolderNumberFormatter;

/// تعديل اسم الإضبارة ورقمها بكل مكان: مجلدها، رقمها بكل وثائقها، سجل الترحيل، سجل أرقام الكتب،
/// فهرس الأضابير، ومرجع الأضابير. يرجع true إذا تعدّلت.
Future<bool> renameFolderEverywhere(BuildContext context, ArchiveCtx c, ArchiveFolder f) async {
  final s = c.store;
  final sec = s.sectionOf(f);
  final docs = s.docs.where((d) => d.folderId == f.id && !d.isDeleted).length;
  final inRef = folderRefsFor(s, sec.name).any((r) => numberKey(r.number) == numberKey(f.number));
  final res = await showDialog<(String, String)>(
    context: context,
    builder: (_) => _RenameDialog(
      name: f.name,
      number: showNumber(f.number),
      what: 'يُعدَّل في كل مكان: سجل الترحيل، سجل أرقام الكتب، فهرس الأضابير'
          '${docs > 0 ? '، ورقم الإضبارة في ${counted(docs, 'وثيقة', gen: true)}' : ''}'
          '${inRef ? '، ومرجع أضابير قسم «${sec.name}»' : ''}.',
    ),
  );
  if (res == null || !context.mounted) return false;
  final (newName, newNumber) = (res.$1.trim(), westernDigits(res.$2.trim()));
  if (newName == f.name && numberKey(newNumber) == numberKey(f.number)) return false;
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
    await s.renameFolder(f, newName, newNumber);
    renameFolderRef(s, sec.name, oldNumber, f.name, f.number);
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
  const _RenameDialog({required this.name, required this.number, required this.what});
  final String name, number, what;
  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final _name = TextEditingController(text: widget.name);
  late final _number = TextEditingController(text: widget.number);

  @override
  void dispose() {
    _name.dispose();
    _number.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        icon: const Icon(Icons.drive_file_rename_outline_rounded),
        title: const Text('تعديل اسم الإضبارة ورقمها'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            TextField(key: const Key('rename_name'), controller: _name, decoration: const InputDecoration(labelText: 'اسم الإضبارة')),
            const SizedBox(height: 10),
            TextField(
              key: const Key('rename_number'),
              controller: _number,
              textAlign: TextAlign.center,
              inputFormatters: [FolderNumberFormatter()],
              decoration: const InputDecoration(labelText: 'رقم الإضبارة', helperText: 'كما هو مكتوب في العدد'),
            ),
            const SizedBox(height: 12),
            Text(widget.what, style: Theme.of(context).textTheme.bodySmall),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء')),
          FilledButton(key: const Key('rename_ok'), onPressed: () => Navigator.pop(context, (_name.text, _number.text)), child: const Text('تعديل')),
        ],
      );
}
