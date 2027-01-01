import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import '../checker/checker.dart' show CellEdit;
import '../ooxml/package.dart';
import '../ooxml/xlsx_parser.dart' show colIndexOfRef, colName;
import '../tables/table_source.dart';
import '../tables/table_writer.dart';
import '../tables/xlsx_builder.dart';
import 'archive_cover.dart' show writeCover;
import 'archive_index.dart' show attachIndexTemplate, blankSignatureBoxes, blankSignatureLines, indexTemplates;
import 'archive_store.dart';
import 'archive_text.dart';
import 'form_names.dart';
import 'template_transfer.dart';
import '../safe_zip.dart';

/// نموذج الترحيل (إكسل أو وورد): المستخدم يختار أي جدول، والنظام يتعرف على أعمدته من عناوينها
/// (ويقدر يغيّر الربط بنفسه)، وسجل الترحيل ينكتب بنفس النموذج وتنسيقه.

const _keywords = {
  'seq': ['التسلسل', 'تسلسل', 'ت', 'م', 'الرقم التسلسلي'],
  'number': ['رقم الوثيقة', 'رقم الكتاب', 'العدد', 'رقم الكتاب الصادر', 'رقم الكتاب الوارد', 'رقم'],
  'date': ['تاريخ الوثيقة', 'تاريخ الكتاب', 'تاريخ الاصدار', 'تاريخ الإصدار', 'التاريخ', 'تاريخ'],
  'subject': ['موضوع الوثيقة', 'الموضوع', 'موضوع الكتاب', 'موضوع'],
  'unit': [
    'اسم الدائرة التي انشأت الوثيقة', 'الدائرة التي انشأت الوثيقة', 'اسم الدائرة', 'الدائرة',
    'اسم القسم/الوحدة', 'القسم/الوحدة', 'الوحدة', 'القسم', 'الجهة', 'اسم الوحدة', 'الجهة المرسلة', 'الجهة المرسل اليها',
  ],
  // عمود الملاحظات: ينقرا منه صادرة/واردة وقت التعلم من سجل معبّى، بس ما ينكتب بيه شي بالترحيل
  'kind': ['النوع', 'نوع الوثيقة', 'صادر/وارد', 'صادرة/واردة', 'الملاحظات', 'ملاحظات'],
  // اسم الاضبارة قبل رقمها (حتى «اسم الاضبارة» ما ينحسب رقم)
  'folderName': ['اسم الاضبارة'],
  'fileRef': ['رقم الاضبارة', 'الاضبارة', 'اضبارة'],
  'grade': ['الصنف', 'صنف الوثيقة', 'درجة التصنيف'],
  'ownUnit': ['اسم الوحدة الكامل'],
  'year': ['السنة'],
  'inRef': ['رقم الوارد', 'تسلسل الوارد'],
};

/// يقرا نموذج إكسل ويخمّن ربط الأعمدة من العناوين (المستخدم يراجعه ويعدّله قبل الاعتماد).
/// يرجع null إذا ما لكى صف عناوين.
/// [learned] = عناوين صححها المستخدم قبل (عنوان ← حقل): تغلب على التخمين.
/// [any]: جدول بعناوين لا يعرفها البرنامج يُقبل أيضاً (المستخدم يختار لكل حقل عموده).
TemplateMap? detectTemplate(String name, Uint8List bytes, {Map<String, String> learned = const {}, bool any = false}) {
  final t = loadTableFile(name, bytes);
  TemplateMap? wide;
  var most = 1;
  for (final s in t.sheets) {
    final hr = s.frame.headerRow;
    if (hr < 0 || hr >= s.rows.length) continue;
    final heads = [for (final h in s.rows[hr]) arabicKey(h)];
    final cols = <String, int>{};
    for (var i = 0; i < heads.length; i++) {
      final f = learned[heads[i]];
      if (f != null && f != 'none' && !cols.containsKey(f)) cols[f] = i;
    }
    for (final f in _keywords.keys) {
      if (cols.containsKey(f)) continue;
      // الأطول أول (رقم الوثيقة قبل رقم)
      final words = [..._keywords[f]!]..sort((a, b) => b.length.compareTo(a.length));
      for (final w in words) {
        final k = arabicKey(w);
        final i = heads.indexWhere((h) => h == k || (k.length > 3 && h.contains(k)));
        if (i >= 0 && !cols.containsValue(i) && learned[heads[i]] != 'none') {
          cols[f] = i;
          break;
        }
      }
    }
    if (cols.length >= 2) return TemplateMap(sheet: s.index, headerRow: hr, cols: cols);
    final n = heads.where((h) => h.isNotEmpty).toSet().length;
    if (n > most) {
      most = n;
      wide = TemplateMap(sheet: s.index, headerRow: hr, cols: cols);
    }
  }
  return any ? wide : null;
}

/// العناوين بالنموذج (للعرض بشاشة الربط).
List<String> templateHeaders(String name, Uint8List bytes, TemplateMap m) {
  final t = loadTableFile(name, bytes);
  final s = t.sheets.firstWhere((x) => x.index == m.sheet, orElse: () => t.sheets.first);
  return m.headerRow < s.rows.length ? s.rows[m.headerRow] : const [];
}

/// نموذج مؤقت (لحد ما يجي النموذج الرسمي): من اليمين لليسار بالحقول المتفق عليها + النوع.
Uint8List defaultTemplate() => buildXlsx([
      (
        'سجل الترحيل',
        [
          ['التسلسل', 'اسم القسم/الوحدة', 'رقم الوثيقة', 'تاريخ الوثيقة', 'موضوع الوثيقة', 'النوع'],
        ]
      ),
    ], rtl: true);

TemplateMap defaultTemplateMap(String file) => TemplateMap(
    file: file, sheet: 0, headerRow: 0, cols: {'seq': 0, 'unit': 1, 'number': 2, 'date': 3, 'subject': 4, 'kind': 5});

/// قيمة حقل بالسجل (الأرقام بين الخطوط المائلة تبقى من اليمين مثل الورقة).
String fieldValue(ArchiveStore s, ArchiveDoc d, String field, int seq) => switch (field) {
      // الأرقام عربية (١٢٣) مثل الوورد والكتب، والعدد بترتيب الورقة من اليمين لليسار
      'seq' => indicDigits('$seq'),
      'unit' => d.unit,
      'number' => rtlNumber(indicDigits(d.number)),
      'date' => indicDigits(d.date),
      'subject' => d.subject,
      // الملاحظات: ما ينكتب بيها صادرة/واردة (طلب عباس 24 ديسمبر 2026)؛ بس نوع الصادر إذا مو عادي
      // (سري، سري للغاية، سري وشخصي، رسالة). العادي ما ينكتب شي لأن هو الأغلب (28 ديسمبر 2026)
      'kind' => d.kind == DocKind.outgoing ? d.series : '',
      'fileRef' => rtlNumber(indicDigits(d.fileRef.isEmpty ? s.folderOf(d).number : d.fileRef)),
      'folderName' => s.folderOf(d).name,
      // حقول يختارها المستخدم عند نقل المحتوى إلى نموذج جديد
      'grade' => d.grade.isEmpty ? 'ج' : d.grade,
      'year' => indicDigits('${s.yearOf(s.sectionOf(s.folderOf(d))).year}'),
      'section' => s.sectionOf(s.folderOf(d)).name,
      'ownUnit' => s.ownUnitFor(s.folderOf(d)),
      'inRef' => rtlNumber(indicDigits(d.inRef)),
      'docKind' => d.kind.label,
      _ => '',
    };

