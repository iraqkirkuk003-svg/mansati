import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../core/archive/archive_store.dart';
import '../../core/archive/reader.dart';

/// تعليم مواضع المعلومات على الصفحة الأولى: يختار الحقل ويرسم مربع عليه.
/// ينحفظ «شكل الوثيقة» وكل الوثائق الجاية من نفس النوع تنقرى منه.
class ZoneEditor extends StatefulWidget {
  const ZoneEditor({super.key, required this.image, required this.kind, this.existing});
  final File image;
  final DocKind kind;
  final DocLayout? existing;
  @override
  State<ZoneEditor> createState() => _ZoneEditorState();
}

class _ZoneEditorState extends State<ZoneEditor> {
  late final Map<String, Rect> _zones = {
    for (final z in widget.existing?.zones ?? const <Zone>[]) z.field: Rect.fromLTRB(z.l, z.t, z.r, z.b),
  };
  late String _field = _fields.first;
  Offset? _start;
  Rect? _drag;
  late final _name = TextEditingController(text: widget.existing?.name ?? (widget.kind == DocKind.outgoing ? 'كتب وحدتي الصادرة' : 'كتب واردة'));
  Size? _imgSize;

  List<String> get _fields => [for (final f in zoneFields.keys) if ((f != 'unit' && f != 'fileHand') || widget.kind == DocKind.incoming) f];

  @override
  void initState() {
    super.initState();
    _loadSize();
  }

  Future<void> _loadSize() async {
    final buf = await ui.ImmutableBuffer.fromUint8List(await widget.image.readAsBytes());
    final d = await ui.ImageDescriptor.encoded(buf);
    final s = Size(d.width.toDouble(), d.height.toDouble());
    d.dispose();
    buf.dispose();
    if (mounted) setState(() => _imgSize = s);
  }

  static const _colors = {'issue': Colors.red, 'date': Colors.blue, 'subject': Colors.green, 'unit': Colors.purple};

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  String _hint(String f) => switch (f) {
        'issue' => 'ارسم على الأرقام بعد «العدد/» (رقم الاضبارة والرقم المكتوب باليد) بدون كلمة العدد',
        'date' => 'ارسم على أرقام التاريخ بس',
        'subject' => 'ارسم على سطر الموضوع (ممكن يشمل كلمة «الموضوع»)',
        _ => 'ارسم على اسم الجهة المرسلة (رأس الكتاب)',
      };

  @override
  Widget build(BuildContext context) {
    final isz = _imgSize;
    return Scaffold(
      appBar: AppBar(
        title: const Text('تعليم المواضع'),
        actions: [
          TextButton(
            key: const Key('archive_zones_save'),
            onPressed: _zones.isEmpty
                ? null
                : () => Navigator.pop(
                    context,
                    DocLayout(
                      id: widget.existing?.id ?? newId(),
                      kind: widget.kind,
                      name: _name.text.trim(),
                      uses: widget.existing?.uses ?? 0,
                      zones: [for (final e in _zones.entries) Zone(e.key, e.value.left, e.value.top, e.value.right, e.value.bottom)],
                    )),
            child: const Text('حفظ'),
          ),
        ],
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: Wrap(spacing: 6, runSpacing: 6, children: [
            for (final f in _fields)
              ChoiceChip(
                key: Key('archive_zone_$f'),
                avatar: Icon(_zones.containsKey(f) ? Icons.check_circle_rounded : Icons.crop_free_rounded, size: 18, color: _colors[f]),
                label: Text(zoneFields[f]!),
                selected: _field == f,
                onSelected: (_) => setState(() => _field = f),
              ),
          ]),
        ),
        Padding(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4), child: Text(_hint(_field), style: Theme.of(context).textTheme.bodySmall)),
        if (widget.kind == DocKind.incoming)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: TextField(controller: _name, decoration: const InputDecoration(labelText: 'اسم الشكل (مثلاً اسم الجهة المرسلة)', isDense: true)),
          ),
        Expanded(
          child: isz == null
              ? const Center(child: CircularProgressIndicator())
              : LayoutBuilder(builder: (context, c) {
                  final sc = [c.maxWidth / isz.width, c.maxHeight / isz.height].reduce((a, b) => a < b ? a : b);
                  final w = isz.width * sc, h = isz.height * sc;
                  Offset norm(Offset p) => Offset((p.dx / w).clamp(0.0, 1.0), (p.dy / h).clamp(0.0, 1.0));
                  return Center(
                    child: SizedBox(
                      width: w,
                      height: h,
                      child: GestureDetector(
                        key: const Key('archive_zone_canvas'),
                        onPanStart: (d) => setState(() {
                          _start = norm(d.localPosition);
                          _drag = Rect.fromPoints(_start!, _start!);
                        }),
                        onPanUpdate: (d) => setState(() => _drag = Rect.fromPoints(_start!, norm(d.localPosition))),
                        onPanEnd: (_) => setState(() {
                          if (_drag != null && _drag!.width > 0.01 && _drag!.height > 0.005) {
                            _zones[_field] = _drag!;
                            // ينتقل للحقل الجاي الي ما تعلّم
                            final next = _fields.where((f) => !_zones.containsKey(f));
                            if (next.isNotEmpty) _field = next.first;
                          }
                          _drag = null;
                        }),
                        child: Stack(fit: StackFit.expand, children: [
                          Image.file(widget.image, fit: BoxFit.fill, cacheWidth: 1600),
                          CustomPaint(painter: _ZonePainter({..._zones, if (_drag != null) '_drag': _drag!}, _colors)),
                        ]),
                      ),
                    ),
                  );
                }),
        ),
      ]),
    );
  }
}

class _ZonePainter extends CustomPainter {
  _ZonePainter(this.zones, this.colors);
  final Map<String, Rect> zones;
  final Map<String, Color> colors;

  @override
  void paint(Canvas canvas, Size size) {
    for (final e in zones.entries) {
      final r = Rect.fromLTRB(e.value.left * size.width, e.value.top * size.height, e.value.right * size.width, e.value.bottom * size.height);
      final c = colors[e.key] ?? Colors.orange;
      canvas.drawRect(r, Paint()..color = c.withValues(alpha: 0.15));
      canvas.drawRect(r, Paint()
        ..color = c
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2);
    }
  }

  @override
  bool shouldRepaint(_ZonePainter old) => true;
}
