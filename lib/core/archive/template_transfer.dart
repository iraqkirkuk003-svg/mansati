import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import '../checker/checker.dart' show CellEdit;
import '../long_dir.dart';
import '../ooxml/package.dart';
import '../safe_zip.dart';
import '../tables/table_source.dart';
import '../tables/table_writer.dart';
import 'archive_cover.dart' show coverPath;
import 'archive_excel.dart';
import 'archive_index.dart';
import 'archive_store.dart';
import 'archive_text.dart';
import 'form_names.dart';

/// نقل محتوى نموذج إلى نموذج جديد (طلب عباس 1 يناير 2027): كل حقل يختار المستخدم إلى أي عمود أو أي سطر في النموذج
/// الجديد يذهب، أو لا يُنقل. هنا أسطر النموذج خارج جدوله، ومن يملأ كل سطر، والكتابة في السطر المختار.

/// سطر في النموذج خارج الجدول. [key] ثابت ما دام ملف النموذج نفسه.
class TplLine {
  const TplLine(this.key, this.text);
  final String key, text;
}

/// حقول أعلى الورقة وأسمائها (بترتيب عرضها).
const headLabels = {
  'h.unit': 'اسم الوحدة الكامل (من المرجع) مع القسم',
  'h.ownUnit': 'اسم الوحدة الكامل وحده',
  'h.section': 'القسم',
  'h.formation': 'التشكيل',
  'h.folder': 'اسم الإضبارة ورقمها معاً',
  'h.folderName': 'اسم الإضبارة وحده',
  'h.folderNumber': 'رقم الإضبارة وحده',
  'h.year': 'السنة',
  'h.grade': 'الصنف',
  'h.kind': 'صادرة / واردة',
};

/// حقول واجهة الإضبارة.
const coverLabels = {
  'unit': 'اسم الوحدة الكامل (من المرجع)',
  'section': 'القسم',
  'name': 'اسم الإضبارة',
  'number': 'رقم الإضبارة',
  'year': 'السنة',
  'total': 'عدد الوثائق',
  'أ': 'عدد وثائق صنف أ',
  'ب': 'عدد وثائق صنف ب',
  'ج': 'عدد وثائق صنف ج',
};

/// أعمدة فهرس الأضابير.
const indexFields = {
  'seq': 'التسلسل',
  'name': 'اسم الإضبارة',
  'number': 'رقم الإضبارة',
  'date': 'السنة',
  'count': 'عدد الوثائق',
  'أ': 'عدد صنف أ',
  'ب': 'عدد صنف ب',
  'ج': 'عدد صنف ج',
  'out': 'عدد الصادرة',
  'in': 'عدد الواردة',
  'section': 'القسم',
  'ownUnit': 'اسم الوحدة الكامل',
};

final unitLineRe = RegExp(r'^(\s*الوح[ـ]*دة\s*[:：]\s*)$');
final formationLineRe = RegExp(r'^(\s*التشكيل\s*[:：]\s*)$');
final folderLineRe = RegExp(r'^(\s*اسم\s*ورقم\s*ال?[اأإ]ضبار[ةه]\s*)');
final folderYearRe = RegExp(r'(لسنة|لعام|سنة|عام)\s*\(?\s*\d{4}');
final gradeLineRe = RegExp(r'^(\s*الصنف\s*[:：]\s*)');
final dateLineRe = RegExp(r'^(\s*التاريخ\s*[:：][\s/]*)(\d{4})(\s*)$');
final _anyYear = RegExp(r'(?<!\d)(19|20)\d\d(?!\d)|(?<![٠-٩])[١٢][٠٩][٠-٩]{2}(?![٠-٩])');
final _gradeBrackets = RegExp(r'(صنف\s*)\(\s*[أابج]?\s*\)');
final _emptyBrackets = RegExp(r'\(\s*[.…ـ_\-]*\s*\)');
final _blankRun = RegExp(r'(?<![\u0621-\u064A])[.…ـ_]{3,}(?![\u0621-\u064A])');

