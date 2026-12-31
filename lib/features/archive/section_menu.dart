import 'package:flutter/material.dart';

import '../../core/archive/archive_text.dart';
import '../../core/archive/section_keys.dart';

/// خانة القسم قائمة منسدلة بكل الأقسام ومفاتيحها: الضغط يفتحها بلا لوحة مفاتيح، والكتابة من لوحة الحاسوب تصفّيها،
/// و«كتابة قسم آخر» يفتح لوحة المفاتيح لقسم غير موجود في القائمة.
class SectionMenu extends StatefulWidget {
  const SectionMenu({super.key, required this.controller, required this.sections, required this.onChanged});
  final TextEditingController controller;

  /// اسم القسم ومفتاحه (null: لا مفتاح بعد).
  final List<(String name, String? key)> sections;
  final VoidCallback onChanged;

  @override
  State<SectionMenu> createState() => _SectionMenuState();
}

class _SectionMenuState extends State<SectionMenu> {
  final _menu = MenuController(), _focus = FocusNode();
  bool _typing = false, _filter = false;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _open() {
    setState(() => _filter = false);
    if (!_menu.isOpen) _menu.open();
  }

  void _set(String v) {
    widget.controller.value = TextEditingValue(text: v, selection: TextSelection.collapsed(offset: v.length));
    widget.onChanged();
  }

  void _write() {
    setState(() => _typing = true);
    _set('');
    // لوحة المفاتيح لا تُفتح لخانة مُركَّز عليها قبل تغيّر نوعها: يُترك التركيز ثم يُطلب
    _focus.unfocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, raw = widget.controller.text.trim(), k = sectionNameKey(raw), digits = westernDigits(raw);
    final show = [
      for (final x in widget.sections)
        if (!_filter || k.isEmpty || sectionNameKey(x.$1).contains(k) || x.$2 == digits) x,
    ];
    return LayoutBuilder(
      builder: (context, box) => MenuAnchor(
        controller: _menu,
        childFocusNode: _focus,
        crossAxisUnconstrained: false,
        style: MenuStyle(
          minimumSize: WidgetStatePropertyAll(Size(box.maxWidth, 0)),
          maximumSize: WidgetStatePropertyAll(Size(box.maxWidth, 380)),
        ),
        menuChildren: [
          for (final (name, key) in show)
            MenuItemButton(
              key: Key('manual_sec_$name'),
              leadingIcon: Icon(sectionNameKey(name) == k ? Icons.check_circle_rounded : Icons.apartment_rounded, color: cs.primary),
              trailingIcon: key == null ? null : Text(screenDigits(key), style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: cs.primary)),
              onPressed: () {
                setState(() => _typing = false);
                _set(name);
              },
              child: Text(name, style: TextStyle(fontWeight: sectionNameKey(name) == k ? FontWeight.w800 : FontWeight.w600)),
            ),
          MenuItemButton(
            key: const Key('manual_sec_other'),
            leadingIcon: Icon(Icons.edit_rounded, color: cs.onSurfaceVariant),
            onPressed: _write,
            child: const Text('كتابة قسم آخر…'),
          ),
        ],
        child: TextField(
          key: const Key('manual_section'),
          controller: widget.controller,
          focusNode: _focus,
          keyboardType: _typing ? TextInputType.text : TextInputType.none,
          onTap: _typing ? null : _open,
          onChanged: (_) {
            setState(() => _filter = true);
            widget.onChanged();
          },
          onSubmitted: (_) {
            if (_filter && show.length == 1) _set(show.single.$1);
            _menu.close();
          },
          decoration: InputDecoration(
            labelText: 'القسم',
            hintText: _typing ? 'اكتب اسم القسم' : 'اختر القسم',
            floatingLabelBehavior: FloatingLabelBehavior.always,
            prefixIcon: const Icon(Icons.apartment_rounded),
            suffixIcon: IconButton(
              key: const Key('manual_section_open'),
              tooltip: 'كل الأقسام',
              icon: const Icon(Icons.arrow_drop_down_circle_outlined),
              onPressed: _open,
            ),
          ),
        ),
      ),
    );
  }
}
