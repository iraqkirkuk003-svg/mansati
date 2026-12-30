import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/widgets.dart' show Matrix4;
import 'package:pdf/pdf.dart';
import 'package:xml/xml.dart';

import '../draw/bidi_line.dart';
import '../draw/chart_draw.dart';
import '../draw/pdf_text.dart';
import '../excel/sheet_objects.dart' show chartOf;
import '../excel/sheet_pdf.dart' show PdfPad;
import '../output_style.dart';
import 'docx_model.dart' show highlightHex;
import 'docx_pkg.dart';
import 'numbering.dart';

/// وورد ← PDF بصفحاته الحقيقية: حجم الورق والهوامش والأقسام والأعمدة، الأنماط وما ترثه، المحاذاة والضبط والمسافات،
/// القوائم بترقيمها، الجداول بدمجها وحدودها وتقسيمها على الصفحات وتكرار عناوينها، الصور والأشكال والرسوم البيانية،
/// الرأس والتذييل وأرقام الصفحات، الحواشي، حدود الصفحة ولونها، والعلامة المائية.

typedef WordPdfArgs = ({Uint8List bytes, PdfFontBytes fonts, bool arabicDigits});

class WordPdfResult {
  WordPdfResult(this.pdf, this.pages, this.blockPages, this.marks);
  final Uint8List pdf;
  final int pages;

  /// صفحة بداية كل عنصر في جسم المستند (من 1).
  final List<int> blockPages;

  /// صفحة كل إشارة مرجعية (للفهرس).
  final Map<String, int> marks;
}

Future<WordPdfResult> wordToPdf(WordPdfArgs a) async {
  OutputStyle.arabicDigits = a.arabicDigits;
  final e = _Engine(DocxPkg(a.bytes), a.fonts);
  return e.run();
}

double _tw(String? v, [double or = 0]) {
  if (v == null) return or;
  if (v.endsWith('pt')) return double.tryParse(v.substring(0, v.length - 2)) ?? or;
  final d = double.tryParse(v);
  return d == null ? or : d / 20;
}

bool _on(XmlElement? pr, String n) {
  final e = pr == null ? null : child(pr, n);
  if (e == null) return false;
  final v = wAttr(e, 'val');
  return !(v == '0' || v == 'false' || v == 'off' || v == 'none');
}

class _Side {
  const _Side(this.style, this.width, this.color, this.space);
  final String style, color;
  final double width, space;
  static _Side? of(XmlElement? e) {
    if (e == null) return null;
    final v = wAttr(e, 'val') ?? 'nil';
    if (v == 'nil' || v == 'none') return null;
    final c = wAttr(e, 'color') ?? 'auto';
    return _Side(v, (double.tryParse(wAttr(e, 'sz') ?? '') ?? 4) / 8, c == 'auto' || c.length != 6 ? '000000' : c.toUpperCase(), double.tryParse(wAttr(e, 'space') ?? '') ?? 0);
  }
}

/// تنسيق الحروف بعد جمع كل ما ترثه.
class _Run {
  _Run();
  /// العريض والمائل للعربي ([boldCs]) غير اللاتيني، و[cs] تشغيل عربي كله (rtl).
  bool boldCs = false, italicCs = false, cs = false;
  bool bold = false, italic = false, underline = false, dblUnder = false, strike = false, caps = false, hidden = false;
  String? color, back, font, latin, vert;
  double size = 10, sizeCs = 10, spacing = 0;
  _Run copy() => _Run()
    ..bold = bold
    ..italic = italic
    ..boldCs = boldCs
    ..italicCs = italicCs
    ..cs = cs
    ..underline = underline
    ..dblUnder = dblUnder
    ..strike = strike
    ..caps = caps
    ..hidden = hidden
    ..color = color
    ..back = back
    ..font = font
    ..latin = latin
    ..vert = vert
    ..size = size
    ..sizeCs = sizeCs
    ..spacing = spacing;

  void read(XmlElement? r) {
    if (r == null) return;
    for (final e in r.childElements) {
      final v = wAttr(e, 'val');
      final on = !(v == '0' || v == 'false' || v == 'off');
      switch (e.localName) {
        case 'b':
          bold = on;
        case 'bCs':
          boldCs = on;
        case 'i':
          italic = on;
        case 'iCs':
          italicCs = on;
        case 'rtl' || 'cs':
          cs = on;
        case 'strike' || 'dstrike':
          strike = on;
        case 'caps' || 'smallCaps':
          caps = on;
        case 'vanish':
          hidden = on;
        case 'u':
          underline = v != 'none';
          dblUnder = v == 'double';
        case 'color':
          color = v == null || v == 'auto' ? null : v.toUpperCase();
        case 'highlight':
          back = highlightHex[v] ?? back;
        case 'shd':
          final f = wAttr(e, 'fill');
          back = f == null || f == 'auto' ? null : f.toUpperCase();
        case 'rFonts':
          font = wAttr(e, 'cs') ?? font;
          latin = wAttr(e, 'ascii') ?? wAttr(e, 'hAnsi') ?? latin;
        case 'sz':
          size = (double.tryParse(v ?? '') ?? size * 2) / 2;
        case 'szCs':
          sizeCs = (double.tryParse(v ?? '') ?? sizeCs * 2) / 2;
        case 'vertAlign':
          vert = v == 'baseline' ? null : v;
        case 'spacing':
          spacing = _tw(v);
      }
    }
  }
}

class _Para {
  String? jc;
  bool bidi = false, keepNext = false, keepLines = false, breakBefore = false, contextual = false;
  double left = 0, right = 0, first = 0, before = 0, after = 0, line = 1;

  /// auto / exact / atLeast.
  String rule = 'auto';
  String? num, fill, styleId;
  int lvl = 0, outline = 9;
  Map<String, _Side?> borders = {};
  List<(double, String, String)> tabs = [];
  _Para copy() => _Para()
    ..jc = jc
    ..bidi = bidi
    ..keepNext = keepNext
    ..keepLines = keepLines
    ..breakBefore = breakBefore
    ..contextual = contextual
    ..left = left
    ..right = right
    ..first = first
    ..before = before
    ..after = after
    ..line = line
    ..rule = rule
    ..num = num
    ..fill = fill
    ..styleId = styleId
    ..lvl = lvl
    ..outline = outline
    ..borders = {...borders}
    ..tabs = [...tabs];

  void read(XmlElement? p) {
    if (p == null) return;
    for (final e in p.childElements) {
      final v = wAttr(e, 'val');
      final on = !(v == '0' || v == 'false' || v == 'off');
      switch (e.localName) {
        case 'jc':
          jc = v;
        case 'bidi':
          bidi = on;
        case 'keepNext':
          keepNext = on;
        case 'keepLines':
          keepLines = on;
        case 'pageBreakBefore':
          breakBefore = on;
        case 'contextualSpacing':
          contextual = on;
        case 'outlineLvl':
          outline = int.tryParse(v ?? '') ?? 9;
        case 'ind':
          // left/right بالملفات القديمة = البداية/النهاية حسب اتجاه الفقرة
          final l = wAttr(e, 'start') ?? wAttr(e, 'left'), r = wAttr(e, 'end') ?? wAttr(e, 'right');
          if (l != null) left = _tw(l);
          if (r != null) right = _tw(r);
          if (wAttr(e, 'firstLine') != null) first = _tw(wAttr(e, 'firstLine'));
          if (wAttr(e, 'hanging') != null) first = -_tw(wAttr(e, 'hanging'));
        case 'spacing':
          if (wAttr(e, 'before') != null && wAttr(e, 'beforeAutospacing') != '1') before = _tw(wAttr(e, 'before'));
          if (wAttr(e, 'beforeAutospacing') == '1') before = 14;
          if (wAttr(e, 'after') != null && wAttr(e, 'afterAutospacing') != '1') after = _tw(wAttr(e, 'after'));
          if (wAttr(e, 'afterAutospacing') == '1') after = 14;
          final l = wAttr(e, 'line');
          if (l != null) {
            rule = wAttr(e, 'lineRule') ?? 'auto';
            line = rule == 'auto' ? (double.tryParse(l) ?? 240) / 240 : _tw(l);
          }
        case 'shd':
          final f = wAttr(e, 'fill');
          fill = f == null || f == 'auto' ? null : f.toUpperCase();
        case 'pBdr':
          for (final b in e.childElements) {
            borders[b.localName] = _Side.of(b);
          }
        case 'tabs':
          for (final t in e.childElements) {
            final at = _tw(wAttr(t, 'pos'));
            tabs.removeWhere((x) => (x.$1 - at).abs() < 0.1);
            if (wAttr(t, 'val') != 'clear') tabs.add((at, wAttr(t, 'val') ?? 'left', wAttr(t, 'leader') ?? 'none'));
          }
          tabs.sort((a, b) => a.$1.compareTo(b.$1));
        case 'numPr':
          final n = child(e, 'numId'), i = child(e, 'ilvl');
          if (n != null) num = wAttr(n, 'val') == '0' ? null : wAttr(n, 'val');
          if (i != null) lvl = int.tryParse(wAttr(i, 'val') ?? '') ?? 0;
      }
    }
  }
}

/// قطعة داخل الفقرة: نص، جدولة، سطر جديد، فاصل صفحة/عمود، صورة أو شكل بحجم معروف، أو حاشية.
class _Item {
  _Item.text(this.text, this.run, {this.url, this.field})
      : kind = 't',
        w = 0,
        h = 0,
        paint = null,
        note = null;
  _Item.mark(this.kind, this.run)
      : text = '',
        w = 0,
        h = 0,
        paint = null,
        url = null,
        note = null,
        field = null;
  _Item.box(this.w, this.h, this.paint, this.run)
      : kind = 'o',
        text = '',
        url = null,
        note = null,
        field = null;
  _Item.note(this.text, this.run, this.note)
      : kind = 't',
        w = 0,
        h = 0,
        paint = null,
        url = null,
        field = null;
  final String kind;
  String text;
  final _Run run;
  final double w, h;
  final void Function(_Ctx c, double x, double y)? paint;
  final String? url, note, field;

  /// يأخذ مقاس العربي وخطه (الفراغ يتبع الكلمة قبله).
  bool cs = false;
}

/// سياق رسم صفحة.
class _Ctx {
  _Ctx(this.g, this.page, this.h, this.number, this.total, this.pad);
  final PdfGraphics g;
  final PdfPage page;
  final double h;
  final int number, total;
  final PdfPad pad;
}

typedef _Paint = void Function(_Ctx c, double x, double y);

/// ما يُوضع عمودياً: سطر، صف جدول، أو مسافة.
class _Box {
  _Box(this.h, this.paint, {this.keep = false, this.gap = false, this.notes = const [], this.split, this.breakAfter, this.marks = const []});
  final double h;
  final _Paint? paint;

  /// يبقى مع ما بعده في الصفحة نفسها، و[gap] مسافة تُحذف في أول الصفحة.
  final bool keep, gap;
  final List<String> notes;

  /// صف جدول يمكن تقسيمه: الجزء الذي يسع [room] والباقي.
  final (_Box, _Box)? Function(double room)? split;

  /// 'page' أو 'column' بعد هذا العنصر.
  final String? breakAfter;
  int block = -1;
  final List<String> marks;
}

