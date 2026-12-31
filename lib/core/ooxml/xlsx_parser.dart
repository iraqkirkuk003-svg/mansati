import 'dart:typed_data';

import 'package:xml/xml.dart';

import 'package.dart';

class XlsxSheet {
  XlsxSheet({required this.name, required this.rows, this.hidden = false, this.merged = const []});

  final String name;

  /// القيم كما تنعرض (نص). كل صف بطول maxCols.
  final List<List<String>> rows;
  final bool hidden;

  /// نطاقات الخلايا المدموجة مثل A1:C1.
  final List<String> merged;

  int get maxCols => rows.isEmpty ? 0 : rows.first.length;
}

class XlsxWorkbook {
  XlsxWorkbook(this.sheets);
  final List<XlsxSheet> sheets;
}

/// يقرأ ملف xlsx بدقة: النصوص المشتركة، النصوص المباشرة، الأرقام، التواريخ، القيم المنطقية.
XlsxWorkbook parseXlsx(Uint8List bytes) {
  final pkg = OoxmlPackage(bytes);
  const wbPath = 'xl/workbook.xml';
  final wb = pkg.xml(wbPath);
  if (wb == null) throw const FormatException('ملف إكسل غير صالح (لا يحتوي على workbook.xml)');
  final wbRels = pkg.rels(wbPath);

  var date1904 = false;
  final wbPr = descendantsNamed(wb, 'workbookPr').firstOrNull;
  if (wbPr != null) {
    final v = attr(wbPr, 'date1904');
    date1904 = v == '1' || v == 'true';
  }

  // النصوص المشتركة
  final shared = <String>[];
  final ssPath = wbRels.values.firstWhere((p) => p.endsWith('sharedStrings.xml'),
      orElse: () => 'xl/sharedStrings.xml');
  final ss = pkg.xml(ssPath);
  if (ss != null) {
    for (final si in descendantsNamed(ss, 'si')) {
      shared.add(_richText(si));
    }
  }

  // التنسيقات (حتى نعرف التواريخ والنسب)
  final styles = _Styles.parse(pkg.xml(wbRels.values
      .firstWhere((p) => p.endsWith('styles.xml'), orElse: () => 'xl/styles.xml')));

  final sheets = <XlsxSheet>[];
  for (final s in descendantsNamed(wb, 'sheet')) {
    final name = attr(s, 'name') ?? 'ورقة ${sheets.length + 1}';
    final rid = attr(s, 'id');
    final path = rid == null ? null : wbRels[rid];
    final hidden = (attr(s, 'state') ?? 'visible') != 'visible';
    final doc = path == null ? null : pkg.xml(path);
    if (doc == null) {
      sheets.add(XlsxSheet(name: name, rows: [], hidden: hidden));
      continue;
    }
    sheets.add(_sheet(doc, name, hidden, shared, styles, date1904));
  }
  return XlsxWorkbook(sheets);
}

String _richText(XmlElement si) {
  // نجمع كل <t> ما عدا النطق الصوتي (rPh)
  final sb = StringBuffer();
  void walk(XmlElement e) {
    for (final c in e.childElements) {
      if (c.localName == 'rPh' || c.localName == 'phoneticPr') continue;
      if (c.localName == 't') {
        sb.write(c.innerText);
      } else {
        walk(c);
      }
    }
  }

  walk(si);
  return sb.toString();
}

