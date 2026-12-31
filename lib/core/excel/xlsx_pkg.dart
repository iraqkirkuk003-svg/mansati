import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import '../ooxml/package.dart' show OoxmlPackage;
import 'formula_refs.dart';
import '../safe_zip.dart';

/// ملف إكسل قابل للتعديل: الأوراق تُقرأ إلى خلايا (القيمة، النوع، المعادلة، رقم التنسيق)
/// وتُكتب من جديد، وكل ما عداها (التنسيقات، عرض الأعمدة، الإعدادات، الأوراق الأخرى) يبقى كما هو.
class XlsxPkg {
  XlsxPkg(Uint8List bytes) {
    final a = openZip(bytes);
    for (final f in a.files) {
      if (f.isFile) parts[f.name] = f.readBytes() ?? Uint8List(0);
    }
    if (!parts.containsKey('xl/workbook.xml')) throw const FormatException('هذا ليس ملف إكسل حديثاً (.xlsx)');
    _loadSheets();
  }

  static const ns = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main';
  static const nsR = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
  static const relSheet = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet';
  static const relDrawing = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships/drawing';
  static const relChart = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships/chart';
  static const ctSheet = 'application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml';

  final parts = <String, Uint8List>{};
  final _xml = <String, XmlDocument>{};
  final sheets = <XSheetRef>[];
  List<String> _shared = const [];

  XmlDocument? xml(String p) {
    final c = _xml[p];
    if (c != null) return c;
    final b = parts[p];
    if (b == null) return null;
    var s = utf8.decode(b, allowMalformed: true);
    if (s.isNotEmpty && s.codeUnitAt(0) == 0xFEFF) s = s.substring(1);
    return _xml[p] = XmlDocument.parse(s);
  }

  void setXml(String p, XmlDocument d) {
    parts[p] ??= Uint8List(0);
    _xml[p] = d;
  }

  /// يحذف جزءاً من الملف (مع نسخته المقروءة).
  void dropPart(String p) {
    parts.remove(p);
    _xml.remove(p);
  }

  XmlDocument get workbook => xml('xl/workbook.xml')!;

  static String relsOf(String part) {
    final i = part.lastIndexOf('/');
    return i < 0 ? '_rels/$part.rels' : '${part.substring(0, i)}/_rels/${part.substring(i + 1)}.rels';
  }

  XmlDocument rels(String part) {
    final p = relsOf(part);
    final d = xml(p);
    if (d != null) return d;
    final n = XmlDocument.parse('<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"/>');
    setXml(p, n);
    return n;
  }

  /// id ← المسار الكامل.
  Map<String, String> relTargets(String part) {
    final dir = part.contains('/') ? part.substring(0, part.lastIndexOf('/')) : '';
    return {
      for (final r in rels(part).rootElement.childElements)
        if (r.getAttribute('TargetMode') != 'External') r.getAttribute('Id') ?? '': OoxmlPackage.resolvePath(dir, r.getAttribute('Target') ?? ''),
    };
  }

  String addRel(String part, String type, String target) {
    final root = rels(part).rootElement;
    final used = {for (final r in root.childElements) r.getAttribute('Id')};
    var n = used.length + 1;
    while (used.contains('rIdX$n')) {
      n++;
    }
    root.children.add(XmlElement(XmlName('Relationship'), [
      XmlAttribute(XmlName('Id'), 'rIdX$n'),
      XmlAttribute(XmlName('Type'), type),
      XmlAttribute(XmlName('Target'), target),
    ]));
    return 'rIdX$n';
  }

  void ensureOverride(String partName, String ct) {
    final root = xml('[Content_Types].xml')!.rootElement;
    final pn = partName.startsWith('/') ? partName : '/$partName';
    if (root.childElements.any((x) => x.localName == 'Override' && x.getAttribute('PartName') == pn)) return;
    root.children.add(XmlElement(XmlName('Override'), [XmlAttribute(XmlName('PartName'), pn), XmlAttribute(XmlName('ContentType'), ct)]));
  }

  void removeOverride(String partName) {
    final pn = partName.startsWith('/') ? partName : '/$partName';
    xml('[Content_Types].xml')!.rootElement.children.removeWhere((x) => x is XmlElement && x.localName == 'Override' && x.getAttribute('PartName') == pn);
  }

