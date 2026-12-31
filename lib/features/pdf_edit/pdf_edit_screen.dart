import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:pdfrx/pdfrx.dart';

import '../../core/convert/fonts.dart';
import '../../core/errors.dart';
import '../../core/file_kind.dart';
import '../../core/pdf/pdf_edit.dart';
import '../common/output.dart';
import '../common/pick.dart';
import '../../core/ar_text.dart';
import '../common/ui.dart' show OnBar;

enum _Mode { text, add, image, erase }

/// محرر PDF: تعديل نص موجود، إضافة نص أو صورة، مسح منطقة، وطباعة الصفحة الحالية.
class PdfEditScreen extends StatefulWidget {
  const PdfEditScreen({super.key, required this.name, required this.bytes, this.initialPage = 0});
  final String name;
  final Uint8List bytes;
  final int initialPage;

  static Future<void> open(BuildContext context, String path, String name, {int page = 0}) async {
    final bytes = await File(path).readAsBytes();
    if (!context.mounted) return;
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => PdfEditScreen(name: name, bytes: bytes, initialPage: page)));
  }

  @override
  State<PdfEditScreen> createState() => _PdfEditScreenState();
}

class _PdfEditScreenState extends State<PdfEditScreen> {
  late Uint8List _bytes = widget.bytes;
  PdfDocument? _doc;
  late int _page = widget.initialPage;
  ui.Image? _image;
  PageGeom? _geom;
  List<PdfTextBlock> _blocks = [];
  final _edits = <PdfEdit>[];

  /// التراجع خطوة خطوة: نسخة من التعديلات قبل كل تغيير (حتى تعديل نفس النص مرتين يرجع للتعديل الأول).
  final _undo = <List<PdfEdit>>[];
  void _snap() {
    _undo.add(List.of(_edits));
    if (_undo.length > 100) _undo.removeAt(0);
  }

  void _undoStep() => setState(() {
        if (_undo.isEmpty) return;
        _edits
          ..clear()
          ..addAll(_undo.removeLast());
      });
  var _mode = _Mode.text;
  Offset? _dragStart, _dragEnd;
  String? _error;
  var _loading = true;

  @override
  void initState() {
    super.initState();
    _open();
  }

