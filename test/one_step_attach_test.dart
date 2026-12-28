import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:nexa/features/archive/folder_screen.dart';
import 'package:nexa/features/common/pick_files.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// كتاب ويه مرفقاته بخطوة وحدة: يأشّر على الصور كلها مرة وحدة، أول وحدة = الأصل ⭐،
/// يكدر يغيّر الأصل بضغطة، والكتاب ينحفظ بصوره بالترتيب الصحيح. وصورة وحدة = بدون أي شاشة إضافية. بيانات وهمية.
void main() {
  late Directory tmp;
  final sep = Platform.pathSeparator;
  final picks = <List<String>>[];
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('one_step');
    for (final ch in ['plugins.flutter.io/path_provider', 'plugins.flutter.io/path_provider_windows']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(ch), (call) async => tmp.path);
    }
    SharedPreferences.setMockInitialValues({});
    picks.clear();
    debugPickFiles = (title) async => picks.isEmpty ? null : picks.removeAt(0);
  });
  tearDown(() {
    debugPickFiles = null;
    ArchiveCtx.close();
  });

  Future<void> frames(WidgetTester t, [int n = 3]) async {
    for (var i = 0; i < n; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await t.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> until(WidgetTester t, bool Function() ok, String what) async {
    for (var i = 0; i < 900 && !ok(); i++) {
      await frames(t, 1);
    }
    expect(ok(), isTrue, reason: what);
  }

  bool has(Finder f) => f.evaluate().isNotEmpty;

  String page(String n, int c) {
    final im = img.Image(width: 200, height: 280);
    img.fill(im, color: img.ColorRgb8(c, 200 - c, 90));
    return (File('${tmp.path}$sep$n.png')..writeAsBytesSync(img.encodePng(im))).path;
  }

  testWidgets('٣ صور مرة وحدة: الأولى الأصل ⭐، تغيير الأصل بضغطة، وصورة وحدة مباشرة', (t) async {
    t.view.physicalSize = const Size(412, 915);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    late ArchiveCtx c;
    late ArchiveFolder f;
    await t.runAsync(() async {
      c = await ArchiveCtx.open('${tmp.path}${sep}الأرشفة والترحيل');
      final s = c.store;
      f = s.addFolder(s.addSection(s.addYear(2026).id, 'الإدارة').id, 'التعاميم', '45/2');
      await c.commit(registers: [f]);
    });
    await t.pumpWidget(MaterialApp(home: FolderScreen(ctx: c, folder: f)));
    await frames(t);
    final a = page('a', 10), b = page('b', 80), cc = page('c', 160);
    // ١) ثلاث صور مرة وحدة
    picks.add([a, b, cc]);
    await t.tap(find.byKey(const Key('archive_add_in')));
    await frames(t, 6);
    await t.tap(find.byKey(const Key('archive_src_single')));
    await until(t, () => has(find.byKey(const Key('group_original_badge'))), 'شاشة الأصل والمرفقات');
    await frames(t, 12); // انتقال الشاشة يخلص
    expect(find.text('⭐ الأصل'), findsOneWidget);
    expect(find.text('مرفق 2'), findsOneWidget);
    expect(find.text('حفظ الكتاب ومرفقاته'), findsOneWidget);
    // الأصل الصحيح هو الثالثة: ضغطة وحدة عليها
    await t.ensureVisible(find.byKey(const Key('group_page_2')));
    await frames(t, 2);
    await t.tap(find.byKey(const Key('group_page_2')));
    await frames(t, 4);
    await t.tap(find.byKey(const Key('group_ok')));
    await until(t, () => c.store.docs.length == 1 && !has(find.byType(LinearProgressIndicator)), 'الكتاب انضاف');
    final d = c.store.docs.single;
    expect(d.pages.length, 3, reason: 'كتاب واحد بثلاث صور');
    final got = await t.runAsync(() async => [for (final p in d.pages) await c.store.pageBytes(p)]);
    expect(got, [File(cc).readAsBytesSync(), File(a).readAsBytesSync(), File(b).readAsBytesSync()],
        reason: 'الأصل الي اختاره أول، والمرفقات بنفس ترتيب الاختيار');
    // ٢) صورة وحدة: بدون أي شاشة إضافية
    picks.add([page('d', 220)]);
    await t.tap(find.byKey(const Key('archive_add_out')));
    await frames(t, 6);
    await t.tap(find.byKey(const Key('archive_src_single')));
    await until(t, () => c.store.docs.length == 2 && !has(find.byType(LinearProgressIndicator)), 'الكتاب الثاني انضاف');
    expect(has(find.byKey(const Key('group_original_badge'))), isFalse);
    expect(c.store.docs.last.pages.length, 1);
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(seconds: 1));
    }
  });
}