  String freeName(String dir, String stem, String ext) {
    var n = 1;
    while (parts.containsKey('$dir/$stem$n.$ext')) {
      n++;
    }
    return '$dir/$stem$n.$ext';
  }

  void _loadSheets() {
    final t = relTargets('xl/workbook.xml');
    for (final s in workbook.descendants.whereType<XmlElement>().where((e) => e.localName == 'sheet')) {
      final rid = s.attributes.where((a) => a.name.local == 'id').map((a) => a.value).firstOrNull;
      final path = rid == null ? null : t[rid];
      sheets.add(XSheetRef(s.getAttribute('name') ?? 'ورقة ${sheets.length + 1}', path ?? '', s));
    }
    final ss = t.values.where((p) => p.endsWith('sharedStrings.xml')).firstOrNull;
    final d = ss == null ? null : xml(ss);
    if (d != null) {
      _shared = [
        for (final si in d.rootElement.childElements.where((e) => e.localName == 'si'))
          si.descendants.whereType<XmlElement>().where((e) => e.localName == 't' && !e.ancestors.whereType<XmlElement>().any((a) => a.localName == 'rPh')).map((e) => e.innerText).join(),
      ];
      var k = 0;
      for (final si in d.rootElement.childElements.where((e) => e.localName == 'si')) {
        final x = _richXml(si);
        if (x != null) sharedRich[k] = x;
        k++;
      }
    }
  }

  String get stylesPath => relTargets('xl/workbook.xml').values.firstWhere((p) => p.endsWith('styles.xml'), orElse: () => 'xl/styles.xml');

  XSheet sheet(int i) => XSheet.read(this, i);

  /// بعد أي تعديل على المعادلات: الحساب من جديد عند الفتح، وحذف سلسلة الحساب القديمة.
  void invalidateCalc() {
    final wb = workbook.rootElement;
    var calc = wb.childElements.where((e) => e.localName == 'calcPr').firstOrNull;
    if (calc == null) {
      calc = XmlElement(XmlName('calcPr'));
      // calcPr بعد definedNames (أو sheets) وقبل الباقي
      final after = wb.childElements.where((e) => e.localName == 'definedNames').firstOrNull ?? wb.childElements.firstWhere((e) => e.localName == 'sheets');
      wb.children.insert(wb.children.indexOf(after) + 1, calc);
    }
    calc.setAttribute('fullCalcOnLoad', '1');
    final relsDoc = rels('xl/workbook.xml');
    for (final r in relsDoc.rootElement.childElements.toList()) {
      if ((r.getAttribute('Target') ?? '').endsWith('calcChain.xml')) {
        relsDoc.rootElement.children.remove(r);
        parts.remove('xl/calcChain.xml');
        removeOverride('xl/calcChain.xml');
      }
    }
  }

  Uint8List save() {
    for (final e in _xml.entries) {
      parts[e.key] = Uint8List.fromList(utf8.encode(e.value.toXmlString()));
    }
    final a = Archive();
    final names = [...parts.keys]..sort((x, y) => x == '[Content_Types].xml' ? -1 : (y == '[Content_Types].xml' ? 1 : 0));
    for (final n in names) {
      a.add(ArchiveFile.bytes(n, parts[n]!));
    }
    return ZipEncoder().encodeBytes(a);
  }

  List<String> get sharedStrings => _shared;

  /// النصوص المشتركة المنسّقة الأجزاء: رقمها ← XML.
  final sharedRich = <int, String>{};

  /// أوراق فيها معادلات بلا قيمة محفوظة (برامج لا تحسب): تُحسب قبل العرض والطباعة.
  final uncached = <int>{};
}

/// أجزاء نص منسّق (r) كـ XML، أو null إذا النص عادي.
String? _richXml(XmlElement? si) {
  if (si == null) return null;
  final rs = si.childElements.where((e) => e.localName == 'r').toList();
  if (rs.isEmpty || rs.any((e) => e.name.prefix != null)) return null;
  return rs.map((e) => e.toXmlString()).join();
}

