import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart' show PdfPageFormat;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

import 'pdf_crypt.dart' show PdfCryptError, isPdfEncrypted;
import 'pdf_edit.dart' show EmbeddedImage;

/// أدوات صفحات PDF على الجهاز: إزالة كلمة المرور، صور الصفحات، استخراج الصور، البحث، تحسين الممسوح.

/// يزيل الحماية: يفتح الملف بكلمة المرور وينسخ صفحاته إلى ملف جديد غير محمي.
Future<Uint8List> decryptPdf(Uint8List data, String password) async {
  if (!isPdfEncrypted(data)) throw const PdfCryptError('الملف غير محمي بكلمة مرور');
  var asked = 0;
  final src = await PdfDocument.openData(
    data,
    sourceName: 'nexa-locked',
    firstAttemptByEmptyPassword: false,
    passwordProvider: () => asked++ == 0 ? password : null,
  ).catchError((Object _) => throw const PdfCryptError('كلمة المرور غير صحيحة'));
  try {
    final out = await PdfDocument.createNew(sourceName: 'nexa-unlocked');
    try {
      out.pages = src.pages;
      return await out.encodePdf();
    } finally {
      await out.dispose();
    }
  } finally {
    await src.dispose();
  }
}

/// صور الصفحات (للتحويل إلى JPG أو PNG ولتحسين الممسوح).
Future<List<img.Image>> renderPdfPages(Uint8List data, {List<int>? pages, double dpi = 150}) async {
  final d = await PdfDocument.openData(data, sourceName: 'nexa-render');
  try {
    final out = <img.Image>[];
    for (final i in pages ?? List.generate(d.pages.length, (i) => i)) {
      final page = d.pages[i];
      final s = dpi / 72.0;
      final w = (page.width * s).round(), h = (page.height * s).round();
      final r = await page.render(fullWidth: w.toDouble(), fullHeight: h.toDouble(), width: w, height: h, backgroundColor: 0xFFFFFFFF);
      if (r == null) throw StateError('تعذّر عرض الصفحة ${i + 1}');
      try {
        out.add(img.Image.fromBytes(
          width: r.width,
          height: r.height,
          bytes: Uint8List.fromList(r.pixels).buffer,
          order: img.ChannelOrder.bgra,
          numChannels: 4,
        ).convert(numChannels: 3));
      } finally {
        r.dispose();
      }
    }
    return out;
  } finally {
    await d.dispose();
  }
}

/// أبعاد الصفحات بالنقاط (كما تُعرض).
Future<List<(double, double)>> pdfPageSizes(Uint8List data) async {
  final d = await PdfDocument.openData(data, sourceName: 'nexa-sizes');
  try {
    return [for (final p in d.pages) (p.width, p.height)];
  } finally {
    await d.dispose();
  }
}

/// صورة خام من PDFium ← صورة عادية.
img.Image rawToImage(EmbeddedImage r) {
  final out = img.Image(width: r.width, height: r.height, numChannels: r.format == 4 ? 4 : 3);
  final px = r.pixels;
  for (var y = 0; y < r.height; y++) {
    final row = y * r.stride;
    for (var x = 0; x < r.width; x++) {
      switch (r.format) {
        case 1:
          final v = px[row + x];
          out.setPixelRgb(x, y, v, v, v);
        case 2:
          final o = row + x * 3;
          out.setPixelRgb(x, y, px[o + 2], px[o + 1], px[o]);
        case 3:
          final o = row + x * 4;
          out.setPixelRgb(x, y, px[o + 2], px[o + 1], px[o]);
        default:
          final o = row + x * 4;
          out.setPixelRgba(x, y, px[o + 2], px[o + 1], px[o], px[o + 3]);
      }
    }
  }
  return out;
}

/// الصور المكررة (نفس الشعار بكل صفحة) تُحفظ مرة واحدة.
List<EmbeddedImage> uniqueImages(List<EmbeddedImage> all) {
  final seen = <String>{};
  final out = <EmbeddedImage>[];
  for (final r in all) {
    var h = 0;
    final step = math.max(1, r.pixels.length ~/ 4096);
    for (var i = 0; i < r.pixels.length; i += step) {
      h = (h * 31 + r.pixels[i]) & 0x3FFFFFFF;
    }
    if (seen.add('${r.width}x${r.height}:${r.format}:$h')) out.add(r);
  }
  return out;
}