/// سجل ترحيل: من النموذج نفسه (بتنسيقه وعناوينه ومعادلاته)، و[docs] صف لكل وثيقة بعد العناوين
/// بالتسلسل. ينبني من جديد كل مرة (فالحذف يعيد الترقيم صح).
/// [folder] و[grade]: تنكتب بمربعات النص بالنموذج («اسم ورقم الاضبارة … لسنة …» و«الصنف:»).
Uint8List renderRegister(ArchiveStore s, List<ArchiveDoc> docs, TemplateMap m, Uint8List templateBytes, {ArchiveFolder? folder, String grade = '', ArchiveSection? section, DocKind? kind}) {
  final word = isDocxTemplate(m.file);
  final (chosen, custom) = headPlan(m, templateBytes, all: folder == null);
  // سجل قديم يُكتب فيه نفسه: عنوانه كما كُتب ما دامت الإضبارة باسمها ورقمها وسنتها، وتواقيعه تبقى
  final old = folder != null && m.keep.isNotEmpty && m.keep != pinnedForm;
  final skip = !old
      ? chosen
      : {...chosen, 'h.grade', 'h.unit', 'h.formation', if (m.keep == keepMark(s, folder)) ...{'h.folder', 'h.year'}};
  // وورد: جدول النموذج يتوسع بنسخ صف بنفس تنسيقه لكل وثيقة
  if (word) templateBytes = ensureDocxRows(templateBytes, m.sheet, m.headerRow + 1 + docs.length);
  final t = loadTableFile(word ? 'نموذج.docx' : 'نموذج.xlsx', templateBytes);
  final edits = <CellEdit>[];
  final sh = t.sheets.where((x) => x.index == m.sheet).firstOrNull;
  final heads = sh != null && m.headerRow < sh.rows.length ? sh.rows[m.headerRow] : const <String>[];
  final known = m.byColumn.keys.toSet(), extra = [for (var c = 0; c < heads.length; c++) if (heads[c].trim().isNotEmpty && !known.contains(c)) c];
  for (var i = 0; i < docs.length; i++) {
    for (final e in m.byColumn.entries) {
      var v = joinFields([for (final f in e.value) (f, fieldValue(s, docs[i], f, i + 1))]);
      if (v.isEmpty && e.value.contains('kind')) v = docs[i].cells[cellKey(heads, e.key)] ?? '';
      edits.add(CellEdit(sheetIndex: m.sheet, row: m.headerRow + 1 + i, col: e.key, value: v));
    }
    // أعمدة لا يملؤها البرنامج: ما كُتب فيها بالسجل القديم أو الممتلئ يبقى مع كتابه
    for (final c in extra) {
      final v = docs[i].cells[cellKey(heads, c)] ?? '', r = m.headerRow + 1 + i;
      final had = sh != null && r < sh.rows.length && c < sh.rows[r].length ? sh.rows[r][c].trim() : '';
      if (v.isNotEmpty || (old && had.isNotEmpty)) edits.add(CellEdit(sheetIndex: m.sheet, row: r, col: c, value: v));
    }
  }
  // نموذج فيه صفوف قديمة معبّاة: اللي بعد آخر وثيقة تنمسح (القيم بس، التنسيق يبقى)
  if (sh != null) {
    for (var r = m.headerRow + 1 + docs.length; r < sh.rows.length; r++) {
      final row = sh.rows[r];
      if (row.any((v) => arabicKey(v) == 'المجموع')) break;
      for (final c in {...m.cols.values, if (old) ...extra}) {
        if (c >= 0 && c < row.length && row[c].trim().isNotEmpty) {
          edits.add(CellEdit(sheetIndex: m.sheet, row: r, col: c, value: ''));
        }
      }
    }
  }
  var out = edits.isEmpty ? templateBytes : applyEdits(t, edits, highlight: false);
  if (custom.isNotEmpty && (folder != null || section != null)) {
    out = applyLines(m.file, out, custom, headValues(s, folder: folder, section: section, grade: grade, kind: kind), sheet: m.sheet);
  }
  final unitLine = folder == null ? '' : unitLineOf(s, [folder]);
  final formation = (s.extra['formation'] as String?) ?? '';
  if (word) {
    if (folder == null) return out;
    return finishDocxRegister(out,
        folderName: folder.name,
        folderNumber: indicDigits(folderNumberOnly(folder.number)),
        year: s.yearOf(s.sectionOf(folder)).year,
        grade: grade,
        unit: unitLine,
        formation: formation,
        skip: skip,
        keepSigns: old);
  }
  // التاريخ نص بأرقام عربية (مثل الوورد)، مو رقم تاريخ إكسل الي يطلع بأرقام إنكليزية
  out = xlsxRightToLeft(finishXlsxRegister(out, m.sheet, m.headerRow + 1, docs.length, -1));
  if (folder == null) return out;
  return finishXlsxDrawing(out, m.sheet,
      folderName: folder.name,
      folderNumber: indicDigits(folderNumberOnly(folder.number)),
      year: s.yearOf(s.sectionOf(folder)).year,
      grade: grade,
      unit: unitLine,
      formation: formation,
      firstDataRow: m.headerRow + 1,
      count: docs.length,
      skip: skip,
      keepSigns: old);
}

/// ما يكتبه البرنامج في أعلى الورقة حسب اختيار المستخدم ([TemplateMap.lines]): الحقول التي لا يملؤها بطريقته
/// المعتادة ([skip])، وأسطر الحقول التي اختار لها مكاناً آخر ([custom]). بلا اختيار: كل شيء كالمعتاد.
/// [all]: سجل القسم لا تُملأ ترويسته بالطريقة المعتادة، فكل ما اختاره يُكتب من هنا.
(Set<String> skip, Map<String, String> custom) headPlan(TemplateMap m, Uint8List template, {bool all = false}) {
  final chosen = m.lines;
  if (chosen == null) return (const {}, const {});
  final lines = templateLines(m.file, template, sheet: m.sheet, headerRow: m.headerRow);
  final skip = <String>{}, custom = <String, String>{};
  for (final f in headLabels.keys) {
    final to = chosen[f] ?? '', auto = autoLine(f, lines);
    if (!all && to.isNotEmpty && to == auto) continue;
    skip.add(f);
    if (to.isNotEmpty) custom[f] = to;
  }
  return (skip, custom);
}

