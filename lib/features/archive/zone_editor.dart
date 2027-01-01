import 'dart:io';
import 'dart:isolate';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;

import '../../core/archive/archive_store.dart';
import '../../core/archive/line_fit.dart';
import '../../core/archive/reader.dart';
import '../../core/ar_text.dart';
import '../common/ui.dart' show OnBar;
import '../common/danger.dart';

/// تعليم مواضع المعلومات على الصفحة الأولى: يختار الحقل ويرسم مربع عليه.
/// ينحفظ «شكل الوثيقة» وكل الوثائق الجاية من نفس النوع تنقرى منه.
class ZoneEditor extends StatefulWidget {
  const ZoneEditor({super.key, required this.image, required this.kind, this.existing, this.preview, this.autoDetect, this.initialField});

  /// الحقل المختار أول ما تنفتح الشاشة (مثل «اسم الوحدة» من زر «دلّه من وين ياخذ»).
  final String? initialField;

  /// تحديد تلقائي: يلكى «العدد/التاريخ/الموضوع» بالصفحة ويحدد المواضع (null = ما لكى).
  final Future<DocLayout?> Function()? autoDetect;
  final File image;
  final DocKind kind;
  final DocLayout? existing;

  /// يقرا المربع فوراً (حتى تتأكد إنه بمكانه): الحقل + المربع ← النص المقروء.
  final Future<String> Function(Zone zone)? preview;
  @override
  State<ZoneEditor> createState() => _ZoneEditorState();
}

/// بدالة مستقلة: دالة الخيط داخل الشاشة تأخذ الشاشة معها فيرفضها الخيط، ويبقى اللمس على «جارٍ تجهيز الصفحة».
Future<InkMap?> _inkOf(String path) => Isolate.run(() {
      final im = img.decodeImage(File(path).readAsBytesSync());
      return im == null ? null : InkMap.fromImage(img.bakeOrientation(im));
    });

class _ZoneEditorState extends State<ZoneEditor> {
  late final Map<String, Rect> _zones = {
    for (final z in widget.existing?.zones ?? const <Zone>[]) z.field: Rect.fromLTRB(z.l, z.t, z.r, z.b),
  };
  late String _field = _fields.contains(widget.initialField) ? widget.initialField! : _fields.first;
  Offset? _start;
  Rect? _drag;
  final _read = <String, String>{};

  /// تراجع: نسخ المربعات قبل كل تغيير (رسم أو مسح).
  final _history = <Map<String, Rect>>[];
  void _snapshot() {
    _history.add(Map.of(_zones));
    if (_history.length > 30) _history.removeAt(0);
  }

  /// تكبير/تصغير من الأزرار حول وسط الشاشة (بين الصفحة كاملة و×6). بعد التكبير تحرّك الصفحة بوضع «تكبير».
  void _scale(double f) {
    final m = _tc.value.clone();
    final cur = m.getMaxScaleOnAxis();
    final next = (cur * f).clamp(1.0, 6.0);
    if (next == cur) return;
    final size = context.size ?? const Size(400, 600);
    final c = Offset(size.width / 2, size.height / 2);
    final k = next / cur;
    m
      ..translate(c.dx, c.dy)
      ..scale(k, k)
      ..translate(-c.dx, -c.dy);
    setState(() => _tc.value = m);
  }

  void _undo() => setState(() {
        if (_history.isEmpty) return;
        final prev = _history.removeLast();
        _zones
          ..clear()
          ..addAll(prev);
        _read.removeWhere((k, _) => !_zones.containsKey(k));
      });
  /// طريقة التحديد: 'tap' لمسة على السطر (الأسهل، الافتراضي)، 'draw' رسم يدوي، 'zoom' تكبير وتحريك.
  String _mode = 'tap';
  bool get _zoom => _mode == 'zoom';
  InkMap? _inkMap;
  final _tc = TransformationController();
  late final _name = TextEditingController(text: widget.existing?.name ?? (widget.kind == DocKind.outgoing ? 'كتب وحدتي الصادرة' : 'كتب واردة'));
  Size? _imgSize;

