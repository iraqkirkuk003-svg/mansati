import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/features/common/hint.dart';

/// البريد في بطاقة ضيقة (هاتف صغير وخط مكبّر): سطر واحد كامل لا ينكسر ولا يُقطع.
void main() {
  for (final scale in [1.0, 1.6]) {
    testWidgets('بريد طويل في بطاقة ضيقة، حجم الخط $scale', (t) async {
      const mail = 'someone.with.a.long.name797900@gmail.com';
      await t.pumpWidget(MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 280,
                  child: ListTile(
                    leading: const CircleAvatar(),
                    title: const Align(alignment: AlignmentDirectional.centerStart, child: EmailText(mail)),
                    trailing: TextButton(onPressed: () {}, child: const Text('خروج')),
                  ),
                ),
              ),
            ),
          ),
        ),
      ));
      final box = t.getRect(find.byType(EmailText)), text = t.getRect(find.text(mail));
      expect(t.takeException(), isNull);
      expect(text.width, lessThanOrEqualTo(box.width + 0.5), reason: 'كله ظاهر');
      expect(text.height, lessThan(20 * scale + 8), reason: 'سطر واحد');
    });
  }
}
