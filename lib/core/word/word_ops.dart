import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:xml/xml.dart';

import 'docx_model.dart';
import 'docx_pkg.dart';
import 'word_compare.dart' show lcsPairs;

/// أوامر وورد على المستند كله: إعداد الصفحة والأقسام والأعمدة، الرأس والتذييل، العلامة المائية، لون الصفحة، السمات،
/// الحواشي، التعليقات، الفهرس، التعديلات المتعقّبة، الحماية، الخصائص، وتنسيق الجداول.

XmlElement _el(String xml) => WordDoc.parseEl(xml);
double _cm(String? tw, double or) => tw == null ? or : (double.tryParse(tw) ?? or * 567) / 567;
String _tw(double cm) => '${(cm * 567).round()}';

/// يضيف جزءاً جديداً للملف مع نوعه وعلاقته، ويرجع معرّف العلاقة.
String _addPart(DocxPkg pkg, String path, String xml, String type, String rel) {
  pkg.parts[path] = Uint8List(0);
  pkg.setXml(path, XmlDocument.parse('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>$xml'));
  pkg.ensureOverride(path, 'application/vnd.openxmlformats-officedocument.wordprocessingml.$type+xml');
  return pkg.addRel('word/document.xml', 'http://schemas.openxmlformats.org/officeDocument/2006/relationships/$rel', path.substring('word/'.length));
}

const _ns = 'xmlns:w="${DocxPkg.nsW}" xmlns:r="${DocxPkg.nsR}"';

void _declare(XmlElement root, String prefix, String uri) {
  if (root.getAttribute('xmlns:$prefix') == null) root.attributes.add(XmlAttribute(XmlName.fromString('xmlns:$prefix'), uri));
}

// ───────────── الأقسام وإعداد الصفحة ─────────────

/// قسم الكتلة رقم [block] في جسم المستند (يُنشأ القسم الأخير إن لم يوجد).
XmlElement sectionOf(DocxPkg pkg, int block) {
  final kids = pkg.body.childElements.toList();
  for (var i = math.max(0, block); i < kids.length; i++) {
    if (kids[i].localName == 'sectPr') return kids[i];
    final pr = kids[i].localName == 'p' ? child(kids[i], 'pPr') : null, s = pr == null ? null : child(pr, 'sectPr');
    if (s != null) return s;
  }
  final last = child(pkg.body, 'sectPr');
  if (last != null) return last;
  final s = _el('<w:sectPr><w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="1440" w:right="1440" w:bottom="1440" w:left="1440" w:header="709" w:footer="709" w:gutter="0"/></w:sectPr>');
  pkg.body.children.add(s);
  return s;
}

List<XmlElement> allSections(DocxPkg pkg) {
  sectionOf(pkg, 1 << 30);
  return elems(pkg.body, 'sectPr').toList();
}

/// إعداد صفحة قسم: المقاسات بالسنتيمتر.
class PageSetup {
  const PageSetup({this.width = 21, this.height = 29.7, this.top = 2.54, this.bottom = 2.54, this.left = 2.54, this.right = 2.54, this.header = 1.25, this.footer = 1.25, this.gutter = 0, this.columns = 1, this.gap = 1.25, this.line = false, this.vAlign = 'top', this.firstDiffers = false});
  final double width, height, top, bottom, left, right, header, footer, gutter, gap;
  final int columns;
  final bool line, firstDiffers;
  final String vAlign;
  bool get landscape => width > height;

  PageSetup copyWith({double? width, double? height, double? top, double? bottom, double? left, double? right, double? header, double? footer, double? gutter, int? columns, double? gap, bool? line, String? vAlign, bool? firstDiffers}) => PageSetup(
        width: width ?? this.width,
        height: height ?? this.height,
        top: top ?? this.top,
        bottom: bottom ?? this.bottom,
        left: left ?? this.left,
        right: right ?? this.right,
        header: header ?? this.header,
        footer: footer ?? this.footer,
        gutter: gutter ?? this.gutter,
        columns: columns ?? this.columns,
        gap: gap ?? this.gap,
        line: line ?? this.line,
        vAlign: vAlign ?? this.vAlign,
        firstDiffers: firstDiffers ?? this.firstDiffers,
      );

  static PageSetup of(XmlElement s) {
    final z = child(s, 'pgSz'), m = child(s, 'pgMar'), c = child(s, 'cols'), v = child(s, 'vAlign'), t = child(s, 'titlePg');
    String? a(XmlElement? e, String k) => e == null ? null : wAttr(e, k);
    const d = PageSetup();
    return PageSetup(
      width: _cm(a(z, 'w'), d.width),
      height: _cm(a(z, 'h'), d.height),
      top: _cm(a(m, 'top'), d.top).abs(),
      bottom: _cm(a(m, 'bottom'), d.bottom).abs(),
      left: _cm(a(m, 'left') ?? a(m, 'start'), d.left),
      right: _cm(a(m, 'right') ?? a(m, 'end'), d.right),
      header: _cm(a(m, 'header'), d.header),
      footer: _cm(a(m, 'footer'), d.footer),
      gutter: _cm(a(m, 'gutter'), 0),
      columns: int.tryParse(a(c, 'num') ?? '') ?? 1,
      gap: _cm(a(c, 'space'), d.gap),
      line: a(c, 'sep') == '1' || a(c, 'sep') == 'true',
      vAlign: a(v, 'val') ?? 'top',
      firstDiffers: t != null && toggle(t),
    );
  }

  void write(XmlElement s) {
    if (width - left - right - gutter < 2 || height - top - bottom < 2) throw const FormatException('الهوامش أكبر من الصفحة. صغّرها أو كبّر حجم الورق');
    putOrdered(s, _el('<w:pgSz w:w="${_tw(width)}" w:h="${_tw(height)}"${landscape ? ' w:orient="landscape"' : ''}/>'), sectPrOrder);
    putOrdered(s, _el('<w:pgMar w:top="${_tw(top)}" w:right="${_tw(right)}" w:bottom="${_tw(bottom)}" w:left="${_tw(left)}" w:header="${_tw(header)}" w:footer="${_tw(footer)}" w:gutter="${_tw(gutter)}"/>'), sectPrOrder);
    putOrdered(s, _el('<w:cols${columns > 1 ? ' w:num="$columns"' : ''} w:space="${_tw(gap)}"${line ? ' w:sep="1"' : ''}/>'), sectPrOrder);
    s.children.removeWhere((e) => e is XmlElement && (e.localName == 'vAlign' || e.localName == 'titlePg'));
    if (vAlign != 'top') putOrdered(s, _el('<w:vAlign w:val="$vAlign"/>'), sectPrOrder);
    if (firstDiffers) putOrdered(s, _el('<w:titlePg/>'), sectPrOrder);
  }
}

bool toggle(XmlElement e) => !const {'0', 'false', 'off', 'none'}.contains(wAttr(e, 'val'));

/// قسم جديد بعد الكتلة [block]: 'nextPage' صفحة تالية، 'continuous' متصل، 'evenPage'، 'oddPage'. القسم الجديد يأخذ إعداد القديم.
void insertSection(DocxPkg pkg, int block, String type) {
  final cur = sectionOf(pkg, block + 1);
  final p = _el('<w:p><w:pPr/></w:p>');
  child(p, 'pPr')!.children.add(cur.copy());
  final kids = pkg.body.childElements.toList();
  final at = kids.isEmpty ? 0 : pkg.body.children.indexOf(kids[block.clamp(0, kids.length - 1)]) + 1;
  pkg.body.children.insert(at, p);
  cur.children.removeWhere((e) => e is XmlElement && (e.localName == 'type' || e.localName == 'pgNumType'));
  putOrdered(cur, _el('<w:type w:val="$type"/>'), sectPrOrder);
}

/// أعمدة لجزء محدد من المستند فقط (الكتل من [a] إلى [b]): قسم متصل قبله وبعده.
void columnsFor(DocxPkg pkg, int a, int b, int n, double gap, bool line) {
  final kids = pkg.body.childElements.where((e) => e.localName != 'sectPr').length;
  if (b < kids - 1) insertSection(pkg, b, 'continuous');
  if (a > 0) insertSection(pkg, a - 1, 'continuous');
  final s = sectionOf(pkg, a > 0 ? a + 1 : a);
  PageSetup.of(s).copyWith(columns: n, gap: gap, line: line).write(s);
}

/// ترقيم الصفحات: يبدأ من [start]، وصيغته.
void pageNumbering(XmlElement s, {int? start, String fmt = 'decimal'}) {
  s.children.removeWhere((e) => e is XmlElement && e.localName == 'pgNumType');
  if (start == null && fmt == 'decimal') return;
  putOrdered(s, _el('<w:pgNumType${fmt == 'decimal' ? '' : ' w:fmt="$fmt"'}${start == null ? '' : ' w:start="$start"'}/>'), sectPrOrder);
}

void lineNumbers(XmlElement s, int every) {
  s.children.removeWhere((e) => e is XmlElement && e.localName == 'lnNumType');
  if (every > 0) putOrdered(s, _el('<w:lnNumType w:countBy="$every" w:restart="newPage"/>'), sectPrOrder);
}

// ───────────── الرأس والتذييل ─────────────

