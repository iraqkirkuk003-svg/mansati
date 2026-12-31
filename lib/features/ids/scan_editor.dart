import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_document_scanner/google_mlkit_document_scanner.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';

import '../../core/ids/scan.dart';
import '../../core/errors.dart';
import '../../core/ar_text.dart';
import '../common/ui.dart' show OnBar;

/// مصدر الصورة.
enum ImageSourceKind { scanner, camera, gallery }

/// يجيب صورة: بالهاتف الماسح التلقائي أو الكاميرا أو المعرض، وباللابتوب من الملفات.
/// يرجع البايتات و هل الصورة مقصوصة جاهزة من الماسح.
Future<(Uint8List, bool)?> acquireImage(BuildContext context, {bool allowScanner = true}) async {
  final android = !kIsWeb && Platform.isAndroid;
  final choice = await showModalBottomSheet<ImageSourceKind>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        if (android && allowScanner)
          ListTile(
            leading: const Icon(Icons.document_scanner_rounded),
            title: const Text('ماسح تلقائي (يكتشف الحواف تلقائياً)'),
            subtitle: const Text('بالكاميرا، على الجهاز دون إنترنت'),
            onTap: () => Navigator.pop(ctx, ImageSourceKind.scanner),
          ),
        if (android)
          ListTile(
            leading: const Icon(Icons.photo_camera_rounded),
            title: const Text('كاميرا عادية'),
            onTap: () => Navigator.pop(ctx, ImageSourceKind.camera),
          ),
        ListTile(
          leading: const Icon(Icons.photo_library_rounded),
          title: Text(android ? 'من المعرض' : 'من الملفات'),
          onTap: () => Navigator.pop(ctx, ImageSourceKind.gallery),
        ),
        const SizedBox(height: 8),
      ]),
    ),
  );
  if (choice == null) return null;
  try {
    switch (choice) {
      case ImageSourceKind.scanner:
        final scanner = DocumentScanner(
          options: DocumentScannerOptions(
            documentFormats: const {DocumentFormat.jpeg},
            pageLimit: 1,
            mode: ScannerMode.full,
            isGalleryImport: true,
          ),
        );
        try {
          final res = await scanner.scanDocument();
          final path = res.images?.isNotEmpty == true ? res.images!.first : null;
          if (path == null) return null;
          final p = path.startsWith('file:') ? Uri.parse(path).toFilePath() : path;
          return (await File(p).readAsBytes(), true);
        } finally {
          await scanner.close();
        }
      case ImageSourceKind.camera:
        final x = await ImagePicker().pickImage(source: ImageSource.camera, imageQuality: 95);
        return x == null ? null : (await x.readAsBytes(), false);
      case ImageSourceKind.gallery:
        if (android) {
          final x = await ImagePicker().pickImage(source: ImageSource.gallery);
          return x == null ? null : (await x.readAsBytes(), false);
        }
        final files = await FilePicker.pickFiles(type: FileType.image, dialogTitle: 'اختر صورة');
        if (files.isEmpty) return null;
        return (await files.first.readAsBytes(), false);
    }
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذّر جلب الصورة: ${friendlyError(e)}')));
    }
    return null;
  }
}

