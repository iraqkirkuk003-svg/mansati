import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/app_state.dart';
import 'package:nexa/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('الشاشة الرئيسية تفتح بدون قفل', (tester) async {
    SharedPreferences.setMockInitialValues({'onboarded': true});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(MansatiApp(state: AppState(prefs)));
    await tester.pumpAndSettle();
    expect(find.byTooltip('NEXA نيكسا'), findsWidgets);
    expect(find.text('ملفاتي'), findsOneWidget);
  });

  testWidgets('شاشة الترحيب أول مرة: 4 صفحات ثم الرئيسية، وما ترجع بعدها', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final state = AppState(prefs);
    await tester.pumpWidget(MansatiApp(state: state));
    await tester.pumpAndSettle();
    expect(find.text('أهلاً بك في نيكسا'), findsOneWidget);
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.byKey(const Key('onb_next')));
      await tester.pumpAndSettle();
    }
    expect(find.text('المستمسكات والأمان'), findsOneWidget);
    expect(find.text('ابدأ'), findsOneWidget);
    await tester.tap(find.byKey(const Key('onb_next')));
    await tester.pumpAndSettle();
    expect(find.text('ملفاتي'), findsOneWidget);
    expect(prefs.getBool('onboarded'), isTrue);
    expect(AppState(prefs).onboarded, isTrue);
  });

  testWidgets('شاشة الترحيب: زر التخطي', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(MansatiApp(state: AppState(prefs)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('onb_skip')));
    await tester.pumpAndSettle();
    expect(find.text('ملفاتي'), findsOneWidget);
  });
}
