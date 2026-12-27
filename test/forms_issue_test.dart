import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_excel.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:nexa/features/archive/forms_issue_banner.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// نموذج الترحيل مفتوح ببرنامج ثاني (مقفول): الحفظ ما يفشل، البيانات محفوظة، يطلع تنبيه،
/// و«إعادة» بعد ما ينسكر الملف تكتبه وتشيل التنبيه. بيانات وهمية.
void main() {
  late Directory tmp;
  final sep = Platform.pathSeparator;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('forms_issue');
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

  testWidgets('نموذج مقفول: تنبيه + البيانات محفوظة، و«إعادة» تكتبه', (t) async {
    late ArchiveCtx c;
    late ArchiveFolder f;
    late String reg;
    await t.runAsync(() async {
      c = await ArchiveCtx.open('${tmp.path}${sep}الأرشفة والترحيل');
      final s = c.store;
      f = s.addFolder(s.addSection(s.addYear(2026).id, 'الإدارة').id, 'التعاميم', '45/2');
      await c.commit(registers: [f]);
      reg = '${s.root.path}$sep${registerPath(s, f)}';
      // النموذج «مفتوح بإكسل»: مكانه محجوز (ما ينكتب فوقه)
      File(reg).deleteSync();
      Directory(reg).createSync();
      final p = File('${tmp.path}${sep}p.jpg')..writeAsBytesSync([1]);
      final d = await s.addDoc(f, DocKind.incoming, [p], number: '5', date: '2026/12/01', subject: 'م', unit: 'جهة');
      s.approve(d);
      await c.commit(registers: [f]); // ما يرمي خطأ
    });
    expect(c.unwritten.length, 1);
    final again = await t.runAsync(() => ArchiveStore.open(c.store.root));
    expect(again!.docs.single.status, DocStatus.approved, reason: 'البيانات انحفظت');
    await t.pumpWidget(MaterialApp(home: Scaffold(body: ListView(children: [FormsIssueBanner(ctx: c)]))));
    await t.pump();
    expect(find.byKey(const Key('archive_forms_issue')), findsOneWidget);
    expect(find.textContaining('التعاميم'), findsOneWidget);
    // الملف انسكر
    await t.runAsync(() async => Directory(reg).deleteSync());
    await t.tap(find.byKey(const Key('archive_forms_retry')));
    await until(t, () => find.byKey(const Key('archive_forms_issue')).evaluate().isEmpty);
    expect(find.byKey(const Key('archive_forms_issue')), findsNothing);
    expect(c.unwritten, isEmpty);
    expect(File(reg).existsSync(), isTrue);
    await until(t, () => find.text('انكتبت كل النماذج').evaluate().isNotEmpty, max: 20);
    ScaffoldMessenger.of(t.element(find.byType(Scaffold))).clearSnackBars();
    await t.pumpAndSettle();
  });
}
