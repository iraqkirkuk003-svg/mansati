import 'package:flutter/material.dart';

/// ألوان نيكسا: نيلي-بنفسجي مثل شعار الـ N، مع أسطح نظيفة.
const brand = Color(0xFF5B5BF0); // نيلي حيوي
const brandViolet = Color(0xFF8B5CF6); // بنفسجي
const brandCyan = Color(0xFF22B5E8); // لمسة سماوية

/// تدرّج الواجهة (اللوحة العلوية وغيرها).
List<Color> brandGradient(bool dark) =>
    dark ? const [Color(0xFF3730A3), Color(0xFF6D28D9)] : const [Color(0xFF4F46E5), Color(0xFF8B5CF6)];

const _darkBg = Color(0xFF0B0F1E); // كحلي عميق
const _darkCard = Color(0xFF141A2E);
const _lightBg = Color(0xFFF5F6FB);

ThemeData buildTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final scheme = ColorScheme.fromSeed(seedColor: brand, brightness: brightness).copyWith(
    // اللون الأساسي حيوي بالوضعين (مو باهت بالغامق)، والكتابة فوقه بيضة واضحة
    primary: dark ? const Color(0xFF5850EC) : const Color(0xFF4F46E5),
    onPrimary: Colors.white,
    primaryContainer: dark ? const Color(0xFF2B2A6B) : const Color(0xFFE6E5FF),
    onPrimaryContainer: dark ? const Color(0xFFE3E2FF) : const Color(0xFF1E1B6B),
    secondary: dark ? const Color(0xFFB794F6) : const Color(0xFF7C3AED),
    tertiary: dark ? const Color(0xFF67D3F5) : const Color(0xFF0E8FC4),
    surface: dark ? _darkBg : _lightBg,
    surfaceContainerLowest: dark ? const Color(0xFF080B16) : Colors.white,
    surfaceContainerLow: dark ? const Color(0xFF10152A) : const Color(0xFFFAFAFE),
    surfaceContainer: dark ? _darkCard : Colors.white,
    surfaceContainerHigh: dark ? const Color(0xFF1B2238) : const Color(0xFFEEEFF8),
    surfaceContainerHighest: dark ? const Color(0xFF242C46) : const Color(0xFFE5E7F3),
    outlineVariant: dark ? const Color(0xFF2E3654) : const Color(0xFFD9DCEC),
  );
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    fontFamily: 'Tajawal',
    fontFamilyFallback: const ['NotoNaskh'],
    brightness: brightness,
  );
  final t = base.textTheme;
  final radius = BorderRadius.circular(16);
  final border = BorderSide(color: scheme.outlineVariant.withValues(alpha: dark ? 0.35 : 0.6));
  final selectedLabel = WidgetStateColor.resolveWith(
      (s) => s.contains(WidgetState.selected) ? scheme.onPrimary : scheme.onSurface);

  return base.copyWith(
    scaffoldBackgroundColor: scheme.surface,
    textTheme: t.copyWith(
      headlineSmall: t.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
      titleLarge: t.titleLarge?.copyWith(fontWeight: FontWeight.w800),
      titleMedium: t.titleMedium?.copyWith(fontWeight: FontWeight.w700),
      bodyMedium: t.bodyMedium?.copyWith(height: 1.5),
    ),
    appBarTheme: AppBarTheme(
      centerTitle: true,
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      elevation: 0,
      titleTextStyle: t.titleLarge?.copyWith(
        fontFamily: 'Tajawal',
        fontWeight: FontWeight.w800,
        fontSize: 20,
        color: scheme.onSurface,
      ),
    ),
    // الخيارات المختارة تبين بوضوح (لون أساسي + علامة ✓ + كتابة غامقة فوق الفاتح والعكس)
    chipTheme: base.chipTheme.copyWith(
      selectedColor: scheme.primary,
      checkmarkColor: scheme.onPrimary,
      showCheckmark: true,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      side: border,
      labelStyle: TextStyle(fontFamily: 'Tajawal', color: selectedLabel, fontWeight: FontWeight.w600),
      secondaryLabelStyle: TextStyle(color: scheme.onPrimary, fontWeight: FontWeight.w700),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      margin: const EdgeInsets.symmetric(vertical: 5),
      color: scheme.surfaceContainer,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: border),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 46),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: radius),
        textStyle: const TextStyle(fontFamily: 'Tajawal', fontWeight: FontWeight.w700, fontSize: 15),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 46),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: radius),
        side: BorderSide(color: scheme.outlineVariant),
        textStyle: const TextStyle(fontFamily: 'Tajawal', fontWeight: FontWeight.w700),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        textStyle: const TextStyle(fontFamily: 'Tajawal', fontWeight: FontWeight.w700),
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        selectedBackgroundColor: scheme.primary,
        selectedForegroundColor: scheme.onPrimary,
        side: BorderSide(color: scheme.outlineVariant),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: const TextStyle(fontFamily: 'Tajawal', fontWeight: FontWeight.w600),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerHigh.withValues(alpha: dark ? 0.7 : 1),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      border: OutlineInputBorder(borderRadius: radius, borderSide: BorderSide.none),
      enabledBorder: OutlineInputBorder(borderRadius: radius, borderSide: BorderSide.none),
      focusedBorder: OutlineInputBorder(borderRadius: radius, borderSide: BorderSide(color: scheme.primary, width: 1.6)),
      errorBorder: OutlineInputBorder(borderRadius: radius, borderSide: BorderSide(color: scheme.error)),
    ),
    listTileTheme: ListTileThemeData(
      iconColor: scheme.primary,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      titleTextStyle: t.titleSmall?.copyWith(fontFamily: 'Tajawal', fontWeight: FontWeight.w700, color: scheme.onSurface),
      subtitleTextStyle: t.bodySmall?.copyWith(fontFamily: 'Tajawal', color: scheme.onSurfaceVariant, height: 1.45),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surfaceContainer,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
      titleTextStyle: t.titleLarge?.copyWith(fontFamily: 'Tajawal', fontWeight: FontWeight.w800, color: scheme.onSurface, fontSize: 19),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surfaceContainer,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      backgroundColor: scheme.inverseSurface,
      actionTextColor: scheme.inversePrimary,
      contentTextStyle: TextStyle(fontFamily: 'Tajawal', height: 1.5, fontSize: 14.5, color: scheme.onInverseSurface),
    ),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant.withValues(alpha: 0.4), space: 20),
    expansionTileTheme: ExpansionTileThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      collapsedShape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: scheme.primary,
      linearTrackColor: scheme.primary.withValues(alpha: 0.15),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(color: scheme.inverseSurface, borderRadius: BorderRadius.circular(10)),
      textStyle: TextStyle(fontFamily: 'Tajawal', color: scheme.onInverseSurface),
    ),
    pageTransitionsTheme: const PageTransitionsTheme(builders: {
      TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
      TargetPlatform.windows: FadeForwardsPageTransitionsBuilder(),
      TargetPlatform.linux: FadeForwardsPageTransitionsBuilder(),
    }),
  );
}