// ---------------- البحث ----------------

/// توحيد الحروف للبحث: بلا تشكيل، والألف والياء والتاء المربوطة بشكل واحد، وأرقام غربية.
String normalizeForSearch(String s) {
  final b = StringBuffer();
  for (final c in s.runes) {
    if ((c >= 0x064B && c <= 0x065F) || c == 0x0670 || c == 0x0640) continue; // تشكيل وتطويل
    if (c >= 0x0660 && c <= 0x0669) {
      b.writeCharCode(0x30 + c - 0x0660);
      continue;
    }
    if (c >= 0x06F0 && c <= 0x06F9) {
      b.writeCharCode(0x30 + c - 0x06F0);
      continue;
    }
    b.writeCharCode(switch (c) {
      0x0622 || 0x0623 || 0x0625 || 0x0671 => 0x0627,
      0x0649 => 0x064A,
      0x0629 => 0x0647,
      0x0624 => 0x0648,
      0x0626 => 0x064A,
      _ => c,
    });
  }
  return b.toString().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
}

class SearchHit {
  const SearchHit(this.page, this.line, this.context);
  final int page, line;
  final String context;
}

/// يبحث في نص الصفحات (من pdfToText). يرجع كل سطر فيه الكلمة مع رقم صفحته.
List<SearchHit> searchPages(List<String> pages, String query) {
  final q = normalizeForSearch(query.trim());
  if (q.isEmpty) return const [];
  final out = <SearchHit>[];
  for (var p = 0; p < pages.length; p++) {
    final lines = pages[p].split('\n');
    for (var l = 0; l < lines.length; l++) {
      if (normalizeForSearch(lines[l]).contains(q)) out.add(SearchHit(p, l, lines[l].replaceAll('\t', '  ').trim()));
    }
  }
  return out;
}

// ---------------- تحسين الصفحات الممسوحة ----------------

enum ScanLook { color, gray, bw }

/// زاوية الميلان (بالدرجات) من توزيع السطور: أعلى تباين بين مجاميع الصفوف عند الزاوية الصحيحة.
double estimateSkew(img.Image page, {double maxDeg = 6, double step = 0.25}) {
  final small = page.width > 900 ? img.copyResize(page, width: 900, interpolation: img.Interpolation.average) : page;
  final g = img.grayscale(img.Image.from(small));
  final w = g.width, h = g.height;
  // عتبة أوتسو
  final hist = List<int>.filled(256, 0);
  for (final p in g) {
    hist[p.r.toInt()]++;
  }
  final total = w * h;
  var sum = 0.0;
  for (var i = 0; i < 256; i++) {
    sum += i * hist[i];
  }
  var sumB = 0.0, wB = 0, best = 0.0, thr = 128;
  for (var i = 0; i < 256; i++) {
    wB += hist[i];
    if (wB == 0) continue;
    final wF = total - wB;
    if (wF == 0) break;
    sumB += i * hist[i];
    final mB = sumB / wB, mF = (sum - sumB) / wF;
    final between = wB * wF * (mB - mF) * (mB - mF);
    if (between > best) {
      best = between;
      thr = i;
    }
  }
  final xs = <int>[], ys = <int>[];
  for (final p in g) {
    if (p.r <= thr) {
      xs.add(p.x);
      ys.add(p.y);
    }
  }
  if (xs.length < 50 || xs.length > total * 0.6) return 0;
  var bestA = 0.0, bestScore = -1.0;
  final diag = (math.sqrt(w * w + h * h)).ceil() * 2 + 2;
  final bins = List<int>.filled(diag, 0);
  for (var a = -maxDeg; a <= maxDeg + 1e-9; a += step) {
    final r = a * math.pi / 180, sn = math.sin(r), cs = math.cos(r);
    bins.fillRange(0, diag, 0);
    for (var i = 0; i < xs.length; i++) {
      final y2 = (ys[i] * cs - xs[i] * sn).round() + diag ~/ 2;
      if (y2 >= 0 && y2 < diag) bins[y2]++;
    }
    var score = 0.0;
    for (final b in bins) {
      score += b * b;
    }
    if (score > bestScore + 1e-6) {
      bestScore = score;
      bestA = a;
    }
  }
  return bestA;
}

