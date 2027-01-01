import 'dart:isolate';

import '../owner_lock.dart';
import 'backend.dart';
import 'section_rule.dart';
import '../ar_text.dart';

/// حالة نيكسا على هالجهاز.
enum LicenseStatus {
  /// شغّال
  active,

  /// يحتاج كلمة السر (جهاز جديد، أو المطور حذفه، أو تغيّرت الكلمة)
  needsPassword,

  /// أوقف المطور هذا الجهاز
  blocked,

  /// بقى بدون نت أكثر من المسموح: لازم يتصل حتى يتأكد
  needsInternet,
}

/// مخزن صغير (SharedPreferences بالبرنامج، خريطة بالاختبارات).
abstract class KeyStore {
  String? getString(String k);
  int? getInt(String k);
  Future<void> setString(String k, String v);
  Future<void> setInt(String k, int v);
  Future<void> remove(String k);
}

/// معلومات الجهاز الي تبين للمطور.
class DeviceInfo {
  const DeviceInfo({required this.name, required this.platform, required this.model, required this.version});
  final String name, platform, model, version;
  Map<String, Object?> toMap() => {'name': name, 'platform': platform, 'model': model, 'version': version};
}

/// جهاز باللوحة.
class LicensedDevice {
  LicensedDevice(this.id, this.data);
  final String id;
  final Map<String, Object?> data;
  String get name => '${data['name'] ?? ''}';
  String get platform => '${data['platform'] ?? ''}';
  String get model => '${data['model'] ?? ''}';
  String get version => '${data['version'] ?? ''}';
  bool get blocked => data['status'] == 'blocked';

  /// المطور سجّل خروجه: يطلب كلمة السر أول ما يتصل.
  bool get loggedOut => ((data['passVer'] as int?) ?? 0) < 0;
  bool get isAdmin => data['admin'] == true;

  /// الأقسام التي تظهر على هذا الجهاز.
  SectionRule get sections => SectionRule.parse('${data['sections'] ?? ''}');
  DateTime? get lastSeen => data['lastSeen'] as DateTime?;
  DateTime? get firstSeen => data['firstSeen'] as DateTime?;
}

/// التفعيل والتحكم: كل جهاز يتفعّل مرة وحدة بكلمة سر المطور (تنحفظ بصمتها على Firebase)،
/// والمطور يشوف الأجهزة ويوقفها أو يحذفها ويغيّر الكلمة. الجهاز المحذوف/الموقوف يتوقف أول ما
/// يتصل بالنت، وبدون نت يكمل [offlineDays] يوم بعد آخر تأكد وبعدها يطلب اتصال.
class License {
  License(this.backend, this.store, this.device, {DateTime Function()? now, this.offlineDays = 7}) : _now = now ?? DateTime.now;
  final LicenseBackend backend;
  final KeyStore store;
  final DeviceInfo device;
  final int offlineDays;
  final DateTime Function() _now;

  static const kRefresh = 'lic_refresh', kUid = 'lic_uid', kStatus = 'lic_status', kPassVer = 'lic_passver', kLastOk = 'lic_lastok';
  static const kAdminRefresh = 'lic_admin_refresh', kAdminUid = 'lic_admin_uid';
  static const kSections = 'lic_sections', _secMark = 's1:';
  static const configPath = 'nexa/config';
  static const devices = 'devices';

  String? get deviceId => store.getString(kUid);
  bool get isAdmin => (store.getString(kAdminRefresh) ?? '').isNotEmpty;

  /// الأقسام الظاهرة على هذا الجهاز (آخر ما حدده المطور): تعمل بلا إنترنت ومن لحظة الفتح.
  SectionRule get sections {
    final v = store.getString(kSections);
    return SectionRule.parse(v != null && v.startsWith(_secMark) ? v.substring(_secMark.length) : '');
  }

  /// القيمة المحفوظة ليست من كتابة نيكسا (عُدّل ملف الإعدادات باليد): لا يُفتح حتى يتأكد من الخادم.
  bool get _sectionsBroken {
    final v = store.getString(kSections);
    return v != null && !v.startsWith(_secMark);
  }

  Future<void> _keepSections(Object? v) => store.setString(kSections, '$_secMark${SectionRule.parse('${v ?? ''}').encode()}');

