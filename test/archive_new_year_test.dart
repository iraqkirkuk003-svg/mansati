import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/manual_doc.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:nexa/features/archive/archive_screen.dart';
import 'package:nexa/features/archive/doc_screen.dart';
import 'package:nexa/features/archive/folder_screen.dart' show routeAndApprove;
import 'package:nexa/features/archive/manual_doc_screen.dart';
import 'package:nexa/features/archive/new_year.dart';
import 'package:nexa/glass.dart';
import 'package:nexa/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'screens_test.dart' show loadFonts;

/// أول يوم في 2027 من الشاشة: زر السنة الجديدة، وكتاب 2027 لا يدخل سجل 2026 بلا سؤال، والنقل بين السنين. بيانات وهمية.
final _key = GlobalKey();

void main() {
  late Directory docs;
  setUpAll(loadFonts);
  setUp(() {
    docs = Directory.systemTemp.createTempSync('new_year');
    for (final ch in ['plugins.flutter.io/path_provider', 'plugins.flutter.io/path_provider_windows']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(ch), (_) async => docs.path);
    }
    SharedPreferences.setMockInitialValues({});
    archiveClock = () => DateTime(2027, 1, 1, 8);
  });
  tearDown(() {
    archiveClock = DateTime.now;
    ArchiveCtx.close();
  });

  Future<void> until(WidgetTester t, bool Function() ok, String why, {int max = 400}) async {
    final clock = Stopwatch()..start(); // جهاز الفحص البطيء يأخذ وقته: دقيقة على الأقل قبل الحكم
    for (var i = 0; (i < max || clock.elapsed < const Duration(seconds: 60)) && !ok(); i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await t.pump(const Duration(milliseconds: 60));
    }
    expect(ok(), isTrue, reason: 'ما صار: $why | ${[for (final e in find.byType(Text).evaluate()) (e.widget as Text).data].whereType<String>().join(' ‖ ')}');
    for (var i = 0; i < 6; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump(const Duration(milliseconds: 80));
    }
  }

  Finder k(String s) => find.byKey(Key(s));
  bool has(Finder f) => f.evaluate().isNotEmpty;

  Future<void> shot(WidgetTester t, String n) async {
    final im = await t.runAsync(() => (_key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage());
    final b = await t.runAsync(() => im!.toByteData(format: ui.ImageByteFormat.png));
    Directory('build/test_out/responsive').createSync(recursive: true);
    File('build/test_out/responsive/year_$n.png').writeAsBytesSync(b!.buffer.asUint8List());
  }

  Future<ArchiveCtx> make(WidgetTester t) async {
    late ArchiveCtx c;
    await t.runAsync(() async {
      c = await ArchiveCtx.open('${docs.path}${Platform.pathSeparator}الأرشفة والترحيل');
      final s = c.store..ownUnit = 'الفوج التجريبي';
      final y = s.addYear(2026), a = s.addSection(y.id, 'الإدارة'), b = s.addSection(y.id, 'التدريب');
      final f = s.addFolder(a.id, 'التعاميم', '45/2');
      s.addFolder(a.id, 'الإجازات', '46/1');
      s.addFolder(b.id, 'الدورات', '47/1');
      await addManualDoc(s, f, DocKind.outgoing, number: '1', date: '2026/01/03', subject: 'أول كتاب في 2026');
      await s.ensureFolders();
      await c.commit(registers: s.folders);
    });
    return c;
  }

  Widget host(Widget w, {Brightness b = Brightness.light}) => RepaintBoundary(
        key: _key,
        child: MaterialApp(
          theme: applyGlass(buildTheme(b, gold: true), 0.55, glassColors(dark: b == Brightness.dark, gold: true)),
          home: Directionality(textDirection: TextDirection.rtl, child: w),
        ),
      );

  for (final (tag, size) in [('phone', const Size(412, 915)), ('laptop', const Size(1366, 768))]) {
    testWidgets('زر «إنشاء سنة 2027» ينسخ الأقسام والأضابير بلا كتب، ثم يختفي ($tag)', (t) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final c = await make(t), s = c.store;
      await t.pumpWidget(host(const ArchiveScreen()));
      await until(t, () => has(k('new_year_banner')), 'تنبيه السنة الجديدة');
      await shot(t, '${tag}_banner');
      await t.tap(k('new_year_go'));
      await until(t, () => has(k('plan_go')), 'المعاينة');
      expect(s.years.length, 1, reason: 'لا شيء قبل الموافقة');
      await shot(t, '${tag}_plan');
      await t.tap(k('plan_go'));
      await until(t, () => s.years.any((y) => y.year == 2027) && s.foldersOfYear(s.years.first.id).length == 3 && !has(k('new_year_banner')) && !has(find.byType(CircularProgressIndicator)), 'إنشاء السنة');
      await until(t, () => s.folders.every((f) => Directory('${s.root.path}${Platform.pathSeparator}${s.folderPath(f)}').existsSync()) && !has(k('plan_go')) && !s.busy && c.unwritten.isEmpty, 'المجلدات');
      await shot(t, '${tag}_created');
      final y27 = s.years.firstWhere((y) => y.year == 2027), y26 = s.years.firstWhere((y) => y.year == 2026);
      expect({for (final f in s.foldersOfYear(y27.id)) '${s.sectionOf(f).name}/${f.name}/${f.number}'}, {for (final f in s.foldersOfYear(y26.id)) '${s.sectionOf(f).name}/${f.name}/${f.number}'});
      expect(s.docs.length, 1);
      for (final f in s.folders) {
        final d = Directory('${s.root.path}${Platform.pathSeparator}${s.folderPath(f)}');
        expect(d.listSync().whereType<File>().length, 2, reason: '${s.describe(f)}: نموذج الترحيل والواجهة');
      }
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 3));
    });
  }

  testWidgets('وثيقة مكتوبة بتاريخ 2027 وأنت في 2026: يسأل، ويحفظها في سنتها', (t) async {
    t.view.physicalSize = const Size(412, 1400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final c = await make(t), s = c.store;
    final y26 = s.years.single, f26 = s.folderByNumber(y26.id, '45/2')!;
    await t.pumpWidget(host(ManualDocScreen(ctx: c, yearId: y26.id, folder: f26, kind: DocKind.outgoing)));
    await t.pump(const Duration(milliseconds: 300));
    Future<void> fill() async {
      await t.enterText(k('manual_number'), '1');
      await t.enterText(k('manual_date'), '2027/1/2');
      await t.enterText(k('manual_subject'), 'أول كتاب في 2027');
      await t.pump(const Duration(milliseconds: 200));
    }

    // السنة غير موجودة بعد: لا يُعرض النقل، والرجوع لا يحفظ
    await fill();
    await t.tap(k('manual_save'));
    await until(t, () => has(k('later_year_dialog')), 'السؤال');
    expect(k('later_year_move'), findsNothing);
    await t.tap(k('later_year_back'));
    await until(t, () => !has(k('later_year_dialog')), 'رجوع');
    expect(s.docs.length, 1);
    // بعد إنشاء السنة
    late ArchiveFolder f27;
    await t.runAsync(() async {
      final y = s.addYear(2027);
      f27 = s.addFolder(s.addSection(y.id, 'الإدارة').id, 'التعاميم', '45/2');
      await s.ensureFolders();
      await c.commit(registers: [f27]);
    });
    await t.tap(k('manual_save'));
    await until(t, () => has(k('later_year_move')), 'السؤال مع النقل');
    await shot(t, 'manual_ask');
    await t.tap(k('later_year_move'));
    await until(t, () => s.docs.length == 2 && has(k('manual_result')), 'الحفظ في سنته');
    final d = s.docs.last;
    expect((d.folderId, d.status, d.date), (f27.id, DocStatus.approved, '2027/01/02'), reason: 'رقم 1 في 2027 ليس تكراراً لرقم 1 في 2026');
    expect(s.approvedOf(f26).length, 1);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('كتاب مصوّر بتاريخ 2027 في إضبارة 2026: يوقف، والاعتماد ينقله بصورته ومرفقه إلى سنته', (t) async {
    t.view.physicalSize = const Size(412, 915);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final c = await make(t), s = c.store, f26 = s.folderByNumber(s.years.single.id, '45/2')!;
    late ArchiveDoc d;
    late ArchiveFolder f27;
    late List<List<int>> raw;
    await t.runAsync(() async {
      final y = s.addYear(2027);
      f27 = s.addFolder(s.addSection(y.id, 'الإدارة').id, 'التعاميم', '45/2');
      final files = [for (final n in [10, 200]) File('${docs.path}/$n.jpg')..writeAsBytesSync(img.encodeJpg(img.Image(width: 80, height: 100)..clear(img.ColorRgb8(n, n, n))))];
      raw = [for (final x in files) x.readAsBytesSync()];
      d = await s.addDoc(f26, DocKind.incoming, files, number: '77', date: '2027/01/03', subject: 'كتاب السنة الجديدة', unit: 'اللواء التجريبي', fileRef: '45/2');
      final r = await routeAndApprove(s, f26, [d]);
      expect((r.approved, d.status, d.doubts.contains('date')), (0, DocStatus.pending, true));
      expect(r.alerts.single, allOf(contains('2027'), contains('2026')));
      s.confirmField(d, 'date');
      await c.commit(registers: s.folders);
    });
    await t.pumpWidget(host(Builder(builder: (ctx) => Scaffold(body: TextButton(onPressed: () => Navigator.push(ctx, MaterialPageRoute<void>(builder: (_) => DocScreen(ctx: c, doc: d))), child: const Text('go'))))));
    await t.tap(find.text('go'));
    await until(t, () => has(k('archive_field_number')), 'شاشة الكتاب');
    await t.scrollUntilVisible(k('archive_approve'), 200, scrollable: find.descendant(of: k('archive_doc_form'), matching: find.byType(Scrollable)).first);
    await t.pump(const Duration(milliseconds: 200));
    await t.tap(k('archive_approve'));
    await until(t, () => has(k('later_year_move')), 'السؤال');
    await shot(t, 'doc_ask');
    await t.tap(k('later_year_move'));
    await until(t, () => d.status == DocStatus.approved && !has(k('archive_approve')), 'الاعتماد في سنته');
    expect(d.folderId, f27.id);
    expect(d.pages.every((p) => p.startsWith('2027')), isTrue, reason: '${d.pages}');
    for (var i = 0; i < 2; i++) {
      expect(File('${s.root.path}${Platform.pathSeparator}${d.pages[i]}').readAsBytesSync(), raw[i]);
    }
    expect((s.approvedOf(f26).length, s.approvedOf(f27).length), (1, 1));
    expect(c.unwritten, isEmpty);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
  });
}