class XSheetRef {
  XSheetRef(this.name, this.path, this.element);
  final String name, path;
  final XmlElement element;
}

enum XKind { num, str, bool, err, empty }

/// خلية: نوعها ونصها (الرقم كنص كما هو مخزن) ومعادلتها (بدون =) ورقم تنسيقها.
class XCell {
  XCell(this.kind, this.text, {this.formula, this.style, this.rich, this.array});
  XKind kind;
  String text;
  String? formula;
  int? style;

  /// نص منسّق الأجزاء (كلمة عريضة داخل الخلية…): XML الأصلي ونصه. يُكتب كما هو ما دام النص لم يتغير.
  final (String, String)? rich;

  /// معادلة صفيف: المعادلة الأصلية وامتدادها (صفوف، أعمدة). تبقى صفيفاً ما دامت لم تُحذف.
  final (int, int)? array;

  XCell copy() => XCell(kind, text, formula: formula, style: style, rich: rich, array: array);
  num? get number => kind == XKind.num ? num.tryParse(text) : null;
  bool get isBlank => kind == XKind.empty || (kind == XKind.str && text.trim().isEmpty && formula == null);

  static XCell ofNum(num v, {int? style}) => XCell(XKind.num, numText(v), style: style);
  static XCell ofText(String s, {int? style}) => XCell(XKind.str, s, style: style);
}

String numText(num v) {
  if (v is int || v == v.roundToDouble() && v.abs() < 1e15) return v.toInt().toString();
  final s = v.toStringAsPrecision(15);
  return s.contains('e') ? s : s.replaceFirst(RegExp(r'\.?0+$'), '');
}

/// صف: خصائصه الأصلية (الارتفاع، الإخفاء، التنسيق) وخلاياه.
class XRow {
  XRow(this.attrs, this.cells);
  final List<XmlAttribute> attrs;
  final Map<int, XCell> cells;
  XRow copy() => XRow([for (final a in attrs) a.copy()], {for (final e in cells.entries) e.key: e.value.copy()});
}

/// ورقة مقروءة: الصفوف مفهرسة من 0، والأعمدة من 0.
class XSheet {
  XSheet(this.pkg, this.index, this.doc, this.rows);
  final XlsxPkg pkg;
  final int index;
  final XmlDocument doc;
  final Map<int, XRow> rows;

  String get name => pkg.sheets[index].name;

  int get maxRow => rows.isEmpty ? -1 : rows.keys.reduce((a, b) => a > b ? a : b);
  int get maxCol {
    var m = -1;
    for (final r in rows.values) {
      for (final c in r.cells.keys) {
        if (c > m) m = c;
      }
    }
    return m;
  }

  XCell? cell(int r, int c) => rows[r]?.cells[c];

  void set(int r, int c, XCell v) => (rows[r] ??= XRow([], {})).cells[c] = v;

  /// قيمة الخلية كنص كما تُقارن وتُفرز.
  String text(int r, int c) => cell(r, c)?.text ?? '';

