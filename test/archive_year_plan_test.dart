import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_excel.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_text.dart';
import 'package:nexa/core/archive/folder_refs.dart';
import 'package:nexa/core/archive/manual_doc.dart';
import 'package:nexa/core/archive/year_plan.dart';
import 'package:nexa/core/tables/xlsx_builder.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:nexa/features/archive/archive_screen.dart';
import 'package:nexa/features/archive/new_year.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/archive_ui.dart';
import 'helpers/crawl.dart' show NoPicker;
import 'screens_test.dart' show loadFonts;

/// إنشاء 2027 من 2026 كما حصل مع عباس أول يوم: سبعة أقسام منها واحد بلا أضابير، والمرجع فيه الستة فقط. بيانات وهمية.
void main() {
  late ArchiveCtx c;
  ArchiveStore st() => c.store;
  setUpAll(loadFonts);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    NoPicker.pickDir = null;
    FilePickerPlatform.instance = NoPicker();
    archiveClock = () => DateTime(2027, 1, 1, 7, 37);
  });
  tearDown(() {
    archiveClock = DateTime.now;
    screenIndic = false;
    ArchiveCtx.close();
  });

  const sections = {
    'الإدارة': ['التعاميم|1/1', 'الإجازات|1/2', 'الأوامر|1/3', 'الترقيات|1/4', 'النقل|1/5'],
    'الحركات': ['الواجبات|3/1'],
    'الميرة': ['الأرزاق|4/1'],
    'التدريب': ['الدورات|5/1'],
    'الاتصالات': ['الأجهزة|6/1'],
    'المالية': ['الرواتب|8/1'],
    'القانونية': <String>[],
  };

  Future<void> start(WidgetTester t, [Size sz = const Size(412, 1700)]) async {
    size(t, sz);
    await t.runAsync(() async {
      docs = Directory.systemTemp.createTempSync('plan');
      mockPaths();
      c = await ArchiveCtx.open('${docs.path}$sepالأرشفة والترحيل');
      final s = c.store..ownUnit = 'الفوج التجريبي';
      final y = s.addYear(2026);
      for (final e in sections.entries) {
        final sec = s.addSection(y.id, e.key);
        for (final f in e.value) {
          s.addFolder(sec.id, f.split('|')[0], f.split('|')[1]);
        }
      }
      learnAllFolderRefs(s);
      await addManualDoc(s, s.folderByNumber(y.id, '1/1')!, DocKind.incoming, number: '10', date: '2026/5/3', subject: 'كتاب 2026', unit: 'جهة');
      // إضبارة لها نموذجها الخاص
      final tpl = buildXlsx([
        ('س', [
          ['ت', 'الموضوع', 'رقم الوثيقة'],
        ])
      ]);
      await attachTemplate(s, s.folderByNumber(y.id, '8/1')!, 'خاص.xlsx', tpl, detectTemplate('خاص.xlsx', tpl)!);
      await s.ensureFolders();
      await c.commit(registers: s.folders);
    });
    await t.pumpWidget(app(const ArchiveScreen()));
    await until(t, () => has(k('new_year_go')), 'بطاقة السنة الجديدة');
  }

  ArchiveYear year(int n) => st().years.firstWhere((y) => y.year == n);
  List<String> names(int n) => [for (final x in st().sectionsOf(year(n).id)) x.name];
  Map<String, String> folders(int n) => {for (final f in st().foldersOfYear(year(n).id)) numberKey(f.number): f.name};
  Set<String> tree(int n) => {
        for (final e in Directory('${st().root.path}$sep$n').listSync(recursive: true)) e.path.substring('${st().root.path}$sep$n$sep'.length),
      };
  String norm(String p) => p.replaceAll('2026', '#').replaceAll('2027', '#').replaceAll('٢٠٢٦', '#').replaceAll('٢٠٢٧', '#');

  testWidgets('القسم الفارغ والنموذج الخاص ينتقلان، والعدد نفسه في السنتين، والتراجع يعيد كل شيء', (t) async {
    await start(t);
    await tap(t, 'new_year_go');
    await until(t, () => has(k('plan_go')), 'المعاينة');
    await shot(t, 'plan_start');
    expect(find.textContaining('7 أقسام و10 أضابير'), findsWidgets);
    expect(find.textContaining('وثيقة واحدة وصورها'), findsOneWidget);
    expect(has(k('plan_section_القانونيه')), isTrue);
    expect(st().years.length, 1);
    await tap(t, 'plan_go');
    await until(t, () => st().years.length == 2 && has(k('year_made')), 'الإنشاء');
    await settle(t, c);
    await shot(t, 'plan_made');
    expect(names(2027), names(2026));
    expect(folders(2027), folders(2026));
    // على القرص: نفس المجلدات والنماذج في السنتين
    Set<String> dirs(int n) => {for (final p in tree(n)) if (Directory('${st().root.path}$sep$n$sep$p').existsSync()) norm(p)};
    expect(dirs(2027), dirs(2026));
    for (final x in sections.keys) {
      int count(int n) => Directory('${st().root.path}$sep$n$sep$x').listSync().length;
      expect(count(2027), count(2026), reason: x);
    }
    final own = st().folderByNumber(year(2027).id, '8/1')!;
    expect(own.template.file, isNotEmpty);
    expect(own.template.file, isNot(st().folderByNumber(year(2026).id, '8/1')!.template.file));
    expect(File('${st().root.path}$sep${own.template.file}').existsSync(), isTrue);
    expect(st().docs.length, 1);

    // وثيقة في إضبارة من الجديدة، ثم تراجع: تبقى إضبارتها وقسمها والسنة، ويُحذف الباقي
    await t.runAsync(() async {
      await addManualDoc(st(), st().folderByNumber(year(2027).id, '3/1')!, DocKind.incoming, number: '1', date: '2027/1/1', subject: 'أول كتاب', unit: 'جهة');
      await c.commit(registers: [st().folderByNumber(year(2027).id, '3/1')!]);
    });
    final before = tree(2026);
    await tap(t, 'year_made_undo');
    await until(t, () => find.textContaining('تبقى إضبارة واحدة فيها وثائق').evaluate().isNotEmpty, 'السؤال');
    await shot(t, 'plan_undo');
    await tap(t, 'year_undo_yes');
    await until(t, () => st().foldersOfYear(year(2027).id).length == 1, 'التراجع');
    await settle(t, c);
    expect(names(2027), ['الحركات']);
    expect(st().docs.length, 2);
    expect(has(k('year_made')), isFalse);
    expect(tree(2026), before, reason: 'سنة 2026 لم تُمس');
    expect(tree(2027).any((p) => p.contains('الإدارة')), isFalse);

    // إكمال السنة الموجودة من القائمة: الموجود لا يتكرر
    await tap(t, 'archive_year_pick');
    await tap(t, 'archive_year_fill');
    await until(t, () => has(k('plan_go')), 'إكمال السنة');
    expect(find.textContaining('أضف إلى 2027: 6 أقسام و9 أضابير'), findsOneWidget);
    await tap(t, 'plan_go');
    await until(t, () => st().foldersOfYear(year(2027).id).length == 10 && !has(k('plan_go')) && has(k('year_made')), 'اكتملت');
    await shot(t, 'plan_filled');
    await settle(t, c);
    expect(names(2027).toSet(), names(2026).toSet());
    // بعد إعادة الفتح يبقى التراجع متاحاً
    final again = (await t.runAsync(() => ArchiveStore.open(st().root)))!;
    expect(yearMadeOf(again, year(2027).id)!.folders.length, 9);
    await tap(t, 'year_made_hide');
    await until(t, () => !has(k('year_made')), 'إخفاء');
    await close(t);
  });

  testWidgets('المعاينة: استثناء وتعديل وإضافة وحذف وتراجع، ورقم مكرر يمنع، ثم سنة كاملة تُلغى', (t) async {
    await start(t);
    await tap(t, 'new_year_go');
    await until(t, () => has(k('plan_go')), 'المعاينة');
    // قسم لا ينتقل
    await tap(t, 'plan_section_الماليه');
    // إضبارة لا تنتقل، وأخرى يُعدّل اسمها ورقمها
    await tap(t, 'plan_section_open_الاداره');
    await tap(t, 'plan_folder_1/2');
    await tap(t, 'plan_folder_edit_1/3');
    await type(t, 'plan_name', 'الأوامر الإدارية');
    await type(t, 'plan_number', '1/1');
    await tap(t, 'plan_ask_ok');
    expect(has(k('plan_bad')), isTrue, reason: 'الرقم مكرر');
    expect(t.widget<FilledButton>(k('plan_go')).onPressed, isNull);
    await shot(t, 'plan_bad');
    await tap(t, 'plan_undo');
    expect(has(k('plan_bad')), isFalse);
    await tap(t, 'plan_folder_edit_1/3');
    await type(t, 'plan_name', 'الأوامر الإدارية');
    await type(t, 'plan_number', '1/33');
    await tap(t, 'plan_ask_ok');
    // إضبارة جديدة ثم أخرى تُحذف
    await tap(t, 'plan_add_folder_الاداره');
    await type(t, 'plan_name', 'المتفرقة');
    await type(t, 'plan_number', '1/9');
    await tap(t, 'plan_ask_ok');
    await tap(t, 'plan_add_folder_الاداره');
    await type(t, 'plan_name', 'خطأ');
    await type(t, 'plan_number', '1/8');
    await tap(t, 'plan_ask_ok');
    await tap(t, 'plan_folder_drop_1/8');
    await tap(t, 'danger_yes');
    // اسم قسم، وقسم جديد
    await tap(t, 'plan_section_edit_الاتصالات');
    await type(t, 'plan_name', 'المخابرة');
    await tap(t, 'plan_ask_ok');
    await tap(t, 'plan_add_section');
    await type(t, 'plan_name', 'الإعلام');
    await tap(t, 'plan_ask_ok');
    await shot(t, 'plan_edited');
    await tap(t, 'plan_go');
    await until(t, () => st().years.length == 2 && has(k('year_made')), 'الإنشاء');
    await settle(t, c);
    expect(names(2027).toSet(), {'الإدارة', 'الحركات', 'الميرة', 'التدريب', 'المخابرة', 'القانونية', 'الإعلام'});
    expect(folders(2027), {'1/1': 'التعاميم', '1/33': 'الأوامر الإدارية', '1/4': 'الترقيات', '1/5': 'النقل', '1/9': 'المتفرقة', '3/1': 'الواجبات', '4/1': 'الأرزاق', '5/1': 'الدورات', '6/1': 'الأجهزة'});
    expect(folders(2026).length, 10);
    expect(folders(2026)['1/3'], 'الأوامر');

    // 2028 من 2027: ما تُرك في 2027 لا يعود وحده من المرجع، ويظهر لتختاره
    final next = buildYearPlan(st(), 2028, from: year(2027));
    expect(next.newFolders, 9);
    final back = [for (final x in next.sections) for (final f in x.folders) if (!f.on) numberKey(f.number)];
    expect(back.toSet(), {'1/2', '1/3', '8/1'});

    // التراجع الكامل: السنة كلها تُحذف ومرجعها الجديد معها
    await tap(t, 'year_made_undo');
    await tap(t, 'year_undo_yes');
    await until(t, () => st().years.length == 1, 'حُذفت السنة');
    await settle(t, c);
    expect(Directory('${st().root.path}${sep}2027').existsSync(), isFalse);
    expect(folderRefsFor(st(), 'الإدارة').map((r) => numberKey(r.number)).toSet(), {'1/1', '1/2', '1/3', '1/4', '1/5'});
    await until(t, () => has(k('new_year_go')), 'عادت بطاقة السنة');

    // سنة فارغة، ثم حذفها من القائمة
    await tap(t, 'new_year_go');
    await until(t, () => has(k('plan_go')), 'المعاينة');
    await tap(t, 'plan_none');
    expect(find.text('أنشئ سنة 2027 فارغة'), findsOneWidget);
    await tap(t, 'plan_go');
    await until(t, () => st().years.length == 2, 'سنة فارغة');
    await settle(t, c);
    expect(names(2027), isEmpty);
    await tap(t, 'archive_year_pick');
    await tap(t, 'archive_year_remove');
    await tap(t, 'delete_yes');
    await until(t, () => st().years.length == 1, 'حذف السنة');
    await settle(t, c);
    await close(t);
  });

  testWidgets('الكمبيوتر: المعاينة بعرض كامل، والرجوع بلا إنشاء لا يغيّر شيئاً', (t) async {
    await start(t, const Size(1366, 768));
    final was = Directory(st().root.path).listSync(recursive: true).length;
    await tap(t, 'new_year_go');
    await until(t, () => has(k('plan_go')), 'المعاينة');
    await tap(t, 'plan_section_open_الاداره');
    await shot(t, 'plan_wide');
    await t.pump(const Duration(milliseconds: 600));
    await t.pageBack();
    await t.pump(const Duration(milliseconds: 600));
    expect(st().years.length, 1);
    expect(Directory(st().root.path).listSync(recursive: true).length, was);
    await close(t);
  });
}
