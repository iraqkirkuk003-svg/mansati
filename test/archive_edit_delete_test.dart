import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_delete.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_text.dart';
import 'package:nexa/core/archive/folder_refs.dart';
import 'package:nexa/core/archive/manual_doc.dart';
import 'package:nexa/core/archive/section_keys.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:nexa/features/archive/archive_screen.dart';
import 'package:nexa/features/archive/reference_screen.dart';
import 'package:nexa/glass.dart';
import 'package:nexa/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'screens_test.dart' show loadFonts;

/// إضافة وتعديل وحذف: إضبارة وقسم وسنة ومفتاح ومرجع، من الشاشات وبنتائجها على القرص. بيانات وهمية.
void main() {
  final sep = Platform.pathSeparator;
  final jpg = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');
  late Directory docs;
  late ArchiveCtx c;
  ArchiveStore st() => c.store;
  Finder k(String x) => find.byKey(Key(x));
  bool has(Finder f) => f.evaluate().isNotEmpty;

  /// نص كل نماذج القسم (سجلاته وفهرسه).
  String sectionText(String section, {String year = '2027'}) {
    final sb = StringBuffer();
    for (final f in Directory('${st().root.path}$sep$year$sep$section').listSync().whereType<File>()) {
      for (final e in ZipDecoder().decodeBytes(f.readAsBytesSync()).files) {
        if (e.isFile && e.name.endsWith('.xml')) sb.write(utf8.decode(e.content as List<int>, allowMalformed: true));
      }
    }
    return westernDigits(sb.toString().replaceAll(RegExp('[\u200e\u200f\u202a-\u202e\u2066-\u2069]'), ''));
  }

  Future<void> until(WidgetTester t, bool Function() ok, String why, {int max = 900}) async {
    final clock = Stopwatch()..start(); // جهاز الفحص البطيء يأخذ وقته: دقيقة على الأقل قبل الحكم
    for (var i = 0; (i < max || clock.elapsed < const Duration(seconds: 60)) && !ok(); i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await t.pump(const Duration(milliseconds: 60));
    }
    expect(ok(), isTrue, reason: why);
  }

  Future<void> tap(WidgetTester t, String key) async {
    await until(t, () => has(k(key)), 'زر $key');
    await t.ensureVisible(k(key).first);
    await t.pump(const Duration(milliseconds: 350));
    await t.tap(k(key).first);
    await t.pump(const Duration(milliseconds: 60));
    await t.pump(const Duration(milliseconds: 400));
  }

  final shotKey = GlobalKey();
  Widget app(Widget child) => RepaintBoundary(
        key: shotKey,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: applyGlass(buildTheme(Brightness.light, gold: true), 0.55, glassColors(dark: false, gold: true)),
          builder: (_, c) => Directionality(textDirection: TextDirection.rtl, child: c!),
          home: child,
        ),
      );

  Future<void> shot(WidgetTester t, String n) async {
    final im = await t.runAsync(() => (shotKey.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage());
    final b = await t.runAsync(() => im!.toByteData(format: ui.ImageByteFormat.png));
    Directory('build/test_out/responsive').createSync(recursive: true);
    File('build/test_out/responsive/edit_$n.png').writeAsBytesSync(b!.buffer.asUint8List());
  }

  Future<ArchiveCtx> open() async {
    docs = Directory.systemTemp.createTempSync('ed');
    for (final ch in ['plugins.flutter.io/path_provider', 'plugins.flutter.io/path_provider_windows']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(ch), (_) async => docs.path);
    }
    final x = await ArchiveCtx.open('${docs.path}$sepالأرشفة والترحيل');
    final s = x.store..ownUnit = 'الفوج التجريبي';
    final y = s.addYear(2027), a = s.addSection(y.id, 'الإدارة'), m = s.addSection(y.id, 'الميرة');
    final f1 = s.addFolder(a.id, 'نقل وتعيين الضباط', '1/2/1');
    s.addFolder(a.id, 'عام', '1/47');
    s.addFolder(m.id, 'الأرزاق', '4/1');
    setFolderRefs(s, 'الإدارة', [FolderRef('نقل وتعيين الضباط', '1/2/1'), FolderRef('عام', '1/47')]);
    final img = File('${docs.path}${sep}a.jpg')..writeAsBytesSync(jpg);
    final d = await s.addDoc(f1, DocKind.outgoing, [img], number: '10', fileRef: '1/2/1', date: '2027/1/2', subject: 'كتاب مصور عشرة');
    s.approve(d);
    await addManualDoc(s, f1, DocKind.incoming, number: '11', date: '2027/1/3', subject: 'كتاب مكتوب', unit: 'اللواء التجريبي');
    s.trash((await addManualDoc(s, f1, DocKind.incoming, number: '12', date: '2027/1/3', subject: 'في السلة', unit: 'اللواء التجريبي')).doc);
    await x.commit(registers: s.folders);
    return x;
  }

  ArchiveFolder? byNum(String n) => st().folders.where((f) => numberKey(f.number) == n).firstOrNull;
  Directory dirOf(ArchiveFolder f) => Directory('${st().root.path}$sep${st().folderPath(f)}');

  setUpAll(loadFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() async => ArchiveCtx.close());

  test('حذف نهائي لإضبارة: وثائقها وصورها ونماذجها تُمسح، وملف المستخدم يبقى، والقسم يُكتب بدونها، ويبقى بعد الفتح من جديد', () async {
    c = await open();
    final f = byNum('1/2/1')!, dir = dirOf(f);
    final own = File('${dir.path}${sep}ملاحظاتي.txt')..writeAsStringSync('لي');
    final photo = st().docs.firstWhere((d) => d.number == '10').pages.single;
    expect(File('${st().root.path}$sep$photo').existsSync(), isTrue);
    final sec = st().sectionOf(f);
    expect(await removeFromArchive(st(), folders: [f]), 3);
    c.rewrite(sec);
    await c.commit();
    expect(File('${st().root.path}$sep$photo').existsSync(), isFalse);
    expect(own.existsSync(), isTrue, reason: 'ملف المستخدم لا يُمس');
    expect(dir.listSync(recursive: true).whereType<File>().map((x) => x.path.split(sep).last), ['ملاحظاتي.txt']);
    expect(sectionText('الإدارة'), isNot(contains('كتاب مصور عشرة')));
    final again = await ArchiveStore.open(st().root);
    expect(again.folders.length, 2);
    expect(again.docs, isEmpty);
  });

  test('نقل إضبارة إلى قسم آخر: مجلدها وصورها ووثائقها معها، والسجلات تتبدل في القسمين', () async {
    c = await open();
    final f = byNum('1/2/1')!, to = st().sections.firstWhere((x) => x.name == 'الميرة'), from = st().sectionOf(f), old = dirOf(f);
    await st().renameFolder(f, f.name, '4/2', section: to);
    c.rewrite(from);
    await c.commit(registers: [f]);
    expect(old.existsSync(), isFalse);
    expect(dirOf(f).path, contains('الميرة'));
    for (final d in st().docs) {
      for (final p in d.pages) {
        expect(File('${st().root.path}$sep$p').existsSync(), isTrue, reason: p);
      }
    }
    expect(sectionText('الإدارة'), isNot(contains('كتاب مصور عشرة')));
    expect(sectionText('الميرة'), contains('كتاب مصور عشرة'));
    expect(st().docs.map((d) => numberKey(d.fileRef)).toSet(), {'4/2'});
  });

  testWidgets('من الشاشة: حذف إضبارة بنقل وثائقها، ثم الفارغة، ثم القسم بمفتاحه واسمه، ثم السنة', (t) async {
    t.view.physicalSize = const Size(412, 2200);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    c = (await t.runAsync(open))!;
    await t.pumpWidget(app(const ArchiveScreen()));
    await until(t, () => has(k('archive_folder_1/2/1')), 'الشاشة');
    bool idle() => !has(k('delete_dialog')) && !has(find.byType(CircularProgressIndicator)) && !has(find.byType(LinearProgressIndicator));

    // فيها وثائق: الحذف النهائي مقفول بلا كلمة «حذف»، والنقل يحفظها كلها
    await tap(t, 'archive_folder_edit_1/2/1');
    await shot(t, 'folder_dialog');
    await tap(t, 'rename_delete');
    await shot(t, 'delete_docs');
    expect(t.widget<FilledButton>(k('delete_yes')).onPressed, isNull);
    await tap(t, 'delete_move');
    await t.enterText(k('pick_folder_search'), '٤٧');
    await t.pump();
    await tap(t, 'pick_folder_${byNum('1/47')!.id}');
    await until(t, () => byNum('1/2/1') == null && idle() && has(find.textContaining('حُذف:')), 'حذف بالنقل');
    expect(st().docs.length, 3);
    expect(st().docs.every((d) => d.folderId == byNum('1/47')!.id && numberKey(d.fileRef) == '1/47'), isTrue);
    expect(folderRefsFor(st(), 'الإدارة').map((r) => r.number), ['1/47'], reason: 'حُذفت من المرجع');
    expect(sectionText('الإدارة'), contains('كتاب مصور عشرة'));

    // القسم: اسم ومفتاح
    await tap(t, 'archive_edit_section_الميرة');
    await shot(t, 'section_dialog');
    await t.enterText(k('section_edit_name'), 'التموين');
    await t.enterText(k('section_edit_key'), '١');
    await tap(t, 'section_edit_ok');
    await until(t, () => has(find.textContaining('لكل قسم مفتاح واحد')), 'مفتاح مستخدم يُرفض');
    await tap(t, 'archive_edit_section_الميرة');
    await t.enterText(k('section_edit_name'), 'التموين');
    await t.enterText(k('section_edit_key'), '٤٠');
    await tap(t, 'section_edit_ok');
    await until(t, () => has(k('archive_section_التموين')) && idle(), 'تعديل القسم');
    expect(SectionKeys.of(st()).sectionFor('40/3'), 'التموين');

    // حذف القسم (فارغ من الوثائق)
    final secDir = Directory('${st().root.path}${sep}2027$sepالتموين');
    expect(secDir.existsSync(), isTrue);
    await tap(t, 'archive_edit_section_التموين');
    await tap(t, 'section_edit_delete');
    await tap(t, 'delete_yes');
    await until(t, () => st().sections.length == 1 && idle() && !has(k('archive_section_التموين')), 'حذف القسم');
    expect(secDir.existsSync(), isFalse, reason: 'مجلده ونماذجه');

    // حذف السنة نهائياً بكلمة «حذف»
    await tap(t, 'archive_year_pick');
    await tap(t, 'archive_year_edit');
    await tap(t, 'archive_year_delete');
    await t.enterText(k('delete_word'), 'حذف');
    await t.pump();
    await tap(t, 'delete_yes');
    await until(t, () => st().years.isEmpty && idle(), 'حذف السنة');
    expect(st().docs, isEmpty);
    await until(t, () => !Directory('${st().root.path}${sep}2027').existsSync(), 'مجلد السنة');
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  });

  testWidgets('المرجع بالكتابة: قسم جديد بمفتاحه وأضابيره يُحفظ ويُنشأ في السنة، ويُعدّل ويُحذف', (t) async {
    t.view.physicalSize = const Size(412, 7000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    c = (await t.runAsync(open))!;
    await t.pumpWidget(app(ReferenceScreen(ctx: c)));
    await t.tap(k('ref_part_folders'));
    await t.pump(const Duration(milliseconds: 400));
    await tap(t, 'refs_by_hand');
    await tap(t, 'refs_save');
    expect(has(find.textContaining('اكتب إضبارة واحدة على الأقل')), isTrue);
    await t.enterText(k('refs_group_section_0'), 'الهندسة');
    await t.enterText(k('refs_group_key_0'), '٩');
    await t.enterText(k('refs_name_0_0'), 'الأبنية');
    await t.enterText(k('refs_number_0_0'), '٩/١');
    await t.enterText(k('refs_name_0_1'), 'الطرق');
    await t.enterText(k('refs_number_0_1'), '٩/٢');
    await t.pump();
    await shot(t, 'refs_by_hand');
    await tap(t, 'refs_save');
    await tap(t, 'refs_apply');
    await tap(t, 'refs_result_ok');
    await until(t, () => has(k('refs_section_الهندسة')), 'رجع إلى المرجع');
    expect(folderRefsFor(st(), 'الهندسة').map((r) => '${r.name} ${r.number}'), ['الأبنية 9/1', 'الطرق 9/2']);
    expect(st().sectionOf(byNum('9/2')!).name, 'الهندسة');
    expect(SectionKeys.of(st()).keyOf('الهندسة'), '9');
    await shot(t, 'reference');
    await tap(t, 'refs_delete_الهندسة');
    await tap(t, 'refs_delete_yes');
    await until(t, () => !has(k('refs_section_الهندسة')), 'حذف المرجع');
    expect(byNum('9/1'), isNotNull, reason: 'الأضابير الموجودة لا تتغير');
    // مفتاح قسم من صفحة المرجع
    await t.binding.handlePopRoute();
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(k('ref_part_keys'));
    await t.pump(const Duration(milliseconds: 400));
    await tap(t, 'section_key_الميرة');
    await t.enterText(k('ref_ask_field'), '14');
    await tap(t, 'ref_ask_ok');
    await until(t, () => SectionKeys.of(st()).keyOf('الميرة') == '14', 'المفتاح');
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
  });
}
