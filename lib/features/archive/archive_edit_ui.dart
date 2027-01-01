import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/ar_text.dart';
import '../../core/archive/archive_delete.dart';
import '../../core/archive/archive_index.dart' show compareFolderNumbers;
import '../../core/archive/archive_store.dart';
import '../../core/archive/archive_text.dart';
import '../../core/archive/folder_refs.dart';
import '../../core/archive/section_keys.dart';
import '../common/pick.dart';
import 'archive_ctx.dart';
import '../common/danger.dart';

void _say(BuildContext context, String m) => ScaffoldMessenger.maybeOf(context)
  ?..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(m)));

/// تعديل القسم: اسمه ومفتاحه في كل مكان (مجلده، سجلاته، فهرسه، مرجعه)، أو حذفه. يرجع true إذا تغيّر شيء.
Future<bool> editSectionEverywhere(BuildContext context, ArchiveCtx c, ArchiveSection sec) async {
  final s = c.store, oldKey = SectionKeys.of(s).keyOf(sec.name) ?? '';
  final r = await showDialog<(String, String)>(context: context, builder: (_) => _SectionDialog(name: sec.name, sectionKey: oldKey));
  if (r == null || !context.mounted) return false;
  final (name, key) = (r.$1.trim(), westernDigits(r.$2.trim()));
  if (name == '\u0000delete') return deleteFromArchive(context, c, section: sec);
  final old = sec.name, clash = keyOwner(s, key, sec.name);
  if (name.isEmpty) {
    _say(context, 'اكتب اسم القسم');
    return false;
  }
  if (clash != null && key != oldKey) {
    _say(context, 'المفتاح $key لقسم «$clash»: لكل قسم مفتاح واحد');
    return false;
  }
  if (name == old && key == oldKey) return false;
  final done = await runWithProgress(context, 'جارٍ تعديل القسم في كل النماذج…', () async {
    if (name != old) {
      final fs = await s.renameSection(sec, name);
      renameSectionRefs(s, old, sec.name);
      c.rewrite(sec);
      if (key != oldKey) setSectionKey(s, sec.name, key);
      await c.commit(registers: fs);
    } else {
      setSectionKey(s, sec.name, key);
      await s.save();
    }
    return true;
  });
  if (done == true && context.mounted) _say(context, name == old ? 'مفتاح قسم «$name»: ${key.isEmpty ? 'يتعلمه البرنامج' : key}' : 'عُدّل القسم ومجلده وسجلاته: «$name»');
  return done == true;
}

/// صاحب المفتاح إذا كان لقسم آخر.
String? keyOwner(ArchiveStore s, String key, String section) {
  if (key.trim().isEmpty) return null;
  final keys = SectionKeys.of(s);
  for (final (n, k) in keys.all) {
    // المعروف مسبقاً ولا وجود له في هذا الأرشيف لا يمنع
    if (k == key && sectionNameKey(n) != sectionNameKey(section) && (keys.isOwn(n) || s.sections.any((x) => sectionNameKey(x.name) == sectionNameKey(n)) || folderRefsFor(s, n).isNotEmpty)) return n;
  }
  return null;
}

class _SectionDialog extends StatefulWidget {
  const _SectionDialog({required this.name, required this.sectionKey});
  final String name, sectionKey;
  @override
  State<_SectionDialog> createState() => _SectionDialogState();
}

class _SectionDialogState extends State<_SectionDialog> {
  late final _name = TextEditingController(text: widget.name), _key = TextEditingController(text: widget.sectionKey);

