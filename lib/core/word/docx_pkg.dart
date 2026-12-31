import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';
import '../safe_zip.dart';

/// حزمة أوفيس قابلة للتعديل (وورد، بوربوينت): الأجزاء (ملفات داخل zip) تُقرأ وتُكتب، والعلاقات وأنواع المحتوى تُحدَّث.
class OpcPkg {
  OpcPkg(Uint8List bytes) {
    final a = openZip(bytes);
    for (final f in a.files) {
      if (f.isFile) parts[f.name] = f.readBytes() ?? Uint8List(0);
    }
  }

  final parts = <String, Uint8List>{};
  final _xml = <String, XmlDocument>{};

  bool has(String p) => parts.containsKey(p);

  XmlDocument? xml(String p) {
    final cached = _xml[p];
    if (cached != null) return cached;
    final b = parts[p];
    if (b == null) return null;
    var s = utf8.decode(b, allowMalformed: true);
    if (s.isNotEmpty && s.codeUnitAt(0) == 0xFEFF) s = s.substring(1);
    return _xml[p] = XmlDocument.parse(s);
  }

  void setXml(String p, XmlDocument d) => _xml[p] = d;

  /// ينسى ما قُرئ من الأجزاء (بعد استبدالها كلها).
  void forget() => _xml.clear();
  void forgetPart(String p) => _xml.remove(p);

  /// مسار الجزء الذي تشير إليه العلاقة [rid] من [part]، أو null (خارجي أو مفقود).
  String? target(String part, String? rid, [Map<String, (String, String, bool)>? map]) {
    final r = rid == null ? null : (map ?? relMap(part))[rid];
    if (r == null || r.$3) return null;
    if (r.$2.startsWith('/')) return r.$2.substring(1);
    final base = part.split('/')..removeLast();
    for (final s in r.$2.split('/')) {
      if (s == '..') {
        if (base.isNotEmpty) base.removeLast();
      } else if (s != '.') {
        base.add(s);
      }
    }
    return base.join('/');
  }

  /// أول جزء مرتبط بـ[part] من نوع [kind] (آخر كلمة في نوع العلاقة: slideLayout، theme، notesSlide…).
  String? related(String part, String kind) {
    final map = relMap(part);
    for (final e in map.entries) {
      if (e.value.$1.endsWith('/$kind')) return target(part, e.key, map);
    }
    return null;
  }

  /// يحذف الأجزاء التي لا يشير إليها شيء (صور ورسوم شرائح محذوفة): الملف أصغر، والمحذوف لا يبقى مخفياً داخله.
  int prune() {
    final keep = <String>{'[Content_Types].xml', '_rels/.rels'}, todo = <String>[''];
    while (todo.isNotEmpty) {
      final p = todo.removeLast(), rel = p.isEmpty ? '_rels/.rels' : relsOf(p);
      if (!has(rel)) continue;
      keep.add(rel);
      final map = relMap(p);
      for (final id in map.keys) {
        final t = target(p, id, map);
        if (t != null && has(t) && keep.add(t)) todo.add(t);
      }
    }
    final gone = [for (final k in parts.keys) if (!keep.contains(k)) k];
    // حزمة بعلاقات غير مفهومة: لا يُحذف شيء
    if (keep.length < 4) return 0;
    for (final k in gone) {
      parts.remove(k);
      forgetPart(k);
      if (!k.endsWith('.rels')) removeOverride(k);
    }
    return gone.length;
  }

  static String relsOf(String part) {
    final i = part.lastIndexOf('/');
    return i < 0 ? '_rels/$part.rels' : '${part.substring(0, i)}/_rels/${part.substring(i + 1)}.rels';
  }

  XmlDocument rels(String part) {
    final p = relsOf(part);
    final d = xml(p);
    if (d != null) return d;
    final n = XmlDocument.parse('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"/>');
    parts[p] = Uint8List(0);
    return _xml[p] = n;
  }

  /// العلاقات: id ← (النوع، الهدف، خارجي؟)
  Map<String, (String, String, bool)> relMap(String part) => {
        for (final r in rels(part).rootElement.childElements)
          if (r.getAttribute('Id') != null)
            r.getAttribute('Id')!: (r.getAttribute('Type') ?? '', r.getAttribute('Target') ?? '', r.getAttribute('TargetMode') == 'External'),
      };

