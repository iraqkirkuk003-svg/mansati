/// مراجع الخلايا في المعادلات (A1، $B$2، Sheet!C3:D9): قراءة وإزاحة وإعادة ترقيم الصفوف.

String colLetters(int c) {
  var n = c + 1;
  final sb = StringBuffer();
  while (n > 0) {
    final r = (n - 1) % 26;
    sb.write(String.fromCharCode(65 + r));
    n = (n - 1) ~/ 26;
  }
  return sb.toString().split('').reversed.join();
}

int colIndex(String letters) {
  var n = 0;
  for (final ch in letters.toUpperCase().codeUnits) {
    n = n * 26 + (ch - 64);
  }
  return n - 1;
}

/// «B12» ← (11، 1). null إذا ليس مرجعاً.
(int, int)? parseA1(String ref) {
  final m = RegExp(r'^\$?([A-Za-z]{1,3})\$?(\d+)$').firstMatch(ref.trim());
  if (m == null) return null;
  return (int.parse(m[2]!) - 1, colIndex(m[1]!));
}

/// «A1:C3» ← (0، 0، 2، 2) بالترتيب (صف أول، عمود أول، صف أخير، عمود أخير).
(int, int, int, int)? parseRange(String ref) {
  final p = ref.trim().split(':');
  final a = parseA1(p.first);
  if (a == null) return null;
  final b = p.length > 1 ? parseA1(p[1]) : a;
  if (b == null) return null;
  return (a.$1 < b.$1 ? a.$1 : b.$1, a.$2 < b.$2 ? a.$2 : b.$2, a.$1 > b.$1 ? a.$1 : b.$1, a.$2 > b.$2 ? a.$2 : b.$2);
}

String a1(int r, int c) => '${colLetters(c)}${r + 1}';
String rangeRef(int r1, int c1, int r2, int c2) => r1 == r2 && c1 == c2 ? a1(r1, c1) : '${a1(r1, c1)}:${a1(r2, c2)}';

// مرجع: (ورقة!)؟ $؟عمود $؟صف (:$؟عمود $؟صف)؟ — لا يسبقه حرف أو رقم، ولا يتبعه حرف أو قوس (اسم دالة مثل LOG10).
final _ref = RegExp(
  r"(?<![A-Za-z0-9_.\u0600-\u06FF$])((?:'(?:[^']|'')+'|[A-Za-z_\u0600-\u06FF][A-Za-z0-9_.\u0600-\u06FF]*)!)?(\$?)([A-Za-z]{1,3})(\$?)(\d+)(?::(\$?)([A-Za-z]{1,3})(\$?)(\d+))?(?![A-Za-z0-9_(\u0600-\u06FF])",
);

/// يطبّق [fn] على كل مرجع خارج النصوص "..." في المعادلة.
String _mapRefs(String f, String Function(RegExpMatch m) fn) {
  final out = StringBuffer();
  var i = 0;
  while (i < f.length) {
    final q = f.indexOf('"', i);
    final end = q < 0 ? f.length : q;
    out.write(f.substring(i, end).replaceAllMapped(_ref, (m0) {
      final m = m0 as RegExpMatch;
      // أسماء مثل TAX2023 ليست مراجع: آخر عمود في إكسل XFD
      if (colIndex(m[3]!) > 16383 || (m[7] != null && colIndex(m[7]!) > 16383)) return m[0]!;
      return fn(m);
    }));
    if (q < 0) break;
    // نص بين علامتي تنصيص ("" داخلها = علامة)
    var k = q + 1;
    while (k < f.length) {
      if (f[k] == '"') {
        if (k + 1 < f.length && f[k + 1] == '"') {
          k += 2;
          continue;
        }
        break;
      }
      k++;
    }
    out.write(f.substring(q, k < f.length ? k + 1 : f.length));
    i = k + 1;
  }
  return out.toString();
}

