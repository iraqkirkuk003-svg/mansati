import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_import_years.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_text.dart';
import 'package:nexa/core/archive/folder_refs.dart';
import 'package:nexa/core/tables/table_source.dart';
import 'package:nexa/core/tables/xlsx_builder.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:nexa/features/archive/archive_screen.dart';
import 'package:nexa/features/archive/folder_screen.dart';
import 'package:nexa/features/archive/new_year.dart';
import 'package:nexa/features/common/pick_files.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/archive_ui.dart';
import 'helpers/crawl.dart' show NoPicker;
import 'screens_test.dart' show loadFonts;

/// قسم «السنوات القديمة» والنماذج الممتلئة من الشاشة، ونتائجها على القرص. بيانات وهمية.
void main() {
  late ArchiveCtx c;
  ArchiveStore st() => ArchiveCtx.current!.store;
  setUpAll(loadFonts);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    NoPicker.pickDir = null;
    FilePickerPlatform.instance = NoPicker();
    archiveClock = () => DateTime(2026, 12, 1);
  });
  tearDown(() {
    archiveClock = DateTime.now;
    debugPickFiles = null;
    screenIndic = false;
    ArchiveCtx.close();
  });

  const mine = 'الفوج التجريبي', other = 'المديرية التجريبية';
  // نموذج قديم بأعمدة أخرى: عنوان فوق الجدول، وعمود «المرفقات» لا يعرفه البرنامج، وملاحظات حرة
  Uint8List register(String title, List<List<String>> rows) => buildXlsx([
        ('السجل', [
          [title, '', '', '', '', '', ''],
          ['ت', 'الجهة', 'رقم الكتاب', 'تاريخ الكتاب', 'الموضوع', 'المرفقات', 'الملاحظات'],
          ...rows,
        ])
      ]);

  Future<void> start(WidgetTester t, {Size sz = const Size(412, 1700), Widget Function()? screen}) async {
    size(t, sz);
    await t.runAsync(() async {
      docs = Directory.systemTemp.createTempSync('old');
      mockPaths();
      c = await ArchiveCtx.open('${docs.path}$sepالأرشفة والترحيل');
      final s = c.store..ownUnit = mine;
      final sec = s.addSection(s.addYear(2026).id, 'الإدارة');
      s.addFolder(sec.id, 'التعاميم', '1/1');
      learnAllFolderRefs(s);
      await s.ensureFolders();
      await c.commit(registers: s.folders);
    });
    await t.pumpWidget(app(screen?.call() ?? const ArchiveScreen()));
    await until(t, () => screen != null || has(k('archive_menu')), 'الأرشفة');
  }

  /// سنوات بترتيبات مختلفة: سنة ← قسم ← ملفات، وسنة ← قسم ← مجلد إضبارة ← ملف، وملف باسم عام عنوانه داخله.
  Directory old() {
    final root = Directory('${docs.path}${sep}ترحيل من 2015 الى 2017')..createSync();
    void put(String rel, Uint8List b) => File('${root.path}$sep$rel'.replaceAll('/', sep))
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync(b);
    put('ترحيل 2015/الميرة/اضبارة الأرزاق ٤-١.xlsx', register('سجل الأرزاق القديم', [
      ['١', mine, '11', '2015/2/3', 'طلب أرزاق', '3', ''],
      ['٢', other, '900', '2015/2/9', 'جواب أرزاق', '', 'مع قرص'],
    ]));
    put('ترحيل 2016/الإدارة/الإجازات - 1-2/اضبارة الاجازات 1-2.xlsx', register('سجل الإجازات', [
      ['١', mine, '21', '2016/5/5', 'إجازة', '', 'سري'],
    ]));
    put('ترحيل 2017/الإدارة/سجل.xlsx', register('اسم ورقم الاضبارة التعاميم (١/١) لسنة ٢٠١٧', [
      ['١', other, '31', '2017/1/2', 'تعميم', '1', ''],
    ]));
    put('ترحيل 2017/الإدارة/قائمة أسماء.xlsx', buildXlsx([
      ('x', [
        ['أ']
      ])
    ]));
    return root;
  }

  ArchiveYear year(int n) => st().years.firstWhere((y) => y.year == n);
  ArchiveFolder fol(int y, String n) => st().folderByNumber(year(y).id, n)!;
  List<List<String>> sheet(ArchiveFolder f) {
    final d = Directory('${st().root.path}$sep${st().folderPath(f)}');
    final file = d.listSync().whereType<File>().firstWhere((x) => x.path.endsWith('.xlsx'));
    return loadTableFile('r.xlsx', file.readAsBytesSync()).sheets.first.rows;
  }

  testWidgets('من مجلد: كل سنة وقسم وإضبارة تُعرف، والسجل يبقى بشكله وملاحظاته، ثم تعديل وإضافة وحذف وتراجع', (t) async {
    await start(t);
    NoPicker.pickDir = old().path;
    await tap(t, 'archive_menu');
    await tap(t, 'archive_menu_old_years');
    await tap(t, 'old_add_folder');
    await until(t, () => has(k('import_years_preview')), 'المعاينة');
    expect(st().years.length, 1, reason: 'لا شيء قبل الموافقة');
    expect(find.textContaining('إضافة 3 أضابير فيها 4 كتب'), findsOneWidget);
    await shot(t, 'old_preview');
    // تعديل إضبارة قبل الإضافة: القسم والاسم
    await tap(t, 'filled_open_2016');
    await tap(t, 'filled_edit_اضبارة الاجازات 1-2.xlsx');
    await type(t, 'filled_name', 'الإجازات والعطل');
    await shot(t, 'old_edit');
    await tap(t, 'filled_edit_ok');
    await tap(t, 'import_years_go');
    await tap(t, 'import_years_ok');
    await until(t, () => has(k('old_open_2016')), 'القسم فيه السنوات');
    await settle(t, c);
    await shot(t, 'old_list');
    expect(oldYearIds(st()), {for (final y in [2015, 2016, 2017]) year(y).id});
    expect((st().sectionOf(fol(2015, '4/1')).name, fol(2015, '4/1').name), ('الميرة', 'الأرزاق'));
    expect(fol(2016, '1/2').name, 'الإجازات والعطل');
    expect((fol(2017, '1/1').name, st().approvedOf(fol(2017, '1/1')).single.subject), ('التعاميم', 'تعميم'), reason: 'ملف باسم عام: عنوانه داخله');
    // السجل المكتوب: الشكل القديم نفسه بكل خاناته
    final f = fol(2015, '4/1');
    var rows = sheet(f);
    expect(rows[0].first, 'سجل الأرزاق القديم');
    expect(rows[1].take(7), ['ت', 'الجهة', 'رقم الكتاب', 'تاريخ الكتاب', 'الموضوع', 'المرفقات', 'الملاحظات']);
    expect([for (final x in [1, 2, 4, 5, 6]) westernDigits(rows[2][x])], [mine, '11', 'طلب أرزاق', '3', '']);
    expect([for (final x in [1, 2, 4, 5, 6]) westernDigits(rows[3][x])], [other, '900', 'جواب أرزاق', '', 'مع قرص']);
    expect(originalsOf(st(), f).single.readAsBytesSync(), File('${NoPicker.pickDir}${sep}ترحيل 2015${sep}الميرة${sep}اضبارة الأرزاق ٤-١.xlsx').readAsBytesSync(), reason: 'نسخة من الأصل بلا تغيير');

    // العمل في السنة القديمة: حذف الأول يرفع الثاني ومعه مرفقاته وملاحظاته، وإضافة كتاب، وتغيير رقم الإضبارة
    await t.runAsync(() async {
      final first = st().approvedOf(f).first;
      st().trash(first);
      final d = await st().addDoc(f, DocKind.incoming, const [], number: '55', date: '2015/12/1', subject: 'مضاف لاحقاً', unit: other);
      st().approve(d);
      await st().renameFolder(f, 'الأرزاق والوقود', '4/2');
      await c.commit(registers: [f]);
    });
    rows = sheet(f);
    expect([for (final x in [2, 5, 6]) westernDigits(rows[2][x])], ['900', '', 'مع قرص']);
    expect([for (final x in [2, 4, 5, 6]) westernDigits(rows[3][x])], ['55', 'مضاف لاحقاً', '', '']);
    expect(rows.length < 5 || rows[4].every((x) => x.trim().isEmpty), isTrue);

    // فتح السنة من القسم، ثم حذفها والتراجع عن الحذف: كل شيء يرجع
    await tap(t, 'old_delete_2015');
    await type(t, 'delete_word', 'حذف');
    await tap(t, 'delete_yes');
    await until(t, () => !st().years.any((y) => y.year == 2015) && !has(k('old_open_2015')), 'حُذفت');
    await settle(t, c);
    await tap(t, 'archive_undo');
    await until(t, () => has(k('undo_0')), 'قائمة التراجع');
    await shot(t, 'undo_sheet');
    await tap(t, 'undo_0');
    await until(t, () => has(k('old_open_2015')), 'رجعت السنة');
    await settle(t, c);
    expect(st().approvedOf(fol(2015, '4/2')).map((d) => westernDigits(d.number)), ['900', '55']);
    expect(sheet(fol(2015, '4/2'))[0].first, 'سجل الأرزاق القديم', reason: 'بشكلها القديم');
    await tap(t, 'old_open_2015');
    await until(t, () => has(k('archive_year_2015')), 'السنة مفتوحة في الأرشفة');
    // الإعادة لا تكرر شيئاً
    final n = st().docs.length;
    await tap(t, 'archive_menu');
    await tap(t, 'archive_menu_old_years');
    await tap(t, 'old_add_folder');
    await tap(t, 'import_years_go');
    await tap(t, 'import_years_ok');
    await settle(t, c);
    expect(st().docs.length - n, lessThanOrEqualTo(2), reason: 'الإجازات رقمها نفسه، والأرزاق تغيّر رقمها فقط');
    await close(t);
  });

  testWidgets('إلى مشروع مستقل: يأخذ المرجع والوحدة، والمشروع الأول لا يتغير، ثم الرجوع إليه', (t) async {
    await start(t);
    final first = st().root.path, was = st().docs.length;
    NoPicker.pickDir = old().path;
    await tap(t, 'archive_menu');
    await tap(t, 'archive_menu_old_years');
    await tap(t, 'old_add_folder');
    await tap(t, 'filled_apart');
    await type(t, 'filled_project_name', 'أرشيف قديم');
    await shot(t, 'old_apart');
    await tap(t, 'import_years_go');
    await until(t, () => has(k('import_years_ok')), 'اكتملت', max: 900);
    expect(find.textContaining('أرشيف قديم'), findsWidgets);
    await tap(t, 'import_years_ok');
    await settle(t, ArchiveCtx.current!);
    expect(st().root.path, endsWith('أرشيف قديم'));
    expect(st().years.map((y) => y.year).toSet(), {2015, 2016, 2017});
    expect((st().ownUnit, folderRefsFor(st(), 'الإدارة').isNotEmpty), (mine, true));
    final back = (await t.runAsync(() => ArchiveStore.open(Directory(first))))!;
    expect((back.docs.length, back.years.length), (was, 1));
    await close(t);
  });

  testWidgets('نموذج ممتلئ من داخل إضبارة: يُقرأ ويُضاف إليها، والمكرر لا يتكرر، والتراجع من رسالة النتيجة', (t) async {
    late ArchiveFolder f;
    await start(t, screen: () {
      f = c.store.folders.single;
      return FolderScreen(ctx: c, folder: f);
    });
    final file = File('${docs.path}${sep}كشف جاهز.xlsx')
      ..writeAsBytesSync(register('سجل', [
        ['١', other, '71', '2026/3/3', 'كتاب أول', '2', ''],
        ['٢', mine, '72', '2026/3/4', 'كتاب ثانٍ', '', 'عاجل'],
      ]));
    debugPickFiles = (_) async => [file.path];
    await tap(t, 'archive_add_filled');
    await until(t, () => has(k('import_years_go')), 'المعاينة');
    await shot(t, 'filled_preview');
    await tap(t, 'import_years_go');
    await until(t, () => has(k('import_years_undo')), 'النتيجة');
    await settle(t, c);
    expect(c.store.approvedOf(f).map((d) => d.subject), ['كتاب أول', 'كتاب ثانٍ']);
    await tap(t, 'import_years_undo');
    await until(t, () => c.store.docs.isEmpty && has(k('archive_add_filled')), 'تراجع');
    await settle(t, c);
    expect((c.store.folders.single.id, c.store.folders.single.template.file), (f.id, ''));
    for (var i = 0; i < 2; i++) {
      await tap(t, 'archive_add_filled');
      await tap(t, 'import_years_go');
      await tap(t, 'import_years_ok');
      await settle(t, c);
    }
    expect(c.store.docs.length, 2, reason: 'الإعادة لا تكرر');
    // تحديد الكل ثم حذف ثم تراجع
    await tap(t, 'archive_sel_start');
    await tap(t, 'archive_sel_all');
    await shot(t, 'folder_select');
    await tap(t, 'archive_sel_delete');
    await tap(t, 'archive_sel_delete_ok');
    await until(t, () => c.store.docs.every((d) => d.isDeleted), 'حُذفا');
    await settle(t, c);
    await tap(t, 'archive_undo');
    await tap(t, 'undo_0');
    await until(t, () => c.store.docs.every((d) => !d.isDeleted), 'رجعا');
    await settle(t, c);
    await close(t);
  });

  testWidgets('تحديد أضابير أو الكل: نقل إلى قسم، وحذف الكل بأقسامها، وكل واحد يُتراجع عنه', (t) async {
    await start(t, sz: const Size(1366, 900));
    await t.runAsync(() async {
      final s = st(), y = s.years.single;
      final x = s.addSection(y.id, 'الميرة');
      s
        ..addFolder(x.id, 'الأرزاق', '4/1')
        ..addFolder(s.sections.first.id, 'الإجازات', '1/2');
      await s.addDoc(s.folderByNumber(y.id, '1/1')!, DocKind.incoming, const [], number: '5', date: '2026/1/1', subject: 'كتاب', unit: other);
      learnAllFolderRefs(s);
      await s.ensureFolders();
      await c.commit(registers: s.folders);
    });
    await tap(t, 'archive_menu');
    await tap(t, 'archive_menu_select');
    await tap(t, 'bulk_1/1');
    await tap(t, 'bulk_1/2');
    await shot(t, 'bulk_wide');
    await tap(t, 'bulk_move');
    await tap(t, 'bulk_to_الميرة');
    await until(t, () => st().foldersOf(st().sections.firstWhere((x) => x.name == 'الميرة').id).length == 3, 'النقل');
    await settle(t, c);
    expect(folderRefsFor(st(), 'الميرة').length, 3);
    expect(Directory('${st().root.path}$sep${st().folderPath(fol(2026, '1/1'))}').existsSync(), isTrue);
    await tap(t, 'bulk_undo');
    await tap(t, 'undo_0');
    await until(t, () => st().foldersOf(st().sections.firstWhere((x) => x.name == 'الإدارة').id).length == 2, 'رجع النقل');
    await settle(t, c);
    expect(folderRefsFor(st(), 'الميرة').length, 1);
    await tap(t, 'sel_all');
    await tap(t, 'bulk_delete');
    await tap(t, 'bulk_sections');
    await type(t, 'delete_word', 'حذف');
    await shot(t, 'bulk_delete');
    await tap(t, 'bulk_delete_yes');
    await until(t, () => st().folders.isEmpty, 'حذف الكل');
    await settle(t, c);
    expect((st().sections.length, st().docs.length), (0, 0));
    await tap(t, 'bulk_undo');
    await tap(t, 'undo_0');
    await until(t, () => st().folders.length == 3, 'رجع الكل');
    await settle(t, c);
    expect((st().sections.length, st().docs.single.subject), (2, 'كتاب'));
    expect(c.unwritten, isEmpty);
    await close(t);
  });
}
