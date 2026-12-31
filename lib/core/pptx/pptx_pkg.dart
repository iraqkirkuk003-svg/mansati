import 'dart:math' as math;
import 'dart:typed_data';

import 'package:xml/xml.dart';

import '../word/docx_pkg.dart';

const nsA = 'http://schemas.openxmlformats.org/drawingml/2006/main';
const nsP = 'http://schemas.openxmlformats.org/presentationml/2006/main';
const nsR = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
const _rel = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships';

/// وحدات بوربوينت (EMU) في النقطة الواحدة.
const emu = 12700;

/// عنصر من نص XML ببادئات بوربوينت المعتادة.
XmlElement pEl(String xml) => XmlDocument.parse('<root xmlns:a="$nsA" xmlns:p="$nsP" xmlns:r="$nsR" xmlns:c="http://schemas.openxmlformats.org/drawingml/2006/chart" xmlns:p14="http://schemas.microsoft.com/office/powerpoint/2010/main">$xml</root>').rootElement.childElements.first.copy();

class SlideRef {
  const SlideRef(this.path, this.rid, this.id);
  final String path, rid;
  final int id;
}

/// ملف بوربوينت (pptx): الشرائح وترتيبها، والتخطيطات والقالب.
class PptxPkg extends OpcPkg {
  PptxPkg(super.bytes) {
    main = parts.keys.where((k) => k == 'ppt/presentation.xml').firstOrNull ?? '';
    if (main.isEmpty || xml(main) == null) throw const FormatException('هذا ليس ملف بوربوينت صالحاً (.pptx)');
  }
  late final String main;

  XmlElement get pres => xml(main)!.rootElement;

  List<SlideRef> get slides {
    final list = child(pres, 'sldIdLst');
    if (list == null) return const [];
    // تُسأل عشرات المرات في كل ضغطة زر: النتيجة نفسها ما دامت العناصر والعلاقات والأجزاء لم تتغير
    final els = list.childElements.toList(), rels = xml(OpcPkg.relsOf(main)), n = rels?.rootElement.children.length ?? 0, k = _slidesKey;
    if (k != null && k.$2 == rels && k.$3 == n && k.$4 == parts.length && k.$1.length == els.length) {
      var same = true;
      for (var i = 0; i < els.length && same; i++) {
        same = identical(els[i], k.$1[i]);
      }
      if (same) return _slides;
    }
    final map = relMap(main), out = <SlideRef>[];
    for (final e in els) {
      final rid = e.attributes.where((a) => a.name.local == 'id' && a.name.prefix != null).firstOrNull?.value;
      final path = rid == null || !map.containsKey(rid) ? null : target(main, rid, map);
      if (rid != null && path != null && has(path)) out.add(SlideRef(path, rid, int.tryParse(e.getAttribute('id') ?? '') ?? 256));
    }
    _slidesKey = (els, rels, n, parts.length);
    return _slides = List.unmodifiable(out);
  }

  (List<XmlElement>, XmlDocument?, int, int)? _slidesKey;
  List<SlideRef> _slides = const [];

  /// مقاس الشريحة بالنقاط.
  (double, double) get size {
    final s = child(pres, 'sldSz');
    return ((double.tryParse(s?.getAttribute('cx') ?? '') ?? 12192000) / emu, (double.tryParse(s?.getAttribute('cy') ?? '') ?? 6858000) / emu);
  }

  String? layoutOf(String slide) => related(slide, 'slideLayout');
  String? masterOf(String layout) => related(layout, 'slideMaster');

  /// التخطيطات: المسار، والاسم الظاهر، والنوع.
  List<(String, String, String)> get layouts {
    final out = <(String, String, String)>[];
    for (final m in [for (final e in child(pres, 'sldMasterIdLst')?.childElements ?? const <XmlElement>[]) target(main, e.attributes.where((a) => a.name.local == 'id' && a.name.prefix != null).firstOrNull?.value)]) {
      if (m == null || !has(m)) continue;
      for (final e in child(xml(m)!.rootElement, 'sldLayoutIdLst')?.childElements ?? const <XmlElement>[]) {
        final p = target(m, e.attributes.where((a) => a.name.local == 'id' && a.name.prefix != null).firstOrNull?.value);
        if (p == null || !has(p)) continue;
        final r = xml(p)!.rootElement, name = child(r, 'cSld')?.getAttribute('name') ?? '', type = r.getAttribute('type') ?? '';
        out.add((p, _layoutNames[type] ?? _layoutNames[name] ?? (name.isEmpty ? 'تخطيط' : name), type));
      }
    }
    return out;
  }

