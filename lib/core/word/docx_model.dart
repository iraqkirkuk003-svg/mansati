import 'dart:collection';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:xml/xml.dart';

import 'docx_pkg.dart';

/// نموذج تحرير مستند وورد: فقرات بتنسيق كل جزء منها، جداول، ومربعات نص، وما لا يُحرَّر (صور، أقسام، محتوى خاص)
/// يبقى كما هو بالضبط. عند الحفظ: ما لم يتغير يُكتب XML الأصلي نفسه، وما تغيّر يُبنى من جديد.

/// حرف مكان كائن داخل الفقرة (صورة، حقل، حاشية): يبقى التشغيل الأصلي كما هو.
const objChar = '\uFFFC';

class RStyle {
  const RStyle({this.bold = false, this.italic = false, this.underline = false, this.strike = false, this.color, this.highlight, this.font, this.size, this.base});

  final bool bold, italic, underline, strike;

  /// لون الخط RRGGBB.
  final String? color;

  /// لون التظليل RRGGBB (يُكتب shd).
  final String? highlight;
  final String? font;

  /// الحجم بالنقاط.
  final double? size;

  /// خصائص التشغيل الأصلية كاملة (XML). عند الحفظ يُكتب ما اختلف عنها فقط، فيبقى كل ما عداه كما هو
  /// (خط لاتيني مختلف عن العربي، نوع التسطير، ألوان السمة، اللغة…).
  final String? base;

  RStyle copyWith({bool? bold, bool? italic, bool? underline, bool? strike, String? color, String? highlight, String? font, double? size, bool clearColor = false, bool clearHighlight = false}) => RStyle(
        bold: bold ?? this.bold,
        italic: italic ?? this.italic,
        underline: underline ?? this.underline,
        strike: strike ?? this.strike,
        color: clearColor ? null : (color ?? this.color),
        highlight: clearHighlight ? null : (highlight ?? this.highlight),
        font: font ?? this.font,
        size: size ?? this.size,
        base: base,
      );

  @override
  bool operator ==(Object o) =>
      o is RStyle && o.bold == bold && o.italic == italic && o.underline == underline && o.strike == strike && o.color == color && o.highlight == highlight && o.font == font && o.size == size && o.base == base;

  @override
  int get hashCode => Object.hash(bold, italic, underline, strike, color, highlight, font, size, base);
}

/// جزء من نص الفقرة بتنسيق واحد. [obj] تشغيل أصلي لكائن (نصه [objChar]).
class RSeg {
  RSeg(this.text, this.style, {this.obj, this.wrap});
  String text;
  RStyle style;
  final XmlElement? obj;

  /// غلاف الجزء (رابط): الأجزاء المتتالية بنفس الغلاف تُكتب داخله.
  final XmlElement? wrap;
  RSeg copy() => RSeg(text, style, obj: obj, wrap: wrap);
  RSeg part(String t) => RSeg(t, style, wrap: wrap);
}

enum PAlign { start, center, end, justify }

enum PList { none, bullet, number }

class PStyle {
  const PStyle({this.align, this.indStart = 0, this.indEnd = 0, this.firstLine = 0, this.before, this.after, this.line, this.list = PList.none, this.styleId, this.rtl});

  final PAlign? align;

  /// المسافات البادئة بالتوِب (1/20 نقطة). [firstLine] سالب = معلّق.
  final int indStart, indEnd, firstLine;

  /// قبل/بعد بالنقاط، والمسافة بين الأسطر مضاعف (1، 1.5، 2).
  final double? before, after, line;
  final PList list;

  /// النمط: Title، Heading1..3، Quote، أو null للعادي.
  final String? styleId;
  final bool? rtl;

  PStyle copyWith({PAlign? align, int? indStart, int? indEnd, int? firstLine, double? before, double? after, double? line, PList? list, String? styleId, bool clearStyle = false, bool? rtl}) => PStyle(
        align: align ?? this.align,
        indStart: indStart ?? this.indStart,
        indEnd: indEnd ?? this.indEnd,
        firstLine: firstLine ?? this.firstLine,
        before: before ?? this.before,
        after: after ?? this.after,
        line: line ?? this.line,
        list: list ?? this.list,
        styleId: clearStyle ? null : (styleId ?? this.styleId),
        rtl: rtl ?? this.rtl,
      );

  @override
  bool operator ==(Object o) =>
      o is PStyle && o.align == align && o.indStart == indStart && o.indEnd == indEnd && o.firstLine == firstLine && o.before == before && o.after == after && o.line == line && o.list == list && o.styleId == styleId && o.rtl == rtl;

  @override
  int get hashCode => Object.hash(align, indStart, indEnd, firstLine, before, after, line, list, styleId, rtl);
}

/// الأنماط الجاهزة: المعرّف، الاسم، الحجم، عريض.
const builtinStyles = <(String?, String, double, bool)>[
  (null, 'عادي', 12, false),
  ('Title', 'عنوان رئيسي', 24, true),
  ('Heading1', 'عنوان 1', 18, true),
  ('Heading2', 'عنوان 2', 15, true),
  ('Heading3', 'عنوان 3', 13, true),
  ('Quote', 'اقتباس', 12, false),
];

sealed class EBlock {
  EBlock();
  bool dirty = false;
  EBlock copy();
}

class EPara extends EBlock {
  EPara(this.segs, this.p, {this.orig, XmlElement? basePr, PStyle? baseP})
      : basePr = basePr ?? (orig == null ? null : child(orig, 'pPr')),
        baseP = baseP ?? (orig == null ? null : p);
  List<RSeg> segs;
  PStyle p;
  final XmlElement? orig;

  /// خصائص الفقرة الأصلية، وما قُرئ منها: عند الحفظ يُكتب ما اختلف فقط (القائمة الأصلية وتباعدها وحدودها تبقى).
  XmlElement? basePr;
  final PStyle? baseP;

  String get text => segs.map((s) => s.text).join();

  @override
  EPara copy() => EPara([for (final s in segs) s.copy()], p, orig: orig, basePr: basePr, baseP: baseP)..dirty = dirty;

  /// فقرة فارغة بتنسيق [like].
  factory EPara.empty({PStyle p = const PStyle(), RStyle st = const RStyle()}) => EPara([RSeg('', st)], p)..dirty = true;
}

class ECell {
  ECell(this.paras, {this.shade, this.orig, this.span = 1, this.vMerge});
  List<EPara> paras;
  String? shade;

  /// كم عمود تغطي، والدمج العمودي: 'restart' أول خلية، 'continue' تكملة ما فوقها.
  int span;
  String? vMerge;

  /// الخلية الأصلية (tc): حدودها وهوامشها وما فيها من جداول متداخلة تبقى.
  final XmlElement? orig;
  ECell copy() => ECell([for (final p in paras) p.copy()], shade: shade, orig: orig, span: span, vMerge: vMerge);
}

class ETable extends EBlock {
  ETable(this.rows, {this.orig, this.borderColor = '000000', this.rtl = true, List<int>? widths, this.structural = false}) : widths = widths ?? [];
  List<List<ECell>> rows;
  final XmlElement? orig;
  String borderColor;
  bool rtl;

  /// عرض أعمدة الشبكة بالتوِب (فارغ = بالتساوي).
  List<int> widths;

  /// تغيّرت البنية (صفوف أو أعمدة)؛ وإلا يُعدَّل محتوى الخلايا فقط داخل الجدول الأصلي.
  bool structural;

  int get cols => rows.fold(0, (m, r) {
        final n = r.fold(0, (a, c) => a + c.span);
        return n > m ? n : m;
      });

  @override
  ETable copy() => ETable([for (final r in rows) [for (final c in r) c.copy()]], orig: orig, borderColor: borderColor, rtl: rtl, widths: [...widths], structural: structural)..dirty = dirty;
}

/// مربع نص (شكل بإطار) فيه نص.
class ETextBox extends EBlock {
  ETextBox(this.para, {this.widthCm = 8, this.heightCm = 3, this.border = '000000', this.fill = 'FFFFFF', this.orig});
  EPara para;
  double widthCm, heightCm;
  String border, fill;
  final XmlElement? orig;

  @override
  ETextBox copy() => ETextBox(para.copy(), widthCm: widthCm, heightCm: heightCm, border: border, fill: fill, orig: orig)..dirty = dirty;
}

/// صورة جديدة (رسم باليد أو صورة) تُضاف كفقرة.
class EImage extends EBlock {
  EImage(this.png, {this.widthCm = 10, this.align = PAlign.center, this.strokes});
  final Uint8List png;
  double widthCm;
  PAlign align;

  /// خطوط الرسم (لإعادة التعديل في نفس الجلسة).
  final Object? strokes;

