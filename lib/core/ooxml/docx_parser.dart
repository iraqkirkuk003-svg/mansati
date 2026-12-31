import 'dart:typed_data';

import 'package:xml/xml.dart';

import '../word/numbering.dart';
import 'package.dart';

/// محتوى ملف وورد بعد القراءة.
class DocxDocument {
  DocxDocument(this.blocks);
  final List<DocBlock> blocks;

  /// كل النص بدون تنسيق (للبحث والتدقيق لاحقاً).
  String get plainText => blocks.map((b) => b.plainText).join('\n');

  /// النص ومعه أرقام القوائم ونقاطها كما تظهر في وورد (للحفظ نصاً).
  String get labeledText => blocks.map((b) => b.labeledText).join('\n');
}

sealed class DocBlock {
  String get plainText;
  String get labeledText => plainText;
}

enum DocAlign { start, center, end, justify }

class DocParagraph extends DocBlock {
  DocParagraph({
    required this.runs,
    this.align = DocAlign.start,
    this.rtl,
    this.headingLevel = 0,
    this.label = '',
    this.level = 0,
  });

  final List<DocRun> runs;
  final DocAlign align;

  /// null = غير محدد بالملف (نحدده من النص).
  final bool? rtl;

  /// 0 = فقرة عادية، 1..6 = عنوان.
  final int headingLevel;

  /// رقم الفقرة أو نقطتها كما تظهر في وورد («1.»، «أ-»، «•»)، وفارغ لغير القوائم.
  final String label;
  final int level;
  bool get listItem => label.isNotEmpty;
  @override
  String get labeledText => label.isEmpty ? plainText : '${'  ' * level}$label $plainText';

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
  final cx = _Ctx(pkg, pkg.rels(mainPart));
  final body = descendantsNamed(doc, 'body').firstOrNull;
  if (body == null) return DocxDocument([]);
  return DocxDocument(_blocks(body, cx));
}