XlsxSheet _sheet(XmlDocument doc, String name, bool hidden, List<String> shared, _Styles styles,
    bool date1904) {
  final sparse = <int, Map<int, String>>{};
  var maxRow = -1, maxCol = -1;
  final sheetData = descendantsNamed(doc, 'sheetData').firstOrNull;
  if (sheetData != null) {
    var rowIdx = -1;
    for (final row in childrenNamed(sheetData, 'row')) {
      rowIdx = (int.tryParse(attr(row, 'r') ?? '') ?? (rowIdx + 2)) - 1;
      var colIdx = -1;
      for (final c in childrenNamed(row, 'c')) {
        final ref = attr(c, 'r');
        colIdx = ref == null ? colIdx + 1 : colIndexOfRef(ref);
        final value = _cellValue(c, shared, styles, date1904);
        // خارج حدود إكسل (ملف معطوب)
        if (value.isEmpty || rowIdx < 0 || rowIdx > 1048575 || colIdx < 0 || colIdx > 16383) continue;
        (sparse[rowIdx] ??= {})[colIdx] = value;
        if (rowIdx > maxRow) maxRow = rowIdx;
        if (colIdx > maxCol) maxCol = colIdx;
      }
    }
  }
  final cols = maxCol + 1;
  // خلية شاردة في آخر الورقة تجعل الجدول مليارات الخلايا الفارغة: الصفوف الفارغة كلها صف واحد مشترك
  final shared0 = (maxRow + 1) * cols > 8000000 ? List<String>.unmodifiable(List.filled(cols, '')) : null;
  final rows = List.generate(maxRow + 1, (r) {
    final m = sparse[r];
    if (m == null && shared0 != null) return shared0;
    return List.generate(cols, (c) => m?[c] ?? '');
  });
  final merged = [
    for (final mc in descendantsNamed(doc, 'mergeCell'))
      if (attr(mc, 'ref') != null) attr(mc, 'ref')!,
  ];
  return XlsxSheet(name: name, rows: rows, hidden: hidden, merged: merged);
}

String _cellValue(XmlElement c, List<String> shared, _Styles styles, bool date1904) {
  final t = attr(c, 't') ?? 'n';
  final vEl = childNamed(c, 'v');
  final v = vEl?.innerText;
  switch (t) {
    case 's':
      final i = int.tryParse(v ?? '');
      return (i != null && i >= 0 && i < shared.length) ? shared[i] : '';
    case 'inlineStr':
      final isEl = childNamed(c, 'is');
      return isEl == null ? (v ?? '') : _richText(isEl);
    case 'str' || 'e':
      return v ?? '';
    case 'b':
      return v == '1' ? 'TRUE' : (v == '0' ? 'FALSE' : (v ?? ''));
    case 'd':
      return v ?? '';
  }
  if (v == null || v.isEmpty) return '';
  final n = double.tryParse(v);
  if (n == null) return v;
  final s = int.tryParse(attr(c, 's') ?? '') ?? 0;
  final kind = styles.kindOf(s);
  switch (kind) {
    case _NumKind.date:
      return formatExcelDate(n, date1904: date1904);
    case _NumKind.percent:
      return '${formatNumber(n * 100)}%';
    case _NumKind.text:
    case _NumKind.number:
      return formatNumber(n);
  }
}

/// تحويل مرجع مثل "AB12" إلى رقم عمود يبدأ من 0.
int colIndexOfRef(String ref) {
  var n = 0;
  for (final ch in ref.codeUnits) {
    if (ch >= 65 && ch <= 90) {
      n = n * 26 + (ch - 64);
    } else if (ch >= 97 && ch <= 122) {
      n = n * 26 + (ch - 96);
    } else {
      break;
    }
  }
  return n - 1;
}

/// اسم العمود مثل Excel: 0 -> A، 26 -> AA.
String colName(int index) {
  var n = index + 1;
  final sb = <int>[];
  while (n > 0) {
    final r = (n - 1) % 26;
    sb.insert(0, 65 + r);
    n = (n - 1) ~/ 26;
  }
  return String.fromCharCodes(sb);
}

/// رقم بدون أصفار زايدة وبدون صيغة أُسية للأرقام الطويلة (مثل الأرقام الإحصائية).
String formatNumber(double n) {
  if (n.isNaN || n.isInfinite) return n.toString();
  if (n == n.truncateToDouble() && n.abs() < 1e15) return n.toInt().toString();
  var s = n.toStringAsPrecision(15);
  if (s.contains('e')) return n.toString();
  if (s.contains('.')) {
    s = s.replaceFirst(RegExp(r'0+$'), '');
    if (s.endsWith('.')) s = s.substring(0, s.length - 1);
  }
  return s;
}