String _fieldRun(String instr, String rPr) => '<w:r>$rPr<w:fldChar w:fldCharType="begin"/></w:r><w:r>$rPr<w:instrText xml:space="preserve"> $instr </w:instrText></w:r><w:r>$rPr<w:fldChar w:fldCharType="separate"/></w:r><w:r>$rPr<w:t>1</w:t></w:r><w:r>$rPr<w:fldChar w:fldCharType="end"/></w:r>';

/// رأس أو تذييل بثلاثة مواضع (البداية، الوسط، النهاية). يقبل {n} رقم الصفحة، {total} عددها، {date} التاريخ.
class HeadFoot {
  const HeadFoot({this.start = '', this.center = '', this.end = '', this.size = 10, this.bold = false, this.color, this.line = false});
  final String start, center, end;
  final double size;
  final bool bold, line;
  final String? color;
  bool get isEmpty => start.trim().isEmpty && center.trim().isEmpty && end.trim().isEmpty;
}

String _hfPara(HeadFoot h, bool head, bool rtl, double textCm) {
  final hp = (h.size * 2).round();
  String pr(bool ar) => '<w:rPr>${h.bold ? '<w:b/><w:bCs/>' : ''}${h.color == null ? '' : '<w:color w:val="${h.color}"/>'}<w:sz w:val="$hp"/><w:szCs w:val="$hp"/>${ar ? '<w:rtl/>' : ''}</w:rPr>';
  String runs(String t) => [
        for (final m in RegExp(r'\{n\}|\{total\}|\{date\}|[^{]+|\{').allMatches(t))
          switch (m[0]) {
            '{n}' => _fieldRun('PAGE', pr(false)),
            '{total}' => _fieldRun('NUMPAGES', pr(false)),
            '{date}' => '<w:r>${pr(false)}<w:t>${dateText(DateTime.now())}</w:t></w:r>',
            _ => '<w:r>${pr(isRtlText(m[0]!))}<w:t xml:space="preserve">${xmlEsc(m[0]!)}</w:t></w:r>',
          }
      ].join();
  final only = h.start.isEmpty && h.end.isEmpty, onlyStart = h.center.isEmpty && h.end.isEmpty;
  final w = (textCm * 567).round();
  final bd = h.line ? '<w:pBdr><w:${head ? 'bottom' : 'top'} w:val="single" w:sz="6" w:space="4" w:color="${h.color ?? '7F7F7F'}"/></w:pBdr>' : '';
  final tabs = only || onlyStart ? '' : '<w:tabs><w:tab w:val="center" w:pos="${w ~/ 2}"/><w:tab w:val="right" w:pos="$w"/></w:tabs>';
  final body = only ? runs(h.center) : (onlyStart ? runs(h.start) : '${runs(h.start)}<w:r><w:tab/></w:r>${runs(h.center)}<w:r><w:tab/></w:r>${runs(h.end)}');
  return '<w:p><w:pPr>$bd$tabs${rtl ? '<w:bidi/>' : ''}${only && !h.isEmpty ? '<w:jc w:val="center"/>' : ''}</w:pPr>$body</w:p>';
}

String dateText(DateTime d) => '${d.year}/${d.month.toString().padLeft(2, '0')}/${d.day.toString().padLeft(2, '0')}';

/// يكتب الرأس والتذييل لكل الأقسام ([skipFirst] بلا رأس في الصفحة الأولى). null = يبقى كما هو، وفارغ = يُحذف.
void setHeadFoot(DocxPkg pkg, {HeadFoot? header, HeadFoot? footer, bool? skipFirst, required bool rtl}) {
  final sects = allSections(pkg);
  _declare(pkg.document.rootElement, 'r', DocxPkg.nsR);
  for (final (h, kind) in [(header, 'header'), (footer, 'footer')]) {
    if (h == null) continue;
    final mark = kind == 'header' ? _watermarkRuns(pkg) : const <XmlElement>[];
    String? id;
    if (!h.isEmpty || mark.isNotEmpty) {
      final ps = PageSetup.of(sects.last);
      id = _addPart(pkg, pkg.freeName('word', kind, 'xml'), '<w:${kind == 'header' ? 'hdr' : 'ftr'} $_ns xmlns:v="urn:schemas-microsoft-com:vml" xmlns:o="urn:schemas-microsoft-com:office:office">${_hfPara(h, kind == 'header', rtl, ps.width - ps.left - ps.right)}</w:${kind == 'header' ? 'hdr' : 'ftr'}>', kind, kind);
      if (mark.isNotEmpty) {
        final part = pkg.parts.keys.lastWhere((k) => k.startsWith('word/$kind') && pkg.relMap('word/document.xml')[id]!.$2 == k.substring(5));
        elems(pkg.xml(part)!, 'p').first.children.addAll([for (final m in mark) m.copy()]);
      }
    }
    for (final s in sects) {
      s.children.removeWhere((c) => c is XmlElement && c.localName == '${kind}Reference' && (wAttr(c, 'type') ?? 'default') == 'default');
      if (id != null) s.children.insert(0, _el('<w:${kind}Reference w:type="default" r:id="$id"/>'));
    }
  }
  if (skipFirst != null) {
    for (final s in sects) {
      PageSetup.of(s).copyWith(firstDiffers: skipFirst).write(s);
    }
  }
}

/// نص الرأس أو التذييل الحالي بمواضعه الثلاثة (للتعديل).
HeadFoot readHeadFoot(DocxPkg pkg, bool head) {
  final sects = elems(pkg.body, 'sectPr').toList();
  if (sects.isEmpty) return const HeadFoot();
  final kind = head ? 'headerReference' : 'footerReference';
  final ref = sects.reversed.expand((s) => s.childElements).where((e) => e.localName == kind && (wAttr(e, 'type') ?? 'default') == 'default').firstOrNull;
  final id = ref?.attributes.where((a) => a.name.local == 'id').firstOrNull?.value, r = id == null ? null : pkg.relMap('word/document.xml')[id];
  final d = r == null || !pkg.has('word/${r.$2}') ? null : pkg.xml('word/${r.$2}')!.rootElement;
  if (d == null) return const HeadFoot();
  final spots = <StringBuffer>[StringBuffer()];
  double size = 10;
  var bold = false, line = false, center = false;
  String? color, instr;
  var shown = true;
  for (final p in elems(d, 'p')) {
    if (paraText(p).trim().isEmpty && elems(p, 'instrText').isEmpty && elems(p, 'fldSimple').isEmpty) continue;
    final jc = elems(p, 'jc').firstOrNull;
    if (jc != null && wAttr(jc, 'val') == 'center') center = true;
    if (elems(p, 'pBdr').isNotEmpty) line = true;
    for (final e in p.descendants.whereType<XmlElement>()) {
      switch (e.localName) {
        case 'fldSimple':
          final n = (wAttr(e, 'instr') ?? '').trim();
          if (n.startsWith('PAGE')) spots.last.write('{n}');
          if (n.startsWith('NUMPAGES')) spots.last.write('{total}');
        case 'fldChar':
          final t = wAttr(e, 'fldCharType');
          if (t == 'begin') {
            shown = false;
            instr = '';
          } else if (t == 'separate' || t == 'end') {
            final n = (instr ?? '').trim();
            if (instr != null) spots.last.write(n.startsWith('NUMPAGES') ? '{total}' : (n.startsWith('PAGE') ? '{n}' : ''));
            shown = t == 'end' || !(n.startsWith('NUMPAGES') || n.startsWith('PAGE'));
            instr = null;
          }
        case 'instrText':
          instr = '${instr ?? ''}${e.innerText}';
        case 'tab' when e.parentElement?.localName == 'r':
          spots.add(StringBuffer());
        case 't':
          if (shown && e.parentElement?.parentElement?.localName != 'fldSimple') spots.last.write(e.innerText);
        case 'sz' when e.parentElement?.localName == 'rPr':
          size = (double.tryParse(wAttr(e, 'val') ?? '') ?? 20) / 2;
        case 'b':
          bold = toggle(e);
        case 'color':
          final c = wAttr(e, 'val');
          if (c != null && c != 'auto') color = c;
      }
    }
    break;
  }
  final t = [for (final s in spots) '$s'.trim()];
  if (t.length == 1) return HeadFoot(start: center ? '' : t[0], center: center ? t[0] : '', size: size, bold: bold, color: color, line: line);
  return HeadFoot(start: t[0], center: t.length > 2 ? t[1] : '', end: t.length > 2 ? t.sublist(2).join(' ') : t[1], size: size, bold: bold, color: color, line: line);
}

// ───────────── العلامة المائية ولون الصفحة ─────────────

List<XmlElement> _watermarkRuns(DocxPkg pkg) => [
      for (final k in pkg.parts.keys.where((k) => RegExp(r'^word/header\d*\.xml$').hasMatch(k)).take(1))
        for (final r in elems(pkg.xml(k)!, 'r').where((r) => elems(r, 'textpath').isNotEmpty)) r,
    ];

String? watermarkText(DocxPkg pkg) {
  for (final k in pkg.parts.keys.where((k) => RegExp(r'^word/header\d*\.xml$').hasMatch(k))) {
    for (final e in elems(pkg.xml(k)!, 'textpath')) {
      // تعريف الشكل (shapetype) فيه textpath بلا نص
      if (e.getAttribute('string') case final t?) return t;
    }
  }
  return null;
}

