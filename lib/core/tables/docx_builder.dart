import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../output_style.dart';

String _e(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), '');

bool _isRtl(String s) {
  for (final r in s.runes) {
    if (r >= 0x0590 && r <= 0x08FF) return true;
    if ((r >= 0x41 && r <= 0x5A) || (r >= 0x61 && r <= 0x7A)) return false;
  }
  return true;
}

String _para(String text, {bool bold = false, bool center = false, int sizeHalfPt = 24}) {
  text = outDigits(text);
  final rtl = _isRtl(text);
  final lines = text.split('\n');
  final runs = StringBuffer();
  for (var i = 0; i < lines.length; i++) {
    if (i > 0) runs.write('<w:r><w:br/></w:r>');
    runs.write('<w:r><w:rPr>${bold ? '<w:b/><w:bCs/>' : ''}'
        '<w:rFonts w:ascii="Arial" w:hAnsi="Arial" w:cs="Arial"/>'
        '<w:sz w:val="$sizeHalfPt"/><w:szCs w:val="$sizeHalfPt"/>${rtl ? '<w:rtl/>' : ''}</w:rPr>'
        '<w:t xml:space="preserve">${_e(lines[i])}</w:t></w:r>');
  }
  return '<w:p><w:pPr>${rtl ? '<w:bidi/>' : ''}${center ? '<w:jc w:val="center"/>' : ''}</w:pPr>$runs</w:p>';
}

/// قسم بملف وورد: عنوان فرعي + فقرات + جدول، ويبدأ بصفحة جديدة إذا تريد.
class DocxSection {
  DocxSection({this.heading = '', this.paragraphs = const [], this.table = const [], this.newPage = false});
  final String heading;
  final List<String> paragraphs;
  final List<List<String>> table;
  final bool newPage;
}

/// نص من الذكاء بعلامات ماركداون: «**كلمة**» = غامق (وتنشال النجوم).
(String, bool) _md(String s) {
  final t = s.trim();
  final whole = RegExp(r'^\*\*(.+)\*\*$').firstMatch(t);
  if (whole != null && !whole[1]!.contains('**')) return (whole[1]!.trim(), true);
  return (s.replaceAll('**', ''), false);
}

/// عرض كل عمود حسب طول الكلام بيه (عمود التفاصيل الطويلة عريض وأعمدة الأرقام ضيقة)، والمجموع عرض الصفحة.
List<int> tableWidths(List<List<String>> table, int cols, {int total = 9638}) {
  final weights = <double>[];
  for (var c = 0; c < cols; c++) {
    final lens = <int>[
      for (var r = 0; r < table.length; r++)
        if (c < table[r].length) _md(table[r][c]).$1.trim().length,
    ]..sort();
    // أطول كلام بالعمود (بدون الشواذ: ٩٠٪)، والعنوان ينلف فيحسب نصه
    final p90 = lens.isEmpty ? 0 : lens[((lens.length - 1) * 0.9).floor()];
    // عنوان العمود ينلف لسطرين، فنصه يكفي حد أدنى
    final head = table.isNotEmpty && c < table.first.length ? _md(table.first[c]).$1.trim().length / 2 : 0;
    weights.add(math.max(p90.toDouble(), head).clamp(4, 60).toDouble());
  }
  final sum = weights.fold<double>(0, (a, b) => a + b);
  final w = [for (final x in weights) (total * x / sum).floor().clamp(900, total)];
  // التصحيح حتى يبقى المجموع عرض الصفحة
  final over = w.fold<int>(0, (a, b) => a + b) - total;
  if (over != 0 && w.isNotEmpty) {
    var big = 0;
    for (var i = 1; i < w.length; i++) {
      if (w[i] > w[big]) big = i;
    }
    w[big] = (w[big] - over).clamp(900, total);
  }
  return w;
}

