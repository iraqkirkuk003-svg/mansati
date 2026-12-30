import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';
import '../safe_zip.dart';

/// أدوات قراءة ملفات Office الحديثة (docx / xlsx / pptx): كلها ملفات zip بداخلها XML.
class OoxmlPackage {
  OoxmlPackage(Uint8List bytes) : _archive = openZip(bytes);

  final Archive _archive;

  bool has(String path) => _archive.find(_norm(path)) != null;

  Uint8List? bytes(String path) => _archive.find(_norm(path))?.readBytes();

  XmlDocument? xml(String path) {
    final b = bytes(path);
    if (b == null) return null;
    var s = utf8.decode(b, allowMalformed: true);
    if (s.isNotEmpty && s.codeUnitAt(0) == 0xFEFF) s = s.substring(1);
    return XmlDocument.parse(s);
  }

  /// علاقات جزء معيّن: id -> المسار الكامل للهدف داخل الحزمة.
  Map<String, String> rels(String partPath) {
    final part = _norm(partPath);
    final slash = part.lastIndexOf('/');
    final dir = slash < 0 ? '' : part.substring(0, slash);
    final file = slash < 0 ? part : part.substring(slash + 1);
    final relsPath = dir.isEmpty ? '_rels/$file.rels' : '$dir/_rels/$file.rels';
    final doc = xml(relsPath);
    final out = <String, String>{};
    if (doc == null) return out;
    for (final r in descendantsNamed(doc, 'Relationship')) {
      if (attr(r, 'TargetMode') == 'External') continue;
      final id = attr(r, 'Id');
      final target = attr(r, 'Target');
      if (id == null || target == null) continue;
      out[id] = resolvePath(dir, target);
    }
    return out;
  }

  static String _norm(String p) => p.startsWith('/') ? p.substring(1) : p;

  /// يحل مسار نسبي (مثل ../media/a.png) بالنسبة لمجلد.
  static String resolvePath(String baseDir, String target) {
    if (target.startsWith('/')) return target.substring(1);
    final parts = baseDir.isEmpty ? <String>[] : baseDir.split('/');
    for (final seg in target.split('/')) {
      if (seg == '..') {
        if (parts.isNotEmpty) parts.removeLast();
      } else if (seg != '.' && seg.isNotEmpty) {
        parts.add(seg);
      }
    }
    return parts.join('/');
  }
}

// ---------- أدوات XML بدون الاعتماد على namespaces ----------

String? attr(XmlElement e, String local) {
  for (final a in e.attributes) {
    if (a.name.local == local) return a.value;
  }
  return null;
}

XmlElement? childNamed(XmlElement e, String local) {
  for (final c in e.childElements) {
    if (c.localName == local) return c;
  }
  return null;
}

Iterable<XmlElement> childrenNamed(XmlElement e, String local) =>
    e.childElements.where((c) => c.localName == local);

Iterable<XmlElement> descendantsNamed(XmlNode n, String local) =>
    n.descendants.whereType<XmlElement>().where((c) => c.localName == local);

/// خاصية تشغيل/إطفاء مثل <w:b/> أو <w:b w:val="0"/>.
bool? toggleProp(XmlElement? parent, String local) {
  if (parent == null) return null;
  final e = childNamed(parent, local);
  if (e == null) return null;
  final v = attr(e, 'val');
  if (v == null) return true;
  return !(v == '0' || v == 'false' || v == 'off' || v == 'none');
}

/// هل النص يبدأ بحرف عربي (أول حرف قوي الاتجاه)؟
bool startsRtl(String s) {
  for (final r in s.runes) {
    if ((r >= 0x0590 && r <= 0x08FF) || (r >= 0xFB1D && r <= 0xFEFC)) return true;
    if ((r >= 0x41 && r <= 0x5A) || (r >= 0x61 && r <= 0x7A) || (r >= 0xC0 && r <= 0x24F)) {
      return false;
    }
  }
  return true; // افتراضياً عربي
}