  static const _layoutNames = {
    'title': 'شريحة عنوان', 'obj': 'عنوان ومحتوى', 'tx': 'عنوان ونص', 'secHead': 'عنوان مقطع', 'twoObj': 'محتويان', 'twoTxTwoObj': 'مقارنة', 'titleOnly': 'عنوان فقط', 'blank': 'فارغة', //
    'objTx': 'محتوى مع تسمية', 'picTx': 'صورة مع تسمية', 'vertTx': 'عنوان ونص عمودي', 'vertTitleAndTx': 'عنوان عمودي ونص',
    'Title Slide': 'شريحة عنوان', 'Title and Content': 'عنوان ومحتوى', 'Section Header': 'عنوان مقطع', 'Two Content': 'محتويان', 'Comparison': 'مقارنة', 'Title Only': 'عنوان فقط', 'Blank': 'فارغة', 'Content with Caption': 'محتوى مع تسمية', 'Picture with Caption': 'صورة مع تسمية',
  };

  XmlElement _idList() {
    final have = child(pres, 'sldIdLst');
    if (have != null) return have;
    final e = pEl('<p:sldIdLst/>');
    final after = child(pres, 'handoutMasterIdLst') ?? child(pres, 'notesMasterIdLst') ?? child(pres, 'sldMasterIdLst');
    pres.children.insert(after == null ? 0 : pres.children.indexOf(after) + 1, e);
    return e;
  }

  void _link(String path, int at) {
    final rid = addRel(main, '$_rel/slide', path.substring('ppt/'.length));
    final list = _idList();
    final id = list.childElements.fold(255, (m, e) => math.max(m, int.tryParse(e.getAttribute('id') ?? '') ?? 0)) + 1;
    final e = pEl('<p:sldId id="$id" r:id="$rid"/>');
    final kids = list.childElements.toList();
    at >= kids.length ? list.children.add(e) : list.children.insert(list.children.indexOf(kids[at]), e);
  }

  /// يضيف شريحة موجودة كجزء إلى ترتيب العرض.
  void linkSlide(String path, int at) => _link(path, at);

  /// يسجّل قالباً مضافاً، بمعرّفات لا تتكرر مع تخطيطات القوالب الأخرى.
  void linkMaster(String path) {
    final list = child(pres, 'sldMasterIdLst')!;
    var id = 2147483648;
    for (final m in list.childElements) {
      id = math.max(id, int.tryParse(m.getAttribute('id') ?? '') ?? 0);
      final p = target(main, m.attributes.where((a) => a.name.local == 'id' && a.name.prefix != null).firstOrNull?.value);
      for (final l in p == null || !has(p) ? const <XmlElement>[] : child(xml(p)!.rootElement, 'sldLayoutIdLst')?.childElements ?? const <XmlElement>[]) {
        id = math.max(id, int.tryParse(l.getAttribute('id') ?? '') ?? 0);
      }
    }
    list.children.add(pEl('<p:sldMasterId id="${++id}" r:id="${addRel(main, '$_rel/slideMaster', '/$path')}"/>'));
    for (final l in child(xml(path)!.rootElement, 'sldLayoutIdLst')?.childElements ?? const <XmlElement>[]) {
      l.setAttribute('id', '${++id}');
    }
  }

  String _newPart(String xmlText) {
    final path = freeName('ppt/slides', 'slide', 'xml');
    parts[path] = Uint8List(0);
    setXml(path, XmlDocument.parse(xmlText));
    ensureOverride(path, 'application/vnd.openxmlformats-officedocument.presentationml.slide+xml');
    return path;
  }

