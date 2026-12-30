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
}) =>
    findReplaceAll(f, [(find, replace)], wholeCell: wholeCell, normalized: normalized, field: field);

/// عدة تغييرات في الوقت نفسه: كل خلية تُحسب مرة واحدة من نصها الأصلي بكل التغييرات معاً،
/// فلا يُلغي تغييرٌ تغييراً آخر في الخلية نفسها، ولا يعيد تغييرٌ استبدال ما كتبه غيره (أ←ب مع ب←أ يبدّلهما).
List<BatchHit> findReplaceAll(
  TableFile f,
  List<(String find, String replace)> changes, {
  bool wholeCell = true,
  bool normalized = true,
  String? field,
}) {
  final out = <BatchHit>[];
  final list = [for (final c in changes) if (c.$1.trim().isNotEmpty) c];
  if (list.isEmpty) return out;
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
          for (final (find, replace) in list) {
            if (normalized ? sameValue(v, find) : v.trim() == find.trim()) {
              nv = replace;
              break;
            }
          }
        } else {
          nv = replaceParts(v, list, normalized: normalized);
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
String? replaceNormalized(String v, String find, String replace) => replaceParts(v, [(find, replace)]);

/// مثل [replaceNormalized] لعدة تغييرات معاً: الأسبق مكاناً في النص أولاً، وعند التساوي الأطول ثم الأسبق في القائمة.
String? replaceParts(String v, List<(String find, String replace)> changes, {bool normalized = true}) {
  final spans = <(int start, int end, int change)>[];
  final map = normalized ? _normMap(v) : null;
  for (var i = 0; i < changes.length; i++) {
    final find = changes[i].$1;
    for (final (a, b) in map == null ? _literal(v, find) : _normalizedSpans(v, map, find)) {
      spans.add((a, b, i));
    }
  }
  if (spans.isEmpty) return null;
  spans.sort((a, b) => a.$1 != b.$1 ? a.$1 - b.$1 : (a.$2 != b.$2 ? b.$2 - a.$2 : a.$3 - b.$3));
  final out = StringBuffer();
  var last = 0;
  for (final (a, b, i) in spans) {
    if (a < last) continue; // يتداخل مع جزء استُبدل قبله
    out
      ..write(v.substring(last, a))
      ..write(changes[i].$2);
    last = b;
  }
  out.write(v.substring(last));
  return out.toString();
}

Iterable<(int, int)> _literal(String v, String find) sync* {
  if (find.isEmpty) return;
  for (var k = v.indexOf(find); k >= 0; k = v.indexOf(find, k + find.length)) {
    yield (k, k + find.length);
  }
}

/// كل حرف بعد التوحيد ويه مكانه بالنص الأصلي.
(String, List<int>) _normMap(String v) {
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
  return (norm.toString(), at);
}

Iterable<(int, int)> _normalizedSpans(String v, (String, List<int>) map, String find) sync* {
  final (hay, at) = map;
  final needle = normalizeText(find);
  if (needle.isEmpty) return;
  for (var k = hay.indexOf(needle); k >= 0; k = hay.indexOf(needle, k + needle.length)) {
    // نهاية المطابقة: بعد آخر حرف، وناخذ وياه التشكيل الي بعده
    final tail = at[k + needle.length - 1];
    var end = tail + ((v.codeUnitAt(tail) & 0xFC00) == 0xD800 ? 2 : 1); // رمز من وحدتين (إيموجي) لا يُقطع نصفين
    while (end < v.length && normalizeText(v[end]).isEmpty && v[end].trim().isNotEmpty) {
      end++;
    }
    yield (at[k], end);
  }
}
