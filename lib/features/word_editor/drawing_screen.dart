import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import '../common/ui.dart' show OnBar;
import '../common/danger.dart';

/// خط مرسوم باليد.
class InkStroke {
  InkStroke(this.color, this.width, this.points);
  final Color color;
  final double width;
  final List<Offset> points;
}

/// ناتج الرسم: الصورة (PNG بخلفية شفافة) والخطوط لإعادة التعديل.
class DrawingResult {
  DrawingResult(this.png, this.strokes);
  final Uint8List png;
  final List<InkStroke> strokes;
}

const inkColors = [Color(0xFF000000), Color(0xFF1F3864), Color(0xFFC00000), Color(0xFF00B050), Color(0xFF0070C0), Color(0xFFFFC000), Color(0xFF7030A0), Color(0xFF808080)];

/// يمسح الخطوط التي تمر قرب [p] (الممحاة). يرجع عدد ما انمسح.
int eraseAt(List<InkStroke> strokes, Offset p, double radius) {
  final before = strokes.length;
  strokes.removeWhere((s) {
    for (var i = 0; i < s.points.length; i++) {
      if ((s.points[i] - p).distance <= radius + s.width / 2) return true;
      if (i > 0) {
        final a = s.points[i - 1], b = s.points[i];
        final ab = b - a;
        final len2 = ab.dx * ab.dx + ab.dy * ab.dy;
        if (len2 > 0) {
          final t = (((p - a).dx * ab.dx + (p - a).dy * ab.dy) / len2).clamp(0.0, 1.0);
          if ((a + ab * t - p).distance <= radius + s.width / 2) return true;
        }
      }
    }
    return false;
  });
  return before - strokes.length;
}

/// صورة الخطوط مقصوصة على حدودها بهامش، بدقة [scale].
Future<Uint8List?> renderStrokes(List<InkStroke> strokes, {double scale = 2}) async {
  if (strokes.isEmpty) return null;
  var l = double.infinity, t = double.infinity, r = -double.infinity, b = -double.infinity;
  for (final s in strokes) {
    for (final p in s.points) {
      l = p.dx - s.width < l ? p.dx - s.width : l;
      t = p.dy - s.width < t ? p.dy - s.width : t;
      r = p.dx + s.width > r ? p.dx + s.width : r;
      b = p.dy + s.width > b ? p.dy + s.width : b;
    }
  }
  const pad = 8.0;
  final w = ((r - l + pad * 2) * scale).ceil().clamp(1, 6000), h = ((b - t + pad * 2) * scale).ceil().clamp(1, 6000);
  final rec = ui.PictureRecorder();
  final c = Canvas(rec);
  c.scale(scale);
  c.translate(pad - l, pad - t);
  paintStrokes(c, strokes);
  final pic = rec.endRecording();
  final im = await pic.toImage(w, h);
  final data = await im.toByteData(format: ui.ImageByteFormat.png);
  im.dispose();
  return data?.buffer.asUint8List();
}

void paintStrokes(Canvas c, List<InkStroke> strokes) {
  for (final s in strokes) {
    final paint = Paint()
      ..color = s.color
      ..strokeWidth = s.width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    if (s.points.length == 1) {
      c.drawCircle(s.points.first, s.width / 2, paint..style = PaintingStyle.fill);
      continue;
    }
    final path = Path()..moveTo(s.points.first.dx, s.points.first.dy);
    for (final p in s.points.skip(1)) {
      path.lineTo(p.dx, p.dy);
    }
    c.drawPath(path, paint);
  }
}

class DrawingScreen extends StatefulWidget {
  const DrawingScreen({super.key, this.initial});
  final List<InkStroke>? initial;

  @override
  State<DrawingScreen> createState() => _DrawingScreenState();
}

class _DrawingScreenState extends State<DrawingScreen> {
  late final _strokes = <InkStroke>[...?widget.initial];
  final _undo = <List<InkStroke>>[];
  final _redo = <List<InkStroke>>[];
  Color _color = inkColors.first;
  double _width = 4;
  bool _eraser = false;
  InkStroke? _current;

