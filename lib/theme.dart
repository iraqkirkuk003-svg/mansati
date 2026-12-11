import 'package:flutter/material.dart';

const _seed = Color(0xFF1E6F78); // أخضر مزرق هادئ

ThemeData buildTheme(Brightness brightness) {
  final scheme = ColorScheme.fromSeed(seedColor: _seed, brightness: brightness);
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    fontFamily: 'Tajawal',
    fontFamilyFallback: const ['NotoNaskh'],
    brightness: brightness,
  );
  return base.copyWith(
    scaffoldBackgroundColor:
        brightness == Brightness.dark ? const Color(0xFF111416) : const Color(0xFFF5F7F8),
    appBarTheme: AppBarTheme(
      centerTitle: true,
      backgroundColor: Colors.transparent,
      elevation: 0,
      titleTextStyle: base.textTheme.titleLarge?.copyWith(
        fontFamily: 'Tajawal',
        fontWeight: FontWeight.w700,
        color: scheme.onSurface,
      ),
    ),
    // الخيارات المختارة تبين بوضوح (لون أساسي + علامة ✓)
    chipTheme: base.chipTheme.copyWith(
      selectedColor: scheme.primary,
      checkmarkColor: scheme.onPrimary,
      showCheckmark: true,
      // الكتابة على الخيار المختار غامقة حتى تبين فوق اللون الفاتح
      labelStyle: TextStyle(
        fontFamily: 'Tajawal',
        color: WidgetStateColor.resolveWith(
            (s) => s.contains(WidgetState.selected) ? scheme.onPrimary : scheme.onSurface),
        fontWeight: FontWeight.w600,
      ),
      secondaryLabelStyle: TextStyle(color: scheme.onPrimary, fontWeight: FontWeight.w700),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: scheme.surfaceContainerHighest.withValues(alpha: brightness == Brightness.dark ? 0.35 : 0.6),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
    ),
  );
}
