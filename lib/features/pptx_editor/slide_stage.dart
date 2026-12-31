part of 'pptx_editor_screen.dart';

/// إطار نص الشكل أو الخلية قيد التحرير: يحوّل نقاط الشريحة إلى مواضع في النص وبالعكس.
class _TextSpot {
  _TextSpot(this.cx, this.cy, this.angle, this.x, this.y, this.w, this.h, PText text) {
    final (l, o) = placeText(text, w, h);
    layout = l;
    at = Offset(x + o.dx, y + o.dy);
  }
  final double cx, cy, angle, x, y, w, h;
  late final SlideTextLayout layout;

  /// بداية النص من مركز الشكل.
  late final Offset at;

  Offset _turn(Offset p, double deg) {
    if (deg == 0) return p;
    final a = deg * math.pi / 180;
    return Offset(p.dx * math.cos(a) - p.dy * math.sin(a), p.dx * math.sin(a) + p.dy * math.cos(a));
  }

  Offset toText(Offset slide) => _turn(slide - Offset(cx, cy), -angle) - at;
  Offset toSlide(Offset text) => _turn(text + at, angle) + Offset(cx, cy);
  bool contains(Offset slide, double pad) {
    final p = _turn(slide - Offset(cx, cy), -angle);
    return p.dx >= x - pad && p.dx <= x + w + pad && p.dy >= y - pad && p.dy <= y + h + pad;
  }
}

enum _Do { none, move, resize, rotate, end, col, row, marquee, text, pan }

/// سطح العمل: الشريحة الحالية، وتحديد الأشكال وسحبها وتكبيرها وتدويرها، والكتابة داخلها في مكانها.
class SlideStage extends StatefulWidget {
  const SlideStage(this.ed, {super.key});
  final PptxEditorScreenState ed;

  @override
  State<SlideStage> createState() => SlideStageState();
}

class SlideStageState extends State<SlideStage> {
  PptxEditorScreenState get e => widget.ed;
  Size _view = Size.zero;
  Offset _pan = Offset.zero;
  double scale = 1;

  /// مكان بداية الشريحة في السطح.
  Offset origin = Offset.zero;

  // السحب الجاري
  final _down = <int, Offset>{};
  Offset _from = Offset.zero, _fromSlide = Offset.zero;
  bool _dragging = false, _touch = false;
  _Do _do = _Do.none;
  int _handle = 0;
  PShape? _hitShape;
  PBox? _box0;
  Offset moveBy = Offset.zero;
  List<(bool, double)> _guides = const [];
  Rect? _marquee;
  (int, double)? _border;
  double _pinch = 0, _pinchZoom = 1;
  Offset _pinchAt = Offset.zero;
  Timer? _long, _blink;
  DateTime _tapTime = DateTime(2000);
  Offset _tapAt = Offset.zero;
  int _taps = 0, _anchorText = 0;
  bool _caretOn = true;
  final _overlay = ValueNotifier(0);

  @override
  void initState() {
    super.initState();
    e.images.addListener(_ping);
  }

  void _ping() => _overlay.value++;

  @override
  void dispose() {
    e.images.removeListener(_ping);
    _long?.cancel();
    _blink?.cancel();
    _overlay.dispose();
    super.dispose();
  }

  /// المؤشر يومض أثناء الكتابة فقط، ويبقى ظاهراً بعد كل حركة.
  void caretMoved() {
    _caretOn = true;
    _blink?.cancel();
    _blink = e.editing
        ? Timer.periodic(const Duration(milliseconds: 530), (_) {
            _caretOn = !_caretOn;
            _ping();
          })
        : null;
    _ping();
  }

  Offset toSlide(Offset p) => (p - origin) / scale;
  Offset toView(Offset p) => origin + p * scale;

  /// مكان نقطة من الشريحة على الشاشة (للاختبار).
  Offset globalOf(Offset slide) => (context.findRenderObject()! as RenderBox).localToGlobal(toView(slide));

  void _layout(Size v) {
    _view = v;
    final p = e.page, m = v.width < 500 ? 8.0 : 22.0;
    final fit = math.min((v.width - 2 * m) / p.width, (v.height - 2 * m) / p.height);
    scale = math.max(0.02, fit * e.zoom);
    final w = p.width * scale, h = p.height * scale;
    double axis(double pan, double size, double view) {
      final over = (size + 2 * m - view) / 2;
      return over <= 0 ? 0 : pan.clamp(-over, over);
    }

    _pan = Offset(axis(_pan.dx, w, v.width), axis(_pan.dy, h, v.height));
    origin = Offset((v.width - w) / 2, (v.height - h) / 2) + _pan;
  }

  /// يكبّر أو يصغّر والنقطة [at] ثابتة تحت الإصبع.
  void zoomAt(double z, Offset at) {
    final s = toSlide(at), n = z.clamp(0.4, 8.0);
    e.setZoom(n);
    _layout(_view);
    _pan += at - toView(s);
    _layout(_view);
    setState(() {});
  }

