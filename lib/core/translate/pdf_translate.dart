import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart' show PdfColor, PdfPageFormat;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

import '../pdf/pdf_geometry.dart';
import '../pdf/pdf_layout.dart';
import 'doc_translate.dart';

/// ترجمة PDF مع الحفاظ على شكله: كل صفحة تنرسم صورة (الرسومات والصور والجداول تبقى)،
/// والأسطر تتجمع فقرات كاملة تتترجم سوة (المعنى ما ينقطع)، وكل فقرة تنكتب بمكانها
/// بحجم خطها الحقيقي ولونها، والعناوين عريضة.
///
/// الصفحات المصورة (سكانر، ما بيها نص) ترجع بـ [scannedPages] حتى تتترجم بالذكاء بطريقة ثانية.
class PdfTranslateResult {
  PdfTranslateResult(this.pdf, this.scannedPages);
  final Uint8List pdf;
  final List<int> scannedPages;
}

/// سطر نص بمكانه بالصفحة (بنقاط PDF، الأصل أسفل اليسار).
class PdfLine {
  PdfLine(this.text, this.left, this.top, this.right, this.bottom);
  final String text;
  final double left, top, right, bottom;
  double get height => top - bottom;
  double get width => right - left;
}

Future<PdfTranslateResult> translatePdf(
  String path,
  LineTranslator tr, {
  required bool toArabic,
  required pw.Font font,
  pw.Font? arabicFont,
  pw.Font? arabicBold,
  double scale = 2.0,
}) async {
  await pdfrxFlutterInitialize();
  final doc = await PdfDocument.openFile(path);
  try {
    // 1) شكل كل صفحة: فقرات كاملة (مو سطر سطر) + أماكن الصور
    final rasters = <img.Image?>[];
    final layouts = <PageLayout>[];
    for (var p = 0; p < doc.pages.length; p++) {
      final raster = await renderPage(doc.pages[p], scale);
      rasters.add(raster);
      layouts.add(await analyzePage(doc, p, raster: raster));
    }
    // 2) ترجمة كل فقرة كاملة (المعنى يبقى متصل)
    final all = [for (final l in layouts) for (final p in l.paras) p.text];
    final translated = await tr(all);
    // 3) نبني الصفحات: صورة الصفحة بدون النص الأصلي، والترجمة فوكها بمكان كل فقرة
    final out = pw.Document();
    final scanned = <int>[];
    var k = 0;
    for (var p = 0; p < doc.pages.length; p++) {
      final im = rasters[p];
      final lay = layouts[p];
      if (im == null) {
        k += lay.paras.length;
        continue;
      }
      if (lay.paras.isEmpty) scanned.add(p);
      final s = im.width / lay.width;
      // حافة النص بالصفحة (حتى الترجمة العربية تصطف على اليمين والإنجليزية على اليسار)
      final body = [for (final q in lay.paras) if (!q.inImage) q.rect];
      final contentLeft = body.isEmpty ? 0.0 : body.map((r) => r.left).reduce(math.min);
      final contentRight = body.isEmpty ? lay.width : body.map((r) => r.right).reduce(math.max);
      final items = <(LayoutPara, String, DRect, double)>[];
      for (final q in lay.paras) {
        final tx = translated[k++];
        if (!needsTranslation(q.text)) continue;
        for (final l in q.lines) {
          final x0 = ((l.rect.left - 1) * s).floor(), x1 = ((l.rect.right + 1) * s).ceil();
          final y0 = ((l.rect.top - 1) * s).floor(), y1 = ((l.rect.bottom + 1) * s).ceil();
          final bg = _borderColor(im, x0, y0, x1, y1);
          img.fillRect(im, x1: x0, y1: y0, x2: x1, y2: y1, color: img.ColorRgb8(bg.$1, bg.$2, bg.$3));
        }
        var box = q.rect;
        if (q.inImage || q.align == LayoutAlign.center) {
          // عنوان بالنص أو كتابة على رسمة: يتوسع للجهتين
          final grow = q.inImage ? box.width * 0.3 : (lay.width - 2 * contentLeft - box.width).clamp(0.0, double.infinity) / 2;
          box = DRect(math.max(2, box.left - grow), box.top, math.min(lay.width - 2, box.right + grow), box.bottom);
        } else {
          // العربي يصطف على حافة النص اليمين (والإنجليزي اليسار)، بس ما يعبر فقرة أو صورة جنبه بنفس السطر
          // (كلمات بأعمدة مثل «Dichloromethane   Hexanes   Ethyl Acetate» كل وحدة تبقى بعمودها وما تتراكب)
          final beside = [
            for (final x in lay.paras)
              if (x != q && !x.inImage && x.rect.top < box.bottom - 1 && x.rect.bottom > box.top + 1) x.rect,
            for (final r in lay.images)
              if (r.top < box.bottom - 1 && r.bottom > box.top + 1) r,
          ];
          if (toArabic) {
            var right = math.max(box.right, contentRight);
            for (final o in beside) {
              if (o.left >= box.right - 1 && o.left - 4 < right) right = math.max(box.right, o.left - 4);
            }
            box = DRect(box.left, box.top, right, box.bottom);
          } else {
            var left = math.min(box.left, contentLeft);
            for (final o in beside) {
              if (o.right <= box.left + 1 && o.right + 4 > left) left = math.min(box.left, o.right + 4);
            }
            box = DRect(left, box.top, box.right, box.bottom);
          }
        }
        // المساحة المتاحة للأسفل لحد الشي الي تحته
        var room = lay.height - 4 - box.bottom;
        for (final o in [for (final x in lay.paras) if (x != q) x.rect, ...lay.images]) {
          if (o.top >= box.bottom - 1 && o.left < box.right && o.right > box.left) room = math.min(room, o.top - box.bottom - 2);
        }
        final extra = room.clamp(0.0, box.height * 0.8 + q.size * 2);
        items.add((q, tx, box, box.height + extra));
      }
      final jpg = img.encodeJpg(im, quality: 88);
      out.addPage(pw.Page(
        pageFormat: PdfPageFormat(lay.width, lay.height, marginAll: 0),
        build: (ctx) => pw.Stack(fit: pw.StackFit.expand, children: [
          pw.Positioned.fill(child: pw.Image(pw.MemoryImage(jpg), fit: pw.BoxFit.fill)),
          for (final (q, tx, box, h) in items)
            pw.Positioned(
              left: box.left,
              top: box.top - 1,
              child: pw.SizedBox(
                width: box.width + 2,
                height: h + 2,
                child: pw.FittedBox(
                  fit: pw.BoxFit.scaleDown,
                  alignment: q.align == LayoutAlign.center || q.inImage
                      ? pw.Alignment.topCenter
                      : (toArabic ? pw.Alignment.topRight : pw.Alignment.topLeft),
                  child: pw.SizedBox(width: box.width + 2, child: _paraText(q, tx, toArabic, font, arabicFont, arabicBold)),
                ),
              ),
            ),
        ]),
      ));
    }
    return PdfTranslateResult(await out.save(), scanned);
  } finally {
    await doc.dispose();
  }
}

