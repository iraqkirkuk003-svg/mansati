import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import '../ooxml/package.dart';
import '../tables/table_source.dart' show docxRowCells, docxCellText;
import '../tables/table_writer.dart' show setDocxCellText;
import 'archive_excel.dart' show fillHeaderLines, unitLineOf;
import 'archive_store.dart';
import 'archive_text.dart';
import 'form_names.dart';
import 'template_transfer.dart';
import '../safe_zip.dart';

/// فهرس الأضابير السنوي: صف لكل اضبارة بالسنة (اسمها ورقمها وسنتها وعدد وثائقها الصادرة والواردة
/// المعتمدة، موزعة على درجات التصنيف أ/ب/ج)، وبالآخر صف المجموع.
/// إذا المستخدم ضاف نموذج فهرس (وورد) ينكتب بيه نفسه بتنسيقه، والا نموذج افتراضي بنفس الشكل.

class IndexRow {
  IndexRow(this.folder, this.byGrade);
  final ArchiveFolder folder;
  final Map<String, int> byGrade;
  int get total => byGrade.values.fold(0, (a, b) => a + b);
}

/// مقارنة أرقام الاضابير جزء جزء كأرقام: 1/1 ثم 1/2/1 ثم 1/19/1 ثم 1/47.
int compareFolderNumbers(String a, String b) {
  List<int> parts(String s) =>
      [for (final m in RegExp(r'\d+').allMatches(westernDigits(plainNumber(s)))) int.parse(m[0]!)];
  final x = parts(a), y = parts(b);
  for (var i = 0; i < x.length && i < y.length; i++) {
    if (x[i] != y[i]) return x[i].compareTo(y[i]);
  }
  return x.length.compareTo(y.length);
}

/// صفوف الفهرس لسنة. [grade] = فهرس صنف واحد بس (null = كل الأصناف).
List<IndexRow> indexRows(ArchiveStore s, ArchiveYear year, {String? grade, ArchiveSection? section}) {
  final folders = s.foldersOfYear(year.id).where((f) => section == null || f.sectionId == section.id).toList()
    ..sort((a, b) => compareFolderNumbers(a.number, b.number));
  final rows = <IndexRow>[];
  for (final f in folders) {
    final by = <String, int>{for (final g in ArchiveStore.grades) g: 0};
    for (final d in s.approvedOf(f)) {
      final g = d.grade.isEmpty ? 'ج' : d.grade;
      if (grade != null && g != grade) continue;
      by[g] = (by[g] ?? 0) + 1;
    }
    rows.add(IndexRow(f, by));
  }
  return rows;
}

/// قيم الأعمدة الإضافية في الفهرس (يختارها المستخدم عند نقل المحتوى).
String indexExtra(ArchiveStore s, IndexRow r, String field, {String? grade}) {
  int of(DocKind k) => s.approvedOf(r.folder).where((d) => d.kind == k && (grade == null || (d.grade.isEmpty ? 'ج' : d.grade) == grade)).length;
  return switch (field) {
    'out' => '${of(DocKind.outgoing)}',
    'in' => '${of(DocKind.incoming)}',
    'section' => s.sectionOf(r.folder).name,
    'ownUnit' => s.ownUnitFor(r.folder),
    _ => '',
  };
}

/// نماذج الفهرس: 'all' للفهرس العام، أو صنف (أ/ب/ج) لفهرس ذاك الصنف. المسار نسبةً للأرشيف.
Map<String, String> indexTemplates(ArchiveStore s) =>
    {for (final e in ((s.extra['indexTemplates'] as Map?) ?? {}).entries) '${e.key}': '${e.value}'};

/// التشكيل (يطلع بعنوان الفهرس الافتراضي) — من المرجع.
String formationOf(ArchiveStore s) => (s.extra['formation'] as String?) ?? '';

