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
