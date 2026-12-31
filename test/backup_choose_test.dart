import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/app_state.dart';
import 'package:nexa/core/archive/archive_pick.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_sync.dart';
import 'package:nexa/core/archive/manual_doc.dart';
import 'package:nexa/core/cloud/backup_content.dart';
import 'package:nexa/core/cloud/backup_service.dart';
import 'package:nexa/core/cloud/google_config.dart';
import 'package:nexa/core/file_store.dart';
import 'package:nexa/core/history/op_log.dart';
import 'package:nexa/core/temp_files.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:nexa/features/backup/backup_screen.dart';
import 'package:nexa/features/backup/content_screen.dart';
import 'package:nexa/features/backup/content_tree.dart';
import 'package:nexa/main.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_drive.dart';
import 'helpers/fake_paths.dart';
import 'screens_test.dart' show loadFonts;

/// اختيار ما يُرفع ويُستعاد، والتحكم بالنسخ المرفوعة: من الشاشة بملفات وأرشيف وهميين وGoogle Drive في الذاكرة.
final _key = GlobalKey();

Future<void> _shot(WidgetTester t, String name) async {
  final image = await t.runAsync(() => (_key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage());
  final b = await t.runAsync(() => image!.toByteData(format: ui.ImageByteFormat.png));
  (Directory('build/test_out/responsive')..createSync(recursive: true));
  File('build/test_out/responsive/backup_$name.png').writeAsBytesSync(b!.buffer.asUint8List());
}

extension on FileStore {
  Future<void> deleteAll(List<StoredFile> l) async {
    for (final f in l) {
      await remove(f);
    }
  }
}

Uint8List _u(String s) => Uint8List.fromList(utf8.encode(s));

void main() {
  late Directory tmp;
  setUpAll(() async {
    tmp = Directory.systemTemp.createTempSync('nexa_choose');
    PathProviderPlatform.instance = FakePaths(tmp.path);
    await loadFonts();
  });

  final settings = <String, Object>{
    'onboarded': true, 'theme_mode': ThemeMode.dark.index, //
    'persons_v1': jsonEncode([{'id': 'p1', 'name': 'سعد حسن', 'files': []}, {'id': 'p2', 'name': 'علي كريم', 'files': ['x', 'y']}]),
    'id_templates_v1': jsonEncode([{'id': 't1', 'name': 'البطاقة الموحدة'}]),
  };

  Future<FileStore> seed() async {
    final s = await FileStore.instance();
    await s.deleteAll([...s.files]);
    for (final n in ['كشف الرواتب.xlsx', 'كتاب رسمي.docx', 'محضر الاجتماع.docx', 'تقرير الجرد.pdf', 'صورة الوصل.jpg', 'صورة المخزن.png']) {
      await s.add(n, _u('محتوى $n ' * 40));
    }
    return s;
  }

  Future<ArchiveStore> archive(Directory root) async {
    final s = await ArchiveStore.open(root);
    final y = s.addYear(2026), a = s.addSection(y.id, 'الإدارة'), b = s.addSection(y.id, 'التدريب');
    final f1 = s.addFolder(a.id, 'التعاميم', '45/2'), f2 = s.addFolder(a.id, 'الإجازات', '46/1'), f3 = s.addFolder(b.id, 'الدورات', '47/1');
    for (final (i, f) in [(1, f1), (2, f1), (3, f2), (4, f3)]) {
      await addManualDoc(s, f, i.isEven ? DocKind.outgoing : DocKind.incoming, number: '${600 + i}', date: '2026/12/0$i', subject: 'كتاب تجريبي $i', unit: 'اللواء التجريبي');
    }
    await s.save();
    return s;
  }

  group('النواة', () {
    test('رفع بعض الملفات: النسخة فيها المختار فقط، وتُقرأ تفاصيلها بلا استعادة', () async {
      SharedPreferences.setMockInitialValues(settings);
      final s = await seed(), all = await localContent();
      expect((all.files.length, all.persons.length, all.templates.length, all.settings), (6, 2, 1, true));
      final two = {for (final f in s.files.take(2)) f.id};
      final zip = await makeBackup(pick: BackupPick(files: two, persons: {'p2'}, templates: const {}, settings: false));
      final c = await readBackupContent(zip);
      expect({for (final f in c.files) f.id}, two);
      expect([for (final p in c.persons) (p.name, p.files)], [('علي كريم', 2)]);
      expect((c.templates.length, c.settings, c.partial), (0, false, true));
      expect(c.summary, 'نسخة جزئية • ملفان • شخص واحد');
      expect(s.files.length, 6, reason: 'القراءة لا تضيف شيئاً');
      await dropSendFile(zip);
    });

    test('استعادة المختار فقط، والموجود المختار يصير ملفاً ثانياً والأصلي لا يُلمس', () async {
      SharedPreferences.setMockInitialValues(settings);
      final s = await seed(), zip = await makeBackup();
      final gone = s.files.firstWhere((f) => f.name.startsWith('كتاب')), kept = s.files.firstWhere((f) => f.name.startsWith('كشف')), other = s.files.firstWhere((f) => f.name.startsWith('محضر'));
      await s.deleteAll([gone, other]);
      await File(kept.path).writeAsString('تعديل بعد النسخة');
      SharedPreferences.setMockInitialValues({'persons_v1': jsonEncode([])});
      final r = await restoreBackup(zip, pick: BackupPick(files: {gone.id, kept.id}, persons: {'p1'}, templates: const {}, settings: false, again: {kept.id}));
      expect((r.added, r.kept, r.damaged), (2, 0, 0));
      expect(r.addedNames.toSet(), {gone.name, 'كشف الرواتب (من النسخة).xlsx'});
      expect(s.files.any((f) => f.id == other.id), isFalse, reason: 'لم يُختر');
      expect(await File(kept.path).readAsString(), 'تعديل بعد النسخة', reason: 'ملفك لا يُستبدل');
      final second = s.files.firstWhere((f) => f.name.contains('من النسخة'));
      expect(await File(second.path).readAsString(), 'محتوى كشف الرواتب.xlsx ' * 40);
      final p = await SharedPreferences.getInstance();
      expect(p.getString('persons_v1'), allOf(contains('سعد'), isNot(contains('علي'))));
      expect(p.getString('id_templates_v1'), isNull);
      await dropSendFile(zip);
    });

    test('تعديل نسخة: إزالة منها وإضافة إليها، والأصلية لا تتغير، وصاحبها يبقى', () async {
      SharedPreferences.setMockInitialValues(settings);
      backupOwnerUid = 'uA';
      addTearDown(() => backupOwnerUid = null);
      final s = await seed(), first = {for (final f in s.files.take(3)) f.id};
      final zip = await makeBackup(pick: BackupPick(files: first, persons: {'p1'}, templates: {'t1'}, settings: true)), was = await zip.readAsBytes();
      final keep = {first.first, first.last}, add = s.files.last;
      final out = await rebuildBackup(zip, 'معدلة.zip', BackupPick(files: keep, persons: const {}, templates: {'t1'}, settings: true), BackupPick(files: {add.id}, persons: {'p2'}, templates: const {}, settings: false));
      final c = await readBackupContent(out);
      expect({for (final f in c.files) f.id}, {...keep, add.id});
      expect([for (final p in c.persons) p.id], ['p2']);
      expect([for (final t in c.templates) t.id], ['t1']);
      expect(c.settings, isTrue);
      expect(backupOwner(out), 'uA');
      expect(await zip.readAsBytes(), was);
      // النسخة المعدلة تُستعاد كاملة بمحتوى صحيح
      await s.deleteAll([...s.files]);
      expect((await restoreBackup(out)).added, 3);
      expect(await File(s.files.firstWhere((f) => f.id == add.id).path).readAsString(), 'محتوى ${add.name} ' * 40);
      backupOwnerUid = 'uB';
      await expectLater(readBackupContent(out), throwsA(isA<ForeignBackupError>()));
      await dropSendFile(zip);
      await dropSendFile(out);
    });

    test('الأرشيف: أضابير مختارة فقط تُصدَّر، وتُدمج، وتُزال من حزمة', () async {
      final a = await archive(Directory('${tmp.path}/A')), c = archiveContents(a.toJson());
      expect([for (final y in c.years) for (final s in y.sections) (s.name, s.folders.length)], [('الإدارة', 2), ('التدريب', 1)]);
      final general = c.folders.firstWhere((f) => f.number == '45/2'), leave = c.folders.firstWhere((f) => f.number == '46/1');
      expect((general.docs.length, general.incoming, general.outgoing), (2, 1, 1));
      final part = await exportArchiveFile(a, folders: {general.id, leave.id});
      expect(await isArchivePackage(part), isTrue);
      final inside = await readArchiveContents(part);
      expect({for (final f in inside.folders) f.number}, {'45/2', '46/1'});
      final b = await ArchiveStore.open(Directory('${tmp.path}/B'));
      final r = await mergeArchivePackage(b, part, folders: {general.id});
      expect([for (final f in b.folders) f.number], ['45/2']);
      expect(b.docs.length, 2);
      expect([for (final e in r.addedTo.entries) (e.key.number, e.value)], [('45/2', 2)]);
      final less = await trimArchivePackage(part, 'أقل.zip', {leave.id});
      expect([for (final f in (await readArchiveContents(less)).folders) (f.number, f.docs.length)], [('46/1', 1)]);
      expect((await readArchiveContents(part)).folders.length, 2, reason: 'الأصلية لا تتغير');
      for (final f in [part, less]) {
        await dropSendFile(f);
      }
    });

    test('نسخة ببعض الملفات لا تؤجل النسخة التلقائية الكاملة', () async {
      SharedPreferences.setMockInitialValues(settings);
      final s = await seed(), d = FakeDrive(), p = await SharedPreferences.getInstance();
      await uploadBackup(d.client, pick: BackupPick(files: {s.files.first.id}, persons: const {}, templates: const {}, settings: false));
      expect(p.getString(lastDriveKey), isNotNull);
      expect(DateTime.parse(p.getString(lastFullKey)!).year, 2000);
      await uploadBackup(d.client);
      expect(DateTime.now().difference(DateTime.parse(p.getString(lastFullKey)!)).inMinutes, 0);
      expect([for (final f in d.live) f.description], ['نسخة جزئية • ملف واحد', '6 ملفات • شخصان • قالب واحد']);
    });
  });

  // ───── من الشاشة ─────
  Future<void> until(WidgetTester t, bool Function() ok, {String why = '', int max = 150}) async {
    for (var i = 0; i < max && !ok(); i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await t.pump(const Duration(milliseconds: 60));
    }
    expect(ok(), isTrue, reason: 'لم يحدث: $why. الظاهر: ${[for (final e in find.byType(Text).evaluate()) (e.widget as Text).data].whereType<String>().join(' | ')}');
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 80));
    }
  }

  bool sees(Finder f) => f.evaluate().isNotEmpty;
  Finder k(String s) => find.byKey(Key(s));

  Future<void> tap(WidgetTester t, Finder f) async {
    final list = find.byKey(const Key('content_list'));
    if (!sees(f) && sees(list)) {
      final sc = find.descendant(of: list, matching: find.byType(Scrollable)).first;
      t.state<ScrollableState>(sc).position.jumpTo(0);
      await t.pump();
      if (!sees(f)) await t.scrollUntilVisible(f, 120, scrollable: sc);
    }
    if (sees(f)) await t.ensureVisible(f.first);
    await t.pump(const Duration(milliseconds: 100));
    await t.tap(f.first);
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 80));
    }
  }

  Future<(FakeDrive, FileStore, ArchiveStore)> open(WidgetTester t, {required Size size, bool light = false, bool gold = true}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final d = FakeDrive();
    late FileStore s;
    late ArchiveStore a;
    SharedPreferences.setMockInitialValues({...settings, 'theme_gold': gold, if (light) 'theme_mode': ThemeMode.light.index});
    OpLog.resetForTest();
    await t.runAsync(() async {
      s = await seed();
      final root = Directory('${Directory.systemTemp.createTempSync('nexa_arch').path}/الأرشفة والترحيل');
      await archive(root);
      await ArchiveCtx.forget();
      await (await SharedPreferences.getInstance()).setString('archive_root', root.path);
      a = (await ArchiveCtx.openSaved())!.store;
    });
    final prefs = await SharedPreferences.getInstance();
    await t.pumpWidget(RepaintBoundary(key: _key, child: MansatiApp(state: AppState(prefs))));
    await t.pump(const Duration(milliseconds: 500));
    t.state<NavigatorState>(find.byType(Navigator).first).push(MaterialPageRoute<void>(builder: (_) => BackupScreen(drive: d.client)));
    await until(t, () => sees(find.text('النسخ المرفوعة')), why: 'شاشة النسخ');
    addTearDown(() => t.runAsync(ArchiveCtx.forget));
    return (d, s, a);
  }

  for (final (tag, size, light, gold) in [('phone', const Size(412, 915), false, true), ('laptop', const Size(1366, 768), true, true), ('tiny', const Size(320, 568), true, false)]) {
    testWidgets('اختيار ← رفع ← تفاصيل ← عرض النسخة ← استعادة المختار ← تقرير ($tag)', (t) async {
      final (d, s, _) = await open(t, size: size, light: light, gold: gold);
      await _shot(t, '${tag}_0_home');
      await tap(t, find.text('رفع نسخة إلى Google Drive'));
      await until(t, () => sees(k('content_go')), why: 'شاشة الاختيار');
      await _shot(t, '${tag}_1_choose');
      final word = s.files.firstWhere((f) => f.name.startsWith('محضر'));
      await tap(t, k('node_k:word'));
      await tap(t, k('pick_f:${word.id}')); // إزالة ملف واحد
      if (sees(k('pick_k:word'))) expect(t.widget<Checkbox>(k('pick_k:word')).value, isNull, reason: 'بعضها محدد');
      await tap(t, k('pick_k:image')); // والصور كلها
      await _shot(t, '${tag}_2_picked');
      // الأرشيف غير محدد من البداية: تُختار إضبارة واحدة بالبحث
      await tap(t, k('content_search'));
      await t.enterText(k('content_search'), 'اجازات');
      await t.pump(const Duration(milliseconds: 400));
      final leave = ArchiveCtx.current!.store.folders.firstWhere((f) => f.number == '46/1');
      await tap(t, k('pick_a:${leave.id}'));
      await _shot(t, '${tag}_3_search');
      expect(t.widget<Text>(k('content_chosen')).data, allOf(contains('3 ملفات'), contains('إضبارة واحدة'), contains('وثيقة واحدة')));
      await tap(t, k('content_go'));
      await until(t, () => sees(k('content_head')), why: 'تقرير الرفع');
      await _shot(t, '${tag}_4_uploaded');
      expect(d.live.length, 2);
      final files = d.live.firstWhere((x) => x.name.startsWith('نيكسا - نسخة احتياطية')), arch = d.live.firstWhere((x) => x.name.startsWith(archivePartPrefix));
      expect(files.description, startsWith('نسخة جزئية • 3 ملفات'));
      expect(arch.description, 'نسخة جزئية • إضبارة واحدة • وثيقة واحدة');
      t.state<NavigatorState>(find.byType(Navigator).first).pop();
      await until(t, () => sees(find.text('النسخ المرفوعة')), why: 'رجوع');

      // حذف ملفين من الجهاز ثم استعادة واحد منهما من النسخة
      final excel = s.files.firstWhere((f) => f.name.startsWith('كشف')), pdf = s.files.firstWhere((f) => f.name.startsWith('تقرير'));
      await t.runAsync(() => s.deleteAll([excel, pdf]));
      await tap(t, find.text('النسخ المرفوعة'));
      await until(t, () => sees(k('copy_${files.id}')) && sees(k('copy_${arch.id}')), why: 'قائمة النسخ');
      await _shot(t, '${tag}_5_copies');
      await tap(t, k('copy_${files.id}'));
      await until(t, () => sees(k('content_go')), why: 'محتوى النسخة');
      expect(t.widget<Text>(k('content_chosen')).data, contains('ملفان'), reason: 'المحذوفان فقط محددان');
      await tap(t, k('node_k:excel'));
      await _shot(t, '${tag}_6_restore');
      await tap(t, k('pick_k:pdf'));
      await tap(t, k('content_go'));
      await until(t, () => sees(k('content_head')), why: 'تقرير الاستعادة');
      await _shot(t, '${tag}_7_restored');
      expect(find.text('كشف الرواتب (XLSX)'), findsWidgets);
      expect(s.files.any((f) => f.id == excel.id), isTrue);
      expect(s.files.any((f) => f.id == pdf.id), isFalse);
      final log = await t.runAsync(() async => (await (await OpLog.instance()).entries()).map((e) => e.title).toList());
      expect(log, containsAll(['رفع نسخة إلى Google Drive', 'استعادة من نسخة احتياطية']));
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 5));
    });
  }

  testWidgets('التحكم بالنسخ: تسمية، وتعديل المحتوى، وحذف واحدة وعدة مع التأكيد', (t) async {
    final (d, s, _) = await open(t, size: const Size(412, 915));
    late String one, two, three;
    await t.runAsync(() async {
      final half = {for (final f in s.files.take(3)) f.id};
      one = (await uploadBackup(d.client, pick: BackupPick(files: half, persons: const {}, templates: const {}, settings: false))).id;
      two = (await uploadBackup(d.client)).id;
      three = (await uploadBackup(d.client, auto: true)).id;
    });
    await tap(t, find.text('النسخ المرفوعة'));
    await until(t, () => sees(k('copy_$one')), why: 'القائمة');
    expect(t.widget<Text>(k('copies_total')).data, startsWith('3 نسخ'));

    await tap(t, k('copy_menu_$three'));
    await _shot(t, 'manage_menu');
    await tap(t, find.text('تسمية'));
    await t.enterText(k('copy_name'), 'قبل تبديل الهاتف');
    await tap(t, k('copy_name_ok'));
    await until(t, () => sees(find.text('قبل تبديل الهاتف')) && !sees(k('copy_name')), why: 'الاسم الجديد');
    expect(d.live.firstWhere((x) => x.id == three).name, startsWith('قبل تبديل الهاتف 20'));

    // تعديل: إزالة ملف وإضافة ملف من الجهاز
    final drop = s.files.first, add = s.files.last;
    await tap(t, k('copy_menu_$one'));
    await tap(t, find.text('تعديل المحتوى'));
    await until(t, () => sees(k('content_go')), why: 'شاشة التعديل');
    await _shot(t, 'manage_edit');
    await tap(t, k('content_search'));
    await t.enterText(k('content_search'), drop.name.split('.').first);
    await t.pump(const Duration(milliseconds: 300));
    await tap(t, k('pick_f:${drop.id}'));
    await t.enterText(k('content_search'), add.name.split('.').first);
    await t.pump(const Duration(milliseconds: 300));
    await tap(t, k('pick_+f:${add.id}'));
    await tap(t, k('content_go'));
    await until(t, () => d.items.firstWhere((x) => x.id == one).trashed && !sees(k('content_go')), why: 'حفظ التعديل');
    final edited = d.live.firstWhere((x) => x.description.startsWith('نسخة معدّلة'));
    expect(edited.description, 'نسخة معدّلة • 3 ملفات');
    await t.runAsync(() async {
      final f = File('${tmp.path}/edited.zip')..writeAsBytesSync(edited.bytes!);
      final c = await readBackupContent(f);
      expect({for (final x in c.files) x.id}, {for (final x in s.files.skip(1).take(2)) x.id, add.id});
    });

    // حذف: الإلغاء لا يحذف، ثم حذف نسختين معاً
    await until(t, () => sees(k('copy_${edited.id}')), why: 'القائمة بعد التعديل');
    await t.longPress(k('copy_$two'));
    await t.pump(const Duration(milliseconds: 300));
    await tap(t, k('copy_${edited.id}'));
    expect(find.text('المحدد: 2'), findsOneWidget);
    await tap(t, k('copies_delete'));
    await _shot(t, 'manage_delete');
    await tap(t, find.text('إلغاء'));
    expect(d.live.length, 3);
    await tap(t, k('copies_delete'));
    await tap(t, k('copy_delete_ok'));
    await until(t, () => d.live.length == 1 && !sees(k('copy_$two')), why: 'الحذف');
    expect(d.live.single.id, three);
    expect(d.log.any((l) => l.startsWith('DELETE')), isFalse, reason: 'إلى السلة، لا حذف نهائي');
    expect(s.files.length, 6, reason: 'ملفات الجهاز لا تتأثر');
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('الأرشيف من نسخة: المحذوف هنا يُسأل عنه ثم يرجع، والمحذوف نهائياً يُضاف من جديد', (t) async {
    final (d, _, a) = await open(t, size: const Size(412, 915));
    late String id;
    await t.runAsync(() async {
      final pack = await exportArchiveFile(a), dir = await d.client.ensureFolder('نيكسا - الأرشيف');
      id = (await d.client.uploadFile(dir, archiveZipName(), pack)).id;
      a.trash(a.docs.firstWhere((x) => x.number == '601'));
      await a.purge(only: a.docs.firstWhere((x) => x.number == '603'));
      await a.save();
    });
    expect(a.docs.where((x) => !x.isDeleted).length, 2);
    await tap(t, find.text('النسخ المرفوعة'));
    await until(t, () => sees(k('copy_$id')), why: 'القائمة');
    await tap(t, k('copy_$id'));
    await until(t, () => sees(k('content_go')), why: 'محتوى الأرشيف');
    for (final y in a.years) {
      for (final s in a.sections.where((x) => x.yearId == y.id)) {
        await tap(t, k('node_c:${s.id}'));
      }
    }
    await _shot(t, 'manage_archive_restore');
    await tap(t, k('content_go'));
    await until(t, () => sees(k('bin_back')), why: 'السؤال عن المحذوف', max: 400);
    await _shot(t, 'manage_archive_bin');
    await tap(t, k('bin_back'));
    await until(t, () => sees(k('content_head')), why: 'النتيجة', max: 400);
    await _shot(t, 'manage_archive_done');
    expect({for (final x in a.docs) if (!x.isDeleted) x.number}, {'601', '602', '603', '604'});
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('إلغاء الرفع لا يترك نسخة، وانقطاع الإنترنت رسالة واضحة', (t) async {
    final (d, _, _) = await open(t, size: const Size(412, 915));
    d.before = (r) async {
      if (r.method == 'PUT') await Future<void>.delayed(const Duration(milliseconds: 600));
    };
    await tap(t, find.text('رفع نسخة إلى Google Drive'));
    await until(t, () => sees(k('content_go')), why: 'الاختيار');
    await tap(t, k('content_go'));
    await until(t, () => d.log.any((l) => l.startsWith('POST /upload')), why: 'بدأ الرفع');
    await t.tap(k('task_cancel'));
    await until(t, () => d.items.where((x) => !x.folder).every((x) => x.trashed) && d.items.any((x) => !x.folder), why: 'سحب النسخة الملغاة');
    expect(d.live, isEmpty);
    d.before = (r) async => throw const SocketException('مقطوع');
    await tap(t, find.text('النسخ المرفوعة'));
    await until(t, () => sees(find.text('تعذّر عرض النسخ')), why: 'رسالة الخطأ');
    await _shot(t, 'manage_offline');
    d.before = null;
    await tap(t, find.text('إعادة المحاولة'));
    await until(t, () => sees(find.text('لا توجد نسخ في Google Drive بعد')), why: 'إعادة المحاولة');
    expect(d.items.where((x) => x.folder && x.name == GoogleConfig.backupFolderName).length, 1);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('شاشة الاختيار: 3000 ملف سلسة، والمقفل لا يُختار، والمحدد فقط', (t) async {
    t.view.physicalSize = const Size(412, 915);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    Set<String>? got;
    final tree = [
      PickNode(key: 'g', title: 'ملفات', icon: Icons.folder, children: [for (var i = 0; i < 3000; i++) PickNode(key: 'f:$i', title: 'ملف رقم $i', icon: Icons.description, files: 1, bytes: 1000, locked: i == 7)]),
    ];
    await t.pumpWidget(MaterialApp(
      home: Builder(builder: (c) => TextButton(onPressed: () async => got = await Navigator.push(c, MaterialPageRoute(builder: (_) => BackupContentScreen(title: 'ت', tree: tree, action: 'تنفيذ', open: const {'g'}))), child: const Text('go'))),
    ));
    await t.tap(find.text('go'));
    await t.pumpAndSettle();
    expect(t.widget<FilledButton>(find.byWidgetPredicate((w) => w.key == const Key('content_go'))).onPressed, isNull);
    final sw = Stopwatch()..start();
    await t.tap(k('content_all'));
    await t.pump();
    expect(t.widget<Text>(k('content_chosen')).data, contains('2999 ملفاً'));
    await t.enterText(k('content_search'), '2998');
    await t.pump();
    expect(find.text('ملف رقم 2998'), findsOneWidget);
    await t.tap(k('pick_f:2998'));
    await t.pump();
    await t.enterText(k('content_search'), '');
    await t.tap(k('content_only'));
    await t.pump();
    expect(sw.elapsedMilliseconds, lessThan(4000));
    expect(find.text('ملف رقم 7'), findsNothing);
    await t.tap(k('content_go'));
    await t.pumpAndSettle();
    expect((got!.length, got!.contains('f:7'), got!.contains('f:2998')), (2998, false, false));
  });
}