/// ماسح Google التلقائي لعدة صفحات بجلسة وحدة (أندرويد). يرجع الصفحات مقصوصة وجاهزة.
Future<List<Uint8List>> scanPagesAuto(BuildContext context, {int limit = 30}) async {
  final scanner = DocumentScanner(
    options: DocumentScannerOptions(
      documentFormats: const {DocumentFormat.jpeg},
      pageLimit: limit,
      mode: ScannerMode.full,
      isGalleryImport: true,
    ),
  );
  try {
    final res = await scanner.scanDocument();
    final out = <Uint8List>[];
    for (final path in res.images ?? const <String>[]) {
      final p = path.startsWith('file:') ? Uri.parse(path).toFilePath() : path;
      out.add(await File(p).readAsBytes());
    }
    return out;
  } catch (e) {
    if (!context.mounted || '$e'.toLowerCase().contains('cancel')) return const [];
    // الماسح ما اشتغل: التفاصيل كاملة (للمطور) والتصوير بالكاميرا بداله حتى الشغل ما يوكف
    final details = e is PlatformException ? '${e.code}: ${e.message}\n${e.details ?? ''}\n${e.stacktrace ?? ''}' : '$e';
    debugPrint('NEXA scanner error: $details');
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('لم يعمل الماسح'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('يمكنك تصوير الصفحات بالكاميرا بدلاً منه (صفحة تلو الأخرى).'),
          const SizedBox(height: 8),
          TextButton.icon(
            key: const Key('scanner_copy_error'),
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: details));
              if (ctx.mounted) ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content: Text('انسخت التفاصيل: دزها للمطور')));
            },
            icon: const Icon(Icons.copy_rounded, size: 18),
            label: const Text('نسخ تفاصيل الخطأ'),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton.icon(
            key: const Key('scanner_use_camera'),
            onPressed: () => Navigator.pop(ctx, true),
            icon: const Icon(Icons.photo_camera_rounded),
            label: const Text('تصوير بالكاميرا'),
          ),
        ],
      ),
    );
    if (go != true || !context.mounted) return const [];
    return captureCameraPages(context, limit: limit);
  } finally {
    await scanner.close();
  }
}

/// تصوير صفحات بالكاميرا وحدة وحدة (بديل الماسح): بعد كل صورة «صفحة ثانية» أو «خلصت».
Future<List<Uint8List>> captureCameraPages(BuildContext context, {int limit = 30}) async {
  final out = <Uint8List>[];
  while (out.length < limit) {
    XFile? x;
    try {
      x = await ImagePicker().pickImage(source: ImageSource.camera, imageQuality: 95);
    } catch (e) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذّرت الكاميرا: ${friendlyError(e)}')));
      break;
    }
    if (x == null) break;
    out.add(await x.readAsBytes());
    if (!context.mounted || out.length >= limit) break;
    final more = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        content: Text('انصوّرت ${counted(out.length, 'صفحة')}.'),
        actions: [
          TextButton(key: const Key('camera_more'), onPressed: () => Navigator.pop(ctx, true), child: const Text('صفحة ثانية')),
          FilledButton(key: const Key('camera_done'), onPressed: () => Navigator.pop(ctx, false), child: const Text('خلصت')),
        ],
      ),
    );
    if (more != true) break;
  }
  return out;
}

/// اختيار صورة أو أكثر (المعرض بالهاتف، الملفات باللابتوب).
Future<List<Uint8List>> pickImagesMulti(BuildContext context) async {
  try {
    if (!kIsWeb && Platform.isAndroid) {
      final xs = await ImagePicker().pickMultiImage(imageQuality: 95);
      return [for (final x in xs) await x.readAsBytes()];
    }
    final files = await FilePicker.pickFiles(type: FileType.image, dialogTitle: 'اختر صورة أو أكثر');
    return [for (final f in files) await f.readAsBytes()];
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذّر جلب الصور: ${friendlyError(e)}')));
    }
    return const [];
  }
}

// ---------------- المعالجة بعزلة (حتى الواجهة ما تعلق) ----------------
class _Job {
  _Job(this.bytes, this.quad, this.mode, this.outW, this.outH, this.brightness, this.contrast, this.rotate);
  final Uint8List bytes;
  final Quad quad;
  final ScanMode mode;
  final int? outW, outH;
  final double brightness, contrast;
  final int rotate;
}

Uint8List _process(_Job j) {
  var src = decodeForScan(j.bytes);
  if (src == null) throw const FormatException('تعذّرت قراءة الصورة');
  if (j.rotate % 4 != 0) src = img.copyRotate(src, angle: 90 * (j.rotate % 4));
  final quad = orderQuad(j.quad);
  final (nw, nh) = naturalSize(src, quad);
  final w = j.outW ?? nw, h = j.outH ?? nh;
  var out = rectify(src, quad, w, h);
  out = enhance(out, j.mode);
  if (j.brightness != 1 || j.contrast != 1) {
    out = img.adjustColor(out, brightness: j.brightness, contrast: j.contrast);
  }
  return Uint8List.fromList(img.encodeJpg(out, quality: 92));
}

