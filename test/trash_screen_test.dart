import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:nexa/features/archive/reference_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// سلة المحذوفات من الشاشة: الاسترجاع (ضغطتين ورا بعض ما يسترجع مرتين، والتسلسل صح)،
/// والحذف النهائي بتأكيد (الكتاب وصورته يروحون، والباقي ما يتأثر). بيانات وهمية.
void main() {
  late Directory tmp;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('trash_screen');
    for (final ch in ['plugins.flutter.io/path_provider', 'plugins.flutter.io/path_provider_windows']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(ch), (call) async => tmp.path);
    }
    SharedPreferences.setMockInitialValues({});
  });
  tearDown(ArchiveCtx.close);

  Future<void> until(WidgetTester t, bool Function() ok, {int max = 200}) async {
    for (var i = 0; i < max && !ok(); i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('استرجاع وحذف نهائي من السلة', (t) async {
    t.view.physicalSize = const Size(412, 915);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    late ArchiveCtx c;
    late ArchiveDoc a, b, keep;
    late ArchiveFolder f;
    await t.runAsync(() async {
      c = await ArchiveCtx.open('${tmp.path}${Platform.pathSeparator}الأرشفة والترحيل');
      final s = c.store;
      f = s.addFolder(s.addSection(s.addYear(2026).id, 'الإدارة').id, 'التعاميم', '45/2');
      Future<ArchiveDoc> add(String n, int b) async {
        final p = File('${tmp.path}${Platform.pathSeparator}$n.jpg')..writeAsBytesSync([b, b]);
        final d = await s.addDoc(f, DocKind.outgoing, [p], number: n, date: '2026/12/01', subject: 'موضوع $n', unit: 'و');
        s.approve(d);
        return d;
      }

      a = await add('1', 1);
      keep = await add('2', 2);
      b = await add('3', 3);
      s.trash(a);
      s.trash(b);
      await c.commit(registers: [f]);
    });
    await t.pumpWidget(MaterialApp(home: TrashScreen(ctx: c)));
    await t.pump();
    expect(find.byKey(Key('trash_restore_${a.id}')), findsOneWidget);
    // ضغطتين ورا بعض على الاسترجاع
    await t.tap(find.byKey(Key('trash_restore_${a.id}')));
    await t.tap(find.byKey(Key('trash_restore_${a.id}')), warnIfMissed: false);
    await until(t, () => find.byKey(Key('trash_restore_${a.id}')).evaluate().isEmpty);
    final s = c.store;
    expect(a.isDeleted, isFalse);
    expect(s.approvedOf(f).map((d) => d.number), ['2', '1'], reason: 'رجع بآخر التسلسل مرة وحدة');
    // الحذف النهائي بتأكيد (بعد ما يخلص الاسترجاع: الأزرار ترجع تشتغل)
    IconButton purgeBtn() => t.widget<IconButton>(find.byKey(Key('trash_purge_${b.id}')));
    await until(t, () => purgeBtn().onPressed != null);
    expect(purgeBtn().onPressed, isNotNull, reason: 'الأزرار مقفولة وقت العملية بس');
    final ref = b.pages.single;
    await t.tap(find.byKey(Key('trash_purge_${b.id}')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('trash_purge_ok')));
    await until(t, () => find.text('السلة فارغة').evaluate().isNotEmpty && find.byType(LinearProgressIndicator).evaluate().isEmpty);
    expect(find.byType(LinearProgressIndicator), findsNothing, reason: 'الحذف خلص');
    expect(s.docs.contains(b), isFalse);
    expect(await t.runAsync(() => s.pageExists(ref)), isFalse, reason: 'صورته راحت');
    expect(await t.runAsync(() => s.pageBytes(keep.pages.single)), [2, 2], reason: 'الباقي ما تأثر');
    expect(await t.runAsync(() => s.pageBytes(a.pages.single)), [1, 1]);
    final again = await t.runAsync(() => ArchiveStore.open(s.root));
    expect(again!.docs.map((d) => d.number).toSet(), {'1', '2'});
  });
}