  static XSheet read(XlsxPkg pkg, int i) {
    final ref = pkg.sheets[i];
    final doc = pkg.xml(ref.path);
    if (doc == null) throw FormatException('تعذّرت قراءة الورقة «${ref.name}»');
    final data = doc.rootElement.childElements.firstWhere((e) => e.localName == 'sheetData');
    final rows = <int, XRow>{};
    final sharedMasters = <String, (String, int, int)>{}; // si ← (المعادلة، الصف، العمود)
    var nextRow = 0;
    for (final r in data.childElements.where((e) => e.localName == 'row')) {
      final rn = (int.tryParse(r.getAttribute('r') ?? '') ?? (nextRow + 1)) - 1;
      if (rn < 0 || rn > 1048575) continue; // خارج حدود إكسل (ملف معطوب)
      nextRow = rn + 1;
      final cells = <int, XCell>{};
      var nextCol = 0;
      for (final c in r.childElements.where((e) => e.localName == 'c')) {
        final ref = c.getAttribute('r');
        final pos = ref == null ? (rn, nextCol) : parseA1(ref);
        final col = pos?.$2 ?? nextCol;
        if (col < 0 || col > 16383) continue;
        nextCol = col + 1;
        final t = c.getAttribute('t') ?? 'n';
        final s = int.tryParse(c.getAttribute('s') ?? '');
        var v = c.childElements.where((e) => e.localName == 'v').firstOrNull?.innerText;
        // عنصر قيمة فارغ (برامج لا تحسب المعادلات) = بلا قيمة
        if (v != null && v.isEmpty && t != 'str') v = null;
        final fEl = c.childElements.where((e) => e.localName == 'f').firstOrNull;
        String? f = fEl?.innerText;
        if (fEl != null && fEl.getAttribute('t') == 'shared') {
          final si = fEl.getAttribute('si') ?? '';
          if (f != null && f.isNotEmpty) {
            sharedMasters[si] = (f, rn, col);
          } else {
            final m = sharedMasters[si];
            f = m == null ? null : shiftFormula(m.$1, rn - m.$2, col - m.$3);
          }
        }
        if (f != null && f.isEmpty) f = null;
        if (f != null && v == null) pkg.uncached.add(i);
        XCell cell;
        switch (t) {
          case 's':
            final k = int.tryParse(v ?? '');
            final ok = k != null && k < pkg.sharedStrings.length;
            final rx = ok ? pkg.sharedRich[k] : null;
            cell = XCell(XKind.str, ok ? pkg.sharedStrings[k] : '', style: s, rich: rx == null ? null : (rx, pkg.sharedStrings[k!]));
          case 'inlineStr':
            final txt = c.descendants.whereType<XmlElement>().where((e) => e.localName == 't' && !e.ancestors.whereType<XmlElement>().any((a) => a.localName == 'rPh')).map((e) => e.innerText).join();
            final rx = _richXml(c.childElements.where((e) => e.localName == 'is').firstOrNull);
            cell = XCell(XKind.str, txt, style: s, rich: rx == null ? null : (rx, txt));
          case 'str':
            cell = XCell(XKind.str, v ?? '', formula: f, style: s);
          case 'b':
            cell = XCell(XKind.bool, v ?? '0', formula: f, style: s);
          case 'e':
            cell = XCell(XKind.err, v ?? '#VALUE!', formula: f, style: s);
          default:
            cell = v == null && f == null ? XCell(XKind.empty, '', style: s) : XCell(XKind.num, v ?? '0', formula: f, style: s);
        }
        final ar = fEl != null && f != null && fEl.getAttribute('t') == 'array' ? parseRange(fEl.getAttribute('ref') ?? '') : null;
        cells[col] = ar == null ? cell : XCell(cell.kind, cell.text, formula: f, style: s, array: (ar.$3 - ar.$1 + 1, ar.$4 - ar.$2 + 1));
      }
      final attrs = [for (final a in r.attributes) if (a.name.local != 'r' && a.name.local != 'spans') a.copy()];
      rows[rn] = XRow(attrs, cells);
    }
    return XSheet(pkg, i, doc, rows);
  }

