import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/features/pdf_tools/pdf_tools_screen.dart';

void main() {
  testWidgets('قسم PDF: كل الأدوات بمجموعاتها مع شرح لكل أداة', (t) async {
    t.view.physicalSize = const Size(1300, 4200);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(const MaterialApp(home: Directionality(textDirection: TextDirection.rtl, child: PdfToolsScreen())));
    await t.pump();
    expect(t.takeException(), isNull);
    final all = [for (final (_, tools) in pdfToolGroups) ...tools];
    expect(all.length, 23);
    expect(all.map((x) => x.id).toSet().length, all.length, reason: 'لا تكرار');
    for (final (g, _) in pdfToolGroups) {
      expect(find.text(g), findsOneWidget);
    }
    for (final x in all) {
      expect(find.byKey(Key('pdftool_${x.id}')), findsOneWidget, reason: x.title);
      expect(find.text(x.help), findsOneWidget, reason: 'شرح «${x.title}»');
    }
  });
}