Quad? _detect((Uint8List, int) a) {
  var src = decodeForScan(a.$1, maxSide: 1400);
  if (src == null) return null;
  if (a.$2 % 4 != 0) src = img.copyRotate(src, angle: 90 * (a.$2 % 4));
  return detectDocument(src);
}

(Uint8List, int, int)? _preview((Uint8List, int) a) {
  var src = decodeForScan(a.$1, maxSide: 1400);
  if (src == null) return null;
  if (a.$2 % 4 != 0) src = img.copyRotate(src, angle: 90 * (a.$2 % 4));
  return (Uint8List.fromList(img.encodeJpg(src, quality: 85)), src.width, src.height);
}

/// شاشة ضبط الإطار والوضوح.
/// [aspect] = عرض/ارتفاع الناتج (مثل البطاقة 85.6/54). [outWidthPx] = عرض الناتج بالبكسل.
class ScanEditor extends StatefulWidget {
  const ScanEditor({
    super.key,
    required this.bytes,
    this.aspect,
    this.outWidthPx,
    this.alreadyCropped = false,
    this.photoMode = false,
    this.title = 'ضبط الإطار والوضوح',
    this.cropModes = false,
  });

  /// قص الصور (تعديل الصور): تلقائي (حواف الورقة)، زوايا حرة، أو مستطيل؛ والوضوح يبدي «أصلي».
  final bool cropModes;

  final Uint8List bytes;
  final double? aspect;
  final int? outWidthPx;
  final bool alreadyCropped;

  /// للصور الشخصية: بدون أوضاع المسح، بس إضاءة وتباين.
  final bool photoMode;
  final String title;

  @override
  State<ScanEditor> createState() => _ScanEditorState();
}

class _ScanEditorState extends State<ScanEditor> {
  Uint8List? _shown;
  double _iw = 1, _ih = 1;
  Quad _quad = fullQuad;
  bool _auto = false;
  late ScanMode _mode = widget.photoMode || widget.cropModes ? ScanMode.original : ScanMode.enhanced;
  _Crop _crop = _Crop.auto;
  Quad? _detected;
  int _rotate = 0;
  double _brightness = 1, _contrast = 1;
  Uint8List? _result;
  bool _busy = false;

  /// التراجع خطوة خطوة: الإطار ونوع القص والوضوح والإضاءة والتباين والتدوير قبل كل تغيير.
  final _undo = <({Quad quad, _Crop crop, ScanMode mode, double b, double c, int rot})>[];
  Quad? _restoreQuad;
  void _snap() {
    _undo.add((quad: _quad, crop: _crop, mode: _mode, b: _brightness, c: _contrast, rot: _rotate));
    if (_undo.length > 50) _undo.removeAt(0);
  }

  void _undoStep() {
    if (_undo.isEmpty) return;
    final s = _undo.removeLast();
    final rotated = s.rot != _rotate;
    setState(() {
      _crop = s.crop;
      _mode = s.mode;
      _brightness = s.b;
      _contrast = s.c;
      _quad = s.quad;
      _result = null;
      if (rotated) {
        _rotate = s.rot;
        _restoreQuad = s.quad;
        _shown = null;
      }
    });
    if (rotated) _load();
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _fail(Object e) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذّرت معالجة الصورة: ${friendlyError(e)}')));
  }

  Future<void> _load() async {
    (Uint8List, int, int)? pv;
    try {
      pv = await compute(_preview, (widget.bytes, _rotate));
    } catch (e) {
      pv = null;
    }
    if (pv == null) {
      // صيغة ما تنقرا (مثلاً HEIC باللابتوب) أو ملف خربان: نرجع بدل دوارة ما تخلص
      _fail('تعذّرت قراءة الصورة، جرّب JPG أو PNG');
      if (mounted) Navigator.pop(context);
      return;
    }
    final (shown, iw, ih) = pv;
    _iw = iw.toDouble();
    _ih = ih.toDouble();
    Quad q;
    var auto = false;
    if (widget.alreadyCropped) {
      q = const [NPoint(0, 0), NPoint(1, 0), NPoint(1, 1), NPoint(0, 1)];
    } else if (widget.photoMode) {
      q = _centeredQuad();
    } else {
      Quad? d;
      try {
        d = await compute(_detect, (widget.bytes, _rotate));
      } catch (_) {
        d = null;
      }
      auto = d != null;
      _detected = d;
      q = d ?? fullQuad;
      if (widget.cropModes && d == null && _restoreQuad == null) _crop = _Crop.free;
    }
    if (_restoreQuad != null) {
      q = _restoreQuad!;
      _restoreQuad = null;
    }
    if (mounted) {
      setState(() {
        _shown = shown;
        _quad = q;
        _auto = auto;
        _result = null;
      });
    }
  }

