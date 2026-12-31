import 'dart:math' as math;

import 'formula_refs.dart' show colIndex, colLetters;
import 'number_format.dart';

/// محرك معادلات إكسل: يقرأ المعادلة ويحسبها بنفس قواعد إكسل (الأولويات، تحويل النص إلى رقم، الأخطاء، التواريخ)،
/// وفيه أكثر من 150 دالة. ما لا يعرفه يرمي [FxUnsupported] فتبقى القيمة المحفوظة كما هي ولا يُكتب رقم خاطئ أبداً.

/// خطأ إكسل (#DIV/0! وأخواته).
class FxErr {
  const FxErr(this.code);
  final String code;
  static const div = FxErr('#DIV/0!'), na = FxErr('#N/A'), name = FxErr('#NAME?'), num = FxErr('#NUM!'), ref = FxErr('#REF!'), value = FxErr('#VALUE!');
  @override
  bool operator ==(Object o) => o is FxErr && o.code == code;
  @override
  int get hashCode => code.hashCode;
  @override
  String toString() => code;
}

class FxUnsupported implements Exception {
  const FxUnsupported(this.what);
  final String what;
  @override
  String toString() => 'غير مدعوم: $what';
}

/// خطأ في كتابة المعادلة نفسها.
class FxSyntax implements Exception {
  const FxSyntax(this.message);
  final String message;
  @override
  String toString() => message;
}

/// نطاق قيم (صفوف × أعمدة)، ومكانه إن كان من خلايا.
class FxRange {
  FxRange(this.rows, this.cols, this.get, {this.ref});
  final int rows, cols;
  final Object? Function(int r, int c) get;
  final FxRef? ref;

  Iterable<Object?> get values sync* {
    for (var r = 0; r < rows; r++) {
      for (var c = 0; c < cols; c++) {
        yield get(r, c);
      }
    }
  }
}

class FxRef {
  const FxRef(this.sheet, this.r1, this.c1, this.r2, this.c2);
  final String? sheet;
  final int r1, c1, r2, c2;
}

/// مصدر الخلايا: القيمة المحسوبة (null فارغة، num، String، bool، FxErr).
abstract class FxSource {
  Object? cell(String? sheet, int r, int c);

  /// آخر صف وعمود فيهما بيانات (لنطاقات الأعمدة الكاملة A:A).
  (int, int) bounds(String? sheet);
  bool hasSheet(String name);

  /// نص الاسم المعرّف (Sheet1!$A$1:$A$9 أو قيمة)، أو null.
  String? definedName(String name);
  DateTime get now;
}

// ───────────────────────── الشجرة ─────────────────────────

sealed class _N {}

class _Lit extends _N {
  _Lit(this.v);
  final Object? v;
}

class _RefN extends _N {
  _RefN(this.sheet, this.r1, this.c1, this.r2, this.c2);
  final String? sheet;

  /// -1 = بلا حد (عمود أو صف كامل).
  final int r1, c1, r2, c2;
}

class _NameN extends _N {
  _NameN(this.name);
  final String name;
}

class _Bin extends _N {
  _Bin(this.op, this.a, this.b);
  final String op;
  final _N a, b;
}

class _Un extends _N {
  _Un(this.op, this.a);
  final String op;
  final _N a;
}

class _Call extends _N {
  _Call(this.fn, this.args);
  final String fn;
  final List<_N?> args;
}

class _Arr extends _N {
  _Arr(this.rows);
  final List<List<Object?>> rows;
}

final _cache = <String, _N>{};

_N _parse(String f) {
  final c = _cache[f];
  if (c != null) return c;
  if (_cache.length > 20000) _cache.clear();
  return _cache[f] = _Parser(f).run();
}

/// يتحقق من كتابة المعادلة (بلا =). يرجع null إذا صحيحة، أو وصف الخطأ.
String? formulaProblem(String f) {
  try {
    _parse(f);
    // دالة بلا قيم ليست من الدوال التي تعمل وحدها (مثل TODAY)
    for (final m in RegExp(r'([A-Za-z][A-Za-z0-9.]*)\(\s*\)').allMatches(f.replaceAll(RegExp('"[^"]*"'), ''))) {
      if (!const {'PI', 'NOW', 'TODAY', 'RAND', 'TRUE', 'FALSE', 'NA', 'ROW', 'COLUMN', 'SHEET', 'SHEETS'}.contains(m[1]!.toUpperCase())) return 'اكتب بين قوسي ${m[1]!.toUpperCase()} النطاق أو القيم';
    }
    return null;
  } on FxSyntax catch (e) {
    return e.message;
  }
}

class _Parser {
  _Parser(this.s);
  final String s;
  int i = 0;

  static final _cellRef = RegExp(r"\$?([A-Za-z]{1,3})\$?(\d{1,7})(?![A-Za-z0-9_(.\u0600-\u06FF])");
  static final _colRef = RegExp(r'\$?([A-Za-z]{1,3}):\$?([A-Za-z]{1,3})(?![A-Za-z0-9_(.])');
  static final _rowRef = RegExp(r'\$?(\d{1,7}):\$?(\d{1,7})(?![\d.])');
  static final _sheet = RegExp(r"(?:'((?:[^']|'')+)'|([A-Za-z_\u0600-\u06FF][A-Za-z0-9_.\u0600-\u06FF]*))!");
  static final _ident = RegExp(r'[A-Za-z_\\\u0600-\u06FF][A-Za-z0-9_.\\\u0600-\u06FF]*');
  static final _num = RegExp(r'(\d+\.?\d*|\.\d+)([eE][+-]?\d+)?');
  static final _errs = RegExp(r'#(DIV/0!|N/A|NAME\?|NULL!|NUM!|REF!|VALUE!)');

  Never _bad(String m) => throw FxSyntax(m);

  _N run() {
    final n = _cmp();
    _ws();
    if (i < s.length) _bad('رمز زائد «${s[i]}» في المعادلة');
    return n;
  }

  void _ws() {
    while (i < s.length && ' \n\r\t\u00A0'.contains(s[i])) {
      i++;
    }
  }

  bool _eat(String t) {
    _ws();
    if (!s.startsWith(t, i)) return false;
    i += t.length;
    return true;
  }

  _N _cmp() {
    var a = _concat();
    while (true) {
      _ws();
      final op = ['<=', '>=', '<>', '=', '<', '>'].where((o) => s.startsWith(o, i)).firstOrNull;
      if (op == null) return a;
      i += op.length;
      a = _Bin(op, a, _concat());
    }
  }

  _N _concat() {
    var a = _add();
    while (_eat('&')) {
      a = _Bin('&', a, _add());
    }
    return a;
  }

  _N _add() {
    var a = _mul();
    while (true) {
      if (_eat('+')) {
        a = _Bin('+', a, _mul());
      } else if (_eat('-')) {
        a = _Bin('-', a, _mul());
      } else {
        return a;
      }
    }
  }

  _N _mul() {
    var a = _pow();
    while (true) {
      if (_eat('*')) {
        a = _Bin('*', a, _pow());
      } else if (_eat('/')) {
        a = _Bin('/', a, _pow());
      } else {
        return a;
      }
    }
  }

  _N _pow() {
    var a = _unary();
    while (_eat('^')) {
      a = _Bin('^', a, _unary());
    }
    return a;
  }

  // السالب أقوى من الأس في إكسل: ‎-2^2 = 4
  _N _unary() {
    if (_eat('-')) return _Un('-', _unary());
    if (_eat('+')) return _unary();
    var a = _prim();
    while (_eat('%')) {
      a = _Un('%', a);
    }
    return a;
  }

  _N _prim() {
    _ws();
    if (i >= s.length) _bad('المعادلة ناقصة');
    final ch = s[i];
    if (ch == '(') {
      i++;
      final n = _cmp();
      if (!_eat(')')) _bad('قوس غير مغلق');
      return n;
    }
    if (ch == '"') {
      final b = StringBuffer();
      i++;
      while (true) {
        final q = s.indexOf('"', i);
        if (q < 0) _bad('نص بلا علامة إغلاق "');
        b.write(s.substring(i, q));
        i = q + 1;
        if (i < s.length && s[i] == '"') {
          b.write('"');
          i++;
          continue;
        }
        return _Lit('$b');
      }
    }
    if (ch == '{') return _array();
    if (ch == '#') {
      final m = _errs.matchAsPrefix(s, i);
      if (m == null) _bad('رمز غير معروف #');
      i = m.end;
      return _Lit(FxErr(m[0]!));
    }
    String? sheet;
    final sm = _sheet.matchAsPrefix(s, i);
    if (sm != null) {
      sheet = sm[1]?.replaceAll("''", "'") ?? sm[2];
      i = sm.end;
      if (s.startsWith('#REF!', i)) {
        i += 5;
        return _Lit(FxErr.ref);
      }
    }
    final cm = _colRef.matchAsPrefix(s, i);
    if (cm != null && colIndex(cm[1]!) < 16384 && colIndex(cm[2]!) < 16384) {
      i = cm.end;
      final a = colIndex(cm[1]!), b = colIndex(cm[2]!);
      return _RefN(sheet, -1, math.min(a, b), -1, math.max(a, b));
    }
    final rm = _rowRef.matchAsPrefix(s, i);
    if (rm != null) {
      i = rm.end;
      final a = int.parse(rm[1]!) - 1, b = int.parse(rm[2]!) - 1;
      return _RefN(sheet, math.min(a, b), -1, math.max(a, b), -1);
    }
    final c1 = _cellRef.matchAsPrefix(s, i);
    if (c1 != null && colIndex(c1[1]!) < 16384 && int.parse(c1[2]!) >= 1 && int.parse(c1[2]!) <= 1048576) {
      i = c1.end;
      final r = int.parse(c1[2]!) - 1, c = colIndex(c1[1]!);
      if (i < s.length && s[i] == ':') {
        final c2 = _cellRef.matchAsPrefix(s, i + 1);
        if (c2 != null) {
          i = c2.end;
          final rr = int.parse(c2[2]!) - 1, cc = colIndex(c2[1]!);
          return _RefN(sheet, math.min(r, rr), math.min(c, cc), math.max(r, rr), math.max(c, cc));
        }
      }
      return _RefN(sheet, r, c, r, c);
    }
    if (sheet != null) _bad('مرجع غير صحيح بعد اسم الورقة');
    final nm = _num.matchAsPrefix(s, i);
    if (nm != null) {
      i = nm.end;
      return _Lit(num.parse(nm[0]!.startsWith('.') ? '0${nm[0]}' : (nm[0]!.endsWith('.') ? '${nm[0]}0' : nm[0]!)));
    }
    final id = _ident.matchAsPrefix(s, i);
    if (id != null) {
      i = id.end;
      final name = id[0]!;
      if (i < s.length && s[i] == '(') {
        i++;
        return _Call(name.toUpperCase().replaceFirst(RegExp(r'^(_XLFN\.|_XLWS\.)+'), ''), _args());
      }
      if (name.toUpperCase() == 'TRUE') return _Lit(true);
      if (name.toUpperCase() == 'FALSE') return _Lit(false);
      return _NameN(name);
    }
    _bad('رمز غير متوقع «$ch»');
  }