  @override
  void dispose() {
    _name.dispose();
    _key.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        icon: const Icon(Icons.apartment_rounded),
        title: const Text('تعديل القسم'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            TextField(key: const Key('section_edit_name'), controller: _name, decoration: const InputDecoration(labelText: 'اسم القسم')),
            const SizedBox(height: 10),
            TextField(
              key: const Key('section_edit_key'),
              controller: _key,
              textAlign: TextAlign.center,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9\u0660-\u0669\u06F0-\u06F9]'))],
              decoration: const InputDecoration(labelText: 'مفتاح القسم', helperText: 'أول رقم من يمين أرقام أضابيره (الميرة 4)'),
            ),
            const SizedBox(height: 12),
            Text('الاسم يتغير في كل مكان: مجلد القسم، سجلا الصادر والوارد، الفهرس، والمرجع.', style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 8),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                key: const Key('section_edit_delete'),
                style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
                icon: const DangerIcon(Icons.delete_outline_rounded),
                label: const Text('حذف القسم'),
                onPressed: () => Navigator.pop(context, ('\u0000delete', '')),
              ),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء')),
          FilledButton(key: const Key('section_edit_ok'), onPressed: () => Navigator.pop(context, (_name.text, _key.text)), child: const Text('حفظ')),
        ],
      );
}

enum _Del { move, forever }

/// حذف إضبارة أو قسم أو سنة. الفارغ يُحذف بتأكيد واحد؛ وما فيه وثائق: تُنقل وثائق الإضبارة إلى غيرها، أو تُحذف نهائياً
/// بعد كتابة كلمة «حذف».
Future<bool> deleteFromArchive(BuildContext context, ArchiveCtx c, {ArchiveFolder? folder, ArchiveSection? section, ArchiveYear? year}) async {
  final s = c.store;
  final folders = folder != null ? [folder] : [if (section != null) ...s.foldersOf(section.id), if (year != null) ...s.foldersOfYear(year.id)];
  final ids = {for (final f in folders) f.id};
  final docs = s.docs.where((d) => ids.contains(d.folderId)).toList(), bin = docs.where((d) => d.isDeleted).length;
  final what = folder != null ? 'الإضبارة «${folder.name}» ${showNumber(folder.number)}' : (section != null ? 'قسم «${section.name}»' : 'سنة ${year!.year}');
  final secName = folder == null ? section?.name : s.sectionOf(folder).name;
  final inRef = secName != null && (folder == null ? folderRefsFor(s, secName).isNotEmpty : folderRefsFor(s, secName).any((r) => numberKey(r.number) == numberKey(folder.number)));
  final others = folder != null && s.folders.any((f) => f.id != folder.id);
  var alsoRef = inRef;
  final word = TextEditingController();
  final how = await showDialog<_Del>(
    context: context,
    builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
      final cs = Theme.of(ctx).colorScheme, typed = docs.isEmpty || arabicKey(word.text) == arabicKey('حذف');
      return AlertDialog(
        key: const Key('delete_dialog'),
        icon: DangerIcon(Icons.delete_outline_rounded),
        title: Text('حذف $what؟'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (folder == null && folders.isNotEmpty) Text('تُحذف معه ${counted(folders.length, 'إضبارة')} بنماذجها وسجلاتها.'),
            if (docs.isEmpty)
              const Text('لا وثائق فيها. تُحذف نماذجها ومجلداتها الفارغة، ولا يُحذف أي ملف آخر وضعته أنت في المجلد.')
            else ...[
              Text('فيها ${counted(docs.length, 'وثيقة')}${bin > 0 ? ' (منها $bin في السلة)' : ''}.', style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              if (others)
                FilledButton.tonalIcon(
                  key: const Key('delete_move'),
                  icon: const Icon(Icons.drive_file_move_rounded),
                  label: const Text('نقل وثائقها إلى إضبارة أخرى ثم حذفها'),
                  onPressed: () => Navigator.pop(ctx, _Del.move),
                ),
              const SizedBox(height: 12),
              Text('أو حذف الوثائق وصورها كلها. للتأكيد اكتب: حذف. ويمكنك التراجع خلال أسبوعين من زر «تراجع».', style: TextStyle(color: cs.error, height: 1.6)),
              TextField(key: const Key('delete_word'), controller: word, textAlign: TextAlign.center, onChanged: (_) => set(() {})),
            ],
            if (inRef)
              CheckboxListTile(
                key: const Key('delete_ref'),
                contentPadding: EdgeInsets.zero,
                value: alsoRef,
                onChanged: (v) => set(() => alsoRef = v ?? false),
                title: Text(folder == null ? 'وحذف مرجع القسم' : 'وحذفها من مرجع القسم'),
                subtitle: const Text('وإلا تُنشأ من المرجع في السنوات القادمة'),
              ),
          ]),
        ),
        actions: [
          TextButton(key: const Key('delete_no'), onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
          FilledButton(
            key: const Key('delete_yes'),
            style: FilledButton.styleFrom(backgroundColor: cs.error, foregroundColor: cs.onError),
            onPressed: typed ? () => Navigator.pop(ctx, _Del.forever) : null,
            child: Text(docs.isEmpty ? 'حذف' : 'حذف نهائي'),
          ),
        ],
      );
    }),
  );
  if (how == null || !context.mounted) return false;
  ArchiveFolder? to;
  if (how == _Del.move) {
    to = await pickFolder(context, s, except: folder!, title: 'إلى أي إضبارة تُنقل الوثائق؟');
    if (to == null || !context.mounted) return false;
  }
  final secs = {for (final f in folders) s.sectionOf(f)}, yearId = year?.id ?? section?.yearId ?? s.sectionOf(folder!).yearId;
  final done = await runWithProgress(context, 'جارٍ حذف $what…', () async {
    if (to != null) await moveAllDocs(s, folder!, to);
    if (alsoRef) {
      if (folder == null) {
        setFolderRefs(s, secName!, const []);
      } else {
        setFolderRefs(s, secName!, [for (final r in folderRefsFor(s, secName)) if (numberKey(r.number) != numberKey(folder.number)) r]);
      }
    }
    await removeFromArchive(s, folders: folder == null ? const [] : [folder], sections: [if (section != null) section], year: year);
    // السجلات والفهرس بلا المحذوف
    for (final x in secs) {
      if (s.sections.contains(x)) c.rewrite(x);
    }
    c.rewriteYear(yearId);
    await c.commit(registers: [if (to != null) to]);
    return true;
  });
  if (done == true && context.mounted) _say(context, 'حُذف: $what${to == null ? '' : ' • نُقلت ${counted(docs.length, 'وثيقة')} إلى «${to.name}»'}');
  return done == true;
}