  void _setCrop(_Crop c) {
    _snap();
    setState(() {
      _crop = c;
      switch (c) {
        case _Crop.auto:
          if (_detected != null) {
            _quad = _detected!;
          } else {
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('لم يُعثر على حواف ورقة واضحة: حرّك الزوايا يدوياً')));
            _crop = _Crop.free;
          }
        case _Crop.free:
          // من زوايا الصورة نفسها
          _quad = const [NPoint(0, 0), NPoint(1, 0), NPoint(1, 1), NPoint(0, 1)];
        case _Crop.rect:
          // مستطيل بحدود الإطار الحالي
          final xs = [for (final p in _quad) p.x], ys = [for (final p in _quad) p.y];
          final x0 = xs.reduce(math.min), x1 = xs.reduce(math.max), y0 = ys.reduce(math.min), y1 = ys.reduce(math.max);
          _quad = rectQuad(x0, y0, math.max(0.05, x1 - x0), math.max(0.05, y1 - y0));
      }
    });
  }

  /// نسبة الإطار بإحداثيات الصورة النسبية (للصور الشخصية حتى ما تنمط).
  double? get _lockN => widget.photoMode && widget.aspect != null ? widget.aspect! * _ih / _iw : null;

  /// إطار وسطي بنسبة القالب (للصور الشخصية).
  Quad _centeredQuad() {
    final r = _lockN ?? 1;
    var w = 0.6, h = w / r;
    if (h > 0.8) {
      h = 0.8;
      w = h * r;
    }
    return rectQuad(0.5 - w / 2, 0.5 - h / 2, w, h);
  }

  Future<void> _apply() async {
    setState(() => _busy = true);
    final outW = widget.outWidthPx;
    final outH = (outW != null && widget.aspect != null) ? (outW / widget.aspect!).round() : null;
    Uint8List? r;
    try {
      r = await compute(
        _process,
        _Job(widget.bytes, _quad, _mode, outH == null ? null : outW, outH, _brightness, _contrast, _rotate),
      );
    } catch (e) {
      _fail(e);
    }
    if (mounted) {
      setState(() {
        _result = r;
        _busy = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final shown = _shown;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        actions: [
          if (_result == null)
            OnBar(child: IconButton(
              key: const Key('scan_undo'),
              tooltip: 'تراجع خطوة واحدة',
              icon: const Icon(Icons.undo_rounded),
              onPressed: _undo.isEmpty || _shown == null ? null : _undoStep,
            )),
          if (_result == null)
            IconButton(
              tooltip: 'تدوير الصورة ربع دورة',
              icon: const Icon(Icons.rotate_90_degrees_cw_rounded),
              onPressed: () {
                _snap();
                _rotate = (_rotate + 1) % 4;
                setState(() => _shown = null);
                _load();
              },
            ),
        ],
      ),
      body: shown == null
          ? const Center(child: CircularProgressIndicator())
          : _result != null
              ? Padding(
                  padding: const EdgeInsets.all(12),
                  child: Center(child: InteractiveViewer(maxScale: 6, child: Image.memory(_result!))),
                )
              : Column(children: [
                  if (widget.cropModes)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                      child: SegmentedButton<_Crop>(
                        key: const Key('crop_mode'),
                        showSelectedIcon: false,
                        segments: const [
                          ButtonSegment(value: _Crop.auto, icon: Icon(Icons.auto_awesome_rounded), label: Text('تلقائي')),
                          ButtonSegment(value: _Crop.free, icon: Icon(Icons.pentagon_outlined), label: Text('زوايا حرة')),
                          ButtonSegment(value: _Crop.rect, icon: Icon(Icons.crop_rounded), label: Text('مستطيل')),
                        ],
                        selected: {_crop},
                        onSelectionChanged: (v) => _setCrop(v.first),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: Text(
                      widget.cropModes
                          ? switch (_crop) {
                              _Crop.auto => 'عُثر على حواف الورقة ✅ عدّل الزوايا إن احتجت (يُصحَّح الميلان تلقائياً).',
                              _Crop.free => 'اسحب الزوايا الأربع لأي مكان (يعدّل الميلان والمنظور).',
                              _Crop.rect => 'اسحب الزوايا أو الحواف، واسحب من الوسط حتى تحرّك المستطيل.',
                            }
                          : widget.alreadyCropped
                          ? 'قصّ الماسح الورقة تلقائياً ✅ اختر الوضوح واضغط "تطبيق".'
                          : widget.photoMode
                              ? 'حرّك الزوايا الأربع حول الوجه والكتفين.'
                              : (_auto
                                  ? 'وجدنا حواف الورقة تلقائياً ✅ يمكنك تعديل الزوايا إذا احتجت.'
                                  : 'لم تظهر الحواف بوضوح، حرّك الزوايا الأربع على حواف الورقة.'),
                      textAlign: TextAlign.center,
                    ),
                  ),
                  Expanded(
                    child: _CornerEditor(
                      image: shown,
                      iw: _iw,
                      ih: _ih,
                      quad: _quad,
                      lockAspect: _lockN,
                      rect: widget.cropModes && _crop == _Crop.rect,
                      onStart: _snap,
                      onChanged: (q) => setState(() {
                        _quad = q;
                        // تعديل يدوي بالوضع التلقائي = زوايا حرة
                        if (widget.cropModes && _crop == _Crop.auto) _crop = _Crop.free;
                      }),
                    ),
                  ),
                ]),
      bottomNavigationBar: shown == null
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  if (!widget.photoMode)
                    Wrap(spacing: 6, children: [
                      for (final m in ScanMode.values)
                        ChoiceChip(
                          label: Text(m.label),
                          selected: _mode == m,
                          onSelected: (_) => setState(() {
                            if (_mode != m) _snap();
                            _mode = m;
                            if (_result != null) _apply();
                          }),
                        ),
                    ]),
                  if (widget.photoMode || _mode == ScanMode.original) ...[
                    Row(children: [
                      const SizedBox(width: 70, child: Text('الإضاءة')),
                      Expanded(
                        child: Slider(
                          min: 0.6,
                          max: 1.6,
                          value: _brightness,
                          onChangeStart: (_) => _snap(),
                          onChanged: (v) => setState(() => _brightness = v),
                          onChangeEnd: (_) => _result != null ? _apply() : null,
                        ),
                      ),
                    ]),
                    Row(children: [
                      const SizedBox(width: 70, child: Text('التباين')),
                      Expanded(
                        child: Slider(
                          min: 0.6,
                          max: 1.8,
                          value: _contrast,
                          onChangeStart: (_) => _snap(),
                          onChanged: (v) => setState(() => _contrast = v),
                          onChangeEnd: (_) => _result != null ? _apply() : null,
                        ),
                      ),
                    ]),
                  ],
                  const SizedBox(height: 6),
                  Row(children: [
                    if (_result != null)
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => setState(() => _result = null),
                          child: const Text('تعديل الإطار'),
                        ),
                      ),
                    if (_result != null) const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton(
                        onPressed: _busy
                            ? null
                            : (_result == null ? _apply : () => Navigator.pop(context, _result)),
                        child: _busy
                            ? const SizedBox(height: 18, width: 18, child: CircularProgressIndicator(strokeWidth: 2))
                            : Text(_result == null ? 'تطبيق' : 'تم ✅'),
                      ),
                    ),
                  ]),
                ]),
              ),
            ),
    );
  }
}

