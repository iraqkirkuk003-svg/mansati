import 'package:flutter/material.dart';

import 'glass.dart';

/// أسطح شكل «فحمي وذهبي» كما في التصميم الذي اختاره عباس (31 ديسمبر 2026): صفوف بيضوية متدرجة
/// (كحلي فحمي بالليلي، فضي بالنهاري)، ولوحات وأزرار سوداء بحافة ذهبية. القيم مأخوذة من الصورتين نفسيهما.
@immutable
class GoldLook extends ThemeExtension<GoldLook> {
  const GoldLook(this.dark);
  final bool dark;
  @override
  GoldLook copyWith({bool? dark}) => GoldLook(dark ?? this.dark);
  @override
  GoldLook lerp(GoldLook? other, double t) => t < 0.5 || other == null ? this : other;
}

const goldLine = Color(0xFFE8B547);

/// لمعة الزر من فوق وظله من جوه (فوق لون الزر نفسه).
const goldButtonShade = LinearGradient(
  begin: Alignment.topCenter,
  end: Alignment.bottomCenter,
  colors: [Color(0x2BFFFFFF), Color(0x00FFFFFF), Color(0x00000000), Color(0x73000000)],
  stops: [0, 0.5, 0.5, 1],
);
const goldButtonRadius = 23.0;

/// ألوان أسطح شاشة واحدة، من الشكل الفحمي أو من ألوان الشكل الحالي.
class Surfaces {
  const Surfaces._({
    required this.gold,
    required this.row,
    required this.rowEdge,
    required this.onRow,
    required this.onRowSoft,
    required this.rowIcon,
    required this.panel,
    required this.panelEdge,
    required this.onPanel,
    required this.onPanelSoft,
    required this.panelIcon,
    required this.badge,
    required this.onBadge,
    required this.shadow,
    this.bar,
    this.page,
    this.onPage,
  });

  final bool gold;

  /// الصف (سنة، بحث، عدّاد، إضبارة) ثم اللوحة (رأس القسم، دائرة الزر) ثم شارة الرقم.
  final List<Color> row, panel, badge;
  final Color rowEdge, onRow, onRowSoft, rowIcon, panelEdge, onPanel, onPanelSoft, panelIcon, onBadge, shadow;

  /// الشريط العلوي وخلفية الصفحة (null = كما في الشكل الحالي).
  final List<Color>? bar, page;
  final Color? onPage;

  static const _dark = Surfaces._(
    gold: true,
    row: [Color(0xFF2F384C), Color(0xFF1D2434), Color(0xFF121825)],
    rowEdge: Color(0xFF4A556C),
    onRow: Color(0xFFF7F8FA),
    onRowSoft: Color(0xFFC3C8D3),
    rowIcon: goldLine,
    panel: [Color(0xFF2F3747), Color(0xFF151921), Color(0xFF06070A)],
    panelEdge: Color(0xFF434C5E),
    onPanel: Color(0xFFF7F8FA),
    onPanelSoft: Color(0xFFC9CDD6),
    panelIcon: goldLine,
    badge: [Color(0xFF544935), Color(0xFF483B22)],
    onBadge: Color(0xFFF6CF7C),
    shadow: Color(0x99000000),
    bar: [Color(0xFF181E28), Color(0xFF05070B)],
    page: [Color(0xFF070A10), Color(0xFF0B0F18), Color(0xFF171E2F)],
    onPage: Color(0xFFF2F3F6),
  );

  static const _light = Surfaces._(
    gold: true,
    row: [Color(0xFFE1E4EC), Color(0xFFC9CDD7), Color(0xFFB1B5C0)],
    rowEdge: Color(0xFFF0F2F7),
    onRow: Color(0xFF0E0F12),
    onRowSoft: Color(0xFF2C2F36),
    rowIcon: Color(0xFF15161A),
    panel: [Color(0xFF3D424C), Color(0xFF23272E), Color(0xFF111317)],
    panelEdge: Color(0xFF7B8290),
    onPanel: Color(0xFFF7F8FA),
    onPanelSoft: Color(0xFFD0D3DA),
    panelIcon: goldLine,
    badge: [Color(0xFFE8CB98), Color(0xFFD2AD70)],
    onBadge: Color(0xFF17130A),
    shadow: Color(0x59000000),
    bar: [Color(0xFF282C33), Color(0xFF111418)],
    page: [Color(0xFF363A42), Color(0xFF2A2E35), Color(0xFF565B66)],
    onPage: Color(0xFFF2F3F6),
  );

