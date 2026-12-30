import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import '../output_style.dart';
import '../normalize.dart';
import '../ooxml/package.dart';
import '../tables/table_source.dart' show TableSheet, sheetBlocks;
import '../safe_zip.dart';

/// الحقول بالقالب تنكتب هيچ: {{الاسم}} أو {{الرقم الإحصائي}}.
final placeholderRe = RegExp(r'\{\{\s*([^{}]+?)\s*\}\}');

/// أسماء الحقول الموجودة بقالب وورد.
List<String> docxPlaceholders(Uint8List template) {
  final doc = OoxmlPackage(template).xml('word/document.xml')!;
  final names = <String>[];
  for (final p in descendantsNamed(doc, 'p')) {
    final text = descendantsNamed(p, 't').map((t) => t.innerText).join();
    for (final m in placeholderRe.allMatches(text)) {
      final n = m.group(1)!.trim();
      if (!names.contains(n)) names.add(n);
    }
  }
  return names;
}

/// يربط اسم الحقل بالقالب ويه عمود البيانات (بالاسم بعد التوحيد، أو بالمعنى مثل "رقم احصائي" = "الرقم الإحصائي").
int matchColumn(String placeholder, List<String> headers) {
  final k = compareKey(placeholder);
  for (var i = 0; i < headers.length; i++) {
    if (compareKey(headers[i]) == k) return i;
  }
  final cf = canonicalField(placeholder);
  if (!cf.startsWith('h:')) {
    for (var i = 0; i < headers.length; i++) {
      if (canonicalField(headers[i]) == cf) return i;
    }
  }
  return -1;
}

/// يعبي قالب وورد بقيم صف واحد. الحقول الي ما لها قيمة تبقى فارغة.
Uint8List fillDocx(Uint8List template, Map<String, String> values) {
  values = {for (final e in values.entries) e.key: outDigits(e.value)};
  final archive = openZip(template);
  final out = Archive();
  for (final f in archive.files) {
    if (!f.isFile) continue;
    var data = f.readBytes() ?? Uint8List(0);
    final isPart = f.name == 'word/document.xml' ||
        RegExp(r'^word/(header|footer)\d*\.xml$').hasMatch(f.name);
    if (isPart) {
      final doc = XmlDocument.parse(utf8.decode(data, allowMalformed: true));
      for (final p in descendantsNamed(doc, 'p').toList()) {
        _fillParagraph(p, values);
      }
      data = Uint8List.fromList(utf8.encode(doc.toXmlString()));
    }
    out.add(ArchiveFile.bytes(f.name, data));
  }
  return ZipEncoder().encodeBytes(out);
}

String _lookup(Map<String, String> values, String name) {
  if (values.containsKey(name)) return values[name]!;
  final k = compareKey(name);
  for (final e in values.entries) {
    if (compareKey(e.key) == k) return e.value;
  }
  return '';
}

void _fillParagraph(XmlElement p, Map<String, String> values) {
  final ts = descendantsNamed(p, 't').toList();
  if (ts.isEmpty) return;
  final full = ts.map((t) => t.innerText).join();
  if (!placeholderRe.hasMatch(full)) return;
  // نحاول نستبدل داخل كل قطعة نص لوحدها (يحافظ على التنسيق بالكامل)
  var allInside = true;
  for (final t in ts) {
    final s = t.innerText;
    final opens = '{{'.allMatches(s).length, closes = '}}'.allMatches(s).length;
    if (opens != closes || (s.contains('{') && !placeholderRe.hasMatch(s) && s.contains('{{'))) {
      allInside = false;
      break;
    }
  }
  final crossing = placeholderRe.allMatches(full).length !=
      ts.fold<int>(0, (a, t) => a + placeholderRe.allMatches(t.innerText).length);
  if (allInside && !crossing) {
    for (final t in ts) {
      final s = t.innerText;
      if (!placeholderRe.hasMatch(s)) continue;
      _setText(t, s.replaceAllMapped(placeholderRe, (m) => _lookup(values, m.group(1)!.trim())));
    }
    return;
  }
  // الحقل متقطع بين أكثر من قطعة: نجمع نص الفقرة بأول قطعة (بتنسيقها) ونفرغ الباقي
  _setText(ts.first, full.replaceAllMapped(placeholderRe, (m) => _lookup(values, m.group(1)!.trim())));
  for (final t in ts.skip(1)) {
    _setText(t, '');
  }
}

void _setText(XmlElement t, String text) {
  t.children
    ..clear()
    ..add(XmlText(text));
  if (!t.attributes.any((a) => a.name.local == 'space')) {
    t.attributes.add(XmlAttribute(XmlName('xml:space'), 'preserve'));
  }
}

/// سجل واحد للتعبئة: قيم الحقول، والاسم (لاسم الملف)، ومن أي ورقة/جدول.
class MergeRecord {
  MergeRecord(this.values, this.label, this.source);
  final Map<String, String> values;
  final String label, source;
}

/// سجلات التعبئة من أوراق البيانات:
/// - الجداول الي جنب بعض بنفس العناوين (الوجبة الأولى | الوجبة الثانية) كل جدول ينقرا لحاله، فما يضيع النص الثاني.
/// - الصف الفارغ بالحقول المطلوبة (مثل صف ما بيه غير الجدول الثاني، أو التواقيع تحت) ما يطلع ملف فارغ:
///   السجل لازم نص حقوله المربوطة (أو أكثر) بيها قيمة.
List<MergeRecord> mergeRecords(Iterable<TableSheet> sheets, List<String> fields) {
  final out = <MergeRecord>[];
  for (final sheet in sheets) {
    for (final b in sheetBlocks(sheet)) {
      final fr = b.frame;
      if (fr.headerRow < 0) continue;
      final map = {for (final f in fields) f: matchColumn(f, fr.headers)};
      final used = map.values.where((c) => c >= 0).length;
      if (used == 0) continue;
      final nameCol = fr.col('name');
      for (var r = fr.headerRow + 1; r < b.rows.length; r++) {
        final row = b.rows[r];
        final values = {for (final e in map.entries) e.key: e.value >= 0 && e.value < row.length ? row[e.value].trim() : ''};
        final filled = map.entries.where((e) => e.value >= 0 && values[e.key]!.isNotEmpty).length;
        if (filled == 0 || filled * 2 < used) continue;
        // صف عناوين مكرر بنص الورقة (نفس العناوين): مو سجل
        if (map.entries.where((e) => e.value >= 0).every((e) => compareKey(values[e.key]!) == compareKey(fr.headers[e.value]))) continue;
        final name = nameCol >= 0 && nameCol < row.length ? row[nameCol].trim() : '';
        out.add(MergeRecord(values, name, b.name));
      }
    }
  }
  return out;
}
