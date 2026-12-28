import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;

import '../../core/edit/inpaint.dart';
import '../../core/file_kind.dart';
import '../common/hint.dart';
import '../common/output.dart';
import '../common/pick.dart';
import '../ids/scan_editor.dart';
import 'rotate_editor.dart';
import '../../core/errors.dart';

class _EraseJob {
  _EraseJob(this.bytes, this.strokes, this.brush);
  final Uint8List bytes;
  final List<List<(double, double)>> strokes;
  final double brush;
}

/// المسح بالدقة الأصلية للصورة (الخوارزمية تشتغل بس على مكان التلوين فتبقى سريعة).
Uint8List eraseStrokes(_EraseJob j) {
  final decoded = img.decodeImage(j.bytes);
  if (decoded == null) throw const FormatException('تعذّرت قراءة الصورة');
  final src = img.bakeOrientation(decoded);
  final mask = maskFromStrokes(src.width, src.height, j.strokes, j.brush);
  final out = inpaint(src, mask);
  return Uint8List.fromList(img.encodePng(out));
}

/// أبعاد الصورة من رأس الملف بس (بدون فك الصورة)، وتنحفظ لكل صورة.
/// (قبل: الصورة كلها تنفك من جديد مع كل حركة إصبع أثناء التلوين وما تتحرر، فالذاكرة تخلص ويطلع البرنامج)
final _sizes = Expando<Future<Size>>();
Future<Size> imageSizeOf(Uint8List bytes) => _sizes[bytes] ??= _readSize(bytes);

Future<Size> _readSize(Uint8List bytes) async {
  final buf = await ui.ImmutableBuffer.fromUint8List(bytes);
  final d = await ui.ImageDescriptor.encoded(buf);
  final size = Size(d.width.toDouble(), d.height.toDouble());
  d.dispose();
  buf.dispose();
  return size;
}

/// أكبر ضلع لصورة التعديل. صور الهاتف (50–200 ميگابكسل) تتصغر لهذا الحد حتى ما تخلص ذاكرة
/// الهاتف ويطلع البرنامج (4096 ≈ 12–16 ميگابكسل، دقة عالية للطباعة والمشاركة).
const maxEditSide = 4096;

/// يجهّز الصورة للتعديل: يعدّل اتجاهها، ويصغّرها إذا أكبر من [maxEditSide]. يرجع الصورة وهل تصغرت.
(Uint8List, bool) fitForEdit(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) throw const FormatException('تعذّرت قراءة الصورة');
  final big = math.max(decoded.width, decoded.height) > maxEditSide;
  if (!big && decoded.exif.isEmpty) return (bytes, false);
  var im = img.bakeOrientation(decoded);
  if (big) {
    im = decoded.width >= decoded.height
        ? img.copyResize(im, width: maxEditSide, interpolation: img.Interpolation.average)
        : img.copyResize(im, height: maxEditSide, interpolation: img.Interpolation.average);
  }
  return (Uint8List.fromList(img.encodeJpg(im, quality: 95)), big);
}

/// للاختبار: نفس الدالة مع وسائط عادية.
Uint8List eraseForTest(Uint8List bytes, List<List<(double, double)>> strokes, double brush) =>
    eraseStrokes(_EraseJob(bytes, strokes, brush));

Uint8List _adjust((Uint8List, double, double, int) a) {
  var im = img.bakeOrientation(img.decodeImage(a.$1)!);
  if (a.$4 % 4 != 0) im = img.copyRotate(im, angle: 90 * (a.$4 % 4));
  if (a.$2 != 1 || a.$3 != 1) im = img.adjustColor(im, brightness: a.$2, contrast: a.$3);
  return Uint8List.fromList(img.encodePng(im));
}

/// معاينة الإضاءة والتباين (تقريب سريع لنفس [img.adjustColor]): التباين حول الرمادي الوسط وبعده الإضاءة.
List<double> _lightMatrix(double b, double c) {
  final k = b * c, t = 128 * b * (1 - c);
  return [k, 0, 0, 0, t, 0, k, 0, 0, t, 0, 0, k, 0, t, 0, 0, 0, 1, 0];
}

