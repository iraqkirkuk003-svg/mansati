import 'dart:typed_data';

import 'package:xml/xml.dart';

import '../csv_parser.dart';
import '../file_kind.dart';
import '../normalize.dart';
import '../ooxml/package.dart';
import '../ooxml/spreadsheet.dart';
import '../ooxml/xlsx_parser.dart' show colIndexOfRef;
import '../text_decode.dart';

/// xls = إكسل قديم (يُقرأ، والتصحيح يطلع بملف xlsx جديد).
enum SourceKind { xlsx, xls, csv, docx, image }

/// جدول واحد: ورقة إكسل، أو جدول داخل وورد، أو ملف CSV.
class TableSheet {
  TableSheet({
    required this.name,
    required this.rows,
    required this.index,
    this.hidden = false,
    this.colOffset = 0,
  });
  final String name;

  /// إذا هذا جزء من ورقة بيها جداول جنب بعض: أول عمود له بالورقة الأصلية.
  final int colOffset;

  /// ورقة مخفية بالإكسل (حسابات داخلية عادةً): ما تدخل بالتدقيق.
  final bool hidden;
  final List<List<String>> rows;

  /// رقم الورقة بالإكسل، أو رقم الجدول بالوورد (بترتيب ظهوره بالمستند).
  final int index;

  late final TableFrame frame = detectFrame(rows);
}

class TableFile {
  TableFile({required this.name, required this.kind, required this.bytes, required this.sheets, this.note = '', this.requested = const {}});
  final String name;

  /// المكتوب بالورقة خارج الجدول (لمرجع من صور): العنوان والملاحظات.
  final String note;

  /// الحقول الي الورقة تطلب تصحيحها (موحدة: rank, name...)، تنأشر تلقائياً بالإعداد.
  final Set<String> requested;
  final SourceKind kind;
  final Uint8List bytes;
  final List<TableSheet> sheets;
}

/// يقرأ أي ملف جداول (إكسل / CSV / وورد).
TableFile loadTableFile(String name, Uint8List bytes) {
  final kind = detectKind(name, bytes);
  switch (kind) {
    case FileKind.excel:
      final wb = parseSpreadsheet(bytes);
      return TableFile(name: name, kind: isLegacyXls(bytes) ? SourceKind.xls : SourceKind.xlsx, bytes: bytes, sheets: [
        for (var i = 0; i < wb.sheets.length; i++)
          TableSheet(
            name: wb.sheets[i].name,
            rows: fillNarrowMerges(wb.sheets[i].rows, wb.sheets[i].merged),
            index: i,
            hidden: wb.sheets[i].hidden,
          ),
      ]);
    case FileKind.csv || FileKind.text:
      return TableFile(name: name, kind: SourceKind.csv, bytes: bytes, sheets: [
        TableSheet(name: name, rows: parseCsv(decodeText(bytes)), index: 0),
      ]);
    case FileKind.word:
      return TableFile(name: name, kind: SourceKind.docx, bytes: bytes, sheets: docxTables(bytes));
    default:
      throw FormatException('نوع الملف "$name" لا يصلح للجداول (إكسل أو CSV أو وورد فقط)');
  }
}

/// عنوان عمود مدموج على خليتين أو ثلاث (مثل "المنصب" فوك عمودين): نكرره بالخلايا المدموجة
/// حتى العمود الي بيه البيانات ياخذ اسمه. العناوين العريضة (عنوان الكشف) ما تتكرر.
List<List<String>> fillNarrowMerges(List<List<String>> rows, List<String> merged) {
  if (merged.isEmpty) return rows;
  final out = [for (final r in rows) [...r]];
  final re = RegExp(r'^([A-Z]+)(\d+):([A-Z]+)(\d+)$');
  for (final m in merged) {
    final g = re.firstMatch(m.toUpperCase());
    if (g == null) continue;
    final c1 = colIndexOfRef('${g[1]}1'), c2 = colIndexOfRef('${g[3]}1');
    final r1 = int.parse(g[2]!) - 1, r2 = int.parse(g[4]!) - 1;
    if (r1 != r2 || r1 >= 15 || r1 >= out.length || c2 - c1 < 1 || c2 - c1 > 2) continue;
    final v = c1 < out[r1].length ? out[r1][c1] : '';
    if (v.trim().isEmpty) continue;
    for (var c = c1 + 1; c <= c2 && c < out[r1].length; c++) {
      if (out[r1][c].trim().isEmpty) out[r1][c] = v;
    }
  }
  return out;
}