  @override
  EImage copy() => EImage(png, widthCm: widthCm, align: align, strokes: strokes)..dirty = true;
}

/// ما لا يُحرَّر: يبقى كما هو.
class EOpaque extends EBlock {
  EOpaque(this.xml, this.label);
  final XmlElement xml;
  final String label;

  @override
  EOpaque copy() => EOpaque(xml, label);
}

class PageBorder {
  const PageBorder({this.style = 'single', this.widthPt = 1, this.color = '000000', this.space = 24});
  final String style;
  final double widthPt;
  final String color;
  final int space;
}

/// المستند المحرَّر.
class WordDoc {
  WordDoc._(this.pkg, this.blocks, this.sectPr, this.pageBorder, this.pageWidthTw, this.marginsTw);

  final DocxPkg pkg;
  List<EBlock> blocks;

  /// خصائص القسم الأخير كما هي.
  final XmlElement? sectPr;

  /// حدود الصفحة: null = بدون. [pageBorderChanged] إذا غيّرها المستخدم.
  PageBorder? pageBorder;
  bool pageBorderChanged = false;

  /// عرض الصفحة والهوامش (يسار، يمين) بالتوِب للمسطرة.
  final int pageWidthTw;
  final (int, int) marginsTw;

  bool get rtlDefault => blocks.whereType<EPara>().take(30).any((p) => p.p.rtl == true || isRtlText(p.text));

  static WordDoc parse(Uint8List bytes) {
    final pkg = DocxPkg(bytes);
    final body = pkg.body;
    final bullets = _bulletNumIds(pkg);
    final blocks = <EBlock>[];
    XmlElement? sect;
    for (final e in body.childElements) {
      switch (e.localName) {
        case 'p':
          blocks.add(_readBlockPara(e, bullets));
        case 'tbl':
          blocks.add(_readTable(e, bullets));
        case 'sectPr':
          sect = e;
        default:
          blocks.add(EOpaque(e, e.localName == 'sdt' ? 'محتوى خاص' : 'عنصر'));
      }
    }
    var pw = 11906, ml = 1440, mr = 1440;
    PageBorder? border;
    if (sect != null) {
      final sz = child(sect, 'pgSz'), mar = child(sect, 'pgMar');
      pw = int.tryParse(sz == null ? '' : wAttr(sz, 'w') ?? '') ?? pw;
      ml = int.tryParse(mar == null ? '' : wAttr(mar, 'left') ?? '') ?? ml;
      mr = int.tryParse(mar == null ? '' : wAttr(mar, 'right') ?? '') ?? mr;
      final b = child(sect, 'pgBorders');
      final top = b == null ? null : child(b, 'top');
      if (top != null) {
        border = PageBorder(
          style: wAttr(top, 'val') ?? 'single',
          widthPt: (int.tryParse(wAttr(top, 'sz') ?? '') ?? 8) / 8,
          color: (wAttr(top, 'color') ?? '000000').replaceAll('auto', '000000'),
          space: int.tryParse(wAttr(top, 'space') ?? '') ?? 24,
        );
      }
    }
    if (blocks.isEmpty) blocks.add(EPara.empty());
    return WordDoc._(pkg, blocks, sect, border, pw, (ml, mr));
  }

  /// أرقام القوائم النقطية (numId) من ملف الترقيم.
  static Set<String> _bulletNumIds(DocxPkg pkg) {
    final out = <String>{'$bulletNumId'};
    final d = pkg.has('word/numbering.xml') ? pkg.xml('word/numbering.xml') : null;
    if (d == null) return out;
    final absBullet = <String>{};
    for (final a in d.rootElement.childElements.where((e) => e.localName == 'abstractNum')) {
      final l0 = a.childElements.where((e) => e.localName == 'lvl').firstOrNull;
      final f = l0 == null ? null : child(l0, 'numFmt');
      if (f != null && wAttr(f, 'val') == 'bullet') absBullet.add(wAttr(a, 'abstractNumId') ?? '');
    }
    for (final n in d.rootElement.childElements.where((e) => e.localName == 'num')) {
      final a = child(n, 'abstractNumId');
      if (a != null && absBullet.contains(wAttr(a, 'val'))) out.add(wAttr(n, 'numId') ?? '');
    }
    return out;
  }

  // ---------------- العرض ----------------

  /// صورة كائن داخل فقرة (إن كان صورة يمكن عرضها) وعرضها بالسنتيمتر.
  (Uint8List, double)? imageOf(XmlElement obj) {
    final blip = elems(obj, 'blip').firstOrNull;
    if (blip == null) return null;
    final rid = blip.attributes.where((a) => a.name.local == 'embed').firstOrNull?.value;
    if (rid == null) return null;
    final rel = _docRels[rid];
    final data = rel == null ? null : pkg.parts[rel];
    if (data == null || data.isEmpty) return null;
    final cx = int.tryParse(elems(obj, 'extent').firstOrNull?.getAttribute('cx') ?? '') ?? 0;
    return (data, cx <= 0 ? 8 : cx / 360000);
  }

  late final Map<String, String> _docRels = {
    for (final r in pkg.rels('word/document.xml').rootElement.childElements)
      if (r.getAttribute('TargetMode') != 'External' && r.getAttribute('Id') != null)
        r.getAttribute('Id')!: (r.getAttribute('Target') ?? '').startsWith('/') ? r.getAttribute('Target')!.substring(1) : 'word/${r.getAttribute('Target') ?? ''}',
  };

  /// نص مختصر لكائن لا يُحرَّر: نص المربع، نتيجة الحقل، أو نوعه.
  static String objLabel(XmlElement obj) {
    if (elems(obj, 'br').any((b) => wAttr(b, 'type') == 'page')) return 'فاصل صفحة';
    final box = elems(obj, 'txbxContent').firstOrNull;
    if (box != null) return elems(box, 'p').map(paraText).where((t) => t.trim().isNotEmpty).join('\n');
    final t = [for (final e in elems(obj, 't')) e.innerText].join();
    if (t.isNotEmpty) return t;
    if (elems(obj, 'instrText').any((e) => e.innerText.contains('PAGE'))) return '#';
    if (elems(obj, 'footnoteReference').isNotEmpty || elems(obj, 'endnoteReference').isNotEmpty) return '※';
    if (elems(obj, 'fldChar').isNotEmpty || elems(obj, 'instrText').isNotEmpty) return '';
    if (elems(obj, 'chart').isNotEmpty) return 'رسم بياني';
    if (elems(obj, 'drawing').isNotEmpty || elems(obj, 'pict').isNotEmpty) return 'شكل';
    return '◻';
  }

  /// شكل النمط كما في ملف الأنماط (مع ما يرثه والافتراضي): للعرض.
  late final Map<String?, RStyle> _looks = () {
    final out = <String?, RStyle>{};
    final d = pkg.has('word/styles.xml') ? pkg.xml('word/styles.xml') : null;
    if (d == null) return out;
    final defaults = elems(d, 'rPrDefault').firstOrNull;
    final dr = defaults == null ? null : child(defaults, 'rPr');
    final base = _readRStyle(dr);
    final byId = <String, XmlElement>{};
    String? normal;
    for (final e in d.rootElement.childElements.where((e) => e.localName == 'style' && wAttr(e, 'type') == 'paragraph')) {
      final id = wAttr(e, 'styleId');
      if (id == null) continue;
      byId[id] = e;
      final df = wAttr(e, 'default');
      if (df == '1' || df == 'true') normal = id;
    }
    RStyle resolve(String id, int depth) {
      final e = byId[id];
      if (e == null || depth > 12) return base;
      final parent = child(e, 'basedOn');
      final pid = parent == null ? null : wAttr(parent, 'val');
      final up = pid == null ? base : resolve(pid, depth + 1);
      final rPr = child(e, 'rPr');
      final own = _readRStyle(rPr);
      bool has(String n) => rPr != null && child(rPr, n) != null;
      return RStyle(
        bold: has('b') || has('bCs') ? own.bold : up.bold,
        italic: has('i') || has('iCs') ? own.italic : up.italic,
        underline: has('u') ? own.underline : up.underline,
        strike: has('strike') ? own.strike : up.strike,
        color: own.color ?? up.color,
        highlight: own.highlight ?? up.highlight,
        font: own.font ?? up.font,
        size: own.size ?? up.size,
      );
    }

    for (final id in byId.keys) {
      out[id] = resolve(id, 0);
    }
    out[null] = normal == null ? base : out[normal]!;
    return out;
  }();

  /// شكل نص فقرة بنمط [id] قبل تنسيق أجزائها.
  RStyle styleLook(String? id) {
    final have = _looks[id];
    if (have != null) return have;
    final n = _looks[null] ?? const RStyle();
    final b = builtinStyles.where((x) => x.$1 == id && id != null).firstOrNull;
    if (b == null) return n;
    return n.copyWith(size: b.$3, bold: b.$4, italic: id == 'Quote', color: id == 'Quote' ? '404040' : '1F3864');
  }