void _writeTable(StringBuffer body, List<List<String>> table) {
  if (table.isNotEmpty) {
    final cols = table.fold<int>(0, (a, r) => r.length > a ? r.length : a);
    final rtl = table.any((r) => r.any((c) => c.trim().isNotEmpty && _isRtl(c)));
    final widths = tableWidths(table, cols);
    body.write('<w:tbl><w:tblPr>${rtl ? '<w:bidiVisual/>' : ''}<w:tblW w:w="5000" w:type="pct"/>'
        '<w:tblBorders>${['top', 'left', 'bottom', 'right', 'insideH', 'insideV'].map((b) => '<w:$b w:val="single" w:sz="4" w:space="0" w:color="000000"/>').join()}</w:tblBorders>'
        '<w:tblLayout w:type="fixed"/></w:tblPr><w:tblGrid>${widths.map((x) => '<w:gridCol w:w="$x"/>').join()}</w:tblGrid>');
    for (var r = 0; r < table.length; r++) {
      body.write('<w:tr>');
      for (var c = 0; c < cols; c++) {
        final (v, bold) = _md(c < table[r].length ? table[r][c] : '');
        // الكلام الطويل يبدي من بداية الخلية، والقصير (أرقام، درجات) بالنص
        body.write('<w:tc><w:tcPr><w:tcW w:w="${widths[c]}" w:type="dxa"/>'
            '${r == 0 ? '<w:shd w:val="clear" w:color="auto" w:fill="D9D9D9"/>' : ''}</w:tcPr>'
            '${_para(v, bold: bold || r == 0, center: r == 0 || v.trim().length <= 14, sizeHalfPt: 22)}</w:tc>');
      }
      body.write('</w:tr>');
    }
    body.write('</w:tbl>');
    body.write('<w:p/>');
  }
}

/// ينشئ ملف وورد: عنوان (اختياري) + فقرات + جدول (الصف الأول عناوين) + أقسام إضافية.
Uint8List buildDocx({
  String title = '',
  List<String> paragraphs = const [],
  List<List<String>> table = const [],
  List<DocxSection> sections = const [],
}) {
  final body = StringBuffer();
  if (title.isNotEmpty) body.write(_para(title, bold: true, center: true, sizeHalfPt: 32));
  for (final p in paragraphs) {
    body.write(_para(p));
  }
  _writeTable(body, table);
  for (final sec in sections) {
    if (sec.newPage) body.write('<w:p><w:r><w:br w:type="page"/></w:r></w:p>');
    if (sec.heading.isNotEmpty) body.write(_para(sec.heading, bold: true, sizeHalfPt: 28));
    for (final p in sec.paragraphs) {
      // سطر غامق كامل من الذكاء (**سري**، العنوان): غامق، وإذا قصير بالنص
      final (v, bold) = _md(p);
      body.write(_para(v, bold: bold, center: bold && v.trim().length <= 90));
    }
    _writeTable(body, sec.table);
  }

  final a = Archive();
  void add(String n, String c) => a.add(ArchiveFile.bytes(n, utf8.encode(c)));
  add('[Content_Types].xml', '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
      '<Default Extension="xml" ContentType="application/xml"/>'
      '<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>'
      '</Types>');
  add('_rels/.rels', '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>'
      '</Relationships>');
  add('word/document.xml', '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
      '<w:body>$body<w:sectPr><w:pgSz w:w="11906" w:h="16838"/>'
      '<w:pgMar w:top="1134" w:right="1134" w:bottom="1134" w:left="1134" w:header="709" w:footer="709" w:gutter="0"/>'
      '<w:bidi/></w:sectPr></w:body></w:document>');
  return ZipEncoder().encodeBytes(a);
}

// ======================= وورد بالشكل (من PDF) =======================

/// قطعة بملف وورد منسّق: فقرة أو صورة.
sealed class RichBlock {
  const RichBlock({this.spaceBefore = 0, this.center = false, this.box});

  /// مكانها بالصفحة (يسار، فوك، عرض، ارتفاع بالنقاط): للصفحات المرسومة بمكانها (شرائح العرض)
  final (double, double, double, double)? box;

  /// فراغ قبلها (نقاط)
  final double spaceBefore;
  final bool center;
}

class RichPara extends RichBlock {
  const RichPara(this.text,
      {this.size = 11,
      this.bold = false,
      this.color = 0xFF000000,
      this.boldPrefix = 0,
      this.heading = false,
      this.lineGap,
      this.singleLine = false,
      super.spaceBefore,
      super.center,
      super.box});
  final String text;
  final double size;
  final bool bold;
  final int color;

  /// أول [boldPrefix] حرف عريض (مثل «ملاحظة:»)
  final int boldPrefix;
  final bool heading;

  /// المسافة بين سطر وسطر بالأصل (نقاط)، null = عادي
  final double? lineGap;

