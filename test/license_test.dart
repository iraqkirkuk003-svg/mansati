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
    expect(await admin.adminLogin('dev@example.com', 'غلط'), 'الإيميل أو كلمة المرور غلط');
    expect(await admin.adminLogin('dev@example.com', 'سر المطور'), isNull);
    expect(admin.isAdmin, isTrue);
    expect(admin.cached, LicenseStatus.active, reason: 'جهاز المطور يتفعّل');

    // جهاز جديد قبل ما المطور يحدد كلمة
    final st = MapStore();
    final phone = License(be, st, info, now: () => now);
    expect(phone.cached, LicenseStatus.needsPassword);
    expect(await phone.activate('اي شي', verify: verify), 'المطور ما حدد كلمة السر بعد');
    await expectLater(admin.setPassword('قصيرة', hasher: fast), throwsA(isA<DeniedError>()));
    await admin.setPassword('كلمة طويلة 2026', hasher: fast);
    expect(await phone.activate('غلط غلط غلط', verify: verify), 'كلمة السر غلط');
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
    expect(await phone.activate('كلمة طويلة 2026', verify: verify), 'المطور أوقف هالجهاز');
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
    expect(await phone.activate('كلمة طويلة 2026', verify: verify), 'كلمة السر غلط', reason: 'القديمة ما تشتغل للأجهزة الجديدة');
    await admin.setPassword('كلمة ثالثة 2028', requireAll: true, hasher: fast);
    expect(await phone.check(), LicenseStatus.needsPassword);
    expect(await admin.check(), LicenseStatus.active, reason: 'جهاز المطور ما يطلب');
    expect(await phone.activate('كلمة ثالثة 2028', verify: verify), isNull);
    expect(await phone.check(), LicenseStatus.active);

    // جهاز مو مطور ما يشوف الأجهزة
    final other = License(be, MapStore(), info, now: () => now);
    expect(await other.adminLogin('x@example.com', 'y'), 'الإيميل أو كلمة المرور غلط');
    await expectLater(other.listDevices(), throwsA(isA<DeniedError>()));
    await admin.adminLogout();
    expect(admin.isAdmin, isFalse);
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
