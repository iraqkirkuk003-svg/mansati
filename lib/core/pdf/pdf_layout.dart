import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:image/image.dart' as img;
import 'package:pdfrx/pdfrx.dart';

import 'pdf_edit.dart' show LayoutCharData, lineText, loadLayoutChars;
import 'pdf_geometry.dart';
import 'pdf_tables.dart';

/// تحليل شكل صفحة PDF: الأسطر تتجمع فقرات كاملة (مو سطر سطر)، العناوين تنعرف بحجمها وعرضها ولونها،
/// والرسوم والصور تنعرف بمكانها. يستخدمه التحويل لوورد وترجمة PDF.

/// سطر نص (إحداثيات العرض: الأعلى = 0).
class LayoutLine {
  LayoutLine(this.text, this.rect, this.size, this.bold, this.color, this.rtl, this.boldPrefix);
  final String text;
  final DRect rect;
  final double size;
  final bool bold;
  final int color;
  final bool rtl;

  /// بداية عريضة بسطر عادي (مثل «Remember:» أو «1. Set a goal:»): طولها بالحروف، 0 = ماكو.
  final int boldPrefix;
}

enum LayoutAlign { start, center }

/// فقرة: أسطر متتالية بنفس الحجم والشكل.
class LayoutPara {
  LayoutPara(this.lines);
  final List<LayoutLine> lines;
  String text = '';
  DRect rect = const DRect(0, 0, 0, 0);
  double size = 0;
  bool bold = false;
  int color = 0xFF000000;
  bool rtl = false;
  int boldPrefix = 0;
  LayoutAlign align = LayoutAlign.start;

  /// داخل صورة/رسم (مثل كتابة على رسمة): تبقى جزء من الصورة بالوورد.
  bool inImage = false;

  /// خلية الجدول التي فيها الفقرة (جدول مسطّر).
  DRect? cell;

  /// عنوان؟ (أكبر من نص الصفحة أو عريض كله وقصير)
  bool heading = false;
}

class PageLayout {
  PageLayout(this.width, this.height, this.paras, this.images, {this.tables = const [], this.lines = const []});
  final double width, height;
  final List<LayoutPara> paras;
  final List<DRect> images;

  /// الجداول المسطّرة (فقراتها ضمن [paras] ولها [LayoutPara.cell])، والأسطر خارجها.
  final List<PageTable> tables;
  final List<LayoutLine> lines;
}

const _lineBreak = 0x0A;

/// يجمع الحروف لأسطر: نهاية سطر بالملف، أو فراغ أفقي كبير (عمود/خلية ثانية)، أو قفزة عمودية.
List<LayoutLine> buildLines(List<LayoutCharData> chars) {
  final out = <LayoutLine>[];
  var cur = <LayoutCharData>[];
  void flush() {
    final ink = [for (final c in cur) if (c.code != 0x20 && c.code != 0xA0 && c.r > c.l) c];
    if (ink.isEmpty) {
      cur = [];
      return;
    }
    final arabic = ink.where((c) => _isArabic(c.code)).length;
    final latin = ink.where((c) => _isLatin(c.code)).length;
    final rtl = arabic >= latin && arabic > 0;
    var text = rtl
        ? lineText([for (final c in cur) (code: c.code, left: c.l, right: c.r, size: c.size)], true)
        : String.fromCharCodes([for (final c in cur) c.code]);
    text = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    var rect = DRect(ink.first.l, ink.first.t, ink.first.r, ink.first.b);
    for (final c in ink.skip(1)) {
      rect = rect.union(DRect(c.l, c.t, c.r, c.b));
    }
    final sizes = [for (final c in ink) c.size]..sort();
    final boldN = ink.where((c) => c.bold).length;
    final bold = boldN > ink.length * 0.6;
    final colors = <int, int>{};
    for (final c in ink) {
      colors[c.color] = (colors[c.color] ?? 0) + 1;
    }
    final color = colors.entries.reduce((a, b) => b.value > a.value ? b : a).key;
    // بداية عريضة (بالترتيب المنطقي؛ للإنجليزي بس لأن ترتيب الحروف هو ترتيب القراءة)
    var prefix = 0;
    if (!rtl && !bold && boldN > 0) {
      final seq = cur.where((c) => c.code != _lineBreak).toList();
      var k = 0;
      while (k < seq.length && (seq[k].bold || seq[k].code == 0x20)) {
        k++;
      }
      final head = String.fromCharCodes([for (final c in seq.take(k)) c.code]).trimRight();
      if (head.isNotEmpty && k < seq.length) prefix = head.replaceAll(RegExp(r'\s+'), ' ').trimLeft().length;
    }
    out.add(LayoutLine(text, rect, sizes[sizes.length ~/ 2], bold, color, rtl, prefix));
    cur = [];
  }

  LayoutCharData? prev;
  // حدود السطر الحالي أفقياً: الفجوة تنقاس من طرف السطر كله مو من آخر حرف بس، لأن بعض البرامج
  // تكتب حروف الكلمة العربية بترتيب مو مرتب (LibreOffice يبدّل حرفين)، فآخر حرف مو دائماً على الطرف
  var curL = double.infinity, curR = double.negativeInfinity;
  for (final c in chars) {
    if (c.code == _lineBreak) {
      flush();
      prev = null;
      curL = double.infinity;
      curR = double.negativeInfinity;
      continue;
    }
    final inkC = c.r > c.l && c.code != 0x20;
    if (prev != null && inkC) {
      final h = math.max(prev.size, c.size).clamp(1.0, 200.0);
      final gap = c.l > curR ? c.l - curR : (curL > c.r ? curL - c.r : 0.0);
      final dy = ((c.t + c.b) / 2 - (prev.t + prev.b) / 2).abs();
      if (gap > h * 1.2 || dy > h * 0.7) {
        flush();
        curL = double.infinity;
        curR = double.negativeInfinity;
      }
    }
    cur.add(c);
    if (inkC) {
      prev = c;
      curL = math.min(curL, c.l);
      curR = math.max(curR, c.r);
    }
  }
  flush();
  return out;
}

