import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/account/accounts.dart';
import 'core/cloud/backup_service.dart' show backupOwnerUid, backupOwnerLabel;
import 'core/cloud/google_account.dart';
import 'core/license/backend.dart';
import 'core/license/license.dart';
import 'core/owner_lock.dart';
import 'core/pin_lock.dart';
import 'core/secure_text.dart';
import 'features/archive/archive_ctx.dart' show ArchiveCtx;

/// حالة التطبيق العامة: الوضع (داكن/فاتح) وإعدادات القفل.
class AppState extends ChangeNotifier {
  AppState(this._prefs) {
    _themeMode = ThemeMode.values[_prefs.getInt(_kTheme) ?? ThemeMode.system.index];
    _warm = _prefs.getBool(_kWarm) ?? false;
    // من لم يختر شكلاً بعد: الفحمي والذهبي
    _gold = _prefs.getBool(_kGold) ?? (!_prefs.containsKey(_kTheme) && !_prefs.containsKey(_kWarm));
    _glass = _prefs.getBool(_kGlass) ?? true;
    _glassLevel = (_prefs.getDouble(_kGlassLevel) ?? 0.55).clamp(0.0, 1.0);
    for (final k in glassParts.keys) {
      _glassPart[k] = (_prefs.getDouble('theme_glass_$k') ?? glassParts[k]!).clamp(0.0, 1.0);
    }
    _pinHash = _prefs.getString(_kPin);
    _biometricEnabled = _prefs.getBool(_kBio) ?? false;
    _onboarded = _prefs.getBool(_kOnboarded) ?? false;
  }

  static const _kTheme = 'theme_mode';
  static const _kWarm = 'theme_warm';
  static const _kGold = 'theme_gold';
  static const _kGlass = 'theme_glass';
  static const _kGlassLevel = 'theme_glass_level';

  /// أجزاء الشكل الزجاجي غير الشفافية وقيمها الأولى: الضبابية، واللمعان، وقوة ألوان الخلفية.
  static const glassParts = {'blur': 0.55, 'shine': 0.6, 'color': 0.5};
  final _glassPart = <String, double>{};
  static const _kPin = 'pin_hash';
  static const _kPinFails = 'pin_fails';
  static const _kPinUntil = 'pin_until';
  static const _kBio = 'biometric_enabled';
  static const _kOnboarded = 'onboarded';
  static const _kOwner = 'owner_activated';

  final SharedPreferences _prefs;

  late ThemeMode _themeMode;
  late bool _warm;
  late bool _gold;
  late bool _glass;
  late double _glassLevel;
  String? _pinHash;
  late bool _biometricEnabled;
  late bool _onboarded;

  /// التفعيل والتحكم بالأجهزة (Firebase). null = البناء بدون Firebase (يرجع لكلمة البناء أو بدون قفل).
  License? license;
  DateTime? _lastLicenseCheck;

  /// حسابات نيكسا (كل شخص بحسابه وأرشيفه ودرايفه). null = بناء بدون Firebase (بدون حسابات).
  Accounts? accounts;

  void initAccounts({AccountBackend? backend}) {
    if (backend == null && (firebaseApiKey.isEmpty || firebaseProjectId.isEmpty)) return;
    accounts = Accounts(backend ?? FirebaseBackend(firebaseApiKey, firebaseProjectId), _PrefsStore(_prefs));
    applyAccount();
  }

  /// تغيّر الحساب أو اسمه: الواجهة كلها تتحدث (الشريط الجانبي، الإعدادات).
  void accountChanged() => notifyListeners();

  /// الحساب الشغّال ← مكان أرشيفه ودرايفه.
  void applyAccount() {
    final a = accounts?.active;
    ArchiveCtx.accountsOn = accounts != null;
    ArchiveCtx.accountUid = a?.uid;
    ArchiveCtx.accountEmail = a?.email ?? '';
    GoogleAccount.instance.setScope(a?.uid);
    backupOwnerUid = a?.uid;
    backupOwnerLabel = a?.label ?? '';
    notifyListeners();
  }

  /// يشغّل التحكم بالأجهزة إذا البناء بيه مفاتيح Firebase.
  void initLicense(DeviceInfo device, {LicenseBackend? backend}) {
    if (backend == null && (firebaseApiKey.isEmpty || firebaseProjectId.isEmpty)) return;
    license = License(backend ?? FirebaseBackend(firebaseApiKey, firebaseProjectId), _PrefsStore(_prefs), device);
  }

  /// هل يظهر هذا القسم على هذا الجهاز؟ (يحدده المطور من لوحته. بلا تحكم بالأجهزة: كلها تظهر)
  bool shows(String sectionId) => license?.sections.shows(sectionId) ?? true;

