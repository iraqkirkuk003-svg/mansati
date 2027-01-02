import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_delete.dart';
import 'package:nexa/core/archive/archive_excel.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_text.dart';
import 'package:nexa/core/archive/archive_undo.dart';
import 'package:nexa/core/archive/folder_refs.dart';
import 'package:nexa/core/tables/xlsx_builder.dart';

/// التراجع العام: كل عملية في الأرشفة ترجع بياناتها وصورها ونماذجها كما كانت، ثم تُعاد. بيانات وهمية.
void main() {
  final sep = Platform.pathSeparator;
  late Directory tmp;
  late ArchiveStore s;
  late ArchiveUndo u;

  Future<File> page(String name, int seed) async => File('${tmp.path}$sep$name.jpg')..writeAsBytesSync([for (var i = 0; i < 3000; i++) (i * seed + seed) % 251]);

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('undo');
    s = await ArchiveStore.open(Directory('${tmp.path}${sep}a'));
    s.ownUnit = 'الفوج التجريبي';
    final y = s.addYear(2027);
    for (final (sec, fs) in [
      ('الإدارة', ['التعاميم|1/1', 'الإجازات|1/2']),
      ('الميرة', ['الأرزاق|4/1']),
    ]) {
      final x = s.addSection(y.id, sec);
      for (final f in fs) {
        s.addFolder(x.id, f.split('|')[0], f.split('|')[1]);
      }
    }
    learnAllFolderRefs(s);
    await s.ensureFolders();
    await s.save();
    u = ArchiveUndo(s, Directory('${tmp.path}${sep}undo'));
    await u.start();
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  ArchiveFolder fol(String n) => s.folders.firstWhere((f) => numberKey(f.number) == n);
  Future<ArchiveDoc> add(String f, String n, {int pages = 0}) async {
    final d = await s.addDoc(fol(f), DocKind.incoming, [for (var i = 0; i < pages; i++) await page('p$n$i', int.parse(n) + i)], number: n, date: '2027/01/01', subject: 'موضوع $n', unit: 'جهة');
    s.approve(d);
    await s.save();
    return d;
  }

  /// البيانات التي تهم المستخدم (بلا أوقات المزامنة والسجل)، ومعها محتوى صور كل كتاب ونموذج.
  Future<String> state() async {
    final names = {for (final f in s.folders) f.id: s.describe(f)};
    return jsonEncode({
      'years': [for (final y in s.years) y.year]..sort(),
      'secs': [for (final x in s.sections) '${s.yearOf(x).year}/${x.name}']..sort(),
      'folders': [for (final f in s.folders) '${names[f.id]}|${f.template.file.isEmpty ? '' : ArchiveStore.sumOf(File('${s.root.path}$sep${f.template.file}').readAsBytesSync())}']..sort(),
      'docs': [
        for (final d in s.docs)
          if (!d.isDeleted)
            '${names[d.folderId]}|${d.kind.name}|${d.number}|${d.fileRef}|${d.date}|${d.subject}|${d.unit}|${d.grade}|${d.series}|${d.status.name}|${[
              for (final p in d.pages) ArchiveStore.sumOf((await s.pageBytes(p))!)
            ].join(',')}',
      ]..sort(),
      'refs': {for (final e in folderRefsOf(s).entries) e.key: [for (final r in e.value) '${numberKey(r.number)}|${r.name}']..sort()},
      'own': s.ownUnit,
    });
  }

  /// صور الكتب المرحّلة على القرص هي صور الكتب بالضبط.
  Future<void> diskOk() async {
    for (final d in s.docs) {
      for (final p in d.pages) {
        expect(File('${s.root.path}$sep$p').existsSync(), isTrue, reason: p);
        if (d.status == DocStatus.approved && !d.isDeleted) expect(p, startsWith(s.folderPath(s.folderOf(d))));
      }
    }
    final again = await ArchiveStore.open(s.root);
    expect(again.docs.length, s.docs.length);
  }

  Future<void> check(String what, Future<void> Function() act) async {
    final before = await state(), n = u.steps.length;
    await act();
    await s.save();
    final after = await state();
    expect(after, isNot(before), reason: what);
    expect(u.steps.length, n + 1, reason: '$what: خطوة واحدة');
    final r = await u.undo(u.steps.last);
    expect(r.kept, isEmpty, reason: what);
    expect(await state(), before, reason: 'تراجع: $what');
    await diskOk();
    expect(u.steps.last.redo, isTrue);
    await u.undo(u.steps.last);
    expect(await state(), after, reason: 'إعادة: $what');
    await diskOk();
    await u.undo(u.steps.last);
    expect(await state(), before, reason: 'تراجع ثانٍ: $what');
  }

  test('كل عملية وحدها: تراجع ثم إعادة ثم تراجع', () async {
    final a = await add('1/1', '10', pages: 3), b = await add('1/1', '11', pages: 1), e = await add('4/1', '12');
    await check('إضافة وثيقة بصور', () => add('1/2', '20', pages: 2));
    await check('إضافة وثيقة بلا صور', () => add('1/2', '21'));
    await check('تدوير صورة', () async => s.replacePage(a, 1, await (await page('turned', 77)).readAsBytes(), '.jpg'));
    await check('تعديل', () => s.updateDoc(a, number: '100', subject: 'موضوع جديد', date: '2027/02/02'));
    await check('نقل وثيقة', () => s.updateDoc(b, folder: fol('4/1')));
    await check('حذف إلى السلة', () async => s.trash(a));
    await check('إرجاع للمراجعة', () async => s.unapprove(b));
    await check('مرفق جديد', () async => s.addAttachments(b, [await page('x', 77)]));
    await check('ترتيب الصور', () async => a.pages.insert(0, a.pages.removeAt(1)));
    await check('اسم إضبارة ورقمها', () => s.renameFolder(fol('1/1'), 'التعاميم والأوامر', '1/9'));
    await check('نقل إضبارة إلى قسم', () => s.renameFolder(fol('1/1'), 'التعاميم', '1/1', section: s.sections.firstWhere((x) => x.name == 'الميرة')));
    await check('اسم قسم', () => s.renameSection(s.sections.firstWhere((x) => x.name == 'الإدارة'), 'الشؤون الإدارية'));
    await check('رقم السنة', () => s.renameYear(s.years.single, 2028));
    await check('حذف إضبارة بوثائقها وصورها', () => removeFromArchive(s, folders: [fol('1/1')]));
    await check('حذف قسم', () => removeFromArchive(s, sections: [s.sections.firstWhere((x) => x.name == 'الميرة')]));
    await check('حذف السنة كلها', () => removeFromArchive(s, year: s.years.single));
    await check('إضافة سنة وأضابيرها', () async {
      final res = applyFolderRefsToYear(s, s.addYear(2028).id);
      expect(res.added.length, 3);
    });
    await check('المرجع', () async => setFolderRefs(s, 'الإدارة', [FolderRef('غيرها', '9/9')]));
    await check('اسم الوحدة', () async => s.changeOwnUnit('الفوج الثاني'));
    Uint8ListOf tpl(String h) => buildXlsx([
          ('س', [
            ['ت', 'الموضوع', 'رقم الوثيقة', h],
          ])
        ]);
    final t1 = tpl('أ'), t2 = tpl('ب');
    await attachTemplate(s, fol('1/2'), 'نموذجي.xlsx', t1, detectTemplate('نموذجي.xlsx', t1)!);
    await s.save();
    await check('نموذج آخر بالاسم نفسه', () => attachTemplate(s, fol('1/2'), 'نموذجي.xlsx', t2, detectTemplate('نموذجي.xlsx', t2)!));
    await check('إزالة النموذج', () async => detachFolderTemplate(fol('1/2')));
    expect(s.docs.contains(e) || s.docs.any((d) => d.id == e.id), isTrue);
  });

  test('حذف نهائي من السلة يرجع بصوره، والأقدم يُتراجع عنه وحده وما تغيّر بعده يبقى', () async {
    final a = await add('1/1', '10', pages: 2);
    final sum = ArchiveStore.sumOf((await s.pageBytes(a.pages.first))!);
    s.trash(a);
    await s.save();
    await s.purge(only: a);
    expect(s.docs, isEmpty);
    await u.undo(u.steps.last);
    expect(s.docs.single.isDeleted, isTrue);
    await u.undo(u.steps.firstWhere((x) => x.label.startsWith('حذف وثيقة')));
    expect((s.docs.single.isDeleted, ArchiveStore.sumOf((await s.pageBytes(s.docs.single.pages.first))!)), (false, sum));

    // إضافة، ثم تعديلها، ثم التراجع عن الإضافة: التعديل لا يضيع
    final b = await add('1/2', '30');
    final added = u.steps.last;
    await s.updateDoc(b, subject: 'عُدّل بعدها');
    await s.save();
    final r = await u.undo(added);
    expect((r.done, r.kept.length), (0, 1));
    expect(s.docs.any((d) => d.id == b.id), isTrue);
    // إضبارة جديدة دخلتها وثيقة: تبقى
    final f = s.addFolder(s.sections.first.id, 'الجديدة', '1/7');
    await s.save();
    final made = u.steps.last;
    await add('1/7', '40');
    final r2 = await u.undo(made);
    expect(r2.kept.single, contains('فيها وثائق'));
    expect(s.folders.contains(f), isTrue);
  });

  test('يبقى بعد إغلاق البرنامج، وعملية من عدة حفظات خطوة واحدة، والدمج من جهاز آخر لا يُسجَّل', () async {
    await add('1/1', '10', pages: 1);
    s = await ArchiveStore.open(s.root);
    u = ArchiveUndo(s, u.dir);
    await u.start();
    expect(u.steps.length, 1);
    expect(u.steps.single.summary, contains('إضافة وثيقة واحدة'));
    await u.group('دفعة', () async {
      for (var i = 0; i < 4; i++) {
        await add('1/2', '5$i');
      }
    });
    expect((u.steps.length, u.steps.last.label), (2, 'دفعة'));
    await u.undo(u.steps.last);
    expect(s.docs.length, 1);
    await u.undo(u.steps.first);
    expect(s.docs.single.isDeleted, isTrue, reason: 'لها صورة: إلى السلة');
    final n = u.steps.length;
    s.mergedNow = true;
    await add('1/2', '60');
    expect(u.steps.length, n);
    // ملف الخطوات تلف: البرنامج يعمل ويبدأ من جديد
    for (final f in Directory('${u.dir.path}${sep}steps').listSync().whereType<File>()) {
      f.writeAsStringSync('{تالف');
    }
    u = ArchiveUndo(s, u.dir);
    await u.start();
    expect(u.steps, isEmpty);
    await add('1/2', '61');
    expect(u.steps.length, 1);
  });

  test('عمل عشوائي طويل ثم التراجع عنه كله خطوة خطوة يعيد كل حالة كما كانت', () async {
    for (final seed in [1, 2, 3]) {
      final r = Random(seed), states = <String>[await state()], from = u.steps.length;
      for (var i = 0; i < 25; i++) {
        final live = [for (final d in s.docs) if (!d.isDeleted) d], f = s.folders[r.nextInt(s.folders.length)];
        switch (r.nextInt(live.isEmpty ? 2 : 9)) {
          case 0 || 1:
            final d = await s.addDoc(f, DocKind.values[r.nextInt(2)], [if (r.nextBool()) await page('r$i', 3 + r.nextInt(200))], number: '${r.nextInt(30) + 1}', date: '2027/01/02', subject: 'عشوائي $i', unit: 'جهة');
            if (r.nextInt(4) > 0) s.approve(d);
          case 2:
            await s.updateDoc(live[r.nextInt(live.length)], number: '${r.nextInt(30) + 1}', subject: 'تعديل $i');
          case 3:
            await s.updateDoc(live[r.nextInt(live.length)], folder: f);
          case 4:
            s.trash(live[r.nextInt(live.length)]);
          case 5:
            await s.addAttachments(live[r.nextInt(live.length)], [await page('q$i', 5 + r.nextInt(200))]);
          case 6:
            await s.renameFolder(f, 'اسم $seed $i', '7/${seed * 100 + i}');
          case 7:
            s.addFolder(s.sections[r.nextInt(s.sections.length)].id, 'جديدة $seed $i', '8/${seed * 100 + i}');
          case 8:
            if (s.folders.length > 2) await removeFromArchive(s, folders: [f]);
        }
        await s.save();
        final now = await state();
        if (u.steps.length > from + states.length - 1) states.add(now);
      }
      for (var i = states.length - 1; i > 0; i--) {
        final step = u.steps.lastWhere((x) => !x.redo);
        final rep = await u.undo(step);
        expect(rep.kept, isEmpty, reason: '$seed/$i ${step.label} ${step.summary}');
        expect(await state(), states[i - 1], reason: '$seed/$i ${step.label} ${step.summary}');
      }
      await diskOk();
      u.steps.clear();
    }
  });
}

typedef Uint8ListOf = dynamic;
