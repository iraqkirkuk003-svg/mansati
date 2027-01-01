import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nexa/app_state.dart';
import 'package:nexa/core/account/avatar.dart';
import 'package:nexa/features/account/profile_screen.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:nexa/screens/settings_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'accounts_test.dart' show FakeAccounts;

double _top(WidgetTester t, String key) => t.getTopLeft(find.byKey(Key(key))).dy;

void main() {
  setUpAll(() {
    final tmp = Directory.systemTemp.createTempSync('nexa_prof');
    for (final ch in ['plugins.flutter.io/path_provider', 'plugins.flutter.io/path_provider_windows']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(ch), (call) async => tmp.path);
    }
  });
  testWidgets('الإعدادات: الحساب فوك، دخول من الإعدادات، تعديل الاسم، والمظهر تحت', (t) async {
    t.view.physicalSize = const Size(390, 3200);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    addTearDown(() {
      ArchiveCtx.accountUid = null;
      ArchiveCtx.accountEmail = '';
    });
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final be = FakeAccounts();
    await be.signUpEmail('abbas@x.com', '12345678');
    final state = AppState(prefs)..initAccounts(backend: be);

    await t.pumpWidget(AppScope(
      state: state,
      child: const MaterialApp(home: Directionality(textDirection: TextDirection.rtl, child: SettingsScreen())),
    ));
    await t.pumpAndSettle();

    // بدون دخول: بطاقة الحساب أول شي بالصفحة وبيها زر «دخول»
    expect(find.byKey(const Key('settings_profile')), findsOneWidget);
    expect(find.text('غير مسجّل الدخول'), findsOneWidget);
    expect(_top(t, 'settings_profile'), lessThan(_top(t, 'appearance_dark')));
    expect(_top(t, 'settings_drive'), lessThan(_top(t, 'appearance_dark')));
    expect(_top(t, 'open_history'), lessThan(_top(t, 'appearance_dark')));
    expect(_top(t, 'appearance_dark'), lessThan(_top(t, 'check_update')));

    // المستخدم العادي ما يشوف المطور ولا الذكاء الاصطناعي ولا أزرار التجربة
    expect(find.byKey(const Key('settings_dev_panel')), findsNothing);
    expect(find.text('الذكاء الاصطناعي'), findsNothing);
    expect(find.textContaining('جرّب'), findsNothing);

    // دخول من الإعدادات
    await t.tap(find.byKey(const Key('settings_login')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('acc_email')), 'abbas@x.com');
    await t.enterText(find.byKey(const Key('acc_pass')), '12345678');
    await t.tap(find.byKey(const Key('acc_submit')));
    await t.pumpAndSettle();
    expect(find.byType(SettingsScreen), findsOneWidget);
    expect(state.accounts!.active?.email, 'abbas@x.com');
    expect(ArchiveCtx.accountUid, state.accounts!.active!.uid, reason: 'الأرشيف صار باسم الحساب');
    expect(find.byKey(const Key('settings_profile_name')), findsOneWidget);

    // الملف الشخصي: كل ما يخص الحساب في مكان واحد
    await t.tap(find.byKey(const Key('settings_profile')));
    await t.pumpAndSettle();
    expect(find.byType(ProfileScreen), findsOneWidget);
    for (final k in const ['profile_photo', 'settings_rename', 'profile_password', 'profile_forgot', 'acc_add', 'acc_logout']) {
      expect(find.byKey(Key(k)), findsOneWidget, reason: k);
    }

    // تعديل الاسم
    await t.tap(find.byKey(const Key('settings_rename')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('settings_rename_field')), 'عباس');
    await t.tap(find.byKey(const Key('settings_rename_ok')));
    await t.pumpAndSettle();
    expect(state.accounts!.active!.name, 'عباس');
    expect(t.widget<Text>(find.byKey(const Key('profile_name'))).data, 'عباس');

    // كلمة السر: غلط ← رسالة، صح ← تتغير
    await t.tap(find.byKey(const Key('profile_password')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('pw_old')), 'wrongone');
    await t.enterText(find.byKey(const Key('pw_new')), 'newpass99');
    await t.enterText(find.byKey(const Key('pw_again')), 'newpass99');
    await t.tap(find.byKey(const Key('pw_ok')));
    await t.pumpAndSettle();
    expect(t.widget<Text>(find.byKey(const Key('pw_error'))).data, contains('الحالية غير صحيحة'));
    await t.enterText(find.byKey(const Key('pw_old')), '12345678');
    await t.tap(find.byKey(const Key('pw_ok')));
    await t.pumpAndSettle();
    expect(be.users['abbas@x.com']!.$2, 'newpass99');

    // الصورة: تظهر، تُحذف، والتراجع يعيدها
    // القرص يعمل على عدة خطوات، وكل خطوة تحتاج وقتاً حقيقياً ثم رسماً
    Future<void> io() async {
      for (var i = 0; i < 15; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await t.pump(const Duration(milliseconds: 50));
      }
      await t.pumpAndSettle();
    }

    final photo = img.encodeJpg(img.Image(width: 64, height: 64)..clear(img.ColorRgb8(10, 120, 200)));
    final uid = state.accounts!.active!.uid;
    await t.runAsync(() => AvatarStore.save(uid, photo));
    await t.pumpAndSettle();
    bool shown() => t.widgetList<CircleAvatar>(find.descendant(of: find.byKey(const Key('profile_photo')), matching: find.byType(CircleAvatar))).any((c) => c.backgroundImage != null);
    expect(shown(), isTrue);
    await t.tap(find.byKey(const Key('profile_photo')));
    await io();
    await t.tap(find.byKey(const Key('photo_remove')));
    await io();
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('danger_yes')));
    await io();
    expect(shown(), isFalse);
    await t.tap(find.text('تراجع'));
    await io();
    expect(shown(), isTrue, reason: 'التراجع عن حذف الصورة');

    await t.pageBack();
    await t.pumpAndSettle();
    expect(t.widget<Text>(find.byKey(const Key('settings_profile_name'))).data, 'عباس');

    // المظهر يتغيّر من الأزرار الصغيرة
    await t.tap(find.byKey(const Key('appearance_dark')));
    await t.pumpAndSettle();
    expect(state.appearance, 'dark');

    // تسجيل الخروج من الملف الشخصي: يرجع لشاشة الدخول وإنشاء الحساب
    await t.tap(find.byKey(const Key('settings_profile')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('acc_logout')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('acc_logout_ok')));
    await t.pumpAndSettle();
    expect(state.accounts!.active, isNull);
    expect(ArchiveCtx.accountUid, isNull);
    expect(find.byKey(const Key('profile_login')), findsOneWidget);
    await t.tap(find.byKey(const Key('profile_register')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('acc_pass2')), findsOneWidget, reason: 'يفتح على «حساب جديد» مباشرة');
    await t.enterText(find.byKey(const Key('acc_name')), 'سعد');
    await t.enterText(find.byKey(const Key('acc_email')), 'saad@x.com');
    await t.enterText(find.byKey(const Key('acc_pass')), 'saadpass1');
    await t.enterText(find.byKey(const Key('acc_pass2')), 'saadpass1');
    await t.tap(find.byKey(const Key('acc_submit')));
    await t.pumpAndSettle();
    expect(state.accounts!.active!.name, 'سعد');
    expect(t.widget<Text>(find.byKey(const Key('profile_name'))).data, 'سعد');
    expect(t.takeException(), isNull);
  });
}