String _plain(String t) => arabicKey(t.replaceAll('ـ', ''));
String lineKey(String text) => 'س:${_plain(text)}';

/// السطر الذي يعرفه البرنامج وحده لهذا الحقل (نموذج بنفس ترتيب النماذج الحالية).
String? autoLine(String field, List<TplLine> lines) {
  final re = switch (field) {
    'h.unit' => unitLineRe,
    'h.formation' => formationLineRe,
    'h.folder' => folderLineRe,
    'h.grade' => gradeLineRe,
    _ => null,
  };
  for (final l in lines) {
    if (!l.key.startsWith('س:')) continue;
    if (re != null ? re.hasMatch(l.text) : field == 'h.year' && (folderLineRe.hasMatch(l.text) && folderYearRe.hasMatch(l.text) || dateLineRe.hasMatch(l.text))) return l.key;
  }
  return null;
}

/// سطر فهرس السنة: «فهرس الأضابير … لعام (2019)».
String? autoIndexLine(String field, List<TplLine> lines) => switch (field) {
      'h.year' => autoIndexYear(lines),
      'h.unit' || 'h.formation' => autoLine(field, lines),
      _ => null,
    };

String? autoIndexYear(List<TplLine> lines) =>
    lines.where((l) => RegExp(r'(لعام|العام|سنة|لسنة)').hasMatch(l.text) && RegExp(r'(19|20)\d\d').hasMatch(l.text)).firstOrNull?.key;

/// أي حقل من الواجهة يخص هذا السطر («اسم الدائرة :»، «عدد الوثائق صنف(أ) :»)، أو null.
String? coverFieldOf(String text) {
  final colon = text.indexOf(':');
  if (colon < 0) return null;
  String k(String t) => arabicKey(t.replaceAll('ـ', '')).replaceAll(RegExp(r'[\s()]'), '');
  final label = k(text.substring(0, colon));
  if (label.contains(k('اسمالدائره'))) return 'unit';
  if (label.startsWith(k('القسم'))) return 'section';
  if (label.contains(k('اسمالاضباره'))) return 'name';
  if (label.contains(k('رقمالاضباره'))) return 'number';
  if (label.contains(k('عددالوثائقصنف'))) {
    final g = RegExp(r'صنف\s*\(?\s*([أابج])').firstMatch(text.substring(0, colon).replaceAll('ـ', ''))?[1];
    return g == 'ا' ? 'أ' : g;
  }
  return label.contains(k('عددالوثائق')) ? 'total' : null;
}

/// اقتراح سطر لحقل: ما يعرفه البرنامج، وإلا سطر عنوانه يدل عليه ومكانه فارغ. null = لا اقتراح.
String? suggestLine(String field, List<TplLine> lines) {
  final a = autoLine(field, lines);
  if (a != null) return a;
  final words = switch (field) {
    'h.unit' => ['اسم الدائرة', 'اسم الوحدة', 'الوحدة', 'الدائرة'],
    'h.section' => ['القسم', 'الشعبة'],
    'h.formation' => ['التشكيل'],
    'h.folder' => ['اسم ورقم الاضبارة'],
    'h.folderName' => ['اسم الاضبارة'],
    'h.folderNumber' => ['رقم الاضبارة'],
    'h.grade' => ['الصنف', 'درجة التصنيف'],
    'h.year' => ['السنة', 'لسنة', 'العام', 'لعام'],
    'h.kind' => ['نوع الكتب', 'نوع السجل'],
    _ => const <String>[],
  };
  for (final l in lines) {
    final c = l.text.replaceFirst('：', ':').indexOf(':');
    final label = _plain(c < 0 ? l.text : l.text.substring(0, c)).replaceAll(RegExp(r'[()._…]'), '').trim(), rest = c < 0 ? '' : l.text.substring(c + 1);
    final empty = rest.replaceAll(RegExp(r'[\s.…ـ_()/\-]'), '').isEmpty;
    if (field == 'h.year' && c < 0 && words.any((w) => l.text.contains(w)) && _anyYear.hasMatch(l.text)) return l.key;
    if (words.any((w) => label == _plain(w)) && (empty || field == 'h.year' && _anyYear.hasMatch(rest))) return l.key;
  }
  return null;
}

