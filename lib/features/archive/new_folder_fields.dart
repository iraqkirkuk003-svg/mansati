import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/archive/archive_store.dart';
import '../../core/archive/archive_text.dart';
import '../../core/archive/folder_refs.dart' show folderRefsOf;
import '../../core/archive/manual_doc.dart';
import '../../core/archive/section_keys.dart';
import 'archive_edit_ui.dart' show keyOwner;
import 'section_menu.dart';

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

/// الأرقام تُكتب بالشكل المختار (123 أو ١٢٣) مهما كانت لوحة المفاتيح.
class NumeralsFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue old, TextEditingValue now) {
    final t = screenDigits(now.text);
    return t == now.text ? now : now.copyWith(text: t);
  }
}

/// قسم إضبارة جديدة واسمها ومفتاحها. القسم يُكتب وحده من المرجع أو من مفتاح الرقم، ويمكن كتابة أي قسم: غير الموجود يُنشأ.
class NewFolderInput {
  final section = TextEditingController(), name = TextEditingController(), sectionKey = TextEditingController();
  String _autoSection = '', _autoName = '', _autoKey = '';
  final nameFocus = FocusNode();

  /// سبب رفض الاسم عند الحفظ: يظهر بالأحمر تحت الخانة حتى يُكتب.
  String? nameError;

  /// يملأ ما لم يكتبه المستخدم بنفسه.
  void suggest(ArchiveStore s, String yearId, FolderTarget t, String number, {bool withKey = true}) {
    final sec = t.refSection ?? SectionKeys.of(s).sectionFor(number) ?? '', n = t.refName ?? siblingName(s, yearId, number) ?? '';
    if (section.text == _autoSection) section.text = sec;
    if (name.text == _autoName) name.text = n;
    _autoSection = sec;
    _autoName = n;
    if (withKey) suggestKey(s, number);
  }

  /// إضبارة موجودة: يُعرض قسمها (ويُبدَّل إذا تغيّر الرقم).
  void show(String sectionName, [String folderName = '']) {
    section.text = _autoSection = sectionName;
    name.text = _autoName = isUnnamedFolder(folderName) ? '' : folderName;
  }

  /// مفتاح القسم المكتوب: المعروف، وإلا أول رقم من يمين رقم الإضبارة (يُحفظ للقسم الجديد). ما كتبه المستخدم لا يتغير.
  void suggestKey(ArchiveStore s, String number) {
    final keys = SectionKeys.of(s), typed = section.text.trim();
    final name = typed.isEmpty ? null : keys.resolve(typed);
    final k = name == null ? '' : screenDigits(keys.keyOf(name) ?? keys.read(folderNumberOnly(plainNumber(number)))?.key ?? '');
    if (sectionKey.text == _autoKey) sectionKey.text = k;
    _autoKey = k;
  }

  /// قبل الإنشاء: مفتاح القسم يُحفظ ليتعلمه البرنامج (يرجع رسالة إذا كتبته لقسم له مفتاح غيره).
  /// [keyIsNumber]: المفتاح جزء من رقم الإضبارة: إذا كان معروفاً لقسم آخر لا يُحفظ ولا يمنع (التنبيه ظاهر في الشاشة).
  String? keepKey(ArchiveStore s, {bool keyIsNumber = false}) {
    final keys = SectionKeys.of(s), name = keys.resolve(section.text) ?? section.text.trim(), k = westernDigits(sectionKey.text.trim());
    if (k.isEmpty || k == keys.keyOf(name)) return null;
    final other = keys.resolve(k);
    if ((keyIsNumber || sectionKey.text == _autoKey) && other != null && sectionNameKey(other) != sectionNameKey(name)) return null;
    final owner = keyOwner(s, k, name);
    if (owner != null) return 'المفتاح $k لقسم «$owner»: لكل قسم مفتاح واحد';
    setSectionKey(s, name, k);
    return null;
  }

  void dispose() {
    nameFocus.dispose();
    section.dispose();
    name.dispose();
    sectionKey.dispose();
  }
}

class NewFolderFields extends StatelessWidget {
  const NewFolderFields({super.key, required this.store, required this.yearId, required this.input, required this.target, required this.number, required this.onChanged, this.onSection, this.numberRow, this.wide = false, this.onBringRefs});
  final ArchiveStore store;
  final String yearId, number;
  final NewFolderInput input;
  final FolderTarget target;
  final VoidCallback onChanged;

  /// تغيّر القسم (كتابة أو اختيار)، قبل [onChanged].
  final VoidCallback? onSection;

  /// خانات الرقم تحت القسم (فيها المفتاح). null: خانة المفتاح بجانب القسم.
  final Widget? numberRow;

  /// الحاسوب: القسم وخانات الرقم جنب بعض.
  final bool wide;

  /// المرجع فارغ: يُجلب من مشروع أو جهاز آخر فتُكتب الأسماء وحدها.
  final VoidCallback? onBringRefs;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, keys = SectionKeys.of(store);
    final raw = input.section.text.trim(), resolved = raw.isEmpty ? '' : keys.resolve(raw);
    final typed = resolved ?? '', k = sectionNameKey(typed), byKey = raw.isNotEmpty && RegExp(r'^\d+$').hasMatch(westernDigits(raw));
    final read = keys.read(folderNumberOnly(plainNumber(number)));
    final here = [for (final x in store.sectionsOf(yearId)) x.name];
    final names = <String>[];
    for (final n in [...here, ...folderRefsOf(store).keys, for (final (n, _) in keys.all) n]) {
      if (!names.any((x) => sectionNameKey(x) == sectionNameKey(n))) names.add(n);
    }
    int order(String n) => int.tryParse(keys.keyOf(n) ?? '') ?? 1 << 20;
    names.sort((a, b) => order(a) != order(b) ? order(a) - order(b) : a.compareTo(b));
    final isNew = target.folder == null && numberKey(number).isNotEmpty;
    final exists = here.any((x) => sectionNameKey(x) == k);
    final want = keys.sectionFor(number), specs = specNames(store);

