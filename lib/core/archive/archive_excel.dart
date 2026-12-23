import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import '../checker/checker.dart' show CellEdit;
import '../ooxml/package.dart';
import '../tables/table_source.dart';
import '../tables/table_writer.dart';
import '../tables/xlsx_builder.dart';
import 'archive_store.dart';
import 'archive_text.dart';

/// نموذج الترحيل (إكسل أو وورد): المستخدم يختار أي جدول، والنظام يتعرف على أعمدته من عناوينها
/// (ويقدر يغيّر الربط بنفسه)، وسجل الترحيل ينكتب بنفس النموذج وتنسيقه.

const _keywords = {
  'seq': ['التسلسل', 'تسلسل', 'ت', 'م', 'الرقم التسلسلي'],
  'number': ['رقم الوثيقة', 'رقم الكتاب', 'العدد', 'رقم الكتاب الصادر', 'رقم الكتاب الوارد', 'رقم'],
  'date': ['تاريخ الوثيقة', 'تاريخ الكتاب', 'التاريخ', 'تاريخ'],
  'subject': ['موضوع الوثيقة', 'الموضوع', 'موضوع الكتاب', 'موضوع'],
  'unit': ['اسم القسم/الوحدة', 'القسم/الوحدة', 'الوحدة', 'القسم', 'الجهة', 'اسم الوحدة', 'الجهة المرسلة', 'الجهة المرسل اليها'],
  'kind': ['النوع', 'نوع الوثيقة', 'صادر/وارد', 'صادرة/واردة'],
  'fileRef': ['رقم الاضبارة', 'الاضبارة', 'اضبارة'],
};

/// يقرا نموذج إكسل ويخمّن ربط الأعمدة من العناوين (المستخدم يراجعه ويعدّله قبل الاعتماد).
/// يرجع null إذا ما لكى صف عناوين.
TemplateMap? detectTemplate(String name, Uint8List bytes) {
  final t = loadTableFile(name, bytes);
  for (final s in t.sheets) {
    final hr = s.frame.headerRow;
    if (hr < 0 || hr >= s.rows.length) continue;
    final heads = [for (final h in s.rows[hr]) arabicKey(h)];
    final cols = <String, int>{};
    for (final f in _keywords.keys) {
      // الأطول أول (رقم الوثيقة قبل رقم)
      final words = [..._keywords[f]!]..sort((a, b) => b.length.compareTo(a.length));
      for (final w in words) {
        final k = arabicKey(w);
        final i = heads.indexWhere((h) => h == k || (k.length > 3 && h.contains(k)));
        if (i >= 0 && !cols.containsValue(i)) {
          cols[f] = i;
          break;
        }
      }
    }
    if (cols.length >= 2) return TemplateMap(sheet: s.index, headerRow: hr, cols: cols);
  }
  return null;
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
      'seq' => '$seq',
      'unit' => d.unit,
      'number' => rtlNumber(d.number),
      'date' => d.date,
      'subject' => d.subject,
      'kind' => d.kind.label,
      'fileRef' => rtlNumber(d.fileRef.isEmpty ? s.folderOf(d).number : d.fileRef),
      _ => '',
    };

/// سجل ترحيل الاضبارة: من النموذج نفسه (بتنسيقه وعناوينه ومعادلاته)، والوثائق المعتمدة
/// صف لكل وثيقة بعد العناوين بالتسلسل. ينبني من جديد كل مرة (فالحذف يعيد الترقيم صح).
Uint8List renderRegister(ArchiveStore s, ArchiveFolder f, Uint8List templateBytes) {
  final m = f.template;
  final word = isDocxTemplate(m.file);
  final docsCount = s.approvedOf(f).length;
  // وورد: جدول النموذج يتوسع بنسخ صف بنفس تنسيقه لكل وثيقة
  if (word) templateBytes = ensureDocxRows(templateBytes, m.sheet, m.headerRow + 1 + docsCount);
  final t = loadTableFile(word ? 'نموذج.docx' : 'نموذج.xlsx', templateBytes);
  final docs = s.approvedOf(f);
  final edits = <CellEdit>[];
  for (var i = 0; i < docs.length; i++) {
    for (final e in m.cols.entries) {
      if (e.value < 0) continue;
      edits.add(CellEdit(sheetIndex: m.sheet, row: m.headerRow + 1 + i, col: e.value, value: fieldValue(s, docs[i], e.key, i + 1)));
    }
  }
  if (edits.isEmpty) return templateBytes;
  return applyEdits(t, edits, highlight: false);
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
  final archive = ZipDecoder().decodeBytes(bytes);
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

/// مسار سجل الترحيل داخل مجلد الاضبارة (بنوع النموذج: إكسل أو وورد).
String registerPath(ArchiveStore s, ArchiveFolder f) =>
    '${s.folderPath(f)}${Platform.pathSeparator}${safeName('سجل الترحيل - ${f.name} - ${f.number}')}.${isDocxTemplate(f.template.file) ? 'docx' : 'xlsx'}';

/// يكتب سجل الاضبارة بمجلدها (بعد كل اعتماد/حذف/تعديل).
Future<File> writeRegister(ArchiveStore s, ArchiveFolder f) async {
  Uint8List tpl;
  if (f.template.file.isNotEmpty && await File('${s.root.path}${Platform.pathSeparator}${f.template.file}').exists()) {
    tpl = await File('${s.root.path}${Platform.pathSeparator}${f.template.file}').readAsBytes();
  } else {
    tpl = defaultTemplate();
    if (f.template.cols.isEmpty) f.template = defaultTemplateMap('');
  }
  final out = File('${s.root.path}${Platform.pathSeparator}${registerPath(s, f)}');
  await out.parent.create(recursive: true);
  await out.writeAsBytes(renderRegister(s, f, tpl), flush: true);
  return out;
}

/// يربط نموذج جديد بالاضبارة: النسخة تنحفظ داخل مجلدها (الأصل ما يتغير)،
/// والنموذج السابق يبقى محفوظ باسم مؤرخ (السجلات القديمة مرتبطة بيه).
Future<void> attachTemplate(ArchiveStore s, ArchiveFolder f, String name, Uint8List bytes, TemplateMap map) async {
  final sep = Platform.pathSeparator;
  final rel = '${s.folderPath(f)}${sep}نماذج$sep${safeName(name)}';
  final file = File('${s.root.path}$sep$rel');
  await file.parent.create(recursive: true);
  if (await file.exists()) {
    final stamp = DateTime.now().toIso8601String().substring(0, 19).replaceAll(':', '-');
    await file.rename('${file.path}.$stamp.قديم');
  }
  await file.writeAsBytes(bytes, flush: true);
  map.file = rel;
  f.template = map;
}
