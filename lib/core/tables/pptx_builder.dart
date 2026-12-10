import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../output_style.dart';

/// شريحة: عنوان + نقاط + جدول (الصف الأول عناوين).
class PptSlide {
  PptSlide({this.title = '', this.lines = const [], this.table = const []});
  final String title;
  final List<String> lines;
  final List<List<String>> table;
}

String _e(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), '');

bool _rtl(String s) {
  for (final r in s.runes) {
    if (r >= 0x0590 && r <= 0x08FF) return true;
    if ((r >= 0x41 && r <= 0x5A) || (r >= 0x61 && r <= 0x7A)) return false;
  }
  return true;
}

const _ns = 'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
    'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" '
    'xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main"';
const _xml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>';
const _emptyTree = '<p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr>'
    '<p:grpSpPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="0" cy="0"/><a:chOff x="0" y="0"/><a:chExt cx="0" cy="0"/></a:xfrm></p:grpSpPr>';

// مقاس 16:9
const _w = 12192000, _h = 6858000, _m = 457200;

String _para(String text, {int size = 1800, bool bold = false, String? align}) {
  text = outDigits(text);
  final rtl = _rtl(text);
  final al = align ?? (rtl ? 'r' : 'l');
  return '<a:p><a:pPr algn="$al" rtl="${rtl ? 1 : 0}"/>'
      '${text.isEmpty ? '' : '<a:r><a:rPr lang="${rtl ? 'ar-IQ' : 'en-US'}" sz="$size" b="${bold ? 1 : 0}" dirty="0"><a:latin typeface="Arial"/><a:cs typeface="Arial"/></a:rPr><a:t>${_e(text)}</a:t></a:r>'}'
      '<a:endParaRPr lang="ar-IQ" sz="$size" dirty="0"/></a:p>';
}

String _textBox(int id, String name, int x, int y, int cx, int cy, String paras) =>
    '<p:sp><p:nvSpPr><p:cNvPr id="$id" name="$name"/><p:cNvSpPr txBox="1"/><p:nvPr/></p:nvSpPr>'
    '<p:spPr><a:xfrm><a:off x="$x" y="$y"/><a:ext cx="$cx" cy="$cy"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom><a:noFill/></p:spPr>'
    '<p:txBody><a:bodyPr wrap="square" rtlCol="0"><a:normAutofit/></a:bodyPr><a:lstStyle/>$paras</p:txBody></p:sp>';

String _table(int id, int x, int y, int cx, List<List<String>> rows) {
  final cols = rows.fold<int>(0, (a, r) => r.length > a ? r.length : a);
  if (cols == 0) return '';
  final rtl = rows.any((r) => r.any((c) => c.trim().isNotEmpty && _rtl(c)));
  final colW = cx ~/ cols;
  final size = cols > 10 ? 900 : (cols > 6 ? 1100 : 1300);
  const rowH = 330000;
  String border(String side) => '<a:$side w="9525"><a:solidFill><a:srgbClr val="7F7F7F"/></a:solidFill></a:$side>';
  final sb = StringBuffer()
    ..write('<p:graphicFrame><p:nvGraphicFramePr><p:cNvPr id="$id" name="Table $id"/>'
        '<p:cNvGraphicFramePr><a:graphicFrameLocks noGrp="1"/></p:cNvGraphicFramePr><p:nvPr/></p:nvGraphicFramePr>'
        '<p:xfrm><a:off x="$x" y="$y"/><a:ext cx="${colW * cols}" cy="${rowH * rows.length}"/></p:xfrm>'
        '<a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/table">'
        '<a:tbl><a:tblPr firstRow="1" bandRow="1"${rtl ? ' rtl="1"' : ''}/><a:tblGrid>');
  for (var c = 0; c < cols; c++) {
    sb.write('<a:gridCol w="$colW"/>');
  }
  sb.write('</a:tblGrid>');
  for (var r = 0; r < rows.length; r++) {
    sb.write('<a:tr h="$rowH">');
    for (var c = 0; c < cols; c++) {
      final v = c < rows[r].length ? rows[r][c] : '';
      sb.write('<a:tc><a:txBody><a:bodyPr/><a:lstStyle/>${_para(v, size: size, bold: r == 0, align: 'ctr')}</a:txBody>'
          '<a:tcPr marL="45720" marR="45720" marT="22860" marB="22860" anchor="ctr">'
          '${border('lnL')}${border('lnR')}${border('lnT')}${border('lnB')}'
          '<a:solidFill><a:srgbClr val="${r == 0 ? 'D9E2F3' : 'FFFFFF'}"/></a:solidFill></a:tcPr></a:tc>');
    }
    sb.write('</a:tr>');
  }
  sb.write('</a:tbl></a:graphicData></a:graphic></p:graphicFrame>');
  return sb.toString();
}

