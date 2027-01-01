import 'dart:math' as math;
import 'dart:typed_data';

import 'package:xml/xml.dart';

import '../../excel/excel_ops.dart' show ensureXlsx;
import '../../excel/sheet_objects.dart' show drawingPath;
import '../../excel/xlsx_edit.dart';
import '../../excel/xlsx_more.dart' show ValidKind, validationAt, validationItems;
import '../../excel/xlsx_pkg.dart';
import '../../excel/xlsx_styles.dart';
import '../../excel/formula_refs.dart' show parseRange;
import '../../ooxml/package.dart';
import '../../tables/table_source.dart' show docxRowCells;
import '../archive_text.dart';
import 'other_forms.dart';

/// فهم نموذج لا يعرفه البرنامج: هل هو جدول أم استمارة، وما خاناته وأنواعها، وما كُتب فيه من قبل.

/// ما فُهم من الملف، يراجعه المستخدم ويعدّله قبل الاعتماد.
class OtherDraft {
  OtherDraft({required this.name, required this.bytes, required this.word, required this.table, required this.sheet, this.headerRow = -1, this.rows = 0, required this.fields, this.existing = const [], Map<String, String>? head, this.notes = const []}) : head = head ?? {};
  String name;
  final Uint8List bytes;
  final bool word, table;
  final int sheet, headerRow, rows;
  final List<OtherField> fields;

  /// صفوف مكتوبة في النموذج (رقم الخانة ← قيمتها).
  final List<Map<String, String>> existing;
  final Map<String, String> head;

  /// ما ينتبه له المستخدم.
  final List<String> notes;
}

/// خلية مهما كان الملف: نصها وامتدادها، وخلية الدمج الأصل فقط.
class GridCell {
  GridCell(this.r, this.c, this.text, {this.rows = 1, this.cols = 1, this.formula = false, this.styled = true});
  final int r, c, rows, cols;
  final String text;
  final bool formula, styled;
  bool get blank => text.trim().isEmpty && !formula;
}

class Grid {
  Grid(this.cells, this.rowCount, this.colCount);

  /// الصف ← خلاياه مرتبة.
  final Map<int, List<GridCell>> cells;
  final int rowCount, colCount;
  List<GridCell> row(int r) => cells[r] ?? const [];
  GridCell? at(int r, int c) {
    for (var y = r; y >= 0 && y > r - 60; y--) {
      for (final x in row(y)) {
        if (y + x.rows > r && x.c <= c && c < x.c + x.cols) return x;
      }
    }
    return null;
  }
}

// ───── قراءة الملفات ─────

Grid xlsxGrid(XSheet s, [XStyles? st]) {
  final merged = <(int, int), (int, int)>{}, covered = <(int, int)>{};
  for (final m in s.merges) {
    final a = parseRange(m);
    if (a == null || a.$3 - a.$1 > 200 || a.$4 - a.$2 > 200) continue;
    merged[(a.$1, a.$2)] = (a.$3 - a.$1 + 1, a.$4 - a.$2 + 1);
    for (var r = a.$1; r <= a.$3; r++) {
      for (var c = a.$2; c <= a.$4; c++) {
        if (r != a.$1 || c != a.$2) covered.add((r, c));
      }
    }
  }
  final out = <int, List<GridCell>>{};
  var cols = 0, last = -1;
  for (final r in s.rows.keys.toList()..sort()) {
    if (r > 20000) break;
    final row = s.rows[r]!, l = <GridCell>[];
    for (final c in row.cells.keys.toList()..sort()) {
      if (covered.contains((r, c)) || c > 200) continue;
      final x = row.cells[c]!, m = merged[(r, c)] ?? (1, 1);
      l.add(GridCell(r, c, x.kind == XKind.empty ? '' : (x.kind == XKind.num && x.style != null && st != null ? formatValue(x.text, st.look(x.style!).numFmt) : x.text), rows: m.$1, cols: m.$2, formula: x.formula != null));
      cols = math.max(cols, c + m.$2);
    }
    if (l.isNotEmpty) out[r] = l;
    last = r;
  }
  return Grid(out, last + 1, cols);
}