/// قيم حقول اختيرت لعمود واحد: «اسم الإضبارة (رقمها)»، وغيرها بينها « - ».
String joinFields(List<(String field, String value)> v) {
  var out = '', last = '';
  for (final (f, x) in v) {
    if (x.trim().isEmpty) continue;
    out = out.isEmpty ? x : ((last == 'folderName' && f == 'fileRef') || (last == 'name' && f == 'number') ? '$out ($x)' : '$out - $x');
    last = f;
  }
  return out;
}

final yearTail = RegExp(r'\s*(?<![\u0621-\u064A])(لسنة|لعام|للعام|سنة|عام)\s*\(?\s*(?:\d|[٠-٩]).*$');

/// نص السطر بعد كتابة القيم فيه: السنة بدل المكتوبة والصنف بين قوسيه، وغيرهما بعد «:» أو مكان القوسين الفارغين أو النقاط
/// (كل قيمة في فراغ إن وُجد أكثر من فراغ)، وإلا في آخره. و«لسنة ٢٠٢٠» بعد الفراغ تبقى في مكانها.
String composeLine(String text, List<(String field, String value)> values) {
  var out = text, wrote = false;
  final rest = <(String, String)>[];
  for (final (field, value) in values) {
    if (value.trim().isEmpty) continue;
    if (field.endsWith('year') && _anyYear.hasMatch(out)) {
      out = out.replaceFirst(_anyYear, value);
    } else if (field == 'h.grade' && _gradeBrackets.hasMatch(out)) {
      out = out.replaceFirstMapped(_gradeBrackets, (m) => '${m[1]}($value)');
    } else {
      rest.add((field, value));
    }
  }
  for (final (_, value) in rest) {
    final c = out.replaceAll('：', ':').indexOf(':'), head = c < 0 ? '' : out.substring(0, c + 1), body = c < 0 ? out : out.substring(c + 1);
    if (_emptyBrackets.hasMatch(body)) {
      out = '$head${body.replaceFirst(_emptyBrackets, '($value)')}';
    } else if (_blankRun.hasMatch(body)) {
      out = '$head${c < 0 || body.startsWith(' ') ? '' : ' '}${body.replaceFirst(_blankRun, value)}';
    } else if (wrote) {
      out = '${out.trimRight()} - $value';
    } else if (c >= 0) {
      out = '$head $value${yearTail.stringMatch(body) ?? ''}';
    } else {
      out = '${out.trimRight()} $value';
    }
    wrote = true;
  }
  return out;
}

String _textOf(XmlElement p) => descendantsNamed(p, 't').map((t) => t.innerText).join();

/// فقرات النموذج التي يمكن الكتابة فيها (خارج [table]، وخارج مربعات التواقيع).
Iterable<XmlElement> _paras(XmlNode root, XmlElement? table) sync* {
  final sign = <XmlElement>{
    for (final b in [...descendantsNamed(root, 'txbxContent'), ...descendantsNamed(root, 'txBody')])
      if (isSignatureBox([for (final p in descendantsNamed(b, 'p')) _textOf(p)])) b,
  };
  for (final p in descendantsNamed(root, 'p').toList()) {
    if (descendantsNamed(p, 'p').isNotEmpty || _textOf(p).trim().isEmpty) continue;
    if (p.ancestors.any((a) => identical(a, table) || sign.contains(a))) continue;
    yield p;
  }
}

