import 'package:flutter/material.dart';

import 'surfaces.dart' show GoldLook, goldButtonRadius, goldButtonShade;

/// ألوان نيكسا: نيلي-بنفسجي مثل شعار الـ N، مع أسطح نظيفة.
const brand = Color(0xFF5B5BF0); // نيلي حيوي
const brandViolet = Color(0xFF8B5CF6); // بنفسجي
const brandCyan = Color(0xFF22B5E8); // لمسة سماوية

/// تدرّج الواجهة (اللوحة العلوية وغيرها).
List<Color> brandGradient(bool dark, {bool warm = false, bool gold = false}) => gold
    ? const [Color(0xFF1F2024), Color(0xFF4A3B17)]
    : dark
    ? const [Color(0xFF3730A3), Color(0xFF6D28D9)]
    : warm
        ? const [Color(0xFF7A5518), Color(0xFFB0843A)]
        : const [Color(0xFF4F46E5), Color(0xFF8B5CF6)];

/// شكل «بيج وبني» (ورقي هادئ) للوضع الفاتح — اختيار عباس 24 ديسمبر 2026. الألوان متفحوصة تباين
/// (الكتابة على الخلفية ٤.٥:١ وأكثر) حتى الأزرار والتنبيهات تنقرا زين. الليلي يبقى نفسه.
const warmPrimary = Color(0xFF7A5518);
const _warmVivid = Color(0xFF85601F);
const _warmBg = Color(0xFFFAF4E8);

/// خط الواجهة بكل التطبيق.
const uiFont = 'IBMPlexArabic';

/// شكل «فحمي وذهبي» (اختيار عباس، وتصميمه النهائي 31 ديسمبر 2026): ليلي كحلي فحمي ونهاري فضي،
/// بشريط علوي أسود وأزرار سوداء متدرجة بحافة وأيقونات ذهبية. التباين متفحوص (٤.٥:١ وأكثر).
/// الصفوف المتدرجة نفسها بـ surfaces.dart.
const goldAccent = Color(0xFFE8B547);
const _goldDeep = Color(0xFF664300);
const _charcoal = Color(0xFF17191D);

ColorScheme _goldScheme(bool dark) => dark
    ? ColorScheme.fromSeed(seedColor: goldAccent, brightness: Brightness.dark).copyWith(
        primary: goldAccent,
        onPrimary: const Color(0xFF241A02),
        primaryContainer: const Color(0xFF3A2F12),
        onPrimaryContainer: const Color(0xFFFFE3A1),
        secondary: const Color(0xFFD6B36A),
        tertiary: const Color(0xFF9DB8D6),
        secondaryContainer: const Color(0xFF4A3D24),
        onSecondaryContainer: const Color(0xFFF6CF7C),
        surface: const Color(0xFF0D121C),
        onSurface: const Color(0xFFF4F5F8),
        onSurfaceVariant: const Color(0xFFC0C5D0),
        surfaceContainerLowest: const Color(0xFF070A10),
        surfaceContainerLow: const Color(0xFF141A27),
        surfaceContainer: const Color(0xFF1D2434),
        surfaceContainerHigh: const Color(0xFF283145),
        surfaceContainerHighest: const Color(0xFF333D54),
        outline: const Color(0xFF8A7447),
        outlineVariant: const Color(0xFF424D63),
        inverseSurface: const Color(0xFFEDEDEF),
        onInverseSurface: const Color(0xFF1C1D21),
        inversePrimary: _goldDeep,
      )
    : ColorScheme.fromSeed(seedColor: goldAccent, brightness: Brightness.light).copyWith(
        primary: _goldDeep,
        onPrimary: Colors.white,
        primaryContainer: const Color(0xFFF3E2B6),
        onPrimaryContainer: const Color(0xFF3A2804),
        secondary: const Color(0xFF54441F),
        secondaryContainer: const Color(0xFFDDBB82),
        onSecondaryContainer: const Color(0xFF17130A),
        tertiary: const Color(0xFF214863),
        error: const Color(0xFF9B1610),
        surface: const Color(0xFFCDD1DA),
        onSurface: const Color(0xFF0F1013),
        onSurfaceVariant: const Color(0xFF33363D),
        surfaceContainerLowest: const Color(0xFFF4F5F8),
        surfaceContainerLow: const Color(0xFFE6E8EE),
        surfaceContainer: const Color(0xFFDEE1E9),
        surfaceContainerHigh: const Color(0xFFD2D6DF),
        surfaceContainerHighest: const Color(0xFFC3C7D1),
        outline: const Color(0xFF6E6345),
        outlineVariant: const Color(0xFFA6ABB7),
        inverseSurface: _charcoal,
        onInverseSurface: const Color(0xFFF2F2F3),
        inversePrimary: goldAccent,
      );

const _darkBg = Color(0xFF0B0F1E); // كحلي عميق
const _darkCard = Color(0xFF141A2E);
const _lightBg = Color(0xFFF5F6FB);