  List<_N?> _args() {
    final out = <_N?>[];
    if (_eat(')')) return out;
    while (true) {
      _ws();
      if (i < s.length && (s[i] == ',' || s[i] == ';' || s[i] == ')')) {
        out.add(null);
      } else {
        out.add(_cmp());
      }
      if (_eat(',') || _eat(';')) {
        _ws();
        if (i < s.length && s[i] == ')') {
          out.add(null);
          i++;
          return out;
        }
        continue;
      }
      if (_eat(')')) return out;
      _bad(i >= s.length ? 'قوس الدالة غير مغلق' : 'رمز غير متوقع «${s[i]}» داخل الدالة');
    }
  }

  _N _array() {
    i++;
    final rows = <List<Object?>>[[]];
    while (true) {
      _ws();
      final neg = _eat('-');
      final p = _prim();
      if (p is! _Lit) _bad('ثابت غير صحيح داخل { }');
      rows.last.add(neg ? -(p.v as num) : p.v);
      if (_eat(',')) continue;
      if (_eat(';')) {
        rows.add([]);
        continue;
      }
      if (_eat('}')) break;
      _bad('مجموعة { غير مغلقة');
    }
    return _Arr(rows);
  }
}

// ───────────────────────── الحساب ─────────────────────────

/// خطأ ينتشر من داخل حساب دالة.
class _Thr implements Exception {
  const _Thr(this.e);
  final FxErr e;
}

/// يحسب معادلة (بلا =) موقعها [row]/[col] في الورقة [sheet]. النتيجة: num أو String أو bool أو FxErr (الفارغ = 0).
Object evalFormula(String f, FxSource src, {String? sheet, int row = 0, int col = 0, bool arrayMode = false}) {
  final ev = _Eval(src, sheet, row, col, arrayMode);
  try {
    var v = ev.eval(_parse(f));
    if (v is FxRange) v = ev.single(v);
    if (v is num && (v.isNaN || v.isInfinite)) return FxErr.num;
    return v ?? 0;
  } on _Thr catch (t) {
    return t.e;
  }
}

/// معادلة صفيف: كل القيم (نطاق أو قيمة واحدة كنطاق 1×1).
FxRange evalArray(String f, FxSource src, {String? sheet, int row = 0, int col = 0}) {
  final ev = _Eval(src, sheet, row, col, true);
  try {
    final v = ev.eval(_parse(f));
    return v is FxRange ? v : FxRange(1, 1, (_, __) => v);
  } on _Thr catch (t) {
    return FxRange(1, 1, (_, __) => t.e);
  }
}

final _epoch = DateTime.utc(1899, 12, 30);
DateTime serialToDate(num v) => _epoch.add(Duration(milliseconds: (v * 86400000).round()));
num dateToSerial(DateTime d) => DateTime.utc(d.year, d.month, d.day, d.hour, d.minute, d.second).difference(_epoch).inSeconds / 86400;
int _day(int y, int m, int d) => DateTime.utc(y, m, d).difference(_epoch).inDays;

String _west(String s) => s.replaceAllMapped(RegExp('[٠-٩٫]'), (m) => m[0] == '٫' ? '.' : '${m[0]!.codeUnitAt(0) - 0x660}');

/// نص يشبه رقماً أو تاريخاً أو نسبة ← رقم (مثل VALUE).
num? textToNumber(String s) {
  var t = _west(s.trim());
  if (t.isEmpty) return null;
  final n = num.tryParse(t);
  if (n != null) return n.isFinite ? n : null;
  if (RegExp(r'^[-+]?\d{1,3}(,\d{3})+(\.\d+)?$').hasMatch(t)) return num.parse(t.replaceAll(',', ''));
  if (t.endsWith('%')) {
    final p = num.tryParse(t.substring(0, t.length - 1).trim());
    return p == null ? null : p / 100;
  }
  num? time;
  final tm = RegExp(r'(?:^|\s)(\d{1,2}):(\d{2})(?::(\d{2}))?\s*(am|pm|AM|PM|ص|م)?$').firstMatch(t);
  if (tm != null) {
    var h = int.parse(tm[1]!);
    final pm = tm[4]?.toLowerCase();
    if ((pm == 'pm' || pm == 'م') && h < 12) h += 12;
    if ((pm == 'am' || pm == 'ص') && h == 12) h = 0;
    if (h > 23 || int.parse(tm[2]!) > 59) return null;
    time = (h * 3600 + int.parse(tm[2]!) * 60 + int.parse(tm[3] ?? '0')) / 86400;
    t = t.substring(0, tm.start).trim();
    if (t.isEmpty) return time;
  }
  int? y, m, d;
  var x = RegExp(r'^(\d{4})[-/.](\d{1,2})[-/.](\d{1,2})$').firstMatch(t);
  if (x != null) {
    (y, m, d) = (int.parse(x[1]!), int.parse(x[2]!), int.parse(x[3]!));
  } else {
    x = RegExp(r'^(\d{1,2})[-/.](\d{1,2})[-/.](\d{4})$').firstMatch(t);
    // يوم/شهر/سنة (المعتاد في العراق)
    if (x != null) (y, m, d) = (int.parse(x[3]!), int.parse(x[2]!), int.parse(x[1]!));
  }
  if (y == null) return null;
  final dt = DateTime.utc(y, m!, d!);
  if (dt.month != m || dt.day != d || y < 1900) return null;
  return _day(y, m, d) + (time ?? 0);
}

String fxText(Object? v) => switch (v) {
      null => '',
      bool() => v ? 'TRUE' : 'FALSE',
      num() => fxNumText(v),
      FxErr() => throw _Thr(v),
      _ => '$v',
    };

String fxNumText(num v) {
  if (v == v.roundToDouble() && v.abs() < 1e15) return v.toInt().toString();
  var s = v.toStringAsPrecision(15);
  if (s.contains('e')) {
    final p = s.split('e');
    final e = int.parse(p[1]);
    if (e > -10 && e < 21) return v.toStringAsFixed(math.max(0, 14 - e)).replaceFirst(RegExp(r'\.?0+$'), '');
    return '${p[0].replaceFirst(RegExp(r'\.?0+$'), '')}E${e < 0 ? '-' : '+'}${e.abs().toString().padLeft(2, '0')}';
  }
  if (s.contains('.')) s = s.replaceFirst(RegExp(r'\.?0+$'), '');
  return s;
}

class _Eval {
  _Eval(this.src, this.sheet, this.row, this.col, this.arr);
  final FxSource src;
  final String? sheet;
  final int row, col;
  final bool arr;
  int _depth = 0;

  Object? eval(_N n) {
    if (++_depth > 400) throw const FxUnsupported('معادلة عميقة جداً');
    try {
      switch (n) {
        case _Lit():
          return n.v;
        case _Arr():
          final cols = n.rows.map((r) => r.length).reduce(math.max);
          return FxRange(n.rows.length, cols, (r, c) => c < n.rows[r].length ? n.rows[r][c] : FxErr.na);
        case _RefN():
          return range(_abs(n));
        case _NameN():
          final d = src.definedName(n.name);
          if (d == null) return FxErr.name;
          return eval(_parse(d));
        case _Un():
          final v = eval(n.a);
          return _map1(v, (x) => n.op == '-' ? -toNum(x) : toNum(x) / 100);
        case _Bin():
          return _map2(eval(n.a), eval(n.b), (a, b) => _bin(n.op, a, b));
        case _Call():
          final f = _fns[n.fn];
          if (f == null) throw FxUnsupported(n.fn);
          return f(this, n.args);
      }
    } finally {
      _depth--;
    }
  }

  FxRef _abs(_RefN n) {
    if (n.sheet != null && !src.hasSheet(n.sheet!)) throw const _Thr(FxErr.ref);
    if (n.r1 >= 0 && n.c1 >= 0) return FxRef(n.sheet ?? sheet, n.r1, n.c1, n.r2, n.c2);
    final (mr, mc) = src.bounds(n.sheet ?? sheet);
    return FxRef(n.sheet ?? sheet, n.r1 < 0 ? 0 : n.r1, n.c1 < 0 ? 0 : n.c1, n.r2 < 0 ? math.max(mr, 0) : n.r2, n.c2 < 0 ? math.max(mc, 0) : n.c2);
  }

  FxRange range(FxRef r) => FxRange(r.r2 - r.r1 + 1, r.c2 - r.c1 + 1, (y, x) => src.cell(r.sheet, r.r1 + y, r.c1 + x), ref: r);

