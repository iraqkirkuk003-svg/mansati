import 'dart:math' as math;
import 'dart:typed_data';

import 'package:pdf/pdf.dart' show PdfColor;
import 'package:pdf/widgets.dart' as pw;

import '../convert/pdf_builder.dart' show PdfFonts;
import 'pdf_edit.dart' show overlayPages;

/// الإضافات فوق الصفحات: علامة مائية، ترقيم، رأس وتذييل، توقيع أو ختم.
/// كلها تُرسم كطبقة فوق المحتوى الأصلي، فيبقى نص الملف قابلاً للبحث والنسخ.

/// الصفحات المستهدفة.
class PageSelection {
  const PageSelection.all({this.skipFirst = false}) : pages = null, onlyFirst = false, onlyLast = false;
  const PageSelection.first() : pages = null, skipFirst = false, onlyFirst = true, onlyLast = false;
  const PageSelection.last() : pages = null, skipFirst = false, onlyFirst = false, onlyLast = true;
  const PageSelection.only(List<int> this.pages) : skipFirst = false, onlyFirst = false, onlyLast = false;

  /// أرقام من 0 (null = حسب الخيارات الأخرى).
  final List<int>? pages;
  final bool skipFirst, onlyFirst, onlyLast;

  bool includes(int i, int count) {
    if (pages != null) return pages!.contains(i);
    if (onlyFirst) return i == 0;
    if (onlyLast) return i == count - 1;
    if (skipFirst && i == 0) return false;
    return true;
  }
}

/// تسعة مواضع على الصفحة.
enum Anchor { topRight, topCenter, topLeft, middleRight, center, middleLeft, bottomRight, bottomCenter, bottomLeft }

extension AnchorText on Anchor {
  String get label => const {
        Anchor.topRight: 'أعلى اليمين',
        Anchor.topCenter: 'أعلى الوسط',
        Anchor.topLeft: 'أعلى اليسار',
        Anchor.middleRight: 'وسط اليمين',
        Anchor.center: 'الوسط',
        Anchor.middleLeft: 'وسط اليسار',
        Anchor.bottomRight: 'أسفل اليمين',
        Anchor.bottomCenter: 'أسفل الوسط',
        Anchor.bottomLeft: 'أسفل اليسار',
      }[this]!;

  pw.Alignment get alignment => switch (this) {
        Anchor.topRight => pw.Alignment.topRight,
        Anchor.topCenter => pw.Alignment.topCenter,
        Anchor.topLeft => pw.Alignment.topLeft,
        Anchor.middleRight => pw.Alignment.centerRight,
        Anchor.center => pw.Alignment.center,
        Anchor.middleLeft => pw.Alignment.centerLeft,
        Anchor.bottomRight => pw.Alignment.bottomRight,
        Anchor.bottomCenter => pw.Alignment.bottomCenter,
        Anchor.bottomLeft => pw.Alignment.bottomLeft,
      };
}

bool _rtl(String s) => s.runes.any((c) => (c >= 0x0600 && c <= 0x06FF) || (c >= 0x0750 && c <= 0x077F) || (c >= 0xFB50 && c <= 0xFEFF));

pw.Widget _text(String s, PdfFonts fonts, double size, int color, {bool bold = false}) => pw.Text(
      s,
      style: pw.TextStyle(font: bold ? fonts.bold : fonts.regular, fontSize: size, color: PdfColor.fromInt(color), wordSpacing: 1.7),
      textDirection: _rtl(s) ? pw.TextDirection.rtl : pw.TextDirection.ltr,
    );

/// النص مع المتغيرات: {n} رقم الصفحة، {total} عدد الصفحات، {date} تاريخ اليوم، {name} اسم الملف.
String fillPlaceholders(String t, {required int n, required int total, String name = '', DateTime? date}) {
  final d = date ?? DateTime.now();
  final ds = '${d.year}/${d.month.toString().padLeft(2, '0')}/${d.day.toString().padLeft(2, '0')}';
  return t.replaceAll('{n}', '$n').replaceAll('{total}', '$total').replaceAll('{date}', ds).replaceAll('{name}', name);
}

