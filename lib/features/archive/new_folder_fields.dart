import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/archive/archive_store.dart';
import '../../core/archive/archive_text.dart';
import '../../core/archive/folder_refs.dart' show folderRefsOf;
import '../../core/archive/manual_doc.dart';
import '../../core/archive/section_keys.dart';

/// رقم الإضبارة يظهر أثناء الكتابة كما سيُحفظ ويُطبع: أول رقم تكتبه هو الأيمن (مثل الورقة).
/// بلا هذا يقلبه حقل الكتابة فتُحفظ إضبارة بالعكس.
class FolderNumberFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue old, TextEditingValue now) {
    final plain = now.text.replaceAll('\u200F', '');
    if (!plain.contains('/') || now.composing.isValid) return now;
    final before = now.text.substring(0, now.selection.end.clamp(0, now.text.length)).replaceAll('\u200F', '');
    String mark(String s) => s.replaceAll('/', '\u200F/\u200F');
    final text = mark(plain);
    return text == now.text ? now : TextEditingValue(text: text, selection: TextSelection.collapsed(offset: mark(before).length));
  }
}

/// قسم إضبارة جديدة واسمها. القسم يُكتب وحده من المرجع أو من مفتاح الرقم، ويمكن كتابة أي قسم: غير الموجود يُنشأ.
class NewFolderInput {
  final section = TextEditingController(), name = TextEditingController();
  String _autoSection = '', _autoName = '';

  /// يملأ ما لم يكتبه المستخدم بنفسه.
  void suggest(ArchiveStore s, FolderTarget t, String number) {
    final sec = t.refSection ?? SectionKeys.of(s).sectionFor(number) ?? '', n = t.refName ?? '';
    if (section.text == _autoSection) section.text = sec;
    if (name.text == _autoName) name.text = n;
    _autoSection = sec;
    _autoName = n;
  }

  void clear() {
    section.clear();
    name.clear();
    _autoSection = _autoName = '';
  }

  void dispose() {
    section.dispose();
    name.dispose();
  }
}

class NewFolderFields extends StatelessWidget {
  const NewFolderFields({super.key, required this.store, required this.yearId, required this.input, required this.target, required this.number, required this.onChanged});
  final ArchiveStore store;
  final String yearId, number;
  final NewFolderInput input;
  final FolderTarget target;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, keys = SectionKeys.of(store);
    final typed = input.section.text.trim(), k = sectionNameKey(typed);
    final here = [for (final x in store.sectionsOf(yearId)) x.name];
    final names = <String>[];
    for (final n in [...here, ...folderRefsOf(store).keys, for (final (n, _) in keys.all) n]) {
      if (!names.any((x) => sectionNameKey(x) == sectionNameKey(n))) names.add(n);
    }
    final exists = here.any((x) => arabicKey(x) == arabicKey(typed));
    final want = keys.sectionFor(number);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (target.refSection != null)
        Text('غير موجودة في هذه السنة: ستُنشأ من المرجع «${target.refName}» في قسم «${typed.isEmpty ? target.refSection : typed}»',
            key: const Key('manual_target_ref'), style: TextStyle(color: cs.primary, fontWeight: FontWeight.w600, height: 1.6))
      else
        Text('إضبارة جديدة: ستُنشأ مع نموذج ترحيلها وواجهتها وسجلات قسمها ومجلدات صورها', key: const Key('manual_target_new'), style: TextStyle(color: cs.primary, fontWeight: FontWeight.w600, height: 1.6)),
      const SizedBox(height: 10),
      TextField(
        key: const Key('manual_section'),
        controller: input.section,
        decoration: const InputDecoration(labelText: 'اسم القسم', hintText: 'اختر من الأسفل أو اكتب أي قسم', prefixIcon: Icon(Icons.apartment_rounded)),
        onChanged: (_) => onChanged(),
      ),
      const SizedBox(height: 6),
      Wrap(spacing: 6, runSpacing: 4, children: [
        for (final n in names.where((n) => k.isEmpty || sectionNameKey(n).contains(k) || names.every((x) => !sectionNameKey(x).contains(k)) || names.any((x) => sectionNameKey(x) == k)).take(14))
          ChoiceChip(
            key: Key('manual_sec_$n'),
            label: Text(keys.keyOf(n) == null ? n : '$n (${keys.keyOf(n)})'),
            selected: sectionNameKey(n) == k,
            onSelected: (_) {
              input.section.text = n;
              onChanged();
            },
          ),
      ]),
      if (typed.isNotEmpty && !exists)
        Padding(padding: const EdgeInsets.only(top: 4), child: Text('القسم «$typed» غير موجود في هذه السنة: سيُنشأ', key: const Key('manual_section_new'), style: TextStyle(color: cs.primary, height: 1.6))),
      if (typed.isNotEmpty && want != null && sectionNameKey(want) != k)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text('انتبه: الرقم ${showNumber(number)} يبدأ بمفتاح قسم «$want»', key: const Key('manual_section_warn'), style: TextStyle(color: cs.error, height: 1.6)),
        ),
      const SizedBox(height: 10),
      TextField(
        key: const Key('manual_folder_name'),
        controller: input.name,
        decoration: const InputDecoration(labelText: 'اسم الإضبارة (اختياري)', helperText: 'إن تركته فارغاً تُسمّى لاحقاً من زر التعديل', prefixIcon: Icon(Icons.folder_rounded)),
        onChanged: (_) => onChanged(),
      ),
    ]);
  }
}