Future<void> attachIndexTemplate(ArchiveStore s, String scope, String name, Uint8List bytes, {({Map<String, int> cols, Map<String, String> lines})? map}) async {
  final sep = Platform.pathSeparator;
  // [scope]: «all» الفهرس العام، صنف (أ/ب/ج)، أو «y2016» فهرس سنة وحدة (من ملفها القديم)
  final label = scope == 'all'
      ? ''
      : scope.startsWith('y')
          ? ' سنة ${scope.substring(1)}'
          : ' صنف $scope';
  final rel = 'نماذج${sep}فهرس$label$sep${safeName(name)}';
  final file = File('${s.root.path}$sep$rel');
  await file.parent.create(recursive: true);
  if (await file.exists()) {
    final stamp = DateTime.now().toIso8601String().substring(0, 19).replaceAll(':', '-');
    await file.rename('${file.path}.$stamp.قديم');
  }
  await file.writeAsBytes(bytes, flush: true);
  s.extra['indexTemplates'] = {...indexTemplates(s), scope: rel};
  setIndexMap(s, scope, map);
}

String _e(String v) => v.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');

/// فهرس افتراضي (لحد ما يضيف المستخدم نموذجه): نفس الأعمدة، عناوين مدموجة، من اليمين لليسار.
Uint8List defaultIndexDocx(ArchiveStore s, ArchiveYear year, List<IndexRow> rows, {String? grade, ArchiveSection? section}) {
  String run(String t, {bool bold = false, int size = 24}) =>
      '<w:r><w:rPr>${bold ? '<w:b/><w:bCs/>' : ''}<w:rFonts w:ascii="Times New Roman" w:hAnsi="Times New Roman" w:cs="Times New Roman"/>'
      '<w:sz w:val="$size"/><w:szCs w:val="$size"/><w:rtl/></w:rPr><w:t xml:space="preserve">${_e(t)}</w:t></w:r>';
  String para(String t, {bool bold = false, bool center = false, int size = 24}) =>
      '<w:p><w:pPr><w:bidi/>${center ? '<w:jc w:val="center"/>' : ''}</w:pPr>${run(t, bold: bold, size: size)}</w:p>';
  const widths = [600, 3000, 1300, 1100, 1000, 500, 500, 500, 1100];
  String cell(String t, int w, {bool bold = false, String extra = '', bool shade = false}) =>
      '<w:tc><w:tcPr><w:tcW w:w="$w" w:type="dxa"/>$extra${shade ? '<w:shd w:val="clear" w:color="auto" w:fill="D9D9D9"/>' : ''}'
      '<w:vAlign w:val="center"/></w:tcPr>${para(t, bold: bold, center: true, size: 22)}</w:tc>';
  final b = StringBuffer();
  final unit = s.ownUnitOfYear(year.year).trim();
  if (unit.isNotEmpty) b.write(para('الوحدة : $unit', bold: true));
  final form = formationOf(s).trim();
  if (form.isNotEmpty) b.write(para('التشكيل: $form', bold: true));
  if (section != null) b.write(para('القسم : ${section.name}', bold: true));
  b.write(para('فهرس الأضابير${grade == null ? '' : ' للصنف ($grade)'} لعام (${year.year})', bold: true, center: true, size: 28));
  b.write('<w:tbl><w:tblPr><w:bidiVisual/><w:tblW w:w="5000" w:type="pct"/><w:jc w:val="center"/><w:tblBorders>'
      '${['top', 'left', 'bottom', 'right', 'insideH', 'insideV'].map((x) => '<w:$x w:val="single" w:sz="6" w:space="0" w:color="000000"/>').join()}'
      '</w:tblBorders></w:tblPr><w:tblGrid>${widths.map((w) => '<w:gridCol w:w="$w"/>').join()}</w:tblGrid>');
  // صفين عناوين: الأعمدة العادية مدموجة عمودياً، و«العدد حسب درجات التصنيف» فوق أ/ب/ج
  const vr = '<w:vMerge w:val="restart"/>', vc = '<w:vMerge/>';
  b.write('<w:tr><w:trPr><w:tblHeader/></w:trPr>');
  for (final (i, t) in [(0, 'ت'), (1, 'اسم الاضبارة'), (2, 'رقم الاضبارة'), (3, 'تاريخ الاضبارة'), (4, 'عدد الوثائق')]) {
    b.write(cell(t, widths[i], bold: true, extra: vr, shade: true));
  }
  b.write(cell('العدد حسب درجات التصنيف', 1500, bold: true, extra: '<w:gridSpan w:val="3"/>', shade: true));
  b.write(cell('الملاحظات', widths[8], bold: true, extra: vr, shade: true));
  b.write('</w:tr><w:tr><w:trPr><w:tblHeader/></w:trPr>');
  for (var i = 0; i < 5; i++) {
    b.write(cell('', widths[i], extra: vc, shade: true));
  }
  for (final g in ArchiveStore.grades) {
    b.write(cell(g, 500, bold: true, shade: true));
  }
  b.write(cell('', widths[8], extra: vc, shade: true));
  b.write('</w:tr>');
  String n(int v) => v == 0 ? '' : '$v';
  for (var i = 0; i < rows.length; i++) {
    final r = rows[i];
    final vals = ['${i + 1}', r.folder.name, rtlNumber(plainNumber(r.folder.number)), '${year.year}', '${r.total}',
      for (final g in ArchiveStore.grades) n(r.byGrade[g] ?? 0), ''];
    b.write('<w:tr>${[for (var c = 0; c < vals.length; c++) cell(vals[c], widths[c])].join()}</w:tr>');
  }
  final tot = <String, int>{for (final g in ArchiveStore.grades) g: rows.fold(0, (a, r) => a + (r.byGrade[g] ?? 0))};
  final totVals = ['', 'المجموع', '', '', '${rows.fold(0, (a, r) => a + r.total)}', for (final g in ArchiveStore.grades) n(tot[g]!), ''];
  b.write('<w:tr>${[for (var c = 0; c < totVals.length; c++) cell(totVals[c], widths[c], bold: true)].join()}</w:tr>');
  b.write('</w:tbl><w:p/>');

  final a = Archive();
  void add(String name, String c) => a.add(ArchiveFile.bytes(name, utf8.encode(c)));
  add('[Content_Types].xml', '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
      '<Default Extension="xml" ContentType="application/xml"/>'
      '<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>'
      '</Types>');
  add('_rels/.rels', '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>'
      '</Relationships>');
  add('word/document.xml', '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>$b'
      '<w:sectPr><w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="1134" w:right="1134" w:bottom="1134" w:left="1134" '
      'w:header="709" w:footer="709" w:gutter="0"/><w:bidi/></w:sectPr></w:body></w:document>');
  return Uint8List.fromList(ZipEncoder().encodeBytes(a));
}

