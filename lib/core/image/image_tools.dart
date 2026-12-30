import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// أدوات الصور (كلها على الجهاز بدون إنترنت): تحويل الصيغة، تغيير الحجم، الضغط، التدوير والقلب،
/// الألوان والوضوح، إزالة الخلفية الموحّدة، الدمج، تحسين الوضوح، ومعلومات الصورة.
/// كل دالة تأخذ بايتات وترجع بايتات، حتى تشتغل بخيط منفصل ([compute]) وما تعلّق الشاشة.

/// الصيغ التي يحفظ بها البرنامج. WEBP و HEIC تُقرأ فقط (ما يتوفر لهن حفظ على الجهاز).
enum ImgFormat { jpg, png, bmp, tiff, gif }

extension ImgFormatText on ImgFormat {
  String get ext => switch (this) {
        ImgFormat.jpg => 'jpg',
        ImgFormat.png => 'png',
        ImgFormat.bmp => 'bmp',
        ImgFormat.tiff => 'tiff',
        ImgFormat.gif => 'gif',
      };
  String get label => ext.toUpperCase();
}

/// خطأ مفهوم للمستخدم (صورة ما تنقرأ…).
class ImageToolError implements Exception {
  const ImageToolError(this.message);
  final String message;
  @override
  String toString() => message;
}

img.Image _decode(Uint8List bytes) {
  final d = img.decodeImage(bytes);
  if (d == null) throw const ImageToolError('تعذّرت قراءة الصورة: الصيغة غير مدعومة أو الملف تالف');
  return img.bakeOrientation(d);
}

/// الصورة مفكوكة واتجاهها صحيح.
img.Image decodeUpright(Uint8List bytes) => _decode(bytes);

/// صيغة الملف من محتواه (مو من اسمه).
ImgFormat? formatOf(Uint8List bytes) => switch (img.findFormatForData(bytes)) {
      img.ImageFormat.jpg => ImgFormat.jpg,
      img.ImageFormat.png => ImgFormat.png,
      img.ImageFormat.bmp => ImgFormat.bmp,
      img.ImageFormat.tiff => ImgFormat.tiff,
      img.ImageFormat.gif => ImgFormat.gif,
      _ => null,
    };

Uint8List encodeAs(img.Image im, ImgFormat f, {int quality = 92}) => switch (f) {
      ImgFormat.jpg => img.encodeJpg(_flatten(im), quality: quality.clamp(1, 100)),
      ImgFormat.png => img.encodePng(im, level: 6),
      ImgFormat.bmp => img.encodeBmp(im),
      ImgFormat.tiff => img.encodeTiff(im),
      ImgFormat.gif => img.encodeGif(im),
    };

/// JPG ما بيه شفافية: الشفاف يصير أبيض (مو أسود).
img.Image _flatten(img.Image im) {
  if (!im.hasAlpha) return im;
  final out = img.Image(width: im.width, height: im.height);
  img.fill(out, color: img.ColorRgb8(255, 255, 255));
  img.compositeImage(out, im);
  return out;
}

/// اسم الناتج بنفس الاسم وامتداد الصيغة الجديدة، مع لاحقة اختيارية.
String outName(String name, ImgFormat f, [String suffix = '']) {
  final i = name.lastIndexOf('.');
  final base = i > 0 ? name.substring(0, i) : name;
  return '$base${suffix.isEmpty ? '' : ' - $suffix'}.${f.ext}';
}

/// صيغة الحفظ: نفس صيغة الأصل إذا يتوفر حفظها، وإلا PNG (للشفاف) أو JPG.
ImgFormat keepFormat(Uint8List bytes, {bool alpha = false}) => formatOf(bytes) ?? (alpha ? ImgFormat.png : ImgFormat.jpg);

// ── ١) تحويل الصيغة ──
Uint8List convertImage(({Uint8List bytes, ImgFormat to, int quality}) a) => encodeAs(_decode(a.bytes), a.to, quality: a.quality);

