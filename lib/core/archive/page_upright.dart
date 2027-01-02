import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import 'reader.dart' show OcrEngine, OcrWord;

/// اتجاه صورة الكتاب (طلب عباس 2 يناير 2027: كتاب من كاميرا الهاتف يظهر مقلوباً).
/// الهاتف فوق الورقة على الطاولة لا يعرف أين أعلاها، فتُحفظ الصورة مقلوبة بلا علامة اتجاه. فيُقرأ شريط من
/// الكتابة بالقارئ الداخلي (بلا إنترنت): المعدول كلماته عربية واضحة، والمقلوب لا يُقرأ منه شيء.

/// الصورة بالرمادي مصغّرة: (البايتات، العرض، الارتفاع).
typedef GrayPage = (Uint8List, int, int);

const _long = 1400;

/// أقل نقاط يُحكم بها، فالصور التي لا كتابة فيها تبقى كما هي.
const uprightScore = 8;

Future<GrayPage?> _gray(Uint8List bytes) async {
  ui.Image? im;
  try {
    final codec = await ui.instantiateImageCodecWithSize(await ui.ImmutableBuffer.fromUint8List(bytes), getTargetSize: (w, h) {
      final k = math.min(1.0, _long / math.max(w, h));
      return ui.TargetImageSize(width: math.max(1, (w * k).round()), height: math.max(1, (h * k).round()));
    });
    im = (await codec.getNextFrame()).image;
    codec.dispose();
    final raw = (await im.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List(), w = im.width, h = im.height;
    return await compute(_grayOf, (raw, w, h));
  } catch (_) {
    return await compute(_graySlow, bytes); // صيغة لا يفكها الجهاز
  } finally {
    im?.dispose();
  }
}

GrayPage _grayOf((Uint8List, int, int) a) {
  final s = a.$1, out = Uint8List(a.$2 * a.$3);
  for (var i = 0, p = 0; i < out.length; i++, p += 4) {
    // الشفاف ورق أبيض
    final l = (s[p] * 299 + s[p + 1] * 587 + s[p + 2] * 114) ~/ 1000;
    out[i] = math.min(255, l + 255 - s[p + 3]);
  }
  return (out, a.$2, a.$3);
}

GrayPage? _graySlow(Uint8List bytes) {
  try {
    final d = img.decodeImage(bytes);
    if (d == null) return null;
    var o = img.bakeOrientation(d);
    final long = math.max(o.width, o.height);
    if (long > _long) o = img.copyResize(o, width: o.width * _long ~/ long, height: o.height * _long ~/ long, interpolation: img.Interpolation.average);
    final rgba = o.convert(numChannels: 4, format: img.Format.uint8, alpha: 255).getBytes(order: img.ChannelOrder.rgba);
    return _grayOf((rgba, o.width, o.height));
  } catch (_) {
    return null;
  }
}

/// تدوير [q] أرباع مع عقارب الساعة.
GrayPage turnGray(GrayPage p, int q) {
  final (s, w, h) = p;
  q = ((q % 4) + 4) % 4;
  if (q == 0) return p;
  final nw = q == 2 ? w : h, nh = q == 2 ? h : w, out = Uint8List(w * h);
  for (var y = 0; y < nh; y++) {
    for (var x = 0; x < nw; x++) {
      final (sx, sy) = q == 1 ? (y, h - 1 - x) : q == 2 ? (w - 1 - x, h - 1 - y) : (w - 1 - y, x);
      out[y * nw + x] = s[sy * w + sx];
    }
  }
  return (out, nw, nh);
}

/// أكثر شريط فيه كتابة (ثلث الصفحة تقريباً) بعد تدويرها ← PNG.
Uint8List _band((GrayPage, int) a) {
  final (s, w, h) = turnGray(a.$1, a.$2);
  final n = math.max(1, h * 32 ~/ 100), sum = Int32List(h + 1);
  for (var y = 0; y < h; y++) {
    var c = 0;
    for (var x = w ~/ 10; x < w * 9 ~/ 10 - 2; x++) {
      if ((s[y * w + x] - s[y * w + x + 2]).abs() > 30) c++;
    }
    sum[y + 1] = sum[y] + c;
  }
  final lo = h * 4 ~/ 100, hi = math.max(lo, h * 96 ~/ 100 - n);
  var at = lo;
  for (var y = lo; y <= hi; y++) {
    if (y + n <= h && sum[y + n] - sum[y] > sum[at + n] - sum[at]) at = y;
  }
  final m = math.min(n, h - at);
  return Uint8List.fromList(img.encodePng(img.Image.fromBytes(width: w, height: m, bytes: Uint8List.fromList(Uint8List.sublistView(s, at * w, (at + m) * w)).buffer, numChannels: 1), level: 1));
}

/// الأسطر أفقية؟ (وإلا فالورقة على جنب، فتُجرّب الجهتان أولاً)
bool _level(GrayPage p) {
  final (s, w, h) = p;
  final rows = Float64List(h), cols = Float64List(w);
  for (var y = h ~/ 8; y < h * 7 ~/ 8 - 1; y++) {
    for (var x = w ~/ 8; x < w * 7 ~/ 8 - 1; x++) {
      final v = s[y * w + x];
      if ((v - s[y * w + x + 1]).abs() + (v - s[(y + 1) * w + x]).abs() > 30) {
        rows[y] += 1 / w;
        cols[x] += 1 / h;
      }
    }
  }
  double rough(Float64List a) {
    var t = 0.0;
    for (var i = a.length ~/ 8 + 1; i < a.length * 7 ~/ 8 - 1; i++) {
      t += (a[i] - a[i - 1]).abs();
    }
    return t / a.length;
  }

  return rough(rows) >= rough(cols);
}

final _mark = RegExp('[\u0640\u064B-\u0652\u200E\u200F]'), _word = RegExp(r'^[\u0621-\u064A]{3,}[.،:/)]*$'), _the = RegExp(r'^(ال|وال|بال|لل|كال)[\u0621-\u064A]{2,}');

/// كم كلمة عربية قُرئت بوضوح (ثقة 50 وأكثر): كل كلمة نقطة، وما فيه «ال» التعريف ثلاث.
/// الكتاب المعدول عشرات، والمقلوب صفر إلى أربع (القارئ يتوهم كلمات، لكن بثقة ضعيفة).
int arabicScore(List<OcrWord> words) {
  var n = 0;
  for (final w in words) {
    if (w.conf < 50) continue;
    final t = w.text.replaceAll(_mark, '');
    if (_word.hasMatch(t)) n += _the.hasMatch(t) ? 3 : 1;
  }
  return n;
}

/// كم ربع دورة مع عقارب الساعة تعدل الصورة؟ 0 = معدولة، أو لا كتابة كافية للحكم (لا يُخمَّن).
Future<int> uprightTurns(OcrEngine engine, Uint8List bytes) async {
  final g = await _gray(bytes);
  if (g == null || g.$2 < 120 || g.$3 < 120) return 0;
  Future<int> score(int q) async => arabicScore((await engine.recognize(await compute(_band, (g, q)), psm: 6, words: true)).words);
  final now = await score(0);
  if (now >= uprightScore) return 0;
  for (final q in await compute(_level, g) ? const [2, 1, 3] : const [1, 3, 2]) {
    final v = await score(q);
    if (v >= uprightScore && v >= now * 3 + 6) return q;
  }
  return 0;
}

// ───── التدوير نفسه ─────

/// الأصل قبل أي تدوير: أربع ضغطات ترجع الصورة نفسها بالضبط، ولا تنقص جودتها مع كل ضغطة.
final _origin = <String, (File, int)>{};

/// يدوّر صورة [quarter] أرباع مع عقارب الساعة إلى ملف مؤقت جديد (الملف نفسه لا يتغير).
Future<File> turnPage(File f, int quarter) async {
  final (src, had) = _origin[f.path] ?? (f, 0);
  final q = (((had + quarter) % 4) + 4) % 4;
  if (q == 0 && await src.exists()) return src;
  final (data, ext) = await turnBytes(await src.readAsBytes(), q, png: src.path.toLowerCase().endsWith('.png'));
  final out = File('${Directory.systemTemp.path}${Platform.pathSeparator}turn_${DateTime.now().microsecondsSinceEpoch}_$q$ext');
  await out.writeAsBytes(data, flush: true);
  if (_origin.length > 400) _origin.remove(_origin.keys.first);
  _origin[out.path] = (src, q);
  return out;
}

/// الصورة بعد تدويرها وصيغتها (.jpg أو .png).
Future<(Uint8List, String)> turnBytes(Uint8List bytes, int quarter, {bool png = false}) async {
  ui.Image? im;
  Uint8List? raw;
  var w = 0, h = 0;
  try {
    final codec = await ui.instantiateImageCodec(bytes);
    im = (await codec.getNextFrame()).image;
    codec.dispose();
    raw = (await im.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
    w = im.width;
    h = im.height;
  } catch (_) {
    raw = null; // يُفك بالطريقة الأخرى
  } finally {
    im?.dispose();
  }
  return (await compute(_turn, (raw ?? bytes, w, h, quarter, png)), png ? '.png' : '.jpg');
}

Uint8List _turn((Uint8List, int, int, int, bool) a) {
  final src = a.$2 == 0 ? img.bakeOrientation(img.decodeImage(a.$1) ?? (throw const FormatException('الصورة تالفة أو صيغتها غير مدعومة'))) : img.Image.fromBytes(width: a.$2, height: a.$3, bytes: a.$1.buffer, numChannels: 4);
  final q = ((a.$4 % 4) + 4) % 4, im = q == 0 ? src : img.copyRotate(src, angle: 90 * q);
  return Uint8List.fromList(a.$5 ? img.encodePng(im, level: 3) : img.encodeJpg(im, quality: 95));
}