  /// الحالة بدون نت (من آخر تأكد محفوظ): تنعرف فوراً وقت فتح البرنامج.
  LicenseStatus get cached {
    switch (store.getString(kStatus)) {
      case 'blocked':
        return LicenseStatus.blocked;
      case 'active':
        if (_sectionsBroken) return LicenseStatus.needsInternet;
        final last = store.getInt(kLastOk) ?? 0;
        final age = _now().difference(DateTime.fromMillisecondsSinceEpoch(last));
        return age.inHours > offlineDays * 24 ? LicenseStatus.needsInternet : LicenseStatus.active;
      default:
        return LicenseStatus.needsPassword;
    }
  }

  Future<void> _set(String status) async {
    await store.setString(kStatus, status);
    if (status == 'active') await store.setInt(kLastOk, _now().millisecondsSinceEpoch);
  }

  Future<AuthSession> _deviceSession() async {
    final r = store.getString(kRefresh);
    if (r != null && r.isNotEmpty) {
      try {
        final s = await backend.refresh(r);
        await store.setString(kRefresh, s.refreshToken);
        return s;
      } on DeniedError {
        // الجلسة انتهت: جلسة جديدة (الجهاز يرجع جديد ويحتاج كلمة السر)
        await store.remove(kRefresh);
        await store.remove(kUid);
      }
    }
    final s = await backend.signUpAnon();
    await store.setString(kRefresh, s.refreshToken);
    await store.setString(kUid, s.uid);
    return s;
  }

  /// يتأكد من السيرفر: هالجهاز بعده مسموح؟ بدون نت يرجع الحالة المحفوظة.
  Future<LicenseStatus> check() async {
    if (store.getString(kStatus) != 'active' && store.getString(kStatus) != 'blocked') return LicenseStatus.needsPassword;
    try {
      final s = await _deviceSession();
      final doc = await backend.get('$devices/${s.uid}', s.idToken);
      if (doc == null) {
        // المطور حذف الجهاز: يرجع يحتاج كلمة السر
        await _set('none');
        return LicenseStatus.needsPassword;
      }
      if (doc['status'] == 'blocked') {
        await _set('blocked');
        return LicenseStatus.blocked;
      }
      final cfg = await backend.get(configPath, s.idToken);
      final minVer = (cfg?['minVer'] as int?) ?? 0;
      final myVer = (doc['passVer'] as int?) ?? 0;
      if (myVer < minVer) {
        // المطور غيّر كلمة السر وطلبها من كل الأجهزة
        await _set('none');
        return LicenseStatus.needsPassword;
      }
      try {
        await backend.update('$devices/${s.uid}', {'lastSeen': _now(), 'version': device.version}, s.idToken);
      } on DeniedError {
        // ما يأثر على الحالة
      }
      await _keepSections(doc['sections']);
      await _set('active');
      return LicenseStatus.active;
    } on OfflineError {
      return cached;
    } on DeniedError {
      // السيرفر رفض قراءة الجهاز (مثلاً قواعد): نكمل على المحفوظ بدون ما نوقف الشغل
      return cached;
    }
  }

  /// التفعيل بكلمة السر. يرجع null إذا تفعّل، أو سبب الرفض. [verify] للتحقق بخيط ثاني.
  /// محاولات غلط متتالية: بعد 5 ينتظر (دقيقة وتتضاعف لحد ساعة)، حتى محد يجرب كلمات وحدة ورا وحدة.
  static const kFails = 'lic_fail_n', kFailAt = 'lic_fail_at';

  Duration? lockedFor() {
    final n = store.getInt(kFails) ?? 0;
    if (n < 5) return null;
    final wait = Duration(seconds: (60 * (1 << (n - 5).clamp(0, 6))).clamp(60, 3600));
    final at = DateTime.fromMillisecondsSinceEpoch(store.getInt(kFailAt) ?? 0);
    final left = at.add(wait).difference(_now());
    return left.isNegative ? null : left;
  }