/// رقم تسلسلي من إكسل إلى تاريخ yyyy-MM-dd (مع الوقت إذا موجود).
String formatExcelDate(double serial, {bool date1904 = false}) {
  final epoch = date1904 ? DateTime.utc(1904, 1, 1) : DateTime.utc(1899, 12, 30);
  final ms = (serial * 86400000).round();
  final d = epoch.add(Duration(milliseconds: ms));
  String two(int x) => x.toString().padLeft(2, '0');
  final date = '${d.year.toString().padLeft(4, '0')}-${two(d.month)}-${two(d.day)}';
  final hasTime = (serial - serial.truncateToDouble()).abs() > 1e-9;
  final time = '${two(d.hour)}:${two(d.minute)}${d.second != 0 ? ':${two(d.second)}' : ''}';
  if (serial.abs() < 1 && hasTime) return time;
  return hasTime ? '$date $time' : date;
}

enum _NumKind { number, date, percent, text }

class _Styles {
  _Styles(this._xfFmt, this._custom);

  final List<int> _xfFmt;
  final Map<int, String> _custom;

  static _Styles parse(XmlDocument? doc) {
    if (doc == null) return _Styles([], {});
    final custom = <int, String>{};
    for (final f in descendantsNamed(doc, 'numFmt')) {
      final id = int.tryParse(attr(f, 'numFmtId') ?? '');
      final code = attr(f, 'formatCode');
      if (id != null && code != null) custom[id] = code;
    }
    final xfs = <int>[];
    final cellXfs = descendantsNamed(doc, 'cellXfs').firstOrNull;
    if (cellXfs != null) {
      for (final xf in childrenNamed(cellXfs, 'xf')) {
        xfs.add(int.tryParse(attr(xf, 'numFmtId') ?? '') ?? 0);
      }
    }
    return _Styles(xfs, custom);
  }

  _NumKind kindOf(int styleIndex) {
    if (styleIndex < 0 || styleIndex >= _xfFmt.length) return _NumKind.number;
    final id = _xfFmt[styleIndex];
    if ((id >= 14 && id <= 22) || (id >= 27 && id <= 36) || (id >= 45 && id <= 47) ||
        (id >= 50 && id <= 58)) {
      return _NumKind.date;
    }
    if (id == 9 || id == 10) return _NumKind.percent;
    if (id == 49) return _NumKind.text;
    final code = _custom[id];
    if (code == null) return _NumKind.number;
    return kindOfFormatCode(code);
  }
}

/// يحدد نوع تنسيق مخصص: تاريخ/وقت، نسبة، نص، أو رقم.
_NumKind kindOfFormatCode(String code) {
  // القسم الأول بس (الأرقام الموجبة)
  var c = code.split(';').first;
  // نشيل: النصوص بين تنصيص، الحروف المهرّبة \x، الحشو _x و *x
  c = c.replaceAll(RegExp(r'"[^"]*"'), '');
  c = c.replaceAll(RegExp(r'\\.'), '');
  c = c.replaceAll(RegExp(r'_.'), '');
  c = c.replaceAll(RegExp(r'\*.'), '');
  final elapsed = RegExp(r'\[(h+|m+|s+)\]', caseSensitive: false).hasMatch(c);
  // الأقواس المربعة: ألوان، عملات، لغات
  c = c.replaceAll(RegExp(r'\[[^\]]*\]'), '');
  final lower = c.toLowerCase().trim();
  if (lower == '@') return _NumKind.text;
  if (lower.isEmpty || lower == 'general') return _NumKind.number;
  if (elapsed) return _NumKind.number;
  if (RegExp(r'[ydhs]').hasMatch(lower)) return _NumKind.date;
  if (lower.contains('m') && !RegExp(r'[0#?]').hasMatch(lower)) return _NumKind.date;
  if (lower.contains('%')) return _NumKind.percent;
  return _NumKind.number;
}

/// للاختبار
bool isDateFormatCode(String code) => kindOfFormatCode(code) == _NumKind.date;