  /// نطاق في مكان قيمة واحدة: خلية واحدة، أو التقاطع مع صف/عمود المعادلة (مثل إكسل القديم)، أو أول قيمة للمصفوفات.
  Object? single(FxRange r) {
    if (r.rows == 1 && r.cols == 1) return r.get(0, 0);
    final f = r.ref;
    if (f == null || arr) return r.get(0, 0);
    if (r.cols == 1 && row >= f.r1 && row <= f.r2) return r.get(row - f.r1, 0);
    if (r.rows == 1 && col >= f.c1 && col <= f.c2) return r.get(0, col - f.c1);
    throw const _Thr(FxErr.value);
  }

  Object? scalar(_N? n) {
    if (n == null) return null;
    final v = eval(n);
    return v is FxRange ? single(v) : v;
  }

  static num toNum(Object? v) => switch (v) {
        null => 0,
        num() => v,
        bool() => v ? 1 : 0,
        FxErr() => throw _Thr(v),
        String() => textToNumber(v) ?? (throw const _Thr(FxErr.value)),
        _ => throw const _Thr(FxErr.value),
      };

  static bool toBool(Object? v) => switch (v) {
        null => false,
        bool() => v,
        num() => v != 0,
        FxErr() => throw _Thr(v),
        String() => switch (v.toUpperCase()) { 'TRUE' => true, 'FALSE' => false, _ => throw const _Thr(FxErr.value) },
        _ => throw const _Thr(FxErr.value),
      };

  num numArg(_N? n, [num or = 0]) => n == null ? or : toNum(scalar(n));
  String textArg(_N? n, [String or = '']) => n == null ? or : fxText(scalar(n));
  bool boolArg(_N? n, [bool or = false]) => n == null ? or : toBool(scalar(n));

  Object? _map1(Object? a, Object? Function(Object?) f) {
    if (a is! FxRange) return f(a);
    if (a.rows == 1 && a.cols == 1) return f(a.get(0, 0));
    return FxRange(a.rows, a.cols, (r, c) => _try(() => f(a.get(r, c))));
  }

  Object? _map2(Object? a, Object? b, Object? Function(Object?, Object?) f) {
    Object? one(Object? v) => v is FxRange && v.rows == 1 && v.cols == 1 ? v.get(0, 0) : v;
    a = one(a);
    b = one(b);
    if (a is! FxRange && b is! FxRange) return f(a, b);
    // خارج المصفوفات: تقاطع مع صف المعادلة، وداخل SUMPRODUCT وغيرها نطاق كامل
    final x = a, y = b;
    final rows = math.max(x is FxRange ? x.rows : 1, y is FxRange ? y.rows : 1), cols = math.max(x is FxRange ? x.cols : 1, y is FxRange ? y.cols : 1);
    Object? at(Object? v, int r, int c) {
      if (v is! FxRange) return v;
      final rr = v.rows == 1 ? 0 : r, cc = v.cols == 1 ? 0 : c;
      return rr < v.rows && cc < v.cols ? v.get(rr, cc) : FxErr.na;
    }

    return FxRange(rows, cols, (r, c) => _try(() => f(at(x, r, c), at(y, r, c))), ref: _resRef(x, y, rows, cols));
  }

  /// مكان نتيجة عملية على نطاقات (للتقاطع عند قيمة واحدة).
  static FxRef? _resRef(Object? a, Object? b, int rows, int cols) {
    for (final v in [a, b]) {
      if (v is FxRange && v.ref != null && v.rows == rows && v.cols == cols) return v.ref;
    }
    return null;
  }

  static Object? _try(Object? Function() f) {
    try {
      return f();
    } on _Thr catch (t) {
      return t.e;
    }
  }

  static Object? _bin(String op, Object? a, Object? b) {
    if (a is FxErr) throw _Thr(a);
    if (b is FxErr) throw _Thr(b);
    switch (op) {
      case '&':
        return fxText(a) + fxText(b);
      case '+':
        return _clean(toNum(a) + toNum(b), toNum(a), toNum(b));
      case '-':
        return _clean(toNum(a) - toNum(b), toNum(a), toNum(b));
      case '*':
        return toNum(a) * toNum(b);
      case '/':
        final d = toNum(b);
        if (d == 0) throw const _Thr(FxErr.div);
        return toNum(a) / d;
      case '^':
        return _pow(toNum(a), toNum(b));
    }
    final k = compare(a, b);
    return switch (op) { '=' => k == 0, '<>' => k != 0, '<' => k < 0, '>' => k > 0, '<=' => k <= 0, _ => k >= 0 };
  }

  /// فرق شبه صفري ناتج عن الكسور الثنائية يُعد صفراً (كما يفعل إكسل: ‎=1.1-1-0.1).
  static num _clean(num v, num a, num b) => v != 0 && v.abs() < math.max(a.abs(), b.abs()) * 1e-15 * 4 ? 0 : v;

  static num _pow(num a, num b) {
    if (a == 0 && b == 0) throw const _Thr(FxErr.num);
    if (a == 0 && b < 0) throw const _Thr(FxErr.div);
    final v = math.pow(a.toDouble(), b.toDouble());
    if (v.isNaN || v.isInfinite) throw const _Thr(FxErr.num);
    return v;
  }

  /// ترتيب إكسل: الأرقام < النصوص < المنطقي، والنص بلا حالة أحرف. الفارغ يساوي 0 أو "" أو FALSE.
  static int compare(Object? a, Object? b) {
    if (a is FxErr) throw _Thr(a);
    if (b is FxErr) throw _Thr(b);
    a ??= b is String ? '' : (b is bool ? false : 0);
    b ??= a is String ? '' : (a is bool ? false : 0);
    int rank(Object? v) => v is num ? 0 : (v is String ? 1 : 2);
    final x = rank(a), y = rank(b);
    if (x != y) return x - y;
    if (a is num) {
      final d = a - (b as num);
      if (d != 0 && d.abs() <= math.max(a.abs(), b.abs()) * 1e-15) return 0;
      return d < 0 ? -1 : (d > 0 ? 1 : 0);
    }
    if (a is String) return a.toLowerCase().compareTo((b as String).toLowerCase()).sign;
    return (a == true ? 1 : 0) - (b == true ? 1 : 0);
  }

  // ───── أدوات الدوال ─────

  /// أرقام المعاملات كما تحسبها SUM: من الخلايا الأرقام فقط، ومن الكتابة المباشرة يُحوَّل النص والمنطقي.
  Iterable<num> nums(List<_N?> args) sync* {
    for (final a in args) {
      if (a == null) {
        yield 0;
        continue;
      }
      final v = eval(a);
      if (v is FxRange) {
        for (final x in v.values) {
          if (x is FxErr) throw _Thr(x);
          if (x is num) yield x;
        }
      } else {
        yield toNum(v);
      }
    }
  }

  Iterable<Object?> all(List<_N?> args) sync* {
    for (final a in args) {
      final v = a == null ? null : eval(a);
      if (v is FxRange) {
        yield* v.values;
      } else {
        yield v;
      }
    }
  }

  FxRange rng(_N? n) {
    if (n == null) throw const _Thr(FxErr.value);
    final v = eval(n);
    if (v is FxRange) return v;
    if (v is FxErr) throw _Thr(v);
    return FxRange(1, 1, (_, __) => v);
  }

  /// شرط COUNTIF: ‎">5"، "<>x"، "أ*"، أو قيمة.
  bool Function(Object?) criterion(Object? c) {
    if (c is FxErr) return (v) => v == c;
    if (c is! String) {
      final n = c ?? 0;
      return (v) => v != null && (v is String ? (n is num && textToNumber(v) == n) : v.runtimeType == n.runtimeType || (v is num && n is num) ? !(v is FxErr) && compare(v, n) == 0 : false);
    }
    final m = RegExp(r'^(<=|>=|<>|=|<|>)').firstMatch(c);
    final op = m?[1] ?? '';
    final rest = c.substring(op.length);
    final Object? val = rest.toUpperCase() == 'TRUE' ? true : (rest.toUpperCase() == 'FALSE' ? false : (textToNumber(rest) ?? rest));
    if (op == '<' || op == '>' || op == '<=' || op == '>=') {
      return (v) {
        if (v == null || v is FxErr) return false;
        if (val is num ? v is! num : v.runtimeType != val.runtimeType) return false;
        final k = compare(v, val);
        return switch (op) { '<' => k < 0, '>' => k > 0, '<=' => k <= 0, _ => k >= 0 };
      };
    }
    bool eq(Object? v) {
      if (rest.isEmpty) return op == '=' ? v == null : (v == null || v == '');
      if (v is FxErr) return v.code == rest;
      if (val is String) return v is String && wild(val).hasMatch(v);
      if (v is String) return val is num && textToNumber(v) == val;
      return v != null && (val is bool ? v is bool : v is num) && compare(v, val) == 0;
    }

    if (op == '<>') return (v) => !eq(v);
    return eq;
  }

  static RegExp wild(String p, {bool part = false}) {
    final b = StringBuffer(part ? '' : '^');
    for (var i = 0; i < p.length; i++) {
      final ch = p[i];
      if (ch == '~' && i + 1 < p.length && '*?~'.contains(p[i + 1])) {
        b.write(RegExp.escape(p[++i]));
      } else if (ch == '*') {
        b.write('.*');
      } else if (ch == '?') {
        b.write('.');
      } else {
        b.write(RegExp.escape(ch));
      }
    }
    if (!part) b.write(r'$');
    return RegExp('$b', caseSensitive: false, dotAll: true);
  }