  // التصنيف ما ينرسم: ينقرى من الختم بالصفحة كاملة ويتعلم من اختيارك
  List<String> get _fields => [
        for (final f in zoneFields.keys)
          if (f != 'grade' && (f != 'fileHand' || widget.kind == DocKind.incoming)) f
      ];

  /// تعديل المربع الموجود مثل مربع النص: سحب من داخله = تحريك، من زاويته = تغيير حجمه.
  String _edit = ''; // '' رسم جديد، 'move'، أو زاوية: 'tl' 'tr' 'bl' 'br'
  Rect? _orig;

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
    // خريطة الحبر للتحديد باللمس (بخيط منفصل حتى الشاشة ما تعلك)
    final path = widget.image.path;
    try {
      final m = await _inkOf(path);
      if (mounted) setState(() => _inkMap = m);
    } catch (_) {}
  }

  bool _autoBusy = false;

  Future<void> _auto() async {
    final f = widget.autoDetect;
    if (f == null) return;
    setState(() => _autoBusy = true);
    DocLayout? lay;
    try {
      lay = await f();
    } catch (_) {}
    if (!mounted) return;
    setState(() => _autoBusy = false);
    if (lay == null || lay.zones.isEmpty) {
      (ScaffoldMessenger.of(context)..hideCurrentSnackBar()).showSnackBar(const SnackBar(content: Text('لم يُعثر على «العدد/التاريخ/الموضوع» بوضوح: حدّدها باللمس')));
      return;
    }
    final found = lay;
    setState(() {
      _snapshot();
      for (final z in found.zones) {
        if (_fields.contains(z.field)) _zones[z.field] = Rect.fromLTRB(z.l, z.t, z.r, z.b);
      }
    });
    for (final z in found.zones) {
      if (_fields.contains(z.field)) await _done(z.field, Rect.fromLTRB(z.l, z.t, z.r, z.b));
    }
    if (mounted) {
      (ScaffoldMessenger.of(context)..hideCurrentSnackBar()).showSnackBar(SnackBar(
          content: Text('حُدّدت ${counted(found.zones.length, 'موضع')} من كلمات الكتاب: راجع «المقروء» لكل حقل، وصحّح ما يلزم، ثم احفظ')));
    }
  }

  /// لمسة على كلمة/رقم: يحدد السطر حولها وحده. لاسم الوحدة (أكثر من سطر) كل لمسة تضيف سطر.
  void _tapAt(Offset n) {
    final m = _inkMap;
    if (m == null) {
      (ScaffoldMessenger.of(context)..hideCurrentSnackBar()).showSnackBar(const SnackBar(content: Text('لحظة… جارٍ تجهيز الصفحة')));
      return;
    }
    final f = m.fitAt(n.dx, n.dy);
    if (f == null) {
      (ScaffoldMessenger.of(context)..hideCurrentSnackBar()).showSnackBar(const SnackBar(content: Text('لا توجد كتابة هنا: اضغط على الكلمة أو الرقم نفسه')));
      return;
    }
    var rect = Rect.fromLTRB(f.l, f.t, f.r, f.b);
    final field = _field;
    final old = _zones[field];
    if (field == 'unit' && old != null && !old.overlaps(rect)) rect = old.expandToInclude(rect);
    setState(() {
      _snapshot();
      _zones[field] = rect;
    });
    _done(field, rect);
  }

  static const _colors = {
    'issue': Colors.red,
    'date': Colors.blue,
    'subject': Colors.green,
    'unit': Colors.purple,
    'grade': Colors.orange,
    'fileHand': Colors.teal,
  };

  /// بعد ما ترسم: يقرا المربع ويعرض الي انقرى، وينتقل للحقل الجاي.
  Future<void> _done(String field, Rect r) async {
    final p = widget.preview;
    if (p == null) return;
    setState(() => _read[field] = '…جارٍ القراءة');
    String t;
    try {
      t = await p(Zone(field, r.left, r.top, r.right, r.bottom));
    } catch (_) {
      t = '';
    }
    if (mounted) setState(() => _read[field] = t.isEmpty ? '(لم يُقرأ شيء: كبّر الصفحة وارسم المربع على المكان بدقة)' : t);
  }

  @override
  void dispose() {
    _name.dispose();
    _tc.dispose();
    super.dispose();
  }

  /// اسم الحقل حسب النوع: بالصادر «الصادر منها الكتاب»، وبالوارد «الوارد منها الكتاب».
  String _label(String f) => f == 'unit'
      ? (widget.kind == DocKind.outgoing ? 'اسم الوحدة الصادر منها الكتاب' : 'اسم الوحدة الوارد منها الكتاب')
      : zoneFields[f]!;

  String _hint(String f) => switch (f) {
        'issue' => 'ارسم على الأرقام بعد «العدد/» (رقم الإضبارة والرقم المكتوب باليد) دون كلمة العدد',
        'date' => 'ارسم على أرقام التاريخ فقط',
        'subject' => 'ارسم على سطر الموضوع (يمكن أن يشمل كلمة «الموضوع»)',
        'grade' => 'ارسم على كلمة الختم في الأعلى (محدود، سري…)',
        'fileHand' => 'ارسم على رقم الإضبارة المكتوب باليد أعلى الكتاب (وبجانبه رقم الوارد)',
        _ => widget.kind == DocKind.outgoing
            ? 'ارسم على اسم وحدتك في الترويسة (أعلى اليمين)'
            : 'ارسم على اسم الجهة المرسلة في الترويسة (أعلى اليمين)',
      };

  @override
  Widget build(BuildContext context) {
    final isz = _imgSize;
    return Scaffold(
      appBar: AppBar(
        title: const Text('تعليم المواضع'),
        actions: [
          OnBar(child: TextButton.icon(
            key: const Key('archive_zone_undo'),
            icon: const Icon(Icons.undo_rounded),
            label: const Text('تراجع'),
            onPressed: _history.isEmpty ? null : _undo,
          )),
          OnBar(child: TextButton(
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
          )),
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
                label: Text(_label(f)),
                selected: _field == f,
                onSelected: (_) => setState(() => _field = f),
              ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Text(
              switch (_mode) {
                'zoom' => '🔍 وضع التكبير: كبّر بإصبعين وحرّك الصفحة، ثم عُد إلى «لمس»',
                'draw' => '① ${_label(_field)}: ${_hint(_field)}\n② اسحب قطرياً من زاوية إلى زاوية فوق المكان.',
                _ => '① اختر الحقل في الأعلى  ② ${_hint(_field).replaceFirst('ارسم على', 'اضغط على')}، فيُحدَّد السطر تلقائياً'
                    '${_field == 'unit' ? ' (لمسة لكل سطر من الاسم)' : ''}. للتعديل: اسحب المربع أو دوائر زواياه.',
              },
              style: Theme.of(context).textTheme.bodySmall),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 2, children: [
            if (widget.autoDetect != null)
              FilledButton.tonalIcon(
                key: const Key('archive_zone_auto'),
                icon: _autoBusy
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.auto_awesome_rounded),
                label: const Text('تلقائي'),
                onPressed: _autoBusy ? null : _auto,
              ),
            SegmentedButton<String>(
              key: const Key('archive_zone_mode'),
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: 'tap', icon: Icon(Icons.touch_app_rounded), label: Text('لمس')),
                ButtonSegment(value: 'draw', icon: Icon(Icons.edit_rounded), label: Text('رسم')),
                ButtonSegment(value: 'zoom', icon: Icon(Icons.zoom_in_rounded), label: Text('تكبير')),
              ],
              selected: {_mode},
              onSelectionChanged: (v) => setState(() => _mode = v.first),
            ),
            const SizedBox(width: 4),
            IconButton(key: const Key('archive_zone_zoom_in'), tooltip: 'تكبير', icon: const Icon(Icons.add_circle_outline_rounded), onPressed: () => _scale(1.5)),
            IconButton(key: const Key('archive_zone_zoom_out'), tooltip: 'تصغير', icon: const Icon(Icons.remove_circle_outline_rounded), onPressed: () => _scale(1 / 1.5)),
            IconButton(
                key: const Key('archive_zone_fit'),
                tooltip: 'الصفحة كاملة',
                icon: const Icon(Icons.fit_screen_rounded),
                onPressed: () => setState(() => _tc.value = Matrix4.identity())),
            if (_zones.isNotEmpty)
              IconButton(
                key: const Key('archive_zone_clear_all'),
                tooltip: 'مسح كل المربعات',
                icon: const Icon(Icons.layers_clear_rounded),
                onPressed: () => setState(() {
                  _snapshot();
                  _zones.clear();
                  _read.clear();
                }),
              ),
            if (_zones.containsKey(_field))
              TextButton.icon(
                key: const Key('archive_zone_clear'),
                icon: const DangerIcon(Icons.delete_outline_rounded),
                label: const DangerText('مسح المربع'),
                onPressed: () => setState(() {
                  _snapshot();
                  _zones.remove(_field);
                  _read.remove(_field);
                }),
              ),
          ]),
        ),
        if (_read[_field] != null)
          Container(
            key: const Key('archive_zone_read'),
            width: double.infinity,
            margin: const EdgeInsets.fromLTRB(12, 4, 12, 4),
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: (_colors[_field] ?? Colors.orange).withValues(alpha: 0.15),
              border: Border.all(color: _colors[_field] ?? Colors.orange),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text('${_label(_field)} ← المقروء: ${_read[_field]}', style: const TextStyle(fontWeight: FontWeight.w700)),
          ),
        if (widget.kind == DocKind.incoming)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: TextField(controller: _name, decoration: const InputDecoration(labelText: 'اسم الشكل (مثل اسم الجهة المرسلة)', isDense: true)),
          ),
        Expanded(
          child: isz == null
              ? const Center(child: CircularProgressIndicator())
              : LayoutBuilder(builder: (context, c) {
                  final sc = [c.maxWidth / isz.width, c.maxHeight / isz.height].reduce((a, b) => a < b ? a : b);
                  final w = isz.width * sc, h = isz.height * sc;
                  Offset norm(Offset p) => Offset((p.dx / w).clamp(0.0, 1.0), (p.dy / h).clamp(0.0, 1.0));
                  return InteractiveViewer(
                    transformationController: _tc,
                    panEnabled: _zoom,
                    scaleEnabled: _zoom,
                    maxScale: 6,
                    child: Center(
                    child: SizedBox(
                      width: w,
                      height: h,
                      child: GestureDetector(
                        key: const Key('archive_zone_canvas'),
                        onTapUp: _mode == 'tap' ? (d) => _tapAt(norm(d.localPosition)) : null,
                        onPanStart: _zoom
                            ? null
                            : (d) => setState(() {
                                  _start = norm(d.localPosition);
                                  _edit = '';
                                  _orig = _zones[_field];
                                  final o = _orig;
                                  if (o != null) {
                                    // الزوايا (مقبض بحجم إصبع) ثم داخل المربع
                                    final z = _tc.value.getMaxScaleOnAxis();
                                    final tol = Offset(18 / z / w, 18 / z / h);
                                    bool near(Offset a) => (a.dx - _start!.dx).abs() <= tol.dx && (a.dy - _start!.dy).abs() <= tol.dy;
                                    if (near(o.topLeft)) {
                                      _edit = 'tl';
                                    } else if (near(o.topRight)) {
                                      _edit = 'tr';
                                    } else if (near(o.bottomLeft)) {
                                      _edit = 'bl';
                                    } else if (near(o.bottomRight)) {
                                      _edit = 'br';
                                    } else if (o.inflate(tol.dx / 2).contains(_start!)) {
                                      _edit = 'move';
                                    }
                                  }
                                  // بوضع اللمس: السحب بس يحرك/يكبّر مربع موجود (ما يرسم جديد بالغلط)
                                  _drag = _edit.isEmpty ? (_mode == 'tap' ? null : Rect.fromPoints(_start!, _start!)) : o;
                                }),
                        onPanUpdate: _zoom
                            ? null
                            : (d) => setState(() {
                                  final p = norm(d.localPosition);
                                  final o = _orig;
                                  if (_edit.isEmpty || o == null) {
                                    if (_mode == 'tap') return;
                                    _drag = Rect.fromPoints(_start!, p);
                                  } else if (_edit == 'move') {
                                    final dx = (p.dx - _start!.dx).clamp(-o.left, 1 - o.right);
                                    final dy = (p.dy - _start!.dy).clamp(-o.top, 1 - o.bottom);
                                    _drag = o.shift(Offset(dx, dy));
                                  } else {
                                    final fixed = switch (_edit) {
                                      'tl' => o.bottomRight,
                                      'tr' => o.bottomLeft,
                                      'bl' => o.topRight,
                                      _ => o.topLeft,
                                    };
                                    _drag = Rect.fromPoints(fixed, p);
                                  }
                                }),
                        onPanEnd: _zoom
                            ? null
                            : (_) {
                                final r = _drag;
                                final editing = _edit.isNotEmpty;
                                setState(() => _drag = null);
                                if (r == null) return;
                                // مربع حقيقي بس (مو سحبة طولية أو لمسة): عرضه أكبر من ارتفاعه شوية على الأقل
                                if (r.width < 0.03 || r.height < 0.008 || (!editing && r.height > r.width * 1.5)) {
                                  if (!editing) {
                                    (ScaffoldMessenger.of(context)..hideCurrentSnackBar()).showSnackBar(const SnackBar(
                                        content: Text('لم يُرسم: اسحب قطرياً من زاوية إلى زاوية فوق المكان (العرض أكبر من الطول)')));
                                  }
                                  return;
                                }
                                if (editing && r == _orig) return;
                                final f = _field;
                                setState(() {
                                  _snapshot();
                                  _zones[f] = r;
                                });
                                _done(f, r);
                              },
                        child: Stack(fit: StackFit.expand, children: [
                          Image.file(widget.image, fit: BoxFit.fill, cacheWidth: 1600),
                          CustomPaint(
                              painter: _ZonePainter(
                                  {..._zones, if (_drag != null) (_edit.isEmpty ? '_drag' : _field): _drag!}, _colors,
                                  selected: _zoom ? null : _field,
                                  zoom: _tc.value.getMaxScaleOnAxis())),
                        ]),
                      ),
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
  _ZonePainter(this.zones, this.colors, {this.selected, this.zoom = 1});

  /// التكبير الحالي: المقابض والخطوط تبقى بنفس الحجم على الشاشة.
  final double zoom;
  final Map<String, Rect> zones;
  final Map<String, Color> colors;

  /// المربع المختار: يرسم مقابض بالزوايا (تحريك وتغيير حجم مثل مربع النص).
  final String? selected;

  @override
  void paint(Canvas canvas, Size size) {
    for (final e in zones.entries) {
      final r = Rect.fromLTRB(e.value.left * size.width, e.value.top * size.height, e.value.right * size.width, e.value.bottom * size.height);
      final c = colors[e.key] ?? Colors.orange;
      canvas.drawRect(r, Paint()..color = c.withValues(alpha: 0.15));
      canvas.drawRect(r, Paint()
        ..color = c
        ..style = PaintingStyle.stroke
        ..strokeWidth = (e.key == selected ? 2.5 : 1.5) / zoom);
      if (e.key == selected) {
        for (final p in [r.topLeft, r.topRight, r.bottomLeft, r.bottomRight]) {
          canvas.drawCircle(p, 6 / zoom, Paint()..color = Colors.white);
          canvas.drawCircle(p, 6 / zoom, Paint()
            ..color = c
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2 / zoom);
        }
      }
    }
  }

  @override
  bool shouldRepaint(_ZonePainter old) => true;
}