  Future<String?> activate(String password, {Future<bool> Function(String password, String hash)? verify}) async {
    if (password.trim().isEmpty) return 'اكتب كلمة السر';
    final lock = lockedFor();
    if (lock != null) return 'محاولات خاطئة كثيرة: انتظر ${lock.inMinutes >= 1 ? '${counted(lock.inMinutes + 1, 'دقيقة', gen: true)}' : '${counted(lock.inSeconds + 1, 'ثانية', gen: true)}'} ثم حاول';
    try {
      final s = await _deviceSession();
      final cfg = await backend.get(configPath, s.idToken);
      final hash = '${cfg?['passHash'] ?? ''}';
      if (hash.isEmpty) return 'لم يحدد المطور كلمة السر بعد';
      final ok = verify == null ? checkOwnerPassword(password, hash) : await verify(password, hash);
      if (!ok) {
        await store.setInt(kFails, (store.getInt(kFails) ?? 0) + 1);
        await store.setInt(kFailAt, _now().millisecondsSinceEpoch);
        return 'كلمة السر خاطئة';
      }
      await store.remove(kFails);
      final ver = (cfg?['passVer'] as int?) ?? 1;
      final doc = await backend.get('$devices/${s.uid}', s.idToken);
      if (doc?['status'] == 'blocked') {
        await _set('blocked');
        return 'أوقف المطور هذا الجهاز';
      }
      // الجهاز الجديد يبدأ بما حدده المطور للأجهزة الجديدة، والمعروف يبقى على أقسامه
      final sections = doc == null ? '${cfg?['newSections'] ?? ''}' : doc['sections'];
      if (doc == null) {
        await backend.create(devices, s.uid, {
          ...device.toMap(),
          'status': 'active',
          'passVer': ver,
          'firstSeen': _now(),
          'lastSeen': _now(),
          if ('$sections'.isNotEmpty) 'sections': sections,
        }, s.idToken);
      } else {
        await backend.update('$devices/${s.uid}', {'passVer': ver, 'lastSeen': _now(), 'version': device.version}, s.idToken);
      }
      await _keepSections(sections);
      await store.setInt(kPassVer, ver);
      await _set('active');
      return null;
    } on OfflineError catch (e) {
      return 'لم يصل التفعيل إلى الخادم. ${e.message}';
    } on DeniedError catch (e) {
      return 'لم يُقبل: ${e.message}';
    }
  }

  // ---------------- المطور ----------------

  Future<AuthSession> _adminSession() async {
    final r = store.getString(kAdminRefresh);
    if (r == null || r.isEmpty) throw DeniedError('سجّل دخول المطور');
    final s = await backend.refresh(r);
    await store.setString(kAdminRefresh, s.refreshToken);
    return s;
  }

  /// دخول المطور (حساب Firebase مالته). إذا نجح يتفعّل هالجهاز هم. يرجع null أو السبب.
  Future<String?> adminLogin(String email, String password) async {
    try {
      final s = await backend.signIn(email, password);
      // نتأكد إنه المطور فعلاً (القواعد تسمح له بس يشوف الأجهزة)
      await backend.list(devices, s.idToken);
      await store.setString(kAdminRefresh, s.refreshToken);
      await store.setString(kAdminUid, s.uid);
      // جهاز المطور يتفعّل
      final d = await _deviceSession();
      final cfg = await backend.get(configPath, s.idToken);
      final ver = (cfg?['passVer'] as int?) ?? 0;
      final doc = await backend.get('$devices/${d.uid}', s.idToken);
      final data = {...device.toMap(), 'status': 'active', 'passVer': ver, 'lastSeen': _now(), 'admin': true};
      if (doc == null) {
        await backend.put('$devices/${d.uid}', {...data, 'firstSeen': _now()}, s.idToken);
      } else {
        await backend.update('$devices/${d.uid}', data, s.idToken);
      }
      await _keepSections(doc?['sections']);
      await store.setInt(kPassVer, ver);
      await _set('active');
      return null;
    } on OfflineError catch (e) {
      return e.message;
    } on DeniedError catch (e) {
      return e.message == 'غير مسموح' ? 'هذا الحساب ليس حساب المطور' : e.message;
    }
  }

  Future<void> adminLogout() async {
    await store.remove(kAdminRefresh);
    await store.remove(kAdminUid);
  }

  Future<List<LicensedDevice>> listDevices() async {
    final s = await _adminSession();
    final l = [for (final (id, d) in await backend.list(devices, s.idToken)) LicensedDevice(id, d)];
    l.sort((a, b) => (b.lastSeen ?? DateTime(2000)).compareTo(a.lastSeen ?? DateTime(2000)));
    return l;
  }