/// نص الفقرة المترجمة بحجمها ولونها، والعنوان/العريض بخط عريض. «ملاحظة:» العريضة بالأصل تبقى عريضة.
pw.Widget _paraText(LayoutPara q, String tx, bool toArabic, pw.Font font, pw.Font? arabicFont, pw.Font? arabicBold) {
  final regular = toArabic && arabicFont != null ? arabicFont : font;
  final bold = toArabic && arabicBold != null ? arabicBold : regular;
  final color = PdfColor.fromInt(0xFF000000 | (q.color & 0xFFFFFF));
  pw.TextStyle st(bool b) => pw.TextStyle(
        font: b ? bold : regular,
        fontFallback: [font],
        fontSize: q.size,
        color: color,
        wordSpacing: toArabic ? arabicWordSpacing : 1,
        lineSpacing: q.size * 0.15,
      );
  final align = q.align == LayoutAlign.center || q.inImage
      ? pw.TextAlign.center
      : (toArabic ? pw.TextAlign.right : pw.TextAlign.left);
  final dir = toArabic ? pw.TextDirection.rtl : pw.TextDirection.ltr;
  // مكتبة PDF تحدد اتجاه السطر من أول حرف قوي: سطر عربي يبدي بـ«•» أو برمز إنجليزي (GC) ينقلب ترتيب كلماته.
  // علامة RLM (غير مرئية) بأوله تثبّت الاتجاه يمين ← يسار (مجرّبة بالصورة: bidi_probe.pdf)
  if (toArabic) tx = rtlMark(tx);
  final colon = tx.indexOf(RegExp(r'[:：]'));
  if (!q.bold && q.boldPrefix > 0 && colon > 0 && colon < 40) {
    return pw.RichText(
      textAlign: align,
      textDirection: dir,
      text: pw.TextSpan(children: [
        pw.TextSpan(text: tx.substring(0, colon + 1), style: st(true)),
        pw.TextSpan(text: tx.substring(colon + 1), style: st(false)),
      ]),
    );
  }
  return pw.Text(tx, textAlign: align, textDirection: dir, style: st(q.bold || q.heading));
}