Grid docxGrid(XmlElement tbl) {
  final out = <int, List<GridCell>>{}, open = <int, (int, int)>{}; // العمود ← (صف البداية، موضعه)
  var cols = 0, r = 0;
  for (final tr in childrenNamed(tbl, 'tr')) {
    final l = <GridCell>[];
    for (final x in docxRowCells(tr)) {
      final pr = childNamed(x.tc, 'tcPr'), vm = pr == null ? null : childNamed(pr, 'vMerge');
      cols = math.max(cols, x.start + x.span);
      if (vm != null && (attr(vm, 'val') ?? 'continue') != 'restart' && open.containsKey(x.start)) {
        final (r0, i) = open[x.start]!;
        final a = out[r0]![i];
        out[r0]![i] = GridCell(a.r, a.c, a.text, rows: r - r0 + 1, cols: a.cols);
        continue;
      }
      open.remove(x.start);
      if (vm != null) open[x.start] = (r, l.length);
      l.add(GridCell(r, x.start, docxPlain(x.tc), cols: x.span));
    }
    out[r] = l;
    r++;
  }
  return Grid(out, r, cols);
}

/// نص خلية بلا ما في الجداول داخلها.
String docxPlain(XmlElement tc) => [for (final p in childrenNamed(tc, 'p')) paraText(p)].join('\n').trim();
String paraText(XmlElement p) => descendantsNamed(p, 't').map((t) => t.innerText).join();

// ───── الجدول ─────

String clean(String t) => t.replaceAll('ـ', '').replaceAll(RegExp(r'\s+'), ' ').trim();
// «اســم» تطويل لا فراغ: الفراغ ما ليس ملاصقاً لحرف
final _dots = RegExp(r'[.…_]{3,}|(?<![\u0621-\u063A\u0641-\u064Aـ])ـ{3,}(?![\u0621-\u063A\u0641-\u064Aـ])');
bool _numeric(String t) => RegExp(r'^[\d٠-٩\s.,/\\:()%+\-]+$').hasMatch(t.trim());
bool _labelish(String t) => RegExp(r'[:：]\s*[.…_ـ\s]*$').hasMatch(t) || _dots.hasMatch(t);

class TableSpot {
  TableSpot(this.top, this.bottom, this.titles, this.score);

  /// أول صف وآخر صف من العناوين.
  final int top, bottom;

  /// العمود ← عنوانه.
  final Map<int, String> titles;
  final double score;
}

