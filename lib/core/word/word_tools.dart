import 'dart:convert';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:xml/xml.dart';

import '../ooxml/package.dart' show OoxmlPackage;
import 'docx_pkg.dart';

/// أدوات ملفات وورد: البحث والاستبدال، التنسيق، الهوامش والاتجاه، الرأس والتذييل وترقيم الصفحات،
/// ضغط الصور، الدمج، التقسيم واستخراج الصفحات. كلها تعدّل الملف نفسه وتحافظ على تنسيقه.

// ---------------- البحث والاستبدال / تعديل النص بالمواضع ----------------

/// عُقد النص داخل فقرة بالترتيب (بدون الفقرات المتداخلة في مربعات النص).
List<XmlElement> _textNodes(XmlElement p) {
  final out = <XmlElement>[];
  void walk(XmlElement e) {
    for (final c in e.childElements) {
      switch (c.localName) {
        case 'p' || 'txbxContent' || 'Fallback' || 'delText':
          continue;
        case 't':
          out.add(c);
        default:
          walk(c);
      }
    }
  }

  walk(p);
  return out;
}

/// تعديل [s, e) من نص فقرة إلى [rep] مع إبقاء تنسيق أول جزء: يعمل حتى لو امتد النص على أكثر من تشغيل.
/// [edits] مرتبة ولا تتداخل. ترجع عدد ما طُبّق.
int applyTextEdits(XmlElement p, List<(int, int, String)> edits) {
  final nodes = _textNodes(p);
  if (nodes.isEmpty || edits.isEmpty) return 0;
  final texts = [for (final n in nodes) n.innerText];
  final starts = <int>[];
  var acc = 0;
  for (final t in texts) {
    starts.add(acc);
    acc += t.length;
  }
  var n = 0;
  for (final (s, e, rep) in edits.reversed) {
    if (s < 0 || e > acc || s > e) continue;
    // العقدة الي يبدأ بيها
    // العقدة التي يقع فيها أول حرف من الجزء المطلوب
    var i = 0;
    while (i < nodes.length - 1 && s >= starts[i] + texts[i].length) {
      i++;
    }
    final off = s - starts[i];
    var remaining = e - s;
    final head = texts[i].substring(0, off);
    final inFirst = (texts[i].length - off).clamp(0, remaining);
    final tail = texts[i].substring(off + inFirst);
    texts[i] = head + rep + tail;
    remaining -= inFirst;
    var j = i + 1;
    while (remaining > 0 && j < nodes.length) {
      final take = texts[j].length.clamp(0, remaining);
      texts[j] = texts[j].substring(take);
      remaining -= take;
      j++;
    }
    n++;
  }
  for (var k = 0; k < nodes.length; k++) {
    if (nodes[k].innerText != texts[k]) {
      nodes[k].innerText = texts[k];
      final pre = nodes[k].attributes.where((a) => a.name.local == 'space');
      if (pre.isEmpty) nodes[k].attributes.add(XmlAttribute(XmlName.fromString('xml:space'), 'preserve'));
    }
  }
  return n;
}

/// كل الفقرات في الأجزاء النصية (المستند والرؤوس والتذييلات والحواشي).
Iterable<(String, XmlElement)> _allParas(DocxPkg pkg) sync* {
  for (final part in pkg.textParts) {
    final d = pkg.xml(part);
    if (d == null) continue;
    for (final p in elems(d, 'p')) {
      yield (part, p);
    }
  }
}

/// بحث واستبدال في كل المستند مع إبقاء التنسيق. ترجع الملف الجديد وعدد مرات الاستبدال.
(Uint8List, int) docxFindReplace(Uint8List bytes, String find, String replace, {bool matchCase = true, bool wholeWord = false}) {
  if (find.isEmpty) throw const FormatException('اكتب النص المراد البحث عنه');
  final pkg = DocxPkg(bytes);
  var count = 0;
  final pat = RegExp(
    wholeWord ? '(?<![\\p{L}\\p{N}])${RegExp.escape(find)}(?![\\p{L}\\p{N}])' : RegExp.escape(find),
    caseSensitive: matchCase,
    unicode: true,
  );
  for (final (_, p) in _allParas(pkg).toList()) {
    final text = _textNodes(p).map((t) => t.innerText).join();
    final ms = pat.allMatches(text).toList();
    if (ms.isEmpty) continue;
    count += applyTextEdits(p, [for (final m in ms) (m.start, m.end, replace)]);
  }
  return (pkg.save(), count);
}

/// عدد مرات ظهور النص (للمعاينة قبل الاستبدال).
int docxCount(Uint8List bytes, String find, {bool matchCase = true, bool wholeWord = false}) {
  if (find.isEmpty) return 0;
  final pkg = DocxPkg(bytes);
  final pat = RegExp(wholeWord ? '(?<![\\p{L}\\p{N}])${RegExp.escape(find)}(?![\\p{L}\\p{N}])' : RegExp.escape(find), caseSensitive: matchCase, unicode: true);
  var n = 0;
  for (final (_, p) in _allParas(pkg)) {
    n += pat.allMatches(_textNodes(p).map((t) => t.innerText).join()).length;
  }
  return n;
}

/// نص فقرات المستند الرئيسي بالترتيب (للتلخيص والمقارنة والتدقيق).
List<String> docxParaTexts(Uint8List bytes) => [for (final p in elems(DocxPkg(bytes).body, 'p')) paraText(p)];