/// علامة الاتجاه من اليمين بأول كل سطر (بعد كل سطر جديد) إذا النص بيه عربي.
String rtlMark(String s) {
  if (!RegExp('[\u0600-\u06FF]').hasMatch(s)) return s;
  return s.split('\n').map((l) => l.startsWith('\u200F') ? l : '\u200F$l').join('\n');
}

/// مكتبة PDF ترسم ذيل الحرف الأخير (ر، و، د...) فوك المسافة فتبين الكلمات ملزوگة؛ نوسع المسافة شوية.
const arabicWordSpacing = 1.7;

/// يجمع الحروف لأسطر: سطر جديد عند \n، أو فراغ أفقي كبير (عمود ثاني أو خلية جدول ثانية).
List<PdfLine> linesFromText(String full, List<(double, double, double, double)> rects) {
  final out = <PdfLine>[];
  final buf = StringBuffer();
  final idx = <int>[];
  void flush() {
    final pts = [
      for (final i in idx)
        if (i < rects.length && rects[i].$3 > rects[i].$1 && rects[i].$2 > rects[i].$4) rects[i],
    ];
    var text = buf.toString();
    buf.clear();
    if (pts.isEmpty || text.trim().isEmpty) {
      idx.clear();
      return;
    }
    // نص عربي مستخرج بالترتيب المرئي (من اليسار): نرجعه للترتيب المنطقي
    final arIdx = [
      for (final i in idx)
        if (i < rects.length && _isArabic(full.codeUnitAt(i))) i,
    ];
    text = fromPresentationForms(text);
    if (arIdx.length >= 2 && rects[arIdx.first].$1 < rects[arIdx.last].$1 - 1) {
      text = visualToLogical(text);
    }
    idx.clear();
    var l = pts.first.$1, t = pts.first.$2, r = pts.first.$3, b = pts.first.$4;
    for (final p in pts) {
      if (p.$1 < l) l = p.$1;
      if (p.$2 > t) t = p.$2;
      if (p.$3 > r) r = p.$3;
      if (p.$4 < b) b = p.$4;
    }
    out.add(PdfLine(text.trim(), l, t, r, b));
  }

  for (var i = 0; i < full.length; i++) {
    final c = full.codeUnitAt(i);
    if (c == 0x0A || c == 0x0D) {
      flush();
      continue;
    }
    if (idx.isNotEmpty && i < rects.length) {
      // فراغ أفقي كبير أو قفزة عمودية = سطر جديد
      final prev = idx.lastWhere((j) => j < rects.length && rects[j].$3 > rects[j].$1, orElse: () => -1);
      final cur = rects[i];
      if (prev >= 0 && cur.$3 > cur.$1) {
        final pr = rects[prev];
        final hgt = (pr.$2 - pr.$4).abs().clamp(1.0, 100.0);
        final gap = cur.$1 > pr.$3 ? cur.$1 - pr.$3 : (pr.$1 > cur.$3 ? pr.$1 - cur.$3 : 0.0);
        final dy = ((cur.$2 + cur.$4) / 2 - (pr.$2 + pr.$4) / 2).abs();
        if (gap > hgt * 2.2 || dy > hgt * 0.8) flush();
      }
    }
    buf.writeCharCode(c);
    idx.add(i);
  }
  flush();
  return out;
}

