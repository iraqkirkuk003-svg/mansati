import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_sync.dart';
import 'package:nexa/core/archive/folder_refs.dart';
import 'package:nexa/core/archive/manual_doc.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:nexa/features/archive/archive_screen.dart';
import 'package:nexa/features/archive/archive_transfer_ui.dart' show reviewMerge;
import 'package:nexa/features/archive/folder_screen.dart';
import 'package:nexa/features/archive/reference_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/archive_ui.dart';
import 'helpers/crawl.dart' show NoPicker;
import 'screens_test.dart' show loadFonts;

/// طلب عباس 1 يناير 2027: المشاريع (اسم ومكان وحذف واسترجاع)، ومقارنة مشروعين ومرجعين والتحكم بكل اختلاف. بيانات وهمية.
void main() {
  setUpAll(loadFonts);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FilePickerPlatform.instance = NoPicker();
  });
  tearDown(() {
    NoPicker.pickDir = null;
    ArchiveCtx.close();
  });

  Future<ArchiveCtx> make(String path, List<(String, String, String)> folders, {int year = 2027, List<(String, String)> books = const []}) async {
    final c = await ArchiveCtx.open(path), s = c.store..ownUnit = 'الفوج التجريبي';
    final y = s.years.where((x) => x.year == year).firstOrNull ?? s.addYear(year);
    for (final (sec, name, num) in folders) {
      s.addFolder((s.sectionsOf(y.id).where((x) => x.name == sec).firstOrNull ?? s.addSection(y.id, sec)).id, name, num);
    }
    learnAllFolderRefs(s);
    for (final (folder, n) in books) {
      await addManualDoc(s, s.folders.firstWhere((f) => f.name == folder), DocKind.incoming, number: n, date: '$year/1/2', subject: 'كتاب $n', unit: 'اللواء التجريبي');
    }
    await s.ensureFolders();
    await c.commit(registers: s.folders);
    return c;
  }

  Future<void> idle(WidgetTester t, String why) => until(t, () => !has(find.byType(CircularProgressIndicator)), why);

  for (final (name, w) in [('هاتف', const Size(412, 915)), ('حاسوب', const Size(1600, 950))]) {
    testWidgets('مشروع من جهاز آخر: يرى كل اختلاف ويختار، ثم تراجع عن الدمج كله ($name)', (t) async {
      size(t, w);
      late ArchiveCtx c;
      late File zip;
      late String new30;
      await t.runAsync(() async {
        docs = Directory.systemTemp.createTempSync('merge_ui');
        mockPaths();
        c = await make('${docs.path}$sepالحاسبة', [('الإدارة', 'التعاميم', '1/1'), ('الأفراد', 'الإجازات', '2/1')], books: [('التعاميم', '10')]);
        final o = await ArchiveStore.open(Directory('${docs.path}$sepالهاتف'));
        await mergeArchivePackage(o, await exportArchiveFile(c.store));
        final f = o.folders.firstWhere((x) => x.name == 'التعاميم');
        await addManualDoc(o, f, DocKind.incoming, number: '20', date: '2027/1/3', subject: 'كتاب 20', unit: 'اللواء التجريبي');
        new30 = (await addManualDoc(o, f, DocKind.incoming, number: '30', date: '2027/1/3', subject: 'كتاب 30', unit: 'اللواء التجريبي')).doc.id;
        await o.renameFolder(f, 'التعاميم والأوامر', f.number);
        o.addFolder(o.sections.firstWhere((x) => x.name == 'الأفراد').id, 'الترقيات', '2/2');
        await o.save();
        zip = await exportArchiveFile(o);
      });
      final fid = c.store.folders.firstWhere((x) => x.name == 'التعاميم').id;
      String? said;
      await t.pumpWidget(app(Builder(builder: (x) => Scaffold(body: FilledButton(key: const Key('go'), onPressed: () async => said = '${await reviewMerge(x, c, zip, 'هاتف عباس')}', child: const Text('افتح'))))));
      await tap(t, 'go');
      await until(t, () => has(k('diff_merge')), 'المقارنة');
      await shot(t, 'merge_${w.width.toInt()}');
      expect(has(k('diff_replace')), isFalse);
      await tap(t, 'diff_pick_doc:$new30'); // لا أريده
      await tap(t, 'diff_pick_folder:$fid'); // أريد الاسم الوارد
      expect(has(find.text('يُؤخذ الوارد بدل الموجود')), isTrue);
      await shot(t, 'merge_${w.width.toInt()}_picked');
      await tap(t, 'diff_merge');
      await until(t, () => said != null, 'الدمج');
      await settle(t, c);
      expect({for (final d in c.store.docs) d.number}, {'10', '20'});
      expect({for (final f in c.store.folders) f.name}, {'التعاميم والأوامر', 'الإجازات', 'الترقيات'});
      // التراجع من داخل إضبارة أضافها الدمج نفسه: تُزال والشاشة مفتوحة بلا خطأ
      await t.pumpWidget(app(FolderScreen(ctx: c, folder: c.store.folders.firstWhere((f) => f.name == 'الترقيات'))));
      await t.pump(const Duration(milliseconds: 400));
      await tap(t, 'archive_undo');
      await tap(t, 'undo_0');
      if (has(k('undo_yes'))) await tap(t, 'undo_yes');
      await until(t, () => c.store.folders.length == 2, 'التراجع');
      await settle(t, c);
      expect(t.takeException(), isNull);
      expect({for (final f in c.store.folders) f.name}, {'التعاميم', 'الإجازات'});
      expect({for (final d in c.store.docs) if (!d.isDeleted) d.number}, {'10'});
      await close(t);
    });
  }

  testWidgets('مقارنة 3000 كتاب: الشاشة تُفتح وتُطوى بلا تعليق', (t) async {
    size(t, const Size(412, 915));
    late ArchiveCtx c;
    late File zip;
    await t.runAsync(() async {
      docs = Directory.systemTemp.createTempSync('merge_big');
      mockPaths();
      c = await make('${docs.path}$sepمشروع', [('الإدارة', 'التعاميم', '1/1')]);
      final o = await ArchiveStore.open(Directory('${docs.path}$sepآخر')), f = o.addFolder(o.addSection(o.addYear(2027).id, 'الإدارة').id, 'التعاميم', '1/1');
      for (var i = 0; i < 3000; i++) {
        o.docs.add(ArchiveDoc(id: 'd$i', folderId: f.id, kind: DocKind.incoming, number: '$i', date: '2027/1/2', subject: 'كتاب $i', createdAt: DateTime(2027)));
      }
      await o.save();
      zip = await exportArchiveFile(o);
    });
    await t.pumpWidget(app(Builder(builder: (x) => Scaffold(body: FilledButton(key: const Key('go'), onPressed: () => reviewMerge(x, c, zip, 'هاتف'), child: const Text('افتح'))))));
    await tap(t, 'go');
    await until(t, () => has(k('diff_merge')), 'المقارنة');
    expect(find.textContaining('3000 سيُضاف'), findsWidgets);
    await t.pump(const Duration(milliseconds: 400));
    final w = Stopwatch()..start();
    await t.tap(find.textContaining('إضبارة «التعاميم»').first);
    await t.pump();
    final ms = w.elapsedMilliseconds;
    debugPrint('فتح إضبارة فيها 3000 كتاب: $ms ms');
    expect(ms, lessThan(3000));
    expect(find.textContaining('واردة ').evaluate().length, lessThan(60), reason: 'يُرسم ما على الشاشة فقط');
    await tap(t, 'diff_cancel');
    await close(t);
  });

  for (final (name, w) in [('هاتف', const Size(412, 915)), ('حاسوب', const Size(1600, 950))]) {
    testWidgets('مرجعي ومرجع سنة قديمة: الفرق، وأخذ اسم واحد وتعديله، وتطبيقه على السنة، وتراجع ($name)', (t) async {
      size(t, w);
      late ArchiveCtx c;
      await t.runAsync(() async {
        docs = Directory.systemTemp.createTempSync('refs_ui');
        mockPaths();
        c = await make('${docs.path}$sepمشروع', [('الإدارة', 'التعاميم', '1/1'), ('الإدارة', 'الإجازات', '1/2')]);
        final s = c.store, y = s.addYear(2019), a = s.addSection(y.id, 'الإدارة');
        s
          ..addFolder(a.id, 'التعاميم القديمة', '1/1')
          ..addFolder(a.id, 'الملاك', '1/7');
        await c.commit(registers: s.folders);
      });
      final s = c.store, y = s.years.firstWhere((x) => x.year == 2027);
      await t.pumpWidget(app(ReferenceScreen(ctx: c, yearId: y.id, part: RefPart.folders)));
      await tap(t, 'refs_bring');
      await shot(t, 'bring_${w.width.toInt()}');
      await tap(t, 'bring_year_2019');
      await until(t, () => has(k('refs_take_go')), 'المقارنة');
      await shot(t, 'refs_compare_${w.width.toInt()}');
      expect(has(find.text('عندك: «التعاميم»')), isTrue);
      await tap(t, 'refs_edit_1/1');
      await type(t, 'refs_edit_name', 'التعاميم العامة');
      await tap(t, 'refs_edit_ok');
      await tap(t, 'refs_year_2027');
      await shot(t, 'refs_compare_${w.width.toInt()}_picked');
      await tap(t, 'refs_take_go');
      await until(t, () => s.folderByNumber(y.id, '1/7') != null && has(k('refs_bring')), 'أُخذ المحدد');
      await settle(t, c);
      expect({for (final r in folderRefsFor(s, 'الإدارة')) r.name}, {'التعاميم العامة', 'الإجازات', 'الملاك'});
      expect({for (final f in s.foldersOfYear(y.id)) f.name}, {'التعاميم العامة', 'الإجازات', 'الملاك'});
      expect({for (final f in s.foldersOfYear(s.years.last.id)) f.name}, {'التعاميم القديمة', 'الملاك'}, reason: 'السنة القديمة كما هي');
      await c.undoStepIn(t);
      expect({for (final f in s.foldersOfYear(y.id)) f.name}, {'التعاميم', 'الإجازات'});
      expect({for (final r in folderRefsFor(s, 'الإدارة')) r.name}, {'التعاميم', 'الإجازات'});
      expect(t.takeException(), isNull);
      await close(t);
    });
  }

  testWidgets('المشاريع: تغيير الاسم والمكان، والحذف ثم التراجع، والاسترجاع من المحذوفة، للمفتوح ولغيره', (t) async {
    size(t, const Size(412, 915));
    late String other;
    await t.runAsync(() async {
      docs = Directory.systemTemp.createTempSync('proj_ui');
      mockPaths();
      other = '${docs.path}$sepمشروع ثانٍ';
      await make(other, [('الإدارة', 'أخرى', '1/9')], books: [('أخرى', '900')]);
      ArchiveCtx.close();
      await make('${docs.path}$sepالأرشفة والترحيل', [('الإدارة', 'التعاميم', '1/1')], books: [('التعاميم', '100')]);
    });
    Future<void> menu(String project, String act) async {
      await tap(t, 'archive_menu');
      await tap(t, 'archive_menu_projects');
      await until(t, () => has(k('project_menu_$project')), 'المشروع $project');
      await t.pump(const Duration(milliseconds: 400));
      if (act == 'project_rename') await shot(t, 'projects_sheet');
      await tap(t, 'project_menu_$project');
      await tap(t, act);
    }

    String root() => ArchiveCtx.current!.store.root.path;
    await t.pumpWidget(app(const ArchiveScreen()));
    await until(t, () => has(k('archive_quick_add')), 'الأرشيف');

    // المفتوح: اسم جديد، ويبقى مفتوحاً بعمله
    await menu('الأرشفة والترحيل', 'project_rename');
    await type(t, 'archive_ask_field', 'أرشيف 2027');
    await tap(t, 'archive_ask_ok');
    await until(t, () => ArchiveCtx.current != null && root().endsWith('أرشيف 2027') && has(k('archive_quick_add')), 'الاسم الجديد');
    await idle(t, 'الفتح');
    expect(ArchiveCtx.current!.store.docs.single.number, '100');
    expect(Directory('${docs.path}$sepالأرشفة والترحيل').existsSync(), isFalse);

    // غير المفتوح: إلى مكان آخر
    final disk = Directory('${docs.path}$sepقرص')..createSync();
    NoPicker.pickDir = disk.path;
    await menu('مشروع ثانٍ', 'project_move');
    await tap(t, 'project_move_go');
    await until(t, () => File('${disk.path}$sepمشروع ثانٍ$sep.nexa_archive${sep}archive.json').existsSync() && !Directory(other).existsSync(), 'النقل');
    await idle(t, 'بعد النقل');
    expect(root(), endsWith('أرشيف 2027'), reason: 'المفتوح كما هو');

    // حذف المفتوح، ثم «تراجع» من الرسالة: يرجع ويُفتح
    await menu('أرشيف 2027', 'project_delete');
    await tap(t, 'project_delete_go');
    await until(t, () => ArchiveCtx.current == null && has(find.text('تراجع')), 'الحذف');
    expect(Directory('${docs.path}$sepأرشيف 2027').existsSync(), isFalse);
    await t.pump(const Duration(seconds: 1));
    await shot(t, 'project_deleted');
    await t.tap(find.text('تراجع'));
    await until(t, () => ArchiveCtx.current != null && has(k('archive_quick_add')), 'الرجوع');
    await idle(t, 'الفتح بعد الاسترجاع');
    expect((root().endsWith('أرشيف 2027'), ArchiveCtx.current!.store.docs.single.number), (true, '100'));

    // حذفه من جديد، واسترجاعه من «المشاريع المحذوفة» في شاشة البداية
    await menu('أرشيف 2027', 'project_delete');
    await tap(t, 'project_delete_go');
    await until(t, () => has(k('archive_all_projects')), 'شاشة البداية');
    await tap(t, 'archive_all_projects');
    await tap(t, 'project_bin');
    await shot(t, 'project_bin');
    await tap(t, 'project_restore_0');
    await until(t, () => ArchiveCtx.current != null && has(k('archive_quick_add')), 'الاسترجاع');
    await idle(t, 'الفتح');
    expect(ArchiveCtx.current!.store.docs.single.number, '100');
    expect(t.takeException(), isNull);
    await close(t);
  });
}

extension on ArchiveCtx {
  Future<void> undoStepIn(WidgetTester t) async {
    await t.runAsync(() => undoStep(undo.steps.last));
    await settle(t, this);
  }
}
