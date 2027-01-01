import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_excel.dart';
import 'package:nexa/core/archive/archive_import_years.dart';
import 'package:nexa/core/archive/archive_index.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_sync.dart';
import 'package:nexa/core/archive/archive_text.dart';
import 'package:nexa/core/archive/folder_refs.dart';
import 'package:nexa/core/tables/table_source.dart';
import 'package:nexa/core/tables/xlsx_builder.dart';

/// إضافة سنين قديمة مشتغلة بالحاسبة (مجلد لكل سنة، إكسل لكل اضبارة، وفهرس السنة). بيانات وهمية.
void main() {
  final sep = Platform.pathSeparator;
  const head = ['التسلسل', 'اسم القسم/الوحدة', 'رقم الوثيقة', 'تاريخ الوثيقة', 'موضوع الوثيقة', 'الملاحظات'];

  test('أسماء ملفات الأضابير: الاسم والرقم من أي شكل', () {
    expect(parseRegisterName('اضبارة الاجازات للمراتب ١-١٩-٢.xlsx'), ('الاجازات للمراتب', '1/19/2'));
    expect(parseRegisterName('-اضبارة التقارير و اللجان الطبية للضباط ١-٢١-١.xlsx'), ('التقارير و اللجان الطبية للضباط', '1/21/1'));
    expect(parseRegisterName('اضبارة العام ١ - ٤٧.xlsx'), ('العام', '1/47'));
    expect(parseRegisterName('اضبار نقل وتعيين المراتب ١-٢-٢.xlsx'), ('نقل وتعيين المراتب', '1/2/2'));
    expect(parseRegisterName('اضبارة الشهداء والمتوفين للمراتب ١ - ٢٧ - ٢.xlsx'), ('الشهداء والمتوفين للمراتب', '1/27/2'));
    expect(parseRegisterName('ملاحظات.xlsx'), isNull);
    expect(yearOfName('ترحيل ٢٠١٦'), 2016);
    expect(cellDate('42005'), '2015/01/01');
    expect(cellDate('٢٠١٥/٣/٥'), '2015/03/05');
    expect(cellDate('5/4/2015'), '2015/04/05');
  });

  test('سنتين من الحاسبة ← نيكسا: الأضابير بأقسامها، الكتب بترتيبها، الفهرس نموذج سنته، والإعادة ما تكرر', () async {
    final tmp = Directory.systemTemp.createTempSync('old_years');
    final src = Directory('${tmp.path}${sep}ترحيل الوثائق من 2015 الى 2016')..createSync();
    final y15 = Directory('${src.path}${sep}ترحيل ٢٠١٥')..createSync();
    final y16 = Directory('${src.path}${sep}ترحيل ٢٠١٦')..createSync();
    File('${y15.path}${sep}اضبارة الاجازات للمراتب ١-١٩-٢.xlsx').writeAsBytesSync(buildXlsx([
      ('سجل', [
        head,
        ['١', 'اللواء التجريبي', '٣٠١', '٢٠١٥/٣/٥', 'كتابنا اجازة أولى', 'واردة'],
        ['٢', 'الفوج الأول', '٤٥', '42005', 'كتابنا اجازة ثانية', ''],
        ['', '', '', '', '', ''],
        ['٣', 'الفوج الأول', '٤٦', '5/4/2015', 'كتابنا اجازة ثالثة', 'صادرة'],
      ])
    ]));
    File('${y15.path}${sep}-اضبارة التقارير ١-٢١-٢.xlsx').writeAsBytesSync(buildXlsx([
      ('سجل', [
        head,
        ['١', 'المستشفى التجريبي', '٧', '٢٠١٥/٦/١', 'كتابنا تقرير', 'وارد'],
      ])
    ]));
    File('${y15.path}$sep~\$temp.xlsx').writeAsBytesSync([1, 2, 3]);
    File('${y15.path}${sep}ملاحظات.xlsx').writeAsBytesSync(buildXlsx([
      ('x', [
        ['a']
      ])
    ]));
    File('${y16.path}${sep}اضبارة العام ١ - ٤٧.xlsx').writeAsBytesSync(buildXlsx([
      ('سجل', [
        head,
        ['١', 'الفوج الأول', '٩', '٢٠١٦/١/٢', 'كتابنا عام', 'صادرة'],
      ])
    ]));
    // فهرس ٢٠١٦ معبّى (بيه اضبارة ما عندها ملف: «المؤتمرات» ١/٤٥)
    final helper = await ArchiveStore.open(Directory('${tmp.path}${sep}h'));
    final hy = helper.addYear(2016);
    final hs = helper.addSection(hy.id, 'س');
    helper.addFolder(hs.id, 'العام', '1/47');
    helper.addFolder(hs.id, 'المؤتمرات', '1/45');
    final idxBytes = (await writeIndex(helper, hy)).first.readAsBytesSync();
    File('${y16.path}${sep}فهرس الأضابير ٢٠١٦.docx').writeAsBytesSync(idxBytes);

    final s = await ArchiveStore.open(Directory('${tmp.path}${sep}الأرشفة والترحيل'));
    s.ownUnit = 'الفوج الأول';
    setFolderRefs(s, 'المراتب', [FolderRef('الاجازات للمراتب', '1/19/2')]);
    final plan = await scanOldYears(src, s);
    expect(plan.map((p) => p.year), [2015, 2016]);
    expect(plan[0].registers.length, 2);
    expect(plan[0].rows, 4);
    expect(plan[0].skipped, ['ملاحظات.xlsx']);
    expect(plan[1].index, isNotNull);
    final (rep, touched) = await importOldYears(s, plan);
    await s.save();
    for (final f in touched) {
      await writeRegisters(s, f);
    }
    for (final y in s.years) {
      await writeIndex(s, y);
    }
    expect(rep.years, 2);
    expect(rep.docs, 5);
    final a15 = s.years.firstWhere((y) => y.year == 2015);
    final ijaza = s.foldersOfYear(a15.id).firstWhere((f) => numberKey(f.number) == numberKey('1/19/2'));
    expect(s.sectionOf(ijaza).name, 'المراتب', reason: 'قسمها من المرجع');
    final rpt = s.foldersOfYear(a15.id).firstWhere((f) => numberKey(f.number) == numberKey('1/21/2'));
    expect(s.sectionOf(rpt).name, 'أضابير أخرى', reason: 'مو بالمرجع');
    expect(rpt.name, 'التقارير');
    final docs = s.approvedOf(ijaza);
    expect([for (final d in docs) d.subject], ['كتابنا اجازة أولى', 'كتابنا اجازة ثانية', 'كتابنا اجازة ثالثة'], reason: 'نفس الترتيب');
    expect([for (final d in docs) d.kind], [DocKind.incoming, DocKind.outgoing, DocKind.outgoing], reason: 'وارد/صادر من الملاحظات، والفارغ من الجهة');
    expect([for (final d in docs) d.date], ['2015/03/05', '2015/01/01', '2015/04/05']);
    expect(westernDigits(docs.first.number), '301');
    expect(docs.every((d) => d.pages.isEmpty), isTrue);
    final a16 = s.years.firstWhere((y) => y.year == 2016);
    expect({for (final f in s.foldersOfYear(a16.id)) numberKey(f.number)}, {numberKey('1/47'), numberKey('1/45')}, reason: 'المؤتمرات من الفهرس');
    expect(indexTemplates(s).containsKey('y2016'), isTrue, reason: 'فهرس ٢٠١٦ صار نموذج سنته');
    for (final sec in s.sectionsOf(a16.id)) {
      expect(File('${s.root.path}$sep${sectionIndexPath(a16, sec)}').existsSync(), isTrue, reason: 'فهرس قسم ${sec.name} بمجلده');
    }
    expect(File('${s.root.path}$sep${indexPath(a16)}').existsSync(), isFalse, reason: 'ماكو فهرس بمجلد السنة');
    // سجل الإجازات انكتب بالمكان الصحيح وبيه الثلاث كتب
    final reg = File('${s.root.path}$sep${registerPath(s, ijaza)}');
    expect(reg.existsSync(), isTrue);
    final rows = [for (final sh in loadTableFile('r.xlsx', reg.readAsBytesSync()).sheets) for (final r in sh.rows) r.join(' | ')].where((r) => r.contains('كتابنا')).toList();
    expect(rows.length, 3);
    // الأصل ما تغيّر
    expect(File('${y15.path}${sep}اضبارة الاجازات للمراتب ١-١٩-٢.xlsx').existsSync(), isTrue);
    // الإعادة ما تكرر
    final (rep2, _) = await importOldYears(s, await scanOldYears(src, s));
    expect(rep2.docs, 0);
    expect(rep2.folders, 0);
    expect(rep2.dupes, 5);
    expect(s.docs.length, 5);
    // كتاب جديد بعدين ينكتب ورا القديم بنفس الاضبارة
    final n = await s.addDoc(ijaza, DocKind.incoming, const [], number: '500', date: '2015/12/01', subject: 'كتابنا جديد', unit: 'جهة');
    s.approve(n);
    expect(s.approvedOf(ijaza).last.subject, 'كتابنا جديد');
    await s.save();
    // ويبقى بعد الفتح من جديد
    final again = await ArchiveStore.open(s.root);
    expect(again.docs.length, 6);
  });

  test('السنين القديمة كلها صادرة: اسم الوحدة يبقى مثل ما مكتوب، والصادر الجديد بسنتها يمشي على اسمها، ونوع الصادر بالملاحظات', () async {
    final tmp = Directory.systemTemp.createTempSync('old_out');
    final y15 = Directory('${tmp.path}${sep}ترحيل ٢٠١٥')..createSync();
    File('${y15.path}${sep}اضبارة النقل ١-٢-٢.xlsx').writeAsBytesSync(buildXlsx([
      ('سجل', [
        head,
        ['١', 'الفوج القديم التجريبي', '١٠', '٢٠١٥/٢/١', 'كتابنا أ', ''],
        ['٢', 'الفوج القديم التجريبي', '١١', '٢٠١٥/٢/٢', 'كتابنا ب', 'سري'],
        ['٣', 'الفوج القديم التجريبي  ل', '١١', '٢٠١٥/٢/٣', 'كتابنا ج', ''],
      ])
    ]));
    final s = await ArchiveStore.open(Directory('${tmp.path}${sep}الأرشفة والترحيل'));
    s.ownUnit = 'الفوج الحالي';
    final (rep, touched) = await importOldYears(s, await scanOldYears(y15, s), kind: DocKind.outgoing);
    expect(rep.docs, 3);
    expect(s.docs.every((d) => d.kind == DocKind.outgoing), isTrue, reason: 'كلها صادرة');
    expect([for (final d in s.docs) d.unit], ['الفوج القديم التجريبي', 'الفوج القديم التجريبي', 'الفوج القديم التجريبي ل'], reason: 'الاسم مثل ما مكتوب');
    expect(s.ownUnit, 'الفوج الحالي', reason: 'اسم الوحدة الحالي ما يتغير');
    expect(s.units, isEmpty, reason: 'ما ينضاف للمرجع كجهة');
    expect(s.yearUnits['2015'], 'الفوج القديم التجريبي');
    expect(s.docs[1].series, 'سري', reason: 'من الملاحظات');
    expect(s.duplicatesOf(s.docs[2]), isEmpty, reason: 'القديم المعتمد بنفس الرقم ما ينبّه بينه');
    final f = touched.single;
    // صادر جديد بسنة ٢٠١٥ ← اسم وحدة ٢٠١٥، وبسنة ثانية ← الاسم الحالي
    final n = await s.addDoc(f, DocKind.outgoing, const [], number: '10', date: '2015/12/01', subject: 'كتابنا جديد');
    expect(n.unit, 'الفوج القديم التجريبي');
    final g = s.addFolder(s.addSection(s.addYear(2026).id, 'الإدارة').id, 'العام', '1/47');
    expect((await s.addDoc(g, DocKind.outgoing, const [], number: '1')).unit, 'الفوج الحالي');
    expect(unitLineOf(s, [f]), startsWith('الفوج القديم التجريبي'));
    // نفس رقم صادر قديم ← تنبيه، يختار «رسالة» ← ينكتب بالملاحظات، والعادي فارغ
    expect(s.duplicatesOf(n).map((h) => h.doc), [s.docs[0]]);
    expect(ArchiveStore.outgoingSeries, contains('رسالة'));
    s.setSeries(n, 'رسالة');
    expect(s.duplicatesOf(n), isEmpty);
    expect(fieldValue(s, n, 'kind', 1), 'رسالة');
    expect(fieldValue(s, s.docs[0], 'kind', 1), '', reason: 'العادي ما ينكتب شي');
    // الوارد: نفس الرقم من جهة ثانية (حتى بنفس التاريخ) ما ينبّه، ومن نفس الجهة ينبّه
    final i1 = await s.addDoc(f, DocKind.incoming, const [], number: '7', date: '2015/05/05', subject: 'و', unit: 'جهة أ');
    final i2 = await s.addDoc(f, DocKind.incoming, const [], number: '7', date: '2015/05/05', subject: 'و', unit: 'جهة ب');
    final i3 = await s.addDoc(f, DocKind.incoming, const [], number: '7', date: '2015/06/01', subject: 'ي', unit: 'جهة أ');
    expect(s.duplicatesOf(i2), isEmpty);
    expect(s.duplicatesOf(i3).map((h) => h.doc), [i1]);
    // تعديل اسم وحدة السنة: صادرها بالاسم القديم يتحدّث
    expect(s.setYearUnit(2015, 'الفوج القديم المصحح'), 3);
    await s.save();
    final again = await ArchiveStore.open(s.root);
    expect(again.yearUnits['2015'], 'الفوج القديم المصحح');
  });

  test('السجل: اسمه بأرقام عربية مثل ملفاتنا، وورقته من اليمين لليسار', () async {
    final tmp = Directory.systemTemp.createTempSync('rtl_reg');
    final s = await ArchiveStore.open(Directory('${tmp.path}${sep}الأرشفة والترحيل'));
    final f = s.addFolder(s.addSection(s.addYear(2016).id, 'الإدارة').id, 'اعادة الخدمة للمراتب', '1/5/2');
    final d = await s.addDoc(f, DocKind.outgoing, const [], number: '5', date: '2016/01/01', subject: 'كتابنا', unit: 'و');
    s.approve(d);
    final file = await writeRegister(s, f);
    expect(file.uri.pathSegments.last, 'اضبارة اعادة الخدمة للمراتب ١-٥-٢.xlsx');
    final z = ZipDecoder().decodeBytes(file.readAsBytesSync());
    for (final e in z.files.where((e) => e.name.startsWith('xl/worksheets/') && e.name.endsWith('.xml'))) {
      expect(utf8.decode(e.content as List<int>), contains('rightToLeft="1"'));
    }
    // ورقة من اليسار تنقلب لليمين
    final ltr = buildXlsx([
      ('x', [
        ['a']
      ])
    ], rtl: false);
    final fixed = ZipDecoder().decodeBytes(xlsxRightToLeft(ltr));
    final sheet = utf8.decode(fixed.files.firstWhere((e) => e.name.startsWith('xl/worksheets/')).content as List<int>);
    expect(RegExp('rightToLeft').allMatches(sheet).length, 1);
    expect(sheet, contains('rightToLeft="1"'));
  });

  test('أشكال أسماء الملفات اليدوية وعلامات الاتجاه المخفية', () {
    expect(parseRegisterName('\u200f\u200f\u200f\u200fاضبار  نقل وتعيين المراتب 1-2-2.xls'), ('نقل وتعيين المراتب', '1/2/2'));
    expect(parseRegisterName('اضبارة  الترقية والعلاوات 1-12-2-.xls'), ('الترقية والعلاوات', '1/12/2'));
    expect(parseRegisterName('اضبارة الطلبات والتاييدات 1-26- -2.xls'), ('الطلبات والتاييدات', '1/26/2'));
    expect(parseRegisterName('اضبارة الشهداء والمتوفين للمراتب 1-27-2 (2).xls'), ('الشهداء والمتوفين للمراتب', '1/27/2'));
    expect(parseRegisterName('اضبارة الجرحى والمصابين للمراتب1-29-2 -.xls'), ('الجرحى والمصابين للمراتب', '1/29/2'));
    expect(parseRegisterName('اضبارة الشهداء 1 - 27 - 2.xls'), ('الشهداء', '1/27/2'));
    expect(parseRegisterName('اضبارة تبديل الصنف للضباط1-15  -1.xls'), ('تبديل الصنف للضباط', '1/15/1'));
    expect(parseRegisterName('اضبارة نقل وتعيين الضباط 1- 2- -1.xls'), ('نقل وتعيين الضباط', '1/2/1'));
    expect(parseRegisterName('اضبارةالاجازات للضباط 1-19-1.xls'), ('الاجازات للضباط', '1/19/1'));
    expect(parseRegisterName('الطلبات و التاييددات 1-26-2.xls'), ('الطلبات و التاييددات', '1/26/2'));
    expect(parseRegisterName('اضبارة العام 1- 47.xls'), ('العام', '1/47'));
    expect(parseRegisterName('اضبارة قبول المباشرات 1-5-10.xls'), ('قبول المباشرات', '1/5/10'));
    expect(yearOfName(cleanName('\u200f\u200f\u200f\u200fترحيل 2017')), 2017);
  });

  test('مجلد بسنين وبكل سنة مجلد قسم: القسم من مجلده، وحدتي القديمة صادرة والجهات الثانية واردة، المنسوخ من سنة ثانية والمكرر بأكثر من اضبارة ما ينضاف', () async {
    final tmp = Directory.systemTemp.createTempSync('old_sec');
    final root = Directory('${tmp.path}${sep}ترحيل وثائق من 2015-2019')..createSync();
    final s17 = Directory('${root.path}$sep\u200f\u200fترحيل 2017${sep}الادارة')..createSync(recursive: true);
    final s18 = Directory('${root.path}$sep\u200f\u200f\u200f\u200fترحيل 2018${sep}الادارة')..createSync(recursive: true);
    const old = 'الفوج القديم التجريبي لواء التجربة';
    const brig = 'جهة تجريبية ثانية';
    File('${s17.path}$sep\u200f\u200fاضبارة نقل وتعيين المراتب  1- 2- 2.xlsx').writeAsBytesSync(buildXlsx([
      ('سجل', [
        head,
        ['١', old, '10', '2017/01/05', 'كتابنا أ', ''],
        ['٢', brig, '46', '2017/01/07', 'كتاب تجريبي مكرر', ''],
        ['٣', '$old ', '11', '2017/02/01', 'كتابنا ب', ''],
      ])
    ]));
    File('${s17.path}${sep}اضبارة الجرحى والمصابين للمراتب 1-29-2.xlsx').writeAsBytesSync(buildXlsx([
      ('سجل', [
        head,
        ['١', brig, '46', '2017/01/07', 'كتاب تجريبي مكرر', ''],
        ['٢', old, '12', '2017/03/01', 'كتابنا ج', ''],
      ])
    ]));
    File('${s18.path}${sep}اضبارة نقل وتعيين المراتب  1- 2- 2.xlsx').writeAsBytesSync(buildXlsx([
      ('سجل', [
        head,
        ['١', old, '10', '2017/01/05', 'كتابنا أ', ''],
        ['٢', old, '5', '2018/01/09', 'كتابنا ٢٠١٨', ''],
      ])
    ]));
    final s = await ArchiveStore.open(Directory('${tmp.path}${sep}الأرشفة والترحيل'));
    s.ownUnit = 'الفوج الحالي التجريبي';
    final plan = await scanOldYears(root, s);
    expect(plan.map((p) => p.year), [2017, 2018]);
    expect(plan[0].registers.map((r) => r.section).toSet(), {'الادارة'});
    expect(plan[1].otherYearRows, 1);
    final own = suggestOwn(s, unitsOf(plan));
    expect(own, {old}, reason: 'الأكثر وأشكاله، مو اللواء');
    final (rep, _) = await importOldYears(s, plan, ownUnits: own, onlyOwnYear: true, firstFolderOnly: true);
    final y17 = s.years.firstWhere((y) => y.year == 2017), y18 = s.years.firstWhere((y) => y.year == 2018);
    expect(s.sectionsOf(y17.id).map((x) => x.name), ['الادارة']);
    final docs17 = s.docs.where((d) => s.yearOf(s.sectionOf(s.folderOf(d))).id == y17.id).toList();
    expect(docs17.length, 4, reason: 'كتاب ٤٦ بأول اضبارة بس');
    final k46 = docs17.where((d) => westernDigits(d.number) == '46').single;
    expect(numberKey(s.folderOf(k46).number), numberKey('1/2/2'), reason: 'أول اضبارة بالرقم');
    expect(k46.kind, DocKind.incoming, reason: 'من جهة ثانية');
    expect(k46.unit, brig);
    expect(docs17.where((d) => d.unit == old).every((d) => d.kind == DocKind.outgoing), isTrue);
    final docs18 = s.docs.where((d) => s.yearOf(s.sectionOf(s.folderOf(d))).id == y18.id).toList();
    expect(docs18.map((d) => d.subject), ['كتابنا ٢٠١٨'], reason: 'المنسوخ من ٢٠١٧ ما انضاف');
    expect(s.ownUnit, 'الفوج الحالي التجريبي', reason: 'اسم وحدتي الحالي ثابت');
    expect(s.ownCodes, isEmpty, reason: 'اسم ذاك الوقت مو رمز لوحدتي الحالية');
    expect(s.yearUnits['2017'], old);
    expect(s.units.map((u) => u.name), [brig], reason: 'الجهة الواردة للمرجع');
    expect(rep.notes.join(' '), contains('إلى أول إضبارة'));
    // الإعادة: ما يتكرر ولا ينضاف كتاب ٤٦ للاضبارة الثانية
    final (rep2, _) = await importOldYears(s, await scanOldYears(root, s), ownUnits: own, onlyOwnYear: true, firstFolderOnly: true);
    expect(rep2.docs, 0);
  });

  test('السنة القديمة على جهاز آخر: قسمها وشكل سجلها وأصله وملاحظاتها معها، وإخراجها من القديمة ينتقل بالأحدث', () async {
    final tmp = Directory.systemTemp.createTempSync('old_sync');
    final y15 = Directory('${tmp.path}${sep}ترحيل ٢٠١٥')..createSync();
    final file = File('${y15.path}${sep}اضبارة النقل ١-٢.xlsx')
      ..writeAsBytesSync(buildXlsx([
        ('سجل', [
          [...head, 'المرفقات'],
          ['١', 'جهة تجريبية', '١٠', '٢٠١٥/٢/١', 'كتابنا أ', 'مع قرص', '4'],
        ])
      ]));
    final a = await ArchiveStore.open(Directory('${tmp.path}${sep}a')), b = await ArchiveStore.open(Directory('${tmp.path}${sep}b'));
    a.ownUnit = 'الفوج';
    final (_, touched) = await importOldYears(a, await scanOldYears(y15, a), oldYears: true);
    await a.save();
    final f = touched.single;
    expect(f.template.keep, isNotEmpty);
    await mergeArchivePackage(b, await exportArchiveFile(a), sync: true);
    await b.save();
    expect(oldYearIds(b), {b.years.single.id});
    final g = b.folders.single, d = b.docs.single;
    expect((g.template.keep, File('${b.root.path}$sep${g.template.file}').readAsBytesSync().length), (f.template.keep, file.lengthSync()));
    expect(originalsOf(b, g).single.readAsBytesSync(), file.readAsBytesSync());
    expect(d.cells.values.toSet(), {'مع قرص', '4'});
    final rows = loadTableFile('r.xlsx', (await writeRegister(b, g)).readAsBytesSync()).sheets.first.rows;
    expect(rows[1].sublist(4), ['كتابنا أ', 'مع قرص', '4']);
    setOldYear(b, b.years.single, false);
    await b.save();
    await mergeArchivePackage(a, await exportArchiveFile(b), sync: true);
    expect(oldYearIds(a), isEmpty);
    tmp.deleteSync(recursive: true);
  });
}