/// أين عناوين الجدول؟ null: ليس جدولاً (استمارة أو نص).
TableSpot? findHeader(Grid g) {
  final n = <int, int>{};
  var most = 0;
  for (var r = 0; r < math.min(g.rowCount, 40); r++) {
    final l = [for (final x in g.row(r)) if (!x.blank) x];
    final words = [for (final x in l) if (!_numeric(x.text) && !_labelish(x.text) && x.text.trim().length <= 70) x];
    if (l.length < 2 || words.length < l.length * 0.7) continue;
    // عناوين الجدول متلاصقة؛ والاستمارة بين عناوينها خانات فارغة
    final first = l.first.c, end = l.last.c + l.last.cols;
    var gap = 0;
    for (final x in g.row(r)) {
      if (x.blank && x.c > first && x.c < end && g.at(math.max(r - 1, 0), x.c)?.r == r - 1 && (g.at(r - 1, x.c)?.blank ?? true)) gap++;
    }
    if (gap > l.length * 0.45) continue;
    n[r] = l.length;
    most = math.max(most, l.length);
  }
  if (n.isEmpty) return null;
  final at = (n.keys.toList()..sort()).firstWhere((r) => n[r]! >= most * 0.6);
  // كل الصفوف من نص كامل بعدد الأعمدة نفسه بلا فراغ ولا رقم: قد تكون استمارة «عنوان | قيمة»؛ عمودان فقط لا يكفيان إلا إذا كان تحتهما فراغ
  if (most == 2) {
    final below = [for (var r = at + 1; r < math.min(g.rowCount, at + 8); r++) g.row(r)].where((l) => l.isNotEmpty).toList();
    final empty = below.where((l) => l.every((x) => x.blank || _numeric(x.text))).length;
    if (below.isEmpty || empty < below.length * 0.5) return null;
  }
  final width = g.colCount;
  bool heading(int r, {required bool up}) {
    final l = [for (final x in g.row(r)) if (!x.blank) x];
    if (l.isEmpty || l.any((x) => _numeric(x.text) || _labelish(x.text))) return false;
    if (up) {
      // عنوان الورقة العريض ليس من عناوين الأعمدة
      final over = [for (final x in l) if (x.cols > 1 || (g.at(r + 1, x.c)?.blank ?? true) && g.at(r + 1, x.c)?.r == r + 1) x];
      return over.length == l.length && l.length >= 2 && l.every((x) => x.cols < width * 0.8);
    }
    return l.every((x) {
      final a = g.at(r - 1, x.c);
      return a == null || a.blank || a.cols > 1 && a.r == r - 1;
    });
  }

  var top = at, bottom = at;
  while (top > 0 && at - top < 2 && heading(top - 1, up: true)) {
    top--;
  }
  while (bottom < g.rowCount - 1 && bottom - at < 2 && heading(bottom + 1, up: false)) {
    bottom++;
  }
  // عنوان مدموج نازل على أكثر من صف
  for (final x in g.row(top)) {
    if (!x.blank && x.rows > 1 && x.r + x.rows - 1 > bottom && x.rows <= 4) bottom = x.r + x.rows - 1;
  }
  final titles = <int, String>{};
  for (var c = 0; c < width; c++) {
    final parts = <String>[];
    var starts = false;
    for (var r = top; r <= bottom; r++) {
      final x = g.at(r, c);
      if (x == null || x.blank || x.r < top) continue;
      final t = clean(x.text);
      if (!parts.contains(t)) parts.add(t);
      if (x.c == c) starts = true;
      // عمود تحت عنوان عام له عنوانه الخاص، أو أول خلية من الدمج
      if (r == bottom && x.c != c) starts = false;
    }
    if (parts.isNotEmpty && starts) titles[c] = parts.join(' - ');
  }
  if (titles.length < 2) return null;
  // صف أرقام الأعمدة (١ ٢ ٣ …) تحت العناوين جزء منها
  if (bottom + 1 < g.rowCount) {
    final l = [for (final x in g.row(bottom + 1)) if (!x.blank) int.tryParse(westernDigits(x.text.trim())) ?? -99];
    if (l.length >= 3 && l.length >= titles.length * 0.8 && [for (var i = 0; i < l.length; i++) l[i] == i + 1 || l[i] == l.length - i].every((x) => x)) bottom++;
  }
  return TableSpot(top, bottom, titles, titles.length.toDouble());
}

final _total = RegExp(r'^(المجموع|المجموع الكلي|الاجمالي|اجمالي|total|sum)(\s|:|$)', caseSensitive: false);

/// صفوف الكتابة بعد العناوين: (عددها، المكتوب منها). تقف عند المجموع أو التواقيع أو أي نص عريض تحت الجدول.
(int rows, List<int> filled) dataArea(Grid g, TableSpot t, {required int seqCol, bool Function(int r)? bordered}) {
  final filled = <int>[], cols = t.titles.keys.toSet();
  var end = t.bottom + 1, blanks = 0;
  for (var r = t.bottom + 1; r < g.rowCount; r++) {
    final l = [for (final x in g.row(r)) if (!x.blank) x];
    final own = [for (final x in l) if (x.c != seqCol && cols.contains(x.c) && !x.formula) x];
    final wide = l.any((x) => x.cols > 1 && x.cols >= g.colCount * 0.5);
    final total = l.isNotEmpty && _total.hasMatch(arabicKey(clean(l.first.text)));
    final sum = l.any((x) => x.formula) && filled.isEmpty && own.isEmpty && blanks > 0 && l.every((x) => x.formula || !_numeric(x.text));
    // نص قليل بعد صفوف فارغة: تواقيع وملاحظات تحت الجدول
    final tail = own.isNotEmpty && blanks > 0 && own.length <= math.max(1, cols.length * 0.34) && own.every((x) => !_numeric(x.text));
    if (wide || total || sum && l.length <= cols.length * 0.5 || tail) break;
    if (own.isEmpty) {
      if (l.isEmpty && bordered != null && !bordered(r)) {
        // بعد حدود الجدول
        if (blanks > 0 || filled.isNotEmpty) break;
      }
      blanks++;
    } else {
      blanks = 0;
      filled.add(r);
    }
    end = r + 1;
    if (r - t.bottom > 20000) break;
  }
  return (math.max(0, end - t.bottom - 1), filled);
}

// ───── أنواع الخانات ─────

bool _has(String k, List<String> words) => words.any((w) => k.contains(arabicKey(w)));

