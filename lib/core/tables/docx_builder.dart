import 'dart:convert';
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

void _writeTable(StringBuffer body, List<List<String>> table) {
  if (table.isNotEmpty) {
    final cols = table.fold<int>(0, (a, r) => r.length > a ? r.length : a);
    final rtl = table.any((r) => r.any((c) => c.trim().isNotEmpty && _isRtl(c)));
    final colW = (9600 / (cols == 0 ? 1 : cols)).floor();
    body.write('<w:tbl><w:tblPr>${rtl ? '<w:bidiVisual/>' : ''}<w:tblW w:w="5000" w:type="pct"/>'
        '<w:tblBorders>${['top', 'left', 'bottom', 'right', 'insideH', 'insideV'].map((b) => '<w:$b w:val="single" w:sz="4" w:space="0" w:color="000000"/>').join()}</w:tblBorders>'
        '</w:tblPr><w:tblGrid>${List.filled(cols, '<w:gridCol w:w="$colW"/>').join()}</w:tblGrid>');
    for (var r = 0; r < table.length; r++) {
      body.write('<w:tr>');
      for (var c = 0; c < cols; c++) {
        final v = c < table[r].length ? table[r][c] : '';
        body.write('<w:tc><w:tcPr><w:tcW w:w="$colW" w:type="dxa"/>'
            '${r == 0 ? '<w:shd w:val="clear" w:color="auto" w:fill="D9D9D9"/>' : ''}</w:tcPr>'
            '${_para(v, bold: r == 0, center: true, sizeHalfPt: 22)}</w:tc>');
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
      body.write(_para(p));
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
  const RichBlock({this.spaceBefore = 0, this.center = false});

  /// فراغ قبلها (نقاط)
  final double spaceBefore;
  final bool center;
}

class RichPara extends RichBlock {
  const RichPara(this.text,
      {this.size = 11, this.bold = false, this.color = 0xFF000000, this.boldPrefix = 0, this.heading = false, super.spaceBefore, super.center});
  final String text;
  final double size;
  final bool bold;
  final int color;

  /// أول [boldPrefix] حرف عريض (مثل «ملاحظة:»)
  final int boldPrefix;
  final bool heading;
}

class RichImage extends RichBlock {
  const RichImage(this.png, this.width, this.height, {super.spaceBefore, super.center});
  final Uint8List png;

  /// بالنقاط
  final double width, height;
}

class RichPage {
  RichPage(this.blocks, {this.width = 595.3, this.height = 841.9, this.margin = 56.7});
  final List<RichBlock> blocks;
  final double width, height, margin;
}

String _hex(int argb) => (argb & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase();

String _richRun(String text, {required bool bold, required double size, required int color, required bool rtl}) {
  final hp = (size * 2).round().clamp(8, 144);
  return '<w:r><w:rPr>${bold ? '<w:b/><w:bCs/>' : ''}<w:rFonts w:ascii="Arial" w:hAnsi="Arial" w:cs="Arial"/>'
      '${(color & 0xFFFFFF) != 0 ? '<w:color w:val="${_hex(color)}"/>' : ''}'
      '<w:sz w:val="$hp"/><w:szCs w:val="$hp"/>${rtl ? '<w:rtl/>' : ''}</w:rPr>'
      '<w:t xml:space="preserve">${_e(text)}</w:t></w:r>';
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
    var first = true;
    for (final b in pg.blocks) {
      final before = (b.spaceBefore.clamp(0, 36) * 20).round();
      final pageBreak = pi > 0 && first;
      first = false;
      switch (b) {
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
      'xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture">'
      '<w:body>$body<w:sectPr><w:pgSz w:w="$tw" w:h="$th"/>'
      '<w:pgMar w:top="$mg" w:right="$mg" w:bottom="$mg" w:left="$mg" w:header="709" w:footer="709" w:gutter="0"/>'
      '${anyRtl > anyLtr ? '<w:bidi/>' : ''}</w:sectPr></w:body></w:document>');
  return ZipEncoder().encodeBytes(a);
}