XmlElement? _tableOf(XmlDocument doc, int? sheet) => sheet == null ? null : descendantsNamed(doc, 'tbl').elementAtOrNull(sheet);

String? _drawingPath(OoxmlPackage pkg, int sheet) {
  final sp = sheetPathOf(pkg, sheet), sx = sp == null ? null : pkg.xml(sp);
  if (sp == null || sx == null) return null;
  for (final a in descendantsNamed(sx, 'drawing').firstOrNull?.attributes ?? const <XmlAttribute>[]) {
    if (a.name.local == 'id') return pkg.rels(sp)[a.value];
  }
  return null;
}

/// كل أسطر النموذج خارج الجدول. [sheet] رقم الورقة أو الجدول (null = كل الملف: الواجهة).
/// [tables] = false: بلا أسطر الجداول الأخرى (وورد).
List<TplLine> templateLines(String name, Uint8List bytes, {int? sheet, int headerRow = 0, bool tables = true}) {
  final out = <String, TplLine>{};
  final pkg = OoxmlPackage(bytes);
  if (isDocxTemplate(name)) {
    final doc = pkg.xml('word/document.xml');
    if (doc == null) return const [];
    for (final p in _paras(doc, _tableOf(doc, sheet))) {
      final t = _textOf(p);
      if (!tables && p.ancestors.any((a) => a is XmlElement && a.localName == 'tbl')) continue;
      if (!t.contains('[[وحدة')) out.putIfAbsent(lineKey(t), () => TplLine(lineKey(t), t));
    }
    return out.values.toList();
  }
  final dp = _drawingPath(pkg, sheet ?? 0), dx = dp == null ? null : pkg.xml(dp);
  if (dx != null) {
    for (final p in _paras(dx, null)) {
      final t = _textOf(p);
      out.putIfAbsent(lineKey(t), () => TplLine(lineKey(t), t));
    }
  }
  final sh = loadTableFile('نموذج.xlsx', bytes).sheets.where((x) => x.index == (sheet ?? 0)).firstOrNull;
  if (sh != null) {
    for (var r = 0; r < headerRow && r < sh.rows.length; r++) {
      String? last;
      for (var c = 0; c < sh.rows[r].length; c++) {
        final t = sh.rows[r][c];
        if (t.trim().isEmpty || t == last) continue; // الخلية المدموجة تتكرر
        last = t;
        out['خ:$r:$c'] = TplLine('خ:$r:$c', t);
      }
    }
  }
  return out.values.toList();
}

void _write(XmlElement p, List<(String, String)> values) {
  final ts = descendantsNamed(p, 't').toList(), text = _textOf(p), next = composeLine(text, values);
  if (next == text || ts.isEmpty) return;
  // النص كله في أول قطعة مكتوبة (بخطها)، والباقي يُفرّغ
  final at = ts.indexWhere((t) => t.innerText.trim().isNotEmpty), first = ts[at < 0 ? 0 : at];
  for (final t in ts) {
    t.children.clear();
  }
  first.children.add(XmlText(next));
  if (first.name.prefix == 'w') first.setAttribute('xml:space', 'preserve');
}

Map<String, List<(String, String)>> _byLine(Map<String, String> lines, Map<String, String> values) {
  final out = <String, List<(String, String)>>{};
  // بترتيب ثابت (والسنة آخراً: تُستبدل في مكانها)
  for (final f in values.keys.toList()..sort((a, b) => (a.endsWith('year') ? 1 : 0) - (b.endsWith('year') ? 1 : 0))) {
    final k = lines[f];
    if (k != null && k.isNotEmpty) (out[k] ??= []).add((f, values[f]!));
  }
  return out;
}

/// يكتب القيم في الأسطر المختارة داخل مستند وورد مفتوح.
void applyDocLines(XmlDocument doc, int? sheet, Map<String, String> lines, Map<String, String> values) {
  final by = _byLine(lines, values);
  if (by.isEmpty) return;
  for (final p in _paras(doc, _tableOf(doc, sheet)).toList()) {
    final v = by[lineKey(_textOf(p))];
    if (v != null) _write(p, v);
  }
}