List<DocBlock> _blocks(XmlElement container, _Ctx cx) {
  final out = <DocBlock>[];
  for (final e in container.childElements) {
    switch (e.localName) {
      case 'p':
        out.add(_paragraph(e, cx));
        // مربعات النص (شرائح عرض محوّلة، أو نص بمربع): فقراتها تنقرا بعد الفقرة الي بيها،
        // وبديل الإصدارات القديمة (Fallback/VML) ما ينحسب حتى ما يتكرر
        for (final box in _textBoxes(e)) {
          out.addAll(_blocks(box, cx));
        }
      case 'tbl':
        out.add(_table(e, cx));
      case 'sdt':
        final content = childNamed(e, 'sdtContent');
        if (content != null) out.addAll(_blocks(content, cx));
      case 'customXml':
        out.addAll(_blocks(e, cx));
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

DocParagraph _paragraph(XmlElement p, _Ctx cx) {
  final pPr = childNamed(p, 'pPr'), sid = pPr == null ? null : childNamed(pPr, 'pStyle');
  final style = sid == null ? cx.defaultStyle : attr(sid, 'val');
  // خصائص الفقرة نفسها أولاً ثم نمطها ثم ما بُني عليه النمط
  final chain = [if (pPr != null) pPr, ...cx.styleProps(style)];
  T? first<T>(T? Function(XmlElement pr) f) {
    for (final e in chain) {
      if (f(e) case final v?) return v;
    }
    return null;
  }

  String? val(XmlElement e, String name) {
    final x = childNamed(e, name);
    return x == null ? null : attr(x, 'val');
  }

  final align = switch (first((e) => val(e, 'jc'))) {
    'center' => DocAlign.center,
    // بالفقرات العربية Word يعامل left/right كبداية/نهاية
    'right' || 'end' => DocAlign.end,
    'both' || 'distribute' => DocAlign.justify,
    _ => DocAlign.start,
  };
  final rtl = first((e) => toggleProp(e, 'bidi'));
  final heading = cx.headingOf(style);
  String? num;
  var lvl = 0;
  if (first((e) => childNamed(e, 'numPr')) case final n?) {
    final id = val(n, 'numId') ?? first((e) => childNamed(e, 'numPr') == null ? null : val(childNamed(e, 'numPr')!, 'numId'));
    lvl = int.tryParse(val(n, 'ilvl') ?? '') ?? 0;
    num = id == '0' ? null : id;
  }
  final mark = cx.numbering.next(num, lvl);

  final runs = <DocRun>[];
  void walk(XmlElement e) {
    for (final c in e.childElements) {
      switch (c.localName) {
        case 'r':
          runs.addAll(_run(c, cx));
        case 'hyperlink' || 'ins' || 'smartTag' || 'fldSimple' || 'customXml' || 'sdt' ||
              'sdtContent' || 'bdo' || 'dir':
          walk(c);
        // del = نص محذوف بتتبع التغييرات، ما نعرضه
      }
    }
  }

  walk(p);
  return DocParagraph(runs: runs, align: align, rtl: rtl, headingLevel: heading, label: mark?.text.trim() ?? '', level: mark == null ? 0 : lvl);
}

List<DocRun> _run(XmlElement r, _Ctx cx) {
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
          final path = id == null ? null : cx.rels[id];
          final img = path == null ? null : cx.pkg.bytes(path);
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

DocTable _table(XmlElement tbl, _Ctx cx) {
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
      cells.add(DocTableCell(mergedContinue ? [] : _blocks(tc, cx), span: span, gridStart: col));
      col += span;
    }
    rows.add(cells);
  }
  return DocTable(rows, gridWidths: grid.every((w) => w > 0) ? grid : const [], rtl: rtl);
}

/// ما تحتاجه الفقرات من بقية الحزمة: الأنماط والترقيم والروابط.
class _Ctx {
  _Ctx(this.pkg, this.rels) {
    final s = pkg.xml('word/styles.xml')?.rootElement;
    for (final e in s == null ? const <XmlElement>[] : childrenNamed(s, 'style')) {
      final id = attr(e, 'styleId');
      if (id == null || (attr(e, 'type') ?? 'paragraph') != 'paragraph') continue;
      _styles[id] = e;
      if (const {'1', 'true', 'on'}.contains(attr(e, 'default'))) defaultStyle = id;
    }
  }
  final OoxmlPackage pkg;
  final Map<String, String> rels;
  final _styles = <String, XmlElement>{};
  String? defaultStyle;
  late final numbering = WNumbering.of(pkg.xml('word/numbering.xml')?.rootElement);

  Iterable<XmlElement> _chain(String? id) sync* {
    var e = _styles[id];
    for (var i = 0; e != null && i < 12; i++) {
      yield e;
      final b = childNamed(e, 'basedOn');
      e = b == null ? null : _styles[attr(b, 'val')];
    }
  }

  Iterable<XmlElement> styleProps(String? id) => _chain(id).map((e) => childNamed(e, 'pPr')).nonNulls;

  /// مستوى العنوان من اسم النمط (معرّفه في وورد العربي رقم فقط) أو من مستواه في المخطط.
  int headingOf(String? id) {
    if (id == null) return 0;
    final re = RegExp(r'^heading\s*([1-6])');
    int of(String s) => s == 'title' ? 1 : int.parse(re.firstMatch(s)?.group(1) ?? '0');
    final own = of(id.toLowerCase());
    if (own > 0) return own;
    for (final e in _chain(id)) {
      final n = childNamed(e, 'name'), h = n == null ? 0 : of((attr(n, 'val') ?? '').toLowerCase());
      if (h > 0) return h;
      final pr = childNamed(e, 'pPr'), o = pr == null ? null : childNamed(pr, 'outlineLvl'), l = o == null ? null : int.tryParse(attr(o, 'val') ?? '');
      if (l != null) return l < 6 ? l + 1 : 0;
    }
    return 0;
  }
}