// ── ٢) تغيير الحجم والأبعاد ──
/// [percent] (مثلاً 50) أو [width]/[height] بالبكسل. مع [keepRatio] يكفي بُعد واحد والثاني يُحسب.
Uint8List resizeImage(({Uint8List bytes, int? width, int? height, double? percent, bool keepRatio}) a) {
  final im = _decode(a.bytes);
  int? w = a.width, h = a.height;
  if (a.percent != null) {
    final p = a.percent! / 100;
    w = math.max(1, (im.width * p).round());
    h = math.max(1, (im.height * p).round());
  } else if (a.keepRatio) {
    if (w != null && h != null) {
      // يملي الإطار بدون تمطيط
      final k = math.min(w / im.width, h / im.height);
      w = math.max(1, (im.width * k).round());
      h = math.max(1, (im.height * k).round());
    } else if (w != null) {
      h = math.max(1, (im.height * w / im.width).round());
    } else if (h != null) {
      w = math.max(1, (im.width * h / im.height).round());
    }
  }
  if (w == null || h == null || w < 1 || h < 1) throw const ImageToolError('اكتب العرض أو الارتفاع أو النسبة');
  if (w > 20000 || h > 20000) throw const ImageToolError('الأبعاد كبيرة جداً (الحد 20000 بكسل)');
  final out = img.copyResize(im, width: w, height: h, interpolation: (w * h < im.width * im.height) ? img.Interpolation.average : img.Interpolation.cubic);
  return encodeAs(out, keepFormat(a.bytes, alpha: im.hasAlpha));
}

// ── ٣) الضغط ──
/// يحفظ JPG بجودة [quality]، ويصغّر أطول ضلع إلى [maxSide] إذا كان أكبر (0 = بدون تصغير).
Uint8List compressImage(({Uint8List bytes, int quality, int maxSide}) a) {
  var im = _decode(a.bytes);
  if (a.maxSide > 0 && math.max(im.width, im.height) > a.maxSide) {
    im = im.width >= im.height
        ? img.copyResize(im, width: a.maxSide, interpolation: img.Interpolation.average)
        : img.copyResize(im, height: a.maxSide, interpolation: img.Interpolation.average);
  }
  return img.encodeJpg(_flatten(im), quality: a.quality.clamp(5, 100));
}

// ── ٤) التدوير والقلب ──
/// [quarters] ربع دورة باتجاه عقارب الساعة (0..3).
Uint8List transformImage(({Uint8List bytes, int quarters, bool flipH, bool flipV}) a) {
  var im = _decode(a.bytes);
  final q = ((a.quarters % 4) + 4) % 4;
  if (q != 0) im = img.copyRotate(im, angle: q * 90);
  if (a.flipH) im = img.flipHorizontal(im);
  if (a.flipV) im = img.flipVertical(im);
  return encodeAs(im, keepFormat(a.bytes, alpha: im.hasAlpha));
}

// ── ٥) الألوان والإضاءة والوضوح ──
/// القيم 1 = بدون تغيير. [sharpness] من 0 (بدون) إلى 1 (حدّة قوية).
Uint8List adjustImage(({Uint8List bytes, double brightness, double contrast, double saturation, double sharpness}) a) {
  var im = _decode(a.bytes);
  if (a.brightness != 1 || a.contrast != 1 || a.saturation != 1) {
    im = img.adjustColor(im, brightness: a.brightness, contrast: a.contrast, saturation: a.saturation);
  }
  if (a.sharpness > 0) im = _sharpen(im, a.sharpness.clamp(0, 1).toDouble());
  return encodeAs(im, keepFormat(a.bytes, alpha: im.hasAlpha));
}

img.Image _sharpen(img.Image im, double amount) =>
    img.convolution(im, filter: const [0, -1, 0, -1, 5, -1, 0, -1, 0], div: 1, offset: 0, amount: amount);