    void sectionChanged() {
      if (onSection != null) {
        onSection!();
      } else {
        input.suggestKey(store, number);
      }
      onChanged();
    }

    Widget note(String key, String text, {bool bad = false, bool bold = false}) => Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(text, key: Key(key), style: TextStyle(color: bad ? cs.error : cs.primary, fontWeight: bold ? FontWeight.w600 : null, height: 1.6)),
        );

    final sectionField = SectionMenu(controller: input.section, sections: [for (final n in names) (n, keys.keyOf(n))], onChanged: sectionChanged);
    // اسم الإضبارة: الموجودة والمعروفة بالمرجع يظهر اسمها، والجديدة أو «غير مسماة» يُكتب ويُضاف إلى المرجع
    final named = target.folder != null && !isUnnamedFolder(target.folder!.name);
    final nameField = TextField(
      key: const Key('manual_folder_name'),
      controller: input.name,
      readOnly: named,
      focusNode: input.nameFocus,
      decoration: InputDecoration(
        errorText: named || folderNameProblem(input.name.text) == null ? null : input.nameError, // كُتب الاسم وحده من المرجع: يزول التنبيه
        labelText: 'اسم الإضبارة',
        floatingLabelBehavior: FloatingLabelBehavior.always,
        // مثال باهت: لا يُظن أنه اسم مكتوب
        hintText: named ? null : 'مثال: التعاميم والأوامر',
        hintStyle: TextStyle(color: cs.onSurfaceVariant.withValues(alpha: 0.45), fontStyle: FontStyle.italic),
        helperText: named
            ? 'موجودة في الأرشيف'
            : target.folder != null
                ? 'بلا اسم بعد: اكتبه ويُحفظ مع الكتاب'
                : input.name.text.trim().isNotEmpty && input.name.text.trim() == target.refName
                    ? 'من المرجع'
                    : input.name.text.trim().isEmpty
                        ? 'اكتب اسمها مرة واحدة: يُحفظ في المرجع ويُكتب وحده بعدها'
                        : 'جديدة: تُضاف إلى المرجع باسمها ورقمها',
        prefixIcon: Icon(named ? Icons.folder_special_rounded : Icons.create_new_folder_rounded),
      ),
      onChanged: (_) {
        input.nameError = null;
        onChanged();
      },
    );
    final bring = onBringRefs == null || named || target.refName != null || input.name.text.trim().isNotEmpty || folderRefsOf(store).isNotEmpty
        ? null
        : Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(key: const Key('manual_bring_refs'), icon: const Icon(Icons.move_down_rounded, size: 18), label: const Text('لا مرجع في هذا المشروع: جلب المراجع لتُكتب الأسماء وحدها'), onPressed: onBringRefs),
          );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      // القسم ثم رقم الإضبارة، وأول رقم فيه يكتب القسم وحده
      if (numberRow != null && wide)
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            flex: 2,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [const Text('القسم', style: TextStyle(fontWeight: FontWeight.w700)), const SizedBox(height: 10), sectionField]),
          ),
          const SizedBox(width: 16),
          Expanded(flex: 3, child: numberRow!),
        ])
      else if (numberRow != null)
        sectionField
      else
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: sectionField),
          const SizedBox(width: 8),
          SizedBox(
            width: 92,
            child: TextField(
              key: const Key('manual_section_key'),
              controller: input.sectionKey,
              textAlign: TextAlign.center,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9\u0660-\u0669\u06F0-\u06F9]')), NumeralsFormatter()],
              decoration: const InputDecoration(labelText: 'المفتاح'),
              onChanged: (_) => onChanged(),
            ),
          ),
        ]),
      if (byKey) note('manual_section_bykey', resolved == null ? 'لا يوجد قسم مفتاحه $raw: اكتب اسم القسم' : 'المفتاح $raw: قسم «$typed»', bad: resolved == null, bold: true),
      if (numberRow != null) ...[
        if (!wide) ...[const SizedBox(height: 14), numberRow!],
        if (numberKey(number).isNotEmpty) ...[const SizedBox(height: 12), nameField, if (bring != null) bring],
      ],
      if (isNew) ...[
        if (target.refSection != null)
          note('manual_target_ref', 'غير موجودة في هذه السنة: ستُنشأ من المرجع «${target.refName}» في قسم «${typed.isEmpty ? target.refSection : typed}»', bold: true)
        else
          note('manual_target_new', 'إضبارة جديدة: ستُنشأ مع نموذج ترحيلها وواجهتها وسجلات قسمها ومجلدات صورها', bold: true),
        if (read != null && typed.isNotEmpty)
          note('manual_number_read', 'قسم «$typed» • الإضبارة ${screenDigits(read.folder)}${specs[read.spec] == null ? '' : ' • ${specs[read.spec]}'}'),
        if (typed.isNotEmpty && !exists) note('manual_section_new', 'القسم «$typed» غير موجود في هذه السنة: سيُنشأ'),
        if (typed.isNotEmpty && want != null && sectionNameKey(want) != k) note('manual_section_warn', 'انتبه: الرقم ${showNumber(number)} يبدأ بمفتاح قسم «$want»', bad: true),
        if (numberRow == null) ...[const SizedBox(height: 10), nameField],
      ],
    ]);
  }
}
