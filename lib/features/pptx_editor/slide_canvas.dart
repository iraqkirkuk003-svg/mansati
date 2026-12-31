import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../core/draw/chart_draw.dart' show DrawPad;
import '../../core/pptx/slide_draw.dart';
import '../../core/pptx/slide_model.dart';
import '../../core/pptx/slide_pdf.dart' show dashOf;
import '../excel_editor/excel_grid.dart' show CanvasPad;
import '../word_editor/rich_para_controller.dart' show docFontFallback, hexColor, scriptText;

/// رسم الشرائح على الشاشة: نفس [drawSlide] الذي يكتب PDF، فالمعروض هو المطبوع.

/// ارتفاع السطر في بوربوينت: 1.2 من حجم الخط لكل الخطوط.
const _lineK = 1.2;

class _ParaBox {
  _ParaBox(this.p, this.painter, this.start, this.map, this.x, this.y, this.lead, this.bullet, this.bulletAt);
  final PPara p;
  final TextPainter painter;

  /// أول موضع الفقرة في نص الشكل، وطول كل جزء في المصدر والمعروض (الحقل حرف واحد في المصدر).
  final int start;
  final List<(int, int)> map;
  final double x, y;
  final int lead;
  final TextPainter? bullet;
  final Offset bulletAt;
  int get length => map.fold(0, (a, e) => a + e.$1);
  double get bottom => y + painter.height;

  int toShown(int src) {
    var a = 0, b = 0;
    for (final (s, d) in map) {
      if (src <= a + s) return lead + b + (s == d ? src - a : (src - a) * d);
      a += s;
      b += d;
    }
    return lead + b;
  }

  int toSource(int shown) {
    shown -= lead;
    if (shown <= 0) return 0;
    var a = 0, b = 0;
    for (final (s, d) in map) {
      if (shown <= b + d) return a + (s == d ? shown - b : (shown - b) * 2 >= d ? 1 : 0);
      a += s;
      b += d;
    }
    return a;
  }
}