/// اختيار إضبارة من كل الأقسام والسنوات (مع بحث).
Future<ArchiveFolder?> pickFolder(BuildContext context, ArchiveStore s, {required ArchiveFolder except, required String title}) {
  final yearId = s.sectionOf(except).yearId;
  final all = [
    for (final y in [...s.years]..sort((a, b) => a.id == yearId ? -1 : (b.id == yearId ? 1 : b.year.compareTo(a.year))))
      for (final f in s.foldersOfYear(y.id).toList()..sort((a, b) => compareFolderNumbers(a.number, b.number)))
        if (f.id != except.id) f,
  ];
  var q = '';
  return showDialog<ArchiveFolder>(
    context: context,
    builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
      final n = numberKey(westernDigits(q)), k = arabicKey(q);
      final hits = [for (final f in all) if (q.isEmpty || (n.isNotEmpty && RegExp(r'\d').hasMatch(n) && numberKey(f.number).contains(n)) || (k.isNotEmpty && arabicKey(f.name).contains(k))) f];
      return AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 480,
          height: 420,
          child: Column(children: [
            TextField(key: const Key('pick_folder_search'), decoration: const InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: 'اسم الإضبارة أو رقمها'), onChanged: (v) => set(() => q = v.trim())),
            const SizedBox(height: 8),
            Expanded(
              child: ListView.builder(
                itemCount: hits.length,
                itemBuilder: (_, i) => ListTile(
                  key: Key('pick_folder_${hits[i].id}'),
                  leading: const Icon(Icons.folder_rounded),
                  title: Text('${hits[i].name} — ${showNumber(hits[i].number)}'),
                  subtitle: Text('قسم ${s.sectionOf(hits[i]).name} • ${s.yearOf(s.sectionOf(hits[i])).year}'),
                  onTap: () => Navigator.pop(ctx, hits[i]),
                ),
              ),
            ),
          ]),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء'))],
      );
    }),
  );
}