  /// أرقام الفقرات المرقّمة (كتلة ← رقمها): الفقرات المتتالية بنفس القائمة.
  Map<int, int> listNumbers() {
    final out = <int, int>{};
    var n = 0;
    for (var i = 0; i < blocks.length; i++) {
      final b = blocks[i];
      if (b is EPara && b.p.list == PList.number) {
        out[i] = ++n;
      } else {
        n = 0;
      }
    }
    return out;
  }

  // ---------------- القراءة ----------------

  static EBlock _readBlockPara(XmlElement p, Set<String> bullets) {
    // فقرة فيها مربع نص واحد فقط ← مربع نص قابل للتحرير
    final boxes = elems(p, 'txbxContent').toList();
    if (boxes.length == 1 && elems(p, 'AlternateContent').isEmpty && elems(p, 'inline').length == 1 && elems(p, 'wsp').length == 1) {
      final inner = boxes.first.childElements.where((e) => e.localName == 'p').toList();
      final outside = paraText(p).replaceFirst(paraText(boxes.first), '').trim();
      if (inner.length == 1 && outside.isEmpty && elems(inner.first, 'drawing').isEmpty) {
        final ext = elems(p, 'extent').firstOrNull;
        final cx = int.tryParse(ext?.getAttribute('cx') ?? '') ?? 2880000, cy = int.tryParse(ext?.getAttribute('cy') ?? '') ?? 1080000;
        final fills = elems(p, 'srgbClr').map((e) => e.getAttribute('val') ?? '').toList();
        return ETextBox(readPara(inner.first, bullets),
            widthCm: cx / 360000, heightCm: cy / 360000, fill: fills.isNotEmpty ? fills.first : 'FFFFFF', border: fills.length > 1 ? fills[1] : '000000', orig: p);
      }
    }
    return readPara(p, bullets);
  }

  static const _objNames = {
    'drawing', 'pict', 'object', 'fldChar', 'instrText', 'footnoteReference', 'endnoteReference', 'footnoteRef', 'endnoteRef', //
    'separator', 'continuationSeparator', 'sym', 'ptab', 'pgNum', 'annotationRef', 'commentReference', 'AlternateContent', 'ruby',
  };

  static bool _isObj(XmlElement c) => _objNames.contains(c.localName) || (c.localName == 'br' && wAttr(c, 'type') != null && wAttr(c, 'type') != 'textWrapping');

  /// اسم داخلي لعنصر يجمع تشغيلات حقل كامل (رقم صفحة، تاريخ…): يُحذف أو يبقى كله معاً. لا يُكتب في الملف، أبناؤه فقط.
  static const groupName = 'nexaGroup';

  static EPara readPara(XmlElement p, [Set<String> bullets = const {}]) {
    final segs = <RSeg>[];
    void addText(String t, RStyle st, XmlElement? wrap) {
      if (t.isEmpty) return;
      if (segs.isNotEmpty && segs.last.obj == null && identical(segs.last.wrap, wrap) && segs.last.style == st) {
        segs.last.text += t;
      } else {
        segs.add(RSeg(t, st, wrap: wrap));
      }
    }

    void run(XmlElement r, XmlElement? wrap) {
      final rPr = child(r, 'rPr');
      final st = _readRStyle(rPr);
      final kids = r.childElements.where((c) => c.localName != 'rPr' && c.localName != 'lastRenderedPageBreak').toList();
      if (kids.length == 1 && _isObj(kids.single)) {
        segs.add(RSeg(objChar, st, obj: r, wrap: wrap));
        return;
      }
      for (final c in kids) {
        if (_isObj(c)) {
          // تشغيل فيه نص وكائن: الكائن وحده بتشغيل مستقل، والنص يبقى قابلاً للتحرير
          final one = XmlElement(XmlName.fromString(r.name.qualified));
          if (rPr != null) one.children.add(rPr.copy());
          one.children.add(c.copy());
          segs.add(RSeg(objChar, st, obj: one, wrap: wrap));
          continue;
        }
        switch (c.localName) {
          case 't':
            addText(c.innerText, st, wrap);
          case 'tab':
            addText('\t', st, wrap);
          case 'br' || 'cr':
            addText('\u2028', st, wrap);
          case 'noBreakHyphen':
            addText('\u2011', st, wrap);
          case 'softHyphen':
            addText('\u00AD', st, wrap);
        }
      }
    }

    // الحقل: من begin إلى end المقابل، ككائن واحد
    List<XmlElement>? field;
    var depth = 0;
    int fieldDelta(XmlElement e) {
      var d = 0;
      for (final f in [if (e.localName == 'fldChar') e, ...elems(e, 'fldChar')]) {
        final t = wAttr(f, 'fldCharType');
        if (t == 'begin') d++;
        if (t == 'end') d--;
      }
      return d;
    }

    void walk(XmlElement e, XmlElement? wrap) {
      for (final c in e.childElements) {
        if (const {'pPr', 'proofErr', 'bookmarkStart', 'bookmarkEnd'}.contains(c.localName)) continue;
        if (field != null) {
          field!.add(c);
          depth += fieldDelta(c);
          if (depth <= 0) {
            final g = XmlElement(XmlName.fromString(groupName), const [], [for (final x in field!) x.copy()]);
            segs.add(RSeg(objChar, const RStyle(), obj: g, wrap: wrap));
            field = null;
          }
          continue;
        }
        switch (c.localName) {
          case 'r':
            final d = fieldDelta(c);
            if (d > 0) {
              field = [c];
              depth = d;
            } else {
              run(c, wrap);
            }
          case 'hyperlink':
            walk(c, wrap ?? c);
          case 'ins' || 'smartTag' || 'customXml' || 'sdt' || 'sdtContent' || 'moveTo':
            walk(c, wrap);
          case 'oMath' || 'oMathPara' || 'fldSimple':
            segs.add(RSeg(objChar, const RStyle(), obj: c, wrap: wrap));
          default:
            break;
        }
      }
      // حقل يمتد لفقرات بعدها (مثل الفهرس): كل تشغيل يبقى كما هو
      if (field != null && identical(e, wrap ?? p)) {
        for (final x in field!) {
          segs.add(RSeg(objChar, const RStyle(), obj: x, wrap: wrap));
        }
        field = null;
      }
    }

    walk(p, null);
    final pPr = child(p, 'pPr');
    if (segs.isEmpty) segs.add(RSeg('', _readRStyle(pPr == null ? null : child(pPr, 'rPr'))));
    return EPara(segs, _readPStyle(pPr, bullets), orig: p);
  }

  static ETable _readTable(XmlElement t, Set<String> bullets) {
    final rows = <List<ECell>>[];
    for (final tr in _trs(t)) {
      final row = <ECell>[];
      for (final tc in _tcs(tr)) {
        final paras = [for (final p in tc.childElements.where((e) => e.localName == 'p')) readPara(p, bullets)];
        final tcPr = child(tc, 'tcPr');
        final shd = tcPr == null ? null : child(tcPr, 'shd');
        final fill = shd == null ? null : wAttr(shd, 'fill');
        final gs = tcPr == null ? null : child(tcPr, 'gridSpan');
        final vm = tcPr == null ? null : child(tcPr, 'vMerge');
        row.add(ECell(
          paras.isEmpty ? [EPara.empty()] : paras,
          shade: fill == null || fill == 'auto' ? null : fill.toUpperCase(),
          orig: tc,
          span: math.max(1, int.tryParse(gs == null ? '' : wAttr(gs, 'val') ?? '') ?? 1),
          vMerge: vm == null ? null : (wAttr(vm, 'val') == 'restart' ? 'restart' : 'continue'),
        ));
      }
      rows.add(row);
    }
    final tblPr = child(t, 'tblPr');
    final rtl = tblPr != null && child(tblPr, 'bidiVisual') != null && _on(tblPr, 'bidiVisual');
    final grid = child(t, 'tblGrid');
    final widths = [for (final g in grid?.childElements.where((e) => e.localName == 'gridCol') ?? const <XmlElement>[]) int.tryParse(wAttr(g, 'w') ?? '') ?? 1000];
    return ETable(rows, orig: t, rtl: rtl, widths: widths);
  }

  static List<XmlElement> _trs(XmlElement t) => t.childElements.where((e) => e.localName == 'tr').toList();
  static List<XmlElement> _tcs(XmlElement tr) => tr.childElements.where((e) => e.localName == 'tc').toList();

  static bool _on(XmlElement? pr, String local) {
    final e = pr == null ? null : child(pr, local);
    if (e == null) return false;
    final v = wAttr(e, 'val');
    return v == null || !(v == '0' || v == 'false' || v == 'off' || v == 'none');
  }