  static Surfaces of(BuildContext context) {
    final theme = Theme.of(context);
    final g = theme.extension<GoldLook>();
    if (g != null) return g.dark ? _dark : _light;
    final cs = theme.colorScheme;
    final card = theme.cardTheme.color ?? cs.surfaceContainer;
    return Surfaces._(
      gold: false,
      row: [card, card],
      rowEdge: cs.outlineVariant.withValues(alpha: 0.6),
      onRow: cs.onSurface,
      onRowSoft: cs.onSurfaceVariant,
      rowIcon: cs.primary,
      panel: [glassColor(context, cs.surfaceContainerHigh), glassColor(context, cs.surfaceContainerHigh)],
      panelEdge: cs.outlineVariant,
      onPanel: cs.onSurface,
      onPanelSoft: cs.onSurfaceVariant,
      panelIcon: cs.primary,
      badge: [cs.secondaryContainer, cs.secondaryContainer],
      onBadge: cs.onSecondaryContainer,
      shadow: Colors.transparent,
    );
  }

  static LinearGradient vertical(List<Color> c) => LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: c);

  BoxDecoration rowBox(double radius) => _box(row, rowEdge, radius);
  BoxDecoration panelBox(double radius, {bool goldEdge = false}) => _box(panel, goldEdge && gold ? goldLine : panelEdge, radius, width: goldEdge ? 1.6 : 1.1);
  BoxDecoration _box(List<Color> c, Color edge, double radius, {double width = 1.1}) => BoxDecoration(
        gradient: vertical(c),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: edge, width: width),
        boxShadow: shadow.a == 0 ? null : [BoxShadow(color: shadow, blurRadius: 5, offset: const Offset(0, 2))],
      );
}

/// صف بيضوي متدرج يُضغط كله.
class SurfaceRow extends StatelessWidget {
  const SurfaceRow({super.key, required this.child, this.onTap, this.panel = false, this.radius = 26, this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 10)});
  final Widget child;
  final VoidCallback? onTap;
  final bool panel;
  final double radius;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final s = Surfaces.of(context);
    final r = BorderRadius.circular(radius);
    return DecoratedBox(
      decoration: panel ? s.panelBox(radius) : s.rowBox(radius),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: r,
          child: IconTheme.merge(
            data: IconThemeData(color: panel ? s.panelIcon : s.rowIcon),
            child: DefaultTextStyle.merge(style: TextStyle(color: panel ? s.onPanel : s.onRow), child: Padding(padding: padding, child: child)),
          ),
        ),
      ),
    );
  }
}

/// زر دائري أسود بحافة وأيقونة ذهبية (تعديل).
class SurfaceCircleButton extends StatelessWidget {
  const SurfaceCircleButton({super.key, required this.icon, required this.tooltip, required this.onPressed, this.size = 44});
  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final double size;

  @override
  Widget build(BuildContext context) {
    final s = Surfaces.of(context);
    if (!s.gold) return IconButton(tooltip: tooltip, icon: Icon(icon, size: 22), onPressed: onPressed);
    // مساحة اللمس 48 دائماً حتى لو بدت الدائرة أصغر
    return SizedBox.square(
      dimension: 48,
      child: Center(
        child: DecoratedBox(
          decoration: s.panelBox(size / 2, goldEdge: true),
          child: SizedBox.square(
            dimension: size,
            child: IconButton(
              tooltip: tooltip,
              padding: EdgeInsets.zero,
              icon: Icon(icon, size: size * 0.5, color: goldLine),
              onPressed: onPressed,
            ),
          ),
        ),
      ),
    );
  }
}
