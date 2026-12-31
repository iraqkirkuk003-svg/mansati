import 'dart:typed_data';

import 'package:xml/xml.dart';

import '../ooxml/package.dart';
import '../tables/table_source.dart';
import 'archive_excel.dart';
import 'archive_index.dart';
import 'archive_store.dart';
import 'archive_text.dart';
import '../ar_text.dart';

/// التعلم من ملفات معبّاة: المستخدم يعطي سجل ترحيل أو فهرس مملي بإيده، والنظام ياخذ منه
/// ربط الأعمدة، وأسماء الوحدات للمرجع، واسم وحدته، والاضابير وأرقامها، ويشتغل عليه كمرجع.

class LearnReport {
  int rows = 0, newUnits = 0, newFolders = 0;
  String ownUnit = '';
  int? year;
  final notes = <String>[];
  @override
  String toString() => [
        'قرأ ${counted(rows, 'صف')}',
        if (newUnits > 0) 'أضاف ${counted(newUnits, 'وحدة')} إلى المرجع',
        if (ownUnit.isNotEmpty) 'عرف اسم وحدتك: $ownUnit',
        if (newFolders > 0) 'أضاف ${counted(newFolders, 'إضبارة')}${year == null ? '' : ' لسنة $year'}',
        ...notes,
      ].join(' • ');
}

/// العناوين الي صححها المستخدم بشاشة الربط ← الحقل (تُستخدم أول شي بالتعرف على النماذج الجاية).
Map<String, String> learnedHeaders(ArchiveStore s) =>
    {for (final e in ((s.extra['learnedHeaders'] as Map?) ?? {}).entries) '${e.key}': '${e.value}'};

/// يحفظ ربط النموذج الي اعتمده المستخدم: كل عنوان عمود = أي حقل.
void learnHeaders(ArchiveStore s, List<String> headers, TemplateMap m) {
  final map = learnedHeaders(s);
  for (final e in m.cols.entries) {
    if (e.value < 0 || e.value >= headers.length) continue;
    final k = arabicKey(headers[e.value]);
    if (k.isNotEmpty) map[k] = e.key;
  }
  s.extra['learnedHeaders'] = map;
}

/// يتعلم من سجل ترحيل معبّى (إكسل أو وورد).
LearnReport learnFromFilledRegister(ArchiveStore s, String name, Uint8List bytes) {
  final r = LearnReport();
  final m = detectTemplate(name, bytes, learned: learnedHeaders(s));
  if (m == null) {
    r.notes.add('لم يُعثر على جدول بعناوين');
    return r;
  }
  final t = loadTableFile(name, bytes);
  final sh = t.sheets.firstWhere((x) => x.index == m.sheet, orElse: () => t.sheets.first);
  learnHeaders(s, m.headerRow < sh.rows.length ? sh.rows[m.headerRow] : const [], m);
  String cell(List<String> row, String f) {
    final c = m.cols[f];
    return c == null || c < 0 || c >= row.length ? '' : row[c].trim();
  }

  final outgoing = <String, int>{};
  for (var i = m.headerRow + 1; i < sh.rows.length; i++) {
    final row = sh.rows[i];
    final unit = cell(row, 'unit'), number = cell(row, 'number'), subject = cell(row, 'subject');
    if (unit.isEmpty && number.isEmpty && subject.isEmpty) continue;
    r.rows++;
    if (unit.isEmpty) continue;
    final kind = arabicKey(cell(row, 'kind'));
    if (kind.contains('صادر')) {
      outgoing[unit] = (outgoing[unit] ?? 0) + 1;
      continue;
    }
    if (s.matchUnit(unit).exact == null && !s.units.any((u) => arabicKey(u.name) == arabicKey(unit))) {
      s.addUnit(unit);
      r.newUnits++;
    }
  }
  if (s.ownUnit.isEmpty && outgoing.isNotEmpty) {
    s.ownUnit = (outgoing.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).first.key;
    r.ownUnit = s.ownUnit;
  }
  return r;
}

/// يتعلم من فهرس أضابير معبّى (وورد): السنة من عنوانه، والاضابير (الاسم والرقم) تنضاف
/// للسنة تحت [section] إذا ما موجودة.
LearnReport learnFromFilledIndex(ArchiveStore s, Uint8List bytes, {String section = 'الاضابير', int? year}) {
  final r = LearnReport();
  final doc = OoxmlPackage(bytes).xml('word/document.xml');
  final tbl = doc == null ? null : descendantsNamed(doc, 'tbl').firstOrNull;
  if (doc == null || tbl == null) {
    r.notes.add('لا يحتوي على جدول');
    return r;
  }
  if (year == null) {
    for (final p in descendantsNamed(doc, 'p')) {
      if (p.ancestors.any((a) => a is XmlElement && a.name.local == 'tbl')) continue;
      final text = westernDigits(descendantsNamed(p, 't').map((t) => t.innerText).join());
      final m = RegExp(r'(لعام|العام|لسنة|سنة)\D{0,4}((19|20)\d\d)').firstMatch(text);
      if (m != null) {
        year = int.parse(m[2]!);
        break;
      }
    }
  }
  final lay = detectIndexLayout(tbl);
  if (!lay.usable) {
    r.notes.add('تعذّر فهم أعمدة الفهرس');
    return r;
  }
  final trs = childrenNamed(tbl, 'tr').toList();
  final end = lay.totalRow ?? trs.length;
  String at(XmlElement tr, String f) {
    final col = lay.cols[f];
    if (col == null) return '';
    for (final c in docxRowCells(tr)) {
      if (col >= c.start && col < c.start + c.span) return docxCellText(c.tc).trim();
    }
    return '';
  }

  year ??= DateTime.now().year;
  r.year = year;
  final y = s.years.where((x) => x.year == year).firstOrNull ?? s.addYear(year);
  ArchiveSection? sec;
  for (var i = lay.headerRows; i < end; i++) {
    final name = at(trs[i], 'name'), number = at(trs[i], 'number');
    if (name.isEmpty || number.isEmpty) continue;
    r.rows++;
    if (s.foldersOfYear(y.id).any((f) => numberKey(f.number) == numberKey(number))) continue;
    sec ??= s.sectionsOf(y.id).where((x) => arabicKey(x.name) == arabicKey(section)).firstOrNull ?? s.addSection(y.id, section);
    s.addFolder(sec.id, name, indicDigits(plainNumber(number)));
    r.newFolders++;
  }
  return r;
}
