import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:nexa/features/archive/archive_versions_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// محاكاة من الشاشة: وحدة انمسحت من المرجع وكتاب انحذف نهائياً ← «النسخ اليومية» ← نسخة أمس ←
/// «رجّع الناقص» ← الوحدة والكتاب (ويه صورته) يرجعون، والموجود ما يتغير. بيانات وهمية.
void main() {
  late Directory tmp;
  final sep = Platform.pathSeparator;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('versions');
    for (final ch in ['plugins.flutter.io/path_provider', 'plugins.flutter.io/path_provider_windows']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(ch), (call) async => tmp.path);
    }
    ArchiveCtx.mirrorBaseOverride = Directory('${tmp.path}${sep}mirror');
    SharedPreferences.setMockInitialValues({});
  });
  tearDown(() {
    ArchiveCtx.close();
    ArchiveCtx.mirrorBaseOverride = null;
  });

  Future<void> until(WidgetTester t, bool Function() ok, {int max = 200}) async {
    for (var i = 0; i < max && !ok(); i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('حذف نهائي + وحدة من المرجع ← نسخة أمس ← رجّع الناقص: يرجعون ويه الصورة', (t) async {
    t.view.physicalSize = const Size(412, 915);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final yesterday = DateTime.now().subtract(const Duration(days: 1));
    late ArchiveCtx c;
    late ArchiveDoc d, keep;
    await t.runAsync(() async {
      c = await ArchiveCtx.open('${tmp.path}${sep}الأرشفة والترحيل');
      final s = c.store;
      final f = s.addFolder(s.addSection(s.addYear(2026).id, 'الإدارة').id, 'التعاميم', '45/2');
      s.addUnit('الكتيبة التجريبية', ['ك ت']);
      final p = File('${tmp.path}${sep}p.jpg')..writeAsBytesSync([6, 6, 6]);
      d = await s.addDoc(f, DocKind.incoming, [p, p], number: '812', date: '2026/12/01', subject: 'كتاب ينحذف', unit: 'الكتيبة التجريبية');
      keep = await s.addDoc(f, DocKind.incoming, [p], number: '813', date: '2026/12/02', subject: 'كتاب يبقى', unit: 'الكتيبة التجريبية');
      s.approve(d);
      s.approve(keep);
      await c.commit(registers: [f]);
      await c.mirror.now();
      await c.mirror.sync(now: yesterday); // نسخة أمس
      // اليوم: الوحدة انمسحت من المرجع، والكتاب انحذف وبعدين حذف نهائي
      s.units.clear();
      s.trash(d);
      await c.commit(registers: [f]);
      await c.mirror.now();
      await s.purge(only: d);
      await c.commit(registers: [f]);
      await c.mirror.now();
      keep.subject = 'كتاب يبقى (تعدّل اليوم)';
      await c.commit(registers: [f]);
      await c.mirror.now();
      // الشاشة تقرا من النسخة؛ التزامن بالخلفية يوقف هنا (مؤقتاته ما تبقى شغالة بالاختبار)
      await c.mirror.stop();
    });
    expect(c.store.docs.map((x) => x.id), [keep.id]);
    await t.pumpWidget(MaterialApp(home: ArchiveVersionsScreen(ctx: c)));
    await t.pumpAndSettle();
    final key = Key('version_${yesterday.toIso8601String().substring(0, 10)}');
    expect(find.byKey(key), findsOneWidget);
    await t.tap(find.byKey(key));
    await until(t, () => find.byKey(const Key('version_restore')).evaluate().isNotEmpty);
    expect(find.textContaining('1 وحدة في المرجع'), findsOneWidget);
    expect(find.textContaining('وثيقة واحدة'), findsOneWidget);
    await t.tap(find.byKey(const Key('version_restore')));
    await until(t, () => find.textContaining('رجع من نسخة').evaluate().isNotEmpty);
    final s = c.store;
    final back = s.docs.firstWhere((x) => x.id == d.id);
    expect(back.status, DocStatus.approved);
    expect(back.pages.length, 2);
    await t.runAsync(() async {
      for (final p in back.pages) {
        expect(await s.pageBytes(p), [6, 6, 6], reason: 'الصورة رجعت من نسخة نيكسا: $p');
      }
    });
    expect(s.units.map((u) => u.name), ['الكتيبة التجريبية']);
    expect(s.docs.firstWhere((x) => x.id == keep.id).subject, 'كتاب يبقى (تعدّل اليوم)', reason: 'الأحدث ما يرجع للأقدم');
    ScaffoldMessenger.of(t.element(find.byType(Scaffold).first)).clearSnackBars();
    await t.pumpAndSettle();
  });
}
