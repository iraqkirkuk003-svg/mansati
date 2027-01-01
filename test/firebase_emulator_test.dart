import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:nexa/core/account/accounts.dart';
import 'package:nexa/core/license/backend.dart';
import 'package:nexa/core/license/license.dart';
import 'package:nexa/core/license/section_rule.dart';

import 'fake_license.dart' show MapStore;

/// يشتغل بس ويا محاكي Firebase (CI): `NEXA_FIREBASE_EMULATOR=1` (Auth 9099 + Firestore 8080 بالقواعد الحقيقية).
void main() {
  final on = Platform.environment['NEXA_FIREBASE_EMULATOR'] == '1';
  const project = 'demo-nexa';
  const adminUid = 'dev-admin-uid';
  FirebaseBackend be() => FirebaseBackend('demo-key', project,
      authBase: 'http://127.0.0.1:9099/identitytoolkit.googleapis.com',
      tokenBase: 'http://127.0.0.1:9099/securetoken.googleapis.com',
      firestoreBase: 'http://127.0.0.1:8080');

  test('Firebase الحقيقي (محاكي) بالقواعد: تفعيل، لوحة المطور، إيقاف، حذف، تغيير الكلمة، والرفض', () async {
    // حساب المطور بـ UID ثابت (مثل الي ينحط بالقواعد)
    final r = await http.post(Uri.parse('http://127.0.0.1:9099/identitytoolkit.googleapis.com/v1/projects/$project/accounts'),
        headers: {'authorization': 'Bearer owner', 'content-type': 'application/json'},
        body: jsonEncode({'localId': adminUid, 'email': 'dev@example.com', 'password': 'dev-pass-123'}));
    expect(r.statusCode, 200, reason: r.body);

    const info = DeviceInfo(name: 'هاتف المحاكي', platform: 'android', model: 'emu', version: '0.3.73');
    final admin = License(be(), MapStore(), const DeviceInfo(name: 'لابتوب المطور', platform: 'windows', model: 'w', version: '0.3.73'));
    expect(await admin.adminLogin('dev@example.com', 'غلط'), isNotNull);
    expect(await admin.adminLogin('dev@example.com', 'dev-pass-123'), isNull);
    expect(admin.cached, LicenseStatus.active);

    final phone = License(be(), MapStore(), info);
    expect(await phone.activate('اي شي'), 'لم يحدد المطور كلمة السر بعد');
    await admin.setPassword('كلمة المحاكي 2026');
    expect(await phone.activate('غلط غلط'), 'كلمة السر خاطئة');
    expect(await phone.activate('كلمة المحاكي 2026'), isNull);
    expect(await phone.check(), LicenseStatus.active);

    final list = await admin.listDevices();
    final p = list.firstWhere((d) => d.name == 'هاتف المحاكي');
    expect(p.lastSeen, isNotNull);
    expect(list.any((d) => d.name == 'لابتوب المطور'), isTrue);

    // القواعد: الجهاز العادي ما يشوف الأجهزة، وما يرجّع نفسه بعد الإيقاف، وما يكتب جهاز غيره
    final anon = await be().signUpAnon();
    await expectLater(be().list('devices', anon.idToken), throwsA(isA<DeniedError>()));
    await expectLater(be().create('devices', 'someone-else', {'status': 'active'}, anon.idToken), throwsA(isA<DeniedError>()));
    await expectLater(be().put('nexa/config', {'passHash': 'x'}, anon.idToken), throwsA(isA<DeniedError>()));
    await expectLater(be().get('devices/${p.id}', anon.idToken), throwsA(isA<DeniedError>()));

    await admin.setBlocked(p.id, true);
    expect(await phone.check(), LicenseStatus.blocked);
    expect(await phone.activate('كلمة المحاكي 2026'), 'أوقف المطور هذا الجهاز');
    await admin.setBlocked(p.id, false);
    expect(await phone.check(), LicenseStatus.active);

    // الأقسام الظاهرة: يكتبها المطور وحده، والقواعد ترفضها من الجهاز نفسه ومن غيره
    await admin.setSections(p.id, SectionRule.only(['archive']));
    expect(await phone.check(), LicenseStatus.active);
    expect(phone.sections.encode(), '=archive');
    final own = await be().refresh(phone.store.getString(License.kRefresh)!);
    await expectLater(be().update('devices/${p.id}', {'sections': ''}, own.idToken), throwsA(isA<DeniedError>()));
    await expectLater(be().update('devices/${p.id}', {'sections': '', 'lastSeen': DateTime.now()}, own.idToken), throwsA(isA<DeniedError>()));
    await expectLater(be().put('devices/${p.id}', {'status': 'active'}, own.idToken), throwsA(isA<DeniedError>()));
    await expectLater(be().delete('devices/${p.id}', own.idToken), throwsA(isA<DeniedError>()));
    expect(await phone.check(), LicenseStatus.active);
    expect(phone.sections.encode(), '=archive');
    await admin.setNewDeviceSections(SectionRule.without(['archive']));
    expect((await admin.newDeviceSections()).encode(), '-archive');
    final fresh = License(be(), MapStore(), info);
    expect(await fresh.activate('كلمة المحاكي 2026'), isNull);
    expect(fresh.sections.encode(), '-archive');
    await admin.deleteDevice(fresh.deviceId!);
    await admin.setNewDeviceSections(const SectionRule.all());
    await admin.setSections(p.id, const SectionRule.all());
    expect(await phone.check(), LicenseStatus.active);
    expect(phone.sections.isAll, isTrue);

    await admin.rename(p.id, 'هاتف عباس');
    expect((await admin.listDevices()).any((d) => d.name == 'هاتف عباس'), isTrue);
    // تسجيل خروج بأي وقت (بدون تغيير الكلمة): يطلبها، يبقى بالقائمة، ويرجع بالكلمة نفسها
    await admin.logoutDevice(p.id);
    expect((await admin.listDevices()).firstWhere((x) => x.id == p.id).loggedOut, isTrue);
    expect(await phone.check(), LicenseStatus.needsPassword);
    expect(await phone.activate('كلمة المحاكي 2026'), isNull);
    expect(await phone.check(), LicenseStatus.active);
    expect((await admin.listDevices()).firstWhere((x) => x.id == p.id).loggedOut, isFalse);
    expect(await admin.logoutAll(), greaterThanOrEqualTo(1));
    expect(await phone.check(), LicenseStatus.needsPassword);
    expect(await admin.check(), LicenseStatus.active, reason: 'جهاز المطور ما يطلع');
    expect(await phone.activate('كلمة المحاكي 2026'), isNull);
    await admin.deleteDevice(p.id);
    expect(await phone.check(), LicenseStatus.needsPassword);
    expect(await phone.activate('كلمة المحاكي 2026'), isNull);

    await admin.setPassword('كلمة جديدة 2027', requireAll: true);
    expect(await phone.check(), LicenseStatus.needsPassword);
    expect(await admin.check(), LicenseStatus.active);
    expect(await phone.activate('كلمة المحاكي 2026'), 'كلمة السر خاطئة');
    expect(await phone.activate('كلمة جديدة 2027'), isNull);
    expect(await phone.check(), LicenseStatus.active);
  }, skip: on ? false : 'بدون محاكي Firebase', timeout: const Timeout(Duration(minutes: 3)));

  test('حسابات نيكسا (محاكي Firebase): حساب جديد، دخول، كلمة غلط، نسيت كلمة السر، وGoogle', () async {
    final acc = Accounts(be(), MapStore());
    final mail = 'user${DateTime.now().microsecondsSinceEpoch}@example.com';
    final a = await acc.register(mail, 'كلمة سر طويلة 1', name: 'مستخدم', confirm: 'كلمة سر طويلة 1');
    expect(a.uid, isNotEmpty);
    await expectLater(acc.register(mail, 'كلمة سر طويلة 1'), throwsA(isA<AccountError>().having((e) => e.message, 'm', contains('مسبقاً'))));
    await acc.signOut(a.uid);
    await expectLater(acc.signIn(mail, 'غلط غلط غلط'), throwsA(isA<AccountError>()));
    expect((await acc.signIn(mail, 'كلمة سر طويلة 1')).uid, a.uid);
    // الاسم يُحفظ مع الحساب ويرجع من جهاز آخر، وتغيير كلمة السر يحتاج الحالية
    await acc.rename(a.uid, 'سعد حسن');
    final phone2 = Accounts(be(), MapStore());
    expect((await phone2.signIn(mail, 'كلمة سر طويلة 1')).name, 'سعد حسن');
    await expectLater(acc.changePassword(a.uid, 'غلط غلط غلط', 'كلمة جديدة 22', 'كلمة جديدة 22'), throwsA(isA<AccountError>()));
    await acc.changePassword(a.uid, 'كلمة سر طويلة 1', 'كلمة جديدة 22', 'كلمة جديدة 22');
    await expectLater(phone2.signIn(mail, 'كلمة سر طويلة 1'), throwsA(isA<AccountError>()), reason: 'القديمة توقفت');
    expect((await phone2.signIn(mail, 'كلمة جديدة 22')).uid, a.uid);
    await acc.changePassword(a.uid, 'كلمة جديدة 22', 'كلمة سر طويلة 1', 'كلمة سر طويلة 1');
    await acc.resetPassword(mail); // رابط تغيير الكلمة (المحاكي يسجله)
    await acc.resetPassword('nobody-${DateTime.now().microsecondsSinceEpoch}@example.com'); // ما ينكشف
    // Google: المحاكي يقبل هوية وهمية
    final idToken = jsonEncode({'sub': 'g-${DateTime.now().microsecondsSinceEpoch}', 'email': 'g$mail', 'email_verified': true});
    final g = await acc.signInGoogle(idToken);
    expect(g.provider, 'google');
    expect(g.email, 'g$mail');
    expect(acc.all.length, 2);
  }, skip: on ? false : 'بدون محاكي Firebase', timeout: const Timeout(Duration(minutes: 2)));
}