  void resetPan() => _pan = Offset.zero;

  /// نص الكتابة الحالية يبقى ظاهراً (لوحة مفاتيح الهاتف تصغّر المكان).
  void reveal() {
    final t = e.textSpot;
    if (t == null || e.zoom <= 1.001) return;
    final c = t.layout.caret(e.caret), p = toView(t.toSlide(c.center));
    final r = Rect.fromLTRB(24, 24, _view.width - 24, _view.height - 24);
    if (r.width <= 0 || r.height <= 0 || r.contains(p)) return;
    _pan += Offset(p.dx < r.left ? r.left - p.dx : (p.dx > r.right ? r.right - p.dx : 0), p.dy < r.top ? r.top - p.dy : (p.dy > r.bottom ? r.bottom - p.dy : 0));
    setState(() {});
  }

  // ───────── المقابض ─────────

  static const _dirs = [(-1, -1), (0, -1), (1, -1), (1, 0), (1, 1), (0, 1), (-1, 1), (-1, 0)];

  /// أماكن المقابض على الشاشة: 8 للحجم ثم التدوير، أو طرفا الخط.
  List<Offset> _handles(PShape s) {
    final b = e.frame(s);
    Offset at(double x, double y) {
      final a = b.rot * math.pi / 180, dx = x * b.w / 2, dy = y * b.h / 2;
      return toView(Offset(b.cx + dx * math.cos(a) - dy * math.sin(a), b.cy + dx * math.sin(a) + dy * math.cos(a)));
    }

    if (s.kind == PKind.line) {
      final (p, q) = lineEnds(b);
      return [toView(Offset(p.$1, p.$2)), toView(Offset(q.$1, q.$2))];
    }
    final c = toView(Offset(b.cx, b.cy)), top = at(0, -1), d = top - c, len = d.distance;
    return [for (final (x, y) in _dirs) at(x.toDouble(), y.toDouble()), if (s.kind != PKind.table) (len < 1 ? top - const Offset(0, 26) : top + d / len * 26)];
  }

  bool get _canResize => e.sel.length == 1 && e.selected.length == 1 && !e.inGroup;

  int _hitHandle(Offset p) {
    if (!_canResize) return -1;
    final h = _handles(e.selected.single), r = _touch ? 22.0 : 9.0;
    var best = -1;
    var d = r;
    for (final (i, x) in h.indexed) {
      // مقابض الوسط تُترك إذا كان الشكل صغيراً جداً
      if (h.length > 2 && i < 8 && i.isOdd && (h[0] - h[4]).distance < 40) continue;
      if ((x - p).distance < d) {
        d = (x - p).distance;
        best = i;
      }
    }
    return best;
  }

  // ───────── اللمس والفأرة ─────────

  void _onDown(PointerDownEvent ev) {
    _down[ev.pointer] = ev.localPosition;
    _touch = ev.kind == ui.PointerDeviceKind.touch;
    if (_down.length == 2) {
      _long?.cancel();
      _cancelDrag();
      final p = _down.values.toList();
      _pinch = (p[0] - p[1]).distance;
      _pinchZoom = e.zoom;
      _pinchAt = (p[0] + p[1]) / 2;
      _do = _Do.none;
      return;
    }
    if (_down.length > 2) return;
    if (ev.buttons & kSecondaryMouseButton != 0) {
      _hitShape = null;
      _do = _Do.none;
      _menu(ev.localPosition, ev.position);
      return;
    }
    e.focusStage();
    final p = ev.localPosition, s = toSlide(p);
    _from = p;
    _fromSlide = s;
    _dragging = false;
    _do = _Do.none;
    _border = null;
    _hitShape = null;
    final now = DateTime.now();
    _taps = now.difference(_tapTime).inMilliseconds < 400 && (p - _tapAt).distance < 18 ? _taps + 1 : 1;
    _tapTime = now;
    _tapAt = p;
    _long?.cancel();
    if (_touch) {
      final g = ev.position;
      _long = Timer(const Duration(milliseconds: 520), () {
        if (_dragging || _down.length != 1) return;
        _down.clear();
        _do = _Do.none;
        HapticFeedback.selectionClick();
        _longPress(p, g);
      });
    }
    final h = _hitHandle(p);
    if (h >= 0) {
      final x = e.selected.single;
      _handle = h;
      _box0 = e.frame(x);
      _hitShape = x;
      _do = x.kind == PKind.line ? _Do.end : (h == 8 ? _Do.rotate : _Do.resize);
      return;
    }
    if (_tableBorder(s)) return;
    final t = e.textSpot;
    if (t != null && t.contains(s, 0) && e.painter == null) {
      _do = _Do.text;
      final o = t.layout.hit(t.toText(s));
      if (!_touch) {
        if (HardwareKeyboard.instance.isShiftPressed) {
          e.setCaret(o, extend: true);
        } else {
          _anchorText = o;
          _taps == 1 ? e.setCaret(o) : _pickWord(o);
        }
      }
      return;
    }
    _hitShape = e.hit(s, _touch ? 10 / scale : 4 / scale);
    if (_hitShape == null) {
      _do = _touch ? _Do.pan : _Do.marquee;
      return;
    }
    _do = _Do.move;
  }