/// أسطر العنوان بالنموذج (إكسل أو وورد): «اسم ورقم الاضبارة <الاسم> (<الرقم>) لسنة <السنة>»،
/// «الصنف: <الصنف>»، و«التاريخ: / / <السنة>». الباقي ما يتغير. يرجع كم سطر تغيّر.
/// [unit] و[formation]: ينكتبون بس إذا سطر «الوحدة :» أو «التشكيل:» فارغ بالنموذج (نموذج مرجعي مفرّغ)؛
/// إذا النموذج بيه اسم مكتوب يبقى مثل ما هو.
int fillHeaderLines(Iterable<XmlElement> paras,
    {required String folderName, required String folderNumber, required int year, String grade = '', String unit = '', String formation = '', Set<String> skip = const {}}) {
  var n = 0;
  for (final p in paras.toList()) {
    final ts = descendantsNamed(p, 't').toList();
    if (ts.isEmpty) continue;
    final text = ts.map((t) => t.innerText).join();
    String? next;
    final nm = folderLineRe.firstMatch(text);
    if (nm != null && folderName.trim().isNotEmpty) {
      final y = folderYearRe.firstMatch(text), keepYear = skip.contains('h.year');
      if (!skip.contains('h.folder')) {
        next = '${nm[1]}${folderTitle(folderName, folderNumber)} (${rtlNumber(folderNumber)})${y == null ? '' : ' ${keepYear ? y[0] : '${y[1]} ${indicDigits('$year')}'}'}';
      } else if (y != null && !keepYear) {
        next = text.replaceFirst(folderYearRe, '${y[1]} ${indicDigits('$year')}');
      }
    }
    final gm = skip.contains('h.grade') ? null : gradeLineRe.firstMatch(text);
    if (next == null && gm != null && grade.isNotEmpty) next = '${gm[1]}$grade';
    final dm = skip.contains('h.year') ? null : dateLineRe.firstMatch(text);
    if (next == null && dm != null) next = '${dm[1]}${indicDigits('$year')}${dm[3]}';
    final um = skip.contains('h.unit') ? null : unitLineRe.firstMatch(text);
    if (next == null && um != null && unit.trim().isNotEmpty) next = '${um[1]}${unit.trim()}';
    final fm = skip.contains('h.formation') ? null : formationLineRe.firstMatch(text);
    if (next == null && fm != null && formation.trim().isNotEmpty) next = '${fm[1]}${formation.trim()}';
    if (next == null || next == text) continue;
    ts.first.children
      ..clear()
      ..add(XmlText(next));
    for (final t in ts.skip(1)) {
      t.children.clear();
    }
    n++;
  }
  return n;
}

/// ورقات الإكسل كلها من اليمين لليسار (مثل شغلنا)، حتى لو النموذج انحفظ من اليسار.
Uint8List xlsxRightToLeft(Uint8List bytes) {
  try {
    final archive = openZip(bytes);
    var changed = false;
    final out = Archive();
    for (final f in archive.files) {
      if (f.isFile && RegExp(r'^xl/worksheets/[^/]+\.xml$').hasMatch(f.name)) {
        final x = utf8.decode(f.content as List<int>);
        var y = x.replaceAllMapped(RegExp(r'<sheetView\b([^>]*?)(/?)>'), (m) {
          final attrs = m[1]!.replaceAll(RegExp(r'\s+rightToLeft="[^"]*"'), '');
          return '<sheetView$attrs rightToLeft="1"${m[2]}>';
        });
        if (!y.contains('<sheetView')) {
          y = y.replaceFirstMapped(RegExp(r'<(sheetFormatPr|cols|sheetData)\b'), (m) => '<sheetViews><sheetView workbookViewId="0" rightToLeft="1"/></sheetViews>${m[0]}');
        }
        if (y != x) {
          changed = true;
          out.add(ArchiveFile.bytes(f.name, utf8.encode(y)));
          continue;
        }
      }
      out.add(f);
    }
    return changed ? Uint8List.fromList(ZipEncoder().encodeBytes(out)) : bytes;
  } catch (_) {
    return bytes;
  }
}

/// سجل وورد: نفس أسطر العنوان ومجموعة التواقيع.
Uint8List finishDocxRegister(Uint8List bytes,
    {required String folderName, required String folderNumber, required int year, String grade = '', String unit = '', String formation = '', Set<String> skip = const {}, bool keepSigns = false}) {
  final pkg = OoxmlPackage(bytes);
  const path = 'word/document.xml';
  final doc = pkg.xml(path);
  if (doc == null) return bytes;
  final a = fillHeaderLines(descendantsNamed(doc, 'p'),
      folderName: folderName, folderNumber: folderNumber, year: year, grade: grade, unit: unit, formation: formation, skip: skip);
  final b = keepSigns ? 0 : blankSignatureBoxes(doc);
  if (a + b == 0) return bytes;
  final archive = openZip(bytes);
  final out = Archive();
  for (final f in archive.files) {
    out.add(f.name == path ? ArchiveFile.bytes(path, utf8.encode(doc.toXmlString())) : f);
  }
  return Uint8List.fromList(ZipEncoder().encodeBytes(out));
}

/// اسم الاضبارة بالعنوان: بدون رقمها إذا مكتوب ويا الاسم.
String folderTitle(String name, String number) => stripNumberFromName(name, number);

/// سطر الوحدة بالنموذج: «اسم وحدتي  (القسم)» (القسم إذا كل الاضابير بنفس القسم).
String unitLineOf(ArchiveStore s, Iterable<ArchiveFolder> folders, {ArchiveSection? section}) {
  final unit = (folders.isNotEmpty
          ? s.ownUnitFor(folders.first)
          : section != null
              ? s.ownUnitOfYear(s.years.firstWhere((y) => y.id == section.yearId).year)
              : s.ownUnit)
      .trim();
  if (unit.isEmpty) return '';
  final secs = section != null ? {section.name.trim()} : ({for (final f in folders) s.sectionOf(f).name.trim()}..remove(''));
  return secs.length == 1 ? '$unit  (${secs.single})' : unit;
}

/// النماذج المرجعية (مفرّغة من البيانات: بدون أسماء ولا صفوف قديمة) تنضاف مرة وحدة للأرشيف:
/// نموذج الترحيل رقم (2) لصنف ج، ونموذج فهرس الأضابير. إذا المستخدم ضايف نموذجه قبلها يبقى نموذجه.
Future<bool> installBuiltinTemplates(ArchiveStore s, Uint8List register, Uint8List index) async {
  if (s.extra['builtinTemplates'] == 1) return false;
  final m = detectTemplate('نموذج ترحيل صنف ج.xlsx', register);
  if (m != null && !gradeTemplates(s).containsKey('ج')) await attachGradeTemplate(s, 'ج', 'نموذج ترحيل صنف ج.xlsx', register, m);
  if (!indexTemplates(s).containsKey('all')) await attachIndexTemplate(s, 'all', 'نموذج فهرس الأضابير.docx', index);
  s.extra['builtinTemplates'] = 1;
  return true;
}

/// مسار ورقة إكسل [sheet] داخل الملف.
String? sheetPathOf(OoxmlPackage pkg, int sheet) {
  const wbPath = 'xl/workbook.xml';
  final wb = pkg.xml(wbPath);
  if (wb == null) return null;
  final sheets = descendantsNamed(wb, 'sheet').toList();
  if (sheet >= sheets.length) return null;
  String? rid;
  for (final a in sheets[sheet].attributes) {
    if (a.name.local == 'id') rid = a.value;
  }
  return rid == null ? null : pkg.rels(wbPath)[rid];
}

