import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// الشكل الزجاجي: خلفية ملوّنة ناعمة خلف كل صفحة، وبطاقات ولوحات شفافة بحافة لامعة، بدرجة شفافية يختارها المستخدم.
/// الخلفية ناعمة أصلاً، فالبطاقات لا تحتاج ضباباً لكل واحدة (سلس حتى على الأجهزة الضعيفة)،
/// والضباب الحقيقي للشريط الذي يمر المحتوى خلفه فقط.
@immutable
class GlassLook extends ThemeExtension<GlassLook> {
  const GlassLook(this.level, this.colors);

  /// 0 = شبه معتم، 1 = أعلى شفافية.
  final double level;

  /// لونا الخلفية ثم ثلاث بقع لونية (بشفافيتها).
  final List<Color> colors;

  static GlassLook? of(BuildContext context) => Theme.of(context).extension<GlassLook>();

  @override
  GlassLook copyWith({double? level, List<Color>? colors}) => GlassLook(level ?? this.level, colors ?? this.colors);

  @override
  GlassLook lerp(GlassLook? other, double t) => other == null
      ? this
      : GlassLook(ui.lerpDouble(level, other.level, t)!, [for (var i = 0; i < colors.length; i++) Color.lerp(colors[i], other.colors[i], t)!]);
}

/// ألوان الخلفية لكل شكل من الأشكال الخمسة.
List<Color> glassColors({required bool dark, bool warm = false, bool gold = false}) => gold
    ? dark
        ? const [Color(0xFF080B12), Color(0xFF171E2F), Color(0x402A3550), Color(0x33303C58), Color(0x33485068)]
        : const [Color(0xFFD3D7DF), Color(0xFFBFC3CD), Color(0x66E6E9F0), Color(0x40AEB4C2), Color(0x4DEDE3CC)]
    : dark
        ? const [Color(0xFF0A0E1D), Color(0xFF15112F), Color(0x806D28D9), Color(0x590E7490), Color(0x4DBE185D)]
        : warm
            ? const [Color(0xFFFBF5EA), Color(0xFFF6EEDD), Color(0x80EBCB90), Color(0x59E3B27C), Color(0x59C5D6B2)]
            : const [Color(0xFFEFF1FF), Color(0xFFF8F4FF), Color(0x99B4BEFF), Color(0x8096DBFB), Color(0x73F3BDFB)];

double _mix(double a, double b, double t) => a + (b - a) * t;

/// شفافية البطاقات واللوحات عند الدرجة [t].
double glassAlpha(double t, {required bool dark}) => dark ? _mix(0.97, 0.08, t) : _mix(0.97, 0.18, t);

/// لون البطاقة الزجاجية: يفتح قليلاً في الداكن كلما زادت الشفافية حتى تبقى حدودها مفهومة.
Color glassCard(Color base, double t, {required bool dark}) => Color.lerp(base, Colors.white, dark ? 0.10 * t : 0.6)!.withValues(alpha: glassAlpha(t, dark: dark));

/// يحوّل أي لون لوحة إلى زجاجي إذا كان الشكل الزجاجي مفعّلاً، وإلا يبقى كما هو.
Color glassColor(BuildContext context, Color color) {
  final g = GlassLook.of(context);
  if (g == null) return color;
  return glassCard(color, g.level, dark: Theme.of(context).brightness == Brightness.dark);
}

