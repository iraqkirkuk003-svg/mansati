import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;

import '../../core/edit/inpaint.dart';
import '../../core/file_kind.dart';
import '../common/output.dart';
import '../common/pick.dart';
import '../ids/scan_editor.dart';

class _EraseJob {
  _EraseJob(this.bytes, this.strokes, this.brush);
  final Uint8List bytes;
  final List<List<(double, double)>> strokes;
  final double brush;
}

Uint8List _erase(_EraseJob j) {
  final src = img.bakeOrientation(img.decodeImage(j.bytes)!);
  // نشتغل على نسخة معقولة الحجم حتى يكون سريع
  final work = src.width > 1800 ? img.copyResize(src, width: 1800) : src;
  final mask = maskFromStrokes(work.width, work.height, j.strokes, j.brush);
  final out = inpaint(work, mask);
  return Uint8List.fromList(img.encodePng(out));
}

Uint8List _adjust((Uint8List, double, double, int) a) {
  var im = img.bakeOrientation(img.decodeImage(a.$1)!);
  if (a.$4 % 4 != 0) im = img.copyRotate(im, angle: 90 * (a.$4 % 4));
  if (a.$2 != 1 || a.$3 != 1) im = img.adjustColor(im, brightness: a.$2, contrast: a.$3);
  return Uint8List.fromList(img.encodePng(im));
}

/// تعديل الصور: مسح كتابة أو أي شي بالفرشاة، قص وتعديل ميلان، تدوير، إضاءة وتباين.
class ImageEditScreen extends StatefulWidget {
  const ImageEditScreen({super.key});
  @override
  State<ImageEditScreen> createState() => _ImageEditScreenState();
}

class _ImageEditScreenState extends State<ImageEditScreen> {
  Uint8List? _img;
  String _name = 'صورة';
  final _history = <Uint8List>[];
  List<List<(double, double)>> _strokes = [];
  double _brush = 0.04;
  bool _busy = false;
  double _b = 1, _c = 1;

  Future<void> _pick() async {
    final f = await pickStoredFiles(context, kinds: {FileKind.image}, multiple: false, title: 'اختار صورة');
    if (f.isEmpty) return;
    final b = await File(f.first.path).readAsBytes();
    setState(() {
      _img = b;
      _name = baseName(f.first.name);
      _history.clear();
      _strokes = [];
    });
  }

  void _push(Uint8List next) {
    setState(() {
      _history.add(_img!);
      _img = next;
      _strokes = [];
    });
  }

