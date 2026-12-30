import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:image/image.dart' as img;

import '../../core/account/accounts.dart';
import '../../core/account/avatar.dart';
import '../../core/errors.dart';

/// صورة الحساب الدائرية: الصورة إن وُجدت، وإلا أول حرف من الاسم.
class AccountAvatar extends StatefulWidget {
  const AccountAvatar({super.key, required this.account, this.radius = 20});
  final NexaAccount? account;
  final double radius;

  @override
  State<AccountAvatar> createState() => _AccountAvatarState();
}

class _AccountAvatarState extends State<AccountAvatar> {
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(AccountAvatar old) {
    super.didUpdateWidget(old);
    if (old.account?.uid != widget.account?.uid) _load();
  }

  void _load() {
    final uid = widget.account?.uid;
    if (uid == null || AvatarStore.isLoaded(uid)) return;
    AvatarStore.load(uid).then((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final a = widget.account;
    return ValueListenableBuilder<int>(
      valueListenable: AvatarStore.changes,
      builder: (context, _, __) {
        final photo = a == null ? null : AvatarStore.cached(a.uid);
        if (a == null) {
          return CircleAvatar(
              radius: widget.radius, backgroundColor: cs.surfaceContainerHighest, child: Icon(Icons.person_outline_rounded, size: widget.radius * 1.1, color: cs.onSurfaceVariant));
        }
        if (photo != null) return CircleAvatar(radius: widget.radius, backgroundColor: cs.surfaceContainerHighest, backgroundImage: MemoryImage(photo));
        final l = a.label.trim();
        return CircleAvatar(
          radius: widget.radius,
          backgroundColor: cs.primary,
          child: Text(l.isEmpty ? '?' : l.characters.first.toUpperCase(),
              style: TextStyle(fontSize: widget.radius * 0.85, height: 1.2, fontWeight: FontWeight.w700, color: cs.onPrimary)),
        );
      },
    );
  }
}

Uint8List _toUpright(Uint8List b) {
  final im = img.decodeImage(b);
  if (im == null) throw const FormatException('تعذّرت قراءة الصورة');
  final up = img.bakeOrientation(im);
  final big = math.max(up.width, up.height);
  return img.encodeJpg(big > 1600 ? img.copyResize(up, width: up.width >= up.height ? 1600 : null, height: up.width >= up.height ? null : 1600, interpolation: img.Interpolation.average) : up, quality: 92);
}

Uint8List _pngToJpg(Uint8List png) => img.encodeJpg(img.copyResize(img.decodePng(png)!, width: 512, height: 512, interpolation: img.Interpolation.average), quality: 90);

/// ضبط الصورة داخل الدائرة: تحريك وتكبير، ثم حفظ مربع 512×512. ترجع null عند الإلغاء.
class AvatarCropScreen extends StatefulWidget {
  const AvatarCropScreen({super.key, required this.bytes});
  final Uint8List bytes;

  @override
  State<AvatarCropScreen> createState() => _AvatarCropScreenState();
}

class _AvatarCropScreenState extends State<AvatarCropScreen> {
  final _shot = GlobalKey();
  final _view = TransformationController();
  Uint8List? _img;
  Size _size = Size.zero;
  double _side = 0;
  String? _err;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _prepare();
  }

  @override
  void dispose() {
    _view.dispose();
    super.dispose();
  }

  Future<void> _prepare() async {
    try {
      final b = await compute(_toUpright, widget.bytes);
      final codec = await ui.instantiateImageCodec(b);
      final f = (await codec.getNextFrame()).image;
      final size = Size(f.width.toDouble(), f.height.toDouble());
      f.dispose();
      codec.dispose();
      if (mounted) {
        setState(() {
          _img = b;
          _size = size;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _err = friendlyError(e));
    }
  }

  /// الصورة تغطي المربع كله من البداية، وفي وسطها.
  void _fit(double side) {
    if (_side == side) return;
    _side = side;
    final k = side / math.min(_size.width, _size.height);
    _view.value = Matrix4.identity()..translateByDouble((side - _size.width * k) / 2, (side - _size.height * k) / 2, 0, 1);
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    try {
      final rb = _shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final im = await rb.toImage(pixelRatio: 640 / rb.size.width);
      final png = (await im.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
      im.dispose();
      final jpg = await compute(_pngToJpg, png);
      if (mounted) Navigator.pop(context, jpg);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _err = friendlyError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final b = _img;
    return Scaffold(
      appBar: AppBar(title: const Text('ضبط الصورة')),
      body: SafeArea(
        child: Column(children: [
          Expanded(
            child: _err != null
                ? Center(child: Text(_err!))
                : b == null
                    ? const Center(child: CircularProgressIndicator())
                    : LayoutBuilder(builder: (context, box) {
                        final side = math.min(math.min(box.maxWidth, box.maxHeight) - 32, 460.0);
                        _fit(side);
                        final k = side / math.min(_size.width, _size.height);
                        return Center(
                          child: SizedBox(
                            width: side,
                            height: side,
                            child: Stack(fit: StackFit.expand, children: [
                              RepaintBoundary(
                                key: _shot,
                                child: ClipRect(
                                  child: ColoredBox(
                                    color: Colors.white,
                                    child: InteractiveViewer(
                                      transformationController: _view,
                                      constrained: false,
                                      minScale: 1,
                                      maxScale: 6,
                                      child: Image.memory(b, width: _size.width * k, height: _size.height * k, fit: BoxFit.fill, filterQuality: FilterQuality.medium),
                                    ),
                                  ),
                                ),
                              ),
                              const IgnorePointer(child: CustomPaint(painter: _Ring())),
                            ]),
                          ),
                        );
                      }),
          ),
          const Padding(padding: EdgeInsets.fromLTRB(24, 0, 24, 8), child: Text('حرّك الصورة بإصبعك وكبّرها بإصبعين (أو بعجلة الفأرة) حتى يظهر وجهك داخل الدائرة.', textAlign: TextAlign.center)),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            child: Row(children: [
              Expanded(child: OutlinedButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('إلغاء'))),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: FilledButton.icon(key: const Key('avatar_save'), onPressed: b == null || _busy ? null : _save, icon: const Icon(Icons.check_rounded), label: const Text('حفظ الصورة')),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _Ring extends CustomPainter {
  const _Ring();
  @override
  void paint(Canvas canvas, Size size) {
    final r = Offset.zero & size;
    final hole = Path()
      ..addRect(r)
      ..addOval(r.deflate(2))
      ..fillType = PathFillType.evenOdd;
    canvas.drawPath(hole, Paint()..color = Colors.black.withValues(alpha: 0.55));
    canvas.drawOval(
        r.deflate(2),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5
          ..color = Colors.white);
  }

  @override
  bool shouldRepaint(_Ring old) => false;
}
