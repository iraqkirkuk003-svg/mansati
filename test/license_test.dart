import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/license/backend.dart';
import 'package:nexa/core/license/license.dart';

import 'fake_license.dart';

void main() {
  const info = DeviceInfo(name: 'هاتف الاختبار', platform: 'android', model: 'm', version: '0.3.73');
  String fast(String p) => 'h:$p';
  Future<bool> verify(String p, String h) async => h == 'h:${p.trim()}';

  test('التفعيل والتحكم: جهاز جديد بكلمة السر، المطور يوقف/يحذف/يغيّر الكلمة، وبدون نت 7 أيام', () async {
    final be = FakeBackend();
    var now = DateTime(2026, 12, 24, 10);
    // جهاز المطور
    final adminStore = MapStore();
    final admin = License(be, adminStore, const DeviceInfo(name: 'لابتوب المطور', platform: 'windows', model: 'w', version: '0.3.73'), now: () => now);
    expect(await admin.adminLogin('dev@example.com', 'غلط'), 'البريد الإلكتروني أو كلمة المرور خاطئة');
    expect(await admin.adminLogin('dev@example.com', 'سر المطور'), isNull);
    expect(admin.isAdmin, isTrue);
    expect(admin.cached, LicenseStatus.active, reason: 'جهاز المطور يتفعّل');

    // جهاز جديد قبل ما المطور يحدد كلمة
    final st = MapStore();
    final phone = License(be, st, info, now: () => now);
    expect(phone.cached, LicenseStatus.needsPassword);
    expect(await phone.activate('اي شي', verify: verify), 'لم يحدد المطور كلمة السر بعد');
    await expectLater(admin.setPassword('قصيرة', hasher: fast), throwsA(isA<DeniedError>()));
    await admin.setPassword('كلمة طويلة 2026', hasher: fast);
    expect(await phone.activate('غلط غلط غلط', verify: verify), 'كلمة السر خاطئة');
    expect(phone.cached, LicenseStatus.needsPassword);
    expect(await phone.activate('كلمة طويلة 2026', verify: verify), isNull);
    expect(phone.cached, LicenseStatus.active);
    expect(await phone.check(), LicenseStatus.active);

    // المطور يشوف الأجهزة
    var list = await admin.listDevices();
    expect(list.map((d) => d.name), containsAll(['هاتف الاختبار', 'لابتوب المطور']));
    final p = list.firstWhere((d) => d.name == 'هاتف الاختبار');
    expect(p.platform, 'android');
    expect(p.lastSeen, now);

    // بدون نت: يكمل 7 أيام وبعدها يطلب اتصال
    be.offline = true;
    now = now.add(const Duration(days: 6));
    expect(await phone.check(), LicenseStatus.active);
    now = now.add(const Duration(days: 2));
    expect(await phone.check(), LicenseStatus.needsInternet);
    be.offline = false;
    expect(await phone.check(), LicenseStatus.active, reason: 'رجع النت');

    // إيقاف: يتوقف أول ما يتصل، وحتى بكلمة السر ما يرجع
    await admin.setBlocked(p.id, true);
    expect(phone.cached, LicenseStatus.active, reason: 'قبل ما يتصل');
    expect(await phone.check(), LicenseStatus.blocked);
    expect(phone.cached, LicenseStatus.blocked);
    expect(await phone.activate('كلمة طويلة 2026', verify: verify), 'أوقف المطور هذا الجهاز');
    await admin.setBlocked(p.id, false);
    expect(await phone.check(), LicenseStatus.active, reason: 'المطور رجّع السماح');

    // حذف: يرجع يحتاج كلمة السر
    await admin.rename(p.id, 'هاتف عباس');
    list = await admin.listDevices();
    expect(list.any((d) => d.name == 'هاتف عباس'), isTrue);
    await admin.deleteDevice(p.id);
    expect(await phone.check(), LicenseStatus.needsPassword);
    expect(await phone.activate('كلمة طويلة 2026', verify: verify), isNull);

    // كلمة جديدة: الأجهزة الشغّالة تبقى، إلا إذا طلب المطور من الكل
    await admin.setPassword('كلمة ثانية 2027', hasher: fast);
    expect(await phone.check(), LicenseStatus.active);
    expect(await phone.activate('كلمة طويلة 2026', verify: verify), 'كلمة السر خاطئة', reason: 'القديمة ما تشتغل للأجهزة الجديدة');
    await admin.setPassword('كلمة ثالثة 2028', requireAll: true, hasher: fast);
    expect(await phone.check(), LicenseStatus.needsPassword);
    expect(await admin.check(), LicenseStatus.active, reason: 'جهاز المطور ما يطلب');
    expect(await phone.activate('كلمة ثالثة 2028', verify: verify), isNull);
    expect(await phone.check(), LicenseStatus.active);

    // جهاز مو مطور ما يشوف الأجهزة
    final other = License(be, MapStore(), info, now: () => now);
    expect(await other.adminLogin('x@example.com', 'y'), 'البريد الإلكتروني أو كلمة المرور خاطئة');
    await expectLater(other.listDevices(), throwsA(isA<DeniedError>()));
    await admin.adminLogout();
    expect(admin.isAdmin, isFalse);
  });

  test('تسجيل الخروج وتغيير كلمة السر: جهاز وحده، كل الأجهزة، والرجوع بالكلمة الصحيحة بس', () async {
    final be = FakeBackend();
    var now = DateTime(2026, 12, 28, 10);
    final admin = License(be, MapStore(), const DeviceInfo(name: 'لابتوب المطور', platform: 'windows', model: 'w', version: '0.3.99'), now: () => now);
    expect(await admin.adminLogin('dev@example.com', 'سر المطور'), isNull);
    await admin.setPassword('كلمة أولى 2026', hasher: fast);
    final a = License(be, MapStore(), info, now: () => now);
    final b = License(be, MapStore(), const DeviceInfo(name: 'هاتف ثاني', platform: 'android', model: 'm2', version: '0.3.99'), now: () => now);
    expect(await a.activate('كلمة أولى 2026', verify: verify), isNull);
    expect(await b.activate('كلمة أولى 2026', verify: verify), isNull);
    String idOf(License l) => l.deviceId!;

    // خروج جهاز وحده: هو بس يطلب الكلمة، والثاني يكمل
    await admin.logoutDevice(idOf(a));
    expect((await admin.listDevices()).firstWhere((d) => d.id == idOf(a)).loggedOut, isTrue);
    expect(await a.check(), LicenseStatus.needsPassword);
    expect(await b.check(), LicenseStatus.active);
    expect(await a.activate('غلط غلط غلط', verify: verify), 'كلمة السر خاطئة');
    expect(await a.check(), LicenseStatus.needsPassword, reason: 'الغلط ما يرجعه');
    expect(await a.activate('كلمة أولى 2026', verify: verify), isNull);
    expect(await a.check(), LicenseStatus.active);
    expect((await admin.listDevices()).firstWhere((d) => d.id == idOf(a)).loggedOut, isFalse);

    // خروج كل الأجهزة: جهاز المطور يبقى
    expect(await admin.logoutAll(), 2);
    expect(await a.check(), LicenseStatus.needsPassword);
    expect(await b.check(), LicenseStatus.needsPassword);
    expect(await admin.check(), LicenseStatus.active);
    // بعد الخروج المطور يغيّر الكلمة (بدون «من الكل»): الخارجين يحتاجون الجديدة، القديمة ما تشتغل
    await admin.setPassword('كلمة ثانية 2027', hasher: fast);
    expect(await a.activate('كلمة أولى 2026', verify: verify), 'كلمة السر خاطئة');
    expect(await a.activate('كلمة ثانية 2027', verify: verify), isNull);
    expect(await a.check(), LicenseStatus.active);
    expect(await b.check(), LicenseStatus.needsPassword, reason: 'بعده خارج لحد ما يكتب الكلمة');
    // تغيير الكلمة «من الكل» يحافظ على باقي الإعدادات
    be.docs['nexa/config'] = {...be.docs['nexa/config']!, 'extra': 'يبقى'};
    await admin.setPassword('كلمة ثالثة 2028', requireAll: true, hasher: fast);
    expect(be.docs['nexa/config']!['extra'], 'يبقى');
    expect(await a.check(), LicenseStatus.needsPassword);
    expect(await admin.check(), LicenseStatus.active);
    // جهاز موقوف ما يرجع بتسجيل الخروج ولا بالكلمة
    await admin.setBlocked(idOf(b), true);
    expect(await b.check(), LicenseStatus.needsPassword, reason: 'خارج: يطلب الكلمة أول');
    expect(await b.activate('كلمة ثالثة 2028', verify: verify), 'أوقف المطور هذا الجهاز');
    expect(b.cached, LicenseStatus.blocked);
    expect(await b.check(), LicenseStatus.blocked);
    // بدون نت: الحالة المحفوظة (الخارج يبقى يطلب الكلمة)
    be.offline = true;
    expect(await a.check(), LicenseStatus.needsPassword);
    be.offline = false;
    now = now.add(const Duration(hours: 1));
    expect(await a.activate('كلمة ثالثة 2028', verify: verify), isNull);
    expect(await a.check(), LicenseStatus.active);
  });

  test('محاولات كلمة السر الغلط: بعد 5 ينتظر (يتضاعف)، والكلمة الصح بعد الانتظار تشتغل وتصفّر العدّاد', () async {
    final be = FakeBackend();
    var now = DateTime(2026, 12, 29, 10);
    final admin = License(be, MapStore(), const DeviceInfo(name: 'لابتوب المطور', platform: 'windows', model: 'w', version: '0.3.101'), now: () => now);
    expect(await admin.adminLogin('dev@example.com', 'سر المطور'), isNull);
    await admin.setPassword('كلمة صحيحة 2026', hasher: fast);
    final st = MapStore();
    final p = License(be, st, info, now: () => now);
    for (var i = 0; i < 5; i++) {
      expect(await p.activate('غلط $i غلط', verify: verify), 'كلمة السر خاطئة');
    }
    expect(await p.activate('كلمة صحيحة 2026', verify: verify), contains('انتظر'), reason: 'حتى الصح ينتظر');
    now = now.add(const Duration(seconds: 61));
    expect(await p.activate('غلط ثاني غلط', verify: verify), 'كلمة السر خاطئة');
    expect(await p.activate('كلمة صحيحة 2026', verify: verify), contains('انتظر'), reason: 'الانتظار تضاعف');
    now = now.add(const Duration(seconds: 121));
    expect(await p.activate('كلمة صحيحة 2026', verify: verify), isNull);
    expect(p.lockedFor(), isNull);
    expect(st.getInt(License.kFails), isNull, reason: 'الدخول الصحيح يصفّر');
  });

  test('قيم Firestore ترجع مثل ما هي', () {
    final t = DateTime.utc(2026, 12, 24, 7, 30);
    final enc = encodeFields({'a': 'نص', 'b': 5, 'c': true, 'd': t, 'e': null});
    expect(enc['b'], {'integerValue': '5'});
    final dec = decodeFields(enc);
    expect(dec['a'], 'نص');
    expect(dec['b'], 5);
    expect(dec['c'], true);
    expect(dec['d'], t);
    expect(dec['e'], isNull);
  });
}
