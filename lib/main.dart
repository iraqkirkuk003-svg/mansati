import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_state.dart';
import 'boot.dart';
import 'core/cloud/backup_service.dart';
import 'core/license/license.dart' show DeviceInfo;
import 'core/output_style.dart';
import 'core/prefs_guard.dart';
import 'core/temp_files.dart';
import 'features/archive/archive_ctx.dart';
import 'features/archive/archive_auto_sync.dart';
import 'features/common/keyboard_gap.dart';
import 'features/common/device_identity.dart';
import 'features/common/incoming.dart';
import 'features/common/task_hub.dart';
import 'core/update/update_check.dart';
import 'features/common/update_ui.dart';
import 'screens/home_screen.dart';
import 'screens/settings_screen.dart' show appVersion;
import 'screens/activation_screen.dart';
import 'screens/lock_screen.dart';
import 'screens/onboarding_screen.dart';
import 'glass.dart';
import 'theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  watchErrors();
  // خلل في رسم جزء من الشاشة: رسالة هادئة مكانه بدل مربع رمادي، وبقية البرنامج تعمل
  if (kReleaseMode) {
    ErrorWidget.builder = (_) => const Material(
          type: MaterialType.transparency,
          child: Center(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text('تعذّر عرض هذا الجزء. ارجع وافتحه من جديد.', textAlign: TextAlign.center, textDirection: TextDirection.rtl),
            ),
          ),
        );
  }
  late SharedPreferences prefs;
  var device = DeviceInfo(name: Platform.operatingSystem, platform: Platform.operatingSystem, model: '', version: appVersion);
  runApp(BootScreen(
    steps: [
      BootStep('سجل الفتح', () => BootLog.open(appVersion)),
      BootStep('قارئ PDF', () async => pdfrxFlutterInitialize()),
      if (Platform.isWindows)
        BootStep('سلامة الإعدادات', () async {
          await guardPrefsFile(File('${(await getApplicationSupportDirectory()).path}${Platform.pathSeparator}shared_preferences.json'));
        }),
      BootStep('الإعدادات', () async => prefs = await SharedPreferences.getInstance(), limit: const Duration(seconds: 20), must: true),
      BootStep('معلومات الجهاز', () async => device = await currentDeviceInfo(), limit: const Duration(seconds: 4)),
    ],
    app: () {
      OutputStyle.arabicDigits = prefs.getBool(kArabicDigits) ?? true;
      final state = AppState(prefs);
      // التحكم بالأجهزة (إذا البناء بيه Firebase): الحالة المحفوظة فوراً، والتأكد من السيرفر بالخلفية
      state.initLicense(device);
      state.initAccounts();
      unawaited(state.recheckLicense(force: true));
      return MansatiApp(state: state);
    },
  ));
}

final navigatorKey = appNavigatorKey;

class MansatiApp extends StatefulWidget {
  const MansatiApp({super.key, required this.state});
  final AppState state;

  @override
  State<MansatiApp> createState() => _MansatiAppState();
}

class _MansatiAppState extends State<MansatiApp> with WidgetsBindingObserver {
  late final _incoming = IncomingFiles(navigatorKey);
  Timer? _licenseTimer;