/// أعمدة نموذج الفهرس كما فهمها النظام من عناوينه (رقم عمود الشبكة لكل حقل).
class IndexLayout {
  final cols = <String, int>{}; // seq name number date count notes + الأصناف (أ ب ج)
  int headerRows = 0; // كم صف عناوين
  int? totalRow;
  bool get usable => cols.containsKey('name') || cols.containsKey('number');
}

/// جدول الفهرس في النموذج: أول جدول تُفهم عناوينه، وإلا أكبر جدول (المستخدم يختار أعمدته).
(int, XmlElement)? indexTable(XmlDocument doc) {
  final all = descendantsNamed(doc, 'tbl').toList();
  (int, XmlElement)? big;
  var most = 0;
  for (var i = 0; i < all.length; i++) {
    final lay = detectIndexLayout(all[i]);
    if (lay.usable && lay.headerRows > 0) return (i, all[i]);
    final trs = childrenNamed(all[i], 'tr');
    final n = trs.isEmpty ? 0 : docxRowCells(trs.first).length;
    if (n > most) {
      most = n;
      big = (i, all[i]);
    }
  }
  return big;
}

/// [atLeast]: أقل عدد لصفوف العناوين (نموذج لا يعرف البرنامج عناوينه: صفه الأول عناوين).
IndexLayout detectIndexLayout(XmlElement tbl, {int atLeast = 0}) {
  final lay = IndexLayout();
  final trs = childrenNamed(tbl, 'tr').toList();
  for (var r = 0; r < trs.length && r < 4; r++) {
    var header = false;
    for (final c in docxRowCells(trs[r])) {
      final t = arabicKey(docxCellText(c.tc));
      if (t.isEmpty) continue;
      String? f;
      if (t == 'ت' || t == 'م' || t.contains('تسلسل')) {
        f = 'seq';
      } else if (t.contains('اسم')) {
        f = 'name';
      } else if (t.contains('رقم')) {
        f = 'number';
      } else if (t.contains('تاريخ') || t == 'السنه') {
        f = 'date';
      } else if (t.contains('درجات') || t.contains('تصنيف')) {
        header = true; // فوق أعمدة الأصناف
        continue;
      } else if (t.contains('عدد')) {
        f = 'count';
      } else if (t.contains('ملاحظ')) {
        f = 'notes';
      } else if (ArchiveStore.grades.map(arabicKey).contains(t) || t == 'ا') {
        f = t == 'ا' ? 'أ' : ArchiveStore.grades.firstWhere((g) => arabicKey(g) == t);
      }
      if (f != null) {
        header = true;
        lay.cols.putIfAbsent(f, () => c.start);
      }
    }
    if (!header) break;
    lay.headerRows = r + 1;
  }
  if (lay.headerRows < atLeast) lay.headerRows = atLeast;
  for (var r = lay.headerRows; r < trs.length; r++) {
    if (docxRowCells(trs[r]).any((c) => arabicKey(docxCellText(c.tc)) == 'المجموع')) {
      lay.totalRow = r;
      break;
    }
  }
  return lay;
}