/// مثلها لملف كامل (وورد أو إكسل).
Uint8List applyLines(String name, Uint8List bytes, Map<String, String> lines, Map<String, String> values, {required int sheet}) {
  final by = _byLine(lines, values);
  if (by.isEmpty) return bytes;
  Uint8List swap(Uint8List b, String path, XmlDocument doc) {
    final out = Archive();
    for (final f in openZip(b).files) {
      out.add(f.name == path ? ArchiveFile.bytes(path, utf8.encode(doc.toXmlString())) : f);
    }
    return Uint8List.fromList(ZipEncoder().encodeBytes(out));
  }

  final pkg = OoxmlPackage(bytes);
  if (isDocxTemplate(name)) {
    final doc = pkg.xml('word/document.xml');
    if (doc == null) return bytes;
    applyDocLines(doc, sheet, lines, values);
    return swap(bytes, 'word/document.xml', doc);
  }
  var out = bytes;
  final dp = _drawingPath(pkg, sheet), dx = dp == null ? null : pkg.xml(dp);
  if (dp != null && dx != null && by.keys.any((k) => k.startsWith('س:'))) {
    for (final p in _paras(dx, null).toList()) {
      final v = by[lineKey(_textOf(p))];
      if (v != null) _write(p, v);
    }
    out = swap(out, dp, dx);
  }
  final cells = [for (final k in by.keys) if (k.startsWith('خ:')) k];
  if (cells.isNotEmpty) {
    final t = loadTableFile('نموذج.xlsx', out), sh = t.sheets.where((x) => x.index == sheet).firstOrNull;
    final edits = <CellEdit>[];
    for (final k in cells) {
      final p = k.split(':'), r = int.parse(p[1]), c = int.parse(p[2]);
      if (sh == null || r >= sh.rows.length || c >= sh.rows[r].length) continue;
      edits.add(CellEdit(sheetIndex: sheet, row: r, col: c, value: composeLine(sh.rows[r][c], by[k]!)));
    }
    if (edits.isNotEmpty) out = applyEdits(t, edits, highlight: false);
  }
  return out;
}

/// قيم أعلى الورقة: لإضبارة (سجل الترحيل)، أو لقسم (سجل أرقام الكتب والفهرس).
Map<String, String> headValues(ArchiveStore s, {ArchiveFolder? folder, ArchiveSection? section, String grade = '', DocKind? kind}) {
  final sec = section ?? s.sectionOf(folder!), year = s.yearOf(sec).year;
  final number = folder == null ? '' : rtlNumber(indicDigits(folderNumberOnly(folder.number))), name = folder == null ? '' : folderTitle(folder.name, folder.number);
  return {
    'h.unit': unitLineOf(s, [if (folder != null) folder], section: folder == null ? sec : null),
    'h.ownUnit': s.ownUnitOfYear(year).trim(),
    'h.section': sec.name,
    'h.formation': formationOf(s).trim(),
    if (folder != null) 'h.folder': '$name ($number)',
    if (folder != null) 'h.folderName': name,
    if (folder != null) 'h.folderNumber': number,
    if (grade.isNotEmpty) 'h.grade': grade,
    if (kind != null) 'h.kind': kind == DocKind.outgoing ? 'الصادرة' : 'الواردة',
    'h.year': indicDigits('$year'),
  };
}

/// ربط فهرس الأضابير أو الواجهة الذي اختاره المستخدم. null = كما يفهمه البرنامج من العناوين.
({Map<String, int> cols, Map<String, String> lines})? indexMapOf(ArchiveStore s, String scope) {
  final j = (s.extra['indexMaps'] as Map?)?[scope];
  if (j is! Map) return null;
  return (
    cols: {for (final e in ((j['cols'] as Map?) ?? const {}).entries) '${e.key}': (e.value as num).toInt()},
    lines: {for (final e in ((j['lines'] as Map?) ?? const {}).entries) '${e.key}': '${e.value}'},
  );
}

