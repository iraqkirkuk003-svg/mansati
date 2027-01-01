import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_sync.dart';
import 'package:nexa/core/archive/other/other_forms.dart';
import 'package:nexa/core/excel/xlsx_pkg.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:nexa/features/archive/archive_screen.dart';
import 'package:nexa/features/archive/other/other_forms_screen.dart';
import 'package:nexa/features/common/pick_files.dart';
import 'package:nexa/glass.dart';
import 'package:nexa/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/archive_ui.dart';
import 'helpers/crawl.dart' show NoPicker;
import 'other_forms_test.dart' as core show docx, p, tbl, tc, tr, xlsx;
import 'screens_test.dart' show loadFonts;

/// «نماذج أخرى» من الشاشات بضغطات حقيقية، على الهاتف والحاسوب، والأرشفة لا يتغير فيها حرف. بيانات وهمية.
void main() {
  late ArchiveCtx c;
  setUpAll(loadFonts);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FilePickerPlatform.instance = NoPicker();
  });
  tearDown(() {
    debugPickFiles = null;
    ArchiveCtx.close();
  });

  Map<String, String> files() => {
        for (final f in c.store.root.listSync(recursive: true).whereType<File>())
          if (!f.path.contains('نماذج أخرى') && !f.path.contains('${sep}other$sep')) f.path: ArchiveStore.sumOf(f.readAsBytesSync())
      };

  Widget dark(Widget w) => RepaintBoundary(
        key: uiKey,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: applyGlass(buildTheme(Brightness.dark, gold: true), 0.55, glassColors(dark: true, gold: true)),
          builder: (_, x) => Directionality(textDirection: TextDirection.rtl, child: x!),
          home: w,
        ),
      );

  for (final (s, night) in [(const Size(393, 851), false), (const Size(1366, 768), true)]) {
    final n = '${s.width.toInt()}';
    testWidgets('جدول مختلف من أوله إلى آخره: إضافة، مراجعة الخانات، إملاء، بحث، تعديل، نقل، حذف، تراجع، سلة ($n)', (t) async {
      size(t, s);
      c = (await t.runAsync(openCorner))!;
      final src = File('${docs.path}${sep}سجل الأجهزة.xlsx')
        ..writeAsBytesSync(core.xlsx([
          ['سجل الأجهزة المستلمة', '', '', '', ''],
          ['المخزن: ..............', '', '', '', ''],
          ['ت', 'اسم الجهاز', 'العدد المستلم', 'تاريخ الاستلام', 'الملاحظات'],
          for (var i = 1; i <= 3; i++) ['$i', '', '', '', ''],
          ['توقيع أمين المخزن', '', '', '', ''],
        ], (s, _) => s.setMerges(['A1:E1', 'A2:E2', 'A7:E7'])));
      debugPickFiles = (_) async => [src.path];
      SharedPreferences.setMockInitialValues({'archive_root': c.store.root.path});
      ArchiveCtx.close();
      await t.pumpWidget(night ? dark(const ArchiveScreen()) : app(const ArchiveScreen()));
      await until(t, () => has(k('archive_menu')) && ArchiveCtx.current != null, 'الأرشفة');
      c = ArchiveCtx.current!;
      await settle(t, c);
      final before = (await t.runAsync(() async => files()))!;
      expect(has(k('other_bar')), isFalse, reason: 'لا يزاحم الشاشة قبل أول نموذج');
      await tap(t, 'archive_menu');
      await tap(t, 'archive_menu_other');
      await until(t, () => has(k('other_add')), 'نماذج أخرى');
      await shot(t, 'other_empty_$n');
      await tap(t, 'other_add');
      await until(t, () => has(k('other_setup_ok')), 'المراجعة');
      expect(has(find.textContaining('فهم البرنامج')), isTrue);
      await t.pump(const Duration(milliseconds: 700));
      await t.pump(const Duration(milliseconds: 700));
      await shot(t, 'other_setup_$n');
      // العدد المستلم مطلوب، واسم الجهاز قائمة
      await tapF(t, find.text('اسم الجهاز'), 'الخانة');
      await tap(t, 'other_type_choice');
      await type(t, 'other_field_options', 'حاسوب\nطابعة\nماسح');
      await shot(t, 'other_field_$n');
      await tap(t, 'other_field_ok');
      await tapF(t, find.text('العدد المستلم'), 'الخانة');
      await tap(t, 'other_field_required');
      await tap(t, 'other_field_ok');
      await tap(t, 'other_setup_ok');
      await until(t, () => has(k('other_new')), 'فُتح النموذج');
      final store = (await t.runAsync(() => OtherStore.of(c.store.root)))!, f = store.live.single;
      String id(String x) => f.fields.firstWhere((y) => y.title == x).id;
      await shot(t, 'other_none_$n');
      expect(has(k('other_heads_missing')), isTrue);
      await tap(t, 'other_heads');
      await type(t, 'other_in_${id('المخزن')}', 'مخزن تجريبي');
      await tap(t, 'other_save');
      await until(t, () => !has(k('other_heads_missing')), 'أعلى الورقة');
      // إملاء: المطلوب يُنبَّه عليه، و«حفظ وغيره»
      await tap(t, 'other_new');
      await tap(t, 'other_in_${id('اسم الجهاز')}_طابعة');
      await tap(t, 'other_save');
      expect(has(find.text('مطلوبة')), isTrue);
      await shot(t, 'other_fill_$n');
      for (var i = 1; i <= 5; i++) {
        await tap(t, 'other_in_${id('اسم الجهاز')}_${i.isEven ? 'حاسوب' : 'ماسح'}');
        await type(t, 'other_in_${id('العدد المستلم')}', '${i * 10}');
        await type(t, 'other_in_${id('الملاحظات')}', 'جهاز رقم $i');
        await tap(t, i < 5 ? 'other_save_more' : 'other_save');
        await until(t, () => f.live.length == i && !has(find.byType(LinearProgressIndicator)), 'حفظ $i');
      }
      await until(t, () => has(k('other_entry_4')), 'القائمة');
      await t.pump(const Duration(milliseconds: 700));
      await t.pump(const Duration(milliseconds: 700));
      await shot(t, 'other_list_$n');
      XSheet sheet() => XlsxPkg(store.fileAt(f.file).readAsBytesSync()).sheet(0);
      expect((sheet().text(1, 0), sheet().text(7, 2), sheet().text(8, 0)), ('المخزن: مخزن تجريبي', '50', 'توقيع أمين المخزن'));
      // تعديل
      await tap(t, 'other_entry_0');
      await type(t, 'other_in_${id('العدد المستلم')}', '11');
      await tap(t, 'other_save');
      await until(t, () => sheet().text(3, 2) == '11', 'التعديل');
      // نقل الأول إلى الأخير
      await tap(t, 'other_entry_menu_0');
      await tap(t, 'other_move');
      await type(t, 'other_place', '5');
      await tap(t, 'other_place_ok');
      await until(t, () => sheet().text(7, 2) == '11', 'النقل');
      // حذف بتأكيد، ثم تراجع
      await tap(t, 'other_entry_menu_0');
      await tap(t, 'other_delete');
      await shot(t, 'other_delete_$n');
      await tap(t, 'danger_no');
      expect(f.live.length, 5);
      await tap(t, 'other_entry_menu_0');
      await tap(t, 'other_delete');
      await tap(t, 'danger_yes');
      await until(t, () => f.live.length == 4, 'الحذف');
      await tap(t, 'other_undo');
      await shot(t, 'other_undo_$n');
      await tap(t, 'other_undo_0');
      await until(t, () => f.live.length == 5 && sheet().text(7, 2) == '11', 'التراجع');
      // الخانات تُعدَّل بعد الإملاء بلا ضياع
      await tap(t, 'other_menu');
      await tap(t, 'other_edit_fields');
      await type(t, 'other_name', 'سجل أجهزة المخزن');
      await tap(t, 'other_setup_ok');
      await until(t, () => f.name == 'سجل أجهزة المخزن' && f.file.contains('سجل أجهزة المخزن'), 'الاسم');
      expect(store.fileAt(f.file).existsSync(), isTrue);
      // حذف النموذج كله ثم استرجاعه من سلته
      await tap(t, 'other_menu');
      await tap(t, 'other_delete_form');
      await tap(t, 'danger_yes');
      await until(t, () => has(k('other_trash')) && f.deleted, 'حذف النموذج');
      await tap(t, 'other_trash');
      await t.pump(const Duration(milliseconds: 700));
      await t.pump(const Duration(milliseconds: 700));
      await shot(t, 'other_trash_$n');
      await tap(t, 'other_back_${f.id}');
      await until(t, () => !f.deleted, 'الاسترجاع');
      await t.binding.handlePopRoute();
      await t.pump(const Duration(milliseconds: 500));
      await until(t, () => has(k('other_form_سجل أجهزة المخزن')), 'القائمة');
      await t.pump(const Duration(milliseconds: 700));
      await t.pump(const Duration(milliseconds: 700));
      await shot(t, 'other_forms_$n');
      await t.binding.handlePopRoute();
      await until(t, () => has(k('other_bar')), 'الشريط في الشاشة الرئيسية');
      await t.pump(const Duration(milliseconds: 700));
      await t.pump(const Duration(milliseconds: 700));
      await shot(t, 'other_main_$n');
      expect((await t.runAsync(() async => files()))!, before, reason: 'الأرشفة وسجلاتها لم يتغير فيها حرف');
      await close(t);
    }, timeout: const Timeout(Duration(minutes: 6)));
  }

  testWidgets('استمارة وورد على الهاتف: ورقة لكل إدخال، وتنتقل مع حزمة المشروع إلى جهاز آخر وتندمج', (t) async {
    size(t, const Size(360, 740));
    c = (await t.runAsync(openCorner))!;
    final src = File('${docs.path}${sep}طلب.docx')
      ..writeAsBytesSync(core.docx(core.p('الاسم: .............. التاريخ:  /  / 2027') + core.p('الجنس: □ ذكر □ أنثى') + core.tbl([core.tr([core.tc('المهنة'), core.tc('')])])));
    debugPickFiles = (_) async => [src.path];
    await t.pumpWidget(app(OtherFormsScreen(ctx: c)));
    await tap(t, 'other_add');
    await until(t, () => has(k('other_setup_ok')), 'المراجعة');
    await t.pump(const Duration(milliseconds: 700));
    await t.pump(const Duration(milliseconds: 700));
    await shot(t, 'other_setup_form');
    await tap(t, 'other_setup_ok');
    await until(t, () => has(k('other_new')), 'النموذج');
    final store = (await t.runAsync(() => OtherStore.of(c.store.root)))!, f = store.live.single;
    String id(String x) => f.fields.firstWhere((y) => y.title == x).id;
    await tap(t, 'other_new');
    await type(t, 'other_in_${id('الاسم')}', 'شخص تجريبي');
    await tap(t, 'other_in_${id('الجنس')}_ذكر');
    await shot(t, 'other_fill_form');
    await tap(t, 'other_save');
    await until(t, () => has(k('other_entry_0')) && f.live.single.file.isNotEmpty, 'الورقة');
    expect(store.fileAt(f.live.single.file).existsSync(), isTrue);
    await t.runAsync(() async {
      final zip = await exportArchiveZip(c.store);
      final b = await ArchiveStore.open(Directory('${docs.path}${sep}جهاز آخر'));
      final rep = await mergeArchiveZip(b, zip);
      expect('$rep', contains('النماذج الأخرى'));
      final there = await OtherStore.of(b.root);
      expect(there.live.single.live.single.values, f.live.single.values);
      expect(there.fileAt(there.live.single.live.single.file).existsSync(), isTrue);
      expect((await mergeArchiveZip(b, zip)).renamed, isEmpty, reason: 'مرة ثانية: لا جديد');
    });
    await close(t);
  });
}

