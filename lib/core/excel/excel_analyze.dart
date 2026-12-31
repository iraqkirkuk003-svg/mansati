import 'dart:typed_data';

import '../checker/checker.dart' show CellEdit;
import '../ooxml/spreadsheet.dart' show isLegacyXls, parseSpreadsheet;
import '../tables/table_writer.dart' show editXlsx;
import 'excel_build.dart';
import 'excel_ops.dart' show normCell;
import 'formula_refs.dart';
import '../ar_text.dart';

/// تحليل الجداول (إحصاءات لكل عمود) ومقارنة ملفين.

class ColumnStats {
  ColumnStats(this.name, this.filled, this.numbers, this.sum, this.min, this.max, this.distinct, this.top);
  final String name;
  final int filled, numbers, distinct;
  final num sum;
  final num? min, max;
  final List<(String, int)> top;
  bool get numeric => filled > 0 && numbers >= filled * 0.6;
  num get average => numbers == 0 ? 0 : sum / numbers;
}

class SheetStats {
  SheetStats(this.sheet, this.rows, this.columns);
  final String sheet;
  final int rows;
  final List<ColumnStats> columns;
}

num? _num(String s) => num.tryParse(s.trim().replaceAll(',', '').replaceAllMapped(RegExp('[٠-٩]'), (m) => '${m[0]!.codeUnitAt(0) - 0x660}'));

/// صف العناوين: أول صف فيه أكثر من قيمة (العنوان الكبير فوق الجدول لا يُحسب).
int _header(List<List<String>> rows) {
  final counts = [for (final r in rows.take(30)) r.where((c) => c.trim().isNotEmpty).length];
  final widest = counts.fold<int>(0, (m, v) => v > m ? v : m);
  for (var r = 0; r < counts.length; r++) {
    if (counts[r] == 0) continue;
    if ((counts[r] >= 2 && counts[r] >= widest * 0.5) || widest <= 1) return r;
  }
  return 0;
}

bool _totalLine(List<String> r) {
  final first = r.firstWhere((c) => c.trim().isNotEmpty, orElse: () => '');
  return RegExp(r'^(المجموع|المجموع الكلي|الاجمالي|total|sum)(\s|:|$)', caseSensitive: false).hasMatch(normCell(first));
}

List<SheetStats> tableStats(Uint8List bytes) {
  final wb = parseSpreadsheet(bytes);
  final out = <SheetStats>[];
  for (final s in wb.sheets) {
    if (s.rows.isEmpty) continue;
    final h = _header(s.rows);
    final data = [for (final r in s.rows.skip(h + 1)) if (r.any((c) => c.trim().isNotEmpty) && !_totalLine(r)) r];
    final cols = <ColumnStats>[];
    for (var c = 0; c < s.maxCols; c++) {
      final name = c < s.rows[h].length && s.rows[h][c].trim().isNotEmpty ? s.rows[h][c].trim() : colLetters(c);
      var filled = 0, nums = 0;
      num sum = 0;
      num? mn, mx;
      final counts = <String, int>{};
      final label = <String, String>{};
      for (final r in data) {
        final v = c < r.length ? r[c].trim() : '';
        if (v.isEmpty) continue;
        filled++;
        final n = _num(v);
        if (n != null) {
          nums++;
          sum += n;
          mn = mn == null || n < mn ? n : mn;
          mx = mx == null || n > mx ? n : mx;
        }
        final k = normCell(v);
        counts[k] = (counts[k] ?? 0) + 1;
        label[k] ??= v;
      }
      if (filled == 0) continue;
      final top = (counts.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).take(5).map((e) => (label[e.key]!, e.value)).toList();
      cols.add(ColumnStats(name, filled, nums, sum, mn, mx, counts.length, top));
    }
    out.add(SheetStats(s.name, data.length, cols));
  }
  return out;
}

String _fmt(num v) => v is int || v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2);

