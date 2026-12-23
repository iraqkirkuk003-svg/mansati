import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_text.dart';
import 'package:nexa/features/archive/folder_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// عدة صور مختارة: كل وحدة أساسية (وثيقة) أو مرفق للي قبلها، بقرار المستخدم.
void main() {
  test('التقسيم: الأساسية تبدي وثيقة، والمرفق للي قبله، والأولى دائماً أساسية', () {
    expect(groupPages(['a', 'b', 'c', 'd'], [true, true, true, true]), [
      ['a'], ['b'], ['c'], ['d']
    ]);
    expect(groupPages(['a', 'b', 'c', 'd'], [true, false, true, false]), [
      ['a', 'b'], ['c', 'd']
    ]);
    expect(groupPages(['a', 'b'], [false, false]), [
      ['a', 'b']
    ]);
  });

  testWidgets('شاشة الأساسي والمرفق: الضغط يبدّل، وزر «كلها أساسية» يتذكر', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final dir = Directory.systemTemp.createTempSync('grp');
    final png = img.encodePng(img.Image(width: 20, height: 30));
    final files = [for (var i = 0; i < 3; i++) File('${dir.path}/p$i.png')..writeAsBytesSync(png)];
    List<List<File>>? result;
    await tester.pumpWidget(MaterialApp(
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Builder(
          builder: (ctx) => TextButton(
            onPressed: () async => result = await Navigator.push<List<List<File>>>(
                ctx, MaterialPageRoute(builder: (_) => GroupPagesScreen(groups: [files], kind: DocKind.outgoing))),
            child: const Text('go'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    expect(find.text('وثيقة 1 (أساسية)'), findsOneWidget);
    expect(find.text('مرفق 2 للوثيقة 1'), findsOneWidget, reason: 'الماسح/ملف واحد: الأولى أساسية والباقي مرفقات');
    await tester.tap(find.byKey(const Key('group_page_2')));
    await tester.pumpAndSettle();
    expect(find.text('وثيقة 2 (أساسية)'), findsOneWidget);
    await tester.tap(find.byKey(const Key('group_all_main')));
    await tester.pumpAndSettle();
    expect(find.text('وثيقة 3 (أساسية)'), findsOneWidget);
    expect((await SharedPreferences.getInstance()).getString('archive_group_mode'), 'all');
    await tester.tap(find.byKey(const Key('group_ok')));
    await tester.pumpAndSettle();
    expect(result!.length, 3);
  });
}
