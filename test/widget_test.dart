import 'package:flutter_test/flutter_test.dart';
import 'package:mansati/app_state.dart';
import 'package:mansati/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('الشاشة الرئيسية تفتح بدون قفل', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(MansatiApp(state: AppState(prefs)));
    await tester.pumpAndSettle();
    expect(find.text('منصتي'), findsWidgets);
    expect(find.text('المدقق الذكي'), findsOneWidget);
  });
}