/// يملي نموذج الفهرس مال المستخدم: يشيل صفوف السنة القديمة ويكتب صف لكل اضبارة بنفس تنسيق
/// أول صف بيانات، ويحدّث صف المجموع، ويغيّر السنة بالعنوان («لعام (2019)» ← السنة الحالية).
/// يرجع null إذا ما فهم الجدول (حتى ينطلع الافتراضي).
/// [unit] و[formation] ينكتبون بس إذا سطورهم فارغة بالنموذج (النموذج المرجعي).
/// [map]: الأعمدة والأسطر كما اختارها المستخدم عند نقل المحتوى، و[extra] قيم حقولها الإضافية، و[head] قيم أعلى الورقة.
Uint8List? fillIndexTemplate(Uint8List bytes, ArchiveYear year, List<IndexRow> rows,
    {String unit = '',
    String formation = '',
    ({Map<String, int> cols, Map<String, String> lines})? map,
    String Function(IndexRow r, String field)? extra,
    Map<String, String> head = const {}}) {
  final pkg = OoxmlPackage(bytes);
  const path = 'word/document.xml';
  final doc = pkg.xml(path);
  if (doc == null) return null;
  final found = indexTable(doc);
  if (found == null) return null;
  final (sheet, tbl) = found;
  final lay = detectIndexLayout(tbl, atLeast: map == null ? 0 : 1);
  if (map == null && (!lay.usable || lay.headerRows == 0)) return null;
  final skip = <String>{};
  if (map != null) {
    lay.cols
      ..clear()
      ..addAll(map.cols);
    final lines = templateLines('فهرس.docx', bytes, sheet: sheet, tables: false), custom = <String, String>{};
    for (final f in headLabels.keys) {
      final to = map.lines[f] ?? '', auto = autoIndexLine(f, lines);
      if (to.isNotEmpty && to == auto) continue;
      skip.add(f);
      if (to.isNotEmpty) custom[f] = to;
    }
    applyDocLines(doc, sheet, custom, head);
  }
  final trs = childrenNamed(tbl, 'tr').toList();
  final dataEnd = lay.totalRow ?? trs.length;
  final old = trs.sublist(lay.headerRows, dataEnd);
  final model = (old.isNotEmpty ? old.first : (lay.totalRow != null ? trs[lay.totalRow!] : trs[lay.headerRows - 1])).copy();
  for (final h in descendantsNamed(model, 'tblHeader').toList()) {
    h.parent?.children.remove(h);
  }
  for (final v in descendantsNamed(model, 'vMerge').toList()) {
    v.parent?.children.remove(v);
  }
  final anchor = lay.totalRow != null ? trs[lay.totalRow!] : null;
  for (final r in old) {
    tbl.children.remove(r);
  }
  // حقلان اختيرا لعمود واحد يُكتبان معاً
  final cells = <int, List<(String, String)>>{};
  void put(XmlElement tr, String field, String value) {
    final col = lay.cols[field];
    if (col == null) return;
    final v = joinFields((cells[col] ??= [])..add((field, value)));
    for (final c in docxRowCells(tr)) {
      if (col >= c.start && col < c.start + c.span) setDocxCellText(c.tc, v, highlight: false);
    }
  }

  String n(int v) => v == 0 ? '' : '$v';
  for (var i = 0; i < rows.length; i++) {
    final r = rows[i];
    final tr = model.copy();
    cells.clear();
    for (final c in docxRowCells(tr)) {
      setDocxCellText(c.tc, '', highlight: false);
    }
    put(tr, 'seq', '${i + 1}');
    put(tr, 'name', stripNumberFromName(r.folder.name, r.folder.number));
    put(tr, 'number', rtlNumber(westernDigits(folderNumberOnly(r.folder.number))));
    put(tr, 'date', '${year.year}');
    put(tr, 'count', '${r.total}');
    for (final g in ArchiveStore.grades) {
      put(tr, g, n(r.byGrade[g] ?? 0));
    }
    for (final f in const ['out', 'in', 'section', 'ownUnit']) {
      if (extra != null && lay.cols.containsKey(f)) put(tr, f, extra(r, f));
    }
    if (anchor != null) {
      tbl.children.insert(tbl.children.indexOf(anchor), tr);
    } else {
      tbl.children.add(tr);
    }
  }
  if (anchor != null) {
    cells.clear();
    put(anchor, 'count', '${rows.fold(0, (a, r) => a + r.total)}');
    for (final g in ArchiveStore.grades) {
      put(anchor, g, n(rows.fold(0, (a, r) => a + (r.byGrade[g] ?? 0))));
    }
    for (final f in const ['out', 'in']) {
      if (extra != null && lay.cols.containsKey(f)) put(anchor, f, n(rows.fold(0, (a, r) => a + (int.tryParse(extra(r, f)) ?? 0))));
    }
  }
  // السنة بالعنوان (خارج الجدول): «لعام (2019)» ← السنة
  for (final p in skip.contains('h.year') ? const <XmlElement>[] : descendantsNamed(doc, 'p')) {
    if (p.ancestors.any((a) => a is XmlElement && a.name.local == 'tbl')) continue;
    final text = descendantsNamed(p, 't').map((t) => t.innerText).join();
    if (!RegExp(r'(لعام|العام|سنة|لسنة)').hasMatch(text)) continue;
    for (final t in descendantsNamed(p, 't')) {
      final v = t.innerText;
      final nv = v.replaceAll(RegExp(r'(19|20)\d\d'), '${year.year}');
      if (nv != v) {
        t.children
          ..clear()
          ..add(XmlText(nv));
      }
    }
  }
  blankSignatureBoxes(doc);
  fillHeaderLines(descendantsNamed(doc, 'p').where((p) => !p.ancestors.any((a) => a is XmlElement && a.name.local == 'tbl')),
      folderName: '', folderNumber: '', year: year.year, unit: unit, formation: formation, skip: skip);
  final archive = openZip(bytes);
  final out = Archive();
  for (final f in archive.files) {
    if (f.name == path) {
      out.add(ArchiveFile.bytes(path, utf8.encode(doc.toXmlString())));
    } else {
      out.add(f);
    }
  }
  return Uint8List.fromList(ZipEncoder().encodeBytes(out));
}

