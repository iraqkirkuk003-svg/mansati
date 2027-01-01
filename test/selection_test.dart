import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/file_store.dart';
import 'package:nexa/features/common/selection.dart';
import 'package:nexa/features/reader/reader_screen.dart';
import 'package:nexa/theme.dart';

/// التحديد المتعدد: ضغطة مطوّلة تحدد، الضغطة العادية تزيد/تشيل، تحديد الكل، والحذف بتأكيد
/// (ينحذف من نيكسا بس). وأسماء الحفظ بالمجلد ما تكتب فوك ملف موجود.
void main() {
  late Directory tmp;
  setUpAll(() {
    tmp = Directory.systemTemp.createTempSync('nexa_sel');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (call) async => tmp.path);
  });

  testWidgets('القارئ: تحديد عدة ملفات وحذفها', (tester) async {
    final store = (await tester.runAsync(() async {
      final s = await FileStore.instance();
      for (var i = 0; i < 4; i++) {
        await s.add('ملف $i.txt', Uint8List.fromList([65 + i]));
      }
      return s;
    }))!;
    expect(store.files.length, 4);
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.dark),
      builder: (c, w) => Directionality(textDirection: TextDirection.rtl, child: w!),
      home: const ReaderScreen(),
    ));
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
    final first = store.files.first, second = store.files[1];
    await tester.longPress(find.byKey(Key('reader_file_${first.id}')));
    await tester.pump();
    expect(find.text('محدد 1'), findsOneWidget);
    await tester.tap(find.byKey(Key('reader_file_${second.id}')));
    await tester.pump();
    expect(find.text('محدد 2'), findsOneWidget, reason: 'الضغطة العادية وقت التحديد تزيد');
    await tester.tap(find.byKey(Key('reader_file_${second.id}')));
    await tester.pump();
    expect(find.text('محدد 1'), findsOneWidget, reason: 'وتشيل');
    await tester.tap(find.byKey(const Key('sel_all')));
    await tester.pump();
    expect(find.text('محدد 4'), findsOneWidget);
    for (final k in ['sel_share', 'sel_delete', 'sel_more']) {
      expect(find.byKey(Key(k)), findsOneWidget, reason: k);
    }
    await tester.tap(find.byKey(const Key('sel_delete')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sel_delete_ok')));
    for (var i = 0; i < 200 && store.files.isNotEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
    for (var i = 0; i < 100 && find.text('محدد 4').evaluate().isNotEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pump();
    }
    expect(store.files, isEmpty);
    // التراجع يرجعها، ثم التحديد من الزر الظاهر، و«الكل» مرتين يلغي
    await tester.pump(const Duration(milliseconds: 800));
    await tester.tap(find.text('تراجع'));
    for (var i = 0; i < 200 && store.files.length < 4; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
    expect(store.files.length, 4);
    await tester.runAsync(() async => expect(await File(store.files.first.path).length(), 1));
    for (var i = 0; i < 100 && find.byKey(const Key('sel_start')).evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 30));
    }
    await tester.tap(find.byKey(const Key('sel_start')));
    await tester.pump();
    expect(find.text('اختر العناصر'), findsOneWidget);
    await tester.tap(find.byKey(const Key('sel_all')));
    await tester.pump();
    expect(find.text('محدد 4'), findsOneWidget);
    await tester.tap(find.byKey(const Key('sel_all')));
    await tester.pump();
    expect(find.text('اختر العناصر'), findsOneWidget);
    await tester.tap(find.byKey(const Key('sel_cancel')));
    await tester.pump();
    expect(find.text('القارئ'), findsOneWidget);
    expect(find.text('محدد 4'), findsNothing, reason: 'التحديد ينشال بعد الحذف');
  });

  test('الحفظ بمجلد: الاسم المكرر يصير «(2)» وما يكتب فوك الموجود', () {
    final d = Directory.systemTemp.createTempSync('nexa_dst');
    File('${d.path}/كشف.xlsx').writeAsStringSync('x');
    expect(uniquePath(d.path, 'كشف.xlsx'), '${d.path}${Platform.pathSeparator}كشف (2).xlsx');
    File('${d.path}/كشف (2).xlsx').writeAsStringSync('x');
    expect(uniquePath(d.path, 'كشف.xlsx'), '${d.path}${Platform.pathSeparator}كشف (3).xlsx');
    expect(uniquePath(d.path, 'a/b:c.pdf'), '${d.path}${Platform.pathSeparator}a b c.pdf');
  });
}