/// مربعات النص بالنموذج: «اسم ورقم الاضبارة <الاسم> (<الرقم>) لسنة <السنة>» و«الصنف: <الصنف>» تنكتب
/// حسب الاضبارة الي تشتغل بيها؛ وكل شي غيرها (رقم النموذج، الوحدة، التشكيل، الملحق، التواقيع) يبقى
/// مثل النموذج حرفياً. والمربعات الي تبدي من صف [shiftFrom] (تحت الجدول) تنزل [shift] صف حتى
/// الجدول ما يغطي المصادقة والتواقيع.
Uint8List finishXlsxDrawing(Uint8List bytes, int sheet,
    {required String folderName,
    required String folderNumber,
    required int year,
    String grade = '',
    String unit = '',
    String formation = '',
    int firstDataRow = -1,
    int count = 0,
    Set<String> skip = const {},
    bool keepSigns = false}) {
  final pkg = OoxmlPackage(bytes);
  final sp = sheetPathOf(pkg, sheet);
  final sx = sp == null ? null : pkg.xml(sp);
  if (sp == null || sx == null) return bytes;
  final dr = descendantsNamed(sx, 'drawing').firstOrNull;
  String? rid;
  for (final a in dr?.attributes ?? const <XmlAttribute>[]) {
    if (a.name.local == 'id') rid = a.value;
  }
  final path = rid == null ? null : pkg.rels(sp)[rid];
  final doc = path == null ? null : pkg.xml(path);
  if (path == null || doc == null) return bytes;
  var changed = false;
  int rowOf(XmlElement anchor) =>
      int.tryParse(childrenNamed(childrenNamed(anchor, 'from').firstOrNull ?? anchor, 'row').firstOrNull?.innerText.trim() ?? '') ?? -1;
  // المربعات تحت الجدول (المصادقة والتواقيع): أول وحدة منها تحدد كم صف بالجدول بالنموذج
  final shiftFrom = firstDataRow < 0
      ? -1
      : doc.rootElement.childElements.map(rowOf).where((r) => r >= firstDataRow).fold<int>(-1, (a, b) => a < 0 || b < a ? b : a);
  final shift = shiftFrom < 0 ? 0 : math.max(0, count - (shiftFrom - firstDataRow));
  // ٠) مجموعة التواقيع (المربعات تحت الجدول): تبقى عناوين المناصب بس، والرتب والأسماء فارغة
  if (shiftFrom >= 0 && !keepSigns) {
    final below = [for (final anchor in doc.rootElement.childElements) if (rowOf(anchor) >= shiftFrom) anchor];
    if (blankSignatureLines(below) > 0) changed = true;
  }
  // ١) المربعات تحت الجدول تنزل
  if (shift > 0 && shiftFrom >= 0) {
    for (final anchor in doc.rootElement.childElements) {
      final from = childrenNamed(anchor, 'from').firstOrNull;
      final fr = from == null ? null : childrenNamed(from, 'row').firstOrNull;
      final r0 = int.tryParse(fr?.innerText.trim() ?? '');
      if (fr == null || r0 == null || r0 < shiftFrom) continue;
      for (final edge in [from!, ...childrenNamed(anchor, 'to')]) {
        final row = childrenNamed(edge, 'row').firstOrNull;
        final v = int.tryParse(row?.innerText.trim() ?? '');
        if (row == null || v == null) continue;
        row.children
          ..clear()
          ..add(XmlText('${v + shift}'));
      }
      changed = true;
    }
  }
  // ٢) اسم ورقم الاضبارة وسنتها، والصنف، وسنة التاريخ
  if (fillHeaderLines(descendantsNamed(doc, 'p'),
          folderName: folderName, folderNumber: folderNumber, year: year, grade: grade, unit: unit, formation: formation, skip: skip) >
      0) {
    changed = true;
    _fitTitle(doc);
  }
  if (!changed) return bytes;
  // منطقة الطباعة بالنموذج تطول بقدر ما نزلت التواقيع (حتى تنطبع وياها)
  const wbPath = 'xl/workbook.xml';
  final wb = shift > 0 ? pkg.xml(wbPath) : null;
  var wbChanged = false;
  if (wb != null) {
    for (final dn in descendantsNamed(wb, 'definedName')) {
      if (dn.getAttribute('name') != '_xlnm.Print_Area') continue;
      final ls = dn.getAttribute('localSheetId');
      if (ls != null && int.tryParse(ls) != sheet) continue;
      final txt = dn.innerText;
      final m = RegExp(r'\$?(\d+)$').firstMatch(txt);
      if (m == null) continue;
      final next = '${txt.substring(0, m.start)}${txt.substring(m.start, m.start + (txt[m.start] == r'$' ? 1 : 0))}${int.parse(m[1]!) + shift}';
      dn.children
        ..clear()
        ..add(XmlText(next));
      wbChanged = true;
    }
  }
  final archive = openZip(bytes);
  final out = Archive();
  for (final f in archive.files) {
    if (f.name == path) {
      out.add(ArchiveFile.bytes(path, utf8.encode(doc.toXmlString())));
    } else if (wbChanged && f.name == wbPath) {
      out.add(ArchiveFile.bytes(wbPath, utf8.encode(wb!.toXmlString())));
    } else {
      out.add(f);
    }
  }
  return Uint8List.fromList(ZipEncoder().encodeBytes(out));
}

/// نماذج الترحيل العامة حسب الصنف (أ/ب/ج): تنطبق على كل الاضبارات الي ما عدها نموذج خاص.
Map<String, TemplateMap> gradeTemplates(ArchiveStore s) => {
      for (final e in ((s.extra['gradeTemplates'] as Map?) ?? {}).entries)
        '${e.key}': TemplateMap.fromJson(Map<String, dynamic>.from(e.value as Map))
    };

void _saveGradeTemplates(ArchiveStore s, Map<String, TemplateMap> m) =>
    s.extra['gradeTemplates'] = {for (final e in m.entries) e.key: e.value.toJson()};

/// النموذج الي ينكتب بيه سجل وثيقة بهذا الصنف: نموذج الاضبارة الخاص إذا موجود،
/// والا نموذج الصنف العام، والا النموذج الافتراضي (file فارغ).
TemplateMap templateFor(ArchiveStore s, ArchiveFolder f, String grade) {
  if (f.template.file.isNotEmpty && f.template.keep.isEmpty) return f.template;
  // نموذج خاص بسنة الاضبارة (لمن تغيّر النموذج للسنين الجاية بس، أو لسنة وحدة) يغلب على العام
  final y = '${s.yearOf(s.sectionOf(f)).year}';
  final mine = yearGradeTemplates(s)[y]?[grade];
  final old = f.template.file.isNotEmpty; // السجل القديم نفسه
  if (mine != null && mine.file != ArchiveStore.noGradeMark && !(old && mine.keep == pinnedForm)) return mine;
  if (mine != null || old) return f.template;
  return gradeTemplates(s)[grade] ?? f.template;
}

/// نماذج الترحيل الخاصة بسنة: السنة ← الصنف ← النموذج.
Map<String, Map<String, TemplateMap>> yearGradeTemplates(ArchiveStore s) => {
      for (final e in ((s.extra['yearGradeTemplates'] as Map?) ?? {}).entries)
        '${e.key}': {
          for (final g in ((e.value as Map?) ?? {}).entries) '${g.key}': TemplateMap.fromJson(Map<String, dynamic>.from(g.value as Map)),
        },
    };

void _saveYearGradeTemplates(ArchiveStore s, Map<String, Map<String, TemplateMap>> m) => s.extra['yearGradeTemplates'] = {
      for (final e in m.entries)
        if (e.value.isNotEmpty) e.key: {for (final g in e.value.entries) g.key: g.value.toJson()},
    };

/// وين ينطبق نموذج صنف جديد.
enum TemplateReach { allYears, oneYear, nextYears }

