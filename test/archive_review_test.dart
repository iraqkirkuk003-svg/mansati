import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_diff.dart';
import 'package:nexa/core/archive/archive_import_years.dart';
import 'package:nexa/core/archive/archive_move.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_sync.dart';
import 'package:nexa/core/archive/archive_text.dart';
import 'package:nexa/core/archive/archive_undo.dart';
import 'package:nexa/core/archive/folder_refs.dart';
import 'package:nexa/core/archive/manual_doc.dart';
import 'package:nexa/core/archive/refs_compare.dart';
import 'package:nexa/core/archive/year_plan.dart';
import 'package:nexa/core/archive/zip_box.dart';
import 'package:nexa/core/tables/table_source.dart';
import 'package:nexa/core/tables/xlsx_builder.dart';
import 'package:nexa/features/archive/archive_ctx.dart';
import 'package:nexa/features/archive/archive_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/archive_ui.dart';
import 'helpers/crawl.dart' show NoPicker;
import 'screens_test.dart' show loadFonts;

/// مراجعة 1 يناير 2027 لإضافات الأرشفة: حالات صعبة لا يضيع فيها شيء ولا يختلط. بيانات وهمية.
Uint8List register(List<List<String>> rows) => buildXlsx([
      ('السجل', [
        ['ت', 'اسم الدائرة', 'رقم الكتاب', 'تاريخه', 'الموضوع', 'الملاحظات'],
        ...rows,
      ]),
    ]);