final _listStart = RegExp(r'^\s*(\d{1,3}[.)\-]|[•●▪◦■\-–]|[٠-٩]{1,3}[.)\-])\s');

/// الأسطر المتتالية بنفس الحجم والعرض واللون، وقريبة عمودياً، ومتداخلة أفقياً = فقرة وحدة.
/// بند قائمة (1. أو •) يبدي فقرة جديدة.
List<LayoutPara> buildParagraphs(List<LayoutLine> lines, double pageWidth) {
  final paras = <LayoutPara>[];
  for (final ln in lines) {
    final p = paras.isEmpty ? null : paras.last;
    var join = false;
    if (p != null) {
      final a = p.lines.last;
      final h = math.max(a.size, ln.size);
      final same = (a.size - ln.size).abs() <= 0.15 * h && a.bold == ln.bold && a.color == ln.color && a.rtl == ln.rtl;
      final gap = ln.rect.top - a.rect.bottom;
      final vert = gap >= -0.3 * h && gap <= 0.9 * h;
      final pl = p.lines.map((x) => x.rect.left).reduce(math.min), pr = p.lines.map((x) => x.rect.right).reduce(math.max);
      final ov = math.min(pr, ln.rect.right) - math.max(pl, ln.rect.left);
      final horiz = ov > 0.5 * math.min(ln.rect.width, pr - pl);
      join = same && vert && horiz && !_listStart.hasMatch(ln.text);
    }
    if (join) {
      p!.lines.add(ln);
    } else {
      paras.add(LayoutPara([ln]));
    }
  }
  // حجم نص الصفحة الاعتيادي (الأكثر حروفاً)
  final bySize = <double, int>{};
  for (final l in lines) {
    final k = (l.size * 2).roundToDouble() / 2;
    bySize[k] = (bySize[k] ?? 0) + l.text.length;
  }
  final body = bySize.isEmpty ? 11.0 : bySize.entries.reduce((a, b) => b.value > a.value ? b : a).key;
  for (final p in paras) {
    final b = StringBuffer();
    for (final l in p.lines) {
      final t = l.text;
      final s = b.toString();
      if (s.endsWith('-') && !l.rtl && RegExp(r'^[a-z]').hasMatch(t)) {
        b
          ..clear()
          ..write(s.substring(0, s.length - 1))
          ..write(t);
      } else {
        if (s.isNotEmpty) b.write(' ');
        b.write(t);
      }
    }
    p.text = b.toString();
    var r = p.lines.first.rect;
    for (final l in p.lines.skip(1)) {
      r = r.union(l.rect);
    }
    p.rect = r;
    final sizes = [for (final l in p.lines) l.size]..sort();
    p.size = sizes[sizes.length ~/ 2];
    p.bold = p.lines.first.bold;
    p.color = p.lines.first.color;
    p.rtl = p.lines.first.rtl;
    p.boldPrefix = p.lines.first.boldPrefix;
    p.heading = p.size >= body * 1.18 || (p.bold && p.lines.length == 1 && p.text.length < 90 && !p.text.endsWith('.'));
    // بالنص: مركزه بنص الصفحة، وما يبدي من الهامش (أو أسطره مو مصفوفة من جهة وحدة)
    final centered = (p.rect.cx - pageWidth / 2).abs() < pageWidth * 0.04;
    final lefts = [for (final l in p.lines) l.rect.left], rights = [for (final l in p.lines) l.rect.right];
    final ragged = p.lines.length > 1 &&
        (lefts.reduce(math.max) - lefts.reduce(math.min)) > p.size &&
        (rights.reduce(math.max) - rights.reduce(math.min)) > p.size;
    if (centered && (p.lines.length == 1 ? p.rect.width < pageWidth * 0.7 : ragged)) p.align = LayoutAlign.center;
  }
  return paras;
}

