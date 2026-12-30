import 'dart:typed_data';

import '../output_style.dart';
import '../pptx/new_deck.dart';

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

String _textBox(int id, String name, int x, int y, int cx, int cy, String paras, {bool title = false}) =>
    '<p:sp><p:nvSpPr><p:cNvPr id="$id" name="$name"/>${title ? '<p:cNvSpPr><a:spLocks noGrp="1"/></p:cNvSpPr><p:nvPr><p:ph type="title"/></p:nvPr>' : '<p:cNvSpPr txBox="1"/><p:nvPr/>'}</p:nvSpPr>'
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
    shapes.write(_textBox(id++, 'العنوان', _m, y, _w - 2 * _m, 800000, _para(s.title, size: 2800, bold: true, align: 'ctr'), title: true));
    y += 850000;
  }
  if (s.lines.isNotEmpty) {
    final h = s.table.isEmpty ? _h - y - _m : 1200000;
    shapes.write(_textBox(id++, 'النص', _m, y, _w - 2 * _m, h, s.lines.map((l) => _para(l, size: 1800)).join()));
    y += h + 100000;
  }
  if (s.table.isNotEmpty) shapes.write(_table(id++, _m, y, _w - 2 * _m, s.table));
  return '$shapes';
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

/// ينشئ ملف بوربوينت (16:9) بقالب كامل، يفتح بالبوربوينت وكوكل سلايدز ومحرر نيكسا.
Uint8List buildPptx(List<PptSlide> slides) => buildDeck([
      for (final s in slides.isEmpty ? [PptSlide(title: ' ')] : slides) (_slideXml(s), s.title.isEmpty ? layoutBlank : layoutTitleOnly),
    ]);
