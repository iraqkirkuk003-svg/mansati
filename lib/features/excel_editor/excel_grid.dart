import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../../core/draw/chart_draw.dart';
import '../../core/excel/formula_refs.dart';
import '../../core/excel/number_format.dart';
import '../../core/excel/sheet_objects.dart';
import '../../core/excel/xlsx_edit.dart';
import '../../core/excel/xlsx_more.dart';
import '../../core/excel/xlsx_pkg.dart';

/// جدول محرر إكسل: يُرسم مباشرة على اللوحة (لا قطعة لكل خلية)، فالتمرير سلس مهما كبر الملف. فيه تجميد الألواح،
/// امتداد النص فوق الخلايا الفارغة، الحدود بأنواعها، التنسيق الشرطي، الصور والرسوم، التكبير، وتغيير العرض والارتفاع بالسحب.

const gridHeadW = 46.0, gridHeadH = 26.0;

/// خطوط بديلة حسب نوع خط الملف (النسخي للخطوط الرسمية، والواضح لغيرها).
List<String> gridFallback(String? font) =>
    RegExp('times|traditional|simplified|naskh|amiri|sakkal|andalus|cambria|georgia|garamond', caseSensitive: false).hasMatch(font ?? '') ? const ['NotoNaskh', 'IBMPlexArabic'] : const ['IBMPlexArabic', 'NotoNaskh'];

/// قياسات الجدول بالبكسل عند تكبير 100%، محسوبة مرة واحدة بعد كل تعديل.
class GridLayout {
  GridLayout(XSheet s, CellLook Function(int?) look, double minWidth, double minHeight) {
    lastRow = s.maxRow;
    lastCol = s.maxCol;
    final fmt = s.doc.rootElement.childElements.where((e) => e.localName == 'sheetFormatPr').firstOrNull;
    final defW = double.tryParse(fmt?.getAttribute('defaultColWidth') ?? '') ?? 9.140625, defH = (double.tryParse(fmt?.getAttribute('defaultRowHeight') ?? '') ?? 15) * 4 / 3;
    final widths = columnWidths(s), hidden = hiddenCols(s);
    for (final m in s.merges) {
      final r = parseRange(m);
      if (r != null) merges.add(r);
    }
    for (var c = 0, w = 0.0; c < 16384 && (c < math.max(8, lastCol + 4) || w < minWidth); c++) {
      colW.add(hidden.contains(c) ? 0 : (colPx(widths[c] ?? defW)));
      w += colW[c];
    }
    cols = colW.length;
    var x = 0.0;
    for (final w in colW) {
      colX.add(x);
      x += w;
    }
    width = x;
    var y = 0.0;
    for (var r = 0; r < 1048576 && (r < math.max(40, lastRow + 21) || y < minHeight); r++) {
      final h = rowHidden(s, r) ? 0.0 : _height(s, r, look, defH);
      if (h == 0) filtered = true;
      rowH.add(h);
      rowY.add(y);
      y += h;
    }
    height = y;
    rows = rowH.length;
    // دمج كل صف: للبحث السريع أثناء الرسم
    for (final m in merges) {
      for (var r = m.$1; r <= math.min(m.$3, rows - 1); r++) {
        (byRow[r] ??= []).add(m);
      }
    }
  }

  double _height(XSheet s, int r, CellLook Function(int?) look, double base) {
    final row = s.rows[r];
    if (row == null) return base;
    double? ht;
    var custom = false;
    for (final a in row.attrs) {
      if (a.name.local == 'ht') ht = double.tryParse(a.value);
      if (a.name.local == 'customHeight') custom = a.value == '1' || a.value == 'true';
    }
    if (ht != null && custom) return ht * 4 / 3;
    var h = ht == null ? base : ht * 4 / 3;
    for (final e in row.cells.entries) {
      final x = e.value;
      if (x.style == null || x.text.isEmpty) continue;
      final l = look(x.style);
      if (l.rotation != 0) continue;
      final size = (l.size ?? 11) * 4 / 3;
      if (merges.any((m) => r >= m.$1 && r <= m.$3 && e.key >= m.$2 && e.key <= m.$4)) continue;
      var lines = 1;
      if (l.wrap && e.key < colW.length) {
        for (final p in x.text.split('\n')) {
          lines += math.max(1, (p.length * size * 0.5 / math.max(8, colW[e.key] - 6)).ceil());
        }
        lines--;
      }
      h = math.max(h, size * 1.36 * lines);
    }
    return math.min(h, 546);
  }

  late final int cols, rows, lastRow, lastCol;
  late final double width, height;
  final colW = <double>[], colX = <double>[], rowY = <double>[], rowH = <double>[];
  final merges = <(int, int, int, int)>[];
  final byRow = <int, List<(int, int, int, int)>>{};
  bool filtered = false;

  int colAt(double x) => _at(colX, x);
  int rowAt(double y) => _at(rowY, y);

  /// آخر عنصر يبدأ عند [v] أو قبله (المخفي بعرض صفر لا يُختار).
  static int _at(List<double> a, double v) {
    var lo = 0, hi = a.length - 1;
    while (lo < hi) {
      final m = (lo + hi + 1) >> 1;
      a[m] <= v ? lo = m : hi = m - 1;
    }
    return lo;
  }

  (int, int, int, int)? mergeOf(int r, int c) => byRow[r]?.where((m) => c >= m.$2 && c <= m.$4).firstOrNull;
}

/// عرض العمود بالبكسل من عرضه بالحروف (كما يحسبه إكسل بخطه الأساسي).
double colPx(double chars) => (((256 * chars + 18) / 256).floorToDouble() * 7 + ((256 * chars + 18) % 256) * 7 / 256).floorToDouble();
double pxToChars(double px) => math.max(0, (px - 0.5) / 7);

/// ما يحتاجه الرسم من المحرر.
class GridModel {
  const GridModel({
    required this.sheet,
    required this.layout,
    required this.look,
    required this.sel,
    required this.active,
    required this.zoom,
    required this.rtl,
    required this.frozen,
    this.grid = true,
    this.heads = true,
    this.formulas = false,
    this.cond = const {},
    this.dups = const {},
    this.hits = const {},
    this.hit,
    this.comments = const {},
    this.links = const {},
    this.filters = const {},
    this.objects = const [],
    this.images = const {},
    this.object,
    this.typing,
    this.clip,
    this.handles = false,
  });
  final XSheet sheet;
  final GridLayout layout;
  final CellLook Function(int?) look;
  final (int, int, int, int) sel;
  final (int, int) active;
  final double zoom;
  final bool rtl, grid, heads, formulas;
  final (int, int) frozen;
  final Map<(int, int), CondLook> cond;
  final Set<(int, int)> dups, hits, comments, links;
  /// أزرار التصفية على خلايا العناوين، وهل عمودها مصفّى الآن.
  final Map<(int, int), bool> filters;
  final (int, int)? hit;
  final List<SheetObject> objects;
  final Map<SheetObject, ui.Image> images;