/// نوع الخانة من عنوانها وما كُتب تحتها.
(OtherType, List<String>) guessType(String title, [List<String> samples = const []]) {
  final k = arabicKey(title), last = title.split(' - ').last;
  final kl = arabicKey(last);
  final got = [for (final s in samples) if (s.trim().isNotEmpty) s.trim()];
  if (const {'ت', 'م', '#', 'no', 'no.', 'seq'}.contains(kl) || RegExp(r'^(ال)?تسلسل').hasMatch(kl) || kl == arabicKey('الرقم التسلسلي') || kl == arabicKey('رقم التسلسل')) return (OtherType.seq, const []);
  if (got.length >= 2) {
    if (got.every((x) => RegExp(r'^\s*[\d٠-٩]{1,4}\s*[/\\.\-]\s*[\d٠-٩]{1,2}\s*[/\\.\-]\s*[\d٠-٩]{1,4}\s*$').hasMatch(x))) return (OtherType.date, const []);
    final set = {for (final x in got) x};
    if (got.length >= 6 && set.length <= 6 && set.length <= got.length / 2 && set.every((x) => x.length <= 25 && !_numeric(x))) return (OtherType.choice, set.toList());
  }
  if (_has(k, ['تاريخ', 'التولد', 'المواليد', 'تولد', 'الميلاد', 'date']) && !_has(k, ['مكان', 'رقم وتاريخ', 'العدد والتاريخ'])) return (OtherType.date, const []);
  if (RegExp(r'^(ال)?جنس$').hasMatch(kl)) return (OtherType.choice, ['ذكر', 'أنثى']);
  if (_has(k, ['الحالة الزوجية', 'الحالة الاجتماعية'])) return (OtherType.choice, ['أعزب', 'متزوج', 'مطلق', 'أرمل']);
  if (_has(k, ['فصيلة الدم', 'صنف الدم'])) return (OtherType.choice, ['A+', 'A-', 'B+', 'B-', 'AB+', 'AB-', 'O+', 'O-']);
  if (_has(k, ['ملاحظ', 'الموضوع', 'التفاصيل', 'تفاصيل', 'الاسباب', 'السبب', 'الوصف', 'وصف', 'العنوان الكامل', 'عنوان السكن', 'notes'])) return (OtherType.long, const []);
  // «عدد» و«مبلغ» تُجمع؛ أما أرقام الهويات والهواتف فنص حتى لا تضيع أصفارها
  final numberish = RegExp(r'^(ال)?(عدد|كميه|مبلغ|سعر|عمر|راتب|مجموع|وزن|طول|قياس|نسبه|مده|كلفه|رصيد)').hasMatch(kl) && kl != arabicKey('العدد');
  // «العدد حسب الصنف - أ»: أعمدة فرعية تحت عدد
  final sub = title.contains(' - ') && RegExp(r'^(ال)?عدد').hasMatch(k);
  if ((numberish || sub) && got.every((x) => double.tryParse(westernDigits(x).replaceAll(',', '')) != null)) return (OtherType.number, const []);
  return (OtherType.text, const []);
}

// ───── الفراغات خارج الجدول ─────

/// فراغ داخل نص: عنوانه ومكانه (بداية ونهاية الحروف التي تُستبدل). [options]: مربعات اختيار.
class Blank {
  Blank(this.title, this.start, this.end, {this.options = const [], this.date = false});
  final String title;
  final int start, end;
  final List<String> options;
  final bool date;
}

final _run = RegExp(r'[.…_]{3,}(?:\s*[.…_]{2,})*|(?<![\u0621-\u063A\u0641-\u064Aـ])ـ{4,}(?![\u0621-\u063A\u0641-\u064Aـ])|\(\s*[.…_ـ]*\s{2,}\)|(?<=[:：])\s{4,}(?=\S)');
final _dateRun = RegExp(r'[.…_\s\d٠-٩]*[/\\][.…_\s\u200f]*[/\\][.…_\s]*(?:(?:20)?[\d٠-٩]{2,4}|٢٠)?\s*م?');
final _box = RegExp(r'[□☐▢◻⬜]|\(\s{1,6}\)|\[\s{0,6}\]');