  static RStyle _readRStyle(XmlElement? rPr) {
    if (rPr == null) return const RStyle();
    String? col;
    final c = child(rPr, 'color');
    if (c != null && wAttr(c, 'val') != null && wAttr(c, 'val') != 'auto') col = wAttr(c, 'val')!.toUpperCase();
    String? hi;
    final shd = child(rPr, 'shd');
    final h = child(rPr, 'highlight');
    if (shd != null && (wAttr(shd, 'fill') ?? 'auto') != 'auto') hi = wAttr(shd, 'fill')!.toUpperCase();
    if (hi == null && h != null) hi = highlightHex[wAttr(h, 'val')];
    final f = child(rPr, 'rFonts');
    final font = f == null ? null : (wAttr(f, 'cs') ?? wAttr(f, 'ascii') ?? wAttr(f, 'hAnsi'));
    final sz = child(rPr, 'szCs') ?? child(rPr, 'sz');
    final size = sz == null ? null : (int.tryParse(wAttr(sz, 'val') ?? '') ?? 0) / 2;
    final u = child(rPr, 'u');
    final base = rPr.copy();
    base.children.removeWhere((n) => n is! XmlElement || const {'ins', 'del', 'moveFrom', 'moveTo', 'rPrChange'}.contains(n.localName));
    return RStyle(
      bold: _on(rPr, 'b') || _on(rPr, 'bCs'),
      italic: _on(rPr, 'i') || _on(rPr, 'iCs'),
      underline: u != null && (wAttr(u, 'val') ?? 'single') != 'none',
      strike: _on(rPr, 'strike') || _on(rPr, 'dstrike'),
      color: col,
      highlight: hi,
      font: font,
      size: size == 0 ? null : size,
      base: base.childElements.isEmpty ? null : base.toXmlString(),
    );
  }

  static PStyle _readPStyle(XmlElement? pPr, Set<String> bullets) {
    if (pPr == null) return const PStyle();
    final jc = child(pPr, 'jc');
    final bidi = child(pPr, 'bidi') != null && _on(pPr, 'bidi');
    final align = switch (jc == null ? null : wAttr(jc, 'val')) {
      'center' => PAlign.center,
      'both' || 'distribute' => PAlign.justify,
      'start' => PAlign.start,
      'end' => PAlign.end,
      // left/right بالفقرات من اليمين لليسار معكوسة
      'left' => bidi ? PAlign.end : PAlign.start,
      'right' => bidi ? PAlign.start : PAlign.end,
      _ => null,
    };
    final ind = child(pPr, 'ind');
    int iv(String a, String b) => int.tryParse(ind == null ? '' : (wAttr(ind, a) ?? wAttr(ind, b) ?? '')) ?? 0;
    final hanging = iv('hanging', 'hanging');
    final sp = child(pPr, 'spacing');
    double? pt(String a) {
      final v = sp == null ? null : int.tryParse(wAttr(sp, a) ?? '');
      return v == null ? null : v / 20;
    }

    double? line;
    if (sp != null && (wAttr(sp, 'lineRule') ?? 'auto') == 'auto') {
      final l = int.tryParse(wAttr(sp, 'line') ?? '');
      if (l != null) line = l / 240;
    }
    final ps = child(pPr, 'pStyle');
    final numPr = child(pPr, 'numPr');
    final numId = numPr == null ? null : child(numPr, 'numId');
    final nid = numId == null ? null : wAttr(numId, 'val');
    return PStyle(
      align: align,
      indStart: iv('start', 'left'),
      indEnd: iv('end', 'right'),
      firstLine: hanging > 0 ? -hanging : iv('firstLine', 'firstLine'),
      before: pt('before'),
      after: pt('after'),
      line: line,
      list: nid == null || nid == '0' ? PList.none : (bullets.contains(nid) ? PList.bullet : PList.number),
      styleId: ps == null ? null : wAttr(ps, 'val'),
      rtl: child(pPr, 'bidi') == null ? null : bidi,
    );
  }

  // ---------------- الكتابة ----------------

  static const bulletNumId = 9101, numberNumId = 9102;

  bool _needsNumbering = false;

  Uint8List save() {
    final body = pkg.body;
    // معرّفات الأشكال الجديدة بعد أكبر معرّف موجود
    var docPr = 1;
    for (final e in elems(pkg.document, 'docPr')) {
      docPr = math.max(docPr, (int.tryParse(e.getAttribute('id') ?? '') ?? 0) + 1);
    }
    _needsNumbering = false;
    body.children.clear();
    for (final b in blocks) {
      switch (b) {
        case EPara():
          body.children.add(!b.dirty && b.orig != null ? b.orig!.copy() : paraEl(b));
        case ETable():
          body.children.add(b.dirty || b.orig == null ? _tableEl(b) : b.orig!.copy());
        case ETextBox():
          body.children.add(b.dirty || b.orig == null ? _textBoxEl(b, docPr++) : b.orig!.copy());
        case EImage():
          body.children.add(_imageEl(b, docPr++));
        case EOpaque():
          body.children.add(b.xml.copy());
      }
    }
    final s = sectPr?.copy() ?? (pageBorderChanged && pageBorder != null ? XmlElement(XmlName.fromString('w:sectPr')) : null);
    if (s != null) {
      if (pageBorderChanged) _applyBorder(s);
      body.children.add(s);
    }
    _ensureNamespaces();
    if (_needsNumbering) _ensureNumbering();
    _ensureStyles();
    return pkg.save();
  }

  /// عنصر من نص XML (البادئات المعتادة معرّفة).
  static XmlElement parseEl(String xml) => XmlDocument.parse(_nsWrap(xml)).rootElement.childElements.first.copy();

  static String _nsWrap(String xml) => '<root xmlns:w="${DocxPkg.nsW}" xmlns:r="${DocxPkg.nsR}" xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" '
      'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture" '
      'xmlns:wps="http://schemas.microsoft.com/office/word/2010/wordprocessingShape" xmlns:mc="http://schemas.openxmlformats.org/markup-compatibility/2006" '
      'xmlns:w14="http://schemas.microsoft.com/office/word/2010/wordml" xmlns:v="urn:schemas-microsoft-com:vml" xmlns:o="urn:schemas-microsoft-com:office:office">$xml</root>';

  void _applyBorder(XmlElement s) {
    s.children.removeWhere((n) => n is XmlElement && n.localName == 'pgBorders');
    final b = pageBorder;
    if (b == null) return;
    final sb = StringBuffer('<w:pgBorders w:offsetFrom="page">');
    for (final side in const ['top', 'left', 'bottom', 'right']) {
      sb.write('<w:$side w:val="${b.style}" w:sz="${(b.widthPt * 8).round().clamp(2, 96)}" w:space="${b.space}" w:color="${b.color}"/>');
    }
    sb.write('</w:pgBorders>');
    putOrdered(s, parseEl(sb.toString()), sectPrOrder);
  }

  /// يعرّف بادئات النصوص والأشكال والرسم في جذر المستند إن لم تكن (لمربعات النص والصور الجديدة).
  void _ensureNamespaces() {
    final root = pkg.document.rootElement;
    const ns = {
      'w': DocxPkg.nsW,
      'r': DocxPkg.nsR,
      'wp': 'http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing',
      'a': 'http://schemas.openxmlformats.org/drawingml/2006/main',
      'pic': 'http://schemas.openxmlformats.org/drawingml/2006/picture',
      'wps': 'http://schemas.microsoft.com/office/word/2010/wordprocessingShape',
    };
    for (final e in ns.entries) {
      if (root.getAttribute('xmlns:${e.key}') == null) root.attributes.add(XmlAttribute(XmlName.fromString('xmlns:${e.key}'), e.value));
    }
  }

