import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show PointerScrollEvent, kSecondaryMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:xml/xml.dart' show XmlElement;

import '../../core/archive/archive_text.dart' show showNumber;
import '../../core/full_screen.dart';
import '../../core/pptx/pptx_pkg.dart';
import '../../core/pptx/slide_draw.dart';
import '../../core/pptx/slide_edit.dart';
import '../../core/pptx/slide_model.dart';
import 'slide_canvas.dart';

/// عرض الشرائح ملء الشاشة: الانتقالات وحركات الدخول، والقلم والمؤشر الضوئي، والتوقيت التلقائي.
/// بطريقة المقدّم: الشريحة الحالية والتالية والملاحظات والوقت. يرجع رقم آخر شريحة عُرضت.
class SlideShowScreen extends StatefulWidget {
  const SlideShowScreen({super.key, required this.pkg, required this.images, this.start = 0, this.presenter = false, this.loop = false});
  final PptxPkg pkg;
  final SlideImages images;
  final int start;
  final bool presenter, loop;

  @override
  State<SlideShowScreen> createState() => SlideShowScreenState();
}

enum _Tool { none, laser, pen }

class SlideShowScreenState extends State<SlideShowScreen> with TickerProviderStateMixin {
  late final SlideReader _rd = SlideReader(widget.pkg);
  late final List<int> _list;
  final _slides = <int, PSlide>{};

  /// الموضع في قائمة الشرائح المعروضة، ويساوي طولها عند شاشة النهاية.
  int at = 0;

  /// مجموعات حركات الشريحة، وكم مجموعة ظهرت.
  List<List<SlideAnim>> groups = const [];
  int step = 0;
  PSlide? _old;
  String _kind = '';
  late final _trans = AnimationController(vsync: this)..addStatusListener((s) => s == AnimationStatus.completed ? setState(() => _old = null) : null);
  late final _anim = AnimationController(vsync: this)..addStatusListener((s) => s == AnimationStatus.completed ? _schedule() : null);
  Timer? _auto, _clock;
  final _since = Stopwatch()..start();
  bool black = false, _bar = true;
  _Tool tool = _Tool.none;
  Color _ink = const Color(0xFFE5484D);
  Offset? _laser;
  final _strokes = <int, List<(Color, List<Offset>)>>{};
  final _focus = FocusNode(debugLabel: 'عرض الشرائح');
  String _digits = '';
  Offset? _downAt;
  bool _secondary = false;
  Timer? _hide;

  bool get ended => at >= _list.length;
  int get slideIndex => _list[at.clamp(0, _list.length - 1)];
  bool get _rtl => widget.pkg.pres.getAttribute('rtl') == '1';
  Size get _page {
    final (w, h) = widget.pkg.size;
    return Size(w, h);
  }

  PSlide _slide(int i) => _slides[i] ??= _rd.read(i);