/// نص شكل مرتّب بعرض محدد: للرسم، ولمكان المؤشر والتحديد. المواضع هي مواضع `bodyText`.
class SlideTextLayout {
  SlideTextLayout(this.text, this.width) {
    var y = 0.0, at = 0;
    for (final (i, p) in text.paras.indexed) {
      if (i > 0) y += p.before;
      final hang = p.bullet != null, lead = !hang && p.indent > 0.5;
      final x = math.max(0.0, p.marL + (hang || lead || p.indent >= 0 ? 0 : p.indent)), w = math.max(8.0, width - x);
      final dir = p.rtl ? TextDirection.rtl : TextDirection.ltr;
      final align = switch (p.align) { 'ctr' => TextAlign.center, 'r' => TextAlign.right, 'just' || 'dist' => TextAlign.justify, _ => TextAlign.left };
      final h = p.exact, map = <(int, int)>[];
      TextStyle style(PRun r) {
        final small = r.baseline != 0, size = r.size * (small ? 0.66 : 1);
        return TextStyle(
          fontFamily: _arabic(r.text) ? r.fontCs ?? r.font : r.font,
          fontFamilyFallback: docFontFallback,
          fontSize: size,
          height: h != null ? h / size : _lineK * p.line * (small ? 1 / 0.66 : 1),
          leadingDistribution: TextLeadingDistribution.proportional,
          fontWeight: r.bold ? FontWeight.w700 : FontWeight.w400,
          fontStyle: r.italic ? FontStyle.italic : null,
          letterSpacing: r.spacing == 0 || _arabic(r.text) ? null : r.spacing,
          color: hexColor(r.color.hex).withValues(alpha: r.color.alpha),
          backgroundColor: r.highlight == null ? null : hexColor(r.highlight!),
          decoration: r.underline || r.strike ? TextDecoration.combine([if (r.underline) TextDecoration.underline, if (r.strike) TextDecoration.lineThrough]) : null,
          decorationColor: hexColor(r.color.hex),
        );
      }

      final spans = <InlineSpan>[if (lead) WidgetSpan(child: SizedBox(width: p.indent))];
      for (final r in p.runs) {
        if (r.text.isEmpty) continue;
        final t = r.baseline == 0 ? r.text : scriptText(r.text, r.baseline > 0 ? 'superscript' : 'subscript');
        spans.add(TextSpan(text: t, style: style(r)));
        map.add((r.field == null ? r.text.length : 1, t.length));
      }
      final painter = TextPainter(
        text: TextSpan(children: spans, style: TextStyle(fontSize: p.endSize, height: h != null ? h / p.endSize : _lineK * p.line, leadingDistribution: TextLeadingDistribution.proportional, fontFamilyFallback: docFontFallback, color: Colors.black)),
        textDirection: dir,
        textAlign: align,
        textScaler: TextScaler.noScaling,
        strutStyle: StrutStyle.disabled,
      );
      if (lead) painter.setPlaceholderDimensions([PlaceholderDimensions(size: Size(p.indent, 1), alignment: PlaceholderAlignment.bottom)]);
      painter.layout(minWidth: w, maxWidth: w);
      TextPainter? bullet;
      var bAt = Offset.zero;
      if (hang) {
        final r = p.runs.firstWhere((r) => r.text.trim().isNotEmpty, orElse: () => p.runs.first);
        bullet = TextPainter(
          text: TextSpan(text: p.bullet, style: style(PRun(p.bullet!, size: r.size * p.bulletSize, color: p.bulletColor ?? r.color, bold: r.bold, font: r.font, fontCs: r.fontCs))),
          textDirection: dir,
          textScaler: TextScaler.noScaling,
        )..layout();
        // العلامة بجانب بداية السطر الأول الفعلية (تتبع التوسيط أيضاً)
        final m = painter.computeLineMetrics().firstOrNull, base = painter.computeDistanceToActualBaseline(TextBaseline.alphabetic) - bullet.computeDistanceToActualBaseline(TextBaseline.alphabetic);
        final gap = math.min(p.indent, 0).abs(), lineStart = m == null ? 0.0 : (p.rtl ? w - m.left - m.width : m.left);
        final from = math.max(0.0, x + (p.align == 'ctr' ? lineStart : 0) - gap);
        bAt = Offset(p.rtl ? width - from - bullet.width : from, y + base);
      }
      final b = _ParaBox(p, painter, at, map, p.rtl ? 0 : x, y, lead ? 1 : 0, bullet, bAt);
      _paras.add(b);
      at += b.length + 1;
      y = b.bottom;
      if (i < text.paras.length - 1) y += p.after;
    }
    height = y;
    length = math.max(0, at - 1);
  }

  static bool _arabic(String s) => s.codeUnits.any((u) => (u >= 0x0590 && u <= 0x08FF) || (u >= 0xFB1D && u <= 0xFEFC));

  final PText text;
  final double width;
  final _paras = <_ParaBox>[];
  late final double height;
  late final int length;

  /// أعرض سطر (للنص بلا التفاف).
  static double naturalWidth(PText t) => SlideTextLayout(t, 20000)._paras.fold(0.0, (a, p) => math.max(a, p.painter.computeLineMetrics().fold(0.0, (m, l) => math.max(m, l.width)) + p.p.marL)) + 1;

  void paint(Canvas c, Offset o) {
    for (final p in _paras) {
      p.painter.paint(c, o + Offset(p.x, p.y));
      p.bullet?.paint(c, o + p.bulletAt);
    }
  }

  _ParaBox _at(int offset) => _paras.lastWhere((p) => p.start <= offset, orElse: () => _paras.first);

  /// الموضع الأقرب لنقطة.
  int hit(Offset o) {
    var p = _paras.last;
    for (final (i, x) in _paras.indexed) {
      if (o.dy < (i + 1 < _paras.length ? (x.bottom + _paras[i + 1].y) / 2 : double.infinity)) {
        p = x;
        break;
      }
    }
    return p.start + p.toSource(p.painter.getPositionForOffset(o - Offset(p.x, p.y)).offset);
  }

  Rect caret(int offset) {
    final p = _at(offset), pos = TextPosition(offset: p.toShown(offset - p.start));
    final a = p.painter.getOffsetForCaret(pos, Rect.zero), h = p.painter.getFullHeightForCaret(pos, Rect.zero);
    return Rect.fromLTWH(p.x + a.dx, p.y + a.dy, 1.6, h <= 0 ? p.p.endSize * _lineK : h);
  }