/// الحفظ بنفس نوع الصورة الأصلية (JPG يبقى JPG بجودة عالية حتى ما يكبر حجمه).
Uint8List _encodeAs((Uint8List, bool) a) {
  if (!a.$2) return a.$1;
  final im = img.decodeImage(a.$1)!;
  return Uint8List.fromList(img.encodeJpg(im, quality: 93));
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
  double _brush = 0.05;
  bool _busy = false;
  bool _move = false; // وضع التكبير والتحريك بدل التلوين
  bool _dirty = false; // تغييرات ما انحفظت
  bool _jpg = false;
  double _b = 1, _c = 1;
  final _zoom = TransformationController();

  @override
  void dispose() {
    _zoom.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final f = await pickStoredFiles(context, kinds: {FileKind.image}, multiple: false, title: 'اختر صورة');
    if (f.isEmpty) return;
    final raw = await File(f.first.path).readAsBytes();
    if (!mounted) return;
    setState(() => _busy = true);
    Uint8List b;
    bool shrunk;
    try {
      (b, shrunk) = await compute(fitForEdit, raw);
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذّر فتح الصورة: ${friendlyError(e)}')));
      }
      return;
    }
    if (!mounted) return;
    if (shrunk) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('الصورة كبيرة جداً، فصُغّرت للتعديل إلى $maxEditSide بكسل (دقة عالية) حتى لا تنفد ذاكرة الجهاز.')));
    }
    setState(() {
      _busy = false;
      _img = b;
      _name = baseName(f.first.name);
      _jpg = RegExp(r'\.(jpe?g)$', caseSensitive: false).hasMatch(f.first.name);
      _history.clear();
      _strokes = [];
      _dirty = false;
    });
  }

  void _push(Uint8List next) {
    setState(() {
      _history.add(_img!);
      // نحتفظ بآخر 6 خطوات للتراجع بس (كل خطوة صورة كاملة بالذاكرة)
      if (_history.length > 6) _history.removeAt(0);
      _img = next;
      _strokes = [];
      _dirty = true;
    });
  }

  Future<void> _run(Future<Uint8List> Function() job) async {
    setState(() => _busy = true);
    try {
      _push(await job());
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('تعذّر تنفيذ العملية على الصورة: ${friendlyError(e)}'),
        ));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    final im = _img;
    if (im == null) return;
    setState(() => _busy = true);
    try {
      final bytes = await compute(_encodeAs, (im, _jpg));
      if (!mounted) return;
      await deliverOutputs(context, [('$_name (معدّلة).${_jpg ? 'jpg' : 'png'}', bytes)]);
      if (mounted) setState(() => _dirty = false);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _confirmLeave() async {
    final r = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تغييرات غير محفوظة'),
        content: const Text('عدّلتَ الصورة ولم تحفظها. ماذا تريد أن تفعل؟'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, 'stay'), child: const Text('البقاء')),
          TextButton(onPressed: () => Navigator.pop(ctx, 'leave'), child: const Text('الخروج دون حفظ')),
          FilledButton(onPressed: () => Navigator.pop(ctx, 'save'), child: const Text('حفظ')),
        ],
      ),
    );
    if (r == 'save') {
      await _save();
      return !_dirty;
    }
    return r == 'leave';
  }

  @override
  Widget build(BuildContext context) {
    final im = _img;
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _confirmLeave() && context.mounted) {
          setState(() => _dirty = false);
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
      appBar: AppBar(
        title: const Text('تعديل الصور'),
        actions: [
          if (im != null) ...[
            IconButton(
              tooltip: 'تراجع',
              icon: const Icon(Icons.undo_rounded),
              onPressed: _history.isEmpty
                  ? null
                  : () => setState(() {
                        _img = _history.removeLast();
                        _strokes = [];
                        _dirty = _history.isNotEmpty;
                      }),
            ),
            IconButton(
              tooltip: 'حفظ',
              icon: const Icon(Icons.save_rounded),
              onPressed: _busy ? null : _save,
            ),
          ],
        ],
      ),
      body: im == null
          ? EmptyState(
              icon: Icons.auto_fix_high_rounded,
              title: 'امسح أي كتابة أو شيء من الصورة',
              hint: 'اختر صورة، ثم لوّن بالفرشاة على ما تريد إزالته واضغط "امسح". '
                  'يمتلئ المكان بلون الخلفية، وخطوط الجداول تبقى متصلة.\n'
                  'وفيها أيضاً: قص وتعديل الميلان، تدوير، إضاءة وتباين.',
              action: 'اختر صورة',
              onAction: _pick,
            )
          : Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 6, 8, 2),
                child: Row(children: [
                  Expanded(
                    child: Text(
                      _move
                          ? 'وضع التكبير: كبّر بإصبعين وحرّك الصورة، ثم ارجع إلى التلوين.'
                          : 'لوّن على الكتابة أو الشيء الذي تريد إزالته (غطِّه كاملاً)، ثم اضغط "امسح".',
                    ),
                  ),
                  SegmentedButton<bool>(
                    key: const Key('erase_mode'),
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: false, icon: Icon(Icons.brush_rounded), label: Text('تلوين')),
                      ButtonSegment(value: true, icon: Icon(Icons.zoom_in_rounded), label: Text('تكبير')),
                    ],
                    selected: {_move},
                    onSelectionChanged: (v) => setState(() => _move = v.first),
                  ),
                ]),
              ),
              Expanded(
                child: _Canvas(
                  image: im,
                  strokes: _strokes,
                  brush: _brush,
                  move: _move,
                  zoom: _zoom,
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
                    const Text('حجم الفرشاة'),
                    Expanded(
                      child: Slider(
                        key: const Key('brush_size'),
                        min: 0.01,
                        max: 0.25,
                        value: _brush,
                        onChanged: (v) => setState(() => _brush = v),
                      ),
                    ),
                  ]),
                  Wrap(spacing: 6, runSpacing: 6, alignment: WrapAlignment.center, children: [
                    FilledButton.icon(
                      icon: const Icon(Icons.auto_fix_normal_rounded),
                      label: const Text('امسح'),
                      onPressed: _busy || _strokes.isEmpty
                          ? null
                          : () => _run(() => compute(eraseStrokes, _EraseJob(im, _strokes, _brush))),
                    ),
                    OutlinedButton(onPressed: _strokes.isEmpty ? null : () => setState(() => _strokes = []), child: const Text('إزالة التلوين')),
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
                      key: const Key('edit_rotate'),
                      onPressed: _busy
                          ? null
                          : () async {
                              // تدوير دقيق: 90 درجة، ميلان بعُشر الدرجة، تعديل تلقائي، شبكة، وقص الزوايا
                              final out = await Navigator.push<Uint8List>(context, MaterialPageRoute(builder: (_) => RotateEditor(bytes: im)));
                              if (out != null) _push(out);
                            },
                    ),
                    FilledButton.tonalIcon(
                      icon: const Icon(Icons.tune_rounded),
                      label: const Text('إضاءة'),
                      onPressed: _busy
                          ? null
                          : () async {
                              // كل مرة تبدي من الصورة الحالية (قبل: القيم السابقة تبقى وتنطبق مرة ثانية فوق الصورة المعدّلة)
                              _b = 1;
                              _c = 1;
                              final ok = await showDialog<bool>(
                                context: context,
                                builder: (ctx) => StatefulBuilder(
                                  builder: (ctx, setD) => AlertDialog(
                                    title: const Text('الإضاءة والتباين'),
                                    content: SizedBox(
                                      width: 360,
                                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                                        // معاينة فورية قبل التطبيق
                                        ConstrainedBox(
                                          constraints: const BoxConstraints(maxHeight: 220),
                                          child: ColorFiltered(
                                            colorFilter: ColorFilter.matrix(_lightMatrix(_b, _c)),
                                            child: Image.memory(im, key: const Key('light_preview'), fit: BoxFit.contain, cacheWidth: 720, gaplessPlayback: true),
                                          ),
                                        ),
                                        const SizedBox(height: 8),
                                        Row(children: [
                                          const SizedBox(width: 64, child: Text('الإضاءة')),
                                          Expanded(child: Slider(key: const Key('light_b'), min: 0.5, max: 1.7, value: _b, onChanged: (v) => setD(() => _b = v))),
                                          SizedBox(width: 44, child: Text('${(_b * 100).round()}%', textDirection: TextDirection.ltr)),
                                        ]),
                                        Row(children: [
                                          const SizedBox(width: 64, child: Text('التباين')),
                                          Expanded(child: Slider(key: const Key('light_c'), min: 0.5, max: 1.8, value: _c, onChanged: (v) => setD(() => _c = v))),
                                          SizedBox(width: 44, child: Text('${(_c * 100).round()}%', textDirection: TextDirection.ltr)),
                                        ]),
                                      ]),
                                    ),
                                    actions: [
                                      TextButton(onPressed: () => setD(() {
                                        _b = 1;
                                        _c = 1;
                                      }), child: const Text('إرجاع')),
                                      TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
                                      FilledButton(key: const Key('light_apply'), onPressed: () => Navigator.pop(ctx, true), child: const Text('تطبيق')),
                                    ],
                                  ),
                                ),
                              );
                              if (ok == true && (_b != 1 || _c != 1)) await _run(() => compute(_adjust, (im, _b, _c, 0)));
                            },
                    ),
                  ]),
                ]),
              ),
            ),
      ),
    );
  }
}

