import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/widgets.dart' show Matrix4;
import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart';

import '../draw/chart_draw.dart';
import '../draw/pdf_text.dart';
import '../excel/sheet_pdf.dart' show PdfPad;
import '../output_style.dart';
import '../word/word_pdf.dart';
import 'pptx_pkg.dart';
import 'slide_draw.dart';
import 'slide_model.dart';

/// بوربوينت ← PDF: كل شريحة صفحة بشكلها. [perPage] شرائح في الصفحة (1، 2، 3، 4، 6، 9)، و[notes] الملاحظات تحت الشريحة.
typedef SlidesPdfArgs = ({Uint8List bytes, PdfFontBytes fonts, bool arabicDigits, List<int>? only, int perPage, bool notes, bool hidden});

Future<Uint8List> slidesToPdf(SlidesPdfArgs a) async {
  OutputStyle.arabicDigits = a.arabicDigits;
  final pkg = PptxPkg(a.bytes), rd = SlideReader(pkg);
  final (w, h) = pkg.size;
  final n = pkg.slides.length;
  final list = [for (final i in a.only ?? [for (var i = 0; i < n; i++) i]) if (i >= 0 && i < n && (a.hidden || a.only != null || !pkg.hidden(i))) i];
  if (list.isEmpty) throw const FormatException('لا توجد شرائح للطباعة');
  final doc = PdfDocument(), kit = PdfTextKit(doc, a.fonts);
  final sink = PdfSlideSink(doc, kit);
  if (a.perPage <= 1 && !a.notes) {
    for (final i in list) {
      final page = PdfPage(doc, pageFormat: PdfPageFormat(w, h));
      sink.start(page, h);
      drawSlide(sink, rd.read(i), w, h);
    }
    return doc.save();
  }
  // نشرات: صفحة A4 فيها عدة شرائح
  const pw = 595.28, ph = 841.89, m = 36.0;
  final (cols, rows) = a.notes ? (1, 1) : switch (a.perPage) { 2 => (1, 2), 3 => (1, 3), 4 => (2, 2), 6 => (2, 3), _ => (3, 3) };
  final per = cols * rows, cw = (pw - 2 * m - (cols - 1) * 16) / cols, ch = (ph - 2 * m - (rows - 1) * 16) / rows;
  for (var p = 0; p < list.length; p += per) {
    final page = PdfPage(doc, pageFormat: const PdfPageFormat(pw, ph));
    sink.start(page, ph);
    for (var k = 0; k < per && p + k < list.length; k++) {
      final i = list[p + k], c = cols - 1 - k % cols, r = k ~/ cols;
      final room = a.notes ? ch * 0.45 : ch, z = math.min(cw / w, room / h), x = m + c * (cw + 16) + (cw - w * z) / 2, y = m + r * (ch + 16) + (a.notes ? 0 : (ch - h * z) / 2);
      sink
        ..save()
        ..translate(x, y)
        ..scale(z);
      drawSlide(sink, rd.read(i), w, h);
      sink.restore();
      sink.pad.line([(x, y), (x + w * z, y), (x + w * z, y + h * z), (x, y + h * z), (x, y)], '7F7F7F', 0.6);
      if (a.notes) {
        final t = pkg.notesText(i);
        if (t.trim().isNotEmpty) {
          final rtl = PdfTextKit.isRtl(t);
          sink
            ..save()
            ..translate(m, y + h * z + 16)
            ..text(PText([for (final l in t.split('\n')) PPara([PRun(l, size: 12)], align: rtl ? 'r' : 'l', rtl: rtl, after: 4)]), pw - 2 * m, ch - h * z - 16)
            ..restore();
        }
      }
    }
  }
  return doc.save();
}

class PdfSlideSink implements SlideSink {
  PdfSlideSink(this.doc, this.kit) : _lines = RichLines(doc, kit);
  final PdfDocument doc;
  final PdfTextKit kit;
  final RichLines _lines;
  late PdfPage _page;
  late PdfGraphics _g;
  late double _h;

  void start(PdfPage page, double h) {
    _page = page;
    _g = page.getGraphics();
    _h = h;
  }