  List<Rect> boxes(int a, int b) {
    final out = <Rect>[];
    for (final p in _paras) {
      final x = math.max(a, p.start), y = math.min(b, p.start + p.length);
      if (p.start > b || p.start + p.length < a) continue;
      final l = x >= y ? const <TextBox>[] : p.painter.getBoxesForSelection(TextSelection(baseOffset: p.toShown(x - p.start), extentOffset: p.toShown(y - p.start)), boxHeightStyle: ui.BoxHeightStyle.max);
      for (final r in l) {
        out.add(r.toRect().shift(Offset(p.x, p.y)));
      }
      // فاصل الفقرة المحدد يظهر كمربع صغير
      if (b > p.start + p.length && a <= p.start + p.length) {
        final c = caret(p.start + p.length);
        out.add(p.p.rtl ? Rect.fromLTRB(c.left - 6, c.top, c.left, c.bottom) : Rect.fromLTRB(c.left, c.top, c.left + 6, c.bottom));
      }
    }
    return out;
  }

  /// الموضع في السطر الأعلى (-1) أو الأسفل (1) تحت نفس النقطة [x]، أو null إذا لا يوجد سطر.
  int? vertical(int offset, int d, double x) {
    final c = caret(offset), y = d < 0 ? c.top - 2 : c.bottom + 2;
    if (y < 0 || y > height) return null;
    // الفراغ بين الفقرتين: إلى أقرب سطر في الاتجاه نفسه
    for (var k = 0.0; k < 200; k += 3) {
      final q = y + d * k;
      if (q < 0 || q > height) break;
      final n = hit(Offset(x, q)), cc = caret(n);
      if (d < 0 ? cc.top < c.top - 1 : cc.top > c.top + 1) return n;
    }
    return null;
  }

  /// أول السطر وآخره.
  (int, int) line(int offset) {
    final p = _at(offset), b = p.painter.getLineBoundary(TextPosition(offset: p.toShown(offset - p.start)));
    var e = p.toSource(b.end);
    final t = [for (final r in p.p.runs) r.field == null ? r.text : '#'].join();
    if (e > 0 && e < p.length && (t[e - 1] == '\n' || t[e - 1] == ' ')) e--;
    return (p.start + p.toSource(b.start), p.start + e);
  }

  (int, int) paragraph(int offset) {
    final p = _at(offset);
    return (p.start, p.start + p.length);
  }

  bool rtlAt(int offset) => _at(offset).p.rtl;
  PPara paraAt(int offset) => _at(offset).p;

  /// تنسيق الحرف قبل الموضع (أو أول حرف في الفقرة).
  PRun? runAt(int offset) {
    final p = _at(offset);
    var a = p.start;
    for (final r in p.p.runs.where((r) => r.text.isNotEmpty)) {
      a += r.field == null ? r.text.length : 1;
      if (offset <= a) return r;
    }
    return p.p.runs.lastOrNull;
  }

  (int, int) word(int offset) {
    final p = _at(offset), w = p.painter.getWordBoundary(TextPosition(offset: p.toShown(offset - p.start)));
    return (p.start + p.toSource(w.start), p.start + p.toSource(w.end));
  }
}

final _layouts = Expando<SlideTextLayout>('slide text');

/// ترتيب نص الشكل بعرض [w] (محفوظ حتى يتغير النص أو العرض).
SlideTextLayout layoutText(PText t, double w) {
  final have = _layouts[t];
  if (have != null && (have.width - w).abs() < 0.01) return have;
  return _layouts[t] = SlideTextLayout(t, w);
}

/// مكان بداية النص داخل إطاره وعرض ترتيبه.
(SlideTextLayout, Offset) placeText(PText t, double w, double h) {
  var width = math.max(10.0, w - t.left - t.right), x = t.left;
  if (!t.wrap) {
    final n = SlideTextLayout.naturalWidth(t);
    if (n > width) {
      final a = t.paras.firstOrNull?.align ?? 'l';
      x -= a == 'ctr' ? (n - width) / 2 : (a == 'r' ? n - width : 0);
      width = n;
    }
  }
  final l = layoutText(t, width);
  final y = switch (t.anchor) { 'ctr' => (h - t.top - t.bottom - l.height) / 2 + t.top, 'b' => h - t.bottom - l.height, _ => t.top };
  return (l, Offset(x, y));
}

