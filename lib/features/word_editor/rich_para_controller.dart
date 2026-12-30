import 'package:flutter/material.dart';

import '../../core/word/docx_model.dart';

/// علامة مخفية أول كل فقرة: حذفها (مسح للخلف من أول الفقرة) يعني دمج الفقرة بالي قبلها،
/// وهذا يشتغل حتى بلوحة مفاتيح الهاتف التي لا ترسل زر المسح عند أول السطر.
const sentinel = '\u200B';

Color hexColor(String hex) => Color(0xFF000000 | int.parse(hex, radix: 16));

String colorHex(Color c) => (c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase();

/// مقاس العرض: حجم الخط بالنقاط ← بكسل الشاشة.
const ptScale = 1.33;

TextStyle runTextStyle(RStyle s, PStyle p, TextStyle base) {
  final def = builtinStyles.where((x) => x.$1 == p.styleId).firstOrNull;
  final size = s.size ?? (def != null && def.$1 != null ? def.$3 : null);
  return base.copyWith(
    fontWeight: s.bold || (def?.$4 ?? false) ? FontWeight.w700 : null,
    fontStyle: s.italic || p.styleId == 'Quote' ? FontStyle.italic : null,
    decoration: TextDecoration.combine([if (s.underline) TextDecoration.underline, if (s.strike) TextDecoration.lineThrough]),
    color: s.color == null ? (def != null && def.$1 != null && p.styleId != 'Quote' ? const Color(0xFF1F3864) : null) : hexColor(s.color!),
    backgroundColor: s.highlight == null ? null : hexColor(s.highlight!),
    fontFamily: s.font,
    fontSize: size == null ? null : size * ptScale,
  );
}

/// متحكم نص فقرة منسّقة: يعرض كل جزء بتنسيقه، ويحدّث أجزاء الفقرة مع كل كتابة.
class RichParaController extends TextEditingController {
  RichParaController(this.para, {required this.onEnter, required this.onJoinPrev, required this.onEdited, this.onSelect}) : super(text: sentinel + para.text) {
    _last = text;
    addListener(_changed);
  }

  EPara para;
  final void Function(RichParaController c, int offset) onEnter;
  final void Function(RichParaController c) onJoinPrev;
  final void Function(RichParaController c) onEdited;
  final void Function(RichParaController c)? onSelect;
  TextSelection? _lastSel;

  /// تنسيق الكتابة القادمة (بعد ضغط عريض مثلاً بلا تحديد).
  RStyle? typing;
  late String _last;
  bool _muted = false;

  /// تحديد داخل نص الفقرة (بدون العلامة المخفية).
  (int, int) get range {
    final s = selection;
    if (!s.isValid) return (para.text.length, para.text.length);
    final a = (s.start - 1).clamp(0, para.text.length), b = (s.end - 1).clamp(0, para.text.length);
    return (a, b);
  }

  /// بعد تغيير الفقرة من الخارج (تنسيق، استبدال).
  void sync({TextSelection? sel}) {
    _muted = true;
    final t = sentinel + para.text;
    value = TextEditingValue(text: t, selection: sel ?? TextSelection.collapsed(offset: selection.isValid ? selection.baseOffset.clamp(1, t.length) : t.length));
    _last = t;
    _muted = false;
  }

  void selectRange(int a, int b) {
    selection = TextSelection(baseOffset: a + 1, extentOffset: b + 1);
  }

  void _changed() {
    if (_muted) return;
    final now = text;
    if (now == _last) {
      // تحريك المؤشر فقط: لا يقف قبل العلامة المخفية
      if (selection.isValid && selection.isCollapsed && selection.baseOffset == 0 && now.isNotEmpty) {
        _muted = true;
        selection = const TextSelection.collapsed(offset: 1);
        _muted = false;
      }
      if (selection != _lastSel) {
        _lastSel = selection;
        typing = null;
        onSelect?.call(this);
      }
      return;
    }
    _lastSel = selection;
    if (!now.startsWith(sentinel)) {
      // انحذفت العلامة: مسح للخلف من أول الفقرة
      final rest = now.replaceAll(sentinel, '');
      if (rest == para.text) {
        _muted = true;
        value = TextEditingValue(text: sentinel + para.text, selection: const TextSelection.collapsed(offset: 1));
        _last = text;
        _muted = false;
        onJoinPrev(this);
        return;
      }
    }
    final clean = now.replaceAll(sentinel, '');
    final nl = clean.indexOf('\n');
    if (nl >= 0) {
      // Enter: فقرة جديدة (ما قبل السطر يبقى، والباقي ينقل)
      final beforeText = clean.replaceFirst('\n', '');
      applyTextChange(para, para.text, beforeText, typing: typing);
      typing = null;
      _muted = true;
      value = TextEditingValue(text: sentinel + para.text, selection: TextSelection.collapsed(offset: nl + 1));
      _last = text;
      _muted = false;
      onEnter(this, nl);
      return;
    }
    applyTextChange(para, para.text, clean, typing: typing);
    if (!now.startsWith(sentinel)) {
      _muted = true;
      final off = (selection.baseOffset + 1).clamp(1, clean.length + 1);
      value = TextEditingValue(text: sentinel + clean, selection: TextSelection.collapsed(offset: off));
      _muted = false;
    }
    _last = text;
    onEdited(this);
  }

  @override
  TextSpan buildTextSpan({required BuildContext context, TextStyle? style, required bool withComposing}) {
    final base = style ?? const TextStyle();
    final children = <InlineSpan>[TextSpan(text: sentinel, style: base)];
    for (final s in para.segs) {
      if (s.obj != null) {
        children.add(TextSpan(text: s.text, style: base.copyWith(backgroundColor: const Color(0x334A90E2), color: const Color(0xFF4A90E2))));
      } else if (s.text.isNotEmpty) {
        children.add(TextSpan(text: s.text, style: runTextStyle(s.style, para.p, base)));
      }
    }
    // النص المعروض لازم يطابق نص الحقل (أثناء الكتابة قبل التحديث)
    final shown = children.map((c) => (c as TextSpan).text ?? '').join();
    if (shown != text) return TextSpan(text: text, style: runTextStyle(styleAt(para, para.text.length), para.p, base));
    return TextSpan(style: base, children: children);
  }

  @override
  void dispose() {
    removeListener(_changed);
    super.dispose();
  }
}