class _Section {
  double w = 595.3, h = 841.9, left = 90, right = 90, top = 72, bottom = 72, header = 35.4, footer = 35.4, gap = 35.4;
  int cols = 1;
  bool sep = false, titlePg = false, continuous = false, rtl = false;
  int? start;
  String fmt = 'decimal';
  final refs = <String, XmlElement>{};
  Map<String, _Side?> borders = {};
  bool borderFromText = true;
  String vAlign = 'top';
}

class _Page {
  _Page(this.s, this.number, this.first);
  final _Section s;
  final int number;
  final bool first;
  final items = <(double, double, _Paint)>[];
  final notes = <_Box>[];
  double notesH = 0;
}

class _Engine {
  _Engine(DocxPkg this._pkg, PdfFontBytes fonts) {
    doc = PdfDocument();
    kit = PdfTextKit(doc, fonts);
  }

  /// محرك الأسطر وحده على ملف PDF موجود (للشرائح).
  _Engine.lines(this.doc, this.kit) : _pkg = null;
  final DocxPkg? _pkg;
  DocxPkg get pkg => _pkg!;
  late final PdfDocument doc;
  late final PdfTextKit kit;

  final _styles = <String, XmlElement>{};
  String? _normal, _tableDefault;
  final _baseRun = _Run();
  final _basePara = _Para();
  late final _numbering = WNumbering(pkg);
  final _notes = <String, XmlElement>{};
  final _noteNo = <String, int>{};
  bool _sumGaps = false;

  /// مسافة «بعد» لآخر فقرة بُنيت.
  double _after = 0;
  final pages = <_Page>[];
  final marks = <String, int>{};
  String? _pageColor;
  bool _evenOdd = false;
  double _defTab = 36;
  String _part = 'word/document.xml';
  final _relCache = <String, Map<String, (String, String, bool)>>{};

  Future<WordPdfResult> run() async {
    _load();
    final body = pkg.body;
    final kids = body.childElements.toList();
    final last = _section(kids.where((e) => e.localName == 'sectPr').lastOrNull);
    // الأقسام: كل فقرة فيها sectPr تنهي قسماً
    final parts = <(_Section, List<(int, XmlElement)>)>[];
    var cur = <(int, XmlElement)>[];
    for (final (i, e) in kids.indexed) {
      if (e.localName == 'sectPr') continue;
      cur.add((i, e));
      final sp = e.localName == 'p' ? child(child(e, 'pPr') ?? e, 'sectPr') : null;
      if (sp != null) {
        parts.add((_section(sp, parts.lastOrNull?.$1), cur));
        cur = [];
      }
    }
    if (cur.isNotEmpty || parts.isEmpty) parts.add((_inherit(last, parts.lastOrNull?.$1), cur));
    final blockPages = List.filled(kids.length, 1);
    for (final (s, els) in parts) {
      _flow(s, els, blockPages);
    }
    for (var i = 1; i < blockPages.length; i++) {
      if (blockPages[i] < blockPages[i - 1]) blockPages[i] = blockPages[i - 1];
    }
    for (final p in pages) {
      _paint(p);
    }
    return WordPdfResult(await doc.save(), pages.length, blockPages, marks);
  }

  // ───────────── القراءة ─────────────

  void _load() {
    final d = pkg.has('word/styles.xml') ? pkg.xml('word/styles.xml')!.rootElement : null;
    if (d != null) {
      final def = child(d, 'docDefaults');
      final r = def == null ? null : child(def, 'rPrDefault'), p = def == null ? null : child(def, 'pPrDefault');
      _baseRun.read(r == null ? null : child(r, 'rPr'));
      _basePara.read(p == null ? null : child(p, 'pPr'));
      for (final s in d.childElements.where((e) => e.localName == 'style')) {
        final id = wAttr(s, 'styleId');
        if (id == null) continue;
        _styles[id] = s;
        final isDef = wAttr(s, 'default') == '1' || wAttr(s, 'default') == 'true';
        if (isDef && wAttr(s, 'type') == 'paragraph') _normal = id;
        if (isDef && wAttr(s, 'type') == 'table') _tableDefault = id;
      }
    }
    for (final (part, tag, k) in const [('word/footnotes.xml', 'footnote', 'f'), ('word/endnotes.xml', 'endnote', 'e')]) {
      if (!pkg.has(part)) continue;
      for (final e in pkg.xml(part)!.rootElement.childElements.where((e) => e.localName == tag)) {
        if (wAttr(e, 'type') == null || wAttr(e, 'type') == 'normal') _notes['$k${wAttr(e, 'id')}'] = e;
      }
    }
    final bg = child(pkg.document.rootElement, 'background');
    final c = bg == null ? null : wAttr(bg, 'color');
    if (c != null && RegExp(r'^[0-9A-Fa-f]{6}$').hasMatch(c)) _pageColor = c.toUpperCase();
    final set = pkg.has('word/settings.xml') ? pkg.xml('word/settings.xml')!.rootElement : null;
    if (set != null) {
      _evenOdd = _on(set, 'evenAndOddHeaders');
      final compat = child(set, 'compat');
      _sumGaps = compat != null && _on(compat, 'doNotUseHTMLParagraphAutoSpacing');
      if (child(set, 'defaultTabStop') case final t?) _defTab = math.max(8, _tw(wAttr(t, 'val'), 36));
    }
  }

  _Section _inherit(_Section s, _Section? prev) {
    if (prev != null) {
      for (final e in prev.refs.entries) {
        s.refs.putIfAbsent(e.key, () => e.value);
      }
    }
    return s;
  }

  _Section _section(XmlElement? e, [_Section? prev]) {
    final s = _Section();
    if (e == null) return _inherit(s, prev);
    final sz = child(e, 'pgSz'), m = child(e, 'pgMar'), c = child(e, 'cols'), b = child(e, 'pgBorders'), t = child(e, 'type'), pn = child(e, 'pgNumType');
    if (sz != null) {
      s.w = _tw(wAttr(sz, 'w'), s.w);
      s.h = _tw(wAttr(sz, 'h'), s.h);
    }
    if (m != null) {
      s
        ..left = _tw(wAttr(m, 'left') ?? wAttr(m, 'start'), s.left)
        ..right = _tw(wAttr(m, 'right') ?? wAttr(m, 'end'), s.right)
        ..top = _tw(wAttr(m, 'top'), s.top).abs()
        ..bottom = _tw(wAttr(m, 'bottom'), s.bottom).abs()
        ..header = _tw(wAttr(m, 'header'), s.header)
        ..footer = _tw(wAttr(m, 'footer'), s.footer);
    }
    if (c != null) {
      s
        ..cols = (int.tryParse(wAttr(c, 'num') ?? '') ?? 1).clamp(1, 12)
        ..gap = _tw(wAttr(c, 'space'), 35.4)
        ..sep = wAttr(c, 'sep') == '1' || wAttr(c, 'sep') == 'true';
    }
    if (b != null) {
      s
        ..borders = {for (final x in b.childElements) x.localName: _Side.of(x)}
        ..borderFromText = wAttr(b, 'offsetFrom') != 'page';
    }
    s
      ..titlePg = _on(e, 'titlePg')
      ..rtl = _on(e, 'bidi')
      ..continuous = t != null && wAttr(t, 'val') == 'continuous'
      ..start = pn == null ? null : int.tryParse(wAttr(pn, 'start') ?? '')
      ..fmt = pn == null ? 'decimal' : wAttr(pn, 'fmt') ?? 'decimal'
      ..vAlign = wAttr(child(e, 'vAlign') ?? e, 'val') ?? 'top';
    for (final r in e.childElements.where((x) => x.localName == 'headerReference' || x.localName == 'footerReference')) {
      final id = r.attributes.where((a) => a.name.local == 'id').firstOrNull?.value;
      final path = id == null ? null : _rel(id, 'word/document.xml');
      if (path != null && pkg.has(path)) s.refs['${r.localName[0]}${wAttr(r, 'type') ?? 'default'}'] = pkg.xml(path)!.rootElement;
    }
    return _inherit(s, prev);
  }

  String? _rel(String id, String part) {
    final m = _relCache[part] ??= pkg.relMap(part);
    final r = m[id];
    if (r == null) return null;
    if (r.$3) return r.$2;
    return r.$2.startsWith('/') ? r.$2.substring(1) : (r.$2.startsWith('../') ? r.$2.substring(3) : 'word/${r.$2}');
  }

  List<XmlElement> _chain(String? id) {
    final out = <XmlElement>[];
    var k = id;
    while (k != null && out.length < 20) {
      final s = _styles[k];
      if (s == null || out.contains(s)) break;
      out.add(s);
      final b = child(s, 'basedOn');
      k = b == null ? null : wAttr(b, 'val');
    }
    return out.reversed.toList();
  }

  // ───────────── الفقرة ─────────────

  (_Para, _Run) _paraProps(XmlElement p, {_Para? tableP, _Run? tableR}) {
    final pPr = child(p, 'pPr');
    final ps = pPr == null ? null : child(pPr, 'pStyle');
    final id = (ps == null ? null : wAttr(ps, 'val')) ?? _normal;
    final para = (tableP ?? _basePara).copy()..styleId = id;
    final run = (tableR ?? _baseRun).copy();
    for (final s in _chain(id)) {
      para.read(child(s, 'pPr'));
      run.read(child(s, 'rPr'));
    }
    final direct = _Para()..read(pPr);
    final num = pPr != null && child(pPr, 'numPr') != null ? direct.num : para.num;
    final lvl = pPr != null && child(pPr, 'numPr') != null ? direct.lvl : para.lvl;
    final l = _numbering.level(num, lvl);
    if (l != null) para.read(child(l, 'pPr'));
    para.read(pPr);
    para
      ..num = num
      ..lvl = lvl;
    return (para, run);
  }

  /// نص علامة القائمة للفقرة، ويعدّ.
  (String, _Run, String)? _marker(_Para p, _Run base) {
    final m = _numbering.next(p.num, p.lvl);
    if (m == null) return null;
    final r = base.copy()..read(child(m.lvl, 'rPr'));
    r.underline = false;
    // خطوط الرموز (Symbol) تُستبدل علاماتها بحروف عادية
    return m.bullet ? (m.text, r..font = null, m.suff) : (outDigits(m.text), r, m.suff);
  }