  void _pickWord(int o) {
    final l = e.textSpot!.layout;
    final (a, b) = _taps == 2 ? l.word(o) : l.paragraph(o);
    e.setCaret(a);
    e.setCaret(b, extend: true);
  }

  bool _tableBorder(Offset s) {
    if (!_canResize) return false;
    final x = e.selected.single, t = x.table;
    if (t == null) return false;
    final b = e.frame(x), pad = (_touch ? 10 : 4) / scale, px = s.dx - b.x, py = s.dy - b.y;
    if (px < 0 || py < 0 || px > b.w || py > b.h) return false;
    final cells = tableRects(e.measure, t, b.w);
    for (final (r, c, l, y, w, h) in cells) {
      final row = t.rows[r][c];
      final edge = t.rtl ? l : l + w;
      if (py >= y && py <= y + h && (px - edge).abs() < pad && c + row.span < t.cols.length) {
        _do = _Do.col;
        _border = (c + row.span - 1, edge);
        _hitShape = x;
        return true;
      }
      if (px >= l && px <= l + w && (py - y - h).abs() < pad && r + row.rows < t.rows.length) {
        _do = _Do.row;
        _border = (r + row.rows - 1, y + h);
        _hitShape = x;
        return true;
      }
    }
    return false;
  }

  void _onMove(PointerMoveEvent ev) {
    if (!_down.containsKey(ev.pointer)) return;
    _down[ev.pointer] = ev.localPosition;
    if (_down.length == 2) {
      final p = _down.values.toList(), mid = (p[0] + p[1]) / 2, d = (p[0] - p[1]).distance;
      _pan += mid - _pinchAt;
      _pinchAt = mid;
      zoomAt(_pinchZoom * d / math.max(1, _pinch), mid);
      return;
    }
    final p = ev.localPosition;
    if (!_dragging) {
      if ((p - _from).distance < (_touch ? 10 : 3)) return;
      _long?.cancel();
      _dragging = true;
      if (!_startDrag()) {
        _do = _Do.none;
        return;
      }
    }
    final s = toSlide(p), hk = HardwareKeyboard.instance;
    switch (_do) {
      case _Do.move:
        final free = hk.isAltPressed;
        var d = s - _fromSlide;
        if (hk.isShiftPressed) d = d.dx.abs() > d.dy.abs() ? Offset(d.dx, 0) : Offset(0, d.dy);
        if (!free) d = _snapMove(d);
        setState(() => moveBy = d);
      case _Do.resize:
        _resize(s, keep: hk.isShiftPressed);
      case _Do.rotate:
        final b = _box0!;
        var a = math.atan2(s.dy - b.cy, s.dx - b.cx) * 180 / math.pi + 90;
        final near = (a / 45).round() * 45.0;
        if (hk.isShiftPressed) {
          a = (a / 15).round() * 15.0;
        } else if ((a - near).abs() < 3) {
          a = near;
        }
        e.liveBox(_hitShape!.el, PBox(b.x, b.y, b.w, b.h, rot: (a + 360) % 360, flipH: b.flipH, flipV: b.flipV));
      case _Do.end:
        final (p1, p2) = lineEnds(_box0!);
        var q = s;
        final other = _handle == 0 ? p2 : p1;
        if (hk.isShiftPressed) {
          final a = (math.atan2(q.dy - other.$2, q.dx - other.$1) / (math.pi / 12)).round() * math.pi / 12, r = (q - Offset(other.$1, other.$2)).distance;
          q = Offset(other.$1 + math.cos(a) * r, other.$2 + math.sin(a) * r);
        } else {
          // قريب من الأفقي أو العمودي: يستقيم
          if ((q.dy - other.$2).abs() * scale < 6) q = Offset(q.dx, other.$2);
          if ((q.dx - other.$1).abs() * scale < 6) q = Offset(other.$1, q.dy);
        }
        final me = (q.dx, q.dy);
        e.liveBox(_hitShape!.el, lineBox(_handle == 0 ? me : p1, _handle == 0 ? p2 : me));
      case _Do.col || _Do.row:
        final b = e.frame(_hitShape!);
        setState(() => _guides = [_do == _Do.col ? (true, s.dx) : (false, s.dy)]);
        assert(b.w > 0);
      case _Do.marquee:
        setState(() => _marquee = Rect.fromPoints(_fromSlide, s));
      case _Do.text:
        final t = e.textSpot;
        if (t != null) e.selectText(_anchorText, t.layout.hit(t.toText(s)));
      case _Do.pan:
        if (e.zoom > 1.001) {
          _pan += ev.localDelta;
          setState(() {});
        }
      case _Do.none:
        break;
    }
  }

