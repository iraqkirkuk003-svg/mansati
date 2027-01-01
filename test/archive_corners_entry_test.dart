import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_sync.dart';
import 'package:nexa/core/archive/archive_text.dart';
import 'package:nexa/core/archive/folder_refs.dart';
import 'package:nexa/core/archive/manual_doc.dart';
import 'package:nexa/core/archive/reader.dart';
import 'package:nexa/core/tables/xlsx_builder.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:nexa/features/archive/archive_screen.dart';
import 'package:nexa/features/archive/folder_screen.dart';
import 'package:nexa/features/archive/manual_doc_screen.dart';
import 'package:nexa/features/archive/page_zoom.dart';
import 'package:nexa/features/archive/scanner_inbox_screen.dart';
import 'package:nexa/features/archive/zone_editor.dart';
import 'package:nexa/features/common/pick_files.dart';
import 'package:nexa/features/transfer/transfer_screen.dart' show receiveFolder;
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/archive_ui.dart';
import 'helpers/crawl.dart' show NoPicker;
import 'screens_test.dart' show loadFonts;

/// زوايا الإضافة: شاشة الوثيقة، الماسح، تعليم المواضع، نموذج الإضبارة، تعديل القسم، والأرشيف الواصل. بيانات وهمية.
void main() {
  late ArchiveCtx c;
  ArchiveStore st() => c.store;
  setUpAll(loadFonts);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FilePickerPlatform.instance = NoPicker();
  });
  tearDown(() {
    debugPickFiles = null;
    screenIndic = false;
    ArchiveCtx.close();
  });

  Future<void> start(WidgetTester t, Widget Function() w, [Size sz = const Size(412, 1700)]) async {
    size(t, sz);
    c = (await t.runAsync(openCorner))!;
    await t.pumpWidget(app(w()));
    await t.pump(const Duration(milliseconds: 400));
  }

  String field(WidgetTester t, String key) => t.widget<TextField>(k(key)).controller!.text;

  testWidgets('إضافة وثيقة: السنة، تاريخ غير موجود، التقويم بسنة خطأ، صور بنجمة، صادرة، ثم «احذفها من النماذج»', (t) async {
    await start(t, () {
      final y = c.store.addYear(2026);
      c.store.addFolder(c.store.addSection(y.id, 'الإدارة').id, 'عام', '١/٤٧');
      return ManualDocScreen(ctx: c, yearId: c.store.years.firstWhere((y) => y.year == 2026).id);
    });
    await tap(t, 'manual_year_2027');
    await tapF(t, find.descendant(of: k('manual_kind'), matching: find.text('صادرة')), 'صادرة');
    debugPickFiles = (_) async => [page(21).path, page(22).path, page(23).path];
    await tap(t, 'add_files');
    await until(t, () => has(k('page_2')), 'الصور');
    await until(t, () => has(k('read_again')), 'القراءة انتهت');
    expect((has(k('page_star')), has(k('star_hint'))), (true, true));
    await tap(t, 'page_first_2');
    await until(t, () => has(k('read_again')), 'القراءة الثانية');
    await tap(t, 'page_remove_1');
    expect(has(k('page_2')), isFalse);
    await type(t, 'manual_section_key', '1');
    await type(t, 'manual_fileref', '47');
    await type(t, 'manual_number', '88');
    await type(t, 'manual_subject', 'كتاب صادر بصورته');
    // سنة قُرئت خطأً: التقويم ينفتح ولا يتعطل
    await type(t, 'manual_date', '2072/01/05');
    await tap(t, 'manual_pick_date');
    expect(find.byType(DatePickerDialog), findsOneWidget);
    expect(t.takeException(), isNull);
    await tapF(t, find.descendant(of: find.byType(DatePickerDialog), matching: find.byType(TextButton)).first, 'إغلاق التقويم');
    // يوم غير موجود في التقويم لا يدخل السجل
    await type(t, 'manual_date', '2027/02/31');
    await tap(t, 'manual_save');
    expect(find.textContaining('غير موجود في التقويم'), findsOneWidget);
    expect(st().docs.length, 3);
    await type(t, 'manual_date', '2027/02/28');
    await tap(t, 'manual_save');
    if (has(k('doubt_ok'))) await tap(t, 'doubt_ok');
    await until(t, () => st().docs.length == 4 && has(k('manual_result')), 'الحفظ');
    await settle(t, c);
    final d = doc(c, '88');
    expect((d.kind, d.date, st().folderOf(d).name, st().yearOf(st().sectionOf(st().folderOf(d))).year, d.pages.length), (DocKind.outgoing, '2027/02/28', 'عام', 2027, 2));
    final got = await t.runAsync(() async => [for (final p in d.pages) await st().pageBytes(p)]);
    expect(got, [page(23).readAsBytesSync(), page(22).readAsBytesSync()], reason: 'النجمة نقلت الأصل، والمحذوفة لم تُحفظ');
    expect(inRegister(c, st().folderOf(d), 'كتاب صادر بصورته'), isTrue);
    await tap(t, 'manual_delete_last');
    await tap(t, 'forms_delete_ok');
    await until(t, () => d.isDeleted, 'الحذف');
    await settle(t, c);
    expect(inRegister(c, st().folderOf(d), 'كتاب صادر بصورته'), isFalse);
    // السنة: كتاب 2027 في سنة 2026 ← «ابقِه في 2026»
    await tap(t, 'manual_year_2026');
    await type(t, 'manual_number', '89');
    await type(t, 'manual_subject', 'كتاب بقي في 2026');
    await type(t, 'manual_date', '2027/01/02');
    await tap(t, 'manual_save');
    await tap(t, 'later_year_keep');
    await until(t, () => st().docs.any((d) => d.number == '89'), 'الثاني');
    await settle(t, c);
    expect(st().yearOf(st().sectionOf(st().folderOf(doc(c, '89')))).year, 2026);
    await close(t);
  });

  testWidgets('إضافة وثيقة: الإضبارة المقترحة من موضوع محفوظ قبله، بضغطة', (t) async {
    await start(t, () => ManualDocScreen(ctx: c, yearId: c.store.years.single.id));
    await t.runAsync(() async {
      for (var i = 0; i < 3; i++) {
        await addManualDoc(st(), byNum(c, '4/1'), DocKind.incoming, number: '5$i', date: '2027/1/1${i + 1}', subject: 'تجهيز الأرزاق الجافة للأفواج', unit: 'اللواء التجريبي');
      }
      await c.commit(registers: st().folders);
    });
    await type(t, 'manual_subject', 'تجهيز الأرزاق الجافة للأفواج');
    final near = byNum(c, '4/1').number;
    await tap(t, 'manual_near_$near');
    expect((field(t, 'manual_section_key'), field(t, 'manual_fileref')), ('4', '1'));
    expect(has(k('manual_target_found')), isTrue);
    await close(t);
  });

  testWidgets('الماسح: إزالة ورقة، نجمة الأصل، الضغطة تختار، إلغاء الاختيار، وكل ورقة كتاب مستقل، وتغيير المجلد', (t) async {
    size(t, const Size(412, 915));
    docs = Directory.systemTemp.createTempSync('scan');
    final a = Directory('${docs.path}${sep}a')..createSync(), b = Directory('${docs.path}${sep}b')..createSync();
    for (var i = 1; i <= 4; i++) {
      page(i).copySync('${a.path}${sep}s$i.jpg');
    }
    page(9).copySync('${b.path}${sep}s9.jpg');
    final added = <(List<List<String>>, bool)>[];
    String n(File f) => f.path.split(RegExp(r'[\\/]')).last;
    await t.pumpWidget(app(ScannerInboxScreen(
      dir: a.path,
      kind: DocKind.incoming,
      interval: const Duration(milliseconds: 100),
      onChangeDir: () async => b.path,
      onAdd: (g, keep) async {
        added.add(([for (final x in g) [for (final f in x) n(f)]], keep));
        return {for (var i = 0; i < g.length; i++) i};
      },
    )));
    List<int?> marks() => [for (final m in t.widgetList<PageMark>(find.byType(PageMark))) m.index];
    await until(t, () => marks().length == 4 || has(k('scanner_take_old')), 'الأوراق');
    if (marks().length < 4) await tap(t, 'scanner_take_old');
    await until(t, () => marks().length == 4, 'الأوراق الأربع');
    expect(marks(), [0, 1, 2, 3], reason: 'بلا اختيار: الأولى الأصل');
    await tap(t, 'scanner_remove_0');
    expect(marks(), [0, 1, 2]);
    await tap(t, 'scanner_page_1');
    expect(marks(), [null, 0, null]);
    await tap(t, 'scanner_page_2');
    expect(marks(), [null, 0, 1]);
    await shot(t, 'scanner');
    await tap(t, 'scanner_clear');
    expect(marks(), [0, 1, 2]);
    await tap(t, 'scanner_original_2');
    await tap(t, 'scanner_one_doc');
    await until(t, () => added.length == 1 && marks().isEmpty, 'الإضافة');
    expect(added.single.$1, [
      ['s4.jpg', 's2.jpg', 's3.jpg']
    ]);
    expect(added.single.$2, isTrue, reason: 'النجمة بيد المستخدم');
    expect(File('${a.path}${sep}s1.jpg').existsSync(), isTrue, reason: 'المُزالة تبقى في مجلدها');
    await tap(t, 'scanner_change_dir');
    await until(t, () => t.widget<Text>(k('scanner_dir')).data!.contains('b'), 'المجلد الثاني');
    if (has(k('scanner_take_old'))) await tap(t, 'scanner_take_old');
    await until(t, () => marks().length == 1, 'ورقته');
    page(10).copySync('${b.path}${sep}s10.jpg');
    await until(t, () => marks().length == 2, 'ورقة وصلت الآن');
    await tap(t, 'scanner_each');
    await until(t, () => added.length == 2, 'كل ورقة كتاب');
    expect(added.last.$1.length, 2);
    await close(t);
  });

  testWidgets('تعليم المواضع: اللمس يحدد السطر ويقرؤه، التلقائي، المسح والتراجع، والحفظ يرجع المواضع', (t) async {
    size(t, const Size(412, 915));
    docs = Directory.systemTemp.createTempSync('zone');
    final im = img.Image(width: 600, height: 800);
    img.fill(im, color: img.ColorRgb8(255, 255, 255));
    // سطر حروف (خط متصل كامل = خط فاصل، لا كتابة)
    for (var x = 330; x < 520; x += 10) {
      img.fillRect(im, x1: x, y1: 100, x2: x + 5, y2: 122, color: img.ColorRgb8(0, 0, 0));
    }
    final f = File('${docs.path}${sep}z.png')..writeAsBytesSync(img.encodePng(im));
    DocLayout? got;
    await t.pumpWidget(app(Builder(
      builder: (x) => Scaffold(
        body: TextButton(
          onPressed: () async => got = await Navigator.push(
            x,
            MaterialPageRoute<DocLayout>(
              builder: (_) => ZoneEditor(
                image: f,
                kind: DocKind.outgoing,
                preview: (z) async => 'مقروء ${z.field}',
                autoDetect: () async => DocLayout(id: 'x', kind: DocKind.outgoing, name: 'آلي', zones: [Zone('date', 0.1, 0.5, 0.4, 0.55)]),
              ),
            ),
          ),
          child: const Text('فتح'),
        ),
      ),
    )));
    await tapText(t, 'فتح');
    await until(t, () => has(k('archive_zone_canvas')), 'الصفحة');
    await until(t, () => t.widget<TextButton>(k('archive_zones_save')).onPressed == null, 'لا حفظ قبل التحديد');
    for (var i = 0; i < 20; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await t.pump(const Duration(milliseconds: 50));
    }
    final box = t.getRect(k('archive_zone_canvas'));
    await t.tapAt(Offset(box.left + box.width * 430 / 600, box.top + box.height * 111 / 800));
    await t.pump(const Duration(milliseconds: 400));
    await until(t, () => find.textContaining('مقروء issue').evaluate().isNotEmpty, 'السطر المحدد يُقرأ');
    await tap(t, 'archive_zone_clear');
    expect(has(k('archive_zone_clear')), isFalse);
    await tap(t, 'archive_zone_undo');
    expect(has(k('archive_zone_clear')), isTrue);
    await tap(t, 'archive_zone_auto');
    await tap(t, 'archive_zone_date');
    await until(t, () => find.textContaining('مقروء date').evaluate().isNotEmpty, 'التلقائي');
    await tap(t, 'archive_zone_clear_all');
    expect(t.widget<TextButton>(k('archive_zones_save')).onPressed, isNull);
    await tap(t, 'archive_zone_undo');
    await tap(t, 'archive_zones_save');
    expect({for (final z in got!.zones) z.field}, {'issue', 'date'});
    final z = got!.zones.firstWhere((z) => z.field == 'issue');
    expect(z.l < 0.56 && z.r > 0.86 && z.t < 0.126 && z.b > 0.152, isTrue, reason: 'المربع يحيط بالسطر: ${z.l} ${z.t} ${z.r} ${z.b}');
    await close(t);
  });

  testWidgets('الإضبارة: نموذج خاص بها بتعديل ربط الأعمدة، والبقية على نموذجها، و«سجل الترحيل» يخرج ملفه', (t) async {
    await start(t, () => FolderScreen(ctx: c, folder: byNum(c, '1/2/1')), const Size(412, 1200));
    final other = await t.runAsync(() async => registerRows(c, byNum(c, '1/47')).join());
    final own = File('${docs.path}${sep}خاص.xlsx')
      ..writeAsBytesSync(buildXlsx([
        ('سجل', [
          ['ت', 'الموضوع', 'رقم الوثيقة', 'التاريخ', 'القسم/الوحدة', 'حقل للمراجعة'],
        ])
      ]));
    debugPickFiles = (_) async => [own.path];
    await tap(t, 'archive_template');
    await until(t, () => has(k('archive_map_subject')), 'الربط');
    await tap(t, 'archive_map_unit');
    await tapF(t, find.text('لا يُنقل').hitTestable(), 'لا يُنقل');
    await tap(t, 'archive_map_ok');
    await tap(t, 'tpl_scope_folder');
    await until(t, () => byNum(c, '1/2/1').template.file.isNotEmpty, 'النموذج الخاص');
    await settle(t, c);
    final rows = registerRows(c, byNum(c, '1/2/1'));
    expect(rows.any((r) => r.contains('حقل للمراجعة')) && rows.any((r) => r.contains('كتاب مكتوب')), isTrue);
    expect(rows.any((r) => r.contains('اللواء التجريبي')), isFalse, reason: 'الوحدة «بدون»');
    expect(registerRows(c, byNum(c, '1/47')).join(), other, reason: 'بقية الأضابير على نموذجها');
    await tap(t, 'archive_export');
    await until(t, () => find.textContaining('سجل الترحيل').evaluate().isNotEmpty, 'التسليم');
    await close(t);
  });

  testWidgets('حذف إضبارة: «إلغاء» لا يغيّر شيئاً، وإبقاء المرجع، والأرشيف الواصل يُدمج من بطاقته', (t) async {
    await start(t, () => const ArchiveScreen(), const Size(412, 2200));
    await until(t, () => has(k('archive_menu')), 'فتح');
    await tap(t, 'archive_section_الإدارة');
    if (!has(k('archive_folder_edit_${byNum(c, '1/47').number}'))) await tap(t, 'archive_section_الإدارة');
    final num47 = byNum(c, '1/47').number;
    Future<void> openDelete() async {
      await tap(t, 'archive_folder_edit_$num47');
      await tap(t, 'rename_delete');
    }

    await openDelete();
    await tap(t, 'delete_no');
    expect(st().folders.length, 3);
    await openDelete();
    await tap(t, 'delete_ref'); // تبقى في المرجع
    await tap(t, 'delete_yes');
    await until(t, () => st().folders.length == 2, 'الحذف');
    await settle(t, c);
    expect(folderRefsFor(st(), 'الإدارة').any((r) => numberKey(r.number) == '1/47'), isTrue);

    // أرشيف وصل بالواي فاي
    await t.runAsync(() async {
      final o = await ArchiveStore.open(Directory('${docs.path}${sep}o'));
      final f = o.addFolder(o.addSection(o.addYear(2027).id, 'الميرة').id, 'الأرزاق', '4/1');
      await addManualDoc(o, f, DocKind.incoming, number: '99', date: '2027/3/3', subject: 'وصل بالواي فاي', unit: 'اللواء التجريبي');
      await o.save();
      final dir = await receiveFolder();
      dir.createSync(recursive: true);
      File('${dir.path}$sep${archiveZipName()}').writeAsBytesSync(await exportArchiveZip(o));
    });
    await t.pumpWidget(app(ArchiveScreen(key: UniqueKey())));
    await until(t, () => has(k('archive_received')), 'بطاقة الأرشيف الواصل');
    await shot(t, 'received');
    await tapF(t, find.descendant(of: k('archive_received'), matching: find.text('دمج')), 'دمج');
    await tap(t, 'diff_merge');
    await until(t, () => ArchiveCtx.current!.store.docs.any((d) => d.number == '99'), 'الدمج');
    await until(t, () => !has(k('archive_received')), 'البطاقة تختفي');
    await settle(t, ArchiveCtx.current!);
    expect(inRegister(ArchiveCtx.current!, byNum(ArchiveCtx.current!, '4/1'), 'وصل بالواي فاي'), isTrue);
    await close(t);
  });
}