  String addRel(String part, String type, String target, {bool external = false}) {
    final root = rels(part).rootElement;
    final used = {for (final r in root.childElements) r.getAttribute('Id')};
    var n = used.length + 1;
    while (used.contains('rIdNx$n')) {
      n++;
    }
    final id = 'rIdNx$n';
    root.children.add(XmlElement(XmlName('Relationship'), [
      XmlAttribute(XmlName('Id'), id),
      XmlAttribute(XmlName('Type'), type),
      XmlAttribute(XmlName('Target'), target),
      if (external) XmlAttribute(XmlName('TargetMode'), 'External'),
    ]));
    return id;
  }

  XmlDocument get _types => xml('[Content_Types].xml')!;

  void ensureDefault(String ext, String contentType) {
    final root = _types.rootElement;
    final e = ext.toLowerCase();
    if (root.childElements.any((x) => x.localName == 'Default' && (x.getAttribute('Extension') ?? '').toLowerCase() == e)) return;
    root.children.insert(0, XmlElement(XmlName('Default'), [XmlAttribute(XmlName('Extension'), e), XmlAttribute(XmlName('ContentType'), contentType)]));
  }

  void ensureOverride(String partName, String contentType) {
    final root = _types.rootElement;
    final pn = partName.startsWith('/') ? partName : '/$partName';
    if (root.childElements.any((x) => x.localName == 'Override' && x.getAttribute('PartName') == pn)) return;
    root.children.add(XmlElement(XmlName('Override'), [XmlAttribute(XmlName('PartName'), pn), XmlAttribute(XmlName('ContentType'), contentType)]));
  }

  /// نوع محتوى الجزء المكتوب باسمه، ونوع الامتداد.
  String? typeOf(String partName) => _types.rootElement.childElements.where((x) => x.localName == 'Override' && x.getAttribute('PartName') == '/$partName').firstOrNull?.getAttribute('ContentType');
  String? defaultType(String ext) => _types.rootElement.childElements.where((x) => x.localName == 'Default' && (x.getAttribute('Extension') ?? '').toLowerCase() == ext.toLowerCase()).firstOrNull?.getAttribute('ContentType');

  void removeOverride(String partName) {
    final pn = partName.startsWith('/') ? partName : '/$partName';
    _types.rootElement.children.removeWhere((x) => x is XmlElement && x.localName == 'Override' && x.getAttribute('PartName') == pn);
  }

  /// اسم جزء غير مستخدم: word/media/image7.png ...
  String freeName(String dir, String stem, String ext) {
    var n = 1;
    while (parts.containsKey('$dir/$stem$n.$ext')) {
      n++;
    }
    return '$dir/$stem$n.$ext';
  }

  /// يكتب ما قُرئ وعُدّل ([only] فقط إن حُدد) في الأجزاء. ما لم يتغير يبقى بنفس نسخته في الذاكرة.
  void flush([Set<String>? only]) {
    for (final e in _xml.entries) {
      if (only != null && !only.contains(e.key)) continue;
      final now = utf8.encode(e.value.toXmlString()), was = parts[e.key];
      if (was == null || !_same(was, now)) parts[e.key] = now;
    }
  }

  static bool _same(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// حالة الملف الآن (للتراجع): الأجزاء غير المتغيرة مشتركة فلا تأخذ ذاكرة.
  Map<String, Uint8List> freeze([Set<String>? only]) {
    flush(only);
    return Map.of(parts);
  }

  /// يرجع إلى حالة محفوظة بـ[freeze]. [flushed] كل المعدّل كُتب قبلها ولا حاجة لكتابته الآن.
  void thaw(Map<String, Uint8List> state, {bool flushed = false}) {
    if (!flushed) flush();
    _xml.removeWhere((k, _) => !identical(state[k], parts[k]));
    parts
      ..clear()
      ..addAll(state);
  }

  Uint8List save() {
    flush();
    final a = Archive();
    // أنواع المحتوى أولاً (بعض البرامج تتوقعه أول ملف)
    final names = [...parts.keys]..sort((x, y) => x == '[Content_Types].xml' ? -1 : (y == '[Content_Types].xml' ? 1 : 0));
    for (final n in names) {
      a.add(ArchiveFile.bytes(n, parts[n]!));
    }
    return ZipEncoder().encodeBytes(a);
  }
}

/// ملف وورد (docx).
class DocxPkg extends OpcPkg {
  DocxPkg(super.bytes) {
    if (!parts.containsKey('word/document.xml')) throw const FormatException('هذا ليس ملف وورد صالحاً (.docx)');
  }

