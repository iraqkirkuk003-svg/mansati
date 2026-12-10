import 'dart:typed_data';

import 'package:xml/xml.dart';

import '../csv_parser.dart';
import '../file_kind.dart';
import '../normalize.dart';
import '../ooxml/package.dart';
import '../ooxml/spreadsheet.dart';
import '../text_decode.dart';

/// xls = إكسل قديم (يُقرأ، والتصحيح يطلع بملف xlsx جديد).
enum SourceKind { xlsx, xls, csv, docx, image }

/// جدول واحد: ورقة إكسل، أو جدول داخل وورد، أو ملف CSV.
class TableSheet {
  TableSheet({required this.name, required this.rows, required this.index, this.hidden = false});
  final String name;

  /// ورقة مخفية بالإكسل (حسابات داخلية عادةً): ما تدخل بالتدقيق.
  final bool hidden;
  final List<List<String>> rows;

  /// رقم الورقة بالإكسل، أو رقم الجدول بالوورد (بترتيب ظهوره بالمستند).
  final int index;

  late final TableFrame frame = detectFrame(rows);
}

class TableFile {
  TableFile({required this.name, required this.kind, required this.bytes, required this.sheets});
  final String name;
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
          TableSheet(name: wb.sheets[i].name, rows: wb.sheets[i].rows, index: i, hidden: wb.sheets[i].hidden),
      ]);
    case FileKind.csv || FileKind.text:
      return TableFile(name: name, kind: SourceKind.csv, bytes: bytes, sheets: [
        TableSheet(name: name, rows: parseCsv(decodeText(bytes)), index: 0),
      ]);
    case FileKind.word:
      return TableFile(name: name, kind: SourceKind.docx, bytes: bytes, sheets: docxTables(bytes));
    default:
      throw FormatException('نوع الملف "$name" ما ينفع للجداول (إكسل أو CSV أو وورد بس)');
  }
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
      rows.add([for (final tc in childrenNamed(tr, 'tc')) docxCellText(tc)]);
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
  TableFrame(this.headerRow, this.headers, this.fields);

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
  final fields = <String>[];
  for (final h in headers) {
    var f = canonicalField(h);
    // إذا نفس الحقل تكرر (مثلاً عمودين اسم) نخلي الثاني باسمه الأصلي
    if (f.isNotEmpty && fields.contains(f)) f = 'h:${compareKey(h)}#${fields.length}';
    fields.add(f);
  }
  return TableFrame(best, headers, fields);
}

/// امتداد الملف الناتج بعد التعديل.
String outputExtension(TableFile f) => switch (f.kind) {
      SourceKind.xlsx || SourceKind.xls => 'xlsx',
      SourceKind.docx => 'docx',
      SourceKind.csv || SourceKind.image => 'csv',
    };