  /// محتوى الفقرة قطعاً بترتيب الكتابة. ما يُرسم فوق الصفحة بلا مكان في السطر (صور عائمة) يضاف إلى [floats].
  List<_Item> _items(XmlElement p, _Run base, List<(XmlElement, _Item)> floats, List<String> marksHere, double maxW) {
    final out = <_Item>[];
    String? instr;
    var phase = 0;
    void walk(XmlElement e, String? url) {
      for (final c in e.childElements) {
        switch (c.localName) {
          case 'r':
            final run = base.copy();
            final rPr = child(c, 'rPr');
            final rs = rPr == null ? null : child(rPr, 'rStyle');
            if (rs != null) {
              for (final s in _chain(wAttr(rs, 'val'))) {
                run.read(child(s, 'rPr'));
              }
            }
            run.read(rPr);
            if (run.hidden) continue;
            for (final k in c.childElements) {
              switch (k.localName) {
                case 'fldChar':
                  final t = wAttr(k, 'fldCharType');
                  if (t == 'begin') {
                    phase = 1;
                    instr = '';
                  } else if (t == 'separate') {
                    phase = 2;
                    final f = _fieldName(instr);
                    if (f != null) out.add(_Item.text('0', run, field: f));
                  } else if (t == 'end') {
                    if (phase == 1) {
                      final f = _fieldName(instr);
                      if (f != null) out.add(_Item.text('0', run, field: f));
                    }
                    phase = 0;
                    instr = null;
                  }
                case 'instrText':
                  instr = '${instr ?? ''}${k.innerText}';
                case 't':
                  if (phase == 1 || (phase == 2 && _fieldName(instr) != null)) break;
                  var t = k.innerText;
                  if (run.caps) t = t.toUpperCase();
                  if (t.isNotEmpty) out.add(_Item.text(t, run, url: url));
                case 'tab' || 'ptab':
                  out.add(_Item.mark('tab', run));
                case 'br':
                  final t = wAttr(k, 'type');
                  out.add(_Item.mark(t == 'page' ? 'page' : (t == 'column' ? 'column' : 'br'), run));
                case 'cr':
                  out.add(_Item.mark('br', run));
                case 'noBreakHyphen':
                  out.add(_Item.text('-', run));
                case 'sym':
                  final v = int.tryParse(wAttr(k, 'char') ?? '', radix: 16);
                  if (v != null) out.add(_Item.text(bulletText(String.fromCharCode(v)), run));
                case 'footnoteReference' || 'endnoteReference':
                  final id = '${k.localName[0]}${wAttr(k, 'id')}';
                  if (_notes.containsKey(id)) {
                    final n = _noteNo[id] ??= _noteNo.keys.where((x) => x[0] == id[0]).length + 1;
                    out.add(_Item.note(outDigits('$n'), run.copy()..vert = 'superscript', id));
                  }
                case 'footnoteRef' || 'endnoteRef':
                  out.add(_Item.text(_noteLabel, run.copy()..vert = 'superscript'));
                case 'drawing' || 'pict' || 'object' || 'AlternateContent':
                  final d = k.localName == 'AlternateContent' ? (elems(k, 'Choice').firstOrNull ?? k) : k;
                  _drawing(d, run, out, floats, maxW);
              }
            }
          case 'hyperlink':
            final id = c.attributes.where((a) => a.name.local == 'id').firstOrNull?.value;
            walk(c, id == null ? (wAttr(c, 'anchor') == null ? null : '#${wAttr(c, 'anchor')}') : _rel(id, _part));
          case 'fldSimple':
            final f = _fieldName(wAttr(c, 'instr'));
            if (f != null) {
              final r = base.copy()..read(elems(c, 'rPr').firstOrNull);
              out.add(_Item.text('0', r, field: f));
            } else {
              walk(c, url);
            }
          case 'bookmarkStart':
            if (wAttr(c, 'name') case final n?) marksHere.add(n);
          case 'ins' || 'smartTag' || 'customXml' || 'sdt' || 'sdtContent' || 'moveTo' || 'dir' || 'bdo':
            walk(c, url);
          case 'oMath' || 'oMathPara':
            final t = [for (final x in elems(c, 't')) x.innerText].join();
            if (t.isNotEmpty) out.add(_Item.text(t, base.copy()..italic = true));
        }
      }
    }

    walk(p, null);
    return out;
  }

  String _noteLabel = '';
  static String? _fieldName(String? i) {
    final n = i == null ? null : RegExp(r'^\s*([A-Za-z]+)').firstMatch(i)?[1]?.toUpperCase();
    return n == 'PAGE' || n == 'NUMPAGES' || n == 'SECTIONPAGES' ? n : null;
  }

  // ───────────── الصور والأشكال ─────────────

  void _drawing(XmlElement d, _Run run, List<_Item> out, List<(XmlElement, _Item)> floats, double maxW) {
    XmlElement? find(String n) => d.localName == n ? d : elems(d, n).firstOrNull;
    final anchor = find('anchor');
    final ext = find('extent');
    var w = (double.tryParse(ext?.getAttribute('cx') ?? '') ?? 0) / 12700, h = (double.tryParse(ext?.getAttribute('cy') ?? '') ?? 0) / 12700;
    _Paint? paint;
    final chart = d.descendants.whereType<XmlElement>().where((e) => e.localName == 'chart' && e.attributes.any((a) => a.name.local == 'id')).firstOrNull;
    final wsp = find('wsp'), blip = find('blip');
    if (chart != null) {
      final path = _rel(chart.attributes.firstWhere((a) => a.name.local == 'id').value, _part);
      final root = path == null || !pkg.has(path) ? null : pkg.xml(path)?.rootElement;
      final m = root == null ? null : chartOf(root, theme: _theme, framed: false);
      if (m != null) paint = (c, x, y) => drawChart(c.pad, m, x, y, w, h);
    } else if (blip != null && wsp == null) {
      final id = blip.attributes.where((a) => a.name.local == 'embed').firstOrNull?.value;
      paint = _image(id == null ? null : _rel(id, _part), () => (w, h));
    } else if (wsp != null) {
      paint = _shape(wsp, w, h);
    } else if (find('imagedata') case final im?) {
      // صورة بالصيغة القديمة (VML)
      final st = '${find('shape')?.getAttribute('style')}';
      (w, h) = (_css(st, 'width') ?? w, _css(st, 'height') ?? h);
      final id = im.attributes.where((a) => a.name.local == 'id').firstOrNull?.value;
      paint = _image(id == null ? null : _rel(id, _part), () => (w, h));
    } else if (find('textpath') case final tp?) {
      final st = '${find('shape')?.getAttribute('style')}';
      (w, h) = (_css(st, 'width') ?? 400, _css(st, 'height') ?? 130);
      final text = tp.getAttribute('string') ?? '', fill = (find('shape')?.getAttribute('fillcolor') ?? 'silver').replaceFirst('#', '');
      final rot = double.tryParse(RegExp(r'rotation:(-?\d+)').firstMatch(st)?[1] ?? '') ?? 0;
      final color = RegExp(r'^[0-9A-Fa-f]{6}$').hasMatch(fill) ? fill.toUpperCase() : 'C0C0C0';
      floats.add((d, _Item.box(w, h, (c, x, y) => _watermark(c, text, w, h, color, rot), run)));
      return;
    }
    if (paint == null || w <= 0 || h <= 0) return;
    if (anchor == null) {
      // أعرض من السطر: تصغر بنسبتها كما يعرضها وورد
      if (w > maxW + 1 && blip != null) {
        h = h * maxW / w;
        w = maxW;
      }
      out.add(_Item.box(w, h, paint, run));
    } else {
      floats.add((anchor, _Item.box(w, h, paint, run)));
    }
  }

  static double? _css(String style, String k) {
    final m = RegExp('(?:^|;)\\s*$k:([\\d.]+)(pt|in|cm|px)?').firstMatch(style);
    if (m == null) return null;
    final v = double.parse(m[1]!);
    return switch (m[2]) { 'in' => v * 72, 'cm' => v * 28.35, 'px' => v * 0.75, _ => v };
  }

  late final List<String> _theme = () {
    const def = ['FFFFFF', '000000', 'E7E6E6', '44546A', '4472C4', 'ED7D31', 'A5A5A5', 'FFC000', '5B9BD5', '70AD47', '0563C1', '954F72'];
    final p = pkg.parts.keys.where((k) => k.startsWith('word/theme/')).firstOrNull;
    final s = p == null ? null : elems(pkg.xml(p)!, 'clrScheme').firstOrNull;
    if (s == null) return def;
    const names = ['lt1', 'dk1', 'lt2', 'dk2', 'accent1', 'accent2', 'accent3', 'accent4', 'accent5', 'accent6', 'hlink', 'folHlink'];
    return [
      for (final (i, n) in names.indexed) (child(s, n)?.childElements.firstOrNull?.getAttribute('lastClr') ?? child(s, n)?.childElements.firstOrNull?.getAttribute('val') ?? def[i]).toUpperCase(),
    ];
  }();

  String? _fillOf(XmlElement? e) {
    final f = e == null ? null : child(e, 'solidFill');
    final c = f?.childElements.firstOrNull;
    if (c == null) return null;
    if (c.localName == 'srgbClr') return c.getAttribute('val')?.toUpperCase();
    if (c.localName == 'schemeClr') {
      const n = {'lt1': 0, 'bg1': 0, 'dk1': 1, 'tx1': 1, 'lt2': 2, 'bg2': 2, 'dk2': 3, 'tx2': 3, 'accent1': 4, 'accent2': 5, 'accent3': 6, 'accent4': 7, 'accent5': 8, 'accent6': 9};
      return _theme[n[c.getAttribute('val')] ?? 1];
    }
    return null;
  }

  final _imgs = <String, PdfImage?>{};
  _Paint? _image(String? path, (double, double) Function() size) {
    final b = path == null ? null : pkg.parts[path];
    if (b == null || b.isEmpty) return null;
    return (c, x, y) {
      final im = _imgs.putIfAbsent(path!, () {
        try {
          return PdfImage.file(doc, bytes: b);
        } catch (_) {
          return null; // صيغة لا يدعمها PDF (EMF): يبقى مكانها
        }
      });
      final (w, h) = size();
      if (im == null) {
        c.pad.line([(x, y), (x + w, y), (x + w, y + h), (x, y + h), (x, y)], 'BFBFBF', 0.5);
      } else {
        c.g.drawImage(im, x, c.h - y - h, w, h);
      }
    };
  }

  _Paint _shape(XmlElement wsp, double w, double h) {
    final sp = child(wsp, 'spPr'), fill = _fillOf(sp), ln = sp == null ? null : child(sp, 'ln');
    final border = ln == null ? null : _fillOf(ln), bw = (double.tryParse(ln?.getAttribute('w') ?? '') ?? 9525) / 12700;
    final geo = sp == null ? null : child(sp, 'prstGeom')?.getAttribute('prst');
    final tx = elems(wsp, 'txbxContent').firstOrNull, bp = child(wsp, 'bodyPr');
    double ins(String n, double d) => (double.tryParse(bp?.getAttribute(n) ?? '') ?? d * 12700) / 12700;
    final (li, ri, ti, bi) = (ins('lIns', 7.2), ins('rIns', 7.2), ins('tIns', 3.6), ins('bIns', 3.6));
    final part = _part;
    final boxes = tx == null ? const <_Box>[] : _blocks(tx.childElements, math.max(10, w - li - ri), part: part);
    final th = boxes.fold(0.0, (a, b) => a + b.h);
    return (c, x, y) {
      final pts = geo == 'roundRect' ? roundRectPoints(x, y, w, h, math.min(w, h) / 6) : [for (final (px, py) in shapePoints(geo ?? '') ?? const <(double, double)>[]) (x + px * w, y + py * h)];
      if (pts.isNotEmpty) {
        if (fill != null) c.pad.area(pts, fill);
        if (border != null) c.pad.line([...pts, pts.first], border, bw);
      } else if (geo == 'ellipse') {
        if (fill != null) {
          c.g
            ..setFillColor(pdfHex(fill))
            ..drawEllipse(x + w / 2, c.h - y - h / 2, w / 2, h / 2)
            ..fillPath();
        }
        if (border != null) {
          c.g
            ..setStrokeColor(pdfHex(border))
            ..setLineWidth(bw)
            ..drawEllipse(x + w / 2, c.h - y - h / 2, w / 2, h / 2)
            ..strokePath();
        }
      } else if (geo == 'line' || geo == 'straightConnector1') {
        c.pad.line([(x, y), (x + w, y + h)], border ?? '000000', bw);
      } else {
        if (fill != null) c.pad.rect(x, y, w, h, fill);
        if (border != null) c.pad.line([(x, y), (x + w, y), (x + w, y + h), (x, y + h), (x, y)], border, bw);
      }
      var at = y + switch (bp?.getAttribute('anchor')) { 'ctr' => math.max(ti, (h - th) / 2), 'b' => math.max(ti, h - th - bi), _ => ti };
      for (final b in boxes) {
        if (at + b.h > y + h + 2 && at > y + ti) break;
        b.paint?.call(c, x + li, at);
        at += b.h;
      }
    };
  }

