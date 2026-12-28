import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:nexa/features/archive/archive_screen.dart';
import 'package:nexa/features/archive/folder_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'screens_test.dart' show loadFonts;

/// الأرشفة بالحاسبة (لابتوب ١٣٦٦×٧٦٨): لوحة الأقسام بالجنب والأضابير شبكة تملي العرض،
/// القسم ينفتح بضغطة، البحث يلگى من كل الأقسام، والاضبارة تنفتح. بدون أي تداخل أو خروج عن الشاشة. بيانات وهمية.
void main() {
  late Directory docs;
  final key = GlobalKey();
  setUpAll(loadFonts);
  setUp(() {
    docs = Directory.systemTemp.createTempSync('archive_wide');
    for (final ch in ['plugins.flutter.io/path_provider', 'plugins.flutter.io/path_provider_windows']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(ch), (call) async => docs.path);
    }
  });
  tearDown(ArchiveCtx.close);

  Future<void> until(WidgetTester t, bool Function() ok, {int max = 1500}) async {
    for (var i = 0; i < max && !ok(); i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await t.pump(const Duration(milliseconds: 40));
    }
  }

  Future<void> shot(WidgetTester t, String name) async {
    final rb = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await t.runAsync(() => rb.toImage(pixelRatio: 1.0));
    final bytes = await t.runAsync(() => image!.toByteData(format: ui.ImageByteFormat.png));
    final out = Directory('build/test_out/archive')..createSync(recursive: true);
    File('${out.path}/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  }

  testWidgets('الأرشفة بشاشة الحاسبة: أقسام بالجنب وشبكة أضابير', timeout: const Timeout(Duration(minutes: 3)), (t) async {
    t.view.physicalSize = const Size(1366, 768);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    void step(String m) => debugPrint('archive_wide: $m');
    final root = '${docs.path}${Platform.pathSeparator}الأرشفة والترحيل';
    await t.runAsync(() async {
      final s = await ArchiveStore.open(Directory(root));
      final y = s.addYear(2026);
      final a = s.addSection(y.id, 'القسم التجريبي الأول');
      final b = s.addSection(y.id, 'القسم التجريبي الثاني');
      for (var i = 1; i <= 14; i++) {
        s.addFolder(a.id, 'اضبارة تجريبية رقم $i', '1/$i');
      }
      s.addFolder(b.id, 'اضبارة القسم الثاني', '2/1');
      final f = s.foldersOf(a.id).first;
      final d = await s.addDoc(f, DocKind.outgoing, const [], number: '7', date: '2026/12/01', subject: 'كتاب تجريبي', unit: 'و');
      s.approve(d);
      await s.save();
    });
    SharedPreferences.setMockInitialValues({'archive_root': root});
    await t.pumpWidget(RepaintBoundary(key: key, child: const MaterialApp(home: Directionality(textDirection: TextDirection.rtl, child: ArchiveScreen()))));
    step('pump');
    await until(t, () => find.byKey(const Key('archive_year_2026')).evaluate().isNotEmpty);
    step('opened ${find.byKey(const Key("archive_year_2026")).evaluate().length}: ${[for (final e in find.byType(Text).evaluate()) (e.widget as Text).data ?? ''].join(' | ')}');
    await until(t, () => find.byKey(const Key('archive_folder_1/14')).evaluate().isNotEmpty);
    expect(find.byKey(const Key('archive_section_القسم التجريبي الأول')), findsOneWidget, reason: 'لوحة الأقسام');
    expect(find.byKey(const Key('archive_folder_1/1')), findsOneWidget, reason: 'أول قسم مفتوح');
    expect(find.byKey(const Key('archive_folder_2/1')), findsNothing);
    // بطاقات الأضابير بأكثر من عمود
    final y1 = t.getTopLeft(find.byKey(const Key('archive_folder_1/1'))).dy;
    final y2 = t.getTopLeft(find.byKey(const Key('archive_folder_1/2'))).dy;
    expect(y1, y2, reason: 'بنفس السطر');
    step('shot1');
    await shot(t, 'laptop_archive_sections');
    step('shot1 done');
    // القسم الثاني بضغطة
    await t.tap(find.byKey(const Key('archive_section_القسم التجريبي الثاني')));
    await until(t, () => find.byKey(const Key('archive_folder_2/1')).evaluate().isNotEmpty);
    expect(find.byKey(const Key('archive_folder_1/1')), findsNothing);
    // البحث من كل الأقسام
    await t.enterText(find.byKey(const Key('archive_search')), 'تجريبية رقم 1');
    await until(t, () => find.byKey(const Key('archive_folder_1/1')).evaluate().isNotEmpty);
    expect(find.byKey(const Key('archive_folder_1/10')), findsOneWidget);
    await shot(t, 'laptop_archive_search');
    await t.enterText(find.byKey(const Key('archive_search')), '');
    await until(t, () => find.byKey(const Key('archive_folder_2/1')).evaluate().isNotEmpty);
    // الاضبارة تنفتح
    step('open folder');
    await t.tap(find.byKey(const Key('archive_folder_2/1')));
    await until(t, () => find.byType(FolderScreen).evaluate().isNotEmpty);
    expect(find.byType(FolderScreen), findsOneWidget);
    await until(t, () => false, max: 10);
    step('shot3');
    await shot(t, 'laptop_archive_folder');
    expect(t.takeException(), isNull, reason: 'بدون أخطاء رسم أو خروج عن الشاشة');
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(seconds: 1));
    }
  });
}
