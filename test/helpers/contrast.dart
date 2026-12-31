import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

double _lin(int v) {
  final x = v / 255;
  return x <= 0.03928 ? x / 12.92 : math.pow((x + 0.055) / 1.055, 2.4).toDouble();
}

final _tab = [for (var i = 0; i < 256; i++) _lin(i)];
double _lum(int r, int g, int b) => 0.2126 * _tab[r] + 0.7152 * _tab[g] + 0.0722 * _tab[b];
double _ratio(double a, double b) => (math.max(a, b) + 0.05) / (math.min(a, b) + 0.05);

/// كل كتابة وأيقونة ظاهرة تُقرأ فوق ما وراءها فعلاً (بكسلات الشاشة المرسومة، لا لون السمة):
/// الكتابة 3:1 على الأقل، والأيقونة 1.8:1، والمعطّل يبقى مرئياً (1.4:1).
Future<List<String>> contrastProblems(WidgetTester t, GlobalKey boundary) async {
  final rb = boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  late int w, h;
  final px = await t.runAsync(() async {
    final ui.Image im = await rb.toImage();
    w = im.width;
    h = im.height;
    final d = (await im.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
    im.dispose();
    return d;
  });
  final Uint8List p = px!;
  double at(int x, int y) {
    final i = (y * w + x) * 4;
    return _lum(p[i], p[i + 1], p[i + 2]);
  }

  final bad = <String>[];
  for (final e in find.byType(RichText).hitTestable().evaluate()) {
    final ro = e.renderObject;
    if (ro is! RenderParagraph || !ro.hasSize) continue;
    final s = ro.text.toPlainText().replaceAll(RegExp(r'[\uFFFC\s]+'), ' ').trim();
    if (s.isEmpty) continue;
    Color? c = ro.text.style?.color;
    if (c == null) {
      ro.text.visitChildren((x) {
        c ??= x.style?.color;
        return c == null;
      });
    }
    if (c == null || c!.a < 0.05) continue;
    // الأيقونة المقلوبة لاتجاه العربية: التحويل كله، لا نقطة الأصل وحدها
    final r = MatrixUtils.transformRect(ro.getTransformTo(null), Offset.zero & ro.size).inflate(1);
    // ما خرج عن الشاشة أو قُصّ في قائمة لا يُقاس
    if (r.left < 0 || r.top < 0 || r.right >= w || r.bottom >= h || r.width < 4 || r.height < 4) continue;
    var clipped = false, off = c!.a < 0.62;
    e.visitAncestorElements((a) {
      final x = a.widget, o = a.renderObject;
      if (o is RenderAbstractViewport && o is RenderBox && (o as RenderBox).hasSize) {
        final v = (o as RenderBox).localToGlobal(Offset.zero) & (o as RenderBox).size;
        if (!v.contains(r.topLeft) || !v.contains(r.bottomRight - const Offset(1, 1))) clipped = true;
      }
      if (x is ButtonStyleButton && x.onPressed == null || x is IconButton && x.onPressed == null || x is ListTile && !x.enabled || x is PopupMenuItem && !x.enabled || x is RawChip && !x.isEnabled || x is InputDecorator && !x.decoration.enabled) off = true;
      if (x is Opacity && x.opacity < 0.05 || x is AnimatedOpacity && x.opacity < 0.05) clipped = true; // مخفية
      if (x is Opacity && x.opacity < 0.8 || x is AnimatedOpacity && x.opacity < 0.8) off = true;
      return !clipped;
    });
    if (clipped) continue;
    final edge = <double>[];
    final x0 = r.left.floor(), x1 = r.right.ceil() - 1, y0 = r.top.floor(), y1 = r.bottom.ceil() - 1;
    for (var x = x0; x <= x1; x++) {
      edge
        ..add(at(x, y0))
        ..add(at(x, y1));
    }
    for (var y = y0; y <= y1; y++) {
      edge
        ..add(at(x0, y))
        ..add(at(x1, y));
    }
    edge.sort();
    final bg = edge[edge.length ~/ 2];
    var best = 1.0;
    for (var y = y0; y <= y1; y++) {
      for (var x = x0; x <= x1; x++) {
        final v = _ratio(at(x, y), bg);
        if (v > best) best = v;
      }
    }
    final fg = _lum((c!.r * 255).round(), (c!.g * 255).round(), (c!.b * 255).round()), want = _ratio(fg, bg);
    final icon = s.runes.length == 1 && s.runes.first >= 0xE000 && s.runes.first < 0x110000;
    final least = off ? 1.4 : (icon ? 1.8 : 3.0);
    // اللون المطلوب لا يكفي، والمرسوم فعلاً لا يكفي أيضاً (الحروف الرقيقة تبهت حوافها فلا يُحكم بها وحدها)
    if (want < least && best < least + 0.2 || off && best < least) {
      bad.add('«${icon ? 'أيقونة ${s.runes.first.toRadixString(16)}' : s.split(' ').take(6).join(' ')}»${off ? ' (معطّل)' : ''} ${want.toStringAsFixed(1)}/${best.toStringAsFixed(1)} عند ${r.center.dx.round()},${r.center.dy.round()}');
    }
  }
  return bad;
}