  bool _startDrag() {
    switch (_do) {
      case _Do.move:
        final h = _hitShape!;
        if (h.fixed) return false;
        if (!e.sel.contains(h.el)) e.select([if (_multi) ...e.sel, h.el]);
        if (e.inGroup) return false;
        if (e.editing) e.endEdit();
        // Ctrl مع السحب: نسخة
        if (HardwareKeyboard.instance.isControlPressed) e.duplicateSel(shift: 0);
      case _Do.resize || _Do.rotate || _Do.end:
        e.beginLive();
      case _Do.text:
        if (_touch) {
          final t = e.textSpot!;
          _anchorText = t.layout.hit(t.toText(_fromSlide));
        }
      default:
        break;
    }
    return true;
  }

  bool get _multi => HardwareKeyboard.instance.isShiftPressed || HardwareKeyboard.instance.isControlPressed;

  void _cancelDrag() {
    if (_do == _Do.resize || _do == _Do.rotate || _do == _Do.end) {
      if (_dragging) e.endLive();
    }
    moveBy = Offset.zero;
    _guides = const [];
    _marquee = null;
    _dragging = false;
  }

  void _onUp(PointerUpEvent ev) {
    _long?.cancel();
    final was = _down.remove(ev.pointer);
    if (was == null || _down.isNotEmpty) return;
    final act = _do, drag = _dragging, by = moveBy, s = toSlide(ev.localPosition), box = _marquee;
    _do = _Do.none;
    _dragging = false;
    _guides = const [];
    _marquee = null;
    moveBy = Offset.zero;
    if (drag) {
      switch (act) {
        case _Do.move:
          if (by != Offset.zero) e.moveSel(by.dx, by.dy);
        case _Do.resize || _Do.rotate || _Do.end:
          e.endLive();
        case _Do.col:
          final (c, at) = _border!;
          final d = s.dx - e.frame(_hitShape!).x - at;
          e.op(() => tableColResize(_hitShape!.el, c, _hitShape!.table!.rtl ? -d : d));
        case _Do.row:
          final (r, at) = _border!;
          final d = s.dy - e.frame(_hitShape!).y - at;
          e.op(() => tableRowResize(_hitShape!.el, r, tableHeights(e.measure, _hitShape!.table!, _hitShape!.box.w)[r] + d));
        case _Do.marquee:
          if (box != null) e.select([if (_multi) ...e.sel, for (final x in e.shapes) if (box.contains(Offset(e.frame(x).x, e.frame(x).y)) && box.contains(Offset(e.frame(x).x + e.frame(x).w, e.frame(x).y + e.frame(x).h))) x.el]);
        case _Do.pan:
          final d = ev.localPosition - _from;
          // سحب أفقي سريع في الهاتف: الشريحة التالية أو السابقة (من اليمين لليسار)
          if (e.zoom <= 1.001 && d.dx.abs() > 60 && d.dx.abs() > d.dy.abs() * 1.6) e.go(e.cur + (d.dx > 0 ? 1 : -1));
        default:
          break;
      }
      setState(() {});
      return;
    }
    if (act != _Do.none || _hitShape != null) _tap(act, s);
  }

  void _tap(_Do act, Offset s) {
    if (act == _Do.text) {
      if (_touch) {
        final t = e.textSpot!, o = t.layout.hit(t.toText(s));
        _taps == 1 ? e.setCaret(o) : _pickWord(o);
        e.showKeyboard();
      }
      return;
    }
    if (act == _Do.resize || act == _Do.rotate || act == _Do.end) return;
    final h = _hitShape;
    if (h == null) {
      e.select(const []);
      return;
    }
    if (e.painter != null) {
      e.paintOn(h);
      return;
    }
    if (_multi && h.kind != PKind.table) {
      e.select(e.sel.contains(h.el) ? [for (final x in e.sel) if (x != h.el) x] : [...e.sel, h.el]);
      return;
    }
    final already = e.sel.length == 1 && e.sel.single == h.el;
    if (h.kind == PKind.table) {
      final c = e.cellAt(h, s);
      if (c == null) return e.select([h.el]);
      if (_multi && already && e.cellA != null) return e.selectCells(e.cellA!, c);
      if (!_touch || (already && e.cellA == c)) {
        e.startEdit(h, cell: c, at: s);
      } else {
        e.select([h.el]);
        e.selectCells(c, c);
      }
      return;
    }
    if (h.kind == PKind.group && already) {
      final k = h.children.where((x) => e.frame(x).hit(s.dx, s.dy)).lastOrNull;
      if (k != null) return e.select([k.el]);
    }
    final empty = h.ph != null && (h.text?.isEmpty ?? true);
    if (h.kind == PKind.shape && !openGeom(h.geom) && (already || _taps > 1 || empty || (!_touch && e.onText(h, s)))) {
      e.startEdit(h, at: s);
      if (_taps == 2) _pickWord(e.caret);
      return;
    }
    e.select([h.el]);
    if (_taps == 2 && h.kind == PKind.chart) e.chartDialog();
    if (_taps == 2 && h.kind == PKind.picture) e.cropDialog();
  }

