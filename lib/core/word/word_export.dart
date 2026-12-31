import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:xml/xml.dart';

import '../excel/excel_chart.dart' show ChartKind, addChart;
import '../excel/xlsx_pkg.dart' show XlsxPkg;
import '../tables/xlsx_builder.dart' show buildXlsx;
import '../output_style.dart' show OutputStyle;
import 'docx_model.dart';
import 'docx_pkg.dart';

/// حفظ مستند وورد بصيغ أخرى: صفحة ويب HTML، نص منسّق RTF، نص عادي، قالب وورد DOTX، وإدراج رسم بياني.

bool _rtl(EPara p, WordDoc d) => p.p.rtl ?? d.paraLook(p.p.styleId).p.rtl ?? (p.text.trim().isEmpty ? d.rtlDefault : isRtlText(p.text));

/// شكل الجزء بعد جمع شكل نمط الفقرة معه.
({bool b, bool i, bool u, bool s, String? color, String? back, String? font, double? size, String? script}) _look(RStyle r, RStyle look) => (
      b: r.bold || (look.bold && !r.offBold),
      i: r.italic || (look.italic && !r.offItalic),
      u: r.underline || look.underline,
      s: r.strike || look.strike,
      color: r.color ?? look.color,
      back: r.highlight ?? look.highlight,
      font: r.font ?? look.font,
      size: r.size ?? look.size,
      script: r.script,
    );

String _link(RSeg s, WordDoc d) {
  final w = s.wrap;
  if (w == null || w.localName != 'hyperlink') return '';
  final id = w.attributes.where((a) => a.name.local == 'id' && a.name.prefix != null).firstOrNull?.value;
  final r = id == null ? null : d.pkg.relMap('word/document.xml')[id];
  return r?.$2 ?? '';
}

String wordToText(WordDoc d) {
  final m = d.markers(), sb = StringBuffer();
  void para(EPara p) {
    final k = m[p];
    if (k != null) sb.write('${k.text} ');
    sb.writeln([for (final s in p.segs) s.obj == null ? s.text.replaceAll('\u2028', '\n') : _plainObj(s.obj!)].join());
  }

  for (final b in d.blocks) {
    switch (b) {
      case EPara():
        para(b);
      case ETextBox():
        para(b.para);
      case ETable():
        for (final r in b.rows) {
          sb.writeln([for (final c in r) c.vMerge == 'continue' ? '' : c.paras.map((p) => p.text.replaceAll(objChar, '')).join(' ')].join('\t'));
        }
      case EOpaque():
        for (final p in elems(b.xml, 'p')) {
          sb.writeln(paraText(p));
        }
      case EImage():
        sb.writeln(b.alt.isEmpty ? '[صورة]' : '[صورة: ${b.alt}]');
    }
  }
  return '$sb';
}

String _plainObj(XmlElement o) {
  final l = WordDoc.objLabel(o);
  return l == 'فاصل صفحة' ? '\n' : (l == 'شكل' || l == '◻' || l == '※' ? '' : l);
}

