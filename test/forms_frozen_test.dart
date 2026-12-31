import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart' show getCrc32;
import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/archive/archive_cover.dart';
import 'package:nexa/core/archive/archive_excel.dart';
import 'package:nexa/core/archive/archive_index.dart';
import 'package:nexa/core/archive/archive_store.dart';
import 'package:nexa/core/archive/archive_text.dart';
import 'package:nexa/core/archive/manual_doc.dart';
import 'package:nexa/core/ooxml/package.dart';
import 'package:nexa/core/tables/table_source.dart';
import 'package:xml/xml.dart';

/// النماذج المرجعية الأربعة ثابتة (طلب عباس 31 ديسمبر 2026): نموذج الترحيل، الواجهة، فهرس الأضابير، سجل الصادر والوارد.
/// البرنامج يملأ خاناتها فقط، والجدول (أعمدته وعرضها وعناوينه ودمجه وورقته) يبقى كما هو إلا إذا بدّل المستخدم المرجع.
/// تغيير متعمد لنموذج جاهز: حدّث البصمة هنا بعد موافقته.
void main() {
  Uint8List asset(String n) => File('assets/templates/$n').readAsBytesSync();
  final sep = Platform.pathSeparator;

  test('ملفات النماذج الجاهزة لم تتغير', () {
    expect({for (final n in ['register_c.xlsx', 'cover.docx', 'index.docx']) n: getCrc32(asset(n))},
        {'register_c.xlsx': 4208199516, 'cover.docx': 3702241702, 'index.docx': 536100957});
    expect(sectionBookHeader, ['ت', 'الدائرة الصادر منها الكتاب', 'رقم الكتاب', 'تاريخ الكتاب', 'الموضوع', 'اسم الاضبارة', 'رقم الاضبارة', 'الملاحظات']);
  });

  Future<(ArchiveStore, ArchiveFolder)> filled() async {
    final s = await ArchiveStore.open(Directory.systemTemp.createTempSync('frozen'));
    s.ownUnit = 'الفوج التجريبي الأول اللواء التجريبي قيادة الفرقة التجريبية';
    await installBuiltinTemplates(s, asset('register_c.xlsx'), asset('index.docx'));
    await installBuiltinCover(s, asset('cover.docx'));
    final y = s.addYear(2027), sec = s.addSection(y.id, 'الإدارة');
    final f = s.addFolder(sec.id, 'نقل وتعيين المراتب', '1/2/2');
    s.addFolder(sec.id, 'نقل وتعيين الضباط', '1/2/1');
    for (var i = 1; i <= 45; i++) {
      final d = await s.addDoc(f, i.isEven ? DocKind.outgoing : DocKind.incoming, const [],
          number: '${100 + i}', date: '2027/01/0${1 + i % 9}', subject: i == 7 ? 'موضوع طويل جداً ${'كلمة ' * 30}' : 'موضوع $i', unit: i.isEven ? '' : 'جهة $i');
      if (i.isEven) await s.updateDoc(d, unit: s.ownUnit);
      s.approve(d);
    }
    await s.save();
    return (s, f);
  }

  /// نسخة للنظر إليها كصورة بعد الفحص.
  void keep(String n, List<int> bytes) {
    Directory('build/test_out/responsive').createSync(recursive: true);
    File('build/test_out/responsive/$n').writeAsBytesSync(bytes);
  }

  String one(XmlNode doc, String name) => descendantsNamed(doc, name).map((e) => e.toXmlString()).join('\n');

  test('نموذج الترحيل: الأعمدة وعرضها وعناوينها ودمجها وتنسيقها وإعداد الورقة مثل المرجع بعد 45 كتاباً', () async {
    final (s, f) = await filled();
    final bytes = (await writeRegisters(s, f)).single.readAsBytesSync();
    keep('frozen_register.xlsx', bytes);
    const path = 'xl/worksheets/sheet1.xml';
    final a = OoxmlPackage(asset('register_c.xlsx')), b = OoxmlPackage(bytes);
    final x = a.xml(path)!, y = b.xml(path)!;
    for (final n in ['cols', 'mergeCells', 'pageMargins', 'pageSetup', 'headerFooter', 'sheetFormatPr']) {
      expect(one(y, n), one(x, n), reason: n);
    }
    XmlElement row(XmlDocument d, int r) => descendantsNamed(d, 'row').firstWhere((e) => attr(e, 'r') == '$r');
    List<String?> look(XmlDocument d, int r) => [for (final c in childrenNamed(row(d, r), 'c').take(6)) attr(c, 's')];
    for (final r in [1, 2]) {
      expect(look(y, r), look(x, r), reason: 'تنسيق صف العناوين $r');
      expect(attr(row(y, r), 'ht'), attr(row(x, r), 'ht'), reason: 'ارتفاع صف العناوين $r');
    }
    // كل صف كتاب بتنسيق صف البيانات الأول بالمرجع، والارتفاع لا يقل عنه
    for (var r = 3; r < 48; r++) {
      expect(look(y, r), look(x, 3), reason: 'صف $r');
      expect(double.parse(attr(row(y, r), 'ht') ?? '18'), greaterThanOrEqualTo(18));
    }
    final ra = loadTableFile('a.xlsx', asset('register_c.xlsx')).sheets.first.rows, rb = loadTableFile('b.xlsx', bytes).sheets.first.rows;
    expect(rb[1].take(6), ra[1].take(6), reason: 'العناوين نفسها');
    expect([for (final r in rb.skip(2)) if (r.any((v) => v.trim().isNotEmpty)) 1].length, 45, reason: 'صف لكل كتاب');
    // جداول الأنماط والخطوط: ما موجود في المرجع يبقى بترتيبه
    List<String> xf(OoxmlPackage p) => [for (final e in descendantsNamed(p.xml('xl/styles.xml')!, 'cellXfs').take(1)) for (final q in childrenNamed(e, 'xf')) q.toXmlString()];
    expect(xf(b).take(xf(a).length), xf(a));
  });

  test('عنوان نموذج الترحيل: اسم قصير بخط المرجع، والطويل يصغر حتى تبقى السنة ظاهرة، والمربع بمكانه', () async {
    final (s, f) = await filled();
    Future<(String, String, String)> title(String name) async {
      await s.renameFolder(f, name, f.number);
      final d = OoxmlPackage((await writeRegisters(s, f)).single.readAsBytesSync()).xml('xl/drawings/drawing1.xml')!;
      final p = descendantsNamed(d, 'p').firstWhere((p) => descendantsNamed(p, 't').any((t) => t.innerText.contains('لسنة')));
      final a = d.rootElement.childElements.firstWhere((a) => descendantsNamed(a, 'p').contains(p));
      return (attr(descendantsNamed(p, 'rPr').first, 'sz')!, descendantsNamed(p, 't').map((t) => t.innerText).join(), one(a, 'xfrm'));
    }

    final short = await title('عام'), long = await title('التقارير واللجان الطبية والمراجعات الخاصة بالمراتب');
    expect(short.$1, '1400');
    expect(int.parse(long.$1), inInclusiveRange(800, 1200));
    expect(long.$2, endsWith('لسنة ٢٠٢٧'));
    expect(long.$3, short.$3);
  });

  test('الواجهة: القيم فقط تُكتب، والإطار والخطوط والفقرات والورقة مثل المرجع', () async {
    final (s, f) = await filled();
    final file = (await writeCover(s, f)) ?? File('${s.root.path}$sep${coverPath(s, f)}');
    final x = OoxmlPackage(asset('cover.docx')).xml('word/document.xml')!, y = OoxmlPackage(file.readAsBytesSync()).xml('word/document.xml')!;
    keep('frozen_cover.docx', file.readAsBytesSync());
    String shape(XmlDocument d) {
      final c = d.copy();
      for (final t in descendantsNamed(c, 't').toList()) {
        t.children.clear();
        t.attributes.clear();
      }
      return c.toXmlString().replaceAll('<w:t></w:t>', '<w:t/>');
    }

    expect(shape(y), shape(x));
    final text = descendantsNamed(y, 't').map((t) => t.innerText).join(' ');
    expect(text, allOf(contains('نقل وتعيين المراتب'), contains('الإدارة'), contains('45'), isNot(contains('[['))));
  });

  test('فهرس الأضابير: شبكة الجدول وعناوينه وورقته مثل المرجع، وصف لكل إضبارة بتنسيق صف المرجع', () async {
    final (s, _) = await filled();
    final files = await writeIndex(s, s.years.single);
    keep('frozen_index.docx', files.single.readAsBytesSync());
    final x = OoxmlPackage(asset('index.docx')).xml('word/document.xml')!, y = OoxmlPackage(files.single.readAsBytesSync()).xml('word/document.xml')!;
    final ta = descendantsNamed(x, 'tbl').first, tb = descendantsNamed(y, 'tbl').first;
    for (final n in ['tblPr', 'tblGrid']) {
      expect(childrenNamed(tb, n).single.toXmlString(), childrenNamed(ta, n).single.toXmlString(), reason: n);
    }
    expect(one(y, 'sectPr'), one(x, 'sectPr'));
    final lay = detectIndexLayout(ta), ra = childrenNamed(ta, 'tr').toList(), rb = childrenNamed(tb, 'tr').toList();
    for (var i = 0; i < lay.headerRows; i++) {
      expect(rb[i].toXmlString(), ra[i].toXmlString(), reason: 'صف العناوين $i');
    }
    String cells(XmlElement tr) => [for (final c in childrenNamed(tr, 'tc')) one(c, 'tcPr')].join('|');
    for (var i = 0; i < 2; i++) {
      expect(cells(rb[lay.headerRows + i]), cells(ra[lay.headerRows]), reason: 'صف إضبارة $i');
    }
    expect(rb.length - lay.headerRows, 2 + (lay.totalRow == null ? 0 : ra.length - lay.totalRow!), reason: 'صف لكل إضبارة، والمجموع يبقى');
  });

  test('سجل الصادر والوارد: ملفان بنفس الأعمدة الثمانية، وكل كتاب في سجله', () async {
    final (s, f) = await filled();
    final files = await writeSectionBooks(s, s.sectionOf(f));
    expect(files.length, 2);
    for (final (i, x) in files.indexed) {
      keep('frozen_book_$i.xlsx', x.readAsBytesSync());
      final rows = [for (final r in loadTableFile('s.xlsx', x.readAsBytesSync()).sheets.first.rows) if (r.any((v) => v.trim().isNotEmpty)) r];
      expect(rows.first.take(8), sectionBookHeader);
      expect(rows.length - 1, i == 0 ? 22 : 23);
    }
  });

  test('التقسيم كما في جهاز عباس: السنة ← القسم (أضابيره وسجلاه وفهرسه) ← الإضبارة (نموذجها وواجهتها ومجلدا المصورة)، بأرقام عربية مهما كُتب الرقم', () async {
    final s = await ArchiveStore.open(Directory.systemTemp.createTempSync('tree'));
    s.ownUnit = 'الفوج التجريبي';
    await installBuiltinTemplates(s, asset('register_c.xlsx'), asset('index.docx'));
    await installBuiltinCover(s, asset('cover.docx'));
    final y = s.addYear(2026);
    // رقم مكتوب بالإنكليزي وآخر بالعربي: نفس الشكل
    for (final (name, number, n) in [('عام', '1/47', '5'), ('نقل وتعيين المراتب', '١/٢/٢', '6')]) {
      final f = ensureFolder(s, y.id, number, section: 'الإدارة', name: name);
      final page = File('${s.root.path}${sep}p.jpg')..writeAsBytesSync([1, 2, 3]);
      for (final kind in DocKind.values) {
        final r = await addManualDoc(s, f, kind, number: n, date: '2026/12/31', subject: 'م', unit: 'جهة', pages: [page]);
        expect(r.approved, isTrue);
      }
    }
    await s.save();
    for (final f in s.folders) {
      await writeRegisters(s, f);
    }
    await writeSectionBooks(s, s.sections.single);
    await writeIndex(s, y);
    List<String> names(String rel) => [for (final e in Directory('${s.root.path}$sep$rel').listSync()) e.path.split(sep).last]..sort();
    expect(names('2026'), ['الإدارة']);
    expect(names('2026${sep}الإدارة'), unorderedEquals([
      'عام - ١-٤٧', 'نقل وتعيين المراتب - ١-٢-٢', 'سجل أرقام الكتب الصادرة - الإدارة.xlsx', 'سجل أرقام الكتب الواردة - الإدارة.xlsx', 'فهرس أضابير الإدارة 2026.docx', //
    ]));
    expect(names('2026${sep}الإدارة${sep}عام - ١-٤٧'), unorderedEquals(['كتب مصورة صادرة صنف ج', 'كتب مصورة واردة صنف ج', 'اضبارة عام ١-٤٧.xlsx', 'واجهة اضبارة عام ١-٤٧.docx']));
    expect(names('2026${sep}الإدارة${sep}عام - ١-٤٧${sep}كتب مصورة واردة صنف ج'), ['٥.jpg']);
    // إضبارة انكتب رقمها بالإنكليزي بإصدار سابق: يرجع مجلدها للشكل نفسه بأول فتح، وصورها معها
    final old = s.folders.first..number = '1/47';
    await s.dir('2026${sep}الإدارة${sep}عام - ١-٤٧').rename(s.dir(s.folderPath(old)).path);
    for (final d in s.docs.where((d) => d.folderId == old.id)) {
      d.pages.setAll(0, [for (final x in d.pages) x.replaceFirst('عام - ١-٤٧', 'عام - 1-47')]);
    }
    expect((await s.fixFolderNumbers()).single.id, old.id);
    await s.save();
    expect(names('2026${sep}الإدارة'), allOf(contains('عام - ١-٤٧'), isNot(contains('عام - 1-47'))));
    for (final d in s.docs) {
      expect(await s.pageExists(d.pages.single), isTrue);
    }
    expect(await s.fixFolderNumbers(), isEmpty);
  });

  test('مرجع المستخدم لا يُلمس: ملفه يبقى بايتاً بايتاً بعد الكتابة وإعادة الفتح، ولا يتبدل إلا إذا بدّله', () async {
    final (s, f) = await filled();
    await attachCoverTemplate(s, 'واجهتي.docx', asset('cover.docx')); // واجهة اختارها المستخدم
    final tplFiles = [
      for (final e in Directory('${s.root.path}${sep}نماذج').listSync(recursive: true))
        if (e is File) e,
    ];
    expect(tplFiles, isNotEmpty);
    final before = {for (final e in tplFiles) e.path: getCrc32(e.readAsBytesSync())};
    await writeRegisters(s, f);
    await writeIndex(s, s.years.single);
    await writeSectionBooks(s, s.sectionOf(f));
    await s.save();
    final s2 = await ArchiveStore.open(s.root);
    await installBuiltinTemplates(s2, asset('register_c.xlsx'), asset('index.docx'));
    await installBuiltinCover(s2, asset('cover.docx'));
    await writeRegisters(s2, s2.folders.first);
    expect({for (final e in tplFiles) e.path: getCrc32(e.readAsBytesSync())}, before);
    expect(coverTemplate(s2), endsWith('واجهتي.docx'));
    expect(arabicKey(s2.folders.first.name), isNotEmpty);
  });
}