  Future<void> _longPress(Offset p, Offset global) async {
    final s = toSlide(p), t = e.textSpot;
    if (t != null && t.contains(s, 4)) {
      _taps = 2;
      _pickWord(t.layout.hit(t.toText(s)));
      return _menu(p, global, keep: true);
    }
    await _menu(p, global);
  }

  Future<void> _menu(Offset p, Offset global, {bool keep = false}) async {
    _down.clear();
    final s = toSlide(p), t = e.textSpot, inText = t != null && t.contains(s, 4);
    if (!keep && !inText) {
      final h = e.hit(s, 4 / scale);
      if (h == null) {
        e.select(const []);
      } else if (!e.sel.contains(h.el)) {
        e.select([h.el]);
      }
    }
    final box = Overlay.of(context).context.findRenderObject()! as RenderBox, items = e.contextItems();
    final i = await showMenu<int>(
      context: context,
      position: RelativeRect.fromRect(global & const Size(1, 1), Offset.zero & box.size),
      items: [for (final (i, x) in items.indexed) x == null ? const PopupMenuDivider(height: 6) : PopupMenuItem(value: i, height: 40, child: Row(children: [Icon(x.$1, size: 19), const SizedBox(width: 12), Text(x.$2)]))],
    );
    if (i != null && mounted) items[i]!.$3();
  }

  void _onSignal(PointerSignalEvent ev) {
    if (ev is! PointerScrollEvent) return;
    GestureBinding.instance.pointerSignalResolver.register(ev, (_) {
      if (HardwareKeyboard.instance.isControlPressed) {
        zoomAt(e.zoom * (ev.scrollDelta.dy > 0 ? 1 / 1.12 : 1.12), ev.localPosition);
      } else if (e.zoom > 1.001) {
        _pan -= HardwareKeyboard.instance.isShiftPressed ? Offset(ev.scrollDelta.dy, 0) : ev.scrollDelta;
        setState(() {});
      } else if (ev.scrollDelta.dy.abs() > 1) {
        e.go(e.cur + (ev.scrollDelta.dy > 0 ? 1 : -1));
      }
    });
  }

  // ───────── الحجم والمحاذاة ─────────

  void _resize(Offset s, {required bool keep}) {
    final (hx, hy) = _dirs[_handle];
    final b = _box0!, a = b.rot * math.pi / 180, d = s - _fromSlide;
    var dx = d.dx * math.cos(a) + d.dy * math.sin(a), dy = -d.dx * math.sin(a) + d.dy * math.cos(a);
    var g = const <(bool, double)>[];
    if (b.rot == 0 && !HardwareKeyboard.instance.isAltPressed) {
      final (xs, ys) = _targets();
      final out = <(bool, double)>[];
      if (hx != 0) {
        final edge = (hx > 0 ? b.x + b.w : b.x) + dx, n = _near(xs, edge);
        if (n != null) {
          dx += n - edge;
          out.add((true, n));
        }
      }
      if (hy != 0) {
        final edge = (hy > 0 ? b.y + b.h : b.y) + dy, n = _near(ys, edge);
        if (n != null) {
          dy += n - edge;
          out.add((false, n));
        }
      }
      g = out;
    }
    var w = math.max(4.0, b.w + hx * dx), h = math.max(4.0, b.h + hy * dy);
    if (hx != 0 && hy != 0 && b.w > 0 && b.h > 0 && (_hitShape!.kind == PKind.picture) != keep) {
      final k = math.max(w / b.w, h / b.h);
      w = b.w * k;
      h = b.h * k;
      g = const [];
    }
    final mx = (w - b.w) * hx / 2, my = (h - b.h) * hy / 2, cx = b.cx + mx * math.cos(a) - my * math.sin(a), cy = b.cy + mx * math.sin(a) + my * math.cos(a);
    _guides = g;
    e.liveBox(_hitShape!.el, PBox(cx - w / 2, cy - h / 2, w, h, rot: b.rot, flipH: b.flipH, flipV: b.flipV));
  }