  /// مواضع تحقق كل الشروط (نطاق، شرط، نطاق، شرط…).
  Iterable<(int, int)> where(List<_N?> a) sync* {
    if (a.isEmpty || a.length.isOdd) throw const _Thr(FxErr.value);
    final rs = [for (var i = 0; i < a.length; i += 2) rng(a[i])];
    final cs = [for (var i = 1; i < a.length; i += 2) criterion(scalar(a[i]))];
    final (h, w) = (rs.first.rows, rs.first.cols);
    if (rs.any((r) => r.rows != h || r.cols != w)) throw const _Thr(FxErr.value);
    for (var r = 0; r < h; r++) {
      for (var c = 0; c < w; c++) {
        var ok = true;
        for (var i = 0; i < rs.length && ok; i++) {
          ok = cs[i](rs[i].get(r, c));
        }
        if (ok) yield (r, c);
      }
    }
  }

  Iterable<num> numsAt(FxRange r, Iterable<(int, int)> at) sync* {
    for (final (y, x) in at) {
      Object? v;
      if (y < r.rows && x < r.cols) {
        v = r.get(y, x);
      } else if (r.ref case final f?) {
        v = src.cell(f.sheet, f.r1 + y, f.c1 + x); // نطاق الجمع أصغر: يمتد من بدايته
      }
      if (v is FxErr) throw _Thr(v);
      if (v is num) yield v;
    }
  }
}

Never _throw(FxErr e) => throw _Thr(e);

typedef _Fn = Object? Function(_Eval e, List<_N?> a);

_N? _at(List<_N?> a, int i) => i < a.length ? a[i] : null;
void _need(List<_N?> a, int min, [int? max]) {
  if (a.length < min || (max != null && a.length > max)) throw const FxUnsupported('عدد المعاملات');
}

num _roundTo(num v, int d) {
  if (d > 15) return v;
  final p = math.pow(10, d.abs());
  // تصحيح التمثيل الثنائي: 2.675 ← 2.68 مثل إكسل
  num half(num x) {
    final a = x.abs();
    final r = double.parse(a.toStringAsPrecision(15));
    final f = r.floorToDouble();
    return (r - f >= 0.5 ? f + 1 : f) * (x < 0 ? -1 : 1);
  }

  return d >= 0 ? half(v * p) / p : half(v / p) * p;
}

num _cut(num v, int d, bool up) {
  final p = math.pow(10, d.abs());
  final x = double.parse((d >= 0 ? v.abs() * p : v.abs() / p).toStringAsPrecision(15));
  final r = up ? x.ceilToDouble() : x.floorToDouble();
  return (d >= 0 ? r / p : r * p) * (v < 0 ? -1 : 1);
}

DateTime _date(num v) {
  if (v < 0 || v >= 2958466) _throw(FxErr.num);
  return serialToDate(v);
}

num _mean(List<num> v) => v.isEmpty ? _throw(FxErr.div) : v.reduce((a, b) => a + b) / v.length;

num _var(List<num> v, bool sample) {
  if (v.length < (sample ? 2 : 1)) _throw(FxErr.div);
  final m = _mean(v);
  return v.fold<num>(0, (a, x) => a + (x - m) * (x - m)) / (sample ? v.length - 1 : v.length);
}

num _percentile(List<num> v, num k) {
  if (v.isEmpty || k < 0 || k > 1) _throw(FxErr.num);
  v.sort();
  final p = k * (v.length - 1), i = p.floor();
  return i + 1 < v.length ? v[i] + (p - i) * (v[i + 1] - v[i]) : v[i];
}

/// موضع القيمة في متجه: [mode] 0 مطابقة، 1 أكبر قيمة ≤، -1 أصغر قيمة ≥.
int _match(_Eval e, Object? want, int n, Object? Function(int) at, int mode, {bool wildcard = true}) {
  if (want is FxErr) throw _Thr(want);
  if (mode == 0) {
    final w = want ?? 0;
    final re = wildcard && w is String && RegExp(r'[*?~]').hasMatch(w) ? _Eval.wild(w) : null;
    for (var i = 0; i < n; i++) {
      final v = at(i);
      if (v == null || v is FxErr) continue;
      if (re != null ? v is String && re.hasMatch(v) : (v is num) == (w is num) && (v is bool) == (w is bool) && _Eval.compare(v, w) == 0) return i;
    }
    return -1;
  }
  // مرتّب: بحث ثنائي مثل إكسل (القيم من نفس النوع فقط)
  final w = want ?? 0;
  bool same(Object? v) => v != null && v is! FxErr && (v is num) == (w is num) && (v is bool) == (w is bool);
  var lo = 0, hi = n - 1, ans = -1;
  while (lo <= hi) {
    var m = (lo + hi) >> 1;
    final m0 = m;
    while (m >= lo && !same(at(m))) {
      m--;
    }
    if (m < lo) {
      lo = m0 + 1;
      continue;
    }
    final k = _Eval.compare(at(m), w);
    if (mode > 0 ? k <= 0 : k >= 0) {
      ans = m;
      lo = m0 + 1;
    } else {
      hi = m - 1;
    }
  }
  return ans;
}

Object? _cellOf(FxRange r, int y, int x) {
  if (y < 0 || x < 0 || y >= r.rows || x >= r.cols) _throw(FxErr.ref);
  return r.get(y, x) ?? 0;
}

num _workday(_Eval e, List<_N?> a) {
  var d = e.numArg(a[0]).floor();
  var n = e.numArg(a[1]).truncate();
  final off = _at(a, 2) == null ? <int>{} : {for (final v in e.rng(a[2]).values) if (v is num) v.floor()};
  final step = n < 0 ? -1 : 1;
  while (n != 0) {
    d += step;
    final wd = d % 7; // 0 السبت، 1 الأحد
    if (wd == 0 || wd == 1 || off.contains(d)) continue;
    n -= step;
  }
  return d;
}

num _networkdays(_Eval e, List<_N?> a) {
  var s = e.numArg(a[0]).floor(), t = e.numArg(a[1]).floor();
  final sign = t < s ? -1 : 1;
  if (sign < 0) (s, t) = (t, s);
  final off = _at(a, 2) == null ? <int>{} : {for (final v in e.rng(a[2]).values) if (v is num) v.floor()};
  var n = 0;
  for (var d = s; d <= t; d++) {
    final wd = d % 7;
    if (wd != 0 && wd != 1 && !off.contains(d)) n++;
  }
  return n * sign;
}

int _addMonths(num start, int m, {bool end = false}) {
  final d = _date(start.floor());
  final t = DateTime.utc(d.year, d.month + m + (end ? 1 : 0), end ? 0 : 1);
  if (end) return t.difference(_epoch).inDays;
  final last = DateTime.utc(t.year, t.month + 1, 0).day;
  return _day(t.year, t.month, math.min(d.day, last));
}

num _datedif(num a, num b, String u) {
  if (b < a) _throw(FxErr.num);
  final x = _date(a.floor()), y = _date(b.floor());
  final months = (y.year - x.year) * 12 + y.month - x.month - (y.day < x.day ? 1 : 0);
  switch (u.toUpperCase()) {
    case 'D':
      return b.floor() - a.floor();
    case 'M':
      return months;
    case 'Y':
      return months ~/ 12;
    case 'YM':
      return months % 12;
    case 'MD':
      return y.day >= x.day ? y.day - x.day : DateTime.utc(y.year, y.month, 0).day - x.day + y.day;
    case 'YD':
      var s = DateTime.utc(y.year, x.month, x.day);
      if (s.isAfter(y)) s = DateTime.utc(y.year - 1, x.month, x.day);
      return y.difference(s).inDays;
  }
  _throw(FxErr.num);
}

num _pmt(num rate, num n, num pv, num fv, num type) {
  if (n == 0) _throw(FxErr.num);
  if (rate == 0) return -(pv + fv) / n;
  final p = math.pow(1 + rate, n);
  return -(pv * p + fv) * rate / ((1 + rate * type) * (p - 1));
}

num _fv(num rate, num n, num pmt, num pv, num type) {
  if (rate == 0) return -(pv + pmt * n);
  final p = math.pow(1 + rate, n);
  return -(pv * p + pmt * (1 + rate * type) * (p - 1) / rate);
}

num _solve(num Function(double) f, double guess) {
  // نيوتن، وإذا تباعد فالتنصيف
  var x = guess;
  for (var i = 0; i < 60; i++) {
    final y = f(x), d = (f(x + 1e-6) - y) / 1e-6;
    if (d == 0 || y.isNaN) break;
    final nx = x - y / d;
    if ((nx - x).abs() < 1e-11) return nx;
    x = nx <= -1 ? (x - 1) / 2 : nx;
  }
  var lo = -0.9999, hi = 10.0;
  var a = f(lo), b = f(hi);
  if (a.isNaN || b.isNaN || a.sign == b.sign) _throw(FxErr.num);
  for (var i = 0; i < 300; i++) {
    final m = (lo + hi) / 2, y = f(m);
    if (y.abs() < 1e-12) return m;
    if (y.sign == a.sign) {
      lo = m;
      a = y;
    } else {
      hi = m;
    }
  }
  return (lo + hi) / 2;
}

num _agg(int code, List<num> v) => switch (code % 100) {
      1 => _mean(v),
      2 => v.length,
      4 => v.isEmpty ? 0 : v.reduce(math.max),
      5 => v.isEmpty ? 0 : v.reduce(math.min),
      6 => v.isEmpty ? 0 : v.reduce((a, b) => a * b),
      7 => math.sqrt(_var(v, true)),
      8 => math.sqrt(_var(v, false)),
      9 => v.fold<num>(0, (a, b) => a + b),
      10 => _var(v, true),
      11 => _var(v, false),
      _ => throw const FxUnsupported('SUBTOTAL'),
    };

num _sum(Iterable<num> v) {
  // جمع كاهان: مجموع آلاف الكسور يبقى دقيقاً (0.1 × 10 = 1)
  num s = 0, c = 0;
  for (final x in v) {
    if (x is int && s is int) {
      s += x;
      continue;
    }
    final y = x - c, t = s + y;
    c = (t - s) - y;
    s = t;
  }
  return s;
}