// ── ٦) إزالة الخلفية الموحّدة ──
/// تزيل الخلفية المتصلة بحواف الصورة إذا كانت بلون واحد تقريباً (مثل صور المستمسكات والمنتجات على خلفية سادة).
/// [tolerance] 0..100 (كم يسمح باختلاف اللون). [replace] = لون جديد (ARGB) أو null للشفافية (PNG).
/// ترجع الصورة ونسبة ما أُزيل (0..1) حتى تنبّه إذا الخلفية مو موحّدة.
(Uint8List, double) removeBackground(({Uint8List bytes, int tolerance, int? replace}) a) {
  final im = _decode(a.bytes).convert(numChannels: 4);
  final w = im.width, h = im.height;
  // لون الخلفية = الوسيط لألوان الحواف
  final border = <int>[];
  void take(int x, int y) {
    final p = im.getPixel(x, y);
    border.add((p.r.toInt() << 16) | (p.g.toInt() << 8) | p.b.toInt());
  }

  for (var x = 0; x < w; x += math.max(1, w ~/ 200)) {
    take(x, 0);
    take(x, h - 1);
  }
  for (var y = 0; y < h; y += math.max(1, h ~/ 200)) {
    take(0, y);
    take(w - 1, y);
  }
  int med(int shift) {
    final v = [for (final c in border) (c >> shift) & 0xFF]..sort();
    return v[v.length ~/ 2];
  }

  final br = med(16), bg = med(8), bb = med(0);
  final tol = 8 + a.tolerance.clamp(0, 100) * 1.6; // مسافة لونية
  final tol2 = tol * tol;
  bool near(int x, int y) {
    final p = im.getPixel(x, y);
    final dr = p.r - br, dg = p.g - bg, db = p.b - bb;
    return dr * dr + dg * dg + db * db <= tol2;
  }

  final mask = Uint8List(w * h); // 1 = خلفية
  final stack = <int>[];
  void seed(int x, int y) {
    final i = y * w + x;
    if (mask[i] == 0 && near(x, y)) {
      mask[i] = 1;
      stack.add(i);
    }
  }

  for (var x = 0; x < w; x++) {
    seed(x, 0);
    seed(x, h - 1);
  }
  for (var y = 0; y < h; y++) {
    seed(0, y);
    seed(w - 1, y);
  }
  while (stack.isNotEmpty) {
    final i = stack.removeLast();
    final x = i % w, y = i ~/ w;
    if (x > 0) seed(x - 1, y);
    if (x < w - 1) seed(x + 1, y);
    if (y > 0) seed(x, y - 1);
    if (y < h - 1) seed(x, y + 1);
  }
  var removed = 0;
  final rep = a.replace;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      if (mask[y * w + x] == 0) continue;
      removed++;
      if (rep == null) {
        im.setPixelRgba(x, y, 0, 0, 0, 0);
      } else {
        im.setPixelRgba(x, y, (rep >> 16) & 0xFF, (rep >> 8) & 0xFF, rep & 0xFF, 255);
      }
    }
  }
  final out = rep == null ? img.encodePng(im) : img.encodeJpg(_flatten(im), quality: 95);
  return (out, removed / (w * h));
}

// ── ٧) دمج عدة صور ──
enum MergeLayout { horizontal, vertical, grid }

/// يدمج الصور بصورة واحدة: جنب بعض (بنفس الارتفاع)، فوق بعض (بنفس العرض)، أو شبكة. [gap] فراغ بالبكسل.
Uint8List mergeImages(({List<Uint8List> images, MergeLayout layout, int gap, int background}) a) {
  if (a.images.length < 2) throw const ImageToolError('اختر صورتين أو أكثر للدمج');
  final ims = [for (final b in a.images) _decode(b)];
  final gap = a.gap.clamp(0, 200);
  final bgc = img.ColorRgb8((a.background >> 16) & 0xFF, (a.background >> 8) & 0xFF, a.background & 0xFF);
  img.Image canvas;
  switch (a.layout) {
    case MergeLayout.horizontal:
      final hh = math.min(ims.map((e) => e.height).reduce(math.max), 6000);
      final parts = [for (final e in ims) img.copyResize(e, height: hh, interpolation: img.Interpolation.average)];
      final ww = parts.fold<int>(0, (s, e) => s + e.width) + gap * (parts.length - 1);
      if (ww > 30000) throw const ImageToolError('الصورة المدموجة عريضة جداً: اختر عدداً أقل أو استخدم «فوق بعض»');
      canvas = img.Image(width: ww, height: hh);
      img.fill(canvas, color: bgc);
      var x = 0;
      for (final p in parts) {
        img.compositeImage(canvas, p, dstX: x, dstY: 0);
        x += p.width + gap;
      }
    case MergeLayout.vertical:
      final ww = math.min(ims.map((e) => e.width).reduce(math.max), 6000);
      final parts = [for (final e in ims) img.copyResize(e, width: ww, interpolation: img.Interpolation.average)];
      final hh = parts.fold<int>(0, (s, e) => s + e.height) + gap * (parts.length - 1);
      if (hh > 30000) throw const ImageToolError('الصورة المدموجة طويلة جداً: اختر عدداً أقل أو استخدم «شبكة»');
      canvas = img.Image(width: ww, height: hh);
      img.fill(canvas, color: bgc);
      var y = 0;
      for (final p in parts) {
        img.compositeImage(canvas, p, dstX: 0, dstY: y);
        y += p.height + gap;
      }
    case MergeLayout.grid:
      final cols = math.sqrt(ims.length).ceil();
      final rows = (ims.length / cols).ceil();
      final cell = math.min(ims.map((e) => math.max(e.width, e.height)).reduce(math.max), 2000);
      canvas = img.Image(width: cols * cell + gap * (cols - 1), height: rows * cell + gap * (rows - 1));
      img.fill(canvas, color: bgc);
      for (var i = 0; i < ims.length; i++) {
        final e = ims[i];
        final k = cell / math.max(e.width, e.height);
        final p = img.copyResize(e, width: math.max(1, (e.width * k).round()), height: math.max(1, (e.height * k).round()), interpolation: img.Interpolation.average);
        final cx = (i % cols) * (cell + gap) + (cell - p.width) ~/ 2;
        final cy = (i ~/ cols) * (cell + gap) + (cell - p.height) ~/ 2;
        img.compositeImage(canvas, p, dstX: cx, dstY: cy);
      }
  }
  return img.encodeJpg(canvas, quality: 92);
}

