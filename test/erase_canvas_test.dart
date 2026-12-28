import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nexa/features/image_edit/image_edit_screen.dart';

/// لوحة الماسح: إصبع يلوّن بالمكان الصحيح، وإصبعين يكبّرون بدون ما يلوّنون، والتلوين بعد التكبير
/// ينحسب بمكانه الصحيح بالصورة.
void main() {
  testWidgets('إصبع يلوّن، إصبعين يكبّرون، والإحداثيات صحيحة بعد التكبير', (t) async {
    await t.binding.setSurfaceSize(const Size(400, 400));
    final png = Uint8List.fromList(img.encodePng(img.Image(width: 400, height: 400)));
    var strokes = <List<(double, double)>>[];
    final zoom = TransformationController();
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(
          builder: (ctx, set) => EraseCanvas(
            image: png,
            strokes: strokes,
            brush: 0.05,
            move: false,
            zoom: zoom,
            onChanged: (s) => set(() => strokes = s),
          ),
        ),
      ),
    ));
    for (var i = 0; i < 10; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await t.pump();
    }
    final box = t.getRect(find.byKey(const Key('erase_canvas')));
    // إصبع واحد: خط من الربع إلى النص
    final g = await t.startGesture(box.topLeft + Offset(box.width * 0.25, box.height * 0.5));
    await t.pump();
    for (var k = 1; k <= 5; k++) {
      await g.moveTo(box.topLeft + Offset(box.width * (0.25 + 0.05 * k), box.height * 0.5));
      await t.pump();
    }
    await g.up();
    await t.pump();
    expect(strokes.length, 1);
    expect(strokes.single.first.$1, closeTo(0.25, 0.03));
    expect(strokes.single.last.$1, closeTo(0.5, 0.03));
    expect(strokes.single.last.$2, closeTo(0.5, 0.03));

    // إصبعين: تكبير ×2 حول النص، وما ينضاف خط
    final c = box.center;
    final a1 = await t.startGesture(c + const Offset(-40, 0), pointer: 7);
    final a2 = await t.startGesture(c + const Offset(40, 0), pointer: 8);
    await t.pump();
    for (var k = 1; k <= 8; k++) {
      await a1.moveTo(c + Offset(-40.0 - 5 * k, 0));
      await a2.moveTo(c + Offset(40.0 + 5 * k, 0));
      await t.pump();
    }
    await a1.up();
    await a2.up();
    await t.pump();
    expect(zoom.value.getMaxScaleOnAxis(), greaterThan(1.6));
    // ignore: avoid_print
    print('DIAG strokes=${strokes.map((x) => '${x.length}:${x.first}').toList()} scale=${zoom.value.getMaxScaleOnAxis()}');
    expect(strokes.length, 1, reason: 'التكبير ما يلوّن');

    // نقطة بنص الشاشة بعد التكبير = نفس نص الصورة تقريباً
    final d = await t.startGesture(c);
    await t.pump();
    await d.moveTo(c + const Offset(2, 0));
    await t.pump();
    await d.up();
    await t.pump();
    expect(strokes.length, 2);
    expect(strokes.last.first.$1, closeTo(0.5, 0.04));
    expect(strokes.last.first.$2, closeTo(0.5, 0.04));
    await t.binding.setSurfaceSize(null);
  });
}