String _slideXml(PptSlide s) {
  final shapes = StringBuffer();
  var y = _m;
  var id = 2;
  if (s.title.isNotEmpty) {
    shapes.write(_textBox(id++, 'Title', _m, y, _w - 2 * _m, 800000, _para(s.title, size: 2800, bold: true, align: 'ctr')));
    y += 850000;
  }
  if (s.lines.isNotEmpty) {
    final h = s.table.isEmpty ? _h - y - _m : 1200000;
    shapes.write(_textBox(id++, 'Text', _m, y, _w - 2 * _m, h, s.lines.map((l) => _para(l, size: 1800)).join()));
    y += h + 100000;
  }
  if (s.table.isNotEmpty) shapes.write(_table(id++, _m, y, _w - 2 * _m, s.table));
  return '$_xml<p:sld $_ns><p:cSld><p:spTree>$_emptyTree$shapes</p:spTree></p:cSld>'
      '<p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sld>';
}

/// جدول طويل ← عدة شرائح (عناوين الجدول تتكرر بكل شريحة).
List<PptSlide> tableSlides(String title, List<List<String>> rows, {int perSlide = 14}) {
  final nonEmpty = rows.where((r) => r.any((c) => c.trim().isNotEmpty)).toList();
  if (nonEmpty.isEmpty) return [PptSlide(title: title)];
  final head = nonEmpty.first;
  final body = nonEmpty.skip(1).toList();
  if (body.isEmpty) return [PptSlide(title: title, table: [head])];
  final out = <PptSlide>[];
  for (var i = 0; i < body.length; i += perSlide) {
    final part = body.sublist(i, i + perSlide > body.length ? body.length : i + perSlide);
    final pages = (body.length / perSlide).ceil();
    out.add(PptSlide(title: pages > 1 ? '$title (${i ~/ perSlide + 1}/$pages)' : title, table: [head, ...part]));
  }
  return out;
}

/// نص طويل ← شرائح (كل شريحة بحدود 10 أسطر).
List<PptSlide> textSlides(String title, List<String> lines, {int perSlide = 10}) {
  final ls = lines.map((l) => l.trim()).where((l) => l.isNotEmpty).toList();
  if (ls.isEmpty) return [];
  return [
    for (var i = 0; i < ls.length; i += perSlide)
      PptSlide(title: i == 0 ? title : '$title (تكملة)', lines: ls.sublist(i, i + perSlide > ls.length ? ls.length : i + perSlide)),
  ];
}

