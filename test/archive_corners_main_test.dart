import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_excel.dart';
import 'package:nexa/core/archive/archive_index.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_sync.dart';
import 'package:nexa/core/archive/archive_text.dart';
import 'package:nexa/core/archive/folder_refs.dart';
import 'package:nexa/core/archive/manual_doc.dart';
import 'package:nexa/core/archive/section_keys.dart';
import 'package:nexa/core/tables/xlsx_builder.dart';
import 'package:nexa/app_state.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:nexa/features/archive/archive_screen.dart';
import 'package:nexa/features/archive/reference_screen.dart';
import 'package:nexa/features/common/pick_files.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'accounts_test.dart' show FakeAccounts;
import 'helpers/archive_ui.dart';
import 'helpers/crawl.dart' show NoPicker;
import 'screens_test.dart' show loadFonts;

/// زوايا شاشة الأرشيف الرئيسية والمرجع والنماذج والنقل: كل زر بنتيجته الحقيقية (طلب عباس 31 ديسمبر 2026). بيانات وهمية.
void main() {
  late ArchiveCtx c;
  ArchiveStore st() => ArchiveCtx.current?.store ?? c.store;
  setUpAll(loadFonts);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    NoPicker.pickDir = null;
    FilePickerPlatform.instance = NoPicker();
  });
  tearDown(() {
    debugPickFiles = null;
    screenIndic = false;
    ArchiveCtx.close();
  });

  Future<void> start(WidgetTester t, Widget Function() w, [Size sz = const Size(412, 1500)]) async {
    size(t, sz);
    c = (await t.runAsync(openCorner))!;
    await t.pumpWidget(app(w()));
    await t.pump(const Duration(milliseconds: 400));
  }

  Future<void> menu(WidgetTester t, String key) async {
    await tap(t, 'archive_menu');
    await tap(t, key);
  }

  void pick(File f) => debugPickFiles = (_) async => [f.path];

  /// سجل بعناوين بغير ترتيبها المعتاد (نموذج المستخدم).
  File registerTemplate(String name) => File('${docs.path}$sep$name')
    ..writeAsBytesSync(buildXlsx([
      ('سجل', [
        ['ت', 'الموضوع', 'رقم الوثيقة', 'التاريخ', 'القسم/الوحدة', 'النوع'],
      ])
    ]));

  testWidgets('الرئيسية: قسم جديد بمفتاحه وإضبارته، سنة جديدة بنسخ الأضابير وسنة فارغة، وأضابير المرجع الناقصة', (t) async {
    await start(t, () => const ArchiveScreen());
    await until(t, () => has(k('archive_add_section')), 'فتح الأرشيف');
    // «٥» = التدريب، ثم إضبارته الأولى
    await tap(t, 'archive_add_section');
    await type(t, 'archive_ask_field', '٥');
    await tap(t, 'archive_ask_ok');
    await until(t, () => st().sections.any((x) => x.name == 'التدريب'), 'القسم');
    await tap(t, 'add_folder_cancel');
    await settle(t, c);
    expect(Directory('${st().root.path}${sep}2027${sep}التدريب').existsSync(), isTrue);
    // قسم الإدارة: كل أضابير المرجع موجودة ← نحذف واحدة من الأرشيف ونرجعها من المرجع
    await t.runAsync(() async {
      setFolderRefs(st(), 'الإدارة', [...folderRefsFor(st(), 'الإدارة'), FolderRef('الإجازات', '١/١٩')]);
      await st().save();
    });
    await tap(t, 'archive_section_الإدارة');
    if (!has(k('archive_refs_الإدارة'))) await tap(t, 'archive_section_الإدارة');
    await tap(t, 'archive_refs_الإدارة');
    await until(t, () => st().folders.any((f) => numberKey(f.number) == '1/19'), 'الناقصة');
    await tap(t, 'refs_result_ok');
    await settle(t, c);
    expect(registerRows(c, byNum(c, '1/19')), isNotEmpty, reason: 'سجلها انكتب');

    // سنة 2028: بنسخ الأضابير
    await tap(t, 'archive_year_pick');
    await tap(t, 'archive_add_year');
    await type(t, 'archive_ask_field', '٢٠٢٨');
    await tap(t, 'archive_ask_ok');
    await until(t, () => has(k('plan_go')), 'معاينة السنة');
    expect(st().years.any((y) => y.year == 2028), isFalse, reason: 'لا شيء قبل الموافقة');
    await tap(t, 'plan_go');
    await until(t, () => st().years.any((y) => y.year == 2028), 'السنة');
    final y28 = st().years.firstWhere((y) => y.year == 2028);
    await until(t, () => st().foldersOfYear(y28.id).length == st().foldersOfYear(st().years.firstWhere((y) => y.year == 2027).id).length, 'نسخ الأضابير');
    await settle(t, c);
    expect(st().docs.every((d) => !st().foldersOfYear(y28.id).any((f) => f.id == d.folderId)), isTrue, reason: 'بلا كتب');
    // سنة 2029: فارغة إلا مما في المرجع
    await tap(t, 'archive_year_pick');
    await tap(t, 'archive_add_year');
    await type(t, 'archive_ask_field', '2029');
    await tap(t, 'archive_ask_ok');
    await until(t, () => has(k('plan_go')), 'السنة الثانية');
    await tap(t, 'plan_from');
    await tapF(t, find.text('المرجع فقط').hitTestable(), 'المرجع فقط');
    await tap(t, 'plan_go');
    await until(t, () => st().years.any((y) => y.year == 2029), 'السنة الثانية');
    await settle(t, c);
    final y29 = st().years.firstWhere((y) => y.year == 2029);
    expect({for (final f in st().foldersOfYear(y29.id)) numberKey(f.number)}, {'1/2/1', '1/47', '1/19'}, reason: 'أضابير المرجع فقط');
    await close(t);
  });

  testWidgets('بداية العمل: الأخطاء، التشكيل والسنة، والمرجع بالكتابة ← أرشيف جاهز', (t) async {
    size(t, const Size(412, 1700));
    await t.runAsync(() async {
      docs = Directory.systemTemp.createTempSync('setup');
      mockPaths();
      c = await ArchiveCtx.open('${docs.path}$sepالأرشفة والترحيل');
    });
    await t.pumpWidget(app(const ArchiveScreen()));
    await type(t, 'setup_unit', '');
    await tap(t, 'setup_go');
    expect(find.textContaining('اكتب اسم وحدتك'), findsOneWidget);
    await type(t, 'setup_unit', 'الفوج التجريبي');
    await type(t, 'setup_formation', 'اللواء التجريبي');
    await type(t, 'setup_year', '٢٧');
    await tap(t, 'setup_go');
    expect(find.textContaining('أربعة أرقام'), findsOneWidget);
    await type(t, 'setup_year', '٢٠٢٧');
    await tap(t, 'setup_refs_hand');
    await type(t, 'refs_group_section_0', 'الإدارة');
    await type(t, 'refs_name_0_0', 'التعاميم');
    await type(t, 'refs_number_0_0', '١/٤٧');
    await tap(t, 'refs_save');
    await until(t, () => folderRefsFor(st(), 'الإدارة').length == 1 && has(k('setup_go')), 'المرجع');
    await tap(t, 'setup_go');
    await until(t, () => st().years.any((y) => y.year == 2027), 'السنة');
    if (has(k('refs_result_ok'))) await tap(t, 'refs_result_ok');
    await until(t, () => has(k('archive_quick_add')), 'الأرشيف الجاهز');
    await settle(t, c);
    expect((st().ownUnit, formationOf(st())), ('الفوج التجريبي', 'اللواء التجريبي'));
    expect(st().folders.map((f) => numberKey(f.number)), contains('1/47'));
    await close(t);
  });

  testWidgets('إضافة سنوات قديمة من الشاشة: المعاينة والخيارات ثم الكتب بأضابيرها', (t) async {
    await start(t, () => const ArchiveScreen());
    const head = ['التسلسل', 'اسم القسم/الوحدة', 'رقم الوثيقة', 'تاريخ الوثيقة', 'موضوع الوثيقة', 'الملاحظات'];
    final src = Directory('${docs.path}${sep}قديم')..createSync();
    final y15 = Directory('${src.path}${sep}ترحيل ٢٠١٥')..createSync();
    File('${y15.path}${sep}اضبارة نقل وتعيين الضباط ١-٢-١.xlsx').writeAsBytesSync(buildXlsx([
      ('سجل', [
        head,
        ['١', 'اللواء التجريبي', '٣٠١', '٢٠١٥/٣/٥', 'كتاب قديم أول', ''],
        ['٢', 'الفوج التجريبي', '٤٥', '٢٠١٥/٤/٥', 'كتاب قديم ثانٍ', ''],
        ['٣', 'الفوج التجريبي', '٤٦', '٢٠١٤/٤/٥', 'كتاب سنة أخرى', ''],
      ])
    ]));
    NoPicker.pickDir = src.path;
    await until(t, () => has(k('archive_menu')), 'فتح');
    await menu(t, 'archive_menu_old_years');
    await until(t, () => has(k('old_add_folder')), 'قسم السنوات القديمة');
    await shot(t, 'old_years_empty');
    await tap(t, 'old_add_folder');
    await until(t, () => has(k('import_years_preview')), 'المعاينة');
    await shot(t, 'import_years');
    await tap(t, 'import_years_kind_in');
    expect(has(k('import_years_own_0')), isFalse);
    await tap(t, 'import_years_kind_unit');
    expect(has(k('import_years_own_0')), isTrue);
    await tap(t, 'import_years_only_year'); // يُضاف حتى تاريخ السنة الأخرى
    await tap(t, 'import_years_first_folder');
    if (has(k('import_years_other'))) await type(t, 'import_years_other', 'الإدارة');
    await tap(t, 'import_years_go');
    await tap(t, 'import_years_ok');
    await settle(t, c);
    await until(t, () => has(k('old_open_2015')), 'السنة في قسمها');
    await shot(t, 'old_years_list');
    await tap(t, 'old_open_2015');
    final y = st().years.firstWhere((y) => y.year == 2015);
    final f = st().foldersOfYear(y.id).single;
    expect((f.name, numberKey(f.number), st().approvedOf(f).length), ('نقل وتعيين الضباط', '1/2/1', 3));
    expect({for (final d in st().approvedOf(f)) westernDigits(d.number): d.kind}, {'301': DocKind.incoming, '45': DocKind.outgoing, '46': DocKind.outgoing});
    expect(st().docs.where((d) => ['10', '11', '13'].contains(d.number)).length, 3, reason: 'الموجود لم يتغير');
    await close(t);
  });

  testWidgets('تغيير المكان: «اختر أي مكان» ← نقل العمل كاملاً، ثم «أرشيف جديد فارغ» ← الأول باقٍ', (t) async {
    await start(t, () => const ArchiveScreen());
    await until(t, () => has(k('archive_menu')), 'فتح');
    final old = st().root.path, a = '${docs.path}${sep}قرص', b = '${docs.path}${sep}فارغ';
    Directory(a).createSync();
    Directory(b).createSync();
    NoPicker.pickDir = a;
    await tap(t, 'archive_menu');
    await tapText(t, 'تغيير مكان الأرشيف');
    await tap(t, 'archive_root_pick');
    await tap(t, 'archive_root_move');
    await until(t, () => ArchiveCtx.current?.store.root.path == a && !has(find.byType(CircularProgressIndicator)), 'النقل');
    await t.pump(const Duration(milliseconds: 500));
    await settle(t, ArchiveCtx.current!);
    expect((st().docs.length, File('$a$sep${doc(ArchiveCtx.current!, '10').pages.first}').existsSync()), (3, true));
    expect(Directory('$old${sep}2027').existsSync(), isFalse, reason: 'انتقل ولم يتكرر');
    NoPicker.pickDir = b;
    await tap(t, 'archive_menu');
    await tapText(t, 'تغيير مكان الأرشيف');
    await tap(t, 'archive_root_pick');
    await tap(t, 'archive_root_empty');
    await until(t, () => ArchiveCtx.current?.store.root.path == b, 'الفارغ');
    expect(st().docs, isEmpty);
    expect(Directory('$a${sep}2027').existsSync(), isTrue, reason: 'الأول باقٍ');
    await close(t);
  });

  testWidgets('نقل إلى جهاز آخر: «مجلد» ← أبقِه، ثم احذفه بتأكيدين ← شاشة البداية، ثم جلبه من حزمة', (t) async {
    await start(t, () => const ArchiveScreen());
    await until(t, () => has(k('archive_menu')), 'فتح');
    final root = st().root.path;
    final zip = (await t.runAsync(() async => File('${docs.path}${sep}حزمة.zip')..writeAsBytesSync(await exportArchiveZip(st()))))!;
    await menu(t, 'archive_menu_move_out');
    await tap(t, 'move_out_folder');
    await tapText(t, 'حسناً');
    await tap(t, 'move_out_keep');
    expect(Directory(root).existsSync(), isTrue);
    await menu(t, 'archive_menu_move_out');
    await tap(t, 'move_out_folder');
    await tapText(t, 'حسناً');
    expect(t.widget<FilledButton>(k('move_out_delete')).onPressed, isNull, reason: 'لا حذف قبل التأكيد');
    await tap(t, 'move_out_sure');
    await tap(t, 'move_out_delete');
    await tap(t, 'move_out_delete_final');
    await until(t, () => has(k('archive_move_in')), 'شاشة البداية');
    expect(File('$root$sep.nexa_archive${sep}archive.json').existsSync(), isFalse);
    // جلبه من ملف الحزمة
    pick(zip);
    await tap(t, 'archive_move_in');
    await tap(t, 'move_in_file');
    await tap(t, 'move_in_go');
    await tap(t, 'move_info_ok', max: 1500);
    await until(t, () => has(k('archive_menu')), 'رجع الأرشيف');
    await settle(t, ArchiveCtx.current!);
    expect((st().docs.length, st().folders.length), (3, 3));
    expect(File('${st().root.path}$sep${doc(ArchiveCtx.current!, '10').pages.first}').existsSync(), isTrue);
    await close(t);
  });

  testWidgets('نقل من جهاز آخر: «استبدال بالوارد» يحفظ الموجود نسخة، ودمج حزمة من «المزامنة»', (t) async {
    await start(t, () => const ArchiveScreen());
    await until(t, () => has(k('archive_menu')), 'فتح');
    final other = (await t.runAsync(() async {
      final o = await ArchiveStore.open(Directory('${docs.path}${sep}جهاز ثاني'));
      final f = o.addFolder(o.addSection(o.addYear(2027).id, 'الإدارة').id, 'عام', '1/47');
      await addManualDoc(o, f, DocKind.incoming, number: '77', date: '2027/2/2', subject: 'من الجهاز الثاني', unit: 'اللواء التجريبي');
      await o.save();
      return File('${docs.path}${sep}ثاني.zip')..writeAsBytesSync(await exportArchiveZip(o));
    }))!;
    pick(other);
    // دمج من «المزامنة والنسخ»: يضيف فقط
    await tap(t, 'archive_sync');
    await tap(t, 'sync_file_merge');
    await tap(t, 'diff_merge');
    await until(t, () => st().docs.any((d) => d.number == '77'), 'الدمج');
    await settle(t, c);
    await t.pump(const Duration(milliseconds: 600));
    await t.pageBack();
    await t.pump(const Duration(milliseconds: 600));
    expect(st().docs.length, 4);
    expect(inRegister(c, byNum(c, '1/47'), 'من الجهاز الثاني'), isTrue);
    // استبدال بالوارد
    await menu(t, 'archive_menu_move_in');
    await tap(t, 'move_in_file');
    await tap(t, 'diff_replace');
    await tap(t, 'move_info_ok', max: 1500);
    await until(t, () => ArchiveCtx.current!.store.docs.length == 1, 'الاستبدال');
    final keep = Directory(docs.path).listSync().whereType<Directory>().where((d) => d.path != st().root.path && d.path.contains('الأرشفة')).toList();
    expect(keep, hasLength(1), reason: 'نسخة الموجود');
    final was = (await t.runAsync(() => ArchiveStore.open(keep.single)))!;
    expect(was.docs.length, 4);
    await close(t);
  });

  testWidgets('المرجع: أسماء وحدتي، اسم وحدة السنة يعيد كتابة سجلاتها، المفاتيح، شكل الأرقام، والوحدة بلا اسم مرفوضة', (t) async {
    await start(t, () {
      c.store.setYearUnit(2027, 'الفوج التجريبي');
      return ReferenceScreen(ctx: c);
    }, const Size(412, 1500));
    await shot(t, 'ref_hub');
    await refPart(t, 'mine');
    await shot(t, 'ref_mine');
    await tap(t, 'archive_own_code_add');
    await type(t, 'ref_ask_field', 'ف ت');
    await tap(t, 'ref_ask_ok');
    await until(t, () => st().ownCodes.contains('ف ت'), 'الإضافة');
    await tap(t, 'archive_own_code_${st().ownCodes.indexOf('ف ت')}');
    await type(t, 'ref_ask_field', 'ف تجريبي');
    await tap(t, 'ref_ask_ok');
    await until(t, () => st().ownCodes.contains('ف تجريبي') && !st().ownCodes.contains('ف ت'), 'التعديل');
    final i = st().ownCodes.indexOf('ف تجريبي');
    await tapF(t, find.descendant(of: k('archive_own_code_$i'), matching: find.byTooltip('حذف')), 'حذف الاسم');
    await tap(t, 'danger_yes');
    await until(t, () => !st().ownCodes.contains('ف تجريبي'), 'الحذف');

    await tap(t, 'archive_year_unit_2027');
    await type(t, 'ref_ask_field', 'فوج سنة 2027');
    await tap(t, 'ref_ask_ok');
    await until(t, () => doc(c, '10').unit == 'فوج سنة 2027', 'اسم السنة');
    await settle(t, c);
    expect(inRegister(c, byNum(c, '1/2/1'), 'فوج سنة 2027'), isTrue, reason: 'السجل انكتب بالاسم الجديد');

    await refPart(t, 'keys');
    await tap(t, 'section_key_add');
    await type(t, 'ref_ask_field', 'الأشغال');
    await tap(t, 'ref_ask_ok');
    await type(t, 'ref_ask_field', '٢٢');
    await tap(t, 'ref_ask_ok');
    await until(t, () => SectionKeys.of(st()).keyOf('الأشغال') == '22', 'المفتاح');
    // مفتاح مستعمل لقسم آخر مرفوض
    await tap(t, 'section_key_الأشغال');
    await type(t, 'ref_ask_field', '1');
    await tap(t, 'ref_ask_ok');
    expect(SectionKeys.of(st()).keyOf('الأشغال'), '22');

    await shot(t, 'ref_keys');
    await refPart(t, 'digits');
    await tapF(t, find.descendant(of: k('ref_numerals'), matching: find.text('123')), '123');
    await until(t, () => !screenIndic, 'أرقام 123');
    await tapF(t, find.descendant(of: k('ref_numerals'), matching: find.text('١٢٣')), '١٢٣');
    await until(t, () => screenIndic, 'أرقام ١٢٣');

    await refPart(t, 'units');
    await shot(t, 'ref_units');
    await tapF(t, find.widgetWithText(ListTile, 'اللواء التجريبي'), 'الوحدة');
    await type(t, 'archive_unit_name', '');
    await tap(t, 'archive_unit_ok');
    expect(st().units.where((u) => u.name.trim().isEmpty), isEmpty, reason: 'لا وحدة بلا اسم');
    expect(find.textContaining('اكتب اسم الوحدة'), findsOneWidget);

    await refPart(t, 'tree');
    await shot(t, 'ref_tree');
    await tap(t, 'ref_folder_${byNum(c, '1/47').id}');
    expect(find.byType(AlertDialog), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await close(t);
  });

  testWidgets('النماذج: صنف ب لسنة وللقادمة، سجل الكتب، الفهرس، الواجهة، ثم «الرجوع إلى الافتراضي» لكل واحد', (t) async {
    await start(t, () => ReferenceScreen(ctx: c, part: RefPart.templates), const Size(412, 1500));
    pick(registerTemplate('نموذجي صنف ب.xlsx'));
    Future<void> grade(String reach, String done) async {
      await tap(t, 'tpl_reg_ب');
      await until(t, () => has(k('archive_map_subject')), 'ربط الأعمدة');
      await tap(t, 'archive_map_ok');
      await tap(t, 'tpl_scope_ب');
      await tap(t, reach);
      // الكتابة تنتهي برسالتها (الحاسبة البطيئة تأخذ وقتاً، والضغط قبلها يُهمل)
      await until(t, () => find.textContaining('لصنف ب: $done').evaluate().isNotEmpty, 'اعتماد $reach');
    }

    await grade('tpl_reach_next', 'السنوات القادمة');
    await until(t, () => gradeTemplates(st())['ب'] != null, 'النموذج');
    await settle(t, c);
    await grade('tpl_reach_year_2027', 'سنة 2027');
    await settle(t, c);
    await grade('tpl_reach_all', 'كل السنوات');
    await settle(t, c);
    expect(gradeTemplates(st())['ب']!.file, contains('نموذجي صنف ب'));
    await tap(t, 'tpl_reg_ب_reset');
    await until(t, () => !has(k('tpl_reg_ب_reset')), 'رجوع صنف ب');
    await settle(t, c);

    pick(registerTemplate('سجلي للصادر.xlsx'));
    await tap(t, 'tpl_book_outgoing');
    await tap(t, 'archive_map_ok');
    await until(t, () => bookTemplate(st(), DocKind.outgoing) != null, 'سجل الكتب');
    await settle(t, c);
    expect(sectionText(c, 'الإدارة'), contains('كتاب مصور عشرة'));
    await tap(t, 'tpl_book_outgoing_reset');
    await until(t, () => bookTemplate(st(), DocKind.outgoing) == null, 'رجوع السجل');
    await settle(t, c);
    expect(sectionText(c, 'الإدارة'), contains('كتاب مصور عشرة'));

    // فهرس: نموذج هو فهرس مكتوب من أرشيف آخر
    final idx = (await t.runAsync(() async {
      final h = await ArchiveStore.open(Directory('${docs.path}${sep}h'));
      final y = h.addYear(2027);
      h.addFolder(h.addSection(y.id, 'س').id, 'المؤتمرات', '1/45');
      return File('${docs.path}${sep}فهرسي.docx')..writeAsBytesSync((await writeIndex(h, y)).first.readAsBytesSync());
    }))!;
    pick(idx);
    await tap(t, 'tpl_idx_all');
    await tap(t, 'archive_map_ok');
    await until(t, () => '${indexTemplates(st())['all']}'.contains('فهرسي'), 'الفهرس');
    await settle(t, c);
    expect(sectionText(c, 'الإدارة'), contains('نقل وتعيين الضباط'));
    // التعلّم من فهرس مملوء: الإضبارة تنضاف بسجلها
    await tap(t, 'learn_index');
    await type(t, 'learn_index_section', 'الإدارة');
    await tap(t, 'learn_index_go');
    await until(t, () => st().folders.any((f) => numberKey(f.number) == '1/45'), 'التعلّم');
    await until(t, () => registerRows(c, byNum(c, '1/45')).isNotEmpty, 'سجلها', max: 600);
    await settle(t, c);
    expect(sectionText(c, 'الإدارة'), contains('المؤتمرات'));
    await close(t);
  });

  testWidgets('الدخول من شاشة الأرشفة: «المتابعة بدون حساب» تفتح العمل، ثم الحساب من نفس الشاشة', (t) async {
    addTearDown(() {
      ArchiveCtx.accountsOn = false;
      ArchiveCtx.accountUid = null;
      ArchiveCtx.accountEmail = '';
    });
    size(t, const Size(412, 1500));
    docs = Directory.systemTemp.createTempSync('login');
    mockPaths();
    final prefs = await SharedPreferences.getInstance();
    final state = AppState(prefs)..initAccounts(backend: FakeAccounts());
    await t.pumpWidget(AppScope(state: state, child: app(const ArchiveScreen())));
    await until(t, () => has(k('archive_login')), 'شاشة الحساب');
    expect(has(k('acc_email')), isTrue);
    await tap(t, 'archive_no_account');
    await until(t, () => has(k('archive_find_old')), 'البداية بدون حساب');
    // «اختر مكان الأرشيف» ثم مجلد المستندات
    await tap(t, 'archive_choose_root');
    await tap(t, 'archive_root_default');
    await until(t, () => has(k('setup_go')), 'أرشيف جديد');
    expect(ArchiveCtx.current!.store.root.path, startsWith(docs.path));
    expect(has(k('archive_account')), isTrue);
    await tap(t, 'archive_account');
    await until(t, () => !has(k('setup_go')) || find.byType(TextField).evaluate().isNotEmpty, 'شاشة الحساب تنفتح');
    expect(t.takeException(), isNull);
    await close(t);
  });
}
