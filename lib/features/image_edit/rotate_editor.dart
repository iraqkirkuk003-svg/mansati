import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;

import '../../core/edit/rotate.dart';
import '../../core/errors.dart';
import 'image_edit_screen.dart' show imageSizeOf;

/// الصورة ← (الصورة بعد تدوير 90 [quarter] مرة) ← ميلانها المقترح.
double _skewJob((Uint8List, int) a) {
  var im = img.bakeOrientation(img.decodeImage(a.$1)!);
  final q = ((a.$2 % 4) + 4) % 4;
  if (q != 0) im = img.copyRotate(im, angle: 90 * q);
  return detectSkew(im);
}

Uint8List _applyJob((Uint8List, int, double, bool) a) {
  final im = img.bakeOrientation(img.decodeImage(a.$1)!);
  return Uint8List.fromList(img.encodePng(rotateImage(im, a.$2, a.$3, crop: a.$4)));
}

/// للاختبار: نفس التطبيق بدون خيط ثاني.
Uint8List rotateBytesForTest(Uint8List bytes, int quarter, double deg, {bool crop = false}) => _applyJob((bytes, quarter, deg, crop));

/// تدوير دقيق بنفس صفحة تعديل الصور (طلب عباس: مو صفحة ثانية): 90 درجة يمين/يسار، وميلان بدقة
/// عُشر درجة (سحب أو أزرار)، وتعديل تلقائي حسب أسطر الكتابة، وشبكة، وقص الزوايا الفارغة (اختياري).
/// [onDone]: الصورة الجديدة، أو null = إلغاء.
class RotateTool extends StatefulWidget {
  const RotateTool({super.key, required this.bytes, required this.onDone});
  final Uint8List bytes;
  final ValueChanged<Uint8List?> onDone;

  @override
  State<RotateTool> createState() => _RotateToolState();
}

class _RotateToolState extends State<RotateTool> {
  int _quarter = 0;
  double _fine = 0;
  bool _crop = false;
  bool _grid = true;
  bool _busy = false;

  static const maxFine = 45.0;

  void _setFine(double v) => setState(() => _fine = (v.clamp(-maxFine, maxFine) * 10).round() / 10);

  String _fmt(double v) => '${v > 0 ? '+' : ''}${v.toStringAsFixed(1)}°';

  Future<void> _auto() async {
    setState(() => _busy = true);
    try {
      final d = await compute(_skewJob, (widget.bytes, _quarter));
      if (!mounted) return;
      _setFine(d);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(d == 0 ? 'الصورة مستقيمة (لا يوجد ميلان واضح)' : 'عُدّلت حسب أسطر الكتابة: ${_fmt(_fine)}. ويمكنك ضبطها أكثر بالأزرار.')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذّر التعديل التلقائي: ${friendlyError(e)}')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _apply() async {
    if (_quarter % 4 == 0 && _fine == 0) {
      widget.onDone(null);
      return;
    }
    setState(() => _busy = true);
    try {
      final out = await compute(_applyJob, (widget.bytes, _quarter, _fine, _crop));
      if (mounted) widget.onDone(out);
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذّر التدوير: ${friendlyError(e)}')));
      }
    }
  }