/// صور الشرائح مفكوكة للرسم. تُفك مرة واحدة، وينبّه من يرسم عند اكتمالها.
class SlideImages extends ChangeNotifier {
  final _done = <Uint8List, ui.Image?>{};
  bool _dead = false;
  int _busy = 0;

  ui.Image? get(List<int> bytes) {
    final b = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
    if (_done.containsKey(b)) return _done[b];
    _done[b] = null;
    _decode(b);
    return null;
  }

  Future<void> _decode(Uint8List b) async {
    _busy++;
    try {
      // الصور الكبيرة تُفك بحجم يكفي الشاشة: لا تمتلئ ذاكرة الهاتف
      final buf = await ui.ImmutableBuffer.fromUint8List(b), d = await ui.ImageDescriptor.encoded(buf);
      final k = math.max(d.width, d.height) / 2400;
      final codec = await d.instantiateCodec(targetWidth: k > 1 ? (d.width / k).round() : null, targetHeight: k > 1 ? (d.height / k).round() : null);
      final im = (await codec.getNextFrame()).image;
      codec.dispose();
      d.dispose();
      buf.dispose();
      if (_dead) return im.dispose();
      _done[b] = im;
      notifyListeners();
    } catch (_) {
      // صيغة لا تُعرض (EMF مثلاً): يبقى إطارها فارغاً
    } finally {
      _busy--;
    }
  }

