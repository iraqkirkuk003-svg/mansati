import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/app_state.dart';
import 'package:nexa/core/batch/batch_edit.dart';
import 'package:nexa/core/file_kind.dart';
import 'package:nexa/core/file_store.dart';
import 'package:nexa/core/ids/templates.dart';
import 'package:nexa/core/tables/docx_builder.dart';
import 'package:nexa/core/tables/table_source.dart';
import 'package:nexa/core/transfer/lan.dart';
import 'package:nexa/features/batch/batch_screen.dart';
import 'package:nexa/features/editor/editor_screen.dart';
import 'package:nexa/features/fill/fill_screen.dart';
import 'package:nexa/features/ids/ids_screen.dart';
import 'package:nexa/features/persons/persons_screen.dart';
import 'package:nexa/features/reader/table_view.dart';
import 'package:nexa/features/search/search_screen.dart';
import 'package:nexa/features/transfer/transfer_screen.dart';
import 'package:nexa/main.dart';
import 'package:nexa/screens/lock_screen.dart';
import 'package:nexa/screens/settings_screen.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// الأقسام التي لم تُضغط أزرارها من قبل: كل أمر من الشاشة نفسها، والنتيجة من الملف أو الحالة.
class _Paths extends PathProviderPlatform with MockPlatformInterfaceMixin {
  _Paths(this.d);
  final String d;
  @override
  Future<String?> getApplicationSupportPath() async => d;
  @override
  Future<String?> getApplicationDocumentsPath() async => d;
  @override
  Future<String?> getDownloadsPath() async => d;
  @override
  Future<String?> getTemporaryPath() async => d;
}