  static String relsOf(String part) => OpcPkg.relsOf(part);
  static const nsW = 'http://schemas.openxmlformats.org/wordprocessingml/2006/main';
  static const nsR = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
  static const relImage = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships/image';
  static const relHeader = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships/header';
  static const relFooter = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships/footer';
  static const relNumbering = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships/numbering';
  static const relStyles = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles';

  XmlDocument get document => xml('word/document.xml')!;

  XmlElement get body => document.rootElement.childElements.firstWhere((e) => e.localName == 'body');

  /// أجزاء النص: المستند والرؤوس والتذييلات والحواشي.
  List<String> get textParts => [
        'word/document.xml',
        for (final p in parts.keys)
          if (RegExp(r'^word/(header|footer|footnotes|endnotes)\d*\.xml$').hasMatch(p)) p,
      ];
}

// ---------------- أدوات XML ----------------

String wPrefix(XmlElement anyInDoc) {
  final root = anyInDoc.root is XmlDocument ? (anyInDoc.root as XmlDocument).rootElement : anyInDoc;
  return root.name.prefix ?? 'w';
}

XmlName wn(String local, [String prefix = 'w']) => XmlName.fromString('$prefix:$local');

Iterable<XmlElement> elems(XmlNode n, String local) => n.descendants.whereType<XmlElement>().where((e) => e.localName == local);

XmlElement? child(XmlElement e, String local) {
  for (final c in e.childElements) {
    if (c.localName == local) return c;
  }
  return null;
}

String? wAttr(XmlElement e, String local) {
  for (final a in e.attributes) {
    if (a.name.local == local) return a.value;
  }
  return null;
}

void setWAttr(XmlElement e, String local, String value, [String prefix = 'w']) {
  for (final a in e.attributes) {
    if (a.name.local == local) {
      a.value = value;
      return;
    }
  }
  e.attributes.add(XmlAttribute(XmlName.fromString('$prefix:$local'), value));
}

/// ترتيب العناصر حسب مخطط وورد (البرنامج يرفض الملف إذا الترتيب غلط).
const rPrOrder = [
  'rStyle', 'rFonts', 'b', 'bCs', 'i', 'iCs', 'caps', 'smallCaps', 'strike', 'dstrike', 'outline', 'shadow', 'emboss', 'imprint', 'noProof', //
  'snapToGrid', 'vanish', 'webHidden', 'color', 'spacing', 'w', 'kern', 'position', 'sz', 'szCs', 'highlight', 'u', 'effect', 'bdr', 'shd', //
  'fitText', 'vertAlign', 'rtl', 'cs', 'em', 'lang', 'eastAsianLayout', 'specVanish', 'oMath',
];
const pPrOrder = [
  'pStyle', 'keepNext', 'keepLines', 'pageBreakBefore', 'framePr', 'widowControl', 'numPr', 'suppressLineNumbers', 'pBdr', 'shd', 'tabs', //
  'suppressAutoHyphens', 'kinsoku', 'wordWrap', 'overflowPunct', 'topLinePunct', 'autoSpaceDE', 'autoSpaceDN', 'bidi', 'adjustRightInd', //
  'snapToGrid', 'spacing', 'ind', 'contextualSpacing', 'mirrorIndents', 'suppressOverlap', 'jc', 'textDirection', 'textAlignment', //
  'textboxTightWrap', 'outlineLvl', 'divId', 'cnfStyle', 'rPr', 'sectPr', 'pPrChange',
];
const sectPrOrder = [
  'headerReference', 'footerReference', 'footnotePr', 'endnotePr', 'type', 'pgSz', 'pgMar', 'paperSrc', 'pgBorders', 'lnNumType', 'pgNumType', //
  'cols', 'formProt', 'vAlign', 'noEndnote', 'titlePg', 'textDirection', 'bidi', 'rtlGutter', 'docGrid', 'printerSettings', 'sectPrChange',
];

/// يضع [e] مكان عنصر بنفس الاسم إن وُجد، وإلا بمكانه الصحيح حسب [order].
XmlElement putOrdered(XmlElement parent, XmlElement e, List<String> order) {
  final name = e.localName;
  final old = child(parent, name);
  if (old != null) {
    final i = parent.children.indexOf(old);
    parent.children[i] = e;
    return e;
  }
  final rank = order.indexOf(name);
  var at = parent.children.length;
  if (rank >= 0) {
    for (var i = 0; i < parent.children.length; i++) {
      final c = parent.children[i];
      if (c is XmlElement) {
        final r = order.indexOf(c.localName);
        if (r > rank) {
          at = i;
          break;
        }
      }
    }
  }
  parent.children.insert(at, e);
  return e;
}

/// خصائص الفقرة أو التشغيل (pPr / rPr)، تُنشأ أول الأب إن لم توجد.
XmlElement props(XmlElement owner, String local) {
  final p = wPrefix(owner);
  final have = child(owner, local);
  if (have != null) return have;
  final e = XmlElement(wn(local, p));
  owner.children.insert(0, e);
  return e;
}

XmlElement wEl(String local, String prefix, [Map<String, String> attrs = const {}]) =>
    XmlElement(wn(local, prefix), [for (final a in attrs.entries) XmlAttribute(wn(a.key, prefix), a.value)]);

/// عناصر XML من نص (مع تعريف البادئات المعتادة).
List<XmlNode> fragment(String xml) {
  final d = XmlDocument.parse('<root xmlns:w="${DocxPkg.nsW}" xmlns:r="${DocxPkg.nsR}" '
      'xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" '
      'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
      'xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture">$xml</root>');
  return [for (final c in d.rootElement.children) c.copy()];
}

String xmlEsc(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), '');

