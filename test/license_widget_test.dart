import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/app_state.dart';
import 'package:nexa/core/license/license.dart';
import 'package:nexa/screens/activation_screen.dart';
import 'package:nexa/screens/developer_panel.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_license.dart';

void main() {
  const info = DeviceInfo(name: 'هاتف الاختبار', platform: 'android', model: 'm', version: '0.3.73');

  Widget app(AppState st) => AppScope(
        state: st,
        child: MaterialApp(
          home: Builder(builder: (c) => AppScope.of(c).ownerActivated ? const Text('نيكسا شغّال') : const ActivationScreen()),
        ),
      );

  testWidgets('شاشة التفعيل ويا السيرفر: كلمة غلط ثم صح، ولوحة المطور تبين بس للمطور', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final be = FakeBackend();
    // المطور يحدد الكلمة من جهازه
    final admin = License(be, MapStore(), info);
    await tester.runAsync(() async {
      expect(await admin.adminLogin('dev@example.com', 'سر المطور'), isNull);
      await admin.setPassword('كلمة الاختبار 1');
    });
    final st = AppState(prefs)..initLicense(info, backend: be);
    expect(st.ownerActivated, isFalse);
    await tester.pumpWidget(app(st));
    expect(find.byKey(const Key('owner_pass')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('owner_pass')), 'غلط');
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('owner_activate')));
      for (var i = 0; i < 100 && find.text('كلمة السر خاطئة').evaluate().isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await tester.pump();
      }
    });
    expect(find.text('كلمة السر خاطئة'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('owner_pass')), 'كلمة الاختبار 1');
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('owner_activate')));
      for (var i = 0; i < 100 && find.text('نيكسا شغّال').evaluate().isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await tester.pump();
      }
    });
    expect(find.text('نيكسا شغّال'), findsOneWidget);
    expect(st.license!.isAdmin, isFalse, reason: 'جهاز عادي: ما بيه لوحة المطور');

    // المطور يوقف الجهاز: أول ما يتأكد ينقفل
    await tester.runAsync(() async {
      final dev = (await admin.listDevices()).firstWhere((d) => d.name == 'هاتف الاختبار');
      await admin.setBlocked(dev.id, true);
      await st.recheckLicense(force: true);
    });
    await tester.pump();
    expect(find.text('نيكسا موقوف على هذا الجهاز'), findsOneWidget);
  });

  testWidgets('لوحة المطور: الأجهزة وكلمة السر', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final be = FakeBackend();
    final st = AppState(prefs)..initLicense(info, backend: be);
    await tester.runAsync(() async {
      expect(await st.license!.adminLogin('dev@example.com', 'سر المطور'), isNull);
      await License(be, MapStore(), const DeviceInfo(name: 'هاتف ثاني', platform: 'android', model: 'x', version: '1')).adminLogin('dev@example.com', 'سر المطور');
    });
    expect(st.license!.isAdmin, isTrue);
    await tester.pumpWidget(AppScope(state: st, child: const MaterialApp(home: DeveloperPanel())));
    await tester.runAsync(() async {
      for (var i = 0; i < 50 && find.textContaining('هاتف ثاني').evaluate().isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await tester.pump();
      }
    });
    expect(find.textContaining('هاتف الاختبار (هذا الجهاز)'), findsOneWidget);
    expect(find.textContaining('هاتف ثاني'), findsOneWidget);
    expect(find.textContaining('الأجهزة (2)'), findsOneWidget);
    expect(find.text('حدّد كلمة السر (غير محددة بعد)'), findsOneWidget);
  });
}