  void _ensureNumbering() {
    const path = 'word/numbering.xml';
    if (!pkg.has(path)) {
      pkg.parts[path] = Uint8List.fromList(utf8.encode('<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:numbering xmlns:w="${DocxPkg.nsW}"></w:numbering>'));
      pkg.ensureOverride('/word/numbering.xml', 'application/vnd.openxmlformats-officedocument.wordprocessingml.numbering+xml');
      pkg.addRel('word/document.xml', DocxPkg.relNumbering, 'numbering.xml');
    }
    final root = pkg.xml(path)!.rootElement;
    _declareW(root);
    bool hasNum(int id) => root.childElements.any((e) => e.localName == 'num' && wAttr(e, 'numId') == '$id');
    String lvl(bool bullet) => [
          for (var i = 0; i < 3; i++)
            '<w:lvl w:ilvl="$i"><w:start w:val="1"/><w:numFmt w:val="${bullet ? 'bullet' : 'decimal'}"/><w:lvlText w:val="${bullet ? ['•', '◦', '▪'][i] : '%${i + 1}.'}"/>'
                '<w:lvlJc w:val="start"/><w:pPr><w:ind w:start="${720 * (i + 1)}" w:hanging="360"/></w:pPr></w:lvl>',
        ].join();
    for (final (id, bullet) in const [(bulletNumId, true), (numberNumId, false)]) {
      if (hasNum(id)) continue;
      final abs = parseEl('<w:abstractNum w:abstractNumId="$id"><w:multiLevelType w:val="hybridMultilevel"/>${lvl(bullet)}</w:abstractNum>');
      final num = parseEl('<w:num w:numId="$id"><w:abstractNumId w:val="$id"/></w:num>');
      final firstNum = root.children.indexWhere((n) => n is XmlElement && n.localName == 'num');
      if (firstNum < 0) {
        root.children.add(abs);
      } else {
        root.children.insert(firstNum, abs);
      }
      root.children.add(num);
    }
  }

  static void _declareW(XmlElement root) {
    if (root.getAttribute('xmlns:w') == null) root.attributes.add(XmlAttribute(XmlName.fromString('xmlns:w'), DocxPkg.nsW));
  }

  /// الأنماط الجاهزة المستعملة تُضاف لملف الأنماط إن لم تكن موجودة.
  void _ensureStyles() {
    final used = <String>{};
    void scan(EPara p) {
      if (p.dirty && p.p.styleId != null) used.add(p.p.styleId!);
    }

    for (final b in blocks) {
      if (b is EPara) scan(b);
      if (b is ETable) tableParas(b).forEach(scan);
      if (b is ETextBox) scan(b.para);
    }
    if (used.isEmpty) return;
    const path = 'word/styles.xml';
    if (!pkg.has(path)) {
      pkg.parts[path] = Uint8List.fromList(utf8.encode('<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:styles xmlns:w="${DocxPkg.nsW}"></w:styles>'));
      pkg.ensureOverride('/word/styles.xml', 'application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml');
      pkg.addRel('word/document.xml', DocxPkg.relStyles, 'styles.xml');
    }
    final root = pkg.xml(path)!.rootElement;
    _declareW(root);
    for (final id in used) {
      if (root.childElements.any((e) => e.localName == 'style' && wAttr(e, 'styleId') == id)) continue;
      final def = builtinStyles.where((s) => s.$1 == id).firstOrNull;
      if (def == null) continue;
      final name = switch (id) { 'Title' => 'Title', 'Quote' => 'Quote', _ => 'heading ${id.substring(7)}' };
      final out = id.startsWith('Heading') ? '<w:outlineLvl w:val="${int.parse(id.substring(7)) - 1}"/>' : '';
      final quote = id == 'Quote' ? '<w:ind w:start="720" w:end="720"/>' : '';
      final half = (def.$3 * 2).round();
      root.children.add(parseEl('<w:style w:type="paragraph" w:styleId="$id"><w:name w:val="$name"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:qFormat/>'
          '<w:pPr>${id == 'Quote' ? '' : '<w:keepNext/>'}<w:spacing w:before="${def.$4 ? 240 : 0}" w:after="120"/>$quote$out</w:pPr>'
          '<w:rPr>${def.$4 ? '<w:b/><w:bCs/>' : ''}${id == 'Quote' ? '<w:i/><w:iCs/><w:color w:val="404040"/>' : '<w:color w:val="1F3864"/>'}<w:sz w:val="$half"/><w:szCs w:val="$half"/></w:rPr></w:style>'));
    }
  }

  /// عنصر الفقرة.
  XmlElement paraEl(EPara b) {
    final p = XmlElement(XmlName.fromString('w:p'));
    final pPr = b.basePr?.copy() ?? XmlElement(XmlName.fromString('w:pPr'));
    pPr.children.removeWhere((n) => n is XmlElement && n.localName == 'pPrChange');
    // كتابة عربية في فقرة لم تكن عربية: اتجاهها يصير من اليمين (كما تظهر بالمحرر)
    final autoBidi = b.p.rtl == null && isRtlText(b.text) && (b.baseP == null || (b.orig != null && !isRtlText(paraText(b.orig!))));
    _applyPStyle(pPr, b.p, b.baseP, autoBidi);
    if (pPr.children.isNotEmpty) p.children.add(pPr);
    // إشارات المستند (يعتمد عليها الفهرس والروابط الداخلية) تبقى
    if (b.orig != null) p.children.addAll([for (final m in _marks(b.orig!, 'bookmarkStart')) m.copy()]);
    XmlElement? wrapSrc, wrapOut;
    for (final s in b.segs) {
      final els = <XmlNode>[];
      if (s.obj != null) {
        if (s.obj!.localName == groupName) {
          els.addAll([for (final c in s.obj!.children) c.copy()]);
        } else {
          els.add(s.obj!.copy());
        }
      } else if (s.text.isNotEmpty) {
        els.add(parseEl(runXml(s.text, s.style)));
      }
      if (els.isEmpty) continue;
      if (s.wrap == null) {
        wrapSrc = wrapOut = null;
        p.children.addAll(els);
        continue;
      }
      if (!identical(s.wrap, wrapSrc)) {
        wrapSrc = s.wrap;
        wrapOut = XmlElement(XmlName.fromString(s.wrap!.name.qualified), [for (final a in s.wrap!.attributes) a.copy()]);
        p.children.add(wrapOut);
      }
      wrapOut!.children.addAll(els);
    }
    if (b.orig != null) p.children.addAll([for (final m in _marks(b.orig!, 'bookmarkEnd')) m.copy()]);
    return p;
  }

  /// إشارات الفقرة نفسها (لا التي داخل مربعات نص فيها).
  static Iterable<XmlElement> _marks(XmlElement p, String local) sync* {
    for (final c in p.childElements) {
      if (c.localName == local) yield c;
      if (c.localName != 'r' && c.localName != 'pPr') yield* _marks(c, local);
    }
  }

  static XmlElement _w(String n, [Map<String, String> a = const {}]) => XmlElement(XmlName.fromString('w:$n'), [for (final e in a.entries) XmlAttribute(XmlName.fromString('w:${e.key}'), e.value)]);

  /// يكتب ما اختلف عن الأصل [old] فقط (null = فقرة جديدة، يُكتب كل ما حُدد).
  void _applyPStyle(XmlElement pPr, PStyle s, PStyle? old, bool autoBidi) {
    void put(XmlElement e) => putOrdered(pPr, e, pPrOrder);
    void drop(String n) => pPr.children.removeWhere((x) => x is XmlElement && x.localName == n);
    final o = old ?? const PStyle();
    if (s.styleId != o.styleId) {
      if (s.styleId == null) {
        drop('pStyle');
      } else {
        put(_w('pStyle', {'val': s.styleId!}));
      }
    }
    if (autoBidi || (s.rtl != o.rtl && s.rtl == true)) {
      put(_w('bidi'));
    } else if (s.rtl != o.rtl && s.rtl == false) {
      put(_w('bidi', {'val': '0'}));
    }
    if (s.list != o.list) {
      if (s.list == PList.none) {
        drop('numPr');
      } else {
        _needsNumbering = true;
        put(_w('numPr')..children.addAll([_w('ilvl', {'val': '0'}), _w('numId', {'val': '${s.list == PList.bullet ? bulletNumId : numberNumId}'})]));
      }
    }
    if (s.before != o.before || s.after != o.after || s.line != o.line) {
      final sp = child(pPr, 'spacing')?.copy() ?? _w('spacing');
      void unset(Set<String> names) => sp.attributes.removeWhere((a) => names.contains(a.name.local));
      if (s.before != o.before) {
        unset({'before', 'beforeLines', 'beforeAutospacing'});
        if (s.before != null) setWAttr(sp, 'before', '${(s.before! * 20).round()}');
      }
      if (s.after != o.after) {
        unset({'after', 'afterLines', 'afterAutospacing'});
        if (s.after != null) setWAttr(sp, 'after', '${(s.after! * 20).round()}');
      }
      if (s.line != o.line) {
        unset({'line', 'lineRule'});
        if (s.line != null) {
          setWAttr(sp, 'line', '${(s.line! * 240).round()}');
          setWAttr(sp, 'lineRule', 'auto');
        }
      }
      put(sp);
    }
    if (s.indStart != o.indStart || s.indEnd != o.indEnd || s.firstLine != o.firstLine) {
      put(_w('ind', {
        'start': '${s.indStart}',
        'end': '${s.indEnd}',
        if (s.firstLine >= 0) 'firstLine': '${s.firstLine}',
        if (s.firstLine < 0) 'hanging': '${-s.firstLine}',
      }));
    }
    if (s.align != null && s.align != o.align) {
      put(_w('jc', {'val': switch (s.align!) { PAlign.start => 'start', PAlign.center => 'center', PAlign.end => 'end', PAlign.justify => 'both' }}));
    }
  }