  @override
  void dispose() {
    _image?.dispose();
    _doc?.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    try {
      await pdfrxFlutterInitialize();
      final old = _doc;
      _doc = await PdfDocument.openData(_bytes, sourceName: widget.name);
      await old?.dispose();
      if (_page >= _doc!.pages.length) _page = 0;
      await _loadPage();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = friendlyError(e);
        _loading = false;
      });
    }
  }

  Future<void> _loadPage() async {
    if (!mounted) return;
    setState(() => _loading = true);
    final doc = _doc!;
    final r = await loadTextBlocks(doc, _page);
    final g = r.geom;
    // دقة العرض: حوالي 2 بكسل لكل نقطة، بس أطول ضلع ما يتجاوز 2400 بكسل
    // (ملفات الماسحات تكون صفحاتها ضخمة، وصورة 5000×7000 تخلّص ذاكرة الهاتف ويتسكر البرنامج)
    final longest = g.displayWidth > g.displayHeight ? g.displayWidth : g.displayHeight;
    final scale = (2400 / longest).clamp(0.05, 2.0);
    final page = doc.pages[_page];
    final pw = (g.displayWidth * scale).round(), ph = (g.displayHeight * scale).round();
    final pi = await page.render(
      width: pw,
      height: ph,
      fullWidth: pw.toDouble(),
      fullHeight: ph.toDouble(),
      backgroundColor: 0xFFFFFFFF,
    );
    final image = pi == null ? null : await pi.createImage();
    // لون الخلفية حول كل نص (حتى المعاينة تغطي النص القديم بلون الصفحة، مو بالأبيض)
    final bg = <PdfTextBlock, Color>{};
    if (pi != null) {
      for (final b in r.blocks) {
        bg[b] = _ringColor(pi.pixels, pi.width, pi.height, b.rect, scale);
      }
    }
    pi?.dispose();
    if (!mounted) {
      image?.dispose();
      return;
    }
    setState(() {
      _image?.dispose();
      _image = image;
      _geom = g;
      _blocks = r.blocks;
      _bg = bg;
      _loading = false;
    });
  }

  Map<PdfTextBlock, Color> _bg = const {};

  /// أكثر لون يتكرر بإطار رفيع حوالين المستطيل (صورة BGRA).
  static Color _ringColor(Uint8List px, int w, int h, DRect r, double scale) {
    final counts = <int, int>{};
    final sums = <int, List<int>>{};
    void at(double x, double y) {
      final xi = (x * scale).round(), yi = (y * scale).round();
      if (xi < 0 || yi < 0 || xi >= w || yi >= h) return;
      final o = (yi * w + xi) * 4;
      final key = (px[o + 2] & 0xF0) << 16 | (px[o + 1] & 0xF0) << 8 | (px[o] & 0xF0);
      final sm = sums[key] ??= [0, 0, 0];
      sm[0] += px[o + 2];
      sm[1] += px[o + 1];
      sm[2] += px[o];
      counts[key] = (counts[key] ?? 0) + 1;
    }
    const pad = 3.0;
    final l = r.left - pad, t = r.top - pad, rr = r.right + pad, bb = r.bottom + pad;
    final stepX = ((rr - l) / 40).clamp(0.5, 20.0), stepY = ((bb - t) / 12).clamp(0.5, 20.0);
    for (var x = l; x <= rr; x += stepX) {
      at(x, t);
      at(x, bb);
    }
    for (var y = t; y <= bb; y += stepY) {
      at(l, y);
      at(rr, y);
    }
    if (counts.isEmpty) return Colors.white;
    final best = counts.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
    return Color(0xFF000000 | ((sums[best]![0] ~/ counts[best]!) << 16 | (sums[best]![1] ~/ counts[best]!) << 8 | (sums[best]![2] ~/ counts[best]!)));
  }

  List<PdfEdit> get _pageEdits => _edits.where((e) => e.page == _page).toList();

  /// نص الصفحة الممسوحة ضوئياً (طبقة تعرف ضوئي خاطئة): ما ينعدل كنص.
  bool get _scanned => _blocks.isNotEmpty && _blocks.every((b) => looksGarbled(b.text));

  Future<void> _explainGarbled() => showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          icon: const Icon(Icons.document_scanner_rounded),
          title: const Text('هذا النص غير قابل للتعديل'),
          content: const Text(
              'هذه الصفحة صورة ممسوحة ضوئياً، والنص الظاهر فيها جزء من الصورة. أما النص المخفي المرفق بها فقد استُخرج بالتعرف الضوئي بشكل خاطئ، لذلك يظهر رموزاً غير مفهومة.\n\n'
              'للتعديل: اختر «مسح» واسحب مربعاً على الكلمة لإزالتها، ثم اختر «نص جديد» واكتب النص الصحيح مكانها.'),
          actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('فهمت'))],
        ),
      );

  Future<void> _editBlock(PdfTextBlock b) async {
    if (looksGarbled(b.text)) return _explainGarbled();
    final prev = _edits.whereType<ReplaceTextEdit>().where((e) => identical(e.block, b)).firstOrNull;
    final res = await _textDialog(
      title: 'تعديل النص',
      text: prev?.text ?? b.text,
      size: prev?.fontSize ?? b.fontSize,
      color: prev?.color ?? b.color,
    );
    if (res == null) return;
    if (mounted) setState(() {
      _snap();
      _edits.removeWhere((e) => e is ReplaceTextEdit && identical(e.block, b));
      if (res.text != b.text || res.size != b.fontSize || res.color != b.color) {
        _edits.add(ReplaceTextEdit(b, res.text, fontSize: res.size, color: res.color));
      }
    });
  }

  Future<void> _addText(Offset p) async {
    final res = await _textDialog(title: 'نص جديد', text: '', size: 14, color: 0xFF000000);
    if (res == null || res.text.trim().isEmpty) return;
    if (mounted) setState(() {
      _snap();
      _edits.add(AddTextEdit(_page, p.dx, p.dy, res.text, fontSize: res.size, color: res.color));
    });
  }

  Future<void> _addImage(Offset p) async {
    final f = await pickStoredFiles(context, kinds: {FileKind.image}, multiple: false, title: 'اختر صورة');
    if (f.isEmpty) return;
    final raw = await File(f.first.path).readAsBytes();
    final decoded = img.decodeImage(raw);
    if (decoded == null) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تعذّرت قراءة الصورة')));
      return;
    }
    final png = img.encodePng(decoded);
    final g = _geom!;
    var w = g.displayWidth * 0.3;
    var h = w * decoded.height / decoded.width;
    if (!mounted) return;
    final width = await showDialog<double>(
      context: context,
      builder: (ctx) {
        var v = w;
        return StatefulBuilder(
          builder: (ctx, set) => AlertDialog(
            title: const Text('حجم الصورة'),
            content: Column(mainAxisSize: MainAxisSize.min, children: [
              Text('العرض: ${v.round()} نقطة'),
              Slider(min: 20, max: g.displayWidth, value: v, onChanged: (x) => set(() => v = x)),
            ]),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
              FilledButton(onPressed: () => Navigator.pop(ctx, v), child: const Text('إضافة')),
            ],
          ),
        );
      },
    );
    if (width == null) return;
    w = width;
    h = w * decoded.height / decoded.width;
    if (mounted) setState(() {
      _snap();
      _edits.add(AddImageEdit(_page, DRect(p.dx - w / 2, p.dy - h / 2, p.dx + w / 2, p.dy + h / 2), png));
    });
  }

  Future<({String text, double size, int color})?> _textDialog(
      {required String title, required String text, required double size, required int color}) {
    final ctrl = TextEditingController(text: text);
    const colors = [0xFF000000, 0xFF1D4ED8, 0xFFDC2626, 0xFF15803D, 0xFF7C3AED, 0xFFFFFFFF];
    return showDialog(
      context: context,
      builder: (ctx) {
        var s = size.clamp(4, 72).toDouble();
        var c = color;
        return StatefulBuilder(
          builder: (ctx, set) => AlertDialog(
            title: Text(title),
            content: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                TextField(key: const Key('pdf_text_field'), controller: ctrl, autofocus: true, maxLines: null),
                const SizedBox(height: 12),
                Row(children: [
                  Text('الحجم ${s.toStringAsFixed(1)}'),
                  Expanded(child: Slider(min: 4, max: 72, value: s, onChanged: (x) => set(() => s = x))),
                ]),
                Wrap(spacing: 8, children: [
                  for (final k in colors)
                    InkWell(
                      onTap: () => set(() => c = k),
                      child: CircleAvatar(
                        radius: 14,
                        backgroundColor: Colors.grey,
                        child: CircleAvatar(
                          radius: c == k ? 9 : 12,
                          backgroundColor: Color(k),
                        ),
                      ),
                    ),
                ]),
              ]),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
              FilledButton(
                key: const Key('pdf_text_ok'),
                onPressed: () => Navigator.pop(ctx, (text: ctrl.text, size: s, color: c)),
                child: const Text('تم'),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<Uint8List?> _applied() async {
    if (_edits.isEmpty) return _bytes;
    final res = await runTask<PdfEditResult>(context, 'جارٍ حفظ التعديلات...', (_) async {
      return applyPdfEdits(_bytes, List.of(_edits), await loadPdfFonts());
    });
    return res?.bytes;
  }

  Future<void> _save() async {
    final n = _edits.length;
    final out = await _applied();
    if (out == null || !mounted) return;
    final base = baseName(widget.name);
    await deliverOutputs(context, [('$base - معدّل.pdf', out)], op: 'تعديل PDF: $base', changes: ['${counted(n, 'تعديل')}']);
    if (!mounted) return;
    setState(() {
      _bytes = out;
      _edits.clear();
      _undo.clear(); // بعد الحفظ الملف الجديد هو الأساس
    });
    await _open();
  }

  Future<void> _printPage() async {
    try {
      final out = await _applied();
      if (out == null || !mounted) return;
      await printPdfWithChoice(context, out, baseName(widget.name), current: _page);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذّرت الطباعة: ${friendlyError(e)}')));
      }
    }
  }

  Future<bool> _confirmLeave() async {
    if (_edits.isEmpty) return true;
    final r = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تعديلات غير محفوظة'),
        content: const Text('هل تريد الخروج دون حفظ؟'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('رجوع')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('خروج دون حفظ')),
        ],
      ),
    );
    return r ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final pages = _doc?.pages.length ?? 0;
    return PopScope(
      canPop: _edits.isEmpty,
      onPopInvokedWithResult: (did, _) async {
        if (did) return;
        if (await _confirmLeave() && context.mounted) {
          _edits.clear();
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('تعديل PDF'),
          actions: [
            OnBar(child: IconButton(
              key: const Key('pdf_undo'),
              tooltip: 'تراجع خطوة واحدة',
              onPressed: _undo.isEmpty ? null : _undoStep,
              icon: const Icon(Icons.undo_rounded),
            )),
            OnBar(child: IconButton(
              key: const Key('pdf_print_page'),
              tooltip: 'طباعة: الصفحة الحالية أو كل الصفحات أو صفحات محددة',
              onPressed: _doc == null ? null : _printPage,
              icon: const Icon(Icons.print_rounded),
            )),
            OnBar(child: IconButton(
              key: const Key('pdf_save'),
              tooltip: 'حفظ',
              onPressed: _edits.isEmpty ? null : _save,
              icon: const Icon(Icons.save_rounded),
            )),
          ],
        ),
        body: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
            child: SegmentedButton<_Mode>(
              key: const Key('pdf_mode'),
              showSelectedIcon: false,
              // الأيقونة فوگ الاسم وبسطر واحد: بشاشة الهاتف الضيقة جان الاسم ينكسر حرف حرف
              segments: [
                for (final (m, icon, name) in const [
                  (_Mode.text, Icons.edit_rounded, 'تعديل نص'),
                  (_Mode.add, Icons.text_fields_rounded, 'نص جديد'),
                  (_Mode.image, Icons.image_rounded, 'صورة'),
                  (_Mode.erase, Icons.auto_fix_off_rounded, 'مسح'),
                ])
                  ButtonSegment(
                    value: m,
                    tooltip: name,
                    label: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Icon(icon, size: 20),
                        const SizedBox(height: 2),
                        Text(name, maxLines: 1, softWrap: false),
                      ]),
                    ),
                  ),
              ],
              style: const ButtonStyle(
                padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 4, vertical: 6)),
                visualDensity: VisualDensity.standard,
              ),
              selected: {_mode},
              onSelectionChanged: (s) => setState(() => _mode = s.first),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Text(
              switch (_mode) {
                _Mode.text => _scanned
                    ? 'هذه الصفحة صورة ممسوحة ضوئياً: استخدم «مسح» ثم «نص جديد» لتعديل الكلمات'
                    : 'اضغط على أي نص في الصفحة لتعديله',
                _Mode.add => 'اضغط في المكان الذي تريد الكتابة فيه',
                _Mode.image => 'اضغط في المكان الذي تريد وضع الصورة فيه',
                _Mode.erase => 'اسحب مربعاً على ما تريد مسحه',
              },
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          Expanded(child: _body()),
          if (pages > 1)
            Directionality(
              textDirection: TextDirection.ltr,
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                IconButton(tooltip: 'الصفحة السابقة', 
                  onPressed: _page > 0 && !_loading ? () => _goto(_page - 1) : null,
                  icon: const Icon(Icons.chevron_left_rounded),
                ),
                Text('صفحة ${_page + 1} من $pages'),
                IconButton(tooltip: 'الصفحة التالية', 
                  onPressed: _page < pages - 1 && !_loading ? () => _goto(_page + 1) : null,
                  icon: const Icon(Icons.chevron_right_rounded),
                ),
              ]),
            ),
        ]),
      ),
    );
  }

  void _goto(int p) {
    setState(() => _page = p);
    _loadPage();
  }

  Widget _body() {
    if (_error != null) return Center(child: Text('تعذّر فتح الملف:\n$_error', textAlign: TextAlign.center));
    final g = _geom, im = _image;
    if (g == null || im == null) return const Center(child: CircularProgressIndicator());
    return InteractiveViewer(
      maxScale: 6,
      panEnabled: _mode != _Mode.erase,
      scaleEnabled: _mode != _Mode.erase,
      child: Center(
        child: AspectRatio(
          aspectRatio: g.displayWidth / g.displayHeight,
          child: LayoutBuilder(builder: (context, c) {
            final k = c.maxWidth / g.displayWidth;
            Offset toPt(Offset o) => Offset(o.dx / k, o.dy / k);
            return GestureDetector(
              onTapUp: (d) {
                final p = toPt(d.localPosition);
                switch (_mode) {
                  case _Mode.text:
                    final hit = _blocks.where((b) => DRect(b.rect.left - 3, b.rect.top - 3, b.rect.right + 3, b.rect.bottom + 3)
                        .containsPoint(p.dx, p.dy));
                    if (hit.isNotEmpty) _editBlock(hit.reduce((a, b) => a.rect.area <= b.rect.area ? a : b));
                  case _Mode.add:
                    _addText(p);
                  case _Mode.image:
                    _addImage(p);
                  case _Mode.erase:
                    break;
                }
              },
              onPanStart: _mode == _Mode.erase ? (d) => setState(() => _dragStart = _dragEnd = toPt(d.localPosition)) : null,
              onPanUpdate: _mode == _Mode.erase ? (d) => setState(() => _dragEnd = toPt(d.localPosition)) : null,
              onPanEnd: _mode == _Mode.erase
                  ? (_) {
                      final a = _dragStart, b = _dragEnd;
                      setState(() {
                        if (a != null && b != null && (a - b).distance > 4) {
                          _snap();
                          _edits.add(EraseEdit(_page, DRect(a.dx, a.dy, b.dx, b.dy).normalized()));
                        }
                        _dragStart = _dragEnd = null;
                      });
                    }
                  : null,
              child: Stack(children: [
                Positioned.fill(child: RawImage(image: im, fit: BoxFit.fill)),
                Positioned.fill(
                  child: CustomPaint(
                    painter: _EditsPainter(
                      bg: _bg,
                      k: k,
                      blocks: _mode == _Mode.text ? [for (final b in _blocks) if (!looksGarbled(b.text)) b] : const [],
                      edits: _pageEdits,
                      drag: _dragStart != null && _dragEnd != null
                          ? DRect(_dragStart!.dx, _dragStart!.dy, _dragEnd!.dx, _dragEnd!.dy).normalized()
                          : null,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                ),
                if (_loading) const Positioned.fill(child: Center(child: CircularProgressIndicator())),
              ]),
            );
          }),
        ),
      ),
    );
  }
}

class _EditsPainter extends CustomPainter {
  _EditsPainter({required this.k, required this.blocks, required this.edits, required this.drag, required this.color, this.bg = const {}});
  final Map<PdfTextBlock, Color> bg;
  final double k;
  final List<PdfTextBlock> blocks;
  final List<PdfEdit> edits;
  final DRect? drag;
  final Color color;

  Rect _r(DRect d) => Rect.fromLTRB(d.left * k, d.top * k, d.right * k, d.bottom * k);

  /// نفس خط الملف الناتج (نوتو نسخ) وبمقاييسه الطبيعية، حتى المعاينة تطابق المحفوظ.
  /// [centerY]: يتوسّط عمودياً على هالخط (مثل الناتج)، وإلا يبدأ من [at].
  void _text(Canvas canvas, String s, Offset at, double size, int color, {bool rtl = false, double? right, double? centerY}) {
    final tp = TextPainter(
      text: TextSpan(text: s, style: TextStyle(fontFamily: 'NotoNaskh', fontSize: size * k, color: Color(color))),
      textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
    )..layout();
    final y = centerY == null ? at.dy : centerY - tp.height / 2;
    tp.paint(canvas, Offset(rtl && right != null ? right - tp.width : at.dx, y));
  }

  @override
  void paint(Canvas canvas, Size size) {
    final outline = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = color.withValues(alpha: 0.45);
    for (final b in blocks) {
      canvas.drawRect(_r(b.rect).inflate(1.5), outline);
    }
    final white = Paint()..color = Colors.white;
    for (final e in edits) {
      switch (e) {
        case ReplaceTextEdit():
          final r = _r(e.block.rect).inflate(1);
          canvas.drawRect(r, Paint()..color = bg[e.block] ?? Colors.white);
          final rtl = e.text.runes.any((c) => c >= 0x600 && c <= 0x6FF);
          _text(canvas, e.text, Offset(r.left, 0), e.fontSize, e.color, rtl: rtl, right: r.right, centerY: r.center.dy);
          canvas.drawRect(r, outline..color = Colors.green);
        case AddTextEdit():
          final rtl = e.text.runes.any((c) => c >= 0x600 && c <= 0x6FF);
          _text(canvas, e.text, Offset(e.x * k, e.y * k), e.fontSize, e.color, rtl: rtl, right: e.x * k);
        case AddImageEdit():
          canvas.drawRect(_r(e.rect), Paint()..color = Colors.blueGrey.withValues(alpha: 0.35));
          canvas.drawRect(_r(e.rect), outline..color = Colors.blue);
        case EraseEdit():
          canvas.drawRect(_r(e.rect), white);
          canvas.drawRect(_r(e.rect), outline..color = Colors.red);
      }
    }
    if (drag != null) {
      canvas.drawRect(_r(drag!), Paint()..color = Colors.red.withValues(alpha: 0.2));
    }
  }

  @override
  bool shouldRepaint(covariant _EditsPainter old) => true;
}
