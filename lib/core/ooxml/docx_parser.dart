import 'dart:typed_data';

import 'package:xml/xml.dart';

import 'package.dart';

/// محتوى ملف وورد بعد القراءة.
class DocxDocument {
  DocxDocument(this.blocks);
  final List<DocBlock> blocks;

  /// كل النص بدون تنسيق (للبحث والتدقيق لاحقاً).
  String get plainText => blocks.map((b) => b.plainText).join('\n');
}

sealed class DocBlock {
  String get plainText;
}

enum DocAlign { start, center, end, justify }

class DocParagraph extends DocBlock {
  DocParagraph({
    required this.runs,
    this.align = DocAlign.start,
    this.rtl,
    this.headingLevel = 0,
    this.listItem = false,
  });

  final List<DocRun> runs;
  final DocAlign align;

  /// null = غير محدد بالملف (نحدده من النص).
  final bool? rtl;

  /// 0 = فقرة عادية، 1..6 = عنوان.
  final int headingLevel;
  final bool listItem;

  @override
  String get plainText => runs.map((r) => r.text).join();
}

class DocRun {
  DocRun({
    this.text = '',
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.strike = false,
    this.sizePt,
    this.color,
    this.image,
  });

  final String text;
  final bool bold, italic, underline, strike;
  final double? sizePt;

  /// لون ARGB أو null.
  final int? color;
  final Uint8List? image;
}

class DocTableCell {
  DocTableCell(this.blocks, {this.span = 1, this.gridStart = 0});
  final List<DocBlock> blocks;
  final int span;

  /// رقم أول عمود (من شبكة الجدول) يبدأ منه هذا الخلية.
  final int gridStart;
  String get plainText => blocks.map((b) => b.plainText).join('\n');
}

class DocTable extends DocBlock {
  DocTable(this.rows, {this.gridWidths = const [], this.rtl = false});
  final List<List<DocTableCell>> rows;

  /// عرض كل عمود بالشبكة (بوحدة twip = 1/1440 إنج). فارغة إذا الملف ما يحددها.
  final List<int> gridWidths;

  /// الجدول معكوس بصرياً (عمود 1 على اليمين) مثل الجداول العربية.
  final bool rtl;

  /// عدد أعمدة الشبكة.
  int get gridCount {
    if (gridWidths.isNotEmpty) return gridWidths.length;
    var n = 0;
    for (final r in rows) {
      final w = r.fold<int>(0, (a, c) => a + c.span);
      if (w > n) n = w;
    }
    return n;
  }

  @override
  String get plainText =>
      rows.map((r) => r.map((c) => c.plainText).join('\t')).join('\n');
}

/// يقرأ ملف docx. يرمي استثناء إذا الملف مو وورد صحيح.
DocxDocument parseDocx(Uint8List bytes) {
  final pkg = OoxmlPackage(bytes);
  const mainPart = 'word/document.xml';
  final doc = pkg.xml(mainPart);
  if (doc == null) throw const FormatException('ملف وورد غير صالح (لا يحتوي على document.xml)');
  final rels = pkg.rels(mainPart);
  final body = descendantsNamed(doc, 'body').firstOrNull;
  if (body == null) return DocxDocument([]);
  return DocxDocument(_blocks(body, pkg, rels));
}

List<DocBlock> _blocks(XmlElement container, OoxmlPackage pkg, Map<String, String> rels) {
  final out = <DocBlock>[];
  for (final e in container.childElements) {
    switch (e.localName) {
      case 'p':
        out.add(_paragraph(e, pkg, rels));
        // مربعات النص (شرائح عرض محوّلة، أو نص بمربع): فقراتها تنقرا بعد الفقرة الي بيها،
        // وبديل الإصدارات القديمة (Fallback/VML) ما ينحسب حتى ما يتكرر
        for (final box in _textBoxes(e)) {
          out.addAll(_blocks(box, pkg, rels));
        }
      case 'tbl':
        out.add(_table(e, pkg, rels));
      case 'sdt':
        final content = childNamed(e, 'sdtContent');
        if (content != null) out.addAll(_blocks(content, pkg, rels));
      case 'customXml':
        out.addAll(_blocks(e, pkg, rels));
    }
  }
  return out;
}

Iterable<XmlElement> _textBoxes(XmlElement e) sync* {
  for (final c in e.childElements) {
    if (c.localName == 'Fallback') continue;
    if (c.localName == 'txbxContent') {
      yield c;
    } else {
      yield* _textBoxes(c);
    }
  }
}