  /// حالة الجهاز (للشاشات).
  LicenseStatus get licenseStatus => license?.cached ?? (ownerActivated ? LicenseStatus.active : LicenseStatus.needsPassword);

  /// يتأكد من السيرفر (عند الفتح، وكل 10 دقائق وهو مفتوح، وعند الرجوع إليه). بدون نت ما يوقف الشغل.
  Future<void> recheckLicense({bool force = false}) async {
    final l = license;
    if (l == null) return;
    final last = _lastLicenseCheck;
    if (!force && last != null && DateTime.now().difference(last).inMinutes < 5) return;
    _lastLicenseCheck = DateTime.now();
    try {
      await l.check();
    } catch (_) {}
    notifyListeners();
  }

  /// بعد التفعيل أو تغيير بالوحة.
  void licenseChanged() => notifyListeners();

  /// نيكسا متفعّل على هالجهاز بكلمة مرور صاحبه (مرة وحدة بكل جهاز).
  /// ويا Firebase: حسب حالة الجهاز بالسيرفر. بدونه: بصمة كلمة البناء (فارغة = بدون قفل).
  bool get ownerActivated {
    final l = license;
    if (l != null) return l.cached == LicenseStatus.active;
    return ownerHash.isEmpty || _prefs.getString(_kOwner) == ownerHash;
  }

  Future<void> activateOwner() async {
    await _prefs.setString(_kOwner, ownerHash);
    notifyListeners();
  }

  /// هل شاف المستخدم شاشة الترحيب (أول تشغيل).
  bool get onboarded => _onboarded;

  Future<void> finishOnboarding() async {
    _onboarded = true;
    await _prefs.setBool(_kOnboarded, true);
    notifyListeners();
  }

  /// هل التطبيق مقفول حالياً (يحتاج فتح).
  bool locked = true;

  ThemeMode get themeMode => _themeMode;
  bool get lockEnabled => _pinHash != null;
  bool get biometricEnabled => _biometricEnabled && lockEnabled;

  Future<void> setThemeMode(ThemeMode mode) async {
    _themeMode = mode;
    await _prefs.setInt(_kTheme, mode.index);
    notifyListeners();
  }

  /// الشكل الخاكي (بيج وبني) للوضع الفاتح.
  bool get warmTheme => _warm && !_gold;

  /// الفحمي والذهبي (ليلي ونهاري).
  bool get goldTheme => _gold;

  /// الألوان الخمسة: 'dark' ليلي، 'light' نيلي فاتح، 'khaki' خاكي، 'gold' فحمي ليلي، 'goldLight' فحمي نهاري.
  String get appearance {
    final dark = _themeMode == ThemeMode.dark;
    if (_gold) return dark ? 'gold' : 'goldLight';
    return dark ? 'dark' : (_warm ? 'khaki' : 'light');
  }

  /// الشكل الزجاجي، ودرجة شفافيته (0 شبه معتم، 1 أعلى شفافية).
  bool get glass => _glass;
  double get glassLevel => _glassLevel;

  double get glassBlur => _glassPart['blur']!;
  double get glassShine => _glassPart['shine']!;
  double get glassColor => _glassPart['color']!;
  double glassPart(String k) => k == 'level' ? _glassLevel : _glassPart[k]!;

  /// يتغير الشكل مباشرة أثناء السحب، ويُحفظ عند [save].
  Future<void> setGlassPart(String k, double v, {bool save = true}) async {
    if (k == 'level') return setGlassLevel(v, save: save);
    _glassPart[k] = v.clamp(0.0, 1.0);
    notifyListeners();
    if (save) await _prefs.setDouble('theme_glass_$k', _glassPart[k]!);
  }

  /// أشكال جاهزة: الشفافية، الضبابية، اللمعان، الألوان.
  static const glassPresets = {
    'زجاج آيفون': (0.78, 0.7, 1.0, 0.8),
    'متوازن': (0.55, 0.55, 0.6, 0.5),
    'شفاف جداً': (1.0, 0.3, 0.85, 0.65),
    'هادئ': (0.25, 0.8, 0.25, 0.25),
  };
  bool isGlassPreset((double, double, double, double) p) =>
      (_glassLevel - p.$1).abs() < 0.01 && (glassBlur - p.$2).abs() < 0.01 && (glassShine - p.$3).abs() < 0.01 && (glassColor - p.$4).abs() < 0.01;
  Future<void> setGlassPreset((double, double, double, double) p) async {
    await setGlassPart('level', p.$1);
    await setGlassPart('blur', p.$2);
    await setGlassPart('shine', p.$3);
    await setGlassPart('color', p.$4);
  }

  Future<void> setGlass(bool v) async {
    _glass = v;
    notifyListeners();
    await _prefs.setBool(_kGlass, v);
  }