/// مربع توقيع: أسطر (الرتبة، الاسم، …) وآخرها عنوان المنصب، وما بيها «:» (مو مثل «الوحدة :»).
bool isSignatureBox(List<String> lines) {
  final l = [for (final x in lines) if (x.trim().isNotEmpty) x];
  return l.length >= 2 && !l.any((x) => x.contains(':') || x.contains('：'));
}

/// يفرّغ مجموعة التواقيع بالنموذج: الرتبة والاسم ينشالون (السطر يبقى فارغ للتوقيع)، ويبقى بس
/// عنوان المنصب (مثل «امر الوحدة المباشر»). [boxes] = عناصر مربعات النص، [paraName] = اسم الفقرة.
int blankSignatureLines(Iterable<XmlElement> boxes) {
  var n = 0;
  for (final box in boxes) {
    final ps = descendantsNamed(box, 'p').toList();
    final texts = [for (final p in ps) descendantsNamed(p, 't').map((t) => t.innerText).join()];
    if (!isSignatureBox(texts)) continue;
    final last = texts.lastIndexWhere((t) => t.trim().isNotEmpty);
    for (var i = 0; i < last; i++) {
      for (final t in descendantsNamed(ps[i], 't')) {
        if (t.innerText.isEmpty) continue;
        t.children.clear();
        n++;
      }
    }
  }
  return n;
}

/// وورد: مربعات النص (التواقيع تحت الفهرس أو السجل).
int blankSignatureBoxes(XmlDocument doc) => blankSignatureLines(descendantsNamed(doc, 'txbxContent'));

