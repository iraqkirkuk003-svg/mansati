import 'dart:typed_data';

import 'package:bidi/bidi.dart' as bidi;
import 'package:flutter/widgets.dart' show Matrix4;
import 'package:pdf/pdf.dart';

import '../ooxml/package.dart' show startsRtl;

/// خطوط الرسم على PDF (عادي وعريض، واحتياطي للحروف الناقصة). بايتات حتى تعبر إلى خيط منفصل.
typedef PdfFontBytes = ({ByteData regular, ByteData bold, ByteData fallback, ByteData fallbackBold});

/// كتابة دقيقة المكان على صفحة PDF: ترتيب عربي/إنجليزي صحيح لكل سطر، قياس، التفاف، عريض ومائل وتسطير.
/// تستعملها رسوم إكسل ووورد التي تحتاج مكاناً محسوباً لكل كلمة.
class PdfTextKit {
  PdfTextKit(this.doc, PdfFontBytes f)
      : _r = PdfTtfFont(doc, f.regular),
        _b = PdfTtfFont(doc, f.bold),
        _fr = PdfTtfFont(doc, f.fallback),
        _fb = PdfTtfFont(doc, f.fallbackBold);
  final PdfDocument doc;
  final PdfTtfFont _r, _b, _fr, _fb;

  /// خطوط المستندات نسخية؛ وخط الجداول للبقية.
  static bool isNaskh(String? font) => RegExp('times|traditional|simplified|naskh|amiri|sakkal|andalus|cambria|georgia|garamond|arabic typesetting|aldhabi|urdu', caseSensitive: false).hasMatch(font ?? '');

  /// نسبة عرض اللاتيني إلى خط الملف الأصلي (قيست على خطوط بنفس مقاساته)، حتى تنتهي الأسطر حيث تنتهي في وورد.
  static double latinScale(String? font) {
    final f = (font ?? '').toLowerCase();
    if (isNaskh(f)) return f.contains('cambria') ? 0.91 : 0.86;
    if (f.contains('calibri') || f.isEmpty) return 0.91;
    if (f.contains('arial') || f.contains('helvetica')) return 0.98;
    return 1;
  }

  /// ارتفاع الحرف فوق خط السطر وتحته (نسبة من حجم الخط) كما يُرسم فعلاً.
  static const ascent = 0.92, descent = 0.30;

  static final _ar = RegExp('[\u0590-\u08FF\uFB1D-\uFDFF\uFE70-\uFEFF]');

  /// الاتجاه من أول حرف قوي.
  static bool isRtl(String s) => startsRtl(s);

  /// السطر بترتيب العرض (الحروف مشكّلة) كما يُرسم من اليسار لليمين.
  String visual(String line, {required bool rtl}) {
    if (line.isEmpty) return line;
    if (!_ar.hasMatch(line)) {
      if (!rtl) return line;
      // إنجليزي وأرقام في سطر اتجاهه يمين: علامات الترقيم على الطرفين فقط تتأثر
      if (!RegExp(r'^[^A-Za-z0-9]|[^A-Za-z0-9]$').hasMatch(line)) return line;
    }
    final ps = bidi.BidiString.fromLogical('${rtl ? '\u200F' : '\u200E'}$line').paragraphs;
    return [for (final p in ps) String.fromCharCodes(p.bidiText)].join().replaceAll(RegExp('[\u200E\u200F\u202A-\u202E\u2066-\u2069\n\r]'), '');
  }