/// علامة مائية نصية خلف كل الصفحات. نص فارغ = إزالتها.
void setWatermark(DocxPkg pkg, String text, {String color = 'C0C0C0', bool diagonal = true}) {
  final heads = [for (final k in pkg.parts.keys) if (RegExp(r'^word/header\d*\.xml$').hasMatch(k)) k];
  for (final k in heads) {
    for (final r in elems(pkg.xml(k)!, 'r').where((r) => elems(r, 'textpath').isNotEmpty).toList()) {
      r.parent?.children.remove(r);
    }
  }
  if (text.trim().isEmpty) return;
  final sects = allSections(pkg), ps = PageSetup.of(sects.last);
  _declare(pkg.document.rootElement, 'r', DocxPkg.nsR);
  // كل نوع رأس مستعمل (عادي، أول صفحة، زوجي) يحتاج العلامة، والقسم الأول بلا رأس يُنشأ له واحد
  for (final (i, s) in sects.indexed) {
    for (final t in ['default', if (PageSetup.of(s).firstDiffers) 'first']) {
      if (i > 0 || s.childElements.any((e) => e.localName == 'headerReference' && (wAttr(e, 'type') ?? 'default') == t)) continue;
      final id = _addPart(pkg, pkg.freeName('word', 'header', 'xml'), '<w:hdr $_ns><w:p/></w:hdr>', 'header', 'header');
      s.children.insert(0, _el('<w:headerReference w:type="$t" r:id="$id"/>'));
    }
  }
  final room = math.min(ps.width - ps.left - ps.right, 16.0) * 28.35;
  final w = (diagonal ? room * 1.05 : room).toStringAsFixed(1);
  final n = math.max(3, text.trim().length);
  final h = math.min(room / n * 2.1, 170).toStringAsFixed(1);
  var id = 2049;
  for (final k in [for (final k in pkg.parts.keys) if (RegExp(r'^word/header\d*\.xml$').hasMatch(k)) k]) {
    final root = pkg.xml(k)!.rootElement;
    _declare(root, 'v', 'urn:schemas-microsoft-com:vml');
    _declare(root, 'o', 'urn:schemas-microsoft-com:office:office');
    _declare(root, 'w', DocxPkg.nsW);
    var p = elems(root, 'p').firstOrNull;
    if (p == null) root.children.add(p = _el('<w:p/>'));
    p.children.add(_el('<w:r><w:rPr><w:noProof/></w:rPr><w:pict><v:shapetype id="_x0000_t136" coordsize="21600,21600" o:spt="136" adj="10800" path="m@7,l@8,m@5,21600l@6,21600e"><v:formulas><v:f eqn="sum #0 0 10800"/><v:f eqn="prod #0 2 1"/><v:f eqn="sum 21600 0 @1"/><v:f eqn="sum 0 0 @2"/><v:f eqn="sum 21600 0 @3"/><v:f eqn="if @0 @3 0"/><v:f eqn="if @0 21600 @1"/><v:f eqn="if @0 0 @2"/><v:f eqn="if @0 @4 21600"/></v:formulas><v:path textpathok="t" o:connecttype="rect"/><v:textpath on="t" fitshape="t"/></v:shapetype>'
        '<v:shape id="PowerPlusWaterMarkObject$id" o:spid="_x0000_s${id++}" type="#_x0000_t136" style="position:absolute;margin-left:0;margin-top:0;width:${w}pt;height:${h}pt;${diagonal ? 'rotation:315;' : ''}z-index:-251658752;mso-position-horizontal:center;mso-position-horizontal-relative:margin;mso-position-vertical:center;mso-position-vertical-relative:margin" o:allowincell="f" fillcolor="#$color" stroked="f">'
        '<v:fill opacity=".5"/><v:textpath style="font-family:&quot;Arial&quot;;font-size:1pt" string="${xmlEsc(text.trim())}"/></v:shape></w:pict></w:r>'));
  }
}

String? pageColorOf(DocxPkg pkg) {
  final b = child(pkg.document.rootElement, 'background');
  final c = b == null ? null : wAttr(b, 'color');
  return c == null || c == 'auto' ? null : c.toUpperCase();
}

void setPageColor(DocxPkg pkg, String? hex) {
  final root = pkg.document.rootElement;
  root.children.removeWhere((e) => e is XmlElement && e.localName == 'background');
  if (hex != null) root.children.insert(0, _el('<w:background w:color="$hex"/>'));
  _setting(pkg, 'displayBackgroundShape', hex == null ? null : const {});
}

const _settingsOrder = [
  'writeProtection', 'view', 'zoom', 'removePersonalInformation', 'removeDateAndTime', 'doNotDisplayPageBoundaries', 'displayBackgroundShape', 'printPostScriptOverText', //
  'printFractionalCharacterWidth', 'printFormsData', 'embedTrueTypeFonts', 'embedSystemFonts', 'saveSubsetFonts', 'saveFormsData', 'mirrorMargins', 'alignBordersAndEdges', //
  'bordersDoNotSurroundHeader', 'bordersDoNotSurroundFooter', 'gutterAtTop', 'hideSpellingErrors', 'hideGrammaticalErrors', 'activeWritingStyle', 'proofState', 'formsDesign', //
  'attachedTemplate', 'linkStyles', 'stylePaneFormatFilter', 'stylePaneSortMethod', 'documentType', 'mailMerge', 'revisionView', 'trackRevisions', 'doNotTrackMoves', //
  'doNotTrackFormatting', 'documentProtection', 'autoFormatOverride', 'styleLockTheme', 'styleLockQFSet', 'defaultTabStop', 'autoHyphenation', 'evenAndOddHeaders', 'footnotePr', 'endnotePr', 'compat',
];

/// إعداد في settings.xml: null = حذفه.
void _setting(DocxPkg pkg, String name, Map<String, String>? attrs) {
  const path = 'word/settings.xml';
  if (!pkg.has(path)) {
    if (attrs == null) return;
    _addPart(pkg, path, '<w:settings $_ns/>', 'settings', 'settings');
  }
  final root = pkg.xml(path)!.rootElement;
  root.children.removeWhere((e) => e is XmlElement && e.localName == name);
  if (attrs == null) return;
  _declare(root, 'w', DocxPkg.nsW);
  putOrdered(root, _el('<w:$name${[for (final a in attrs.entries) ' w:${a.key}="${xmlEsc(a.value)}"'].join()}/>'), _settingsOrder);
}

bool _hasSetting(DocxPkg pkg, String name) {
  final e = pkg.has('word/settings.xml') ? child(pkg.xml('word/settings.xml')!.rootElement, name) : null;
  return e != null && toggle(e);
}

// ───────────── سمة المستند ─────────────

/// يغيّر خط المستند ولون عناوينه وحجم نصه وتباعده من الأنماط (النص الذي نُسّق يدوياً يبقى كما نُسّق).
void setDocTheme(DocxPkg pkg, {String? font, String? headingFont, String? headingColor, double? size, double? line, double? after}) {
  if (!pkg.has('word/styles.xml')) _addPart(pkg, 'word/styles.xml', '<w:styles $_ns/>', 'styles', 'styles');
  final root = pkg.xml('word/styles.xml')!.rootElement;
  _declare(root, 'w', DocxPkg.nsW);
  XmlElement sub(XmlElement p, String n, {int? at}) {
    final have = child(p, n);
    if (have != null) return have;
    final e = _el('<w:$n/>');
    at == null ? p.children.add(e) : p.children.insert(at, e);
    return e;
  }

  void fontOf(XmlElement rPr, String f) => putOrdered(rPr, _el('<w:rFonts w:ascii="${xmlEsc(f)}" w:hAnsi="${xmlEsc(f)}" w:cs="${xmlEsc(f)}"/>'), rPrOrder);
  final def = sub(root, 'docDefaults', at: 0), rd = sub(def, 'rPrDefault', at: 0), pd = sub(def, 'pPrDefault'), rPr = sub(rd, 'rPr'), pPr = sub(pd, 'pPr');
  if (font != null) fontOf(rPr, font);
  if (size != null) {
    putOrdered(rPr, _el('<w:sz w:val="${(size * 2).round()}"/>'), rPrOrder);
    putOrdered(rPr, _el('<w:szCs w:val="${(size * 2).round()}"/>'), rPrOrder);
  }
  void spacing(XmlElement pr) {
    final sp = child(pr, 'spacing')?.copy() ?? _el('<w:spacing/>');
    if (line != null) {
      setWAttr(sp, 'line', '${(line * 240).round()}');
      setWAttr(sp, 'lineRule', 'auto');
    }
    if (after != null) setWAttr(sp, 'after', '${(after * 20).round()}');
    putOrdered(pr, sp, pPrOrder);
  }

  if (line != null || after != null) spacing(pPr);
  for (final s in root.childElements.where((e) => e.localName == 'style' && wAttr(e, 'type') == 'paragraph')) {
    final id = wAttr(s, 'styleId') ?? '', normal = wAttr(s, 'default') == '1', head = WordDoc.headingLevel(id) > 0 || id == 'Title' || id == 'Subtitle';
    if (!normal && !head) continue;
    final r = child(s, 'rPr') ?? (head ? _styleRPr(s) : null);
    if (normal && r != null) {
      // إعداد «عادي» يغلب الافتراضي: يُحدَّث معه
      if (font != null) fontOf(r, font);
      if (size != null) {
        for (final k in ['sz', 'szCs']) {
          if (child(r, k) != null) putOrdered(r, _el('<w:$k w:val="${(size * 2).round()}"/>'), rPrOrder);
        }
      }
    }
    if (normal && child(s, 'pPr') != null && child(child(s, 'pPr')!, 'spacing') != null && (line != null || after != null)) spacing(child(s, 'pPr')!);
    if (head && r != null) {
      final hf = headingFont ?? font;
      if (hf != null) fontOf(r, hf);
      if (headingColor != null) putOrdered(r, _el('<w:color w:val="$headingColor"/>'), rPrOrder);
    }
  }
}