/// يستبدل نص فقرات (بالترتيب نفسه لـ [docxParaTexts]) بأقل تغيير: الأجزاء المتغيرة فقط تُستبدل،
/// فيبقى تنسيق الكلمات الأخرى كما هو.
Uint8List docxReplaceParas(Uint8List bytes, Map<int, String> changes) {
  final pkg = DocxPkg(bytes);
  final ps = elems(pkg.body, 'p').toList();
  for (final e in changes.entries) {
    if (e.key < 0 || e.key >= ps.length) continue;
    final p = ps[e.key];
    final old = _textNodes(p).map((t) => t.innerText).join();
    final d = _minimalEdit(old, e.value);
    if (d != null) applyTextEdits(p, [d]);
  }
  return pkg.save();
}

/// أصغر تعديل واحد يحوّل [a] إلى [b]: نحذف البادئة واللاحقة المشتركتين.
(int, int, String)? _minimalEdit(String a, String b) {
  if (a == b) return null;
  var s = 0;
  while (s < a.length && s < b.length && a.codeUnitAt(s) == b.codeUnitAt(s)) {
    s++;
  }
  var ea = a.length, eb = b.length;
  while (ea > s && eb > s && a.codeUnitAt(ea - 1) == b.codeUnitAt(eb - 1)) {
    ea--;
    eb--;
  }
  return (s, ea, b.substring(s, eb));
}

// ---------------- التنسيق ----------------

enum ParaAlign { keep, start, center, justify }

class DocxFormat {
  const DocxFormat({
    this.font,
    this.sizePt,
    this.color,
    this.lineSpacing,
    this.align = ParaAlign.keep,
    this.headingFont,
    this.headingSizePt,
    this.headingColor,
    this.headingBold,
  });
  final String? font;
  final double? sizePt;
  final int? color;

  /// 1.0، 1.15، 1.5، 2.0
  final double? lineSpacing;
  final ParaAlign align;
  final String? headingFont;
  final double? headingSizePt;
  final int? headingColor;
  final bool? headingBold;

  bool get isEmpty =>
      font == null && sizePt == null && color == null && lineSpacing == null && align == ParaAlign.keep && headingFont == null && headingSizePt == null && headingColor == null && headingBold == null;
}