void main() {
  late Directory tmp;
  setUpAll(loadFonts);
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('review');
    SharedPreferences.setMockInitialValues({});
    FilePickerPlatform.instance = NoPicker();
  });
  tearDown(() {
    ArchiveCtx.mirrorBaseOverride = null;
    ArchiveCtx.close();
  });
  Future<ArchiveStore> store(String n) => ArchiveStore.open(Directory('${tmp.path}$sep$n'));
  File put(String path, List<int> b) => File('${tmp.path}$sep${path.replaceAll('/', sep)}')
    ..createSync(recursive: true)
    ..writeAsBytesSync(b);

  testWidgets('مشروع حُذف ثم أُنشئ جديد باسمه نفسه: يبدأ فارغاً، والمحذوف يُسترجع كاملاً', (t) async {
    size(t, const Size(412, 915));
    docs = tmp;
    mockPaths();
    ArchiveCtx.mirrorBaseOverride = Directory('${tmp.path}${sep}support${sep}archive_mirror');
    final root = '${tmp.path}$sepمشروعي';
    await t.runAsync(() async {
      final c = await ArchiveCtx.open(root), s = c.store..ownUnit = 'الفوج التجريبي';
      final f = s.addFolder(s.addSection(s.addYear(2027).id, 'الإدارة').id, 'التعاميم', '1/1');
      await addManualDoc(s, f, DocKind.incoming, number: '77', date: '2027/1/2', subject: 'كتاب', unit: 'اللواء التجريبي');
      await c.commit(registers: s.folders);
      await c.mirror.now();
    });
    await t.pumpWidget(app(const ArchiveScreen()));
    await until(t, () => has(k('archive_quick_add')), 'الأرشيف');
    await tap(t, 'archive_menu');
    await tap(t, 'archive_menu_projects');
    await tap(t, 'project_menu_مشروعي');
    await tap(t, 'project_delete');
    await tap(t, 'project_delete_go');
    await until(t, () => has(k('archive_new_project')), 'شاشة البداية');
    await t.pump(const Duration(seconds: 9)); // رسالة «تراجع» تختفي
    await t.pump(const Duration(seconds: 1));
    await tap(t, 'archive_new_project');
    await type(t, 'project_name', 'مشروعي');
    await tap(t, 'refs_from_none');
    await tap(t, 'project_create');
    await until(t, () => ArchiveCtx.current != null && has(k('setup_go')), 'المشروع الجديد');
    expect(ArchiveCtx.current!.store.docs, isEmpty, reason: 'وثائق المشروع المحذوف لا تعود في الجديد');
    expect(ArchiveCtx.current!.store.folders, isEmpty);
    var stopped = false;
    unawaited(ArchiveCtx.current!.mirror.stop().then((_) => stopped = true));
    await until(t, () => stopped, 'توقف النسخ');
    await close(t);
  });

  test('نسخة نيكسا تتبع المشروع: محذوف ثم جديد باسمه ثم استرجاع بجانبه ثم مسح نهائي', () async {
    ArchiveCtx.mirrorBaseOverride = Directory('${tmp.path}${sep}support${sep}archive_mirror');
    final base = ArchiveCtx.mirrorBaseOverride!.path, root = '${tmp.path}$sepمشروعي';
    Future<ArchiveCtx> open(String p) async {
      final c = await ArchiveCtx.open(p);
      await c.mirror.now();
      await c.mirror.stop();
      return c;
    }

    final c = await ArchiveCtx.open(root), s = c.store, id = c.archiveId;
    await addManualDoc(s, s.addFolder(s.addSection(s.addYear(2027).id, 'الإدارة').id, 'التعاميم', '1/1'), DocKind.incoming, number: '77', date: '2027/1/2', subject: 'كتاب', unit: 'جهة');
    await c.commit();
    await c.mirror.now();
    await c.mirror.stop();
    ArchiveCtx.close();
    final bin = await binProject(root);
    await ArchiveCtx.projectMoved(root, bin);
    expect(await ArchiveCtx.knownProjects(), isEmpty, reason: 'المحذوف لا يُعرض بين المشاريع');
    final fresh = await open(root);
    expect(fresh.store.docs, isEmpty);
    expect(fresh.archiveId, isNot(id));
    ArchiveCtx.close();
    final at = await unbinProject(bin);
    await ArchiveCtx.projectMoved(bin, at);
    final again = await open(at);
    expect((again.store.docs.single.number, again.archiveId), ('77', id));
    ArchiveCtx.close();
    final gone = await binProject(at);
    await ArchiveCtx.projectMoved(at, gone);
    await dropBinned(gone);
    await ArchiveCtx.projectWiped(gone);
    expect((Directory('$base$sep$id').existsSync(), Directory('$base$sep${fresh.archiveId}').existsSync()), (false, true));
  });

  group('السنوات القديمة', () {
    Future<(ImportYearsReport, ArchiveStore)> run(ArchiveStore s, String dir) async {
      final plan = await scanOldYears(Directory('${tmp.path}$sep$dir'), s);
      return ((await importOldYears(s, plan, otherSection: 'الإدارة', kind: DocKind.outgoing, oldYears: true, onlyOwnYear: true, firstFolderOnly: true)).$1, s);
    }

    test('صفان بلا رقم لجهتين، وصفان متطابقان في السجل نفسه: كلها تُضاف، والإعادة لا تكرر', () async {
      put('قديم/2016/اضبارة الإجازات 1-19.xlsx', register([
        ['1', 'الفوج الأول', '', '2016/3/5', 'إجازة', ''],
        ['2', 'الفوج الثاني', '', '2016/3/5', 'إجازة', ''],
        ['3', 'الفوج الثاني', '', '2016/3/5', 'إجازة', ''],
        ['4', 'الفوج الأول', '12', '2016/3/6', 'نقل', ''],
      ]));
      final (rep, s) = await run(await store('a'), 'قديم');
      expect((rep.docs, s.docs.length), (4, 4), reason: '$rep');
      final (again, _) = await run(s, 'قديم');
      expect((again.docs, s.docs.length), (0, 4), reason: '$again');
    });

    test('ملف يتعذّر أو اسم لا يُقبل: يُذكر بسببه، وبقية الملفات تُضاف', () async {
      put('قديم/2016/اضبارة الأولى 1-1.xlsx', register([['1', 'جهة', '1', '2016/1/1', 'أول', '']]));
      put('قديم/2016/اضبارة الثانية 1-2.xlsx', register([['1', 'جهة', '2', '2016/1/2', 'ثانٍ', '']]));
      put('قديم/2016/اضبارة الثالثة 1-3.xlsx', register([['1', 'جهة', '3', '2016/1/3', 'ثالث', '']]));
      final s = await store('b'), plan = await scanOldYears(Directory('${tmp.path}$sepقديم'), s);
      File('${tmp.path}$sepقديم${sep}2016$sepاضبارة الثانية 1-2.xlsx').deleteSync(); // فُقد بين المعاينة والإضافة
      final (rep, _) = await importOldYears(s, plan, otherSection: 'الإدارة', kind: DocKind.outgoing);
      expect({for (final d in s.docs) westernDigits(d.number)}, {'1', '3'}, reason: '$rep');
      expect('$rep', contains('الثانية'));
    });
  });

  test('ما لم يُؤخذ من المجلد يُذكر بسببه', () async {
    final row = register([['1', 'جهة', '1', '2016/1/1', 'أول', '']]);
    put('كل/2016/اضبارة الأولى 1-1.xlsx', row);
    put('كل/2016/نسخة 2015/اضبارة قديمة 1-9.xlsx', row);
    put('كل/2016/صورة.jpg', [1]);
    put('كل/2016/~\$اضبارة الأولى 1-1.xlsx', [1]);
    put('كل/اضبارة خارج السنوات 1-7.xlsx', row);
    final left = <String>[], plan = await scanOldYears(Directory('${tmp.path}${sep}كل'), await store('left'), left: left);
    expect([for (final y in plan) for (final r in y.registers) r.number], ['1/1']);
    expect(left, hasLength(3), reason: left.join('\n'));
    expect(left.join(), allOf(contains('نسخة 2015'), contains('صورة.jpg'), contains('خارج السنوات')));
  });

  test('تراجع عن عملية بعضها رجع من قبل: يكمل الباقي ولا يعدّه «بقي كما هو»', () async {
    final s = await store('half'), y = s.addYear(2027), a = s.addSection(y.id, 'الإدارة');
    final f = s.addFolder(a.id, 'أولى', '1/1'), g = s.addFolder(a.id, 'ثانية', '1/2');
    await s.save();
    final u = ArchiveUndo(s, Directory('${tmp.path}${sep}undo'));
    await u.start();
    await u.group('تغيير الاسمين', () async {
      await s.renameFolder(f, 'أولى جديدة', '1/1');
      await s.renameFolder(g, 'ثانية جديدة', '1/2');
      await s.save();
    });
    final step = u.steps.last;
    await s.renameFolder(f, 'أولى', '1/1');
    await s.save();
    final rep = await u.undo(step);
    expect((f.name, g.name, rep.kept.length, rep.done), ('أولى', 'ثانية', 0, 1));
  });

  // عشوائي طويل: مشروعان مختلفان، دمج باختيارات عشوائية، ثم تراجع يعيد كل شيء كما كان
  for (var seed = 1; seed <= 40; seed++) {
    test('دمج عشوائي باختيارات عشوائية ثم تراجع ($seed)', () async {
      final rnd = Random(seed);
      final here = await store('h$seed')
        ..ownUnit = 'الفوج';
      Future<void> work(ArchiveStore s, int n, String tag) async {
        for (var i = 0; i < n; i++) {
          final y = s.years.isEmpty || rnd.nextInt(12) == 0 && s.years.length < 3 ? () {
            final v = 2024 + rnd.nextInt(4);
            return s.years.where((x) => x.year == v).firstOrNull ?? s.addYear(v);
          }() : s.years[rnd.nextInt(s.years.length)];
          final name = ['الإدارة', 'الأفراد', 'الميرة'][rnd.nextInt(3)], sec = s.sectionsOf(y.id).where((x) => x.name == name).firstOrNull ?? s.addSection(y.id, name);
          final num = '${rnd.nextInt(3) + 1}/${rnd.nextInt(6) + 1}', f = s.folderByNumber(y.id, num) ?? s.addFolder(sec.id, 'إضبارة $tag ${rnd.nextInt(50)}', num);
          switch (rnd.nextInt(6)) {
            case 0:
              try {
                await s.renameFolder(f, 'اسم $tag ${rnd.nextInt(90)}', f.number);
              } on StateError catch (_) {}
            case 1 when s.docs.isNotEmpty:
              await s.updateDoc(s.docs[rnd.nextInt(s.docs.length)], subject: 'تعديل $tag $i');
            case 2 when s.docs.isNotEmpty:
              s.trash(s.docs[rnd.nextInt(s.docs.length)]);
            default:
              await addManualDoc(s, f, rnd.nextBool() ? DocKind.incoming : DocKind.outgoing, number: '${rnd.nextInt(40)}', date: '${y.year}/${rnd.nextInt(12) + 1}/${rnd.nextInt(28) + 1}', subject: 'كتاب $tag $i', unit: 'جهة ${rnd.nextInt(4)}');
          }
        }
        learnAllFolderRefs(s);
        await s.save();
      }

      Object look(ArchiveStore s) => {
            'docs': {for (final d in s.docs) if (!d.isDeleted) '${d.id}|${d.number}|${d.date}|${d.subject}|${d.unit}|${d.folderId}|${d.status.name}'},
            'folders': {for (final f in s.folders) '${f.id}|${f.name}|${f.number}|${f.sectionId}'},
            'secs': {for (final x in s.sections) '${x.id}|${x.name}|${x.yearId}'},
            'years': {for (final y in s.years) '${y.id}|${y.year}'},
            'refs': {for (final e in folderRefsOf(s).entries) for (final r in e.value) '${e.key}|${r.name}|${numberKey(r.number)}'},
            'units': {for (final u in s.units) '${u.name}|${([...u.codes]..sort()).join(',')}'},
          };
      await work(here, 14, 'هنا');
      final there = await store('t$seed')
        ..ownUnit = 'الفوج';
      if (rnd.nextBool()) await mergeArchivePackage(there, await exportArchiveFile(here));
      await work(there, 16, 'هناك');
      await work(here, 8, 'هنا2');
      final u = ArchiveUndo(here, Directory('${tmp.path}${sep}u$seed'));
      await u.start();
      final was = look(here), live = {for (final d in here.docs) d.id};
      Iterable<DiffNode> all(DiffNode n) => [n, for (final c in n.children) ...all(c)];
      final nodes = planMerge(here, there.toJson()).years.expand(all).where((n) => n.canPick).toList();
      final skip = {for (final n in nodes) if (n.status != DiffStatus.keep && rnd.nextInt(3) == 0) n.key}, force = {for (final n in nodes) if (n.status == DiffStatus.keep && rnd.nextBool()) n.key};
      final zip = await exportArchiveFile(there);
      await u.group('دمج', () async {
        await mergeArchivePackage(here, zip, choice: MergeChoice(skip: skip, force: force, settings: rnd.nextBool()));
        await here.save();
      }, merge: true);
      // سلامة: رقم الإضبارة وحيد في سنته، وكل وثيقة في إضبارة موجودة، ولا وثيقة ضاعت، وما تُرك لم يُضف
      for (final y in here.years) {
        final nums = [for (final f in here.foldersOfYear(y.id)) numberKey(f.number)];
        expect(nums.toSet().length, nums.length);
      }
      final fids = {for (final f in here.folders) f.id};
      expect(here.docs.every((d) => fids.contains(d.folderId)), isTrue);
      expect({for (final d in here.docs) d.id}.containsAll(live), isTrue);
      expect(here.docs.any((d) => skip.contains('doc:${d.id}') && !live.contains(d.id)), isFalse);
      if (u.steps.isNotEmpty) {
        final rep = await u.undo(u.steps.last);
        expect(rep.kept, isEmpty);
      }
      expect(look(here), was);
      final again = await ArchiveStore.open(here.root);
      expect(look(again), was, reason: 'المحفوظ على القرص');
    });
  }

  Object look(ArchiveStore s) => {
        'docs': {for (final d in s.docs) if (!d.isDeleted) '${d.id}|${d.number}|${d.date}|${d.subject}|${d.unit}|${d.folderId}|${d.fileRef}'},
        'folders': {for (final f in s.folders) '${f.id}|${f.name}|${f.number}|${f.sectionId}|${f.template.file}'},
        'secs': {for (final x in s.sections) '${x.id}|${x.name}|${x.yearId}'},
        'years': {for (final y in s.years) '${y.year}'},
        'refs': {for (final e in folderRefsOf(s).entries) for (final r in e.value) '${e.key}|${r.name}|${numberKey(r.number)}'},
      };

  /// كل ملفات السجلات والفهارس على القرص بصفوفها (بلا أوقات الملفات).
  Map<String, String> disk(ArchiveStore s) => {
        for (final f in s.root.listSync(recursive: true).whereType<File>())
          if (f.path.endsWith('.xlsx') && !f.path.contains('نماذج') && !f.path.contains('.nexa'))
            f.path.substring(s.root.path.length): [for (final sh in loadTableFile('r.xlsx', f.readAsBytesSync()).sheets) for (final r in sh.rows) r.join('|')].join('\n'),
      };

  for (var seed = 1; seed <= 15; seed++) {
    test('مرجع ومعاينة سنة وسنوات قديمة عشوائية، وكل عملية يُتراجع عنها بملفاتها ($seed)', () async {
      final rnd = Random(seed * 7);
      final c = await ArchiveCtx.open('${tmp.path}${sep}ctx$seed'), s = c.store..ownUnit = 'الفوج التجريبي';
      final y = s.addYear(2026);
      for (final (i, n) in ['الإدارة', 'الأفراد', 'الميرة'].indexed) {
        final x = s.addSection(y.id, n);
        for (var j = 1; j <= 4; j++) {
          final f = s.addFolder(x.id, 'إضبارة $n $j', '${i + 1}/$j');
          if (rnd.nextBool()) await addManualDoc(s, f, DocKind.outgoing, number: '${i * 10 + j}', date: '2026/3/$j', subject: 'كتاب $i $j', unit: 'الفوج التجريبي');
        }
      }
      learnAllFolderRefs(s);
      await s.ensureFolders();
      await c.commit(registers: s.folders);
      Future<void> check(String what, Future<void> Function() act) async {
        final was = look(s), files = disk(s), n = c.undo.steps.length;
        expect(files, isNotEmpty);
        await act();
        if (c.undo.steps.length == n) return; // لم يتغير شيء
        for (final yy in s.years) {
          final nums = [for (final f in s.foldersOfYear(yy.id)) numberKey(f.number)];
          expect(nums.toSet().length, nums.length, reason: what);
        }
        final rep = await c.undoStep(c.undo.steps.last);
        expect(rep.kept, isEmpty, reason: what);
        expect(look(s), was, reason: what);
        expect(disk(s), files, reason: '$what: الملفات على القرص');
      }

      // ١) أخذ جزء عشوائي من مرجع آخر، مع أسماء وأرقام وأقسام مختلفة، وتطبيقه على السنة
      await check('المرجع', () => c.undo.group('مرجع', () async {
            final there = {
              for (final (i, n) in ['الإدارة', 'الأفراد', 'الحركات'].indexed) n: [for (var j = 1; j <= 5; j++) if (rnd.nextInt(4) > 0) FolderRef('${rnd.nextBool() ? 'إضبارة $n' : 'اسم آخر'} ${rnd.nextInt(6)}', '${i + 1}/${rnd.nextInt(8) + 1}')],
            };
            final seen = <String>{};
            for (final l in there.values) {
              l.removeWhere((r) => !seen.add(numberKey(r.number)));
            }
            final rows = compareRefs(folderRefsOf(s), there);
            for (final r in rows) {
              if (r.status != RefDiff.same) r.take = rnd.nextBool();
            }
            try {
              final rep = await applyRefs(s, rows, const [], years: {if (rnd.nextInt(4) > 0) y.id});
              rep.left.forEach(c.rewrite);
              await s.ensureFolders();
              await c.commit(registers: rep.touched.where(s.folders.contains).toList());
            } on StateError catch (e) {
              expect(e.message, contains('لإضبارتين')); // رقم واحد لاثنتين: رُفض قبل أي تغيير
            }
          }));

      // ٢) سنة جديدة من السابقة بعد تعديل عشوائي في المعاينة
      await check('السنة الجديدة', () => c.undo.group('سنة', () async {
            final plan = buildYearPlan(s, 2027, from: y);
            for (final x in plan.sections) {
              if (rnd.nextInt(5) == 0) x.on = false;
              for (final f in x.folders) {
                if (rnd.nextInt(4) == 0) f.on = false;
                if (rnd.nextInt(5) == 0) {
                  f
                    ..name = 'معدّلة ${rnd.nextInt(99)}'
                    ..edited = true;
                }
              }
            }
            expect(planProblems(s, plan), isEmpty);
            final res = await applyYearPlan(s, plan);
            expect(res.skipped, isEmpty);
            await s.ensureFolders();
            await c.commit(registers: res.added);
          }));

      // ٣) سنوات قديمة بملفات ناقصة ومكررة ورقم واحد لإضبارتين
      for (var i = 0; i < 6; i++) {
        put('قديم$seed/${2015 + rnd.nextInt(3)}/${['الإدارة', 'الأفراد'][rnd.nextInt(2)]}/اضبارة قديمة ${rnd.nextInt(9)} ${rnd.nextInt(2) + 1}-${rnd.nextInt(5) + 1}.xlsx', register([
          for (var j = 0; j < rnd.nextInt(6); j++) ['${j + 1}', ['الفوج التجريبي', 'اللواء', ''][rnd.nextInt(3)], rnd.nextInt(4) == 0 ? '' : '${rnd.nextInt(30)}', rnd.nextInt(5) == 0 ? '' : '201${5 + rnd.nextInt(3)}/2/${rnd.nextInt(9) + 1}', 'موضوع ${rnd.nextInt(5)}', ['', 'سري', 'ملاحظة'][rnd.nextInt(3)]],
        ]));
      }
      await check('السنوات القديمة', () => c.undo.group('قديمة', () async {
            final plan = await scanOldYears(Directory('${tmp.path}$sepقديم$seed'), s);
            final (rep, touched) = await importOldYears(s, plan, otherSection: 'الإدارة', oldYears: true, onlyOwnYear: rnd.nextBool(), firstFolderOnly: rnd.nextBool());
            await c.commit(registers: touched);
            final n = s.docs.length;
            final (again, _) = await importOldYears(s, plan, otherSection: 'الإدارة', oldYears: true, onlyOwnYear: true, firstFolderOnly: true);
            expect((again.docs, s.docs.length), (0, n), reason: 'الإعادة لا تكرر: $rep ثم $again');
            await c.commit();
          }));
    }, timeout: const Timeout(Duration(minutes: 4)));
  }

  test('ملف البيانات: يُقرأ ببصمته، والحفظ بلا تغيير لا يعيد كتابته، والتالف يُكتب من جديد', () async {
    for (final m in [<String, dynamic>{}, {'a': 1}, {'نص': 'قيمة «»\n"', 'l': [1, {'x': null}], 'e': {}}]) {
      final s = archiveJsonWithCheck({...m});
      expect(readArchiveJson(s), m);
      expect(s, archiveJsonEncoder.convert({...m, 'check': ZipBox.crc32(utf8.encode(archiveJsonEncoder.convert(m))).toRadixString(16)}), reason: 'كما كان حرفياً');
    }
    final s = await store('db'), f = File('${s.root.path}$sep.nexa_archive${sep}archive.json');
    s.addYear(2027);
    await s.save();
    final t0 = f.lastModifiedSync(), b = f.readAsBytesSync();
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    await s.save();
    expect(f.lastModifiedSync(), t0);
    f.writeAsBytesSync([...b]..[10] = 0); // تلف بالحجم نفسه
    await s.save();
    expect(f.readAsBytesSync(), b);
    f.deleteSync();
    await s.save();
    expect(f.readAsBytesSync(), b);
  });

  test('حجم خمس سنوات: 300 سجل و15 ألف كتاب، بوقته', () async {
    for (var yy = 2015; yy < 2020; yy++) {
      for (var i = 1; i <= 60; i++) {
        put('كبير/ترحيل $yy/${i <= 30 ? 'الإدارة' : 'الأفراد'}/اضبارة ملف $i ${i <= 30 ? 1 : 2}-$i.xlsx', register([
          for (var j = 1; j <= 50; j++) ['$j', j.isEven ? 'الفوج التجريبي' : 'اللواء التجريبي', '${i * 100 + j}', '$yy/${j % 12 + 1}/${j % 28 + 1}', 'موضوع الكتاب رقم $j في الملف $i', ''],
        ]));
      }
    }
    final c = await ArchiveCtx.open('${tmp.path}${sep}مشروع كبير'), s = c.store..ownUnit = 'الفوج التجريبي', w = Stopwatch()..start();
    final plan = await scanOldYears(Directory('${tmp.path}$sepكبير'), s), scan = w.elapsedMilliseconds;
    w.reset();
    await c.undo.group('سنوات', () async {
      final (rep, touched) = await importOldYears(s, plan, otherSection: 'الإدارة', oldYears: true, onlyOwnYear: true, firstFolderOnly: true);
      expect(rep.docs, 15000);
      expect(rep.folders, 300);
      // ignore: avoid_print
      print('الإضافة إلى الذاكرة ${w.elapsedMilliseconds} ms');
      w.reset();
      await c.commit(registers: touched);
    });
    final write = w.elapsedMilliseconds;
    w.reset();
    await addManualDoc(s, s.folders.first, DocKind.incoming, number: '999999', date: '2015/1/2', subject: 'بعدها', unit: 'جهة');
    await c.commit(registers: [s.folders.first]);
    final one = w.elapsedMilliseconds;
    for (var i = 0; i < 3; i++) {
      w.reset();
      await addManualDoc(s, s.folders[i], DocKind.incoming, number: '88888$i', date: '2015/1/2', subject: 'بعدها $i', unit: 'جهة');
      final add = w.elapsedMilliseconds;
      w.reset();
      await s.save();
      final save = w.elapsedMilliseconds;
      w.reset();
      await c.undo.record();
      final rec = w.elapsedMilliseconds;
      w.reset();
      await c.commit(registers: [s.folders[i]]);
      // ignore: avoid_print
      print('إضافة $add، حفظ $save، سجل التراجع $rec، الكتابة ${w.elapsedMilliseconds} ms');
    }
    w.reset();
    final again = await ArchiveStore.open(s.root), open = w.elapsedMilliseconds;
    expect(again.docs.length, 15004);
    w.reset();
    await c.undoStep(c.undo.steps.first);
    // ignore: avoid_print
    print('قراءة $scan ms، كتابة 300 سجل $write ms، إضافة كتاب بعدها $one ms، الفتح $open ms، التراجع عن الكل ${w.elapsedMilliseconds} ms');
    expect(one, lessThan(3000));
  }, timeout: const Timeout(Duration(minutes: 8)));
}