/// يدير الصورة بزاوية (بالدرجات) حول مركزها بنفس المقاس، والأطراف بيضاء.
img.Image rotateKeepSize(img.Image src, double deg) {
  if (deg.abs() < 0.01) return src;
  final r = deg * math.pi / 180, sn = math.sin(r), cs = math.cos(r);
  final w = src.width, h = src.height, cx = w / 2, cy = h / 2;
  final out = img.Image(width: w, height: h, numChannels: 3);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      // النقطة المصدر (تدوير عكسي)
      final dx = x - cx, dy = y - cy;
      final sx = dx * cs - dy * sn + cx, sy = dx * sn + dy * cs + cy;
      if (sx < 0 || sy < 0 || sx > w - 1 || sy > h - 1) {
        out.setPixelRgb(x, y, 255, 255, 255);
      } else {
        final p = src.getPixelInterpolate(sx, sy, interpolation: img.Interpolation.linear);
        out.setPixelRgb(x, y, p.r, p.g, p.b);
      }
    }
  }
  return out;
}

/// تمديد التباين: أغمق 1% يصير أسود وأفتح 1% أبيض.
img.Image autoLevels(img.Image src, ScanLook look) {
  final hist = List<int>.filled(256, 0);
  for (final p in src) {
    hist[(0.299 * p.r + 0.587 * p.g + 0.114 * p.b).round().clamp(0, 255)]++;
  }
  final total = src.width * src.height;
  var lo = 0, hi = 255, acc = 0;
  for (var i = 0; i < 256; i++) {
    acc += hist[i];
    if (acc > total * 0.01) {
      lo = i;
      break;
    }
  }
  acc = 0;
  for (var i = 255; i >= 0; i--) {
    acc += hist[i];
    if (acc > total * 0.01) {
      hi = i;
      break;
    }
  }
  if (hi - lo < 20) {
    lo = 0;
    hi = 255;
  }
  final scale = 255 / (hi - lo);
  int f(num v) => ((v - lo) * scale).round().clamp(0, 255);
  final out = img.Image(width: src.width, height: src.height, numChannels: 3);
  for (final p in src) {
    if (look == ScanLook.color) {
      out.setPixelRgb(p.x, p.y, f(p.r), f(p.g), f(p.b));
    } else {
      final v = f(0.299 * p.r + 0.587 * p.g + 0.114 * p.b);
      final o = look == ScanLook.bw ? (v < 150 ? 0 : 255) : v;
      out.setPixelRgb(p.x, p.y, o, o, o);
    }
  }
  return out;
}

/// تحسين صفحة واحدة (تُشغَّل بعامل منفصل): تصحيح الميلان + تباين + أبيض وأسود اختيارياً. ترجع JPG أو PNG وزاوية الميلان.
Future<(Uint8List, double)> enhanceScanPage(img.Image page, {ScanLook look = ScanLook.gray, bool deskew = true}) => Isolate.run(() {
      final a = deskew ? estimateSkew(page) : 0.0;
      // السطر المائل بزاوية a (نازل لليمين) يرجع أفقياً عند أخذ العينات بنفس الزاوية
      var out = rotateKeepSize(page, a);
      out = autoLevels(out, look);
      final bytes = look == ScanLook.bw ? img.encodePng(img.grayscale(out)) : img.encodeJpg(out, quality: 85);
      return (bytes, a);
    });

/// يبني PDF من صور الصفحات بنفس أبعاد الصفحات الأصلية.
Future<Uint8List> pagesFromImages(List<Uint8List> images, List<(double, double)> sizes) async {
  final d = pw.Document();
  for (var i = 0; i < images.length; i++) {
    final (w, h) = sizes[i];
    final m = pw.MemoryImage(images[i]);
    d.addPage(pw.Page(
      pageFormat: PdfPageFormat(w, h, marginAll: 0),
      margin: pw.EdgeInsets.zero,
      build: (_) => pw.SizedBox(width: w, height: h, child: pw.Image(m, fit: pw.BoxFit.fill)),
    ));
  }
  return d.save();
}
