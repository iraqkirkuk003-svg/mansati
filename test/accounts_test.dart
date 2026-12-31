import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/account/accounts.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_sync.dart';
import 'package:nexa/core/license/backend.dart';
import 'package:nexa/features/account/account_screen.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_license.dart' show MapStore;

/// خادم حسابات وهمي (مثل Firebase Auth): إيميل وكلمة سر، وGoogle، و«نسيت كلمة السر».
class FakeAccounts implements AccountBackend {
  final users = <String, (String, String)>{}; // email ← (uid, password)
  final resets = <String>[];
  final names = <String, String>{}; // uid ← الاسم المحفوظ على النت
  bool offline = false;
  var _n = 0;

  void _net() {
    if (offline) throw OfflineError();
  }

  @override
  Future<AuthSession> signUpEmail(String email, String password) async {
    _net();
    if (users.containsKey(email)) throw DeniedError('لهذا البريد الإلكتروني حساب مسبقاً: سجّل الدخول، أو اختر «نسيت كلمة السر»');
    final uid = 'u${_n++}';
    users[email] = (uid, password);
    return AuthSession('t', 'r$uid', uid);
  }

  @override
  Future<AuthSession> signIn(String email, String password) async {
    _net();
    final u = users[email];
    if (u == null || u.$2 != password) throw DeniedError('البريد الإلكتروني أو كلمة المرور خاطئة');
    return AuthSession('t${u.$1}', 'r${u.$1}', u.$1, name: names[u.$1] ?? '');
  }

  @override
  Future<AuthSession> refresh(String refreshToken) async {
    _net();
    final uid = refreshToken.substring(1);
    return AuthSession('t$uid', refreshToken, uid);
  }

  @override
  Future<AuthSession> changePassword(String idToken, String newPassword) async {
    _net();
    final uid = idToken.substring(1);
    final e = users.entries.firstWhere((x) => x.value.$1 == uid).key;
    users[e] = (uid, newPassword);
    return AuthSession('t$uid', 'r$uid', uid);
  }

  @override
  Future<void> setDisplayName(String idToken, String name) async {
    _net();
    names[idToken.substring(1)] = name;
  }

  @override
  Future<void> sendPasswordReset(String email) async {
    _net();
    if (!users.containsKey(email)) throw DeniedError('البريد الإلكتروني أو كلمة المرور خاطئة');
    resets.add(email);
  }

  @override
  Future<(AuthSession, String)> signInGoogle(String idToken) async {
    _net();
    final email = idToken.replaceFirst('google:', '');
    final u = users.putIfAbsent(email, () => ('g${_n++}', ''));
    return (AuthSession('t', 'r${u.$1}', u.$1), email);
  }
}