String wordToHtml(WordDoc d, String title) {
  final marks = d.markers(), sb = StringBuffer(), rtl = d.rtlDefault, base = d.styleLook(null);
  String e(String s) => const HtmlEscape(HtmlEscapeMode.element).convert(s).replaceAll('\u2028', '<br>').replaceAll('\t', '&emsp;');
  String q(String s) => const HtmlEscape(HtmlEscapeMode.attribute).convert(s);
  String image(Uint8List b, double cm, String alt) => '<img alt="${q(alt)}" style="width:${cm.toStringAsFixed(2)}cm;max-width:100%" src="data:image/${b[0] == 0xFF ? 'jpeg' : (b[0] == 0x47 ? 'gif' : 'png')};base64,${base64Encode(b)}">';
  String runs(EPara p) {
    final look = d.styleLook(p.p.styleId), out = StringBuffer();
    for (final s in p.segs) {
      if (s.obj != null) {
        final im = d.imageOf(s.obj!);
        out.write(im != null ? image(im.$1, im.$2, '') : e(_plainObj(s.obj!)));
        continue;
      }
      if (s.text.isEmpty) continue;
      final l = _look(s.style, look);
      final css = [
        if (l.b != look.bold) 'font-weight:${l.b ? 700 : 400}',
        if (l.i != look.italic) 'font-style:${l.i ? 'italic' : 'normal'}',
        if (l.u || l.s) 'text-decoration:${[if (l.u) 'underline', if (l.s) 'line-through'].join(' ')}',
        if (l.color != null && l.color != look.color) 'color:#${l.color}',
        if (l.back != null) 'background:#${l.back}',
        if (s.style.font != null) "font-family:'${s.style.font!.replaceAll("'", '')}'",
        if (s.style.size != null && l.script == null) 'font-size:${s.style.size}pt',
      ].join(';');
      var t = e(s.text);
      if (l.script == 'superscript') t = '<sup>$t</sup>';
      if (l.script == 'subscript') t = '<sub>$t</sub>';
      if (css.isNotEmpty) t = '<span style="${q(css)}">$t</span>';
      final url = _link(s, d);
      out.write(url.isEmpty ? t : '<a href="${q(url)}">$t</a>');
    }
    return '$out';
  }

  String para(EPara p) {
    final look = d.styleLook(p.p.styleId), pl = d.paraLook(p.p.styleId), m = marks[p], r = _rtl(p, d), h = pl.outline.clamp(0, 6);
    final align = p.p.align ?? pl.p.align;
    final css = [
      if (align != null && align != PAlign.start) 'text-align:${switch (align) { PAlign.center => 'center', PAlign.justify => 'justify', _ => 'end' }}',
      'margin:${(p.p.before ?? pl.p.before ?? 0).toStringAsFixed(1)}pt 0 ${(p.p.after ?? pl.p.after ?? 0).toStringAsFixed(1)}pt',
      if (p.p.line != null || pl.p.line != null) 'line-height:${((p.p.line ?? pl.p.line!) * 1.3).toStringAsFixed(2)}',
      if (m != null) 'padding-inline-start:${((p.p.indStart == 0 ? m.start : p.p.indStart) / 20).toStringAsFixed(1)}pt;text-indent:-${(m.hang / 20).toStringAsFixed(1)}pt' else ...[
        if (p.p.indStart > 0) 'padding-inline-start:${p.p.indStart / 20}pt',
        if (p.p.firstLine != 0) 'text-indent:${p.p.firstLine / 20}pt',
      ],
      if (p.p.indEnd > 0) 'padding-inline-end:${p.p.indEnd / 20}pt',
      if (p.p.fill != null) 'background:#${p.p.fill}',
      if (p.p.borders != null) 'border:1px solid;padding:4pt',
      if (look.size != null && look.size != base.size) 'font-size:${look.size}pt',
      if (look.bold) 'font-weight:700',
      if (look.italic) 'font-style:italic',
      if (look.color != null) 'color:#${look.color}',
    ].join(';');
    final tag = h > 0 ? 'h$h' : 'p', body = runs(p);
    return '<$tag${r == rtl ? '' : ' dir="${r ? 'rtl' : 'ltr'}"'} style="${q(css)}">${m == null ? '' : '<span style="display:inline-block;min-width:${(m.hang / 20).toStringAsFixed(1)}pt;text-indent:0">${e(m.text)}</span>'}${body.isEmpty ? '&nbsp;' : body}</$tag>\n';
  }

  for (final b in d.blocks) {
    switch (b) {
      case EPara():
        sb.write(para(b));
      case ETextBox():
        sb.write('<div style="width:${b.widthCm.toStringAsFixed(2)}cm;max-width:100%;margin:6pt auto;padding:6pt;border:1px solid #${b.border};background:#${b.fill}">${para(b.para)}</div>\n');
      case EImage():
        sb.write('<p style="text-align:${switch (b.align) { PAlign.start => 'start', PAlign.end => 'end', _ => 'center' }}">${image(b.png, b.widthCm, b.alt)}</p>\n');
      case EOpaque():
        for (final p in elems(b.xml, 'p')) {
          sb.write(para(WordDoc.readPara(p)));
        }
      case ETable():
        sb.write('<table dir="${b.rtl ? 'rtl' : 'ltr'}">\n');
        for (final (i, r) in b.rows.indexed) {
          sb.write('<tr>');
          for (final (c, cell) in r.indexed) {
            if (cell.vMerge == 'continue') continue;
            var span = 1;
            if (cell.vMerge == 'restart') {
              final g = gridStart(r, c);
              while (i + span < b.rows.length) {
                final n = cellAtGrid(b.rows[i + span], g);
                if (n == null || b.rows[i + span][n.$1].vMerge != 'continue') break;
                span++;
              }
            }
            sb.write('<td${cell.span > 1 ? ' colspan="${cell.span}"' : ''}${span > 1 ? ' rowspan="$span"' : ''}${cell.shade == null ? '' : ' style="background:#${cell.shade}"'}>${cell.paras.map(para).join()}</td>');
          }
          sb.write('</tr>\n');
        }
        sb.write('</table>\n');
    }
  }
  return '<!DOCTYPE html>\n<html lang="${rtl ? 'ar' : 'en'}" dir="${rtl ? 'rtl' : 'ltr'}"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>${e(title)}</title><style>'
      "body{font-family:'${(base.font ?? 'Arial').replaceAll("'", '')}',Arial,Tahoma,sans-serif;font-size:${base.size ?? 12}pt;max-width:${((d.pageWidthTw - d.marginsTw.$1 - d.marginsTw.$2) / 20).round()}pt;margin:24pt auto;padding:0 12pt}"
      'table{border-collapse:collapse;width:100%;margin:6pt 0}td{border:1px solid #777;padding:3pt 5pt;vertical-align:top}td p{margin:0!important}h1,h2,h3,h4,h5,h6{font-weight:inherit}'
      '</style></head><body>\n$sb</body></html>\n';
}

