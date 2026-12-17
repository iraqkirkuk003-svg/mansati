import '../checker/checker.dart' show CellEdit;
import '../normalize.dart';
import '../tables/table_source.dart';

/// تطابق بحث/استبدال واحد.
class BatchHit {
  BatchHit(this.sheet, this.row, this.col, this.before, this.after);
  final TableSheet sheet;
  final int row, col;
  final String before, after;
}

/// يدور على قيمة بكل جداول الملف ويجهز الاستبدال.
/// [wholeCell] = الخلية كلها لازم تساوي (مع تجاهل اختلاف الكتابة إذا [normalized]).
/// غير هيچ يستبدل الجزء المطابق داخل النص (حرفياً).
/// [field] = حصر بعمود معين (stat, name ...) أو null لكل الأعمدة.
List<BatchHit> findReplace(
  TableFile f,
  String find,
  String replace, {
  bool wholeCell = true,
  bool normalized = true,
  String? field,
}) {
  final out = <BatchHit>[];
  if (find.trim().isEmpty) return out;
  for (final s in f.sheets) {
    final fr = s.frame;
    final onlyCol = field == null ? -1 : fr.col(field);
    if (field != null && onlyCol < 0) continue;
    final startRow = fr.headerRow >= 0 ? fr.headerRow + 1 : 0;
    for (var r = startRow; r < s.rows.length; r++) {
      final row = s.rows[r];
      for (var c = 0; c < row.length; c++) {
        if (onlyCol >= 0 && c != onlyCol) continue;
        final v = row[c];
        if (v.isEmpty) continue;
        String? nv;
        if (wholeCell) {
          final eq = normalized ? sameValue(v, find) : v.trim() == find.trim();
          if (eq) nv = replace;
        } else if (normalized) {
          nv = replaceNormalized(v, find, replace);
        } else if (v.contains(find)) {
          nv = v.replaceAll(find, replace);
        }
        if (nv != null && nv != v) out.add(BatchHit(s, r, c, v, nv));
      }
    }
  }
  return out;
}

List<CellEdit> hitsToEdits(List<BatchHit> hits) =>
    [for (final h in hits) CellEdit(sheetIndex: h.sheet.index, row: h.row, col: h.col, value: h.after)];

/// استبدال جزء من النص مع تجاهل اختلاف الكتابة (أحمد = احمد، حمزة = حمزه، التشكيل، ١٢٣ = 123).
/// الأجزاء الي ما تطابقت تبقى حرفياً مثل ما هي. يرجع null إذا ما لگى شي.
String? replaceNormalized(String v, String find, String replace) {
  // كل حرف بعد التوحيد ويه مكانه بالنص الأصلي
  final norm = StringBuffer();
  final at = <int>[];
  var i = 0;
  for (final r in v.runes) {
    final ch = String.fromCharCode(r);
    final n = ch.trim().isEmpty ? ' ' : normalizeText(ch);
    for (final u in n.codeUnits) {
      norm.writeCharCode(u);
      at.add(i);
    }
    i += ch.length;
  }
  final hay = norm.toString();
  final needle = normalizeText(find);
  if (needle.isEmpty) return null;
  final out = StringBuffer();
  var from = 0, last = 0, found = false;
  while (true) {
    final k = hay.indexOf(needle, from);
    if (k < 0) break;
    found = true;
    final start = at[k];
    final endIdx = k + needle.length - 1;
    // نهاية المطابقة: بعد آخر حرف، وناخذ وياه التشكيل الي بعده
    var end = at[endIdx] + 1;
    while (end < v.length && normalizeText(v[end]).isEmpty && v[end].trim().isNotEmpty) {
      end++;
    }
    out.write(v.substring(last, start));
    out.write(replace);
    last = end;
    from = k + needle.length;
  }
  if (!found) return null;
  out.write(v.substring(last));
  return out.toString();
}