/// يعتمد نموذج ترحيل لصنف [grade] حسب [reach]، ويرجع الأضابير الي تتغير سجلاتها:
/// - [TemplateReach.allYears]: كل السنين (والنماذج الخاصة بسنة لهذا الصنف تنشال).
/// - [TemplateReach.oneYear]: سنة [year] بس (الباقي على نموذجه).
/// - [TemplateReach.nextYears]: السنين الجاية بس: كل سنة موجودة تبقى على نموذجها الحالي، والجديدة تاخذ هذا.
Future<List<ArchiveFolder>> attachGradeTemplateFor(ArchiveStore s, String grade, String name, Uint8List bytes, TemplateMap map,
    {TemplateReach reach = TemplateReach.allYears, int? year}) async {
  final per = yearGradeTemplates(s);
  final sep = Platform.pathSeparator;
  // الخاص بسنة أو بالسنين الجاية: بمجلد إله حتى النموذج القديم (الي تبقى عليه السنين) ما يتبدّل ملفه
  final dir = switch (reach) {
    TemplateReach.allYears => 'نماذج${sep}صنف $grade',
    TemplateReach.oneYear => 'نماذج${sep}صنف $grade${sep}سنة ${year ?? DateTime.now().year}',
    TemplateReach.nextYears => 'نماذج${sep}صنف $grade${sep}الجديد ${DateTime.now().toIso8601String().substring(0, 10)}',
  };
  // نفس الاسم في اليوم نفسه للسنوات القادمة: مجلد آخر، حتى لا يتبدّل ملف تثبّتت عليه سنة موجودة
  var to = dir;
  for (var i = 2; reach == TemplateReach.nextYears && await File('${s.root.path}$sep$to$sep${safeName(name)}').exists(); i++) {
    to = '$dir ($i)';
  }
  final rel = await _storeTemplate(s, to, name, bytes);
  final m = TemplateMap(file: rel, sheet: map.sheet, headerRow: map.headerRow, cols: {...map.cols}, lines: map.lines);
  bool inYear(ArchiveFolder f, String y) => '${s.yearOf(s.sectionOf(f)).year}' == y;
  switch (reach) {
    case TemplateReach.allYears:
      for (final y in per.keys) {
        per[y]!.remove(grade);
      }
      _saveYearGradeTemplates(s, per);
      _saveGradeTemplates(s, {...gradeTemplates(s), grade: m});
      // «كل السنوات»: حتى السنوات القديمة التي كانت تُكتب في سجلاتها نفسها
      for (final f in s.folders) {
        if (f.template.keep.isNotEmpty) f.template = TemplateMap();
      }
      return s.folders.toList();
    case TemplateReach.oneYear:
      final y = '${year ?? DateTime.now().year}';
      (per[y] ??= {})[grade] = m;
      _saveYearGradeTemplates(s, per);
      return s.folders.where((f) => inYear(f, y)).toList();
    case TemplateReach.nextYears:
      // السنين الموجودة تتثبت على نموذجها الحالي (العام، أو الافتراضي إذا ماكو)، فولا سجل موجود يتغيّر
      // صنف جديد (ما جان إله نموذج): السنين الموجودة ما ينضاف إلها
      final old = gradeTemplates(s)[grade] ?? (grade == 'ج' ? TemplateMap() : TemplateMap(file: ArchiveStore.noGradeMark));
      for (final y in s.years) {
        final k = '${y.year}';
        if (per[k]?.containsKey(grade) ?? false) continue;
        // تثبيت وليس اختياراً للسنة: السجل القديم نفسه يبقى يغلبه
        (per[k] ??= {})[grade] = TemplateMap.fromJson(old.toJson())..keep = pinnedForm;
      }
      _saveYearGradeTemplates(s, per);
      _saveGradeTemplates(s, {...gradeTemplates(s), grade: m});
      return <ArchiveFolder>[];
  }
}