/// أماكن الرسوم والصور بالصفحة: كل شي مرسوم (غير لون الخلفية) وما هو نص، يتجمع لمستطيلات.
/// [raster] صورة الصفحة بتكبير [scale]؛ [text] أماكن الأسطر (تنستثنى).
List<DRect> findImageRects(img.Image raster, double scale, List<DRect> text, {int cell = 6}) {
  final gw = raster.width ~/ cell, gh = raster.height ~/ cell;
  if (gw < 2 || gh < 2) return const [];
  final bg = _cornerColor(raster);
  final mask = List<bool>.filled(gw * gh, false);
  final textMask = List<bool>.filled(gw * gh, false);
  for (final r in text) {
    final x0 = ((r.left - 1) * scale / cell).floor(), x1 = ((r.right + 1) * scale / cell).ceil();
    final y0 = ((r.top - 1) * scale / cell).floor(), y1 = ((r.bottom + 1) * scale / cell).ceil();
    for (var y = math.max(0, y0); y < math.min(gh, y1); y++) {
      for (var x = math.max(0, x0); x < math.min(gw, x1); x++) {
        textMask[y * gw + x] = true;
      }
    }
  }
  for (var gy = 0; gy < gh; gy++) {
    for (var gx = 0; gx < gw; gx++) {
      if (textMask[gy * gw + gx]) continue;
      var hit = false;
      for (var y = gy * cell; y < gy * cell + cell && !hit; y += 2) {
        for (var x = gx * cell; x < gx * cell + cell; x += 2) {
          final p = raster.getPixel(x, y);
          if ((p.r.toInt() - bg.$1).abs() + (p.g.toInt() - bg.$2).abs() + (p.b.toInt() - bg.$3).abs() > 40) {
            hit = true;
            break;
          }
        }
      }
      mask[gy * gw + gx] = hit;
    }
  }
  // توسيع خليتين حتى أجزاء الرسمة الوحدة تتصل، وبعدين مكونات متصلة
  final grown = List<bool>.filled(gw * gh, false);
  for (var y = 0; y < gh; y++) {
    for (var x = 0; x < gw; x++) {
      if (!mask[y * gw + x]) continue;
      for (var dy = -2; dy <= 2; dy++) {
        for (var dx = -2; dx <= 2; dx++) {
          final yy = y + dy, xx = x + dx;
          if (yy >= 0 && yy < gh && xx >= 0 && xx < gw) grown[yy * gw + xx] = true;
        }
      }
    }
  }
  final seen = List<bool>.filled(gw * gh, false);
  var boxes = <DRect>[];
  for (var i = 0; i < gw * gh; i++) {
    if (!grown[i] || seen[i]) continue;
    var minX = gw, minY = gh, maxX = 0, maxY = 0;
    var real = false;
    final stack = [i];
    seen[i] = true;
    while (stack.isNotEmpty) {
      final k = stack.removeLast();
      final x = k % gw, y = k ~/ gw;
      if (mask[k]) {
        real = true;
        minX = math.min(minX, x);
        maxX = math.max(maxX, x);
        minY = math.min(minY, y);
        maxY = math.max(maxY, y);
      }
      for (final (dx, dy) in const [(1, 0), (-1, 0), (0, 1), (0, -1)]) {
        final xx = x + dx, yy = y + dy;
        if (xx < 0 || yy < 0 || xx >= gw || yy >= gh) continue;
        final j = yy * gw + xx;
        if (grown[j] && !seen[j]) {
          seen[j] = true;
          stack.add(j);
        }
      }
    }
    if (!real) continue;
    final r = DRect(minX * cell / scale, minY * cell / scale, (maxX + 1) * cell / scale, (maxY + 1) * cell / scale);
    // خطوط فاصلة رفيعة ونقاط صغيرة ما تنحسب صور
    if (r.width < 20 || r.height < 12) continue;
    boxes.add(r);
  }
  // المتداخلة تندمج (مثل الشمس فوك صورة المنظر)
  var changed = true;
  while (changed) {
    changed = false;
    outer:
    for (var a = 0; a < boxes.length; a++) {
      for (var b = a + 1; b < boxes.length; b++) {
        final x = boxes[a], y = boxes[b];
        if (x.left <= y.right && y.left <= x.right && x.top <= y.bottom && y.top <= x.bottom) {
          boxes[a] = x.union(y);
          boxes.removeAt(b);
          changed = true;
          break outer;
        }
      }
    }
  }
  boxes.sort((a, b) => a.top.compareTo(b.top));
  return boxes;
}