XmlElement _styleRPr(XmlElement s) {
  final r = _el('<w:rPr/>');
  final before = s.children.indexWhere((e) => e is XmlElement && const {'tblPr', 'trPr', 'tcPr', 'tblStylePr'}.contains(e.localName));
  before < 0 ? s.children.add(r) : s.children.insert(before, r);
  return r;
}

/// يغيّر تعريف نمط ليأخذ شكل [look] و[p]: كل الفقرات التي تستعمله تتغير معه.
void updateStyle(DocxPkg pkg, String id, RStyle look, PStyle p) {
  final s = pkg.xml('word/styles.xml')?.rootElement.childElements.where((e) => e.localName == 'style' && wAttr(e, 'styleId') == id).firstOrNull;
  if (s == null) throw const FormatException('النمط غير موجود في الملف');
  final r = child(s, 'rPr') ?? _styleRPr(s);
  final hp = look.size == null ? null : '${(look.size! * 2).round()}';
  void flag(String n, bool on) => putOrdered(r, _el(on ? '<w:$n/>' : '<w:$n w:val="0"/>'), rPrOrder);
  for (final n in ['b', 'bCs']) {
    flag(n, look.bold);
  }
  for (final n in ['i', 'iCs']) {
    flag(n, look.italic);
  }
  putOrdered(r, _el('<w:u w:val="${look.underline ? 'single' : 'none'}"/>'), rPrOrder);
  if (look.font != null) putOrdered(r, _el('<w:rFonts w:ascii="${xmlEsc(look.font!)}" w:hAnsi="${xmlEsc(look.font!)}" w:cs="${xmlEsc(look.font!)}"/>'), rPrOrder);
  if (look.color != null) putOrdered(r, _el('<w:color w:val="${look.color}"/>'), rPrOrder);
  if (hp != null) {
    putOrdered(r, _el('<w:sz w:val="$hp"/>'), rPrOrder);
    putOrdered(r, _el('<w:szCs w:val="$hp"/>'), rPrOrder);
  }
  var pr = child(s, 'pPr');
  if (pr == null) {
    pr = _el('<w:pPr/>');
    s.children.insert(s.children.indexOf(r), pr);
  }
  if (p.align != null) putOrdered(pr, _el('<w:jc w:val="${switch (p.align!) { PAlign.start => 'start', PAlign.center => 'center', PAlign.end => 'end', PAlign.justify => 'both' }}"/>'), pPrOrder);
  if (p.before != null || p.after != null || p.line != null) {
    final sp = child(pr, 'spacing')?.copy() ?? _el('<w:spacing/>');
    if (p.before != null) setWAttr(sp, 'before', '${(p.before! * 20).round()}');
    if (p.after != null) setWAttr(sp, 'after', '${(p.after! * 20).round()}');
    if (p.line != null) {
      setWAttr(sp, 'line', '${(p.line! * 240).round()}');
      setWAttr(sp, 'lineRule', 'auto');
    }
    putOrdered(pr, sp, pPrOrder);
  }
}

/// نمط جديد باسم [name]. يرجع معرّفه.
String newStyle(DocxPkg pkg, String name, RStyle look, PStyle p) {
  if (!pkg.has('word/styles.xml')) _addPart(pkg, 'word/styles.xml', '<w:styles $_ns/>', 'styles', 'styles');
  final root = pkg.xml('word/styles.xml')!.rootElement;
  _declare(root, 'w', DocxPkg.nsW);
  final ids = {for (final s in root.childElements) wAttr(s, 'styleId')};
  var n = 1;
  while (ids.contains('NexaStyle$n')) {
    n++;
  }
  root.children.add(_el('<w:style w:type="paragraph" w:customStyle="1" w:styleId="NexaStyle$n"><w:name w:val="${xmlEsc(name)}"/><w:basedOn w:val="${xmlEsc([for (final s in root.childElements) if (wAttr(s, 'type') == 'paragraph' && wAttr(s, 'default') == '1') wAttr(s, 'styleId')!].firstOrNull ?? 'Normal')}"/><w:qFormat/></w:style>'));
  updateStyle(pkg, 'NexaStyle$n', look, p);
  return 'NexaStyle$n';
}

// ───────────── الحواشي ─────────────

/// حاشية جديدة: ترجع التشغيل الذي يُدرج مكان المؤشر.
XmlElement addNote(DocxPkg pkg, String text, {bool end = false}) {
  final k = end ? 'endnote' : 'footnote', path = 'word/${k}s.xml';
  if (!pkg.has(path)) {
    _addPart(pkg, path, '<w:${k}s $_ns><w:$k w:type="separator" w:id="-1"><w:p><w:pPr><w:spacing w:after="0" w:line="240" w:lineRule="auto"/></w:pPr><w:r><w:separator/></w:r></w:p></w:$k><w:$k w:type="continuationSeparator" w:id="0"><w:p><w:pPr><w:spacing w:after="0" w:line="240" w:lineRule="auto"/></w:pPr><w:r><w:continuationSeparator/></w:r></w:p></w:$k></w:${k}s>', '${k}s', '${k}s');
  }
  final root = pkg.xml(path)!.rootElement;
  _declare(root, 'w', DocxPkg.nsW);
  final id = root.childElements.fold(0, (m, e) => math.max(m, int.tryParse(wAttr(e, 'id') ?? '') ?? 0)) + 1;
  root.children.add(_el('<w:$k w:id="$id">${_notePara(k, text)}</w:$k>'));
  return _el('<w:r><w:rPr><w:vertAlign w:val="superscript"/></w:rPr><w:${k}Reference w:id="$id"/></w:r>');
}

String _notePara(String k, String text) {
  final rtl = isRtlText(text);
  return '<w:p><w:pPr>${rtl ? '<w:bidi/>' : ''}<w:spacing w:after="0" w:line="240" w:lineRule="auto"/></w:pPr><w:r><w:rPr><w:vertAlign w:val="superscript"/></w:rPr><w:${k}Ref/></w:r>'
      '<w:r><w:rPr><w:sz w:val="20"/><w:szCs w:val="20"/>${rtl ? '<w:rtl/>' : ''}</w:rPr><w:t xml:space="preserve"> ${xmlEsc(text)}</w:t></w:r></w:p>';
}

class WNote {
  const WNote(this.end, this.id, this.text);
  final bool end;
  final String id, text;
}

List<WNote> notesOf(DocxPkg pkg) {
  final out = <WNote>[];
  for (final e in pkg.body.descendants.whereType<XmlElement>().where((e) => e.localName == 'footnoteReference' || e.localName == 'endnoteReference')) {
    final end = e.localName.startsWith('e'), k = end ? 'endnote' : 'footnote', id = wAttr(e, 'id') ?? '';
    final n = !pkg.has('word/${k}s.xml') ? null : pkg.xml('word/${k}s.xml')!.rootElement.childElements.where((x) => wAttr(x, 'id') == id).firstOrNull;
    if (n != null) out.add(WNote(end, id, elems(n, 'p').map(paraText).join('\n').trim()));
  }
  return out;
}

/// يغيّر نص حاشية، أو يحذفها مع إشارتها إذا [text] null.
void editNote(DocxPkg pkg, WNote note, String? text) {
  final k = note.end ? 'endnote' : 'footnote', root = pkg.xml('word/${k}s.xml')!.rootElement;
  final n = root.childElements.where((x) => x.localName == k && wAttr(x, 'id') == note.id).first;
  if (text != null) {
    n.children
      ..clear()
      ..add(_el(_notePara(k, text)));
    return;
  }
  root.children.remove(n);
  for (final e in elems(pkg.body, '${k}Reference').where((e) => wAttr(e, 'id') == note.id).toList()) {
    final r = e.parentElement!;
    r.children.remove(e);
    if (r.childElements.every((c) => c.localName == 'rPr')) r.parent?.children.remove(r);
  }
}

// ───────────── الإشارات والفهرس ─────────────

int _freeBookmark(DocxPkg pkg) => elems(pkg.document, 'bookmarkStart').fold(0, (m, e) => math.max(m, int.tryParse(wAttr(e, 'id') ?? '') ?? 0)) + 1;

List<String> bookmarksOf(DocxPkg pkg) => [for (final e in elems(pkg.body, 'bookmarkStart')) if (wAttr(e, 'name') case final n? when !n.startsWith('_')) n];

