import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

/// فحص صارم لملف أوفيس كما يفعله مايكروسوفت عند الفتح: XML سليم، وكل بادئة معرّفة، وكل علاقة تشير إلى جزء موجود،
/// وكل إشارة r:id لها علاقة، ولكل جزء نوع محتوى، ولا نوع لجزء محذوف. يرجع قائمة المشاكل.
List<String> ooxmlProblems(Uint8List bytes) {
  final out = <String>[], parts = {for (final f in ZipDecoder().decodeBytes(bytes).files) if (f.isFile) f.name: f.readBytes() ?? Uint8List(0)};
  final docs = <String, XmlElement>{};
  for (final e in parts.entries) {
    if (!e.key.endsWith('.xml') && !e.key.endsWith('.rels') && !e.key.endsWith('.vml')) continue;
    try {
      var s = utf8.decode(e.value);
      if (s.startsWith('\uFEFF')) s = s.substring(1);
      docs[e.key] = XmlDocument.parse(s).rootElement;
    } catch (x) {
      out.add('${e.key}: XML غير سليم: $x');
    }
  }
  String resolve(String part, String t) {
    if (t.startsWith('/')) return t.substring(1);
    final base = part.split('/')..removeLast();
    for (final s in t.split('/')) {
      s == '..' ? (base.isEmpty ? null : base.removeLast()) : (s == '.' ? null : base.add(s));
    }
    return base.join('/');
  }

  for (final MapEntry(key: name, value: root) in docs.entries) {
    if (name.endsWith('.rels')) {
      final i = name.indexOf('_rels/'), owner = '${name.substring(0, i)}${name.substring(i + 6, name.length - 5)}', ids = <String>{};
      for (final r in root.childElements) {
        if (!ids.add(r.getAttribute('Id') ?? '')) out.add('$name: معرّف مكرر ${r.getAttribute('Id')}');
        if (r.getAttribute('TargetMode') == 'External') continue;
        final t = resolve(owner, Uri.decodeFull((r.getAttribute('Target') ?? '').split('#').first));
        if (t.isNotEmpty && !parts.containsKey(t)) out.add('$name: يشير إلى جزء مفقود $t');
      }
      continue;
    }
    final rel = docs[name.contains('/') ? '${name.substring(0, name.lastIndexOf('/'))}/_rels/${name.substring(name.lastIndexOf('/') + 1)}.rels' : '_rels/$name.rels'], ids = {for (final r in rel?.childElements ?? const <XmlElement>[]) r.getAttribute('Id')};
    void walk(XmlElement e, Set<String> known) {
      final now = {...known, for (final a in e.attributes) if (a.name.prefix == 'xmlns') a.name.local};
      for (final p in [e.name.prefix, for (final a in e.attributes) a.name.prefix]) {
        if (p != null && p != 'xmlns' && p != 'xml' && !now.contains(p)) out.add('$name: البادئة $p غير معرّفة في ${e.name.qualified}');
      }
      for (final a in e.attributes) {
        if (a.name.prefix == 'r' && a.value.isNotEmpty && const {'id', 'embed', 'link', 'pict'}.contains(a.name.local) && !ids.contains(a.value)) out.add('$name: ${e.name.qualified} يشير إلى علاقة مفقودة ${a.value}');
      }
      for (final c in e.childElements) {
        walk(c, now);
      }
    }

    walk(root, const {});
  }
  final types = docs['[Content_Types].xml'];
  if (types == null) return [...out, 'بلا [Content_Types].xml'];
  final over = {for (final x in types.childElements) if (x.localName == 'Override') Uri.decodeFull(x.getAttribute('PartName')!.substring(1))}, ext = {for (final x in types.childElements) if (x.localName == 'Default') x.getAttribute('Extension')!.toLowerCase()};
  for (final n in parts.keys) {
    if (n != '[Content_Types].xml' && !over.contains(n) && !ext.contains(n.split('.').last.toLowerCase())) out.add('$n: بلا نوع محتوى');
  }
  for (final n in over) {
    if (!parts.containsKey(n)) out.add('نوع محتوى لجزء غير موجود $n');
  }
  // معرّفات الأشكال داخل الشريحة أو المستند فريدة
  for (final n in docs.keys.where((k) => k.startsWith('ppt/slides/slide') || k == 'word/document.xml')) {
    final l = [for (final e in docs[n]!.descendants.whereType<XmlElement>()) if (e.localName == (n.startsWith('ppt') ? 'cNvPr' : 'docPr')) e.getAttribute('id')];
    if (l.toSet().length != l.length) out.add('$n: معرّفات أشكال مكررة');
    final s = docs[n]!.childElements.where((e) => e.localName == 'body').firstOrNull?.childElements.where((e) => e.localName == 'sectPr').length ?? 0;
    if (s > 1) out.add('$n: أكثر من إعداد صفحة أخير ($s)');
  }
  return out.toSet().toList();
}