// ── ٨) تحسين الوضوح ──
/// تكبير ×[scale] (2 افتراضياً) بتنعيم عالي الجودة، ثم إزالة تشويش خفيفة وحدّة. الحد 8000 بكسل لأطول ضلع.
/// (تحسين على الجهاز، وليس إعادة رسم بالذكاء الاصطناعي.)
Uint8List enhanceImage(({Uint8List bytes, double scale}) a) {
  var im = _decode(a.bytes);
  final s = a.scale.clamp(1, 4).toDouble();
  final big = math.max(im.width, im.height) * s;
  final k = big > 8000 ? 8000 / math.max(im.width, im.height) : s;
  if (k > 1.01) {
    im = img.copyResize(im, width: (im.width * k).round(), height: (im.height * k).round(), interpolation: img.Interpolation.cubic);
  }
  im = img.gaussianBlur(im, radius: 1);
  im = _sharpen(im, 0.9);
  im = img.adjustColor(im, contrast: 1.06);
  return encodeAs(im, keepFormat(a.bytes, alpha: im.hasAlpha));
}

// ── ٩) معلومات الصورة ──
class ImageInfoData {
  const ImageInfoData({required this.format, required this.width, required this.height, required this.bytes, required this.hasAlpha, this.camera, this.taken});
  final String format;
  final int width, height, bytes;
  final bool hasAlpha;
  final String? camera, taken;
  double get megapixels => width * height / 1e6;
  String get ratio {
    int g(int a, int b) => b == 0 ? a : g(b, a % b);
    final d = g(width, height);
    return '${width ~/ d}:${height ~/ d}';
  }
}

ImageInfoData imageInfo(Uint8List bytes) {
  final d = img.decodeImage(bytes);
  if (d == null) throw const ImageToolError('تعذّرت قراءة الصورة: الصيغة غير مدعومة أو الملف تالف');
  final f = img.findFormatForData(bytes);
  String? camera, taken;
  try {
    final ifd = d.exif.imageIfd;
    final make = ifd['Make']?.toString().trim() ?? '';
    final model = ifd['Model']?.toString().trim() ?? '';
    camera = [make, model].where((x) => x.isNotEmpty).join(' ');
    if (camera.isEmpty) camera = null;
    taken = (d.exif.exifIfd['DateTimeOriginal'] ?? ifd['DateTime'])?.toString().trim();
    if (taken != null && taken.isEmpty) taken = null;
  } catch (_) {}
  // الاتجاه المخزّن بالصورة (صورة الهاتف بالطول تنعرض بالطول)
  final o = img.bakeOrientation(d);
  return ImageInfoData(
    format: f == img.ImageFormat.invalid ? 'غير معروفة' : f.name.toUpperCase(),
    width: o.width,
    height: o.height,
    bytes: bytes.length,
    hasAlpha: d.hasAlpha,
    camera: camera,
    taken: taken,
  );
}

/// يجهّز الصورة للمعاينة السريعة (أطول ضلع [side]) بصيغة PNG.
Uint8List previewOf(({Uint8List bytes, int side}) a) {
  var im = _decode(a.bytes);
  if (math.max(im.width, im.height) > a.side) {
    im = im.width >= im.height ? img.copyResize(im, width: a.side) : img.copyResize(im, height: a.side);
  }
  return img.encodePng(im, level: 1);
}