String _titleBefore(String t) {
  var x = clean(t.replaceAll(_dots, ' ').replaceAll(RegExp(r'[□☐▢◻⬜☑✓]'), ' '));
  // آخر جملة قبل الفراغ
  x = x.replaceAll(RegExp(r'[:：\-–،,؛()\[\]/\\\s]+$'), '');
  final cut = x.split(RegExp(r'[،؛]|\.\s|\s{2,}|[:：]\s')).last.trim();
  if (cut.length >= 2) x = cut;
  final w = x.split(' ');
  if (w.length > 8) x = w.sublist(w.length - 8).join(' ');
  x = x.replaceAll(RegExp(r'^[\s\d٠-٩.\-–)(•*]+'), '').trim();
  // «صنف (أ» أُغلق قوسها مع ما حُذف من آخرها
  return '('.allMatches(x).length > ')'.allMatches(x).length ? '$x)' : x;
}

/// فراغات سطر واحد. [open]: السطر ينتهي بنقطتين ولا خلية فارغة بجانبه، فالكتابة بعدهما.
List<Blank> blanksIn(String text, {bool open = true}) {
  final out = <Blank>[];
  // مربعان أو أكثر في السطر: اختيار واحد
  final boxes = _box.allMatches(text).toList();
  if (boxes.length >= 2) {
    final opts = <String>[];
    // الكلمة بعد المربع، أو قبله إذا بدأ السطر بكلمة ملاصقة له
    final before = clean(text.substring(0, boxes.first.start)), after = clean(text.substring(boxes.last.end));
    final tail = after.isNotEmpty;
    for (var i = 0; i < boxes.length; i++) {
      final a = tail ? boxes[i].end : (i == 0 ? 0 : boxes[i - 1].end), b = tail ? (i + 1 < boxes.length ? boxes[i + 1].start : text.length) : boxes[i].start;
      var o = clean(text.substring(a, b)).replaceAll(RegExp(r'^[،,/\-–\s]+|[،,/\-–\s]+$'), '');
      if (!tail && i == 0 && o.contains(RegExp('[:：]'))) o = o.split(RegExp('[:：]')).last.trim();
      opts.add(o);
    }
    if (opts.every((o) => o.isNotEmpty && o.length <= 40) && opts.toSet().length == opts.length) {
      final t = tail ? _titleBefore(before) : (before.contains(RegExp('[:：]')) ? _titleBefore(before.split(RegExp('[:：]')).first) : '');
      return [Blank(t.isEmpty ? opts.join(' / ') : t, boxes.first.start, boxes.last.end, options: opts)];
    }
  }
  var from = 0;
  while (from < text.length) {
    final d = _dateRun.allMatches(text, from).where((m) => m[0]!.trim().isNotEmpty && !RegExp(r'[\d٠-٩]\s*[/\\]\s*[\d٠-٩]').hasMatch(m[0]!)).firstOrNull;
    final m = _run.allMatches(text, from).firstOrNull;
    if (d == null && m == null) break;
    final isDate = d != null && (m == null || d.start <= m.start || d.start < m.end && d.end >= m.end);
    final x = isDate ? d : m!;
    var s = x.start, e = x.end;
    while (s < e && text[s].trim().isEmpty) {
      s++;
    }
    while (e > s && text[e - 1].trim().isEmpty) {
      e--;
    }
    if (isDate && !RegExp(r'[/\\]').hasMatch(text.substring(s, e))) {
      from = x.end;
      continue;
    }
    final t = _titleBefore(text.substring(out.isEmpty ? 0 : out.last.end, s));
    out.add(Blank(t.isEmpty && isDate ? 'التاريخ' : t, s, e, date: isDate));
    from = math.max(x.end, x.start + 1);
  }
  if (out.isEmpty && open && RegExp(r'[:：]\s*$').hasMatch(text)) {
    final t = _titleBefore(text);
    if (t.isNotEmpty && t.length <= 60) out.add(Blank(t, text.trimRight().length, text.length));
  }
  // «الاسم: ...... العمر:» الأخير بلا نقاط
  if (out.isNotEmpty && open && RegExp(r'[:：]\s*$').hasMatch(text) && out.last.end < text.trimRight().length) {
    final t = _titleBefore(text.substring(out.last.end));
    if (t.isNotEmpty) out.add(Blank(t, text.trimRight().length, text.length));
  }
  return out;
}

/// كل فقرات وورد التي يُكتب فيها، بترتيبها الثابت. فقرات النسخة البديلة لمربعات النص لا تُحسب (تُكتب مع أصلها).
List<XmlElement> docxParas(XmlDocument doc) => [
      for (final p in descendantsNamed(doc, 'p'))
        if (!p.ancestors.any((a) => a is XmlElement && a.localName == 'Fallback') && !descendantsNamed(p, 'txbxContent').any((_) => true)) p
    ];