/// ورقة بيها جداول جنب بعض بنفس العناوين (مثل الوجبة الأولى | الوجبة الثانية):
/// نقسمها لأجزاء، كل جزء يتدقق لوحده وأعمدته تنحسب من مكانها بالورقة الأصلية.
List<TableSheet> sheetBlocks(TableSheet s) {
  final fr = s.frame;
  if (fr.headerRow < 0) return [s];
  final raw = [for (final h in fr.headers) canonicalField(h)];
  final strong = ['stat', 'name', 'jobno', 'idno'];
  final repeated = strong.firstWhere((f) => raw.where((x) => x == f).length >= 2, orElse: () => '');
  if (repeated.isEmpty) return [s];
  // بداية كل جزء: أول عمود بعنوان (عادة "ت") يتكرر بنفس النمط
  final firstCol = raw.indexWhere((x) => x.isNotEmpty);
  final firstField = raw[firstCol];
  var starts = [for (var c = 0; c < raw.length; c++) if (raw[c] == firstField) c];
  if (starts.length < 2) {
    final rep = [for (var c = 0; c < raw.length; c++) if (raw[c] == repeated) c];
    final shift = rep.first - firstCol;
    starts = [for (final c in rep) c - shift];
  }
  final out = <TableSheet>[];
  for (var i = 0; i < starts.length; i++) {
    final a = starts[i];
    final b = i + 1 < starts.length ? starts[i + 1] : raw.length;
    if (b <= a) continue;
    // اسم الجزء من السطر الي فوك العناوين (مثل "الوجبة الثانية")
    var label = '';
    for (var r = fr.headerRow - 1; r >= 0 && label.isEmpty; r--) {
      for (var c = a; c < b && c < s.rows[r].length && label.isEmpty; c++) {
        final v = s.rows[r][c].trim();
        if (v.isNotEmpty && v.length <= 40) label = v;
      }
    }
    out.add(TableSheet(
      name: '${s.name} - ${label.isEmpty ? 'جدول ${i + 1}' : label}',
      rows: [for (final r in s.rows) [for (var c = a; c < b; c++) c < r.length ? r[c] : '']],
      index: s.index,
      hidden: s.hidden,
      colOffset: s.colOffset + a,
    ));
  }
  return out.isEmpty ? [s] : out;
}

/// كل جداول ملف وورد بترتيب ظهورها (نفس الترتيب الي يستخدمه المحرر عند الكتابة).
List<TableSheet> docxTables(Uint8List bytes) {
  final pkg = OoxmlPackage(bytes);
  final doc = pkg.xml('word/document.xml');
  if (doc == null) throw const FormatException('ملف وورد غير صالح');
  final out = <TableSheet>[];
  var i = 0;
  for (final tbl in descendantsNamed(doc, 'tbl')) {
    final rows = <List<String>>[];
    for (final tr in childrenNamed(tbl, 'tr')) {
      // كل خلية بموقعها على شبكة الجدول: الخلية المدموجة (gridSpan) تاخذ أكثر من عمود،
      // حتى أعمدة الصفوف تبقى تحت عناوينها حتى لو العنوان أو صف ثاني بيه دمج
      final row = <String>[];
      for (final c in docxRowCells(tr)) {
        while (row.length < c.start) {
          row.add('');
        }
        row.add(docxCellText(c.tc));
        for (var k = 1; k < c.span; k++) {
          row.add('');
        }
      }
      rows.add(row);
    }
    // توحيد الطول
    var n = 0;
    for (final r in rows) {
      if (r.length > n) n = r.length;
    }
    for (final r in rows) {
      while (r.length < n) {
        r.add('');
      }
    }
    out.add(TableSheet(name: 'جدول ${i + 1}', rows: rows, index: i));
    i++;
  }
  return out;
}

/// خلايا صف وورد بمواقعها على شبكة الجدول (gridBefore + gridSpan).
List<({XmlElement tc, int start, int span})> docxRowCells(XmlElement tr) {
  int val(XmlElement? e) => e == null ? 0 : int.tryParse(attr(e, 'val') ?? '') ?? 0;
  final trPr = childNamed(tr, 'trPr');
  var col = val(trPr == null ? null : childNamed(trPr, 'gridBefore'));
  final out = <({XmlElement tc, int start, int span})>[];
  for (final tc in childrenNamed(tr, 'tc')) {
    final tcPr = childNamed(tc, 'tcPr');
    var span = val(tcPr == null ? null : childNamed(tcPr, 'gridSpan'));
    if (span < 1) span = 1;
    out.add((tc: tc, start: col, span: span));
    col += span;
  }
  return out;
}

/// نص خلية وورد (الفقرات مفصولة بسطر)، بدون نص الجداول المتداخلة.
String docxCellText(XmlElement tc) {
  final paras = <String>[];
  for (final p in childrenNamed(tc, 'p')) {
    final sb = StringBuffer();
    for (final t in descendantsNamed(p, 't')) {
      sb.write(t.innerText);
    }
    paras.add(sb.toString());
  }
  return paras.join('\n').trim();
}

/// موقع صف العناوين وأسماء الأعمدة الموحدة.
class TableFrame {
  TableFrame(this.headerRow, this.headers, this.fields, {List<String>? labels, this.groups = const {}})
      : labels = labels ?? headers;

  /// اسم العمود للعرض (مثل "تاريخ الأمر الإداري" بدل "تاريخه"، و"المنصب (2)").
  final List<String> labels;

  /// عنوان مدموج فوك أكثر من عمود بيهم بيانات: الحقل ← أعمدته. قيمته الكاملة = الأجزاء مجموعة.
  final Map<String, List<int>> groups;