  /// شريحة جديدة بتخطيط [layout] في الموضع [at]: خاناتها فارغة كما في التخطيط.
  void addSlide(String layout, int at) {
    final shapes = StringBuffer();
    var id = 2;
    for (final sp in elems(xml(layout)!.rootElement, 'sp')) {
      final ph = elems(sp, 'ph').firstOrNull;
      if (ph == null) continue;
      final type = ph.getAttribute('type') ?? '', idx = ph.getAttribute('idx');
      if (const {'dt', 'ftr', 'sldNum'}.contains(type)) continue;
      final name = elems(sp, 'cNvPr').firstOrNull?.getAttribute('name') ?? 'خانة $id';
      shapes.write('<p:sp><p:nvSpPr><p:cNvPr id="$id" name="${xmlEsc(name)}"/><p:cNvSpPr><a:spLocks noGrp="1"/></p:cNvSpPr><p:nvPr><p:ph${type.isEmpty ? '' : ' type="$type"'}${idx == null ? '' : ' idx="$idx"'}/></p:nvPr></p:nvSpPr><p:spPr/><p:txBody><a:bodyPr/><a:lstStyle/><a:p><a:endParaRPr lang="ar-IQ"/></a:p></p:txBody></p:sp>');
      id++;
    }
    final path = _newPart('<?xml version="1.0" encoding="UTF-8" standalone="yes"?><p:sld xmlns:a="$nsA" xmlns:r="$nsR" xmlns:p="$nsP"><p:cSld><p:spTree><p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/>$shapes</p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sld>');
    addRel(path, '$_rel/slideLayout', '../slideLayouts/${layout.split('/').last}');
    _link(path, at);
  }

  /// نسخة من الشريحة [i] بعدها مباشرة (الصور مشتركة، والملاحظات والرسوم البيانية تُنسخ).
  void duplicate(int i) {
    final src = slides[i].path;
    final path = _newPart(xml(src)!.toXmlString());
    final from = relMap(src), names = <String, String>{};
    for (final e in from.entries) {
      final (type, to, ext) = e.value;
      var t = to;
      if (type.endsWith('/comments')) continue;
      if (!ext && (type.endsWith('/chart') || type.endsWith('/notesSlide'))) {
        final old = target(src, e.key)!;
        if (!has(old)) continue;
        final dir = old.substring(0, old.lastIndexOf('/')), stem = type.endsWith('/chart') ? 'chart' : 'notesSlide', now = freeName(dir, stem, 'xml');
        parts[now] = Uint8List(0);
        setXml(now, XmlDocument.parse(xml(old)!.toXmlString()));
        ensureOverride(now, type.endsWith('/chart') ? 'application/vnd.openxmlformats-officedocument.drawingml.chart+xml' : 'application/vnd.openxmlformats-officedocument.presentationml.notesSlide+xml');
        for (final r in relMap(old).entries) {
          final back = r.value.$1.endsWith('/slide') ? '../slides/${path.split('/').last}' : r.value.$2;
          final id = addRel(now, r.value.$1, back, external: r.value.$3);
          _renameRel(now, id, r.key);
        }
        t = '../${dir.split('/').last}/${now.split('/').last}';
      }
      names[e.key] = addRel(path, type, t, external: ext);
      _renameRel(path, names[e.key]!, e.key);
    }
    _link(path, i + 1);
  }

  /// نفس معرّفات العلاقات الأصلية: إشارات XML المنسوخة تبقى صحيحة.
  void _renameRel(String part, String from, String to) {
    for (final r in rels(part).rootElement.childElements) {
      if (r.getAttribute('Id') == from) r.setAttribute('Id', to);
    }
  }

  void removeSlide(int i) {
    final s = slides[i];
    _idList().children.removeWhere((e) => e is XmlElement && e.attributes.any((a) => a.name.local == 'id' && a.name.prefix != null && a.value == s.rid));
    rels(main).rootElement.children.removeWhere((e) => e is XmlElement && e.getAttribute('Id') == s.rid);
    final notes = related(s.path, 'notesSlide');
    for (final p in [s.path, if (notes != null) notes]) {
      parts.remove(p);
      parts.remove(OpcPkg.relsOf(p));
      forgetPart(p);
      forgetPart(OpcPkg.relsOf(p));
      removeOverride(p);
    }
    // أقسام العرض (sections) تذكر أرقام الشرائح
    for (final e in elems(pres, 'sldId').where((e) => e.parentElement?.localName == 'sldIdLst' && e.parentElement != _idList() && e.getAttribute('id') == '${s.id}').toList()) {
      e.parent!.children.remove(e);
    }
  }

  void moveSlide(int from, int to) {
    final list = _idList(), kids = list.childElements.toList();
    final e = kids[from];
    list.children.remove(e);
    final rest = list.childElements.toList();
    to >= rest.length ? list.children.add(e.copy()) : list.children.insert(list.children.indexOf(rest[to]), e.copy());
  }

  bool hidden(int i) => xml(slides[i].path)!.rootElement.getAttribute('show') == '0';
  void setHidden(int i, bool on) {
    final r = xml(slides[i].path)!.rootElement;
    on ? r.setAttribute('show', '0') : r.removeAttribute('show');
  }