// ───── الاستمارة ─────

class _Found {
  final fields = <OtherField>[];
  final _names = <String, int>{};
  void add(String title, String at, {List<String> options = const [], bool date = false, bool head = false, List<String> samples = const [], OtherType? type}) {
    var t = clean(title).replaceAll(RegExp(r'[:：]\s*$'), '').trim();
    if (t.isEmpty) t = 'خانة ${fields.length + 1}';
    if (t.length > 80) t = '${t.substring(0, 78)}…';
    final k = arabicKey(t), n = _names[k] = (_names[k] ?? 0) + 1;
    if (n > 1) t = '$t ($n)';
    final (g, o) = options.isNotEmpty ? (OtherType.choice, options) : (date ? (OtherType.date, const <String>[]) : guessType(t, samples));
    fields.add(OtherField(id: 'f${fields.length + 1}', title: t, original: t, at: at, type: type ?? g, options: [...o], head: head));
  }
}

/// استمارة إكسل أو فراغات حول جدولها ([skip]: صفوف الجدول نفسه).
void _xlsxBlanks(XSheet s, Grid g, _Found out, {required bool head, bool Function(int r)? skip}) {
  for (final r in g.cells.keys.toList()..sort()) {
    if (r > 400 || (skip?.call(r) ?? false)) continue;
    final l = g.row(r);
    for (final (i, x) in l.indexed) {
      if (x.blank || x.formula) continue;
      final next = i + 1 < l.length && l[i + 1].c == x.c + x.cols ? l[i + 1] : null, room = next != null && next.blank;
      final b = blanksIn(x.text, open: !room);
      for (final (n, y) in b.indexed) {
        out.add(y.title, 'x:$r:${x.c}:$n', options: y.options, date: y.date, head: head);
      }
      if (b.isNotEmpty || !room) continue;
      final colon = RegExp(r'[:：]\s*$').hasMatch(x.text);
      if (!colon && (head || _numeric(x.text) || clean(x.text).length > 45 || x.cols >= g.colCount * 0.6)) continue;
      final v = validationAt(s, r, next.c);
      out.add(x.text, 'x:$r:${next.c}:e', options: v?.kind == ValidKind.list ? validationItems(s, v!) : const [], head: head);
    }
  }
  final dp = drawingPath(s), dx = dp == null ? null : s.pkg.xml(dp);
  if (dx == null) return;
  for (final (i, p) in docxParas(dx).indexed) {
    for (final (n, y) in blanksIn(paraText(p)).indexed) {
      out.add(y.title, 'd:$i:$n', options: y.options, date: y.date, head: head);
    }
  }
}

void _docxBlanks(XmlDocument doc, _Found out, {required bool head, XmlElement? skip}) {
  final paras = docxParas(doc), at = {for (final (i, p) in paras.indexed) p: i}, done = <XmlElement>{};
  for (final (i, p) in paras.indexed) {
    if (done.contains(p) || skip != null && p.ancestors.any((a) => identical(a, skip))) continue;
    final tc = p.ancestors.whereType<XmlElement>().where((a) => a.localName == 'tc').firstOrNull, text = paraText(p);
    XmlElement? next;
    if (tc != null && text.trim().isNotEmpty && identical(childrenNamed(tc, 'p').where((q) => paraText(q).trim().isNotEmpty).lastOrNull, p)) {
      final row = childrenNamed(tc.parentElement!, 'tc').toList(), k = row.indexOf(tc);
      if (k + 1 < row.length && docxPlain(row[k + 1]).isEmpty && descendantsNamed(row[k + 1], 'tbl').isEmpty) next = row[k + 1];
    }
    final b = blanksIn(text, open: next == null);
    for (final (n, y) in b.indexed) {
      out.add(y.title, 'p:$i:$n', options: y.options, date: y.date, head: head);
    }
    if (b.isNotEmpty || next == null) continue;
    final colon = RegExp(r'[:：]\s*$').hasMatch(text);
    if (!colon && (head || _numeric(text) || clean(text).length > 45)) continue;
    final q = childrenNamed(next, 'p').firstOrNull;
    if (q == null || !at.containsKey(q)) continue;
    done.add(q);
    out.add(text, 'p:${at[q]}:e', head: head);
  }
}

