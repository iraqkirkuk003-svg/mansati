import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/folder_refs.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:nexa/features/archive/manual_doc_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/archive_ui.dart';
import 'helpers/crawl.dart' show NoPicker;
import 'screens_test.dart' show loadFonts;

/// إضافة وثيقة على الحاسوب كما صوّرها عباس (1 يناير 2027): مشروع جديد بلا مرجع، والحفظ يقف على اسم الإضبارة. بيانات وهمية.
void main() {
  setUpAll(loadFonts);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FilePickerPlatform.instance = NoPicker();
  });
  tearDown(ArchiveCtx.close);

  testWidgets('بلا مرجع: الخانة الناقصة تُؤشَّر، وجلب المراجع من مشروع آخر يكتب الاسم وحده، ثم يُحفظ', (t) async {
    size(t, const Size(1920, 1000));
    late ArchiveCtx c;
    await t.runAsync(() async {
      docs = Directory.systemTemp.createTempSync('entry');
      mockPaths();
      // مشروع آخر على الجهاز فيه المرجع
      final old = await ArchiveStore.open(Directory('${docs.path}$sepمشروع الهاتف'));
      final x = old.addSection(old.addYear(2026).id, 'الإدارة');
      old.addFolder(x.id, 'نقل وتعيين الضباط', '1/2/1');
      learnAllFolderRefs(old);
      await old.save();
      c = await ArchiveCtx.open('${docs.path}$sepمشروع الحاسبة');
      c.store.ownUnit = 'الفوج التجريبي';
      c.store.addSection(c.store.addYear(2027).id, 'الإدارة');
      await c.store.ensureFolders();
      await c.commit();
    });
    await t.pumpWidget(app(ManualDocScreen(ctx: c, yearId: c.store.years.single.id, kind: DocKind.outgoing)));
    await until(t, () => has(k('manual_save')), 'الشاشة');
    await tap(t, 'manual_save');
    expect(find.text('مطلوب'), findsNWidgets(2), reason: 'رقم الوثيقة والموضوع');
    await type(t, 'manual_section_key', '1');
    await type(t, 'manual_fileref', '2');
    await type(t, 'manual_spec', '1');
    await type(t, 'manual_number', '3');
    await type(t, 'manual_subject', 'سد نقص ضباط');
    expect(find.text('مطلوب'), findsNothing);
    await shot(t, 'entry_wide_new');
    await tap(t, 'manual_save');
    expect(c.store.docs, isEmpty, reason: 'بلا اسم لا تُحفظ');
    await shot(t, 'entry_wide_missing');
    await tap(t, 'manual_bring_refs');
    await shot(t, 'entry_bring');
    await tap(t, 'bring_from_مشروع الهاتف');
    await until(t, () => has(k('refs_take_go')), 'مقارنة المرجعين');
    await shot(t, 'entry_refs_compare');
    await tap(t, 'refs_take_go');
    await until(t, () => folderRefsFor(c.store, 'الإدارة').isNotEmpty && !has(find.byType(CircularProgressIndicator)), 'المراجع');
    await settle(t, c);
    expect(t.widget<TextField>(k('manual_folder_name')).controller!.text, 'نقل وتعيين الضباط');
    await tap(t, 'manual_save');
    await until(t, () => c.store.docs.length == 1, 'الحفظ');
    await settle(t, c);
    expect((c.store.folderOf(c.store.docs.single).name, c.store.docs.single.status), ('نقل وتعيين الضباط', DocStatus.approved));
    await shot(t, 'entry_wide_done');
    // بعد الإضافة: تراجع يعيد البيانات إلى الخانات ويزيل الإضبارة التي أُنشئت لها، ثم حفظ من جديد
    await tap(t, 'manual_undo_last');
    await until(t, () => c.store.docs.isEmpty && !has(find.byType(CircularProgressIndicator)), 'تراجع');
    await settle(t, c);
    expect(c.store.folders, isEmpty);
    expect((t.widget<TextField>(k('manual_number')).controller!.text, t.widget<TextField>(k('manual_subject')).controller!.text, t.widget<TextField>(k('manual_folder_name')).controller!.text), ('3', 'سد نقص ضباط', 'نقل وتعيين الضباط'));
    await shot(t, 'entry_wide_undone');
    expect(t.widget<TextField>(k('manual_folder_name')).decoration!.errorText, isNull);
    await type(t, 'manual_number', '4');
    await tap(t, 'manual_save');
    await until(t, () => c.store.docs.length == 1, 'حفظ بعد التصحيح');
    await settle(t, c);
    expect((c.store.docs.single.number, c.store.folders.length), ('4', 1));
    // تعديل: يفتح الكتاب نفسه
    await tap(t, 'manual_edit_last');
    await until(t, () => has(find.textContaining('وثيقة صادرة 4')), 'شاشة الكتاب');
    await t.pageBack();
    await t.pump(const Duration(milliseconds: 500));
    await until(t, () => has(k('manual_delete_last')), 'الرجوع');
    expect(t.takeException(), isNull);
    await close(t);
  });
}