(int, int, int) _cornerColor(img.Image im) {
  final rs = <int>[], gs = <int>[], bs = <int>[];
  void take(int x, int y) {
    final p = im.getPixel(x, y);
    rs.add(p.r.toInt());
    gs.add(p.g.toInt());
    bs.add(p.b.toInt());
  }

  for (var x = 0; x < im.width; x += 8) {
    take(x, 0);
    take(x, im.height - 1);
  }
  for (var y = 0; y < im.height; y += 8) {
    take(0, y);
    take(im.width - 1, y);
  }
  int med(List<int> v) => (v..sort())[v.length ~/ 2];
  return (med(rs), med(gs), med(bs));
}

/// صورة الصفحة بتكبير [scale] (خلفية بيضاء).
Future<img.Image?> renderPage(PdfPage page, double scale) async {
  final w = (page.width * scale).round(), h = (page.height * scale).round();
  final raster = await page.render(fullWidth: w.toDouble(), fullHeight: h.toDouble(), width: w, height: h, backgroundColor: 0xFFFFFFFF);
  if (raster == null) return null;
  final im = img.Image.fromBytes(
    width: raster.width,
    height: raster.height,
    bytes: Uint8List.fromList(raster.pixels).buffer,
    order: img.ChannelOrder.bgra,
    numChannels: 4,
  );
  raster.dispose();
  return im.convert(numChannels: 3);
}