  /// علامة مائية في وسط الصفحة خلف النص.
  void _watermark(_Ctx c, String text, double w, double h, String color, double rot) {
    final v = kit.visual(text, rtl: PdfTextKit.isRtl(text));
    final one = kit.width(v, 1, bold: true);
    if (one <= 0) return;
    final size = math.min(w / one, h);
    final pw = c.page.pageFormat.width;
    c.g
      ..saveContext()
      ..setTransform(Matrix4.translationValues(pw / 2, c.h / 2, 0)..rotateZ((rot > 180 ? 360 - rot : -rot) * math.pi / 180));
    // لون فاتح ثابت (وورد يرسمها نصف شفافة)
    final base = int.parse(color, radix: 16);
    int soft(int s) => (((base >> s) & 0xFF) + 255) ~/ 2;
    kit.draw(c.g, v, -one * size / 2, -size * 0.3, size, bold: true, color: PdfColor.fromInt(0xFF000000 | soft(16) << 16 | soft(8) << 8 | soft(0)));
    c.g.restoreContext();
  }

  // ───────────── الأسطر ─────────────

  double _sizeOf(_Run r, bool cs) => (cs ? r.sizeCs : r.size) * (r.vert == null ? 1 : 0.65);
  static final _arabic = RegExp('[\u0590-\u08FF\uFB1D-\uFEFC]');
  bool _naskh(_Run r, bool cs) => PdfTextKit.isNaskh(cs ? r.font ?? r.latin : r.latin ?? r.font);
  static bool _csOf(_Run r, String t) => r.cs || _arabic.hasMatch(t);

  /// ارتفاع السطر المفرد نسبة لحجم الخط، حسب الخط الأصلي.
  static double _lineOf(String? font) {
    final f = (font ?? '').toLowerCase();
    if (f.contains('simplified')) return 1.42;
    if (f.contains('traditional')) return 1.5;
    if (f.contains('sakkal') || f.contains('amiri') || f.contains('naskh')) return 1.55;
    if (f.contains('calibri') || f.isEmpty) return 1.22;
    return 1.15;
  }

  double _wordW(String t, _Run r, [bool? cs]) => t.isEmpty ? 0 : _runW(t, r, _arabic.hasMatch(t), cs ?? _csOf(r, t));

  /// أسطر الفقرة كصناديق.
  List<_Box> _paragraph(XmlElement p, double width, {String part = 'word/document.xml', _Para? tableP, _Run? tableR, String? prevStyle, String? nextStyle, double prevAfter = 0}) {
    final was = _part;
    _part = part;
    final (pp, base) = _paraProps(p, tableP: tableP, tableR: tableR);
    final floats = <(XmlElement, _Item)>[], here = <String>[];
    final items = _items(p, base, floats, here, math.max(20.0, width - pp.left - pp.right));
    _part = was;
    return _build(pp, base, items, floats, _marker(pp, _markRun(p, base)), here, width, prevStyle: prevStyle, nextStyle: nextStyle, prevAfter: prevAfter);
  }

  /// أسطر فقرة جاهزة الخصائص (من وورد أو من شريحة) كصناديق.
  List<_Box> _build(_Para pp, _Run base, List<_Item> items, List<(XmlElement, _Item)> floats, (String, _Run, String)? mark, List<String> here, double width, {String? prevStyle, String? nextStyle, double prevAfter = 0}) {
    final rtl = pp.bidi;
    final inner = math.max(20.0, width - pp.left - pp.right);
    final out = <_Box>[];
    final align = switch (pp.jc) { 'center' => 0, 'both' || 'distribute' || 'lowKashida' || 'mediumKashida' || 'highKashida' || 'thaiDistribute' => 2, 'end' || 'right' => 1, _ => -1 };
    // -1 بداية السطر، 0 وسط، 1 نهايته، 2 ضبط. و left/right بفقرة من اليمين معناهما البداية والنهاية كما في وورد
    final lines = _break(items, inner, pp, mark == null ? pp.first : _afterMark(mark, pp));
    final same = pp.contextual && prevStyle == pp.styleId;
    // وورد يأخذ الأكبر من «بعد» الفقرة السابقة و«قبل» هذه، لا مجموعهما (إلا بخيار توافق قديم)
    final before = same ? 0.0 : (_sumGaps ? pp.before : math.max(0.0, pp.before - prevAfter));
    if (before > 0) out.add(_Box(before, null, gap: true, keep: true));
    final blockFloats = <(XmlElement, _Item)>[];
    for (final f in floats) {
      final a = f.$1;
      final wraps = a.localName == 'anchor' && a.childElements.any((e) => const {'wrapSquare', 'wrapTight', 'wrapThrough', 'wrapTopAndBottom'}.contains(e.localName));
      if (wraps && a.getAttribute('behindDoc') != '1') blockFloats.add(f);
    }
    for (final (a, o) in blockFloats) {
      // النص لا يلتف حول الصورة العائمة هنا: توضع في مكانها الأفقي والنص تحتها
      final posH = child(a, 'positionH');
      final al = posH == null ? null : elems(posH, 'align').firstOrNull?.innerText;
      final off = (double.tryParse((posH == null ? null : elems(posH, 'posOffset').firstOrNull?.innerText) ?? '') ?? 0) / 12700;
      final x = switch (al) { 'right' || 'outside' => width - o.w, 'center' => (width - o.w) / 2, 'left' || 'inside' => 0.0, _ => off.clamp(0, math.max(0.0, width - o.w)).toDouble() };
      out.add(_Box(o.h + 6, (c, l, t) => o.paint!(c, l + x, t + 2)));
    }
    final free = [for (final f in floats) if (!blockFloats.contains(f)) f];
    final fill = pp.fill, bd = pp.borders;
    final hasBorder = bd.values.any((s) => s != null);
    for (var i = 0; i < lines.length; i++) {
      final ln = lines[i];
      var asc = 0.0, desc = 0.0, text = 0.0;
      void grow(_Run r, bool cs) {
        final s = cs ? r.sizeCs : r.size;
        text = math.max(text, s * _lineOf(cs ? r.font ?? r.latin : r.latin ?? r.font));
        asc = math.max(asc, s);
      }

      for (final q in ln.items) {
        if (q.kind == 'o') {
          asc = math.max(asc, q.h);
          desc = math.max(desc, 2);
          text = math.max(text, q.h + 2);
        } else {
          grow(q.run, q.cs);
        }
      }
      if (ln.items.isEmpty) grow(base, rtl);
      if (i == 0 && mark != null) grow(mark.$2, _csOf(mark.$2, mark.$1));
      final hasObj = ln.items.any((q) => q.kind == 'o');
      var h = switch (pp.rule) { 'exact' => pp.line, 'atLeast' => math.max(pp.line, text), _ => hasObj ? math.max(text, text * math.min(pp.line, 1.15)) : text * pp.line };
      if (h < 1) h = 1;
      final top = i == 0 && hasBorder && bd['top'] != null ? bd['top']!.space + bd['top']!.width : 0.0, bot = i == lines.length - 1 && hasBorder && bd['bottom'] != null ? bd['bottom']!.space + bd['bottom']!.width : 0.0;
      final last = i == lines.length - 1, h0 = h;
      out.add(_Box(
        h + top + bot,
        (c, x, y) {
          if (fill != null) c.pad.rect(x + (rtl ? pp.right : pp.left) - 2, y, inner + 4, h0 + top + bot, fill);
          if (hasBorder) {
            final xa = x + (rtl ? pp.right : pp.left) - 4, xb = xa + inner + 8;
            if (i == 0) _rule(c, xa, y, xb, y, bd['top']);
            if (last) _rule(c, xa, y + h0 + top + bot, xb, y + h0 + top + bot, bd['bottom']);
            _rule(c, xa, y, xa, y + h0 + top + bot, bd['left'] ?? bd['start']);
            _rule(c, xb, y, xb, y + h0 + top + bot, bd['right'] ?? bd['end']);
          }
          if (i == 0) {
            for (final (a, o) in free) {
              _float(c, a, o, x, y, width);
            }
          }
          // خط الكتابة: النص في أعلى السطر والزيادة تحته كما في وورد
          final baseY = y + top + (hasObj ? math.max(asc, h0 - desc - asc * 0.02) : (pp.rule == 'exact' ? h0 * 0.8 : text * 0.79 + (h0 - text) * (pp.line > 1 && pp.rule == 'auto' ? 0.9 : 0.5)));
          _paintLine(c, ln, x, baseY, width, inner, pp, rtl, align == 2 && (last || ln.hard) ? -1 : align, i == 0 ? mark : null, i == 0);
        },
        keep: pp.keepNext || (pp.keepLines && !last) || (i == 0 && lines.length > 1) || (i == lines.length - 2 && lines.length > 2),
        notes: [for (final q in ln.items) if (q.note != null) q.note!],
        breakAfter: ln.breakAfter,
        marks: i == 0 ? here : const [],
      ));
    }
    final after = pp.contextual && nextStyle == pp.styleId ? 0.0 : pp.after;
    _after = after;
    if (after > 0) out.add(_Box(after, null, gap: true));
    if (pp.breakBefore) out.insert(0, _Box(0, null, breakAfter: 'pageBefore'));
    return out;
  }

  /// علامة الفقرة نفسها قد تحمل تنسيقاً للرقم.
  _Run _markRun(XmlElement p, _Run base) {
    final pPr = child(p, 'pPr');
    return base.copy()..read(pPr == null ? null : child(pPr, 'rPr'));
  }

  void _float(_Ctx c, XmlElement a, _Item o, double x, double y, double width) {
    if (a.localName != 'anchor') return o.paint!(c, x, y);
    final s = _paintSection;
    double pos(XmlElement? e, bool horizontal, double size) {
      final from = e?.getAttribute('relativeFrom') ?? (horizontal ? 'column' : 'paragraph');
      final al = e == null ? null : elems(e, 'align').firstOrNull?.innerText;
      final off = (double.tryParse((e == null ? null : elems(e, 'posOffset').firstOrNull?.innerText) ?? '') ?? 0) / 12700;
      final (start, room) = horizontal
          ? switch (from) { 'page' => (0.0, s.w), 'margin' => (s.left, s.w - s.left - s.right), 'rightMargin' => (s.w - s.right, s.right), 'leftMargin' => (0.0, s.left), _ => (x, width) }
          : switch (from) { 'page' => (0.0, s.h), 'margin' => (s.top, s.h - s.top - s.bottom), 'topMargin' => (0.0, s.top), 'bottomMargin' => (s.h - s.bottom, s.bottom), _ => (y, size) };
      return start + switch (al) { 'center' => (room - size) / 2, 'right' || 'bottom' || 'outside' => room - size, 'left' || 'top' || 'inside' => 0.0, _ => off };
    }

    o.paint!(c, pos(child(a, 'positionH'), true, o.w), pos(child(a, 'positionV'), false, o.h));
  }

