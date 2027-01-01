import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import '../common/ui.dart' show OnBar;
import '../common/danger.dart';

/// لوحة رسم التوقيع بالإصبع أو الفأرة. ترجع صورة PNG بخلفية شفافة (مقصوصة على حدود التوقيع).
class SignaturePadScreen extends StatefulWidget {
  const SignaturePadScreen({super.key});

  @override
  State<SignaturePadScreen> createState() => _SignaturePadScreenState();
}

class _SignaturePadScreenState extends State<SignaturePadScreen> {
  final List<List<Offset>> _strokes = [];
  Color _color = const Color(0xFF0D2A8A);
  double _width = 3.5;

  static const _colors = [(Color(0xFF0D2A8A), 'أزرق'), (Color(0xFF000000), 'أسود'), (Color(0xFF8B0000), 'أحمر غامق')];

  Future<Uint8List?> _export() async {
    final pts = _strokes.expand((s) => s).toList();
    if (pts.isEmpty) return null;
    var l = pts.first.dx, t = pts.first.dy, r = l, b = t;
    for (final p in pts) {
      if (p.dx < l) l = p.dx;
      if (p.dx > r) r = p.dx;
      if (p.dy < t) t = p.dy;
      if (p.dy > b) b = p.dy;
    }
    const pad = 8.0, scale = 3.0;
    final w = (r - l + pad * 2), h = (b - t + pad * 2);
    final rec = ui.PictureRecorder();
    final canvas = Canvas(rec)..scale(scale);
    canvas.translate(pad - l, pad - t);
    _SigPainter(_strokes, _color, _width).paint(canvas, Size(w, h));
    final image = await rec.endRecording().toImage((w * scale).ceil(), (h * scale).ceil());
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return data?.buffer.asUint8List();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('ارسم توقيعك'), actions: [
        OnBar(child: IconButton(
          key: const Key('sig_undo'),
          tooltip: 'تراجع عن آخر خط',
          onPressed: _strokes.isEmpty ? null : () => setState(() => _strokes.removeLast()),
          icon: const Icon(Icons.undo_rounded),
        )),
        OnBar(child: IconButton(
          key: const Key('sig_clear'),
          tooltip: 'مسح التوقيع كله',
          onPressed: _strokes.isEmpty ? null : () async {
            if (await confirmDanger(context, title: 'مسح التوقيع كله؟', yes: 'مسح') && mounted) setState(_strokes.clear);
          },
          icon: const DangerIcon(Icons.delete_outline_rounded),
        )),
      ]),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            for (final (c, l) in _colors)
              ChoiceChip(
                avatar: CircleAvatar(backgroundColor: c, radius: 8),
                label: Text(l),
                selected: _color == c,
                onSelected: (_) => setState(() => _color = c),
              ),
            const SizedBox(width: 8),
            const Text('السُّمك'),
            SizedBox(
              width: 160,
              child: Slider(min: 1.5, max: 7, value: _width, onChanged: (v) => setState(() => _width = v)),
            ),
          ]),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Container(
              key: const Key('sig_pad'),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: cs.outlineVariant),
              ),
              clipBehavior: Clip.antiAlias,
              child: GestureDetector(
                onPanStart: (d) => setState(() => _strokes.add([d.localPosition])),
                onPanUpdate: (d) => setState(() => _strokes.last.add(d.localPosition)),
                child: CustomPaint(painter: _SigPainter(_strokes, _color, _width), child: const SizedBox.expand()),
              ),
            ),
          ),
        ),
        Text('وقّع داخل المربع الأبيض. الخلفية تُحفظ شفافة.', style: TextStyle(color: cs.onSurfaceVariant)),
        Padding(
          padding: const EdgeInsets.all(16),
          child: SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              key: const Key('sig_done'),
              onPressed: _strokes.isEmpty
                  ? null
                  : () async {
                      final png = await _export();
                      if (context.mounted) Navigator.pop(context, png);
                    },
              icon: const Icon(Icons.check_rounded),
              label: const Text('استخدام التوقيع'),
            ),
          ),
        ),
      ]),
    );
  }
}

class _SigPainter extends CustomPainter {
  _SigPainter(this.strokes, this.color, this.width);
  final List<List<Offset>> strokes;
  final Color color;
  final double width;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    for (final s in strokes) {
      if (s.length == 1) {
        canvas.drawCircle(s.first, width / 2, p..style = PaintingStyle.fill);
        p.style = PaintingStyle.stroke;
        continue;
      }
      final path = Path()..moveTo(s.first.dx, s.first.dy);
      for (var i = 1; i < s.length; i++) {
        final a = s[i - 1], b = s[i];
        path.quadraticBezierTo(a.dx, a.dy, (a.dx + b.dx) / 2, (a.dy + b.dy) / 2);
      }
      path.lineTo(s.last.dx, s.last.dy);
      canvas.drawPath(path, p);
    }
  }

  @override
  bool shouldRepaint(covariant _SigPainter old) => true;
}
