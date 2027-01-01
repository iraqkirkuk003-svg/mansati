import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_cover.dart';
import 'package:nexa/core/archive/archive_delete.dart';
import 'package:nexa/core/archive/archive_excel.dart';
import 'package:nexa/core/archive/archive_stamp.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_sync.dart';
import 'package:nexa/core/archive/archive_text.dart';
import 'package:nexa/core/archive/manual_doc.dart';
import 'package:nexa/core/archive/template_transfer.dart' show lineKey;
import 'package:nexa/core/cloud/google_account.dart';
import 'package:nexa/core/tables/xlsx_builder.dart';
import 'package:nexa/features/archive/archive_auto_sync.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:nexa/features/archive/archive_screen.dart';
import 'package:nexa/features/archive/archive_sync_ui.dart';
import 'package:nexa/features/archive/project_copies_screen.dart';
import 'package:nexa/features/common/pick_files.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'archive_form_transfer_test.dart' show docx;
import 'helpers/archive_ui.dart';
import 'helpers/crawl.dart' show NoPicker;
import 'helpers/fake_drive.dart';
import 'screens_test.dart' show loadFonts;

/// نسخة من الحزمة (الدمج لا يمسح ملفها، والتصدير مؤقت).
Future<File> writeKeep(File f, Directory d) => f.copy('${d.path}${Platform.pathSeparator}old_${DateTime.now().microsecondsSinceEpoch}.zip');