int _gcd(int a, int b) => b == 0 ? a : _gcd(b, a % b);

/// أسماء الدوال التي يحسبها المحرك.
Set<String> get knownFunctions => _fns.keys.toSet();

final Map<String, _Fn> _fns = {
  // ── رياضيات ──
  'SUM': (e, a) => _sum(e.nums(a)),
  'AVERAGE': (e, a) => _mean(e.nums(a).toList()),
  'AVERAGEA': (e, a) => _mean([for (final v in e.all(a)) if (v != null) v is String ? 0 : _Eval.toNum(v)]),
  'MIN': (e, a) => e.nums(a).fold<num?>(null, (m, v) => m == null || v < m ? v : m) ?? 0,
  'MAX': (e, a) => e.nums(a).fold<num?>(null, (m, v) => m == null || v > m ? v : m) ?? 0,
  'PRODUCT': (e, a) {
    final v = e.nums(a).toList();
    return v.isEmpty ? 0 : v.reduce((x, y) => x * y);
  },
  'COUNT': (e, a) {
    var n = 0;
    for (final x in a) {
      final v = x == null ? 0 : e.eval(x);
      if (v is FxRange) {
        n += v.values.whereType<num>().length;
      } else if (v is num || v is bool || (v is String && textToNumber(v) != null)) {
        n++;
      }
    }
    return n;
  },
  'COUNTA': (e, a) => e.all(a).where((v) => v != null).length,
  'COUNTBLANK': (e, a) => e.rng(a[0]).values.where((v) => v == null || v == '').length,
  'SUMIF': (e, a) {
    _need(a, 2, 3);
    return _sum(e.numsAt(a.length > 2 && a[2] != null ? e.rng(a[2]) : e.rng(a[0]), e.where(a.sublist(0, 2))));
  },
  'SUMIFS': (e, a) => _sum(e.numsAt(e.rng(a[0]), e.where(a.sublist(1)))),
  'COUNTIF': (e, a) => e.where(a).length,
  'COUNTIFS': (e, a) => e.where(a).length,
  'AVERAGEIF': (e, a) => _mean(e.numsAt(a.length > 2 && a[2] != null ? e.rng(a[2]) : e.rng(a[0]), e.where(a.sublist(0, 2))).toList()),
  'AVERAGEIFS': (e, a) => _mean(e.numsAt(e.rng(a[0]), e.where(a.sublist(1))).toList()),
  'MINIFS': (e, a) => e.numsAt(e.rng(a[0]), e.where(a.sublist(1))).fold<num?>(null, (m, v) => m == null || v < m ? v : m) ?? 0,
  'MAXIFS': (e, a) => e.numsAt(e.rng(a[0]), e.where(a.sublist(1))).fold<num?>(null, (m, v) => m == null || v > m ? v : m) ?? 0,
  'SUMPRODUCT': (e, a) {
    final rs = [for (final x in a) e.rng(x)];
    if (rs.any((r) => r.rows != rs.first.rows || r.cols != rs.first.cols)) _throw(FxErr.value);
    num s = 0;
    for (var r = 0; r < rs.first.rows; r++) {
      for (var c = 0; c < rs.first.cols; c++) {
        num p = 1;
        for (final x in rs) {
          final v = x.get(r, c);
          if (v is FxErr) _throw(v);
          p *= v is num ? v : 0;
        }
        s += p;
      }
    }
    return s;
  },
  'SUMSQ': (e, a) => _sum(e.nums(a).map((v) => v * v)),
  'SUBTOTAL': (e, a) {
    final code = e.numArg(a[0]).toInt();
    if (code % 100 == 3) return e.all(a.sublist(1)).where((v) => v != null).length;
    return _agg(code, e.nums(a.sublist(1)).toList());
  },
  'ROUND': (e, a) => _roundTo(e.numArg(a[0]), e.numArg(_at(a, 1)).truncate()),
  'ROUNDUP': (e, a) => _cut(e.numArg(a[0]), e.numArg(_at(a, 1)).truncate(), true),
  'ROUNDDOWN': (e, a) => _cut(e.numArg(a[0]), e.numArg(_at(a, 1)).truncate(), false),
  'TRUNC': (e, a) => _cut(e.numArg(a[0]), e.numArg(_at(a, 1)).truncate(), false),
  'INT': (e, a) => double.parse(e.numArg(a[0]).toStringAsPrecision(15)).floorToDouble(),
  'MROUND': (e, a) {
    final v = e.numArg(a[0]), m = e.numArg(a[1]);
    if (m == 0) return 0;
    if (v.sign * m.sign < 0) _throw(FxErr.num);
    return _roundTo(v / m, 0) * m;
  },
  'CEILING': (e, a) {
    final v = e.numArg(a[0]), m = e.numArg(_at(a, 1), 1);
    if (m == 0) return 0;
    if (v > 0 && m < 0) _throw(FxErr.num);
    return double.parse((v / m).toStringAsPrecision(15)).ceilToDouble() * m;
  },
  'CEILING.MATH': (e, a) {
    final v = e.numArg(a[0]), m = e.numArg(_at(a, 1), 1).abs();
    return m == 0 ? 0 : double.parse((v / m).toStringAsPrecision(15)).ceilToDouble() * m;
  },
  'FLOOR': (e, a) {
    final v = e.numArg(a[0]), m = e.numArg(_at(a, 1), 1);
    if (m == 0) _throw(FxErr.div);
    if (v > 0 && m < 0) _throw(FxErr.num);
    return double.parse((v / m).toStringAsPrecision(15)).floorToDouble() * m;
  },
  'FLOOR.MATH': (e, a) {
    final v = e.numArg(a[0]), m = e.numArg(_at(a, 1), 1).abs();
    return m == 0 ? 0 : double.parse((v / m).toStringAsPrecision(15)).floorToDouble() * m;
  },
  'MOD': (e, a) {
    final x = e.numArg(a[0]), y = e.numArg(a[1]);
    if (y == 0) _throw(FxErr.div);
    return x is int && y is int ? x - y * (x / y).floor() : x - y * (x / y).floorToDouble();
  },
  'QUOTIENT': (e, a) {
    final y = e.numArg(a[1]);
    if (y == 0) _throw(FxErr.div);
    return (e.numArg(a[0]) / y).truncate();
  },
  'ABS': (e, a) => e.numArg(a[0]).abs(),
  'SIGN': (e, a) => e.numArg(a[0]).sign,
  'SQRT': (e, a) {
    final v = e.numArg(a[0]);
    if (v < 0) _throw(FxErr.num);
    return math.sqrt(v);
  },
  'POWER': (e, a) => _Eval._pow(e.numArg(a[0]), e.numArg(a[1])),
  'EXP': (e, a) => math.exp(e.numArg(a[0])),
  'LN': (e, a) {
    final v = e.numArg(a[0]);
    if (v <= 0) _throw(FxErr.num);
    return math.log(v);
  },
  'LOG': (e, a) {
    final v = e.numArg(a[0]), b = e.numArg(_at(a, 1), 10);
    if (v <= 0 || b <= 0) _throw(FxErr.num);
    if (b == 1) _throw(FxErr.div);
    return b == 10 ? math.log(v) / math.ln10 : math.log(v) / math.log(b);
  },
  'LOG10': (e, a) {
    final v = e.numArg(a[0]);
    if (v <= 0) _throw(FxErr.num);
    return math.log(v) / math.ln10;
  },
  'PI': (e, a) => math.pi,
  'SIN': (e, a) => math.sin(e.numArg(a[0])),
  'COS': (e, a) => math.cos(e.numArg(a[0])),
  'TAN': (e, a) => math.tan(e.numArg(a[0])),
  'ASIN': (e, a) => math.asin(e.numArg(a[0])),
  'ACOS': (e, a) => math.acos(e.numArg(a[0])),
  'ATAN': (e, a) => math.atan(e.numArg(a[0])),
  'ATAN2': (e, a) => math.atan2(e.numArg(a[1]), e.numArg(a[0])),
  'RADIANS': (e, a) => e.numArg(a[0]) * math.pi / 180,
  'DEGREES': (e, a) => e.numArg(a[0]) * 180 / math.pi,
  'FACT': (e, a) {
    final n = e.numArg(a[0]).floor();
    if (n < 0 || n > 170) _throw(FxErr.num);
    var v = 1.0;
    for (var i = 2; i <= n; i++) {
      v *= i;
    }
    return v;
  },
  'COMBIN': (e, a) {
    final n = e.numArg(a[0]).floor(), k = e.numArg(a[1]).floor();
    if (n < 0 || k < 0 || k > n) _throw(FxErr.num);
    var v = 1.0;
    for (var i = 1; i <= math.min(k, n - k); i++) {
      v = v * (n - i + 1) / i;
    }
    return v.roundToDouble();
  },
  'PERMUT': (e, a) {
    final n = e.numArg(a[0]).floor(), k = e.numArg(a[1]).floor();
    if (n < 0 || k < 0 || k > n) _throw(FxErr.num);
    var v = 1.0;
    for (var i = 0; i < k; i++) {
      v *= n - i;
    }
    return v;
  },
  'GCD': (e, a) => e.nums(a).fold<int>(0, (x, y) => y < 0 ? _throw(FxErr.num) : _gcd(x, y.floor())),
  'LCM': (e, a) => e.nums(a).fold<int>(1, (x, y) {
        final n = y.floor();
        if (n < 0) _throw(FxErr.num);
        return n == 0 ? 0 : x ~/ _gcd(x, n) * n;
      }),
  'EVEN': (e, a) {
    final v = e.numArg(a[0]);
    return (v.abs() / 2).ceil() * 2 * (v < 0 ? -1 : 1);
  },
  'ODD': (e, a) {
    final v = e.numArg(a[0]);
    return v == 0 ? 1 : (((v.abs() + 1) / 2).ceil() * 2 - 1) * (v < 0 ? -1 : 1);
  },

  // ── منطقية ──
  'IF': (e, a) {
    _need(a, 1, 3);
    final c = _Eval.toBool(e.scalar(a[0]));
    if (c) return a.length < 2 ? true : (a[1] == null ? 0 : e.eval(a[1]!));
    return a.length < 3 ? false : (a[2] == null ? 0 : e.eval(a[2]!));
  },
  'IFS': (e, a) {
    for (var i = 0; i + 1 < a.length; i += 2) {
      if (e.boolArg(a[i])) return e.scalar(a[i + 1]);
    }
    _throw(FxErr.na);
  },
  'IFERROR': (e, a) {
    final v = _Eval._try(() => e.scalar(a[0]));
    return v is FxErr || (v is num && !v.isFinite) ? e.scalar(_at(a, 1)) ?? '' : v;
  },
  'IFNA': (e, a) {
    final v = _Eval._try(() => e.scalar(a[0]));
    return v == FxErr.na ? e.scalar(_at(a, 1)) ?? '' : v;
  },
  'AND': (e, a) => _logic(e, a, (v) => v.every((x) => x)),
  'OR': (e, a) => _logic(e, a, (v) => v.any((x) => x)),
  'XOR': (e, a) => _logic(e, a, (v) => v.where((x) => x).length.isOdd),
  'NOT': (e, a) => !e.boolArg(a[0]),
  'TRUE': (e, a) => true,
  'FALSE': (e, a) => false,
  'SWITCH': (e, a) {
    final v = e.scalar(a[0]);
    var i = 1;
    for (; i + 1 < a.length; i += 2) {
      final k = e.scalar(a[i]);
      if ((k is String) == (v is String) && _Eval.compare(v, k) == 0) return e.scalar(a[i + 1]);
    }
    return i < a.length ? e.scalar(a[i]) : _throw(FxErr.na);
  },
  'CHOOSE': (e, a) {
    final i = e.numArg(a[0]).truncate();
    if (i < 1 || i >= a.length) _throw(FxErr.value);
    return a[i] == null ? 0 : e.eval(a[i]!);
  },

  // ── بحث ومراجع ──
  'VLOOKUP': (e, a) {
    _need(a, 3, 4);
    final r = e.rng(a[1]), k = e.numArg(a[2]).truncate();
    if (k < 1) _throw(FxErr.value);
    if (k > r.cols) _throw(FxErr.ref);
    final i = _match(e, e.scalar(a[0]), r.rows, (y) => r.get(y, 0), (a.length > 3 ? e.boolArg(a[3]) : true) ? 1 : 0);
    return i < 0 ? _throw(FxErr.na) : _cellOf(r, i, k - 1);
  },
  'HLOOKUP': (e, a) {
    _need(a, 3, 4);
    final r = e.rng(a[1]), k = e.numArg(a[2]).truncate();
    if (k < 1) _throw(FxErr.value);
    if (k > r.rows) _throw(FxErr.ref);
    final i = _match(e, e.scalar(a[0]), r.cols, (x) => r.get(0, x), (a.length > 3 ? e.boolArg(a[3]) : true) ? 1 : 0);
    return i < 0 ? _throw(FxErr.na) : _cellOf(r, k - 1, i);
  },
  'LOOKUP': (e, a) {
    final r = e.rng(a[1]);
    final tall = r.rows >= r.cols;
    final i = _match(e, e.scalar(a[0]), tall ? r.rows : r.cols, (k) => tall ? r.get(k, 0) : r.get(0, k), 1);
    if (i < 0) _throw(FxErr.na);
    if (a.length > 2 && a[2] != null) {
      final o = e.rng(a[2]);
      return o.rows >= o.cols ? _cellOf(o, i, 0) : _cellOf(o, 0, i);
    }
    return tall ? _cellOf(r, i, r.cols - 1) : _cellOf(r, r.rows - 1, i);
  },
  'XLOOKUP': (e, a) {
    _need(a, 3, 6);
    final r = e.rng(a[1]), o = e.rng(a[2]);
    final tall = r.cols == 1;
    final n = tall ? r.rows : r.cols;
    Object? at(int k) => tall ? r.get(k, 0) : r.get(0, k);
    final want = e.scalar(a[0]);
    final mode = e.numArg(_at(a, 4)).toInt();
    final back = e.numArg(_at(a, 5), 1).toInt() == -1;
    var i = back ? _match(e, want, n, (k) => at(n - 1 - k), 0, wildcard: mode == 2) : _match(e, want, n, at, 0, wildcard: mode == 2);
    if (back && i >= 0) i = n - 1 - i;
    if (i < 0 && (mode == 1 || mode == -1)) {
      for (var k = 0; k < n; k++) {
        final v = at(k);
        if (v == null || v is FxErr || (v is num) != (want is num)) continue;
        final c = _Eval.compare(v, want);
        if (mode < 0 ? c < 0 && (i < 0 || _Eval.compare(v, at(i)) > 0) : c > 0 && (i < 0 || _Eval.compare(v, at(i)) < 0)) i = k;
      }
    }
    if (i < 0) return _at(a, 3) == null ? _throw(FxErr.na) : e.scalar(a[3]);
    if (tall ? o.cols == 1 : o.rows == 1) return tall ? _cellOf(o, i, 0) : _cellOf(o, 0, i);
    return tall ? FxRange(1, o.cols, (_, c) => o.get(i, c)) : FxRange(o.rows, 1, (r2, _) => o.get(r2, i));
  },
  'MATCH': (e, a) {
    final r = e.rng(a[1]);
    if (r.rows > 1 && r.cols > 1) _throw(FxErr.na);
    final n = r.rows * r.cols;
    final i = _match(e, e.scalar(a[0]), n, (k) => r.cols == 1 ? r.get(k, 0) : r.get(0, k), a.length > 2 ? e.numArg(a[2]).sign.toInt() : 1);
    return i < 0 ? _throw(FxErr.na) : i + 1;
  },
  'INDEX': (e, a) {
    final r = e.rng(a[0]);
    var y = e.numArg(_at(a, 1)).truncate(), x = e.numArg(_at(a, 2)).truncate();
    if (a.length == 2 && r.rows == 1) (y, x) = (1, y);
    if (y < 0 || x < 0) _throw(FxErr.value);
    if (y > r.rows || x > r.cols) _throw(FxErr.ref);
    if (y == 0 && r.rows == 1) y = 1;
    if (x == 0 && r.cols == 1) x = 1;
    FxRange sub(int r0, int c0, int h, int w) => FxRange(h, w, (p, q) => r.get(r0 + p, c0 + q),
        ref: r.ref == null ? null : FxRef(r.ref!.sheet, r.ref!.r1 + r0, r.ref!.c1 + c0, r.ref!.r1 + r0 + h - 1, r.ref!.c1 + c0 + w - 1));
    if (y == 0 && x == 0) return r;
    if (y == 0) return sub(0, x - 1, r.rows, 1);
    if (x == 0) return sub(y - 1, 0, 1, r.cols);
    return sub(y - 1, x - 1, 1, 1);
  },
  'OFFSET': (e, a) {
    final r = e.rng(a[0]).ref ?? _throw(FxErr.value);
    final r1 = r.r1 + e.numArg(_at(a, 1)).truncate(), c1 = r.c1 + e.numArg(_at(a, 2)).truncate();
    final h = e.numArg(_at(a, 3), r.r2 - r.r1 + 1).truncate(), w = e.numArg(_at(a, 4), r.c2 - r.c1 + 1).truncate();
    if (r1 < 0 || c1 < 0 || h < 1 || w < 1) _throw(FxErr.ref);
    return e.range(FxRef(r.sheet, r1, c1, r1 + h - 1, c1 + w - 1));
  },
  'INDIRECT': (e, a) {
    final t = e.textArg(a[0]);
    final _N n;
    try {
      n = _Parser(t).run();
    } on FxSyntax {
      _throw(FxErr.ref);
    }
    if (n is! _RefN && n is! _NameN) _throw(FxErr.ref);
    final v = e.eval(n);
    return v == FxErr.name ? _throw(FxErr.ref) : v;
  },
  'ROW': (e, a) => a.isEmpty ? e.row + 1 : _vec(e, a[0], true),
  'COLUMN': (e, a) => a.isEmpty ? e.col + 1 : _vec(e, a[0], false),
  'ROWS': (e, a) => e.rng(a[0]).rows,
  'COLUMNS': (e, a) => e.rng(a[0]).cols,
  'ADDRESS': (e, a) {
    final r = e.numArg(a[0]).toInt(), c = e.numArg(a[1]).toInt(), m = e.numArg(_at(a, 2), 1).toInt();
    if (r < 1 || c < 1) _throw(FxErr.value);
    final s = _at(a, 4) == null ? '' : '${e.textArg(a[4])}!';
    return '$s${m == 1 || m == 3 ? r'$' : ''}${colLetters(c - 1)}${m == 1 || m == 2 ? r'$' : ''}$r';
  },
  'TRANSPOSE': (e, a) {
    final r = e.rng(a[0]);
    return FxRange(r.cols, r.rows, (y, x) => r.get(x, y));
  },
  'HYPERLINK': (e, a) => e.scalar(_at(a, 1) ?? a[0]),

  // ── نصوص ──
  'LEFT': (e, a) {
    final s = e.textArg(a[0]), n = e.numArg(_at(a, 1), 1).truncate();
    if (n < 0) _throw(FxErr.value);
    return s.substring(0, math.min(n, s.length));
  },
  'RIGHT': (e, a) {
    final s = e.textArg(a[0]), n = e.numArg(_at(a, 1), 1).truncate();
    if (n < 0) _throw(FxErr.value);
    return s.substring(math.max(0, s.length - n));
  },
  'MID': (e, a) {
    final s = e.textArg(a[0]), p = e.numArg(a[1]).truncate(), n = e.numArg(a[2]).truncate();
    if (p < 1 || n < 0) _throw(FxErr.value);
    return p > s.length ? '' : s.substring(p - 1, math.min(s.length, p - 1 + n));
  },
  'LEN': (e, a) => e.textArg(a[0]).length,
  'UPPER': (e, a) => e.textArg(a[0]).toUpperCase(),
  'LOWER': (e, a) => e.textArg(a[0]).toLowerCase(),
  'PROPER': (e, a) => e.textArg(a[0]).toLowerCase().replaceAllMapped(RegExp(r'(^|[^\p{L}])(\p{L})', unicode: true), (m) => '${m[1]}${m[2]!.toUpperCase()}'),
  'TRIM': (e, a) => e.textArg(a[0]).trim().replaceAll(RegExp(' +'), ' '),
  'CLEAN': (e, a) => e.textArg(a[0]).replaceAll(RegExp(r'[\x00-\x1F]'), ''),
  'CONCATENATE': (e, a) => [for (final x in a) e.textArg(x)].join(),
  'CONCAT': (e, a) => [for (final v in e.all(a)) fxText(v)].join(),
  'TEXTJOIN': (e, a) {
    final sep = e.textArg(a[0]), skip = e.boolArg(a[1], true);
    return [for (final v in e.all(a.sublist(2))) if (!skip || (v != null && v != '')) fxText(v)].join(sep);
  },
  'REPT': (e, a) {
    final n = e.numArg(a[1]).truncate();
    final s = e.textArg(a[0]);
    if (n < 0 || n * s.length > 32767) _throw(FxErr.value);
    return s * n;
  },
  'EXACT': (e, a) => e.textArg(a[0]) == e.textArg(a[1]),
  'FIND': (e, a) {
    final p = e.numArg(_at(a, 2), 1).truncate(), h = e.textArg(a[1]);
    if (p < 1 || p > h.length + 1) _throw(FxErr.value);
    final i = h.indexOf(e.textArg(a[0]), p - 1);
    return i < 0 ? _throw(FxErr.value) : i + 1;
  },
  'SEARCH': (e, a) {
    final p = e.numArg(_at(a, 2), 1).truncate(), h = e.textArg(a[1]);
    if (p < 1 || p > h.length + 1) _throw(FxErr.value);
    final m = _Eval.wild(e.textArg(a[0]), part: true).allMatches(h, p - 1).firstOrNull;
    return m == null ? _throw(FxErr.value) : m.start + 1;
  },
  'SUBSTITUTE': (e, a) {
    final s = e.textArg(a[0]), o = e.textArg(a[1]), n = e.textArg(a[2]);
    if (o.isEmpty) return s;
    if (_at(a, 3) == null) return s.replaceAll(o, n);
    var k = e.numArg(a[3]).truncate();
    if (k < 1) _throw(FxErr.value);
    var i = -1;
    while (k-- > 0) {
      i = s.indexOf(o, i < 0 ? 0 : i + o.length);
      if (i < 0) return s;
    }
    return s.replaceRange(i, i + o.length, n);
  },
  'REPLACE': (e, a) {
    final s = e.textArg(a[0]), p = e.numArg(a[1]).truncate(), n = e.numArg(a[2]).truncate();
    if (p < 1 || n < 0) _throw(FxErr.value);
    final from = math.min(p - 1, s.length);
    return s.replaceRange(from, math.min(s.length, from + n), e.textArg(a[3]));
  },
  'CHAR': (e, a) {
    final n = e.numArg(a[0]).toInt();
    return n < 1 || n > 255 ? _throw(FxErr.value) : String.fromCharCode(n);
  },
  'UNICHAR': (e, a) => String.fromCharCode(e.numArg(a[0]).toInt()),
  'CODE': (e, a) {
    final s = e.textArg(a[0]);
    if (s.isNotEmpty && s.runes.first > 127) throw const FxUnsupported('CODE'); // حسب ترميز ويندوز
    return s.isEmpty ? _throw(FxErr.value) : s.codeUnitAt(0);
  },
  'UNICODE': (e, a) {
    final s = e.textArg(a[0]);
    return s.isEmpty ? _throw(FxErr.value) : s.runes.first;
  },
  'VALUE': (e, a) => _Eval.toNum(e.scalar(a[0])),
  'NUMBERVALUE': (e, a) => textToNumber(e.textArg(a[0]).replaceAll(_at(a, 2) == null ? ',' : e.textArg(a[2]), '')) ?? _throw(FxErr.value),
  'TEXT': (e, a) {
    final v = e.scalar(a[0]);
    if (v is String && textToNumber(v) == null) return v;
    final r = formatNumber(_Eval.toNum(v), e.textArg(a[1]));
    return r ?? (throw const FxUnsupported('TEXT'));
  },
  'FIXED': (e, a) {
    final d = e.numArg(_at(a, 1), 2).truncate(), v = _roundTo(e.numArg(a[0]), d);
    return formatNumber(v, '${e.boolArg(_at(a, 2)) ? '' : '#,##'}0${d > 0 ? '.${'0' * d}' : ''}')!;
  },
  'T': (e, a) {
    final v = e.scalar(a[0]);
    return v is FxErr ? _throw(v) : (v is String ? v : '');
  },
  'N': (e, a) {
    final v = e.scalar(a[0]);
    return v is String ? 0 : _Eval.toNum(v);
  },

  // ── تاريخ ووقت ──
  'TODAY': (e, a) => dateToSerial(e.src.now).floor(),
  'NOW': (e, a) => dateToSerial(e.src.now),
  'DATE': (e, a) {
    var y = e.numArg(a[0]).truncate();
    if (y >= 0 && y < 1900) y += 1900;
    final v = _day(y, e.numArg(a[1]).truncate(), e.numArg(a[2]).truncate());
    return v < 0 ? _throw(FxErr.num) : v;
  },
  'TIME': (e, a) {
    final s = e.numArg(a[0]).truncate() * 3600 + e.numArg(a[1]).truncate() * 60 + e.numArg(a[2]).truncate();
    return s < 0 ? _throw(FxErr.num) : (s % 86400) / 86400;
  },
  'DATEVALUE': (e, a) => (textToNumber(e.textArg(a[0])) ?? _throw(FxErr.value)).floor(),
  'TIMEVALUE': (e, a) => (textToNumber(e.textArg(a[0])) ?? _throw(FxErr.value)) % 1,
  'YEAR': (e, a) => _date(e.numArg(a[0])).year,
  'MONTH': (e, a) => _date(e.numArg(a[0])).month,
  'DAY': (e, a) => _date(e.numArg(a[0])).day,
  'HOUR': (e, a) => _date(e.numArg(a[0])).hour,
  'MINUTE': (e, a) => _date(e.numArg(a[0])).minute,
  'SECOND': (e, a) => _date(e.numArg(a[0])).second,
  'WEEKDAY': (e, a) {
    final d = e.numArg(a[0]).floor(), t = e.numArg(_at(a, 1), 1).toInt();
    final sun = (d + 6) % 7; // 0 = الأحد
    return switch (t) { 1 || 17 => sun + 1, 2 || 11 => (sun + 6) % 7 + 1, 3 => (sun + 6) % 7, >= 12 && <= 16 => (sun + 18 - t) % 7 + 1, _ => _throw(FxErr.num) };
  },
  'WEEKNUM': (e, a) {
    final v = e.numArg(a[0]).floor(), t = e.numArg(_at(a, 1), 1).toInt();
    if (t == 21) return _iso(v);
    if (t != 1 && t != 2) throw const FxUnsupported('WEEKNUM');
    final jan = _day(_date(v).year, 1, 1);
    final first = t == 1 ? (jan + 6) % 7 : (jan + 5) % 7;
    return (v - jan + first) ~/ 7 + 1;
  },
  'ISOWEEKNUM': (e, a) => _iso(e.numArg(a[0]).floor()),
  'EDATE': (e, a) => _addMonths(e.numArg(a[0]), e.numArg(a[1]).truncate()),
  'EOMONTH': (e, a) => _addMonths(e.numArg(a[0]), e.numArg(a[1]).truncate(), end: true),
  'DATEDIF': (e, a) => _datedif(e.numArg(a[0]), e.numArg(a[1]), e.textArg(a[2])),
  'DAYS': (e, a) => e.numArg(a[0]).floor() - e.numArg(a[1]).floor(),
  'DAYS360': (e, a) {
    final x = _date(e.numArg(a[0])), y = _date(e.numArg(a[1]));
    final eu = e.boolArg(_at(a, 2));
    final last = DateTime.utc(x.year, x.month + 1, 0).day == x.day;
    final d1 = x.day == 31 || (!eu && x.month == 2 && last) ? 30 : x.day;
    final d2 = y.day == 31 && (eu || d1 == 30) ? 30 : y.day;
    return (y.year - x.year) * 360 + (y.month - x.month) * 30 + d2 - d1;
  },
  'NETWORKDAYS': _networkdays,
  'WORKDAY': _workday,

  // ── معلومات ──
  'ISBLANK': (e, a) => e.scalar(a[0]) == null,
  'ISNUMBER': (e, a) => _Eval._try(() => e.scalar(a[0])) is num,
  'ISTEXT': (e, a) => _Eval._try(() => e.scalar(a[0])) is String,
  'ISNONTEXT': (e, a) => _Eval._try(() => e.scalar(a[0])) is! String,
  'ISLOGICAL': (e, a) => _Eval._try(() => e.scalar(a[0])) is bool,
  'ISERROR': (e, a) => _Eval._try(() => e.scalar(a[0])) is FxErr,
  'ISERR': (e, a) {
    final v = _Eval._try(() => e.scalar(a[0]));
    return v is FxErr && v != FxErr.na;
  },
  'ISNA': (e, a) => _Eval._try(() => e.scalar(a[0])) == FxErr.na,
  'ISEVEN': (e, a) => e.numArg(a[0]).truncate().isEven,
  'ISODD': (e, a) => e.numArg(a[0]).truncate().isOdd,
  'NA': (e, a) => FxErr.na,

  // ── إحصاء ──
  'MEDIAN': (e, a) => _percentile(e.nums(a).toList(), 0.5),
  'MODE': _mode,
  'MODE.SNGL': _mode,
  'STDEV': (e, a) => math.sqrt(_var(e.nums(a).toList(), true)),
  'STDEV.S': (e, a) => math.sqrt(_var(e.nums(a).toList(), true)),
  'STDEVP': (e, a) => math.sqrt(_var(e.nums(a).toList(), false)),
  'STDEV.P': (e, a) => math.sqrt(_var(e.nums(a).toList(), false)),
  'VAR': (e, a) => _var(e.nums(a).toList(), true),
  'VAR.S': (e, a) => _var(e.nums(a).toList(), true),
  'VARP': (e, a) => _var(e.nums(a).toList(), false),
  'VAR.P': (e, a) => _var(e.nums(a).toList(), false),
  'LARGE': (e, a) => _nth(e, a, true),
  'SMALL': (e, a) => _nth(e, a, false),
  'RANK': _rank,
  'RANK.EQ': _rank,
  'PERCENTILE': (e, a) => _percentile(e.nums([a[0]]).toList(), e.numArg(a[1])),
  'PERCENTILE.INC': (e, a) => _percentile(e.nums([a[0]]).toList(), e.numArg(a[1])),
  'QUARTILE': (e, a) => _percentile(e.nums([a[0]]).toList(), e.numArg(a[1]).truncate() / 4),
  'QUARTILE.INC': (e, a) => _percentile(e.nums([a[0]]).toList(), e.numArg(a[1]).truncate() / 4),
  'GEOMEAN': (e, a) {
    final v = e.nums(a).toList();
    if (v.isEmpty || v.any((x) => x <= 0)) _throw(FxErr.num);
    return math.exp(v.fold<num>(0, (s, x) => s + math.log(x)) / v.length);
  },
  'CORREL': (e, a) {
    final (x, y) = _pairs(e, a);
    final mx = _mean(x), my = _mean(y);
    num sxy = 0, sx = 0, sy = 0;
    for (var i = 0; i < x.length; i++) {
      sxy += (x[i] - mx) * (y[i] - my);
      sx += (x[i] - mx) * (x[i] - mx);
      sy += (y[i] - my) * (y[i] - my);
    }
    return sx == 0 || sy == 0 ? _throw(FxErr.div) : sxy / math.sqrt(sx * sy);
  },
  'SLOPE': (e, a) => _line(e, a).$1,
  'INTERCEPT': (e, a) => _line(e, a).$2,
  'FORECAST': (e, a) {
    final (m, b) = _line(e, a.sublist(1));
    return m * e.numArg(a[0]) + b;
  },

  // ── مالية ──
  'PMT': (e, a) => _pmt(e.numArg(a[0]), e.numArg(a[1]), e.numArg(a[2]), e.numArg(_at(a, 3)), e.numArg(_at(a, 4))),
  'FV': (e, a) => _fv(e.numArg(a[0]), e.numArg(a[1]), e.numArg(_at(a, 2)), e.numArg(_at(a, 3)), e.numArg(_at(a, 4))),
  'PV': (e, a) {
    final r = e.numArg(a[0]), n = e.numArg(a[1]), p = e.numArg(_at(a, 2)), f = e.numArg(_at(a, 3)), t = e.numArg(_at(a, 4));
    if (r == 0) return -(p * n + f);
    final k = math.pow(1 + r, n);
    return -(f + p * (1 + r * t) * (k - 1) / r) / k;
  },
  'NPER': (e, a) {
    final r = e.numArg(a[0]), p = e.numArg(a[1]), v = e.numArg(a[2]), f = e.numArg(_at(a, 3)), t = e.numArg(_at(a, 4));
    if (r == 0) return p == 0 ? _throw(FxErr.num) : -(v + f) / p;
    final q = p * (1 + r * t) / r;
    final x = (q - f) / (v + q);
    return x <= 0 ? _throw(FxErr.num) : math.log(x) / math.log(1 + r);
  },
  'RATE': (e, a) {
    final n = e.numArg(a[0]), p = e.numArg(a[1]), v = e.numArg(a[2]), f = e.numArg(_at(a, 3)), t = e.numArg(_at(a, 4));
    return _solve((r) => r.abs() < 1e-10 ? v + p * n + f : v * math.pow(1 + r, n) + p * (1 + r * t) * (math.pow(1 + r, n) - 1) / r + f, e.numArg(_at(a, 5), 0.1).toDouble());
  },
  'IPMT': (e, a) => _ipmt(e, a).$1,
  'PPMT': (e, a) => _ipmt(e, a).$2,
  'NPV': (e, a) {
    final r = e.numArg(a[0]);
    num s = 0;
    var i = 1;
    for (final v in e.nums(a.sublist(1))) {
      s += v / math.pow(1 + r, i++);
    }
    return s;
  },
  'IRR': (e, a) {
    final v = e.nums([a[0]]).toList();
    if (!v.any((x) => x > 0) || !v.any((x) => x < 0)) _throw(FxErr.num);
    return _solve((r) {
      num s = 0;
      for (var i = 0; i < v.length; i++) {
        s += v[i] / math.pow(1 + r, i);
      }
      return s;
    }, e.numArg(_at(a, 1), 0.1).toDouble());
  },
  'SLN': (e, a) {
    final n = e.numArg(a[2]);
    return n == 0 ? _throw(FxErr.div) : (e.numArg(a[0]) - e.numArg(a[1])) / n;
  },
};

/// الدوال المدعومة (لنافذة إدراج دالة).
Iterable<String> get formulaFunctions => _fns.keys;

bool _logic(_Eval e, List<_N?> a, bool Function(List<bool>) f) {
  final v = <bool>[];
  for (final x in a) {
    final r = x == null ? null : e.eval(x);
    if (r is FxRange) {
      for (final c in r.values) {
        if (c is FxErr) _throw(c);
        if (c is num || c is bool) v.add(_Eval.toBool(c));
      }
    } else {
      v.add(_Eval.toBool(r));
    }
  }
  return v.isEmpty ? _throw(FxErr.value) : f(v);
}

Object? _vec(_Eval e, _N? n, bool rows) {
  final r = e.rng(n);
  final f = r.ref ?? _throw(FxErr.value);
  if (rows) return r.rows == 1 ? f.r1 + 1 : FxRange(r.rows, 1, (y, _) => f.r1 + y + 1);
  return r.cols == 1 ? f.c1 + 1 : FxRange(1, r.cols, (_, x) => f.c1 + x + 1);
}

int _iso(int v) {
  final wd = (v + 5) % 7; // 0 = الإثنين
  final thu = v - wd + 3;
  final jan = _day(_date(thu).year, 1, 1);
  return (thu - jan) ~/ 7 + 1;
}

Object? _mode(_Eval e, List<_N?> a) {
  final n = <num, int>{};
  for (final v in e.nums(a)) {
    n[v] = (n[v] ?? 0) + 1;
  }
  num? best;
  for (final x in n.entries) {
    if (x.value > 1 && (best == null || x.value > n[best]!)) best = x.key;
  }
  return best ?? _throw(FxErr.na);
}

num _nth(_Eval e, List<_N?> a, bool large) {
  final v = e.nums([a[0]]).toList()..sort();
  final k = e.numArg(a[1]).ceil();
  if (k < 1 || k > v.length) _throw(FxErr.num);
  return large ? v[v.length - k] : v[k - 1];
}

num _rank(_Eval e, List<_N?> a) {
  final x = e.numArg(a[0]);
  final v = e.nums([a[1]]).toList();
  if (!v.contains(x)) _throw(FxErr.na);
  final asc = e.numArg(_at(a, 2)) != 0;
  return v.where((y) => asc ? y < x : y > x).length + 1;
}

(List<num>, List<num>) _pairs(_Eval e, List<_N?> a) {
  final p = e.rng(a[0]).values.toList(), q = e.rng(a[1]).values.toList();
  if (p.length != q.length) _throw(FxErr.na);
  final x = <num>[], y = <num>[];
  for (var i = 0; i < p.length; i++) {
    if (p[i] is num && q[i] is num) {
      x.add(p[i]! as num);
      y.add(q[i]! as num);
    }
  }
  return (x, y);
}

(num, num) _line(_Eval e, List<_N?> a) {
  final (y, x) = _pairs(e, a);
  final mx = _mean(x), my = _mean(y);
  num sxy = 0, sx = 0;
  for (var i = 0; i < x.length; i++) {
    sxy += (x[i] - mx) * (y[i] - my);
    sx += (x[i] - mx) * (x[i] - mx);
  }
  if (sx == 0) _throw(FxErr.div);
  return (sxy / sx, my - sxy / sx * mx);
}

(num, num) _ipmt(_Eval e, List<_N?> a) {
  final r = e.numArg(a[0]), k = e.numArg(a[1]), n = e.numArg(a[2]), v = e.numArg(a[3]), f = e.numArg(_at(a, 4)), t = e.numArg(_at(a, 5));
  if (k < 1 || k > n) _throw(FxErr.num);
  final p = _pmt(r, n, v, f, t);
  num i;
  if (k == 1 && t == 1) {
    i = 0;
  } else {
    i = _fv(r, k - 1, p, v, t) * r;
    if (t == 1) i = (_fv(r, k - 2, p, v, t) - p) * r;
  }
  return (i, p - i);
}