  @override
  void initState() {
    super.initState();
    final n = widget.pkg.slides.length;
    // شريحة مخفية تُعرض فقط إذا بدأ العرض منها
    _list = [for (var i = 0; i < n; i++) if (!widget.pkg.hidden(i) || i == widget.start) i];
    at = math.max(0, _list.indexOf(widget.start));
    FullScreen.enter();
    _load();
    _wake();
    if (widget.presenter) _clock = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    FullScreen.leave();
    for (final t in [_auto, _clock, _hide]) {
      t?.cancel();
    }
    _trans.dispose();
    _anim.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _wake() {
    if (!_bar) setState(() => _bar = true);
    _hide?.cancel();
    _hide = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _bar = false);
    });
  }

  XmlElement get _root => widget.pkg.xml(widget.pkg.slides[slideIndex].path)!.rootElement;

  void _load({bool full = false}) {
    _auto?.cancel();
    _anim.stop();
    final l = <List<SlideAnim>>[];
    final ids = {for (final s in _slide(slideIndex).shapes) s.id};
    for (final a in animsOf(_root)) {
      if (!ids.contains(a.shape)) continue;
      a.click || l.isEmpty ? l.add([a]) : l.last.add(a);
    }
    groups = l;
    step = full ? l.length : 0;
    if (!full && l.isNotEmpty && !l.first.first.click) {
      _play();
    } else {
      _schedule();
    }
  }

  /// الحركة التالية.
  void _play() {
    final g = groups[step];
    step++;
    _anim.duration = Duration(milliseconds: (g.fold(0.0, (m, a) => math.max(m, a.effect == 'appear' ? 0.01 : a.seconds)) * 1000).round());
    setState(() {});
    _anim.forward(from: 0);
  }

  /// بعد اكتمال الحركات: الانتقال التلقائي إن كان مضبوطاً.
  void _schedule() {
    _auto?.cancel();
    if (ended || step < groups.length && groups[step].first.click == false) return;
    final (_, _, after) = transitionOf(_root);
    if (after == null) return;
    _auto = Timer(Duration(milliseconds: math.max(200, after * 1000).round()), () => step < groups.length ? _play() : next());
  }

  void next() {
    if (black) return setState(() => black = false);
    if (ended) return widget.loop ? _to(0) : _exit();
    if (_anim.isAnimating) {
      _anim.value = 1;
      return setState(() {});
    }
    if (step < groups.length) return _play();
    if (at + 1 >= _list.length) {
      if (widget.loop) return _to(0);
      _auto?.cancel();
      return setState(() {
        _old = null;
        at = _list.length;
      });
    }
    _to(at + 1);
  }

  void back() {
    if (black) return setState(() => black = false);
    if (ended) {
      setState(() => at = _list.length - 1);
      return _load(full: true);
    }
    if (step > 0 && groups.isNotEmpty && !(step == 1 && !groups.first.first.click)) {
      _anim.stop();
      return setState(() => step--);
    }
    if (at > 0) _to(at - 1, back: true);
  }

  void _to(int i, {bool back = false}) {
    final was = ended ? null : _slide(slideIndex);
    setState(() {
      at = i.clamp(0, _list.length - 1);
      black = false;
      _load(full: back);
      final (kind, speed, _) = transitionOf(_root);
      _kind = kind == 'random' ? slideTransitions[1 + math.Random().nextInt(slideTransitions.length - 2)].$1 : kind;
      if (was != null && !back && _kind.isNotEmpty && _kind != 'cut') {
        _old = was;
        _trans.duration = Duration(milliseconds: switch (speed) { 'slow' => 1200, 'fast' => 400, _ => 750 });
        _trans.forward(from: 0);
      } else {
        _old = null;
        _trans.stop();
      }
    });
  }

  void _exit() => Navigator.pop(context, slideIndex);

  KeyEventResult _key(FocusNode n, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    _wake();
    if (k == LogicalKeyboardKey.escape) {
      if (tool != _Tool.none) {
        setState(() => tool = _Tool.none);
      } else {
        _exit();
      }
      return KeyEventResult.handled;
    }
    final d = RegExp(r'^[0-9٠-٩]$').hasMatch(e.character ?? '') ? e.character! : '';
    if (d.isNotEmpty) {
      _digits += d.codeUnitAt(0) >= 0x660 ? '${d.codeUnitAt(0) - 0x660}' : d;
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.enter && _digits.isNotEmpty) {
      final i = _list.indexOf((int.tryParse(_digits) ?? 0) - 1);
      _digits = '';
      if (i >= 0) _to(i);
      return KeyEventResult.handled;
    }
    _digits = '';
    // عرض من اليمين لليسار: السهم الأيسر هو التالي
    final fwd = _rtl ? LogicalKeyboardKey.arrowLeft : LogicalKeyboardKey.arrowRight, bwd = _rtl ? LogicalKeyboardKey.arrowRight : LogicalKeyboardKey.arrowLeft;
    if ({fwd, LogicalKeyboardKey.arrowDown, LogicalKeyboardKey.pageDown, LogicalKeyboardKey.space, LogicalKeyboardKey.enter, LogicalKeyboardKey.keyN}.contains(k)) {
      next();
    } else if ({bwd, LogicalKeyboardKey.arrowUp, LogicalKeyboardKey.pageUp, LogicalKeyboardKey.backspace, LogicalKeyboardKey.keyP}.contains(k)) {
      back();
    } else if (k == LogicalKeyboardKey.home) {
      _to(0);
    } else if (k == LogicalKeyboardKey.end) {
      _to(_list.length - 1);
    } else if (k == LogicalKeyboardKey.keyB || k == LogicalKeyboardKey.period) {
      setState(() => black = !black);
    } else if (k == LogicalKeyboardKey.keyE) {
      setState(() => _strokes.remove(slideIndex));
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  /// الرابط تحت النقطة (على الشريحة)، إن وُجد.
  String? _linkAt(Offset p) {
    for (final s in _slide(slideIndex).shapes.reversed) {
      final t = s.text;
      if (t == null || t.isEmpty || !s.box.hit(p.dx, p.dy)) continue;
      final f = textFrame(s), a = -f.angle * math.pi / 180, d = p - Offset(s.box.cx, s.box.cy);
      final q = Offset(d.dx * math.cos(a) - d.dy * math.sin(a) - f.x, d.dx * math.sin(a) + d.dy * math.cos(a) - f.y);
      final (l, o) = placeText(t, f.w, f.h);
      final x = q - o;
      if (x.dy < 0 || x.dy > l.height) return null;
      final i = l.hit(x);
      return l.boxes(math.max(0, i - 1), math.min(l.length, i + 1)).any((r) => r.inflate(3).contains(x)) ? l.runAt(math.max(1, i))?.link : null;
    }
    return null;
  }

  // ───────── الرسم ─────────

  Widget _stage(BoxConstraints box, {bool inputs = true}) {
    final k = math.min(box.maxWidth / _page.width, box.maxHeight / _page.height), size = _page * k;
    if (ended) {
      return GestureDetector(
        key: const Key('show_end'),
        behavior: HitTestBehavior.opaque,
        onTap: next,
        child: const ColoredBox(color: Colors.black, child: Center(child: Text('انتهى العرض. انقر للخروج', style: TextStyle(color: Colors.white70, fontSize: 17)))),
      );
    }
    final now = AnimatedBuilder(animation: _anim, builder: (_, __) => SizedBox.fromSize(size: size, child: CustomPaint(painter: _ShowPainter(_slide(slideIndex), _page, widget.images, _state(), _anim.value))));
    final old = _old;
    Widget view = now;
    if (old != null) {
      view = AnimatedBuilder(
        animation: _trans,
        child: RepaintBoundary(child: now),
        builder: (_, c) => ClipRect(child: _blend(_kind, Curves.easeInOut.transform(_trans.value), SizedBox.fromSize(size: size, child: SlideView(slide: old, size: _page, images: widget.images)), c!, size)),
      );
    }
    final body = SizedBox.fromSize(
      size: size,
      child: Stack(children: [
        Positioned.fill(child: view),
        if (black) const Positioned.fill(child: ColoredBox(color: Colors.black)),
        Positioned.fill(child: IgnorePointer(child: CustomPaint(painter: _InkPainter(_strokes[slideIndex] ?? const [], tool == _Tool.laser ? _laser : null, k)))),
      ]),
    );
    if (!inputs) return Center(child: body);
    final left = (box.maxWidth - size.width) / 2, top = (box.maxHeight - size.height) / 2;
    Offset slideOf(Offset p) => (p - Offset(left, top)) / k;
    return MouseRegion(
      cursor: tool == _Tool.none ? (_bar ? SystemMouseCursors.basic : SystemMouseCursors.none) : (tool == _Tool.pen ? SystemMouseCursors.precise : SystemMouseCursors.none),
      onHover: (e) {
        _wake();
        if (tool == _Tool.laser) setState(() => _laser = slideOf(e.localPosition));
      },
      child: Listener(
        key: const Key('show_stage'),
        behavior: HitTestBehavior.opaque,
        onPointerSignal: (e) => e is PointerScrollEvent && e.scrollDelta.dy.abs() > 1 ? (e.scrollDelta.dy > 0 ? next() : back()) : null,
        onPointerDown: (e) {
          _wake();
          _downAt = e.localPosition;
          _secondary = e.buttons & kSecondaryMouseButton != 0;
          if (tool == _Tool.pen) setState(() => (_strokes[slideIndex] ??= []).add((_ink, [slideOf(e.localPosition)])));
          if (tool == _Tool.laser) setState(() => _laser = slideOf(e.localPosition));
        },
        onPointerMove: (e) {
          if (tool == _Tool.pen) setState(() => _strokes[slideIndex]!.last.$2.add(slideOf(e.localPosition)));
          if (tool == _Tool.laser) setState(() => _laser = slideOf(e.localPosition));
        },
        onPointerUp: (e) {
          final from = _downAt;
          _downAt = null;
          if (from == null || tool != _Tool.none) return;
          final d = e.localPosition - from;
          if (d.dx.abs() > 50 && d.dx.abs() > d.dy.abs()) return (d.dx > 0) == _rtl ? next() : back();
          if (d.distance > 18) return;
          if (_secondary) return back();
          final link = black ? null : _linkAt(slideOf(e.localPosition));
          if (link != null) {
            final u = Uri.tryParse(link);
            if (u != null && const {'http', 'https', 'mailto', 'tel'}.contains(u.scheme)) launchUrl(u, mode: LaunchMode.externalApplication).ignore();
            return;
          }
          // لمس الطرف الخلفي يرجع
          final x = e.localPosition.dx / box.maxWidth;
          (_rtl ? x > 0.8 : x < 0.2) ? back() : next();
        },
        child: ColoredBox(color: Colors.black, child: Center(child: body)),
      ),
    );
  }

  /// تقدّم كل شكل: لم يظهر (-1)، يتحرك الآن (0)، ظاهر (1).
  Map<int, (int, SlideAnim)> _state() => {
        for (final (g, l) in groups.indexed)
          for (final a in l) a.shape: (g >= step ? -1 : (g == step - 1 && _anim.isAnimating ? 0 : 1), a),
      };

  static Widget _blend(String kind, double t, Widget old, Widget now, Size s) {
    Widget move(Widget w, double x, double y) => Transform.translate(offset: Offset(x * s.width, y * s.height), child: w);
    Widget cut(Path Function() p) => Stack(children: [old, ClipPath(clipper: _Cut(p()), child: now)]);
    final c = Offset(s.width / 2, s.height / 2), r = c.distance;
    return switch (kind) {
      'push' => Stack(children: [move(old, t, 0), move(now, t - 1, 0)]),
      'cover' => Stack(children: [old, move(now, t - 1, 0)]),
      'uncover' => Stack(children: [now, move(old, t, 0)]),
      'wipe' => cut(() => Path()..addRect(Rect.fromLTWH(0, 0, s.width * t, s.height))),
      'split' => cut(() => Path()..addRect(Rect.fromCenter(center: c, width: s.width * t, height: s.height))),
      'circle' => cut(() => Path()..addOval(Rect.fromCircle(center: c, radius: r * t))),
      'diamond' => cut(() => Path()..addPolygon([c + Offset(0, -2 * r * t), c + Offset(2 * r * t, 0), c + Offset(0, 2 * r * t), c + Offset(-2 * r * t, 0)], true)),
      'zoom' => Stack(children: [old, Opacity(opacity: math.min(1, t * 2), child: Transform.scale(scale: 0.4 + 0.6 * t, child: now))]),
      'blinds' => cut(() {
          final p = Path(), h = s.height / 8;
          for (var i = 0; i < 8; i++) {
            p.addRect(Rect.fromLTWH(0, i * h, s.width, h * t));
          }
          return p;
        }),
      'checker' => cut(() {
          final p = Path(), w = s.width / 8, h = s.height / 6;
          for (var y = 0; y < 6; y++) {
            for (var x = 0; x < 9; x++) {
              p.addRect(Rect.fromLTWH((x - (y.isOdd ? 0.5 : 0)) * w, y * h, w * t, h));
            }
          }
          return p;
        }),
      _ => Stack(children: [old, Opacity(opacity: t, child: now)]),
    };
  }

  Widget _controls() {
    Widget b(String key, IconData i, String tip, VoidCallback f, {bool on = false}) => IconButton(key: Key(key), tooltip: tip, onPressed: f, style: IconButton.styleFrom(foregroundColor: on ? const Color(0xFFE5B34B) : Colors.white, minimumSize: const Size(44, 44)), icon: Icon(i, size: 22));
    void pick(_Tool t) => setState(() => tool = tool == t ? _Tool.none : t);
    final n = ended ? _list.length : at + 1;
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 250),
      opacity: _bar || widget.presenter ? 1 : 0.18,
      child: DecoratedBox(
        decoration: BoxDecoration(color: const Color(0xB3181A1F), borderRadius: BorderRadius.circular(24)),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            const SizedBox(width: 6),
            b('show_back', _rtl ? Icons.chevron_right_rounded : Icons.chevron_left_rounded, 'السابق', back),
            Text('${showNumber('$n')} / ${showNumber('${_list.length}')}', key: const Key('show_count'), style: const TextStyle(color: Colors.white, fontSize: 13)),
            b('show_next', _rtl ? Icons.chevron_left_rounded : Icons.chevron_right_rounded, 'التالي', next),
            b('show_pen', Icons.edit_rounded, 'قلم', () => pick(_Tool.pen), on: tool == _Tool.pen),
            if (tool == _Tool.pen) ...[
              for (final c in const [Color(0xFFE5484D), Color(0xFF2B7DE9), Color(0xFFFFC53D), Color(0xFFFFFFFF), Color(0xFF111111)])
                GestureDetector(key: Key('show_ink_${c.toARGB32().toRadixString(16)}'), onTap: () => setState(() => _ink = c), child: Container(width: 24, height: 24, margin: const EdgeInsets.symmetric(horizontal: 4), decoration: BoxDecoration(color: c, shape: BoxShape.circle, border: Border.all(color: _ink == c ? const Color(0xFFE5B34B) : Colors.white54, width: _ink == c ? 3 : 1)))),
              b('show_erase', Icons.auto_fix_normal_rounded, 'مسح الرسم', () => setState(() => _strokes.remove(slideIndex))),
            ],
            b('show_laser', Icons.adjust_rounded, 'مؤشر ضوئي', () => pick(_Tool.laser), on: tool == _Tool.laser),
            b('show_black', Icons.brightness_2_outlined, 'شاشة سوداء', () => setState(() => black = !black), on: black),
            b('show_exit', Icons.close_rounded, 'إنهاء العرض (Esc)', _exit),
            const SizedBox(width: 6),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final body = widget.presenter ? _presenter() : Stack(children: [Positioned.fill(child: LayoutBuilder(builder: (_, b) => _stage(b))), PositionedDirectional(bottom: 12, start: 12, end: 12, child: Align(alignment: AlignmentDirectional.bottomStart, child: _controls()))]);
    return Focus(focusNode: _focus, autofocus: true, onKeyEvent: _key, child: Material(color: Colors.black, child: body));
  }

  Widget _presenter() {
    final n = at + 1 < _list.length ? _list[at + 1] : null, notes = ended ? '' : widget.pkg.notesText(slideIndex), t = _since.elapsed;
    String two(int x) => x.toString().padLeft(2, '0');
    final clock = '${t.inHours > 0 ? '${two(t.inHours)}:' : ''}${two(t.inMinutes % 60)}:${two(t.inSeconds % 60)}', now = TimeOfDay.now();
    final side = [
      Row(children: [
        Text(clock, key: const Key('show_timer'), textDirection: TextDirection.ltr, style: const TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w700)),
        IconButton(tooltip: 'تصفير الوقت', onPressed: () => setState(_since.reset), icon: const Icon(Icons.replay_rounded, color: Colors.white70, size: 20)),
        const Spacer(),
        Text('${two(now.hour)}:${two(now.minute)}', textDirection: TextDirection.ltr, style: const TextStyle(color: Colors.white70, fontSize: 16)),
      ]),
      const Padding(padding: EdgeInsets.symmetric(vertical: 6), child: Text('التالية', style: TextStyle(color: Colors.white70))),
      AspectRatio(aspectRatio: _page.width / _page.height, child: n == null ? const ColoredBox(color: Color(0xFF22252C), child: Center(child: Text('نهاية العرض', style: TextStyle(color: Colors.white54)))) : SlideView(slide: _slide(n), size: _page, images: widget.images)),
      const Padding(padding: EdgeInsets.symmetric(vertical: 6), child: Text('الملاحظات', style: TextStyle(color: Colors.white70))),
      Expanded(child: SingleChildScrollView(child: Align(alignment: AlignmentDirectional.topStart, child: Text(notes.trim().isEmpty ? 'لا توجد ملاحظات لهذه الشريحة.' : notes, key: const Key('show_notes'), style: const TextStyle(color: Colors.white, fontSize: 18, height: 1.6))))),
    ];
    return ColoredBox(
      color: const Color(0xFF15171C),
      child: SafeArea(
        child: LayoutBuilder(builder: (context, b) {
          final main = Column(children: [Expanded(child: Padding(padding: const EdgeInsets.all(12), child: LayoutBuilder(builder: (_, b) => _stage(b)))), Padding(padding: const EdgeInsets.only(bottom: 12), child: _controls())]);
          if (b.maxWidth >= b.maxHeight) return Row(children: [Expanded(flex: 7, child: main), SizedBox(width: b.maxWidth * 0.32, child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: side)))]);
          return Column(children: [Expanded(flex: 5, child: main), Expanded(flex: 5, child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [side[0], Expanded(child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: side[2]), const SizedBox(width: 12), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [side[3], side[4]]))]))])))]);
        }),
      ),
    );
  }
}