  late _Section _paintSection;

  void _rule(_Ctx c, double x1, double y1, double x2, double y2, _Side? s) {
    if (s == null) return;
    final w = math.max(0.25, s.width);
    if (s.style == 'double' || s.style.startsWith('thin') || s.style == 'triple') {
      final d = y1 == y2 ? (0.0, w) : (w, 0.0);
      for (final k in [-1, 1]) {
        c.pad.line([(x1 + d.$1 * k, y1 + d.$2 * k), (x2 + d.$1 * k, y2 + d.$2 * k)], s.color, s.style.startsWith('thinThick') && k == 1 ? w * 1.5 : w * 0.7);
      }
      return;
    }
    c.g.setLineDashPattern(switch (s.style) { 'dashed' || 'dashSmallGap' => [w * 4, w * 2], 'dotted' => [w, w * 1.5], 'dotDash' => [w * 4, w * 2, w, w * 2], 'dotDotDash' => [w * 4, w * 2, w, w * 2, w, w * 2], _ => const [] });
    c.pad.line([(x1, y1), (x2, y2)], s.color, w);
    c.g.setLineDashPattern();
  }

  /// يقسم القطع إلى أسطر. موقع الجدولة يُحسب عند الرسم أيضاً بنفس القاعدة.
  List<_Line> _break(List<_Item> items, double inner, _Para pp, double first) {
    final lines = <_Line>[];
    var cur = _Line(), used = math.max(-pp.left, first), start = used;
    void next({bool hard = false, String? brk}) {
      cur
        ..hard = hard
        ..breakAfter = brk;
      // المسافات في آخر السطر لا تُحسب في المحاذاة
      while (cur.items.isNotEmpty && cur.items.last.kind == 't' && cur.items.last.text.trim().isEmpty && !hard && cur.items.last.note == null) {
        cur.items.removeLast();
      }
      lines.add(cur);
      cur = _Line();
      used = 0;
      start = 0;
    }

    void put(_Item i, double w) {
      cur.items.add(i);
      used += w;
    }

    // كلمة واحدة قد تتكوّن من عدة قطع بتنسيقات مختلفة: تنتقل كلها معاً
    final atoms = <(List<_Item>, double)>[];
    void flush(List<_Item> word) {
      if (word.isEmpty) return;
      atoms.add(([...word], word.fold(0.0, (a, q) => a + _itemW(q))));
      word.clear();
    }

    final word = <_Item>[];
    var lastCs = pp.bidi;
    for (final it in items) {
      if (it.kind == 't') it.cs = _csOf(it.run, it.text);
      if (it.kind != 't') {
        flush(word);
        atoms.add(([it], it.w));
        continue;
      }
      if (it.note != null || it.field != null) {
        word.add(it);
        continue;
      }
      for (final m in RegExp(r'[^ \u200B]+|[ \u200B]+').allMatches(it.text.replaceAll('\n', ' '))) {
        final q = _Item.text(outDigits(m[0]!), it.run, url: it.url);
        final blank = m[0]!.codeUnitAt(0) == 0x20 || m[0]!.codeUnitAt(0) == 0x200B;
        q.cs = lastCs = it.run.cs || (blank ? lastCs : _arabic.hasMatch(q.text));
        if (blank) {
          flush(word);
          atoms.add(([q], _itemW(q)));
        } else {
          word.add(q);
        }
      }
    }
    flush(word);
    for (final (group, w) in atoms) {
      final it = group.first;
      switch (it.kind) {
        case 'br':
          next(hard: true);
          continue;
        case 'page' || 'column':
          next(hard: true, brk: it.kind);
          continue;
        case 'tab':
          final t = _tabStop(pp, used + pp.left);
          if (t.$1 - pp.left > inner + 0.5 && cur.items.isNotEmpty && t.$2 != 'right' && t.$2 != 'end') {
            next();
            continue;
          }
          cur.items.add(it);
          if (t.$2 == 'left' || t.$2 == 'start' || t.$2 == 'num') used = t.$1 - pp.left;
          continue;
      }
      final space = group.length == 1 && it.kind == 't' && it.text.trim().isEmpty;
      if (space) {
        if (used > start || lines.isEmpty) put(it, w);
        continue;
      }
      if (used + w > inner + 0.05 && used > start + 0.01) next();
      if (w > inner && it.kind == 't') {
        // كلمة أطول من السطر تُقسم
        for (final q in group) {
          var rest = q.text;
          while (rest.isNotEmpty) {
            var k = rest.length;
            while (k > 1 && used + _wordW(rest.substring(0, k), q.run, q.cs) > inner) {
              k--;
            }
            final piece = _Item.text(rest.substring(0, k), q.run, url: q.url)..cs = q.cs;
            put(piece, _itemW(piece));
            rest = rest.substring(k);
            if (rest.isNotEmpty) next();
          }
        }
        continue;
      }
      for (final q in group) {
        put(q, _itemW(q));
      }
    }
    if (cur.items.isNotEmpty || lines.isEmpty || (lines.last.hard && lines.last.breakAfter == null)) {
      cur.hard = false;
      lines.add(cur);
    }
    return lines;
  }

  double _itemW(_Item q) => q.kind == 'o' ? q.w : (q.kind == 't' ? _wordW(q.field == null ? q.text : '00', q.run, q.cs) : 0);

  /// أول توقف جدولة بعد [at] (من هامش البداية): مكانه ونوعه ونقاطه.
  (double, String, String) _tabStop(_Para p, double at) {
    for (final t in p.tabs) {
      if (t.$1 > at + 0.5 && t.$2 != 'bar') return t;
    }
    if (p.first < 0 && p.left > at + 0.5) return (p.left, 'left', 'none');
    return (((at + 0.5) / _defTab).floor() * _defTab + _defTab, 'left', 'none');
  }

  /// بداية نص الفقرة بعد علامة القائمة (من هامش البداية للنص).
  double _afterMark((String, _Run, String) m, _Para pp) {
    final end = pp.first + _wordW(m.$1, m.$2);
    return switch (m.$3) { 'nothing' => end, 'space' => end + _wordW(' ', m.$2), _ => end <= 0.01 ? 0 : _tabStop(pp, end + pp.left).$1 - pp.left };
  }

  void _paintLine(_Ctx c, _Line ln, double x, double baseY, double width, double inner, _Para pp, bool rtl, int align, (String, _Run, String)? mark, bool firstLine) {
    // الإحداثي من جهة البداية: 0 = هامش البداية للنص
    double px(double from, double w) => rtl ? x + width - pp.left - from - w : x + pp.left + from;
    var at = firstLine ? pp.first : 0.0;
    if (mark != null && mark.$1.isNotEmpty) {
      final w = _wordW(mark.$1, mark.$2);
      _paintText(c, mark.$1, mark.$2, px(at, w), baseY, w, rtl, null);
      at = _afterMark(mark, pp);
    }
    // المقاطع بين الجدولات
    final segs = <List<_Item>>[[]];
    for (final q in ln.items) {
      q.kind == 'tab' ? segs.add([]) : segs.last.add(q);
    }
    for (final s in segs.take(segs.length)) {
      for (final q in s) {
        if (q.field != null) q.text = outDigits(q.field == 'PAGE' ? numberText(c.number, _paintSection.fmt) : '${c.total}');
      }
    }
    double segW(List<_Item> s) => s.fold(0.0, (a, q) => a + (q.kind == 'o' ? q.w : _wordW(q.text, q.run, q.cs)));
    for (var i = 0; i < segs.length; i++) {
      final s = segs[i];
      var w = segW(s);
      if (i > 0) {
        final t = _tabStop(pp, at + pp.left);
        final stop = t.$1 - pp.left, from = at;
        at = switch (t.$2) { 'right' || 'end' => math.max(at, math.min(stop, inner) - w), 'center' => math.max(at, stop - w / 2), _ => math.min(stop, math.max(at, inner - w)) };
        if (t.$3 != 'none' && at - from > 6) {
          final dots = switch (t.$3) { 'hyphen' => '-', 'underscore' => '_', _ => '.' }, r = ln.items.where((q) => q.kind != 'o').firstOrNull?.run ?? (_Run()..size = 10);
          final one = _wordW(dots, r), n = ((at - from - 4) / one).floor();
          if (n > 0) _paintText(c, dots * n, r.copy()..underline = false, px(from + 2, one * n), baseY, one * n, false, null);
        }
      }
      var extra = 0.0;
      if (segs.length == 1 && align != -1) {
        // المسافات الأخيرة لا تدخل في المحاذاة
        var tail = 0.0;
        for (final q in s.reversed) {
          if (q.kind != 't' || q.text.trim().isNotEmpty) break;
          tail += _wordW(q.text, q.run, q.cs);
        }
        final slack = inner - at - (w - tail);
        if (align == 0) at += slack / 2;
        if (align == 1) at += slack;
        if (align == 2 && slack > 0) {
          final gaps = s.where((q) => q.kind == 't' && q.text.trim().isEmpty).fold(0, (a, q) => a + q.text.length) - (tail > 0 ? s.last.text.length : 0);
          if (gaps > 0) {
            extra = slack / gaps;
            w += slack;
          }
        }
      }
      _paintSegment(c, s, px(at, w), baseY, rtl, extra, w);
      at += w;
    }
  }

  void _paintSegment(_Ctx c, List<_Item> s, double x, double baseY, bool rtl, double extra, double width) {
    if (s.isEmpty) return;
    // نص المقطع كاملاً لترتيبه، والكائنات بحرف محايد
    final sb = StringBuffer(), owner = <int>[], cuts = <int>{};
    for (final (i, q) in s.indexed) {
      cuts.add(sb.length);
      final t = q.kind == 'o' ? '\uFFFC' : q.text;
      sb.write(t);
      owner.addAll(List.filled(t.length, i));
    }
    final text = '$sb';
    // الكلمات المتجاورة بنفس التنسيق تُرسم معاً (بلا ضبط): حروفها متصلة والملف أصغر
    if (extra == 0) {
      for (var i = 1; i < s.length; i++) {
        if (s[i].kind == 't' && s[i - 1].kind == 't' && identical(s[i].run, s[i - 1].run) && s[i].cs == s[i - 1].cs && s[i].url == s[i - 1].url) cuts.remove(owner.indexOf(i));
      }
    }
    final runs = bidiRuns(text, rtl: rtl, cuts: cuts);
    double widthOf(({int start, int end, bool rtl}) r) {
      final q = s[owner[r.start]];
      if (q.kind == 'o') return q.w;
      final t = text.substring(r.start, r.end), w = _runW(t, q.run, r.rtl, q.cs);
      return extra > 0 && t.trim().isEmpty ? w + extra * t.length : w;
    }

    // الكلمات المرسومة معاً قد تختلف عن مجموعها منفصلة بجزء من النقطة: السطر العربي يبقى ملتصقاً بهامشه الأيمن
    var at = rtl ? x + width - runs.fold<double>(0, (a, r) => a + widthOf(r)) : x;
    for (final r in runs) {
      final q = s[owner[r.start]];
      if (q.kind == 'o') {
        q.paint!(c, at, baseY - q.h);
        at += q.w;
        continue;
      }
      final t = text.substring(r.start, r.end);
      final w = widthOf(r);
      _paintText(c, t, q.run, at, baseY, w, r.rtl, q.url, q.cs);
      at += w;
    }
  }

