import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_sync.dart';
import 'package:nexa/core/archive/archive_transfer.dart';
import 'package:nexa/core/archive/manual_doc.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:nexa/features/archive/archive_transfer_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// محاكاة النقل من الشاشة: جهاز جديد فارغ يستلم مجلد «الأرشفة والترحيل» المنسوخ بالكيبل،
/// وجهاز بيه أرشيف يستلم نسخة أحدث: تطلع المقارنة ← دمج. أسماء وهمية.
void main() {
  late Directory docs;
  setUp(() {
    docs = Directory.systemTemp.createTempSync('flow_docs');
    for (final ch in ['plugins.flutter.io/path_provider', 'plugins.flutter.io/path_provider_windows']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(ch), (call) async => docs.path);
    }
    SharedPreferences.setMockInitialValues({});
  });

  Future<void> until(WidgetTester t, bool Function() ok, {int max = 200}) async {
    for (var i = 0; i < max && !ok(); i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  bool has(Key k) => find.byKey(k).evaluate().isNotEmpty;

  /// أرشيف وهمي بمجلد [root]: سنة 2026، قسم، اضبارتين، و[n] وثيقة.
  Future<ArchiveStore> makeArchive(Directory root, int n, {String extraSubject = ''}) async {
    final s = await ArchiveStore.open(root);
    s.ownUnit = 'الفوج التجريبي الأول';
    final y = s.addYear(2026);
    final sec = s.addSection(y.id, 'الإدارة');
    final f = s.addFolder(sec.id, 'التعاميم', '45/2');
    s.addFolder(sec.id, 'الإجازات', '45/3');
    for (var i = 1; i <= n; i++) {
      await addManualDoc(s, f, DocKind.incoming, number: '${600 + i}', date: '2026/12/0$i', subject: 'كتاب تجريبي $i$extraSubject', unit: 'اللواء التجريبي');
    }
    await s.save();
    return s;
  }

  Widget host(Future<void> Function(BuildContext) onTap) => MaterialApp(
        home: Builder(
          builder: (c) => Scaffold(body: Center(child: FilledButton(key: const Key('go'), onPressed: () => onTap(c), child: const Text('نقل')))),
        ),
      );

  testWidgets('جهاز جديد فارغ: مجلد منسوخ بالكيبل ← يلگاه ← نقل ← ينفتح بالمكان الثابت وكامل', (t) async {
    t.view.physicalSize = const Size(412, 915);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    // المجلد المنسوخ من الجهاز القديم (بالمستندات)
    final copied = Directory('${docs.path}${Platform.pathSeparator}$archiveFolderName');
    await t.runAsync(() => makeArchive(copied, 3));
    final fixed = '${Directory.systemTemp.createTempSync('new_phone').path}${Platform.pathSeparator}$archiveFolderName';
    ArchiveCtx? got;
    await t.pumpWidget(host((c) async => got = await receiveArchive(c, fixedRoot: fixed)));

    await t.tap(find.byKey(const Key('go')));
    await t.pumpAndSettle();
    expect(find.text('نقل الأرشيف من جهاز آخر إلى هذا الجهاز'), findsOneWidget);
    await t.tap(find.byKey(const Key('move_in_folder')));
    await until(t, () => has(Key('move_in_found_${copied.absolute.path}')));
    await t.pumpAndSettle(); // القائمة تكمل طلعتها
    expect(find.textContaining('عُثر على'), findsOneWidget);
    await t.tap(find.byKey(Key('move_in_found_${copied.absolute.path}')));
    await until(t, () => has(const Key('move_in_go')));
    expect(find.textContaining('سيُنقل: سنة واحدة، قسم واحد، إضبارتان، 3 وثائق'), findsOneWidget);
    await t.tap(find.byKey(const Key('move_in_go')));
    await until(t, () => has(const Key('move_info_ok')), max: 1200);
    expect(find.textContaining('نُقل الأرشيف إلى هذا الجهاز ✅'), findsOneWidget);
    expect(find.textContaining('⚠'), findsNothing, reason: 'نفس عدد الوثائق');
    await t.tap(find.byKey(const Key('move_info_ok')));
    await until(t, () => got != null);
    final s = got!.store;
    expect(s.root.path, fixed, reason: 'بالمكان الثابت «الأرشفة والترحيل»');
    expect(s.docs.where((d) => !d.isDeleted).length, 3);
    expect(s.folders.length, 2);
    expect((await SharedPreferences.getInstance()).getString('archive_root'), fixed, reason: 'البرنامج يتذكر المكان الجديد');
    // النماذج انكتبت بالمكان الجديد
    final forms = Directory(fixed).listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.xlsx') && !f.path.contains('.nexa_archive'));
    expect(forms, isNotEmpty);
    expect(File('${copied.path}${Platform.pathSeparator}.nexa_archive${Platform.pathSeparator}archive.json').existsSync(), isTrue, reason: 'الأصل ما يتغير');
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(seconds: 1));
    }
  });

  testWidgets('جهاز بيه أرشيف: حزمة أحدث ← المقارنة تبين الجديد ← دمج ← كلشي بمكانه وماكو تكرار', (t) async {
    t.view.physicalSize = const Size(412, 1400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final hereRoot = Directory('${Directory.systemTemp.createTempSync('here').path}${Platform.pathSeparator}$archiveFolderName');
    final ctx = (await t.runAsync(() async {
      await makeArchive(hereRoot, 2);
      return ArchiveCtx.open(hereRoot.path);
    }))!;
    // الجهاز الثاني: نسخة من هذا + وثيقة جديدة، ومنسوخ بالكيبل للمستندات
    final copied = Directory('${docs.path}${Platform.pathSeparator}$archiveFolderName');
    await t.runAsync(() async {
      final o = await ArchiveStore.open(copied);
      await mergeArchiveZip(o, await exportArchiveZip(ctx.store));
      await addManualDoc(o, o.folders.firstWhere((f) => f.number == '45/3'), DocKind.outgoing, number: '777', date: '2026/12/09', subject: 'صادر من الجهاز الثاني');
      await o.save();
    });
    ArchiveCtx? got;
    await t.pumpWidget(host((c) async => got = await receiveArchive(c, current: ctx, fixedRoot: hereRoot.path)));
    await t.tap(find.byKey(const Key('go')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('move_in_folder')));
    await until(t, () => has(Key('move_in_found_${copied.absolute.path}')));
    await t.pumpAndSettle(); // القائمة تكمل طلعتها
    await t.tap(find.byKey(Key('move_in_found_${copied.absolute.path}')));
    await until(t, () => has(const Key('diff_merge')));
    // المقارنة
    expect(find.text('مقارنة الأرشيف'), findsOneWidget);
    expect(find.textContaining('1 سيُضاف'), findsWidgets, reason: 'وثيقة وحدة جديدة');
    expect(find.textContaining('صادرة'), findsWidgets);
    await t.tap(find.byKey(const Key('diff_filter_same')));
    await t.pump();
    expect(find.textContaining('مطابق'), findsWidgets);
    await t.tap(find.byKey(const Key('diff_merge')));
    await until(t, () => has(const Key('move_info_ok')), max: 1200);
    expect(find.textContaining('دُمج الأرشيف ✅'), findsOneWidget);
    await t.tap(find.byKey(const Key('move_info_ok')));
    await until(t, () => got != null);
    final s = got!.store;
    expect(s.root.path, hereRoot.path);
    expect(s.docs.where((d) => !d.isDeleted).map((d) => d.number).toSet(), {'601', '602', '777'});
    expect(s.docs.length, 3, reason: 'الوثيقتين القديمة ما تكررت');
    expect(s.folderOf(s.docs.firstWhere((d) => d.number == '777')).number, '45/3');
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(seconds: 1));
    }
  });

  testWidgets('المقارنة ← إلغاء: ما يتغير شي', (t) async {
    t.view.physicalSize = const Size(412, 1400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final hereRoot = Directory('${Directory.systemTemp.createTempSync('here2').path}${Platform.pathSeparator}$archiveFolderName');
    final ctx = (await t.runAsync(() async {
      await makeArchive(hereRoot, 1);
      return ArchiveCtx.open(hereRoot.path);
    }))!;
    final copied = Directory('${docs.path}${Platform.pathSeparator}$archiveFolderName');
    await t.runAsync(() => makeArchive(copied, 2, extraSubject: ' ثاني'));
    ArchiveCtx? got;
    var finished = false;
    await t.pumpWidget(host((c) async {
      got = await receiveArchive(c, current: ctx, fixedRoot: hereRoot.path);
      finished = true;
    }));
    await t.tap(find.byKey(const Key('go')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('move_in_folder')));
    await until(t, () => has(Key('move_in_found_${copied.absolute.path}')));
    await t.pumpAndSettle(); // القائمة تكمل طلعتها
    await t.tap(find.byKey(Key('move_in_found_${copied.absolute.path}')));
    await until(t, () => has(const Key('diff_cancel')));
    await t.tap(find.byKey(const Key('diff_cancel')));
    await until(t, () => finished);
    expect(got, isNull);
    expect(ctx.store.docs.length, 1, reason: 'ما تغيّر شي');
  });
}