bool isRtlText(String s) {
  for (final r in s.runes) {
    if (r >= 0x0590 && r <= 0x08FF) return true;
    if ((r >= 0x41 && r <= 0x5A) || (r >= 0x61 && r <= 0x7A)) return false;
  }
  return true;
}

/// نص فقرة (بدون مربعات النص المتداخلة).
String paraText(XmlElement p) {
  final sb = StringBuffer();
  void walk(XmlElement e) {
    for (final c in e.childElements) {
      switch (c.localName) {
        case 'p' || 'txbxContent' || 'Fallback':
          continue;
        case 't':
          sb.write(c.innerText);
        case 'tab':
          sb.write('\t');
        case 'br' || 'cr':
          sb.write('\n');
        case 'delText':
          break;
        default:
          walk(c);
      }
    }
  }

  walk(p);
  return sb.toString();
}

/// نسخة تحمل معها تعريف كل بادئة تستعملها ومعرّفة في أصل ملفها (a14، p14…): بدونه يصير الملف تالفاً في الشريحة الأخرى.
XmlElement detached(XmlElement el) {
  final e = el.copy(), need = <String>{};
  // تعريف داخل عنصر ابن لا يفيد إخوته: نتتبّع ما هو معرّف في كل مستوى
  void walk(XmlElement x, Set<String> have) {
    final own = {for (final a in x.attributes) if (a.name.prefix == 'xmlns') a.name.local};
    final h = own.isEmpty ? have : {...have, ...own};
    for (final p in [x.name.prefix, for (final a in x.attributes) a.name.prefix, ...(x.getAttribute('Requires') ?? '').split(' ')]) {
      // بادئات مذكورة كنص (mc:Choice Requires="p14") تحتاج التعريف أيضاً
      if (p != null && p.isNotEmpty && p != 'xmlns' && p != 'xml' && !h.contains(p)) need.add(p);
    }
    for (final c in x.childElements) {
      walk(c, h);
    }
  }

  walk(e, const {});
  for (final p in need) {
    for (XmlElement? up = el; up != null; up = up.parentElement) {
      final a = up.attributes.where((a) => a.name.prefix == 'xmlns' && a.name.local == p).firstOrNull;
      if (a != null) {
        e.attributes.add(a.copy());
        break;
      }
    }
  }
  return e;
}
