import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/owner_lock.dart';

/// حالة التطبيق العامة: الوضع (داكن/فاتح) وإعدادات القفل.
class AppState extends ChangeNotifier {
  AppState(this._prefs) {
    _themeMode = ThemeMode.values[_prefs.getInt(_kTheme) ?? ThemeMode.system.index];
    _pinHash = _prefs.getString(_kPin);
    _biometricEnabled = _prefs.getBool(_kBio) ?? false;
    _onboarded = _prefs.getBool(_kOnboarded) ?? false;
  }

  static const _kTheme = 'theme_mode';
  static const _kPin = 'pin_hash';
  static const _kBio = 'biometric_enabled';
  static const _kOnboarded = 'onboarded';
  static const _kOwner = 'owner_activated';

  final SharedPreferences _prefs;

  late ThemeMode _themeMode;
  String? _pinHash;
  late bool _biometricEnabled;
  late bool _onboarded;

  /// نيكسا متفعّل على هالجهاز بكلمة مرور صاحبه (مرة وحدة بكل جهاز). إذا تغيّرت الكلمة
  /// بإصدار جديد ينطلب التفعيل من جديد. بناء بدون كلمة (تجريبي) = بدون تفعيل.
  bool get ownerActivated => ownerHash.isEmpty || _prefs.getString(_kOwner) == ownerHash;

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

  static String _hash(String pin) =>
      sha256.convert(utf8.encode('mansati::$pin')).toString();

  Future<void> setPin(String pin) async {
    _pinHash = _hash(pin);
    await _prefs.setString(_kPin, _pinHash!);
    notifyListeners();
  }

  Future<void> removeLock() async {
    _pinHash = null;
    _biometricEnabled = false;
    await _prefs.remove(_kPin);
    await _prefs.setBool(_kBio, false);
    notifyListeners();
  }

  Future<void> setBiometric(bool value) async {
    _biometricEnabled = value;
    await _prefs.setBool(_kBio, value);
    notifyListeners();
  }

  bool checkPin(String pin) => _pinHash != null && _hash(pin) == _pinHash;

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
}