// ───── الملف كله ─────

/// يفهم ملف إكسل أو وورد. [asTable] يفرض الشكل الذي اختاره المستخدم (null: يقرر البرنامج)، و[sheet] ورقة أو جدول بعينه.
/// يرمي [FormatException] برسالة واضحة إن لم يجد ما يُملأ.
OtherDraft analyzeOther(String fileName, Uint8List source, {bool? asTable, int? sheet}) {
  final dot = fileName.lastIndexOf('.'), name = clean((dot < 0 ? fileName : fileName.substring(0, dot)).replaceAll('_', ' '));
  final word = isZip(source) && OoxmlPackage(source).xml('word/document.xml') != null;
  final notes = <String>[];
  if (word) {
    final doc = OoxmlPackage(source).xml('word/document.xml')!, tables = descendantsNamed(doc, 'tbl').toList();
    TableSpot? best;
    var at = -1;
    if (asTable != false) {
      for (final (i, t) in tables.indexed) {
        if (sheet != null && sheet != i) continue;
        final h = findHeader(docxGrid(t));
        if (h != null && (best == null || h.score > best.score)) {
          best = h;
          at = i;
        }
      }
    }
    if (best != null) {
      final g = docxGrid(tables[at]), f = _tableFields(g, best, (_, __) => (null, const []));
      final (rows, filled) = dataArea(g, best, seqCol: f.$2);
      final blanks = _Found();
      _docxBlanks(doc, blanks, head: true, skip: tables[at]);
      return _draft(name, source, true, at, best, rows, g, filled, f.$1, blanks.fields, notes, tables.length > 1);
    }
    final f = _Found();
    _docxBlanks(doc, f, head: false);
    return _sheetDraft(name, source, true, 0, f.fields, notes, asTable);
  }
  final XlsxPkg pkg;
  try {
    source = ensureXlsx(source);
    pkg = XlsxPkg(source);
  } catch (_) {
    throw const FormatException('اختر ملف إكسل أو وورد (xlsx, xls, docx)');
  }
  TableSpot? best;
  var at = -1;
  final grids = <int, Grid>{}, xs = <int, XSheet>{}, st = XStyles(pkg);
  for (var i = 0; i < pkg.sheets.length; i++) {
    final state = pkg.sheets[i].element.getAttribute('state');
    if (sheet != null ? sheet != i : state != null && state != 'visible') continue;
    final s = xs[i] = pkg.sheet(i), g = grids[i] = xlsxGrid(s, st);
    final h = asTable == false ? null : findHeader(g);
    if (h != null && (best == null || h.score > best.score)) {
      best = h;
      at = i;
    }
  }
  if (best != null) {
    final s = xs[at]!, g = grids[at]!, first = best.bottom + 1;
    final f = _tableFields(g, best, (c, samples) {
      final v = validationAt(s, first, c);
      if (v?.kind == ValidKind.list) {
        final o = validationItems(s, v!);
        if (o.isNotEmpty) return (OtherType.choice, o);
      }
      if (v?.kind == ValidKind.date) return (OtherType.date, const []);
      if (v?.kind == ValidKind.whole || v?.kind == ValidKind.decimal) return (OtherType.number, const []);
      final style = s.cell(first, c)?.style;
      if (style != null && isDateFormat(st.look(style).numFmt)) return (OtherType.date, const []);
      return (null, const []);
    });
    bool bordered(int r) {
      for (final c in best!.titles.keys) {
        final x = s.cell(r, c)?.style;
        if (x != null && st.look(x).border) return true;
      }
      return false;
    }

    final boxed = bordered(first);
    final (rows, filled) = dataArea(g, best, seqCol: f.$2, bordered: boxed ? bordered : null);
    // عمود فيه معادلة في أول صف: يحسبه إكسل
    final calc = {for (final x in g.row(first)) if (x.formula) x.c};
    f.$1.removeWhere((x) => calc.contains(x.col));
    if (calc.isNotEmpty) notes.add('أعمدة فيها معادلات تبقى يحسبها إكسل: ${[for (final c in calc) best.titles[c]].whereType<String>().join('، ')}');
    final blanks = _Found();
    _xlsxBlanks(s, g, blanks, head: true, skip: (r) => r >= best!.top && r <= best.bottom + rows);
    return _draft(name, source, false, at, best, rows, g, filled, f.$1, blanks.fields, notes, grids.length > 1);
  }
  at = sheet ?? grids.entries.where((e) => e.value.cells.isNotEmpty).map((e) => e.key).firstOrNull ?? 0;
  final f = _Found();
  if (xs[at] != null) _xlsxBlanks(xs[at]!, grids[at]!, f, head: false);
  return _sheetDraft(name, source, false, at, f.fields, notes, asTable);
}