/// تحليل صفحة كاملة: فقرات + أماكن الصور. الفقرات الي داخل صورة تنعلّم [LayoutPara.inImage].
Future<PageLayout> analyzePage(PdfDocument doc, int index, {img.Image? raster, double scale = 1.5}) async {
  final data = await loadLayoutChars(doc, index);
  var images = const <DRect>[];
  final im = raster ?? await renderPage(doc.pages[index], scale);
  // الجداول المسطّرة أولاً: خطوطها ليست صورة، وكلام كل خلية يبقى وحده
  final tables = <PageTable>[], cellParas = <LayoutPara>[], rules = <DRect>[];
  if (im != null) {
    final s = im.width / data.width, rgb = im.getBytes(order: img.ChannelOrder.rgb);
    int? fillAt(double x, double y) {
      final p = im.getPixel((x * s).round().clamp(0, im.width - 1), (y * s).round().clamp(0, im.height - 1));
      final r = p.r.toInt(), g = p.g.toInt(), b = p.b.toInt();
      return r > 248 && g > 248 && b > 248 ? null : 0xFF000000 | r << 16 | g << 8 | b;
    }

    final boxes = <double>[for (final c in data.chars) if (c.r > c.l && c.code > 0x20) ...[c.l, c.t, c.r, c.b]];
    for (final g in await compute(findGrids, (rgb: rgb, w: im.width, h: im.height, scale: s, text: Float64List.fromList(boxes)))) {
      final t = tableOfGrid(g, data.chars, fillAt);
      if (t == null) continue;
      tables.add(t.$1);
      cellParas.addAll(t.$2);
      rules.addAll([
        for (final (x, a, b) in g.v) DRect(x - 3.2, a - 1, x + 3.2, b + 1),
        for (final (y, a, b) in g.h) DRect(a - 1, y - 3.2, b + 1, y + 3.2),
        for (final c in t.$1.cells) if (c.fill != null) c.rect,
      ]);
    }
  }
  bool inTable(LayoutCharData c) => tables.any((t) => t.rect.containsPoint((c.l + c.r) / 2, (c.t + c.b) / 2));
  final lines = buildLines(tables.isEmpty ? data.chars : [for (final c in data.chars) if (c.code == _lineBreak || !inTable(c)) c]);
  final paras = [...buildParagraphs(lines, data.width), ...cellParas];
  if (im != null) {
    final s = im.width / data.width;
    images = findImageRects(im, s, [for (final l in lines) l.rect, for (final p in cellParas) for (final l in p.lines) l.rect, ...rules]);
    // شعار أو ختم داخل خلية: يبقى في خليته
    images = [
      for (final r in images)
        if (tables.expand((t) => t.cells).where((c) => c.rect.containsRect(r, 3)).firstOrNull case final c?) ...(() {
          c.images.add(r);
          return const <DRect>[];
        })() else r,
    ];
    // كتابة داخل رسمة: الرسمة تتوسع لتشملها وتبقى جزء منها
    for (final p in paras) {
      if (p.cell != null) continue;
      for (var i = 0; i < images.length; i++) {
        final b = images[i];
        final ov = math.max(0.0, math.min(b.right, p.rect.right) - math.max(b.left, p.rect.left)) *
            math.max(0.0, math.min(b.bottom, p.rect.bottom) - math.max(b.top, p.rect.top));
        if (ov > p.rect.area * 0.5) {
          p.inImage = true;
          images = [...images]..[i] = b.union(p.rect);
          break;
        }
      }
    }
  }
  return PageLayout(data.width, data.height, paras, images, tables: tables, lines: lines);
}

/// يقص جزء من صورة الصفحة (بإحداثيات النقاط) كـ PNG.
Uint8List cropPng(img.Image raster, double scale, DRect r) {
  final x = (r.left * scale).floor().clamp(0, raster.width - 1);
  final y = (r.top * scale).floor().clamp(0, raster.height - 1);
  final w = ((r.right * scale).ceil() - x).clamp(1, raster.width - x);
  final h = ((r.bottom * scale).ceil() - y).clamp(1, raster.height - y);
  return Uint8List.fromList(img.encodePng(img.copyCrop(raster, x: x, y: y, width: w, height: h)));
}

bool _isArabic(int c) =>
    (c >= 0x0600 && c <= 0x06FF) || (c >= 0x0750 && c <= 0x077F) || (c >= 0xFB50 && c <= 0xFDFF) || (c >= 0xFE70 && c <= 0xFEFF);
bool _isLatin(int c) => (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || (c >= 0xC0 && c <= 0x24F);

/// نفس [cropPng] بس الكلام الي فوك الصورة (الي ينكتب بالوورد نص) ينمسح بلون الخلفية جنبه.
Uint8List cropPngErasing(img.Image raster, double scale, DRect r, List<DRect> erase) {
  final x = (r.left * scale).floor().clamp(0, raster.width - 1);
  final y = (r.top * scale).floor().clamp(0, raster.height - 1);
  final w = ((r.right * scale).ceil() - x).clamp(1, raster.width - x);
  final h = ((r.bottom * scale).ceil() - y).clamp(1, raster.height - y);
  final c = img.copyCrop(raster, x: x, y: y, width: w, height: h);
  for (final e in erase) {
    final x1 = ((e.left - 1) * scale).floor() - x, y1 = ((e.top - 1) * scale).floor() - y;
    final x2 = ((e.right + 1) * scale).ceil() - x, y2 = ((e.bottom + 1) * scale).ceil() - y;
    if (x2 <= 0 || y2 <= 0 || x1 >= w || y1 >= h) continue;
    // لون الخلفية: البكسل جنب السطر (فوكه، وإذا ماكو يساره)
    final sx = (x1 - 1).clamp(0, w - 1), sy = (y1 - 1).clamp(0, h - 1);
    final bg = c.getPixel(sx, sy);
    img.fillRect(c, x1: x1.clamp(0, w - 1), y1: y1.clamp(0, h - 1), x2: x2.clamp(0, w - 1), y2: y2.clamp(0, h - 1), color: bg);
  }
  return Uint8List.fromList(img.encodePng(c));
}