  /// يبدّل تخطيط الشريحة.
  void setLayout(int i, String layout) {
    final path = slides[i].path;
    for (final r in rels(path).rootElement.childElements) {
      if ((r.getAttribute('Type') ?? '').endsWith('/slideLayout')) r.setAttribute('Target', '../slideLayouts/${layout.split('/').last}');
    }
  }

  /// مقاس الشرائح بالنقاط، ومحتوى كل شريحة وتخطيط يُضبط بنفس النسبة ويبقى في الوسط.
  void resize(double w, double h) {
    final (w0, h0) = size;
    final k = math.min(w / w0, h / h0), dx = (w - w0 * k) / 2, dy = (h - h0 * k) / 2;
    final s = child(pres, 'sldSz') ?? pEl('<p:sldSz/>');
    if (s.parent == null) pres.children.add(s);
    s
      ..setAttribute('cx', '${(w * emu).round()}')
      ..setAttribute('cy', '${(h * emu).round()}')
      ..removeAttribute('type');
    for (final p in parts.keys.where((p) => RegExp(r'^ppt/(slides|slideLayouts|slideMasters)/[^/]+\.xml$').hasMatch(p)).toList()) {
      final tree = elems(xml(p)!, 'spTree').firstOrNull;
      if (tree == null) continue;
      for (final e in tree.childElements) {
        // العنصر الأعلى فقط: ما داخل المجموعة يتبعها
        final x = e.localName == 'graphicFrame' ? child(e, 'xfrm') : (e.localName == 'grpSp' ? child(child(e, 'grpSpPr')!, 'xfrm') : (child(e, 'spPr') == null ? null : child(child(e, 'spPr')!, 'xfrm')));
        final off = x == null ? null : child(x, 'off'), ext = x == null ? null : child(x, 'ext');
        if (off == null || ext == null) continue;
        double v(XmlElement e, String a) => double.tryParse(e.getAttribute(a) ?? '') ?? 0;
        off
          ..setAttribute('x', '${(v(off, 'x') * k + dx * emu).round()}')
          ..setAttribute('y', '${(v(off, 'y') * k + dy * emu).round()}');
        ext
          ..setAttribute('cx', '${(v(ext, 'cx') * k).round()}')
          ..setAttribute('cy', '${(v(ext, 'cy') * k).round()}');
        // أعمدة الجدول وصفوفه بنفس النسبة: وإلا يخرج من إطاره
        for (final t in e.localName == 'graphicFrame' ? elems(e, 'tbl') : const <XmlElement>[]) {
          for (final (n, a) in const [('gridCol', 'w'), ('tr', 'h')]) {
            for (final c in elems(t, n)) {
              c.setAttribute(a, '${(v(c, a) * k).round()}');
            }
          }
        }
      }
    }
  }

  // ───────── الملاحظات ─────────

  String notesText(int i) {
    final n = related(slides[i].path, 'notesSlide');
    if (n == null || !has(n)) return '';
    for (final sp in elems(xml(n)!, 'sp')) {
      if (elems(sp, 'ph').firstOrNull?.getAttribute('type') == 'body') return [for (final p in elems(sp, 'p')) [for (final t in elems(p, 't')) t.innerText].join()].join('\n');
    }
    return '';
  }

  void setNotes(int i, String text) {
    final path = slides[i].path;
    var n = related(path, 'notesSlide');
    if (n == null || !has(n)) {
      if (text.trim().isEmpty) return;
      final master = _notesMaster();
      n = freeName('ppt/notesSlides', 'notesSlide', 'xml');
      parts[n] = Uint8List(0);
      setXml(n, XmlDocument.parse('<?xml version="1.0" encoding="UTF-8" standalone="yes"?><p:notes xmlns:a="$nsA" xmlns:r="$nsR" xmlns:p="$nsP"><p:cSld><p:spTree><p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/>'
          '<p:sp><p:nvSpPr><p:cNvPr id="2" name="الشريحة"/><p:cNvSpPr><a:spLocks noGrp="1" noRot="1" noChangeAspect="1"/></p:cNvSpPr><p:nvPr><p:ph type="sldImg"/></p:nvPr></p:nvSpPr><p:spPr/></p:sp>'
          '<p:sp><p:nvSpPr><p:cNvPr id="3" name="الملاحظات"/><p:cNvSpPr><a:spLocks noGrp="1"/></p:cNvSpPr><p:nvPr><p:ph type="body" idx="1"/></p:nvPr></p:nvSpPr><p:spPr/><p:txBody><a:bodyPr/><a:lstStyle/><a:p/></p:txBody></p:sp></p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:notes>'));
      ensureOverride(n, 'application/vnd.openxmlformats-officedocument.presentationml.notesSlide+xml');
      addRel(n, '$_rel/notesMaster', '../notesMasters/${master.split('/').last}');
      addRel(n, '$_rel/slide', '../slides/${path.split('/').last}');
      addRel(path, '$_rel/notesSlide', '../notesSlides/${n.split('/').last}');
    }
    final sp = elems(xml(n)!, 'sp').firstWhere((s) => elems(s, 'ph').firstOrNull?.getAttribute('type') == 'body', orElse: () => throw const FormatException('شريحة الملاحظات بلا خانة نص'));
    final body = child(sp, 'txBody')!;
    body.children.removeWhere((e) => e is XmlElement && e.localName == 'p');
    for (final l in text.split('\n')) {
      final ar = isRtlText(l);
      body.children.add(pEl('<a:p><a:pPr${ar ? ' algn="r" rtl="1"' : ''}/>${l.isEmpty ? '' : '<a:r><a:rPr lang="${ar ? 'ar-IQ' : 'en-US'}"/><a:t>${xmlEsc(l)}</a:t></a:r>'}</a:p>'));
    }
  }