bool isZip(List<int> b) => b.length > 4 && b[0] == 0x50 && b[1] == 0x4B;
bool isDateFormat(String code) => RegExp(r'[yd]', caseSensitive: false).hasMatch(code.replaceAll(RegExp(r'\[[^\]]*\]|"[^"]*"'), '')) && code != 'General' && !code.toLowerCase().startsWith('general');

(List<OtherField>, int seqCol) _tableFields(Grid g, TableSpot t, (OtherType?, List<String>) Function(int c, List<String> samples) known) {
  final found = _Found();
  var seq = -1;
  for (final e in t.titles.entries) {
    final samples = <String>[];
    for (var r = t.bottom + 1; r < math.min(g.rowCount, t.bottom + 400); r++) {
      final x = g.row(r).where((x) => x.c == e.key).firstOrNull;
      if (x != null && !x.blank) samples.add(x.text);
    }
    final (type, options) = known(e.key, samples);
    final guess = guessType(e.value, samples).$1;
    found.add(e.value, 'c:${e.key}', options: type == OtherType.choice ? options : const [], samples: samples, type: guess == OtherType.seq && seq < 0 ? OtherType.seq : (type ?? (guess == OtherType.seq ? OtherType.text : null)));
    if (found.fields.last.type == OtherType.seq) seq = e.key;
  }
  return (found.fields, seq);
}

OtherDraft _draft(String name, Uint8List bytes, bool word, int at, TableSpot t, int rows, Grid g, List<int> filled, List<OtherField> fields, List<OtherField> heads, List<String> notes, bool more) {
  final existing = <Map<String, String>>[];
  for (final r in filled) {
    final v = <String, String>{};
    for (final f in fields) {
      if (f.type == OtherType.seq) continue;
      final x = g.row(r).where((x) => x.c == f.col).firstOrNull?.text.trim() ?? '';
      if (x.isNotEmpty) v[f.id] = x;
    }
    if (v.isNotEmpty) existing.add(v);
  }
  for (final (i, h) in heads.indexed) {
    fields.add(OtherField(id: 'h${i + 1}', title: h.title, original: h.original, at: h.at, type: h.type, options: h.options, head: true));
  }
  if (more) notes.add(word ? 'في الملف أكثر من جدول: اختير أوضحها' : 'في الملف أكثر من ورقة: اختيرت أوضحها');
  return OtherDraft(name: name, bytes: bytes, word: word, table: true, sheet: at, headerRow: t.bottom, rows: rows, fields: fields, existing: existing, notes: notes);
}

OtherDraft _sheetDraft(String name, Uint8List bytes, bool word, int at, List<OtherField> f, List<String> notes, bool? asTable) {
  if (f.isEmpty) {
    throw FormatException(asTable == true
        ? 'لم يُعثر على جدول له عناوين أعمدة في هذا الملف'
        : 'لم يجد البرنامج في هذا الملف جدولاً بعناوين، ولا فراغات للإملاء (مثل «الاسم: ………»). تأكد أنه النموذج الصحيح');
  }
  return OtherDraft(name: name, bytes: bytes, word: word, table: false, sheet: at, fields: f, notes: notes);
}

/// الأوراق أو الجداول التي يمكن الاختيار منها.
List<(int, String)> otherSheets(Uint8List bytes) {
  if (OoxmlPackage(bytes).xml('word/document.xml') case final doc?) {
    return [
      for (final (i, t) in descendantsNamed(doc, 'tbl').indexed) (i, 'جدول ${i + 1}: ${clean(docxGrid(t).row(0).map((x) => x.text).where((x) => x.trim().isNotEmpty).take(4).join('، '))}')
    ];
  }
  final pkg = XlsxPkg(ensureXlsx(bytes));
  return [for (final (i, s) in pkg.sheets.indexed) if (s.element.getAttribute('state') == null || s.element.getAttribute('state') == 'visible') (i, s.name)];
}