class _Canvas extends StatelessWidget {
  const _Canvas(
      {required this.image, required this.strokes, required this.brush, required this.move, required this.zoom, required this.onChanged});
  final Uint8List image;
  final List<List<(double, double)>> strokes;
  final double brush;
  final bool move;
  final TransformationController zoom;
  final ValueChanged<List<List<(double, double)>>> onChanged;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Size>(
      future: imageSizeOf(image),
      builder: (context, snap) {
        if (!snap.hasData) return const Center(child: CircularProgressIndicator());
        final isz = snap.data!;
        return LayoutBuilder(builder: (context, c) {
          final s = [c.maxWidth / isz.width, c.maxHeight / isz.height].reduce((a, b) => a < b ? a : b);
          final w = isz.width * s, h = isz.height * s;
          (double, double) norm(Offset p) => ((p.dx / w).clamp(0.0, 1.0), (p.dy / h).clamp(0.0, 1.0));
          // التكبير يشتغل بس بوضع "تكبير"؛ بوضع التلوين الإصبع يرسم.
          // إحداثيات الرسم داخل الصورة نفسها، فتبقى صحيحة حتى لو الصورة مكبّرة.
          final picture = Center(
            child: SizedBox(
              width: w,
              height: h,
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: GestureDetector(
                  onPanStart: move ? null : (d) => onChanged([...strokes, [norm(d.localPosition)]]),
                  onPanUpdate: move || strokes.isEmpty
                      ? null
                      : (d) => onChanged(
                          [...strokes.sublist(0, strokes.length - 1), [...strokes.last, norm(d.localPosition)]]),
                  child: Stack(fit: StackFit.expand, children: [
                    Image.memory(image,
                        fit: BoxFit.fill,
                        gaplessPlayback: true,
                        // العرض بدقة الشاشة (×2 للتكبير) بدل فك الصورة كلها بذاكرة الرسوم
                        cacheWidth: (w * MediaQuery.devicePixelRatioOf(context) * 2).round()),
                    CustomPaint(painter: _StrokePainter(strokes, brush * w)),
                  ]),
                ),
              ),
            ),
          );
          // بوضع "تكبير" الإصبعين يكبّرون ويحرّكون. بوضع التلوين نفس التكبير يبقى ثابت والإصبع يرسم،
          // وإحداثيات الرسم داخل الصورة نفسها فتبقى صحيحة حتى لو الصورة مكبّرة.
          if (move) {
            return InteractiveViewer(transformationController: zoom, minScale: 1, maxScale: 8, child: picture);
          }
          return ClipRect(child: Transform(transform: zoom.value, child: picture));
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
    // نرسم الخطوط بطبقة وحدة شفافة، حتى الخطوط المتداخلة تبقى بنفس اللون (مو أغمق)
    canvas.saveLayer(Offset.zero & size, Paint()..color = Colors.white.withValues(alpha: 0.5));
    final paint = Paint()
      ..color = const Color(0xFFFF3B3B)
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
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _StrokePainter old) => true;
}