/// RTF: يفتح في وورد القديم ووورد باد وأغلب البرامج.
Uint8List wordToRtf(WordDoc d) {
  final fonts = <String>[d.styleLook(null).font ?? 'Arial'], colors = <String>['000000'];
  int font(String f) => fonts.contains(f) ? fonts.indexOf(f) : (fonts..add(f)).length - 1;
  int color(String c) => (colors.contains(c) ? colors.indexOf(c) : (colors..add(c)).length - 1) + 1;
  String t(String s) {
    final b = StringBuffer();
    for (final u in s.codeUnits) {
      b.write(u == 0x2028 ? r'\line ' : (u == 9 ? r'\tab ' : (u == 0x5C || u == 0x7B || u == 0x7D ? '\\${String.fromCharCode(u)}' : (u < 128 ? String.fromCharCode(u) : '\\u${u > 32767 ? u - 65536 : u}?'))));
    }
    return '$b';
  }

  final marks = d.markers(), body = StringBuffer();
  String image(Uint8List b, double cm) {
    final im = img.decodeImage(b);
    if (im == null) return '';
    final data = b[0] == 0xFF || b[0] == 0x89 ? b : img.encodePng(im);
    final w = (cm * 567).round(), h = (w * im.height / im.width).round();
    return '{\\pict\\${data[0] == 0xFF ? 'jpegblip' : 'pngblip'}\\picw${im.width}\\pich${im.height}\\picwgoal$w\\pichgoal$h\n${[for (final x in data) x.toRadixString(16).padLeft(2, '0')].join()}}';
  }

  String para(EPara p, {bool cell = false}) {
    final look = d.styleLook(p.p.styleId), pl = d.paraLook(p.p.styleId), m = marks[p], r = _rtl(p, d), align = p.p.align ?? pl.p.align;
    final sb = StringBuffer('\\pard${cell ? '\\intbl' : ''}${r ? '\\rtlpar' : '\\ltrpar'}');
    // في RTF: ql يسار وqr يمين فعلياً
    sb.write(switch (align) { PAlign.center => r'\qc', PAlign.justify => r'\qj', PAlign.end => r ? r'\ql' : r'\qr', _ => r ? r'\qr' : r'\ql' });
    final start = m == null ? p.p.indStart : (p.p.indStart == 0 ? m.start : p.p.indStart), first = m == null ? p.p.firstLine : -m.hang;
    sb.write('${r ? '\\ri' : '\\li'}$start${r ? '\\li' : '\\ri'}${p.p.indEnd}\\fi$first\\sb${((p.p.before ?? pl.p.before ?? 0) * 20).round()}\\sa${((p.p.after ?? pl.p.after ?? 0) * 20).round()}');
    if (p.p.line ?? pl.p.line case final l?) sb.write('\\sl${(l * 240).round()}\\slmult1');
    if (p.p.pageBefore) sb.write(r'\pagebb');
    sb.write(' ');
    if (m != null) sb.write('${t(m.text)}\\tab ');
    for (final s in p.segs) {
      if (s.obj != null) {
        final im = d.imageOf(s.obj!), l = WordDoc.objLabel(s.obj!);
        sb.write(im != null ? image(im.$1, im.$2) : (l == 'فاصل صفحة' ? r'\page ' : t(_plainObj(s.obj!))));
        continue;
      }
      if (s.text.isEmpty) continue;
      final l = _look(s.style, look), ar = isRtlText(s.text), hp = ((l.size ?? 12) * 2).round(), f = font(l.font ?? fonts.first);
      sb.write('{${ar ? '\\rtlch\\af$f\\afs$hp${l.b ? r'\ab' : ''}${l.i ? r'\ai' : ''}' : '\\ltrch'}\\f$f\\fs$hp${l.b ? r'\b' : ''}${l.i ? r'\i' : ''}${l.u ? r'\ul' : ''}${l.s ? r'\strike' : ''}'
          '${l.color == null ? '' : '\\cf${color(l.color!)}'}${l.back == null ? '' : '\\chshdng0\\chcbpat${color(l.back!)}\\cb${color(l.back!)}'}${l.script == 'superscript' ? r'\super' : (l.script == 'subscript' ? r'\sub' : '')} ${t(s.text)}}');
    }
    return '$sb';
  }

  final textW = d.pageWidthTw - d.marginsTw.$1 - d.marginsTw.$2;
  for (final b in d.blocks) {
    switch (b) {
      case EPara():
        body.write('${para(b)}\\par\n');
      case ETextBox():
        body.write('\\pard\\brdrt\\brdrs\\brdrb\\brdrs\\brdrl\\brdrs\\brdrr\\brdrs ${para(b.para).substring(5)}\\par\n');
      case EImage():
        body.write('\\pard${switch (b.align) { PAlign.center || PAlign.justify => r'\qc', PAlign.start => d.rtlDefault ? r'\qr' : r'\ql', _ => d.rtlDefault ? r'\ql' : r'\qr' }} ${image(b.png, b.widthCm)}\\par\n');
      case EOpaque():
        for (final p in elems(b.xml, 'p')) {
          body.write('${para(WordDoc.readPara(p))}\\par\n');
        }
      case ETable():
        final n = b.cols, sum = b.widths.fold(0, (a, x) => a + x), w = b.widths.length == n && sum > 0 ? [for (final x in b.widths) x * math.min(textW, sum) / sum] : List.filled(n, textW / math.max(1, n));
        for (final r in b.rows) {
          body.write('\\trowd${b.rtl ? r'\rtlrow' : r'\ltrrow'}\\trgaph100');
          var g = 0;
          for (final c in r) {
            g += c.span;
            body.write('${c.vMerge == 'restart' ? r'\clvmgf' : (c.vMerge == 'continue' ? r'\clvmrg' : '')}\\clbrdrt\\brdrs\\brdrw10\\clbrdrl\\brdrs\\brdrw10\\clbrdrb\\brdrs\\brdrw10\\clbrdrr\\brdrs\\brdrw10${c.shade == null ? '' : '\\clcbpat${color(c.shade!)}'}\\cellx${w.take(g).fold(0.0, (a, x) => a + x).round()}');
          }
          body.write('\n');
          for (final c in r) {
            body.write('${c.paras.map((p) => para(p, cell: true)).join('\\par\n')}\\cell\n');
          }
          body.write('\\row\n');
        }
        body.write('\\pard\n');
    }
  }
  final (ml, mr) = d.marginsTw;
  final head = '{\\rtf1\\ansi\\ansicpg1256\\deff0\\uc1{\\fonttbl${[for (final (i, f) in fonts.indexed) '{\\f$i\\fnil\\fcharset178 ${t(f)};}'].join()}}'
      '{\\colortbl;${[for (final c in colors) '\\red${int.parse(c.substring(0, 2), radix: 16)}\\green${int.parse(c.substring(2, 4), radix: 16)}\\blue${int.parse(c.substring(4, 6), radix: 16)};'].join()}}'
      '\\paperw${d.pageWidthTw}\\paperh16838\\margl$ml\\margr$mr\\margt1134\\margb1134\n';
  return Uint8List.fromList(latin1.encode('$head$body}'));
}