class _Cut extends CustomClipper<Path> {
  _Cut(this.path);
  final Path path;
  @override
  Path getClip(Size size) => path;
  @override
  bool shouldReclip(_Cut o) => true;
}

class _ShowPainter extends CustomPainter {
  _ShowPainter(this.slide, this.page, this.images, this.state, this.t) : super(repaint: images);
  final PSlide slide;
  final Size page;
  final SlideImages images;
  final Map<int, (int, SlideAnim)> state;
  final double t;

  @override
  void paint(Canvas c, Size size) {
    c.save();
    c.clipRect(Offset.zero & size);
    c.scale(size.width / page.width, size.height / page.height);
    final sink = CanvasSlideSink(c, images);
    drawSlide(sink, PSlide(slide.path, const [], slide.background), page.width, page.height);
    for (final s in slide.shapes) {
      final (phase, a) = s.fixed ? (1, null) : state[s.id] ?? (1, null);
      if (phase < 0) continue;
      if (phase > 0 || a == null || a.effect == 'appear') {
        drawShape(sink, s);
        continue;
      }
      final v = Curves.easeOut.transform(t), b = s.box, r = Rect.fromLTWH(b.x, b.y, b.w, b.h);
      c.save();
      switch (a.effect) {
        case 'fly':
          c.translate(0, (page.height - b.y + 4) * (1 - v));
          drawShape(sink, s);
        case 'zoom':
          c.translate(b.cx, b.cy);
          c.scale(math.max(0.001, v));
          c.translate(-b.cx, -b.cy);
          drawShape(sink, s);
        case 'wipe':
          final h = (b.h + 12) * v;
          c.clipRect(Rect.fromLTRB(b.x - 6, b.y + b.h + 6 - h, b.x + b.w + 6, b.y + b.h + 6));
          drawShape(sink, s);
        default:
          c.saveLayer(r.inflate(60), Paint()..color = Colors.white.withValues(alpha: v));
          drawShape(sink, s);
          c.restore();
      }
      c.restore();
    }
    c.restore();
  }

  @override
  bool shouldRepaint(_ShowPainter o) => true;
}

class _InkPainter extends CustomPainter {
  _InkPainter(this.strokes, this.laser, this.k);
  final List<(Color, List<Offset>)> strokes;
  final Offset? laser;
  final double k;

  @override
  void paint(Canvas c, Size s) {
    c.save();
    c.scale(k);
    for (final (color, pts) in strokes) {
      final p = Path()..moveTo(pts.first.dx, pts.first.dy);
      for (final x in pts.skip(1)) {
        p.lineTo(x.dx, x.dy);
      }
      if (pts.length == 1) p.lineTo(pts.first.dx + 0.1, pts.first.dy);
      c.drawPath(
          p,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round
            ..color = color);
    }
    final l = laser;
    if (l != null) {
      c
        ..drawCircle(l, 11, Paint()..color = const Color(0x55FF2D2D))
        ..drawCircle(l, 5, Paint()..color = const Color(0xFFFF2D2D));
    }
    c.restore();
  }

  @override
  bool shouldRepaint(_InkPainter o) => true;
}
