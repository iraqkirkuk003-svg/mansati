import 'dart:typed_data';

import 'package:xml/xml.dart';

import 'package.dart';

class PptxPresentation {
  PptxPresentation(this.slides);
  final List<PptxSlide> slides;
}

class PptxSlide {
  PptxSlide(this.items);

  /// العناصر بترتيبها بالشريحة.
  final List<SlideItem> items;

  String get title => items.whereType<SlideText>().where((t) => t.isTitle).map((t) => t.text).join(' ');

  String get plainText => items.map((i) => i.plainText).join('\n');
}

sealed class SlideItem {
  String get plainText;
}

class SlideText extends SlideItem {
  SlideText(this.text, {this.isTitle = false, this.level = 0, this.bold = false});
  final String text;
  final bool isTitle;
  final int level;
  final bool bold;

  @override
  String get plainText => text;
}

class SlideImage extends SlideItem {
  SlideImage(this.bytes);
  final Uint8List bytes;

  @override
  String get plainText => '';
}

class SlideTable extends SlideItem {
  /// يوحّد طول الصفوف حتى الجدول ينعرض بدون أخطاء.
  SlideTable(List<List<String>> raw) : rows = _pad(raw);

  static List<List<String>> _pad(List<List<String>> raw) {
    var n = 0;
    for (final r in raw) {
      if (r.length > n) n = r.length;
    }
    return [for (final r in raw) [...r, for (var i = r.length; i < n; i++) '']];
  }

  final List<List<String>> rows;

  @override
  String get plainText => rows.map((r) => r.join('\t')).join('\n');
}

/// يقرأ ملف pptx: نصوص الشرائح، الصور، والجداول (بدون التصميم الأصلي).
PptxPresentation parsePptx(Uint8List bytes) {
  final pkg = OoxmlPackage(bytes);
  const presPath = 'ppt/presentation.xml';
  final pres = pkg.xml(presPath);
  if (pres == null) throw const FormatException('ملف بوربوينت غير صالح (لا يحتوي على presentation.xml)');
  final rels = pkg.rels(presPath);
  final slides = <PptxSlide>[];
  for (final sid in descendantsNamed(pres, 'sldId')) {
    final rid = attr(sid, 'id');
    // sldId بيه خاصيتين اسمهن id (رقمي) و r:id (نصي يبدأ بـ rId)
    String? relId;
    for (final a in sid.attributes) {
      if (a.name.local == 'id' && a.value.startsWith('rId')) relId = a.value;
    }
    relId ??= rid;
    final path = relId == null ? null : rels[relId];
    final doc = path == null ? null : pkg.xml(path);
    if (doc == null) continue;
    slides.add(_slide(doc, pkg, pkg.rels(path!)));
  }
  return PptxPresentation(slides);
}

PptxSlide _slide(XmlDocument doc, OoxmlPackage pkg, Map<String, String> rels) {
  final items = <SlideItem>[];
  final tree = descendantsNamed(doc, 'spTree').firstOrNull;
  if (tree != null) _shapes(tree, pkg, rels, items);
  return PptxSlide(items);
}

void _shapes(XmlElement tree, OoxmlPackage pkg, Map<String, String> rels, List<SlideItem> out) {
  for (final e in tree.childElements) {
    switch (e.localName) {
      case 'sp':
        var isTitle = false;
        final ph = descendantsNamed(e, 'ph').firstOrNull;
        if (ph != null) {
          final t = attr(ph, 'type');
          isTitle = t == 'title' || t == 'ctrTitle';
        }
        final body = childNamed(e, 'txBody');
        if (body == null) break;
        for (final p in childrenNamed(body, 'p')) {
          final text = _paraText(p);
          if (text.trim().isEmpty) continue;
          final pPr = childNamed(p, 'pPr');
          final lvl = int.tryParse(pPr == null ? '' : attr(pPr, 'lvl') ?? '') ?? 0;
          final bold = descendantsNamed(p, 'rPr').any((r) => attr(r, 'b') == '1');
          out.add(SlideText(text, isTitle: isTitle, level: lvl, bold: bold));
        }
      case 'pic':
        for (final blip in descendantsNamed(e, 'blip')) {
          final id = attr(blip, 'embed');
          final path = id == null ? null : rels[id];
          final img = path == null ? null : pkg.bytes(path);
          if (img != null) out.add(SlideImage(img));
        }
      case 'graphicFrame':
        final tbl = descendantsNamed(e, 'tbl').firstOrNull;
        if (tbl != null) {
          out.add(SlideTable([
            for (final tr in childrenNamed(tbl, 'tr'))
              [
                for (final tc in childrenNamed(tr, 'tc'))
                  descendantsNamed(tc, 'p').map(_paraText).where((s) => s.isNotEmpty).join('\n'),
              ],
          ]));
        }
      case 'grpSp':
        _shapes(e, pkg, rels, out);
    }
  }
}

String _paraText(XmlElement p) {
  final sb = StringBuffer();
  for (final c in p.childElements) {
    switch (c.localName) {
      case 'r' || 'fld':
        final t = childNamed(c, 't');
        if (t != null) sb.write(t.innerText);
      case 'br':
        sb.write('\n');
    }
  }
  return sb.toString();
}