void addBookmark(DocxPkg pkg, int block, String name) {
  final n = name.trim().replaceAll(RegExp(r'\s+'), '_');
  if (!RegExp(r'^[\p{L}_][\p{L}\p{N}_]{0,39}$', unicode: true).hasMatch(n)) throw const FormatException('اسم الإشارة يبدأ بحرف، وفيه حروف وأرقام و _ فقط');
  if (elems(pkg.document, 'bookmarkStart').any((e) => wAttr(e, 'name') == n)) throw FormatException('الإشارة «$n» موجودة');
  final id = _freeBookmark(pkg);
  final e = pkg.body.childElements.elementAt(block);
  final p = e.localName == 'p' ? e : elems(e, 'p').firstOrNull;
  if (p == null) throw const FormatException('ضع المؤشر داخل فقرة');
  final at = child(p, 'pPr') == null ? 0 : p.children.indexOf(child(p, 'pPr')!) + 1;
  p.children.insert(at, _el('<w:bookmarkStart w:id="$id" w:name="${xmlEsc(n)}"/>'));
  p.children.add(_el('<w:bookmarkEnd w:id="$id"/>'));
}

/// جدول المحتويات من العناوين (المستويات 1 إلى [levels])، أو قائمة تسميات [caption] (الأشكال، الجداول).
/// [pageOf] صفحة كل كتلة. إذا وُجد فهرس من قبل يُحدَّث بمكانه، وإلا يُدرج قبل الكتلة [at].
void buildToc(DocxPkg pkg, {int at = 0, int levels = 3, String title = 'المحتويات', String? caption, required int Function(int block) pageOf, required bool rtl}) {
  final kids = pkg.body.childElements.toList();
  final old = kids.where((e) => _isToc(e, caption)).firstOrNull;
  final doc = WordDoc.parse(pkg.save());
  final skip = old == null ? -1 : kids.indexOf(old);
  final entries = caption == null
      ? [for (final h in doc.headings()) if (h.$2 <= levels && h.$1 != skip) h]
      : [for (final (i, b) in doc.blocks.indexed) if (b is EPara && b.p.styleId == 'Caption' && paraText(kids[i]).startsWith(caption)) (i, 1, paraText(kids[i]))];
  if (entries.isEmpty) throw FormatException(caption == null ? 'لا توجد عناوين. طبّق نمط «عنوان 1» أو «عنوان 2» على عناوين المستند أولاً' : 'لا توجد تسميات «$caption» في المستند');
  final ps = PageSetup.of(sectionOf(pkg, skip >= 0 ? skip : at));
  final w = ((ps.width - ps.left - ps.right) * 567).round();
  var id = _freeBookmark(pkg);
  final rows = StringBuffer();
  for (final (n, (i, lvl, text)) in entries.indexed) {
    final p = kids[i];
    var mark = p.descendants.whereType<XmlElement>().where((e) => e.localName == 'bookmarkStart' && (wAttr(e, 'name') ?? '').startsWith('_Toc')).map((e) => wAttr(e, 'name')!).firstOrNull;
    if (mark == null) {
      mark = '_Toc${100000000 + id}';
      final a = child(p, 'pPr') == null ? 0 : p.children.indexOf(child(p, 'pPr')!) + 1;
      p.children.insert(a, _el('<w:bookmarkStart w:id="$id" w:name="$mark"/>'));
      p.children.add(_el('<w:bookmarkEnd w:id="$id"/>'));
      id++;
    }
    final begin = n == 0
        ? '<w:r><w:fldChar w:fldCharType="begin"/></w:r><w:r><w:instrText xml:space="preserve"> TOC ${caption == null ? '\\o &quot;1-$levels&quot; \\h \\z \\u' : '\\h \\z \\c &quot;${xmlEsc(caption)}&quot;'} </w:instrText></w:r><w:r><w:fldChar w:fldCharType="separate"/></w:r>'
        : '';
    final ar = isRtlText(text), rt = ar ? '<w:rtl/>' : '';
    rows.write('<w:p><w:pPr><w:tabs><w:tab w:val="right" w:leader="dot" w:pos="$w"/></w:tabs>${rtl ? '<w:bidi/>' : ''}<w:spacing w:after="60"/><w:ind w:start="${(lvl - 1) * 284}"/></w:pPr>$begin'
        '<w:hyperlink w:anchor="$mark" w:history="1"><w:r><w:rPr>${lvl == 1 && caption == null ? '<w:b/><w:bCs/>' : ''}$rt</w:rPr><w:t xml:space="preserve">${xmlEsc(text)}</w:t></w:r><w:r><w:tab/></w:r>'
        '<w:r><w:fldChar w:fldCharType="begin"/></w:r><w:r><w:instrText xml:space="preserve"> PAGEREF $mark \\h </w:instrText></w:r><w:r><w:fldChar w:fldCharType="separate"/></w:r><w:r><w:t>${pageOf(i)}</w:t></w:r><w:r><w:fldChar w:fldCharType="end"/></w:r></w:hyperlink></w:p>');
  }
  final sdt = _el('<w:sdt><w:sdtPr><w:alias w:val="${xmlEsc(caption ?? 'TOC')}"/><w:docPartObj><w:docPartGallery w:val="${caption == null ? 'Table of Contents' : 'Table of Figures'}"/><w:docPartUnique/></w:docPartObj></w:sdtPr><w:sdtContent>'
      '${title.isEmpty ? '' : '<w:p><w:pPr><w:keepNext/>${rtl ? '<w:bidi/>' : ''}<w:spacing w:before="120" w:after="160"/></w:pPr><w:r><w:rPr><w:b/><w:bCs/><w:color w:val="1F3864"/><w:sz w:val="32"/><w:szCs w:val="32"/>${isRtlText(title) ? '<w:rtl/>' : ''}</w:rPr><w:t xml:space="preserve">${xmlEsc(title)}</w:t></w:r></w:p>'}'
      '$rows<w:p><w:pPr>${rtl ? '<w:bidi/>' : ''}</w:pPr><w:r><w:fldChar w:fldCharType="end"/></w:r></w:p></w:sdtContent></w:sdt>');
  final list = pkg.body.children;
  if (old != null) {
    list[list.indexOf(old)] = sdt;
  } else {
    list.insert(kids.isEmpty ? 0 : list.indexOf(kids[at.clamp(0, kids.length - 1)]), sdt);
  }
}

bool _isToc(XmlElement e, String? caption) =>
    e.localName == 'sdt' && elems(e, 'docPartGallery').any((g) => wAttr(g, 'val') == (caption == null ? 'Table of Contents' : 'Table of Figures')) && (caption == null || elems(e, 'alias').any((a) => wAttr(a, 'val') == caption));

bool hasToc(DocxPkg pkg) => pkg.body.childElements.any((e) => _isToc(e, null));

/// نص تسمية توضيحية مع رقمها التلقائي (SEQ).
XmlElement captionPara(String label, int n, String text, bool rtl) {
  final rt = isRtlText(label) ? '<w:rtl/>' : '';
  return _el('<w:p><w:pPr><w:pStyle w:val="Caption"/>${rtl ? '<w:bidi/>' : ''}<w:jc w:val="center"/></w:pPr><w:r><w:rPr>$rt</w:rPr><w:t xml:space="preserve">${xmlEsc(label)} </w:t></w:r>'
      '<w:r><w:fldChar w:fldCharType="begin"/></w:r><w:r><w:instrText xml:space="preserve"> SEQ ${xmlEsc(label)} \\* ARABIC </w:instrText></w:r><w:r><w:fldChar w:fldCharType="separate"/></w:r><w:r><w:t>$n</w:t></w:r><w:r><w:fldChar w:fldCharType="end"/></w:r>'
      '${text.trim().isEmpty ? '' : '<w:r><w:rPr>${isRtlText(text) ? '<w:rtl/>' : ''}</w:rPr><w:t xml:space="preserve">: ${xmlEsc(text.trim())}</w:t></w:r>'}</w:p>');
}

/// يعيد ترقيم التسميات (SEQ) حسب ترتيبها الحالي.
void renumberCaptions(DocxPkg pkg) {
  final count = <String, int>{};
  for (final p in elems(pkg.body, 'p')) {
    String? key;
    var after = false;
    for (final e in p.descendants.whereType<XmlElement>()) {
      if (e.localName == 'instrText') key = RegExp(r'^\s*SEQ\s+(\S+)').firstMatch(e.innerText)?[1] ?? key;
      if (e.localName == 'fldChar') after = wAttr(e, 'fldCharType') == 'separate' && key != null;
      if (e.localName == 't' && after) {
        final n = count[key!] = (count[key] ?? 0) + 1;
        e.innerText = '$n';
        after = false;
        key = null;
      }
    }
  }
}

// ───────────── التعليقات ─────────────

class WComment {
  const WComment(this.id, this.author, this.date, this.text, this.about, this.block);
  final String id, author, date, text;

  /// النص المعلَّق عليه، ورقم كتلته في المستند.
  final String about;
  final int block;
}