/// يطبّق الشكل الزجاجي على الثيم. ألوان الأساس تبقى معتمة، فالقوائم المنبثقة ورؤوس الجداول والمحررات لا تتداخل كتابتها.
ThemeData applyGlass(ThemeData base, double level, List<Color> colors) {
  final t = level.clamp(0.0, 1.0);
  final cs = base.colorScheme;
  final dark = cs.brightness == Brightness.dark;
  final edge = BorderSide(color: dark ? Colors.white.withValues(alpha: _mix(0.08, 0.26, t)) : Colors.white.withValues(alpha: _mix(0.7, 0.95, t)));
  // النوافذ والأوراق السفلية معتمة تقريباً: الكتابة التي خلفها لا تتداخل مع كتابتها
  final popup = _mix(1, 0.985, t);
  final bar = base.appBarTheme.backgroundColor;
  return base.copyWith(
    scaffoldBackgroundColor: Colors.transparent,
    canvasColor: cs.surfaceContainer,
    // الشريط الفحمي في «فحمي وذهبي نهاري» يبقى كما هو
    appBarTheme: base.appBarTheme.copyWith(backgroundColor: bar == cs.surface ? Colors.transparent : bar),
    cardTheme: base.cardTheme.copyWith(
      color: glassCard(cs.surfaceContainer, t, dark: dark),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: edge),
    ),
    inputDecorationTheme: base.inputDecorationTheme.copyWith(
      fillColor: dark ? cs.surfaceContainerHigh.withValues(alpha: _mix(0.7, 0.35, t)) : Colors.white.withValues(alpha: _mix(0.95, 0.55, t)),
    ),
    navigationBarTheme: base.navigationBarTheme.copyWith(backgroundColor: glassCard(cs.surfaceContainer, t * 0.8, dark: dark)),
    dialogTheme: base.dialogTheme.copyWith(
      backgroundColor: cs.surfaceContainer.withValues(alpha: popup),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26), side: edge),
    ),
    bottomSheetTheme: base.bottomSheetTheme.copyWith(
      backgroundColor: cs.surfaceContainer.withValues(alpha: popup),
      shape: RoundedRectangleBorder(borderRadius: const BorderRadius.vertical(top: Radius.circular(28)), side: edge),
    ),
    pageTransitionsTheme: const PageTransitionsTheme(builders: {
      TargetPlatform.android: GlassPageTransitions(),
      TargetPlatform.windows: GlassPageTransitions(),
      TargetPlatform.linux: GlassPageTransitions(),
      TargetPlatform.iOS: GlassPageTransitions(),
      TargetPlatform.macOS: GlassPageTransitions(),
    }),
    extensions: [...base.extensions.values, GlassLook(t, colors)],
  );
}

/// كل صفحة ترسم خلفيتها بنفسها تحت محتواها الشفاف، فلا تظهر الصفحة السابقة من خلالها أثناء الانتقال.
class GlassPageTransitions extends PageTransitionsBuilder {
  const GlassPageTransitions();
  static const _inner = FadeForwardsPageTransitionsBuilder();

  @override
  Duration get transitionDuration => _inner.transitionDuration;

  @override
  Duration get reverseTransitionDuration => _inner.reverseTransitionDuration;

  @override
  DelegatedTransitionBuilder? get delegatedTransition => _inner.delegatedTransition;

  @override
  Widget buildTransitions<T>(PageRoute<T> route, BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation, Widget child) =>
      _inner.buildTransitions<T>(route, context, animation, secondaryAnimation, GlassBackdrop(child: child));
}

/// خلفية الشكل الزجاجي (أو لا شيء إذا كان مطفأً).
class GlassBackdrop extends StatelessWidget {
  const GlassBackdrop({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final g = GlassLook.of(context);
    if (g == null) return child;
    return Stack(fit: StackFit.passthrough, children: [
      Positioned.fill(child: RepaintBoundary(child: CustomPaint(painter: _BackdropPainter(g.colors)))),
      child,
    ]);
  }
}

class _BackdropPainter extends CustomPainter {
  const _BackdropPainter(this.c);
  final List<Color> c;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final r = Offset.zero & size;
    canvas.drawRect(r, Paint()..shader = LinearGradient(begin: Alignment.topRight, end: Alignment.bottomLeft, colors: [c[0], c[1]]).createShader(r));
    void blob(Color color, double x, double y, double k) {
      final center = Offset(size.width * x, size.height * y);
      final radius = (size.width + size.height) / 2 * k;
      final b = Rect.fromCircle(center: center, radius: radius);
      canvas.drawRect(r, Paint()..shader = RadialGradient(colors: [color, color.withValues(alpha: 0)]).createShader(b));
    }

    blob(c[2], 0.92, 0.10, 0.62);
    blob(c[3], 0.02, 0.48, 0.58);
    blob(c[4], 0.75, 1.0, 0.55);
  }

  @override
  bool shouldRepaint(_BackdropPainter old) {
    for (var i = 0; i < c.length; i++) {
      if (c[i] != old.c[i]) return true;
    }
    return false;
  }
}

/// لوح زجاجي بضباب حقيقي خلفه: للأشرطة التي يمر المحتوى من ورائها. بدون الشكل الزجاجي يعرض [child] كما هو.
class GlassBar extends StatelessWidget {
  const GlassBar({super.key, required this.child, this.radius = 26});
  final Widget child;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final g = GlassLook.of(context);
    if (g == null) return child;
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final r = BorderRadius.circular(radius);
    return ClipRRect(
      borderRadius: r,
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 22, sigmaY: 22),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: r,
            // يبقى فيه لون كافٍ حتى تُقرأ أسماء الأوراق فوق أي محتوى
            color: cs.surfaceContainer.withValues(alpha: _mix(0.88, 0.45, g.level)),
            border: Border.all(color: Colors.white.withValues(alpha: dark ? _mix(0.10, 0.24, g.level) : 0.9)),
          ),
          child: child,
        ),
      ),
    );
  }
}
