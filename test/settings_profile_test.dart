import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/app_state.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:nexa/screens/settings_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'accounts_test.dart' show FakeAccounts;

double _top(WidgetTester t, String key) => t.getTopLeft(find.byKey(Key(key))).dy;

void main() {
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
    expect(find.text('ما مسجّل دخول'), findsOneWidget);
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
    expect(find.text('حساب نيكسا (إيميل وكلمة سر)'), findsOneWidget);

    // تعديل الاسم
    await t.tap(find.byKey(const Key('settings_rename')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('settings_rename_field')), 'عباس');
    await t.tap(find.byKey(const Key('settings_rename_ok')));
    await t.pumpAndSettle();
    expect(state.accounts!.active!.name, 'عباس');
    expect(find.descendant(of: find.byKey(const Key('settings_profile_name')), matching: find.text('عباس')), findsOneWidget);

    // المظهر يتغيّر من الأزرار الصغيرة
    await t.tap(find.byKey(const Key('appearance_dark')));
    await t.pumpAndSettle();
    expect(state.appearance, 'dark');

    // قائمة الحسابات تنفتح من البطاقة
    await t.tap(find.byKey(const Key('settings_accounts')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('acc_logout')), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