// ---------------- علامة مائية ----------------

class WatermarkSpec {
  const WatermarkSpec({
    this.text = '',
    this.image,
    this.opacity = 0.18,
    this.angle = 45,
    this.sizePct = 12,
    this.color = 0xFF9E9E9E,
    this.tiled = false,
    this.pages = const PageSelection.all(),
  });

  final String text;
  final Uint8List? image;

  /// 0..1
  final double opacity;

  /// بالدرجات (موجب = عكس عقارب الساعة).
  final double angle;

  /// حجم النص أو عرض الصورة: نسبة من عرض الصفحة.
  final double sizePct;
  final int color;
  final bool tiled;
  final PageSelection pages;
}

Future<Uint8List> addWatermark(Uint8List pdf, WatermarkSpec s, PdfFonts fonts) {
  if (s.text.trim().isEmpty && s.image == null) throw const FormatException('اكتب نص العلامة أو اختر صورة');
  final mem = s.image == null ? null : pw.MemoryImage(s.image!);
  return overlayPages(pdf, (i, count, w, h) {
    if (!s.pages.includes(i, count)) return null;
    final rad = -s.angle * math.pi / 180;
    pw.Widget mark() {
      if (mem != null) return pw.SizedBox(width: w * s.sizePct / 100 * 3, child: pw.Image(mem, fit: pw.BoxFit.contain));
      // حجم الخط: نسبة من عرض الصفحة
      return _text(s.text.trim(), fonts, w * s.sizePct / 100 / 2.2, s.color, bold: true);
    }

    final one = pw.Transform.rotate(angle: rad, child: mark());
    final body = s.tiled
        ? pw.Column(
            mainAxisAlignment: pw.MainAxisAlignment.spaceEvenly,
            children: [
              for (var r = 0; r < 4; r++)
                pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceEvenly, children: [for (var k = 0; k < 2; k++) pw.Transform.rotate(angle: rad, child: mark())]),
            ],
          )
        : pw.Center(child: one);
    return pw.Opacity(opacity: s.opacity.clamp(0.02, 1.0), child: body);
  }, theme: fonts.theme);
}

// ---------------- ترقيم الصفحات ----------------

class PageNumberSpec {
  const PageNumberSpec({
    this.format = 'صفحة {n} من {total}',
    this.anchor = Anchor.bottomCenter,
    this.start = 1,
    this.fontSize = 11,
    this.margin = 24,
    this.color = 0xFF000000,
    this.skipFirst = false,
  });
  final String format;
  final Anchor anchor;
  final int start;
  final double fontSize, margin;
  final int color;

  /// لا يُرقَّم الغلاف (والعدّ يبدأ من الصفحة الثانية).
  final bool skipFirst;
}

/// الصيغ الجاهزة.
const pageNumberFormats = ['{n}', 'صفحة {n}', 'صفحة {n} من {total}', '{n} / {total}', '- {n} -', 'Page {n} of {total}'];

Future<Uint8List> addPageNumbers(Uint8List pdf, PageNumberSpec s, PdfFonts fonts) => overlayPages(pdf, (i, count, w, h) {
      if (s.skipFirst && i == 0) return null;
      final n = s.start + (s.skipFirst ? i - 1 : i);
      final total = s.start - 1 + (s.skipFirst ? count - 1 : count);
      return pw.Padding(
        padding: pw.EdgeInsets.all(s.margin),
        child: pw.Align(alignment: s.anchor.alignment, child: _text(fillPlaceholders(s.format, n: n, total: total), fonts, s.fontSize, s.color)),
      );
    }, theme: fonts.theme);

// ---------------- رأس وتذييل ----------------