  Widget _step(String key, String label, double d) => OutlinedButton(
        key: Key(key),
        style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 10), minimumSize: const Size(52, 40)),
        onPressed: _busy ? null : () => _setFine(_fine + d),
        child: Text(label, textDirection: TextDirection.ltr),
      );

  @override
  Widget build(BuildContext context) {
    final q = ((_quarter % 4) + 4) % 4;
    return Column(children: [
      if (_busy) const LinearProgressIndicator(),
      Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
        child: Row(children: [
          const Expanded(child: Text('تدوير دقيق: طابق أسطر الكتابة مع الشبكة، أو اضغط «تعديل تلقائي».')),
          IconButton(
            key: const Key('rot_grid'),
            tooltip: _grid ? 'إخفاء الشبكة' : 'إظهار الشبكة',
            icon: Icon(_grid ? Icons.grid_on_rounded : Icons.grid_off_rounded),
            onPressed: () => setState(() => _grid = !_grid),
          ),
        ]),
      ),
      Expanded(
        child: FutureBuilder<Size>(
          future: imageSizeOf(widget.bytes),
          builder: (context, snap) {
            if (!snap.hasData) return const Center(child: CircularProgressIndicator());
            final w = snap.data!.width, h = snap.data!.height;
            return LayoutBuilder(builder: (context, c) {
              final total = (q * 90 + _fine) * math.pi / 180;
              final cs = math.cos(total).abs(), sn = math.sin(total).abs();
              final bw = w * cs + h * sn, bh = w * sn + h * cs;
              const pad = 12.0;
              final s = math.min((c.maxWidth - pad * 2) / bw, (c.maxHeight - pad * 2) / bh);
              // بعد تدوير 90: أبعاد الصورة (للقص)
              final qw = q.isOdd ? h : w, qh = q.isOdd ? w : h;
              final (cw, ch) = innerCropSize(qw, qh, _fine);
              return ClipRect(
                child: Stack(alignment: Alignment.center, children: [
                  SizedBox(
                    width: w * s,
                    height: h * s,
                    child: Transform.rotate(
                      angle: total,
                      child: Image.memory(widget.bytes,
                          key: const Key('rot_preview'),
                          fit: BoxFit.fill,
                          gaplessPlayback: true,
                          cacheWidth: (w * s * MediaQuery.devicePixelRatioOf(context)).round().clamp(1, 4096)),
                    ),
                  ),
                  if (_crop) IgnorePointer(child: CustomPaint(size: Size(c.maxWidth, c.maxHeight), painter: _CropPainter(Size(cw * s, ch * s)))),
                  if (_grid) IgnorePointer(child: CustomPaint(size: Size(c.maxWidth, c.maxHeight), painter: _GridPainter(Theme.of(context).colorScheme.primary))),
                ]),
              );
            });
          },
        ),
      ),
      SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Wrap(spacing: 6, runSpacing: 6, alignment: WrapAlignment.center, children: [
              FilledButton.tonalIcon(
                key: const Key('rot_left'),
                icon: const Icon(Icons.rotate_left_rounded),
                label: const Text('٩٠° يسار'),
                onPressed: _busy ? null : () => setState(() => _quarter--),
              ),
              FilledButton.tonalIcon(
                key: const Key('rot_right'),
                icon: const Icon(Icons.rotate_right_rounded),
                label: const Text('٩٠° يمين'),
                onPressed: _busy ? null : () => setState(() => _quarter++),
              ),
              FilledButton.tonalIcon(
                key: const Key('rot_auto'),
                icon: const Icon(Icons.auto_fix_high_rounded),
                label: const Text('تعديل تلقائي'),
                onPressed: _busy ? null : _auto,
              ),
              OutlinedButton.icon(
                key: const Key('rot_reset'),
                icon: const Icon(Icons.restart_alt_rounded),
                label: const Text('تصفير'),
                onPressed: _busy
                    ? null
                    : () => setState(() {
                          _quarter = 0;
                          _fine = 0;
                        }),
              ),
            ]),
            const SizedBox(height: 4),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              _step('rot_m1', '−1°', -1),
              const SizedBox(width: 4),
              _step('rot_m01', '−0.1°', -0.1),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Text(_fmt(_fine),
                    key: const Key('rot_angle'),
                    textDirection: TextDirection.ltr,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              ),
              _step('rot_p01', '+0.1°', 0.1),
              const SizedBox(width: 4),
              _step('rot_p1', '+1°', 1),
            ]),
            Directionality(
              textDirection: TextDirection.ltr,
              child: Slider(
                key: const Key('rot_slider'),
                min: -maxFine,
                max: maxFine,
                divisions: (maxFine * 20).round(),
                value: _fine,
                label: _fmt(_fine),
                onChanged: _busy ? null : _setFine,
              ),
            ),
            SwitchListTile(
              key: const Key('rot_crop'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('قص الزوايا الفارغة'),
              subtitle: const Text('بدونه: الصورة كلها تبقى، والزوايا تنملي بلون الورق'),
              value: _crop,
              onChanged: _busy ? null : (v) => setState(() => _crop = v),
            ),
            Row(children: [
              Expanded(
                child: OutlinedButton(key: const Key('rot_cancel'), onPressed: _busy ? null : () => widget.onDone(null), child: const Text('إلغاء')),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: FilledButton.icon(
                  key: const Key('rot_apply'),
                  icon: const Icon(Icons.check_rounded),
                  label: const Text('تطبيق التدوير'),
                  onPressed: _busy ? null : _apply,
                ),
              ),
            ]),
          ]),
        ),
      ),
    ]);
  }
}

class _GridPainter extends CustomPainter {
  _GridPainter(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color.withValues(alpha: 0.45)
      ..strokeWidth = 1;
    const n = 12;
    final step = math.min(size.width, size.height) / n;
    for (var x = size.width / 2 % step; x < size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), p);
    }
    for (var y = size.height / 2 % step; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), p);
    }
  }

  @override
  bool shouldRepaint(covariant _GridPainter old) => old.color != color;
}

class _CropPainter extends CustomPainter {
  _CropPainter(this.crop);
  final Size crop;
  @override
  void paint(Canvas canvas, Size size) {
    final r = Rect.fromCenter(center: size.center(Offset.zero), width: crop.width, height: crop.height);
    final shade = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRect(r);
    canvas.drawPath(shade, Paint()..color = Colors.black.withValues(alpha: 0.45));
    canvas.drawRect(
        r,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2);
  }

  @override
  bool shouldRepaint(covariant _CropPainter old) => old.crop != crop;
}