  @override
  void initState() {
    super.initState();
    // يُسجَّل قبل MaterialApp: زر الرجوع وشاشة القفل ظاهرة لا يغلق الصفحات المخفية تحتها
    WidgetsBinding.instance.addObserver(this);
    _incoming.start();
    // نسخة تلقائية يومية للدرايف (إذا مفعّلة) بعد ما يستقر البرنامج.
    if (!Platform.environment.containsKey('FLUTTER_TEST')) {
      Timer(const Duration(seconds: 8), () async {
        try {
          await cleanTempFiles(also: [await getTemporaryDirectory()]);
        } catch (_) {}
        await autoBackupIfDue();
      });
      // ما يغيّره المطور (الأقسام، الإيقاف) يصل والبرنامج مفتوح، بلا إغلاقه
      if (state.license != null) _licenseTimer = Timer.periodic(const Duration(minutes: 10), (_) => unawaited(state.recheckLicense()));
      // فحص هادئ للتحديث: إذا ما گدر يوصل (مستودع خاص أو بلا نت) ما يطلع شي
      // (نسخة التطوير "تجريبي" ما بيها رقم إصدار، فما نزعجها بنافذة تحديث)
      if (RegExp(r'^\d').hasMatch(appVersion)) Timer(const Duration(seconds: 15), () async {
        try {
          final u = await checkForUpdate(appVersion);
          final ctx = navigatorKey.currentContext;
          if (u != null && ctx != null && ctx.mounted) await showUpdateAvailable(ctx, u, appVersion);
        } catch (_) {}
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _incoming.dispose();
    _licenseTimer?.cancel();
    super.dispose();
  }

  AppState get state => widget.state;

  bool get _locked => state.ownerActivated && state.lockEnabled && state.locked;

  @override
  Future<bool> didPopRoute() async {
    if (!_locked) return false;
    await SystemNavigator.pop(); // مقفل: الرجوع يخرج من البرنامج
    return true;
  }

  @override
  bool handleStartBackGesture(PredictiveBackEvent backEvent) => _locked;

  @override
  void handleCommitBackGesture() {
    if (_locked) SystemNavigator.pop();
  }

  ThemeData _themed(Brightness b) {
    final dark = b == Brightness.dark;
    final t = buildTheme(b, warm: !dark && state.warmTheme, gold: state.goldTheme);
    if (!state.glass) return t;
    return applyGlass(t, state.glassLevel, tintGlass(glassColors(dark: dark, warm: !dark && state.warmTheme, gold: state.goldTheme), state.glassColor),
        blur: state.glassBlur, shine: state.glassShine);
  }

  @override
  Widget build(BuildContext context) {
    return AppScope(
      state: state,
      child: ListenableBuilder(
        listenable: state,
        builder: (context, _) => MaterialApp(
          navigatorKey: navigatorKey,
          scaffoldMessengerKey: appMessengerKey,
          title: 'NEXA نيكسا',
          debugShowCheckedModeBanner: false,
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          theme: _themed(Brightness.light),
          darkTheme: _themed(Brightness.dark),
          // سحب شريط الشفافية يغيّر الشكل فوراً بلا تدرّج متأخر
          themeAnimationDuration: const Duration(milliseconds: 120),
          themeMode: state.themeMode,
          // أندرويد 15+ يرسم البرنامج تحت شريط التنقل السفلي: نحجز مكانه حتى آخر سطر بكل قائمة يبين
          builder: (context, child) => KeyboardGap(
            child: ColoredBox(
            color: Theme.of(context).colorScheme.surface,
            child: GlassBackdrop(
              child: SafeArea(
              top: false,
              left: false,
              right: false,
              // العمليات الي بالخلفية تبين بشريط صغير بأسفل البرنامج، بكل الأقسام
              child: Stack(children: [
                // القفل فوق كل الصفحات المفتوحة (لا الرئيسية وحدها): المحتوى لا يُرسم ولا يُلمس، ويبقى كما تركته
                Positioned.fill(child: ExcludeFocus(excluding: _locked, child: Offstage(offstage: _locked, child: child!))),
                const Positioned(left: 0, right: 0, bottom: 0, child: BackgroundTasksBar()),
                if (_locked) const Positioned.fill(child: FocusScope(autofocus: true, child: LockScreen())),
              ]),
            ),
            ),
          ),
          ),
          home: const _LockGate(),
        ),
      ),
    );
  }
}

/// يعرض شاشة القفل إذا القفل مفعّل، ويقفل من جديد إذا طلعت من التطبيق أكثر من 30 ثانية.
class _LockGate extends StatefulWidget {
  const _LockGate();

  @override
  State<_LockGate> createState() => _LockGateState();
}

class _LockGateState extends State<_LockGate> with WidgetsBindingObserver {
  DateTime? _pausedAt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    final state = AppScope.read(context);
    if (s == AppLifecycleState.paused || s == AppLifecycleState.hidden) {
      _pausedAt ??= DateTime.now();
      // البرنامج طلع للخلفية (ممكن يتسكر بعدها): نسخة الأرشيف داخل نيكسا تتحدث هسه
      unawaited(ArchiveCtx.current?.mirror.now());
      // والمزامنة بين الأجهزة ترفع آخر الشغل (إذا مشغّلة)
      unawaited(ArchiveAutoSync.instance.onPause());
    } else if (s == AppLifecycleState.resumed) {
      final p = _pausedAt;
      _pausedAt = null;
      if (p != null && DateTime.now().difference(p).inSeconds >= 30) state.lock();
      unawaited(state.recheckLicense());
      unawaited(ArchiveAutoSync.instance.onResume());
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    // قبل كلشي: نيكسا ما يشتغل على أي جهاز إلا بكلمة مرور صاحبه
    if (!state.ownerActivated) return const ActivationScreen();
    // شاشة القفل نفسها ترسم فوق كل الصفحات من MansatiApp
    if (!state.onboarded) return const OnboardingScreen();
    return const HomeScreen();
  }
}
