import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:nexa/features/archive/doc_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// صادر بنفس رقم صادر ثاني بالسنة (قسم ثاني): تنبيه ← «مو مكررة» ← يسأل أي صادر (عادي/سري/…) ← يتعلّم،
/// والتنبيه يروح. وارد بنفس الرقم من نفس الجهة: «مو مكررة» ينحفظ. بيانات وهمية.
void main() {
  late Directory tmp;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('dup_series');
    for (final ch in ['plugins.flutter.io/path_provider', 'plugins.flutter.io/path_provider_windows']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(ch), (call) async => tmp.path);
    }
    SharedPreferences.setMockInitialValues({});
  });
  tearDown(ArchiveCtx.close);

  Future<void> frames(WidgetTester t, [int n = 4]) async {
    for (var i = 0; i < n; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await t.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> tapKey(WidgetTester t, String k) async {
    for (var i = 0; i < 100 && find.byKey(Key(k)).evaluate().isEmpty; i++) {
      await frames(t, 1);
    }
    await t.ensureVisible(find.byKey(Key(k)));
    await frames(t, 2);
    await t.tap(find.byKey(Key(k)));
    await frames(t, 6);
  }

  testWidgets('صادر مكرر الرقم ← أي صادر؟ ← سري', (t) async {
    t.view.physicalSize = const Size(412, 1400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    late ArchiveCtx c;
    late ArchiveDoc a, b, i1, i2;
    await t.runAsync(() async {
      c = await ArchiveCtx.open('${tmp.path}${Platform.pathSeparator}الأرشفة والترحيل');
      final s = c.store;
      final y = s.addYear(2026);
      final f1 = s.addFolder(s.addSection(y.id, 'الإدارة').id, 'التعاميم', '1/47');
      final f2 = s.addFolder(s.addSection(y.id, 'الشؤون').id, 'الأوامر', '2/3');
      a = await s.addDoc(f1, DocKind.outgoing, const [], number: '55', date: '2026/12/01', subject: 'كتابنا أ', unit: 'و');
      s.approve(a);
      b = await s.addDoc(f2, DocKind.outgoing, const [], number: '55', date: '2026/12/05', subject: 'كتابنا ب', unit: 'و');
      i1 = await s.addDoc(f1, DocKind.incoming, const [], number: '9', date: '2026/12/01', subject: 'كتابنا و١', unit: 'جهة أ');
      s.approve(i1);
      i2 = await s.addDoc(f2, DocKind.incoming, const [], number: '9', date: '2026/12/03', subject: 'كتابنا و٢', unit: 'جهة أ');
      await c.commit(registers: s.folders);
    });
    expect(c.store.duplicatesOf(b).single.reason, contains('الإدارة'));
    await t.pumpWidget(MaterialApp(home: DocScreen(ctx: c, doc: b)));
    await frames(t, 8);
    expect(find.textContaining('احتمال تكرار'), findsOneWidget);
    await tapKey(t, 'archive_dup_keep');
    expect(find.byKey(const Key('archive_series_ask')), findsOneWidget);
    await tapKey(t, 'archive_series_pick_1');
    // الحفظ (ملف حقيقي) يخلص بالخلفية: ننطيه وقت
    for (var i = 0; i < 100 && find.textContaining('احتمال تكرار').evaluate().isNotEmpty; i++) {
      await frames(t, 1);
    }
    expect(b.series, 'سري');
    expect(c.store.duplicatesOf(b), isEmpty);
    expect(find.textContaining('احتمال تكرار'), findsNothing);
    expect(c.store.extra['lastSeries'], 'سري', reason: 'يتعلّم');
    // الوارد من نفس الجهة بنفس الرقم
    await t.pumpWidget(MaterialApp(home: DocScreen(ctx: c, doc: i2)));
    await frames(t, 8);
    expect(find.textContaining('من الجهة نفسها'), findsOneWidget);
    await tapKey(t, 'archive_dup_keep');
    for (var i = 0; i < 100 && find.textContaining('من الجهة نفسها').evaluate().isNotEmpty; i++) {
      await frames(t, 1);
    }
    expect(find.byKey(const Key('archive_series_ask')), findsNothing, reason: 'الوارد ما يسأل سلسلة');
    expect(c.store.duplicatesOf(i2), isEmpty);
    final again = await t.runAsync(() => ArchiveStore.open(c.store.root));
    expect(again!.duplicatesOf(again.docs.firstWhere((x) => x.id == i2.id)), isEmpty, reason: 'ينحفظ');
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(seconds: 1));
    }
  });
}
