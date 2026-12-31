import 'dart:math' as math;
import 'dart:typed_data';

import '../output_style.dart';
import '../pptx/new_deck.dart';
import 'docx_builder.dart' show tableWidths;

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

const _m = 457200;

String _para(String text, {int size = 1800, bool bold = false, String? align}) {
  text = outDigits(text);
  final rtl = _rtl(text);
  final al = align ?? (rtl ? 'r' : 'l');
  return '<a:p><a:pPr algn="$al" rtl="${rtl ? 1 : 0}"/>'
      '${text.isEmpty ? '' : '<a:r><a:rPr lang="${rtl ? 'ar-IQ' : 'en-US'}" sz="$size" b="${bold ? 1 : 0}" dirty="0"><a:latin typeface="Arial"/><a:cs typeface="Arial"/></a:rPr><a:t>${_e(text)}</a:t></a:r>'}'
      '<a:endParaRPr lang="ar-IQ" sz="$size" dirty="0"/></a:p>';
}

/// نص في خانة من خانات التخطيط: المكان والخط والعلامات من القالب، ويتغير كله بتغيير السمة.
String _slot(int id, String name, String ph, List<String> lines, {double scale = 1}) {
  final sb = StringBuffer();
  for (final l in lines) {
    final t = outDigits(l), rtl = _rtl(t);
    sb.write('<a:p>${rtl ? '<a:pPr rtl="1"/>' : '<a:pPr${ph.contains('ctrTitle') ? '' : ' algn="l"'} rtl="0"/>'}${t.isEmpty ? '' : '<a:r><a:rPr lang="${rtl ? 'ar-IQ' : 'en-US'}" dirty="0"/><a:t>${_e(t)}</a:t></a:r>'}<a:endParaRPr lang="ar-IQ" dirty="0"/></a:p>');
  }
  final fit = scale >= 0.99 ? '<a:normAutofit/>' : '<a:normAutofit fontScale="${(scale * 100000).round()}" lnSpcReduction="10000"/>';
  return '<p:sp><p:nvSpPr><p:cNvPr id="$id" name="$name"/><p:cNvSpPr><a:spLocks noGrp="1"/></p:cNvSpPr><p:nvPr><p:ph $ph/></p:nvPr></p:nvSpPr><p:spPr/><p:txBody><a:bodyPr>$fit</a:bodyPr><a:lstStyle/>$sb</p:txBody></p:sp>';
}

/// نسبة تصغير الخط حتى تبقى الأسطر داخل خانتها (28 نقطة، وحوالي 62 حرفاً في السطر).
double _fit(List<String> lines) {
  for (var k = 1.0; k > 0.3; k -= 0.075) {
    final rows = lines.fold(0, (a, l) => a + (l.length / (62 / k)).ceil().clamp(1, 99));
    if (rows * 28 * k * 1.1 + lines.length * 10 * k <= 335) return k;
  }
  return 0.3;
}

int _tableSize(int cols) => cols > 10 ? 900 : (cols > 6 ? 1100 : 1300);

String _table(int id, int x, int y, int cx, List<List<String>> rows) {
  final cols = rows.fold<int>(0, (a, r) => r.length > a ? r.length : a);
  if (cols == 0) return '';
  final rtl = rows.any((r) => r.any((c) => c.trim().isNotEmpty && _rtl(c)));
  final widths = tableWidths(rows, cols, total: cx ~/ 635).map((w) => w * 635).toList(), size = _tableSize(cols);
  const rowH = 330000;
  String border(String side) => '<a:$side w="9525"><a:solidFill><a:srgbClr val="7F7F7F"/></a:solidFill></a:$side>';
  final sb = StringBuffer()
    ..write('<p:graphicFrame><p:nvGraphicFramePr><p:cNvPr id="$id" name="Table $id"/>'
        '<p:cNvGraphicFramePr><a:graphicFrameLocks noGrp="1"/></p:cNvGraphicFramePr><p:nvPr/></p:nvGraphicFramePr>'
        '<p:xfrm><a:off x="$x" y="$y"/><a:ext cx="${widths.fold(0, (a, b) => a + b)}" cy="${rowH * rows.length}"/></p:xfrm>'
        '<a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/table">'
        '<a:tbl><a:tblPr firstRow="1" bandRow="1"${rtl ? ' rtl="1"' : ''}/><a:tblGrid>');
  for (var c = 0; c < cols; c++) {
    sb.write('<a:gridCol w="${widths[c]}"/>');
  }
  sb.write('</a:tblGrid>');
  for (var r = 0; r < rows.length; r++) {
    sb.write('<a:tr h="$rowH">');
    for (var c = 0; c < cols; c++) {
      final v = c < rows[r].length ? rows[r][c] : '';
      sb.write('<a:tc><a:txBody><a:bodyPr/><a:lstStyle/>${[for (final l in v.split('\n')) _para(l, size: size, bold: r == 0, align: 'ctr')].join()}</a:txBody>'
          '<a:tcPr marL="45720" marR="45720" marT="22860" marB="22860" anchor="ctr">'
          '${border('lnL')}${border('lnR')}${border('lnT')}${border('lnB')}'
          '<a:solidFill><a:srgbClr val="${r == 0 ? 'D9E2F3' : 'FFFFFF'}"/></a:solidFill></a:tcPr></a:tc>');
    }
    sb.write('</a:tr>');
  }
  sb.write('</a:tbl></a:graphicData></a:graphic></p:graphicFrame>');
  return sb.toString();
}