  /// خطوط المحاذاة: حواف الشريحة ووسطها، وحواف بقية الأشكال ووسطها.
  (List<double>, List<double>) _targets() {
    final xs = <double>[0, e.page.width / 2, e.page.width], ys = <double>[0, e.page.height / 2, e.page.height];
    for (final x in e.shapes) {
      if (e.sel.contains(x.el) || x.kind == PKind.line) continue;
      final b = e.frame(x);
      xs.addAll([b.x, b.cx, b.x + b.w]);
      ys.addAll([b.y, b.cy, b.y + b.h]);
    }
    return (xs, ys);
  }

  double? _near(List<double> l, double v) {
    double? best;
    for (final x in l) {
      if ((x - v).abs() * scale < 6 && (best == null || (x - v).abs() < (best - v).abs())) best = x;
    }
    return best;
  }

  Offset _snapMove(Offset d) {
    final l = [for (final x in e.selected) e.frame(x)];
    if (l.isEmpty) return d;
    final x0 = l.map((b) => b.x).reduce(math.min), x1 = l.map((b) => b.x + b.w).reduce(math.max), y0 = l.map((b) => b.y).reduce(math.min), y1 = l.map((b) => b.y + b.h).reduce(math.max);
    final (xs, ys) = _targets();
    final g = <(bool, double)>[];
    double fix(List<double> to, List<double> mine, double by, bool vertical) {
      double? shift;
      double at = 0;
      for (final m in mine) {
        final n = _near(to, m + by);
        if (n != null && (shift == null || (n - m - by).abs() < shift.abs())) {
          shift = n - m - by;
          at = n;
        }
      }
      if (shift != null) g.add((vertical, at));
      return by + (shift ?? 0);
    }

    final out = Offset(fix(xs, [x0, (x0 + x1) / 2, x1], d.dx, true), fix(ys, [y0, (y0 + y1) / 2, y1], d.dy, false));
    _guides = g;
    return out;
  }

  // ───────── العرض ─────────

