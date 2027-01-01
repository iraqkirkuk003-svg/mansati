@Timeout(Duration(minutes: 8))
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_diff.dart';
import 'package:nexa/core/archive/archive_excel.dart';
import 'package:nexa/core/archive/archive_import_years.dart';
import 'package:nexa/core/archive/archive_move.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_sync.dart';
import 'package:nexa/core/archive/archive_undo.dart';
import 'package:nexa/core/archive/folder_refs.dart';
import 'package:nexa/core/archive/manual_doc.dart';
import 'package:nexa/core/archive/refs_compare.dart';
import 'package:nexa/core/archive/section_keys.dart';

/// طلب عباس 1 يناير 2027: التحكم بكل اختلاف بين مشروعين أو مرجعين، والتراجع عنه، وبسرعة في الأرشيف الكبير. بيانات وهمية.
void main() {
  late Directory tmp;
  final sep = Platform.pathSeparator;
  setUp(() => tmp = Directory.systemTemp.createTempSync('choices'));

  Future<ArchiveStore> store(String n) => ArchiveStore.open(Directory('${tmp.path}$sep$n'));
  Future<ArchiveDoc> add(ArchiveStore s, ArchiveFolder f, String n, String subject, {String date = '2026/5/1'}) async =>
      (await addManualDoc(s, f, DocKind.incoming, number: n, date: date, subject: subject, unit: 'اللواء التجريبي')).doc;
  Future<File> pack(ArchiveStore s) => exportArchiveFile(s);

  group('الدمج باختيار المستخدم', () {
    late ArchiveStore here, there;
    late ArchiveDoc mine;
    setUp(() async {
      here = await store('here');
      final f = here.addFolder(here.addSection(here.addYear(2026).id, 'الإدارة').id, 'التعاميم', '1/47');
      await add(here, f, '10', 'قديم');
      await here.save();
      there = await store('there');
      await mergeArchivePackage(there, await pack(here));
      await there.save();
      // هناك: كتابان جديدان، وإضبارة جديدة فيها كتاب، واسم الإضبارة تغيّر، والموضوع عُدّل
      final g = there.folders.single;
      await add(there, g, '20', 'جديد أول');
      await add(there, g, '30', 'جديد ثانٍ');
      await there.renameFolder(g, 'التعاميم والأوامر', g.number);
      await add(there, there.addFolder(there.sections.single.id, 'الإجازات', '1/48'), '40', 'في إضبارة جديدة');
      await there.updateDoc(there.docs.firstWhere((d) => d.number == '10'), subject: 'تعديل الجهاز الآخر');
      await there.save();
      // وهنا عُدّل الكتاب نفسه بعده
      mine = here.docs.single;
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await here.updateDoc(mine, subject: 'تعديلي أنا');
      await here.save();
    });
    DiffNode node(ArchiveDiff d, String title) {
      Iterable<DiffNode> all(DiffNode n) sync* {
        yield n;
        for (final c in n.children) {
          yield* all(c);
        }
      }

      return d.years.expand(all).firstWhere((n) => n.title.contains(title));
    }

    test('يُترك ما لا يريده، ويُؤخذ الوارد بدل الموجود حيث اختار، ثم تراجع يعيد كل شيء', () async {
      // مشروعان منفصلان: أخذ جزء منه لا يربطهما بالمزامنة
      here.extra['syncId'] = 'zzz';
      there.extra['syncId'] = 'aaa';
      await here.save();
      await there.save();
      final undo = ArchiveUndo(here, Directory('${tmp.path}${sep}undo'));
      await undo.start();
      final zip = await pack(there), diff = planMerge(here, there.toJson());
      final doc10 = node(diff, 'واردة 10'), doc30 = node(diff, 'واردة 30'), f48 = node(diff, '«الإجازات»'), f47 = node(diff, '«التعاميم والأوامر»');
      expect((doc10.status, doc10.canPick, f47.status, f47.canPick), (DiffStatus.keep, true, DiffStatus.keep, true));
      await undo.group('دمج مشروع', () async {
        await mergeArchivePackage(here, zip, choice: MergeChoice(skip: {doc30.key, f48.key}, force: {doc10.key, f47.key}));
        await here.save();
      }, merge: true);
      expect({for (final d in here.docs) d.number}, {'10', '20'}, reason: 'بلا 30، وبلا إضبارة الإجازات وكتابها');
      expect(here.folders.single.name, 'التعاميم والأوامر');
      expect(mine.subject, 'تعديل الجهاز الآخر');
      // المزامنة لا تعيد ما كان: ما اختاره صار الأحدث
      expect(incomingNewer(mine, there.docs.firstWhere((d) => d.number == '10')), isFalse);
      expect(undo.steps.single.label, 'دمج مشروع');
      expect(here.extra['syncId'], 'zzz');
      await undo.undo(undo.steps.single);
      expect(here.docs.where((d) => !d.isDeleted).single.subject, 'تعديلي أنا');
      expect(here.folders.single.name, 'التعاميم');
    });

    test('بلا أي اختيار: كالدمج دائماً. وبلا المرجع: لا يُمس', () async {
      there.addUnit('وحدة الجهاز الآخر', ['ج آ']);
      await there.save();
      await mergeArchivePackage(here, await pack(there), choice: const MergeChoice(settings: false));
      expect(here.units.any((u) => u.name == 'وحدة الجهاز الآخر'), isFalse);
      expect({for (final d in here.docs) d.number}, {'10', '20', '30', '40'});
      expect((mine.subject, here.folders.first.name), ('تعديلي أنا', 'التعاميم'));
      await mergeArchivePackage(here, await pack(there));
      expect(here.units.any((u) => u.name == 'وحدة الجهاز الآخر'), isTrue);
      expect(here.docs.length, 4, reason: 'لا تكرار');
      // الدمج الكامل يربطهما، والتراجع عنه يفك الربط
      here.extra['syncId'] = 'zzz';
      there.extra['syncId'] = 'aaa';
      await here.save();
      await there.save();
      final undo = ArchiveUndo(here, Directory('${tmp.path}${sep}undo'));
      await undo.start();
      here.addUnit('وحدة أخرى');
      await undo.group('دمج مشروع', () async {
        await mergeArchivePackage(here, await pack(there));
        await here.save();
      }, merge: true);
      expect(here.extra['syncId'], 'aaa');
      await undo.undo(undo.steps.last);
      expect(here.extra['syncId'], 'zzz');
    });
  });

  test('نموذجان باسم واحد ومحتوى مختلف: جلب المراجع لا يكتب فوق نموذجي', () async {
    final a = await store('a'), b = await store('b');
    Uint8List bytes(int x) => Uint8List.fromList(List.filled(50, x));
    await attachGradeTemplate(a, 'ج', 'ترحيل.xlsx', bytes(1), TemplateMap());
    await attachGradeTemplate(b, 'ج', 'ترحيل.xlsx', bytes(2), TemplateMap());
    await attachGradeTemplate(b, 'ب', 'ترحيل ب.xlsx', bytes(3), TemplateMap());
    Future<List<int>> read(String g) => File('${a.root.path}$sep${gradeTemplates(a)[g]!.file}').readAsBytes();
    await carrySettings(b, a, missing: true);
    expect((await read('ج')).first, 1, reason: 'نموذجي كما هو');
    expect((await read('ب')).first, 3, reason: 'الناقص أُضيف');
  });

  test('مقارنة مرجعين: كل حالة، وأخذ جزء، وتطبيقه على سنة بسجلاتها، والحذف من المرجع لا يمس الأضابير', () async {
    final s = await store('mine'), o = await store('old');
    final y = s.addYear(2027), a = s.addSection(y.id, 'الإدارة'), b = s.addSection(y.id, 'العمليات');
    for (final (sec, n, num) in [(a, 'التعاميم', '1/1'), (a, 'الإجازات', '1/2'), (a, 'الملاك', '1/3'), (b, 'التدريب', '2/1'), (a, 'عندي فقط', '1/9')]) {
      s.addFolder(sec.id, n, num);
    }
    learnAllFolderRefs(s);
    final oy = o.addYear(2019), oa = o.addSection(oy.id, 'الإدارة');
    for (final (n, num) in [('التعاميم', '1/1'), ('الإجازات الاعتيادية', '1/2'), ('الملاك', '1/33'), ('التدريب', '2/1'), ('جديدة', '1/5')]) {
      o.addFolder(oa.id, n, num);
    }
    setSectionKey(o, 'الأفراد', '7');
    final src = RefSource.project('القديم', o.toJson(), (_) async => null), rows = compareRefs(folderRefsOf(s), src.refs);
    RefRow row(String name) => rows.firstWhere((r) => r.name == name);
    expect([for (final n in ['التعاميم', 'الإجازات الاعتيادية', 'الملاك', 'التدريب', 'جديدة', 'عندي فقط']) row(n).status], [RefDiff.same, RefDiff.name, RefDiff.number, RefDiff.section, RefDiff.add, RefDiff.onlyHere]);
    expect([for (final r in rows) if (r.take) r.name], ['جديدة'], reason: 'لا يتغير ما عندي إلا باختياري');
    final items = await compareSettings(s, src);
    expect(items.map((x) => x.key), contains('key:الأفراد'));
    for (final n in ['الإجازات الاعتيادية', 'الملاك', 'التدريب', 'عندي فقط']) {
      row(n).take = true;
    }
    row('جديدة').name = 'جديدة بعد التعديل';
    final doc = await add(s, s.folders.firstWhere((f) => f.name == 'عندي فقط'), '5', 'يبقى', date: '2027/1/2');
    final rep = await applyRefs(s, rows, items, years: {y.id});
    expect(rep.skipped, isEmpty);
    Map<String, String> of(String sec) => {for (final r in folderRefsFor(s, sec)) r.name: r.number.replaceAll(RegExp(r'[٠-٩]'), '#')};
    expect(of('الإدارة').keys.toSet(), {'التعاميم', 'الإجازات الاعتيادية', 'الملاك', 'التدريب', 'جديدة بعد التعديل'});
    expect(of('العمليات'), isEmpty);
    ArchiveFolder fol(String n) => s.folders.firstWhere((f) => f.name == n);
    expect(s.folderByNumber(y.id, '1/33')!.name, 'الملاك');
    expect(s.folderByNumber(y.id, '1/3'), isNull);
    expect((s.sectionOf(fol('التدريب')).name, s.sectionOf(fol('جديدة بعد التعديل')).name), ('الإدارة', 'الإدارة'));
    expect(s.folderOf(doc).name, 'عندي فقط', reason: 'حُذفت من المرجع وحده');
    expect(SectionKeys.of(s).keyOf('الأفراد'), '7');

    // رقم واحد لإضبارتين: يُرفض قبل أي تغيير
    final again = compareRefs(folderRefsOf(s), {'الإدارة': [FolderRef('إضبارة أخرى', '1/77')]});
    again.firstWhere((r) => r.status == RefDiff.add).number = '1/1';
    expect(() => mergedRefs(folderRefsOf(s), again), throwsStateError);
  });

  test('تبديل رقمين بين إضبارتين، ورقم أخذته أخرى: لا يضيع شيء ويُقال ما لم يتم', () async {
    final s = await store('swap'), y = s.addYear(2027), a = s.addSection(y.id, 'الإدارة');
    s
      ..addFolder(a.id, 'أولى', '1/1')
      ..addFolder(a.id, 'ثانية', '1/2');
    learnAllFolderRefs(s);
    // الأولى انتقلت إلى رقم الثانية، والثانية إلى رقم جديد
    final rows = compareRefs(folderRefsOf(s), {'الإدارة': [FolderRef('ثالثة', '1/1')]});
    for (final r in rows) {
      r.take = r.status == RefDiff.name;
    }
    final rep = await applyRefs(s, rows, const [], years: {y.id});
    expect((rep.changed, s.folders.length), (1, 2));
    expect(s.folderByNumber(y.id, '1/1')!.name, 'ثالثة');
  });

  test('المشروع: النقل على القرص نفسه لحظة، والحذف يُسترجع، والاسم المأخوذ لا يُكتب فوقه', () async {
    final s = await store('مشروع');
    await add(s, s.addFolder(s.addSection(s.addYear(2026).id, 'الإدارة').id, 'التعاميم', '1/47'), '10', 'كتاب');
    await s.save();
    final to = '${tmp.path}${sep}مكان آخر${sep}مشروع';
    expect(await moveArchiveTree(s.root, Directory(to)), greaterThan(0));
    expect((s.root.existsSync(), (await archiveCounts(to)).$2), (false, 1));
    final bin = await binProject(to);
    expect(Directory(to).existsSync(), isFalse);
    expect(await findExistingArchives([Directory('${tmp.path}${sep}مكان آخر')]), isEmpty, reason: 'المحذوف لا يظهر بين المشاريع');
    expect((await binnedProjects(['${tmp.path}${sep}مكان آخر'])).single.$1, bin);
    Directory(to).createSync(); // أخذ اسمه مجلد آخر
    final back = await unbinProject(bin);
    expect(back, '$to (2)');
    expect((await archiveCounts(back)).$2, 1);
    expect(Directory('${tmp.path}${sep}مكان آخر$sep$projectBin').existsSync(), isFalse);
    final again = await binProject(back);
    await dropBinned(again);
    expect(Directory(again).existsSync(), isFalse);
    await expectLater(dropBinned(to), throwsStateError, reason: 'لا يُمسح ما ليس في المحذوفات');
  });

  test('السرعة: مقارنة 8000 كتاب بـ8000 (نصفها كُتب في الجهازين) بثوانٍ قليلة', () async {
    Future<ArchiveStore> big(String name, bool other) async {
      final s = await store(name), sec = s.addSection(s.addYear(2026).id, 'الإدارة');
      final fs = [for (var i = 0; i < 100; i++) s.addFolder(sec.id, 'إضبارة $i', '1/${i + 1}')];
      for (var i = 0; i < 8000; i++) {
        final n = other ? i + 4000 : i;
        s.docs.add(ArchiveDoc(id: '$name-$i', folderId: fs[n % 100].id, kind: DocKind.incoming, number: '$n', date: '2026/5/1', subject: 'موضوع $n', unit: 'جهة', createdAt: DateTime(2026, 5)));
      }
      return s;
    }

    final a = await big('x', false), b = await big('z', true), j = b.toJson(), w = Stopwatch()..start();
    final d = planMerge(a, j);
    final ms = w.elapsedMilliseconds;
    // ignore: avoid_print
    print('مقارنة 8000×8000: $ms ms');
    expect((d.count('doc', DiffStatus.add), d.count('doc', DiffStatus.same), d.count('doc', DiffStatus.localOnly)), (4000, 4000, 4000));
    expect(ms, lessThan(6000));

    // سجل التراجع لا يُبطئ الحفظ في أرشيف كبير
    await a.save();
    final u = ArchiveUndo(a, Directory('${tmp.path}${sep}undo'));
    w.reset();
    await u.start();
    final first = w.elapsedMilliseconds;
    w.reset();
    for (var i = 0; i < 5; i++) {
      await a.updateDoc(a.docs[i], subject: 'معدّل $i');
      await a.save();
    }
    final each = w.elapsedMilliseconds ~/ 5;
    w.reset();
    for (var i = 0; i < 5; i++) {
      await u.record();
    }
    // ignore: avoid_print
    print('8000 كتاب: بداية التراجع $first ms، الحفظ معه $each ms، منها التراجع ${w.elapsedMilliseconds ~/ 5} ms');
    expect(u.steps.length, 5);
    expect(each, lessThan(2500));
  });
}
