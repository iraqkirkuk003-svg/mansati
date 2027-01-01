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
import 'package:nexa/core/archive/archive_text.dart';
import 'package:nexa/core/archive/folder_refs.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:nexa/features/archive/archive_screen.dart';
import 'package:nexa/features/archive/page_zoom.dart';
import 'package:nexa/features/archive/doc_intake.dart' show debugPickFolder, targetByRef;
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
    final clock = Stopwatch()..start(); // جهاز الفحص البطيء يأخذ وقته: دقيقة على الأقل قبل الحكم
    for (var i = 0; (i < max || clock.elapsed < const Duration(seconds: 60)) && !ok(); i++) {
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
        builder: (_, c) => Directionality(textDirection: TextDirection.rtl, child: c!),
        home: const ArchiveScreen(),
      ),
    ));
    await until(t, () => has(k('archive_quick_add')), 'شاشة الأرشفة');
    await shot(t, '${size.width.round()}_0_home');
    await t.tap(k('archive_quick_add'));
    await until(t, () => has(k('add_batch')), 'شاشة الإضافة');
    return c;
  }

  Future<void> add(WidgetTester t, String kind, String src, List<String> files) async {
    picks.add(files);
    if (kind == 'quick_out') {
      await t.tap(find.text('صادرة'));
      await t.pump(const Duration(milliseconds: 300));
    }
    await t.ensureVisible(k('add_batch'));
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(k('add_batch'));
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

  testWidgets('بلا إنترنت: لا يُحفظ بالتخمين، يُسأل عن الكتاب ويبقى للمراجعة في إضبارته', (t) async {
    final c = await open(t, const Size(412, 915)), s = c.store;
    final files = [photo(5)];
    await add(t, 'quick_out', 'archive_src_files', files);
    await until(t, () => has(k('place_ref')), 'السؤال');
    expect(s.docs, isEmpty);
    await t.enterText(k('place_ref'), 'التعاميم');
    await t.pump(const Duration(milliseconds: 300));
    await t.ensureVisible(k('place_folder_45/2'));
    await t.pump(const Duration(milliseconds: 200));
    await t.tap(k('place_folder_45/2'));
    await until(t, () => s.docs.length == 1 && !has(k('place_ref')) && !has(find.byType(LinearProgressIndicator)), 'الحفظ');
    final d = s.docs.single;
    expect((s.folderOf(d).number, d.fileRef, d.status, d.pages.length), ('45/2', '45/2', DocStatus.pending, 1));
    expect(d.doubts, containsAll(['number', 'date', 'subject']));
    expect(d.doubts.contains('fileRef'), isFalse, reason: 'المستخدم اختارها');
    for (var i = 0; i < 1; i++) {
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

  testWidgets('شاشة واحدة بلا إنترنت: الصورة تبقى، والبيانات تُكتب باليد وتُحفظ معها ومع مرفقها', (t) async {
    final c = await open(t, const Size(1366, 768)), s = c.store;
    final files = [photo(21), photo(22)];
    picks.add(files);
    await t.tap(k('add_images'));
    await until(t, () => has(k('read_again')), 'انتهت محاولة القراءة');
    await t.enterText(k('manual_number'), '٧٧');
    await t.enterText(k('manual_unit'), 'اللواء التجريبي الثاني');
    await t.enterText(k('manual_subject'), 'كتاب بلا إنترنت');
    await t.enterText(k('manual_fileref'), '٤٦/١');
    await t.pump(const Duration(milliseconds: 300));
    // المرفق هو الكتاب: يُبدَّل
    await t.ensureVisible(k('page_first_1'));
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(k('page_first_1'));
    await t.pump(const Duration(milliseconds: 100));
    await until(t, () => has(k('read_again')) && !has(find.textContaining('تُقرأ بيانات')), 'بعد التبديل');
    await shot(t, 'one_laptop');
    await t.tap(k('manual_save'));
    await t.pump(const Duration(milliseconds: 500));
    // صورة لم يُقرأ تاريخها: يُسأل عنه قبل الحفظ
    if (has(k('doubt_ok'))) await t.tap(k('doubt_ok'));
    await until(t, () => has(k('manual_result')) && !has(find.byType(LinearProgressIndicator)), 'الحفظ');
    final d = s.docs.single;
    expect((s.folderOf(d).number, d.number, d.subject, d.status), ('46/1', '77', 'كتاب بلا إنترنت', DocStatus.approved));
    expect([for (final p in d.pages) File('${s.root.path}${Platform.pathSeparator}$p').readAsBytesSync()], [for (final f in [files[1], files[0]]) File(f).readAsBytesSync()]);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  });

  testWidgets('شاشة واحدة: كتاب بصورته ومرفقين لقسم وإضبارة غير موجودين، والمشكوك يُؤكَّد، ثم كتاب بصورة بلا مرفق، ثم مكتوبة', (t) async {
    final c = await open(t, const Size(412, 915)), s = c.store, year = '${DateTime.now().year}';
    Future<void> tapOn(String key) async {
      await until(t, () => has(k(key)), key);
      await t.ensureVisible(k(key));
      await t.pump(const Duration(milliseconds: 350));
      await t.tap(k(key));
      await t.pump(const Duration(milliseconds: 100));
      await t.pump(const Duration(milliseconds: 400));
    }

    String box(String key) => t.widget<TextField>(k(key)).controller!.text;
    String plain(String key) => plainNumber(box(key));
    Future<void> photos(List<String> files, String answer) async {
      picks.add(files);
      answers.add(answer);
      await tapOn('add_images');
      await until(t, () => has(k('read_again')), 'القراءة');
    }

    String book(int n, String ref, {String unclear = ''}) =>
        '{"file_ref":"$ref","number":"$n","date":"$year/04/05","subject":"كتاب موضوعه $n","sender":"اللواء التجريبي الثاني","unclear":[$unclear]}';

    // ١) كتاب ومرفقان: القسم «الميرة» من المفتاح ٤، ينشأ هو وإضبارته
    final files = [photo(11), photo(12), photo(13)];
    await photos(files, book(911, '4/7', unclear: '"number"'));
    expect((plain('manual_number'), plain('manual_date'), box('manual_subject'), box('manual_unit')), ('911', '$year/04/05', 'كتاب موضوعه 911', 'اللواء التجريبي الثاني'));
    expect(has(k('page_2')), isTrue);
    await shot(t, 'one_1_photo');
    if (box('manual_fileref').isEmpty) await t.enterText(k('manual_fileref'), '٤/٧'); // رقم غير موجود لا يُقبل من القارئ بلا تأكيد
    await t.pump();
    expect((box('manual_section'), box('manual_section_key'), box('manual_fileref')), ('الميرة', '4', '7'));
    await t.ensureVisible(k('manual_folder_name'));
    await t.enterText(k('manual_folder_name'), 'الأرزاق');
    await t.pump(const Duration(milliseconds: 300));
    await shot(t, 'one_2_place');
    await tapOn('manual_save');
    expect(has(k('doubt_ok')), isTrue, reason: 'الرقم مشكوك: لا يُحفظ قبل التأكيد');
    expect(s.docs, isEmpty);
    await tapOn('doubt_ok');
    await until(t, () => has(k('manual_result')) && !has(find.byType(LinearProgressIndicator)), 'الحفظ');
    await shot(t, 'one_3_saved');
    final d = s.docs.single, f = s.folderOf(d);
    expect((s.sectionOf(f).name, f.name, numberKey(f.number), d.status, d.doubts.isEmpty), ('الميرة', 'الأرزاق', '4/7', DocStatus.approved, true));
    expect([for (final r in folderRefsFor(s, 'الميرة')) (r.name, numberKey(r.number))], [('الأرزاق', '4/7')], reason: 'الإضبارة الجديدة تُضاف إلى المرجع وحدها');
    expect((box('manual_folder_name'), t.widget<TextField>(k('manual_folder_name')).readOnly), ('الأرزاق', true), reason: 'الموجودة يظهر اسمها');
    expect(d.pages.length, 3);
    final sep = Platform.pathSeparator;
    for (final (i, p) in d.pages.indexed) {
      expect(p, contains('كتب مصورة واردة صنف ج$sep٩١١$sep'), reason: 'كتاب مع مرفقات: مجلد برقمه');
      expect(File('${s.root.path}$sep$p').readAsBytesSync(), File(files[i]).readAsBytesSync(), reason: 'الصورة نفسها بلا تغيير');
    }
    expect((box('manual_number'), has(k('page_0'))), ('', false), reason: 'الشاشة جاهزة للتالي');

    // ٢) كتاب بصورة واحدة لإضبارة موجودة في قسم آخر: القارئ يكتب الرقم والقسم
    await photos([photo(14)], book(912, '47/1'));
    await until(t, () => box('manual_section') == 'التدريب', 'القسم من الرقم: ${box('manual_section')} ${box('manual_fileref')}');
    await tapOn('manual_save');
    await until(t, () => s.docs.length == 2 && !has(find.byType(LinearProgressIndicator)), 'الثاني');
    final d2 = s.docs.firstWhere((x) => x.number == '912');
    expect((s.folderOf(d2).number, d2.status), ('47/1', DocStatus.approved));
    expect(d2.pages.single, endsWith('${sep}٩١٢.jpg'));

    // صورة بلا رقم إضبارة بعد وثيقة محفوظة: لا تذهب إلى إضبارة الوثيقة السابقة بصمت
    await photos([photo(15)], book(914, ''));
    await until(t, () => box('manual_number') == '914', 'القراءة');
    await tapOn('manual_save');
    expect(has(k('doubt_ok')), isTrue, reason: 'الإضبارة باقية من السابقة: تحتاج تأكيداً');
    await tapOn('doubt_back');
    expect(s.docs.length, 2);
    await tapOn('page_remove_0');
    // حذف الصورة يمسح ما ملأته، ولا تبقى الإضبارة المقترحة منها
    expect((box('manual_number'), box('manual_subject'), box('manual_fileref')), ('', '', ''));

    // ٣) مكتوبة بلا صورة، إضبارتها من قائمة القسم
    await t.enterText(k('manual_number'), '913');
    await t.enterText(k('manual_subject'), 'مكتوبة بلا صورة');
    await t.enterText(k('manual_unit'), 'اللواء التجريبي الثاني');
    await tapOn('manual_section_open');
    await tapOn('manual_sec_الإدارة');
    await tapOn('manual_pick_46/1');
    await tapOn('manual_save');
    await until(t, () => s.docs.length == 3 && !has(find.byType(LinearProgressIndicator)), 'الثالث');
    final d3 = s.docs.firstWhere((x) => x.number == '913');
    expect((s.folderOf(d3).number, d3.pages.isEmpty, d3.status), ('46/1', true, DocStatus.approved));
    expect(c.unwritten, isEmpty);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  });

  testWidgets('الملء من الصورة يتعلم: نفس الغلط يُملأ مصحَّحاً في الكتاب التالي، وصورة بلا رقم إضبارة تُقترح إضبارتها من الكتب المشابهة', (t) async {
    final c = await open(t, const Size(412, 915)), s = c.store, year = '${DateTime.now().year}';
    Future<void> tapOn(String key) async {
      await until(t, () => has(k(key)), key);
      await t.ensureVisible(k(key));
      await t.pump(const Duration(milliseconds: 350));
      await t.tap(k(key));
      await t.pump(const Duration(milliseconds: 400));
    }

    String box(String key) => t.widget<TextField>(k(key)).controller!.text;
    Future<void> read(int n, {required String subject, required String sender, String ref = '45/2'}) async {
      picks.add([photo(n)]);
      answers.add('{"file_ref":"$ref","number":"$n","date":"$year/04/05","subject":"$subject","sender":"$sender"}');
      await tapOn('add_images');
      await until(t, () => has(k('read_again')) && plainNumber(box('manual_number')) == '$n', 'قراءة $n');
    }

    Future<ArchiveDoc> save(int n) async {
      await tapOn('manual_save');
      if (has(k('doubt_ok'))) await tapOn('doubt_ok');
      await until(t, () => s.docs.any((d) => d.number == '$n' && d.status == DocStatus.approved) && has(k('manual_result')) && !has(find.byType(LinearProgressIndicator)), 'حفظ $n');
      return s.docs.firstWhere((d) => d.number == '$n');
    }

    // ١) قُرئ الموضوع والجهة بغلط: يصححهما المستخدم مرة واحدة
    await read(21, subject: 'تعميم دوام المنتشبين', sender: 'مديرية التجربه الثانيه عشر');
    expect(box('manual_section'), 'الإدارة', reason: 'القسم من الرقم المقروء');
    await t.ensureVisible(k('manual_subject'));
    await t.enterText(k('manual_subject'), 'تعميم دوام المنتسبين');
    await t.enterText(k('manual_unit'), 'مديرية الاختبار');
    await t.pump(const Duration(milliseconds: 200));
    final d1 = await save(21);
    expect((d1.subject, d1.unit, numberKey(s.folderOf(d1).number)), ('تعميم دوام المنتسبين', 'مديرية الاختبار', '45/2'));

    // ٢) نفس الغلط: يُملأ صحيحاً وحده، والموضوع ينتظر نظرتك
    await read(22, subject: 'تعميم دوام المنتشبين', sender: 'مديرية التجربه الثانيه عشر');
    expect((box('manual_subject'), box('manual_unit')), ('تعميم دوام المنتسبين', 'مديرية الاختبار'));
    expect(has(k('doubt_subject')), isTrue);
    await save(22);

    // ٣) كلمة الغلط نفسها في موضوع آخر، وبلا رقم إضبارة: الموضوع مصحَّح، والإضبارة مقترحة وتحتاج تأكيداً
    await read(23, subject: 'تعميم دوام المنتشبين الجدد', sender: 'مديرية الاختبار', ref: '');
    expect(box('manual_subject'), 'تعميم دوام المنتسبين الجدد');
    expect((plainNumber(box('manual_section_key')), plainNumber(box('manual_fileref'))), ('45', '2'));
    await tapOn('manual_save');
    expect(has(k('doubt_ok')), isTrue, reason: 'المقترح لا يُحفظ بلا تأكيد');
    await tapOn('doubt_ok');
    await until(t, () => s.docs.length == 3 && !has(find.byType(LinearProgressIndicator)), 'الثالث');
    expect(s.docs.every((d) => numberKey(s.folderOf(d).number) == '45/2'), isTrue);

    // يبقى ما تعلمه بعد إغلاق البرنامج وفتحه
    final again = (await t.runAsync(() => ArchiveStore.open(s.root)))!;
    expect(again.correctSubject(DocKind.incoming, 'طلب المنتشبين'), 'طلب المنتسبين');
    expect(again.matchUnit('مديرية التجربه الثانيه عشر').exact?.name, 'مديرية الاختبار');
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  });

  testWidgets('من مجلد أو قرص: كل مجلد كتاب مع مرفقاته، ملفات المستخدم تبقى، وما أُضيف لا يُعرض ثانية', (t) async {
    final c = await open(t, const Size(412, 915)), s = c.store, year = '${DateTime.now().year}', sep = Platform.pathSeparator;
    final disk = Directory('${docs.path}${sep}القرص')..createSync();
    Directory('${disk.path}${sep}821').createSync();
    final src = [
      File(photo(31)).copySync('${disk.path}${sep}821${sep}1.jpg'),
      File(photo(32)).copySync('${disk.path}${sep}821${sep}2.jpg'),
      File(photo(33)).copySync('${disk.path}${sep}822.jpg'),
    ];
    File('${disk.path}${sep}قائمة.txt').writeAsStringSync('لا تُعرض');
    debugPickFolder = () async => disk.path;
    addTearDown(() => debugPickFolder = null);
    String book(int n, String ref) => '{"file_ref":"$ref","number":"$n","date":"$year/02/03","subject":"من القرص $n","sender":"اللواء التجريبي الثاني","unclear":[]}';
    answers.addAll([book(821, '47/1'), book(822, '45/2')]);
    await t.ensureVisible(k('add_folder'));
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(k('add_folder'));
    await until(t, () => has(k('scanner_by_folder')), 'صور القرص');
    expect((has(k('scanner_page_2')), has(k('scanner_page_3'))), (true, false));
    await shot(t, 'folder_1');
    await t.tap(k('scanner_by_folder'));
    await until(t, () => s.docs.length == 2 && has(k('scanner_added')) && !has(find.byType(LinearProgressIndicator)), 'الإضافة');
    final a = s.docs.firstWhere((d) => d.number == '821'), b = s.docs.firstWhere((d) => d.number == '822');
    expect((s.folderOf(a).number, a.pages.length, a.status), ('47/1', 2, DocStatus.approved));
    expect((s.folderOf(b).number, b.pages.length, b.status), ('45/2', 1, DocStatus.approved));
    expect(src.every((f) => f.existsSync()), isTrue, reason: 'الأصل في القرص لا يُنقل ولا يُحذف');
    // مرة ثانية: لا يُعرض ما أُضيف
    await t.tap(k('scanner_refresh'));
    await until(t, () => has(k('scanner_take_old')), 'أُضيفت من قبل');
    expect(has(k('scanner_page_0')), isFalse);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  });

  testWidgets('من مجلد: الضغطة تختار، الأول ⭐ أصل والبقية مرفقات، والنجمة تتبدل، ولا يُضاف إلا المختار', (t) async {
    final c = await open(t, const Size(412, 915)), s = c.store, year = '${DateTime.now().year}', sep = Platform.pathSeparator;
    final disk = Directory('${docs.path}${sep}واتساب')..createSync();
    final src = [for (var i = 0; i < 6; i++) File(photo(61 + i)).copySync('${disk.path}$sep${i + 1}.jpg')];
    debugPickFolder = () async => disk.path;
    addTearDown(() => debugPickFolder = null);
    String book(int n) => '{"file_ref":"47/1","number":"$n","date":"$year/02/03","subject":"مختار $n","sender":"اللواء التجريبي الثاني","unclear":[]}';
    answers.addAll([book(861), book(862)]);
    await t.ensureVisible(k('add_folder'));
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(k('add_folder'));
    await until(t, () => has(k('scanner_page_5')), 'صور المجلد');
    int? mark(int i) => t.widget<PageMark>(k('scanner_mark_$i')).index;
    Future<void> tap(String key) async {
      await t.ensureVisible(k(key));
      await t.pump(const Duration(milliseconds: 200));
      await t.tap(k(key));
      await t.pump(const Duration(milliseconds: 300));
    }

    expect([for (var i = 0; i < 6; i++) mark(i)], everyElement(isNull), reason: 'لا شيء مختار في البداية');
    expect(has(k('scanner_add_marked')), isFalse);
    await tap('scanner_page_2');
    await tap('scanner_page_0');
    await tap('scanner_page_4');
    expect([for (var i = 0; i < 6; i++) mark(i)], [1, null, 0, null, 2, null], reason: 'أول ضغطة الأصل والبقية مرفقات بترتيب الضغط');
    await shot(t, 'pick_1');
    // إلغاء مرفق، ثم الأصل: التالي يصير الأصل
    await tap('scanner_page_0');
    expect([mark(0), mark(2), mark(4)], [null, 0, 1]);
    await tap('scanner_page_2');
    expect([mark(2), mark(4)], [null, 0]);
    await tap('scanner_page_2');
    expect([mark(4), mark(2)], [0, 1]);
    // النجمة تنقل الأصل
    await tap('scanner_original_2');
    expect([mark(2), mark(4)], [0, 1]);
    // كتاب ثانٍ في نفس المرة
    await t.tap(find.text('أصل جديد'));
    await t.pump(const Duration(milliseconds: 200));
    await tap('scanner_page_5');
    expect((mark(5), t.widget<Text>(k('scanner_label_5')).data), (0, 'كتاب 2 • الأصل'));
    // التكبير لا يغيّر الاختيار
    await tap('scanner_zoom_1');
    await t.pump(const Duration(milliseconds: 300));
    expect(has(k('page_zoom')), isTrue);
    await t.tap(find.descendant(of: k('page_zoom'), matching: find.byType(BackButton)));
    await t.pump(const Duration(milliseconds: 500));
    expect(mark(1), isNull);
    await tap('scanner_add_marked');
    await until(t, () => s.docs.length == 2 && has(k('scanner_added')) && !has(find.byType(LinearProgressIndicator)), 'الإضافة');
    final a = s.docs.firstWhere((d) => d.number == '861'), b = s.docs.firstWhere((d) => d.number == '862');
    final got = (await t.runAsync(() async => [for (final p in [...a.pages, ...b.pages]) await s.pageBytes(p)]))!;
    expect(got, [src[2].readAsBytesSync(), src[4].readAsBytesSync(), src[5].readAsBytesSync()], reason: 'الأصل أولاً ثم مرفقه، والكتاب الثاني وحده');
    // الباقي ما زال معروضاً وغير مختار
    expect((has(k('scanner_page_2')), has(k('scanner_page_3')), mark(0)), (true, false, null));
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  });

  testWidgets('جهاز جديد: الوحدة والسنة والأقسام ومفاتيحها بخطوة، ثم أول وثيقة تنشئ إضبارتها', (t) async {
    t.view.physicalSize = const Size(412, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    late ArchiveCtx c;
    await t.runAsync(() async => c = await ArchiveCtx.open('${docs.path}${Platform.pathSeparator}الأرشفة والترحيل'));
    final s = c.store, sep = Platform.pathSeparator, year = DateTime.now().year;
    await t.pumpWidget(RepaintBoundary(
      key: _key,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: applyGlass(buildTheme(Brightness.light, gold: true), 0.55, glassColors(dark: false, gold: true)),
        builder: (_, c) => Directionality(textDirection: TextDirection.rtl, child: c!),
        home: const ArchiveScreen(),
      ),
    ));
    await until(t, () => has(k('setup_go')), 'بداية العمل');
    await t.tap(k('setup_go'));
    await t.pump();
    expect(has(k('setup_error')), isTrue, reason: 'اسم الوحدة مطلوب');
    await t.enterText(k('setup_unit'), 'الفوج التجريبي الأول');
    await t.enterText(k('setup_more'), 'الهندسة');
    await t.enterText(k('setup_more_key'), '4');
    await t.tap(k('setup_more_add'));
    await t.pump();
    expect(find.textContaining('لكل قسم مفتاح واحد'), findsOneWidget);
    await t.enterText(k('setup_more_key'), '٩');
    await t.tap(k('setup_more_add'));
    await t.pump();
    await t.tap(k('setup_sec_الإعلام'));
    await t.pump();
    await shot(t, 'setup');
    await t.tap(k('setup_go'));
    await until(t, () => has(k('archive_quick_add')) && s.sections.length == 9, 'الأقسام');
    await shot(t, 'setup_done');
    expect(s.sections.map((x) => x.name).toSet(), {'الإدارة', 'الاستخبارات', 'الحركات', 'الميرة', 'التدريب', 'الاتصالات', 'القانونية', 'المالية', 'الهندسة'});
    expect((s.ownUnit, s.years.single.year), ('الفوج التجريبي الأول', year));
    await until(t, () => s.sections.every((x) => Directory('${s.root.path}$sep$year$sep${x.name}').existsSync() && Directory('${s.root.path}$sep$year$sep${x.name}').listSync().whereType<File>().length == 3), 'سجلا الصادر والوارد والفهرس لكل قسم');
    expect(c.unwritten, isEmpty);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  });
}