/// مسار فهرس السنة: بمجلد السنة نفسه.
/// فهرس السنة كلها بمجلد السنة (الإصدارات القبلها): ينشال وحده، والفهرس صار لكل قسم بمجلده.
String indexPath(ArchiveYear y, {String? grade}) =>
    '${y.year}${Platform.pathSeparator}${safeName('فهرس الأضابير ${y.year}${grade == null ? '' : ' - صنف $grade'}')}.docx';

/// بداية اسم فهرس القسم بمجلده.
const sectionIndexPrefix = 'فهرس أضابير ';

/// فهرس أضابير القسم بمجلد القسم: «2026/الإدارة/فهرس أضابير الإدارة 2026.docx» (طلب عباس 28 ديسمبر 2026).
String sectionIndexPath(ArchiveYear y, ArchiveSection sec, {String? grade}) =>
    '${y.year}${Platform.pathSeparator}${safeName(sec.name)}${Platform.pathSeparator}'
    '${safeName('$sectionIndexPrefix${sec.name} ${y.year}${grade == null ? '' : ' - صنف $grade'}')}.docx';

/// يكتب فهرس أضابير كل قسم بالسنة بمجلده (العام، وفهرس لكل صنف إله نموذج خاص). يرجع الملفات.
/// فهرس السنة القديم بمجلد السنة، وفهرس قسم باسم قديم، ينشالون.
Future<List<File>> writeIndex(ArchiveStore s, ArchiveYear y) async {
  final sep = Platform.pathSeparator;
  final tpls = indexTemplates(s);
  final out = <File>[];
  final secs = s.sectionsOf(y.id).toList();
  for (final sec in secs) {
    for (final scope in ['all', ...ArchiveStore.grades.where(tpls.containsKey)]) {
      final grade = scope == 'all' ? null : scope;
      final rows = indexRows(s, y, grade: grade, section: sec);
      Uint8List? bytes;
      // فهرس السنة الخاص (من ملفها القديم) يغلب على العام
      final own = scope == 'all' ? tpls['y${y.year}'] : null;
      final t = own != null && await File('${s.root.path}$sep$own').exists() ? own : tpls[scope];
      if (t != null && await File('${s.root.path}$sep$t').exists()) {
        try {
          bytes = fillIndexTemplate(await File('${s.root.path}$sep$t').readAsBytes(), y, rows,
              unit: unitLineOf(s, rows.map((r) => r.folder), section: sec),
              formation: formationOf(s),
              map: t == tpls[scope] ? indexMapOf(s, scope) : null,
              extra: (r, f) => indexExtra(s, r, f, grade: grade),
              head: headValues(s, section: sec, grade: grade ?? ''));
        } catch (_) {}
      }
      bytes ??= defaultIndexDocx(s, y, rows, grade: grade, section: sec);
      final f = File('${s.root.path}$sep${sectionIndexPath(y, sec, grade: grade)}');
      await f.parent.create(recursive: true);
      await keepUserFile(s, sec.id, indexBase(sec, y.year), f);
      await writeFileAtomic(f, bytes);
      out.add(f);
    }
  }
  // القديم: فهرس السنة بمجلد السنة، وفهرس قسم باسم/صنف ما بقى
  final keep = {for (final f in out) f.path};
  // (مرة واحدة لكل سنة: بعدها ملف بهذا الاسم وضعه المستخدم بنفسه يبقى)
  final done = {for (final x in (s.extra['yearIndexGone'] as List?) ?? const []) '$x'};
  if (!done.contains(y.id)) s.extra['yearIndexGone'] = [...done, y.id];
  for (final g in done.contains(y.id) ? const <String?>[] : [null, ...ArchiveStore.grades]) {
    final old = File('${s.root.path}$sep${indexPath(y, grade: g)}');
    try {
      if (await old.exists()) await old.delete();
    } catch (_) {}
  }
  for (final sec in secs) {
    noteForms(s, sec.id, [indexBase(sec, y.year)]);
    await dropForms(Directory('${s.root.path}$sep${y.year}$sep${safeName(sec.name)}'), [for (final b in notedForms(s, sec.id)) if (b.startsWith(sectionIndexPrefix)) b], keep: keep);
  }
  return out;
}
