import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/image/image_tools.dart';

/// مكان النص أو الشعار على الصورة.
enum MarkPlace { center, topRight, topLeft, bottomRight, bottomLeft, tiled }

extension MarkPlaceText on MarkPlace {
  String get label => switch (this) {
        MarkPlace.center => 'الوسط',
        MarkPlace.topRight => 'أعلى اليمين',
        MarkPlace.topLeft => 'أعلى اليسار',
        MarkPlace.bottomRight => 'أسفل اليمين',
        MarkPlace.bottomLeft => 'أسفل اليسار',
        MarkPlace.tiled => 'متكرر على كل الصورة (علامة مائية)',
      };
}

/// يضيف نصاً (يدعم العربية) و/أو شعاراً فوق الصورة. [sizePct] حجم النص أو الشعار نسبةً لعرض الصورة.
/// يرسم بمحرك Flutter نفسه (حتى تنكتب العربية صح) ويرجع الصورة بنفس صيغتها إن أمكن.
Future<Uint8List> addMark(
  Uint8List bytes, {
  String text = '',
  Uint8List? logo,
  MarkPlace place = MarkPlace.bottomRight,
  double opacity = 0.6,
  double sizePct = 6,
  int color = 0xFFFFFFFF,
}) async {
  // الصورة بالاتجاه الصحيح أولاً (صور الهاتف)
  final upright = await compute(previewOf, (bytes: bytes, side: 12000));
  final src = await _decodeUi(upright);
  final w = src.width.toDouble(), h = src.height.toDouble();
  final rec = ui.PictureRecorder();
  final c = ui.Canvas(rec);
  c.drawImage(src, ui.Offset.zero, ui.Paint());
  final pad = w * 0.03;
  final a = opacity.clamp(0.05, 1.0);

  Offset at(Size s) => switch (place) {
        MarkPlace.center || MarkPlace.tiled => Offset((w - s.width) / 2, (h - s.height) / 2),
        MarkPlace.topRight => Offset(w - s.width - pad, pad),
        MarkPlace.topLeft => Offset(pad, pad),
        MarkPlace.bottomRight => Offset(w - s.width - pad, h - s.height - pad),
        MarkPlace.bottomLeft => Offset(pad, h - s.height - pad),
      };

  if (logo != null) {
    final lg = await _decodeUi(await compute(previewOf, (bytes: logo, side: 4000)));
    final lw = w * sizePct.clamp(2, 60) / 100 * 2.5;
    final lh = lw * lg.height / lg.width;
    final paint = ui.Paint()..color = ui.Color.fromRGBO(255, 255, 255, a);
    void draw(Offset o) => c.drawImageRect(lg, ui.Rect.fromLTWH(0, 0, lg.width.toDouble(), lg.height.toDouble()),
        ui.Rect.fromLTWH(o.dx, o.dy, lw, lh), paint);
    if (place == MarkPlace.tiled) {
      for (var y = lh * 0.5; y < h; y += lh * 2.2) {
        for (var x = lw * 0.3; x < w; x += lw * 2) {
          draw(Offset(x, y));
        }
      }
    } else {
      draw(at(Size(lw, lh)));
    }
    lg.dispose();
  }

  if (text.trim().isNotEmpty) {
    final fs = math.max(8.0, w * sizePct.clamp(1, 30) / 100);
    final base = ui.Color(color);
    final tp = TextPainter(
      text: TextSpan(
        text: text.trim(),
        style: TextStyle(
          fontFamily: 'NotoNaskh',
          fontSize: fs,
          fontWeight: FontWeight.w700,
          color: base.withValues(alpha: a),
          shadows: [ui.Shadow(color: const ui.Color(0xFF000000).withValues(alpha: a * 0.5), blurRadius: fs * 0.08, offset: Offset(fs * 0.03, fs * 0.03))],
        ),
      ),
      textDirection: text.runes.any((r) => r >= 0x600 && r <= 0x6FF) ? TextDirection.rtl : TextDirection.ltr,
      textAlign: TextAlign.center,
    )..layout(maxWidth: place == MarkPlace.tiled ? w : w - pad * 2);
    if (place == MarkPlace.tiled) {
      // مائل ومتكرر على الصورة كلها
      c.save();
      c.translate(w / 2, h / 2);
      c.rotate(-math.pi / 6);
      final diag = math.sqrt(w * w + h * h);
      final stepX = tp.width + fs * 2, stepY = tp.height + fs * 2.5;
      for (var y = -diag / 2; y < diag / 2; y += stepY) {
        for (var x = -diag / 2; x < diag / 2; x += stepX) {
          tp.paint(c, Offset(x, y));
        }
      }
      c.restore();
    } else {
      tp.paint(c, at(tp.size));
    }
  }

  final pic = rec.endRecording();
  final out = await pic.toImage(src.width, src.height);
  final png = (await out.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
  src.dispose();
  out.dispose();
  final f = keepFormat(bytes);
  if (f == ImgFormat.png) return png;
  return compute(convertImage, (bytes: png, to: f, quality: 95));
}

Future<ui.Image> _decodeUi(Uint8List b) async {
  final codec = await ui.instantiateImageCodec(b);
  final fr = await codec.getNextFrame();
  codec.dispose();
  return fr.image;
}