  /// الرسم أو الصورة المحددة.
  final SheetObject? object;

  /// ما يُكتب الآن في الخلية قبل إدخاله.
  final String? typing;

  /// إطار ما نُسخ.
  final (int, int, int, int)? clip;

  /// دوائر التحديد لأصابع اليد.
  final bool handles;
}

enum GridZone { cell, colHead, rowHead, corner, colEdge, rowEdge, startHandle, endHandle, object, filter }

class GridHit {
  const GridHit(this.zone, this.r, this.c, {this.object});
  final GridZone zone;
  final int r, c;
  final SheetObject? object;
}

class SheetGrid extends StatefulWidget {
  const SheetGrid({
    super.key,
    required this.model,
    required this.vertical,
    required this.horizontal,
    required this.onTap,
    required this.onExtend,
    required this.onMenu,
    required this.onResize,
    this.onDoubleTap,
    this.onZoom,
    this.focusNode,
    this.onKey,
  });
  final GridModel model;
  final ScrollController vertical, horizontal;

  /// لمسة على خلية أو رأس. extend: مع Shift.
  final void Function(GridHit hit, bool extend) onTap;
  final void Function(GridHit hit)? onDoubleTap;

  /// سحب التحديد إلى خلية. start: من أي طرف.
  final void Function(int r, int c, bool fromStart) onExtend;
  final void Function(GridHit hit, Offset global) onMenu;

  /// عرض عمود أو ارتفاع صف جديد بالبكسل (100%).
  final void Function(GridZone zone, int index, double px, bool done) onResize;
  final void Function(double factor)? onZoom;
  final FocusNode? focusNode;
  final FocusOnKeyEventCallback? onKey;

  @override
  State<SheetGrid> createState() => SheetGridState();
}

class SheetGridState extends State<SheetGrid> {
  final _box = GlobalKey();
  RenderSheetGrid get render => _box.currentContext!.findRenderObject()! as RenderSheetGrid;

  /// وسط خلية ظاهرة على الشاشة (للاختبار والقوائم).
  Offset cellCenter(int r, int c) => render.localToGlobal(render.cellRect(r, c).center);
  Offset colHeadCenter(int c) => render.localToGlobal(render.colHeadRect(c).center);
  Offset filterCenter(int r, int c) => render.localToGlobal(render.filterRect(r, c).center);
  Offset rowHeadCenter(int r) => render.localToGlobal(render.rowHeadRect(r).center);
  Rect cellRect(int r, int c) => render.cellRect(r, c);

  GridHit? _drag;
  double _dragFrom = 0, _dragSize = 0;
  MouseCursor _cursor = SystemMouseCursors.basic;
  Offset? _last;
  double _scale = 1;

  void _down(Offset local, PointerDeviceKind kind) {
    final h = render.hit(local, touch: kind != PointerDeviceKind.mouse);
    _drag = h;
    final l = widget.model.layout;
    if (h.zone == GridZone.colEdge) {
      _dragFrom = local.dx;
      _dragSize = l.colW[h.c];
    } else if (h.zone == GridZone.rowEdge) {
      _dragFrom = local.dy;
      _dragSize = l.rowH[h.r];
    } else if (h.zone == GridZone.cell && kind == PointerDeviceKind.mouse) {
      widget.onTap(h, HardwareKeyboard.instance.isShiftPressed);
    }
  }

  void _move(Offset local) {
    final d = _drag;
    if (d == null) return;
    _last = local;
    final z = widget.model.zoom;
    switch (d.zone) {
      case GridZone.colEdge:
        widget.onResize(d.zone, d.c, math.max(4, _dragSize + (local.dx - _dragFrom) * (widget.model.rtl ? -1 : 1) / z), false);
      case GridZone.rowEdge:
        widget.onResize(d.zone, d.r, math.max(4, _dragSize + (local.dy - _dragFrom) / z), false);
      case GridZone.cell || GridZone.startHandle || GridZone.endHandle:
        _scrollNear(local);
        final h = render.cellAt(local);
        widget.onExtend(h.$1, h.$2, d.zone == GridZone.startHandle);
      default:
    }
  }

  /// السحب عند الحافة يحرّك الجدول.
  void _scrollNear(Offset p) {
    final s = render.size;
    void by(ScrollController c, double d) {
      if (c.hasClients) c.jumpTo((c.offset + d).clamp(0, c.position.maxScrollExtent));
    }

    if (p.dy > s.height - 24) by(widget.vertical, 12);
    if (p.dy < gridHeadH + 12) by(widget.vertical, -12);
    final side = widget.model.rtl ? -1.0 : 1.0;
    if (p.dx > s.width - 24) by(widget.horizontal, 12 * side);
    if (p.dx < 24) by(widget.horizontal, -12 * side);
  }

  void _up() {
    final d = _drag, l = _last;
    _drag = null;
    _last = null;
    if (d == null || l == null) return;
    final z = widget.model.zoom;
    if (d.zone == GridZone.colEdge) widget.onResize(d.zone, d.c, math.max(4, _dragSize + (l.dx - _dragFrom) * (widget.model.rtl ? -1 : 1) / z), true);
    if (d.zone == GridZone.rowEdge) widget.onResize(d.zone, d.r, math.max(4, _dragSize + (l.dy - _dragFrom) / z), true);
  }