/// تقرير إكسل منسّق: ورقة ملخص لكل ورقة بيانات.
Uint8List statsReportXlsx(List<SheetStats> stats) => buildStyledXlsx([
      for (final s in stats)
        XBuildSheet('تقرير ${s.sheet}', [
          ['العمود', 'الخلايا المملوءة', 'الأرقام', 'المجموع', 'المعدل', 'الأصغر', 'الأكبر', 'القيم المختلفة', 'الأكثر تكراراً'],
          for (final c in s.columns)
            [
              c.name,
              '${c.filled}',
              '${c.numbers}',
              c.numeric ? _fmt(c.sum) : '',
              c.numeric ? _fmt(c.average) : '',
              c.numeric && c.min != null ? _fmt(c.min!) : '',
              c.numeric && c.max != null ? _fmt(c.max!) : '',
              '${c.distinct}',
              c.numeric ? '' : c.top.map((t) => '${t.$1} (${t.$2})').join('، '),
            ],
        ]),
    ]);

/// نص مختصر للإحصاءات (للتقرير المكتوب وللذكاء الاصطناعي).
String statsText(List<SheetStats> stats) {
  final b = StringBuffer();
  for (final s in stats) {
    b.writeln('الورقة «${s.sheet}»: ${counted(s.rows, 'صف')}.');
    for (final c in s.columns) {
      if (c.numeric) {
        b.writeln('- ${c.name}: أرقام، المجموع ${_fmt(c.sum)}، المعدل ${_fmt(c.average)}، الأصغر ${_fmt(c.min ?? 0)}، الأكبر ${_fmt(c.max ?? 0)}.');
      } else {
        b.writeln('- ${c.name}: ${c.distinct} قيمة مختلفة، الأكثر: ${c.top.take(3).map((t) => '${t.$1} (${t.$2})').join('، ')}.');
      }
    }
  }
  return b.toString();
}

