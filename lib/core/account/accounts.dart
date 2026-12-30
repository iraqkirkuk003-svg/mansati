import 'dart:convert';

import '../license/backend.dart';
import '../license/license.dart' show KeyStore;

/// حساب نيكسا على هذا الجهاز (كل حساب أرشيفه الخاص).
class NexaAccount {
  NexaAccount({required this.uid, required this.email, this.name = '', this.provider = 'password', this.refresh = ''});
  final String uid;
  final String email;
  String name;

  /// 'password' (إيميل وكلمة سر بنيكسا) أو 'google'
  final String provider;
  String refresh;

  String get label => name.trim().isNotEmpty ? name.trim() : email;

  Map<String, Object?> toJson() => {'uid': uid, 'email': email, 'name': name, 'provider': provider, 'refresh': refresh};
  static NexaAccount fromJson(Map<String, dynamic> j) => NexaAccount(
      uid: '${j['uid']}', email: '${j['email'] ?? ''}', name: '${j['name'] ?? ''}', provider: '${j['provider'] ?? 'password'}', refresh: '${j['refresh'] ?? ''}');
}

/// خطأ بالدخول/التسجيل برسالة عربية واضحة.
class AccountError implements Exception {
  AccountError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// حسابات نيكسا بالجهاز: حساب أو حسابين ([maxAccounts])، وواحد منهم الشغّال. الدخول يحتاج نت مرة وحدة،
/// وبعدها الحساب يشتغل بدون نت (الأرشيف على الجهاز). الخروج يشيل الحساب من الجهاز بس (أرشيفه يبقى بمكانه).
class Accounts {
  Accounts(this.backend, this.store);
  final AccountBackend backend;
  final KeyStore store;

  static const maxAccounts = 2;
  static const listKey = 'nexa_accounts';
  static const _kList = listKey, _kActive = 'nexa_account_active';

  List<NexaAccount> get all {
    try {
      final raw = store.getString(_kList);
      if (raw == null || raw.isEmpty) return [];
      return [for (final x in jsonDecode(raw) as List) NexaAccount.fromJson(Map<String, dynamic>.from(x as Map))];
    } catch (_) {
      return [];
    }
  }

  NexaAccount? get active {
    final l = all;
    if (l.isEmpty) return null;
    final id = store.getString(_kActive);
    return l.where((a) => a.uid == id).firstOrNull ?? l.first;
  }

  Future<void> _save(List<NexaAccount> l) => store.setString(_kList, jsonEncode([for (final a in l) a.toJson()]));

  static final _mail = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

  void _checkRoom(String uid) {
    final l = all;
    if (l.any((a) => a.uid == uid)) return;
    if (l.length >= maxAccounts) throw AccountError('في الجهاز $maxAccounts حسابات: سجّل خروج أحدها أولاً');
  }

  Future<NexaAccount> _add(NexaAccount a) async {
    _checkRoom(a.uid);
    final l = all..removeWhere((x) => x.uid == a.uid);
    final old = all.where((x) => x.uid == a.uid).firstOrNull;
    if (a.name.isEmpty && old != null) a.name = old.name;
    l.add(a);
    await _save(l);
    await store.setString(_kActive, a.uid);
    return a;
  }

  Future<NexaAccount> _guard(Future<NexaAccount> Function() f) async {
    try {
      return await f();
    } on OfflineError {
      throw AccountError('يحتاج الدخول إلى الإنترنت مرة واحدة: اتصل ثم حاول');
    } on DeniedError catch (e) {
      throw AccountError(e.message);
    }
  }

  /// حساب جديد بإيميل وكلمة سر.
  Future<NexaAccount> register(String email, String password, {String name = '', String? confirm}) => _guard(() async {
        final e = email.trim().toLowerCase();
        if (!_mail.hasMatch(e)) throw AccountError('اكتب البريد الإلكتروني بشكل صحيح (مثل name@gmail.com)');
        if (password.length < 8) throw AccountError('يجب أن تكون كلمة السر 8 أحرف أو أكثر');
        if (confirm != null && confirm != password) throw AccountError('الكلمتان غير متطابقتين');
        if (all.length >= maxAccounts) throw AccountError('في الجهاز $maxAccounts حسابات: سجّل خروج أحدها أولاً');
        final s = await backend.signUpEmail(e, password);
        final a = await _add(NexaAccount(uid: s.uid, email: e, name: name.trim(), refresh: s.refreshToken));
        if (a.name.isNotEmpty) await _pushName(a);
        return a;
      });

