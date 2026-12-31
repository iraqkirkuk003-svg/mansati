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
  final _focus = FocusNode();
  bool _typing = false, _filter = false, _open = false;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _toggle([bool? open]) => setState(() {
        _open = open ?? !_open;
        _filter = false;
      });

  void _set(String v) {
    widget.controller.value = TextEditingValue(text: v, selection: TextSelection.collapsed(offset: v.length));
    widget.onChanged();
  }

  void _write() {
    setState(() {
      _typing = true;
      _open = false;
    });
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
    Widget row(Key key, IconData icon, String name, VoidCallback onTap, {String? end, bool on = false}) => ListTile(
          key: key,
          dense: true,
          minTileHeight: 46,
          leading: Icon(icon, color: on ? cs.primary : cs.onSurfaceVariant),
          title: Text(name, style: TextStyle(fontSize: 16, fontWeight: on ? FontWeight.w800 : FontWeight.w600)),
          trailing: end == null ? null : Text(end, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17, color: cs.primary)),
          onTap: onTap,
        );
    // القائمة تنفتح تحت الخانة داخل البطاقة نفسها: لا تنغلق وحدها إذا تحركت الشاشة أو أُغلقت لوحة المفاتيح
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TextField(
        key: const Key('manual_section'),
        controller: widget.controller,
        focusNode: _focus,
        keyboardType: _typing ? TextInputType.text : TextInputType.none,
        onTap: _typing ? null : _toggle,
        onChanged: (_) {
          setState(() {
            _filter = true;
            _open = !_typing;
          });
          widget.onChanged();
        },
        onSubmitted: (_) {
          if (_filter && show.length == 1) _set(show.single.$1);
          _toggle(false);
        },
        decoration: InputDecoration(
          labelText: 'القسم',
          hintText: _typing ? 'اكتب اسم القسم' : 'اختر القسم',
          floatingLabelBehavior: FloatingLabelBehavior.always,
          prefixIcon: const Icon(Icons.apartment_rounded),
          suffixIcon: IconButton(
            key: const Key('manual_section_open'),
            tooltip: 'كل الأقسام',
            icon: Icon(_open ? Icons.arrow_drop_up_rounded : Icons.arrow_drop_down_rounded, size: 34),
            onPressed: () {
              setState(() => _typing = false);
              _toggle();
            },
          ),
        ),
      ),
      if (_open)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Material(
            key: const Key('manual_section_list'),
            color: cs.surfaceContainerHighest,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: cs.outlineVariant)),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 470),
              child: SingleChildScrollView(
                child: Column(children: [
                  for (final (name, key) in show)
                    row(Key('manual_sec_$name'), sectionNameKey(name) == k ? Icons.check_circle_rounded : Icons.apartment_rounded, name, () {
                      setState(() => _open = _typing = false);
                      _set(name);
                    }, end: key == null ? null : screenDigits(key), on: sectionNameKey(name) == k),
                  row(const Key('manual_sec_other'), Icons.edit_rounded, 'كتابة قسم آخر…', _write),
                ]),
              ),
            ),
          ),
        ),
    ]);
  }
}