List<WComment> commentsOf(DocxPkg pkg) {
  if (!pkg.has('word/comments.xml')) return const [];
  final by = {for (final c in pkg.xml('word/comments.xml')!.rootElement.childElements) wAttr(c, 'id') ?? '': c};
  final out = <WComment>[];
  final open = <String, StringBuffer>{};
  final texts = <String, String>{}, at = <String, int>{};
  for (final (i, b) in pkg.body.childElements.indexed) {
    for (final e in [b, ...b.descendants.whereType<XmlElement>()]) {
      final id = wAttr(e, 'id') ?? '';
      switch (e.localName) {
        case 'commentRangeStart':
          open[id] = StringBuffer();
          at[id] = i;
        case 'commentRangeEnd':
          texts[id] = '${open.remove(id) ?? ''}';
        case 'commentReference':
          at.putIfAbsent(id, () => i);
          final c = by[id];
          if (c != null) out.add(WComment(id, wAttr(c, 'author') ?? '', (wAttr(c, 'date') ?? '').split('T').first, elems(c, 'p').map(paraText).join('\n').trim(), texts[id] ?? '', at[id]!));
        case 't':
          for (final s in open.values) {
            s.write(e.innerText);
          }
      }
    }
  }
  return out;
}

/// تعليق جديد: يرجع (بداية المجال، نهايته مع الإشارة) لوضعها حول النص بـ [WordDoc.paraEl].
(XmlElement, List<XmlElement>) addComment(DocxPkg pkg, String author, String text, {DateTime? now}) {
  const path = 'word/comments.xml';
  if (!pkg.has(path)) _addPart(pkg, path, '<w:comments $_ns/>', 'comments', 'comments');
  final root = pkg.xml(path)!.rootElement;
  _declare(root, 'w', DocxPkg.nsW);
  final id = root.childElements.fold(-1, (m, e) => math.max(m, int.tryParse(wAttr(e, 'id') ?? '') ?? -1)) + 1;
  final initials = author.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).map((w) => w[0]).take(2).join();
  root.children.add(_el('<w:comment w:id="$id" w:author="${xmlEsc(author)}" w:date="${(now ?? DateTime.now()).toUtc().toIso8601String().split('.').first}Z" w:initials="${xmlEsc(initials)}">${_commentBody(text)}</w:comment>'));
  return (_el('<w:commentRangeStart w:id="$id"/>'), [_el('<w:commentRangeEnd w:id="$id"/>'), _el('<w:r><w:commentReference w:id="$id"/></w:r>')]);
}

String _commentBody(String text) => [
      for (final l in text.trim().split('\n'))
        '<w:p><w:pPr>${isRtlText(l) ? '<w:bidi/>' : ''}</w:pPr><w:r><w:rPr>${isRtlText(l) ? '<w:rtl/>' : ''}</w:rPr><w:t xml:space="preserve">${xmlEsc(l)}</w:t></w:r></w:p>',
    ].join();

/// يغيّر نص تعليق، أو يحذفه إذا [text] null. [id] null = كل التعليقات.
void editComment(DocxPkg pkg, String? id, String? text) {
  final root = pkg.xml('word/comments.xml')?.rootElement;
  if (root == null) return;
  for (final c in root.childElements.where((c) => id == null || wAttr(c, 'id') == id).toList()) {
    if (text != null) {
      c.children
        ..clear()
        ..addAll([for (final p in _el('<w:x>${_commentBody(text)}</w:x>').childElements) p.copy()]);
      continue;
    }
    final cid = wAttr(c, 'id');
    root.children.remove(c);
    for (final e in pkg.body.descendants.whereType<XmlElement>().where((e) => const {'commentRangeStart', 'commentRangeEnd', 'commentReference'}.contains(e.localName) && wAttr(e, 'id') == cid).toList()) {
      final r = e.parentElement!;
      r.children.remove(e);
      if (r.localName == 'r' && r.childElements.every((x) => x.localName == 'rPr')) r.parent?.children.remove(r);
    }
  }
}

// ───────────── التعديلات المتعقّبة ─────────────

const _revTags = {'ins', 'del', 'moveFrom', 'moveTo', 'rPrChange', 'pPrChange', 'tblPrChange', 'tcPrChange', 'trPrChange', 'sectPrChange', 'tblGridChange', 'cellIns', 'cellDel', 'cellMerge', 'numberingChange'};

class WRevision {
  const WRevision(this.kind, this.author, this.date, this.text, this.block);

  /// ins إضافة، del حذف، fmt تنسيق.
  final String kind, author, date, text;
  final int block;
}

List<WRevision> revisionsOf(DocxPkg pkg) => [
      for (final (i, b) in pkg.body.childElements.indexed)
        for (final e in b.descendants.whereType<XmlElement>().where((e) => _revTags.contains(e.localName)))
          WRevision(
            const {'ins', 'moveTo', 'cellIns'}.contains(e.localName) ? 'ins' : (const {'del', 'moveFrom', 'cellDel'}.contains(e.localName) ? 'del' : 'fmt'),
            wAttr(e, 'author') ?? '',
            (wAttr(e, 'date') ?? '').split('T').first,
            [for (final t in e.descendants.whereType<XmlElement>()) if (t.localName == 't' || t.localName == 'delText') t.innerText].join(),
            i,
          ),
    ];

/// قبول كل التعديلات المتعقّبة أو رفضها.
void settleRevisions(DocxPkg pkg, {required bool accept}) {
  final keep = accept ? const {'ins', 'moveTo'} : const {'del', 'moveFrom'}, drop = accept ? const {'del', 'moveFrom'} : const {'ins', 'moveTo'};
  for (final part in pkg.textParts) {
    final root = pkg.xml(part)!.rootElement;
    // فقرة علامتها محذوفة (أو مضافة ورُفضت): تندمج بالتي بعدها
    for (final p in elems(root, 'p').toList().reversed) {
      final pPr = child(p, 'pPr'), r = pPr == null ? null : child(pPr, 'rPr');
      if (r == null) continue;
      final gone = r.childElements.any((e) => drop.contains(e.localName));
      r.children.removeWhere((e) => e is XmlElement && (keep.contains(e.localName) || drop.contains(e.localName)));
      if (!gone) continue;
      final kids = p.parentElement!.childElements.toList(), i = kids.indexOf(p), next = i + 1 < kids.length ? kids[i + 1] : null;
      final left = [for (final c in p.childElements) if (c.localName != 'pPr' && !drop.contains(c.localName)) c];
      if (next == null || next.localName != 'p') {
        if (left.isEmpty && kids.where((k) => k.localName == 'p').length > 1) p.parent!.children.remove(p);
        continue;
      }
      final a = child(next, 'pPr') == null ? 0 : next.children.indexOf(child(next, 'pPr')!) + 1;
      next.children.insertAll(a, [for (final c in left) c.copy()]);
      p.parent!.children.remove(p);
    }
    for (final e in root.descendants.whereType<XmlElement>().where((e) => drop.contains(e.localName)).toList()) {
      // صف جدول محذوف: w:del داخل trPr
      if (e.parentElement?.localName == 'trPr') {
        final tr = e.parentElement!.parentElement!;
        tr.parent?.children.remove(tr);
      } else {
        e.parent?.children.remove(e);
      }
    }
    for (final e in root.descendants.whereType<XmlElement>().where((e) => keep.contains(e.localName)).toList().reversed) {
      final up = e.parent;
      if (up == null) continue;
      final i = up.children.indexOf(e);
      final inner = [for (final c in e.children) c.copy()];
      up.children
        ..removeAt(i)
        ..insertAll(i, inner);
    }
    for (final e in root.descendants.whereType<XmlElement>().where((e) => e.localName.endsWith('Change') && _revTags.contains(e.localName)).toList()) {
      final pr = e.parentElement;
      if (pr == null) continue;
      if (accept) {
        pr.children.remove(e);
      } else {
        // الخصائص القديمة ترجع مكان الحالية (إلا نهاية القسم)
        final was = e.childElements.firstOrNull;
        final sect = pr.localName == 'pPr' ? child(pr, 'sectPr')?.copy() : null, mark = pr.localName == 'pPr' ? child(pr, 'rPr')?.copy() : null;
        pr.children
          ..clear()
          ..addAll([for (final c in was?.children ?? const <XmlNode>[]) c.copy()]);
        if (mark != null) putOrdered(pr, mark, pPrOrder);
        if (sect != null) putOrdered(pr, sect, pPrOrder);
      }
    }
    for (final e in elems(root, 'delText').toList()) {
      final t = XmlElement(XmlName.fromString('w:t'), [XmlAttribute(XmlName.fromString('xml:space'), 'preserve')], [XmlText(e.innerText)]);
      e.parent!.children[e.parent!.children.indexOf(e)] = t;
    }
    for (final e in elems(root, 'delInstrText').toList()) {
      e.parent!.children[e.parent!.children.indexOf(e)] = XmlElement(XmlName.fromString('w:instrText'), [XmlAttribute(XmlName.fromString('xml:space'), 'preserve')], [XmlText(e.innerText)]);
    }
  }
}

bool isTracking(DocxPkg pkg) => _hasSetting(pkg, 'trackRevisions');
void setTracking(DocxPkg pkg, bool on) => _setting(pkg, 'trackRevisions', on ? const {} : null);