  double _runW(String t, _Run r, bool rtl, bool cs) => kit.width(kit.visual(t, rtl: rtl), _sizeOf(r, cs), bold: cs ? r.boldCs : r.bold, naskh: _naskh(r, cs), scale: PdfTextKit.latinScale(r.latin ?? r.font)) + r.spacing * t.length;

  void _paintText(_Ctx c, String t, _Run r, double x, double baseY, double w, bool rtl, String? url, [bool? csIn]) {
    final cs = csIn ?? _csOf(r, t), size = _sizeOf(r, cs);
    if (r.back != null) c.pad.rect(x, baseY - size * 0.95, w, size * 1.3, r.back!);
    final up = r.vert == 'superscript' ? size * 0.5 : (r.vert == 'subscript' ? -size * 0.2 : 0.0);
    final color = pdfHex(r.color != null && r.color!.length == 6 ? r.color! : '000000');
    if (t.trim().isNotEmpty) {
      kit.draw(c.g, kit.visual(t, rtl: rtl), x, c.h - baseY + up, size, bold: cs ? r.boldCs : r.bold, italic: cs ? r.italicCs : r.italic, color: color, naskh: _naskh(r, cs), scale: PdfTextKit.latinScale(r.latin ?? r.font));
    }
    if (r.underline || r.strike) {
      final hex = r.color ?? '000000';
      if (r.underline) c.pad.line([(x, baseY + size * 0.14), (x + w, baseY + size * 0.14)], hex, size * 0.055);
      if (r.dblUnder) c.pad.line([(x, baseY + size * 0.26), (x + w, baseY + size * 0.26)], hex, size * 0.055);
      if (r.strike) c.pad.line([(x, baseY - size * 0.28), (x + w, baseY - size * 0.28)], hex, size * 0.055);
    }
    if (url != null && !url.startsWith('#') && RegExp(r'^(https?|mailto|tel):').hasMatch(url) && t.trim().isNotEmpty) {
      PdfAnnot(c.page, PdfAnnotUrlLink(rect: PdfRect(x, c.h - baseY - size * 0.25, w, size * 1.2), url: url));
    }
  }

  // ───────────── الجداول ─────────────

  String? _styleOf(XmlElement? p) {
    if (p == null || p.localName != 'p') return null;
    final pr = child(p, 'pPr'), s = pr == null ? null : child(pr, 'pStyle');
    return (s == null ? null : wAttr(s, 'val')) ?? _normal;
  }

  List<_Box> _blocks(Iterable<XmlElement> els, double width, {String part = 'word/document.xml', _Para? tableP, _Run? tableR}) {
    final out = <_Box>[];
    String? prev;
    var gap = 0.0;
    final list = els.toList();
    for (final (i, e) in list.indexed) {
      switch (e.localName) {
        case 'p':
          out.addAll(_paragraph(e, width, part: part, tableP: tableP, tableR: tableR, prevStyle: prev, prevAfter: gap, nextStyle: _styleOf(list.elementAtOrNull(i + 1))));
          prev = _styleOf(e);
          gap = _after;
        case 'tbl':
          out.addAll(_table(e, width, part));
          prev = null;
          gap = 0;
        case 'sdt':
          out.addAll(_blocks(child(e, 'sdtContent')?.childElements ?? const <XmlElement>[], width, part: part, tableP: tableP, tableR: tableR));
        case 'customXml' || 'ins' || 'moveTo':
          out.addAll(_blocks(e.childElements, width, part: part, tableP: tableP, tableR: tableR));
      }
    }
    return out;
  }

  List<_Box> _table(XmlElement t, double width, String part) {
    final pr = child(t, 'tblPr');
    final ts = pr == null ? null : child(pr, 'tblStyle');
    final chain = _chain((ts == null ? null : wAttr(ts, 'val')) ?? _tableDefault);
    final baseP = _basePara.copy(), baseR = _baseRun.copy();
    final borders = <String, _Side?>{}, cond = <String, List<XmlElement>>{};
    var mar = <String, double>{'left': 5.4, 'right': 5.4, 'top': 0, 'bottom': 0};
    void margins(XmlElement? m, Map<String, double> into) {
      for (final e in m?.childElements ?? const <XmlElement>[]) {
        final n = switch (e.localName) { 'start' => 'left', 'end' => 'right', _ => e.localName };
        if (into.containsKey(n) || into != mar) into[n] = _tw(wAttr(e, 'w'));
      }
    }

    void tbl(XmlElement? p) {
      if (p == null) return;
      for (final b in child(p, 'tblBorders')?.childElements ?? const <XmlElement>[]) {
        borders[switch (b.localName) { 'start' => 'left', 'end' => 'right', _ => b.localName }] = _Side.of(b);
      }
      margins(child(p, 'tblCellMar'), mar);
    }

    for (final s in chain) {
      baseP.read(child(s, 'pPr'));
      baseR.read(child(s, 'rPr'));
      tbl(child(s, 'tblPr'));
      for (final c in s.childElements.where((e) => e.localName == 'tblStylePr')) {
        (cond[wAttr(c, 'type') ?? ''] ??= []).add(c);
      }
    }
    // داخل الجدول: مسافات المستند الافتراضية بعد الفقرة لا تُطبق إذا ألغاها نمط الجدول
    tbl(pr);
    final look = pr == null ? null : child(pr, 'tblLook');
    final lv = int.tryParse(look == null ? '' : wAttr(look, 'val') ?? '', radix: 16) ?? 0x04A0;
    bool flag(String n, int bit) => (look == null ? null : wAttr(look, n)) != null ? wAttr(look!, n) == '1' : (lv & bit) != 0;
    final firstRow = flag('firstRow', 0x20), lastRow = flag('lastRow', 0x40), firstCol = flag('firstColumn', 0x80), lastCol = flag('lastColumn', 0x100), hBand = !flag('noHBand', 0x200), vBand = !flag('noVBand', 0x400);
    final rtl = _on(pr, 'bidiVisual');
    final rows = <XmlElement>[
      for (final e in t.childElements)
        if (e.localName == 'tr') e else if (e.localName == 'sdt') ...elems(e, 'tr').where((x) => x.parentElement?.parentElement == e),
    ];
    var grid = [for (final g in child(t, 'tblGrid')?.childElements ?? const <XmlElement>[]) if (g.localName == 'gridCol') _tw(wAttr(g, 'w'))];
    int span(XmlElement tc) {
      final p = child(tc, 'tcPr'), g = p == null ? null : child(p, 'gridSpan');
      return math.max(1, int.tryParse(g == null ? '' : wAttr(g, 'val') ?? '') ?? 1);
    }

    List<XmlElement> cells(XmlElement r) => [
          for (final e in r.childElements)
            if (e.localName == 'tc') e else if (e.localName == 'sdt') ...elems(e, 'tc').where((x) => x.parentElement?.parentElement == e),
        ];
    final cols = rows.fold(grid.length, (m, r) => math.max(m, cells(r).fold(0, (a, c) => a + span(c))));
    if (cols == 0 || rows.isEmpty) return const [];
    while (grid.length < cols) {
      grid.add(0);
    }
    if (grid.every((w) => w <= 0.5)) grid = List.filled(cols, width / cols);
    final blank = grid.where((w) => w <= 0).length;
    if (blank > 0) {
      final rest = math.max(20.0 * blank, width - grid.fold(0.0, (a, b) => a + b)) / blank;
      grid = [for (final w in grid) w <= 0 ? rest : w];
    }
    var total = grid.fold(0.0, (a, b) => a + b);
    final tw = pr == null ? null : child(pr, 'tblW');
    final type = tw == null ? null : wAttr(tw, 'type');
    double? want;
    if (type == 'pct') want = width * (double.tryParse((wAttr(tw!, 'w') ?? '').replaceAll('%', '')) ?? 5000) / ((wAttr(tw, 'w') ?? '').contains('%') ? 100 : 5000);
    if (type == 'dxa' && _tw(wAttr(tw!, 'w')) > 10) want = _tw(wAttr(tw, 'w'));
    if (want == null && total > width + 12) want = width;
    if (want != null && want > 0) {
      final k = want / total;
      grid = [for (final w in grid) w * k];
      total = want;
    }
    final jcEl = pr == null ? null : child(pr, 'jc'), jc = jcEl == null ? null : wAttr(jcEl, 'val');
    final indEl = pr == null ? null : child(pr, 'tblInd'), ind = indEl == null ? 0.0 : _tw(wAttr(indEl, 'w'));
    final center = jc == 'center', atEnd = jc == (rtl ? 'left' : 'right') || jc == 'end';
    final x0 = center ? (width - total) / 2 : (rtl != atEnd ? width - total + (rtl && !atEnd ? mar['left']! - ind : 0) : -mar['left']! + ind);
    // محتوى كل خلية
    final n = rows.length;
    final cellsOf = <List<_Cell>>[];
    for (var r = 0; r < n; r++) {
      final list = <_Cell>[];
      var g = 0;
      final trPr = child(rows[r], 'trPr');
      final gb = trPr == null ? null : child(trPr, 'gridBefore');
      if (gb != null) g = int.tryParse(wAttr(gb, 'val') ?? '') ?? 0;
      for (final tc in cells(rows[r])) {
        final sp = math.min(span(tc), math.max(1, cols - g));
        final p = child(tc, 'tcPr');
        final cp = baseP.copy(), cr = baseR.copy();
        String? fill;
        final cb = <String, _Side?>{};
        void apply(String k) {
          for (final c in cond[k] ?? const <XmlElement>[]) {
            cp.read(child(c, 'pPr'));
            cr.read(child(c, 'rPr'));
            final q = child(c, 'tcPr'), sh = q == null ? null : child(q, 'shd');
            if (sh != null) fill = _shade(sh) ?? fill;
            for (final b in (q == null ? null : child(q, 'tcBorders'))?.childElements ?? const <XmlElement>[]) {
              cb[switch (b.localName) { 'start' => 'left', 'end' => 'right', _ => b.localName }] = _Side.of(b);
            }
          }
        }

        final body = r - (firstRow ? 1 : 0);
        if (vBand) apply((g - (firstCol ? 1 : 0)).isEven ? 'band1Vert' : 'band2Vert');
        if (hBand && !(firstRow && r == 0)) apply(body.isEven ? 'band1Horz' : 'band2Horz');
        if (lastCol && g + sp >= cols) apply('lastCol');
        if (firstCol && g == 0) apply('firstCol');
        if (lastRow && r == n - 1) apply('lastRow');
        if (firstRow && r == 0) apply('firstRow');
        final sh = p == null ? null : child(p, 'shd');
        if (sh != null) fill = _shade(sh);
        for (final b in (p == null ? null : child(p, 'tcBorders'))?.childElements ?? const <XmlElement>[]) {
          cb[switch (b.localName) { 'start' => 'left', 'end' => 'right', _ => b.localName }] = _Side.of(b);
        }
        final m = {...mar};
        margins(p == null ? null : child(p, 'tcMar'), m);
        final w = grid.sublist(g, math.min(cols, g + sp)).fold(0.0, (a, b) => a + b);
        final vm = p == null ? null : child(p, 'vMerge'), merge = vm == null ? null : (wAttr(vm, 'val') == 'restart' ? 'restart' : 'continue');
        final va = p == null ? null : child(p, 'vAlign'), td = p == null ? null : child(p, 'textDirection');
        final vertical = td != null && const {'btLr', 'tbRl'}.contains(wAttr(td, 'val'));
        final trH = trPr == null ? null : child(trPr, 'trHeight'), rh = trH == null ? 0.0 : _tw(wAttr(trH, 'val'));
        final boxes = merge == 'continue' ? <_Box>[] : _blocks(tc.childElements, vertical ? math.max(30, rh - 6) : math.max(8, w - m['left']! - m['right']!), part: part, tableP: cp, tableR: cr);
        list.add(_Cell(g, sp, w, boxes, fill, cb, m, merge, va == null ? 'top' : wAttr(va, 'val') ?? 'top', vertical ? wAttr(td, 'val') : null));
        g += sp;
      }
      cellsOf.add(list);
    }
    // ارتفاع الصفوف، والخلية المدمجة عمودياً توزّع زيادتها على آخر صف
    final heights = <double>[];
    for (var r = 0; r < n; r++) {
      final trPr = child(rows[r], 'trPr'), h = trPr == null ? null : child(trPr, 'trHeight');
      final v = h == null ? 0.0 : _tw(wAttr(h, 'val')), exact = h != null && wAttr(h, 'hRule') == 'exact';
      var need = 0.0;
      for (final c in cellsOf[r]) {
        if (c.merge == null) need = math.max(need, c.need);
      }
      heights.add(exact ? v : math.max(v, math.max(need, 4)));
    }
    int endOf(int r, _Cell c) {
      var e = r;
      while (e + 1 < n && cellsOf[e + 1].any((x) => x.g == c.g && x.merge == 'continue')) {
        e++;
      }
      return e;
    }

    for (var r = 0; r < n; r++) {
      for (final c in cellsOf[r].where((c) => c.merge == 'restart')) {
        final e = endOf(r, c), have = heights.sublist(r, e + 1).fold(0.0, (a, b) => a + b);
        if (c.need > have) heights[e] += c.need - have;
      }
    }
    _Side? side(_Cell c, int r, String s) {
      if (c.borders.containsKey(s)) return c.borders[s];
      final edge = switch (s) { 'top' => r == 0, 'bottom' => r == n - 1, 'left' => c.g == 0, _ => c.g + c.span >= cols };
      return edge ? borders[s] : borders[s == 'top' || s == 'bottom' ? 'insideH' : 'insideV'];
    }

    _Box row(int r, List<_Cell> cs, double h, {bool cut = false}) {
      late final _Box b;
      final trPr = child(rows[r], 'trPr');
      final whole = _on(trPr, 'cantSplit') || cs.any((c) => c.merge != null || c.vertical != null);
      b = _Box(
        h,
        (c, x, y) {
          final left = x + x0;
          double cx(_Cell q) {
            final from = grid.take(q.g).fold(0.0, (a, b) => a + b);
            return rtl ? left + total - from - q.w : left + from;
          }

          double tall(_Cell q) => q.merge == 'restart' ? heights.sublist(r, endOf(r, q) + 1).fold(0.0, (a, b) => a + b) : h;
          for (final q in cs) {
            if (q.merge == 'continue') continue;
            if (q.fill != null) c.pad.rect(cx(q), y, q.w, tall(q), q.fill!);
          }
          for (final q in cs) {
            final a = cx(q), e = a + q.w;
            final startX = rtl ? e : a, endX = rtl ? a : e;
            if (q.merge != 'continue') _rule(c, a, y, e, y, side(q, r, 'top'));
            final open = r + 1 < n && cellsOf[r + 1].any((z) => z.g == q.g && z.merge == 'continue');
            if (!open) _rule(c, a, y + h, e, y + h, side(q, r, 'bottom'));
            _rule(c, startX, y, startX, y + h, side(q, r, 'left'));
            _rule(c, endX, y, endX, y + h, side(q, r, 'right'));
          }
          for (final q in cs) {
            if (q.merge == 'continue') continue;
            final hh = tall(q), body = q.boxes.fold(0.0, (a, b) => a + b.h);
            final inL = rtl ? q.mar['right']! : q.mar['left']!;
            if (q.vertical != null) {
              c.g.saveContext();
              final up = q.vertical == 'btLr';
              c.g.setTransform(Matrix4.translationValues(up ? cx(q) + (q.w - body) / 2 : cx(q) + q.w - (q.w - body) / 2, up ? c.h - y - hh + 3 : c.h - y - 3, 0)..rotateZ(up ? math.pi / 2 : -math.pi / 2));
              final sub = _Ctx(c.g, c.page, 0, c.number, c.total, PdfPad(c.g, kit, 0));
              var at = 0.0;
              for (final b in q.boxes) {
                b.paint?.call(sub, 0, at);
                at += b.h;
              }
              c.g.restoreContext();
              continue;
            }
            var at = y + switch (q.vAlign) { 'center' => math.max(q.mar['top']!, (hh - body) / 2), 'bottom' => math.max(q.mar['top']!, hh - body - q.mar['bottom']!), _ => q.mar['top']! };
            for (final b in q.boxes) {
              if (at > y + hh + 1) break;
              b.paint?.call(c, cx(q) + inL, at);
              at += b.h;
            }
          }
        },
        notes: [for (final c in cs) for (final b in c.boxes) ...b.notes],
        marks: [for (final c in cs) for (final b in c.boxes) ...b.marks],
        split: whole
            ? null
            : (room) {
                // كل خلية تترك ما يسع، والباقي في الصفحة التالية
                final a = <_Cell>[], z = <_Cell>[];
                var any = false;
                for (final q in cs) {
                  var used = q.mar['top']! + q.mar['bottom']!, k = 0;
                  while (k < q.boxes.length && used + q.boxes[k].h <= room) {
                    used += q.boxes[k++].h;
                  }
                  if (k == 0 && q.boxes.any((b) => b.paint != null)) return null;
                  if (k < q.boxes.length) any = true;
                  a.add(q.withBoxes(q.boxes.sublist(0, k)));
                  z.add(q.withBoxes(q.boxes.sublist(k)));
                }
                if (!any) return null;
                final h1 = a.fold(0.0, (m, q) => math.max(m, q.need)), h2 = z.fold(4.0, (m, q) => math.max(m, q.need));
                return (row(r, a, math.min(room, h1), cut: true), row(r, z, h2, cut: true));
              },
      );
      return b;
    }

    final heads = <_Box>[];
    final out = <_Box>[];
    for (var r = 0; r < n; r++) {
      final trPr = child(rows[r], 'trPr');
      final b = row(r, cellsOf[r], heights[r]);
      if (heads.length == r && _on(trPr, 'tblHeader')) heads.add(b);
      out.add(b);
    }
    if (heads.isNotEmpty && heads.length < n) _tableHeads.addAll({for (final b in out.skip(heads.length)) b: heads});
    // صفوف الدمج العمودي تبقى معاً (إذا مجموعها أقل من صفحة)
    double groupH(int r) {
      bool cont(int i) => i < n && cellsOf[i].any((c) => c.merge == 'continue');
      var a = r, b = r;
      while (cont(a) && a > 0) {
        a--;
      }
      while (cont(b + 1)) {
        b++;
      }
      return heights.sublist(a, b + 1).fold(0.0, (x, y) => x + y);
    }

    return [
      for (final (r, b) in out.indexed)
        r + 1 < n && cellsOf[r + 1].any((c) => c.merge == 'continue') && groupH(r) < 500
            ? (_Box(b.h, b.paint, keep: true, notes: b.notes, split: b.split, marks: b.marks)..also((k) {
                final h = _tableHeads.remove(b);
                if (h != null) _tableHeads[k] = h;
              }))
            : b,
    ];
  }