  Future<void> _run(Future<Uint8List> Function() job) async {
    setState(() => _busy = true);
    try {
      _push(await job());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final im = _img;
    return Scaffold(
      appBar: AppBar(
        title: const Text('تعديل الصور'),
        actions: [
          if (im != null) ...[
            IconButton(
              tooltip: 'تراجع',
              icon: const Icon(Icons.undo_rounded),
              onPressed: _history.isEmpty ? null : () => setState(() => _img = _history.removeLast()),
            ),
            IconButton(
              tooltip: 'حفظ',
              icon: const Icon(Icons.save_rounded),
              onPressed: () => deliverOutputs(context, [('$_name (معدّلة).png', im)]),
            ),
          ],
        ],
      ),
      body: im == null
          ? Center(child: FilledButton.icon(icon: const Icon(Icons.image_rounded), label: const Text('اختار صورة'), onPressed: _pick))
          : Column(children: [
              const Padding(
                padding: EdgeInsets.all(6),
                child: Text('لوّن بإصبعك على الكتابة أو الشي الي تريد تمسحه، واضغط "امسح"'),
              ),
              Expanded(
                child: _Canvas(
                  image: im,
                  strokes: _strokes,
                  brush: _brush,
                  onChanged: (s) => setState(() => _strokes = s),
                ),
              ),
            ]),
      bottomNavigationBar: im == null
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  if (_busy) const LinearProgressIndicator(),
                  Row(children: [
                    const Text('الفرشاة'),
                    Expanded(child: Slider(min: 0.01, max: 0.15, value: _brush, onChanged: (v) => setState(() => _brush = v))),
                  ]),
                  Wrap(spacing: 6, runSpacing: 6, alignment: WrapAlignment.center, children: [
                    FilledButton.icon(
                      icon: const Icon(Icons.auto_fix_normal_rounded),
                      label: const Text('امسح'),
                      onPressed: _busy || _strokes.isEmpty ? null : () => _run(() => compute(_erase, _EraseJob(im, _strokes, _brush))),
                    ),
                    OutlinedButton(onPressed: _strokes.isEmpty ? null : () => setState(() => _strokes = []), child: const Text('شيل التلوين')),
                    FilledButton.tonalIcon(
                      icon: const Icon(Icons.crop_rounded),
                      label: const Text('قص'),
                      onPressed: _busy
                          ? null
                          : () async {
                              final out = await Navigator.push<Uint8List>(
                                context,
                                MaterialPageRoute(builder: (_) => ScanEditor(bytes: im, title: 'قص وتعديل الميلان')),
                              );
                              if (out != null) _push(out);
                            },
                    ),
                    FilledButton.tonalIcon(
                      icon: const Icon(Icons.rotate_right_rounded),
                      label: const Text('تدوير'),
                      onPressed: _busy ? null : () => _run(() => compute(_adjust, (im, 1.0, 1.0, 1))),
                    ),
                    FilledButton.tonalIcon(
                      icon: const Icon(Icons.tune_rounded),
                      label: const Text('إضاءة'),
                      onPressed: _busy
                          ? null
                          : () async {
                              final ok = await showDialog<bool>(
                                context: context,
                                builder: (ctx) => StatefulBuilder(
                                  builder: (ctx, setD) => AlertDialog(
                                    title: const Text('الإضاءة والتباين'),
                                    content: Column(mainAxisSize: MainAxisSize.min, children: [
                                      Slider(min: 0.5, max: 1.7, value: _b, onChanged: (v) => setD(() => _b = v)),
                                      Slider(min: 0.5, max: 1.8, value: _c, onChanged: (v) => setD(() => _c = v)),
                                    ]),
                                    actions: [FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('تطبيق'))],
                                  ),
                                ),
                              );
                              if (ok == true) await _run(() => compute(_adjust, (im, _b, _c, 0)));
                            },
                    ),
                  ]),
                ]),
              ),
            ),
    );
  }
}

class _Canvas extends StatelessWidget {
  const _Canvas({required this.image, required this.strokes, required this.brush, required this.onChanged});
  final Uint8List image;
  final List<List<(double, double)>> strokes;
  final double brush;
  final ValueChanged<List<List<(double, double)>>> onChanged;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Size>(
      future: decodeImageFromList(image).then((i) => Size(i.width.toDouble(), i.height.toDouble())),
      builder: (context, snap) {
        if (!snap.hasData) return const Center(child: CircularProgressIndicator());
        final isz = snap.data!;
        return LayoutBuilder(builder: (context, c) {
          final s = [c.maxWidth / isz.width, c.maxHeight / isz.height].reduce((a, b) => a < b ? a : b);
          final w = isz.width * s, h = isz.height * s;
          (double, double) norm(Offset p) => ((p.dx / w).clamp(0.0, 1.0), (p.dy / h).clamp(0.0, 1.0));
          return Center(
            child: SizedBox(
              width: w,
              height: h,
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: GestureDetector(
                  onPanStart: (d) => onChanged([...strokes, [norm(d.localPosition)]]),
                  onPanUpdate: (d) => onChanged([...strokes.sublist(0, strokes.length - 1), [...strokes.last, norm(d.localPosition)]]),
                  child: Stack(fit: StackFit.expand, children: [
                    Image.memory(image, fit: BoxFit.fill, gaplessPlayback: true),
                    CustomPaint(painter: _StrokePainter(strokes, brush * w)),
                  ]),
                ),
              ),
            ),
          );
        });
      },
    );
  }
}

class _StrokePainter extends CustomPainter {
  _StrokePainter(this.strokes, this.width);
  final List<List<(double, double)>> strokes;
  final double width;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.red.withValues(alpha: 0.45)
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    for (final s in strokes) {
      final path = Path();
      for (var i = 0; i < s.length; i++) {
        final p = Offset(s[i].$1 * size.width, s[i].$2 * size.height);
        i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
      }
      if (s.length == 1) path.lineTo(s[0].$1 * size.width + 0.1, s[0].$2 * size.height);
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _StrokePainter old) => true;
}