  /// تشغيل نص بتنسيقه (XML): خصائصه الأصلية كما هي، ويُكتب ما اختلف عنها فقط.
  static String runXml(String text, RStyle st) {
    final rPr = st.base == null ? _w('rPr') : parseEl(st.base!);
    final o = st.base == null ? const RStyle() : _readRStyle(rPr);
    void put(XmlElement e) => putOrdered(rPr, e, rPrOrder);
    void drop(String n) => rPr.children.removeWhere((x) => x is XmlElement && x.localName == n);
    void flag(bool now, bool was, List<String> names) {
      if (now == was) return;
      for (final n in names) {
        put(now ? _w(n) : _w(n, {'val': '0'}));
      }
    }

    if (st.font != null && st.font != o.font) put(_w('rFonts', {'ascii': st.font!, 'hAnsi': st.font!, 'cs': st.font!}));
    if (st.font == null && o.font != null) drop('rFonts');
    flag(st.bold, o.bold, const ['b', 'bCs']);
    flag(st.italic, o.italic, const ['i', 'iCs']);
    if (st.strike != o.strike) drop('dstrike');
    flag(st.strike, o.strike, const ['strike']);
    if (st.color != o.color) put(_w('color', {'val': st.color ?? 'auto'}));
    if (st.size != o.size) {
      drop('sz');
      drop('szCs');
      if (st.size != null) {
        put(_w('sz', {'val': '${(st.size! * 2).round()}'}));
        put(_w('szCs', {'val': '${(st.size! * 2).round()}'}));
      }
    }
    if (st.underline != o.underline) put(_w('u', {'val': st.underline ? 'single' : 'none'}));
    if (st.highlight != o.highlight) {
      drop('highlight');
      drop('shd');
      if (st.highlight != null) put(_w('shd', {'val': 'clear', 'color': 'auto', 'fill': st.highlight!}));
    }
    if (isRtlText(text) && child(rPr, 'rtl') == null) put(_w('rtl'));
    final sb = StringBuffer('<w:r>');
    if (rPr.children.isNotEmpty) sb.write(rPr.toXmlString());
    var i = 0;
    for (final m in RegExp('[\t\u2028]').allMatches(text)) {
      final piece = text.substring(i, m.start);
      if (piece.isNotEmpty) sb.write('<w:t xml:space="preserve">${xmlEsc(piece)}</w:t>');
      sb.write(m[0] == '\t' ? '<w:tab/>' : '<w:br/>');
      i = m.end;
    }
    final last = text.substring(i);
    if (last.isNotEmpty) sb.write('<w:t xml:space="preserve">${xmlEsc(last)}</w:t>');
    sb.write('</w:r>');
    return sb.toString();
  }

  static const _tcPrOrder = ['cnfStyle', 'tcW', 'gridSpan', 'hMerge', 'vMerge', 'tcBorders', 'shd', 'noWrap', 'tcMar', 'textDirection', 'tcFitText', 'vAlign', 'hideMark'];

  /// خلية: الأصلية بمحتواها الحالي (وما فيها من جداول متداخلة يبقى بمكانه)، أو جديدة.
  XmlElement _tcEl(ECell cell) {
    final tc = cell.orig?.copy() ?? _w('tc');
    final paras = [for (final p in cell.paras) p.dirty || p.orig == null ? paraEl(p) : p.orig!.copy()];
    final old = tc.childElements.where((e) => e.localName == 'p').toList();
    if (old.length == paras.length) {
      for (var i = 0; i < old.length; i++) {
        tc.children[tc.children.indexOf(old[i])] = paras[i];
      }
    } else {
      final at = old.isEmpty ? tc.children.length : tc.children.indexOf(old.first);
      tc.children.insertAll(at, paras);
      for (final o in old) {
        tc.children.remove(o);
      }
      // الخلية لازم تنتهي بفقرة
      if (tc.childElements.last.localName != 'p') tc.children.add(_w('p'));
    }
    final was = cell.orig == null ? null : child(cell.orig!, 'tcPr');
    final shd = was == null ? null : child(was, 'shd');
    final fill = shd == null ? null : wAttr(shd, 'fill')?.toUpperCase();
    if ((fill == 'AUTO' ? null : fill) != cell.shade) {
      final pr = _tcPr(tc);
      pr.children.removeWhere((n) => n is XmlElement && n.localName == 'shd');
      if (cell.shade != null) putOrdered(pr, _w('shd', {'val': 'clear', 'color': 'auto', 'fill': cell.shade!}), _tcPrOrder);
    }
    return tc;
  }

  static XmlElement _tcPr(XmlElement tc) {
    final have = child(tc, 'tcPr');
    if (have != null) return have;
    final pr = _w('tcPr');
    tc.children.insert(0, pr);
    return pr;
  }

  XmlElement _tableEl(ETable t) {
    if (t.orig != null && !t.structural) {
      // محتوى الخلايا فقط: الجدول الأصلي بعروضه ودمجه وحدوده
      final tbl = t.orig!.copy();
      final trs = _trs(tbl);
      for (var r = 0; r < trs.length && r < t.rows.length; r++) {
        final tcs = _tcs(trs[r]);
        for (var c = 0; c < tcs.length && c < t.rows[r].length; c++) {
          trs[r].children[trs[r].children.indexOf(tcs[c])] = _tcEl(t.rows[r][c]);
        }
      }
      return tbl;
    }
    final cols = t.cols;
    if (cols == 0) return _w('p');
    final textW = pageWidthTw - marginsTw.$1 - marginsTw.$2;
    final widths = t.widths.length == cols ? t.widths : List.filled(cols, (textW / cols).floor());
    final sb = StringBuffer('<w:tbl><w:tblPr><w:tblW w:w="0" w:type="auto"/><w:tblBorders>');
    for (final side in const ['top', 'left', 'bottom', 'right', 'insideH', 'insideV']) {
      sb.write('<w:$side w:val="single" w:sz="4" w:space="0" w:color="${t.borderColor}"/>');
    }
    sb.write('</w:tblBorders><w:tblLayout w:type="fixed"/><w:tblLook w:val="04A0"/></w:tblPr><w:tblGrid>');
    for (final w in widths) {
      sb.write('<w:gridCol w:w="$w"/>');
    }
    sb.write('</w:tblGrid></w:tbl>');
    final tbl = parseEl(sb.toString());
    final oldPr = t.orig == null ? null : child(t.orig!, 'tblPr');
    final pr = child(tbl, 'tblPr')!;
    if (oldPr != null) {
      tbl.children[tbl.children.indexOf(pr)] = oldPr.copy();
    } else if (t.rtl) {
      pr.children.insert(0, _w('bidiVisual'));
    }
    for (final r in t.rows) {
      final tr = _w('tr');
      // ارتفاع الصف وتكراره كعنوان
      final src = r.map((c) => c.orig?.parentElement).whereType<XmlElement>().where((e) => e.localName == 'tr').firstOrNull;
      final trPr = src == null ? null : child(src, 'trPr');
      if (trPr != null) tr.children.add(trPr.copy());
      var g = 0;
      for (final cell in r) {
        final tc = _tcEl(cell);
        final p = _tcPr(tc);
        p.children.removeWhere((n) => n is XmlElement && const {'tcW', 'gridSpan', 'hMerge', 'vMerge'}.contains(n.localName));
        var w = 0;
        for (var k = g; k < g + cell.span && k < widths.length; k++) {
          w += widths[k];
        }
        g += cell.span;
        putOrdered(p, _w('tcW', {'w': '$w', 'type': 'dxa'}), _tcPrOrder);
        if (cell.span > 1) putOrdered(p, _w('gridSpan', {'val': '${cell.span}'}), _tcPrOrder);
        if (cell.vMerge != null) putOrdered(p, _w('vMerge', cell.vMerge == 'restart' ? {'val': 'restart'} : const {}), _tcPrOrder);
        tr.children.add(tc);
      }
      tbl.children.add(tr);
    }
    return tbl;
  }