/// يكتب الفرق بين [base] و[now] كتعديلات متعقّبة باسم [author]: الكلمات المضافة والمحذوفة، والفقرات المضافة والمحذوفة.
/// يرجع عدد الجداول التي تغيّرت بنيتها فبقيت بلا تعقّب.
int markChanges(DocxPkg base, DocxPkg now, String author, {DateTime? at}) {
  final a = base.body.childElements.where((e) => e.localName != 'sectPr').toList(), b = now.body.childElements.where((e) => e.localName != 'sectPr').toList();
  final date = '${(at ?? DateTime.now()).toUtc().toIso8601String().split('.').first}Z';
  var id = 90000, skipped = 0;
  String attrs() => 'w:id="${id++}" w:author="${xmlEsc(author)}" w:date="$date"';

  XmlElement del(XmlElement r) {
    final d = r.copy();
    for (final t in elems(d, 't').toList()) {
      t.parent!.children[t.parent!.children.indexOf(t)] = XmlElement(XmlName.fromString('w:delText'), [XmlAttribute(XmlName.fromString('xml:space'), 'preserve')], [XmlText(t.innerText)]);
    }
    return _el('<w:del ${attrs()}/>')..children.add(d);
  }

  void markPara(XmlElement p, String tag) {
    final pr = props(p, 'pPr'), r = child(pr, 'rPr') ?? putOrdered(pr, _el('<w:rPr/>'), pPrOrder);
    r.children.insert(0, _el('<w:$tag ${attrs()}/>'));
  }

  /// أجزاء نص الفقرة من [from] إلى [to] كتشغيلات.
  List<XmlElement> slice(EPara p, int from, int to) {
    final out = <XmlElement>[];
    var pos = 0;
    for (final s in p.segs) {
      final x = math.max(from, pos), y = math.min(to, pos + s.text.length);
      if (y > x) out.add(s.obj != null ? (s.obj!.localName == 'r' ? s.obj!.copy() : _el('<w:r/>')) : _el(WordDoc.runXml(s.text.substring(x - pos, y - pos), s.style)));
      pos += s.text.length;
    }
    return out;
  }

  void words(XmlElement op, XmlElement np) {
    if (op.toXmlString() == np.toXmlString()) return;
    final o = WordDoc.readPara(op), n = WordDoc.readPara(np);
    // فقرة فيها حقول أو صور أو روابط: نصها فقط إذا تغير يُعلَّم كاملاً
    List<(int, int)> toks(String t) => [for (final m in RegExp(r'\s+|[^\s]+').allMatches(t)) (m.start, m.end)];
    final ot = o.text, nt = n.text;
    if (ot == nt) return;
    if ([...o.segs, ...n.segs].any((s) => s.obj != null || s.wrap != null)) {
      skipped++;
      return;
    }
    final x = toks(ot), y = toks(nt);
    final same = lcsPairs([for (final (i, j) in x) ot.substring(i, j)], [for (final (i, j) in y) nt.substring(i, j)]);
    final out = <XmlElement>[];
    var i = 0, j = 0;
    void gap(int ti, int tj) {
      if (ti > i) out.addAll([for (final r in slice(o, x[i].$1, x[ti - 1].$2)) del(r)]);
      if (tj > j) out.addAll([for (final r in slice(n, y[j].$1, y[tj - 1].$2)) _el('<w:ins ${attrs()}/>')..children.add(r)]);
    }

    for (final (p, q) in same) {
      gap(p, q);
      out.addAll(slice(n, y[q].$1, y[q].$2));
      i = p + 1;
      j = q + 1;
    }
    gap(x.length, y.length);
    final pPr = child(np, 'pPr');
    np.children
      ..clear()
      ..addAll([if (pPr != null) pPr.copy(), ...out]);
  }

  final keyA = [for (final e in a) '${e.localName}:${e.localName == 'p' ? paraText(e) : 'x'}'], keyB = [for (final e in b) '${e.localName}:${e.localName == 'p' ? paraText(e) : 'x'}'];
  var i = 0, j = 0;
  void gap(int ti, int tj) {
    // الفقرات المتقابلة بين نقطتين متطابقتين: معدّلة كلمةً كلمة، وما زاد مضاف أو محذوف
    final n = math.min(ti - i, tj - j);
    for (var k = 0; k < n; k++) {
      if (a[i + k].localName == 'p' && b[j + k].localName == 'p') words(a[i + k], b[j + k]);
    }
    for (var k = j + n; k < tj; k++) {
      if (b[k].localName != 'p') {
        skipped++;
        continue;
      }
      for (final r in b[k].childElements.where((e) => e.localName == 'r').toList()) {
        b[k].children[b[k].children.indexOf(r)] = _el('<w:ins ${attrs()}/>')..children.add(r.copy());
      }
      markPara(b[k], 'ins');
    }
    for (var k = i + n; k < ti; k++) {
      if (a[k].localName != 'p') {
        skipped++;
        continue;
      }
      final p = a[k].copy();
      for (final r in p.childElements.where((e) => e.localName == 'r').toList()) {
        p.children[p.children.indexOf(r)] = del(r);
      }
      markPara(p, 'del');
      final after = tj > 0 ? now.body.children.indexOf(b[tj - 1]) + 1 : 0;
      now.body.children.insert(after + (k - i - n), p);
    }
  }

  for (final (p, q) in lcsPairs(keyA, keyB)) {
    gap(p, q);
    if (a[p].localName == 'tbl') {
      final x = elems(a[p], 'tc').toList(), y = elems(b[q], 'tc').toList();
      if (x.length != y.length) {
        skipped++;
      } else {
        for (var k = 0; k < x.length; k++) {
          final u = x[k].childElements.where((e) => e.localName == 'p').toList(), v = y[k].childElements.where((e) => e.localName == 'p').toList();
          for (var m = 0; m < math.min(u.length, v.length); m++) {
            words(u[m], v[m]);
          }
        }
      }
    }
    i = p + 1;
    j = q + 1;
  }
  gap(a.length, b.length);
  return skipped;
}

// ───────────── الحماية والخصائص ─────────────

/// null = بلا حماية. readOnly للقراءة فقط، comments تعليقات فقط، trackedChanges تعديل متعقّب فقط، forms نماذج.
String? protectionOf(DocxPkg pkg) {
  final e = pkg.has('word/settings.xml') ? child(pkg.xml('word/settings.xml')!.rootElement, 'documentProtection') : null;
  return e == null || const {'0', 'false'}.contains(wAttr(e, 'enforcement') ?? '0') ? null : wAttr(e, 'edit');
}

void setProtection(DocxPkg pkg, String? kind) => _setting(pkg, 'documentProtection', kind == null ? null : {'edit': kind, 'enforcement': '1'});

const _dc = 'http://purl.org/dc/elements/1.1/', _cp = 'http://schemas.openxmlformats.org/package/2006/metadata/core-properties';

/// خصائص الملف: title العنوان، subject الموضوع، creator الكاتب، keywords الكلمات المفتاحية، description الملاحظات.
Map<String, String> propsOf(DocxPkg pkg) {
  final r = pkg.has('docProps/core.xml') ? pkg.xml('docProps/core.xml')!.rootElement : null;
  return {for (final k in const ['title', 'subject', 'creator', 'keywords', 'description', 'lastModifiedBy', 'created', 'modified']) k: r == null ? '' : child(r, k)?.innerText.trim() ?? ''};
}

void setProps(DocxPkg pkg, Map<String, String> v) {
  const path = 'docProps/core.xml';
  if (!pkg.has(path)) {
    pkg.parts[path] = Uint8List.fromList(utf8.encode('<?xml version="1.0" encoding="UTF-8" standalone="yes"?><cp:coreProperties xmlns:cp="$_cp" xmlns:dc="$_dc" xmlns:dcterms="http://purl.org/dc/terms/" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"/>'));
    pkg.ensureOverride(path, 'application/vnd.openxmlformats-package.core-properties+xml');
    final rels = pkg.xml('_rels/.rels')?.rootElement;
    if (rels != null) {
      rels.children.add(XmlElement(XmlName('Relationship'), [
        XmlAttribute(XmlName('Id'), 'rIdNxCore'),
        XmlAttribute(XmlName('Type'), 'http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties'),
        XmlAttribute(XmlName('Target'), path),
      ]));
    }
  }
  final r = pkg.xml(path)!.rootElement;
  _declare(r, 'dc', _dc);
  _declare(r, 'cp', _cp);
  for (final e in v.entries) {
    final p = const {'keywords', 'lastModifiedBy'}.contains(e.key) ? 'cp' : 'dc';
    r.children.removeWhere((x) => x is XmlElement && x.localName == e.key);
    if (e.value.trim().isNotEmpty) r.children.add(XmlElement(XmlName.fromString('$p:${e.key}'), const [], [XmlText(e.value.trim())]));
  }
}

// ───────────── الجداول (تنسيق) ─────────────

const _tblPrOrder = ['tblStyle', 'tblpPr', 'tblOverlap', 'bidiVisual', 'tblStyleRowBandSize', 'tblStyleColBandSize', 'tblW', 'jc', 'tblCellSpacing', 'tblInd', 'tblBorders', 'shd', 'tblLayout', 'tblCellMar', 'tblLook', 'tblCaption', 'tblDescription'];
const _tcPrOrder = ['cnfStyle', 'tcW', 'gridSpan', 'hMerge', 'vMerge', 'tcBorders', 'shd', 'noWrap', 'tcMar', 'textDirection', 'tcFitText', 'vAlign', 'hideMark'];
const _trPrOrder = ['cnfStyle', 'divId', 'gridBefore', 'gridAfter', 'wBefore', 'wAfter', 'cantSplit', 'trHeight', 'tblHeader', 'tblCellSpacing', 'jc', 'hidden'];

