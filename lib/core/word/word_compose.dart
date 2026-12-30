import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:image/image.dart' as img;

import 'docx_pkg.dart' show xmlEsc, isRtlText;

/// إنشاء مستند وورد جديد من قطع: عناوين، فقرات منسقة، قوائم، جداول، صور، أشكال، وفواصل صفحات.

enum WAlign { start, center, justify }

sealed class WBlock {
  const WBlock();
}

class WHeading extends WBlock {
  const WHeading(this.text, {this.level = 1});
  final String text;
  final int level;
}

class WPara extends WBlock {
  const WPara(this.text, {this.bold = false, this.italic = false, this.underline = false, this.align = WAlign.start, this.sizePt, this.color});
  final String text;
  final bool bold, italic, underline;
  final WAlign align;
  final double? sizePt;
  final int? color;
}

class WList extends WBlock {
  const WList(this.items, {this.numbered = false});
  final List<String> items;
  final bool numbered;
}

class WTable extends WBlock {
  const WTable(this.rows, {this.header = true});
  final List<List<String>> rows;
  final bool header;
}

class WImage extends WBlock {
  const WImage(this.bytes, {this.widthPct = 60, this.align = WAlign.center});
  final Uint8List bytes;
  final double widthPct;
  final WAlign align;
}

class WPageBreak extends WBlock {
  const WPageBreak();
}

/// خط أفقي فاصل.
class WLine extends WBlock {
  const WLine({this.color = 0xFF555555});
  final int color;
}

/// مربع نص بإطار وخلفية ملونة (للملاحظات والتنبيهات).
class WBox extends WBlock {
  const WBox(this.text, {this.fill = 0xFFFFF4CC, this.border = 0xFFE0A800});
  final String text;
  final int fill, border;
}

class WDocSpec {
  const WDocSpec({
    required this.blocks,
    this.font = 'Arial',
    this.sizePt = 13,
    this.rtl = true,
    this.landscape = false,
    this.paper = (11906, 16838),
    this.marginsCm = (2.5, 2.5, 2.5, 2.5),
  });
  final List<WBlock> blocks;
  final String font;
  final double sizePt;
  final bool rtl, landscape;

  /// بالتوِب (twips): A4 = (11906، 16838)
  final (int, int) paper;

  /// أعلى، يمين، أسفل، يسار
  final (double, double, double, double) marginsCm;
}