/// ينشئ ملف بوربوينت (16:9) يفتح بالبوربوينت وكوكل سلايدز.
Uint8List buildPptx(List<PptSlide> slides) {
  if (slides.isEmpty) slides = [PptSlide(title: ' ')];
  final a = Archive();
  void add(String n, String c) => a.add(ArchiveFile.bytes(n, utf8.encode(c)));
  const rel = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
  const ct = 'application/vnd.openxmlformats-officedocument.presentationml';

  add('[Content_Types].xml', '$_xml<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
      '<Default Extension="xml" ContentType="application/xml"/>'
      '<Override PartName="/ppt/presentation.xml" ContentType="$ct.presentation.main+xml"/>'
      '<Override PartName="/ppt/slideMasters/slideMaster1.xml" ContentType="$ct.slideMaster+xml"/>'
      '<Override PartName="/ppt/slideLayouts/slideLayout1.xml" ContentType="$ct.slideLayout+xml"/>'
      '<Override PartName="/ppt/theme/theme1.xml" ContentType="application/vnd.openxmlformats-officedocument.theme+xml"/>'
      '${[for (var i = 1; i <= slides.length; i++) '<Override PartName="/ppt/slides/slide$i.xml" ContentType="$ct.slide+xml"/>'].join()}'
      '</Types>');
  add('_rels/.rels', '$_xml<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="$rel/officeDocument" Target="ppt/presentation.xml"/></Relationships>');

  add('ppt/presentation.xml', '$_xml<p:presentation $_ns saveSubsetFonts="1">'
      '<p:sldMasterIdLst><p:sldMasterId id="2147483648" r:id="rId1"/></p:sldMasterIdLst>'
      '<p:sldIdLst>${[for (var i = 0; i < slides.length; i++) '<p:sldId id="${256 + i}" r:id="rId${i + 3}"/>'].join()}</p:sldIdLst>'
      '<p:sldSz cx="$_w" cy="$_h"/><p:notesSz cx="6858000" cy="9144000"/></p:presentation>');
  add('ppt/_rels/presentation.xml.rels', '$_xml<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="$rel/slideMaster" Target="slideMasters/slideMaster1.xml"/>'
      '<Relationship Id="rId2" Type="$rel/theme" Target="theme/theme1.xml"/>'
      '${[for (var i = 0; i < slides.length; i++) '<Relationship Id="rId${i + 3}" Type="$rel/slide" Target="slides/slide${i + 1}.xml"/>'].join()}'
      '</Relationships>');

  add('ppt/slideMasters/slideMaster1.xml', '$_xml<p:sldMaster $_ns><p:cSld><p:bg><p:bgRef idx="1001"><a:schemeClr val="bg1"/></p:bgRef></p:bg>'
      '<p:spTree>$_emptyTree</p:spTree></p:cSld>'
      '<p:clrMap bg1="lt1" tx1="dk1" bg2="lt2" tx2="dk2" accent1="accent1" accent2="accent2" accent3="accent3" '
      'accent4="accent4" accent5="accent5" accent6="accent6" hlink="hlink" folHlink="folHlink"/>'
      '<p:sldLayoutIdLst><p:sldLayoutId id="2147483649" r:id="rId1"/></p:sldLayoutIdLst>'
      '<p:txStyles><p:titleStyle/><p:bodyStyle/><p:otherStyle/></p:txStyles></p:sldMaster>');
  add('ppt/slideMasters/_rels/slideMaster1.xml.rels', '$_xml<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="$rel/slideLayout" Target="../slideLayouts/slideLayout1.xml"/>'
      '<Relationship Id="rId2" Type="$rel/theme" Target="../theme/theme1.xml"/></Relationships>');
  add('ppt/slideLayouts/slideLayout1.xml', '$_xml<p:sldLayout $_ns type="blank" preserve="1"><p:cSld name="Blank">'
      '<p:spTree>$_emptyTree</p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sldLayout>');
  add('ppt/slideLayouts/_rels/slideLayout1.xml.rels', '$_xml<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="$rel/slideMaster" Target="../slideMasters/slideMaster1.xml"/></Relationships>');
  add('ppt/theme/theme1.xml', _theme);

  for (var i = 0; i < slides.length; i++) {
    add('ppt/slides/slide${i + 1}.xml', _slideXml(slides[i]));
    add('ppt/slides/_rels/slide${i + 1}.xml.rels', '$_xml<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="rId1" Type="$rel/slideLayout" Target="../slideLayouts/slideLayout1.xml"/></Relationships>');
  }
  return Uint8List.fromList(ZipEncoder().encodeBytes(a));
}

String _clr(String n, String v) => '<a:$n><a:srgbClr val="$v"/></a:$n>';
String _fill(String v) => '<a:solidFill><a:schemeClr val="$v"/></a:solidFill>';
String _ln(int w) => '<a:ln w="$w" cap="flat" cmpd="sng" algn="ctr">${_fill('phClr')}<a:prstDash val="solid"/></a:ln>';

final _theme = '$_xml<a:theme xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" name="Mansati">'
    '<a:themeElements><a:clrScheme name="Mansati">'
    '<a:dk1><a:sysClr val="windowText" lastClr="000000"/></a:dk1><a:lt1><a:sysClr val="window" lastClr="FFFFFF"/></a:lt1>'
    '${_clr('dk2', '1F3864')}${_clr('lt2', 'E7E6E6')}${_clr('accent1', '1E6F78')}${_clr('accent2', 'ED7D31')}'
    '${_clr('accent3', 'A5A5A5')}${_clr('accent4', 'FFC000')}${_clr('accent5', '4472C4')}${_clr('accent6', '70AD47')}'
    '${_clr('hlink', '0563C1')}${_clr('folHlink', '954F72')}</a:clrScheme>'
    '<a:fontScheme name="Mansati"><a:majorFont><a:latin typeface="Arial"/><a:ea typeface=""/><a:cs typeface="Arial"/></a:majorFont>'
    '<a:minorFont><a:latin typeface="Arial"/><a:ea typeface=""/><a:cs typeface="Arial"/></a:minorFont></a:fontScheme>'
    '<a:fmtScheme name="Mansati"><a:fillStyleLst>${_fill('phClr')}${_fill('phClr')}${_fill('phClr')}</a:fillStyleLst>'
    '<a:lnStyleLst>${_ln(6350)}${_ln(12700)}${_ln(19050)}</a:lnStyleLst>'
    '<a:effectStyleLst><a:effectStyle><a:effectLst/></a:effectStyle><a:effectStyle><a:effectLst/></a:effectStyle><a:effectStyle><a:effectLst/></a:effectStyle></a:effectStyleLst>'
    '<a:bgFillStyleLst>${_fill('phClr')}${_fill('phClr')}${_fill('phClr')}</a:bgFillStyleLst></a:fmtScheme>'
    '</a:themeElements><a:objectDefaults/><a:extraClrSchemeLst/></a:theme>';
