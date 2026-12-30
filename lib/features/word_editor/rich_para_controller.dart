import 'package:flutter/material.dart';

import 'package:xml/xml.dart' show XmlElement;

import '../../core/word/docx_model.dart';
import '../../core/word/docx_pkg.dart' show elems;

/// علامة مخفية أول كل فقرة: حذفها (مسح للخلف من أول الفقرة) يعني دمج الفقرة بالي قبلها،
/// وهذا يشتغل حتى بلوحة مفاتيح الهاتف التي لا ترسل زر المسح عند أول السطر.
const sentinel = '\u200B';

Color hexColor(String hex) => Color(0xFF000000 | int.parse(hex, radix: 16));

String colorHex(Color c) => (c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase();

/// خطوط بديلة للعرض إذا خط الملف غير موجود على الجهاز (نسخي للعربي، والثاني للأرقام واللاتيني).
const docFontFallback = ['NotoNaskh', 'IBMPlexArabic'];

/// مقاس العرض: حجم الخط بالنقاط ← بكسل الشاشة.
const ptScale = 1.33;

/// شكل جزء فوق شكل نمط فقرته [look].
TextStyle runTextStyle(RStyle s, RStyle look, TextStyle base, {double scale = ptScale}) {
  final size = s.size ?? look.size, small = s.script != null;
  final color = s.color ?? look.color;
  final hi = s.highlight ?? look.highlight;
  return base.copyWith(
    fontWeight: s.bold || (look.bold && !s.offBold) ? FontWeight.w700 : null,
    fontStyle: s.italic || (look.italic && !s.offItalic) ? FontStyle.italic : null,
    decorationStyle: s.dbl ? TextDecorationStyle.double : null,
    decoration: TextDecoration.combine([if (s.underline || look.underline) TextDecoration.underline, if (s.strike || look.strike) TextDecoration.lineThrough]),
    color: color == null ? null : hexColor(color),
    // السمة الداكنة تعطي خط التسطير لوناً أبيض لا يُرى على الورقة
    decorationColor: color == null ? base.color ?? Colors.black : hexColor(color),
    backgroundColor: hi == null ? null : hexColor(hi),
    fontFamily: s.font ?? look.font,
    fontFamilyFallback: docFontFallback,
    fontSize: size == null && !small ? null : (size ?? 12) * scale * (small ? 0.72 : 1),
  );
}

/// الأرقام المرتفعة والمنخفضة بحروفها الخاصة (نفس عدد الحروف، فالمؤشر يبقى بمكانه).
String scriptText(String t, String? script) {
  if (script == null) return t;
  const sup = {'0': '⁰', '1': '¹', '2': '²', '3': '³', '4': '⁴', '5': '⁵', '6': '⁶', '7': '⁷', '8': '⁸', '9': '⁹', '+': '⁺', '-': '⁻', '=': '⁼', '(': '⁽', ')': '⁾', 'n': 'ⁿ'};
  const sub = {'0': '₀', '1': '₁', '2': '₂', '3': '₃', '4': '₄', '5': '₅', '6': '₆', '7': '₇', '8': '₈', '9': '₉', '+': '₊', '-': '₋', '=': '₌', '(': '₍', ')': '₎'};
  final m = script == 'superscript' ? sup : sub;
  return [for (final c in t.split('')) m[c] ?? c].join();
}

/// أول الفقرة: مكان العلامة المخفية (حرف واحد)، وفيه مسافة بداية السطر الأول.
InlineSpan leadSpan(double width) => width > 0 ? WidgetSpan(child: SizedBox(width: width)) : const TextSpan(text: sentinel);

/// أجزاء الفقرة للعرض (للكتابة وللعرض الثابت): النص بتنسيقه، والصور والحقول والأشكال كما هي بمكانها.
List<InlineSpan> paraSpans(EPara p, WordDoc doc, TextStyle base, {double scale = ptScale}) {
  final look = doc.styleLook(p.p.styleId);
  return [
    for (final s in p.segs)
      if (s.obj != null)
        WidgetSpan(alignment: PlaceholderAlignment.middle, child: _ObjView(doc: doc, obj: s.obj!, style: runTextStyle(s.style, look, base, scale: scale), zoom: scale / ptScale))
      else if (s.text.isNotEmpty)
        // الرقم المرتفع بحرفه الخاص: لا يُصغَّر مرتين
        TextSpan(text: scriptText(s.text, s.style.script), style: s.style.script != null && scriptText(s.text, s.style.script) != s.text ? runTextStyle(s.style, look, base, scale: scale / 0.72) : runTextStyle(s.style, look, base, scale: scale)),
  ];
}

class _ObjView extends StatelessWidget {
  const _ObjView({required this.doc, required this.obj, required this.style, this.zoom = 1});
  final double zoom;
  final WordDoc doc;
  final XmlElement obj;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final im = doc.imageOf(obj);
    final label = im == null ? WordDoc.objLabel(obj) : '';
    if (im != null) {
      final w = (im.$2 * 37.8 * zoom).clamp(8.0, 2000.0);
      return Image.memory(
        im.$1,
        width: w,
        gaplessPlayback: true,
        cacheWidth: (w * MediaQuery.devicePixelRatioOf(context)).round(),
        errorBuilder: (_, __, ___) => const Icon(Icons.image_outlined, color: Colors.black54),
      );
    }
    if (label.isEmpty) return const SizedBox(width: 1);
    final box = label.contains('\n') || elems(obj, 'txbxContent').isNotEmpty;
    return Container(
      padding: EdgeInsets.symmetric(horizontal: box ? 8 : 2, vertical: box ? 6 : 0),
      decoration: BoxDecoration(color: const Color(0x14000000), borderRadius: BorderRadius.circular(3), border: box ? Border.all(color: Colors.black38) : null),
      child: Text(label, style: style),
    );
  }
}