  Widget _grip(bool start) {
    final (a, b) = e.range;
    final t = e.textSpot!, c = t.layout.caret(start ? a : b), p = toView(t.toSlide(c.bottomLeft));
    return Positioned(
      left: p.dx - 18,
      top: p.dy - 4,
      child: GestureDetector(
        key: Key(start ? 'grip_a' : 'grip_b'),
        behavior: HitTestBehavior.opaque,
        onPanUpdate: (d) {
          final box = context.findRenderObject()! as RenderBox, s = toSlide(box.globalToLocal(d.globalPosition) - const Offset(0, 24)), o = t.layout.hit(t.toText(s));
          final (x, y) = e.range;
          start ? e.selectText(math.min(o, y - 1), y) : e.selectText(x, math.max(o, x + 1));
        },
        child: SizedBox(width: 36, height: 36, child: Align(alignment: Alignment.topCenter, child: Container(width: 16, height: 16, decoration: BoxDecoration(color: Theme.of(context).colorScheme.primary, shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 2))))),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        _layout(box.biggest);
        final cs = Theme.of(context).colorScheme, page = e.page, slide = e.slide, spot = e.textSpot;
        final caretAt = spot == null ? Offset.zero : toView(spot.toSlide(spot.layout.caret(e.caret).topLeft));
        final phone = const {TargetPlatform.android, TargetPlatform.iOS}.contains(Theme.of(context).platform);
        return ClipRect(
          child: Stack(children: [
            Positioned.fill(
              child: Listener(
                key: const Key('slide_stage'),
                behavior: HitTestBehavior.opaque,
                onPointerDown: _onDown,
                onPointerMove: _onMove,
                onPointerUp: _onUp,
                onPointerCancel: (ev) {
                  _long?.cancel();
                  _down.remove(ev.pointer);
                  setState(_cancelDrag);
                },
                onPointerSignal: _onSignal,
                onPointerPanZoomStart: (ev) => _pinchZoom = e.zoom,
                onPointerPanZoomUpdate: (ev) {
                  if (ev.scale != 1) return zoomAt(_pinchZoom * ev.scale, ev.localPosition);
                  _pan += ev.localPanDelta;
                  setState(() {});
                },
                child: ColoredBox(color: cs.brightness == Brightness.dark ? cs.surfaceContainerLowest : const Color(0xFFDFE2E8)),
              ),
            ),
            if (slide != null)
              Positioned(
                left: origin.dx,
                top: origin.dy,
                width: page.width * scale,
                height: page.height * scale,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: const BoxDecoration(boxShadow: [BoxShadow(color: Color(0x40000000), blurRadius: 14, offset: Offset(0, 4))]),
                    child: RepaintBoundary(
                      child: CustomPaint(
                        painter: SlidePainter(slide, page, e.images, shift: moveBy == Offset.zero ? null : (s) => e.sel.contains(s.el) ? (moveBy.dx, moveBy.dy) : null),
                      ),
                    ),
                  ),
                ),
              ),
            if (slide != null) Positioned.fill(child: IgnorePointer(child: CustomPaint(painter: _StagePainter(this, cs, _overlay)))),
            if (slide != null) ..._slots(),
            // حقل الكتابة نفسه مخفي: يستقبل لوحة المفاتيح، والنص يُرسم في مكانه من الشريحة
            if (e.editing)
              Positioned(
                left: caretAt.dx.clamp(0, math.max(0, box.maxWidth - 4)),
                top: caretAt.dy.clamp(0, math.max(0, box.maxHeight - 24)),
                width: 2,
                height: 20,
                child: IgnorePointer(
                  child: ClipRect(
                    child: OverflowBox(
                      maxWidth: 4000,
                      minWidth: 4000,
                      maxHeight: 400,
                      alignment: Alignment.topLeft,
                      child: Opacity(
                        opacity: 0,
                        child: TextField(
                          key: const Key('slide_text'),
                          controller: e.ed,
                          focusNode: e.edFocus,
                          maxLines: null,
                          autofocus: true,
                          showCursor: false,
                          enableInteractiveSelection: false,
                          scrollPhysics: const NeverScrollableScrollPhysics(),
                          style: const TextStyle(fontSize: 4),
                          decoration: const InputDecoration.collapsed(hintText: ''),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            if (phone && spot != null && e.range.$1 != e.range.$2) ...[_grip(true), _grip(false)],
          ]),
        );
      });

  /// خانات المحتوى الفارغة: أزرار سريعة (جدول، رسم بياني، صورة) في وسطها كما في بوربوينت.
  List<Widget> _slots() => [
        for (final s in e.shapes)
          if (e.isSlot(s) && e.editShape != s.el)
            () {
              final b = e.frame(s), c = toView(Offset(b.cx, b.cy)), pic = s.ph == 'pic';
              final w = pic ? 48.0 : 144.0;
              if (b.w * scale < w + 10 || b.h * scale < 90) return const SizedBox.shrink();
              return Positioned(
                left: c.dx - w / 2,
                top: c.dy - 20,
                width: w,
                height: 44,
                child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  if (!pic) IconButton(key: Key('slot_table_${s.id}'), tooltip: 'جدول', onPressed: () => e.tableDialog(slot: s.el), icon: const Icon(Icons.table_chart_outlined, color: Color(0xFF6B7280))),
                  if (!pic) IconButton(key: Key('slot_chart_${s.id}'), tooltip: 'رسم بياني', onPressed: () => e.chartDialog(slot: s.el), icon: const Icon(Icons.bar_chart_rounded, color: Color(0xFF6B7280))),
                  IconButton(key: Key('slot_pic_${s.id}'), tooltip: 'صورة', onPressed: () => e.insertPicture(slot: s.el), icon: const Icon(Icons.image_outlined, color: Color(0xFF6B7280))),
                ]),
              );
            }(),
      ];
}

/// طرفا الخط (البداية والنهاية) بعد الدوران والقلب.
((double, double), (double, double)) lineEnds(PBox b) {
  final a = b.rot * math.pi / 180;
  (double, double) at(double x, double y) {
    final dx = (b.flipH ? -x : x) * b.w / 2, dy = (b.flipV ? -y : y) * b.h / 2;
    return (b.cx + dx * math.cos(a) - dy * math.sin(a), b.cy + dx * math.sin(a) + dy * math.cos(a));
  }

  return (at(-1, -1), at(1, 1));
}

PBox lineBox((double, double) p, (double, double) q) => PBox(math.min(p.$1, q.$1), math.min(p.$2, q.$2), (q.$1 - p.$1).abs(), (q.$2 - p.$2).abs(), flipH: q.$1 < p.$1, flipV: q.$2 < p.$2);

/// ما فوق الشريحة: إطارات التحديد والمقابض، وخطوط المحاذاة، والمؤشر، وتلميحات الخانات الفارغة.
class _StagePainter extends CustomPainter {
  _StagePainter(this.s, this.cs, Listenable repaint) : super(repaint: repaint);
  final SlideStageState s;
  final ColorScheme cs;
  static const _blue = Color(0xFF2B7DE9);

  @override
  void paint(Canvas c, Size size) {
    final e = s.e, k = s.scale;
    // التلميحات
    c.save();
    c.translate(s.origin.dx, s.origin.dy);
    c.scale(k);
    for (final x in e.shapes) {
      if (x.ph == null || !(x.text?.isEmpty ?? true) || x.kind != PKind.shape) continue;
      final b = x.box, r = Rect.fromLTWH(b.x, b.y, b.w, b.h);
      c.drawPath(
          CanvasSlideSink.dashed(Path()..addRect(r), [4 / k, 3 / k]),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1 / k
            ..color = const Color(0xFF9AA3AF));
      if (e.editShape == x.el || x.text == null) continue;
      final p = x.text!.paras.firstOrNull;
      final f = textFrame(x), hint = PText([PPara([PRun(e.hintOf(x), size: math.min(p?.endSize ?? 18, 32), color: const PColor('9AA3AF'), font: 'IBMPlexArabic')], align: p?.align ?? 'r', rtl: p?.rtl ?? true, marL: p?.bullet == null ? 0 : p!.marL)], anchor: x.text!.anchor, left: x.text!.left, right: x.text!.right, top: x.text!.top, bottom: x.text!.bottom);
      c.save();
      c.translate(b.cx, b.cy);
      c.rotate(f.angle * math.pi / 180);
      c.translate(f.x, f.y);
      CanvasSlideSink(c, e.images).text(hint, f.w, f.h);
      c.restore();
    }
    c.restore();

    final by = s.moveBy * k;
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..color = _blue;
    void frame(PBox b, Paint p, {bool dash = false}) {
      c.save();
      final m = s.toView(Offset(b.cx, b.cy)) + by;
      c.translate(m.dx, m.dy);
      c.rotate(b.rot * math.pi / 180);
      final r = Rect.fromCenter(center: Offset.zero, width: b.w * k, height: b.h * k);
      dash ? c.drawPath(CanvasSlideSink.dashed(Path()..addRect(r), const [5, 3]), p) : c.drawRect(r, p);
      c.restore();
    }

    for (final x in e.selected) {
      if (x.kind == PKind.line) continue;
      frame(e.frame(x), edge, dash: e.editing || e.inGroup);
    }
    // الخلايا المحددة
    final t = e.selected.length == 1 ? e.selected.single : null;
    if (t?.table != null && e.cellA != null) {
      final b = e.frame(t!), a = e.cellA!, z = e.cellB ?? a;
      final r1 = math.min(a.$1, z.$1), r2 = math.max(a.$1, z.$1), c1 = math.min(a.$2, z.$2), c2 = math.max(a.$2, z.$2);
      for (final (r, i, l, y, w, h) in tableRects(e.measure, t.table!, b.w)) {
        if (r < r1 || r > r2 || i < c1 || i > c2) continue;
        final q = s.toView(Offset(b.x + l, b.y + y)) & Size(w * k, h * k);
        if (!e.editing) c.drawRect(q, Paint()..color = _blue.withValues(alpha: 0.14));
        c.drawRect(q.deflate(1), edge);
      }
    }
    if (s._canResize && e.painter == null) {
      final x = e.selected.single, h = s._handles(x);
      final white = Paint()..color = Colors.white;
      if (h.length == 9) c.drawLine(h[1] + by, h[8] + by, edge);
      for (final (i, p) in h.indexed) {
        if (h.length > 2 && i < 8 && i.isOdd && (h[0] - h[4]).distance < 40) continue;
        final r = i == 8 ? 6.0 : 5.0;
        c
          ..drawCircle(p + by, r, white)
          ..drawCircle(p + by, r, edge);
        if (i == 8) c.drawCircle(p + by, 2, Paint()..color = _blue);
      }
    }
    // خطوط المحاذاة
    final g = Paint()
      ..color = const Color(0xFFE5484D)
      ..strokeWidth = 1;
    for (final (v, at) in s._guides) {
      final p = s.toView(Offset(v ? at : 0, v ? 0 : at));
      v ? c.drawLine(Offset(p.dx, 0), Offset(p.dx, size.height), g) : c.drawLine(Offset(0, p.dy), Offset(size.width, p.dy), g);
    }
    if (s._marquee != null) {
      final r = Rect.fromPoints(s.toView(s._marquee!.topLeft), s.toView(s._marquee!.bottomRight));
      c
        ..drawRect(r, Paint()..color = _blue.withValues(alpha: 0.12))
        ..drawRect(r, edge);
    }
    // التحديد والمؤشر داخل النص
    final spot = e.textSpot;
    if (spot != null) {
      final o = s.toView(Offset(spot.cx, spot.cy));
      c.save();
      c.translate(o.dx, o.dy);
      c.rotate(spot.angle * math.pi / 180);
      c.scale(k);
      c.translate(spot.at.dx, spot.at.dy);
      final (a, b) = e.range;
      if (a != b) {
        final p = Paint()..color = _blue.withValues(alpha: 0.3);
        for (final r in spot.layout.boxes(a, b)) {
          c.drawRect(r, p);
        }
      } else if (s._caretOn) {
        final r = spot.layout.caret(a), w = 1.8 / k;
        // لون يظهر على خلفية النص
        c.drawRect(Rect.fromLTWH(r.left - w / 2, r.top, w, r.height), Paint()..color = e.caretColor);
      }
      c.restore();
    }
  }

  @override
  bool shouldRepaint(_StagePainter o) => true;
}