XmlElement _trPr(XmlElement tr) {
  final have = child(tr, 'trPr');
  if (have != null) return have;
  final e = _el('<w:trPr/>');
  final ex = child(tr, 'tblPrEx');
  tr.children.insert(ex == null ? 0 : tr.children.indexOf(ex) + 1, e);
  return e;
}

List<XmlElement> tableRows(XmlElement t) => t.childElements.where((e) => e.localName == 'tr').toList();
List<XmlElement> _cells(XmlElement tr) => tr.childElements.where((e) => e.localName == 'tc').toList();

/// حدود الجدول: all الكل، outer الخارجية، inner الداخلية، horizontal الأفقية، none بدون. [sz] بأثمان النقطة.
void tableBorders(XmlElement t, String kind, {String style = 'single', int sz = 4, String color = '000000'}) {
  final sb = StringBuffer('<w:tblBorders>');
  for (final s in const ['top', 'left', 'bottom', 'right', 'insideH', 'insideV']) {
    final inside = s.startsWith('inside');
    final on = switch (kind) { 'all' => true, 'outer' => !inside, 'inner' => inside, 'horizontal' => const {'top', 'bottom', 'insideH'}.contains(s), _ => false };
    sb.write(on ? '<w:$s w:val="$style" w:sz="$sz" w:space="0" w:color="$color"/>' : '<w:$s w:val="nil"/>');
  }
  sb.write('</w:tblBorders>');
  putOrdered(props(t, 'tblPr'), _el('$sb'), _tblPrOrder);
  // حدود الخلايا المستقلة تغلب حدود الجدول
  for (final c in elems(t, 'tcBorders').toList()) {
    c.parent!.children.remove(c);
  }
}

/// حد خلية واحدة: الجهات top/bottom/left/right (left = جهة البداية).
void cellBorders(XmlElement tc, Set<String> sides, {String style = 'single', int sz = 4, String color = '000000'}) {
  final pr = props(tc, 'tcPr'), old = child(pr, 'tcBorders');
  final sb = StringBuffer('<w:tcBorders>');
  for (final s in const ['top', 'left', 'bottom', 'right']) {
    final was = old == null ? null : child(old, s);
    if (sides.contains(s)) {
      sb.write(style == 'nil' ? '<w:$s w:val="nil"/>' : '<w:$s w:val="$style" w:sz="$sz" w:space="0" w:color="$color"/>');
    } else if (was != null) {
      sb.write(was.toXmlString());
    }
  }
  sb.write('</w:tcBorders>');
  putOrdered(pr, _el('$sb'), _tcPrOrder);
}

void cellVAlign(XmlElement tc, String v) => putOrdered(props(tc, 'tcPr'), _el('<w:vAlign w:val="$v"/>'), _tcPrOrder);
void cellDirection(XmlElement tc, String? v) {
  final pr = props(tc, 'tcPr');
  pr.children.removeWhere((e) => e is XmlElement && e.localName == 'textDirection');
  if (v != null) putOrdered(pr, _el('<w:textDirection w:val="$v"/>'), _tcPrOrder);
}

/// تكرار أول [n] صف كعنوان في كل صفحة، ومنع انقسام الصف على صفحتين.
void headerRows(XmlElement t, int n) {
  for (final (i, tr) in tableRows(t).indexed) {
    final pr = _trPr(tr);
    pr.children.removeWhere((e) => e is XmlElement && e.localName == 'tblHeader');
    if (i < n) putOrdered(pr, _el('<w:tblHeader/>'), _trPrOrder);
  }
}

int headerRowsOf(XmlElement t) => tableRows(t).takeWhile((r) => child(r, 'trPr') != null && child(child(r, 'trPr')!, 'tblHeader') != null).length;

void rowsWhole(XmlElement t, bool on) {
  for (final tr in tableRows(t)) {
    final pr = _trPr(tr);
    pr.children.removeWhere((e) => e is XmlElement && e.localName == 'cantSplit');
    if (on) putOrdered(pr, _el('<w:cantSplit/>'), _trPrOrder);
  }
}

/// ارتفاع صف بالسنتيمتر (0 = حسب المحتوى).
void rowHeight(XmlElement tr, double cm) {
  final pr = _trPr(tr);
  pr.children.removeWhere((e) => e is XmlElement && e.localName == 'trHeight');
  if (cm > 0) putOrdered(pr, _el('<w:trHeight w:val="${_tw(cm)}" w:hRule="atLeast"/>'), _trPrOrder);
}

/// عرض الجدول: window على عرض الصفحة، content حسب المحتوى. ومحاذاته في الصفحة: start/center/end.
void tableFit(XmlElement t, {String? fit, String? align, bool? rtl}) {
  final pr = props(t, 'tblPr');
  if (fit != null) {
    putOrdered(pr, _el(fit == 'window' ? '<w:tblW w:w="5000" w:type="pct"/>' : '<w:tblW w:w="0" w:type="auto"/>'), _tblPrOrder);
    putOrdered(pr, _el('<w:tblLayout w:type="${fit == 'window' ? 'fixed' : 'autofit'}"/>'), _tblPrOrder);
  }
  if (align != null) putOrdered(pr, _el('<w:jc w:val="$align"/>'), _tblPrOrder);
  if (rtl != null) {
    pr.children.removeWhere((e) => e is XmlElement && e.localName == 'bidiVisual');
    if (rtl) putOrdered(pr, _el('<w:bidiVisual/>'), _tblPrOrder);
  }
}

/// عرض أعمدة الشبكة بالتوِب، ومعها عرض كل خلية.
void columnWidthsOf(XmlElement t, List<int> w) {
  final g = child(t, 'tblGrid');
  if (g == null || w.isEmpty) return;
  g.children
    ..clear()
    ..addAll([for (final x in w) _el('<w:gridCol w:w="$x"/>')]);
  for (final tr in tableRows(t)) {
    var k = 0;
    for (final tc in _cells(tr)) {
      final pr = props(tc, 'tcPr'), gs = child(pr, 'gridSpan'), n = math.max(1, int.tryParse(gs == null ? '' : wAttr(gs, 'val') ?? '') ?? 1);
      final sum = w.skip(k).take(n).fold(0, (a, b) => a + b);
      k += n;
      putOrdered(pr, _el('<w:tcW w:w="$sum" w:type="dxa"/>'), _tcPrOrder);
    }
  }
  final pr = props(t, 'tblPr');
  putOrdered(pr, _el('<w:tblW w:w="${w.fold(0, (a, b) => a + b)}" w:type="dxa"/>'), _tblPrOrder);
  putOrdered(pr, _el('<w:tblLayout w:type="fixed"/>'), _tblPrOrder);
}

/// أنماط جداول جاهزة: المعرّف، الاسم، لون العنوان، لون الصفوف المتناوبة، الحدود.
const tableLooks = <(String, String, String?, String?, String)>[
  ('plain', 'شبكة بسيطة', null, null, 'all'),
  ('blue', 'أزرق', '2F5597', 'DAE3F3', 'all'),
  ('green', 'أخضر', '548235', 'E2EFD9', 'all'),
  ('gold', 'ذهبي', 'BF8F00', 'FFF2CC', 'all'),
  ('gray', 'رمادي', '404040', 'EDEDED', 'all'),
  ('red', 'أحمر', 'A61C1C', 'FBE4E4', 'all'),
  ('lines', 'خطوط أفقية', 'none', null, 'horizontal'),
  ('banded', 'صفوف ملونة بلا حدود', 'none', 'F2F2F2', 'none'),
];

void applyTableLook(XmlElement t, String id) {
  final (_, _, head, band, bd) = tableLooks.firstWhere((l) => l.$1 == id);
  final color = head == null || head == 'none' ? (head == null ? '000000' : '7F7F7F') : head;
  tableBorders(t, bd, color: color);
  for (final (r, tr) in tableRows(t).indexed) {
    for (final tc in _cells(tr)) {
      final pr = props(tc, 'tcPr');
      pr.children.removeWhere((e) => e is XmlElement && e.localName == 'shd');
      final fill = r == 0 ? (head == 'none' ? null : head) : (r.isEven ? band : null);
      if (fill != null) putOrdered(pr, _el('<w:shd w:val="clear" w:color="auto" w:fill="$fill"/>'), _tcPrOrder);
      if (head == null) continue;
      for (final run in elems(tc, 'r')) {
        final rp = props(run, 'rPr');
        if (r == 0) {
          for (final n in ['b', 'bCs']) {
            putOrdered(rp, _el('<w:$n/>'), rPrOrder);
          }
          if (head != 'none') putOrdered(rp, _el('<w:color w:val="FFFFFF"/>'), rPrOrder);
        } else {
          // لون أبيض من نمط سابق لا يبقى على خلفية فاتحة
          rp.children.removeWhere((e) => e is XmlElement && e.localName == 'color' && wAttr(e, 'val') == 'FFFFFF');
        }
      }
    }
  }
  if (tableRows(t).length > 1) headerRows(t, math.max(1, headerRowsOf(t)));
}
