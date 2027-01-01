import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_text.dart';
import 'package:nexa/core/archive/folder_refs.dart';
import 'package:nexa/core/archive/manual_doc.dart';
import 'package:nexa/core/tables/table_source.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:nexa/glass.dart';
import 'package:nexa/theme.dart';

/// أدوات فحص شاشات الأرشفة بضغطات حقيقية ونتائجها على القرص. بيانات وهمية.
final sep = Platform.pathSeparator;
Finder k(String x) => find.byKey(Key(x));
bool has(Finder f) => f.evaluate().isNotEmpty;

Future<void> until(WidgetTester t, bool Function() ok, String why, {int max = 300}) async {
  final clock = Stopwatch()..start(); // جهاز الفحص البطيء يأخذ وقته: دقيقة على الأقل قبل الحكم
  for (var i = 0; (i < max || clock.elapsed < const Duration(seconds: 60)) && !ok(); i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await t.pump(const Duration(milliseconds: 60));
  }
  if (!ok()) {
    final seen = [for (final w in find.byType(Text).evaluate()) (w.widget as Text).data ?? ''].where((x) => x.isNotEmpty).take(60).join(' ‖ ');
    fail('$why\nالشاشة: $seen');
  }
}

/// القوائم الطويلة تبني ما على الشاشة فقط: ينزل بها حتى يظهر [f] مثل ما ينزل المستخدم.
Future<void> reach(WidgetTester t, Finder f, String why, {int max = 300}) async {
  for (var i = 0; i < 25 && !has(f); i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await t.pump(const Duration(milliseconds: 60));
  }
  for (final e in has(f) ? const <Element>[] : find.byType(Scrollable).evaluate().toList()) {
    if (has(f) || !e.mounted) break;
    final p = ((e as StatefulElement).state as ScrollableState).position;
    if (p.axis != Axis.vertical || !p.hasContentDimensions || p.maxScrollExtent <= 0) continue;
    final was = p.pixels;
    for (var y = 0.0; !has(f); y += 250) {
      p.jumpTo(y.clamp(0, p.maxScrollExtent));
      await t.pump(const Duration(milliseconds: 60));
      if (y >= p.maxScrollExtent) break;
    }
    if (!has(f)) p.jumpTo(was);
  }
  await until(t, () => has(f), why, max: max);
}

Future<void> tapF(WidgetTester t, Finder f, String why, {int max = 300}) async {
  await reach(t, f, why, max: max);
  await t.ensureVisible(f.first);
  await t.pump(const Duration(milliseconds: 350));
  await t.tap(f.first);
  await t.pump(const Duration(milliseconds: 60));
  await t.pump(const Duration(milliseconds: 400));
}

Future<void> tap(WidgetTester t, String key, {int max = 300}) => tapF(t, k(key), 'زر $key', max: max);
Future<void> tapText(WidgetTester t, String text) => tapF(t, find.text(text), 'نص «$text»');

Future<void> type(WidgetTester t, String key, String v) async {
  await reach(t, k(key), 'خانة $key');
  await t.ensureVisible(k(key));
  await t.pump(const Duration(milliseconds: 200));
  await t.enterText(k(key), v);
  await t.pump(const Duration(milliseconds: 200));
}

/// الحفظ وكتابة النماذج انتهيا.
Future<void> settle(WidgetTester t, ArchiveCtx c) async {
  for (var i = 0; i < 12; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await t.pump(const Duration(milliseconds: 80));
  }
  await until(t, () => !c.store.busy && c.unwritten.isEmpty, 'النماذج تنكتب');
}

/// شاشة المراجع: يفتح قسماً منها (من الصفحة الأولى، أو بعد الرجوع إليها).
Future<void> refPart(WidgetTester t, String name) async {
  if (!has(k('ref_hub'))) {
    await t.binding.handlePopRoute();
    await t.pump(const Duration(milliseconds: 400));
  }
  await tap(t, 'ref_part_$name');
}

final uiKey = GlobalKey();
Widget app(Widget child) => RepaintBoundary(
      key: uiKey,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: applyGlass(buildTheme(Brightness.light, gold: true), 0.55, glassColors(dark: false, gold: true)),
        builder: (_, c) => Directionality(textDirection: TextDirection.rtl, child: c!),
        home: child,
      ),
    );

Future<void> shot(WidgetTester t, String n) async {
  final im = await t.runAsync(() => (uiKey.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage());
  final b = await t.runAsync(() => im!.toByteData(format: ui.ImageByteFormat.png));
  Directory('build/test_out/responsive').createSync(recursive: true);
  File('build/test_out/responsive/corner_$n.png').writeAsBytesSync(b!.buffer.asUint8List());
}

void size(WidgetTester t, Size s) {
  t.view.physicalSize = s;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

Future<void> close(WidgetTester t) async {
  expect(t.takeException(), isNull);
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 10));
}