  XmlElement _textBoxEl(ETextBox b, int id) {
    final cx = (b.widthCm * 360000).round(), cy = (b.heightCm * 360000).round();
    final inner = paraEl(b.para..dirty = true).toXmlString();
    return parseEl('<w:p><w:pPr><w:jc w:val="center"/></w:pPr><w:r><w:drawing><wp:inline distT="0" distB="0" distL="0" distR="0"><wp:extent cx="$cx" cy="$cy"/>'
        '<wp:docPr id="$id" name="مربع نص $id"/><wp:cNvGraphicFramePr/><a:graphic><a:graphicData uri="http://schemas.microsoft.com/office/word/2010/wordprocessingShape">'
        '<wps:wsp><wps:cNvSpPr txBox="1"/><wps:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="$cx" cy="$cy"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom>'
        '<a:solidFill><a:srgbClr val="${b.fill}"/></a:solidFill><a:ln w="12700"><a:solidFill><a:srgbClr val="${b.border}"/></a:solidFill></a:ln></wps:spPr>'
        '<wps:txbx><w:txbxContent>$inner</w:txbxContent></wps:txbx><wps:bodyPr rot="0" vert="horz" wrap="square" lIns="91440" tIns="45720" rIns="91440" bIns="45720" anchor="t"><a:noAutofit/></wps:bodyPr></wps:wsp>'
        '</a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>');
  }

  /// صور كُتبت بحفظ سابق: لا تتكرر في الملف مع كل حفظ.
  final _media = LinkedHashMap<Uint8List, (String, String, int, int)>.identity();

  XmlElement _imageEl(EImage b, int id) {
    var m = _media[b.png];
    if (m == null) {
      final d = b.png;
      final jpg = d.length > 2 && d[0] == 0xFF && d[1] == 0xD8, isPng = d.length > 4 && d[0] == 0x89 && d[1] == 0x50;
      final im = img.decodeImage(d);
      if (im == null) throw const FormatException('تعذّرت قراءة الصورة');
      final ext = jpg ? 'jpeg' : 'png';
      final name = pkg.freeName('word/media', 'nexa_image', ext);
      pkg.parts[name] = jpg || isPng ? d : img.encodePng(im);
      pkg.ensureDefault(ext, 'image/$ext');
      m = _media[b.png] = (name, pkg.addRel('word/document.xml', DocxPkg.relImage, name.substring('word/'.length)), im.width, im.height);
    }
    final (name, rid, iw, ih) = m;
    final cx = (b.widthCm * 360000).round(), cy = (cx * ih / iw).round();
    final jc = switch (b.align) { PAlign.start => 'start', PAlign.end => 'end', _ => 'center' };
    return parseEl('<w:p><w:pPr><w:jc w:val="$jc"/></w:pPr><w:r><w:drawing><wp:inline distT="0" distB="0" distL="0" distR="0"><wp:extent cx="$cx" cy="$cy"/>'
        '<wp:docPr id="$id" name="رسم $id"/><wp:cNvGraphicFramePr><a:graphicFrameLocks noChangeAspect="1"/></wp:cNvGraphicFramePr>'
        '<a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture"><pic:pic><pic:nvPicPr><pic:cNvPr id="$id" name="${name.split('/').last}"/><pic:cNvPicPr/></pic:nvPicPr>'
        '<pic:blipFill><a:blip r:embed="$rid"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill>'
        '<pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="$cx" cy="$cy"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr></pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>');
  }
}

/// ألوان التظليل الثابتة في وورد.
const highlightHex = <String?, String>{
  'yellow': 'FFFF00', 'green': '00FF00', 'cyan': '00FFFF', 'magenta': 'FF00FF', 'blue': '0000FF', 'red': 'FF0000', //
  'darkBlue': '000080', 'darkCyan': '008080', 'darkGreen': '008000', 'darkMagenta': '800080', 'darkRed': '800000', //
  'darkYellow': '808000', 'darkGray': '808080', 'lightGray': 'C0C0C0', 'black': '000000', 'white': 'FFFFFF',
};

// ---------------- عمليات على النص المنسّق ----------------

/// تنسيق [start, end) من الفقرة بـ [f]. يقسم الأجزاء عند الحدود ويدمج المتشابه.
void styleRange(EPara p, int start, int end, RStyle Function(RStyle) f) {
  if (end <= start) return;
  final out = <RSeg>[];
  var pos = 0;
  for (final s in p.segs) {
    final a = pos, b = pos + s.text.length;
    pos = b;
    if (b <= start || a >= end || s.obj != null) {
      out.add(s);
      continue;
    }
    final i1 = (start - a).clamp(0, s.text.length), i2 = (end - a).clamp(0, s.text.length);
    if (i1 > 0) out.add(s.part(s.text.substring(0, i1)));
    out.add(RSeg(s.text.substring(i1, i2), f(s.style), wrap: s.wrap));
    if (i2 < s.text.length) out.add(s.part(s.text.substring(i2)));
  }
  p.segs = mergeSegs(out);
  p.dirty = true;
}

List<RSeg> mergeSegs(List<RSeg> segs) {
  final out = <RSeg>[];
  for (final s in segs) {
    if (s.text.isEmpty && s.obj == null) continue;
    if (out.isNotEmpty && out.last.obj == null && s.obj == null && identical(out.last.wrap, s.wrap) && out.last.style == s.style) {
      out.last.text += s.text;
    } else {
      out.add(s.copy());
    }
  }
  if (out.isEmpty) out.add(RSeg('', segs.isEmpty ? const RStyle() : segs.first.style));
  return out;
}

/// تنسيق النص عند [offset] (للكتابة الجديدة وأزرار شريط الأدوات).
RStyle styleAt(EPara p, int offset) {
  if (offset <= 0) return p.segs.where((s) => s.obj == null).firstOrNull?.style ?? const RStyle();
  var pos = 0;
  RStyle? last;
  for (final s in p.segs) {
    if (s.obj == null) last = s.style;
    if (offset <= pos + s.text.length && offset > pos && s.obj == null) return s.style;
    pos += s.text.length;
  }
  return last ?? (p.segs.isEmpty ? const RStyle() : p.segs.first.style);
}

/// يطبّق تغيير نص الفقرة من [old] إلى [now]: الجزء المضاف يأخذ تنسيق [typing] (أو تنسيق ما قبله)،
/// والمحذوف يُحذف من الأجزاء. الكائنات لا تُكسر: حذف [objChar] يحذف الكائن.
void applyTextChange(EPara p, String old, String now, {RStyle? typing}) {
  if (old == now) return;
  var pre = 0;
  while (pre < old.length && pre < now.length && old.codeUnitAt(pre) == now.codeUnitAt(pre)) {
    pre++;
  }
  var suf = 0;
  while (suf < old.length - pre && suf < now.length - pre && old.codeUnitAt(old.length - 1 - suf) == now.codeUnitAt(now.length - 1 - suf)) {
    suf++;
  }
  final delA = pre, delB = old.length - suf;
  final ins = now.substring(pre, now.length - suf);
  final st = typing ?? styleAt(p, pre);
  final out = <RSeg>[];
  var pos = 0;
  var inserted = false;
  for (final s in p.segs) {
    final a = pos, b = pos + s.text.length;
    pos = b;
    if (!inserted && ins.isNotEmpty && delA <= a && (delA < b || (delA == a))) {
      out.add(RSeg(ins.replaceAll(objChar, ''), st));
      inserted = true;
    }
    if (b <= delA || a >= delB) {
      out.add(s);
      continue;
    }
    if (s.obj != null) continue; // الكائن انحذف
    final i1 = (delA - a).clamp(0, s.text.length), i2 = (delB - a).clamp(0, s.text.length);
    final keepA = s.text.substring(0, i1), keepB = s.text.substring(i2);
    if (keepA.isNotEmpty) out.add(s.part(keepA));
    if (!inserted && ins.isNotEmpty) {
      // وسط رابط: الجديد جزء منه
      out.add(RSeg(ins.replaceAll(objChar, ''), st, wrap: keepA.isNotEmpty ? s.wrap : null));
      inserted = true;
    }
    if (keepB.isNotEmpty) out.add(s.part(keepB));
  }
  if (!inserted && ins.isNotEmpty) out.add(RSeg(ins.replaceAll(objChar, ''), st));
  p.segs = mergeSegs(out);
  p.dirty = true;
}

/// يقسم الفقرة عند [offset] لفقرتين (Enter). الثانية بنفس تنسيق الفقرة.
(EPara, EPara) splitPara(EPara p, int offset) {
  final a = <RSeg>[], b = <RSeg>[];
  var pos = 0;
  for (final s in p.segs) {
    final x = pos, y = pos + s.text.length;
    pos = y;
    if (y <= offset) {
      a.add(s.copy());
    } else if (x >= offset) {
      b.add(s.copy());
    } else {
      a.add(s.part(s.text.substring(0, offset - x)));
      b.add(s.part(s.text.substring(offset - x)));
    }
  }
  final st = styleAt(p, offset);
  // نهاية القسم (sectPr داخل الفقرة) تنتقل مع آخر جزء
  final prA = _withoutSect(p.basePr), prB = p.basePr;
  final heading = p.p.styleId != null && (p.p.styleId!.startsWith('Heading') || p.p.styleId == 'Title');
  return (
    EPara(mergeSegs(a.isEmpty ? [RSeg('', st)] : a), p.p, basePr: prA, baseP: p.baseP)..dirty = true,
    // بعد العنوان نص عادي
    EPara(mergeSegs(b.isEmpty ? [RSeg('', heading ? const RStyle() : st)] : b), heading && b.isEmpty ? p.p.copyWith(clearStyle: true) : p.p, basePr: prB, baseP: p.baseP)..dirty = true,
  );
}

