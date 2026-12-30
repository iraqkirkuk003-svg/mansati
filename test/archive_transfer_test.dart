import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_diff.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_sync.dart';
import 'package:nexa/core/archive/archive_text.dart';
import 'package:nexa/core/archive/archive_transfer.dart';
import 'package:nexa/core/archive/folder_refs.dart';
import 'package:nexa/core/archive/manual_doc.dart';

/// نقل الأرشيف بين جهازين: المقارنة (شنو ينضاف/مطابق/يتحدّث/يبقى/هنا بس) تطابق الدمج بالضبط،
/// نفس الكتاب المكتوب بالجهازين ما يتكرر، المرجع والنماذج والتعلم ينتقلون، الحزمة تتفحص،
/// المسارات من نظام ثاني تتصلح، والنسخ/النسخة القديمة/المسح. كل البيانات وهمية.
int _n = 0;

/// حزمة على القرص (البرنامج يقرأ الحزم من القرص دائماً).
File pack(List<int> bytes) => File('${Directory.systemTemp.createTempSync('pack').path}/${_n++}.zip')..writeAsBytesSync(bytes);

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('transfer'));

  Future<ArchiveStore> store(String name) async => ArchiveStore.open(Directory('${tmp.path}/$name'));

  Future<ArchiveDoc> add(ArchiveStore s, ArchiveFolder f, String n, String date, String subject, {DocKind kind = DocKind.incoming}) async =>
      (await addManualDoc(s, f, kind, number: n, date: date, subject: subject, unit: 'اللواء التجريبي')).doc;

  DiffNode? find(ArchiveDiff d, String title) {
    DiffNode? walk(DiffNode n) {
      if (n.title.contains(title)) return n;
      for (final c in n.children) {
        final r = walk(c);
        if (r != null) return r;
      }
      return null;
    }

    for (final y in d.years) {
      final r = walk(y);
      if (r != null) return r;
    }
    return null;
  }

  test('المقارنة: كل حالة بمكانها، والدمج يسوي نفس الي بالمقارنة بالضبط', () async {
    // الجهاز القديم A
    final a = await store('A');
    final y26 = a.addYear(2026);
    final adm = a.addSection(y26.id, 'الإدارة');
    final f45 = a.addFolder(adm.id, 'التعاميم', '45/2');
    final f46 = a.addFolder(adm.id, 'الإجازات', '46/1');
    final trn = a.addSection(y26.id, 'التدريب');
    final f47 = a.addFolder(trn.id, 'الدورات', '47/1');
    final same = await add(a, f45, '100', '2026/12/01', 'كتاب مطابق');
    final willUpdate = await add(a, f45, '101', '2026/12/02', 'موضوع قديم');
    final willKeep = await add(a, f46, '102', '2026/12/03', 'موضوع هنا أحدث');
    final willDelete = await add(a, f46, '103', '2026/12/04', 'ينحذف بالجهاز الثاني');
    await a.save();

    // الجهاز الجديد B = نسخة من A (نفس المعرّفات)، وبعدين كل جهاز يشتغل لحاله
    final b = await store('B');
    await mergeArchiveZip(b, await exportArchiveZip(a));
    await b.save();
    expect(b.docs.length, 4);
    // الاشتغال على B (الجاي)
    final by26 = b.years.firstWhere((y) => y.year == 2026);
    final bf45 = b.folders.firstWhere((f) => f.number == '45/2');
    final bf46 = b.folders.firstWhere((f) => f.number == '46/1');
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await b.updateDoc(b.docs.firstWhere((d) => d.id == willUpdate.id), subject: 'موضوع جديد من الجهاز الثاني');
    b.docs.firstWhere((d) => d.id == willUpdate.id).approvedAt = DateTime.now().add(const Duration(minutes: 1));
    b.trash(b.docs.firstWhere((d) => d.id == willDelete.id));
    b.docs.firstWhere((d) => d.id == willDelete.id).deletedAt = DateTime.now().add(const Duration(minutes: 2));
    await b.renameFolder(bf46, 'الاجازات الرسمية', '46/1'); // نفس الرقم، اسم ثاني
    final newSec = b.addSection(by26.id, 'التجهيز');
    final bf50 = b.addFolder(newSec.id, 'المخازن', '50/1');
    final added = await add(b, bf50, '200', '2026/12/10', 'كتاب جديد بالجهاز الثاني');
    final y25 = b.addYear(2025);
    b.addFolder(b.addSection(y25.id, 'الإدارة').id, 'التعاميم', '45/2');
    // الدورات 47/1 بالجاي بقسم ثاني (الإدارة)
    final moved47 = b.folders.firstWhere((f) => f.number == '47/1');
    final bAdm = b.sections.firstWhere((x) => x.name == 'الإدارة' && x.yearId == by26.id);
    final idx = b.folders.indexOf(moved47);
    b.folders[idx] = ArchiveFolder(id: moved47.id, sectionId: bAdm.id, name: moved47.name, number: moved47.number, template: moved47.template);
    // نفس الكتاب انكتب بالجهازين (معرّفات مختلفة)
    final twinB = await add(b, bf45, '300', '2026/12/15', 'نفس الكتاب بالجهازين');
    await b.save();

    // الاشتغال على A بنفس الوقت (أحدث من الجاي)
    a.addYear(2024); // سنة هنا بس (بعد ما انسخ)
    await Future<void>.delayed(const Duration(milliseconds: 5));
    final keepLocal = a.docs.firstWhere((d) => d.id == willKeep.id);
    await a.updateDoc(keepLocal, subject: 'تعديل هنا أحدث');
    keepLocal.approvedAt = DateTime.now().add(const Duration(hours: 1));
    final twinA = await add(a, f45, '300', '2026/12/15', 'نفس الكتاب بالجهازين');
    final onlyHere = await add(a, f47, '400', '2026/12/20', 'كتاب هنا بس');
    expect(twinA.id, isNot(twinB.id));

    final zip = await exportArchiveZip(b);
    final inc = IncomingArchive.fromZipFile(pack(zip));
    final diff = planMerge(a, inc.db);

    // السنوات
    expect(find(diff, 'سنة 2026')!.status, DiffStatus.same);
    expect(find(diff, 'سنة 2025')!.status, DiffStatus.add);
    expect(find(diff, 'سنة 2024')!.status, DiffStatus.localOnly);
    // الأقسام
    expect(find(diff, 'قسم «التجهيز»')!.status, DiffStatus.add);
    // الاضابير
    expect(find(diff, 'المخازن')!.status, DiffStatus.add);
    final n46 = find(diff, 'الاجازات الرسمية')!;
    expect(n46.status, DiffStatus.keep);
    expect(n46.notes.join(), contains('اسمها هنا «الإجازات»'));
    final n47 = find(diff, 'الدورات')!;
    expect(n47.status, DiffStatus.keep);
    expect(n47.notes.join(), contains('هنا في قسم «التدريب»'));
    // الوثائق
    expect(find(diff, '${DocKind.incoming.label} ${rtlNumber('100')}')!.status, DiffStatus.same);
    final up = find(diff, rtlNumber('101'))!;
    expect(up.status, DiffStatus.update);
    expect(up.notes.join('\n'), contains('الموضوع: «موضوع قديم» ← «موضوع جديد من الجهاز الثاني»'));
    final kp = find(diff, rtlNumber('102'))!;
    expect(kp.status, DiffStatus.keep);
    expect(kp.notes.first, contains('الموجودة هنا أحدث'));
    final del = find(diff, rtlNumber('103'))!;
    expect(del.status, DiffStatus.update);
    expect(del.notes.join(), contains('محذوفة'));
    expect(find(diff, rtlNumber('200'))!.status, DiffStatus.add);
    final twin = find(diff, rtlNumber('300'))!;
    expect(twin.status, isNot(DiffStatus.add), reason: 'نفس الكتاب ما ينحسب جديد');
    expect(twin.notes.join(), contains('الكتاب نفسه كُتب في الجهازين'));
    expect(find(diff, rtlNumber('400'))!.status, DiffStatus.localOnly);
    expect(diff.count('doc', DiffStatus.add), 1);
    expect(diff.count('doc', DiffStatus.localOnly), 1);
    expect(diff.identical, isFalse);

    // الدمج: نفس الي بالمقارنة
    final before = {for (final d in a.docs) d.id: (d.subject, d.isDeleted, d.folderId)};
    final rep = await mergeArchiveZip(a, zip);
    expect(rep.docs, diff.count('doc', DiffStatus.add));
    expect(rep.updated, diff.count('doc', DiffStatus.update));
    expect(a.docs.firstWhere((d) => d.id == same.id).subject, 'كتاب مطابق');
    expect(a.docs.firstWhere((d) => d.id == willUpdate.id).subject, 'موضوع جديد من الجهاز الثاني');
    expect(a.docs.firstWhere((d) => d.id == willKeep.id).subject, 'تعديل هنا أحدث', reason: 'الموجود الأحدث يبقى');
    expect(a.docs.firstWhere((d) => d.id == willDelete.id).isDeleted, isTrue);
    expect(a.docs.where((d) => d.id == added.id), hasLength(1));
    expect(a.docs.where((d) => numberKey(d.number) == '300' && !d.isDeleted), hasLength(1), reason: 'ما تكرر');
    expect(a.docs.firstWhere((d) => d.id == onlyHere.id).isDeleted, isFalse, reason: 'الي هنا بس يبقى');
    expect(f46.name, 'الإجازات', reason: 'اسم الاضبارة هنا يبقى');
    expect(a.sectionOf(f47).name, 'التدريب', reason: 'الاضبارة تبقى بقسمها');
    expect(a.years.map((y) => y.year).toSet(), {2024, 2025, 2026});
    expect(before.length, 6);

    // دمج ثاني بنفس الحزمة: المقارنة تقول ماكو جديد، والدمج ما يغيّر
    final again = planMerge(a, inc.db);
    expect(again.count('doc', DiffStatus.add), 0);
    expect(again.count('doc', DiffStatus.update), 0);
    final rep2 = await mergeArchiveZip(a, zip);
    expect((rep2.docs, rep2.updated, rep2.folders, rep2.sections, rep2.years), (0, 0, 0, 0, 0));
  });

  test('الأرشيفين نفس الشي: «مطابقين» وماكو شي يتغير', () async {
    final a = await store('A');
    final f = a.addFolder(a.addSection(a.addYear(2026).id, 'الإدارة').id, 'التعاميم', '45/2');
    await add(a, f, '1', '2026/12/01', 'س');
    await a.save();
    final b = await store('B');
    await mergeArchiveZip(b, await exportArchiveZip(a));
    final d = planMerge(a, IncomingArchive.fromZipFile(pack(await exportArchiveZip(b))).db);
    expect(d.identical, isTrue);
  });

  test('جهاز جديد فارغ: كل شي ينتقل — الوثائق والصور والمرجع ونماذج سجل الكتب ورموز الوحدة والتعلم', () async {
    final a = await store('A');
    final f = a.addFolder(a.addSection(a.addYear(2026).id, 'الإدارة').id, 'التعاميم', '45/2');
    final page = File('${tmp.path}/p.jpg')..writeAsBytesSync([1, 2, 3, 4, 5]);
    final img = await a.addDoc(f, DocKind.incoming, [page], number: '9', date: '2026/12/01', subject: 'بصورة', unit: 'و');
    a.approve(img);
    await add(a, f, '10', '2026/12/02', 'بالكتابة');
    setFolderRefs(a, 'الإدارة', [FolderRef('التعاميم', '45/2'), FolderRef('الإجازات', '45/3')]);
    a.ownCodes = ['ف ت١', 'الفوج'];
    a.extra['bookTemplates'] = {
      'incoming': {'file': 'نماذج/سجل أرقام الكتب/وارد.xlsx', 'cols': {}, 'headerRow': 0, 'firstRow': 1},
    };
    File('${a.root.path}/نماذج/سجل أرقام الكتب/وارد.xlsx')
      ..createSync(recursive: true)
      ..writeAsBytesSync([9, 9, 9]);
    a.extra['aiFixes'] = [
      {'k': 'incoming', 'f': 'unit', 'r': 'غلط', 'v': 'صح'},
    ];
    a.extra['vocab'] = ['التعاميم', 'الإجازات'];
    a.extra['wordFix'] = {'الاجازه': 'الإجازة'};
    await a.save();

    final zip = await exportArchiveZip(a);
    expect(await verifyPackage(pack(zip), a), isNull, reason: 'الحزمة كاملة');
    final inc = IncomingArchive.fromZipFile(pack(zip));
    expect((inc.years, inc.sections, inc.folders, inc.docs), (1, 1, 1, 2));

    final b = await store('new_device');
    await mergeArchiveZip(b, zip);
    await b.save();
    final again = await ArchiveStore.open(b.root);
    expect(again.docs.where((d) => !d.isDeleted).length, 2);
    final bImg = again.docs.firstWhere((d) => d.number == '9');
    expect(await again.pageBytes(bImg.pages.single), [1, 2, 3, 4, 5], reason: 'الصورة انتقلت');
    expect(bImg.pages.single, contains('كتب مصورة'), reason: 'داخل zip الكتب المصورة بالجهاز الجديد');
    expect(bImg.status, DocStatus.approved);
    expect(folderRefsFor(again, 'الإدارة').length, 2, reason: 'مرجع الأضابير انتقل');
    expect(again.ownCodes.toSet(), {'ف ت١', 'الفوج'});
    final bt = (again.extra['bookTemplates'] as Map)['incoming'] as Map;
    expect(File('${again.root.path}${Platform.pathSeparator}${bt['file']}').readAsBytesSync(), [9, 9, 9], reason: 'نموذج سجل الكتب وملفه انتقلوا');
    expect((again.extra['aiFixes'] as List).length, 1);
    expect((again.extra['vocab'] as List).toSet(), {'التعاميم', 'الإجازات'});
    expect((again.extra['wordFix'] as Map)['الاجازه'], 'الإجازة');
  });

  test('دمج المرجع: الناقص (برقمه) ينضاف للقسم، والموجود يبقى باسمه هنا', () async {
    final a = await store('A');
    setFolderRefs(a, 'الإدارة', [FolderRef('التعاميم هنا', '45/2')]);
    await a.save();
    final b = await store('B');
    setFolderRefs(b, 'الادارة', [FolderRef('التعاميم هناك', '45/2'), FolderRef('الإجازات', '45/3')]);
    await b.save();
    await mergeArchiveZip(a, await exportArchiveZip(b));
    expect([for (final r in folderRefsFor(a, 'الإدارة')) (r.name, r.number)], [('التعاميم هنا', '45/2'), ('الإجازات', '45/3')]);
  });

  test('فحص الحزمة: الناقصة أو التالفة أو مو حزمة نيكسا ترفض بسبب واضح', () async {
    final a = await store('A');
    final f = a.addFolder(a.addSection(a.addYear(2026).id, 'الإدارة').id, 'التعاميم', '45/2');
    await add(a, f, '1', '2026/12/01', 'س');
    await a.save();
    final zip = await exportArchiveZip(a);
    expect(await verifyPackage(pack(zip), a), isNull);
    // ناقصة ملف
    final z = ZipDecoder().decodeBytes(zip);
    final cut = Archive();
    for (final e in z.files.skip(1)) {
      if (e.isFile) cut.add(ArchiveFile.bytes(e.name, e.readBytes()!));
    }
    final hasDb = cut.files.any((e) => e.name == '.nexa_archive/archive.json');
    final r = await verifyPackage(pack(ZipEncoder().encodeBytes(cut)), a);
    expect(r, isNotNull);
    expect(r, hasDb ? contains('غير مكتملة') : contains('ليس حزمة'));
    expect(() => IncomingArchive.fromZipFile(pack(utf8.encode('مو zip'))), throwsA(isA<FormatException>()));
    final other = Archive()..add(ArchiveFile.string('a.txt', 'x'));
    expect(() => IncomingArchive.fromZipFile(pack(ZipEncoder().encodeBytes(other))), throwsA(isA<FormatException>().having((e) => e.message, 'm', contains('ليس حزمة'))));
  });

  test('مجلد منسوخ من نظام ثاني (الفواصل مختلفة): الصور والنماذج تنفتح بمسارات هذا الجهاز', () async {
    final a = await store('A');
    final f = a.addFolder(a.addSection(a.addYear(2026).id, 'الإدارة').id, 'التعاميم', '45/2');
    final page = File('${tmp.path}/p.jpg')..writeAsBytesSync([7, 7, 7]);
    final d = await a.addDoc(f, DocKind.incoming, [page, page], number: '5', date: '2026/12/01', subject: 'س', unit: 'و');
    a.approve(d);
    await a.save();
    final rel = d.pages.first;
    expect(rel, endsWith('صنف ج${Platform.pathSeparator}٥${Platform.pathSeparator}٥.jpg'));
    expect(rel.contains(Platform.pathSeparator), isTrue);
    // كأنه انسخ من نظام ثاني: الفواصل الثانية («\\» بدل «/» أو العكس)
    final foreign = rel.replaceAll(Platform.pathSeparator, Platform.pathSeparator == '/' ? '\\' : '/');
    final db = File('${a.root.path}${Platform.pathSeparator}.nexa_archive${Platform.pathSeparator}archive.json');
    final text = db.readAsStringSync();
    expect(text.contains(jsonEncode(rel)), isTrue);
    // (البصمة تنشال: هنا نعدّل الملف بإيدنا كأنه انكتب بجهاز ثاني)
    final j = jsonDecode(text.replaceAll(jsonEncode(rel), jsonEncode(foreign))) as Map<String, dynamic>..remove('check');
    db.writeAsStringSync(jsonEncode(j));
    final back = await ArchiveStore.open(a.root);
    final p = back.docs.single.pages.first;
    expect(p, rel, reason: 'المسار رجع بفاصل هذا الجهاز');
    expect(await back.pageBytes(p), [7, 7, 7]);
  });

  test('نسخ مجلد الأرشيف (كيبل/هارد) + النسخة القديمة + المسح', () async {
    final a = await store('A');
    final f = a.addFolder(a.addSection(a.addYear(2026).id, 'الإدارة').id, 'التعاميم', '45/2');
    await add(a, f, '1', '2026/12/01', 'س');
    await a.save();
    final to = Directory('${tmp.path}/dest/$archiveFolderName');
    final n = await copyArchiveTree(a.root, to);
    expect(n, greaterThan(0));
    expect(await archiveFileCount(to), await archiveFileCount(a.root));
    final opened = await ArchiveStore.open(to);
    expect(opened.docs.single.number, '1');
    expect(File('${a.root.path}/.nexa_archive/archive.json').existsSync(), isTrue, reason: 'الأصل ما يتغير');
    // المكان بيه ملفات: ما ينسخ فوكها
    await expectLater(copyArchiveTree(a.root, to), throwsStateError);
    // التبديل: الموجود ينحفظ نسخة جنبه
    final bak = await backupExisting(to);
    expect(bak, contains('(قديم '));
    expect(Directory(bak).existsSync(), isTrue);
    expect(to.existsSync(), isFalse);
    expect(File('$bak/.nexa_archive/archive.json').existsSync(), isTrue);
    // المسح من الجهاز القديم
    await deleteArchiveTree(a.root);
    expect(a.root.existsSync(), isFalse);
  });
}