  /// يحوّل من نظام «أعلى اليسار، لأسفل» إلى نظام PDF: مصفوفة M في النظام الأول تصير F·M·F.
  void _apply(Matrix4 t) {
    final f = Matrix4(1, 0, 0, 0, 0, -1, 0, 0, 0, 0, 1, 0, 0, _h, 0, 1);
    _g.setTransform(f.multiplied(t).multiplied(f));
  }

  @override
  void save() => _g.saveContext();

  @override
  void restore() => _g.restoreContext();

  @override
  void translate(double x, double y) => _apply(Matrix4.translationValues(x, y, 0));
  @override
  void rotate(double d) => _apply(Matrix4.rotationZ(d * math.pi / 180));
  @override
  void flip(bool h, bool v) => _apply(Matrix4.diagonal3Values(h ? -1 : 1, v ? -1 : 1, 1));
  void scale(double z) => _apply(Matrix4.diagonal3Values(z, z, 1));

  void _trace(List<GeoCmd> p) {
    for (final (c, v) in p) {
      switch (c) {
        case 'M':
          _g.moveTo(v[0], _h - v[1]);
        case 'L':
          _g.lineTo(v[0], _h - v[1]);
        case 'C':
          _g.curveTo(v[0], _h - v[1], v[2], _h - v[3], v[4], _h - v[5]);
        case 'Z':
          _g.closePath();
      }
    }
  }

  @override
  void clip(List<GeoCmd> path) {
    _trace(path);
    _g.clipPath();
  }

  void _alpha(double a) {
    if (a < 0.995) _g.setGraphicState(PdfGraphicState(opacity: a.clamp(0, 1)));
  }

  @override
  void fill(List<GeoCmd> path, PFill f, double w, double h) {
    if (f.color != null) {
      if (f.color!.alpha <= 0) return;
      _g.saveContext();
      _alpha(f.color!.alpha);
      _g.setFillColor(pdfHex(f.color!.hex));
      _trace(path);
      _g
        ..fillPath(evenOdd: true)
        ..restoreContext();
    } else if (f.image != null) {
      save();
      clip(path);
      image(f.image!, 0, 0, w, h, (0, 0, 0, 0));
      restore();
    } else {
      // تدرّج: شرائط رفيعة بين الألوان (يظهر في كل قارئ)
      save();
      clip(path);
      const n = 96;
      final a = f.angle * math.pi / 180, dx = math.cos(a), dy = math.sin(a), len = w * dx.abs() + h * dy.abs();
      for (var i = 0; i < n; i++) {
        final c = gradientAt(f.stops, (i + 0.5) / n);
        if (f.radial) {
          final k = 1 - i / n, r = math.sqrt(w * w + h * h) / 2 * k;
          pad.circle(w / 2, h / 2, r, gradientAt(f.stops, k).hex);
          continue;
        }
        final from = (i / n - 0.5) * len, to = ((i + 1) / n - 0.5) * len + 0.6, cx = w / 2, cy = h / 2, half = w + h;
        pad.area([(cx + dx * from - dy * half, cy + dy * from + dx * half), (cx + dx * to - dy * half, cy + dy * to + dx * half), (cx + dx * to + dy * half, cy + dy * to - dx * half), (cx + dx * from + dy * half, cy + dy * from - dx * half)], c.hex);
      }
      restore();
    }
  }

  @override
  void stroke(List<GeoCmd> path, PLine l) {
    _g.saveContext();
    _alpha(l.color.alpha);
    _g
      ..setStrokeColor(pdfHex(l.color.hex))
      ..setLineWidth(l.width)
      ..setLineDashPattern(dashOf(l.dash, l.width));
    _trace(path);
    _g
      ..strokePath()
      ..setLineDashPattern()
      ..restoreContext();
  }

  final _images = <Object, PdfImage?>{};

  @override
  void image(List<int> bytes, double x, double y, double w, double h, (double, double, double, double) crop) {
    final im = _images.putIfAbsent(bytes, () {
      final b = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
      try {
        return PdfImage.file(doc, bytes: b);
      } catch (_) {
        final d = img.decodeImage(b);
        return d == null ? null : PdfImage.file(doc, bytes: img.encodePng(d));
      }
    });
    if (im == null) return pad.line([(x, y), (x + w, y), (x + w, y + h), (x, y + h), (x, y)], 'BFBFBF', 0.75);
    final (l, t, r, b) = crop;
    final kw = w / math.max(0.01, 1 - l - r), kh = h / math.max(0.01, 1 - t - b);
    if (crop != (0.0, 0.0, 0.0, 0.0)) {
      save();
      clip([('M', [x, y]), ('L', [x + w, y]), ('L', [x + w, y + h]), ('L', [x, y + h]), ('Z', const [])]);
      _g.drawImage(im, x - l * kw, _h - (y - t * kh) - kh, kw, kh);
      restore();
    } else {
      _g.drawImage(im, x, _h - y - h, w, h);
    }
  }