void main() {
  test('الاسم من داخل رمز الدخول إذا لم يصل وحده، ورمز تالف لا يوقف الدخول', () {
    final body = base64Url.encode(utf8.encode(jsonEncode({'name': 'سعد حسن', 'user_id': 'u1'}))).replaceAll('=', '');
    expect(FirebaseBackend.nameInToken('h.$body.s'), 'سعد حسن');
    expect(FirebaseBackend.nameInToken('h.${base64Url.encode(utf8.encode('{}'))}.s'), '');
    expect(FirebaseBackend.nameInToken('تالف'), '');
  });

  test('الحسابات: حساب جديد، دخول، Google، نسيت كلمة السر، حسابين بالجهاز، تبديل، وخروج', () async {
    final be = FakeAccounts();
    final acc = Accounts(be, MapStore());
    expect(acc.active, isNull);
    // التحقق قبل ما يروح للسيرفر
    await expectLater(acc.register('مو إيميل', '12345678'), throwsA(isA<AccountError>().having((e) => e.message, 'm', contains('البريد الإلكتروني'))));
    await expectLater(acc.register('a@x.com', 'قصيرة'), throwsA(isA<AccountError>().having((e) => e.message, 'm', contains('8'))));
    await expectLater(acc.register('a@x.com', '12345678', confirm: '1234567x'), throwsA(isA<AccountError>().having((e) => e.message, 'm', contains('غير متطابقتين'))));
    final a = await acc.register(' A@X.com ', '12345678', name: 'عباس', confirm: '12345678');
    expect(a.email, 'a@x.com', reason: 'الإيميل ينكتب صغير وبدون فراغات');
    expect(acc.active?.uid, a.uid);
    expect(acc.active?.label, 'عباس');
    await expectLater(acc.register('a@x.com', '12345678'), throwsA(isA<AccountError>().having((e) => e.message, 'm', contains('مسبقاً'))));
    // دخول
    await acc.signOut(a.uid);
    expect(acc.active, isNull);
    await expectLater(acc.signIn('a@x.com', 'غلط'), throwsA(isA<AccountError>().having((e) => e.message, 'm', contains('خاطئة'))));
    final a2 = await acc.signIn('a@x.com', '12345678');
    expect(a2.uid, a.uid, reason: 'نفس الحساب يرجع لنفس الأرشيف');
    // نسيت كلمة السر: يوصل للإيميل، وإيميل ما إله حساب ما ينكشف
    await acc.resetPassword('A@x.com');
    expect(be.resets, ['a@x.com']);
    await acc.resetPassword('nobody@x.com');
    await expectLater(acc.resetPassword('غلط'), throwsA(isA<AccountError>()));
    // حساب ثاني بGoogle، وثالث ما يصير
    final g = await acc.signInGoogle('google:b@gmail.com');
    expect(g.provider, 'google');
    expect(acc.all.length, 2);
    expect(acc.active?.uid, g.uid);
    await be.signUpEmail('c@x.com', '12345678');
    await expectLater(acc.signIn('c@x.com', '12345678'), throwsA(isA<AccountError>().having((e) => e.message, 'm', contains('2 حسابات'))));
    // نفس الحساب مرة ثانية ما يحسب جديد
    await acc.signIn('a@x.com', '12345678');
    expect(acc.all.length, 2);
    expect(acc.active?.uid, a.uid);
    await acc.switchTo(g.uid);
    expect(acc.active?.uid, g.uid);
    await acc.signOut(g.uid);
    expect(acc.active?.uid, a.uid, reason: 'الخروج من الشغّال يرجّع للثاني');
    // بدون نت: رسالة واضحة
    be.offline = true;
    await expectLater(acc.signIn('a@x.com', '12345678'), throwsA(isA<AccountError>().having((e) => e.message, 'm', contains('الإنترنت'))));
  });

  test('تغيير كلمة السر، والاسم يرجع مع الدخول من جهاز آخر', () async {
    final be = FakeAccounts();
    final acc = Accounts(be, MapStore());
    final a = await acc.register('a@x.com', '12345678', name: 'عباس');
    Matcher says(String m) => throwsA(isA<AccountError>().having((e) => e.message, 'm', contains(m)));
    await expectLater(acc.changePassword(a.uid, '', 'newpass99', 'newpass99'), says('الحالية'));
    await expectLater(acc.changePassword(a.uid, '12345678', 'short', 'short'), says('8'));
    await expectLater(acc.changePassword(a.uid, '12345678', 'newpass99', 'newpass98'), says('غير متطابقتين'));
    await expectLater(acc.changePassword(a.uid, '12345678', '12345678', '12345678'), says('نفسها'));
    await expectLater(acc.changePassword(a.uid, 'wrongpass', 'newpass99', 'newpass99'), says('الحالية غير صحيحة'));
    expect(be.users['a@x.com']!.$2, '12345678', reason: 'المحاولات الخاطئة لا تغيّر شيئاً');
    await acc.changePassword(a.uid, '12345678', 'newpass99', 'newpass99');
    expect(acc.active?.uid, a.uid, reason: 'يبقى داخلاً بعد التغيير');
    // جهاز آخر: الكلمة القديمة لا تعمل، والجديدة تعمل، والاسم يرجع
    final other = Accounts(be, MapStore());
    await expectLater(other.signIn('a@x.com', '12345678'), says('خاطئة'));
    expect((await other.signIn('a@x.com', 'newpass99')).name, 'عباس');
    await other.rename(a.uid, 'عباس محمد');
    expect(be.names[a.uid], 'عباس محمد');
    // حساب Google: كلمة السر من Google، وبدون نت رسالة واضحة، والاسم يتغير على الجهاز
    final g = await acc.signInGoogle('google:b@gmail.com');
    await expectLater(acc.changePassword(g.uid, 'x', 'newpass99', 'newpass99'), says('Google'));
    be.offline = true;
    await expectLater(acc.changePassword(a.uid, 'newpass99', 'another99', 'another99'), says('الإنترنت'));
    await acc.rename(a.uid, 'بدون نت');
    expect(acc.all.firstWhere((x) => x.uid == a.uid).name, 'بدون نت');
  });

  test('كل حساب أرشيفه: يتعلّم باسمه، أرشيف حساب ثاني ما ينفتح ولا يندمج، والقديم ينتقل لأول حساب', () async {
    final tmp = Directory.systemTemp.createTempSync('acc_arch');
    ArchiveCtx.mirrorBaseOverride = Directory('${tmp.path}/mirror');
    SharedPreferences.setMockInitialValues({});
    addTearDown(() {
      ArchiveCtx.close();
      ArchiveCtx.mirrorBaseOverride = null;
      ArchiveCtx.accountUid = null;
      ArchiveCtx.accountEmail = '';
    });
    final sep = Platform.pathSeparator;
    final root = '${tmp.path}${sep}الأرشفة والترحيل';
    // أرشيف قبل الحسابات
    ArchiveCtx.accountUid = null;
    var c = await ArchiveCtx.open(root);
    final s0 = c.store;
    final f = s0.addFolder(s0.addSection(s0.addYear(2026).id, 'الإدارة').id, 'التعاميم', '1/1');
    final d = await s0.addDoc(f, DocKind.incoming, const [], number: '5', date: '2026/12/01', subject: 'كتاب', unit: 'جهة');
    s0.approve(d);
    await c.commit(registers: [f]);
    await c.mirror.stop();
    ArchiveCtx.close();
    // أول حساب: يلگى الأرشيف القديم ويصير إله
    ArchiveCtx.accountUid = 'uidA';
    ArchiveCtx.accountEmail = 'a@x.com';
    expect(await ArchiveCtx.savedRoot(), root);
    c = await ArchiveCtx.open(root);
    expect(c.store.extra['ownerUid'], 'uidA');
    expect(c.store.docs.length, 1);
    final pkgA = await exportArchiveZip(c.store);
    await c.mirror.stop();
    ArchiveCtx.close();
    expect(await ArchiveCtx.archiveOwnerAt(root), 'uidA');
    // الحساب الثاني: ما يلگى أرشيف الأول، وإذا حاول يفتحه يرفض
    ArchiveCtx.accountUid = 'uidB';
    ArchiveCtx.accountEmail = 'b@x.com';
    expect(await ArchiveCtx.savedRoot(), isNull);
    expect(await ArchiveCtx.mineOrFree(root), isFalse);
    await expectLater(ArchiveCtx.open(root), throwsA(isA<StateError>().having((e) => e.message, 'm', contains('لحساب آخر'))));
    // أرشيفه الخاص، وحزمة الأول ما تندمج بيه
    final rootB = '$root - b';
    final cb = await ArchiveCtx.open(rootB);
    expect(cb.store.extra['ownerUid'], 'uidB');
    await expectLater(mergeArchiveZip(cb.store, pkgA), throwsA(isA<ForeignArchiveError>()));
    expect(cb.store.docs, isEmpty, reason: 'ولا كتاب انضاف من أرشيف الشخص الثاني');
    await cb.mirror.stop();
    ArchiveCtx.close();
    // رجوع للأول: مكانه محفوظ إله
    ArchiveCtx.accountUid = 'uidA';
    expect(await ArchiveCtx.savedRoot(), root);
    ArchiveCtx.accountUid = 'uidB';
    expect(await ArchiveCtx.savedRoot(), rootB);
    // العمل بدون حساب (البرنامج فيه حسابات): مشاريع الحسابات لا تُفتح إلا بالدخول، ومشروع بلا حساب يُفتح ثم يُربط بأول دخول
    ArchiveCtx.accountsOn = true;
    addTearDown(() => ArchiveCtx.accountsOn = false);
    ArchiveCtx.accountUid = null;
    expect((await ArchiveCtx.savedRoot(), await ArchiveCtx.mineOrFree(root)), (null, false));
    await expectLater(ArchiveCtx.open(root), throwsA(isA<StateError>().having((e) => e.message, 'm', contains('مربوط بحساب'))));
    final free = await ArchiveCtx.open('${tmp.path}${sep}بلا حساب');
    expect(free.store.extra['ownerUid'], isNull);
    expect(await ArchiveCtx.savedRoot(), endsWith('بلا حساب'));
    await free.mirror.stop();
    ArchiveCtx.close();
    ArchiveCtx.accountUid = 'uidC';
    expect(await ArchiveCtx.savedRoot(), endsWith('بلا حساب'), reason: 'أول دخول يأخذ المشروع الذي بلا حساب');
  });

  testWidgets('شاشة الحساب: غلط ← رسالة، نسيت كلمة السر ← رابط بالإيميل، حساب جديد ← يدخل', (t) async {
    final be = FakeAccounts();
    await be.signUpEmail('old@x.com', '12345678');
    final acc = Accounts(be, MapStore());
    var done = 0;
    await t.pumpWidget(MaterialApp(home: Scaffold(body: AccountForm(accounts: acc, onDone: () => done++))));
    await t.enterText(find.byKey(const Key('acc_email')), 'old@x.com');
    await t.enterText(find.byKey(const Key('acc_pass')), 'غلط غلط');
    await t.tap(find.byKey(const Key('acc_submit')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('acc_error')), findsOneWidget);
    expect(done, 0);
    await t.tap(find.byKey(const Key('acc_forgot')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('acc_info')), findsOneWidget);
    expect(be.resets, ['old@x.com']);
    await t.enterText(find.byKey(const Key('acc_pass')), '12345678');
    await t.tap(find.byKey(const Key('acc_submit')));
    await t.pumpAndSettle();
    expect(done, 1);
    expect(acc.active?.email, 'old@x.com');
    // حساب جديد
    await t.tap(find.text('حساب جديد'));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('acc_email')), 'new@x.com');
    await t.enterText(find.byKey(const Key('acc_pass')), 'abcdefgh');
    await t.enterText(find.byKey(const Key('acc_pass2')), 'abcdefgh');
    await t.ensureVisible(find.byKey(const Key('acc_submit')));
    await t.tap(find.byKey(const Key('acc_submit')));
    await t.pumpAndSettle();
    expect(done, 2);
    expect(acc.all.length, 2);
    expect(acc.active?.email, 'new@x.com');
  });
}