/// جهازان بحساب واحد وDrive وهمي: كل ما يتغير في أحدهما يصل الآخر، وما حُذف لا يعود، وشاشة «النسخ والمزامنة». بيانات وهمية.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);
  late FakeDrive drive;
  late Directory tmp;
  final mem = <String, Map<String, Object>>{};
  String? now;
  late ArchiveCtx c;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    NoPicker.pickDir = null;
    FilePickerPlatform.instance = NoPicker();
    tmp = Directory.systemTemp.createTempSync('devices');
    docs = tmp;
    mockPaths();
    drive = FakeDrive();
    GoogleAccount.debugDrive = () => drive.client;
    mem.clear();
    now = null;
  });
  tearDown(() {
    GoogleAccount.debugDrive = null;
    ArchiveCtx.mirrorBaseOverride = null;
    debugPickFiles = null;
    screenIndic = false;
    ArchiveAutoSync.instance.stop();
    ArchiveCtx.close();
  });

  /// ينتقل إلى جهاز آخر: إعداداته ونسخة نيكسا ومجلده كلها خاصة به.
  Future<ArchiveCtx> on(String dev) async {
    final p = await SharedPreferences.getInstance();
    if (now != null) {
      await c.mirror.stop();
      mem[now!] = {for (final x in p.getKeys()) x: p.get(x)!};
    }
    await p.clear();
    final was = mem[dev] ?? {'google_email': 'test@example.com', 'nexa_device_id': 'dev$dev'};
    for (final e in was.entries) {
      final v = e.value;
      if (v is String) await p.setString(e.key, v);
      if (v is bool) await p.setBool(e.key, v);
      if (v is int) await p.setInt(e.key, v);
      if (v is List<String>) await p.setStringList(e.key, v);
    }
    now = dev;
    ArchiveCtx.mirrorBaseOverride = Directory('${tmp.path}${sep}support_$dev');
    return c = await ArchiveCtx.open('${tmp.path}$sep$dev${sep}الأرشفة والترحيل');
  }

  Future<SyncResult> sync() async {
    final r = await ArchiveAutoSync.instance.syncNow();
    expect(r.error, isNull);
    return r;
  }

  Future<void> seedA() async {
    await on('a');
    final s = c.store..ownUnit = 'الفوج التجريبي';
    final y = s.addYear(2027), a = s.addSection(y.id, 'الإدارة');
    s.addSection(y.id, 'قسم فارغ');
    final f = s.addFolder(a.id, 'التعاميم', '1/2/1');
    s.addFolder(a.id, 'إضبارة ستحذف', '1/99');
    final d = await s.addDoc(f, DocKind.outgoing, [page(1), page(2)], number: '10', fileRef: '1/2/1', date: '2027/1/2', subject: 'كتاب أول', unit: 'الفوج التجريبي');
    s.approve(d);
    await addManualDoc(s, f, DocKind.incoming, number: '11', date: '2027/1/3', subject: 'كتاب ثان', unit: 'اللواء التجريبي');
    await c.commit(registers: s.folders);
  }

  Future<void> wait() => Future<void>.delayed(const Duration(milliseconds: 15));
  ArchiveFolder? folder(String n) => c.store.folders.where((f) => numberKey(f.number) == n).firstOrNull;
  ArchiveDoc? byDoc(String n) => c.store.docs.where((d) => d.number == n).firstOrNull;
  String register(ArchiveFolder f) => [
        for (final e in Directory('${c.store.root.path}$sep${c.store.folderPath(f)}').listSync().whereType<File>())
          if (e.path.split(sep).last.startsWith('اضبارة ')) e.path,
      ].single;

  test('جهازان: الربط، ثم الأسماء والنماذج والواجهة والحذف والاسترجاع تنتقل، ولا يدور الرفع بلا داعٍ', () async {
    await seedA();
    expect((await sync()).uploaded, 1);

    // الجهاز الثاني بدأ مشروعاً منفصلاً: يرى مشروع الأول غير مربوط، فيربطه
    await on('b');
    final alone = c.store.addFolder(c.store.addSection(c.store.addYear(2027).id, 'الميرة').id, 'الأرزاق', '4/1');
    await addManualDoc(c.store, alone, DocKind.incoming, number: '50', date: '2027/1/4', subject: 'من الثاني', unit: 'جهة');
    await c.commit(registers: c.store.folders);
    final other = (await ArchiveAutoSync.instance.peers(c)).single;
    expect((other.linked, other.me, other.what), (false, false, 'إضبارتان، وثيقتان'));
    final linked = await ArchiveAutoSync.instance.link(c, other);
    expect(linked.error, isNull);
    expect(c.store.docs.map((d) => d.number).toSet(), {'10', '11', '50'});
    expect(byDoc('10')!.pages.length, 2);
    expect(await c.store.pageBytes(byDoc('10')!.pages.first), isNotNull);
    expect(folder('1/99'), isNotNull);

    await on('a');
    await sync();
    expect(byDoc('50')?.subject, 'من الثاني');
    final peers = await ArchiveAutoSync.instance.peers(c);
    expect(peers.length, 2);
    expect(peers.every((p) => p.linked), isTrue);
    expect(peers.firstWhere((p) => !p.me).merged, isTrue);

    // الأول: اسم الإضبارة ورقمها، واسم القسم، ونموذج الترحيل بربطه، والواجهة، واسم الوحدة
    await wait();
    await c.store.renameFolder(folder('1/2/1')!, 'التعاميم والأوامر', '1/2/7');
    await c.store.renameSection(c.store.sections.firstWhere((x) => x.name == 'الإدارة'), 'الإدارة العامة');
    c.store.ownUnit = 'الفوج الجديد';
    final tpl = buildXlsx([
      ('س', [
        ['ت', 'الخلاصة', 'العدد', 'السنة'],
      ])
    ]);
    await attachGradeTemplate(c.store, 'ج', 'نموذجي.xlsx', tpl, TemplateMap(cols: {'seq': 0, 'subject': 1, 'number': 2, 'year': 3}, lines: const {}));
    await attachCoverTemplate(c.store, 'واجهتي.docx', docx(['الجهة : ', 'الملف (    )']), lines: {'unit': '', 'number': lineKey('الملف (    )')});
    await c.commit(registers: c.store.folders);
    expect((await sync()).uploaded, 1);
    final rel = gradeTemplates(c.store)['ج']!.file;

    await on('b');
    final got = await sync();
    expect(got.merged, 1);
    expect(folder('1/2/7')?.name, 'التعاميم والأوامر');
    expect(folder('1/2/1'), isNull);
    expect(c.store.sections.map((x) => x.name).toSet(), {'الإدارة العامة', 'الميرة', 'قسم فارغ'});
    expect(c.store.ownUnit, 'الفوج الجديد');
    expect(gradeTemplates(c.store)['ج']!.file, rel);
    expect(File('${c.store.root.path}$sep$rel').readAsBytesSync(), tpl);
    expect(coverTemplate(c.store), contains('واجهتي'));
    expect(c.store.extra['coverLines'], isNotNull);
    final rows = registerRows(c, folder('1/2/7')!);
    expect(rows.any((r) => r.contains('كتاب أول') && r.contains('2027')), isTrue, reason: '$rows');
    expect(register(folder('1/2/7')!), contains('التعاميم والأوامر'));
    // صورة الكتاب بمكانها الجديد
    expect(await c.store.pageBytes(byDoc('10')!.pages.first), isNotNull);

    // الثاني يحذف نهائياً: وثيقة، وإضبارة فارغة، وقسماً فارغاً
    await wait();
    c.store.trash(byDoc('11')!);
    await c.store.purge(only: byDoc('11')!);
    await removeFromArchive(c.store, folders: [folder('1/99')!], sections: [c.store.sections.firstWhere((x) => x.name == 'قسم فارغ')]);
    await c.commit(registers: c.store.folders);
    await sync();
    expect(byDoc('11'), isNull, reason: 'لا تعود من حزمة الأول');

    await on('a');
    await sync();
    expect(byDoc('11')!.isDeleted, isTrue, reason: 'إلى السلة هنا، لا حذف نهائي');
    expect(folder('1/99'), isNull);
    expect(c.store.sections.any((x) => x.name == 'قسم فارغ'), isFalse);
    // استرجاعها هنا بعد ذلك: ترجع في الاثنين
    await wait();
    c.store.restore(byDoc('11')!);
    await c.commit(registers: c.store.folders);
    await sync();
    await on('b');
    await sync();
    expect(byDoc('11')?.isDeleted, isFalse);

    // «إرجاع للمراجعة» على أحدهما لا ترحّله نسخة الآخر من جديد، ثم ترحيله على الآخر يصل الأول
    await wait();
    c.store.unapprove(byDoc('10')!);
    await c.commit(registers: c.store.folders);
    await sync();
    await on('a');
    await sync();
    expect(byDoc('10')!.status, DocStatus.pending);
    await wait();
    c.store.approve(byDoc('10')!);
    await c.commit(registers: c.store.folders);
    await sync();
    await on('b');
    await sync();
    expect(byDoc('10')!.status, DocStatus.approved);

    // استقر الجهازان: لا دمج ولا رفع بلا تغيير
    for (final dev in ['a', 'b', 'a', 'b']) {
      await on(dev);
      await sync();
    }
    for (final dev in ['a', 'b']) {
      await on(dev);
      final r = await sync();
      expect((r.merged, r.uploaded), (0, 0), reason: '$dev: $r');
      expect(await ArchiveAutoSync.uploaded(c), isTrue);
    }
    await c.mirror.stop();
  });

  test('نسخة احتياطية قديمة تعيد ما حُذف نهائياً (الاستعادة ليست مزامنة)', () async {
    await seedA();
    final old = await exportArchiveFile(c.store);
    await wait();
    await removeFromArchive(c.store, folders: [folder('1/2/1')!]);
    await c.commit();
    final again = await mergeArchivePackage(c.store, await writeKeep(old, tmp), sync: true);
    expect(again.docs, 0, reason: 'المزامنة لا تعيده');
    final r = await mergeArchivePackage(c.store, await writeKeep(old, tmp));
    expect((r.folders, r.docs), (1, 2));
    expect(goneDocsOf(c.store.extra), isEmpty);
    await c.commit(registers: r.changedFolders);
    expect(stampOf(c.store.extra, 'fol:${folder('1/2/1')!.id}')!.hash, isNotEmpty);
    await c.mirror.stop();
  });

  test('نقل الحزمة إلى جهاز فارغ: كل الملفات والإعدادات والهوية كما هي', () async {
    await seedA();
    await attachCoverTemplate(c.store, 'واجهتي.docx', docx(['الجهة : ']));
    c.store.extra['sectionKeys'] = {'الأشغال': '22'};
    File('${c.store.root.path}$sep${c.store.folderPath(folder('1/2/1')!)}${sep}ملاحظاتي.txt').writeAsStringSync('ملف وضعته بيدي');
    await c.commit(registers: c.store.folders);
    final zip = await exportArchiveFile(c.store), to = Directory('${tmp.path}${sep}new');
    await unpackArchive(zip, to);
    final n = await ArchiveStore.open(to);
    expect(n.docs.length, 2);
    expect(syncIdOf(n), syncIdOf(c.store));
    expect(coverTemplate(n), coverTemplate(c.store));
    expect(n.extra['sectionKeys'], {'الأشغال': '22'});
    expect(File('${to.path}$sep${n.folderPath(n.folders.first)}${sep}ملاحظاتي.txt').existsSync(), isTrue);
    expect(await n.pageBytes(n.docs.first.pages.first), isNotNull);
    // فُتحت على الجهاز نفسه مشروعاً مستقلاً: هوية خاصة، فلا يختلط رفع المشروعين
    c.store.extra['syncId'] = 'مشترك';
    await c.store.save();
    final copy = Directory('${tmp.path}${sep}copy'), first = c;
    await unpackArchive(await exportArchiveFile(c.store), copy);
    await first.mirror.stop();
    c = await ArchiveCtx.open(copy.path);
    expect(syncIdOf(c.store), isNot('مشترك'));
    expect(syncIdOf(c.store), c.archiveId);
    expect(c.archiveId, isNot(first.archiveId));
    await c.mirror.stop();
  });

  test('صورة مُسحت من مجلد الجهاز والبرنامج يعمل: ترجع وحدها، والفحص يعرف كل فرق', () async {
    await seedA();
    await c.mirror.now();
    expect((await c.mirror.status(deep: true)).same, isTrue);
    final img = File('${c.store.root.path}$sep${byDoc('10')!.pages.first}'), was = img.readAsBytesSync();
    img.deleteSync();
    expect((await c.mirror.status()).onlyCopy, [byDoc('10')!.pages.first]);
    await c.mirror.now();
    expect(img.readAsBytesSync(), was);
    File('${c.store.root.path}${sep}ملف جديد.txt').writeAsStringSync('س');
    expect((await c.mirror.status()).notCopied, ['ملف جديد.txt']);
    await c.mirror.now();
    // نفس الحجم ومحتوى مختلف: يكشفه الفحص الكامل فقط
    File('${ArchiveCtx.mirrorBaseOverride!.path}$sep${c.archiveId}${sep}files${sep}ملف جديد.txt').writeAsStringSync('ص');
    expect((await c.mirror.status()).same, isTrue);
    expect((await c.mirror.status(deep: true)).differ, ['ملف جديد.txt']);
    await c.mirror.stop();
  });

  testWidgets('شاشة «النسخ والمزامنة»: الحالة وماذا أفعل، والمطابقة والفحص والرفع والربط والمزامنة من أزرارها', (t) async {
    size(t, const Size(412, 1500));
    await t.runAsync(() async {
      // جهاز آخر بمشروع منفصل على الحساب نفسه
      await on('z');
      final f = c.store.addFolder(c.store.addSection(c.store.addYear(2027).id, 'الميرة').id, 'الأرزاق', '4/1');
      await addManualDoc(c.store, f, DocKind.incoming, number: '50', date: '2027/1/4', subject: 'من الآخر', unit: 'جهة');
      await c.commit(registers: c.store.folders);
      await sync();
      await seedA();
      await c.mirror.now();
    });
    final img = File('${c.store.root.path}$sep${byDoc('10')!.pages.first}');
    await t.pumpWidget(app(const ArchiveScreen()));
    await until(t, () => has(k('archive_sync')), 'الأرشيف');
    c = ArchiveCtx.current!;
    await t.runAsync(() => c.mirror.now());
    img.deleteSync();
    await tap(t, 'archive_sync');
    await until(t, () => has(k('todo_back')) && has(k('todo_link')) && has(k('todo_outside')), 'ماذا أفعل الآن');
    await shot(t, 'copies_problems');
    await tap(t, 'todo_back_go');
    await until(t, () => img.existsSync() && !has(k('todo_back')), 'رجعت الصورة');
    await tap(t, 'copies_deep');
    await until(t, () => find.textContaining('قورن محتوى كل ملف').evaluate().isNotEmpty, 'الفحص الكامل');
    await tap(t, 'todo_outside_go');
    await until(t, () => drive.live.any((x) => x.name.startsWith(archiveZipPrefix)) && !has(k('todo_outside')), 'الرفع');
    expect((await t.runAsync(() => lastOutsideCopy(c)))!.$2, 'Google Drive');
    await tap(t, 'copies_link_devz');
    await tap(t, 'copies_link_go');
    await until(t, () => c.store.docs.any((d) => d.number == '50') && !has(k('todo_link')), 'الربط');
    bool isOn(String key, bool v) => t.widget<SwitchListTile>(k(key)).value == v;
    await until(t, () => t.widget<SwitchListTile>(k('sync_auto')).onChanged != null, 'الربط اكتمل');
    await tap(t, 'sync_auto');
    await until(t, () => isOn('sync_auto', true), 'تشغيل التلقائي');
    expect(await t.runAsync(ArchiveAutoSync.enabled), isTrue);
    await tap(t, 'sync_auto');
    await until(t, () => isOn('sync_auto', false), 'إيقافه');
    expect(await t.runAsync(ArchiveAutoSync.enabled), isFalse);
    await until(t, () => t.widget<OutlinedButton>(k('sync_now')).onPressed != null, 'جاهز');
    await tap(t, 'sync_now');
    await until(t, () => find.textContaining('وفيه آخر عملك').evaluate().isNotEmpty, 'المزامنة');
    await tap(t, 'copies_versions');
    await until(t, () => find.textContaining('النسخ اليومية (آخر').evaluate().isNotEmpty, 'النسخ اليومية');
    await t.pump(const Duration(milliseconds: 600));
    await t.pageBack();
    await t.pump(const Duration(milliseconds: 600));
    await reach(t, k('copies_table'), 'الجدول');
    await shot(t, 'copies_table');
    await reach(t, find.textContaining('لا شيء. مشروعك محفوظ'), 'لا شيء ناقص');
    await shot(t, 'copies_ok');
    // النقل يفتح من هنا
    await tap(t, 'copies_move_out');
    await until(t, () => has(k('move_out_wifi')), 'نقل إلى جهاز جديد');
    await t.tapAt(const Offset(5, 5));
    await t.pump(const Duration(milliseconds: 600));
    // المقارنة تمسك قفل الأرشيف وتكتمل مع الضخ: الإيقاف بعدها
    await until(t, () => !c.store.busy, 'لا عمل جارٍ');
    await t.runAsync(() => c.mirror.stop());
    await close(t);
  });

  testWidgets('الشاشة على الكمبيوتر، وبلا حساب Google', (t) async {
    size(t, const Size(1366, 768));
    await t.runAsync(() async {
      await seedA();
      await (await SharedPreferences.getInstance()).remove('google_email');
    });
    await t.pumpWidget(app(ProjectCopiesScreen(ctx: c)));
    await until(t, () => has(k('todo_outside')) && has(k('copies_mirror_state')), 'الحالة');
    expect(find.text('احفظ نسخة'), findsOneWidget);
    await reach(t, k('copies_login'), 'الدخول');
    await shot(t, 'copies_wide');
    // المقارنة تمسك قفل الأرشيف وتكتمل مع الضخ: الإيقاف بعدها
    await until(t, () => !c.store.busy, 'لا عمل جارٍ');
    await t.runAsync(() => c.mirror.stop());
    await close(t);
  });
}