String _hex(int argb) => (argb & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase();

void _runFormat(XmlElement rPr, String pfx, {String? font, double? size, int? color, bool? bold}) {
  if (font != null) {
    final f = wEl('rFonts', pfx, {'ascii': font, 'hAnsi': font, 'cs': font, 'eastAsia': font});
    putOrdered(rPr, f, rPrOrder);
  }
  if (bold != null) {
    putOrdered(rPr, wEl('b', pfx, bold ? const {} : const {'val': '0'}), rPrOrder);
    putOrdered(rPr, wEl('bCs', pfx, bold ? const {} : const {'val': '0'}), rPrOrder);
  }
  if (color != null) putOrdered(rPr, wEl('color', pfx, {'val': _hex(color)}), rPrOrder);
  if (size != null) {
    final hp = '${(size * 2).round().clamp(2, 3276)}';
    putOrdered(rPr, wEl('sz', pfx, {'val': hp}), rPrOrder);
    putOrdered(rPr, wEl('szCs', pfx, {'val': hp}), rPrOrder);
  }
}

/// أنماط العناوين في styles.xml (Title وHeading1..9 أو أي نمط فيه outlineLvl).
Set<String> _headingStyles(DocxPkg pkg) {
  final out = <String>{};
  final st = pkg.xml('word/styles.xml');
  if (st == null) return out;
  for (final s in elems(st, 'style')) {
    final id = wAttr(s, 'styleId') ?? '';
    final name = (child(s, 'name') == null ? '' : wAttr(child(s, 'name')!, 'val') ?? '').toLowerCase();
    final outline = child(s, 'pPr') != null && child(child(s, 'pPr')!, 'outlineLvl') != null;
    if (RegExp(r'^(heading|title|عنوان)', caseSensitive: false).hasMatch(id) || name.startsWith('heading') || name == 'title' || outline) out.add(id);
  }
  return out;
}

Uint8List docxApplyFormat(Uint8List bytes, DocxFormat f) {
  if (f.isEmpty) throw const FormatException('اختر تغييراً واحداً على الأقل');
  final pkg = DocxPkg(bytes);
  final heads = _headingStyles(pkg);
  // الافتراضي في styles.xml (للنص الذي بلا تنسيق مباشر)
  final st = pkg.xml('word/styles.xml');
  if (st != null) {
    final pfx = wPrefix(st.rootElement);
    var dd = child(st.rootElement, 'docDefaults');
    if (dd == null) {
      dd = wEl('docDefaults', pfx);
      st.rootElement.children.insert(0, dd);
    }
    var rd = child(dd, 'rPrDefault');
    if (rd == null) {
      rd = wEl('rPrDefault', pfx);
      dd.children.insert(0, rd);
    }
    var rPr = child(rd, 'rPr');
    if (rPr == null) {
      rPr = wEl('rPr', pfx);
      rd.children.add(rPr);
    }
    _runFormat(rPr, pfx, font: f.font, size: f.sizePt, color: f.color);
    // أنماط العناوين نفسها
    for (final s in elems(st, 'style')) {
      if (!heads.contains(wAttr(s, 'styleId'))) continue;
      final r = child(s, 'rPr') ?? putOrdered(s, wEl('rPr', pfx), const ['name', 'aliases', 'basedOn', 'next', 'link', 'autoRedefine', 'hidden', 'uiPriority', 'semiHidden', 'unhideWhenUsed', 'qFormat', 'locked', 'personal', 'personalCompose', 'personalReply', 'rsid', 'pPr', 'rPr', 'tblPr', 'trPr', 'tcPr', 'tblStylePr']);
      _runFormat(r, pfx, font: f.headingFont ?? f.font, size: f.headingSizePt, color: f.headingColor, bold: f.headingBold);
    }
  }
  for (final part in pkg.textParts) {
    final d = pkg.xml(part);
    if (d == null) continue;
    final pfx = wPrefix(d.rootElement);
    for (final p in elems(d, 'p')) {
      final pPr = child(p, 'pPr');
      final styleEl = pPr == null ? null : child(pPr, 'pStyle');
      final isHead = styleEl != null && heads.contains(wAttr(styleEl, 'val'));
      for (final r in elems(p, 'r').toList()) {
        // تشغيلات هذه الفقرة فقط (فقرات مربعات النص لها دورها)
        if (r.ancestors.whereType<XmlElement>().firstWhere((a) => a.localName == 'p') != p) continue;
        final rPr = props(r, 'rPr');
        if (isHead) {
          _runFormat(rPr, pfx, font: f.headingFont ?? f.font, size: f.headingSizePt, color: f.headingColor, bold: f.headingBold);
        } else {
          _runFormat(rPr, pfx, font: f.font, size: f.sizePt, color: f.color);
        }
      }
      if (part == 'word/document.xml' && (f.lineSpacing != null || f.align != ParaAlign.keep)) {
        final pp = props(p, 'pPr');
        if (f.lineSpacing != null) {
          final sp = child(pp, 'spacing') ?? putOrdered(pp, wEl('spacing', pfx), pPrOrder);
          setWAttr(sp, 'line', '${(240 * f.lineSpacing!).round()}', pfx);
          setWAttr(sp, 'lineRule', 'auto', pfx);
        }
        if (f.align != ParaAlign.keep && !isHead) {
          if (f.align == ParaAlign.start) {
            pp.children.removeWhere((c) => c is XmlElement && c.localName == 'jc');
          } else {
            putOrdered(pp, wEl('jc', pfx, {'val': f.align == ParaAlign.center ? 'center' : 'both'}), pPrOrder);
          }
        }
      }
    }
  }
  return pkg.save();
}

// ---------------- الهوامش والاتجاه ----------------

enum Paper { keep, a4, a5, letter, legal }

const paperSizes = {Paper.a4: (11906, 16838), Paper.a5: (8391, 11906), Paper.letter: (12240, 15840), Paper.legal: (12240, 20160)};

/// [margins] بالسنتيمتر (أعلى، يمين، أسفل، يسار). [landscape] null = بدون تغيير.
Uint8List docxPageSetup(Uint8List bytes, {(double, double, double, double)? margins, bool? landscape, Paper paper = Paper.keep}) {
  final pkg = DocxPkg(bytes);
  final pfx = wPrefix(pkg.body);
  var sects = elems(pkg.body, 'sectPr').toList();
  if (sects.isEmpty) {
    pkg.body.children.add(wEl('sectPr', pfx));
    sects = elems(pkg.body, 'sectPr').toList();
  }
  int tw(double cm) => (cm * 567).round();
  for (final s in sects) {
    final pg = child(s, 'pgSz') ?? putOrdered(s, wEl('pgSz', pfx, {'w': '11906', 'h': '16838'}), sectPrOrder);
    var w = int.tryParse(wAttr(pg, 'w') ?? '') ?? 11906, h = int.tryParse(wAttr(pg, 'h') ?? '') ?? 16838;
    if (paper != Paper.keep) {
      final (pw, ph) = paperSizes[paper]!;
      final land = w > h;
      (w, h) = land ? (ph, pw) : (pw, ph);
    }
    if (landscape != null && (w > h) != landscape) (w, h) = (h, w);
    setWAttr(pg, 'w', '$w', pfx);
    setWAttr(pg, 'h', '$h', pfx);
    if (w > h) {
      setWAttr(pg, 'orient', 'landscape', pfx);
    } else {
      pg.attributes.removeWhere((a) => a.name.local == 'orient');
    }
    if (margins != null) {
      final m = child(s, 'pgMar') ?? putOrdered(s, wEl('pgMar', pfx, {'header': '709', 'footer': '709', 'gutter': '0'}), sectPrOrder);
      final (t, r, b, l) = margins;
      setWAttr(m, 'top', '${tw(t)}', pfx);
      setWAttr(m, 'right', '${tw(r)}', pfx);
      setWAttr(m, 'bottom', '${tw(b)}', pfx);
      setWAttr(m, 'left', '${tw(l)}', pfx);
      for (final k in ['header', 'footer', 'gutter']) {
        if (wAttr(m, k) == null) setWAttr(m, k, k == 'gutter' ? '0' : '709', pfx);
      }
    }
  }
  return pkg.save();
}

// ---------------- الرأس والتذييل وترقيم الصفحات ----------------

class DocxHeaderFooter {
  const DocxHeaderFooter({this.header = '', this.footer = '', this.align = 'center', this.skipFirst = false, this.fontSizePt = 10});

  /// يقبل {n} رقم الصفحة و{total} عدد الصفحات و{date} التاريخ.
  final String header, footer;

  /// center (الوسط) أو start (بداية السطر: اليمين للعربي)
  final String align;
  final bool skipFirst;
  final double fontSizePt;

  bool get isEmpty => header.trim().isEmpty && footer.trim().isEmpty;
}

String _hfRuns(String text, double size, {DateTime? date}) {
  final d = date ?? DateTime.now();
  final ds = '${d.year}/${d.month.toString().padLeft(2, '0')}/${d.day.toString().padLeft(2, '0')}';
  final hp = (size * 2).round();
  final rtl = isRtlText(text);
  String run(String t) => '<w:r><w:rPr><w:sz w:val="$hp"/><w:szCs w:val="$hp"/>${rtl ? '<w:rtl/>' : ''}</w:rPr><w:t xml:space="preserve">${xmlEsc(t)}</w:t></w:r>';
  String field(String instr, String shown) => '<w:fldSimple w:instr=" $instr "><w:r><w:rPr><w:sz w:val="$hp"/><w:szCs w:val="$hp"/></w:rPr><w:t>$shown</w:t></w:r></w:fldSimple>';
  final out = StringBuffer();
  for (final m in RegExp(r'\{n\}|\{total\}|\{date\}|[^{]+|\{').allMatches(text)) {
    switch (m[0]) {
      case '{n}':
        out.write(field('PAGE', '1'));
      case '{total}':
        out.write(field('NUMPAGES', '1'));
      case '{date}':
        out.write(run(ds));
      default:
        out.write(run(m[0]!));
    }
  }
  return out.toString();
}

Uint8List docxHeaderFooter(Uint8List bytes, DocxHeaderFooter s, {DateTime? date}) {
  if (s.isEmpty) throw const FormatException('اكتب نص الرأس أو التذييل');
  final pkg = DocxPkg(bytes);
  final pfx = wPrefix(pkg.body);
  String part(String kind, String text) {
    final name = pkg.freeName('word', kind, 'xml');
    final rtl = isRtlText(text);
    final jc = s.align == 'start' ? '' : '<w:jc w:val="center"/>';
    final tag = kind == 'header' ? 'hdr' : 'ftr';
    pkg.parts[name] = Uint8List(0);
    pkg.setXml(
        name,
        XmlDocument.parse('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
            '<w:$tag xmlns:w="${DocxPkg.nsW}" xmlns:r="${DocxPkg.nsR}"><w:p><w:pPr>${rtl ? '<w:bidi/>' : ''}$jc</w:pPr>${_hfRuns(text, s.fontSizePt, date: date)}</w:p></w:$tag>'));
    pkg.ensureOverride(name, 'application/vnd.openxmlformats-officedocument.wordprocessingml.$kind+xml');
    return pkg.addRel('word/document.xml', kind == 'header' ? DocxPkg.relHeader : DocxPkg.relFooter, name.substring('word/'.length));
  }

  final hid = s.header.trim().isEmpty ? null : part('header', s.header.trim());
  final fid = s.footer.trim().isEmpty ? null : part('footer', s.footer.trim());
  var sects = elems(pkg.body, 'sectPr').toList();
  if (sects.isEmpty) {
    pkg.body.children.add(wEl('sectPr', pfx));
    sects = elems(pkg.body, 'sectPr').toList();
  }
  for (final sp in sects) {
    void ref(String local, String id) {
      sp.children.removeWhere((c) => c is XmlElement && c.localName == local && (wAttr(c, 'type') ?? 'default') == 'default');
      // مراجع الرأس والتذييل أول عناصر القسم (بأي ترتيب بينها)
      sp.children.insert(0, XmlElement(wn(local, pfx), [XmlAttribute(wn('type', pfx), 'default'), XmlAttribute(XmlName.fromString('r:id'), id)]));
    }

    if (hid != null) ref('headerReference', hid);
    if (fid != null) ref('footerReference', fid);
    if (s.skipFirst) putOrdered(sp, wEl('titlePg', pfx), sectPrOrder);
  }
  // r: مطلوب على الجذر
  final root = pkg.document.rootElement;
  if (!root.attributes.any((a) => a.name.prefix == 'xmlns' && a.name.local == 'r')) {
    root.attributes.add(XmlAttribute(XmlName.fromString('xmlns:r'), DocxPkg.nsR));
  }
  return pkg.save();
}

// ---------------- ضغط الصور ----------------

class CompressReport {
  const CompressReport(this.bytes, this.images, this.before, this.after);
  final Uint8List bytes;
  final int images, before, after;
}

/// يصغّر الصور الكبيرة داخل المستند ويعيد ضغطها. PNG بلا شفافية يصير JPEG إذا كان أصغر.
CompressReport docxCompressImages(Uint8List bytes, {int maxSide = 1600, int quality = 75}) => compressMedia(DocxPkg(bytes), 'word', maxSide: maxSide, quality: quality);

/// ضغط صور ملف أوفيس ([root] هو word أو ppt).
CompressReport compressMedia(OpcPkg pkg, String root, {int maxSide = 1600, int quality = 75}) {
  var count = 0, before = 0, after = 0;
  final renames = <String, String>{};
  for (final name in pkg.parts.keys.toList()) {
    if (!name.startsWith('$root/media/')) continue;
    final ext = name.substring(name.lastIndexOf('.') + 1).toLowerCase();
    if (!['png', 'jpg', 'jpeg'].contains(ext)) continue;
    final data = pkg.parts[name]!;
    final im = img.decodeImage(data);
    if (im == null) continue;
    var w = im.width, h = im.height;
    final big = w > maxSide || h > maxSide;
    final resized = big ? img.copyResize(im, width: w >= h ? maxSide : null, height: h > w ? maxSide : null, interpolation: img.Interpolation.average) : im;
    w = resized.width;
    h = resized.height;
    Uint8List? out;
    String? newName;
    if (ext == 'png') {
      final opaque = !resized.hasAlpha || resized.every((p) => p.a >= 255);
      if (opaque) {
        final j = img.encodeJpg(resized, quality: quality);
        if (j.length < data.length * 0.9) {
          out = j;
          newName = '${name.substring(0, name.lastIndexOf('.'))}.jpeg';
          while (pkg.parts.containsKey(newName)) {
            newName = '${newName!.substring(0, newName.length - 5)}_.jpeg';
          }
        }
      }
      if (out == null && big) {
        final p = img.encodePng(resized, level: 9);
        if (p.length < data.length) out = p;
      }
    } else {
      final j = img.encodeJpg(resized, quality: quality);
      if (j.length < data.length * 0.95) out = j;
    }
    if (out == null) continue;
    before += data.length;
    after += out.length;
    count++;
    if (newName != null) {
      pkg.parts.remove(name);
      pkg.parts[newName] = out;
      renames[name.substring(root.length + 1)] = newName.substring(root.length + 1);
    } else {
      pkg.parts[name] = out;
    }
  }
  if (renames.isNotEmpty) {
    pkg.ensureDefault('jpeg', 'image/jpeg');
    for (final relPart in pkg.parts.keys.where((k) => k.endsWith('.rels')).toList()) {
      final d = pkg.xml(relPart)!;
      // مجلد الجزء صاحب العلاقات: word/_rels/document.xml.rels ← word
      final dir = relPart.contains('/_rels/') ? relPart.substring(0, relPart.indexOf('/_rels/')) : '';
      for (final r in d.rootElement.childElements) {
        final t = r.getAttribute('Target');
        if (t == null || r.getAttribute('TargetMode') == 'External') continue;
        final full = OoxmlPackage.resolvePath(dir, t);
        for (final e in renames.entries) {
          if (full == '$root/${e.key}') {
            final oldFile = e.key.substring(e.key.lastIndexOf('/') + 1), newFile = e.value.substring(e.value.lastIndexOf('/') + 1);
            r.setAttribute('Target', t.substring(0, t.length - oldFile.length) + newFile);
          }
        }
      }
    }
  }
  return CompressReport(pkg.save(), count, before, after);
}

// ---------------- الصفحات: التقسيم والاستخراج ----------------

/// كيف تُعرف حدود الصفحات.
enum PageMode {
  /// كما حفظها برنامج وورد آخر مرة (علامات الصفحات المرسومة) مع فواصل الصفحات اليدوية.
  rendered,

  /// فواصل الصفحات اليدوية وفواصل الأقسام فقط.
  manual,

  /// كل عنوان رئيسي (Heading 1) يبدأ جزءاً جديداً.
  headings,
}

bool _isRenderedBreak(XmlElement e) => e.localName == 'lastRenderedPageBreak';
bool _isPageBr(XmlElement e) => e.localName == 'br' && wAttr(e, 'type') == 'page';

/// يقسم [node] حول العلامة [m] (فاصل صفحة) إلى نسختين: ما قبلها وما بعدها، والعلامة تُحذف.
/// خصائص الفقرة والتشغيل (pPr وrPr) تبقى في النسختين.
(XmlElement, XmlElement) _splitAround(XmlElement node, XmlElement m) {
  XmlElement shell() => XmlElement(XmlName.fromString(node.name.qualified), [for (final a in node.attributes) a.copy()]);
  final before = shell(), after = shell();
  var passed = false;
  for (final c in node.children) {
    if (c is XmlElement && (c.localName == 'rPr' || c.localName == 'pPr')) {
      before.children.add(c.copy());
      after.children.add(c.copy());
      continue;
    }
    if (identical(c, m)) {
      passed = true;
      continue;
    }
    if (!passed && c is XmlElement && m.ancestors.contains(c)) {
      final (x, y) = _splitAround(c, m);
      before.children.add(x);
      after.children.add(y);
      passed = true;
      continue;
    }
    (passed ? after : before).children.add(c.copy());
  }
  return (before, after);
}

(XmlElement, XmlElement) _splitParaAt(XmlElement p, XmlElement marker) {
  final (a, b) = _splitAround(p, marker);
  // فاصل القسم يخص نهاية الفقرة: يبقى في الجزء الثاني فقط
  final ap = child(a, 'pPr');
  if (ap != null) ap.children.removeWhere((c) => c is XmlElement && c.localName == 'sectPr');
  final bp = child(b, 'pPr');
  if (bp != null) bp.children.removeWhere((c) => c is XmlElement && c.localName == 'pageBreakBefore');
  return (a, b);
}

/// أول فاصل صفحة في الفقرة (خارج مربعات النص).
XmlElement? _firstBreak(XmlElement p, bool rendered) {
  for (final e in p.descendants.whereType<XmlElement>()) {
    if (!(_isPageBr(e) || (rendered && _isRenderedBreak(e)))) continue;
    if (e.ancestors.whereType<XmlElement>().any((a) => a.localName == 'txbxContent' || a.localName == 'Fallback')) continue;
    return e;
  }
  return null;
}

bool _hasText(XmlElement p) => paraText(p).trim().isNotEmpty || elems(p, 'drawing').isNotEmpty || elems(p, 'pict').isNotEmpty;

/// كتل المستند مقسمة إلى صفحات (أو أجزاء). كل كتلة فقرة أو جدول أو غيرهما (بدون sectPr الأخير).
List<List<XmlElement>> docxPages(DocxPkg pkg, PageMode mode) {
  final body = pkg.body;
  final blocks = body.childElements.where((e) => e.localName != 'sectPr').toList();
  final heads = mode == PageMode.headings ? _headingStyles(pkg) : const <String>{};
  final pages = <List<XmlElement>>[[]];
  void cut() {
    if (pages.last.isNotEmpty) pages.add([]);
  }

  for (final b0 in blocks) {
    var b = b0.copy();
    if (b.localName != 'p') {
      pages.last.add(b);
      continue;
    }
    final pPr = child(b, 'pPr');
    if (mode == PageMode.headings) {
      final st = pPr == null ? null : child(pPr, 'pStyle');
      final outline = pPr == null ? null : child(pPr, 'outlineLvl');
      final isH1 = (st != null && heads.contains(wAttr(st, 'val')) && RegExp(r'1$|^Title', caseSensitive: false).hasMatch(wAttr(st, 'val') ?? '')) || (outline != null && wAttr(outline, 'val') == '0');
      if (isH1) cut();
      pages.last.add(b);
      continue;
    }
    if (pPr != null && child(pPr, 'pageBreakBefore') != null && toggleOn(child(pPr, 'pageBreakBefore')!)) {
      cut();
      pPr.children.remove(child(pPr, 'pageBreakBefore'));
    }
    // فواصل داخل الفقرة بالترتيب: ما قبل الفاصل لصفحة، وما بعده للتالية
    var split = false;
    for (var guard = 0; guard < 500; guard++) {
      final m = _firstBreak(b, mode == PageMode.rendered);
      if (m == null) break;
      final (a, rest) = _splitParaAt(b, m);
      if (_hasText(a)) pages.last.add(a);
      cut();
      b = rest;
      split = true;
    }
    // السطر الفارغ الأصلي يبقى (مسافات المستند)، والبقايا الفارغة من التقسيم تُترك
    final hasSect = child(b, 'pPr') != null && child(child(b, 'pPr')!, 'sectPr') != null;
    if (!split || _hasText(b) || hasSect) pages.last.add(b);
    // فاصل قسم داخل الفقرة: صفحة جديدة بعدها (إلا إذا القسم متصل)
    final sp = child(b, 'pPr') == null ? null : child(child(b, 'pPr')!, 'sectPr');
    if (sp != null) {
      final type = child(sp, 'type');
      if (type == null || wAttr(type, 'val') != 'continuous') cut();
    }
  }
  if (pages.length > 1 && pages.last.isEmpty) pages.removeLast();
  return pages;
}

bool toggleOn(XmlElement e) {
  final v = wAttr(e, 'val');
  return v == null || !(v == '0' || v == 'false' || v == 'off');
}

/// عدد الصفحات (أو الأجزاء) حسب الطريقة.
int docxPageCount(Uint8List bytes, PageMode mode) => docxPages(DocxPkg(bytes), mode).length;

/// هل في الملف علامات صفحات محفوظة من برنامج وورد؟
bool docxHasRenderedPages(Uint8List bytes) => elems(DocxPkg(bytes).body, 'lastRenderedPageBreak').isNotEmpty;

/// ملف جديد فيه الصفحات [pages] فقط (من 0، بالترتيب المعطى)، بنفس التنسيق والصور.
Uint8List docxPickPages(Uint8List bytes, List<int> pages, PageMode mode) {
  final pkg = DocxPkg(bytes);
  final all = docxPages(pkg, mode);
  final body = pkg.body;
  final sect = body.childElements.where((e) => e.localName == 'sectPr').toList();
  body.children.clear();
  for (var k = 0; k < pages.length; k++) {
    final i = pages[k];
    if (i < 0 || i >= all.length) continue;
    final blocks = all[i];
    for (var j = 0; j < blocks.length; j++) {
      final b = blocks[j].copy();
      if (k > 0 && j == 0 && b.localName == 'p') {
        putOrdered(props(b, 'pPr'), wEl('pageBreakBefore', wPrefix(body)), pPrOrder);
      }
      // أقسام داخلية قد تشير لرؤوس: تبقى صالحة لأن كل الأجزاء محفوظة
      body.children.add(b);
    }
  }
  if (body.children.isEmpty) body.children.add(wEl('p', wPrefix(body)));
  body.children.addAll(sect.map((e) => e.copy()));
  _pruneMedia(pkg);
  return pkg.save();
}

/// يقسم الملف: كل صفحة (أو جزء) في ملف، أو كل [every] صفحات في ملف.
List<Uint8List> docxSplit(Uint8List bytes, PageMode mode, {int every = 1}) {
  final n = docxPageCount(bytes, mode);
  final step = every < 1 ? 1 : every;
  return [for (var s = 0; s < n; s += step) docxPickPages(bytes, [for (var i = s; i < s + step && i < n; i++) i], mode)];
}

/// يحذف الصور التي لم يعد المستند يشير إليها (بعد التقسيم).
void _pruneMedia(DocxPkg pkg) {
  final used = <String>{};
  for (final part in pkg.textParts) {
    final d = pkg.xml(part);
    if (d == null) continue;
    for (final e in d.descendants.whereType<XmlElement>()) {
      for (final a in e.attributes) {
        if (a.name.prefix == 'r' || a.name.local == 'embed' || a.name.local == 'link') used.add(a.value);
      }
    }
  }
  final relsPath = DocxPkg.relsOf('word/document.xml');
  final rels = pkg.xml(relsPath);
  if (rels == null) return;
  final drop = <String>[];
  rels.rootElement.children.removeWhere((r) {
    if (r is! XmlElement) return false;
    if (r.getAttribute('Type') != DocxPkg.relImage) return false;
    if (used.contains(r.getAttribute('Id'))) return false;
    drop.add(r.getAttribute('Target') ?? '');
    return true;
  });
  // الصورة قد تستعملها أجزاء أخرى (رأس): نحذف فقط ما لا يشير إليه أي ملف علاقات آخر
  for (final t in drop) {
    final path = 'word/$t';
    final elsewhere = pkg.parts.keys.where((k) => k.endsWith('.rels') && k != relsPath).any((k) => (pkg.xml(k)?.toXmlString() ?? '').contains(t));
    if (!elsewhere) pkg.parts.remove(path);
  }
}

// ---------------- الدمج ----------------

/// يدمج ملفات وورد بالترتيب في ملف واحد: الأول أساس (أنماطه وهوامشه)، والباقي يضاف بعده مع صوره وأنماطه وقوائمه.
Uint8List docxMerge(List<Uint8List> files, {bool pageBreak = true}) {
  if (files.length < 2) throw const FormatException('اختر ملفين أو أكثر للدمج');
  final base = DocxPkg(files.first);
  final body = base.body;
  final pfx = wPrefix(body);
  final finalSect = body.childElements.where((e) => e.localName == 'sectPr').toList();
  body.children.removeWhere((c) => c is XmlElement && c.localName == 'sectPr');
  var idOffset = 100000;
  for (var k = 1; k < files.length; k++) {
    final src = DocxPkg(files[k]);
    final srcRels = src.relMap('word/document.xml');
    final relMapNew = <String, String?>{}, copied = <String, String>{};
    _adoptIgnorable(base.document.rootElement, src.document.rootElement);
    // الأنماط المفقودة
    _copyStyles(base, src);
    final numMap = _copyNumbering(base, src, 1000 * k);
    final blocks = src.body.childElements.where((e) => e.localName != 'sectPr').map(detached).toList();
    for (final b in blocks) {
      // ما لا يمكن نقله بأمان: مراجع الحواشي والتعليقات، وأقسام الملف المضاف برؤوسه
      for (final x in [...elems(b, 'footnoteReference'), ...elems(b, 'endnoteReference'), ...elems(b, 'commentReference'), ...elems(b, 'commentRangeStart'), ...elems(b, 'commentRangeEnd'), ...elems(b, 'sectPr')]) {
        x.parent?.children.remove(x);
      }
      final broken = <XmlElement>[];
      for (final e in [b, ...b.descendants.whereType<XmlElement>()]) {
        for (final a in e.attributes.toList()) {
          if (a.name.prefix != 'r' || !srcRels.containsKey(a.value) && !const {'id', 'embed', 'link', 'pict'}.contains(a.name.local)) continue;
          final to = relMapNew.putIfAbsent(a.value, () => _copyRel(base, src, srcRels[a.value], copied));
          if (to != null) {
            a.value = to;
          } else {
            // إشارة إلى جزء مفقود: بقاؤها يمنع وورد من فتح الملف
            e.attributes.remove(a);
            if (e.localName != 'hyperlink') broken.add(e);
          }
        }
        if (e.localName == 'docPr' || e.localName == 'cNvPr') {
          final id = int.tryParse(e.getAttribute('id') ?? '');
          if (id != null) e.setAttribute('id', '${id + idOffset}');
        }
        if ((e.localName == 'bookmarkStart' || e.localName == 'bookmarkEnd') && int.tryParse(wAttr(e, 'id') ?? '') != null) {
          setWAttr(e, 'id', '${int.parse(wAttr(e, 'id')!) + idOffset}', pfx);
        }
        if (e.localName == 'numId' && e.parentElement?.localName == 'numPr') {
          final v = wAttr(e, 'val');
          if (v != null && numMap.containsKey(v)) setWAttr(e, 'val', numMap[v]!, pfx);
        }
      }
      for (final e in broken) {
        for (XmlElement? up = e; up != null; up = up.parentElement) {
          if (!const {'drawing', 'pict', 'object'}.contains(up.localName)) continue;
          up.parent?.children.remove(up);
          break;
        }
      }
    }
    if (pageBreak && blocks.isNotEmpty) {
      if (blocks.first.localName == 'p') {
        putOrdered(props(blocks.first, 'pPr'), wEl('pageBreakBefore', pfx), pPrOrder);
      } else {
        body.children.add(fragment('<w:p><w:r><w:br w:type="page"/></w:r></w:p>').first);
      }
    }
    body.children.addAll(blocks);
    idOffset += 100000;
  }
  body.children.addAll(finalSect);
  return base.save();
}

/// خصائص الإصدارات الأحدث (w14، w16…) يعلنها الملف المضاف «قابلة للتجاهل»: نعلنها في الأساس أيضاً، وإلا رفض وورد الملف.
void _adoptIgnorable(XmlElement base, XmlElement src) {
  const mc = 'http://schemas.openxmlformats.org/markup-compatibility/2006';
  XmlAttribute? attr(XmlElement e) => e.attributes.where((a) => a.name.local == 'Ignorable').firstOrNull;
  String? ns(XmlElement e, String p) => e.attributes.where((a) => a.name.prefix == 'xmlns' && a.name.local == p).firstOrNull?.value;
  List<String> names(XmlElement e) => (attr(e)?.value ?? '').split(RegExp(r'\s+')).where((s) => s.isNotEmpty).toList();
  final known = names(base), add = [for (final p in names(src)) if (!known.contains(p) && ns(src, p) != null) p];
  if (add.isEmpty) return;
  for (final p in add) {
    if (ns(base, p) == null) base.setAttribute('xmlns:$p', ns(src, p));
  }
  final all = [...known, ...add].join(' '), now = attr(base);
  if (now != null) {
    now.value = all;
  } else {
    if (ns(base, 'mc') == null) base.setAttribute('xmlns:mc', mc);
    base.setAttribute('mc:Ignorable', all);
  }
}

/// ينقل ما تشير إليه العلاقة إلى الملف الأساس ويرجع معرّفها الجديد، أو null إذا كان مفقوداً في مصدره.
String? _copyRel(DocxPkg base, DocxPkg src, (String, String, bool)? rel, Map<String, String> copied) {
  if (rel == null) return null;
  final (type, target, external) = rel;
  if (external) return base.addRel('word/document.xml', type, target, external: true);
  final srcPath = target.startsWith('/') ? target.substring(1) : 'word/$target';
  if (!src.has(srcPath)) return null;
  return base.addRel('word/document.xml', type, '/${_copyPart(base, src, srcPath, copied)}');
}

/// ينقل جزءاً (صورة، رسم بياني…) مع كل ما يتبعه (جدول بيانات الرسم، ألوانه…) باسم جديد لا يتعارض.
String _copyPart(DocxPkg base, DocxPkg src, String srcPath, Map<String, String> copied) {
  final was = copied[srcPath];
  if (was != null) return was;
  final file = srcPath.substring(srcPath.lastIndexOf('/') + 1), dot = file.lastIndexOf('.');
  final ext = dot < 0 ? 'bin' : file.substring(dot + 1), stem = dot < 0 ? file : file.substring(0, dot);
  final cut = srcPath.lastIndexOf('/'), dest = base.freeName(cut < 0 ? 'word' : srcPath.substring(0, cut), '${stem}_m', ext);
  copied[srcPath] = dest;
  src.flush({srcPath});
  base.parts[dest] = src.parts[srcPath]!;
  final ct = switch (ext.toLowerCase()) {
    'png' => 'image/png',
    'jpg' || 'jpeg' => 'image/jpeg',
    'gif' => 'image/gif',
    'bmp' => 'image/bmp',
    'emf' => 'image/x-emf',
    'wmf' => 'image/x-wmf',
    'tif' || 'tiff' => 'image/tiff',
    'svg' => 'image/svg+xml',
    _ => null,
  };
  if (ct != null) {
    base.ensureDefault(ext, ct);
  } else {
    // أنواع أخرى (كائن مضمّن): ننقل نوع المحتوى من الملف المصدر
    final srcTypes = src.xml('[Content_Types].xml')!.rootElement;
    final o = srcTypes.childElements.where((x) => x.localName == 'Override' && x.getAttribute('PartName') == '/$srcPath');
    final d = srcTypes.childElements.where((x) => x.localName == 'Default' && (x.getAttribute('Extension') ?? '').toLowerCase() == ext.toLowerCase());
    if (o.isNotEmpty) base.ensureOverride(dest, o.first.getAttribute('ContentType')!);
    if (d.isNotEmpty) base.ensureDefault(ext, d.first.getAttribute('ContentType')!);
  }
  if (src.has(OpcPkg.relsOf(srcPath))) {
    final rels = XmlDocument.parse(src.rels(srcPath).toXmlString());
    for (final e in rels.rootElement.childElements.toList()) {
      if (e.getAttribute('TargetMode') == 'External') continue;
      final t = src.target(srcPath, e.getAttribute('Id'));
      t == null || !src.has(t) ? e.parent!.children.remove(e) : e.setAttribute('Target', '/${_copyPart(base, src, t, copied)}');
    }
    base.parts[OpcPkg.relsOf(dest)] = utf8.encode(rels.toXmlString());
  }
  return dest;
}

void _copyStyles(DocxPkg base, DocxPkg src) {
  final bs = base.xml('word/styles.xml'), ss = src.xml('word/styles.xml');
  if (bs == null || ss == null) return;
  final have = {for (final s in elems(bs, 'style')) wAttr(s, 'styleId')};
  _adoptIgnorable(bs.rootElement, ss.rootElement);
  for (final s in elems(ss, 'style')) {
    final id = wAttr(s, 'styleId');
    if (id == null || have.contains(id)) continue;
    bs.rootElement.children.add(detached(s));
    have.add(id);
  }
}

/// ينقل القوائم المرقمة (numbering.xml) بأرقام جديدة. يرجع خريطة numId القديم ← الجديد.
Map<String, String> _copyNumbering(DocxPkg base, DocxPkg src, int offset) {
  final sn = src.xml('word/numbering.xml');
  if (sn == null) return const {};
  var bn = base.xml('word/numbering.xml');
  if (bn == null) {
    base.parts['word/numbering.xml'] = Uint8List(0);
    bn = XmlDocument.parse('<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:numbering xmlns:w="${DocxPkg.nsW}"/>');
    base.setXml('word/numbering.xml', bn);
    base.ensureOverride('word/numbering.xml', 'application/vnd.openxmlformats-officedocument.wordprocessingml.numbering+xml');
    base.addRel('word/document.xml', DocxPkg.relNumbering, 'numbering.xml');
  }
  final root = bn.rootElement;
  final pfx = wPrefix(root);
  final map = <String, String>{};
  final abs = <XmlElement>[], nums = <XmlElement>[];
  _adoptIgnorable(root, sn.rootElement);
  for (final a in elems(sn, 'abstractNum')) {
    final c = detached(a);
    // نقاط على شكل صور: صورها لا تنتقل
    for (final x in elems(c, 'lvlPicBulletId').toList()) {
      x.parent?.children.remove(x);
    }
    final id = int.tryParse(wAttr(c, 'abstractNumId') ?? '');
    if (id == null) continue;
    setWAttr(c, 'abstractNumId', '${id + offset}', pfx);
    // نمط مرتبط برقم قديم ما ينسخ
    c.children.removeWhere((x) => x is XmlElement && (x.localName == 'nsid' || x.localName == 'numStyleLink' || x.localName == 'styleLink'));
    abs.add(c);
  }
  for (final n in elems(sn, 'num')) {
    final c = detached(n);
    final id = wAttr(c, 'numId');
    if (id == null) continue;
    final nid = '${(int.tryParse(id) ?? 0) + offset}';
    map[id] = nid;
    setWAttr(c, 'numId', nid, pfx);
    final an = child(c, 'abstractNumId');
    if (an != null) setWAttr(an, 'val', '${(int.tryParse(wAttr(an, 'val') ?? '') ?? 0) + offset}', pfx);
    nums.add(c);
  }
  // المخطط: كل abstractNum قبل أول num
  final firstNum = root.children.indexWhere((x) => x is XmlElement && x.localName == 'num');
  if (firstNum < 0) {
    root.children.addAll(abs);
  } else {
    root.children.insertAll(firstNum, abs);
  }
  final lastNum = root.children.lastIndexWhere((x) => x is XmlElement && x.localName == 'num');
  root.children.insertAll(lastNum < 0 ? root.children.length : lastNum + 1, nums);
  return map;
}
