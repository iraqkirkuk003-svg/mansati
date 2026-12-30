import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../archive/reader.dart';

/// قراءة صفحة كاملة بقارئ العربي على الجهاز، لأدوات «PDF إلى نص» و«الصور إلى وورد».
/// القارئ يُسقط أحياناً سطراً كاملاً (قصيراً أو وحيداً) أو يقرؤه خطأً، فبعد القراءة الأولى نقرأ وحده كل
/// سطر فيه حبر ولم يُقرأ بثقة. والكلمات التي ثقتها معدومة تُحذف (ليست قراءة بل ضجيج).
Future<String> readWholePage(OcrEngine engine, img.Image page) async {
  final p = await Isolate.run(() => _prepare(page));
  final first = await engine.recognize(p.png, psm: 4, words: true);
  final lines = groupOcrLines(first.text, first.words) ?? clusterOcrLines(first.words);
  if (lines.isEmpty && first.words.isEmpty && first.text.trim().isNotEmpty) return first.text.trim();
  // قراءة السطر الخام وحده أدق بكثير للأسطر القصيرة: تُجرَّب لكل سطر ناقص أو ضعيف، ويُؤخذ الأوثق
  var tries = 0;
  for (final b in p.bands) {
    final here = [for (final l in lines) if (l.cy >= b.t && l.cy <= b.b) l];
    final conf = here.isEmpty ? 0.0 : here.map((l) => l.conf).reduce((x, y) => x + y) / here.length;
    if (conf >= 85 || tries >= 20) continue;
    tries++;
    final r = await engine.recognize(b.png, psm: 13, words: true);
    final t = r.text.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (r.confidence < math.max(40, conf + 1) || RegExp('[\u0621-\u064A]').allMatches(t).length < 2) continue;
    lines
      ..removeWhere(here.contains)
      ..add((text: t, cy: (b.t + b.b) ~/ 2, conf: r.confidence));
  }
  lines.sort((a, b) => a.cy.compareTo(b.cy));
  return lines.map((l) => l.text).join('\n').trim();
}

typedef OcrLine = ({String text, int cy, double conf});

double _mean(List<OcrWord> ws) => ws.fold(0.0, (a, w) => a + w.conf) / ws.length;

/// أسطر النص مع مكانها، بلا الكلمات المعدومة الثقة. null = الكلمات لا تطابق النص (بلا أماكن).
List<OcrLine>? groupOcrLines(String text, List<OcrWord> words) {
  final out = <OcrLine>[];
  var i = 0;
  for (final line in text.split('\n')) {
    final n = line.split(' ').where((x) => x.isNotEmpty).length;
    if (n == 0) continue;
    if (i + n > words.length) return null;
    final ws = words.sublist(i, i + n);
    i += n;
    final good = [for (final w in ws) if (w.conf >= 20) w];
    if (good.isEmpty) continue;
    out.add((text: good.map((w) => w.text).join(' '), cy: good.map((w) => w.cy).reduce((a, b) => a + b) ~/ good.length, conf: _mean(good)));
  }
  return i == words.length ? out : null;
}

/// أسطر من أماكن الكلمات وحدها (بترتيب القراءة): كلمة ارتفاعها مختلف تبدأ سطراً جديداً.
List<OcrLine> clusterOcrLines(List<OcrWord> words) {
  final out = <OcrLine>[];
  var cur = <OcrWord>[];
  void flush() {
    if (cur.isNotEmpty) out.add((text: cur.map((w) => w.text).join(' '), cy: cur.map((w) => w.cy).reduce((a, b) => a + b) ~/ cur.length, conf: _mean(cur)));
    cur = [];
  }

  for (final w in words) {
    if (w.conf < 20 || w.text.trim().isEmpty) continue;
    if (cur.isNotEmpty && (w.cy - cur.last.cy).abs() > math.max(w.h, cur.last.h) * 0.6) flush();
    cur.add(w);
  }
  flush();
  return out;
}

class _Band {
  _Band(this.t, this.b, this.png);
  final int t, b;
  final Uint8List png;
}

({Uint8List png, List<_Band> bands}) _prepare(img.Image page) {
  final scaled = page.width > 1800 ? img.copyResize(page, width: 1800, interpolation: img.Interpolation.average) : page;
  final g = img.grayscale(img.Image.from(scaled));
  final w = g.width, h = g.height;
  final lum = Uint8List(w * h);
  var i = 0;
  for (final p in g) {
    lum[i++] = p.r.toInt();
  }
  final bands = <_Band>[];
  int inkIn(int y) {
    var n = 0;
    for (var x = 0, k = y * w; x < w; x++, k++) {
      if (lum[k] < 140) n++;
    }
    return n;
  }

  var top = -1, last = -1;
  void close() {
    if (top < 0) return;
    final hh = last - top + 1;
    if (hh >= 14 && hh <= h * 0.12) {
      var l = w, r = -1;
      for (var y = top; y <= last; y++) {
        for (var x = 0; x < w; x++) {
          if (lum[y * w + x] < 140) {
            if (x < l) l = x;
            if (x > r) r = x;
          }
        }
      }
      if (r - l >= 20 && r - l > hh * 0.6) {
        const pad = 16;
        final y0 = math.max(0, top - 4), y1 = math.min(h, last + 5);
        final crop = img.Image(width: r - l + 1 + pad * 2, height: y1 - y0 + pad * 2)..clear(img.ColorRgb8(255, 255, 255));
        img.compositeImage(crop, img.copyCrop(g, x: l, y: y0, width: r - l + 1, height: y1 - y0), dstX: pad, dstY: pad);
        bands.add(_Band(top, last, img.encodePng(crop, level: 1)));
      }
    }
    top = -1;
  }

  for (var y = 0; y < h; y++) {
    final n = inkIn(y);
    // خط فاصل بعرض الصفحة ليس كتابة
    if (n >= 2 && n < w * 0.8) {
      if (top < 0) top = y;
      last = y;
    } else if (top >= 0 && y - last > 4) {
      close();
    }
  }
  close();
  return (png: img.encodePng(g, level: 1), bands: bands);
}