  /// يكتب الخلايا في XML الورقة (sheetData والأبعاد). النصوص تُكتب مباشرة (inlineStr).
  void write() {
    final root = doc.rootElement;
    final data = root.childElements.firstWhere((e) => e.localName == 'sheetData');
    final out = StringBuffer();
    for (final rn in rows.keys.toList()..sort()) {
      final row = rows[rn]!;
      final cells = row.cells.keys.toList()..sort();
      if (cells.isEmpty && row.attrs.isEmpty) continue;
      out.write('<row r="${rn + 1}"');
      for (final a in row.attrs) {
        out.write(' ${a.name.qualified}="${_esc(a.value)}"');
      }
      out.write('>');
      for (final c in cells) {
        final x = row.cells[c]!;
        final ref = '${colLetters(c)}${rn + 1}';
        final s = x.style == null || x.style == 0 ? '' : ' s="${x.style}"';
        final f = x.formula == null
            ? ''
            : (x.array == null
                ? '<f>${_esc(x.formula!)}</f>'
                : '<f t="array" ref="${rangeRef(rn, c, rn + x.array!.$1 - 1, c + x.array!.$2 - 1)}">${_esc(x.formula!)}</f>');
        switch (x.kind) {
          case XKind.empty:
            out.write('<c r="$ref"$s/>');
          case XKind.num:
            // معادلة لم تُحسب بعد: بلا قيمة (يحسبها إكسل عند الفتح)
            out.write(x.text.isEmpty ? '<c r="$ref"$s>$f</c>' : '<c r="$ref"$s>$f<v>${_esc(x.text)}</v></c>');
          case XKind.bool:
            out.write('<c r="$ref"$s t="b">$f<v>${x.text}</v></c>');
          case XKind.err:
            out.write('<c r="$ref"$s t="e">$f<v>${_esc(x.text)}</v></c>');
          case XKind.str:
            out.write(x.formula != null
                ? '<c r="$ref"$s t="str">$f<v>${_esc(x.text)}</v></c>'
                : (x.rich != null && x.rich!.$2 == x.text
                    ? '<c r="$ref"$s t="inlineStr"><is>${x.rich!.$1}</is></c>'
                    : '<c r="$ref"$s t="inlineStr"><is><t xml:space="preserve">${_esc(x.text)}</t></is></c>'));
        }
      }
      out.write('</row>');
    }
    final frag = XmlDocument.parse('<sheetData xmlns="${XlsxPkg.ns}">$out</sheetData>').rootElement;
    data.children
      ..clear()
      ..addAll(frag.children.map((n) => n.copy()));
    // الأبعاد
    final dim = root.childElements.where((e) => e.localName == 'dimension').firstOrNull;
    final mr = maxRow, mc = maxCol;
    final ref = mr < 0 || mc < 0 ? 'A1' : 'A1:${colLetters(mc)}${mr + 1}';
    if (dim != null) dim.setAttribute('ref', ref);
  }

  /// عنصر ورقة (يُنشأ بمكانه الصحيح حسب المخطط إن لم يوجد).
  XmlElement element(String local) {
    final root = doc.rootElement;
    final have = root.childElements.where((e) => e.localName == local).firstOrNull;
    if (have != null) return have;
    final e = XmlElement(XmlName(local));
    final rank = worksheetOrder.indexOf(local);
    var at = root.children.length;
    for (var i = 0; i < root.children.length; i++) {
      final c = root.children[i];
      if (c is XmlElement && worksheetOrder.indexOf(c.localName) > rank) {
        at = i;
        break;
      }
    }
    root.children.insert(at, e);
    return e;
  }

  void removeElement(String local) => doc.rootElement.children.removeWhere((c) => c is XmlElement && c.localName == local);

  List<String> get merges => [
        for (final m in doc.rootElement.childElements.where((e) => e.localName == 'mergeCells').expand((e) => e.childElements))
          if (m.getAttribute('ref') != null) m.getAttribute('ref')!,
      ];

  void setMerges(List<String> refs) {
    removeElement('mergeCells');
    if (refs.isEmpty) return;
    final mc = element('mergeCells');
    mc.setAttribute('count', '${refs.length}');
    for (final r in refs) {
      mc.children.add(XmlElement(XmlName('mergeCell'), [XmlAttribute(XmlName('ref'), r)]));
    }
  }
}

/// ترتيب عناصر الورقة حسب المخطط.
const worksheetOrder = [
  'sheetPr', 'dimension', 'sheetViews', 'sheetFormatPr', 'cols', 'sheetData', 'sheetCalcPr', 'sheetProtection', 'protectedRanges', //
  'scenarios', 'autoFilter', 'sortState', 'dataConsolidate', 'customSheetViews', 'mergeCells', 'phoneticPr', 'conditionalFormatting', //
  'dataValidations', 'hyperlinks', 'printOptions', 'pageMargins', 'pageSetup', 'headerFooter', 'rowBreaks', 'colBreaks', //
  'customProperties', 'cellWatches', 'ignoredErrors', 'smartTags', 'drawing', 'legacyDrawing', 'legacyDrawingHF', 'picture', //
  'oleObjects', 'controls', 'webPublishItems', 'tableParts', 'extLst',
];

String _esc(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), '');

String xesc(String s) => _esc(s);
Uint8List xmlBytes(String s) => Uint8List.fromList(utf8.encode(s));
