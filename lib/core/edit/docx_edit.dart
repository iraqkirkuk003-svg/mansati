import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import '../ooxml/package.dart';
import '../safe_zip.dart';

/// فقرة قابلة للتعديل بملف وورد (تشمل فقرات الجداول).
class EditablePara {
  EditablePara(this.index, this.text, this.inTable);
  final int index;
  final String text;
  final bool inTable;
}

List<XmlElement> _paras(XmlDocument doc) {
  final body = descendantsNamed(doc, 'body').first;
  // فقرات بديل الإصدارات القديمة (Fallback) نسخة من مربع النص نفسه: ما تنحسب
  return descendantsNamed(body, 'p').where((p) => !p.ancestors.whereType<XmlElement>().any((a) => a.localName == 'Fallback')).toList();
}

String _paraText(XmlElement p) {
  final sb = StringBuffer();
  for (final n in p.descendants.whereType<XmlElement>()) {
    // نص مربع نص جوه الفقرة إله فقرات خاصة بي (تنعدل لحالها)، مو جزء من هالفقرة
    if (n.ancestors.takeWhile((a) => a != p).whereType<XmlElement>().any((a) => a.localName == 'txbxContent' || a.localName == 'Fallback')) continue;
    switch (n.localName) {
      case 't':
        // نص محذوف بتتبع التغييرات ما نحسبه
        if (n.parent is XmlElement && (n.parent! as XmlElement).localName == 'delText') continue;
        sb.write(n.innerText);
      case 'tab':
        sb.write('\t');
      case 'br' || 'cr':
        sb.write('\n');
    }
  }
  return sb.toString();
}

/// كل فقرات المستند بالترتيب.
List<EditablePara> docxParagraphs(Uint8List bytes) {
  final doc = OoxmlPackage(bytes).xml('word/document.xml')!;
  final ps = _paras(doc);
  return [
    for (var i = 0; i < ps.length; i++)
      EditablePara(i, _paraText(ps[i]), ps[i].ancestors.whereType<XmlElement>().any((a) => a.localName == 'tc')),
  ];
}

/// يغير نص فقرات معينة ويحافظ على تنسيق الفقرة وتنسيق أول كلمة بيها، والصور بالفقرة تبقى.
Uint8List setDocxParagraphs(Uint8List bytes, Map<int, String> changes) {
  final archive = openZip(bytes);
  final doc = OoxmlPackage(bytes).xml('word/document.xml')!;
  final ps = _paras(doc);
  for (final e in changes.entries) {
    if (e.key < 0 || e.key >= ps.length) continue;
    final p = ps[e.key];
    final prefix = p.name.prefix;
    XmlName qn(String l) => XmlName(prefix == null ? l : '$prefix:$l');
    final runs = childrenNamed(p, 'r').toList();
    XmlElement? rPr;
    for (final r in runs) {
      if (descendantsNamed(r, 't').isNotEmpty) {
        rPr = childNamed(r, 'rPr')?.copy();
        break;
      }
    }
    rPr ??= runs.isEmpty ? null : childNamed(runs.first, 'rPr')?.copy();
    // نشيل الكلمات (ونبقي الرسوم/الصور)
    for (final r in runs) {
      final hasDrawing = descendantsNamed(r, 'drawing').isNotEmpty || descendantsNamed(r, 'pict').isNotEmpty;
      if (!hasDrawing) p.children.remove(r);
    }
    for (final h in childrenNamed(p, 'hyperlink').toList()) {
      p.children.remove(h);
    }
    final lines = e.value.split('\n');
    final newRun = XmlElement(qn('r'));
    if (rPr != null) newRun.children.add(rPr);
    for (var i = 0; i < lines.length; i++) {
      if (i > 0) newRun.children.add(XmlElement(qn('br')));
      final t = XmlElement(qn('t'), [XmlAttribute(XmlName('xml:space'), 'preserve')]);
      t.children.add(XmlText(lines[i]));
      newRun.children.add(t);
    }
    // بعد pPr إذا موجود
    final pPr = childNamed(p, 'pPr');
    final at = pPr == null ? 0 : p.children.indexOf(pPr) + 1;
    p.children.insert(at, newRun);
  }
  final out = Archive();
  for (final f in archive.files) {
    if (!f.isFile) continue;
    final data = f.name == 'word/document.xml'
        ? Uint8List.fromList(utf8.encode(doc.toXmlString()))
        : (f.readBytes() ?? Uint8List(0));
    out.add(ArchiveFile.bytes(f.name, data));
  }
  return ZipEncoder().encodeBytes(out);
}