/// الصورة مع أربع زوايا تنسحب.
Quad rectQuad(double x, double y, double w, double h) =>
    [NPoint(x, y), NPoint(x + w, y), NPoint(x + w, y + h), NPoint(x, y + h)];

/// يسحب زاوية مع تثبيت النسبة (الزاوية المقابلة ثابتة).
Quad dragLocked(Quad q, int i, NPoint p, double ratio) {
  final opp = q[(i + 2) % 4];
  var w = (p.x - opp.x).abs();
  var h = w / ratio;
  final dirX = p.x >= opp.x ? 1 : -1, dirY = p.y >= opp.y ? 1 : -1;
  // حدود الصورة
  final maxW = dirX > 0 ? 1 - opp.x : opp.x;
  final maxH = dirY > 0 ? 1 - opp.y : opp.y;
  if (w > maxW) {
    w = maxW;
    h = w / ratio;
  }
  if (h > maxH) {
    h = maxH;
    w = h * ratio;
  }
  if (w < 0.05) {
    w = 0.05;
    h = w / ratio;
  }
  final x = dirX > 0 ? opp.x : opp.x - w;
  final y = dirY > 0 ? opp.y : opp.y - h;
  return rectQuad(x, y, w, h);
}

/// مستطيل القص: الزاوية [i] تروح لـ [p] والمقابلة ثابتة (ترتيب الزوايا يبقى: فوق يسار، فوق يمين، تحت يمين، تحت يسار).
Quad dragRectCorner(Quad q, int i, NPoint p) {
  final o = q[(i + 2) % 4];
  const min = 0.04;
  var x0 = math.min(p.x, o.x), x1 = math.max(p.x, o.x), y0 = math.min(p.y, o.y), y1 = math.max(p.y, o.y);
  if (x1 - x0 < min) {
    if (p.x < o.x) {
      x0 = o.x - min;
    } else {
      x1 = o.x + min;
    }
  }
  if (y1 - y0 < min) {
    if (p.y < o.y) {
      y0 = o.y - min;
    } else {
      y1 = o.y + min;
    }
  }
  x0 = x0.clamp(0.0, 1.0);
  x1 = x1.clamp(0.0, 1.0);
  y0 = y0.clamp(0.0, 1.0);
  y1 = y1.clamp(0.0, 1.0);
  return rectQuad(x0, y0, x1 - x0, y1 - y0);
}

