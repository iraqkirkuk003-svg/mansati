import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nexa/core/image/cutout.dart';

/// عزل الخلفية على صور حقيقية بمخرجات النموذج الحقيقي (ci/tools/make_cutout_fixtures.py). النموذج نفسه يُشغَّل على
/// الجهاز في integration_test. الصور الناتجة تُرى بالعين.
void main() {
  final out = Directory('build/test_out/responsive')..createSync(recursive: true);
  test('مدخل النموذج بنفس أرقام التدريب', () {
    for (final (n, want, mid) in [('cat', <double>[0.884, 0.281, -0.007], 0.768), ('astronaut', <double>[0.311, -0.179, -0.118], -0.223)]) {
      final x = cutoutInput(File('test/fixtures/photos/$n.jpg').readAsBytesSync());
      const s = cutoutSide * cutoutSide;
      for (var c = 0; c < 3; c++) {
        final m = x.sublist(c * s, (c + 1) * s).reduce((a, b) => a + b) / s;
        // القسمة على أعلى لون في الصورة المصغّرة، وهو يختلف درجتين أو ثلاثاً حسب مرشّح التصغير (±0.04)
        expect(m, closeTo(want[c], 0.04), reason: '$n قناة $c');
      }
      var t = 0.0;
      for (var y = 100; y < 200; y++) {
        for (var z = 100; z < 200; z++) {
          t += x[y * cutoutSide + z];
        }
      }
      expect(t / 10000, closeTo(mid, 0.03), reason: n);
    }
  });

  test('القناع والتركيب: الشخص والقطة والكوب بلا خلفية', () {
    // نقاط داخل الشيء ونقاط خلفية (نسب من الصورة)
    const spots = {
      'astronaut': ([(0.45, 0.25), (0.45, 0.75), (0.3, 0.9)], [(0.05, 0.05), (0.9, 0.3), (0.97, 0.05)]),
      'cat': ([(0.5, 0.5), (0.6, 0.7)], [(0.03, 0.05), (0.97, 0.05)]),
      'coffee': ([(0.5, 0.4)], [(0.02, 0.02), (0.98, 0.03)]),
    };
    for (final MapEntry(key: n, value: (inside, outside)) in spots.entries) {
      final b = File('test/fixtures/photos/$n.jpg').readAsBytesSync(), raw = [for (final v in File('test/fixtures/cutout/$n.bin').readAsBytesSync()) v / 255];
      final sw = Stopwatch()..start();
      final m = cutoutMask((bytes: b, out: raw)), ms = sw.elapsedMilliseconds;
      final png = composeCutout((bytes: b, mask: m, replace: null, maxSide: 4000)), white = composeCutout((bytes: b, mask: m, replace: 0xFF2563EB, maxSide: 4000));
      debugPrint('$n: القناع $ms مللي ثانية، يبقى ${(m.share * 100).round()}%');
      final im = img.decodeImage(png)!, src = img.decodeImage(b)!;
      expect((im.width, im.height), (src.width, src.height));
      for (final (x, y) in inside) {
        expect(im.getPixel((x * im.width).round(), (y * im.height).round()).a, greaterThan(230), reason: '$n داخل $x,$y');
      }
      for (final (x, y) in outside) {
        expect(im.getPixel((x * im.width).round(), (y * im.height).round()).a, lessThan(20), reason: '$n خارج $x,$y');
      }
      // رقعة شطرنج تُظهر الحواف
      final show = img.Image(width: im.width, height: im.height);
      for (final p in show) {
        final c = ((p.x ~/ 16) + (p.y ~/ 16)).isEven ? 255 : 205;
        p.setRgb(c, c, c);
      }
      img.compositeImage(show, im);
      File('${out.path}/cut_$n.png').writeAsBytesSync(img.encodePng(show));
      File('${out.path}/cut_${n}_b.jpg').writeAsBytesSync(white);
    }
  });
}