/// قالب وورد (dotx): نفس الملف بنوع قالب.
Uint8List wordToTemplate(Uint8List docx, {bool template = true}) {
  final p = DocxPkg(docx);
  for (final e in p.xml('[Content_Types].xml')!.rootElement.childElements) {
    if (e.getAttribute('PartName') == '/word/document.xml') e.setAttribute('ContentType', 'application/vnd.openxmlformats-officedocument.wordprocessingml.${template ? 'template' : 'document'}.main+xml');
  }
  return p.save();
}

/// رسم بياني من جدول [rows] (الصف الأول عناوين، والعمود الأول تسميات): فقرة فيها الرسم، وبياناته ملف إكسل داخله
/// فيبقى قابلاً للتعديل في وورد.
XmlElement chartPara(DocxPkg pkg, ChartKind kind, List<List<String>> rows, String title, {double widthCm = 15, double heightCm = 8}) {
  final path = chartXml(pkg, 'word', kind, rows, title);
  final rid = pkg.addRel('word/document.xml', 'http://schemas.openxmlformats.org/officeDocument/2006/relationships/chart', 'charts/${path.split('/').last}');
  var id = 1;
  for (final e in elems(pkg.document, 'docPr')) {
    id = math.max(id, (int.tryParse(e.getAttribute('id') ?? '') ?? 0) + 1);
  }
  final cx = (widthCm * 360000).round(), cy = (heightCm * 360000).round();
  return WordDoc.parseEl('<w:p><w:pPr><w:jc w:val="center"/></w:pPr><w:r><w:drawing><wp:inline distT="0" distB="0" distL="0" distR="0"><wp:extent cx="$cx" cy="$cy"/><wp:docPr id="$id" name="رسم بياني $id"/><wp:cNvGraphicFramePr/>'
      '<a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/chart"><c:chart xmlns:c="http://schemas.openxmlformats.org/drawingml/2006/chart" r:id="$rid"/></a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>');
}