/// متحكم نص فقرة منسّقة: يعرض كل جزء بتنسيقه، ويحدّث أجزاء الفقرة مع كل كتابة.
class RichParaController extends TextEditingController {
  RichParaController(this.para, {required this.doc, required this.lead, this.scale, required this.onBefore, required this.onEnter, required this.onJoinPrev, required this.onEdited, this.onSelect}) : super(text: sentinel + para.text) {
    _last = text;
    addListener(_changed);
  }

  EPara para;
  final WordDoc doc;
  final double Function() lead;

  /// بكسل لكل نقطة (مع التكبير).
  final double Function()? scale;

  /// قبل أن يتغير النص (لحفظ خطوة التراجع بالحالة السابقة).
  final void Function(RichParaController c) onBefore;
  final void Function(RichParaController c, List<int> cuts) onEnter;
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
      // مواضع القطع بعد حذف علامات السطر (اللصق بعدة أسطر = عدة فقرات)
      final cuts = <int>[];
      for (var i = nl; i >= 0; i = clean.indexOf('\n', i + 1)) {
        cuts.add(i - cuts.length);
      }
      final beforeText = clean.replaceAll('\n', '');
      onBefore(this);
      applyTextChange(para, para.text, beforeText, typing: typing);
      typing = null;
      _muted = true;
      value = TextEditingValue(text: sentinel + para.text, selection: TextSelection.collapsed(offset: nl + 1));
      _last = text;
      _muted = false;
      onEnter(this, cuts);
      return;
    }
    onBefore(this);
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
    // النص المعروض لازم يطابق نص الحقل
    if (sentinel + para.text != text) return TextSpan(text: text, style: base);
    return TextSpan(style: base, children: [leadSpan(lead()), ...paraSpans(para, doc, base, scale: scale?.call() ?? ptScale)]);
  }

  @override
  void dispose() {
    removeListener(_changed);
    super.dispose();
  }
}