String _hex(int argb) => (argb & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase();

String _jc(WAlign a, bool rtl) => switch (a) {
      WAlign.start => '',
      WAlign.center => '<w:jc w:val="center"/>',
      WAlign.justify => '<w:jc w:val="both"/>',
    };

String _runs(String text, {bool bold = false, bool italic = false, bool underline = false, double? size, int? color}) {
  final rtl = isRtlText(text);
  final rPr = StringBuffer();
  if (bold) rPr.write('<w:b/><w:bCs/>');
  if (italic) rPr.write('<w:i/><w:iCs/>');
  if (color != null) rPr.write('<w:color w:val="${_hex(color)}"/>');
  if (size != null) {
    final hp = (size * 2).round();
    rPr.write('<w:sz w:val="$hp"/><w:szCs w:val="$hp"/>');
  }
  if (underline) rPr.write('<w:u w:val="single"/>');
  if (rtl) rPr.write('<w:rtl/>');
  final out = StringBuffer();
  final lines = text.split('\n');
  for (var i = 0; i < lines.length; i++) {
    out.write('<w:r>${rPr.isEmpty ? '' : '<w:rPr>$rPr</w:rPr>'}${i > 0 ? '<w:br/>' : ''}<w:t xml:space="preserve">${xmlEsc(lines[i])}</w:t></w:r>');
  }
  return out.toString();
}

/// يبني الملف. الصور تُقاس من بياناتها.
Uint8List buildComposedDocx(WDocSpec spec) {
  final (pw0, ph0) = spec.paper;
  final (pw, ph) = spec.landscape ? (ph0, pw0) : (pw0, ph0);
  int tw(double cm) => (cm * 567).round();
  final (mt, mr, mb, ml) = spec.marginsCm;
  final textW = pw - tw(mr) - tw(ml); // بالتوِب
  final body = StringBuffer();
  final media = <(String, Uint8List)>[];
  final lists = <bool>[]; // نوع كل قائمة (مرقمة؟) لتبدأ الترقيم من جديد
  var docPr = 1;
  for (final b in spec.blocks) {
    switch (b) {
      case WHeading():
        final rtl = isRtlText(b.text);
        body.write('<w:p><w:pPr><w:pStyle w:val="Heading${b.level.clamp(1, 3)}"/>${rtl ? '<w:bidi/>' : ''}</w:pPr>${_runs(b.text)}</w:p>');
      case WPara():
        final rtl = isRtlText(b.text);
        body.write('<w:p><w:pPr>${rtl ? '<w:bidi/>' : ''}${_jc(b.align, rtl)}</w:pPr>'
            '${_runs(b.text, bold: b.bold, italic: b.italic, underline: b.underline, size: b.sizePt, color: b.color)}</w:p>');
      case WList():
        lists.add(b.numbered);
        final numId = lists.length;
        for (final it in b.items.where((x) => x.trim().isNotEmpty)) {
          final rtl = isRtlText(it);
          body.write('<w:p><w:pPr><w:pStyle w:val="ListParagraph"/><w:numPr><w:ilvl w:val="0"/><w:numId w:val="$numId"/></w:numPr>'
              '${rtl ? '<w:bidi/>' : ''}</w:pPr>${_runs(it)}</w:p>');
        }
      case WTable():
        final cols = b.rows.fold<int>(0, (m, r) => r.length > m ? r.length : m);
        if (cols == 0) break;
        final cw = textW ~/ cols;
        final rtl = b.rows.expand((r) => r).any(isRtlText);
        body.write('<w:tbl><w:tblPr><w:tblStyle w:val="TableGrid"/>${rtl ? '<w:bidiVisual/>' : ''}<w:tblW w:w="$textW" w:type="dxa"/>'
            '<w:tblBorders>${['top', 'left', 'bottom', 'right', 'insideH', 'insideV'].map((s) => '<w:$s w:val="single" w:sz="6" w:space="0" w:color="808080"/>').join()}</w:tblBorders>'
            '<w:tblLayout w:type="fixed"/></w:tblPr><w:tblGrid>${List.filled(cols, '<w:gridCol w:w="$cw"/>').join()}</w:tblGrid>');
        for (var r = 0; r < b.rows.length; r++) {
          final head = b.header && r == 0;
          body.write('<w:tr>${head ? '<w:trPr><w:tblHeader/></w:trPr>' : ''}');
          for (var c = 0; c < cols; c++) {
            final t = c < b.rows[r].length ? b.rows[r][c] : '';
            body.write('<w:tc><w:tcPr><w:tcW w:w="$cw" w:type="dxa"/>${head ? '<w:shd w:val="clear" w:color="auto" w:fill="D9E2F3"/>' : ''}</w:tcPr>'
                '<w:p><w:pPr>${isRtlText(t) ? '<w:bidi/>' : ''}<w:spacing w:before="40" w:after="40"/>${head ? '<w:jc w:val="center"/>' : ''}</w:pPr>${_runs(t, bold: head)}</w:p></w:tc>');
          }
          body.write('</w:tr>');
        }
        body.write('</w:tbl><w:p/>');
      case WImage():
        final im = img.decodeImage(b.bytes);
        if (im == null) throw const FormatException('تعذّرت قراءة إحدى الصور');
        final isJpg = b.bytes.length > 2 && b.bytes[0] == 0xFF && b.bytes[1] == 0xD8;
        final data = isJpg || (b.bytes.length > 4 && b.bytes[0] == 0x89 && b.bytes[1] == 0x50) ? b.bytes : img.encodePng(im);
        final ext = isJpg ? 'jpeg' : 'png';
        media.add(('image${media.length + 1}.$ext', data));
        final rid = 'rIdImg${media.length}';
        final cx = (textW * b.widthPct.clamp(5, 100) / 100 * 635).round(); // توِب ← EMU
        final cy = (cx * im.height / im.width).round();
        final id = docPr++;
        body.write('<w:p><w:pPr>${_jc(b.align, spec.rtl)}</w:pPr><w:r><w:drawing><wp:inline distT="0" distB="0" distL="0" distR="0">'
            '<wp:extent cx="$cx" cy="$cy"/><wp:docPr id="$id" name="صورة $id"/><wp:cNvGraphicFramePr><a:graphicFrameLocks noChangeAspect="1"/></wp:cNvGraphicFramePr>'
            '<a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture"><pic:pic>'
            '<pic:nvPicPr><pic:cNvPr id="$id" name="image$id.$ext"/><pic:cNvPicPr/></pic:nvPicPr>'
            '<pic:blipFill><a:blip r:embed="$rid"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill>'
            '<pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="$cx" cy="$cy"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr>'
            '</pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>');
      case WPageBreak():
        body.write('<w:p><w:r><w:br w:type="page"/></w:r></w:p>');
      case WLine():
        body.write('<w:p><w:pPr><w:pBdr><w:bottom w:val="single" w:sz="12" w:space="1" w:color="${_hex(b.color)}"/></w:pBdr></w:pPr></w:p>');
      case WBox():
        final rtl = isRtlText(b.text);
        final bd = _hex(b.border);
        body.write('<w:p><w:pPr><w:pBdr>${['top', 'left', 'bottom', 'right'].map((s) => '<w:$s w:val="single" w:sz="12" w:space="6" w:color="$bd"/>').join()}</w:pBdr>'
            '<w:shd w:val="clear" w:color="auto" w:fill="${_hex(b.fill)}"/>${rtl ? '<w:bidi/>' : ''}<w:spacing w:before="120" w:after="120"/><w:ind w:left="170" w:right="170"/></w:pPr>${_runs(b.text)}</w:p>');
    }
  }
  final hp = (spec.sizePt * 2).round();
  final f = xmlEsc(spec.font);
  final heading = [for (final (l, size) in [(1, 20.0), (2, 16.0), (3, 14.0)]) '<w:style w:type="paragraph" w:styleId="Heading$l"><w:name w:val="heading $l"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:uiPriority w:val="9"/><w:qFormat/>'
      '<w:pPr><w:keepNext/><w:spacing w:before="240" w:after="120"/><w:outlineLvl w:val="${l - 1}"/></w:pPr><w:rPr><w:b/><w:bCs/><w:color w:val="1F3864"/><w:sz w:val="${(size * 2).round()}"/><w:szCs w:val="${(size * 2).round()}"/></w:rPr></w:style>'].join();
  final styles = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
      '<w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii="$f" w:hAnsi="$f" w:eastAsia="$f" w:cs="$f"/><w:sz w:val="$hp"/><w:szCs w:val="$hp"/>'
      '<w:lang w:val="en-US" w:eastAsia="en-US" w:bidi="ar-SA"/></w:rPr></w:rPrDefault>'
      '<w:pPrDefault><w:pPr><w:spacing w:after="120" w:line="276" w:lineRule="auto"/></w:pPr></w:pPrDefault></w:docDefaults>'
      '<w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/><w:qFormat/>${spec.rtl ? '<w:pPr><w:bidi/></w:pPr>' : ''}</w:style>'
      '$heading'
      '<w:style w:type="paragraph" w:styleId="ListParagraph"><w:name w:val="List Paragraph"/><w:basedOn w:val="Normal"/><w:uiPriority w:val="34"/><w:qFormat/><w:pPr><w:ind w:left="720"/><w:contextualSpacing/></w:pPr></w:style>'
      '<w:style w:type="table" w:default="1" w:styleId="TableNormal"><w:name w:val="Normal Table"/><w:tblPr><w:tblInd w:w="0" w:type="dxa"/><w:tblCellMar><w:top w:w="0" w:type="dxa"/><w:left w:w="108" w:type="dxa"/><w:bottom w:w="0" w:type="dxa"/><w:right w:w="108" w:type="dxa"/></w:tblCellMar></w:tblPr></w:style>'
      '<w:style w:type="table" w:styleId="TableGrid"><w:name w:val="Table Grid"/><w:basedOn w:val="TableNormal"/><w:tblPr><w:tblBorders>'
      '${['top', 'left', 'bottom', 'right', 'insideH', 'insideV'].map((s) => '<w:$s w:val="single" w:sz="4" w:space="0" w:color="auto"/>').join()}</w:tblBorders></w:tblPr></w:style>'
      '</w:styles>';
  String lvl(bool numbered) => numbered
      ? '<w:lvl w:ilvl="0"><w:start w:val="1"/><w:numFmt w:val="decimal"/><w:lvlText w:val="%1."/><w:lvlJc w:val="left"/><w:pPr><w:ind w:left="720" w:hanging="360"/></w:pPr></w:lvl>'
      : '<w:lvl w:ilvl="0"><w:start w:val="1"/><w:numFmt w:val="bullet"/><w:lvlText w:val="•"/><w:lvlJc w:val="left"/><w:pPr><w:ind w:left="720" w:hanging="360"/></w:pPr><w:rPr><w:rFonts w:ascii="Arial" w:hAnsi="Arial"/></w:rPr></w:lvl>';
  final numbering = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<w:numbering xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
      '<w:abstractNum w:abstractNumId="0"><w:multiLevelType w:val="singleLevel"/>${lvl(false)}</w:abstractNum>'
      '<w:abstractNum w:abstractNumId="1"><w:multiLevelType w:val="singleLevel"/>${lvl(true)}</w:abstractNum>'
      '${[for (var i = 0; i < lists.length; i++) '<w:num w:numId="${i + 1}"><w:abstractNumId w:val="${lists[i] ? 1 : 0}"/>${lists[i] ? '<w:lvlOverride w:ilvl="0"><w:startOverride w:val="1"/></w:lvlOverride>' : ''}</w:num>'].join()}'
      '</w:numbering>';
  final a = Archive();
  void add(String n, String c) => a.add(ArchiveFile.bytes(n, utf8.encode(c)));
  add('[Content_Types].xml', '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
      '<Default Extension="xml" ContentType="application/xml"/>'
      '<Default Extension="png" ContentType="image/png"/><Default Extension="jpeg" ContentType="image/jpeg"/>'
      '<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>'
      '<Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>'
      '<Override PartName="/word/numbering.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.numbering+xml"/>'
      '</Types>');
  add('_rels/.rels', '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>'
      '</Relationships>');
  add('word/_rels/document.xml.rels', '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rIdStyles" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>'
      '<Relationship Id="rIdNum" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/numbering" Target="numbering.xml"/>'
      '${[for (var i = 0; i < media.length; i++) '<Relationship Id="rIdImg${i + 1}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="media/${media[i].$1}"/>'].join()}'
      '</Relationships>');
  add('word/styles.xml', styles);
  add('word/numbering.xml', numbering);
  for (final (n, b) in media) {
    a.add(ArchiveFile.bytes('word/media/$n', b));
  }
  final body0 = body.isEmpty ? '<w:p/>' : body.toString();
  add('word/document.xml', '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" '
      'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" '
      'xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" '
      'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
      'xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture">'
      '<w:body>$body0<w:sectPr><w:pgSz w:w="$pw" w:h="$ph"${pw > ph ? ' w:orient="landscape"' : ''}/>'
      '<w:pgMar w:top="${tw(mt)}" w:right="${tw(mr)}" w:bottom="${tw(mb)}" w:left="${tw(ml)}" w:header="709" w:footer="709" w:gutter="0"/>'
      '${spec.rtl ? '<w:bidi/>' : ''}</w:sectPr></w:body></w:document>');
  return ZipEncoder().encodeBytes(a);
}