  /// يتغير الشكل مباشرة أثناء السحب، ويُحفظ عند [save].
  Future<void> setGlassLevel(double v, {bool save = true}) async {
    _glassLevel = v.clamp(0.0, 1.0);
    notifyListeners();
    if (save) await _prefs.setDouble(_kGlassLevel, _glassLevel);
  }

  Future<void> setAppearance(String v) async {
    _warm = v == 'khaki';
    _gold = v == 'gold' || v == 'goldLight';
    await _prefs.setBool(_kWarm, _warm);
    await _prefs.setBool(_kGold, _gold);
    await setThemeMode(v == 'dark' || v == 'gold' ? ThemeMode.dark : ThemeMode.light);
  }

  Future<void> setPin(String pin) async {
    final h = await PinHash.create(pin);
    _pinHash = h;
    await _prefs.setString(_kPin, h);
    await _clearPinFails();
    notifyListeners();
  }

  Future<void> removeLock() async {
    _pinHash = null;
    _biometricEnabled = false;
    await _prefs.remove(_kPin);
    await _clearPinFails();
    await _prefs.setBool(_kBio, false);
    notifyListeners();
  }

  Future<void> setBiometric(bool value) async {
    _biometricEnabled = value;
    await _prefs.setBool(_kBio, value);
    notifyListeners();
  }

  /// كم بقي حتى يُسمح بمحاولة جديدة بعد محاولات خاطئة كثيرة (يبقى حتى لو أُغلق البرنامج).
  Duration pinWait() {
    final until = _prefs.getInt(_kPinUntil) ?? 0;
    final left = until - DateTime.now().millisecondsSinceEpoch;
    if (left <= 0) return Duration.zero;
    // تغيير ساعة الجهاز لا يطيل الانتظار أكثر من مدته
    final most = pinDelay(_prefs.getInt(_kPinFails) ?? 0).inMilliseconds;
    return Duration(milliseconds: left > most ? most : left);
  }

  /// يتحقق من الرمز. بعد 5 محاولات خاطئة ينتظر مدة تتضاعف، ولا يقبل أي رمز خلالها.
  Future<bool> checkPin(String pin) async {
    final stored = _pinHash;
    if (stored == null || pinWait() > Duration.zero) return false;
    if (await PinHash.verify(pin, stored)) {
      await _clearPinFails();
      if (PinHash.isOld(stored)) await _prefs.setString(_kPin, _pinHash = await PinHash.create(pin));
      return true;
    }
    final fails = (_prefs.getInt(_kPinFails) ?? 0) + 1;
    await _prefs.setInt(_kPinFails, fails);
    final wait = pinDelay(fails);
    if (wait > Duration.zero) await _prefs.setInt(_kPinUntil, DateTime.now().add(wait).millisecondsSinceEpoch);
    return false;
  }

  Future<void> _clearPinFails() async {
    await _prefs.remove(_kPinFails);
    await _prefs.remove(_kPinUntil);
  }

  void unlock() {
    locked = false;
    notifyListeners();
  }

  void lock() {
    if (!lockEnabled) return;
    locked = true;
    notifyListeners();
  }
}

/// وصول سهل للحالة من أي مكان بالواجهة.
class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child})
      : super(notifier: state);

  static AppState of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;

  /// قراءة بدون اشتراك بالتحديثات (للاستخدام خارج build).
  static AppState read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<AppScope>()!.notifier!;

  /// مثل [read] بس يرجع null إذا ماكو (الاختبارات والشاشات المفتوحة لحالها).
  static AppState? maybeRead(BuildContext context) => context.getInheritedWidgetOfExactType<AppScope>()?.notifier;
}

/// مفاتيح Firebase (من أسرار GitHub وقت البناء؛ مو سرية بس ما تنحط بالكود).
const firebaseApiKey = String.fromEnvironment('FIREBASE_API_KEY');
const firebaseProjectId = String.fromEnvironment('FIREBASE_PROJECT_ID');

class _PrefsStore implements KeyStore {
  _PrefsStore(this.p) {
    // مفاتيح محفوظة من إصدار سابق بلا حماية: تُحمى الآن
    for (final k in p.getKeys().where(_secret)) {
      final v = p.get(k);
      if (v is! String) continue;
      final s = protectText(v);
      if (s != v) p.setString(k, s);
    }
  }
  final SharedPreferences p;

  /// ما فيه مفتاح دخول (الحسابات، التفعيل، Google).
  static bool _secret(String k) => k == Accounts.listKey || k.contains('refresh');
  @override
  String? getString(String k) => unprotectText(p.getString(k));
  @override
  int? getInt(String k) => p.getInt(k);
  @override
  Future<void> setString(String k, String v) => p.setString(k, _secret(k) ? protectText(v) : v);
  @override
  Future<void> setInt(String k, int v) => p.setInt(k, v);
  @override
  Future<void> remove(String k) => p.remove(k);
}