/// نص عربي مقروء بالترتيب المرئي: نقلب ترتيب المقاطع ونقلب حروف المقاطع العربية بس
/// (الأرقام والإنجليزي جوه السطر تبقى بترتيبها).
String visualToLogical(String s) {
  final runs = <(bool, List<int>)>[];
  for (final c in s.runes) {
    final ar = _isArabic(c) || c == 0x20;
    if (runs.isNotEmpty && runs.last.$1 == ar) {
      runs.last.$2.add(c);
    } else {
      runs.add((ar, [c]));
    }
  }
  final b = StringBuffer();
  for (final (ar, cs) in runs.reversed) {
    b.write(String.fromCharCodes(ar ? cs.reversed : cs));
  }
  return b.toString();
}

bool _isArabic(int c) => (c >= 0x0600 && c <= 0x06FF) || (c >= 0xFB50 && c <= 0xFDFF) || (c >= 0xFE70 && c <= 0xFEFF);

/// أشكال الحروف العربية المتصلة (FE70–FEFC) ترجع للحروف الأصلية.
String fromPresentationForms(String s) {
  final b = StringBuffer();
  for (final c in s.runes) {
    final m = _forms[c];
    if (m != null) {
      b.write(m);
    } else {
      b.writeCharCode(c);
    }
  }
  return b.toString();
}

final Map<int, String> _forms = () {
  // كل حرف وعدد أشكاله، بالترتيب من FE80
  const seq = [
    ('ء', 1), ('آ', 2), ('أ', 2), ('ؤ', 2), ('إ', 2), ('ئ', 4), ('ا', 2), ('ب', 4), ('ة', 2), ('ت', 4),
    ('ث', 4), ('ج', 4), ('ح', 4), ('خ', 4), ('د', 2), ('ذ', 2), ('ر', 2), ('ز', 2), ('س', 4), ('ش', 4),
    ('ص', 4), ('ض', 4), ('ط', 4), ('ظ', 4), ('ع', 4), ('غ', 4), ('ف', 4), ('ق', 4), ('ك', 4), ('ل', 4),
    ('م', 4), ('ن', 4), ('ه', 4), ('و', 2), ('ى', 2), ('ي', 4), ('لآ', 2), ('لأ', 2), ('لإ', 2), ('لا', 2),
  ];
  final m = <int, String>{};
  var cp = 0xFE80;
  for (final (ch, n) in seq) {
    for (var i = 0; i < n; i++) {
      m[cp++] = ch;
    }
  }
  return m;
}();

(int, int, int) _borderColor(img.Image im, int x0, int y0, int x1, int y1) {
  final rs = <int>[], gs = <int>[], bs = <int>[];
  void take(int x, int y) {
    if (x < 0 || y < 0 || x >= im.width || y >= im.height) return;
    final p = im.getPixel(x, y);
    rs.add(p.r.toInt());
    gs.add(p.g.toInt());
    bs.add(p.b.toInt());
  }

  for (var x = x0 - 2; x <= x1 + 2; x += 2) {
    take(x, y0 - 2);
    take(x, y1 + 2);
  }
  for (var y = y0; y <= y1; y += 2) {
    take(x0 - 2, y);
    take(x1 + 2, y);
  }
  if (rs.isEmpty) return (255, 255, 255);
  int med(List<int> v) => (v..sort())[v.length ~/ 2];
  return (med(rs), med(gs), med(bs));
}