  List<(PdfTtfFont, String)> _runs(String v, bool bold, [bool naskh = false]) {
    final (main, alt) = naskh ? (bold ? _fb : _fr, bold ? _b : _r) : (bold ? _b : _r, bold ? _fb : _fr);
    final out = <(PdfTtfFont, String)>[];
    final sb = StringBuffer();
    var cur = main;
    for (final u in v.runes) {
      final f = u == 0x20 || u == 0xA0 || main.isRuneSupported(u) ? main : (alt.isRuneSupported(u) ? alt : null);
      if (!identical(f ?? main, cur) && sb.isNotEmpty) {
        out.add((cur, '$sb'));
        sb.clear();
      }
      cur = f ?? main;
      // حرف لا يوجد في الخطين (رموز تعبيرية): نقطة بدلاً من مربع فارغ
      sb.writeCharCode(f == null ? 0xB7 : (u == 0xA0 ? 0x20 : u));
    }
    if (sb.isNotEmpty) out.add((cur, '$sb'));
    return out;
  }

  /// عرض نص مرتّب ([visual]) بالنقاط.
  double width(String v, double size, {bool bold = false, bool naskh = false, double scale = 1}) {
    var w = 0.0;
    for (final (f, s) in _runs(v, bold, naskh)) {
      w += f.stringMetrics(s).advanceWidth * size;
    }
    return w * (_ar.hasMatch(v) ? 1 : scale);
  }

  /// أسطر النص المنطقية بعد الالتفاف عند [maxWidth] (الكلمة الأطول من السطر تُقسم).
  List<String> wrap(String text, double maxWidth, double size, {bool bold = false}) {
    final out = <String>[];
    final space = width(' ', size, bold: bold);
    double w(String s) => width(visual(s, rtl: isRtl(s)), size, bold: bold);
    for (final para in text.replaceAll('\r\n', '\n').split('\n')) {
      var line = '', used = 0.0;
      for (var word in para.split(' ')) {
        var ww = w(word);
        if (line.isNotEmpty && used + space + ww > maxWidth + 0.01) {
          out.add(line);
          line = '';
          used = 0;
        }
        while (ww > maxWidth && word.length > 1) {
          var k = (word.length * maxWidth / ww).floor().clamp(1, word.length - 1);
          while (k > 1 && w(word.substring(0, k)) > maxWidth) {
            k--;
          }
          while (k < word.length - 1 && w(word.substring(0, k + 1)) <= maxWidth) {
            k++;
          }
          out.add(word.substring(0, k));
          word = word.substring(k);
          ww = w(word);
        }
        used += (line.isEmpty && used == 0 ? 0 : space) + ww;
        line = line.isEmpty && used == ww ? word : '$line $word';
      }
      out.add(line);
    }
    return out;
  }

  /// يرسم سطراً مرتّباً: [x] يساره و[y] خط السطر (المحور العمودي لأعلى كما في PDF).
  void draw(PdfGraphics g, String v, double x, double y, double size,
      {bool bold = false, bool italic = false, bool underline = false, bool doubleUnderline = false, bool strike = false, PdfColor color = PdfColors.black, bool naskh = false, double scale = 1}) {
    if (v.isEmpty) return;
    final k = _ar.hasMatch(v) ? 1.0 : scale;
    g.setFillColor(color);
    var at = x;
    if (italic) {
      g.saveContext();
      // ميلان 12 درجة حول خط السطر
      g.setTransform(Matrix4(1, 0, 0, 0, 0.21, 1, 0, 0, 0, 0, 1, 0, x, y, 0, 1));
      at = 0;
    }
    for (final (f, s) in _runs(v, bold, naskh)) {
      g.drawString(f, size, s, at, italic ? 0 : y, scale: k);
      at += f.stringMetrics(s).advanceWidth * size * k;
    }
    if (italic) g.restoreContext();
    final w = italic ? at : at - x;
    if (underline || doubleUnderline || strike) {
      g
        ..setStrokeColor(color)
        ..setLineWidth(size * 0.06);
      void line(double dy) => g
        ..drawLine(x, y + dy, x + w, y + dy)
        ..strokePath();
      if (underline || doubleUnderline) line(-size * 0.14);
      if (doubleUnderline) line(-size * 0.26);
      if (strike) line(size * 0.28);
    }
  }
}

PdfColor pdfHex(String hex) => PdfColor.fromInt(0xFF000000 | int.parse(hex, radix: 16));