/// تشطيب سجل إكسل: الصفوف الجديدة تاخذ تنسيق أول صف بيانات بالنموذج (حدود وخط وعرض)،
/// والتاريخ ينكتب تاريخ حقيقي (رقم) إذا عمود النموذج منسّق تاريخ، حتى إكسل يرتبه ويفلتره صح.
Uint8List finishXlsxRegister(Uint8List bytes, int sheet, int firstRow, int count, int dateCol) {
  if (count == 0) return bytes;
  final pkg = OoxmlPackage(bytes);
  const wbPath = 'xl/workbook.xml';
  final wb = pkg.xml(wbPath);
  if (wb == null) return bytes;
  final rels = pkg.rels(wbPath);
  final sheets = descendantsNamed(wb, 'sheet').toList();
  if (sheet >= sheets.length) return bytes;
  String? rid;
  for (final a in sheets[sheet].attributes) {
    if (a.name.local == 'id') rid = a.value;
  }
  final path = rid == null ? null : rels[rid];
  final doc = path == null ? null : pkg.xml(path);
  if (path == null || doc == null) return bytes;
  final data = descendantsNamed(doc, 'sheetData').firstOrNull;
  if (data == null) return bytes;
  XmlElement? rowAt(int r) {
    for (final row in childrenNamed(data, 'row')) {
      if (attr(row, 'r') == '${r + 1}') return row;
    }
    return null;
  }

  // تنسيق كل عمود من أول صف بيانات بالنموذج
  final model = rowAt(firstRow);
  final styleOf = <int, String>{};
  if (model != null) {
    for (final c in childrenNamed(model, 'c')) {
      final s = attr(c, 's');
      final ref = attr(c, 'r');
      if (s != null && s != '0' && ref != null) styleOf[colIndexOfRef(ref)] = s;
    }
  }
  final fitRow = _rowFitter(pkg, rels, doc);
  final framed = _framedStyles(pkg, rels);
  final dateStyled = dateCol >= 0 && styleOf.containsKey(dateCol) && _isDateStyle(pkg, rels, int.parse(styleOf[dateCol]!));
  for (var r = firstRow; r < firstRow + count; r++) {
    final row = rowAt(r);
    if (row == null) continue;
    if (model != null && row != model) {
      for (final a in model.attributes) {
        if (const {'ht', 'customHeight', 's', 'customFormat'}.contains(a.name.local) &&
            !row.attributes.any((b) => b.name.local == a.name.local)) {
          row.attributes.add(XmlAttribute(XmlName(a.name.local), a.value));
        }
      }
    }
    final have = <int, XmlElement>{};
    for (final c in childrenNamed(row, 'c')) {
      final ref = attr(c, 'r');
      if (ref != null) have[colIndexOfRef(ref)] = c;
    }
    // الخلايا الناقصة تنضاف بنفس التنسيق حتى الحدود تكمل
    for (final col in (styleOf.keys.toList()..sort())) {
      if (have.containsKey(col)) continue;
      final c = XmlElement(XmlName(row.name.prefix == null ? 'c' : '${row.name.prefix}:c'), [XmlAttribute(XmlName('r'), '${colName(col)}${r + 1}')]);
      final before = have.keys.where((k) => k < col).fold<int>(-1, (a, b) => b > a ? b : a);
      final idx = before < 0 ? 0 : row.children.indexOf(have[before]!) + 1;
      row.children.insert(idx, c);
      have[col] = c;
    }
    for (final e in have.entries) {
      final c = e.value;
      final s = attr(c, 's');
      final want = styleOf[e.key];
      // صفوف النموذج بعد جدوله منسّقة بدون حدود: الكتاب الي يوصلها ياخذ حدود الجدول (جان ينقطع من الكتاب السابع)
      final bare = want != null && s != null && !framed.contains(int.tryParse(s)) && framed.contains(int.tryParse(want));
      if ((s == null || s == '0' || bare) && want != null) {
        c.attributes.removeWhere((a) => a.name.local == 's');
        c.attributes.add(XmlAttribute(XmlName('s'), want));
      }
    }
    row.attributes.removeWhere((a) => a.name.local == 'spans');
    fitRow(row, have);
    if (dateStyled) {
      final c = have[dateCol];
      if (c == null) continue;
      final serial = excelDateSerial(descendantsNamed(c, 't').map((t) => t.innerText).join());
      if (serial == null) continue;
      c.attributes.removeWhere((a) => a.name.local == 't');
      c.children
        ..clear()
        ..add(XmlElement(XmlName(c.name.prefix == null ? 'v' : '${c.name.prefix}:v'), [], [XmlText('$serial')]));
    }
  }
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

/// سطر «اسم ورقم الاضبارة … لسنة …» بمربع ارتفاعه سطر واحد ويقص الزايد: اسم طويل جان يخفي السنة.
/// إذا ما يسعه المربع يصغر خطه بقدر الحاجة بس، والمربع ومكانه ما يتغيرون.
void _fitTitle(XmlDocument drawing) {
  final title = RegExp(r'اسم\s*ورقم\s*ال?[اأإ]ضبار');
  for (final anchor in drawing.rootElement.childElements) {
    final ps = [for (final p in descendantsNamed(anchor, 'p')) if (title.hasMatch(descendantsNamed(p, 't').map((t) => t.innerText).join())) p];
    if (ps.isEmpty) continue;
    final cx = descendantsNamed(anchor, 'ext').map((e) => int.tryParse(attr(e, 'cx') ?? '')).whereType<int>().firstOrNull;
    if (cx == null) continue;
    final width = cx / 12700 - 6;
    for (final p in ps) {
      var em = 0.0;
      for (final r in descendantsNamed(p, 't').map((t) => t.innerText).join().runes) {
        if (r >= 0x200B && r <= 0x200F || r >= 0x064B && r <= 0x0652) continue;
        final c = String.fromCharCode(r);
        em += c == ' ' || c == '/' || c == 'ـ' ? 0.28 : (c == '(' || c == ')' ? 0.33 : (RegExp('[0-9\u0660-\u0669]').hasMatch(c) ? 0.56 : 0.5)); // متحفظ: خط إكسل على الهاتف أعرض من Arial
      }
      for (final pr in descendantsNamed(p, 'rPr')) {
        final size = int.tryParse(attr(pr, 'sz') ?? '');
        if (size == null || em * size / 100 <= width) continue;
        final fit = math.max(800, (width / em * 2).floor() * 50); // لأقرب نصف نقطة
        if (fit < size) pr.setAttribute('sz', '$fit');
      }
    }
  }
}

/// أرقام التنسيقات الي إلها حد مرسوم (ولو جهة وحدة).
Set<int> _framedStyles(OoxmlPackage pkg, Map<String, String> rels) {
  final sp = rels.values.firstWhere((p) => p.endsWith('styles.xml'), orElse: () => ''), st = sp.isEmpty ? null : pkg.xml(sp);
  if (st == null) return const {};
  final borders = [for (final x in descendantsNamed(st, 'borders').take(1)) ...childrenNamed(x, 'border')];
  bool drawn(int i) => i >= 0 && i < borders.length && borders[i].childElements.any((e) => (attr(e, 'style') ?? 'none') != 'none');
  final xfs = [for (final x in descendantsNamed(st, 'cellXfs').take(1)) ...childrenNamed(x, 'xf')];
  return {for (final (i, x) in xfs.indexed) if (drawn(int.tryParse(attr(x, 'borderId') ?? '') ?? 0)) i};
}

/// يكبّر ارتفاع الصف حتى يظهر الموضوع الطويل كاملاً (ارتفاع صفوف النموذج ثابت، فالسطر الثاني جان ينقص).
/// للخلايا الملتفة النص فقط، والصف ما يصغر أبداً.
void Function(XmlElement row, Map<int, XmlElement> cells) _rowFitter(OoxmlPackage pkg, Map<String, String> rels, XmlDocument sheet) {
  final widths = <(int, int, double)>[
    for (final c in descendantsNamed(sheet, 'col'))
      (int.tryParse(attr(c, 'min') ?? '') ?? 0, int.tryParse(attr(c, 'max') ?? '') ?? 0, double.tryParse(attr(c, 'width') ?? '') ?? 8.43),
  ];
  double widthOf(int col) => widths.where((w) => col + 1 >= w.$1 && col + 1 <= w.$2).firstOrNull?.$3 ?? 8.43;
  final sp = rels.values.firstWhere((p) => p.endsWith('styles.xml'), orElse: () => ''), st = sp.isEmpty ? null : pkg.xml(sp);
  final xfs = st == null ? const <XmlElement>[] : [for (final x in descendantsNamed(st, 'cellXfs').take(1)) ...childrenNamed(x, 'xf')];
  final fonts = st == null ? const <XmlElement>[] : [for (final x in descendantsNamed(st, 'fonts').take(1)) ...childrenNamed(x, 'font')];
  return (row, cells) {
    var need = 0.0;
    for (final e in cells.entries) {
      final text = descendantsNamed(e.value, 't').map((t) => t.innerText).join().trim();
      final xf = xfs.elementAtOrNull(int.tryParse(attr(e.value, 's') ?? '') ?? 0);
      if (text.isEmpty || xf == null || !descendantsNamed(xf, 'alignment').any((a) => attr(a, 'wrapText') == '1' || attr(a, 'wrapText') == 'true')) continue;
      final font = fonts.elementAtOrNull(int.tryParse(attr(xf, 'fontId') ?? '') ?? 0);
      final size = double.tryParse(font == null ? '' : attr(descendantsNamed(font, 'sz').firstOrNull ?? font, 'val') ?? '') ?? 11;
      // كم حرف يسع السطر (عرض العمود بأحرف خط 11، بهامش أمان)، والكلمات تنزل كاملة
      final fit = math.max(3.0, (widthOf(e.key) - 1.5) * 11 / size / 1.08);
      var lines = 1, used = 0.0;
      for (final w in text.split(RegExp(r'\s+'))) {
        final add = w.length + (used == 0 ? 0 : 1);
        if (used + add <= fit) {
          used += add;
        } else {
          lines += used == 0 ? (w.length / fit).ceil() - 1 : (w.length / fit).ceil();
          used = w.length % fit;
        }
      }
      if (lines > 1) need = math.max(need, lines * size * 1.45 + 4);
    }
    final now = double.tryParse(attr(row, 'ht') ?? '') ?? 15;
    if (need <= now) return;
    row.attributes.removeWhere((a) => a.name.local == 'ht' || a.name.local == 'customHeight');
    row.attributes
      ..add(XmlAttribute(XmlName('ht'), math.min(need, 400).toStringAsFixed(1)))
      ..add(XmlAttribute(XmlName('customHeight'), '1'));
  };
}

/// رقم التاريخ بإكسل (أيام من 1899/12/30) من «yyyy/MM/dd»، أو null.
int? excelDateSerial(String s) {
  final n = normalizeDate(s);
  if (n.isEmpty) return null;
  final p = n.split('/').map(int.parse).toList();
  return DateTime.utc(p[0], p[1], p[2]).difference(DateTime.utc(1899, 12, 30)).inDays;
}

/// هل تنسيق الخلية تنسيق تاريخ (رقمي جاهز أو مخصص بيه y أو d و m).
bool _isDateStyle(OoxmlPackage pkg, Map<String, String> rels, int xf) {
  final sp = rels.values.firstWhere((p) => p.endsWith('styles.xml'), orElse: () => '');
  final st = sp.isEmpty ? null : pkg.xml(sp);
  if (st == null) return false;
  final xfs = descendantsNamed(st, 'cellXfs').firstOrNull;
  if (xfs == null) return false;
  final list = childrenNamed(xfs, 'xf').toList();
  if (xf >= list.length) return false;
  final id = int.tryParse(attr(list[xf], 'numFmtId') ?? '') ?? 0;
  if ((id >= 14 && id <= 22) || (id >= 45 && id <= 47)) return true;
  for (final f in descendantsNamed(st, 'numFmt')) {
    if (attr(f, 'numFmtId') == '$id') {
      final code = (attr(f, 'formatCode') ?? '').toLowerCase().replaceAll(RegExp(r'\[.*?\]|".*?"'), '');
      return code.contains('y') || (code.contains('d') && code.contains('m'));
    }
  }
  return false;
}

bool isDocxTemplate(String file) => file.toLowerCase().endsWith('.docx');

/// جدول وورد بالنموذج يصير بيه [rows] صف على الأقل: الصفوف الجديدة نسخة من أول صف بعد
/// العناوين (أو صف العناوين نفسه) بنفس الحدود والخطوط، بس نصها فارغ.
Uint8List ensureDocxRows(Uint8List bytes, int table, int rows) {
  final pkg = OoxmlPackage(bytes);
  const path = 'word/document.xml';
  final doc = pkg.xml(path);
  if (doc == null) return bytes;
  final tables = descendantsNamed(doc, 'tbl').toList();
  if (table >= tables.length) return bytes;
  final tbl = tables[table];
  final trs = childrenNamed(tbl, 'tr').toList();
  if (trs.isEmpty || trs.length >= rows) return bytes;
  final model = trs.length > 1 ? trs[1] : trs.first;
  var last = trs.last;
  for (var i = trs.length; i < rows; i++) {
    final c = model.copy();
    for (final t in descendantsNamed(c, 't').toList()) {
      t.children
        ..clear()
        ..add(XmlText(''));
    }
    // ما ننسخ «صف عناوين يتكرر» أو العرض العريض
    for (final h in descendantsNamed(c, 'tblHeader').toList()) {
      h.parent?.children.remove(h);
    }
    final idx = tbl.children.indexOf(last);
    tbl.children.insert(idx + 1, c);
    last = c;
  }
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

/// مسار سجل الترحيل داخل مجلد الاضبارة (بنوع النموذج: إكسل أو وورد)، واسمه مثل «اضبارة <الاسم> <1-19-1>».
/// [suffix] للسجلات المقسّمة حسب الصنف (مثل «صنف أ»).
String registerPath(ArchiveStore s, ArchiveFolder f, {TemplateMap? template, String suffix = ''}) {
  final m = template ?? f.template;
  // مثل أسماء ملفاتنا: «اضبارة اعادة الخدمة للمراتب ١-٥-٢» (أرقام عربية)
  final name = 'اضبارة ${f.name} ${indicDigits(plainNumber(f.number).replaceAll('/', '-'))}${suffix.isEmpty ? '' : ' - $suffix'}';
  return '${s.folderPath(f)}${Platform.pathSeparator}${safeName(name)}.${isDocxTemplate(m.file) ? 'docx' : 'xlsx'}';
}

/// يكتب سجلات الاضبارة بمجلدها (بعد كل اعتماد/حذف/تعديل). كل صنف يروح لنموذجه؛
/// إذا كل الأصناف بنفس النموذج يطلع سجل واحد، والا سجل لكل نموذج بتسلسله الخاص.
Future<List<File>> writeRegisters(ArchiveStore s, ArchiveFolder f) async {
  final docs = s.approvedOf(f);
  final groups = <String, (TemplateMap, List<ArchiveDoc>, Set<String>)>{};
  // صنف ج دائماً + كل صنف انضاف إله نموذج (ينسوي بكل الاضابير حتى لو فارغ) + أصناف الكتب
  final present = s.gradesOf(f);
  for (final g in present) {
    final m = templateFor(s, f, g);
    final key = m.file;
    groups.putIfAbsent(key, () => (m, <ArchiveDoc>[], <String>{})).$3.add(g);
  }
  for (final d in docs) {
    final g = d.grade.isEmpty ? 'ج' : d.grade;
    groups[templateFor(s, f, g).file]!.$2.add(d);
  }
  final out = <File>[];
  final sep = Platform.pathSeparator;
  // ملفات الكتب المصورة (zip لكل نوع وصنف) تبين من أول يوم
  await s.ensurePhotoDirs(f);
  for (final (m0, list, grades) in groups.values) {
    var m = m0;
    Uint8List tpl;
    if (m.file.isNotEmpty && await File('${s.root.path}$sep${m.file}').exists()) {
      tpl = await File('${s.root.path}$sep${m.file}').readAsBytes();
    } else {
      tpl = defaultTemplate();
      m = defaultTemplateMap('');
    }
    final suffix = groups.length > 1 ? 'صنف ${(grades.toList()..sort()).join('،')}' : '';
    final file = File('${s.root.path}$sep${registerPath(s, f, template: m, suffix: suffix)}');
    await file.parent.create(recursive: true);
    await keepUserFile(s, f.id, registerBase(f), file);
    await writeFileAtomic(file, renderRegister(s, list, m, tpl, folder: f, grade: grades.length == 1 ? grades.first : ''));
    out.add(file);
  }
  // سجلات كتبها نيكسا لنفس الاضبارة (باسمها/رقمها القديم، أو قبل تقسيمها حسب الصنف أو بعد دمجها) تنشال حتى ما
  // تتلخبط؛ وملفات المستخدم تبقى ولو اسمها يبدي بـ«اضبارة »
  noteForms(s, f.id, [registerBase(f)]);
  await dropForms(Directory('${s.root.path}$sep${s.folderPath(f)}'), [for (final b in notedForms(s, f.id)) if (b.startsWith('اضبارة ')) b], keep: {for (final o in out) o.path});
  // واجهة الاضبارة (إذا إلها نموذج): أعدادها تتحدّث ويه السجل
  await writeCover(s, f);
  return out;
}

/// السجل الأول (للاضبارات الي بيها نموذج واحد).
Future<File> writeRegister(ArchiveStore s, ArchiveFolder f) async => (await writeRegisters(s, f)).first;

/// يحفظ نسخة النموذج داخل [dir] (نسبةً للأرشيف)، والنموذج السابق بنفس الاسم يبقى باسم مؤرخ.
Future<String> _storeTemplate(ArchiveStore s, String dir, String name, Uint8List bytes) async {
  final sep = Platform.pathSeparator;
  final rel = '$dir$sep${safeName(name)}';
  final file = File('${s.root.path}$sep$rel');
  await file.parent.create(recursive: true);
  if (await file.exists()) {
    final stamp = DateTime.now().toIso8601String().substring(0, 19).replaceAll(':', '-');
    await file.rename('${file.path}.$stamp.قديم');
  }
  await file.writeAsBytes(bytes, flush: true);
  return rel;
}

/// نموذج عام لصنف (أ/ب/ج): ينحفظ بمجلد «نماذج» بالأرشيف ويصير لكل الاضبارات.
Future<void> attachGradeTemplate(ArchiveStore s, String grade, String name, Uint8List bytes, TemplateMap map) async {
  map.file = await _storeTemplate(s, 'نماذج${Platform.pathSeparator}صنف $grade', name, bytes);
  _saveGradeTemplates(s, {...gradeTemplates(s), grade: map});
}

/// «تعديل النقل»: ربط جديد لنفس ملف نموذج الصنف (وللسنوات التي تستعمل الملف نفسه).
void setGradeMap(ArchiveStore s, String grade, TemplateMap m, {String? year}) {
  final per = yearGradeTemplates(s);
  if (year != null) {
    per[year]![grade] = m;
    return _saveYearGradeTemplates(s, per);
  }
  _saveGradeTemplates(s, {...gradeTemplates(s), grade: m});
  for (final y in per.values) {
    if (y[grade]?.file == m.file) y[grade] = m;
  }
  _saveYearGradeTemplates(s, per);
}

/// السنة ترجع إلى نموذج الصنف العام.
void detachYearGradeTemplate(ArchiveStore s, String year, String grade) {
  final per = yearGradeTemplates(s);
  per[year]?.remove(grade);
  _saveYearGradeTemplates(s, per);
}

void setBookMap(ArchiveStore s, DocKind kind, TemplateMap m) =>
    s.extra['bookTemplates'] = {...((s.extra['bookTemplates'] as Map?) ?? {}), kind.name: m.toJson()};

/// نموذج الصنف يرجع للنموذج الافتراضي.
void detachGradeTemplate(ArchiveStore s, String grade) => _saveGradeTemplates(s, {...gradeTemplates(s)}..remove(grade));

/// نموذج ثُبّتت عليه سنة موجودة عند تغيير نموذج «السنوات القادمة».
const pinnedForm = 'pin';

/// علامة السجل القديم الذي يُكتب فيه نفسه ([TemplateMap.keep]).
String keepMark(ArchiveStore s, ArchiveFolder f) => '${numberKey(f.number)}|${arabicKey(f.name)}|${s.yearOf(s.sectionOf(f)).year}';

/// مفتاح العمود في [ArchiveDoc.cells]: عنوانه.
String cellKey(List<String> heads, int c) => c < heads.length ? arabicKey(heads[c]) : '';

/// يشيل نموذج الاضبارة الخاص (ترجع تستخدم نماذج الأصناف العامة).
void detachFolderTemplate(ArchiveFolder f) => f.template = TemplateMap();

/// يربط نموذج جديد بالاضبارة: النسخة تنحفظ داخل مجلدها (الأصل ما يتغير)،
/// والنموذج السابق يبقى محفوظ باسم مؤرخ (السجلات القديمة مرتبطة بيه).
Future<void> attachTemplate(ArchiveStore s, ArchiveFolder f, String name, Uint8List bytes, TemplateMap map) async {
  map.file = await _storeTemplate(s, s.folderTemplatesDir(f), name, bytes);
  f.template = map;
}

// ───────── سجل أرقام الكتب لكل قسم (صادرة وحده، واردة وحده) ─────────

/// أعمدة سجل أرقام الكتب (طلب عباس 24 ديسمبر 2026).
const sectionBookHeader = ['ت', 'الدائرة الصادر منها الكتاب', 'رقم الكتاب', 'تاريخ الكتاب', 'الموضوع', 'اسم الاضبارة', 'رقم الاضبارة', 'الملاحظات'];

/// مكانه: مجلد القسم نفسه.
String sectionBookPath(ArchiveStore s, ArchiveSection sec, DocKind kind) {
  final sep = Platform.pathSeparator;
  final label = kind == DocKind.outgoing ? 'الصادرة' : 'الواردة';
  return '${s.yearOf(sec).year}$sep${safeName(sec.name)}$sep${safeName('سجل أرقام الكتب $label - ${sec.name}')}.xlsx';
}

/// صفوف السجل: كل كتاب مرحّل (معتمد) بكل اضابير القسم، بتسلسل الترحيل، ووياه رقم واسم اضبارته.
List<List<String>> sectionBookRows(ArchiveStore s, ArchiveSection sec, DocKind kind) {
  final folderIds = {for (final f in s.foldersOf(sec.id)) f.id};
  final list = s.docs
      .where((d) => folderIds.contains(d.folderId) && d.kind == kind && !d.isDeleted && d.status == DocStatus.approved)
      .toList()
    ..sort((a, b) {
      final c = (a.approvedAt ?? a.createdAt).compareTo(b.approvedAt ?? b.createdAt);
      return c != 0 ? c : a.createdAt.compareTo(b.createdAt);
    });
  return [
    sectionBookHeader,
    for (var i = 0; i < list.length; i++)
      [
        indicDigits('${i + 1}'),
        list[i].unit,
        rtlNumber(indicDigits(list[i].number)),
        indicDigits(list[i].date),
        list[i].subject,
        s.folderOf(list[i]).name,
        rtlNumber(indicDigits(s.folderOf(list[i]).number)),
        list[i].kind == DocKind.outgoing ? list[i].series : '',
      ],
  ];
}

/// نموذج سجل أرقام الكتب الي اختاره المستخدم (للصادرة أو الواردة). null = الجدول الجاهز.
TemplateMap? bookTemplate(ArchiveStore s, DocKind kind) {
  final j = ((s.extra['bookTemplates'] as Map?) ?? {})[kind.name];
  return j == null ? null : TemplateMap.fromJson(Map<String, dynamic>.from(j as Map));
}

/// يعتمد نموذج لسجل أرقام الكتب (نسخته تنحفظ بالأرشيف، والسابق يبقى باسم مؤرخ).
Future<void> attachBookTemplate(ArchiveStore s, DocKind kind, String name, Uint8List bytes, TemplateMap map) async {
  map.file = await _storeTemplate(s, 'نماذج${Platform.pathSeparator}سجل أرقام الكتب', name, bytes);
  s.extra['bookTemplates'] = {...((s.extra['bookTemplates'] as Map?) ?? {}), kind.name: map.toJson()};
}

/// يرجع للجدول الجاهز.
void detachBookTemplate(ArchiveStore s, DocKind kind) {
  final m = {...((s.extra['bookTemplates'] as Map?) ?? {})}..remove(kind.name);
  s.extra['bookTemplates'] = m;
}

/// كتب السجل المرحّلة بالترتيب (نفس [sectionBookRows]).
List<ArchiveDoc> sectionBookDocs(ArchiveStore s, ArchiveSection sec, DocKind kind) {
  final folderIds = {for (final f in s.foldersOf(sec.id)) f.id};
  return s.docs
      .where((d) => folderIds.contains(d.folderId) && d.kind == kind && !d.isDeleted && d.status == DocStatus.approved)
      .toList()
    ..sort((a, b) {
      final c = (a.approvedAt ?? a.createdAt).compareTo(b.approvedAt ?? b.createdAt);
      return c != 0 ? c : a.createdAt.compareTo(b.createdAt);
    });
}

/// يكتب السجلين (صادرة + واردة) بمجلد القسم. ينحدّثون بعد كل ترحيل/حذف/نقل.
/// إذا انختار نموذج للسجل ينكتب بنفس النموذج وتنسيقه (إكسل أو وورد)، والا الجدول الجاهز.
Future<List<File>> writeSectionBooks(ArchiveStore s, ArchiveSection sec) async {
  final out = <File>[];
  final sep = Platform.pathSeparator;
  for (final k in DocKind.values) {
    var path = '${s.root.path}$sep${sectionBookPath(s, sec, k)}';
    final m = bookTemplate(s, k);
    final tplFile = m == null ? null : File('${s.root.path}$sep${m.file}');
    Uint8List bytes;
    if (m != null && tplFile != null && await tplFile.exists()) {
      bytes = renderRegister(s, sectionBookDocs(s, sec, k), m, await tplFile.readAsBytes(), section: sec, kind: k);
      if (isDocxTemplate(m.file)) path = '${path.substring(0, path.length - 5)}.docx';
    } else {
      bytes = buildXlsx([(k == DocKind.outgoing ? 'الصادرة' : 'الواردة', sectionBookRows(s, sec, k))], grid: true);
    }
    final f = File(path);
    await f.parent.create(recursive: true);
    await keepUserFile(s, sec.id, bookBase(sec, k), f);
    await writeFileAtomic(f, bytes);
    out.add(f);
  }
  // سجلات بالاسم القديم (القسم تغيّر اسمه) تنشال
  noteForms(s, sec.id, [for (final k in DocKind.values) bookBase(sec, k)]);
  await dropForms(out.first.parent, [for (final b in notedForms(s, sec.id)) if (b.startsWith('سجل أرقام الكتب ')) b], keep: {for (final o in out) o.path});
  return out;
}
