import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/errors.dart';
import '../../core/image/cutout.dart';
import '../../core/image/cutout_model.dart';
import '../../core/image/image_tools.dart' show outName, ImgFormat;
import '../common/output.dart';
import '../common/pick.dart' show runTask;
import '../common/ui.dart' show OnBar;

/// ألوان الخلفية الجاهزة.
const cutoutColors = <(int, String)>[(0xFFFFFF, 'أبيض'), (0x1E66D0, 'أزرق'), (0xD32F2F, 'أحمر'), (0x000000, 'أسود'), (0xEEEEEE, 'رمادي فاتح'), (0x2E7D32, 'أخضر')];

/// إزالة الخلفية لصورة واحدة: يعزل الشخص أو الشيء تلقائياً، ثم تصحيح باليد (إبقاء أو حذف بالفرشاة) إذا احتاج،
/// وخلفية شفافة أو ملوّنة. المعاينة هي النتيجة نفسها، والحفظ بدقة الصورة الأصلية.
class CutoutScreen extends StatefulWidget {
  const CutoutScreen({super.key, required this.bytes, required this.name});
  final Uint8List bytes;
  final String name;

  @override
  State<CutoutScreen> createState() => CutoutScreenState();
}

enum CutTool { move, keep, erase }

class CutoutScreenState extends State<CutoutScreen> {
  CutMask? mask, _auto;
  Uint8List? _view;
  Object? _error;
  int? _color;
  CutTool _tool = CutTool.move;
  double _brush = 0.05;
  final _undo = <CutMask>[];
  final _stroke = <(double, double)>[];
  bool _rendering = false, _again = false;
  final _zoom = TransformationController();

  @override
  void initState() {
    super.initState();
    _find();
  }

  @override
  void dispose() {
    _zoom.dispose();
    super.dispose();
  }