/// إزاحة المراجع النسبية (بلا $) عند نسخ المعادلة [dr] صفاً و[dc] عموداً. ما يخرج عن الورقة يصير #REF!.
String shiftFormula(String f, int dr, int dc) {
  if (dr == 0 && dc == 0) return f;
  return _mapRefs(f, (m) {
    String part(String? absC, String col, String? absR, String row) {
      var c = colIndex(col), r = int.parse(row) - 1;
      if (absC != r'$') c += dc;
      if (absR != r'$') r += dr;
      if (c < 0 || r < 0) return '#REF!';
      return '${absC ?? ''}${colLetters(c)}${absR ?? ''}${r + 1}';
    }

    final a = part(m[2], m[3]!, m[4], m[5]!);
    if (a == '#REF!') return '#REF!';
    final sheet = m[1] ?? '';
    if (m[7] == null) return '$sheet$a';
    final b = part(m[6], m[7]!, m[8], m[9]!);
    return b == '#REF!' ? '#REF!' : '$sheet$a:$b';
  });
}

bool _sameSheet(String? prefix, String sheet) {
  if (prefix == null) return true;
  var n = prefix.substring(0, prefix.length - 1);
  if (n.startsWith("'")) n = n.substring(1, n.length - 1).replaceAll("''", "'");
  return n == sheet;
}

/// إعادة ترقيم الصفوف في المراجع التي تخص الورقة [sheet] (نسبية ومطلقة): [map] يرجع الصف الجديد أو null إذا حُذف.
/// النطاق يتقلص إلى ما بقي منه، ويصير #REF! إذا حُذف كله.
String remapRows(String f, int? Function(int) map, String sheet) => _mapRefs(f, (m) {
      if (!_sameSheet(m[1], sheet)) return m[0]!;
      final r1 = int.parse(m[5]!) - 1;
      if (m[7] == null) {
        final n = map(r1);
        return n == null ? '#REF!' : '${m[1] ?? ''}${m[2] ?? ''}${m[3]}${m[4] ?? ''}${n + 1}';
      }
      final r2 = int.parse(m[9]!) - 1;
      final lo = r1 < r2 ? r1 : r2, hi = r1 < r2 ? r2 : r1;
      int? first, last;
      for (var r = lo; r <= hi; r++) {
        final n = map(r);
        if (n == null) continue;
        first ??= n;
        last = n;
      }
      if (first == null) return '#REF!';
      return '${m[1] ?? ''}${m[2] ?? ''}${m[3]}${m[4] ?? ''}${first + 1}:${m[6] ?? ''}${m[7]}${m[8] ?? ''}${last! + 1}';
    });

/// مثل [remapRows] للأعمدة.
String remapCols(String f, int? Function(int) map, String sheet) => _mapRefs(f, (m) {
      if (!_sameSheet(m[1], sheet)) return m[0]!;
      final c1 = colIndex(m[3]!);
      if (m[7] == null) {
        final n = map(c1);
        return n == null ? '#REF!' : '${m[1] ?? ''}${m[2] ?? ''}${colLetters(n)}${m[4] ?? ''}${m[5]}';
      }
      final c2 = colIndex(m[7]!);
      final lo = c1 < c2 ? c1 : c2, hi = c1 < c2 ? c2 : c1;
      int? first, last;
      for (var c = lo; c <= hi; c++) {
        final n = map(c);
        if (n == null) continue;
        first ??= n;
        last = n;
      }
      if (first == null) return '#REF!';
      return '${m[1] ?? ''}${m[2] ?? ''}${colLetters(first)}${m[4] ?? ''}${m[5]}:${m[6] ?? ''}${colLetters(last!)}${m[8] ?? ''}${m[9]}';
    });

/// نطاق نصي (مثل «A1:C3 E5») بعد إعادة ترقيم الصفوف. null إذا حُذف كله.
String? remapSqref(String sqref, int? Function(int) rowMap, int? Function(int) colMap) {
  final out = <String>[];
  for (final p in sqref.split(' ').where((x) => x.isNotEmpty)) {
    final r = parseRange(p);
    if (r == null) continue;
    int? r1, r2, c1, c2;
    for (var x = r.$1; x <= r.$3; x++) {
      final n = rowMap(x);
      if (n == null) continue;
      r1 ??= n;
      r2 = n;
    }
    for (var x = r.$2; x <= r.$4; x++) {
      final n = colMap(x);
      if (n == null) continue;
      c1 ??= n;
      c2 = n;
    }
    if (r1 == null || c1 == null) continue;
    out.add(rangeRef(r1, c1, r2!, c2!));
  }
  return out.isEmpty ? null : out.join(' ');
}
