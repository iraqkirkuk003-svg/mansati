import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/ai_reader.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_text.dart';
import 'package:nexa/core/archive/section_keys.dart';
import 'package:nexa/core/archive/text_predict.dart';
import 'package:nexa/core/long_dir.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:nexa/features/archive/folder_screen.dart' show applyRead;
import 'package:nexa/features/archive/manual_doc_screen.dart';
import 'package:nexa/features/common/ui.dart' show FormGroup;
import 'package:nexa/glass.dart';
import 'package:nexa/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'screens_test.dart' show loadFonts;

/// الكلمات المقترحة أثناء الكتابة تتعلم من الكتب المرحّلة، وتصحيح قراءة الصورة يُملأ وحده في المرة التالية. بيانات وهمية.
void main() {
  setUpAll(loadFonts);

  Future<(ArchiveStore, ArchiveFolder, ArchiveFolder)> store() async {
    final s = await ArchiveStore.open(Directory.systemTemp.createTempSync('predict'));
    s.ownUnit = 'الفوج التجريبي';
    final y = s.addYear(2027), a = s.addSection(y.id, 'الإدارة'), b = s.addSection(y.id, 'التدريب');
    return (s, s.addFolder(a.id, 'النقل', '1/2/2'), s.addFolder(b.id, 'الدورات', '5/1'));
  }

  Future<ArchiveDoc> add(ArchiveStore s, ArchiveFolder f, String n, String subject, {String unit = 'اللواء التجريبي', DocKind kind = DocKind.incoming, bool ok = true}) async {
    final d = await s.addDoc(f, kind, const [], number: n, date: '2027/01/02', subject: subject, unit: unit);
    if (ok) s.approve(d);
    return d;
  }

  List<String> texts(List<Suggestion> l) => [for (final x in l) x.text];

  test('الموضوع: كلمات شائعة في اليوم الأول، ثم كلماتك: كامل، وإكمال، والكلمة التالية، والإضبارة أقرب', () async {
    final (s, a, b) = await store();
    expect(TextPredict.of(s).subject(''), isNotEmpty, reason: 'اليوم الأول بلا كتب');
    expect(texts(TextPredict.of(s).subject('تنس')), contains('تنسيب'));

    await add(s, a, '1', 'نقل المنتسب إلى السرية الأولى');
    await add(s, a, '2', 'نقل المنتسب إلى السرية الثانية');
    await add(s, a, '3', 'نقل المنتسب إلى السرية الثانية');
    await add(s, b, '4', 'نقل أثاث الدورة');
    var p = TextPredict.of(s, folderNumber: '1/2/2');
    final first = p.subject('نقل ');
    expect(first.first.text, 'نقل المنتسب إلى السرية الثانية', reason: 'الموضوع الأكثر تكراراً أولاً');
    expect(first.any((x) => x.text == 'المنتسب' && x.full == 'نقل المنتسب '), isTrue);
    expect(p.subject('نقل المنتسب إلى السرية ').first.full, 'نقل المنتسب إلى السرية الثانية');
    expect(p.subject('كتاب نقل المنت').any((x) => x.full == 'كتاب نقل المنتسب '), isTrue, reason: 'إكمال كلمة بلا ضياع ما قبلها');
    // إضبارة الدورات: كلمتها تتقدم فيها
    final l = texts(TextPredict.of(s, folderNumber: '5/1').subject('نقل ')).where((x) => x == 'أثاث' || x == 'المنتسب');
    expect(l, containsAll(['أثاث', 'المنتسب']));
    // المحذوف والمنتظر لا يُتعلم منهما
    final gone = await add(s, a, '5', 'كلمةغريبة محذوفة');
    s.trash(gone);
    await add(s, a, '6', 'كلمةغريبة منتظرة', ok: false);
    p = TextPredict.of(s);
    expect(p.subject('كلمةغ'), isEmpty);
    // تصحيح موضوع مرحّل يغيّر الاقتراح
    final d = await add(s, a, '7', 'استبيانن الدوام');
    expect(texts(TextPredict.of(s).subject('استبي')), contains('استبيانن الدوام'));
    await s.updateDoc(d, subject: 'استبيان الدوام');
    expect(texts(TextPredict.of(s).subject('استبي')), allOf(contains('استبيان الدوام'), isNot(contains('استبيانن الدوام'))));
  });

  test('الجهة: الأكثر وروداً تظهر قبل الكتابة، والبحث من أي جزء بلا همزات؛ والرقم الصادر التالي', () async {
    final (s, a, _) = await store();
    for (var i = 0; i < 3; i++) {
      await add(s, a, '1$i', 'م', unit: 'قسم الإدارة التجريبي');
    }
    await add(s, a, '20', 'م', unit: 'اللواء التجريبي السابع');
    await add(s, a, '21', 'م', unit: 'الفوج التجريبي', kind: DocKind.outgoing);
    final p = TextPredict.of(s);
    expect(texts(p.unit('')).first, 'قسم الإدارة التجريبي');
    expect(texts(p.unit('السابع')), ['اللواء التجريبي السابع']);
    expect(texts(p.unit('قسم الادا')), ['قسم الإدارة التجريبي']);
    expect(texts(p.unit('')), isNot(contains('الفوج التجريبي')), reason: 'وحدتي ليست جهة وارد');
    expect(nextOutgoing(s, s.years.single.id), '22');
  });

  test('معاني التخصيص من أسماء الأضابير وحدها، لا قائمة ثابتة', () async {
    final (s, a, _) = await store();
    expect(specNames(s), isEmpty);
    s.addFolder(a.sectionId, 'الإجازات للموظفين', '1/5/3');
    s.addFolder(a.sectionId, 'العقوبات للموظفين', '1/6/3');
    s.addFolder(a.sectionId, 'الإجازات للضباط', '1/5/1');
    expect(specNames(s), {'1': 'الضباط', '3': 'الموظفين'});
  });

  test('عشرة آلاف كتاب: الاقتراح فوري', () async {
    final (s, a, b) = await store();
    for (var i = 0; i < 10000; i++) {
      final d = await s.addDoc(i.isEven ? a : b, DocKind.incoming, const [], number: '$i', date: '2027/01/02', subject: 'نقل كلمة${i % 900} إلى سرية${i % 50} رقم ${i % 7}', unit: 'جهة ${i % 300}');
      s.approve(d);
    }
    final sw = Stopwatch()..start();
    TextPredict.of(s, folderNumber: '1/2/2').subject('نقل ');
    final build = sw.elapsedMilliseconds;
    sw.reset();
    for (var i = 0; i < 20; i++) {
      TextPredict.of(s, folderNumber: '1/2/2').subject('نقل كلمة${i + 1}');
    }
    // ignore: avoid_print
    print('الاقتراح: أول مرة $build ms، وكل حرف ${sw.elapsedMilliseconds / 20} ms');
    expect(build, lessThan(1500));
    expect(sw.elapsedMilliseconds / 20, lessThan(60));
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('التعلم من التصحيح: نفس الغلط يُصحَّح وحده ويُطلب تأكيده، والصحيح لا يتغير', () async {
    final (s, a, _) = await store();
    AiRead read(String subject, String sender, {String ref = '1/2/2'}) => parseAiRead('{"number":"5","file_ref":"$ref","date":"2027/01/02","subject":"$subject","sender":"$sender"}')!;
    final r1 = aiToResult(s, read('نقل المنتشب الى السرية', 'اللواء التجربي', ref: '7/2/2'), DocKind.incoming, null, picked: false);
    final d = await s.addDoc(a, DocKind.incoming, const []);
    await applyRead(s, d, r1);
    await s.updateDoc(d, number: '5', date: '2027/01/02', subject: 'نقل المنتسب إلى السرية', unit: 'اللواء التجريبي', fileRef: '1/2/2');
    d.doubts.clear();
    s.approve(d);
    // نفس الغلط كله
    final r2 = aiToResult(s, read('نقل المنتشب الى السرية', 'اللواء التجربي', ref: '7/2/2'), DocKind.incoming, null, picked: false);
    expect((r2.subject, r2.unit, r2.fileRef), ('نقل المنتسب إلى السرية', 'اللواء التجريبي', '1/2/2'));
    expect(r2.doubts, containsAll(['subject', 'fileRef']), reason: 'يُملأ ويحتاج نظرتك');
    expect(r2.readSubject, 'نقل المنتشب الى السرية', reason: 'ما قُرئ فعلاً يبقى للتعلم');
    // موضوع آخر بنفس الكلمة الغلط
    final r3 = aiToResult(s, read('إجازة المنتشب', 'اللواء التجربي'), DocKind.incoming, null, picked: false);
    expect((r3.subject, r3.doubts.contains('subject')), ('إجازة المنتسب', true));
    // الصحيح يبقى، وكلمة معتمدة لا تتبدل
    final r4 = aiToResult(s, read('نقل المنتسب إلى السرية', 'اللواء التجريبي'), DocKind.incoming, null, picked: false);
    expect((r4.subject, r4.doubts.contains('subject')), ('نقل المنتسب إلى السرية', false));
    await add(s, a, '9', 'المنتشب');
    expect(s.correctSubject(DocKind.incoming, 'طلب المنتشب'), 'طلب المنتشب');
  });

  test('مقارنة المجلدات: نفس المكان وداخله', () {
    final t = Directory.systemTemp.path, x = Platform.pathSeparator;
    expect(placeKey('$t${x}a$x'), placeKey('$t${x}a'));
    expect((insidePlace('$t${x}a${x}b', '$t${x}a'), insidePlace('$t${x}ab', '$t${x}a'), insidePlace('$t${x}a', '$t${x}a')), (true, false, false));
    if (Platform.isWindows) expect((placeKey('$t/A'), insidePlace('$t/a/b', '$t\\A')), (placeKey('$t\\a'), true));
  });

  for (final size in const [Size(412, 915), Size(1366, 768)]) {
    testWidgets('الشاشة: القسم والإضبارة أولاً، والكلمات تُكتب بضغطة ولوحة المفاتيح تبقى (${size.width.round()})', (t) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final docs = Directory.systemTemp.createTempSync('predict_ui');
      for (final ch in ['plugins.flutter.io/path_provider', 'plugins.flutter.io/path_provider_windows']) {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(ch), (_) async => docs.path);
      }
      SharedPreferences.setMockInitialValues({});
      addTearDown(ArchiveCtx.close);
      final c = (await t.runAsync(() async {
        final c = await ArchiveCtx.open('${docs.path}${Platform.pathSeparator}الأرشفة والترحيل');
        final s = c.store..ownUnit = 'الفوج التجريبي';
        final y = s.addYear(2027), f = s.addFolder(s.addSection(y.id, 'الإدارة').id, 'النقل', '1/2/2');
        await add(s, f, '1', 'نقل المنتسب إلى السرية الأولى');
        await add(s, f, '2', 'طلب إجازة', unit: 'مديرية الاختبار');
        await c.commit();
        return c;
      }))!;
      Finder k(String x) => find.byKey(Key(x));
      String box(String key) => t.widget<TextField>(k(key)).controller!.text;
      bool has(Finder f) => f.evaluate().isNotEmpty;
      final key = GlobalKey();
      Future<void> shot(String n) async {
        final im = await t.runAsync(() => (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage());
        final b = await t.runAsync(() => im!.toByteData(format: ui.ImageByteFormat.png));
        Directory('build/test_out/responsive').createSync(recursive: true);
        File('build/test_out/responsive/predict_${size.width.round()}_$n.png').writeAsBytesSync(b!.buffer.asUint8List());
      }

      await t.pumpWidget(RepaintBoundary(
        key: key,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: applyGlass(buildTheme(Brightness.dark, gold: true), 0.55, glassColors(dark: true, gold: true)),
          builder: (_, x) => Directionality(textDirection: TextDirection.rtl, child: x!),
          home: ManualDocScreen(ctx: c, yearId: c.store.years.single.id, kind: DocKind.incoming),
        ),
      ));
      await t.pump(const Duration(milliseconds: 300));

      await shot('0');
      // القسم، رقم الإضبارة، رقم الوثيقة، التاريخ، والبقية: بالترتيب، وأولها ظاهر من أول نظرة
      expect(t.widget<Text>(k('manual_where')).data, contains('اكتب القسم ورقم الإضبارة'));
      final section = t.getRect(k('manual_section')), ref = t.getRect(k('manual_ref_field'));
      expect(section.bottom < size.height && ref.bottom < size.height, isTrue, reason: 'القسم ورقم الإضبارة ظاهران بلا تمرير: $section $ref');
      final order = [for (final x in ['manual_section', 'manual_ref_field', 'manual_number', 'manual_date', 'manual_unit', 'manual_subject', 'manual_inref']) t.getTopLeft(k(x)).dy];
      // الحاسوب: القسم وخانات الرقم سطر واحد، ثم البقية
      if (size.width >= 1000) order[0] = order[1] = math.min(order[0], order[1]);
      expect(order, [...order]..sort());
      // كلها في بطاقة واحدة: «بيانات الكتاب» (طلب عباس 31 ديسمبر 2026)
      final card = find.ancestor(of: k('manual_number'), matching: find.byType(FormGroup));
      for (final x in ['manual_section', 'manual_ref_field', 'manual_date', 'manual_unit', 'manual_subject', 'manual_inref']) {
        expect(find.descendant(of: card, matching: k(x)), findsOneWidget, reason: '$x ضمن بيانات الكتاب');
      }
      expect(find.descendant(of: k('manual_ref_field'), matching: find.text('رقم الإضبارة')), findsOneWidget);
      expect(find.text('الوحدة أو الجهة أو الدائرة الوارد منها'), findsOneWidget);

      // القسم قائمة منسدلة بكل الأقسام ومفاتيحها، بلا لوحة مفاتيح
      await t.tap(k('manual_section'));
      await t.pump(const Duration(milliseconds: 400));
      for (final x in knownSectionKeys.keys) {
        expect(has(k('manual_sec_$x')), isTrue, reason: 'القسم $x في القائمة');
      }
      expect(t.testTextInput.setClientArgs!['inputType']['name'], 'TextInputType.none');
      await shot('0_menu');
      await t.ensureVisible(k('manual_sec_الميرة'));
      await t.pump(const Duration(milliseconds: 300));
      await t.tap(k('manual_sec_الميرة'));
      await t.pump(const Duration(milliseconds: 400));
      expect((box('manual_section'), box('manual_section_key'), has(k('manual_sec_الإدارة'))), ('الميرة', '4', false));
      // قسم غير موجود: يُكتب
      await t.ensureVisible(k('manual_section_open'));
      await t.pump(const Duration(milliseconds: 300));
      await t.tap(k('manual_section_open'));
      await t.pump(const Duration(milliseconds: 400));
      await t.ensureVisible(k('manual_sec_other'));
      await t.pump(const Duration(milliseconds: 300));
      await t.tap(k('manual_sec_other'));
      await t.pump(const Duration(milliseconds: 400));
      await t.pump(const Duration(milliseconds: 200));
      await t.pump(const Duration(milliseconds: 200));
      expect((box('manual_section'), t.testTextInput.setClientArgs!['inputType']['name']), ('', 'TextInputType.text'));
      await t.enterText(k('manual_section_key'), '');
      await t.pump(const Duration(milliseconds: 200));

      // أول رقم = القسم، ثاني رقم = الإضبارة، ثالث رقم = التخصيص
      await t.enterText(k('manual_section_key'), '1');
      await t.pump(const Duration(milliseconds: 200));
      expect(box('manual_section'), 'الإدارة');
      await t.enterText(k('manual_fileref'), '2');
      await t.enterText(k('manual_spec'), '2');
      await t.pump(const Duration(milliseconds: 200));
      expect(has(k('manual_target_found')), isTrue);
      expect(t.widget<ChoiceChip>(k('manual_spec_2')).selected, isTrue);
      await shot('1_ref');
      expect(t.widget<Text>(k('manual_where')).data, 'المكان: الإدارة ← النقل ${showNumber('1/2/2')}');

      Future<void> choose(String field, String text) async {
        final chip = find.descendant(of: k('suggest_bar'), matching: find.text(text));
        expect(chip, findsOneWidget, reason: '$text ضمن المقترح لـ$field');
        await t.ensureVisible(chip);
        await t.pump(const Duration(milliseconds: 300));
        await t.tap(chip);
        await t.pump(const Duration(milliseconds: 100));
        final focus = tester(t, k(field));
        expect(focus, isTrue, reason: 'الكتابة تستمر في الخانة بعد الاختيار');
      }

      await t.ensureVisible(k('manual_unit'));
      await t.tap(k('manual_unit'));
      await t.pump(const Duration(milliseconds: 400));
      await shot('1_unit');
      await choose('manual_unit', 'مديرية الاختبار');
      expect(box('manual_unit'), 'مديرية الاختبار');

      await t.ensureVisible(k('manual_subject'));
      await t.tap(k('manual_subject'));
      await t.pump(const Duration(milliseconds: 300));
      await t.enterText(k('manual_subject'), 'نق');
      await t.pump(const Duration(milliseconds: 200));
      await choose('manual_subject', 'نقل');
      expect(box('manual_subject'), 'نقل ');
      await shot('2_subject');
      await choose('manual_subject', 'المنتسب');
      expect(box('manual_subject'), 'نقل المنتسب ');
      // الرجوع قبل الحفظ لا يضيّع الكتاب
      await t.binding.handlePopRoute();
      await t.pump(const Duration(milliseconds: 400));
      expect(has(k('leave_go')), isTrue);
      await t.tap(k('leave_stay'));
      await t.pump(const Duration(milliseconds: 400));
      expect((has(k('leave_go')), box('manual_subject')), (false, 'نقل المنتسب '));
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 5));
    });
  }
}

bool tester(WidgetTester t, Finder field) => t.state<EditableTextState>(find.descendant(of: field, matching: find.byType(EditableText))).widget.focusNode.hasFocus;