  Future<void> _find() async {
    setState(() => _error = null);
    try {
      final m = await CutoutModel.find(widget.bytes);
      if (!mounted) return;
      mask = m;
      _auto = m.copy();
      await _render();
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  /// المعاينة من المركّب نفسه الذي يحفظ (بحجم الشاشة)، فما تراه هو ما تحصل عليه.
  Future<void> _render() async {
    if (_rendering) {
      _again = true;
      return;
    }
    _rendering = true;
    do {
      _again = false;
      final m = mask!;
      final out = await compute(composeCutout, (bytes: widget.bytes, mask: m, replace: _color, maxSide: 1100));
      if (!mounted) return;
      setState(() => _view = out);
    } while (_again);
    _rendering = false;
  }

  void _endStroke() {
    if (_stroke.isEmpty || mask == null) return;
    _undo.add(mask!.copy());
    if (_undo.length > 25) _undo.removeAt(0);
    final m = mask!.copy();
    paintMask(m, _stroke, _brush / 2, keep: _tool == CutTool.keep);
    setState(() {
      mask = m;
      _stroke.clear();
    });
    _render();
  }

  void _back() {
    if (_undo.isEmpty) return;
    setState(() => mask = _undo.removeLast());
    _render();
  }

  void _reset() {
    if (_auto == null) return;
    _undo.add(mask!.copy());
    setState(() => mask = _auto!.copy());
    _render();
  }

  Future<void> _save() async {
    final out = await runTask(context, 'جارٍ الحفظ بالدقة الكاملة…', (_) => compute(composeCutout, (bytes: widget.bytes, mask: mask!, replace: _color, maxSide: 0)));
    if (out == null || !mounted) return;
    await deliverOutputs(context, [(outName(widget.name, _color == null ? ImgFormat.png : ImgFormat.jpg, 'بدون خلفية'), out)], op: 'إزالة الخلفية', changes: ['صورة واحدة']);
  }

  Widget _canvas() {
    final m = mask!, v = _view!;
    return LayoutBuilder(builder: (context, box) {
      final ar = m.width / m.height;
      final fit = box.maxWidth / box.maxHeight > ar ? Size(box.maxHeight * ar, box.maxHeight) : Size(box.maxWidth, box.maxWidth / ar);
      final paint = _tool != CutTool.move;
      (double, double) at(Offset o) => (o.dx / fit.width, o.dy / fit.height);
      final picture = SizedBox.fromSize(
        size: fit,
        child: Stack(fit: StackFit.expand, children: [
          if (_color == null) const CustomPaint(painter: _Checker()),
          // أثناء التصحيح يظهر المحذوف باهتاً حتى تعرف أين تمسح لإرجاعه
          if (paint) Opacity(opacity: 0.28, child: Image.memory(widget.bytes, fit: BoxFit.fill, gaplessPlayback: true)),
          Image.memory(v, key: const Key('cutout_view'), fit: BoxFit.fill, gaplessPlayback: true),
          if (_stroke.isNotEmpty)
            CustomPaint(painter: _StrokePainter([for (final p in _stroke) Offset(p.$1 * fit.width, p.$2 * fit.height)], _brush * fit.width, _tool == CutTool.keep ? const Color(0x8800C853) : const Color(0x88FF1744))),
        ]),
      );
      return InteractiveViewer(
        transformationController: _zoom,
        maxScale: 8,
        panEnabled: !paint,
        child: Center(
          child: GestureDetector(
            key: const Key('cutout_canvas'),
            onPanStart: paint ? (d) => setState(() => _stroke.add(at(d.localPosition))) : null,
            onPanUpdate: paint ? (d) => setState(() => _stroke.add(at(d.localPosition))) : null,
            onPanEnd: paint ? (_) => _endStroke() : null,
            onTapUp: paint
                ? (d) {
                    _stroke.add(at(d.localPosition));
                    _endStroke();
                  }
                : null,
            child: picture,
          ),
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final ready = mask != null && _view != null;
    final share = mask?.share ?? 1;
    return Scaffold(
      appBar: AppBar(
        title: const Text('إزالة الخلفية'),
        actions: [
          OnBar(child: IconButton(key: const Key('cutout_undo'), tooltip: 'تراجع', onPressed: _undo.isEmpty ? null : _back, icon: const Icon(Icons.undo_rounded))),
          OnBar(child: IconButton(key: const Key('cutout_reset'), tooltip: 'الرجوع إلى العزل التلقائي', onPressed: ready ? _reset : null, icon: const Icon(Icons.restart_alt_rounded))),
          OnBar(child: IconButton(key: const Key('cutout_save'), tooltip: 'حفظ', onPressed: ready ? _save : null, icon: const Icon(Icons.save_rounded))),
        ],
      ),
      body: _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(friendlyError(_error!), textAlign: TextAlign.center),
                  const SizedBox(height: 16),
                  FilledButton.icon(onPressed: _find, icon: const Icon(Icons.refresh_rounded), label: const Text('إعادة المحاولة')),
                ]),
              ),
            )
          : !ready
              ? const Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [CircularProgressIndicator(), SizedBox(height: 16), Text('جارٍ عزل الشخص أو الشيء عن الخلفية…')]),
                )
              : Column(children: [
                  Expanded(child: Padding(padding: const EdgeInsets.all(8), child: _canvas())),
                  if (share < 0.01 || share > 0.985)
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 16),
                      child: Text('لم يظهر شخص أو شيء واضح في الصورة. حدده بفرشاة «إبقاء».', key: Key('cutout_unclear'), textAlign: TextAlign.center),
                    ),
                  SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Wrap(spacing: 8, alignment: WrapAlignment.center, children: [
                          for (final (v, icon, l) in const [
                            (CutTool.move, Icons.pan_tool_alt_rounded, 'تحريك'),
                            (CutTool.keep, Icons.add_circle_outline_rounded, 'إبقاء'),
                            (CutTool.erase, Icons.remove_circle_outline_rounded, 'حذف'),
                          ])
                            ChoiceChip(key: Key('cutout_${v.name}'), showCheckmark: false, avatar: Icon(icon, size: 18), label: Text(l), selected: _tool == v, onSelected: (_) => setState(() => _tool = v)),
                        ]),
                        if (_tool != CutTool.move)
                          Row(children: [
                            const Text('الفرشاة'),
                            Expanded(child: Slider(key: const Key('cutout_brush'), min: 0.01, max: 0.2, value: _brush, onChanged: (v) => setState(() => _brush = v))),
                          ]),
                        const SizedBox(height: 6),
                        SizedBox(
                          height: 44,
                          child: ListView(scrollDirection: Axis.horizontal, children: [
                            for (final (c, l) in <(int?, String)>[(null, 'شفافة (PNG)'), ...cutoutColors])
                              Padding(
                                padding: const EdgeInsetsDirectional.only(end: 8),
                                child: ChoiceChip(
                                  key: Key('cutout_bg_$l'),
                                  avatar: c == null ? null : CircleAvatar(backgroundColor: Color(0xFF000000 | c), radius: 8),
                                  label: Text(l),
                                  selected: _color == c,
                                  onSelected: (_) {
                                    setState(() => _color = c);
                                    _render();
                                  },
                                ),
                              ),
                          ]),
                        ),
                      ]),
                    ),
                  ),
                ]),
    );
  }
}

/// مربعات الشفافية.
class _Checker extends CustomPainter {
  const _Checker();
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFFFFFFFF));
    final p = Paint()..color = const Color(0xFFD5D5D5);
    const s = 12.0;
    for (var y = 0; y * s < size.height; y++) {
      for (var x = y.isEven ? 0 : 1; x * s < size.width; x += 2) {
        canvas.drawRect(Rect.fromLTWH(x * s, y * s, s, s).intersect(Offset.zero & size), p);
      }
    }
  }

  @override
  bool shouldRepaint(_Checker old) => false;
}

class _StrokePainter extends CustomPainter {
  _StrokePainter(this.points, this.width, this.color);
  final List<Offset> points;
  final double width;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (points.length == 1) {
      canvas.drawCircle(points.first, width / 2, Paint()..color = color);
      return;
    }
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (final p in points.skip(1)) {
      path.lineTo(p.dx, p.dy);
    }
    canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = width
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round);
  }

  @override
  bool shouldRepaint(_StrokePainter old) => true;
}