  Future<void> setBlocked(String id, bool blocked) async {
    final s = await _adminSession();
    await backend.update('$devices/$id', {'status': blocked ? 'blocked' : 'active'}, s.idToken);
  }

  Future<void> rename(String id, String name) async {
    final s = await _adminSession();
    await backend.update('$devices/$id', {'name': name.trim()}, s.idToken);
  }

  /// الأقسام التي تظهر على جهاز واحد: تصله بمجرد اتصاله، ولا يقدر الجهاز نفسه على تغييرها
  /// (قواعد الخادم تقبل هذا الحقل من حساب المطور وحده).
  Future<void> setSections(String id, SectionRule rule) async {
    final s = await _adminSession();
    await backend.update('$devices/$id', {'sections': rule.encode()}, s.idToken);
    if (id == deviceId) await _keepSections(rule.encode());
  }

  /// ما يبدأ به أي جهاز جديد بعد تفعيله.
  Future<SectionRule> newDeviceSections() async {
    final s = await _adminSession();
    return SectionRule.parse('${(await backend.get(configPath, s.idToken))?['newSections'] ?? ''}');
  }

  Future<void> setNewDeviceSections(SectionRule rule) async {
    final s = await _adminSession();
    final cfg = await backend.get(configPath, s.idToken);
    await backend.put(configPath, {...?cfg, 'newSections': rule.encode()}, s.idToken);
  }

  /// تسجيل خروج جهاز (بأي وقت، بدون تغيير كلمة السر): أول ما يتصل يطلب كلمة السر من جديد،
  /// ويبقى بالقائمة. (passVer سالب أقل من أي minVer، والجهاز يرجّعه بنفسه وقت يتفعّل بالكلمة)
  Future<void> logoutDevice(String id) async {
    final s = await _adminSession();
    await backend.update('$devices/$id', {'passVer': -1, 'loggedOutAt': _now()}, s.idToken);
  }

  /// تسجيل خروج كل الأجهزة (غير هالجهاز). يرجع العدد.
  Future<int> logoutAll() async {
    final s = await _adminSession();
    var n = 0;
    for (final (id, _) in await backend.list(devices, s.idToken)) {
      if (id == deviceId) continue;
      await backend.update('$devices/$id', {'passVer': -1, 'loggedOutAt': _now()}, s.idToken);
      n++;
    }
    return n;
  }

  /// حذف الجهاز: إذا رجع يحتاج كلمة السر من جديد.
  Future<void> deleteDevice(String id) async {
    final s = await _adminSession();
    await backend.delete('$devices/$id', s.idToken);
  }

  /// كلمة سر جديدة. [requireAll] = كل الأجهزة الشغّالة تطلبها من جديد (غير هالجهاز).
  Future<void> setPassword(String password, {bool requireAll = false, String Function(String)? hasher}) async {
    final p = password.trim();
    if (p.length < 8) throw DeniedError('كلمة السر يجب أن تكون 8 أحرف أو أكثر');
    final s = await _adminSession();
    final cfg = await backend.get(configPath, s.idToken);
    final ver = ((cfg?['passVer'] as int?) ?? 0) + 1;
    final minVer = requireAll ? ver : ((cfg?['minVer'] as int?) ?? 0);
    // البصمة (120 ألف دورة) بخيط ثاني: الشاشة ما توقف ثواني
    final hash = hasher != null ? hasher(p) : await Isolate.run(() => pbkdf2Sha256Hex(p, ownerSalt, ownerIterations));
    // باقي الإعدادات (لو المطور ضايف شي ثاني) تبقى مثل ما هي
    await backend.put(configPath, {...?cfg, 'passHash': hash, 'passVer': ver, 'minVer': minVer, 'updated': _now()}, s.idToken);
    final me = deviceId;
    if (me != null) {
      try {
        await backend.update('$devices/$me', {'passVer': ver}, s.idToken);
      } on DeniedError {
        // جهاز المطور ما مسجّل بعد
      }
    }
    await store.setInt(kPassVer, ver);
  }

  /// كلمة السر محددة بعد؟ (للوحة)
  Future<bool> hasPassword() async {
    final s = await _adminSession();
    final cfg = await backend.get(configPath, s.idToken);
    return '${cfg?['passHash'] ?? ''}'.isNotEmpty;
  }
}