  final _tableHeads = <_Box, List<_Box>>{};

  String? _shade(XmlElement sh) {
    final f = wAttr(sh, 'fill');
    if (f != null && f != 'auto' && f.length == 6) return f.toUpperCase();
    return null;
  }

  // ───────────── الصفحات ─────────────

  void _flow(_Section s, List<(int, XmlElement)> els, List<int> blockPages) {
    var number = s.start ?? (pages.isEmpty ? 1 : pages.last.number + 1);
    late _Page page;
    double headH(_Page p) => _part2(p, true).fold(0.0, (a, b) => a + b.h);
    double footH(_Page p) => _part2(p, false).fold(0.0, (a, b) => a + b.h);
    var top = 0.0, bottom = 0.0, y = 0.0, col = 0, regionTop = 0.0, fresh = true, firstPage = true;
    void open() {
      page = _Page(s, number++, firstPage);
      firstPage = false;
      pages.add(page);
      top = math.max(s.top, s.header + headH(page));
      bottom = s.h - math.max(s.bottom, s.footer + footH(page));
      if (bottom - top < 40) bottom = top + 40;
      y = regionTop = top;
      col = 0;
      fresh = true;
    }

    final colW = (s.w - s.left - s.right - s.gap * (s.cols - 1)) / s.cols;
    if (s.continuous && pages.isNotEmpty && (pages.last.s.w - s.w).abs() < 1 && (pages.last.s.h - s.h).abs() < 1 && _endY != null) {
      page = pages.last;
      number = page.number + 1;
      top = math.max(s.top, s.header + headH(page));
      bottom = s.h - math.max(s.bottom, s.footer + footH(page));
      y = regionTop = _endY!;
      fresh = false;
      // القسم بدأ في هذه الصفحة: التالية ليست أول صفحاته
      firstPage = false;
      if (y > bottom - 20) open();
    } else {
      open();
    }
    var low = y;
    double colX(int c) => s.left + (s.rtl ? (s.cols - 1 - c) : c) * (colW + s.gap);
    void nextCol() {
      low = math.max(low, y);
      if (col + 1 < s.cols) {
        col++;
        y = regionTop;
        fresh = true;
      } else {
        open();
        low = y;
      }
    }

    final boxes = <_Box>[];
    String? prev;
    var gap = 0.0;
    for (final (k, (i, e)) in els.indexed) {
      final p = e.localName == 'p';
      final list = p ? _paragraph(e, colW, prevStyle: prev, prevAfter: gap, nextStyle: _styleOf(els.elementAtOrNull(k + 1)?.$2)) : _blocks([e], colW);
      prev = _styleOf(e);
      gap = p ? _after : 0;
      if (list.isEmpty) list.add(_Box(0, null));
      list.first.block = i;
      boxes.addAll(list);
    }
    // الأعمدة المتوازنة في القسم المستمر: ارتفاع كل عمود متساوٍ
    double notesH(List<String> ids) => ids.fold(0.0, (a, id) => a + _note(id, colW).fold(0.0, (x, b) => x + b.h));
    var i = 0;
    while (i < boxes.length) {
      var b = boxes[i];
      if (b.breakAfter == 'pageBefore') {
        if (b.block >= 0 && i + 1 < boxes.length) boxes[i + 1].block = b.block;
        if (!fresh || col > 0) open();
        low = y;
        i++;
        continue;
      }
      if (b.gap && fresh && y == regionTop && pages.length > 1 && b.keep) {
        // المسافة قبل الفقرة في أول الصفحة لا تُحسب بعد فاصل تلقائي
        if (b.block >= 0) {
          boxes[i + 1 < boxes.length ? i + 1 : i].block = b.block;
        }
        i++;
        continue;
      }
      // ما يجب أن يبقى معاً
      var need = b.h, k = i;
      while (boxes[k].keep && k + 1 < boxes.length && need < (bottom - top) * 0.6) {
        k++;
        need += boxes[k].h;
      }
      final nh = b.notes.isEmpty ? 0.0 : notesH(b.notes) + (page.notes.isEmpty ? 8 : 0);
      final room = bottom - page.notesH - nh - y;
      if ((k > i ? need : b.h) > room + 0.5 && !(b.gap && b.h > room)) {
        final parts = b.split?.call(room);
        if (parts != null && room > 30) {
          boxes[i] = parts.$1..block = b.block;
          boxes.insert(i + 1, parts.$2);
          if (_tableHeads.remove(b) case final h?) _tableHeads[parts.$2] = h;
          b = boxes[i];
        } else if (!fresh) {
          nextCol();
          final heads = _tableHeads[b];
          if (heads != null) {
            for (final h in heads) {
              page.items.add((colX(col), y, h.paint!));
              y += h.h;
            }
          }
          fresh = heads == null;
          if (heads != null) _tableHeads.remove(b);
          continue;
        } else if (b.h > room && b.split != null && room > 30) {
          final p2 = b.split!(room);
          if (p2 != null) {
            boxes[i] = p2.$1..block = b.block;
            boxes.insert(i + 1, p2.$2);
            b = boxes[i];
          }
        }
      }
      if (b.block >= 0) blockPages[b.block] = pages.length;
      for (final m in b.marks) {
        marks[m] = page.number;
      }
      if (b.paint != null) {
        page.items.add((colX(col), y, b.paint!));
        fresh = false;
      }
      for (final id in b.notes) {
        final nb = _note(id, colW);
        if (page.notes.isEmpty) page.notesH += 8;
        page.notes.addAll(nb);
        page.notesH += nb.fold(0.0, (a, b) => a + b.h);
      }
      y += b.h;
      i++;
      if (b.breakAfter == 'page') {
        if (i < boxes.length) {
          open();
          low = y;
        }
      } else if (b.breakAfter == 'column') {
        nextCol();
      }
    }
    _endY = math.max(low, y);
    if (s.vAlign == 'center' && pages.last == page) {
      final d = (bottom - y) / 2;
      if (d > 1) {
        for (var k = 0; k < page.items.length; k++) {
          page.items[k] = (page.items[k].$1, page.items[k].$2 + d, page.items[k].$3);
        }
      }
    }
  }

