import 'dart:math' as math;

import 'package:xml/xml.dart';

import 'formula_engine.dart';
import 'xlsx_pkg.dart';

/// حساب معادلات ملف إكسل كاملاً: كل خلية تُحسب بعد الخلايا التي تعتمد عليها (مهما كان ترتيبها ومن أي ورقة).
/// معادلة فيها دالة غير مدعومة أو مرجع دائري تبقى قيمتها المحفوظة، ويحسبها إكسل عند الفتح.
class WorkbookCalc implements FxSource {
  WorkbookCalc(this.pkg, {Map<int, XSheet> live = const {}, DateTime? now})
      : now = now ?? DateTime.now(),
        _sheets = {...live},
        _index = {for (var i = 0; i < pkg.sheets.length; i++) pkg.sheets[i].name.toLowerCase(): i};

  final XlsxPkg pkg;
  @override
  final DateTime now;
  final Map<int, XSheet> _sheets;
  final Map<String, int> _index;
  final _vals = <(int, int, int), Object?>{};
  final _busy = <(int, int, int)>{};
  final _bounds = <int, (int, int)>{};
  int _depth = 0;

  /// خلايا بقيت على قيمتها المحفوظة (دالة غير مدعومة أو دائرية).
  final kept = <(int, int, int)>{};

  late final Map<String, String> _names = {
    for (final d in pkg.workbook.descendants.whereType<XmlElement>().where((e) => e.localName == 'definedName'))
      if (d.getAttribute('localSheetId') == null) (d.getAttribute('name') ?? '').toLowerCase(): d.innerText,
  };

  XSheet _sheet(int i) => _sheets[i] ??= pkg.sheet(i);
  int _idx(String? name) => _index[(name ?? '').toLowerCase()] ?? -1;

  @override
  bool hasSheet(String name) => _index.containsKey(name.toLowerCase());

  @override
  String? definedName(String name) => _names[name.toLowerCase()];

  @override
  (int, int) bounds(String? sheet) {
    final i = _idx(sheet);
    return i < 0 ? (-1, -1) : _bounds[i] ??= (_sheet(i).maxRow, _sheet(i).maxCol);
  }

  @override
  Object? cell(String? sheet, int r, int c) {
    final i = _idx(sheet);
    if (i < 0) return FxErr.ref;
    final x = _sheet(i).rows[r]?.cells[c];
    if (x == null) return null;
    if (x.formula == null) return stored(x);
    final k = (i, r, c);
    if (_vals.containsKey(k)) return _vals[k];
    if (_busy.contains(k)) throw _Cycle(k);
    if (_depth > 60) throw _Need(k);
    return _compute(k, x);
  }

  static Object? stored(XCell x) => switch (x.kind) {
        XKind.empty => null,
        XKind.num => x.text.isEmpty ? 0 : (int.tryParse(x.text) ?? double.tryParse(x.text) ?? 0),
        XKind.bool => x.text == '1' || x.text.toLowerCase() == 'true',
        XKind.err => FxErr(x.text),
        XKind.str => x.text,
      };

  Object? _compute((int, int, int) k, XCell x) {
    _busy.add(k);
    _depth++;
    try {
      final (i, r, c) = k;
      return _vals[k] = evalFormula(x.formula!, this, sheet: pkg.sheets[i].name, row: r, col: c, arrayMode: x.array != null);
    } on FxUnsupported {
      kept.add(k);
      return _vals[k] = stored(x);
    } on FxSyntax {
      kept.add(k);
      return _vals[k] = stored(x);
    } on _Cycle catch (e) {
      // كل خلايا الدائرة تبقى على قيمها، وما يعتمد عليها من خارجها يُحسب
      kept.add(k);
      _vals[k] = stored(x);
      if (e.k != k) rethrow;
      return _vals[k];
    } finally {
      _depth--;
      _busy.remove(k);
    }
  }

  /// قيمة خلية معادلة، بمكدّس خاص حتى سلسلة عشرات آلاف الخلايا المتتابعة لا تملأ مكدّس البرنامج.
  Object? value(int i, int r, int c) {
    final stack = <(int, int, int)>[(i, r, c)];
    while (true) {
      final k = stack.last;
      final x = _sheet(k.$1).rows[k.$2]?.cells[k.$3];
      if (x == null || x.formula == null) return x == null ? null : stored(x);
      Object? v;
      if (_vals.containsKey(k)) {
        v = _vals[k];
      } else {
        try {
          v = _compute(k, x);
        } on _Need catch (n) {
          final at = stack.indexOf(n.k);
          if (at >= 0) {
            for (final q in stack.sublist(at)) {
              kept.add(q);
              _vals[q] = stored(_sheet(q.$1).rows[q.$2]!.cells[q.$3]!);
            }
            continue;
          }
          stack.add(n.k);
          continue;
        }
      }
      stack.removeLast();
      if (stack.isEmpty) return v;
    }
  }

  /// يعيد حساب كل معادلات الورقة ويكتب قيمها في الخلايا. يرجع عدد ما تغيّر.
  int recalc(int i) {
    final s = _sheet(i);
    var changed = 0;
    for (final r in s.rows.keys.toList()..sort()) {
      final row = s.rows[r]!;
      for (final e in row.cells.entries.toList()) {
        final x = e.value;
        if (x.formula == null) continue;
        final a = x.array;
        if (a != null && (a.$1 > 1 || a.$2 > 1)) {
          changed += _array(i, r, e.key, x, a);
          continue;
        }
        final v = value(i, r, e.key);
        if (kept.contains((i, r, e.key))) continue;
        if (write(x, v)) changed++;
      }
    }
    return changed;
  }

  int _array(int i, int r, int c, XCell x, (int, int) size) {
    var n = 0;
    try {
      final v = evalArray(x.formula!, this, sheet: pkg.sheets[i].name, row: r, col: c);
      for (var y = 0; y < math.min(size.$1, 5000); y++) {
        for (var z = 0; z < math.min(size.$2, 500); z++) {
          final t = _sheet(i).rows[r + y]?.cells[c + z];
          if (t == null) continue;
          final q = v.get(v.rows == 1 ? 0 : y, v.cols == 1 ? 0 : z);
          if (write(t, (v.rows > 1 && y >= v.rows) || (v.cols > 1 && z >= v.cols) ? FxErr.na : q ?? 0)) n++;
        }
      }
    } on FxUnsupported {
      kept.add((i, r, c));
    } on FxSyntax {
      kept.add((i, r, c));
    } on _Need {
      kept.add((i, r, c));
    } on _Cycle {
      kept.add((i, r, c));
    }
    return n;
  }

  /// يكتب القيمة في الخلية. true إذا تغيّرت.
  static bool write(XCell x, Object? v) {
    final (k, t) = switch (v) {
      num() => (XKind.num, numText(v)),
      bool() => (XKind.bool, v ? '1' : '0'),
      FxErr() => (XKind.err, v.code),
      null => (XKind.num, '0'),
      _ => (XKind.str, '$v'),
    };
    if (x.kind == k && x.text == t) return false;
    x
      ..kind = k
      ..text = t;
    return true;
  }
}

class _Cycle implements Exception {
  const _Cycle(this.k);
  final (int, int, int) k;
}

class _Need implements Exception {
  const _Need(this.k);
  final (int, int, int) k;
}
