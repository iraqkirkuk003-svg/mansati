import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_text.dart';
import 'package:nexa/core/archive/manual_doc.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:nexa/features/archive/doc_screen.dart';
import 'package:nexa/features/archive/folder_screen.dart';
import 'package:nexa/features/archive/forms_delete_screen.dart';
import 'package:nexa/features/archive/page_zoom.dart';
import 'package:nexa/features/common/pick_files.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/archive_ui.dart';
import 'screens_test.dart' show loadFonts;

/// زوايا شاشة الوثيقة والإضبارة وإفراغ النماذج: كل زر بنتيجته الحقيقية (طلب عباس 31 ديسمبر 2026: افحص الي ناسيه).
void main() {
  late ArchiveCtx c;
  ArchiveStore st() => c.store;
  setUpAll(loadFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() {
    debugPickFiles = null;
    ArchiveCtx.close();
  });

  Future<void> start(WidgetTester t, Widget Function() w, [Size sz = const Size(412, 1800)]) async {
    size(t, sz);
    c = (await t.runAsync(openCorner))!;
    await t.pumpWidget(app(w()));
    await t.pump(const Duration(milliseconds: 400));
  }

  testWidgets('الوثيقة: نقل ← رقم الإضبارة يتغير بالشاشة والنموذج، والحفظ بعده لا يرجع القديم، و«تبقى هنا» تعيد الرقم', (t) async {
    await start(t, () => DocScreen(ctx: c, doc: doc(c, '10')));
    final d = doc(c, '10'), from = byNum(c, '1/2/1'), to = byNum(c, '1/47');
    await tapText(t, 'نقل');
    await tap(t, 'move_to_${to.id}');
    await tapText(t, 'انقل');
    await until(t, () => d.folderId == to.id, 'انتقلت');
    await settle(t, c);
    expect(numberKey(d.fileRef), '1/47');
    expect(numberKey(t.widget<TextField>(k('archive_field_fileRef')).controller!.text), '1/47');
    expect((inRegister(c, from, 'كتاب مصور عشرة'), inRegister(c, to, 'كتاب مصور عشرة')), (false, true));
    expect(d.pages.every((p) => p.contains('عام - ١-٤٧') && File('${st().root.path}$sep$p').existsSync()), isTrue, reason: 'صورها انتقلت: ${d.pages}');
    // حفظ تعديل بعد النقل: تبقى في مكانها بلا سؤال
    await type(t, 'archive_field_subject', 'كتاب مصور معدل');
    await tap(t, 'archive_approve');
    await until(t, () => d.subject == 'كتاب مصور معدل', 'الحفظ');
    await settle(t, c);
    expect((has(k('archive_move_yes')), d.folderId, inRegister(c, to, 'كتاب مصور معدل')), (false, to.id, true));
    // رقم إضبارة أخرى ثم «تبقى هنا»
    await type(t, 'archive_field_fileRef', '١/٢/١');
    await tap(t, 'archive_approve');
    await tap(t, 'archive_move_no');
    await settle(t, c);
    expect((d.folderId, numberKey(d.fileRef)), (to.id, '1/47'));
    await close(t);
  });

  testWidgets('الوثيقة: تغيير الصنف ينقل صورها وسطرها فوراً ويبقى بعد الفتح', (t) async {
    await start(t, () => DocScreen(ctx: c, doc: doc(c, '10')));
    final d = doc(c, '10');
    final other = ArchiveStore.grades.firstWhere((g) => g != d.grade && g != st().defaultGrade(st().folderOf(d), d.kind));
    await tapF(t, find.descendant(of: k('archive_grade'), matching: find.text(other)), 'صنف $other');
    await until(t, () => d.grade == other, 'الصنف');
    await settle(t, c);
    expect(d.pages.every((p) => p.contains('صنف $other') && File('${st().root.path}$sep$p').existsSync()), isTrue, reason: '${d.pages}');
    expect(inRegister(c, st().folderOf(d), 'كتاب مصور عشرة'), isTrue);
    final again = (await t.runAsync(() => ArchiveStore.open(st().root)))!;
    expect(again.docs.firstWhere((x) => x.number == '10').grade, other);
    await close(t);
  });

  testWidgets('الوثيقة: «هذا الأصل» و«إضافة مرفق» يغيران الملفات، والحذف ثم «تراجع» يرجع لنفس التسلسل', (t) async {
    await start(t, () => Builder(builder: (x) => Scaffold(body: TextButton(onPressed: () => Navigator.push(x, MaterialPageRoute<void>(builder: (_) => DocScreen(ctx: c, doc: doc(c, '10')))), child: const Text('فتح')))));
    final d = doc(c, '10');
    await tapText(t, 'فتح');
    await tapText(t, 'مرفق 2');
    await tap(t, 'archive_make_original');
    final want = page(3).readAsBytesSync();
    await until(t, () => File('${st().root.path}$sep${d.pages.first}').existsSync() && !has(find.byType(LinearProgressIndicator)), 'الأصل الجديد');
    await settle(t, c);
    expect(await t.runAsync(() => st().pageBytes(d.pages.first)), want);
    debugPickFiles = (_) async => [page(7).path, page(8).path];
    await tap(t, 'archive_attach');
    await tap(t, 'archive_attach_files');
    await until(t, () => d.pages.length == 5, 'المرفقات');
    await settle(t, c);
    expect(d.pages.every((p) => File('${st().root.path}$sep$p').existsSync()), isTrue);
    expect(await t.runAsync(() => st().pageBytes(d.pages.last)), page(8).readAsBytesSync());

    expect(st().seqOf(d), 1);
    await tap(t, 'archive_delete');
    await tap(t, 'archive_delete_ok');
    await until(t, () => d.isDeleted && has(find.text('تراجع')), 'الحذف');
    await settle(t, c);
    expect(inRegister(c, byNum(c, '1/2/1'), 'كتاب مصور عشرة'), isFalse);
    await tapText(t, 'تراجع');
    await until(t, () => !d.isDeleted, 'التراجع');
    await settle(t, c);
    expect(st().seqOf(d), 1, reason: 'نفس تسلسلها قبل الحذف');
    await close(t);
  });

  testWidgets('الوثيقة الواردة: إضافة الجهة إلى المرجع؛ والصادرة: «وحدتي» و«ثبّته اسم وحدتي»', (t) async {
    await start(t, () => DocScreen(ctx: c, doc: doc(c, '11')));
    await type(t, 'archive_field_unit', 'مديرية جديدة للاختبار');
    await tap(t, 'archive_approve');
    await until(t, () => doc(c, '11').unit == 'مديرية جديدة للاختبار', 'الجهة');
    await settle(t, c);
    await tap(t, 'archive_unit_add_ref');
    await until(t, () => st().units.any((u) => u.name == 'مديرية جديدة للاختبار'), 'المرجع');
    await until(t, () => !has(k('archive_unit_add_ref')), 'الزر يختفي بعد الإضافة');

    await t.pumpWidget(app(DocScreen(key: UniqueKey(), ctx: c, doc: doc(c, '13'))));
    await t.pump(const Duration(milliseconds: 400));
    await type(t, 'archive_field_unit', 'اسم آخر');
    await tap(t, 'archive_approve');
    await until(t, () => doc(c, '13').unit == 'اسم آخر', 'الاسم الآخر');
    await settle(t, c);
    await tap(t, 'archive_unit_use_own');
    expect(t.widget<TextField>(k('archive_field_unit')).controller!.text, 'الفوج التجريبي');
    await type(t, 'archive_field_unit', 'الفوج التجريبي الأول');
    await tap(t, 'archive_approve');
    await settle(t, c);
    await tap(t, 'archive_unit_set_own');
    await tapText(t, 'تغيير');
    await until(t, () => st().ownUnit == 'الفوج التجريبي الأول', 'وحدتي');
    await close(t);
  });

  testWidgets('الوثيقة: تنبيه عدد المرفقات وتجاهله، وإرجاعها للمراجعة يخرجها من السجل', (t) async {
    await start(t, () {
      doc(c, '10').attachNames = ['كشف', 'قائمة', 'صورة', 'جدول'];
      return DocScreen(ctx: c, doc: doc(c, '10'));
    });
    expect(has(k('archive_attach_warning')), isTrue);
    await tapF(t, find.descendant(of: k('archive_attach_warning'), matching: find.text('تجاهل')), 'تجاهل');
    expect(has(k('archive_attach_warning')), isFalse);
    await tap(t, 'archive_unapprove');
    await tap(t, 'archive_unapprove_ok');
    await until(t, () => doc(c, '10').status == DocStatus.pending, 'المراجعة');
    await settle(t, c);
    expect(inRegister(c, byNum(c, '1/2/1'), 'كتاب مصور عشرة'), isFalse);
    expect(inRegister(c, byNum(c, '1/2/1'), 'كتاب مكتوب'), isTrue);
    await close(t);
  });

  testWidgets('الإضبارة: الفلاتر والبحث، وتحديد عدة وثائق: نقل وتراجع، وحذف وتراجع بنفس التسلسل', (t) async {
    await start(t, () => FolderScreen(ctx: c, folder: byNum(c, '1/2/1')), const Size(412, 1400));
    final f = byNum(c, '1/2/1'), to = byNum(c, '1/47');
    int tiles() => [for (final n in ['10', '11', '13']) if (has(k('archive_doc_${doc(c, n).id}'))) n].length;
    expect(tiles(), 3);
    await tap(t, 'archive_filter_outgoing');
    expect(tiles(), 2);
    await tap(t, 'archive_filter_incoming');
    expect(tiles(), 1);
    await tap(t, 'archive_filter_pending');
    expect(tiles(), 0);
    await tap(t, 'archive_filter_all');
    await t.enterText(find.byType(TextField).first, 'ثالث');
    await t.pump(const Duration(milliseconds: 300));
    expect(tiles(), 1);
    await t.enterText(find.byType(TextField).first, '١١');
    await t.pump(const Duration(milliseconds: 300));
    expect((tiles(), has(k('archive_doc_${doc(c, '11').id}'))), (1, true));
    await t.enterText(find.byType(TextField).first, '');
    await t.pump(const Duration(milliseconds: 300));

    Future<void> select() async {
      await t.longPress(k('archive_doc_${doc(c, '10').id}'));
      await t.pump(const Duration(milliseconds: 300));
      await tap(t, 'archive_doc_${doc(c, '11').id}');
      expect(find.text('محدد 2'), findsOneWidget);
    }

    await select();
    await tap(t, 'archive_sel_move');
    await tapF(t, find.descendant(of: find.byType(SimpleDialog), matching: find.textContaining('عام')), 'الوجهة');
    await tapText(t, 'انقل');
    await until(t, () => doc(c, '10').folderId == to.id && doc(c, '11').folderId == to.id, 'النقل');
    await settle(t, c);
    expect((inRegister(c, f, 'كتاب مكتوب'), inRegister(c, to, 'كتاب مكتوب'), numberKey(doc(c, '11').fileRef)), (false, true, '1/47'));
    await tapText(t, 'تراجع');
    await until(t, () => doc(c, '10').folderId == f.id && doc(c, '11').folderId == f.id, 'التراجع عن النقل');
    await settle(t, c);
    expect((inRegister(c, f, 'كتاب مكتوب'), inRegister(c, to, 'كتاب مكتوب'), numberKey(doc(c, '11').fileRef)), (true, false, '1/2/1'));
    ScaffoldMessenger.of(t.element(find.byType(FolderScreen))).clearSnackBars();
    await t.pump(const Duration(milliseconds: 600));

    await select();
    await tap(t, 'archive_sel_delete');
    await tap(t, 'archive_sel_delete_ok');
    await until(t, () => doc(c, '10').isDeleted && doc(c, '11').isDeleted, 'الحذف');
    await settle(t, c);
    expect(st().seqOf(doc(c, '13')), 1);
    await tapText(t, 'تراجع');
    await until(t, () => !doc(c, '10').isDeleted, 'التراجع عن الحذف');
    await settle(t, c);
    expect([for (final n in ['10', '11', '13']) st().seqOf(doc(c, n))], [1, 2, 3], reason: 'التسلسل كما كان');
    // تحديد الكل ثم إلغاؤه
    await t.longPress(k('archive_doc_${doc(c, '13').id}'));
    await t.pump(const Duration(milliseconds: 300));
    await tap(t, 'archive_sel_all');
    expect(find.text('محدد 3'), findsOneWidget);
    await tap(t, 'archive_sel_cancel');
    expect(has(k('archive_sel_all')), isFalse);
    await close(t);
  });

  testWidgets('إفراغ النماذج: سنة وقسم وإضبارة، ونوع وصنف والمكتوبة فقط، ثم «تراجع»', (t) async {
    await start(t, () => FormsDeleteScreen(ctx: c, yearId: st().years.single.id), const Size(412, 1500));
    await t.runAsync(() async {
      await addManualDoc(st(), byNum(c, '4/1'), DocKind.incoming, number: '40', date: '2027/2/1', subject: 'أرزاق', unit: 'اللواء التجريبي');
      await c.commit(registers: st().folders);
    });
    await settle(t, c);
    String button() => t.widget<Text>(find.descendant(of: k('forms_clear'), matching: find.byType(Text))).data!;
    await tap(t, 'forms_kind_all');
    expect(button(), contains('(4 في النماذج)'));
    await tap(t, 'forms_kind_out');
    expect(button(), contains('(2 في النماذج)'));
    await tap(t, 'forms_kind_all');
    await tap(t, 'forms_manual_only');
    expect(button(), contains('(3 في النماذج)'));
    await tap(t, 'forms_manual_only');
    await tap(t, 'forms_scope_section');
    expect(button(), 'اختر القسم');
    await tap(t, 'forms_section');
    await tapF(t, find.text('الميرة').hitTestable(), 'الميرة');
    expect(button(), contains('(1 في النماذج)'));
    await tap(t, 'forms_scope_folder');
    await tap(t, 'forms_folder');
    await tapF(t, find.textContaining('نقل وتعيين الضباط').hitTestable(), 'الإضبارة');
    expect(button(), contains('(3 في النماذج)'));
    await tap(t, 'forms_clear');
    await tap(t, 'forms_delete_ok');
    await until(t, () => st().docs.where((d) => !d.isDeleted).length == 1, 'الإفراغ');
    await settle(t, c);
    expect((inRegister(c, byNum(c, '1/2/1'), 'كتاب'), inRegister(c, byNum(c, '4/1'), 'أرزاق')), (false, true));
    await tapText(t, 'تراجع');
    await until(t, () => st().docs.every((d) => !d.isDeleted), 'التراجع');
    await settle(t, c);
    expect([for (final n in ['10', '11', '13']) st().seqOf(doc(c, n))], [1, 2, 3]);
    expect(inRegister(c, byNum(c, '1/2/1'), 'كتاب ثالث'), isTrue);
    await close(t);
  });

  testWidgets('شاشة ترتيب عدة كتب: النجمة والأرقام على الصور، والتكبير، ونجمة المرفق تجعله أصل كتابه', (t) async {
    size(t, const Size(412, 915));
    docs = Directory.systemTemp.createTempSync('grp');
    final files = [for (var i = 1; i <= 4; i++) page(i)];
    List<List<File>>? got;
    await t.pumpWidget(app(Builder(
      builder: (x) => Scaffold(body: TextButton(onPressed: () async => got = await Navigator.push(x, MaterialPageRoute<List<List<File>>>(builder: (_) => GroupPagesScreen(groups: [files], kind: DocKind.incoming))), child: const Text('فتح'))),
    )));
    c = (await t.runAsync(openCorner))!;
    await tapText(t, 'فتح');
    List<int?> marks() => [for (final m in t.widgetList<PageMark>(find.byType(PageMark))) m.index];
    expect(marks(), [0, 1, 2, 3]);
    await tap(t, 'group_page_2');
    expect(marks(), [0, 1, 0, 1]);
    await shot(t, 'group');
    await tap(t, 'group_make_original_3');
    await tap(t, 'group_zoom_1');
    expect(has(k('page_zoom')), isTrue);
    await t.tap(find.descendant(of: k('page_zoom'), matching: find.byType(BackButton)));
    await t.pump(const Duration(milliseconds: 500));
    await tap(t, 'group_ok');
    expect([for (final g in got!) [for (final f in g) f.path]], [
      [files[0].path, files[1].path],
      [files[3].path, files[2].path],
    ]);
    await close(t);
  });
}