void setIndexMap(ArchiveStore s, String scope, ({Map<String, int> cols, Map<String, String> lines})? m) {
  final all = {...((s.extra['indexMaps'] as Map?) ?? const {})}..remove(scope);
  if (m != null) all[scope] = {'cols': m.cols, 'lines': m.lines};
  s.extra['indexMaps'] = all;
}

Map<String, String>? coverLinesOf(ArchiveStore s) =>
    s.extra['coverLines'] is Map ? {for (final e in (s.extra['coverLines'] as Map).entries) '${e.key}': '${e.value}'} : null;

/// عناوين أعمدة نموذج الفهرس حسب عمود الشبكة («العدد حسب درجات التصنيف أ»).
List<String> indexHeads(Uint8List bytes) {
  final doc = OoxmlPackage(bytes).xml('word/document.xml'), tbl = doc == null ? null : indexTable(doc)?.$2;
  if (tbl == null) return const [];
  final n = detectIndexLayout(tbl, atLeast: 1).headerRows, out = <String>[];
  for (final tr in childrenNamed(tbl, 'tr').take(n)) {
    for (final c in docxRowCells(tr)) {
      final t = docxCellText(c.tc).replaceAll(RegExp(r'\s+'), ' ').trim();
      while (out.length < c.start + c.span) {
        out.add('');
      }
      if (t.isEmpty) continue;
      for (var i = c.start; i < c.start + c.span; i++) {
        out[i] = out[i].isEmpty ? t : '${out[i]} $t';
      }
    }
  }
  return out;
}

/// نسخة من النماذج المكتوبة قبل تبديل نموذجها: «نماذج/قبل التغيير/<الوقت> <العنوان>/<السنة> <القسم>/…». يرجع عددها.
/// [what]: 'register' أو 'book' أو 'index' أو 'cover'.
Future<int> keepOldForms(ArchiveStore s, String what, String label, {Iterable<ArchiveFolder> folders = const [], DocKind? kind, DateTime? now}) async {
  final sep = Platform.pathSeparator, t = now ?? DateTime.now();
  String two(int n) => n.toString().padLeft(2, '0');
  final base = 'نماذج${sep}قبل التغيير$sep${safeName('${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}-${two(t.minute)}-${two(t.second)} $label')}';
  var n = 0;
  Future<void> copy(File f, ArchiveSection sec) async {
    if (!await f.exists()) return;
    final to = File('${s.root.path}$sep$base$sep${safeName('${s.yearOf(sec).year} ${sec.name}')}$sep${f.uri.pathSegments.last}');
    await to.parent.create(recursive: true);
    await f.copy(to.path);
    n++;
  }

  if (what == 'register' || what == 'cover') {
    for (final f in folders.toList()) {
      final sec = s.sectionOf(f);
      if (what == 'cover') {
        await copy(File('${s.root.path}$sep${coverPath(s, f)}'), sec);
        continue;
      }
      final d = Directory('${s.root.path}$sep${s.folderPath(f)}');
      if (!await d.exists()) continue;
      for (final e in await d.entries().toList()) {
        if (e is File && isFormFile(e.uri.pathSegments.last, [registerBase(f)])) await copy(e, sec);
      }
    }
  } else {
    for (final sec in s.sections.toList()) {
      final d = Directory('${s.root.path}$sep${s.yearOf(sec).year}$sep${safeName(sec.name)}');
      if (!await d.exists()) continue;
      final base = what == 'index' ? indexBase(sec, s.yearOf(sec).year) : bookBase(sec, kind!);
      for (final e in await d.entries().toList()) {
        if (e is File && isFormFile(e.uri.pathSegments.last, [base])) await copy(e, sec);
      }
    }
  }
  return n;
}