class HeaderFooterSpec {
  const HeaderFooterSpec({
    this.headerRight = '',
    this.headerCenter = '',
    this.headerLeft = '',
    this.footerRight = '',
    this.footerCenter = '',
    this.footerLeft = '',
    this.fontSize = 10,
    this.margin = 22,
    this.line = true,
    this.color = 0xFF333333,
    this.skipFirst = false,
    this.fileName = '',
    this.date,
  });
  final String headerRight, headerCenter, headerLeft, footerRight, footerCenter, footerLeft;
  final double fontSize, margin;
  final bool line, skipFirst;
  final int color;
  final String fileName;
  final DateTime? date;

  bool get isEmpty => [headerRight, headerCenter, headerLeft, footerRight, footerCenter, footerLeft].every((x) => x.trim().isEmpty);
}

Future<Uint8List> addHeaderFooter(Uint8List pdf, HeaderFooterSpec s, PdfFonts fonts) {
  if (s.isEmpty) throw const FormatException('اكتب نص الرأس أو التذييل');
  return overlayPages(pdf, (i, count, w, h) {
    if (s.skipFirst && i == 0) return null;
    String f(String t) => fillPlaceholders(t.trim(), n: i + 1, total: count, name: s.fileName, date: s.date);
    pw.Widget row(String r, String c, String l) => pw.Row(children: [
          pw.Expanded(child: pw.Align(alignment: pw.Alignment.centerLeft, child: l.trim().isEmpty ? pw.SizedBox() : _text(f(l), fonts, s.fontSize, s.color))),
          pw.Expanded(child: pw.Align(alignment: pw.Alignment.center, child: c.trim().isEmpty ? pw.SizedBox() : _text(f(c), fonts, s.fontSize, s.color))),
          pw.Expanded(child: pw.Align(alignment: pw.Alignment.centerRight, child: r.trim().isEmpty ? pw.SizedBox() : _text(f(r), fonts, s.fontSize, s.color))),
        ]);
    final hasHeader = [s.headerRight, s.headerCenter, s.headerLeft].any((x) => x.trim().isNotEmpty);
    final hasFooter = [s.footerRight, s.footerCenter, s.footerLeft].any((x) => x.trim().isNotEmpty);
    final rule = pw.Container(height: 0.6, color: PdfColor.fromInt(s.color));
    return pw.Padding(
      padding: pw.EdgeInsets.symmetric(horizontal: s.margin * 1.3, vertical: s.margin),
      child: pw.Column(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
        if (hasHeader)
          pw.Column(children: [row(s.headerRight, s.headerCenter, s.headerLeft), if (s.line) ...[pw.SizedBox(height: 3), rule]])
        else
          pw.SizedBox(),
        if (hasFooter)
          pw.Column(children: [if (s.line) ...[rule, pw.SizedBox(height: 3)], row(s.footerRight, s.footerCenter, s.footerLeft)])
        else
          pw.SizedBox(),
      ]),
    );
  }, theme: fonts.theme);
}

// ---------------- توقيع وختم ----------------

class StampSpec {
  const StampSpec({required this.image, this.anchor = Anchor.bottomLeft, this.widthPct = 22, this.margin = 36, this.opacity = 1, this.pages = const PageSelection.last()});
  final Uint8List image;
  final Anchor anchor;

  /// عرض التوقيع أو الختم كنسبة من عرض الصفحة.
  final double widthPct;
  final double margin, opacity;
  final PageSelection pages;
}

Future<Uint8List> addStamp(Uint8List pdf, StampSpec s, PdfFonts fonts) {
  final mem = pw.MemoryImage(s.image);
  return overlayPages(pdf, (i, count, w, h) {
    if (!s.pages.includes(i, count)) return null;
    return pw.Padding(
      padding: pw.EdgeInsets.all(s.margin),
      child: pw.Align(
        alignment: s.anchor.alignment,
        child: pw.Opacity(
          opacity: s.opacity.clamp(0.05, 1.0),
          child: pw.SizedBox(width: w * s.widthPct / 100, child: pw.Image(mem, fit: pw.BoxFit.contain)),
        ),
      ),
    );
  }, theme: fonts.theme);
}
