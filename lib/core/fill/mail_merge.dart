import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import '../output_style.dart';
import '../normalize.dart';
import '../ooxml/package.dart';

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
  final archive = ZipDecoder().decodeBytes(template);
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