  double? _endY;
  final _noteBoxes = <String, List<_Box>>{};

  /// خط الحواشي من جهة بداية النص.
  late final bool _notesRtl = _notes.values.any((e) => elems(e, 'p').any((p) => _paraProps(p).$1.bidi));
  List<_Box> _note(String id, double w) => _noteBoxes[id] ??= () {
        _noteLabel = outDigits('${_noteNo[id] ?? ''}');
        return _blocks(_notes[id]!.childElements, w, part: id.startsWith('f') ? 'word/footnotes.xml' : 'word/endnotes.xml');
      }();

  final _hf = <(XmlElement, int), List<_Box>>{};
  List<_Box> _part2(_Page p, bool head) {
    final k = head ? 'h' : 'f';
    final root = (p.s.titlePg && p.first) ? p.s.refs['${k}first'] : ((_evenOdd && p.number.isEven) ? p.s.refs['${k}even'] : null) ?? p.s.refs['${k}default'];
    if (root == null) return const [];
    return _hf[(root, (p.s.w - p.s.left - p.s.right).round())] ??= () {
      final part = pkg.parts.keys.firstWhere((x) => RegExp(r'^word/(header|footer)[^/]*\.xml$').hasMatch(x) && identical(pkg.xml(x)?.rootElement, root), orElse: () => 'word/document.xml');
      return _blocks(root.childElements, p.s.w - p.s.left - p.s.right, part: part);
    }();
  }

  void _paint(_Page p) {
    final page = PdfPage(doc, pageFormat: PdfPageFormat(p.s.w, p.s.h));
    final g = page.getGraphics();
    final c = _Ctx(g, page, p.s.h, p.number, pages.length, PdfPad(g, kit, p.s.h));
    _paintSection = p.s;
    if (_pageColor != null && _pageColor != 'FFFFFF') c.pad.rect(0, 0, p.s.w, p.s.h, _pageColor!);
    final s = p.s;
    // الرأس أولاً: العلامة المائية خلف النص
    var y = s.header;
    for (final b in _part2(p, true)) {
      b.paint?.call(c, s.left, y);
      y += b.h;
    }
    final foot = _part2(p, false);
    y = s.h - s.footer - foot.fold(0.0, (a, b) => a + b.h);
    for (final b in foot) {
      b.paint?.call(c, s.left, y);
      y += b.h;
    }
    if (s.sep && s.cols > 1 && p.items.isNotEmpty) {
      final w = (s.w - s.left - s.right - s.gap * (s.cols - 1)) / s.cols, t = p.items.map((e) => e.$2).reduce(math.min);
      for (var i = 1; i < s.cols; i++) {
        final x = s.left + i * w + (i - 0.5) * s.gap;
        c.pad.line([(x, t), (x, s.h - s.bottom)], '7F7F7F', 0.5);
      }
    }
    for (final (x, y, f) in p.items) {
      f(c, x, y);
    }
    if (p.notes.isNotEmpty) {
      var y = s.h - math.max(s.bottom, s.footer + foot.fold(0.0, (a, b) => a + b.h)) - p.notesH + 8;
      final rtl = _notesRtl;
      c.pad.line([(rtl ? s.w - s.right - 144 : s.left, y - 4), (rtl ? s.w - s.right : s.left + 144, y - 4)], '000000', 0.5);
      for (final b in p.notes) {
        b.paint?.call(c, s.left, y);
        y += b.h;
      }
    }
    if (s.borders.values.any((b) => b != null)) {
      double off(String k) => s.borders[k]?.space ?? 24;
      final (l, r, t, b) = s.borderFromText
          ? (s.left - off('left'), s.w - s.right + off('right'), s.top - off('top'), s.h - s.bottom + off('bottom'))
          : (off('left'), s.w - off('right'), off('top'), s.h - off('bottom'));
      _rule(c, l, t, r, t, s.borders['top']);
      _rule(c, l, b, r, b, s.borders['bottom']);
      _rule(c, l, t, l, b, s.borders['left']);
      _rule(c, r, t, r, b, s.borders['right']);
    }
  }
}

class _Line {
  final items = <_Item>[];

  /// انتهى بسطر جديد مكتوب (لا يُضبط).
  bool hard = false;
  String? breakAfter;
}

class _Cell {
  _Cell(this.g, this.span, this.w, this.boxes, this.fill, this.borders, this.mar, this.merge, this.vAlign, this.vertical);
  final int g, span;
  final double w;
  final List<_Box> boxes;
  final String? fill, merge, vertical;
  final Map<String, _Side?> borders;
  final Map<String, double> mar;
  final String vAlign;
  double get need => vertical != null ? 0 : boxes.fold(0.0, (a, b) => a + b.h) + mar['top']! + mar['bottom']!;
  _Cell withBoxes(List<_Box> b) => _Cell(g, span, w, b, fill, borders, mar, merge, vAlign, vertical);
}

extension _Also<T> on T {
  T also(void Function(T x) f) {
    f(this);
    return this;
  }
}

/// جزء من نص منسّق للشرائح.
class RichRun {
  const RichRun(this.text, {this.bold = false, this.italic = false, this.underline = false, this.strike = false, this.size = 12, this.color, this.font, this.fontCs, this.back, this.script, this.spacing = 0, this.url});
  final String text;
  final bool bold, italic, underline, strike;
  final double size, spacing;
  final String? color, font, fontCs, back, script, url;
}

/// فقرة للشرائح: [align] start أو center أو end أو both، والمسافات بالنقاط.
class RichPara {
  const RichPara(this.runs, {this.align = 'start', this.rtl = false, this.left = 0, this.first = 0, this.before = 0, this.after = 0, this.line = 1, this.exact, this.bullet, this.emptySize = 12});
  final List<RichRun> runs;
  final String align;
  final bool rtl;
  final double left, first, before, after, line, emptySize;
  final double? exact;
  final RichRun? bullet;
}

/// نص مرتّب بعرض محدد، جاهز للرسم.
class RichBlock {
  RichBlock._(this._boxes, this.width);
  final List<_Box> _boxes;
  final double width;
  late final double height = _boxes.fold(0.0, (a, b) => a + b.h);

  /// يرسمه من [x]، [y] (من أعلى الصفحة التي ارتفاعها [pageH]).
  void paint(PdfTextKit kit, PdfPage page, PdfGraphics g, double pageH, double x, double y) {
    final c = _Ctx(g, page, pageH, 1, 1, PdfPad(g, kit, pageH));
    for (final b in _boxes) {
      b.paint?.call(c, x, y);
      y += b.h;
    }
  }
}

/// محرك أسطر وورد (الترتيب العربي/الإنجليزي، الضبط، القوائم) لنصوص الشرائح.
class RichLines {
  RichLines(PdfDocument doc, PdfTextKit kit) : _e = _Engine.lines(doc, kit);
  final _Engine _e;

  RichBlock layout(List<RichPara> paras, double width) {
    _Run run(RichRun r) => _Run()
      ..bold = r.bold
      ..boldCs = r.bold
      ..italic = r.italic
      ..italicCs = r.italic
      ..underline = r.underline
      ..strike = r.strike
      ..size = r.size
      ..sizeCs = r.size
      ..color = r.color
      ..back = r.back
      ..latin = r.font
      ..font = r.fontCs ?? r.font
      ..vert = r.script
      ..spacing = r.spacing;
    final out = <_Box>[];
    for (final (i, p) in paras.indexed) {
      final pp = _Para()
        ..jc = p.align
        ..bidi = p.rtl
        ..left = p.left
        ..first = p.first
        // مسافة قبل أول فقرة لا تُحسب في بوربوينت
        ..before = i == 0 ? 0 : p.before
        ..after = i == paras.length - 1 ? 0 : p.after
        ..line = p.exact ?? p.line
        ..rule = p.exact == null ? 'auto' : 'exact';
      final items = <_Item>[];
      for (final r in p.runs) {
        final s = run(r);
        for (final (k, l) in r.text.split('\n').indexed) {
          if (k > 0) items.add(_Item.mark('br', s));
          for (final (j, t) in l.split('\t').indexed) {
            if (j > 0) items.add(_Item.mark('tab', s));
            if (t.isNotEmpty) items.add(_Item.text(t, s, url: r.url));
          }
        }
      }
      final b = p.bullet;
      out.addAll(_e._build(pp, _Run()..size = p.emptySize..sizeCs = p.emptySize, items, const [], b == null ? null : (b.text, run(b), 'tab'), const [], width));
    }
    return RichBlock._(out, width);
  }

  /// أعرض سطر بلا التفاف.
  double naturalWidth(List<RichPara> paras) {
    var w = 0.0;
    for (final p in paras) {
      for (final l in [for (final r in p.runs) r.text].join().split('\n')) {
        final r = p.runs.where((r) => r.text.isNotEmpty).firstOrNull;
        if (r == null) continue;
        w = math.max(w, p.left + _e.kit.width(_e.kit.visual(l, rtl: p.rtl), p.runs.fold(0.0, (m, x) => math.max(m, x.size)), bold: r.bold, naskh: PdfTextKit.isNaskh(r.font)) * 1.02);
      }
    }
    return w + 1;
  }
}