  /// سطر واحد بالأصل (عنوان مثلاً): بمربع النص ما ينكسر لسطرين حتى لو خط الوورد أعرض شوية
  final bool singleLine;
}

class RichImage extends RichBlock {
  const RichImage(this.png, this.width, this.height, {super.spaceBefore, super.center, super.box});
  final Uint8List png;

  /// بالنقاط
  final double width, height;
}

/// خلية جدول منسّق بترتيب القراءة، مع دمجها وتعبئتها.
class RichCell {
  const RichCell(this.r, this.c, this.rs, this.cs, this.text,
      {this.size = 11, this.bold = false, this.center = false, this.middle = false, this.color = 0xFF000000, this.fill, this.images = const []});
  final int r, c, rs, cs;
  final String text;
  final double size;
  final bool bold, center, middle;
  final int color;
  final int? fill;
  final List<(Uint8List, double, double)> images;
}

class RichTable extends RichBlock {
  const RichTable(this.colW, this.rowH, this.cells, {this.rtl = true, this.borders = true, super.spaceBefore, super.center});

  /// نقاط، بترتيب القراءة.
  final List<double> colW, rowH;
  final List<RichCell> cells;
  final bool rtl, borders;
}

class RichPage {
  RichPage(this.blocks, {this.width = 595.3, this.height = 841.9, this.margin = 56.7, this.positioned = false});
  final List<RichBlock> blocks;
  final double width, height, margin;

  /// كل شي بمكانه بالضبط (صور + مربعات نص قابلة للتعديل) بدل ما ينرصف تحت بعض:
  /// شرائح العرض والصفحات الي بيها صور جنب الكلام، حتى الصفحة ما تنكسر لصفحتين.
  final bool positioned;
}

