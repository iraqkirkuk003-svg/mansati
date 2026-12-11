import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart' show PdfColor, PdfPageFormat;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

import 'doc_translate.dart';

/// ترجمة PDF مع الحفاظ على شكله: كل صفحة تنرسم صورة (الرسومات والصور والجداول تبقى)،
/// وكل سطر نص ينمسح من مكانه (بلون خلفيته) وتنكتب ترجمته بنفس المكان والحجم واللون.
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
  double scale = 2.0,
}) async {
  await pdfrxFlutterInitialize();
  final doc = await PdfDocument.openFile(path);
  try {
    // 1) النصوص ومواقعها لكل صفحة
    final pageLines = <List<PdfLine>>[];
    for (final page in doc.pages) {
      final t = await page.loadStructuredText(ensureLoaded: true);
      pageLines.add(linesFromText(t.fullText, [for (final r in t.charRects) (r.left, r.top, r.right, r.bottom)]));
    }
    // 2) الترجمة كلها سوة (المكرر يترجم مرة)
    final all = [for (final ls in pageLines) for (final l in ls) l.text];
    final translated = await tr(all);
    // 3) نبني الصفحات
    final out = pw.Document();
    final scanned = <int>[];
    var k = 0;
    for (var p = 0; p < doc.pages.length; p++) {
      final page = doc.pages[p];
      final lines = pageLines[p];
      final w = (page.width * scale).round(), h = (page.height * scale).round();
      final raster = await page.render(
          fullWidth: w.toDouble(), fullHeight: h.toDouble(), width: w, height: h, backgroundColor: 0xFFFFFFFF);
      if (raster == null) continue;
      final im = img.Image.fromBytes(
        width: raster.width,
        height: raster.height,
        bytes: Uint8List.fromList(raster.pixels).buffer,
        order: img.ChannelOrder.bgra,
        numChannels: 4,
      );
      raster.dispose();
      if (lines.isEmpty) scanned.add(p);
      final boxes = <(PdfLine, String, PdfColor)>[];
      for (final l in lines) {
        final tx = translated[k++];
        if (!needsTranslation(l.text)) continue;
        final x0 = (l.left * scale).floor() - 1, x1 = (l.right * scale).ceil() + 1;
        final y0 = ((page.height - l.top) * scale).floor() - 1, y1 = ((page.height - l.bottom) * scale).ceil() + 1;
        final bg = _borderColor(im, x0, y0, x1, y1);
        final fg = _inkColor(im, x0, y0, x1, y1, bg);
        img.fillRect(im, x1: x0, y1: y0, x2: x1, y2: y1, color: img.ColorRgb8(bg.$1, bg.$2, bg.$3));
        boxes.add((l, tx, PdfColor.fromInt(0xFF000000 | (fg.$1 << 16) | (fg.$2 << 8) | fg.$3)));
      }
      final jpg = img.encodeJpg(img.Image.from(im).convert(numChannels: 3), quality: 88);
      final pageH = page.height;
      out.addPage(pw.Page(
        pageFormat: PdfPageFormat(page.width, page.height, marginAll: 0),
        build: (ctx) => pw.Stack(fit: pw.StackFit.expand, children: [
          pw.Positioned.fill(child: pw.Image(pw.MemoryImage(jpg), fit: pw.BoxFit.fill)),
          for (final (l, tx, color) in boxes)
            pw.Positioned(
              left: l.left,
              top: pageH - l.top,
              child: pw.SizedBox(
                width: l.width + 2,
                height: l.height + 1,
                child: pw.FittedBox(
                  fit: pw.BoxFit.scaleDown,
                  alignment: toArabic ? pw.Alignment.centerRight : pw.Alignment.centerLeft,
                  child: pw.Text(
                    tx,
                    textDirection: toArabic ? pw.TextDirection.rtl : pw.TextDirection.ltr,
                    style: pw.TextStyle(
                      // العربي بخط نوتو نسخ (أشكال الحروف كاملة) والإنگليزي بتجوال
                      font: toArabic && arabicFont != null ? arabicFont : font,
                      fontFallback: [font],
                      fontSize: l.height * 0.82,
                      color: color,
                      wordSpacing: toArabic ? arabicWordSpacing : 1,
                    ),
                  ),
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
/// (الأرقام والإنگليزي جوه السطر تبقى بترتيبها).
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

(int, int, int) _inkColor(img.Image im, int x0, int y0, int x1, int y1, (int, int, int) bg) {
  var best = (0, 0, 0);
  var bestD = -1;
  for (var y = y0 < 0 ? 0 : y0; y <= y1 && y < im.height; y++) {
    for (var x = x0 < 0 ? 0 : x0; x <= x1 && x < im.width; x++) {
      final p = im.getPixel(x, y);
      final d = (p.r.toInt() - bg.$1).abs() + (p.g.toInt() - bg.$2).abs() + (p.b.toInt() - bg.$3).abs();
      if (d > bestD) {
        bestD = d;
        best = (p.r.toInt(), p.g.toInt(), p.b.toInt());
      }
    }
  }
  return bestD < 60 ? (0, 0, 0) : best;
}
