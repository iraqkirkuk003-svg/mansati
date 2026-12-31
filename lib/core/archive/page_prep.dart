import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

/// صور الكتاب للقراءة: أعلى الصفحة مكبّر (الترويسة والعدد والتاريخ وهامش الوارد والموضوع)، ثم الصفحة كلها مصغّرة (المرفقات).
/// معاً ثلث حجم صورة الصفحة الواحدة السابقة، فالرفع أسرع على النت الضعيف، وخط اليد أوضح.
/// الفك والتصغير بمفكك الجهاز نفسه (جزء من الثانية بدل ثوانٍ لصورة كاميرا).
Future<List<Uint8List>> aiPages(Uint8List bytes) async {
  ui.Image? im;
  try {
    final buf = await ui.ImmutableBuffer.fromUint8List(bytes);
    final codec = await ui.instantiateImageCodecWithSize(buf, getTargetSize: (w, h) {
      final k = _long / (w > h ? w : h);
      return k >= 1 ? ui.TargetImageSize(width: w, height: h) : ui.TargetImageSize(width: (w * k).round(), height: (h * k).round());
    });
    im = (await codec.getNextFrame()).image;
    codec.dispose();
    final raw = (await im.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
    return await compute(_cut, (raw, im.width, im.height));
  } catch (_) {
    return await compute(_slow, bytes); // صيغة لا يفكها الجهاز (تيف مثلاً)
  } finally {
    im?.dispose();
  }
}

const _long = 2200;

List<Uint8List> _slow(Uint8List bytes) {
  final d = img.decodeImage(bytes);
  if (d == null) return [bytes];
  var o = img.bakeOrientation(d);
  final long = o.width > o.height ? o.width : o.height;
  if (long > _long) o = img.copyResize(o, width: o.width * _long ~/ long, height: o.height * _long ~/ long, interpolation: img.Interpolation.average);
  return _parts(o);
}

List<Uint8List> _cut((Uint8List, int, int) x) => _parts(img.Image.fromBytes(width: x.$2, height: x.$3, bytes: x.$1.buffer, numChannels: 4));

List<Uint8List> _parts(img.Image o) {
  Uint8List jpg(img.Image i, int q) => Uint8List.fromList(img.encodeJpg(i, quality: q));
  // صورة عرضية: قد تكون الورقة مصوّرة على جنب، فلا يُعرف أعلاها
  if (o.width >= o.height) return [jpg(o.width > 1800 ? img.copyResize(o, width: 1800, interpolation: img.Interpolation.average) : o, 82)];
  final top = img.copyCrop(o, x: 0, y: 0, width: o.width, height: o.height * 52 ~/ 100);
  final page = o.height > 1100 ? img.copyResize(o, height: 1100, interpolation: img.Interpolation.average) : o;
  return [jpg(top, 82), jpg(page, 70)];
}