  /// ينتظر كل ما طُلب (للحفظ كصور وللاختبار).
  Future<void> settle() async {
    for (var i = 0; i < 500 && _busy > 0; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  @override
  void dispose() {
    _dead = true;
    for (final i in _done.values) {
      i?.dispose();
    }
    super.dispose();
  }
}

class CanvasSlideSink implements SlideSink {
  CanvasSlideSink(this.c, this.images);
  final Canvas c;
  final SlideImages images;

  static Path pathOf(List<GeoCmd> p) {
    final q = Path()..fillType = PathFillType.evenOdd;
    for (final (k, v) in p) {
      switch (k) {
        case 'M':
          q.moveTo(v[0], v[1]);
        case 'L':
          q.lineTo(v[0], v[1]);
        case 'C':
          q.cubicTo(v[0], v[1], v[2], v[3], v[4], v[5]);
        case 'Z':
          q.close();
      }
    }
    return q;
  }

  static Color color(PColor p) => hexColor(p.hex).withValues(alpha: p.alpha);

  @override
  void save() => c.save();
  @override
  void restore() => c.restore();
  @override
  void translate(double x, double y) => c.translate(x, y);
  @override
  void rotate(double d) => c.rotate(d * math.pi / 180);
  @override
  void flip(bool h, bool v) => c.scale(h ? -1 : 1, v ? -1 : 1);
  @override
  void clip(List<GeoCmd> path) => c.clipPath(pathOf(path));

  @override
  void fill(List<GeoCmd> path, PFill f, double w, double h) {
    if (f.image != null) {
      c.save();
      c.clipPath(pathOf(path));
      image(f.image!, 0, 0, w, h, (0, 0, 0, 0));
      c.restore();
      return;
    }
    final p = Paint()..isAntiAlias = true;
    if (f.color != null) {
      if (f.color!.alpha <= 0) return;
      p.color = color(f.color!);
    } else {
      final colors = [for (final s in f.stops) color(s.$2)], stops = [for (final s in f.stops) s.$1];
      if (colors.length == 1) {
        colors.add(colors.first);
        stops.add(1);
      }
      if (f.radial) {
        p.shader = ui.Gradient.radial(Offset(w / 2, h / 2), math.sqrt(w * w + h * h) / 2, colors, stops);
      } else {
        final a = f.angle * math.pi / 180, dx = math.cos(a), dy = math.sin(a), len = w * dx.abs() + h * dy.abs();
        p.shader = ui.Gradient.linear(Offset(w / 2 - dx * len / 2, h / 2 - dy * len / 2), Offset(w / 2 + dx * len / 2, h / 2 + dy * len / 2), colors, stops);
      }
    }
    c.drawPath(pathOf(path), p);
  }

  @override
  void stroke(List<GeoCmd> path, PLine l) {
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = l.width
      ..strokeJoin = StrokeJoin.round
      ..color = color(l.color);
    final d = dashOf(l.dash, l.width), q = pathOf(path);
    c.drawPath(d.isEmpty ? q : dashed(q, d), p);
  }

  static Path dashed(Path q, List<double> d) {
    final out = Path();
    for (final m in q.computeMetrics()) {
      var at = 0.0, i = 0;
      while (at < m.length) {
        if (i.isEven) out.addPath(m.extractPath(at, math.min(m.length, at + d[i % d.length])), Offset.zero);
        at += math.max(0.5, d[i % d.length]);
        i++;
      }
    }
    return out;
  }

  @override
  void image(List<int> bytes, double x, double y, double w, double h, (double, double, double, double) crop) {
    final im = images.get(bytes), to = Rect.fromLTWH(x, y, w, h);
    if (im == null) {
      c.drawRect(to, Paint()..color = const Color(0x14000000));
      return;
    }
    final (l, t, r, b) = crop;
    final iw = im.width.toDouble(), ih = im.height.toDouble();
    c.drawImageRect(im, Rect.fromLTRB(l * iw, t * ih, (1 - r) * iw, (1 - b) * ih), to, Paint()..filterQuality = FilterQuality.medium);
  }

  @override
  double textHeight(PText t, double w) => layoutText(t, math.max(10, w - t.left - t.right)).height + t.top + t.bottom;

  @override
  void text(PText t, double w, double h) {
    final (l, o) = placeText(t, w, h);
    l.paint(c, o);
  }

  @override
  DrawPad get pad => CanvasPad(c);
}

/// صورة الشريحة بعرض [width] بكسل (للحفظ كصور).
Future<ui.Image> slideImage(PSlide s, double w, double h, SlideImages images, {double width = 1920}) async {
  // أول رسم يطلب الصور، والثاني يرسمها
  for (var pass = 0; ; pass++) {
    final rec = ui.PictureRecorder(), c = Canvas(rec), k = width / w;
    c.scale(k);
    drawSlide(CanvasSlideSink(c, images), s, w, h);
    final pic = rec.endRecording();
    if (pass == 0) {
      pic.dispose();
      await images.settle();
      continue;
    }
    final im = await pic.toImage(width.round(), (h * k).round());
    pic.dispose();
    return im;
  }
}

/// شريحة ثابتة (المصغّرات، عرض الشرائح، القارئ).
class SlideView extends StatelessWidget {
  const SlideView({super.key, required this.slide, required this.size, required this.images, this.skip, this.placeholders = false});
  final PSlide slide;

  /// مقاس الشريحة بالنقاط.
  final Size size;
  final SlideImages images;
  final bool Function(PShape s)? skip;
  final bool placeholders;

  @override
  Widget build(BuildContext context) => RepaintBoundary(child: CustomPaint(painter: SlidePainter(slide, size, images, skip: skip, placeholders: placeholders), size: Size.infinite));
}

class SlidePainter extends CustomPainter {
  SlidePainter(this.slide, this.page, this.images, {this.skip, this.shift, this.placeholders = false}) : super(repaint: images);
  final PSlide slide;
  final Size page;
  final SlideImages images;
  final bool Function(PShape s)? skip;

  /// إزاحة شكل أثناء سحبه.
  final (double, double)? Function(PShape s)? shift;
  final bool placeholders;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.scale(size.width / page.width, size.height / page.height);
    drawSlide(CanvasSlideSink(canvas, images), slide, page.width, page.height, skip: skip, shift: shift, placeholders: placeholders);
    canvas.restore();
  }

  @override
  bool shouldRepaint(SlidePainter o) => !identical(o.slide, slide) || o.page != page || skip != null || o.skip != null || shift != null || o.shift != null;
}