  /// -1 إذا ما لگينا عناوين.
  final int headerRow;
  final List<String> headers;

  /// الاسم الموحد لكل عمود (stat, name, ...).
  final List<String> fields;

  int col(String field) => fields.indexOf(field);
  bool has(String field) => fields.contains(field);
}

/// يكتشف صف العناوين بأول 15 صف: الصف الي بيه أكثر عناوين نصية معروفة.
TableFrame detectFrame(List<List<String>> rows) {
  var best = -1;
  var bestScore = 0.0;
  for (var r = 0; r < rows.length && r < 15; r++) {
    var score = 0.0;
    for (final cell in rows[r]) {
      final t = cell.trim();
      if (t.isEmpty || t.length > 40) continue;
      final isNum = double.tryParse(normalizeText(t).replaceAll(',', '')) != null;
      if (isNum) {
        score -= 1;
        continue;
      }
      score += 1;
      if (!canonicalField(t).startsWith('h:')) score += 2;
    }
    if (score > bestScore) {
      bestScore = score;
      best = r;
    }
  }
  if (best < 0 || bestScore < 2) return TableFrame(-1, const [], const []);
  final headers = rows[best].map((h) => h.trim()).toList();
  final labels = [...headers];
  final raw = [for (final h in headers) canonicalField(h)];
  // عدد الخلايا المليانة بكل عمود (أول 300 صف)
  int filled(int c) {
    var n = 0;
    for (var r = best + 1; r < rows.length && r < best + 300; r++) {
      if (c < rows[r].length && rows[r][c].trim().isNotEmpty) n++;
    }
    return n;
  }

  // "تاريخه" / "تاريخها" بعد عمود: تاريخ ذاك العمود (الأمر الإداري ← تاريخه = تاريخ الأمر الإداري)
  for (var c = 1; c < headers.length; c++) {
    final k = compareKey(headers[c]);
    if (k != 'تاريخه' && k != 'تاريخها' && k != 'تاريخ') continue;
    final prev = headers[c - 1].trim();
    if (prev.isEmpty || compareKey(prev).startsWith('تاريخ')) continue;
    labels[c] = 'تاريخ $prev';
    raw[c] = 'h:${compareKey(labels[c])}';
  }

  // عنوان مدموج فوك عمودين أو ثلاثة (يطلع نفس العنوان بأعمدة متجاورة):
  // إذا عمود واحد بس بيه بيانات ياخذ الاسم والباقي ينترك؛ وإذا أكثر من واحد بيه بيانات
  // كل واحد ياخذ اسم "العنوان (1)، (2)…" وقيمة الحقل الكاملة = الأجزاء مجموعة (مثل المنصب + المكان)
  final groups = <String, List<int>>{};
  final fields = [...raw];
  var c = 0;
  while (c < raw.length) {
    var e = c + 1;
    while (e < raw.length && raw[c].isNotEmpty && headers[e] == headers[c]) {
      e++;
    }
    if (e - c >= 2) {
      final withData = [for (var i = c; i < e; i++) if (filled(i) > 0) i];
      if (withData.length <= 1) {
        final keep = withData.isEmpty ? c : withData.first;
        for (var i = c; i < e; i++) {
          fields[i] = i == keep ? raw[c] : '';
        }
      } else {
        for (var i = c; i < e; i++) {
          fields[i] = '${raw[c]}#${i - c + 1}';
          labels[i] = '${headers[c]} (${i - c + 1})';
        }
        groups[raw[c]] = [for (var i = c; i < e; i++) i];
      }
    }
    c = e;
  }

  // نفس الحقل بأعمدة متفرقة: الأول ياخذ الاسم (إذا بيه بيانات)، والبعده "(2)، (3)" حسب الترتيب
  // (حسب الترتيب مو حسب الامتلاء، حتى نفس العمود ياخذ نفس الاسم بكل الملفات)
  final seen = <String, List<int>>{};
  for (var i = 0; i < fields.length; i++) {
    if (fields[i].isEmpty || fields[i].contains('#')) continue;
    (seen[fields[i]] ??= []).add(i);
  }
  for (final e in seen.entries) {
    if (e.value.length < 2) continue;
    final owner = e.value.firstWhere((i) => filled(i) > 0, orElse: () => e.value.first);
    var n = 1;
    for (final i in e.value) {
      if (i == owner) continue;
      n++;
      fields[i] = '${e.key.startsWith('h:') ? e.key : 'h:${compareKey(headers[i])}'}#$n';
      labels[i] = '${headers[i]} ($n)';
    }
  }
  return TableFrame(best, headers, fields, labels: labels, groups: groups);
}

/// امتداد الملف الناتج بعد التعديل. الإكسل القديم يبقى xls إذا انعدل بمكانه ([out] = الناتج).
String outputExtension(TableFile f, [Uint8List? out]) => switch (f.kind) {
      SourceKind.xls => out != null && isLegacyXls(out) ? 'xls' : 'xlsx',
      SourceKind.xlsx => 'xlsx',
      SourceKind.docx => 'docx',
      SourceKind.csv || SourceKind.image => 'csv',
    };