/// مستطيل القص: الحافة [e] (0 فوق، 1 يمين، 2 تحت، 3 يسار) تنسحب.
Quad dragRectEdge(Quad q, int e, double dx, double dy) {
  final xs = [for (final p in q) p.x], ys = [for (final p in q) p.y];
  var x0 = xs.reduce(math.min), x1 = xs.reduce(math.max), y0 = ys.reduce(math.min), y1 = ys.reduce(math.max);
  const min = 0.04;
  switch (e) {
    case 0:
      y0 = (y0 + dy).clamp(0.0, y1 - min);
    case 1:
      x1 = (x1 + dx).clamp(x0 + min, 1.0);
    case 2:
      y1 = (y1 + dy).clamp(y0 + min, 1.0);
    default:
      x0 = (x0 + dx).clamp(0.0, x1 - min);
  }
  return rectQuad(x0, y0, x1 - x0, y1 - y0);
}

/// يحرك الإطار كله.
Quad moveQuad(Quad q, double dx, double dy) {
  final minX = q.map((p) => p.x).reduce((a, b) => a < b ? a : b);
  final maxX = q.map((p) => p.x).reduce((a, b) => a > b ? a : b);
  final minY = q.map((p) => p.y).reduce((a, b) => a < b ? a : b);
  final maxY = q.map((p) => p.y).reduce((a, b) => a > b ? a : b);
  final cdx = dx.clamp(-minX, 1 - maxX), cdy = dy.clamp(-minY, 1 - maxY);
  return [for (final p in q) NPoint(p.x + cdx, p.y + cdy)];
}

class _CornerEditor extends StatelessWidget {
  const _CornerEditor({
    required this.image,
    required this.iw,
    required this.ih,
    required this.quad,
    required this.onChanged,
    this.onStart,
    this.lockAspect,
    this.rect = false,
  });
  final Uint8List image;
  final double iw, ih;
  final Quad quad;
  final ValueChanged<Quad> onChanged;