  List<RichPara> _rich(PText t) => [
        for (final p in t.paras)
          RichPara(
            [
              for (final r in p.runs)
                RichRun(r.text, bold: r.bold, italic: r.italic, underline: r.underline, strike: r.strike, size: r.size, color: r.color.hex, font: r.font, fontCs: r.fontCs, back: r.highlight, script: r.baseline > 0 ? 'superscript' : (r.baseline < 0 ? 'subscript' : null), spacing: r.spacing),
            ],
            align: switch (p.align) { 'ctr' => 'center', 'just' || 'dist' => 'both', 'r' => p.rtl ? 'start' : 'end', _ => p.rtl ? 'end' : 'start' },
            rtl: p.rtl,
            left: p.marL,
            first: p.indent,
            before: p.before,
            after: p.after,
            line: p.line,
            exact: p.exact,
            bullet: p.bullet == null ? null : RichRun(p.bullet!, size: (p.runs.firstOrNull?.size ?? 18) * p.bulletSize, color: p.bulletColor?.hex ?? p.runs.firstOrNull?.color.hex, bold: p.runs.firstOrNull?.bold ?? false, font: p.runs.firstOrNull?.font),
            emptySize: p.endSize,
          ),
      ];

  @override
  double textHeight(PText t, double w) => _lines.layout(_rich(t), math.max(10, w - t.left - t.right)).height + t.top + t.bottom;

  @override
  void text(PText t, double w, double h) {
    final r = _rich(t);
    var width = math.max(10.0, w - t.left - t.right), x = t.left;
    if (!t.wrap) {
      final n = _lines.naturalWidth(r);
      if (n > width) {
        // بلا التفاف: يتمدد من جهة محاذاته
        final a = t.paras.firstOrNull?.align ?? 'l';
        x -= a == 'ctr' ? (n - width) / 2 : (a == 'r' ? n - width : 0);
        width = n;
      }
    }
    final b = _lines.layout(r, width);
    final y = switch (t.anchor) { 'ctr' => (h - t.top - t.bottom - b.height) / 2 + t.top, 'b' => h - t.bottom - b.height, _ => t.top };
    b.paint(kit, _page, _g, _h, x, y);
  }

  @override
  DrawPad get pad => PdfPad(_g, kit, _h);
}

/// لون التدرّج عند [t] (0 إلى 1).
PColor gradientAt(List<(double, PColor)> stops, double t) {
  if (t <= stops.first.$1) return stops.first.$2;
  for (var i = 1; i < stops.length; i++) {
    final (b, cb) = stops[i];
    final (a, ca) = stops[i - 1];
    if (t > b) continue;
    final k = b == a ? 0.0 : (t - a) / (b - a), x = int.parse(ca.hex, radix: 16), y = int.parse(cb.hex, radix: 16);
    int mix(int s) => (((x >> s) & 255) + (((y >> s) & 255) - ((x >> s) & 255)) * k).round();
    return PColor([mix(16), mix(8), mix(0)].map((v) => v.toRadixString(16).padLeft(2, '0')).join().toUpperCase(), ca.alpha + (cb.alpha - ca.alpha) * k);
  }
  return stops.last.$2;
}

List<double> dashOf(String d, double w) => switch (d) {
      'dash' || 'sysDash' => [w * 4, w * 3],
      'lgDash' => [w * 8, w * 3],
      'dot' || 'sysDot' => [w, w * 2],
      'dashDot' || 'sysDashDot' => [w * 4, w * 3, w, w * 3],
      'lgDashDot' => [w * 8, w * 3, w, w * 3],
      'lgDashDotDot' || 'sysDashDotDot' => [w * 8, w * 3, w, w * 3, w, w * 3],
      _ => const [],
    };