  @override
  Widget build(BuildContext context) {
    final rtl = widget.model.rtl;
    final cs = Theme.of(context).colorScheme;
    Widget view = Scrollable(
      controller: widget.vertical,
      axisDirection: AxisDirection.down,
      viewportBuilder: (_, v) => Scrollable(
        controller: widget.horizontal,
        axisDirection: rtl ? AxisDirection.left : AxisDirection.right,
        viewportBuilder: (_, h) => SheetGridView(
          key: _box,
          model: widget.model,
          v: v,
          h: h,
          colors: GridColors(cs.primary, cs.surfaceContainerHigh, cs.primaryContainer, cs.onSurface, cs.onPrimaryContainer, cs.outlineVariant),
        ),
      ),
    );
    view = RawGestureDetector(
      behavior: HitTestBehavior.opaque,
      gestures: {
        // سحب الحواف ودوائر التحديد يفوز على التمرير
        _GrabRecognizer: GestureRecognizerFactoryWithHandlers<_GrabRecognizer>(
          () => _GrabRecognizer(),
          (r) => r
            ..test = ((p, kind) {
              final h = render.hit(render.globalToLocal(p), touch: kind != PointerDeviceKind.mouse);
              return const {GridZone.colEdge, GridZone.rowEdge, GridZone.startHandle, GridZone.endHandle}.contains(h.zone) || (kind == PointerDeviceKind.mouse && h.zone == GridZone.cell);
            })
            ..onStart = ((p, kind) => _down(render.globalToLocal(p), kind))
            ..onUpdate = ((p) => _move(render.globalToLocal(p)))
            ..onEnd = _up
            ..onTwice = ((p) {
              final h = render.hit(render.globalToLocal(p), touch: false);
              widget.onDoubleTap?.call(h);
            }),
        ),
        TapGestureRecognizer: GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
          () => TapGestureRecognizer(),
          (r) => r
            ..onTapUp = ((d) {
              final h = render.hit(render.globalToLocal(d.globalPosition), touch: d.kind != PointerDeviceKind.mouse);
              widget.onTap(h, HardwareKeyboard.instance.isShiftPressed);
            })
            ..onSecondaryTapUp = ((d) => widget.onMenu(render.hit(render.globalToLocal(d.globalPosition), touch: false), d.globalPosition)),
        ),
        LongPressGestureRecognizer: GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
          () => LongPressGestureRecognizer(supportedDevices: const {PointerDeviceKind.touch, PointerDeviceKind.stylus}),
          (r) => r.onLongPressStart = ((d) {
            HapticFeedback.selectionClick();
            widget.onMenu(render.hit(render.globalToLocal(d.globalPosition), touch: true), d.globalPosition);
          }),
        ),
        // إصبعان: تكبير وتصغير
        if (widget.onZoom != null)
          _PinchRecognizer: GestureRecognizerFactoryWithHandlers<_PinchRecognizer>(
            () => _PinchRecognizer(),
            (r) => r
              ..onStart = ((_) => _scale = 1)
              ..onUpdate = ((d) {
                if (d.pointerCount < 2) return;
                widget.onZoom!(d.scale / _scale);
                _scale = d.scale;
              }),
          ),
      },
      child: view,
    );
    final (ar, ac) = widget.model.active;
    return Directionality(
      textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
      child: Focus(
        focusNode: widget.focusNode,
        onKeyEvent: widget.onKey,
        child: Listener(
          onPointerSignal: (e) {
            if (e is PointerScrollEvent && HardwareKeyboard.instance.isControlPressed && widget.onZoom != null) {
              GestureBinding.instance.pointerSignalResolver.register(e, (_) => widget.onZoom!(e.scrollDelta.dy > 0 ? 1 / 1.1 : 1.1));
            }
          },
          child: MouseRegion(
            cursor: _cursor,
            onHover: (e) {
              final z = render.hit(render.globalToLocal(e.position), touch: false).zone;
              final c = switch (z) {
                GridZone.colEdge => SystemMouseCursors.resizeColumn,
                GridZone.rowEdge => SystemMouseCursors.resizeRow,
                GridZone.cell => SystemMouseCursors.cell,
                GridZone.object => SystemMouseCursors.move,
                GridZone.filter => SystemMouseCursors.click,
                _ => SystemMouseCursors.basic,
              };
              if (c != _cursor) setState(() => _cursor = c);
            },
            child: Scrollbar(
              controller: widget.vertical,
              notificationPredicate: (n) => n.metrics.axis == Axis.vertical,
              child: Scrollbar(
                controller: widget.horizontal,
                notificationPredicate: (n) => n.metrics.axis == Axis.horizontal,
                child: Semantics(
                  label: 'خلية ${a1(ar, ac)}',
                  value: widget.model.sheet.text(ar, ac),
                  liveRegion: true,
                  child: ScrollConfiguration(behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false), child: view),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// سحب يبدأ فوراً إذا وقع على مكان يُمسك (حافة عمود، دائرة تحديد، أو خلية بالفأرة).
class _GrabRecognizer extends OneSequenceGestureRecognizer {
  bool Function(Offset p, PointerDeviceKind kind)? test;
  void Function(Offset p, PointerDeviceKind kind)? onStart;
  void Function(Offset p)? onUpdate, onTwice;
  VoidCallback? onEnd;
  Duration? _lastTime;
  Offset? _lastAt;

  @override
  bool isPointerAllowed(PointerDownEvent event) => event.buttons == kPrimaryButton && (test?.call(event.position, event.kind) ?? false) && super.isPointerAllowed(event);

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
    final twice = _lastTime != null && event.timeStamp - _lastTime! < const Duration(milliseconds: 350) && (event.position - _lastAt!).distance < 12;
    _lastTime = twice ? null : event.timeStamp;
    _lastAt = event.position;
    if (twice) {
      onTwice?.call(event.position);
      return;
    }
    onStart?.call(event.position, event.kind);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerMoveEvent && event.localDelta != Offset.zero) onUpdate?.call(event.position);
    if (event is PointerUpEvent || event is PointerCancelEvent) {
      onEnd?.call();
      stopTrackingPointer(event.pointer);
    }
  }

  @override
  void didStopTrackingLastPointer(int pointer) {}
  @override
  String get debugDescription => 'grab';
}

class _PinchRecognizer extends ScaleGestureRecognizer {
  _PinchRecognizer() : super(supportedDevices: const {PointerDeviceKind.touch});
  final _down = <int>{};
  @override
  void addAllowedPointer(PointerDownEvent event) {
    _down.add(event.pointer);
    super.addAllowedPointer(event);
  }

  // إصبع واحد يبقى للتمرير
  @override
  void resolve(GestureDisposition disposition) => super.resolve(disposition == GestureDisposition.accepted && pointerCount < 2 ? GestureDisposition.rejected : disposition);
}

class GridColors {
  const GridColors(this.primary, this.head, this.headOn, this.text, this.textOn, this.line);
  final Color primary, head, headOn, text, textOn, line;
}

class SheetGridView extends LeafRenderObjectWidget {
  const SheetGridView({super.key, required this.model, required this.v, required this.h, required this.colors});
  final GridModel model;
  final ViewportOffset v, h;
  final GridColors colors;

  @override
  RenderSheetGrid createRenderObject(BuildContext context) => RenderSheetGrid(model, v, h, colors);
  @override
  void updateRenderObject(BuildContext context, RenderSheetGrid renderObject) => renderObject.update(model, v, h, colors);
}

class RenderSheetGrid extends RenderBox {
  RenderSheetGrid(this._m, this._v, this._h, this._colors);
  GridModel _m;
  ViewportOffset _v, _h;
  GridColors _colors;

  void update(GridModel m, ViewportOffset v, ViewportOffset h, GridColors c) {
    if (!identical(v, _v)) {
      if (attached) _v.removeListener(markNeedsPaint);
      _v = v;
      if (attached) _v.addListener(markNeedsPaint);
    }
    if (!identical(h, _h)) {
      if (attached) _h.removeListener(markNeedsPaint);
      _h = h;
      if (attached) _h.addListener(markNeedsPaint);
    }
    if (!identical(m.sheet, _m.sheet) || m.zoom != _m.zoom) _texts.clear();
    final size = !identical(m.layout, _m.layout) || m.zoom != _m.zoom || m.heads != _m.heads || m.frozen != _m.frozen;
    _m = m;
    _colors = c;
    size ? markNeedsLayout() : markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _v.addListener(markNeedsPaint);
    _h.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _v.removeListener(markNeedsPaint);
    _h.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  bool get isRepaintBoundary => true;
  @override
  bool get sizedByParent => true;
  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;
  @override
  bool hitTestSelf(Offset position) => true;

  double get _z => _m.zoom;
  double get _hw => _m.heads ? gridHeadW : 0;
  double get _hh => _m.heads ? gridHeadH : 0;
  int get _fr => math.min(_m.frozen.$1, _m.layout.rows);
  int get _fc => math.min(_m.frozen.$2, _m.layout.cols);
  double get _fw => _fc == 0 ? 0 : (_fc < _m.layout.cols ? _m.layout.colX[_fc] : _m.layout.width) * _z;
  double get _fh => _fr == 0 ? 0 : (_fr < _m.layout.rows ? _m.layout.rowY[_fr] : _m.layout.height) * _z;

  @override
  void performLayout() {
    final l = _m.layout;
    _v.applyViewportDimension(size.height);
    _v.applyContentDimensions(0, math.max(0, l.height * _z + _hh + 60 - size.height));
    _h.applyViewportDimension(size.width);
    _h.applyContentDimensions(0, math.max(0, l.width * _z + _hw + 60 - size.width));
  }

  /// مكان بداية العمود من جهة بدايته (اليمين في ورقة اليمين) على الشاشة.
  double _cx(int c) {
    final l = _m.layout, x = (c < l.cols ? l.colX[c] : l.width) * _z;
    return _hw + (c < _fc ? x : x - _h.pixels);
  }

  double _cy(int r) {
    final l = _m.layout, y = (r < l.rows ? l.rowY[r] : l.height) * _z;
    return _hh + (r < _fr ? y : y - _v.pixels);
  }

  Rect _mirror(double x, double y, double w, double h) => _m.rtl ? Rect.fromLTWH(size.width - x - w, y, w, h) : Rect.fromLTWH(x, y, w, h);

  Rect rangeRect(int r1, int c1, int r2, int c2) {
    final l = _m.layout;
    final a = math.min(c2, l.cols - 1), b = math.min(r2, l.rows - 1);
    final x = _cx(math.min(c1, l.cols - 1)), y = _cy(math.min(r1, l.rows - 1));
    return _mirror(x, y, _cx(a) + l.colW[a] * _z - x, _cy(b) + l.rowH[b] * _z - y);
  }

  Rect cellRect(int r, int c) {
    final m = _m.layout.mergeOf(r, c);
    return m == null ? rangeRect(r, c, r, c) : rangeRect(m.$1, m.$2, m.$3, m.$4);
  }

  Rect colHeadRect(int c) => _mirror(_cx(c), 0, _m.layout.colW[c] * _z, _hh);
  Rect rowHeadRect(int r) => _mirror(0, _cy(r), _hw, _m.layout.rowH[r] * _z);

  /// الخلية عند نقطة (تُحصر داخل الجدول).
  (int, int) cellAt(Offset p) {
    final l = _m.layout;
    final x = (_m.rtl ? size.width - p.dx : p.dx) - _hw, y = p.dy - _hh;
    final c = x < _fw ? l.colAt(math.max(0, x / _z)) : l.colAt((x + _h.pixels) / _z);
    final r = y < _fh ? l.rowAt(math.max(0, y / _z)) : l.rowAt((y + _v.pixels) / _z);
    return (r, c);
  }

  Rect objectRect(SheetObject o) {
    final l = _m.layout, k = _z * 4 / 3;
    double x(int c) => c < l.cols ? l.colX[c] : l.width + (c - l.cols) * 64;
    double y(int r) => r < l.rows ? l.rowY[r] : l.height + (r - l.rows) * 20;
    final x1 = x(o.c1) * _z + o.dx1 * k, y1 = y(o.r1) * _z + o.dy1 * k;
    final w = o.c2 != null ? x(o.c2!) * _z + o.dx2 * k - x1 : (o.w ?? 0) * k, h = o.r2 != null ? y(o.r2!) * _z + o.dy2 * k - y1 : (o.h ?? 0) * k;
    return _mirror(_hw + x1 - _h.pixels, _hh + y1 - _v.pixels, w, h);
  }

  Offset _handle(bool start) {
    final s = _m.sel;
    final r = rangeRect(s.$1, s.$2, s.$3, s.$4);
    return start == !_m.rtl ? (start ? r.topLeft : r.bottomLeft) : (start ? r.topRight : r.bottomRight);
  }

  GridHit hit(Offset p, {required bool touch}) {
    final l = _m.layout;
    final x = _m.rtl ? size.width - p.dx : p.dx;
    final (r, c) = cellAt(p);
    final near = touch ? 10.0 : 4.0;
    if (_m.heads && p.dy < _hh) {
      if (x < _hw) return const GridHit(GridZone.corner, 0, 0);
      // حافة العمود (أو الذي قبله)
      if ((x - (_cx(c) + l.colW[c] * _z)).abs() <= near) return GridHit(GridZone.colEdge, 0, c);
      if (c > 0 && (x - _cx(c)).abs() <= near) {
        var k = c - 1;
        while (k > 0 && l.colW[k] == 0) {
          k--;
        }
        return GridHit(GridZone.colEdge, 0, k);
      }
      return GridHit(GridZone.colHead, 0, c);
    }
    if (_m.handles) {
      if ((p - _handle(false)).distance < 20) return GridHit(GridZone.endHandle, r, c);
      if ((p - _handle(true)).distance < 16) return GridHit(GridZone.startHandle, r, c);
    }
    if (_m.heads && x < _hw) {
      if (!touch || (_m.sel.$1 <= r && r <= _m.sel.$3)) {
        if ((p.dy - (_cy(r) + l.rowH[r] * _z)).abs() <= near * 0.7) return GridHit(GridZone.rowEdge, r, 0);
      }
      return GridHit(GridZone.rowHead, r, 0);
    }
    for (final o in _m.objects.reversed) {
      if (objectRect(o).contains(p) && x > _hw + _fw && p.dy > _hh + _fh) return GridHit(GridZone.object, r, c, object: o);
    }
    final m = l.mergeOf(r, c);
    if (_m.filters.containsKey((r, c)) && filterRect(r, c).inflate(touch ? 8 : 1).contains(p)) return GridHit(GridZone.filter, r, c);
    return GridHit(GridZone.cell, m?.$1 ?? r, m?.$2 ?? c);
  }

  /// زر التصفية في آخر خلية العنوان.
  Rect filterRect(int r, int c) {
    final q = cellRect(r, c), s = math.min(18.0 * _z.clamp(0.7, 1.4), math.min(q.height, q.width) - 2);
    return Rect.fromLTWH(_m.rtl ? q.left + 2 : q.right - s - 2, q.bottom - s - 1, s, s);
  }

  // ───────────── الرسم ─────────────

  final _texts = <Object, TextPainter>{};

  TextPainter _tp(String text, TextStyle style, {required TextDirection dir, TextAlign align = TextAlign.start, double? wrap, required Object key}) {
    final k = (key, text, wrap, dir);
    final had = _texts.remove(k);
    if (had != null) return _texts[k] = had;
    if (_texts.length > 3000) {
      for (final old in _texts.keys.take(1000).toList()) {
        _texts.remove(old)?.dispose();
      }
    }
    return _texts[k] = TextPainter(text: TextSpan(text: text, style: style), textDirection: dir, textAlign: align, textScaler: TextScaler.noScaling)..layout(minWidth: wrap ?? 0, maxWidth: wrap ?? double.infinity);
  }

  static bool _rtlText(String s) {
    for (final u in s.runes) {
      if ((u >= 0x0590 && u <= 0x08FF) || (u >= 0xFB1D && u <= 0xFEFC)) return true;
      if ((u >= 0x41 && u <= 0x5A) || (u >= 0x61 && u <= 0x7A) || (u >= 0xC0 && u <= 0x24F)) return false;
    }
    return false;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final canvas = context.canvas;
    canvas.save();
    canvas.translate(offset.dx, offset.dy);
    canvas.clipRect(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    final l = _m.layout;
    // المدى الظاهر بعد الجزء المجمّد
    int lastC(double from) => l.colAt((from + size.width) / _z);
    int lastR(double from) => l.rowAt((from + size.height) / _z);
    final cA = math.max(_fc, l.colAt((_h.pixels + _fw) / _z)), cB = lastC(_h.pixels), rA = math.max(_fr, l.rowAt((_v.pixels + _fh) / _z)), rB = lastR(_v.pixels);
    final x0 = _hw + _fw, y0 = _hh + _fh;
    void pane(double x, double y, double w, double h, int r1, int r2, int c1, int c2, bool objects) {
      if (w <= 0 || h <= 0 || r2 < r1 || c2 < c1) return;
      final clip = _mirror(x, y, w, h);
      canvas.save();
      canvas.clipRect(clip);
      _cells(canvas, r1, r2, c1, c2);
      if (objects) _objects(canvas, clip);
      _selection(canvas);
      canvas.restore();
    }

    pane(x0, y0, size.width - x0, size.height - y0, rA, rB, cA, cB, true);
    if (_fr > 0) pane(x0, _hh, size.width - x0, _fh, 0, _fr - 1, cA, cB, false);
    if (_fc > 0) pane(_hw, y0, _fw, size.height - y0, rA, rB, 0, _fc - 1, false);
    if (_fr > 0 && _fc > 0) pane(_hw, _hh, _fw, _fh, 0, _fr - 1, 0, _fc - 1, false);
    final freeze = Paint()
      ..color = const Color(0xFF7F7F7F)
      ..strokeWidth = 1.2;
    if (_fr > 0) canvas.drawLine(_mirror(0, y0, size.width, 0).topLeft, _mirror(0, y0, size.width, 0).topRight, freeze);
    if (_fc > 0) canvas.drawLine(_mirror(x0, 0, 0, size.height).topLeft, _mirror(x0, 0, 0, size.height).bottomLeft, freeze);
    if (_m.heads) _heads(canvas, rA, rB, cA, cB);
    if (_m.handles) {
      canvas.save();
      canvas.clipRect(_mirror(_hw - 9, _hh - 9, size.width, size.height));
      for (final s in [true, false]) {
        final p = _handle(s);
        canvas
          ..drawCircle(p, 7.5, Paint()..color = Colors.white)
          ..drawCircle(p, 6, Paint()..color = _colors.primary);
      }
      canvas.restore();
    }
    canvas.restore();
  }

  void _heads(Canvas canvas, int rA, int rB, int cA, int cB) {
    final l = _m.layout, s = _m.sel;
    final line = Paint()
      ..color = _colors.line
      ..strokeWidth = 0.8;
    void box(Rect r, String t, bool on, Rect clip, double fs) {
      if (r.width <= 0 || r.height <= 0) return;
      canvas.save();
      canvas.clipRect(clip);
      canvas.drawRect(r, Paint()..color = on ? _colors.headOn : _colors.head);
      canvas.drawRect(r, line..style = PaintingStyle.stroke);
      if (r.height > 9 && r.width > 9) {
        final style = TextStyle(fontSize: fs, height: 1, color: on ? _colors.textOn : _colors.text, fontWeight: on ? FontWeight.w700 : FontWeight.w500, fontFamily: 'IBMPlexArabic');
        final p = _tp(t, style, dir: TextDirection.ltr, key: ('head', on, _colors.text, fs));
        p.paint(canvas, r.center - Offset(p.width / 2, p.height / 2));
      }
      canvas.restore();
    }

    final top = _mirror(_hw + _fw, 0, size.width, _hh), topF = _mirror(_hw, 0, _fw, _hh), side = _mirror(0, _hh + _fh, _hw, size.height), sideF = _mirror(0, _hh, _hw, _fh);
    for (var c = cA; c <= cB; c++) {
      box(colHeadRect(c), colLetters(c), c >= s.$2 && c <= s.$4, top, 12);
    }
    for (var c = 0; c < _fc; c++) {
      box(colHeadRect(c), colLetters(c), c >= s.$2 && c <= s.$4, topF, 12);
    }
    for (var r = rA; r <= rB; r++) {
      box(rowHeadRect(r), '${r + 1}', r >= s.$1 && r <= s.$3, side, 11);
    }
    for (var r = 0; r < _fr; r++) {
      box(rowHeadRect(r), '${r + 1}', r >= s.$1 && r <= s.$3, sideF, 11);
    }
    final corner = _mirror(0, 0, _hw, _hh);
    canvas
      ..drawRect(corner, Paint()..color = _colors.head)
      ..drawRect(corner, line)
      ..drawPath(
          _m.rtl
              ? (Path()
                ..moveTo(corner.left + 6, corner.bottom - 5)
                ..lineTo(corner.left + 18, corner.bottom - 5)
                ..lineTo(corner.left + 6, corner.bottom - 17)
                ..close())
              : (Path()
                ..moveTo(corner.right - 6, corner.bottom - 5)
                ..lineTo(corner.right - 18, corner.bottom - 5)
                ..lineTo(corner.right - 6, corner.bottom - 17)
                ..close()),
          Paint()..color = l.filtered ? _colors.primary : _colors.line);
  }

  void _cells(Canvas canvas, int r1, int r2, int c1, int c2) {
    final l = _m.layout, s = _m.sheet;
    final done = <(int, int, int, int)>{};
    final grid = Paint()
      ..color = const Color(0xFFDADADA)
      ..strokeWidth = 0.7;
    // التعبئة وخطوط الشبكة
    final work = <(int, int, Rect, (int, int, int, int)?)>[];
    for (var r = r1; r <= r2; r++) {
      if (l.rowH[r] == 0) continue;
      final hasMerge = l.byRow.containsKey(r);
      for (var c = c1; c <= c2; c++) {
        if (l.colW[c] == 0) continue;
        final m = hasMerge ? l.mergeOf(r, c) : null;
        if (m != null && !done.add(m)) continue;
        final rc = m == null ? rangeRect(r, c, r, c) : rangeRect(m.$1, m.$2, m.$3, m.$4);
        work.add((m?.$1 ?? r, m?.$2 ?? c, rc, m));
      }
    }
    for (final (r, c, rc, _) in work) {
      final x = s.cell(r, c), k = (r, c);
      final look = x == null ? null : _m.look(x.style), cond = _m.cond[k];
      final fill = _m.hit == k
          ? const Color(0xFFFFD54F)
          : _m.hits.contains(k)
              ? const Color(0xFFFFF59D)
              : _m.dups.contains(k)
                  ? const Color(0xFFFFC7CE)
                  : (cond?.fill ?? look?.fill) == null
                      ? null
                      : Color(0xFF000000 | int.parse((cond?.fill ?? look!.fill)!, radix: 16));
      if (fill != null) canvas.drawRect(rc, Paint()..color = fill);
      final bar = cond?.bar;
      if (bar != null && bar > 0) {
        final w = (rc.width - 4) * bar;
        canvas.drawRect(_m.rtl ? Rect.fromLTWH(rc.right - 2 - w, rc.top + 2, w, rc.height - 4) : Rect.fromLTWH(rc.left + 2, rc.top + 2, w, rc.height - 4), Paint()..color = const Color(0xFF9DC3F0));
      }
      if (_m.grid && fill == null) {
        canvas
          ..drawLine(rc.bottomLeft, rc.bottomRight, grid)
          ..drawLine(_m.rtl ? rc.topLeft : rc.topRight, _m.rtl ? rc.bottomLeft : rc.bottomRight, grid);
      }
    }
    // النص بعد التعبئة: الطويل يمتد فوق الخلايا الفارغة المجاورة. الخلايا قبل المدى الظاهر قد يمتد نصها إليه.
    for (var r = r1; r <= r2; r++) {
      if (l.rowH[r] == 0) continue;
      final cells = s.rows[r]?.cells;
      if (cells == null) continue;
      for (final c in [for (var c = c1 - 1; c >= 0 && c >= c1 - 25; c--) c, for (var c = c2 + 1; c <= c2 + 25 && c < l.cols; c++) c]) {
        final x = cells[c];
        if (x == null || x.text.isEmpty) continue;
        if (x.kind == XKind.str && !_m.look(x.style).wrap && l.colW[c] > 0 && l.mergeOf(r, c) == null) _text(canvas, r, c, x, rangeRect(r, c, r, c), null);
        break;
      }
    }
    for (final (r, c, rc, m) in work) {
      if (_m.typing != null && _m.active == (r, c)) continue;
      final x = s.cell(r, c);
      if (x != null && (x.text.isNotEmpty || (_m.formulas && x.formula != null))) _text(canvas, r, c, x, rc, m);
      final on = _m.filters[(r, c)];
      if (on != null) {
        final q = filterRect(r, c), k = q.width / 18, w = Paint()..color = on ? const Color(0xFF1F7A3D) : const Color(0xFF5B6470);
        canvas
          ..drawRRect(RRect.fromRectAndRadius(q, Radius.circular(3 * k)), Paint()..color = const Color(0xFFF7F8FA))
          ..drawRRect(
              RRect.fromRectAndRadius(q, Radius.circular(3 * k)),
              Paint()
                ..style = PaintingStyle.stroke
                ..color = const Color(0xFFB8BEC8));
        // قمع إذا العمود مصفّى، وإلا سهم
        Offset o(double x, double y) => q.topLeft + Offset(x * k, y * k);
        final f = on ? [o(4, 5), o(14, 5), o(10.4, 9.6), o(10.4, 14), o(7.6, 12.2), o(7.6, 9.6)] : [o(5, 7), o(13, 7), o(9, 12)];
        canvas.drawPath(Path()..addPolygon(f, true), w);
      }
      if (_m.comments.contains((r, c))) {
        final p = _m.rtl ? rc.topLeft : rc.topRight, d = _m.rtl ? 1 : -1;
        canvas.drawPath(
            Path()
              ..moveTo(p.dx, p.dy)
              ..lineTo(p.dx + 7 * d, p.dy)
              ..lineTo(p.dx, p.dy + 7)
              ..close(),
            Paint()..color = const Color(0xFFD32F2F));
      }
    }
    // الحدود فوق كل شيء
    for (var r = r1; r <= r2; r++) {
      if (l.rowH[r] == 0) continue;
      final cells = s.rows[r]?.cells;
      if (cells == null) continue;
      for (var c = c1; c <= c2; c++) {
        final x = cells[c];
        if (x?.style == null || x!.style == 0 || l.colW[c] == 0) continue;
        final k = _m.look(x.style);
        if (!k.border) continue;
        final m = l.mergeOf(r, c), rc = rangeRect(r, c, r, c);
        final (st, en) = _m.rtl ? (rc.right, rc.left) : (rc.left, rc.right);
        if (k.start != null && (m == null || c == m.$2)) _border(canvas, Offset(st, rc.top), Offset(st, rc.bottom), k.start!);
        if (k.end != null && (m == null || c == m.$4)) _border(canvas, Offset(en, rc.top), Offset(en, rc.bottom), k.end!);
        if (k.top != null && (m == null || r == m.$1)) _border(canvas, rc.topLeft, rc.topRight, k.top!);
        if (k.bottom != null && (m == null || r == m.$3)) _border(canvas, rc.bottomLeft, rc.bottomRight, k.bottom!);
      }
    }
  }

  void _border(Canvas canvas, Offset a, Offset b, XSide s) {
    final w = switch (s.$1) { 'hair' => 0.6, 'medium' || 'mediumDashed' || 'mediumDashDot' || 'mediumDashDotDot' || 'slantDashDot' => 2.0, 'thick' => 3.0, _ => 1.0 };
    final p = Paint()
      ..color = Color(0xFF000000 | int.parse(s.$2, radix: 16))
      ..strokeWidth = w
      ..strokeCap = StrokeCap.square;
    if (s.$1 == 'double') {
      final d = a.dx == b.dx ? const Offset(1.3, 0) : const Offset(0, 1.3);
      canvas
        ..drawLine(a - d, b - d, p)
        ..drawLine(a + d, b + d, p);
      return;
    }
    final dash = switch (s.$1) { 'dashed' || 'mediumDashed' => (5.0, 3.0), 'dotted' || 'hair' => (1.2, 2.0), 'dashDot' || 'dashDotDot' || 'mediumDashDot' || 'mediumDashDotDot' || 'slantDashDot' => (7.0, 3.0), _ => null };
    if (dash == null) {
      canvas.drawLine(a, b, p);
      return;
    }
    p.strokeCap = StrokeCap.butt;
    final len = (b - a).distance, dir = (b - a) / len;
    for (var t = 0.0; t < len; t += dash.$1 + dash.$2) {
      canvas.drawLine(a + dir * t, a + dir * math.min(len, t + dash.$1), p);
    }
  }

  void _text(Canvas canvas, int r, int c, XCell x, Rect rc, (int, int, int, int)? merge) {
    final k = _m.look(x.style), cond = _m.cond[(r, c)], l = _m.layout;
    final showF = _m.formulas && x.formula != null;
    final numeric = x.kind == XKind.num && !showF;
    var text = showF ? '=${x.formula}' : (x.kind == XKind.bool ? (x.text == '1' ? 'TRUE' : 'FALSE') : (numeric ? formatValue(x.text, k.numFmt) : x.text));
    if (text.trim().isEmpty) return;
    final base = !numeric && !showF && _rtlText(text);
    final v = x.number;
    final link = _m.links.contains((r, c));
    final hex = cond?.font ?? (v == null ? null : formatColor(v, k.numFmt)) ?? k.color;
    final size = (k.size ?? 11) * 4 / 3 * _z * (k.script == null ? 1 : 0.66);
    final style = TextStyle(
      fontSize: size,
      height: 1.25,
      fontWeight: k.bold ? FontWeight.w700 : FontWeight.w400,
      fontStyle: k.italic ? FontStyle.italic : null,
      decoration: TextDecoration.combine([if (k.underline || link) TextDecoration.underline, if (k.strike) TextDecoration.lineThrough]),
      decorationStyle: k.doubleUnderline ? TextDecorationStyle.double : null,
      color: _m.dups.contains((r, c)) ? const Color(0xFF9C0006) : (hex == null ? (link ? const Color(0xFF0563C1) : Colors.black) : Color(0xFF000000 | int.parse(hex, radix: 16))),
      fontFamily: k.font,
      fontFamilyFallback: gridFallback(k.font),
    );
    final key = (x.style, cond?.font, hex, link, _m.dups.contains((r, c)));
    final dir = base ? TextDirection.rtl : TextDirection.ltr;
    if (k.rotation != 0) {
      final p = _tp(k.rotation == 255 ? text.split('').join('\n') : text, style, dir: dir, align: TextAlign.center, key: key);
      final a = k.rotation == 255 ? 0.0 : (k.rotation <= 90 ? -k.rotation : k.rotation - 90) * math.pi / 180;
      canvas.save();
      canvas.clipRect(rc);
      canvas.translate(rc.center.dx, rc.center.dy);
      canvas.rotate(a);
      p.paint(canvas, Offset(-p.width / 2, -p.height / 2));
      canvas.restore();
      return;
    }
    final pad = 3.0 * _z, indent = k.indent * 9.0 * _z;
    // «عام» في إكسل: العربي يمين والإنجليزي يسار والأرقام يمين، والمنطقي والخطأ في الوسط
    final h = showF
        ? -1
        : switch (k.hAlign) { 'left' => -1, 'right' => 1, 'center' || 'centerContinuous' || 'distributed' => 0, _ => x.kind == XKind.bool || x.kind == XKind.err ? 0 : (numeric || base ? 1 : -1) };
    final room = math.max(2.0, rc.width - pad * 2 - indent);
    final wrap = k.wrap && !numeric && !showF;
    var p = _tp(wrap ? text : text.replaceAll('\n', ' '), style, dir: dir, align: h == 0 ? TextAlign.center : (h < 0 ? TextAlign.left : TextAlign.right), wrap: wrap ? room : null, key: key);
    var area = rc;
    if (!wrap && p.width > room + 0.5) {
      if (numeric) {
        // العام يقلّل المنازل حتى يسع، وغيره علامات # كما في إكسل
        String? fit;
        if (k.numFmt == 'General' && v is double) {
          for (var d = 9; d >= 0 && fit == null; d--) {
            final t = v.toStringAsFixed(d);
            final q = _tp(t, style, dir: dir, key: key);
            if (q.width <= room) fit = t;
          }
        }
        // خط العرض أعرض من خط الملف (كاليبري) بنحو الخمس: ما يسعه إكسل يُضغط قليلاً حتى يسع هنا أيضاً
        final squeeze = room / p.width;
        if (fit == null && squeeze > 0.76) {
          p = _tp(text, style.copyWith(fontSize: size * squeeze), dir: dir, key: (key, (squeeze * 100).floor()));
        } else {
          final one = _tp('#', style, dir: dir, key: key).width;
          text = fit ?? '#' * math.max(1, (room / one).floor());
          p = _tp(text, style, dir: dir, key: key);
        }
      } else if (k.shrink) {
        final f = room / p.width;
        p = _tp(text, style.copyWith(fontSize: size * f), dir: dir, key: (key, (f * 100).round()));
      } else if (merge == null) {
        final cells = _m.sheet.rows[r]?.cells;
        bool free(int q) => (cells?[q]?.text.isEmpty ?? true) && cells?[q]?.formula == null && l.mergeOf(r, q) == null;
        void grow(int step) {
          var need = p.width - room;
          if (h == 0) need /= 2;
          for (var q = c + step; q >= 0 && q < l.cols && need > 0 && free(q); q += step) {
            area = area.expandToInclude(rangeRect(r, q, r, q));
            need -= l.colW[q] * _z;
          }
        }

        // جهة الامتداد: عكس المحاذاة
        if (h >= 0) grow(_m.rtl ? 1 : -1);
        if (h <= 0) grow(_m.rtl ? -1 : 1);
      }
    }
    final dx = h < 0 ? rc.left + pad + indent : (h > 0 ? rc.right - pad - indent - p.width : rc.center.dx - p.width / 2);
    final dy = p.height > rc.height || k.vAlign == 'top' ? rc.top : (k.vAlign == null ? rc.bottom - p.height : rc.center.dy - p.height / 2);
    final up = k.script == 'superscript' ? -size * 0.35 : 0.0;
    final fits = dx >= area.left && dx + p.width <= area.right && p.height <= area.height + 6;
    if (!fits) {
      canvas.save();
      canvas.clipRect(area);
    }
    p.paint(canvas, Offset(dx, dy + up));
    if (!fits) canvas.restore();
  }

  void _objects(Canvas canvas, Rect clip) {
    for (final o in _m.objects) {
      final r = objectRect(o);
      if (!r.overlaps(clip) || r.width < 2 || r.height < 2) continue;
      if (o.chart != null) {
        final k = _z * 4 / 3;
        canvas.save();
        canvas.translate(r.left, r.top);
        canvas.scale(k);
        drawChart(CanvasPad(canvas), o.chart!, 0, 0, r.width / k, r.height / k);
        canvas.restore();
      } else if (_m.images[o] case final im?) {
        canvas.drawImageRect(im, Rect.fromLTWH(0, 0, im.width.toDouble(), im.height.toDouble()), r, Paint()..filterQuality = FilterQuality.medium);
      } else {
        canvas.drawRect(r, Paint()..color = const Color(0x22000000));
      }
      if (identical(o, _m.object)) {
        canvas.drawRect(
            r,
            Paint()
              ..color = _colors.primary
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2.5);
      }
    }
  }

  void _selection(Canvas canvas) {
    final s = _m.sel;
    final (r, c) = _m.active;
    final range = rangeRect(s.$1, s.$2, s.$3, s.$4), cell = cellRect(r, c);
    final many = s.$1 != s.$3 || s.$2 != s.$4;
    if (many) {
      canvas.save();
      canvas.clipRect(cell, clipOp: ui.ClipOp.difference);
      canvas.drawRect(range, Paint()..color = _colors.primary.withValues(alpha: 0.16));
      canvas.restore();
    }
    final all = many ? range.expandToInclude(cell) : cell;
    canvas.drawRect(
        all.deflate(0.6),
        Paint()
          ..color = _colors.primary
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.2);
    if (_m.typing case final t?) {
      canvas.drawRect(cell.deflate(1.4), Paint()..color = Colors.white);
      final k = _m.look(_m.sheet.cell(r, c)?.style);
      final style = TextStyle(fontSize: (k.size ?? 11) * 4 / 3 * _z, height: 1.25, color: Colors.black, fontWeight: k.bold ? FontWeight.w700 : null, fontFamily: k.font, fontFamilyFallback: gridFallback(k.font));
      final rtl = _rtlText(t);
      final p = _tp(t, style, dir: rtl ? TextDirection.rtl : TextDirection.ltr, key: 'typing');
      canvas.save();
      canvas.clipRect(cell);
      // آخر ما كُتب يبقى ظاهراً
      final w = p.width + 6 * _z;
      p.paint(canvas, Offset(rtl ? (w > cell.width ? cell.left + 3 * _z : cell.right - 3 * _z - p.width) : (w > cell.width ? cell.right - 3 * _z - p.width : cell.left + 3 * _z), cell.center.dy - p.height / 2));
      canvas.restore();
    }
    if (_m.clip case final q?) {
      final rc = rangeRect(q.$1, q.$2, q.$3, q.$4);
      for (final (a, b) in [(rc.topLeft, rc.topRight), (rc.topRight, rc.bottomRight), (rc.bottomLeft, rc.bottomRight), (rc.topLeft, rc.bottomLeft)]) {
        _border(canvas, a, b, ('mediumDashed', '1B7F3B'));
      }
    }
  }
}

/// الرسم البياني على لوحة الشاشة (الوحدة نقطة).
class CanvasPad implements DrawPad {
  CanvasPad(this.c);
  final Canvas c;
  Color _c(String h, [double o = 1]) => Color(0xFF000000 | int.parse(h, radix: 16)).withValues(alpha: o);
  Path _path(List<(double, double)> p) {
    final q = Path()..moveTo(p.first.$1, p.first.$2);
    for (final x in p.skip(1)) {
      q.lineTo(x.$1, x.$2);
    }
    return q;
  }

  @override
  void rect(double x, double y, double w, double h, String fill) {
    if (w > 0 && h > 0) c.drawRect(Rect.fromLTWH(x, y, w, h), Paint()..color = _c(fill));
  }

  @override
  void line(List<(double, double)> pts, String color, double width) => c.drawPath(
      _path(pts),
      Paint()
        ..color = _c(color)
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = width);
  @override
  void area(List<(double, double)> pts, String fill, {double opacity = 1}) => c.drawPath(_path(pts)..close(), Paint()..color = _c(fill, opacity));
  @override
  void circle(double x, double y, double r, String fill) => c.drawCircle(Offset(x, y), r, Paint()..color = _c(fill));
  @override
  void slice(double x, double y, double r, double hole, double from, double sweep, String fill) {
    final o = Rect.fromCircle(center: Offset(x, y), radius: r), a = from - math.pi / 2;
    final p = Path();
    if (sweep >= 2 * math.pi - 1e-6) {
      p.addOval(o);
      if (hole > 0) {
        p
          ..fillType = PathFillType.evenOdd
          ..addOval(Rect.fromCircle(center: Offset(x, y), radius: hole));
      }
    } else if (hole <= 0) {
      p
        ..moveTo(x, y)
        ..arcTo(o, a, sweep, false)
        ..close();
    } else {
      p
        ..arcTo(o, a, sweep, true)
        ..arcTo(Rect.fromCircle(center: Offset(x, y), radius: hole), a + sweep, -sweep, false)
        ..close();
    }
    c
      ..drawPath(p, Paint()..color = _c(fill))
      ..drawPath(
          p,
          Paint()
            ..color = Colors.white
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.8);
  }

  TextPainter _tp(String s, double size, bool bold, String color) => TextPainter(
        text: TextSpan(text: s, style: TextStyle(fontSize: size, height: 1.2, fontWeight: bold ? FontWeight.w700 : null, color: _c(color), fontFamily: 'IBMPlexArabic')),
        textDirection: RenderSheetGrid._rtlText(s) ? TextDirection.rtl : TextDirection.ltr,
        textScaler: TextScaler.noScaling,
      )..layout();
  @override
  void text(String s, double x, double y, double size, {int align = 0, bool bold = false, String color = '404040', double rotate = 0}) {
    final p = _tp(s, size, bold, color);
    c.save();
    c.translate(x, y);
    if (rotate != 0) c.rotate(rotate);
    p.paint(c, Offset(align == 0 ? -p.width / 2 : (align > 0 ? -p.width : 0), -p.height / 2));
    c.restore();
    p.dispose();
  }

  @override
  double textWidth(String s, double size, {bool bold = false}) {
    final p = _tp(s, size, bold, '000000');
    final w = p.width;
    p.dispose();
    return w;
  }
}
