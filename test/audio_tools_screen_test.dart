import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/features/audio_tools/audio_tools_screen.dart';

Widget _app(Widget w) => MaterialApp(home: Directionality(textDirection: TextDirection.rtl, child: w));

void main() {
  testWidgets('قسم الصوت: كل الأدوات الأربع عشرة موجودة مع شرح لكل أداة', (t) async {
    t.view.physicalSize = const Size(1200, 3000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(_app(const AudioToolsScreen()));
    expect(audioTools.length, 14);
    for (final a in audioTools) {
      expect(find.byKey(Key('audtool_${a.id}')), findsOneWidget, reason: a.title);
      expect(find.text(a.title), findsOneWidget);
      expect(find.text(a.help), findsOneWidget, reason: 'شرح «${a.title}»');
    }
    expect(audioTools.map((a) => a.id).toSet().length, 14);
  });

  testWidgets('النص إلى صوت: بلا نص تظهر رسالة ولا يحدث شيء', (t) async {
    await t.pumpWidget(_app(const Scaffold(body: TtsScreen())));
    await t.tap(find.byKey(const Key('tts_go')));
    await t.pump();
    expect(find.text('اكتب النص أولاً'), findsOneWidget);
  });
}