  String _notesMaster() {
    final have = related(main, 'notesMaster');
    if (have != null && has(have)) return have;
    const path = 'ppt/notesMasters/notesMaster1.xml';
    final theme = freeName('ppt/theme', 'theme', 'xml');
    final any = parts.keys.firstWhere((k) => RegExp(r'^ppt/theme/theme\d+\.xml$').hasMatch(k));
    parts[theme] = Uint8List(0);
    setXml(theme, XmlDocument.parse(xml(any)!.toXmlString()));
    ensureOverride(theme, 'application/vnd.openxmlformats-officedocument.theme+xml');
    parts[path] = Uint8List(0);
    setXml(path, XmlDocument.parse('<?xml version="1.0" encoding="UTF-8" standalone="yes"?><p:notesMaster xmlns:a="$nsA" xmlns:r="$nsR" xmlns:p="$nsP"><p:cSld><p:bg><p:bgRef idx="1001"><a:schemeClr val="bg1"/></p:bgRef></p:bg><p:spTree><p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/>'
        '<p:sp><p:nvSpPr><p:cNvPr id="2" name="الشريحة"/><p:cNvSpPr><a:spLocks noGrp="1" noRot="1" noChangeAspect="1"/></p:cNvSpPr><p:nvPr><p:ph type="sldImg" idx="2"/></p:nvPr></p:nvSpPr><p:spPr><a:xfrm><a:off x="685800" y="1143000"/><a:ext cx="5486400" cy="3086100"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom><a:ln w="12700"><a:solidFill><a:prstClr val="black"/></a:solidFill></a:ln></p:spPr></p:sp>'
        '<p:sp><p:nvSpPr><p:cNvPr id="3" name="الملاحظات"/><p:cNvSpPr><a:spLocks noGrp="1"/></p:cNvSpPr><p:nvPr><p:ph type="body" sz="quarter" idx="3"/></p:nvPr></p:nvSpPr><p:spPr><a:xfrm><a:off x="685800" y="4400550"/><a:ext cx="5486400" cy="3600450"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></p:spPr><p:txBody><a:bodyPr/><a:lstStyle/><a:p><a:endParaRPr lang="ar-IQ"/></a:p></p:txBody></p:sp></p:spTree></p:cSld>'
        '<p:clrMap bg1="lt1" tx1="dk1" bg2="lt2" tx2="dk2" accent1="accent1" accent2="accent2" accent3="accent3" accent4="accent4" accent5="accent5" accent6="accent6" hlink="hlink" folHlink="folHlink"/><p:notesStyle><a:lvl1pPr><a:defRPr sz="1200"/></a:lvl1pPr></p:notesStyle></p:notesMaster>'));
    ensureOverride(path, 'application/vnd.openxmlformats-officedocument.presentationml.notesMaster+xml');
    addRel(path, '$_rel/theme', '../theme/${theme.split('/').last}');
    final rid = addRel(main, '$_rel/notesMaster', 'notesMasters/notesMaster1.xml');
    final e = pEl('<p:notesMasterIdLst><p:notesMasterId r:id="$rid"/></p:notesMasterIdLst>'), after = child(pres, 'sldMasterIdLst');
    pres.children.insert(after == null ? 0 : pres.children.indexOf(after) + 1, e);
    return path;
  }
}