/// ينشئ جزء الرسم البياني في [root] (word أو ppt) مع ملف بياناته، ويرجع مساره.
String chartXml(OpcPkg pkg, String root, ChartKind kind, List<List<String>> rows, String title) {
  if (rows.length < 2 || rows.first.length < 2) throw const FormatException('الرسم يحتاج صف عناوين وعموداً للتسميات وعموداً واحداً على الأقل للأرقام');
  final cells = [
    for (final (r, row) in rows.indexed) [for (final (c, v) in row.indexed) r == 0 || c == 0 ? v : v.replaceAll(RegExp(r'[,٬\s]'), '')],
  ];
  if (![for (final r in cells.skip(1)) ...r.skip(1)].any((v) => double.tryParse(v) != null)) throw const FormatException('لا توجد أرقام للرسم في الجدول');
  // ملف البيانات بأرقام حقيقية حتى لو كان عرض الأرقام عربياً
  final digits = OutputStyle.arabicDigits;
  OutputStyle.arabicDigits = false;
  try {
    return _chartXml(pkg, root, kind, cells, title);
  } finally {
    OutputStyle.arabicDigits = digits;
  }
}

String _chartXml(OpcPkg pkg, String base, ChartKind kind, List<List<String>> cells, String title) {
  final book = addChart(buildXlsx([('بيانات', cells)], boldHeader: true), 0, kind, 0, [for (var c = 1; c < cells.first.length; c++) c], title: title, rows: (0, cells.length - 1));
  final x = XlsxPkg(book), root = x.xml('xl/charts/chart1.xml')!.rootElement.copy();
  // ألوان صريحة: مستند بلا سمة ألوان يرسم الأعمدة بلا لون في بعض البرامج
  const colors = ['4472C4', 'ED7D31', 'A5A5A5', 'FFC000', '5B9BD5', '70AD47', '264478', '9E480E', '636363', '997300'];
  const nsA = 'http://schemas.openxmlformats.org/drawingml/2006/main', nsC = 'http://schemas.openxmlformats.org/drawingml/2006/chart';
  XmlElement piece(String xml) => XmlDocument.parse('<x xmlns:a="$nsA" xmlns:c="$nsC">$xml</x>').rootElement.childElements.first.copy();
  final round = kind == ChartKind.pie || kind == ChartKind.doughnut;
  for (final (i, ser) in elems(root, 'ser').toList().indexed) {
    final at = ser.children.indexOf(child(ser, 'tx')!) + 1;
    String fill(int k) => '<a:solidFill><a:srgbClr val="${colors[k % colors.length]}"/></a:solidFill>';
    if (round) {
      ser.children.insertAll(at, [for (var k = 0; k < cells.length - 1; k++) piece('<c:dPt><c:idx val="$k"/><c:bubble3D val="0"/><c:spPr>${fill(k)}<a:ln w="19050"><a:solidFill><a:srgbClr val="FFFFFF"/></a:solidFill></a:ln></c:spPr></c:dPt>')]);
    } else {
      ser.children.insert(at, piece('<c:spPr>${kind == ChartKind.line ? '<a:ln w="28575" cap="rnd">${fill(i)}<a:round/></a:ln>' : fill(i)}</c:spPr>'));
    }
  }
  // ملف البيانات بلا الرسم نفسه: يفتحه وورد عند «تعديل البيانات»
  final data = pkg.freeName('$base/embeddings', 'nexa_chart', 'xlsx'), path = pkg.freeName('$base/charts', 'chart', 'xml');
  pkg.parts[data] = buildXlsx([('بيانات', cells)], boldHeader: true);
  pkg.ensureDefault('xlsx', 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
  pkg.parts[path] = Uint8List(0);
  pkg.setXml(path, XmlDocument([XmlDeclaration([XmlAttribute(XmlName('version'), '1.0'), XmlAttribute(XmlName('encoding'), 'UTF-8'), XmlAttribute(XmlName('standalone'), 'yes')]), root]));
  pkg.ensureOverride(path, 'application/vnd.openxmlformats-officedocument.drawingml.chart+xml');
  final did = pkg.addRel(path, 'http://schemas.openxmlformats.org/officeDocument/2006/relationships/package', '../embeddings/${data.split('/').last}');
  // خط الرسم في الشريحة أكبر: تُقرأ من بعيد
  if (base == 'ppt') root.children.add(piece('<c:txPr><a:bodyPr/><a:lstStyle/><a:p><a:pPr><a:defRPr sz="1400"/></a:pPr><a:endParaRPr lang="ar-IQ"/></a:p></c:txPr>'));
  root.children.add(XmlElement(XmlName.fromString('c:externalData'), [XmlAttribute(XmlName.fromString('r:id'), did)], [XmlElement(XmlName.fromString('c:autoUpdate'), [XmlAttribute(XmlName('val'), '0')])]));
  return path;
}