String _hex(int argb) => (argb & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase();

String _richRun(String text, {required bool bold, required double size, required int color, required bool rtl}) {
  final hp = (size * 2).round().clamp(8, 144);
  return '<w:r><w:rPr>${bold ? '<w:b/><w:bCs/>' : ''}<w:rFonts w:ascii="Arial" w:hAnsi="Arial" w:cs="Arial"/>'
      '${(color & 0xFFFFFF) != 0 ? '<w:color w:val="${_hex(color)}"/>' : ''}'
      '<w:sz w:val="$hp"/><w:szCs w:val="$hp"/>${rtl ? '<w:rtl/>' : ''}</w:rPr>'
      '<w:t xml:space="preserve">${_e(text)}</w:t></w:r>';
}

String _richParaXml(RichPara b, {required String pPrExtra, String lead = ''}) {
  final text = outDigits(b.text);
  final rtl = _isRtl(text);
  final runs = StringBuffer(lead);
  final k = b.boldPrefix.clamp(0, text.length);
  if (k > 0 && !b.bold) {
    runs.write(_richRun(text.substring(0, k), bold: true, size: b.size, color: b.color, rtl: rtl));
    runs.write(_richRun(text.substring(k), bold: false, size: b.size, color: b.color, rtl: rtl));
  } else {
    runs.write(_richRun(text, bold: b.bold, size: b.size, color: b.color, rtl: rtl));
  }
  return '<w:p><w:pPr>$pPrExtra${rtl ? '<w:bidi/>' : '<w:bidi w:val="0"/>'}${b.center ? '<w:jc w:val="center"/>' : ''}</w:pPr>$runs</w:p>';
}

int _emu(double pt) => (pt * 12700).round();

String _anchor(int id, (double, double, double, double) box, String graphic, {required bool behind, required int z}) {
  final (x, y, w, h) = box;
  final open = behind ? '<w:r>' : '<w:r><mc:AlternateContent><mc:Choice Requires="wps">';
  final close = behind ? '</w:r>' : '</mc:Choice></mc:AlternateContent></w:r>';
  return '$open<w:drawing><wp:anchor distT="0" distB="0" distL="0" distR="0" simplePos="0" relativeHeight="$z" '
      'behindDoc="${behind ? 1 : 0}" locked="0" layoutInCell="1" allowOverlap="1"><wp:simplePos x="0" y="0"/>'
      '<wp:positionH relativeFrom="page"><wp:posOffset>${_emu(x)}</wp:posOffset></wp:positionH>'
      '<wp:positionV relativeFrom="page"><wp:posOffset>${_emu(y)}</wp:posOffset></wp:positionV>'
      '<wp:extent cx="${_emu(w)}" cy="${_emu(h)}"/><wp:effectExtent l="0" t="0" r="0" b="0"/><wp:wrapNone/>'
      '<wp:docPr id="$id" name="${behind ? 'صورة' : 'نص'} $id"/><wp:cNvGraphicFramePr/>$graphic</wp:anchor></w:drawing>$close';
}

String _picGraphic(int id, int imgNo, double w, double h) =>
    '<a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture"><pic:pic>'
    '<pic:nvPicPr><pic:cNvPr id="$id" name="image$imgNo.png"/><pic:cNvPicPr/></pic:nvPicPr>'
    '<pic:blipFill><a:blip r:embed="rIdImg$imgNo"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill>'
    '<pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="${_emu(w)}" cy="${_emu(h)}"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr>'
    '</pic:pic></a:graphicData></a:graphic>';

/// مربع نص (يتعدل بالوورد): بلا حدود وبلا خلفية، يكبر لتحت إذا الخط أعرض من الأصل.
String _textBoxGraphic(double w, double h, String paras, {bool noWrap = false}) =>
    '<a:graphic><a:graphicData uri="http://schemas.microsoft.com/office/word/2010/wordprocessingShape"><wps:wsp>'
    '<wps:cNvSpPr txBox="1"/><wps:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="${_emu(w)}" cy="${_emu(h)}"/></a:xfrm>'
    '<a:prstGeom prst="rect"><a:avLst/></a:prstGeom><a:noFill/><a:ln><a:noFill/></a:ln></wps:spPr>'
    '<wps:txbx><w:txbxContent>$paras</w:txbxContent></wps:txbx>'
    '<wps:bodyPr rot="0" vert="horz" wrap="${noWrap ? 'none' : 'square'}" lIns="0" tIns="0" rIns="0" bIns="0" anchor="t" anchorCtr="0"><a:spAutoFit/></wps:bodyPr>'
    '</wps:wsp></a:graphicData></a:graphic>';

String _richTableXml(RichTable t, double textW, String Function(Uint8List png, double w, double h) picture) {
  final sum = t.colW.fold(0.0, (a, b) => a + b), k = sum > textW ? textW / sum : 1.0;
  final w = [for (final x in t.colW) (x * k * 20).round()];
  final edge = t.borders ? 'w:val="single" w:sz="4" w:space="0" w:color="000000"' : 'w:val="nil"';
  final sb = StringBuffer('<w:tbl><w:tblPr>${t.rtl ? '<w:bidiVisual/>' : ''}<w:tblW w:w="${w.fold(0, (a, b) => a + b)}" w:type="dxa"/>${t.center ? '<w:jc w:val="center"/>' : ''}'
      '<w:tblBorders>${['top', 'left', 'bottom', 'right', 'insideH', 'insideV'].map((s) => '<w:$s $edge/>').join()}</w:tblBorders><w:tblLayout w:type="fixed"/>'
      '<w:tblCellMar><w:left w:w="60" w:type="dxa"/><w:right w:w="60" w:type="dxa"/></w:tblCellMar></w:tblPr><w:tblGrid>${w.map((x) => '<w:gridCol w:w="$x"/>').join()}</w:tblGrid>');
  for (var r = 0; r < t.rowH.length; r++) {
    // ارتفاع الأصل حد أدنى، ناقصاً هامشاً حتى لا تطول الصفحة
    sb.write('<w:tr><w:trPr><w:cantSplit/><w:trHeight w:val="${math.max(0, (t.rowH[r] * 20).round() - 20)}" w:hRule="atLeast"/></w:trPr>');
    for (final c in t.cells) {
      final top = c.r == r;
      if (!top && !(c.r < r && r < c.r + c.rs)) continue;
      final cw = w.skip(c.c).take(c.cs).fold(0, (a, b) => a + b);
      sb.write('<w:tc><w:tcPr><w:tcW w:w="$cw" w:type="dxa"/>${c.cs > 1 ? '<w:gridSpan w:val="${c.cs}"/>' : ''}'
          '${c.rs > 1 ? '<w:vMerge${top ? ' w:val="restart"' : ''}/>' : ''}${c.fill == null ? '' : '<w:shd w:val="clear" w:color="auto" w:fill="${_hex(c.fill!)}"/>'}'
          '${c.middle ? '<w:vAlign w:val="center"/>' : ''}</w:tcPr>');
      if (!top) {
        sb.write('<w:p/></w:tc>');
        continue;
      }
      const tight = '<w:spacing w:before="0" w:after="0" w:line="240" w:lineRule="auto"/>';
      for (final (png, iw, ih) in c.images) {
        final f = iw * 20 > cw - 120 ? (cw - 120) / (iw * 20) : 1.0;
        sb.write('<w:p><w:pPr>$tight<w:jc w:val="center"/></w:pPr>${picture(png, iw * f, ih * f)}</w:p>');
      }
      final ls = c.text.split('\n');
      if (c.text.isNotEmpty || c.images.isEmpty) {
        for (final l in ls) {
          sb.write(l.isEmpty ? '<w:p><w:pPr>$tight</w:pPr></w:p>' : _richParaXml(RichPara(l, size: c.size, bold: c.bold, color: c.color, center: c.center), pPrExtra: tight));
        }
      }
      sb.write('</w:tc>');
    }
    sb.write('</w:tr>');
  }
  return '$sb</w:tbl>';
}

/// ملف وورد بنفس شكل الصفحات: فقرات كاملة بحجمها وعرضها ولونها ومحاذاتها، والصور بمكانها،
/// وكل صفحة تبدي بصفحة جديدة.
Uint8List buildRichDocx(List<RichPage> pages) {
  final body = StringBuffer();
  final media = <(String, Uint8List)>[];
  var anyRtl = 0, anyLtr = 0;
  for (var pi = 0; pi < pages.length; pi++) {
    final pg = pages[pi];
    final textW = pg.width - 2 * pg.margin;
    if (pg.positioned) {
      // صفحة مرسومة: فقرة وحدة صغيرة بيها كل الصور ومربعات النص بمكانها من حافة الصفحة
      final runs = StringBuffer();
      var z = 1;
      for (final b in pg.blocks) {
        final box = b.box;
        if (box == null) continue;
        final id = 1000 * (pi + 1) + z;
        switch (b) {
          case RichImage():
            media.add(('image${media.length + 1}.png', b.png));
            runs.write(_anchor(id, box, _picGraphic(id, media.length, box.$3, box.$4), behind: true, z: z));
          case RichTable():
            break; // صفحات الجداول لا تُرسم بالمواضع
          case RichPara():
            _isRtl(b.text) ? anyRtl++ : anyLtr++;
            final line = b.lineGap == null ? 'w:line="240" w:lineRule="auto"' : 'w:line="${(b.lineGap! * 20).round()}" w:lineRule="exact"';
            final para = _richParaXml(b, pPrExtra: '<w:spacing w:before="0" w:after="0" $line/>');
            runs.write(_anchor(id, box, _textBoxGraphic(box.$3, box.$4, para, noWrap: b.singleLine), behind: false, z: 100 + z));
        }
        z++;
      }
      body.write('<w:p><w:pPr>${pi > 0 ? '<w:pageBreakBefore/>' : ''}<w:spacing w:before="0" w:after="0" w:line="20" w:lineRule="exact"/></w:pPr>$runs</w:p>');
      continue;
    }
    var first = true;
    String picture(Uint8List png, double w, double h) {
      media.add(('image${media.length + 1}.png', png));
      final id = media.length;
      return '<w:r><w:drawing><wp:inline distT="0" distB="0" distL="0" distR="0"><wp:extent cx="${_emu(w)}" cy="${_emu(h)}"/>'
          '<wp:docPr id="$id" name="صورة $id"/><wp:cNvGraphicFramePr><a:graphicFrameLocks noChangeAspect="1"/></wp:cNvGraphicFramePr>'
          '${_picGraphic(id, id, w, h)}</wp:inline></w:drawing></w:r>';
    }

    for (final b in pg.blocks) {
      final before = (b.spaceBefore.clamp(0, 36) * 20).round();
      final pageBreak = pi > 0 && first;
      first = false;
      switch (b) {
        case RichTable():
          // الفراغ قبل الجدول (وبداية الصفحة) فقرة بارتفاعه
          body.write('<w:p><w:pPr>${pageBreak ? '<w:pageBreakBefore/>' : ''}<w:spacing w:before="0" w:after="0" w:line="${math.max(20, before)}" w:lineRule="exact"/></w:pPr></w:p>');
          b.rtl ? anyRtl++ : anyLtr++;
          body.write(_richTableXml(b, textW, picture));
        case RichPara():
          final text = outDigits(b.text);
          final rtl = _isRtl(text);
          rtl ? anyRtl++ : anyLtr++;
          final runs = StringBuffer();
          if (pageBreak) runs.write('<w:r><w:br w:type="page"/></w:r>');
          final k = b.boldPrefix.clamp(0, text.length);
          if (k > 0 && !b.bold) {
            runs.write(_richRun(text.substring(0, k), bold: true, size: b.size, color: b.color, rtl: rtl));
            runs.write(_richRun(text.substring(k), bold: false, size: b.size, color: b.color, rtl: rtl));
          } else {
            runs.write(_richRun(text, bold: b.bold, size: b.size, color: b.color, rtl: rtl));
          }
          body.write('<w:p><w:pPr>${b.heading ? '<w:keepNext/>' : ''}'
              '<w:spacing w:before="$before" w:after="0" w:line="264" w:lineRule="auto"/>'
              '${rtl ? '<w:bidi/>' : '<w:bidi w:val="0"/>'}${b.center ? '<w:jc w:val="center"/>' : ''}</w:pPr>$runs</w:p>');
        case RichImage():
          media.add(('image${media.length + 1}.png', b.png));
          final id = media.length;
          var w = b.width, h = b.height;
          if (w > textW) {
            h = h * textW / w;
            w = textW;
          }
          final cx = (w * 12700).round(), cy = (h * 12700).round();
          body.write('<w:p><w:pPr><w:spacing w:before="$before" w:after="0"/>${b.center ? '<w:jc w:val="center"/>' : ''}</w:pPr>'
              '${pageBreak ? '<w:r><w:br w:type="page"/></w:r>' : ''}'
              '<w:r><w:drawing><wp:inline distT="0" distB="0" distL="0" distR="0"><wp:extent cx="$cx" cy="$cy"/>'
              '<wp:docPr id="$id" name="صورة $id"/><wp:cNvGraphicFramePr><a:graphicFrameLocks noChangeAspect="1"/></wp:cNvGraphicFramePr>'
              '<a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture"><pic:pic>'
              '<pic:nvPicPr><pic:cNvPr id="$id" name="image$id.png"/><pic:cNvPicPr/></pic:nvPicPr>'
              '<pic:blipFill><a:blip r:embed="rIdImg$id"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill>'
              '<pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="$cx" cy="$cy"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr>'
              '</pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>');
      }
    }
    if (pg.blocks.isEmpty && pi > 0) body.write('<w:p><w:r><w:br w:type="page"/></w:r></w:p>');
  }
  final pg0 = pages.isEmpty ? RichPage(const []) : pages.first;
  final tw = (pg0.width * 20).round(), th = (pg0.height * 20).round(), mg = (pg0.margin * 20).round();
  final a = Archive();
  void add(String n, String c) => a.add(ArchiveFile.bytes(n, utf8.encode(c)));
  add('[Content_Types].xml', '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
      '<Default Extension="xml" ContentType="application/xml"/>'
      '<Default Extension="png" ContentType="image/png"/>'
      '<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>'
      '</Types>');
  add('_rels/.rels', '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>'
      '</Relationships>');
  add('word/_rels/document.xml.rels', '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '${[for (var i = 0; i < media.length; i++) '<Relationship Id="rIdImg${i + 1}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="media/${media[i].$1}"/>'].join()}'
      '</Relationships>');
  for (final (n, bytes) in media) {
    a.add(ArchiveFile.bytes('word/media/$n', bytes));
  }
  add('word/document.xml', '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" '
      'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" '
      'xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" '
      'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
      'xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture" '
      'xmlns:wps="http://schemas.microsoft.com/office/word/2010/wordprocessingShape" '
      'xmlns:mc="http://schemas.openxmlformats.org/markup-compatibility/2006">'
      '<w:body>$body<w:sectPr><w:pgSz w:w="$tw" w:h="$th"/>'
      '<w:pgMar w:top="$mg" w:right="$mg" w:bottom="$mg" w:left="$mg" w:header="709" w:footer="709" w:gutter="0"/>'
      '${anyRtl > anyLtr ? '<w:bidi/>' : ''}</w:sectPr></w:body></w:document>');
  return ZipEncoder().encodeBytes(a);
}