  void _snap() {
    _undo.add([..._strokes]);
    if (_undo.length > 60) _undo.removeAt(0);
    _redo.clear();
  }

  void _start(Offset p) {
    _snap();
    setState(() {
      if (_eraser) {
        eraseAt(_strokes, p, _width * 2);
      } else {
        _current = InkStroke(_color, _width, [p]);
        _strokes.add(_current!);
      }
    });
  }

  void _move(Offset p) {
    setState(() {
      if (_eraser) {
        eraseAt(_strokes, p, _width * 2);
      } else {
        _current?.points.add(p);
      }
    });
  }

  Future<void> _done() async {
    final png = await renderStrokes(_strokes);
    if (!mounted) return;
    if (png == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('ارسم شيئاً أولاً')));
      return;
    }
    Navigator.pop(context, DrawingResult(png, [..._strokes]));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('الرسم'), actions: [
        OnBar(child: IconButton(
          key: const Key('draw_undo'),
          tooltip: 'تراجع',
          onPressed: _undo.isEmpty
              ? null
              : () => setState(() {
                    _redo.add([..._strokes]);
                    _strokes
                      ..clear()
                      ..addAll(_undo.removeLast());
                  }),
          icon: const Icon(Icons.undo_rounded),
        )),
        OnBar(child: IconButton(
          tooltip: 'إعادة',
          onPressed: _redo.isEmpty
              ? null
              : () => setState(() {
                    _undo.add([..._strokes]);
                    _strokes
                      ..clear()
                      ..addAll(_redo.removeLast());
                  }),
          icon: const Icon(Icons.redo_rounded),
        )),
        OnBar(child: IconButton(
          tooltip: 'مسح الكل',
          onPressed: _strokes.isEmpty
              ? null
              : () => askEditorDelete(context, 'الرسم كله', () {
                  _snap();
                  setState(_strokes.clear);
                }),
          icon: const DangerIcon(Icons.delete_sweep_rounded),
        )),
        IconButton(key: const Key('draw_done'), tooltip: 'إدراج في المستند', onPressed: _done, icon: const Icon(Icons.check_rounded)),
      ]),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
            ChoiceChip(key: const Key('draw_pen'), avatar: const Icon(Icons.edit_rounded, size: 18), label: const Text('قلم'), selected: !_eraser, onSelected: (_) => setState(() => _eraser = false)),
            ChoiceChip(key: const Key('draw_eraser'), avatar: const Icon(Icons.auto_fix_normal_rounded, size: 18), label: const Text('ممحاة'), selected: _eraser, onSelected: (_) => setState(() => _eraser = true)),
            for (final c in inkColors)
              InkWell(
                onTap: () => setState(() {
                  _color = c;
                  _eraser = false;
                }),
                child: Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(color: c, shape: BoxShape.circle, border: Border.all(color: _color == c && !_eraser ? cs.primary : cs.outlineVariant, width: _color == c && !_eraser ? 3 : 1)),
                ),
              ),
            SizedBox(
              width: 160,
              child: Slider(value: _width, min: 1, max: 20, divisions: 19, label: '${_width.round()}', onChanged: (v) => setState(() => _width = v)),
            ),
          ]),
        ),
        Expanded(
          child: Container(
            margin: const EdgeInsets.all(8),
            decoration: BoxDecoration(color: Colors.white, border: Border.all(color: cs.outlineVariant)),
            child: ClipRect(
              child: Listener(
                key: const Key('draw_canvas'),
                onPointerDown: (d) => _start(d.localPosition),
                onPointerMove: (d) => _move(d.localPosition),
                onPointerUp: (_) => _current = null,
                onPointerCancel: (_) => _current = null,
                child: CustomPaint(painter: _InkPainter(_strokes, _strokes.length, _current?.points.length ?? 0), size: Size.infinite),
              ),
            ),
          ),
        ),
      ]),
    );
  }
}

class _InkPainter extends CustomPainter {
  _InkPainter(this.strokes, this.n, this.m);
  final List<InkStroke> strokes;
  final int n, m;

  @override
  void paint(Canvas canvas, Size size) => paintStrokes(canvas, strokes);

  @override
  bool shouldRepaint(_InkPainter o) => true;
}