/// أول صفوف كل ورقة كنص CSV (حتى [maxRows]) لإرسالها مع الطلب.
String sampleCsv(Uint8List bytes, {int maxRows = 120, int maxChars = 14000}) {
  final wb = parseSpreadsheet(bytes);
  final b = StringBuffer();
  for (final s in wb.sheets) {
    b.writeln('### ${s.name}');
    for (final r in s.rows.take(maxRows)) {
      if (r.every((c) => c.trim().isEmpty)) continue;
      b.writeln(r.map((c) => c.contains(',') || c.contains('"') ? '"${c.replaceAll('"', '""')}"' : c).join(','));
      if (b.length > maxChars) return b.toString();
    }
  }
  return b.toString();
}

// ---------------- المقارنة ----------------

enum XDiffKind { changed, onlyA, onlyB }

class XDiff {
  const XDiff(this.sheet, this.kind, this.where, this.a, this.b, {this.row = -1, this.col = -1});
  final String sheet;
  final XDiffKind kind;

  /// الخلية (B5) أو المفتاح.
  final String where;
  final String a, b;

  /// مكان الفرق في الملف الثاني (للتظليل).
  final int row, col;
}

class XCompare {
  XCompare(this.diffs, this.sheetsCompared);
  final List<XDiff> diffs;
  final int sheetsCompared;
  int count(XDiffKind k) => diffs.where((d) => d.kind == k).length;
}

/// يقارن الأوراق بالاسم (أو بالترتيب). [keyCol] = مطابقة الصفوف بقيمة عمود (رقم أو اسم)، وإلا خلية بخلية.
XCompare compareWorkbooks(Uint8List a, Uint8List b, {int? keyCol}) {
  final wa = parseSpreadsheet(a), wb = parseSpreadsheet(b);
  final diffs = <XDiff>[];
  var n = 0;
  for (var i = 0; i < wb.sheets.length; i++) {
    final sb = wb.sheets[i];
    final sa = wa.sheets.where((x) => x.name == sb.name).firstOrNull ?? (i < wa.sheets.length ? wa.sheets[i] : null);
    if (sa == null) continue;
    n++;
    String at(List<List<String>> rows, int r, int c) => r < rows.length && c < rows[r].length ? rows[r][c].trim() : '';
    if (keyCol == null) {
      final rows = sa.rows.length > sb.rows.length ? sa.rows.length : sb.rows.length;
      final cols = sa.maxCols > sb.maxCols ? sa.maxCols : sb.maxCols;
      for (var r = 0; r < rows; r++) {
        for (var c = 0; c < cols; c++) {
          final x = at(sa.rows, r, c), y = at(sb.rows, r, c);
          if (normCell(x) == normCell(y)) continue;
          final kind = x.isEmpty ? XDiffKind.onlyB : (y.isEmpty ? XDiffKind.onlyA : XDiffKind.changed);
          diffs.add(XDiff(sb.name, kind, a1(r, c), x, y, row: r, col: c));
        }
      }
      continue;
    }
    final ha = _header(sa.rows), hb = _header(sb.rows);
    final headA = [for (var c = 0; c < sa.maxCols; c++) normCell(at(sa.rows, ha, c))];
    final headB = [for (var c = 0; c < sb.maxCols; c++) normCell(at(sb.rows, hb, c))];
    final keyName = keyCol < headB.length ? headB[keyCol] : '';
    final keyA = headA.indexOf(keyName) >= 0 ? headA.indexOf(keyName) : keyCol;
    final mapA = <String, int>{};
    for (var r = ha + 1; r < sa.rows.length; r++) {
      final k = normCell(at(sa.rows, r, keyA));
      if (k.isNotEmpty) mapA.putIfAbsent(k, () => r);
    }
    final seen = <String>{};
    for (var r = hb + 1; r < sb.rows.length; r++) {
      final kRaw = at(sb.rows, r, keyCol);
      final k = normCell(kRaw);
      if (k.isEmpty) continue;
      seen.add(k);
      final ra = mapA[k];
      if (ra == null) {
        diffs.add(XDiff(sb.name, XDiffKind.onlyB, kRaw, '', sb.rows[r].where((c) => c.trim().isNotEmpty).join(' | '), row: r, col: keyCol));
        continue;
      }
      for (var c = 0; c < headB.length; c++) {
        if (c == keyCol || headB[c].isEmpty) continue;
        final ca = headA.indexOf(headB[c]);
        if (ca < 0) continue;
        final x = at(sa.rows, ra, ca), y = at(sb.rows, r, c);
        if (normCell(x) == normCell(y)) continue;
        diffs.add(XDiff(sb.name, XDiffKind.changed, '$kRaw ← ${at(sb.rows, hb, c)}', x, y, row: r, col: c));
      }
    }
    for (final e in mapA.entries) {
      if (seen.contains(e.key)) continue;
      diffs.add(XDiff(sb.name, XDiffKind.onlyA, at(sa.rows, e.value, keyA), sa.rows[e.value].where((c) => c.trim().isNotEmpty).join(' | '), ''));
    }
  }
  return XCompare(diffs, n);
}

/// تقرير الفروقات (ورقة) + نسخة من الملف الثاني والخلايا المختلفة مظللة.
(Uint8List, Uint8List) compareReports(XCompare r, Uint8List b, String nameA, String nameB) {
  String kind(XDiffKind k) => const {XDiffKind.changed: 'تغيّرت', XDiffKind.onlyA: 'في الأول فقط', XDiffKind.onlyB: 'في الثاني فقط'}[k]!;
  final report = buildStyledXlsx([
    XBuildSheet('الفروقات', [
      ['الورقة', 'المكان', 'النوع', 'في «$nameA»', 'في «$nameB»'],
      for (final d in r.diffs) [d.sheet, d.where, kind(d.kind), d.a, d.b],
    ]),
  ]);
  final wbB = parseSpreadsheet(b);
  final idx = {for (var i = 0; i < wbB.sheets.length; i++) wbB.sheets[i].name: i};
  final edits = <CellEdit>[
    for (final d in r.diffs)
      if (d.row >= 0 && d.col >= 0 && idx[d.sheet] != null && d.kind != XDiffKind.onlyA) CellEdit(sheetIndex: idx[d.sheet]!, row: d.row, col: d.col, value: d.b, keepValue: true),
  ];
  final marked = isLegacyXls(b)
      ? buildStyledXlsx([
          for (var i = 0; i < wbB.sheets.length; i++)
            XBuildSheet(wbB.sheets[i].name, wbB.sheets[i].rows,
                header: false, highlights: {for (final e in edits) if (e.sheetIndex == i) e.row * 100000 + e.col}),
        ])
      : editXlsx(b, edits);
  return (report, marked);
}
