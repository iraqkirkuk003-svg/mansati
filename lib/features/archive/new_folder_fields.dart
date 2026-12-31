import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/archive/archive_store.dart';
import '../../core/archive/archive_text.dart';
import '../../core/archive/folder_refs.dart' show folderRefsOf;
import '../../core/archive/manual_doc.dart';
import '../../core/archive/section_keys.dart';
import 'archive_edit_ui.dart' show keyOwner;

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
  final section = TextEditingController(), name = TextEditingController(), sectionKey = TextEditingController();
  String _autoSection = '', _autoName = '', _autoKey = '';

  /// يملأ ما لم يكتبه المستخدم بنفسه.
  void suggest(ArchiveStore s, String yearId, FolderTarget t, String number) {
    final sec = t.refSection ?? SectionKeys.of(s).sectionFor(number) ?? '', n = t.refName ?? siblingName(s, yearId, number) ?? '';
    if (section.text == _autoSection) section.text = sec;
    if (name.text == _autoName) name.text = n;
    _autoSection = sec;
    _autoName = n;
    suggestKey(s, number);
  }

  /// مفتاح القسم المكتوب: المعروف، وإلا أول رقم من يمين رقم الإضبارة (يُحفظ للقسم الجديد). ما كتبه المستخدم لا يتغير.
  void suggestKey(ArchiveStore s, String number) {
    final keys = SectionKeys.of(s), typed = section.text.trim();
    final name = typed.isEmpty ? null : keys.resolve(typed);
    final k = name == null ? '' : keys.keyOf(name) ?? keys.read(folderNumberOnly(plainNumber(number)))?.key ?? '';
    if (sectionKey.text == _autoKey) sectionKey.text = k;
    _autoKey = k;
  }

  /// قبل الإنشاء: مفتاح القسم المكتوب يُحفظ (رسالة إذا كان لقسم آخر).
  String? keepKey(ArchiveStore s) {
    final keys = SectionKeys.of(s), name = keys.resolve(section.text) ?? section.text.trim(), k = westernDigits(sectionKey.text.trim());
    if (k.isEmpty || k == keys.keyOf(name)) return null;
    // مقترح من الرقم وحده وهو معروف لقسم آخر: لا يُحفظ (التنبيه ظاهر في الشاشة)
    final other = keys.resolve(k);
    if (sectionKey.text == _autoKey && other != null && sectionNameKey(other) != sectionNameKey(name)) return null;
    final owner = keyOwner(s, k, name);
    if (owner != null) return 'المفتاح $k لقسم «$owner»: لكل قسم مفتاح واحد';
    setSectionKey(s, name, k);
    return null;
  }

  void clear() {
    section.clear();
    name.clear();
    sectionKey.clear();
    _autoSection = _autoName = _autoKey = '';
  }

  void dispose() {
    section.dispose();
    name.dispose();
    sectionKey.dispose();
  }
}

class NewFolderFields extends StatelessWidget {
  const NewFolderFields({super.key, required this.store, required this.yearId, required this.input, required this.target, required this.number, required this.onChanged, this.onNumber});
  final ArchiveStore store;
  final String yearId, number;
  final NewFolderInput input;
  final FolderTarget target;
  final VoidCallback onChanged;

  /// كُتب رقم الإضبارة بلا مفتاح قسمها: الرقم الكامل المقترح إذا ضغطه المستخدم.
  final ValueChanged<String>? onNumber;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, keys = SectionKeys.of(store);
    final raw = input.section.text.trim(), resolved = raw.isEmpty ? '' : keys.resolve(raw);
    final typed = resolved ?? '', k = sectionNameKey(typed), byKey = raw.isNotEmpty && RegExp(r'^\d+$').hasMatch(westernDigits(raw));
    final key = westernDigits(input.sectionKey.text.trim()), full = key.isEmpty ? '' : keys.write(key, numberKey(number));
    final read = keys.read(folderNumberOnly(plainNumber(number)));
    final here = [for (final x in store.sectionsOf(yearId)) x.name];
    final names = <String>[];
    for (final n in [...here, ...folderRefsOf(store).keys, for (final (n, _) in keys.all) n]) {
      if (!names.any((x) => sectionNameKey(x) == sectionNameKey(n))) names.add(n);
    }
    final exists = here.any((x) => sectionNameKey(x) == k);
    final want = keys.sectionFor(number);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (target.refSection != null)
        Text('غير موجودة في هذه السنة: ستُنشأ من المرجع «${target.refName}» في قسم «${typed.isEmpty ? target.refSection : typed}»',
            key: const Key('manual_target_ref'), style: TextStyle(color: cs.primary, fontWeight: FontWeight.w600, height: 1.6))
      else
        Text('إضبارة جديدة: ستُنشأ مع نموذج ترحيلها وواجهتها وسجلات قسمها ومجلدات صورها', key: const Key('manual_target_new'), style: TextStyle(color: cs.primary, fontWeight: FontWeight.w600, height: 1.6)),
      const SizedBox(height: 10),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: TextField(
            key: const Key('manual_section'),
            controller: input.section,
        decoration: const InputDecoration(labelText: 'اسم القسم أو مفتاحه', hintText: 'مثل: الميرة، أو 4', prefixIcon: Icon(Icons.apartment_rounded)),
            onChanged: (_) {
              input.suggestKey(store, number);
              onChanged();
            },
          ),
        ),
        const SizedBox(width: 8),
        SizedBox(
          width: 104,
          child: TextField(
            key: const Key('manual_section_key'),
            controller: input.sectionKey,
            textAlign: TextAlign.center,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9\u0660-\u0669\u06F0-\u06F9]'))],
            decoration: const InputDecoration(labelText: 'المفتاح'),
            onChanged: (_) => onChanged(),
          ),
        ),
      ]),
      const SizedBox(height: 6),
      Wrap(spacing: 6, runSpacing: 4, children: [
        for (final n in names.where((n) => k.isEmpty || sectionNameKey(n).contains(k) || names.every((x) => !sectionNameKey(x).contains(k)) || names.any((x) => sectionNameKey(x) == k)).take(14))
          ChoiceChip(
            key: Key('manual_sec_$n'),
            label: Text(keys.keyOf(n) == null ? n : '$n (${keys.keyOf(n)})'),
            selected: sectionNameKey(n) == k,
            onSelected: (_) {
              input.section.text = n;
              input.suggestKey(store, number);
              onChanged();
            },
          ),
      ]),
      if (byKey)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(resolved == null ? 'لا يوجد قسم مفتاحه $raw: اكتب اسم القسم' : 'المفتاح $raw: قسم «$typed»',
              key: const Key('manual_section_bykey'), style: TextStyle(color: resolved == null ? cs.error : cs.primary, fontWeight: FontWeight.w600, height: 1.6)),
        ),
      if (onNumber != null && full.isNotEmpty && RegExp(r'^\d+$').hasMatch(numberKey(number)))
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: ActionChip(
            key: const Key('manual_full_number'),
            avatar: const Icon(Icons.auto_fix_high_rounded, size: 18),
            label: Text('الرقم الكامل: ${showNumber(full)}'),
            onPressed: () => onNumber!(full),
          ),
        ),
      if (read != null && typed.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text('قسم «$typed» • الإضبارة ${read.folder}${folderSpecs[read.spec] == null ? '' : ' • ${folderSpecs[read.spec]}'}',
              key: const Key('manual_number_read'), style: TextStyle(color: cs.onSurfaceVariant, height: 1.6)),
        ),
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