void main() {
  late Directory tmp;
  late FileStore store;
  setUpAll(() async {
    tmp = Directory.systemTemp.createTempSync('nexa_sec');
    final m = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    for (final ch in ['plugins.flutter.io/path_provider', 'plugins.flutter.io/path_provider_windows']) {
      m.setMockMethodCallHandler(MethodChannel(ch), (call) async => tmp.path);
    }
    store = await FileStore.instance();
  });

  Finder k(String key) => find.byKey(Key(key));

  Future<void> until(WidgetTester t, bool Function() ok, String why) async {
    final clock = Stopwatch()..start(); // جهاز الفحص البطيء يأخذ وقته: دقيقة على الأقل قبل الحكم
    for (var i = 0; (i < 400 || clock.elapsed < const Duration(seconds: 60)) && !ok(); i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
      await t.pump(const Duration(milliseconds: 60));
    }
    expect(ok(), isTrue, reason: ok() ? why : '$why — الظاهر: ${[for (final e in find.byType(Text).evaluate()) (e.widget as Text).data ?? '…'].join(' | ')}');
    await t.pump(const Duration(milliseconds: 400));
  }

  /// اتصال حقيقي بخادم داخل الشاشة: الطلب خارج ساعة الاختبار، والشاشة تتحرك معه.
  Future<T> live<T>(WidgetTester t, Future<T> Function() f) async {
    T? out;
    Object? err;
    var done = false;
    Zone.root.run(() async {
      try {
        out = await f();
      } catch (e) {
        err = e;
      }
      done = true;
    });
    for (var i = 0; i < 600 && !done; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump(const Duration(milliseconds: 5));
    }
    if (err != null) throw err!;
    return out as T;
  }

  Future<void> settle(WidgetTester t, [int n = 8]) async {
    for (var i = 0; i < n; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  void size(WidgetTester t, [Size s = const Size(1300, 1600)]) {
    t.view.physicalSize = s;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
  }

  Future<void> host(WidgetTester t, Widget page) async {
    await t.pumpWidget(MaterialApp(
      builder: (_, c) => Directionality(textDirection: TextDirection.rtl, child: c!),
      home: Scaffold(body: Builder(builder: (c) => TextButton(onPressed: () => Navigator.push<void>(c, MaterialPageRoute(builder: (_) => page)), child: const Text('افتح')))),
    ));
    await t.tap(find.text('افتح'));
    await settle(t);
    expect(t.takeException(), isNull);
  }

  Future<StoredFile> put(WidgetTester t, String name, List<int> b) async => (await t.runAsync(() => store.add(name, Uint8List.fromList(b))))!;

  /// زر يفتح نافذة اختيار الملفات ← «من ملفاتي في نيكسا» ← الملفات المطلوبة.
  Future<void> pick(WidgetTester t, Finder button, List<StoredFile> files) async {
    await t.tap(button);
    await until(t, () => k('pick_store').evaluate().isNotEmpty, 'نافذة الاختيار');
    await t.tap(k('pick_store'));
    await until(t, () => k('pick_ok').evaluate().isNotEmpty, 'قائمة ملفاتي');
    for (final f in files) {
      await t.scrollUntilVisible(k('pick_${f.id}'), 200, scrollable: find.descendant(of: find.descendant(of: find.byType(AlertDialog), matching: find.byType(ListView)), matching: find.byType(Scrollable)).first);
      await t.tap(k('pick_${f.id}'));
      await t.pump();
    }
    await t.tap(k('pick_ok'));
    await settle(t, 12);
  }

  StoredFile newest(String part) => (store.files.where((f) => f.name.contains(part)).toList()..sort((a, b) => a.added.compareTo(b.added))).last;

  group('التعديل الجماعي', () {
    test('تغييران في الخلية نفسها: الاثنان يُطبّقان، وأ←ب مع ب←أ يبدّلهما', () {
      TableFile f(List<List<String>> r) => loadTableFile('a.csv', Uint8List.fromList(utf8.encode([for (final x in r) x.join(',')].join('\n'))));
      final t = f([
        ['الاسم', 'الوصف'],
        ['سعد', 'نقيب في بغداد'],
        ['علي', 'بغداد البصرة'],
      ]);
      final h = findReplaceAll(t, const [('نقيب', 'رائد'), ('بغداد', 'البصرة'), ('البصرة', 'بغداد')], wholeCell: false);
      expect([for (final x in h) x.after], ['رائد في البصرة', 'البصرة بغداد']);
      final w = findReplaceAll(t, const [('سعد', 'علي'), ('علي', 'سعد')]);
      expect([for (final x in w) x.after], ['علي', 'سعد']);
      expect(replaceParts('أَحمد و احمد 😀احمد', const [('احمد', 'س')]), 'س و س 😀س');
      expect(replaceParts('aXbX', const [('X', '😀')], normalized: false), 'a😀b😀');
      expect(replaceParts('نص', const [('غيره', 'x')]), isNull);
      expect(replaceParts('😀', const [('😀', '')]), '');
    });

    testWidgets('من الشاشة: تغييران، حذف الأول والتراجع، التطبيق على ملفين', timeout: const Timeout(Duration(seconds: 75)), (t) async {
      size(t);
      final a = await put(t, 'جماعي ١.csv', utf8.encode('الاسم,الموقع\nسعد,بغداد\nعلي,كركوك'));
      final b = await put(t, 'جماعي ٢.csv', utf8.encode('الاسم,الموقع\nحسن,بغداد'));
      await host(t, const BatchScreen());
      await pick(t, find.text('إضافة ملفات'), [a, b]);
      await until(t, () => find.textContaining('الملفات (2)').evaluate().isNotEmpty, 'أُضيف الملفان');
      await t.enterText(find.widgetWithText(TextFormField, 'القيمة الحالية').at(0), 'بغداد');
      await t.enterText(find.widgetWithText(TextFormField, 'القيمة الجديدة').at(0), 'البصرة');
      await t.tap(find.text('تغيير آخر في الوقت نفسه'));
      await t.pump();
      await t.enterText(find.widgetWithText(TextFormField, 'القيمة الحالية').at(1), 'كركوك');
      await t.enterText(find.widgetWithText(TextFormField, 'القيمة الجديدة').at(1), 'أربيل');
      await t.pump(const Duration(milliseconds: 400));
      expect(find.text('تعديل (3)'), findsOneWidget);
      // حذف الأول: الثاني يبقى بنصه هو، والتراجع يعيد الأول بنصه
      await t.tap(find.byTooltip('حذف هذا التعديل').first);
      await t.pump(const Duration(milliseconds: 400));
      expect(find.text('تعديل (1)'), findsOneWidget);
      expect(find.text('كركوك'), findsOneWidget);
      expect(find.text('بغداد'), findsNothing);
      await settle(t);
      await t.tap(find.text('تراجع'));
      await settle(t);
      expect(find.text('بغداد'), findsOneWidget);
      expect(find.text('تعديل (3)'), findsOneWidget);
      await t.tap(find.text('تعديل (3)'));
      await settle(t);
      expect(find.text('ستتغير 3 خلايا'), findsOneWidget);
      await t.tap(find.text('طبّق'));
      await until(t, () => find.text('اكتمل التعديل ✅').evaluate().isNotEmpty, 'انتهى');
      final out = newest('جماعي ١ (معدّل)');
      final rows = loadTableFile(out.name, File(out.path).readAsBytesSync()).sheets.first.rows;
      expect([for (final r in rows) r.last], ['الموقع', 'البصرة', 'أربيل']);
      expect(File(a.path).readAsStringSync(), contains('بغداد'), reason: 'الأصل لا يتغير');
    });
  });

  group('المحرر (CSV ونص)', () {
    testWidgets('CSV: تعديل، تراجع، إعادة، سؤال الخروج، حفظ، ثم خروج بلا سؤال', timeout: const Timeout(Duration(seconds: 75)), (t) async {
      size(t);
      final f = await put(t, 'جدول محرر.csv', utf8.encode('الاسم,العمر\n${[for (var i = 0; i < 80; i++) 'شخص $i,$i'].join('\n')}'));
      await host(t, Builder(builder: (c) => Scaffold(body: TextButton(onPressed: () => EditorScreen.openInEditor(c, f), child: const Text('حرر')))));
      await t.tap(find.text('حرر'));
      await until(t, () => find.byType(DataTableView).evaluate().isNotEmpty, 'انفتح الجدول');
      // البحث يبقى بعد التعديل
      await t.enterText(find.descendant(of: find.byType(DataTableView), matching: find.byType(TextField)), 'شخص 77');
      await t.pump();
      await t.tap(find.text('شخص 77').last);
      await settle(t);
      await t.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), 'شخص 77 معدّل');
      await t.tap(find.text('تم'));
      await settle(t);
      expect(find.text('شخص 77 معدّل'), findsOneWidget);
      expect(find.text('صف واحد'), findsOneWidget, reason: 'البحث والمكان لم يرجعا للبداية');
      await t.tap(find.byTooltip('تراجع'));
      await settle(t);
      expect(find.text('شخص 77 معدّل'), findsNothing);
      await t.tap(find.byTooltip('إعادة'));
      await settle(t);
      await t.pageBack();
      await settle(t);
      expect(find.text('تغييرات غير محفوظة'), findsOneWidget);
      await t.tap(find.text('البقاء'));
      await settle(t);
      await t.tap(find.byTooltip('حفظ نسخة'));
      await until(t, () => find.text('حُفظت النسخة ✅').evaluate().isNotEmpty, 'انحفظ');
      final out = newest('جدول محرر (معدّل)');
      expect(File(out.path).readAsStringSync(), contains('شخص 77 معدّل'));
      await t.tapAt(const Offset(5, 5));
      await settle(t);
      await t.pageBack();
      await settle(t);
      expect(find.text('تغييرات غير محفوظة'), findsNothing);
      expect(find.text('حرر'), findsOneWidget);
    });

    testWidgets('نص: الكتابة والسؤال والحفظ، والرجوع للنص الأصلي يلغي السؤال', timeout: const Timeout(Duration(seconds: 75)), (t) async {
      size(t);
      final f = await put(t, 'ملاحظة.txt', utf8.encode('الأصل'));
      await host(t, Builder(builder: (c) => Scaffold(body: TextButton(onPressed: () => EditorScreen.openInEditor(c, f), child: const Text('حرر')))));
      await t.tap(find.text('حرر'));
      await until(t, () => find.text('الأصل').evaluate().isNotEmpty, 'انفتح');
      await t.enterText(find.byType(TextField), 'الأصل وزيادة');
      await t.pump();
      await t.pageBack();
      await settle(t);
      expect(find.text('تغييرات غير محفوظة'), findsOneWidget);
      await t.tap(find.text('البقاء'));
      await settle(t);
      await t.tap(find.byTooltip('حفظ نسخة'));
      await until(t, () => find.text('حُفظت النسخة ✅').evaluate().isNotEmpty, 'انحفظ');
      expect(File(newest('ملاحظة (معدّل)').path).readAsStringSync(), 'الأصل وزيادة');
      await t.tapAt(const Offset(5, 5));
      await settle(t);
      await t.enterText(find.byType(TextField), 'غيره');
      await t.pump();
      await t.enterText(find.byType(TextField), 'الأصل وزيادة');
      await t.pump();
      await t.pageBack();
      await settle(t);
      expect(find.text('حرر'), findsOneWidget, reason: 'نفس المحفوظ: يخرج بلا سؤال');
    });

    testWidgets('ملفات تالفة أو محذوفة: رسالة واضحة، ولا دوران بلا نهاية', timeout: const Timeout(Duration(seconds: 75)), (t) async {
      size(t);
      for (final (name, bytes) in [
        ('تالف.docx', [1, 2, 3, 4]),
        ('تالف.xlsx', utf8.encode('PK مو إكسل')),
        ('قديم تالف.xls', [0xD0, 0xCF, 0x11, 0xE0, 1, 2, 3]),
        ('محذوف.csv', utf8.encode('أ,ب')),
        ('محذوف.txt', utf8.encode('أ')),
      ]) {
        final f = await put(t, name, bytes);
        final sf = StoredFile(
            id: f.id, name: f.name, size: f.size, added: f.added, path: f.path,
            kind: name.endsWith('docx') ? FileKind.word : name.contains('.xls') ? FileKind.excel : f.kind);
        if (name.startsWith('محذوف')) File(f.path).deleteSync();
        await host(t, Builder(builder: (c) => Scaffold(body: TextButton(onPressed: () => EditorScreen.openInEditor(c, sf), child: const Text('حرر')))));
        await t.tap(find.text('حرر'));
        await until(
            t,
            () =>
                find.byType(CircularProgressIndicator).evaluate().isEmpty &&
                (find.textContaining('تعذّر').evaluate().isNotEmpty || find.text('حدث خطأ').evaluate().isNotEmpty || find.textContaining('غير').evaluate().isNotEmpty || find.textContaining('ليس ملف').evaluate().isNotEmpty),
            name);
        expect(t.takeException(), isNull, reason: name);
        await t.pumpWidget(const SizedBox());
      }
    });
  });

  testWidgets('التعبئة: قالب وبيانات من الشاشة ← ملف وورد لكل صف وPDF واحد، والملفات المؤقتة تُحذف', timeout: const Timeout(Duration(minutes: 3)), (t) async {
    size(t);
    final tpl = await put(t, 'قالب تعبئة.docx', buildDocx(title: 'أمر', paragraphs: ['الاسم: {{الاسم}}', 'الرتبة: {{الرتبة}}'], table: const []));
    final data = await put(t, 'بيانات تعبئة.csv', utf8.encode('الاسم,الرتبة\nسعد حسن,نقيب\nعلي كريم,رائد'));
    final bad = await put(t, 'قالب خربان.docx', [0x50, 0x4B, 3, 4, 9, 9, 9]);
    int temps() => Directory.systemTemp.listSync().where((e) => RegExp(r'[/\\]fill[A-Za-z0-9]+$').hasMatch(e.path)).length;
    final before = temps();
    await host(t, const FillScreen());
    if (bad.kind == FileKind.word) {
      await pick(t, find.text('اختر القالب'), [bad]);
      await until(t, () => find.text('حدث خطأ').evaluate().isNotEmpty, 'قالب تالف: رسالة');
      await t.tap(find.text('حسناً'));
      await settle(t);
    }
    await pick(t, find.text('اختر القالب'), [tpl]);
    await until(t, () => find.textContaining('الحقول: الاسم').evaluate().isNotEmpty, 'الحقول');
    await pick(t, find.text('٢. اختر ملف البيانات'), [data]);
    await until(t, () => k('fill_count').evaluate().isNotEmpty, 'العدد');
    expect(t.widget<Text>(k('fill_count')).data, contains('سيُنشأ ملفان'));
    await t.tap(find.text('املأ'));
    await until(t, () => find.text('اكتملت التعبئة ✅').evaluate().isNotEmpty, 'انتهت');
    expect(store.files.where((f) => f.name.startsWith('قالب تعبئة - ') && f.name.endsWith('.docx')).length, 2);
    final pdf = newest('الكل (2).pdf');
    expect(String.fromCharCodes(File(pdf.path).readAsBytesSync().take(5)), '%PDF-');
    expect(temps(), before, reason: 'ملفات PDF المؤقتة فيها بيانات الناس');
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('ملفات الأشخاص: إضافة، اسم فارغ، بحث، تعديل، ربط ملف وفكّه، حذف', timeout: const Timeout(Duration(seconds: 75)), (t) async {
    size(t);
    SharedPreferences.setMockInitialValues({});
    final f = await put(t, 'هوية سعد.txt', utf8.encode('x'));
    await host(t, const PersonsScreen());
    await t.tap(find.text('شخص جديد').last);
    await settle(t);
    await t.tap(find.text('حفظ'));
    await settle(t);
    expect(find.text('اكتب الاسم'), findsOneWidget, reason: 'اسم فارغ: رسالة لا صمت');
    await t.enterText(find.widgetWithText(TextField, 'الاسم الكامل'), 'سعد حسن');
    await t.enterText(find.widgetWithText(TextField, 'الرقم الإحصائي (اختياري)'), '١٢٣٤٥');
    await t.tap(find.text('حفظ'));
    await settle(t);
    expect((await loadPersons()).single.name, 'سعد حسن');
    await t.enterText(find.byType(TextField), '12345');
    await settle(t);
    expect(find.text('سعد حسن'), findsOneWidget, reason: 'الأرقام العربية = الغربية');
    await t.enterText(find.byType(TextField), 'غيره');
    await settle(t);
    expect(find.text('لا نتائج لهذا البحث'), findsOneWidget);
    await t.enterText(find.byType(TextField), '');
    await settle(t);
    await t.tap(find.text('سعد حسن'));
    await settle(t);
    await pick(t, find.text('إضافة ملفات'), [f]);
    await until(t, () => find.text('هوية سعد.txt').evaluate().isNotEmpty, 'انربط');
    expect((await loadPersons()).single.files, [f.id]);
    await t.tap(find.byTooltip('إزالة من ملف الشخص'));
    await settle(t);
    expect((await loadPersons()).single.files, isEmpty);
    await t.pageBack();
    await settle(t);
    await t.tap(find.byTooltip('تعديل'));
    await settle(t);
    await t.enterText(find.widgetWithText(TextField, 'الاسم الكامل'), 'سعد كريم');
    await t.tap(find.text('حفظ'));
    await settle(t);
    expect((await loadPersons()).single.name, 'سعد كريم');
    await t.tap(find.byTooltip('تعديل'));
    await settle(t);
    await t.tap(find.text('حذف'));
    await settle(t);
    expect((await loadPersons()).length, 1, reason: 'الحذف يسأل أولاً');
    await t.tap(find.text('حذف').last);
    for (var i = 0; i < 200 && (await loadPersons()).isNotEmpty; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump(const Duration(milliseconds: 20));
    }
    await settle(t);
    expect(await loadPersons(), isEmpty);
    expect(t.takeException(), isNull);
    await t.pump(const Duration(seconds: 2));
  });

  testWidgets('البحث الشامل: داخل الملفات، ملف محذوف لا يوقفه، وبحث جديد لا يختلط بالسابق', timeout: const Timeout(Duration(seconds: 75)), (t) async {
    size(t);
    await put(t, 'بحث أ.txt', utf8.encode('سطر\nالكلمة العجيبة زمردة هنا'));
    await put(t, 'بحث ب.csv', utf8.encode('الاسم,القيمة\nياقوتة,5'));
    final gone = await put(t, 'محذوف بحث.txt', utf8.encode('زمردة'));
    File(gone.path).deleteSync();
    await host(t, const SearchScreen());
    await t.enterText(find.byType(TextField), 'زمرده');
    await t.tap(k('search_go'));
    await t.pump();
    await until(t, () => find.byType(LinearProgressIndicator).evaluate().isEmpty, 'انتهى');
    expect(find.textContaining('بحث أ'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'زمردة');
    await t.tap(k('search_go'));
    await t.enterText(find.byType(TextField), 'ياقوته');
    await t.tap(k('search_go'));
    await t.pump();
    await until(t, () => find.byType(LinearProgressIndicator).evaluate().isEmpty, 'انتهى الثاني');
    expect(find.textContaining('بحث ب'), findsOneWidget);
    expect(find.textContaining('بحث أ'), findsNothing, reason: 'نتائج البحث السابق لا تختلط');
    await t.enterText(find.byType(TextField), 'شيء غير موجود أبداً ٩٩٩');
    await t.testTextInput.receiveAction(TextInputAction.search);
    await t.pump();
    await until(t, () => find.text('لم نجد شيئاً').evaluate().isNotEmpty, 'لا نتائج');
    expect(t.takeException(), isNull);
  });

  testWidgets('قوالب المستمسكات: قيم خاطئة برسالة، أرقام عربية، تعديل المدمج واستعادته، حذف المضاف', timeout: const Timeout(Duration(seconds: 75)), (t) async {
    size(t);
    SharedPreferences.setMockInitialValues({});
    Future<List<IdTemplate>> all() async => TemplateStore(await SharedPreferences.getInstance()).all();
    await host(t, const IdsScreen(start: 2));
    await t.tap(find.text('قالب جديد').last);
    await settle(t);
    await t.tap(find.text('حفظ'));
    await settle(t);
    expect(find.text('اكتب اسم القالب'), findsOneWidget);
    expect(find.text('اكتب رقماً من 5 إلى 420'), findsOneWidget);
    await t.enterText(find.widgetWithText(TextField, 'الاسم'), 'هوية النقابة');
    await t.enterText(find.widgetWithText(TextField, 'العرض (ملم)'), '٨٥٫٦');
    await t.enterText(find.widgetWithText(TextField, 'الارتفاع (ملم)'), '٥٤');
    await t.tap(find.text('له وجه وظهر'));
    await t.pump();
    await t.tap(find.text('حفظ'));
    await settle(t);
    final mine = (await all()).firstWhere((x) => x.name == 'هوية النقابة');
    expect((mine.widthMm, mine.heightMm, mine.twoSided), (85.6, 54.0, true));
    final b = (await all()).first;
    await t.tap(find.text(b.name).first);
    await settle(t);
    await t.enterText(find.widgetWithText(TextField, 'العرض (ملم)'), '90');
    await t.tap(find.text('حفظ'));
    await settle(t);
    expect((await all()).firstWhere((x) => x.id == b.id).widthMm, 90);
    await t.tap(find.text(b.name).first);
    await settle(t);
    await t.tap(find.text('استعادة القياس الأصلي'));
    await settle(t);
    expect((await all()).firstWhere((x) => x.id == b.id).widthMm, b.widthMm);
    await t.tap(find.text('هوية النقابة'));
    await settle(t);
    await t.tap(find.text('حذف'));
    await settle(t);
    expect((await all()).any((x) => x.name == 'هوية النقابة'), isFalse);
    await t.pump(const Duration(seconds: 2));
    expect(t.takeException(), isNull);
  });

  testWidgets('النقل بالواي فاي من الشاشتين: إرسال ملف حقيقي بالرمز، ورمز خاطئ، والمنفذ يُغلق بعد الخروج', timeout: const Timeout(Duration(seconds: 75)), (t) async {
    size(t, const Size(1300, 2200));
    HttpOverrides.global = null; // شبكة حقيقية داخل الجهاز نفسه
    PathProviderPlatform.instance = _Paths(tmp.path);
    await host(t, const TransferScreen());
    await until(t, () => k('rx_code').evaluate().isNotEmpty || find.textContaining('لم نجد شبكة').evaluate().isNotEmpty, 'الاستقبال يعمل');
    final pin = [for (final e in find.byType(SelectableText).evaluate()) (e.widget as SelectableText).data ?? ''].firstWhere((x) => RegExp(r'^\d{6}$').hasMatch(x));
    expect(await live(t, () => ping('127.0.0.1:$defaultPort')), isTrue);
    final data = Uint8List.fromList([for (var i = 0; i < 200000; i++) i & 0xFF]);
    await live(t, () => sendFile('127.0.0.1:$defaultPort', pin, 'مرسل 50%.bin', data));
    await until(t, () => find.textContaining('✅ مرسل').evaluate().isNotEmpty, 'وصل');
    final got = newest('مرسل 50%');
    expect(File(got.path).readAsBytesSync(), data);
    Object? err;
    try {
      await live(t, () => sendFile('127.0.0.1:$defaultPort', '000000', 'x', data));
    } catch (e) {
      err = e;
    }
    expect('$err', 'الرمز خاطئ');
    // من تبويب الإرسال: بلا بيانات ← رسالة واضحة
    await t.tap(find.text('إرسال'));
    await settle(t);
    await pick(t, find.text('من ملفاتي في نيكسا'), [got]);
    await until(t, () => find.textContaining('اختر الجهاز').evaluate().isNotEmpty, 'رسالة ناقصة');
    await t.pageBack();
    await settle(t, 12);
    expect(await live(t, () => ping('127.0.0.1:$defaultPort')), isFalse, reason: 'الاستقبال يتوقف عند الخروج');
    // خروج سريع أثناء التشغيل: لا يبقى المنفذ مفتوحاً
    await t.tap(find.text('افتح'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    await t.pageBack();
    await settle(t, 25);
    expect(await live(t, () => ping('127.0.0.1:$defaultPort')), isFalse, reason: 'خروج أثناء بدء التشغيل');
  });

  group('الإعدادات والقفل', () {
    Future<AppState> app(WidgetTester t, [Map<String, Object> prefs = const {}]) async {
      SharedPreferences.setMockInitialValues({'onboarded': true, ...prefs});
      final s = AppState(await SharedPreferences.getInstance());
      await t.pumpWidget(MansatiApp(state: s));
      await settle(t, 12);
      return s;
    }

    testWidgets('كل خيار بالإعدادات يُضغط ويبقى بعد إعادة التشغيل', timeout: const Timeout(Duration(seconds: 75)), (t) async {
      size(t, const Size(500, 4200));
      final s = await app(t);
      t.state<NavigatorState>(find.byType(Navigator).first).push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen()));
      await settle(t);
      Future<AppState> again() async => AppState(await SharedPreferences.getInstance());
      for (final v in ['dark', 'light', 'khaki', 'gold', 'goldLight']) {
        await t.tap(k('appearance_$v'));
        await settle(t);
        expect(s.appearance, v);
        expect((await again()).appearance, v, reason: 'يبقى بعد إعادة التشغيل');
        expect(t.widget<ChoiceChip>(k('appearance_$v')).selected, isTrue);
      }
      await t.tap(k('glass_on'));
      await settle(t);
      expect(s.glass, isFalse);
      expect(k('glass_level'), findsNothing);
      expect((await again()).glass, isFalse);
      await t.tap(k('glass_on'));
      await settle(t);
      await t.drag(k('glass_level'), const Offset(-600, 0));
      await settle(t);
      final lv = s.glassLevel;
      expect(lv == 0 || lv == 1, isTrue);
      expect((await again()).glassLevel, lv);
      for (final (part, get) in [('shine', (AppState x) => x.glassShine), ('color', (AppState x) => x.glassColor), ('blur', (AppState x) => x.glassBlur)]) {
        await t.ensureVisible(k('glass_$part'));
        await settle(t);
        await t.drag(k('glass_$part'), const Offset(-600, 0));
        await settle(t);
        expect(get(s) == 0 || get(s) == 1, isTrue, reason: part);
        expect(get(await again()), get(s), reason: part);
      }
      await t.ensureVisible(k('glass_preset_زجاج آيفون'));
      await settle(t);
      await t.tap(k('glass_preset_زجاج آيفون'));
      await settle(t);
      expect((s.glassLevel, s.glassShine, (await again()).glassColor), (0.78, 1.0, 0.8));
      for (final want in [true, false]) {
        await t.tap(find.textContaining('الأرقام في الملفات'));
        await settle(t);
        expect((await SharedPreferences.getInstance()).getBool('arabic_digits'), want);
      }
      for (final key in ['open_history', 'settings_transfer', 'settings_drive']) {
        await t.tap(k(key));
        await settle(t);
        expect(find.byType(SettingsScreen), findsNothing, reason: key);
        expect(t.takeException(), isNull, reason: key);
        await t.binding.handlePopRoute();
        await settle(t);
        expect(find.byType(SettingsScreen), findsOneWidget);
      }
      // البصمة لا تُفعَّل بلا رمز
      expect(t.widget<SwitchListTile>(find.widgetWithText(SwitchListTile, 'البصمة أو الوجه')).onChanged, isNull);
    });

    testWidgets('الرمز السري: أرقام عربية، غير متطابق، تغيير، إيقاف بالرمز الحالي، والقفل يغطي كل الصفحات', timeout: const Timeout(Duration(seconds: 75)), (t) async {
      size(t, const Size(500, 2600));
      final s = await app(t);
      final nav = t.state<NavigatorState>(find.byType(Navigator).first);
      nav.push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen()));
      await settle(t);
      debugPrint('رمز: خطوة 1');
      await t.ensureVisible(find.text('قفل بالرمز السري'));
      await t.tap(find.text('قفل بالرمز السري'));
      await settle(t);
      debugPrint('رمز: خطوة 2');
      await t.enterText(k('pin_new'), '١٢');
      await t.tap(k('pin_save'));
      await settle(t);
      debugPrint('رمز: خطوة 3');
      expect(find.text('يجب أن يكون الرمز 4 أرقام على الأقل'), findsOneWidget);
      await t.enterText(k('pin_new'), '١٢٣٤');
      await t.enterText(k('pin_again'), '1235');
      await t.tap(k('pin_save'));
      await settle(t);
      debugPrint('رمز: خطوة 4');
      expect(find.text('الرمزان غير متطابقين'), findsOneWidget);
      await t.enterText(k('pin_again'), '1234');
      await t.tap(k('pin_save'));
      await until(t, () => s.lockEnabled, 'انقفل');
      debugPrint('رمز: خطوة 5');
      expect(s.locked, isFalse);
      final p = await SharedPreferences.getInstance();
      expect(p.getString('pin_hash'), isNot(contains('1234')));

      // فوق الإعدادات صفحة، وفوقها نافذة: القفل يغطي الكل، والرجوع لا يغلقها
      nav.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('سر مهم'))));
      await settle(t);
      debugPrint('رمز: خطوة 6');
      final platform = <String>[];
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
        platform.add(c.method);
        return null;
      });
      s.lock();
      debugPrint('رمز: خطوة 7');
      await settle(t);
      debugPrint('رمز: خطوة 8');
      expect(find.byType(LockScreen), findsOneWidget);
      expect(find.text('سر مهم'), findsNothing, reason: 'المحتوى لا يظهر تحت القفل');
      expect(await t.binding.handlePopRoute(), isTrue);
      expect(platform, contains('SystemNavigator.pop'), reason: 'الرجوع وهو مقفل يخرج من البرنامج ولا يكشف الصفحة');
      await settle(t);
      debugPrint('رمز: خطوة 9');
      // رمز خاطئ من لوحة المفاتيح، ثم الصحيح
      for (final d in [LogicalKeyboardKey.digit9, LogicalKeyboardKey.digit9, LogicalKeyboardKey.digit9, LogicalKeyboardKey.digit9]) {
        await t.sendKeyEvent(d);
      }
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await until(t, () => find.text('الرمز خاطئ، حاول مرة أخرى').evaluate().isNotEmpty, 'خطأ');
      debugPrint('رمز: خطوة 10');
      for (final d in ['1', '2', '3']) {
        await t.tap(find.descendant(of: find.byType(LockScreen), matching: find.text(d)));
        await t.pump();
      }
      await t.sendKeyEvent(LogicalKeyboardKey.digit4);
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await until(t, () => !s.locked, 'انفتح');
      debugPrint('رمز: خطوة 11');
      expect(find.text('سر مهم'), findsOneWidget, reason: 'يرجع لنفس الصفحة');
      nav.pop();
      await settle(t);
      debugPrint('رمز: خطوة 12');

      // تغيير الرمز: لا يقبل بلا الرمز الحالي
      await t.tap(find.text('تغيير الرمز السري'));
      await settle(t);
      debugPrint('رمز: خطوة 13');
      await t.enterText(k('pin_current'), '0000');
      await t.tap(k('pin_current_ok'));
      await until(t, () => find.text('الرمز خاطئ').evaluate().isNotEmpty, 'الحالي خاطئ');
      debugPrint('رمز: خطوة 14');
      await t.enterText(k('pin_current'), '١٢٣٤');
      await t.tap(k('pin_current_ok'));
      await until(t, () => k('pin_new').evaluate().isNotEmpty, 'الجديد');
      debugPrint('رمز: خطوة 15');
      await t.enterText(k('pin_new'), '5678');
      await t.enterText(k('pin_again'), '5678');
      await t.tap(k('pin_save'));
      await settle(t, 20);
      expect(await t.runAsync(() => s.checkPin('5678')), isTrue);
      expect(await t.runAsync(() => s.checkPin('1234')), isFalse);
      // إيقاف القفل
      await t.tap(find.text('قفل بالرمز السري'));
      await settle(t);
      debugPrint('رمز: خطوة 16');
      await t.enterText(k('pin_current'), '5678');
      await t.tap(k('pin_current_ok'));
      await until(t, () => !s.lockEnabled, 'توقف القفل');
      debugPrint('رمز: خطوة 17');
      await t.pump(const Duration(seconds: 2));
      expect(t.takeException(), isNull);
    });
  });
}
