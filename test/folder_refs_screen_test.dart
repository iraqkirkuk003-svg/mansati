import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_text.dart';
import 'package:nexa/core/archive/folder_refs.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:nexa/features/archive/folder_refs_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// شاشة مراجعة الأضابير المقروءة: القسم لازم، الناقصة لازم تتصلّح أو ينشال تأشيرها، الحفظ،
/// وبعده «أضف» للسنة: الناقصة بس تنضاف والموجودة ما تتغير. أسماء وهمية.
void main() {
  late Directory tmp;
  setUpAll(() {
    tmp = Directory.systemTemp.createTempSync('refs_ui');
    for (final ch in ['plugins.flutter.io/path_provider', 'plugins.flutter.io/path_provider_windows']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(ch), (call) async => tmp.path);
    }
  });

  Future<void> until(WidgetTester t, bool Function() ok, {int max = 900}) async {
    for (var i = 0; i < max && !ok(); i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('مراجعة ← حفظ المرجع ← أضف للسنة', (t) async {
    SharedPreferences.setMockInitialValues({});
    final ctx = (await t.runAsync(() async {
      final root = Directory('${tmp.path}/أرشيف')..createSync(recursive: true);
      final s = await ArchiveStore.open(root);
      final y = s.addYear(2026);
      final sec = s.addSection(y.id, 'الإدارة');
      s.addFolder(sec.id, 'تعاميم قديمة', '45/2');
      await s.save();
      return ArchiveCtx.open(root.path);
    }))!;
    final s = ctx.store;

    await t.pumpWidget(MaterialApp(
      home: Builder(
        builder: (c) => Scaffold(
          body: Center(
            child: FilledButton(
              key: const Key('open'),
              onPressed: () => Navigator.push(
                c,
                MaterialPageRoute<void>(
                  builder: (_) => FolderRefsEditScreen(ctx: ctx, source: 'قائمة.xlsx', groups: [
                    ('', [
                      ParsedFolderRef('', FolderRef('التعاميم', '45/2')),
                      ParsedFolderRef('', FolderRef('الإجازات', '45/3')),
                      ParsedFolderRef('', FolderRef('الامتحانات', ''), note: 'لا يوجد رقم: اكتبه'),
                    ]),
                  ]),
                ),
              ),
              child: const Text('فتح'),
            ),
          ),
        ),
      ),
    ));
    await t.tap(find.byKey(const Key('open')));
    await t.pumpAndSettle();
    expect(find.text('⚠ لا يوجد رقم: اكتبه'), findsOneWidget);
    expect(find.text('حفظ المرجع (3 أضابير)'), findsOneWidget);

    // بلا قسم: ما ينحفظ
    await t.tap(find.byKey(const Key('refs_save')));
    await t.pump();
    expect(find.text('اكتب اسم القسم'), findsOneWidget);

    // القسم من الموجودة بضغطة، والي بلا رقم: ما ينحفظ لحد ما تشيل تأشيرها
    await t.tap(find.widgetWithText(ActionChip, 'الإدارة'));
    await t.pump();
    expect(find.widgetWithText(TextField, 'الإدارة'), findsOneWidget);
    await t.tap(find.byKey(const Key('refs_save')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('إضبارة بلا رقم: أكملها أو ألغِ تحديدها'), findsOneWidget, reason: 'التنبيه الجديد يطلع فوراً');
    expect(find.text('اكتب اسم القسم'), findsNothing);
    await t.tap(find.byKey(const Key('refs_on_0_2')));
    await t.pump();
    expect(find.text('حفظ المرجع (إضبارتان)'), findsOneWidget);

    await t.tap(find.byKey(const Key('refs_save')));
    // الرقم 45/2 موجود في المرجع باسم آخر: يرى الفرق ولا يُبدَّل بصمت
    await until(t, () => find.byKey(const Key('refs_take_go')).evaluate().isNotEmpty);
    expect(find.text('عندك: «تعاميم قديمة»'), findsOneWidget);
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const Key('refs_year_2026')));
    await t.tap(find.byKey(const Key('refs_year_2026')));
    await t.pump();
    await t.tap(find.byKey(const Key('refs_take_go')));
    await until(t, () => s.folders.length == 2 && find.byKey(const Key('open')).evaluate().isNotEmpty, max: 150);
    expect([for (final r in folderRefsFor(s, 'الادارة')) (r.name, westernDigits(r.number))], [('التعاميم', '45/2'), ('الإجازات', '45/3')]);
    final names = {for (final f in s.folders) numberKey(f.number): f.name};
    expect(names, {'45/2': 'التعاميم', '45/3': 'الإجازات'}, reason: 'اختار السنة: الاسم فيها تغيّر، والناقصة أُضيفت');
    // انحفظ بالأرشيف (يرجع بعد الفتح)
    final again = (await t.runAsync(() => ArchiveStore.open(Directory('${tmp.path}/أرشيف'))))!;
    expect(again.folders.length, 2);
    expect(folderRefsFor(again, 'الإدارة').length, 2);

    await t.pump(const Duration(milliseconds: 400));
    await until(t, () => find.byKey(const Key('open')).evaluate().isNotEmpty);
    expect(find.byKey(const Key('open')), findsOneWidget, reason: 'رجع بعد الحفظ');
  });
}