  /// دخول بإيميل وكلمة سر.
  Future<NexaAccount> signIn(String email, String password) => _guard(() async {
        final e = email.trim().toLowerCase();
        if (!_mail.hasMatch(e)) throw AccountError('اكتب البريد الإلكتروني بشكل صحيح (مثل name@gmail.com)');
        if (password.isEmpty) throw AccountError('اكتب كلمة السر');
        final s = await backend.signIn(e, password);
        _checkRoom(s.uid);
        return _add(NexaAccount(uid: s.uid, email: e, name: s.name, refresh: s.refreshToken));
      });

  /// دخول بحساب Google ([idToken] من Google).
  Future<NexaAccount> signInGoogle(String idToken, {String email = ''}) => _guard(() async {
        final (s, mail) = await backend.signInGoogle(idToken);
        _checkRoom(s.uid);
        return _add(NexaAccount(uid: s.uid, email: (mail.isEmpty ? email : mail).toLowerCase(), provider: 'google', name: s.name, refresh: s.refreshToken));
      });

  /// «نسيت كلمة السر»: رابط تغييرها يوصل للإيميل.
  Future<void> resetPassword(String email) async {
    final e = email.trim().toLowerCase();
    if (!_mail.hasMatch(e)) throw AccountError('اكتب البريد الإلكتروني لحسابك أولاً');
    try {
      await backend.sendPasswordReset(e);
    } on OfflineError {
      throw AccountError('يحتاج إلى الإنترنت: اتصل ثم حاول');
    } on DeniedError catch (x) {
      // ما نكشف إذا الإيميل إله حساب أو لا (أمان)
      if (x.message.contains('خاطئ') || x.message.contains('EMAIL_NOT_FOUND')) return;
      throw AccountError(x.message);
    }
  }

  Future<void> switchTo(String uid) async {
    if (!all.any((a) => a.uid == uid)) throw AccountError('الحساب غير موجود في الجهاز');
    await store.setString(_kActive, uid);
  }

  Future<void> rename(String uid, String name) async {
    final l = all;
    for (final a in l) {
      if (a.uid == uid) a.name = name.trim();
    }
    await _save(l);
    final a = l.where((x) => x.uid == uid).firstOrNull;
    if (a != null) await _pushName(a);
  }

  /// يحفظ الاسم مع الحساب على النت (إذا ماكو نت يبقى على الجهاز بس، ولا يوقف شيئاً).
  Future<void> _pushName(NexaAccount a) async {
    if (a.refresh.isEmpty) return;
    try {
      final s = await backend.refresh(a.refresh);
      await backend.setDisplayName(s.idToken, a.name);
    } catch (_) {}
  }

  /// تغيير كلمة السر: نتأكد من الحالية أولاً.
  Future<void> changePassword(String uid, String current, String next, String confirm) async {
    final a = all.where((x) => x.uid == uid).firstOrNull;
    if (a == null) throw AccountError('الحساب غير موجود في الجهاز');
    if (a.provider == 'google') throw AccountError('كلمة سر هذا الحساب تُدار من Google');
    if (current.isEmpty) throw AccountError('اكتب كلمة السر الحالية');
    if (next.length < 8) throw AccountError('يجب أن تكون كلمة السر الجديدة 8 أحرف أو أكثر');
    if (next != confirm) throw AccountError('الكلمتان الجديدتان غير متطابقتين');
    if (next == current) throw AccountError('الكلمة الجديدة هي الحالية نفسها');
    try {
      final AuthSession s;
      try {
        s = await backend.signIn(a.email, current);
      } on DeniedError catch (e) {
        throw AccountError(e.message.contains('خاطئة') ? 'كلمة السر الحالية غير صحيحة' : e.message);
      }
      final n = await backend.changePassword(s.idToken, next);
      final l = all;
      for (final x in l) {
        if (x.uid == uid) x.refresh = n.refreshToken;
      }
      await _save(l);
    } on OfflineError {
      throw AccountError('يحتاج إلى الإنترنت: اتصل ثم حاول');
    } on DeniedError catch (e) {
      throw AccountError(e.message);
    }
  }

  /// يشيل الحساب من الجهاز (أرشيفه يبقى على الجهاز، ويرجع إذا رجع سجّل دخول).
  Future<void> signOut(String uid) async {
    final l = all..removeWhere((a) => a.uid == uid);
    await _save(l);
    if (store.getString(_kActive) == uid) {
      if (l.isEmpty) {
        await store.remove(_kActive);
      } else {
        await store.setString(_kActive, l.first.uid);
      }
    }
  }
}