late Directory docs;

/// صفحة صورة مميزة بلونها ورقمها.
File page(int n) {
  final i = img.Image(width: 300, height: 420);
  img.fill(i, color: img.ColorRgb8(255 - n * 9 % 90, 250, 240));
  img.drawString(i, 'P $n', font: img.arial48, x: 60, y: 60, color: img.ColorRgb8(0, 0, 0));
  return File('${docs.path}${sep}page_$n.jpg')..writeAsBytesSync(img.encodeJpg(i));
}

/// مجلد المستندات = [docs].
void mockPaths() {
  for (final ch in ['plugins.flutter.io/path_provider', 'plugins.flutter.io/path_provider_windows']) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(ch), (_) async => docs.path);
  }
}

/// أرشيف وهمي: الإدارة (١/٢/١، ١/٤٧) والميرة (٤/١) لسنة 2027، وبالأولى: صادر ١٠ مصور ويه مرفقين، وارد ١١ مكتوب، صادر ١٣ مكتوب.
Future<ArchiveCtx> openCorner() async {
  docs = Directory.systemTemp.createTempSync('corner');
  mockPaths();
  final x = await ArchiveCtx.open('${docs.path}$sepالأرشفة والترحيل');
  final s = x.store..ownUnit = 'الفوج التجريبي';
  final y = s.addYear(2027), a = s.addSection(y.id, 'الإدارة'), m = s.addSection(y.id, 'الميرة');
  final f1 = s.addFolder(a.id, 'نقل وتعيين الضباط', '١/٢/١');
  s.addFolder(a.id, 'عام', '١/٤٧');
  s.addFolder(m.id, 'الأرزاق', '٤/١');
  setFolderRefs(s, 'الإدارة', [FolderRef('نقل وتعيين الضباط', '١/٢/١'), FolderRef('عام', '١/٤٧')]);
  final d = await s.addDoc(f1, DocKind.outgoing, [page(1), page(2), page(3)], number: '10', fileRef: '1/2/1', date: '2027/01/02', subject: 'كتاب مصور عشرة', unit: 'الفوج التجريبي');
  s.approve(d);
  await addManualDoc(s, f1, DocKind.incoming, number: '11', date: '2027/1/3', subject: 'كتاب مكتوب', unit: 'اللواء التجريبي');
  await addManualDoc(s, f1, DocKind.outgoing, number: '13', date: '2027/1/4', subject: 'كتاب ثالث', unit: '');
  await x.commit(registers: s.folders);
  return x;
}

ArchiveFolder byNum(ArchiveCtx c, String n) => c.store.folders.firstWhere((f) => numberKey(f.number) == n);
ArchiveDoc doc(ArchiveCtx c, String n) => c.store.docs.firstWhere((d) => d.number == n);

/// صفوف سجل ترحيل الإضبارة (كل نماذجها) كنص.
List<String> registerRows(ArchiveCtx c, ArchiveFolder f) => !Directory('${c.store.root.path}$sep${c.store.folderPath(f)}').existsSync()
    ? const []
    : [
      for (final e in Directory('${c.store.root.path}$sep${c.store.folderPath(f)}').listSync().whereType<File>())
        if (e.path.endsWith('.xlsx'))
          for (final r in loadTableFile('r.xlsx', e.readAsBytesSync()).sheets.first.rows) westernDigits(r.join(' | ').replaceAll(RegExp('[\u200e\u200f\u202a-\u202e\u2066-\u2069]'), '')),
    ];

bool inRegister(ArchiveCtx c, ArchiveFolder f, String subject) => registerRows(c, f).any((r) => r.contains(subject));

/// نص كل نماذج القسم (سجلاه وفهرسه).
String sectionText(ArchiveCtx c, String section, {String year = '2027'}) {
  final sb = StringBuffer();
  for (final f in Directory('${c.store.root.path}$sep$year$sep$section').listSync().whereType<File>()) {
    for (final e in ZipDecoder().decodeBytes(f.readAsBytesSync()).files) {
      if (e.isFile && e.name.endsWith('.xml')) sb.write(utf8.decode(e.content as List<int>, allowMalformed: true));
    }
  }
  return westernDigits(sb.toString().replaceAll(RegExp('[\u200e\u200f\u202a-\u202e\u2066-\u2069]'), ''));
}
