import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:nexa/core/ai/gemini_client.dart';
import 'package:nexa/core/archive/ai_reader.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:nexa/features/archive/archive_screen.dart';
import 'package:nexa/features/archive/doc_intake.dart' show targetByRef;
import 'package:nexa/features/common/pick_files.dart';
import 'package:nexa/glass.dart';
import 'package:nexa/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'screens_test.dart' show loadFonts;

/// «إضافة وثيقة» من شاشة الأرشفة بلا فتح قسم أو إضبارة: كل كتاب إلى إضبارته برقمها في أي قسم، وما لم يُعرف يُسأل عنه،
/// ولا يُحفظ شيء بالتخمين. قارئ وهمي وبيانات وهمية.
final _key = GlobalKey();

void main() {
  late Directory docs;
  final answers = <String>[]; // أجوبة القارئ بالترتيب، فارغ = بلا إنترنت
  final picks = <List<String>>[];
  setUpAll(loadFonts);
  setUp(() {
    docs = Directory.systemTemp.createTempSync('quick_add');
    for (final ch in ['plugins.flutter.io/path_provider', 'plugins.flutter.io/path_provider_windows']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(ch), (_) async => docs.path);
    }
    SharedPreferences.setMockInitialValues({});
    answers.clear();
    picks.clear();
    debugPickFiles = (_) async => picks.isEmpty ? null : picks.removeAt(0);
    ArchiveCtx.aiFactory = () => AiReaders(GeminiClient(
          apiKey: 'k',
          client: MockClient((r) async {
            if (r.method == 'GET') return http.Response(jsonEncode({'models': [{'name': 'models/gemini-3.8-flash'}]}), 200);
            if (answers.isEmpty) throw const SocketException('بلا إنترنت');
            final body = jsonEncode({'candidates': [{'content': {'parts': [{'text': answers.removeAt(0)}]}}]});
            return http.Response.bytes(utf8.encode(body), 200, headers: {'content-type': 'application/json; charset=utf-8'});
          }),
        ));
  });
  tearDown(() {
    debugPickFiles = null;
    ArchiveCtx.aiFactory = AiReaders.builtIn;
    ArchiveCtx.close();
  });

  Finder k(String s) => find.byKey(Key(s));
  bool has(Finder f) => f.evaluate().isNotEmpty;
  Future<void> until(WidgetTester t, bool Function() ok, String why, {int max = 500}) async {
    for (var i = 0; i < max && !ok(); i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await t.pump(const Duration(milliseconds: 60));
    }
    expect(ok(), isTrue, reason: 'ما صار: $why | ${[for (final e in find.byType(Text).evaluate()) (e.widget as Text).data].whereType<String>().join(' ‖ ')}');
    for (var i = 0; i < 8; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump(const Duration(milliseconds: 80));
    }
  }

  Future<void> shot(WidgetTester t, String n) async {
    final im = await t.runAsync(() => (_key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage());
    final b = await t.runAsync(() => im!.toByteData(format: ui.ImageByteFormat.png));
    Directory('build/test_out/responsive').createSync(recursive: true);
    File('build/test_out/responsive/quick_$n.png').writeAsBytesSync(b!.buffer.asUint8List());
  }

  String photo(int n) {
    final im = img.Image(width: 300, height: 420)..clear(img.ColorRgb8(252, 252, 250 - n));
    img.drawString(im, 'BOOK $n', font: img.arial24, x: 90, y: 60, color: img.ColorRgb8(20, 20, 20));
    return (File('${docs.path}/book$n.jpg')..writeAsBytesSync(img.encodeJpg(im))).path;
  }

  Future<ArchiveCtx> open(WidgetTester t, Size size) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    late ArchiveCtx c;
    await t.runAsync(() async {
      c = await ArchiveCtx.open('${docs.path}${Platform.pathSeparator}الأرشفة والترحيل');
      final s = c.store..ownUnit = 'الفوج التجريبي الأول';
      s.units.add(RefUnit(id: 'u1', name: 'اللواء التجريبي الثاني'));
      final y = s.addYear(DateTime.now().year), a = s.addSection(y.id, 'الإدارة'), b = s.addSection(y.id, 'التدريب');
      s.addFolder(a.id, 'التعاميم', '45/2');
      s.addFolder(a.id, 'الإجازات', '46/1');
      s.addFolder(b.id, 'الدورات', '47/1');
      await s.ensureFolders();
      await c.commit(registers: s.folders);
    });
    await t.pumpWidget(RepaintBoundary(
      key: _key,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: applyGlass(buildTheme(Brightness.light, gold: true), 0.55, glassColors(dark: false, gold: true)),
        home: const Directionality(textDirection: TextDirection.rtl, child: ArchiveScreen()),
      ),
    ));
    await until(t, () => has(k('archive_quick_add')), 'شاشة الأرشفة');
    await shot(t, '${size.width.round()}_0_home');
    await t.tap(k('archive_quick_add'));
    await until(t, () => has(k('quick_out')), 'شاشة الإضافة');
    return c;
  }

  Future<void> add(WidgetTester t, String kind, String src, List<String> files) async {
    picks.add(files);
    await t.tap(k(kind));
    await until(t, () => has(k(src)), 'مصدر الكتاب');
    await t.ensureVisible(k(src));
    await t.pump(const Duration(milliseconds: 200));
    await t.tap(k(src));
  }

  for (final size in [const Size(412, 915), const Size(1366, 768)]) {
    testWidgets('ثلاثة كتب واردة: الأول برقمه إلى قسم آخر، والثاني يُسأل عنه، والثالث يُتخطى (${size.width.round()})', (t) async {
      final c = await open(t, size), s = c.store, year = '${DateTime.now().year}';
      String book(int n, String ref) => '{"file_ref":"$ref","number":"${800 + n}","date":"$year/03/0$n","subject":"كتاب وارد $n","sender":"اللواء التجريبي الثاني","unclear":[]}';
      answers.addAll([book(1, '47/1'), book(2, ''), book(3, '99/9')]);
      final files = [photo(1), photo(2), photo(3)];
      await add(t, 'quick_in', 'archive_src_files', files);
      await until(t, () => has(k('place_ref')), 'السؤال عن الثاني');
      expect(s.docs.length, 1, reason: 'الأول انحفظ، والمجهول لم يُحفظ في أي إضبارة');
      final first = s.docs.single;
      expect((s.folderOf(first).number, s.sectionOf(s.folderOf(first)).name), ('47/1', 'التدريب'));
      expect(find.textContaining('كتاب وارد 2'), findsWidgets);
      await shot(t, '${size.width.round()}_1_ask');
      await t.enterText(k('place_ref'), '٤٦/١');
      await t.pump(const Duration(milliseconds: 300));
      await shot(t, '${size.width.round()}_2_typed');
      await t.tap(k('place_ok'));
      await until(t, () => find.textContaining('(2 من 2)').evaluate().isNotEmpty, 'السؤال عن الثالث');
      expect(has(k('place_create')), isTrue, reason: 'رقم 99/9 غير موجود: يُعرض إنشاؤها');
      await shot(t, '${size.width.round()}_2_create');
      await t.tap(k('place_skip'));
      await until(t, () => has(k('quick_doc_${first.id}')) && !has(find.byType(LinearProgressIndicator)), 'القائمة');
      await shot(t, '${size.width.round()}_3_done');
      expect(s.docs.length, 2);
      final second = s.docs.firstWhere((d) => d.id != first.id);
      expect((s.folderOf(second).number, second.fileRef, second.doubts.contains('fileRef')), ('46/1', '46/1', false));
      for (final (i, d) in [first, second].indexed) {
        expect(d.status, DocStatus.approved, reason: 'كامل وبلا شك: ${d.doubts} ${s.missingFields(d)}');
        expect(d.pages.single, contains('كتب مصورة واردة صنف ج'));
        expect(File('${s.root.path}${Platform.pathSeparator}${d.pages.single}').readAsBytesSync(), File(files[i]).readAsBytesSync());
      }
      expect(c.unwritten, isEmpty);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 3));
    });
  }

  testWidgets('بلا إنترنت: لا يُحفظ بالتخمين، يُسأل عن الكتاب مع مرفقه ويبقى للمراجعة في إضبارته', (t) async {
    final c = await open(t, const Size(412, 915)), s = c.store;
    final files = [photo(5), photo(6)];
    await add(t, 'quick_out', 'archive_src_single', files);
    await until(t, () => has(k('group_ok')), 'الأصل والمرفق');
    await t.tap(k('group_ok'));
    await until(t, () => has(k('place_ref')), 'السؤال');
    expect(s.docs, isEmpty);
    await t.enterText(k('place_ref'), 'التعاميم');
    await t.pump(const Duration(milliseconds: 300));
    await t.ensureVisible(k('place_folder_45/2'));
    await t.pump(const Duration(milliseconds: 200));
    await t.tap(k('place_folder_45/2'));
    await until(t, () => s.docs.length == 1 && !has(k('place_ref')) && !has(find.byType(LinearProgressIndicator)), 'الحفظ');
    final d = s.docs.single;
    expect((s.folderOf(d).number, d.fileRef, d.status, d.pages.length), ('45/2', '45/2', DocStatus.pending, 2));
    expect(d.doubts, containsAll(['number', 'date', 'subject']));
    expect(d.doubts.contains('fileRef'), isFalse, reason: 'المستخدم اختارها');
    for (var i = 0; i < 2; i++) {
      final f = await t.runAsync(() => s.pageFile(d.pages[i]));
      expect(f!.readAsBytesSync(), File(files[i]).readAsBytesSync());
    }
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
  });

  test('الإضبارة برقمها بالضبط، وكتاب سنة لاحقة إلى إضبارة سنته إن وُجدت', () async {
    final s = await ArchiveStore.open(Directory('${docs.path}/x'));
    final y26 = s.addYear(2026), y27 = s.addYear(2027);
    final a = s.addFolder(s.addSection(y26.id, 'أ').id, 'س', '45/2'), b = s.addFolder(s.addSection(y27.id, 'ب').id, 'س', '45/2'), c = s.addFolder(s.sectionsOf(y26.id).first.id, 'ص', '45/21');
    expect(targetByRef(s, y26.id, '٤٥/٢'), a);
    expect(targetByRef(s, y26.id, '45/21'), c);
    expect(targetByRef(s, y26.id, '45'), isNull);
    expect(targetByRef(s, y26.id, '45/2', date: '2027/01/04'), b);
    expect(targetByRef(s, y26.id, '45/21', date: '2027/01/04'), isNull, reason: 'غير موجودة في سنة الكتاب: يُسأل');
    expect(targetByRef(s, y27.id, '45/2', date: '2026/12/30'), b, reason: 'كتاب آخر السنة وصل في الجديدة');
  });
}