/// يدمج [b] بآخر [a] (Backspace بأول فقرة).
EPara joinParas(EPara a, EPara b) {
  // إذا [b] نهاية قسم، يبقى حدّ القسم بعد الدمج
  final sect = b.basePr == null ? null : child(b.basePr!, 'sectPr');
  var pr = a.basePr;
  if (sect != null) {
    pr = pr?.copy() ?? XmlElement(XmlName.fromString('w:pPr'));
    putOrdered(pr, sect.copy(), pPrOrder);
  }
  return EPara(mergeSegs([...a.segs.map((s) => s.copy()), ...b.segs.map((s) => s.copy())]), a.p, basePr: pr, baseP: a.baseP)..dirty = true;
}

XmlElement? _withoutSect(XmlElement? pPr) {
  if (pPr == null || child(pPr, 'sectPr') == null) return pPr;
  return pPr.copy()..children.removeWhere((n) => n is XmlElement && n.localName == 'sectPr');
}

// ---------------- بنية الجداول ----------------

/// خلية فارغة بشكل [like] (حدودها ومحاذاتها وخطها).
ECell _cellLike(ECell like, {int span = 1, String? vMerge}) {
  XmlElement? tc;
  final pr = like.orig == null ? null : child(like.orig!, 'tcPr');
  if (pr != null) {
    final np = pr.copy()..children.removeWhere((n) => n is XmlElement && n.localName == 'shd');
    tc = XmlElement(XmlName.fromString('w:tc'), const [], [np]);
  }
  final lp = like.paras.first;
  final para = EPara([RSeg('', styleAt(lp, lp.text.length).copyWith(bold: false))], lp.p.copyWith(list: PList.none), basePr: _withoutSect(lp.basePr), baseP: lp.baseP)..dirty = true;
  return ECell([para], orig: tc, span: span, vMerge: vMerge);
}

/// (رقم الخلية، بداية عمودها في الشبكة) للخلية التي تغطي عمود الشبكة [g].
(int, int)? cellAtGrid(List<ECell> row, int g) {
  var x = 0;
  for (var i = 0; i < row.length; i++) {
    if (g < x + row[i].span) return (i, x);
    x += row[i].span;
  }
  return null;
}

/// بداية الخلية [c] في الشبكة.
int gridStart(List<ECell> row, int c) => row.take(c).fold(0, (a, x) => a + x.span);

void _structural(ETable t) {
  if (t.widths.length != t.cols) t.widths = [];
  t
    ..structural = true
    ..dirty = true;
}

/// يدرج صفاً بمكان [at] بشكل الصف [like] (دمج الأعمدة نفسه، والدمج العمودي الذي يمر منه يستمر).
void tableInsertRow(ETable t, int at, int like) {
  final src = t.rows[like];
  final below = at < t.rows.length ? t.rows[at] : null;
  var g = 0;
  final row = <ECell>[];
  for (final c in src) {
    final b = below == null ? null : cellAtGrid(below, g);
    final cont = b != null && b.$2 == g && below![b.$1].vMerge == 'continue';
    row.add(_cellLike(c, span: c.span, vMerge: cont ? 'continue' : null));
    g += c.span;
  }
  t.rows.insert(at, row);
  _structural(t);
}

void tableDeleteRow(ETable t, int r) {
  if (t.rows.length <= 1) return;
  if (r + 1 < t.rows.length) {
    // بداية دمج عمودي تُحذف: الصف الذي تحتها يصير البداية
    for (var c = 0; c < t.rows[r].length; c++) {
      if (t.rows[r][c].vMerge != 'restart') continue;
      final g = gridStart(t.rows[r], c);
      final n = cellAtGrid(t.rows[r + 1], g);
      if (n != null && t.rows[r + 1][n.$1].vMerge == 'continue') t.rows[r + 1][n.$1].vMerge = 'restart';
    }
  }
  t.rows.removeAt(r);
  _structural(t);
}

/// يدرج عموداً قبل عمود الشبكة [g] بشكل العمود [like]. الخلية المدمجة التي يمر من وسطها تتوسع.
void tableInsertCol(ETable t, int g, int like) {
  final had = t.widths.length == t.cols && t.widths.isNotEmpty;
  final total = t.widths.fold(0, (a, b) => a + b);
  for (final row in t.rows) {
    final at = cellAtGrid(row, g);
    if (at != null && at.$2 < g) {
      row[at.$1].span++;
      continue;
    }
    final src = cellAtGrid(row, like) ?? (row.length - 1, 0);
    final i = at?.$1 ?? row.length;
    row.insert(i, _cellLike(row[src.$1], vMerge: row[src.$1].vMerge));
  }
  if (had) {
    t.widths.insert(g.clamp(0, t.widths.length), t.widths[like.clamp(0, t.widths.length - 1)]);
    final now = t.widths.fold(0, (a, b) => a + b);
    t.widths = [for (final w in t.widths) (w * total / now).round()];
  }
  _structural(t);
}

void tableDeleteCol(ETable t, int g) {
  if (t.cols <= 1) return;
  final had = t.widths.length == t.cols && t.widths.isNotEmpty;
  final total = t.widths.fold(0, (a, b) => a + b);
  for (final row in t.rows) {
    final at = cellAtGrid(row, g);
    if (at == null) continue;
    if (row[at.$1].span > 1) {
      row[at.$1].span--;
    } else {
      row.removeAt(at.$1);
    }
  }
  t.rows.removeWhere((r) => r.isEmpty);
  if (had) {
    t.widths.removeAt(g.clamp(0, t.widths.length - 1));
    final now = t.widths.fold(0, (a, b) => a + b);
    if (now > 0) t.widths = [for (final w in t.widths) (w * total / now).round()];
  }
  _structural(t);
}

/// مواضع [query] في نص كل فقرة: (رقم الكتلة، بداية، نهاية). الجداول ومربعات النص مشمولة برقم الكتلة.
List<(int, int, int, int)> findInDoc(List<EBlock> blocks, String query, {bool matchCase = false}) {
  if (query.isEmpty) return const [];
  final q = matchCase ? query : query.toLowerCase();
  final out = <(int, int, int, int)>[];
  void scan(int bi, int sub, String t) {
    final s = matchCase ? t : t.toLowerCase();
    var i = s.indexOf(q);
    while (i >= 0) {
      out.add((bi, sub, i, i + q.length));
      i = s.indexOf(q, i + q.length);
    }
  }

  for (var i = 0; i < blocks.length; i++) {
    final b = blocks[i];
    switch (b) {
      case EPara():
        scan(i, -1, b.text);
      case ETextBox():
        scan(i, -1, b.para.text);
      case ETable():
        var k = 0;
        for (final r in b.rows) {
          for (final c in r) {
            for (final p in c.paras) {
              scan(i, k++, p.text);
            }
          }
        }
      case EImage() || EOpaque():
        break;
    }
  }
  return out;
}

/// فقرات الجدول بالترتيب (لربط نتائج البحث).
List<EPara> tableParas(ETable t) => [for (final r in t.rows) for (final c in r) ...c.paras];

/// استبدال الكل في نص الفقرات (البديل يأخذ تنسيق أول حرف من المطابقة). يرجع العدد.
int replaceAllInDoc(List<EBlock> blocks, String query, String repl, {bool matchCase = false}) {
  if (query.isEmpty) return 0;
  var n = 0;
  bool doPara(EPara p) {
    var from = 0;
    var changed = false;
    while (true) {
      final t = p.text;
      final i = matchCase ? t.indexOf(query, from) : t.toLowerCase().indexOf(query.toLowerCase(), from);
      if (i < 0) break;
      final st = styleAt(p, i + 1);
      // نحذف المطابقة ثم نضيف البديل بتنسيقها
      final removed = t.replaceRange(i, i + query.length, '');
      applyTextChange(p, t, removed);
      applyTextChange(p, removed, removed.replaceRange(i, i, repl), typing: st);
      from = i + repl.length;
      n++;
      changed = true;
    }
    return changed;
  }

  for (final b in blocks) {
    switch (b) {
      case EPara():
        doPara(b);
      case ETextBox():
        if (doPara(b.para)) b.dirty = true;
      case ETable():
        for (final p in tableParas(b)) {
          if (doPara(p)) b.dirty = true;
        }
      case EImage() || EOpaque():
        break;
    }
  }
  return n;
}