ThemeData buildTheme(Brightness brightness, {bool warm = false, bool gold = false}) {
  final dark = brightness == Brightness.dark;
  final w = warm && !dark && !gold;
  final indigo = ColorScheme.fromSeed(seedColor: brand, brightness: brightness).copyWith(
    // اللون الأساسي للكتابة والأيقونات: فاتح وواضح على الخلفية الغامقة
    primary: dark ? const Color(0xFFA5A3FF) : const Color(0xFF4F46E5),
    onPrimary: dark ? const Color(0xFF14123F) : Colors.white,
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
  final scheme = gold
      ? _goldScheme(dark)
      : !w
      ? indigo
      : ColorScheme.fromSeed(seedColor: warmPrimary, brightness: Brightness.light).copyWith(
          primary: warmPrimary,
          onPrimary: Colors.white,
          primaryContainer: const Color(0xFFF1E2C2),
          onPrimaryContainer: const Color(0xFF3D2A08),
          secondary: const Color(0xFF8C5A1E),
          tertiary: const Color(0xFF2F6B5A),
          onSurface: const Color(0xFF34250F),
          onSurfaceVariant: const Color(0xFF5E4A2C),
          surface: _warmBg,
          surfaceContainerLowest: const Color(0xFFFFFCF6),
          surfaceContainerLow: const Color(0xFFFCF7EE),
          surfaceContainer: const Color(0xFFFDF9F1),
          surfaceContainerHigh: const Color(0xFFF2E6CF),
          surfaceContainerHighest: const Color(0xFFEADBBE),
          outline: const Color(0xFF8E7754),
          outlineVariant: const Color(0xFFD8C39C),
          error: const Color(0xFFB3261E),
          errorContainer: const Color(0xFFF9DAD5),
        );
  // لون التحديد والأزرار المعبّأة والكتابة فوقه بيضة (نيلي، أو بني بالشكل الدافي)
  final vivid = gold ? (dark ? goldAccent : _charcoal) : (w ? _warmVivid : const Color(0xFF5850EC));
  // الكتابة فوق لون التحديد: بالذهبي الليلي غامقة، وبالنهاري ذهبية فوق الفحمي، وبالباقي بيضاء
  final onVivid = gold ? (dark ? const Color(0xFF241A02) : goldAccent) : Colors.white;
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    fontFamily: uiFont,
    fontFamilyFallback: const ['NotoNaskh'],
    brightness: brightness,
  );
  final t = base.textTheme;
  final radius = BorderRadius.circular(16);
  final border = BorderSide(color: scheme.outlineVariant.withValues(alpha: dark ? 0.35 : 0.6));
  final selectedLabel = WidgetStateColor.resolveWith(
      (s) => s.contains(WidgetState.selected) ? onVivid : scheme.onSurface);
  // الفحمي (ليلي ونهاري): شريط علوي أسود بكتابة بيضاء وأيقونات ذهبية (مثل التصميم المختار)
  final goldBar = gold;
  const barColor = Color(0xFF0C0F15);

  return base.copyWith(
    extensions: [if (gold) GoldLook(dark)],
    scaffoldBackgroundColor: scheme.surface,
    textTheme: t.copyWith(
      headlineSmall: t.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
      titleLarge: t.titleLarge?.copyWith(fontWeight: FontWeight.w800),
      titleMedium: t.titleMedium?.copyWith(fontWeight: FontWeight.w700),
      bodyMedium: t.bodyMedium?.copyWith(height: 1.5),
    ),
    appBarTheme: AppBarTheme(
      centerTitle: true,
      backgroundColor: goldBar ? (dark ? barColor : _charcoal) : scheme.surface,
      foregroundColor: goldBar ? Colors.white : null,
      iconTheme: goldBar ? const IconThemeData(color: goldAccent) : null,
      actionsIconTheme: goldBar ? const IconThemeData(color: goldAccent) : null,
      shape: gold ? const Border(bottom: BorderSide(color: goldAccent, width: 1.8)) : null,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      elevation: 0,
      titleTextStyle: t.titleLarge?.copyWith(
        fontFamily: uiFont,
        fontWeight: FontWeight.w800,
        fontSize: 20,
        color: goldBar ? Colors.white : scheme.onSurface,
      ),
    ),
    // الخيارات المختارة تبين بوضوح (لون أساسي + علامة ✓ + كتابة غامقة فوق الفاتح والعكس)
    // التبويبات في كل البرنامج داخل الشريط العلوي: فوق الأسود تكون بيضاء والمختار ذهبياً (لون الصفحة لا يُقرأ هناك)
    tabBarTheme: goldBar
        ? const TabBarThemeData(
            labelColor: goldAccent,
            unselectedLabelColor: Color(0xFFDDE1EA),
            indicatorColor: goldAccent,
            dividerColor: Colors.transparent,
          )
        : null,
    chipTheme: base.chipTheme.copyWith(
      selectedColor: vivid,
      checkmarkColor: onVivid,
      showCheckmark: true,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      side: border,
      labelStyle: TextStyle(fontFamily: uiFont, color: selectedLabel, fontWeight: FontWeight.w600),
      secondaryLabelStyle: TextStyle(color: onVivid, fontWeight: FontWeight.w700),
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
        backgroundColor: gold ? _charcoal : vivid,
        foregroundColor: gold ? Colors.white : onVivid,
        minimumSize: const Size(48, 46),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: gold ? BorderRadius.circular(goldButtonRadius) : radius),
        textStyle: const TextStyle(fontFamily: uiFont, fontWeight: FontWeight.w700, fontSize: 15),
      ).copyWith(
        // الفحمي: حافة ذهبية وتدرّج أسود، والمعطّل يبقى باهتاً بلا ذهبي حتى يُعرف
        side: gold ? WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.disabled) ? null : const BorderSide(color: goldAccent, width: 1.5)) : null,
        iconColor: gold ? WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.disabled) ? null : goldAccent) : null,
        backgroundBuilder: gold
            ? (context, states, child) => states.contains(WidgetState.disabled)
                ? child ?? const SizedBox.shrink()
                // ظل شفاف فوق لون الزر: زر الحذف يبقى أحمر، والعادي يصير فحمياً متدرجاً
                : DecoratedBox(
                    decoration: BoxDecoration(gradient: goldButtonShade, borderRadius: BorderRadius.circular(goldButtonRadius)),
                    child: child,
                  )
            : null,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 46),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: radius),
        side: BorderSide(color: scheme.outlineVariant),
        textStyle: const TextStyle(fontFamily: uiFont, fontWeight: FontWeight.w700),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        textStyle: const TextStyle(fontFamily: uiFont, fontWeight: FontWeight.w700),
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        selectedBackgroundColor: vivid,
        selectedForegroundColor: onVivid,
        side: BorderSide(color: scheme.outlineVariant),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: const TextStyle(fontFamily: uiFont, fontWeight: FontWeight.w600),
      ),
    ),
    // كل خانة بحدود خفيفة واضحة (ما تنلزگ خانتين ببعض)، والشرح والتلميح ينزل لأسطر بدل ما ينكص
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerHigh.withValues(alpha: dark ? 0.7 : 1),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      helperMaxLines: 4,
      hintMaxLines: 3,
      errorMaxLines: 3,
      alignLabelWithHint: true,
      helperStyle: TextStyle(fontFamily: uiFont, color: scheme.onSurfaceVariant, height: 1.5, fontSize: 12.5),
      border: OutlineInputBorder(borderRadius: radius, borderSide: BorderSide(color: scheme.outlineVariant)),
      enabledBorder: OutlineInputBorder(borderRadius: radius, borderSide: BorderSide(color: scheme.outlineVariant.withValues(alpha: dark ? 0.55 : 0.9))),
      focusedBorder: OutlineInputBorder(borderRadius: radius, borderSide: BorderSide(color: scheme.primary, width: 1.6)),
      errorBorder: OutlineInputBorder(borderRadius: radius, borderSide: BorderSide(color: scheme.error)),
    ),
    listTileTheme: ListTileThemeData(
      iconColor: scheme.primary,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      titleTextStyle: t.titleSmall?.copyWith(fontFamily: uiFont, fontWeight: FontWeight.w700, color: scheme.onSurface),
      subtitleTextStyle: t.bodySmall?.copyWith(fontFamily: uiFont, color: scheme.onSurfaceVariant, height: 1.45),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surfaceContainer,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
      titleTextStyle: t.titleLarge?.copyWith(fontFamily: uiFont, fontWeight: FontWeight.w800, color: scheme.onSurface, fontSize: 19),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surfaceContainer,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
    ),
    // بالليل: رسالة داكنة بحافة واضحة (البيضاء الساطعة تخطف العين فوق شاشة سوداء)
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: dark ? BorderSide(color: gold ? goldAccent : scheme.primary.withValues(alpha: 0.6), width: 1.2) : BorderSide.none,
      ),
      backgroundColor: dark ? scheme.surfaceContainerHighest : scheme.inverseSurface,
      actionTextColor: dark ? (gold ? goldAccent : scheme.primary) : scheme.inversePrimary,
      contentTextStyle: TextStyle(fontFamily: uiFont, height: 1.5, fontSize: 14.5, color: dark ? scheme.onSurface : scheme.onInverseSurface),
    ),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant.withValues(alpha: 0.4), space: 20),
    expansionTileTheme: ExpansionTileThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      collapsedShape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    ),
    switchTheme: SwitchThemeData(
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? vivid : null),
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? onVivid : null),
    ),
    radioTheme: RadioThemeData(
      fillColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? scheme.primary : null),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(backgroundColor: vivid, foregroundColor: onVivid),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: scheme.primary,
      linearTrackColor: scheme.primary.withValues(alpha: 0.15),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(color: scheme.inverseSurface, borderRadius: BorderRadius.circular(10)),
      textStyle: TextStyle(fontFamily: uiFont, color: scheme.onInverseSurface),
    ),
    pageTransitionsTheme: const PageTransitionsTheme(builders: {
      TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
      TargetPlatform.windows: FadeForwardsPageTransitionsBuilder(),
      TargetPlatform.linux: FadeForwardsPageTransitionsBuilder(),
    }),
  );
}