DocParagraph _paragraph(XmlElement p, OoxmlPackage pkg, Map<String, String> rels) {
  final pPr = childNamed(p, 'pPr');
  var align = DocAlign.start;
  bool? rtl;
  var heading = 0;
  var list = false;
  if (pPr != null) {
    final jc = childNamed(pPr, 'jc');
    switch (jc == null ? null : attr(jc, 'val')) {
      case 'center':
        align = DocAlign.center;
      // بالفقرات العربية Word يعامل left/right كبداية/نهاية
      case 'right' || 'end':
        align = DocAlign.end;
      case 'both' || 'distribute':
        align = DocAlign.justify;
    }
    rtl = toggleProp(pPr, 'bidi');
    final style = childNamed(pPr, 'pStyle');
    final sv = style == null ? null : attr(style, 'val')?.toLowerCase();
    if (sv != null) {
      if (sv == 'title') {
        heading = 1;
      } else {
        final m = RegExp(r'heading\s*([1-6])').firstMatch(sv);
        if (m != null) heading = int.parse(m.group(1)!);
      }
    }
    list = childNamed(pPr, 'numPr') != null;
  }

  final runs = <DocRun>[];
  void walk(XmlElement e) {
    for (final c in e.childElements) {
      switch (c.localName) {
        case 'r':
          runs.addAll(_run(c, pkg, rels));
        case 'hyperlink' || 'ins' || 'smartTag' || 'fldSimple' || 'customXml' || 'sdt' ||
              'sdtContent' || 'bdo' || 'dir':
          walk(c);
        // del = نص محذوف بتتبع التغييرات، ما نعرضه
      }
    }
  }

  walk(p);
  return DocParagraph(runs: runs, align: align, rtl: rtl, headingLevel: heading, listItem: list);
}

List<DocRun> _run(XmlElement r, OoxmlPackage pkg, Map<String, String> rels) {
  final rPr = childNamed(r, 'rPr');
  final bold = toggleProp(rPr, 'b') ?? toggleProp(rPr, 'bCs') ?? false;
  final italic = toggleProp(rPr, 'i') ?? toggleProp(rPr, 'iCs') ?? false;
  final strike = toggleProp(rPr, 'strike') ?? toggleProp(rPr, 'dstrike') ?? false;
  var underline = false;
  double? size;
  int? color;
  if (rPr != null) {
    final u = childNamed(rPr, 'u');
    if (u != null) underline = (attr(u, 'val') ?? 'single') != 'none';
    final sz = childNamed(rPr, 'sz') ?? childNamed(rPr, 'szCs');
    final v = sz == null ? null : int.tryParse(attr(sz, 'val') ?? '');
    if (v != null) size = v / 2.0;
    final col = childNamed(rPr, 'color');
    final hex = col == null ? null : attr(col, 'val');
    if (hex != null && hex.length == 6 && hex != 'auto') {
      final n = int.tryParse(hex, radix: 16);
      if (n != null) color = 0xFF000000 | n;
    }
  }

  DocRun mk({String text = '', Uint8List? image}) => DocRun(
        text: text,
        bold: bold,
        italic: italic,
        underline: underline,
        strike: strike,
        sizePt: size,
        color: color,
        image: image,
      );

  final out = <DocRun>[];
  final sb = StringBuffer();
  void flush() {
    if (sb.isNotEmpty) {
      out.add(mk(text: sb.toString()));
      sb.clear();
    }
  }

  for (final c in r.childElements) {
    switch (c.localName) {
      case 't':
        sb.write(c.innerText);
      case 'tab' || 'ptab':
        sb.write('\t');
      case 'br' || 'cr':
        sb.write('\n');
      case 'noBreakHyphen':
        sb.write('-');
      case 'sym':
        final ch = int.tryParse(attr(c, 'char') ?? '', radix: 16);
        if (ch != null) sb.writeCharCode(ch >= 0xF000 ? ch - 0xF000 : ch);
      case 'drawing' || 'pict' || 'object':
        for (final blip in [...descendantsNamed(c, 'blip'), ...descendantsNamed(c, 'imagedata')]) {
          final id = attr(blip, 'embed') ?? attr(blip, 'id');
          final path = id == null ? null : rels[id];
          final img = path == null ? null : pkg.bytes(path);
          if (img != null) {
            flush();
            out.add(mk(image: img));
          }
        }
    }
  }
  flush();
  return out;
}

DocTable _table(XmlElement tbl, OoxmlPackage pkg, Map<String, String> rels) {
  final grid = <int>[];
  final tblGrid = childNamed(tbl, 'tblGrid');
  if (tblGrid != null) {
    for (final gc in childrenNamed(tblGrid, 'gridCol')) {
      grid.add(int.tryParse(attr(gc, 'w') ?? '') ?? 0);
    }
  }
  final tblPr = childNamed(tbl, 'tblPr');
  final rtl = toggleProp(tblPr, 'bidiVisual') ?? false;
  final rows = <List<DocTableCell>>[];
  for (final tr in childrenNamed(tbl, 'tr')) {
    final cells = <DocTableCell>[];
    var col = 0;
    final trPr = childNamed(tr, 'trPr');
    final before = trPr == null ? null : childNamed(trPr, 'gridBefore');
    col += int.tryParse(before == null ? '' : attr(before, 'val') ?? '') ?? 0;
    for (final tc in childrenNamed(tr, 'tc')) {
      final tcPr = childNamed(tc, 'tcPr');
      var span = 1;
      var mergedContinue = false;
      if (tcPr != null) {
        final gs = childNamed(tcPr, 'gridSpan');
        span = int.tryParse(gs == null ? '' : attr(gs, 'val') ?? '') ?? 1;
        final vm = childNamed(tcPr, 'vMerge');
        if (vm != null && attr(vm, 'val') != 'restart') mergedContinue = true;
      }
      if (span < 1) span = 1;
      cells.add(DocTableCell(mergedContinue ? [] : _blocks(tc, pkg, rels), span: span, gridStart: col));
      col += span;
    }
    rows.add(cells);
  }
  return DocTable(rows, gridWidths: grid.every((w) => w > 0) ? grid : const [], rtl: rtl);
}
