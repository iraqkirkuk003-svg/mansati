import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_excel.dart';
import 'package:nexa/core/archive/archive_index.dart';
import 'package:nexa/core/archive/archive_learn.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_sync.dart';
import 'package:nexa/core/archive/archive_text.dart';
import 'package:nexa/core/archive/reader.dart';
import 'package:nexa/core/ooxml/package.dart' show descendantsNamed;
import 'package:nexa/core/tables/docx_builder.dart';
import 'package:nexa/core/tables/table_source.dart';
import 'package:nexa/core/tables/xlsx_builder.dart';
import 'package:xml/xml.dart';
import 'helpers/photo_dirs.dart';

/// قسم الأرشفة والترحيل: السنة والأقسام والاضبارات، الوثائق الصادرة والواردة بنفس الاضبارة،
/// التسلسل بعد الحذف، منع الخلط بين الاضبارات، التكرار، المرجع، وسجل الإكسل.
void main() {
  late Directory root;
  late File page1, page2;

  setUp(() {
    root = Directory.systemTemp.createTempSync('archive');
    page1 = File('${root.parent.path}/p1_${DateTime.now().microsecondsSinceEpoch}.jpg')..writeAsBytesSync([1, 2, 3]);
    page2 = File('${root.parent.path}/p2_${DateTime.now().microsecondsSinceEpoch}.jpg')..writeAsBytesSync([4, 5]);
  });

  test('العدد من اليمين: «٤٥/٢» يبقى بترتيب الورقة، ورقم الوثيقة بعد الشرطات', () {
    final r = splitIssueNumber('العدد/ ٤٥/٢/ -------/٨١٢');
    expect(r.fileRef, '٤٥/٢');
    expect(r.docNumber, '٨١٢');
    expect(rtlNumber('٤٥/٢'), '٤٥\u200F/\u200F٢');
    expect(plainNumber(rtlNumber('٤٥/٢')), '٤٥/٢');
    expect(numberKey('٤٥ / ٢'), numberKey('45/2'));
    // أرقام اضابير بعدد أجزاء مختلف: الي يطابق اضبارة موجودة يغلب
    final s3 = splitIssueNumber('العدد/ ١/٢/٢/ ----/٤٧٩٩', folders: ['1/1', '1/2/2', '1/47']);
    expect(s3.fileRef, '1/2/2');
    expect(s3.docNumber, '٤٧٩٩');
    expect(splitIssueNumber('١/٤٧/٩٠', folders: ['1/2/2', '1/47']).fileRef, '1/47');
    expect(matchFolderNumber('٢/٤٥', ['1/2', '45/2']), '45/2', reason: 'المعكوس يطابق إذا بلا لبس');
    expect(matchFolderNumber('٢/٢/١', ['1/2/2']), isNull, reason: 'استخبارات (2) مو إدارة (1)');
    expect(matchFolderNumber('1/2', ['2/1', '1/2']), '1/2', reason: 'المطابق بالضبط يغلب');
    expect(matchFolderNumber('٩/٩', ['1/2/2']), isNull);
  });

  test('التاريخ الموحد من أي شكل', () {
    expect(normalizeDate('٢٠٢٦/١٢/٢٢'), '2026/12/22');
    expect(normalizeDate('22/12/2026'), '2026/12/22');
    expect(normalizeDate('2026-1-5'), '2026/01/05');
    expect(normalizeDate('٢٢/١٣/٢٠٢٦'), '', reason: 'شهر غلط: ما يخمن');
    expect(normalizeDate('١٢/٢٢'), '');
  });

  test('الهيكل: السنة ← القسم ← الاضبارة، ورقم الاضبارة ما يتكرر بنفس السنة', () async {
    final s = await ArchiveStore.open(root);
    final y = s.addYear(2026);
    final sec = s.addSection(y.id, 'الادارة');
    final f = s.addFolder(sec.id, 'تعاميم', '٤٥/٢');
    expect(() => s.addFolder(sec.id, 'غيرها', '45/2'), throwsStateError, reason: 'نفس الرقم بأرقام إنجليزية');
    expect(() => s.addSection(y.id, 'الادارة'), throwsStateError);
    // سنة ثانية مستقلة: نفس الرقم مسموح
    final y2 = s.addYear(2027);
    final f2 = s.addFolder(s.addSection(y2.id, 'الادارة').id, 'تعاميم', '٤٥/٢');
    expect(s.folderByNumber(y.id, '45/2'), f);
    expect(s.folderByNumber(y2.id, '٤٥/٢'), f2);
    expect(s.folderByNumber(y.id, '٤٥/٧'), isNull, reason: 'بالرقم بالضبط مو بالتشابه');
    expect(s.folderPath(f), '2026${Platform.pathSeparator}الادارة${Platform.pathSeparator}تعاميم - ٤٥-٢');
    await s.save();
    final again = await ArchiveStore.open(root);
    expect(again.folders.length, 2);
    expect(again.describe(again.folders.first), contains('2026'));
  });

  test('الوثائق: صادرة وواردة بنفس الاضبارة، الصادرة تاخذ اسم الوحدة من المرجع، والاعتماد صريح', () async {
    final s = await ArchiveStore.open(root);
    s.ownUnit = 'وحدة الاختبار الأولى';
    final f = s.addFolder(s.addSection(s.addYear(2026).id, 'الادارة').id, 'تعاميم', '٤٥/٢');
    final out = await s.addDoc(f, DocKind.outgoing, [page1, page2], number: '٨١٢', date: '2026/12/22', subject: 'تعميم اداري');
    expect(out.unit, 'وحدة الاختبار الأولى');
    expect(out.pages.length, 2);
    final sep = Platform.pathSeparator;
    // الجديدة (لحد الاعتماد) بمجلد نيكسا المخفي، مو داخل الاضبارة
    for (final p in out.pages) {
      expect(p, startsWith('${s.pendingDir}$sep'));
      expect(await s.pageExists(p), isTrue);
    }
    expect(page1.existsSync(), isTrue, reason: 'الأصل ما يتغير');
    final inc = await s.addDoc(f, DocKind.incoming, [page1], number: '٥٣٠', subject: 'طلب', unit: 'دائرة الخدمات', doubts: {'date'});
    final same = await s.addDoc(f, DocKind.incoming, [page2], number: '٨١٢', subject: 'رد', unit: 'دائرة الخدمات', date: '2026/12/21');
    final a1 = await s.addDoc(f, DocKind.outgoing, [page1], number: '٩٩٠', subject: 'أ', date: '2026/12/20', unit: 'و');
    final a2 = await s.addDoc(f, DocKind.outgoing, [page2], number: '٩٩٠', subject: 'ب', date: '2026/12/20', unit: 'و');
    expect(s.seqOf(out), 0, reason: 'ما معتمدة بعد');
    expect(() => s.approve(inc), throwsStateError, reason: 'التاريخ ناقص');
    await s.updateDoc(inc, date: '2026/12/20');
    for (final d in [out, inc, same, a1, a2]) {
      s.approve(d);
    }
    await s.save();
    expect(s.seqOf(out), 1);
    expect(s.seqOf(inc), 2);
    // المعتمدة داخل مجلد نوعها وصنفها بالاضبارة (مجلد عادي مو zip)
    final outZip = '${s.folderPath(f)}${sep}كتب مصورة صادرة صنف ج';
    final inZip = '${s.folderPath(f)}${sep}كتب مصورة واردة صنف ج';
    expect(out.pages, ['$outZip$sep٨١٢$sep٨١٢.jpg', '$outZip$sep٨١٢$sep١.jpg'], reason: 'ويه مرفق: مجلد باسم رقم الأصل');
    expect(inc.pages, ['$inZip$sep٥٣٠.jpg'], reason: 'بدون مرفق: ملف باسم رقمه');
    expect(same.pages, ['$inZip$sep٨١٢.jpg'], reason: 'الوارد بنفس رقم الصادر: كل واحد بمجلد نوعه');
    expect(a1.pages.single, '$outZip$sep٩٩٠.jpg');
    expect(a2.pages.single, '$outZip$sep٩٩٠ (2).jpg', reason: 'نفس الرقم ونفس النوع: الثاني «(2)»');
    expect(await s.pageBytes(out.pages[0]), [1, 2, 3]);
    expect(await s.pageBytes(out.pages[1]), [4, 5]);
    expect(await s.pageBytes(same.pages.single), [4, 5]);
    // الجديدة القديمة انشالت بعد ما انحفظت بمجلد الكتب
    final pend = Directory('${root.path}$sep${s.pendingDir}');
    expect(!pend.existsSync() || pend.listSync(recursive: true).whereType<File>().isEmpty, isTrue);
    // داخل مجلد الاضبارة: مجلدين الكتب المصورة بس (ماكو صور مفتوحة ولا zip)
    final inside = [for (final e in Directory('${root.path}$sep${s.folderPath(f)}').listSync()) e.uri.pathSegments.where((x) => x.isNotEmpty).last];
    expect(inside.toSet(), {'كتب مصورة صادرة صنف ج', 'كتب مصورة واردة صنف ج'});
    // مجلد الكتب الفارغ (الكتب انتقلت) يبقى؛ مجلد مرفقات فارغ داخله ينشال
    final emptyAtt = Directory('${root.path}$sep$outZip$sep٧٠٠')..createSync(recursive: true);
    expect(await s.removeEmptyDocDirs(), 1);
    expect(emptyAtt.existsSync(), isFalse);
    expect(Directory('${root.path}$sep$inZip').existsSync(), isTrue);
    // مجلد فارغ بقايا كتاب داخل الاضبارة ينشال، ومجلد الاضبارة يبقى
    final junk = Directory('${root.path}$sep${s.folderPath(f)}$sep٢٩٠٠ (واردة)')..createSync(recursive: true);
    expect(await s.removeEmptyDocDirs(), 1);
    expect(junk.existsSync(), isFalse);
    expect(Directory('${root.path}$sep${s.folderPath(f)}').existsSync(), isTrue);
  });

  test('التسلسل يتعاد بعد الحذف، وسلة المحذوفات 30 يوم مع الاسترجاع', () async {
    final s = await ArchiveStore.open(root);
    final f = s.addFolder(s.addSection(s.addYear(2026).id, 'الادارة').id, 'تعاميم', '٤٥/٢');
    final list = <ArchiveDoc>[];
    for (var i = 1; i <= 4; i++) {
      final d = await s.addDoc(f, DocKind.outgoing, [page1], number: '$i', date: '2026/12/0$i', subject: 'موضوع $i', unit: 'و');
      s.approve(d);
      list.add(d);
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    s.trash(list[1]);
    expect([for (final d in s.approvedOf(f)) s.seqOf(d)], [1, 2, 3]);
    expect(s.seqOf(list[2]), 2);
    expect(await s.purge(now: DateTime.now().add(const Duration(days: 29))), 0);
    s.restore(list[1]);
    expect(s.seqOf(list[1]), 4, reason: 'ترجع بآخر التسلسل');
    s.trash(list[0]);
    await s.save();
    // المحذوفة تطلع من zip الاضبارة لسلة نيكسا المخفية (30 يوم)
    final ref = list[0].pages.single;
    expect(ref, startsWith('${s.trashDir}${Platform.pathSeparator}'));
    expect(await s.pageExists(ref), isTrue);
    expect(await s.purge(now: DateTime.now().add(const Duration(days: 31))), 1);
    expect(await s.pageExists(ref), isFalse);
    expect(s.docs.length, 3);
  });

  test('تغيير رقم الوثيقة أو اضبارتها ينقل مجلدها معها، والسجل يحفظ التغيير', () async {
    final s = await ArchiveStore.open(root);
    final sec = s.addSection(s.addYear(2026).id, 'الادارة');
    final a = s.addFolder(sec.id, 'تعاميم', '٤٥/٢'), b = s.addFolder(sec.id, 'تنقلات', '٤٥/٧');
    final d = await s.addDoc(a, DocKind.incoming, [page1], number: '١');
    await s.updateDoc(d, number: '١٥', folder: b, date: '2026/12/01', subject: 'م', unit: 'و');
    s.approve(d);
    await s.save();
    expect(d.pages.single, '${s.folderPath(b)}${Platform.pathSeparator}كتب مصورة واردة صنف ج${Platform.pathSeparator}١٥.jpg');
    expect(await s.pageBytes(d.pages.first), [1, 2, 3]);
    expect(s.log.lastWhere((l) => l.action == 'تعديل وثيقة').details, contains('الإضبارة'));
  });

  test('التكرار: نفس الرقم والنوع بنفس السنة تنبيه، وسنة ثانية مو تكرار', () async {
    final s = await ArchiveStore.open(root);
    final f = s.addFolder(s.addSection(s.addYear(2026).id, 'الادارة').id, 'تعاميم', '٤٥/٢');
    final f27 = s.addFolder(s.addSection(s.addYear(2027).id, 'الادارة').id, 'تعاميم', '٤٥/٢');
    final a = await s.addDoc(f, DocKind.outgoing, [page1], number: '٨١٢', date: '2026/12/22', subject: 'تعاميم');
    final b = await s.addDoc(f, DocKind.outgoing, [page1], number: '812', date: '2026/12/22', subject: 'تعاميم');
    final c = await s.addDoc(f, DocKind.incoming, [page1], number: '٨١٢');
    final d = await s.addDoc(f27, DocKind.outgoing, [page1], number: '٨١٢', date: '2026/12/22');
    expect(s.duplicatesOf(b).map((h) => h.doc), contains(a));
    expect(s.duplicatesOf(b).first.reason, contains('رقم الصادر نفسه'));
    expect(s.duplicatesOf(c), isEmpty, reason: 'الوارد ترقيمه مستقل عن الصادر');
    expect(s.duplicatesOf(d), isEmpty);
    // الصادر ترقيمه واحد للسنة بكل الأقسام: نفس الرقم بقسم ثاني تكرار
    final g = s.addFolder(s.addSection(s.years.firstWhere((y) => y.year == 2026).id, 'الشؤون').id, 'أوامر', '٤٦/١');
    final e = await s.addDoc(g, DocKind.outgoing, [page1], number: '812', date: '2026/12/01', subject: 'أمر');
    expect(s.duplicatesOf(e).map((h) => h.doc), containsAll([a, b]));
    expect(s.duplicatesOf(e).first.reason, contains('في إضبارة أخرى'));
    // سلسلة ثانية (سري): مو تكرار، وتتعلّم من كلمة الصنف
    e.gradeText = 'سري';
    s.setSeries(e, 'سري');
    expect(s.duplicatesOf(e), isEmpty);
    final h = await s.addDoc(g, DocKind.outgoing, [page1], number: '900', subject: 'شي');
    h.gradeText = 'سري';
    expect(s.suggestSeries(h), 'سري', reason: 'تعلّم');
    // أكّد إنهن كتابين مختلفين: ما يرجع ينبّه (وينحفظ)
    s.markNotDuplicate(b, a);
    expect(s.duplicatesOf(b), isEmpty);
    await s.save();
    final again = await ArchiveStore.open(root);
    final b2 = again.docs.firstWhere((x) => x.id == b.id), e2 = again.docs.firstWhere((x) => x.id == e.id);
    expect(again.duplicatesOf(b2), isEmpty);
    expect(e2.series, 'سري');
    // الوارد: نفس الرقم من نفس الجهة تكرار، ومن جهة ثانية لا
    final i1 = await s.addDoc(f, DocKind.incoming, [page1], number: '33', unit: 'جهة أ');
    final i2 = await s.addDoc(g, DocKind.incoming, [page1], number: '33', unit: 'جهة أ');
    final i3 = await s.addDoc(g, DocKind.incoming, [page1], number: '33', unit: 'جهة ب');
    expect(s.duplicatesOf(i2).map((x) => x.doc), [i1]);
    expect(s.duplicatesOf(i3), isEmpty);
  });

  test('المرجع: رمز أو اختصار يطابق الاسم الرسمي، والاسم الناقص يطلع اقتراح مو تطابق', () async {
    final s = await ArchiveStore.open(root);
    s.addUnit('دائرة الخدمات العامة فرع الصيانة', ['د خ ع', 'دائرة الخدمات']);
    s.addUnit('وحدة الاختبار الأولى', ['و أ ١']);
    expect(s.matchUnit('دائرة الخدمات').exact?.name, startsWith('دائرة الخدمات العامة'));
    expect(s.matchUnit('و أ ١').exact?.name, 'وحدة الاختبار الأولى');
    final part = s.matchUnit('دائرة الخدمات العامة');
    expect(part.exact, isNull);
    expect(part.suggestions.first.name, startsWith('دائرة الخدمات العامة'));
  });

  test('سجل الإكسل: النموذج يتعرف على أعمدته، الصفوف بالتسلسل، والعدد من اليمين، والحذف يعيد الترتيب', () async {
    final s = await ArchiveStore.open(root);
    final f = s.addFolder(s.addSection(s.addYear(2026).id, 'الادارة').id, 'تعاميم', '٤٥/٢');
    final tpl = defaultTemplate();
    final m = detectTemplate('t.xlsx', tpl)!;
    expect(m.cols['seq'], 0);
    expect(m.cols['unit'], 1);
    expect(m.cols['number'], 2);
    expect(m.cols['date'], 3);
    expect(m.cols['subject'], 4);
    expect(m.cols['kind'], 5);
    await attachTemplate(s, f, 'نموذج.xlsx', tpl, m);
    final docs = <ArchiveDoc>[];
    for (final (n, k) in [('٨١٢', DocKind.outgoing), ('٥٣٠/٤٥/٢', DocKind.incoming), ('٣٠٠', DocKind.outgoing)]) {
      final d = await s.addDoc(f, k, [page1], number: n, date: '2026/12/22', subject: 'موضوع $n كامل بدون تلخيص', unit: 'الوحدة');
      s.approve(d);
      docs.add(d);
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    var rows = loadTableFile('r.xlsx', (await writeRegister(s, f)).readAsBytesSync()).sheets.first.rows;
    expect(rows.length, 4);
    expect(rows[1].first, anyOf('1', '١'));
    expect(rows[2][5], '', reason: 'الملاحظات فارغة (ما ينكتب صادرة/واردة)');
    expect(plainNumber(rows[2][2]), anyOf('٥٣٠/٤٥/٢', '530/45/2'));
    expect(rows[2][2], contains('\u200F'), reason: 'من اليمين لليسار مثل الورقة');
    expect(rows[3][4], 'موضوع ٣٠٠ كامل بدون تلخيص');
    s.trash(docs[1]);
    rows = loadTableFile('r.xlsx', (await writeRegister(s, f)).readAsBytesSync()).sheets.first.rows;
    expect(rows.length, 3, reason: 'الصف المحذوف ما يبقى');
    expect(rows[2].first, anyOf('2', '٢'));
    expect(plainNumber(rows[2][2]), anyOf('٣٠٠', '300'));
  });

  test('نموذج وورد: الجدول يتوسع بصف لكل وثيقة بنفس التنسيق، والسجل ينحفظ وورد', () async {
    final s = await ArchiveStore.open(root);
    final f = s.addFolder(s.addSection(s.addYear(2026).id, 'الادارة').id, 'تعاميم', '٤٥/٢');
    final tpl = buildDocx(table: [
      ['ت', 'الجهة', 'رقم الكتاب', 'التاريخ', 'الموضوع'],
    ]);
    final m = detectTemplate('t.docx', tpl)!;
    expect(m.cols['seq'], 0);
    expect(m.cols['unit'], 1);
    expect(m.cols['number'], 2);
    expect(m.cols['date'], 3);
    expect(m.cols['subject'], 4);
    await attachTemplate(s, f, 'نموذج.docx', tpl, m);
    for (final n in ['١', '٢', '٣']) {
      s.approve(await s.addDoc(f, DocKind.incoming, [page1], number: n, date: '2026/12/22', subject: 'موضوع $n', unit: 'جهة $n'));
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    final out = await writeRegister(s, f);
    expect(out.path, endsWith('.docx'));
    final rows = loadTableFile('r.docx', out.readAsBytesSync()).sheets.first.rows;
    expect(rows.length, 4);
    expect(rows[3][4], 'موضوع ٣');
    expect(rows[1][1], 'جهة ١');
  });

  test('نموذج الترحيل بمربعات نص (رقم النموذج، التواقيع): ينكتب نفسه، واسم ورقم الاضبارة وسنتها حسب الاضبارة، والتواقيع تنزل تحت الجدول', () async {
    final s = await ArchiveStore.open(root);
    final f = s.addFolder(s.addSection(s.addYear(2026).id, 'الادارة').id, 'الاجازات للاختبار', '1/19/1');
    final tpl = File('test/fixtures/archive_register_drawing.xlsx').readAsBytesSync();
    final m = detectTemplate('t.xlsx', tpl)!;
    await attachGradeTemplate(s, 'ج', 'نموذج صنف ج.xlsx', tpl, m);
    for (var i = 0; i < 5; i++) {
      final d = await s.addDoc(f, DocKind.outgoing, [page1], number: '${40 + i}', date: '2026/12/${10 + i}', subject: 'موضوع $i', unit: 'وحدة الاختبار الأولى');
      d.grade = 'ج';
      s.approve(d);
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    final out = (await writeRegisters(s, f)).single;
    final z = ZipDecoder().decodeBytes(out.readAsBytesSync());
    final dr = utf8.decode(z.findFile('xl/drawings/drawing1.xml')!.content as List<int>);
    String texts(String x) => RegExp(r'<a:t>([^<]*)</a:t>').allMatches(x).map((m) => m[1]).join('|');
    final t = texts(dr);
    expect(t, contains('اسم ورقم الاضبارة الاجازات للاختبار (${rtlNumber('١/١٩/١')}) لسنة ٢٠٢٦'), reason: t);
    expect(t, isNot(contains('اضبارة قديمة')));
    expect(t, contains('نموذج رقم (2)'), reason: 'رقم النموذج يبقى');
    expect(t, contains('الوحـدة : وحدة الاختبار الأولى  (الادارة)'), reason: 'الوحدة مثل النموذج');
    expect(t, contains('الملحق: ( ط )'));
    expect(t, contains('الصنف:    ج'));
    expect(t, contains('امر الوحدة للاختبار'), reason: 'عنوان المنصب يبقى');
    expect(t, isNot(contains('العقيد')), reason: 'الرتبة تنشال (مجموعة التواقيع فارغة)');
    expect(t, isNot(contains('اسم وهمي للاختبار')), reason: 'الاسم ينشال');
    expect(t, contains('المصادقة'));
    expect(t, contains('التاريخ:      /      / ٢٠٢٦'), reason: 'سنة الاضبارة');
    // النموذج بي ٣ صفوف بيانات و٥ وثائق: المصادقة (صف 5) والتواقيع (صف 8) تنزل صفين، والعنوان بمكانه
    final rows = RegExp(r'<xdr:from><xdr:col>\d+</xdr:col><xdr:colOff>\d+</xdr:colOff><xdr:row>(\d+)</xdr:row>').allMatches(dr).map((m) => int.parse(m[1]!)).toList();
    expect(rows, [0, 0, 0, 0, 7, 10]);
    final cells = loadTableFile('r.xlsx', out.readAsBytesSync()).sheets.first.rows;
    expect(cells[6][4], 'موضوع 4');
    expect(cells[2][1], 'وحدة الاختبار الأولى', reason: 'البيانات القديمة بالنموذج انمسحت وانكتبت الجديدة');
    expect(cells.expand((r) => r).any((v) => v.contains('جهة قديمة')), isFalse);
  });

  test('نموذج ترحيل بعنوان مدموج: يتعرف على «اسم الدائرة…» و«تاريخ الاصدار» و«الملاحظات»، والتاريخ ينكتب تاريخ حقيقي', () async {
    final s = await ArchiveStore.open(root);
    final f = s.addFolder(s.addSection(s.addYear(2026).id, 'الادارة').id, 'تعاميم', '1/19/1');
    final tpl = File('test/fixtures/archive_register_template.xlsx').readAsBytesSync();
    final m = detectTemplate('t.xlsx', tpl)!;
    expect(m.headerRow, 1, reason: 'صف العنوان المدموج الفارغ مو عناوين');
    expect(m.cols['seq'], 0);
    expect(m.cols['unit'], 1);
    expect(m.cols['number'], 2);
    expect(m.cols['date'], 3);
    expect(m.cols['subject'], 4);
    expect(m.cols['kind'], 5, reason: 'الملاحظات = صادرة/واردة');
    await attachTemplate(s, f, 'نموذج.xlsx', tpl, m);
    for (var i = 0; i < 7; i++) {
      final d = await s.addDoc(f, i.isEven ? DocKind.outgoing : DocKind.incoming, [page1],
          number: '${300 + i}', date: '2026/12/${10 + i}', subject: 'موضوع $i', unit: 'دائرة الخدمات العامة');
      s.approve(d);
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    final out = await writeRegister(s, f);
    expect(out.path, contains('اضبارة تعاميم ١-١٩-١'));
    final rows = loadTableFile('r.xlsx', out.readAsBytesSync()).sheets.first.rows;
    expect(rows[2][3], '٢٠٢٦/١٢/١٠', reason: 'التاريخ بأرقام عربية مثل الوورد');
    expect(rows[3][5], '', reason: 'الملاحظات فارغة');
    expect(rows[8][3], '٢٠٢٦/١٢/١٦', reason: 'حتى الصفوف بعد آخر صف منسّق بالنموذج');
    expect(rows[8][1], 'دائرة الخدمات العامة');
  });

  test('الصنف يتعلم: من الاضبارة ومن كلمة التصنيف، وكل صنف بسجل نموذجه', () async {
    final s = await ArchiveStore.open(root);
    final f = s.addFolder(s.addSection(s.addYear(2026).id, 'الادارة').id, 'تعاميم', '٤٥/٢');
    final a = await s.addDoc(f, DocKind.outgoing, [page1], number: '١', date: '2026/12/01', subject: 'م', unit: 'و');
    expect(a.grade, 'ج', reason: 'الافتراضي قبل ما يتعلم');
    a.gradeText = 'سري';
    s.setGrade(a, 'ب');
    s.approve(a);
    expect(s.gradeFromText('سري'), 'ب', reason: 'تعلّم الكلمة من الاعتماد');
    expect(s.gradeFromText('كلمة ثانية'), isNull);
    final b = await s.addDoc(f, DocKind.outgoing, [page1], number: '٢', date: '2026/12/02', subject: 'م', unit: 'و');
    expect(b.grade, 'ب', reason: 'أغلب صنف بالاضبارة');
    b.grade = 'ج';
    s.approve(b);
    // نموذج خاص لصنف ب: الوثيقة ب تروح لسجل لحالها والباقي للافتراضي
    final tpl = defaultTemplate();
    await attachGradeTemplate(s, 'ب', 'نموذج صنف ب.xlsx', tpl, detectTemplate('t.xlsx', tpl)!);
    final files = await writeRegisters(s, f);
    expect(files.length, 2);
    final byName = {for (final x in files) x.path: loadTableFile('r.xlsx', x.readAsBytesSync()).sheets.first.rows};
    final gB = byName.entries.firstWhere((e) => e.key.contains('صنف ب')).value;
    expect(gB.length, 2);
    expect(plainNumber(gB[1][2]), anyOf('١', '1'));
    expect(gB[1].first, anyOf('1', '١'), reason: 'تسلسل كل سجل من 1');
  });

  test('النماذج المرجعية (ترحيل صنف ج + الفهرس) مفرّغة وتنضاف مرة وحدة، وتنملي حسب الاضبارة والسنة ووحدتي', () async {
    final s = await ArchiveStore.open(root);
    s.ownUnit = 'وحدة الاختبار الأولى';
    s.extra['formation'] = 'تشكيل الاختبار';
    final reg = File('assets/templates/register_c.xlsx').readAsBytesSync();
    final idx = File('assets/templates/index.docx').readAsBytesSync();
    // النماذج بالبرنامج ما بيها بيانات: بس العناوين
    final cells = loadTableFile('r.xlsx', reg).sheets.first.rows.expand((r) => r).map((v) => v.trim()).where((v) => v.isNotEmpty).toList();
    expect(cells, ['ت', 'اسم الدائرة التي انشأت الوثيقة', 'رقم الوثيقة', 'تاريخ الاصدار', 'الموضوع', 'الملاحظات']);
    expect(await installBuiltinTemplates(s, reg, idx), isTrue);
    expect(await installBuiltinTemplates(s, reg, idx), isFalse, reason: 'مرة وحدة');
    expect(gradeTemplates(s).keys, contains('ج'));
    expect(indexTemplates(s).keys, contains('all'));
    final y = s.addYear(2026);
    final f = s.addFolder(s.addSection(y.id, 'الادارة').id, 'اضبارة الاختبار', '1/19/1');
    for (var i = 0; i < 8; i++) {
      final d = await s.addDoc(f, i.isEven ? DocKind.outgoing : DocKind.incoming, [page1],
          number: '${70 + i}', date: '2026/12/${10 + i}', subject: 'موضوع $i', unit: 'وحدة الاختبار الأولى');
      d.grade = 'ج';
      s.approve(d);
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    final out = (await writeRegisters(s, f)).single;
    final z = ZipDecoder().decodeBytes(out.readAsBytesSync());
    final dr = utf8.decode(z.findFile('xl/drawings/drawing1.xml')!.content as List<int>);
    final t = RegExp(r'<a:t>([^<]*)</a:t>').allMatches(dr).map((m) => m[1]!.trim()).where((x) => x.isNotEmpty).toList();
    expect(t, contains('اسم ورقم الاضبارة  اضبارة الاختبار (${rtlNumber('١/١٩/١')}) لسنة ٢٠٢٦'), reason: '$t');
    expect(t, contains('الوحـدة : وحدة الاختبار الأولى  (الادارة)'));
    expect(t, contains('التشكيل: تشكيل الاختبار'));
    expect(t, contains('نموذج رقم (2)'));
    expect(t, contains('امر الوحدة المباشر'));
    expect(t, contains('المصادقة'));
    final rows = loadTableFile('r.xlsx', out.readAsBytesSync()).sheets.first.rows;
    expect(rows[9][4], 'موضوع 7', reason: '8 وثائق (النموذج بي 6 صفوف)');
    expect(plainNumber(rows[2][2]), '٧٠', reason: 'أرقام عربية مثل الوورد');
    expect(rows[2][0], '١');
    expect(rows[2][3], '٢٠٢٦/١٢/١٠');
    final wbx = utf8.decode(z.findFile('xl/workbook.xml')!.content as List<int>);
    expect(wbx, contains(r'Sheet1!$A$1:$F$33'), reason: 'منطقة الطباعة طالت صفين (8 وثائق و6 صفوف)');
    expect(folderTitle('نقل وتعيين الضباط ١/٢/١', '١/٢/١'), 'نقل وتعيين الضباط');
    expect(folderTitle('نقل وتعيين الضباط (1/2/1)', '1/2/1'), 'نقل وتعيين الضباط');
    expect(folderTitle('الاجازات', '1/19/1'), 'الاجازات');
    expect(folderTitle('اضبارة 2026', '١/٢'), 'اضبارة 2026');
    final ix = await writeIndex(s, y);
    final xml = utf8.decode(ZipDecoder().decodeBytes(ix.single.readAsBytesSync()).findFile('word/document.xml')!.readBytes()!);
    final words = RegExp(r'<w:t(?: [^>]*)?>([^<]*)</w:t>').allMatches(xml).map((m) => m[1]!).join();
    expect(words, contains('الوحدة : وحدة الاختبار الأولى  (الادارة)'));
    expect(words, contains('التشكيل: تشكيل الاختبار'));
    expect(words, contains('اضبارة الاختبار'));
    expect(words, contains('2026'));
    expect(words, isNot(contains('2019')));
    expect(words, contains('مدير شعبة الوثائق العسكرية'));
  });

  test('رقم الاضبارة انكتب ويا اسمها: يتصلّح لرقم بس، والاسم بدون تكرار، والوثائق تنتقل ويا المجلد', () async {
    expect(folderNumberOnly('نقل وتعيين الضباط ١/٢/١'), '١/٢/١');
    expect(folderNumberOnly('1 / 19 / 1'), '1/19/1');
    expect(folderNumberOnly('٤٥/٢'), '٤٥/٢');
    expect(stripNumberFromName('نقل وتعيين الضباط ١/٢/١', '1/2/1'), 'نقل وتعيين الضباط');
    expect(stripNumberFromName('نقل وتعيين الضباط - (١/٢/١)', '١/٢/١'), 'نقل وتعيين الضباط');
    expect(stripNumberFromName('اضبارة 2026', '١/٢'), 'اضبارة 2026');
    expect(indicDigits('2026/12/08'), '٢٠٢٦/١٢/٠٨');
    final s = await ArchiveStore.open(root);
    final sec = s.addSection(s.addYear(2026).id, 'الادارة').id;
    final a = s.addFolder(sec, 'نقل الاختبار ٣/٢/١', 'نقل الاختبار ٣/٢/١');
    expect(a.number, '٣/٢/١');
    expect(a.name, 'نقل الاختبار');
    // اضبارة قديمة محفوظة غلط قبل التصليح
    final b = s.addFolder(sec, 'تعيين الاختبار', '٤/٢/١');
    final d = await s.addDoc(b, DocKind.outgoing, [page1], number: '٥', date: '2026/12/01', subject: 'م', unit: 'و');
    s.approve(d);
    await writeRegisters(s, b);
    b
      ..name = 'تعيين الاختبار ٤/٢/١'
      ..number = 'تعيين الاختبار ٤/٢/١';
    await s.dir(s.folderPath(b)).create(recursive: true);
    await s.place(d);
    final fixed = await s.fixFolderNumbers();
    expect(fixed.map((f) => f.id), [b.id]);
    expect(b.number, '٤/٢/١');
    expect(b.name, 'تعيين الاختبار');
    await s.save();
    expect(d.pages.first, startsWith(s.folderPath(b)));
    expect(await s.pageBytes(d.pages.first), [1, 2, 3]);
    expect(await s.fixFolderNumbers(), isEmpty, reason: 'مرة وحدة');
  });

  test('مجموعة التواقيع بنموذج وورد: الرتبة والاسم فارغين ويبقى عنوان المنصب', () {
    String box(List<String> lines) =>
        '<w:txbxContent>${lines.map((l) => '<w:p><w:r><w:t>$l</w:t></w:r></w:p>').join()}</w:txbxContent>';
    final doc = XmlDocument.parse('<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>'
        '<w:p><w:r><w:t>الوحدة : وحدة الاختبار</w:t></w:r></w:p>'
        '${box(['العميد', 'اسم وهمي اول', 'مدير الاختبار', ''])}${box(['الوحدة : وحدة', 'التشكيل: تشكيل'])}'
        '</w:body></w:document>');
    expect(blankSignatureBoxes(doc), 2);
    final t = descendantsNamed(doc, 't').map((e) => e.innerText).where((x) => x.isNotEmpty).toList();
    expect(t, ['الوحدة : وحدة الاختبار', 'مدير الاختبار', 'الوحدة : وحدة', 'التشكيل: تشكيل']);
  });

  test('فهرس الأضابير السنوي: عدد الصادرة والواردة لكل اضبارة حسب الصنف، والمجموع، ونموذج المستخدم ينملي', () async {
    final s = await ArchiveStore.open(root);
    s.ownUnit = 'وحدة الاختبار الأولى';
    final y = s.addYear(2026);
    final sec = s.addSection(y.id, 'الادارة').id;
    final f2 = s.addFolder(sec, 'تعاميم', '1/19/1');
    final f1 = s.addFolder(sec, 'اوامر', '1/2/1');
    final f3 = s.addFolder(sec, 'عام', '1/47');
    for (var i = 0; i < 5; i++) {
      final d = await s.addDoc(i < 3 ? f2 : f1, i.isEven ? DocKind.outgoing : DocKind.incoming, [page1],
          number: '$i', date: '2026/12/01', subject: 'م', unit: 'و');
      if (i == 4) d.grade = 'ب';
      s.approve(d);
    }
    await s.addDoc(f3, DocKind.incoming, [page1], number: '9', subject: 'غير معتمدة');
    final rows = indexRows(s, y);
    expect([for (final r in rows) r.folder.number], ['1/2/1', '1/19/1', '1/47'], reason: 'ترتيب أرقام الاضابير كأرقام');
    expect(rows[0].total, 2);
    expect(rows[0].byGrade['ب'], 1);
    expect(rows[1].total, 3);
    expect(rows[2].total, 0, reason: 'غير المعتمدة ما تنحسب');

    // نموذج المستخدم (سنة قديمة وصفوف قديمة) ← ينملي للسنة الحالية
    final old = ArchiveYear(id: 'x', year: 2019);
    final tpl = defaultIndexDocx(s, old, [IndexRow(f3, {'أ': 0, 'ب': 0, 'ج': 7})]);
    final filled = fillIndexTemplate(tpl, y, rows)!;
    final t = loadTableFile('i.docx', filled).sheets.first.rows;
    final names = [for (final r in t) r.length > 1 ? r[1] : ''];
    expect(names, containsAll(['اوامر', 'تعاميم', 'عام', 'المجموع']));
    final total = t.firstWhere((r) => r.length > 1 && r[1] == 'المجموع');
    expect(total[4], anyOf('5', '٥'));
    final r1 = t.firstWhere((r) => r.length > 1 && r[1] == 'اوامر');
    expect(r1[3], anyOf('2026', '٢٠٢٦'));
    expect(r1[6], anyOf('1', '١'), reason: 'عمود ب');
    expect(t.where((r) => r.length > 1 && r[1] == 'عام').length, 1, reason: 'الصف القديم انشال');
    final xml = utf8.decode(ZipDecoder().decodeBytes(filled).findFile('word/document.xml')!.readBytes()!);
    expect(xml.contains('2019'), isFalse);
    expect(xml, contains('لعام (2026)'));

    final files = await writeIndex(s, y);
    expect(files.single.path, endsWith('2026${Platform.pathSeparator}الادارة${Platform.pathSeparator}فهرس أضابير الادارة 2026.docx'), reason: 'فهرس القسم بمجلده');
    expect(File('${s.root.path}${Platform.pathSeparator}2026${Platform.pathSeparator}فهرس الأضابير 2026.docx').existsSync(), isFalse, reason: 'ماكو فهرس بمجلد السنة');
  });

  test('التعلم من ملف معبّى: سجل ترحيل يعلّم الوحدات واسم وحدتي، وفهرس يضيف الاضابير لسنته', () async {
    final s = await ArchiveStore.open(root);
    final reg = buildXlsx([
      ('Sheet1', [
        ['ت', 'اسم الدائرة التي انشأت الوثيقة', 'رقم الوثيقة', 'تاريخ الاصدار', 'الموضوع', 'الملاحظات'],
        ['1', 'وحدة الاختبار الأولى', '812', '2026/12/01', 'تعميم اداري', 'صادرة'],
        ['2', 'دائرة الخدمات العامة', '45', '2026/12/02', 'طلب', 'واردة'],
        ['3', 'وحدة الاختبار الأولى', '813', '2026/12/03', 'رد', 'صادرة'],
      ]),
    ], rtl: true);
    final r = learnFromFilledRegister(s, 'r.xlsx', reg);
    expect(r.rows, 3);
    expect(s.ownUnit, 'وحدة الاختبار الأولى');
    expect(s.units.map((u) => u.name), ['دائرة الخدمات العامة']);
    expect(learnedHeaders(s)[arabicKey('الملاحظات')], 'kind');

    // نموذج معبّى كنموذج: الصفوف القديمة تنمسح من السجل
    final f = s.addFolder(s.addSection(s.addYear(2026).id, 'الادارة').id, 'تعاميم', '٤٥/٢');
    await attachTemplate(s, f, 'معبى.xlsx', reg, detectTemplate('r.xlsx', reg, learned: learnedHeaders(s))!);
    s.approve(await s.addDoc(f, DocKind.outgoing, [page1], number: '٩٠٠', date: '2026/12/09', subject: 'جديد', unit: 'وحدة'));
    final rows = loadTableFile('o.xlsx', (await writeRegister(s, f)).readAsBytesSync()).sheets.first.rows;
    expect(rows[1][4], 'جديد');
    expect(rows.skip(2).every((r) => r.every((v) => v.trim().isEmpty)), isTrue, reason: 'ما يبقى شي من الملف القديم');

    final idx = defaultIndexDocx(s, ArchiveYear(id: 'x', year: 2019), [
      IndexRow(ArchiveFolder(id: 'a', sectionId: '', name: 'تعاميم قديمة', number: '1/1'), {'أ': 0, 'ب': 0, 'ج': 3}),
      IndexRow(ArchiveFolder(id: 'b', sectionId: '', name: 'اوامر', number: '1/2/1'), {'أ': 0, 'ب': 0, 'ج': 4}),
    ]);
    final li = learnFromFilledIndex(s, idx);
    expect(li.year, 2019);
    expect(li.newFolders, 2);
    final y = s.years.firstWhere((y) => y.year == 2019);
    expect(s.foldersOfYear(y.id).map((f) => f.number).toSet(), {'١/١', '١/٢/١'});
    expect(learnFromFilledIndex(s, idx).newFolders, 0, reason: 'ما يكرر');
  });

  test('المزامنة: حزمة من جهاز تندمج بجهاز ثاني بدون تكرار، والسنوات والاضابير تتطابق بأرقامها', () async {
    final a = await ArchiveStore.open(root);
    final ya = a.addYear(2026);
    final fa = a.addFolder(a.addSection(ya.id, 'الادارة').id, 'تعاميم', '1/2/2');
    final d1 = await a.addDoc(fa, DocKind.incoming, [page1, page2], number: '٤٧٩٩', fileRef: '1/2/2', date: '2026/12/21', subject: 'نسبة تكامل', unit: 'دائرة الخدمات العامة');
    d1.inRef = '7544';
    a.approve(d1);
    a.addUnit('دائرة الخدمات العامة');
    a.learnGrade('محدود', 'ج');
    await a.save();
    final zip = await exportArchiveZip(a);

    // الجهاز الثاني: نفس السنة والاضبارة مسوية بإيده (معرّفات مختلفة) + وثيقة خاصة بيه
    final rootB = Directory.systemTemp.createTempSync('archiveB');
    final b = await ArchiveStore.open(rootB);
    final yb = b.addYear(2026);
    final fb = b.addFolder(b.addSection(yb.id, 'الادارة').id, 'تعاميم الادارة', '١/٢/٢');
    b.approve(await b.addDoc(fb, DocKind.outgoing, [page1], number: '٩٠٠', date: '2026/12/22', subject: 'رد', unit: 'وحدة'));

    final r = await mergeArchiveZip(b, zip);
    expect(r.years, 0);
    expect(r.folders, 0, reason: 'الاضبارة نفسها بالرقم');
    expect(r.docs, 1);
    expect(b.folders.length, 1);
    final got = b.docs.firstWhere((d) => d.id == d1.id);
    expect(got.folderId, fb.id);
    expect(got.inRef, '7544');
    expect(got.pages.length, 2);
    for (final p in got.pages) {
      expect(await b.pageExists(p), isTrue, reason: 'الصفحات انكتبت بمكانها: $p');
      expect(p, startsWith(b.folderPath(fb)));
    }
    expect(b.approvedOf(fb).length, 2);
    expect(b.units.length, 1);
    expect(b.gradeFromText('محدود'), 'ج', reason: 'التعلم ينتقل');

    // مرة ثانية: ما يتكرر شي
    final r2 = await mergeArchiveZip(b, zip);
    expect(r2.docs, 0);
    expect(r2.updated, 0);
    expect(b.docs.length, 2);

    // تعديل لاحق بالجهاز الأول يوصل
    a.trash(d1);
    final r3 = await mergeArchiveZip(b, await exportArchiveZip(a));
    expect(r3.updated, 1);
    expect(b.approvedOf(fb).length, 1, reason: 'الحذف انتقل');
    expect(localPath(r'2026\الادارة/ملف.jpg'), '2026${Platform.pathSeparator}الادارة${Platform.pathSeparator}ملف.jpg');
  });

  test('مرفق لكتاب موجود: ينحفظ ويه الأصل بمجلد رقم الوثيقة داخل الـ zip بالتسلسل، وينتقل وياه', () async {
    final s = await ArchiveStore.open(root);
    final sep = Platform.pathSeparator;
    final y = s.addYear(2026).id;
    final sec = s.addSection(y, 'الادارة').id;
    final f = s.addFolder(sec, 'تعاميم', '1/2/1');
    final g = s.addFolder(sec, 'اوامر', '1/2/2');
    final d = await s.addDoc(f, DocKind.outgoing, [page1, page2], number: '812', date: '2026/12/01', subject: 'م', unit: 'و');
    s.approve(d);
    await s.save();
    expect(await s.addAttachments(d, [page1, page2]), 2);
    await s.save();
    final outZip = '${s.folderPath(f)}${sep}كتب مصورة صادرة صنف ج';
    expect(d.pages, ['$outZip$sep٨١٢$sep٨١٢.jpg', '$outZip$sep٨١٢$sep١.jpg', '$outZip$sep٨١٢$sep٢.jpg', '$outZip$sep٨١٢$sep٣.jpg'],
        reason: 'أرقام عربية، والمرفقات بالتسلسل');
    // كتاب بدون مرفق، وبعدين ينضافله مرفق: يتحول من ملف وحده لمجلد داخل مجلد الكتب
    final single = await s.addDoc(f, DocKind.incoming, [page1], number: '45', date: '2026/12/02', subject: 'م', unit: 'و');
    s.approve(single);
    await s.save();
    final inZip = '${s.folderPath(f)}${sep}كتب مصورة واردة صنف ج';
    expect(single.pages.single, '$inZip$sep٤٥.jpg');
    await s.addAttachments(single, [page2]);
    await s.save();
    expect(single.pages, ['$inZip$sep٤٥$sep٤٥.jpg', '$inZip$sep٤٥$sep١.jpg']);
    expect(filesUnder('${root.path}$sep$inZip'), {'٤٥/٤٥.jpg', '٤٥/١.jpg'}, reason: 'القديم «٤٥.jpg» انشال');
    // تغيير الرقم: المجلد والأصل يتسمون
    await s.updateDoc(single, number: '46');
    await s.save();
    expect(single.pages, ['$inZip$sep٤٦$sep٤٦.jpg', '$inZip$sep٤٦$sep١.jpg']);
    expect(filesUnder('${root.path}$sep$inZip'), {'٤٦/٤٦.jpg', '٤٦/١.jpg'}, reason: 'مجلد «٤٥» الفارغ انشال');
    expect(await s.pageBytes(single.pages[0]), [1, 2, 3]);
    expect(await s.pageBytes(single.pages[1]), [4, 5]);
    // نقل لاضبارة ثانية: كل الصور تنتقل لمجلد كتب الاضبارة الثانية
    await s.updateDoc(d, folder: g);
    await s.save();
    for (final p in d.pages) {
      expect(p, startsWith(s.folderPath(g)), reason: 'المرفقات انتقلت ويه الكتاب');
      expect(await s.pageExists(p), isTrue);
    }
    expect(filesUnder('${root.path}$sep$outZip'), isEmpty, reason: 'طلعت من مجلد كتب الاضبارة الأولى');
  });

  test('التحديث: الصور المفتوحة القديمة بالاضبارة تنتقل لمجلد نوعها وصنفها مرة وحدة، والقديم ينشال بعد التأكد', () async {
    final s = await ArchiveStore.open(root);
    final f = s.addFolder(s.addSection(s.addYear(2026).id, 'الادارة').id, 'تعاميم', '1/2/1');
    final d = await s.addDoc(f, DocKind.incoming, [page1, page2], number: '456', date: '2026/12/01', subject: 'م', unit: 'و');
    final e = await s.addDoc(f, DocKind.outgoing, [page2], number: '77', date: '2026/12/01', subject: 'م', unit: 'و');
    final p = await s.addDoc(f, DocKind.outgoing, [page1], number: '78');
    s.approve(d);
    s.approve(e);
    final sep = Platform.pathSeparator;
    // نرجعها للشكل القديم (ملفات مفتوحة داخل مجلد الاضبارة)
    final fd = s.folderPath(f);
    Directory('${root.path}$sep$fd$sep٤٥٦').createSync(recursive: true);
    final olds = {
      d: ['$fd$sep٤٥٦$sep٤٥٦.jpg', '$fd$sep٤٥٦$sep١.jpg'],
      e: ['$fd$sep٧٧.jpg'],
      p: ['$fd$sep٧٨.jpg'],
    };
    for (final x in olds.entries) {
      for (var i = 0; i < x.value.length; i++) {
        File('${root.path}$sep${x.key.pages[i]}').copySync('${root.path}$sep${x.value[i]}');
        File('${root.path}$sep${x.key.pages[i]}').deleteSync();
      }
      x.key.pages
        ..clear()
        ..addAll(x.value);
    }
    s.extra['layoutV'] = 4;
    await s.relayoutAll();
    expect(s.extra['layoutV'], 6);
    final inZip = '$fd${sep}كتب مصورة واردة صنف ج', outZip = '$fd${sep}كتب مصورة صادرة صنف ج';
    expect(d.pages, ['$inZip$sep٤٥٦$sep٤٥٦.jpg', '$inZip$sep٤٥٦$sep١.jpg']);
    expect(e.pages, ['$outZip$sep٧٧.jpg']);
    expect(p.pages.single, startsWith('${s.pendingDir}$sep'), reason: 'الجديدة لمجلد نيكسا المخفي');
    expect(await s.pageBytes(d.pages[0]), [1, 2, 3]);
    expect(await s.pageBytes(d.pages[1]), [4, 5]);
    expect(await s.pageBytes(e.pages[0]), [4, 5]);
    expect(await s.pageBytes(p.pages[0]), [1, 2, 3]);
    for (final o in olds.values.expand((x) => x)) {
      expect(File('${root.path}$sep$o').existsSync(), isFalse, reason: 'القديم انشال: $o');
    }
    expect(Directory('${root.path}$sep$fd$sep٤٥٦').existsSync(), isFalse, reason: 'المجلد القديم الفارغ ينشال');
    expect(filesUnder('${root.path}$sep$inZip').length, 2);
    // يرجع ينفتح: نفس الشي
    final again = await ArchiveStore.open(root);
    expect(again.docs.firstWhere((x) => x.id == d.id).pages, d.pages);
  });

  test('«المرفقات» من نص الكتاب: العدد والأسماء، وأسماء ملفات المرفقات منها', () async {
    expect(parseAttachmentList('نص الكتاب\nالمرافقات\n(١)بـــراءة ذمة.\n\nنسخة الى'), ['براءة ذمة']);
    expect(parseAttachmentList('المرفقات :\n١- كشف بالاسماء\n٢- صورة كتاب\nنسخة الى'), ['كشف بالاسماء', 'صورة كتاب']);
    expect(parseAttachmentList('المرفقات\nلا يوجد'), isEmpty);
    expect(parseAttachmentList('المرفقات\n)١(\u200f صورة كتاب.\n(؟) قائمة الاسماء.\nنسخة الى'), ['صورة كتاب', 'قائمة الاسماء'], reason: 'قراءة الجهاز: قوسين مقلوبة ورقم ما انقرى');
    expect(parseAttachmentList('نرفق لكم المرفقات الخاصة بالموضوع'), isNull, reason: 'كلمة بنص الكتاب مو عنوان');
    expect(parseAttachmentList('الموضوع / نقل'), isNull);

    final s = await ArchiveStore.open(root);
    final f = s.addFolder(s.addSection(s.addYear(2026).id, 'الادارة').id, 'تعاميم', '1/2/1');
    final d = await s.addDoc(f, DocKind.incoming, [page1, page2], number: '9402', date: '2026/12/01', subject: 'م', unit: 'و');
    d.attachNames = ['براءة ذمة'];
    s.approve(d);
    await s.save();
    expect(d.pages[1], endsWith('٩٤٠٢${Platform.pathSeparator}١.jpg'), reason: 'المرفق برقمه بس');
    expect(await s.pageBytes(d.pages[1]), [4, 5]);
  });

  test('الكتاب الأصلي يعرفه من «إلى/» و«نسخة إلى» حتى لو انضاف بعد مرفقه، والمرفقات تنربط بكتابها', () {
    const own = ['وحدة الاختبار الأولى', 'و ت١'];
    const incoming = 'دائرة الخدمات العامة\nالعدد/ ٤/٢/٧\nإلى/ و ت١\nالموضوع/ نقل\nنص\nالمرافقات\n(١) كشف.\n\nنسخة إلى\nالارشيف';
    const list = 'قائمة اسماء\nت الاسم الرتبة\n١ س ص';
    expect(compactKey(addresseeOf(incoming)), compactKey('و ت١'));
    expect(pickOriginal([list, incoming], own), 1, reason: 'الكتاب الموجّه لوحدتي هو الأصل');
    expect(pickOriginal([list, 'كشف ثاني'], own), 0, reason: 'ماكو دليل: الترتيب يبقى');
    // وحدتي بس بـ«نسخة إلى»
    const copyOnly = 'دائرة\nالعدد/ ٩\nإلى/ جهة ثانية\nنص\nنسخة الى\nو ت١ / للاطلاع';
    expect(pickOriginal(['ورقة', copyOnly], own), 1);
    // صادر: الأصل ترويسته وحدتي، ورسالتهم الموجّهة إلنا مرفق
    const ours = 'وحدة الاختبار الأولى\nالعدد/ ٣/٦١/٢٢\nإلى/ كتيبة الاختبار\nالموضوع/ نشر\nنسخة إلى\nجهة / للاطلاع';
    const theirs = 'كتيبة الاختبار\nالعدد/ ١٩٦\nإلى/ و ت١\nالموضوع/ طلب';
    expect(pickOriginal([theirs, ours], own, outgoing: true), 1);
    // التقسيم: كتابين، الأول يذكر مرفق واحد، والقائمة جاية قبله
    final g = suggestGroups([list, incoming, copyOnly], own)!;
    expect(g, [
      [1, 0],
      [2]
    ]);
    expect(suggestGroups(['ورقة', 'ورقة ثانية'], own), isNull, reason: 'ما يخمن');
    expect(compactKey('ف مش٢ ل مش٣٧'), compactKey('ف/مش2 ل/مش37'));
  });

  test('يتعلم شلون تنكتب وحدتي من «إلى/»', () async {
    final s = await ArchiveStore.open(root);
    s.ownUnit = 'وحدة الاختبار الأولى';
    s.learnOwnCode('و ت١ ق ت٣');
    s.learnOwnCode('و ت١ ق ت٣');
    expect(s.ownCodes, ['و ت١ ق ت٣']);
    expect(mentionsUnit('الى/ و ت١ ق ت٣ (الادارة)', s.ownNames), isTrue);
  });

  test('تعديل اسم/رقم الاضبارة: السجل القديم ما يبقى', () async {
    final s = await ArchiveStore.open(root);
    final f = s.addFolder(s.addSection(s.addYear(2026).id, 'الادارة').id, 'تعاميم', '1/2/1');
    s.approve(await s.addDoc(f, DocKind.outgoing, [page1], number: '1', date: '2026/12/01', subject: 'م', unit: 'و'));
    final old = await writeRegister(s, f);
    final sep = Platform.pathSeparator;
    final oldDir = Directory('${root.path}$sep${s.folderPath(f)}');
    f.name = 'تعاميم الادارة';
    // مثل شاشة التعديل: مجلد الاضبارة يتسمّى ويه ملفاته
    final newDir = Directory('${root.path}$sep${s.folderPath(f)}');
    await oldDir.rename(newDir.path);
    final now = await writeRegister(s, f);
    expect(now.path, isNot(old.path));
    final names = newDir.listSync().whereType<File>().map((e) => e.uri.pathSegments.last).where((n) => n.startsWith('اضبارة ')).toList();
    expect(names, [now.uri.pathSegments.last], reason: 'السجل باسمه القديم انشال');
  });

  test('تأكيد الصنف نفسه يرفع الشك (حتى ما ينقفل الاعتماد)', () async {
    final s = await ArchiveStore.open(root);
    final f = s.addFolder(s.addSection(s.addYear(2026).id, 'الادارة').id, 'تعاميم', '1/2/1');
    final d = await s.addDoc(f, DocKind.outgoing, [page1], number: '5', date: '2026/12/01', subject: 'م', unit: 'و', doubts: {'grade'});
    d.gradeText = 'كلمة جديدة';
    s.setGrade(d, d.grade);
    expect(d.doubts, isEmpty);
    s.approve(d);
    expect(s.gradeFromText('كلمة جديدة'), d.grade);
  });

  test('تعبئة تلقائية من نص الكتاب بدون تعليم مواضع، والشك بس بالي مو واضح', () async {
    final s = await ArchiveStore.open(root);
    s.ownUnit = 'وحدة الاختبار الأولى';
    final y = s.addYear(2026);
    s.addFolder(s.addSection(y.id, 'الادارة').id, 'تعاميم', '1/2/1');
    s.addUnit('دائرة الخدمات العامة');
    const incoming = 'بسم الله الرحمن الرحيم\nمحدود\nالقيادة العامة\nدائرة الخدمات العامة\n(الادارة)\nالعدد/ ١/٢/١/ ٤٧٩٩\nالتاريخ : ٢٠٢٦/١٢/٢١\n'
        'إلى/ و ت١\nالموضـوع / نقل مراتب\nنص';
    final r = readFromText(s, incoming, 85, kind: DocKind.incoming);
    expect(r.subject, 'نقل مراتب');
    expect(r.date, '2026/12/21');
    expect(plainNumber(r.number), anyOf('٤٧٩٩', '4799'));
    expect(r.fileRef, '1/2/1');
    expect(r.unit, 'دائرة الخدمات العامة', reason: 'سطر الترويسة يطابق المرجع');
    expect(r.doubts.intersection({'subject', 'date', 'number', 'unit', 'fileRef'}), isEmpty);
    expect(r.gradeText, 'محدود');
    expect(r.doubts.contains('grade'), isTrue, reason: 'كلمة تصنيف أول مرة: اختار الصنف');

    // جهة جديدة + تاريخ بخط اليد ما انقرى + ثقة قليلة
    const unknown = 'جهة جديدة للاختبار\nالعدد/ ٣/٦١/ ----\nالتاريخ : ٢٠٢٦/١٢/<<\nالموضوع / نشر\n';
    final u = readFromText(s, unknown, 50, kind: DocKind.incoming);
    expect(u.unit, isEmpty, reason: 'جهة مو بالمرجع: ما تنكتب قراءة مو أكيدة');
    expect(u.readUnit, 'جهة جديدة للاختبار', reason: 'تنحفظ حتى يتعلم من تصحيحك');
    expect(u.doubts, containsAll(['unit', 'date', 'number', 'subject']));
    expect(u.number, isEmpty, reason: 'الشرطات مو رقم، وما ياخذ رقم الاضبارة بداله');

    // الدمج: المواضع المتعلّمة تغلب، والفارغ من النص
    final a = ReadResult()..subject = 'من المواضع';
    a.doubts.add('date');
    final m = mergeReads(a, r);
    expect(m.subject, 'من المواضع');
    expect(m.date, '2026/12/21');
    expect(m.doubts.contains('date'), isFalse, reason: 'التاريخ جاي من النص وهو واضح');

    // الاعتماد يحفظ الجهة الجديدة بالمرجع
    final f = s.folders.first;
    final d = await s.addDoc(f, DocKind.incoming, [page1], number: '9', date: '2026/12/01', subject: 'م', unit: 'جهة جديدة للاختبار');
    s.approve(d);
    expect(s.matchUnit('جهة جديدة للاختبار').exact, isNotNull);
    s.addUnit('جهة جديدة للاختبار');
    expect(s.units.where((x) => x.name == 'جهة جديدة للاختبار').length, 1, reason: 'ما يتكرر');
  });

  test('يتعلم من تصحيحك: كلمة الموضوع، شكل اسم الجهة، واسم وحدتي من أول صادرة', () async {
    final s = await ArchiveStore.open(root);
    final f = s.addFolder(s.addSection(s.addYear(2026).id, 'الادارة').id, 'تعاميم', '3/61');
    // صادرة: القراءة «نشر ضيفيسة 0 |» ← الوسخ ينشال، وأنت تصحح الكلمة
    expect(cleanSubject('الموضوع / نشر ضيفيسة 0 |'), 'نشر ضيفيسة');
    final d = await s.addDoc(f, DocKind.outgoing, [page1], number: '2901', date: '2026/12/22', subject: 'نشر ضيفية', unit: 'وحدة الاختبار الأولى');
    d.readVals = {'subject': 'نشر ضيفيسة', 'unit': 'وحدة الاختبار الاولى'};
    s.approve(d);
    expect(s.applyWordFixes('نشر ضيفيسة'), 'نشر ضيفية', reason: 'المرة الجاية يصححها وحده');
    expect(s.ownUnit, '', reason: 'اسم وحدتي يتثبّت يدوياً بس (من المرجع)، مو من الاعتماد');
    s.ownUnit = 'وحدة الاختبار الأولى';
    expect(s.allKnown('نشر ضيفية'), isTrue);
    // بعد التعلم: نفس القراءة بثقة قليلة ما تنبّه (كلماتها معروفة)
    final r = readFromText(s, 'العدد/ ٣/٦١/ ٢٩٠٢\nالتاريخ : ٢٠٢٦/١٢/٢٣\nإلى/ جهة\nالموضوع / نشر ضيفيسة 0 |\n', 50, kind: DocKind.outgoing);
    expect(r.subject, 'نشر ضيفية');
    expect(r.doubts.contains('subject'), isFalse);
    expect(r.fileRef, '3/61');
    expect(plainNumber(r.number), anyOf('٢٩٠٢', '2902'));

    // وارد: الجهة انقرت بشكل، وأنت اعتمدتها باسمها الكامل ← الشكل المقروء يصير رمز إلها
    final i = await s.addDoc(f, DocKind.incoming, [page1], number: '7', date: '2026/12/01', subject: 'م', unit: 'دائرة الخدمات العامة');
    i.readVals = {'unit': 'دائرة الخدمات'};
    s.approve(i);
    expect(s.matchUnit('دائرة الخدمات').exact?.name, 'دائرة الخدمات العامة');
    // كلمة وسخ قبل «العدد» أو «الموضوع» ما تضيّعها
    final n = readFromText(s, 'دائرة الخدمات\n© العدد/ ٣/٦١/ ٥\n' 'x الموضوع / م\n', 90, kind: DocKind.incoming);
    expect(n.unit, 'دائرة الخدمات العامة');
    expect(n.subject, 'م');
    expect(n.fileRef, '3/61');
  });

  test('قراءة حقيقية بوسخ (تطويل انقرى «س»): ما يكتب شي غلط', () async {
    final s = await ArchiveStore.open(root);
    final f = s.addFolder(s.addSection(s.addYear(2026).id, 'الادارة').id, 'تعاميم', '3/61');
    // شكل القراءة الحقيقي من كتاب مطبوع بخط عريض صغير
    const text = 'نيسادة عمليسسات الاختبار\nفوج المشسة الثانسي\nالحركات)\nالعسدد/ 1/6 ا المي2>\nالشاريسخ :7.51/15\n'
        'إلى/ جهة للاختبار\nالموضوع / نشر ضيفية\n';
    final r = readFromText(s, text, 60, kind: DocKind.outgoing);
    expect(r.unit, isEmpty, reason: 'ما ياخذ سطر التاريخ الغلط كاسم وحدة');
    expect(r.fileRef, isEmpty, reason: '1/6 ما يطابق اضبارة: ما ينكتب');
    expect(r.number, isEmpty);
    expect(r.date, isEmpty, reason: 'تاريخ ناقص = فارغ');
    expect(r.doubts, containsAll(['fileRef', 'number', 'date', 'unit']));
    expect(r.subject, 'نشر ضيفية');
    expect(r.readUnit, 'فوج المشسة الثانسي');
    expect(r.notes['teach'], isNotNull);
    // بعد ما تكتب اسم وحدتك وتعتمد: يتعلم وتنكتب وحدها
    s.ownUnit = 'فوج المشاة الثاني'; // يثبّته المستخدم يدوياً
    final d = await s.addDoc(f, DocKind.outgoing, [page1], number: '2901', date: '2026/12/22', subject: 'نشر ضيفية', unit: 'فوج المشاة الثاني');
    d.readVals = {'unit': r.readUnit, 'subject': r.subject};
    s.approve(d);
    expect(s.ownUnit, 'فوج المشاة الثاني');
    expect(s.ownCodes, contains('فوج المشسة الثانسي'));
    // اسم وحدتي يبقى ثابت: سطر ثاني من الترويسة (مو اسم وحدتي) ما يتعلمه كشكل منه
    final d2 = await s.addDoc(f, DocKind.outgoing, [page1], number: '2902', date: '2026/12/22', subject: 'نشر ضيفية', unit: 'فوج المشاة الثاني');
    d2.readVals = {'unit': 'لواء الاختبار السابع فرقة الاختبار العاشرة'};
    s.approve(d2);
    expect(s.ownCodes, isNot(contains('لواء الاختبار السابع فرقة الاختبار العاشرة')));
    expect(s.ownUnit, 'فوج المشاة الثاني');
    // يعرف اسم وحدتي من الترويسة حتى بأخطاء قراءة بسيطة، ويشك بالاسم الغريب
    expect(s.isOwnUnitText('فوج المشاة الثاني'), isTrue);
    expect(s.isOwnUnitText('فوج المشسة الثانسي'), isTrue);
    expect(s.isOwnUnitText('فوج المشاه الثانى'), isTrue);
    expect(s.isOwnUnitText('لواء الاختبار السابع فرقة الاختبار العاشرة'), isFalse);
    expect(s.isOwnUnitText(''), isFalse);
    expect(fuzzyKeyword('العدد').hasMatch('العسدد/'), isTrue);
    expect(fuzzyKeyword('التاريخ').hasMatch('التاريسخ :'), isTrue);
  });

  test('تراجع عن الاعتماد: ترجع للمراجعة وتطلع من السجل، والتسلسل يتعاد', () async {
    final s = await ArchiveStore.open(root);
    final f = s.addFolder(s.addSection(s.addYear(2026).id, 'الادارة').id, 'تعاميم', '1/2/1');
    final a = await s.addDoc(f, DocKind.outgoing, [page1], number: '1', date: '2026/12/01', subject: 'م', unit: 'و');
    final b = await s.addDoc(f, DocKind.outgoing, [page1], number: '2', date: '2026/12/02', subject: 'م', unit: 'و');
    s.approve(a);
    s.approve(b);
    expect(s.seqOf(b), 2);
    s.unapprove(a);
    expect(a.status, DocStatus.pending);
    expect(s.approvedOf(f), [b]);
    expect(s.seqOf(b), 1);
    s.approve(a);
    expect(s.approvedOf(f).length, 2);
  });

  test('تغيير المراجع: اسم القسم ينقل مجلده ووثائقه، واسم وحدتي يحدّث الصادرة القديمة', () async {
    final s = await ArchiveStore.open(root);
    final sep = Platform.pathSeparator;
    s.ownUnit = 'لواء غلط';
    final sec = s.addSection(s.addYear(2026).id, 'الادارة');
    final f = s.addFolder(sec.id, 'عام', '47/1');
    final out = await s.addDoc(f, DocKind.outgoing, [page1, page2], number: '812', date: '2026/12/01', subject: 'م');
    final inc = await s.addDoc(f, DocKind.incoming, [page1], number: '5', unit: 'السرية الأولى', date: '2026/12/01', subject: 'م');
    expect(out.unit, 'لواء غلط');
    s.approve(out);
    s.approve(inc);
    await s.save();
    expect(Directory('${root.path}${sep}2026${sep}الادارة').existsSync(), isTrue);
    final moved = await s.renameSection(sec, 'الإدارة والقلم');
    await s.save();
    expect(moved, [f]);
    expect(s.folderPath(f), startsWith('2026${sep}الإدارة والقلم$sep'));
    for (final d in [out, inc]) {
      expect(d.pages.first, startsWith(s.folderPath(f)));
      for (final p in d.pages) {
        expect(await s.pageExists(p), isTrue);
      }
    }
    expect(Directory('${root.path}${sep}2026${sep}الادارة').existsSync(), isFalse);
    expect(() => s.renameSection(sec, ''), throwsStateError);
    expect(s.changeOwnUnit('فوج المثال الأول'), 1);
    expect(out.unit, 'فوج المثال الأول');
    expect(inc.unit, 'السرية الأولى', reason: 'الواردة ما تتغير');
    expect(s.ownCodes, isNot(contains('لواء غلط')), reason: 'الاسم الغلط ما يتعلمه');
  });

  test('سجل أرقام الكتب لكل قسم: صادرة وحده وواردة وحده، من الترحيل، بالأعمدة المطلوبة', () async {
    final s = await ArchiveStore.open(root);
    final sec = s.addSection(s.addYear(2026).id, 'الادارة');
    final f1 = s.addFolder(sec.id, 'عام', '47/1');
    final f2 = s.addFolder(sec.id, 'تعاميم', '2/7');
    s.ownUnit = 'فوج المثال الأول';
    final a = await s.addDoc(f1, DocKind.outgoing, [page1], number: '812', date: '2026/12/20', subject: 'تعميم');
    final b = await s.addDoc(f2, DocKind.incoming, [page1], number: '5', date: '2026/12/02', subject: 'طلب', unit: 'السرية الأولى');
    await s.addDoc(f2, DocKind.incoming, [page2], number: '6', date: '2026/12/03', subject: 'ما معتمد', unit: 'س');
    s.approve(a);
    s.approve(b);
    final out = sectionBookRows(s, sec, DocKind.outgoing);
    expect(out.first, ['ت', 'الدائرة الصادر منها الكتاب', 'رقم الكتاب', 'تاريخ الكتاب', 'الموضوع', 'اسم الاضبارة', 'رقم الاضبارة', 'الملاحظات']);
    expect(out.length, 2);
    expect(out[1][0], '١');
    expect(out[1][1], 'فوج المثال الأول');
    expect(plainNumber(out[1][2]), '٨١٢');
    expect(out[1][3], '٢٠٢٦/١٢/٢٠');
    expect(out[1][4], 'تعميم');
    expect(out[1][5], 'عام');
    expect(plainNumber(out[1][6]), '٤٧/١');
    expect(out[1][7], '');
    final inc = sectionBookRows(s, sec, DocKind.incoming);
    expect(inc.length, 2, reason: 'غير المعتمد ما يدخل');
    expect(inc[1][1], 'السرية الأولى');
    final files = await writeSectionBooks(s, sec);
    expect(files.map((f) => f.uri.pathSegments.last), ['سجل أرقام الكتب الصادرة - الادارة.xlsx', 'سجل أرقام الكتب الواردة - الادارة.xlsx']);
    for (final f in files) {
      expect(f.existsSync(), isTrue);
    }
    await s.renameSection(sec, 'الإدارة');
    final again = await writeSectionBooks(s, sec);
    final names = again.first.parent.listSync().map((e) => e.uri.pathSegments.last).where((n) => n.startsWith('سجل أرقام')).toList()..sort();
    expect(names, ['سجل أرقام الكتب الصادرة - الإدارة.xlsx', 'سجل أرقام الكتب الواردة - الإدارة.xlsx'], reason: 'الاسم القديم انشال');
  });
}