  /// بداية سحب (زاوية أو حافة أو الإطار كله): يحفظ خطوة للتراجع.
  final VoidCallback? onStart;
  final double? lockAspect;

  /// مستطيل: الزاوية تسحب ويه الزاويتين الجنبها، وحواف تنسحب، والوسط يحرّك.
  final bool rect;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final scale = [c.maxWidth / iw, c.maxHeight / ih].reduce((a, b) => a < b ? a : b) * 0.94;
      final w = iw * scale, h = ih * scale;
      final ox = (c.maxWidth - w) / 2, oy = (c.maxHeight - h) / 2;
      Offset toPx(NPoint p) => Offset(ox + p.x * w, oy + p.y * h);
      return Directionality(
        textDirection: TextDirection.ltr,
        child: Stack(children: [
          Positioned(left: ox, top: oy, width: w, height: h, child: Image.memory(image, fit: BoxFit.fill, gaplessPlayback: true)),
          Positioned.fill(child: CustomPaint(painter: _QuadPainter([for (final p in quad) toPx(p)], Theme.of(context).colorScheme.primary))),
          if (lockAspect != null || rect)
            // سحب من الوسط يحرك الإطار كله
            Positioned(
              left: toPx(quad[0]).dx + 22,
              top: toPx(quad[0]).dy + 22,
              width: (toPx(quad[2]).dx - toPx(quad[0]).dx - 44).clamp(0, double.infinity),
              height: (toPx(quad[2]).dy - toPx(quad[0]).dy - 44).clamp(0, double.infinity),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanStart: (_) => onStart?.call(),
                onPanUpdate: (d) => onChanged(moveQuad(quad, d.delta.dx / w, d.delta.dy / h)),
                child: const Center(child: Icon(Icons.open_with_rounded, color: Colors.white70)),
              ),
            ),
          if (rect)
            for (var e = 0; e < 4; e++)
              Positioned(
                left: (toPx(quad[e]).dx + toPx(quad[(e + 1) % 4]).dx) / 2 - 20,
                top: (toPx(quad[e]).dy + toPx(quad[(e + 1) % 4]).dy) / 2 - 20,
                child: GestureDetector(
                  key: Key('crop_edge_$e'),
                  behavior: HitTestBehavior.opaque,
                  onPanStart: (_) => onStart?.call(),
                  onPanUpdate: (d) => onChanged(dragRectEdge(quad, e, d.delta.dx / w, d.delta.dy / h)),
                  child: Container(
                    width: 40,
                    height: 40,
                    alignment: Alignment.center,
                    child: Container(
                      width: e.isEven ? 26 : 10,
                      height: e.isEven ? 10 : 26,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(5),
                        color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.85),
                        border: Border.all(color: Colors.white, width: 2),
                      ),
                    ),
                  ),
                ),
              ),
          for (var i = 0; i < 4; i++)
            Positioned(
              left: toPx(quad[i]).dx - 22,
              top: toPx(quad[i]).dy - 22,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanStart: (_) => onStart?.call(),
                onPanUpdate: (d) {
                  final cur = toPx(quad[i]) + d.delta;
                  final np = NPoint(((cur.dx - ox) / w).clamp(0.0, 1.0), ((cur.dy - oy) / h).clamp(0.0, 1.0));
                  onChanged(lockAspect != null
                      ? dragLocked(quad, i, np, lockAspect!)
                      : rect
                          ? dragRectCorner(quad, i, np)
                          : [for (var j = 0; j < 4; j++) j == i ? np : quad[j]]);
                },
                child: Container(
                  width: 44,
                  height: 44,
                  alignment: Alignment.center,
                  child: Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.85),
                      border: Border.all(color: Colors.white, width: 2),
                    ),
                  ),
                ),
              ),
            ),
        ]),
      );
    });
  }
}

class _QuadPainter extends CustomPainter {
  _QuadPainter(this.pts, this.color);
  final List<Offset> pts;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()..addPolygon(pts, true);
    canvas.drawPath(path, Paint()..color = color.withValues(alpha: 0.18));
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5,
    );
  }

  @override
  bool shouldRepaint(covariant _QuadPainter old) => old.pts != pts || old.color != color;
}

enum _Crop { auto, free, rect }