/// محتوى الشريحة ورقم تخطيطها.
(String, int) _slide(PptSlide s, {bool cover = false}) {
  // الشريحة الأولى بعنوان وحده: شريحة عنوان في وسط الصفحة
  if (cover && s.title.trim().isNotEmpty && s.lines.isEmpty && s.table.isEmpty) return (_slot(2, 'العنوان', 'type="ctrTitle"', [s.title], scale: s.title.length > 60 ? 0.6 : (s.title.length > 30 ? 0.775 : 1)), layoutTitle);
  final sb = StringBuffer();
  var id = 2;
  if (s.title.isNotEmpty) sb.write(_slot(id++, 'العنوان', 'type="title"', [s.title], scale: s.title.length > 90 ? 0.6 : (s.title.length > 45 ? 0.775 : 1)));
  final both = s.lines.isNotEmpty && s.table.isNotEmpty;
  if (s.lines.isNotEmpty && !both) sb.write(_slot(id++, 'المحتوى', 'idx="1"', s.lines, scale: _fit(s.lines)));
  var y = s.title.isEmpty ? _m : 1690688;
  if (both) {
    // نص قصير فوق الجدول
    sb.write('<p:sp><p:nvSpPr><p:cNvPr id="${id++}" name="النص"/><p:cNvSpPr txBox="1"/><p:nvPr/></p:nvSpPr><p:spPr><a:xfrm><a:off x="838200" y="$y"/><a:ext cx="10515600" cy="900000"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom><a:noFill/></p:spPr>'
        '<p:txBody><a:bodyPr wrap="square"><a:normAutofit/></a:bodyPr><a:lstStyle/>${s.lines.map((l) => _para(l, size: s.lines.length > 3 ? 1200 : 1600)).join()}</p:txBody></p:sp>');
    y += 950000;
  }
  if (s.table.isNotEmpty) sb.write(_table(id++, 838200, y, 10515600, s.table));
  return ('$sb', s.title.isEmpty ? layoutBlank : (s.lines.isNotEmpty && !both ? layoutContent : layoutTitleOnly));
}

/// جدول طويل ← عدة شرائح (عناوين الجدول تتكرر بكل شريحة).
List<PptSlide> tableSlides(String title, List<List<String>> rows, {int perSlide = 14}) {
  final nonEmpty = rows.where((r) => r.any((c) => c.trim().isNotEmpty)).toList();
  if (nonEmpty.isEmpty) return [PptSlide(title: title)];
  final head = nonEmpty.first;
  final body = nonEmpty.skip(1).toList();
  if (body.isEmpty) return [PptSlide(title: title, table: [head])];
  // كل شريحة بقدر ما يسع ارتفاعها: الصف الذي يلتف نصه أطول من غيره
  final cols = nonEmpty.fold(0, (a, r) => r.length > a ? r.length : a), size = _tableSize(cols) / 100;
  final w = tableWidths(nonEmpty, cols, total: 16560);
  double height(List<String> r) {
    var lines = 1;
    for (var c = 0; c < r.length; c++) {
      final per = math.max(1, ((w[c] / 20 - 8) / (size * 0.52)).floor());
      lines = math.max(lines, r[c].split('\n').fold(0, (a, l) => a + math.max(1, (l.length / per).ceil())));
    }
    return math.max(26, lines * size * 1.22 + 4);
  }

  final parts = <List<List<String>>>[[]];
  final top = height(head);
  var used = top;
  for (final r in body) {
    final h = height(r);
    if (parts.last.isNotEmpty && (used + h > 385 || parts.last.length >= perSlide)) {
      parts.add([]);
      used = top;
    }
    parts.last.add(r);
    used += h;
  }
  final out = [for (final (i, p) in parts.indexed) PptSlide(title: parts.length > 1 ? '$title (${i + 1}/${parts.length})' : title, table: [head, ...p])];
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
      for (final (i, s) in (slides.isEmpty ? [PptSlide(title: ' ')] : slides).indexed) _slide(s, cover: i == 0),
    ]);
