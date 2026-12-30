import 'dart:math' as math;

/// تنسيقات أرقام إكسل كاملة (مثل ‎#,##0.00;[Red]-0  و yyyy/mm/dd h:mm AM/PM و 0.0% و # ??/??):
/// يرجع النص كما يعرضه إكسل، أو null إذا التنسيق غير مفهوم (فيُعرض الرقم كما هو).

const _days = ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'];
const _daysAr = ['الأحد', 'الاثنين', 'الثلاثاء', 'الأربعاء', 'الخميس', 'الجمعة', 'السبت'];
const _months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
const _monthsAr = ['كانون الثاني', 'شباط', 'آذار', 'نيسان', 'أيار', 'حزيران', 'تموز', 'آب', 'أيلول', 'تشرين الأول', 'تشرين الثاني', 'كانون الأول'];

final _sections = <String, List<String>>{};

/// أقسام التنسيق مفصولة بـ ; (خارج النصوص).
List<String> formatSections(String code) => _sections[code] ??= () {
      final out = <String>[];
      final b = StringBuffer();
      var q = false;
      for (var i = 0; i < code.length; i++) {
        final ch = code[i];
        if (ch == '"') q = !q;
        if (ch == r'\' && !q && i + 1 < code.length) {
          b.write(ch);
          b.write(code[++i]);
          continue;
        }
        if (ch == ';' && !q) {
          out.add('$b');
          b.clear();
        } else {
          b.write(ch);
        }
      }
      out.add('$b');
      return out;
    }();

final _strip = RegExp(r'"[^"]*"|\\.|\[[^\]]*\]|_.|\*.');

/// تنسيق تاريخ أو وقت؟
bool isDateFormat(String code) {
  if (code == 'General') return false;
  final s = formatSections(code).first;
  if (RegExp(r'\[(h+|m+|s+)\]', caseSensitive: false).hasMatch(s)) return true;
  final t = s.replaceAll(_strip, '');
  return RegExp('[ymdhs]', caseSensitive: false).hasMatch(t) && !RegExp('[#0?]').hasMatch(t.replaceAll(RegExp(r'\.0+'), ''));
}

/// لون القسم المختار ([Red]…) كـ RRGGBB، أو null.
String? formatColor(num v, String code) {
  final s = _pick(v, formatSections(code)).$1;
  final m = RegExp(r'\[(Black|Blue|Cyan|Green|Magenta|Red|White|Yellow)\]', caseSensitive: false).firstMatch(s);
  return switch (m?[1]?.toLowerCase()) {
    'black' => '000000',
    'blue' => '0000FF',
    'cyan' => '00FFFF',
    'green' => '00B050',
    'magenta' => 'FF00FF',
    'red' => 'FF0000',
    'white' => 'FFFFFF',
    'yellow' => 'FFC000',
    _ => null,
  };
}

(String, num) _pick(num v, List<String> s) {
  final cond = RegExp(r'\[(<=|>=|<>|=|<|>)(-?[\d.]+)\]');
  if (s.any(cond.hasMatch)) {
    for (final x in s) {
      final m = cond.firstMatch(x);
      if (m == null) return (x, v);
      final k = num.parse(m[2]!);
      final ok = switch (m[1]) { '<' => v < k, '>' => v > k, '<=' => v <= k, '>=' => v >= k, '=' => v == k, _ => v != k };
      if (ok) return (x, v);
    }
    return (s.last, v);
  }
  if (v < 0 && s.length > 1) return (s[1], -v);
  if (v == 0 && s.length > 2) return (s[2], v);
  return (s[0], v);
}

String? formatNumber(num v, String code) {
  if (code.isEmpty) return '';
  if (code.toLowerCase() == 'general') return _general(v);
  if (code == '@') return _general(v);
  if (!v.isFinite) return null;
  final all = formatSections(code);
  final (sec, x) = _pick(v, all);
  if (sec.trim().isEmpty) return '';
  try {
    if (isDateFormat(sec)) return v < 0 ? null : _date(v, sec);
    return _number(x, sec);
  } catch (_) {
    return null;
  }
}

String _general(num v) {
  if (v == v.roundToDouble() && v.abs() < 1e11) return v.toInt().toString();
  if (v.abs() >= 1e11 || v.abs() < 1e-9) {
    final p = v.toStringAsExponential(5).split('e');
    final e = int.parse(p[1]);
    return '${p[0].replaceFirst(RegExp(r'\.?0+$'), '')}E${e < 0 ? '-' : '+'}${e.abs().toString().padLeft(2, '0')}';
  }
  final whole = v.abs().truncate().toString().length;
  return v.toStringAsFixed(math.max(0, 10 - whole)).replaceFirst(RegExp(r'\.?0+$'), '');
}

/// أجزاء التنسيق: (نص حرفي أو رمز).
List<(bool lit, String s)> _tokens(String sec) {
  final out = <(bool, String)>[];
  for (var i = 0; i < sec.length; i++) {
    final ch = sec[i];
    if (ch == '"') {
      final q = sec.indexOf('"', i + 1);
      out.add((true, sec.substring(i + 1, q < 0 ? sec.length : q)));
      i = q < 0 ? sec.length : q;
    } else if (ch == r'\') {
      if (i + 1 < sec.length) out.add((true, sec[++i]));
    } else if (ch == '_') {
      i++;
      out.add((true, ' '));
    } else if (ch == '*') {
      i++;
    } else if (ch == '[') {
      final q = sec.indexOf(']', i);
      if (q < 0) break;
      final inner = sec.substring(i + 1, q);
      if (inner.startsWith(r'$')) {
        final cur = inner.substring(1).split('-').first;
        if (cur.isNotEmpty) out.add((true, cur));
      } else if (RegExp(r'^(h+|m+|s+)$', caseSensitive: false).hasMatch(inner)) {
        out.add((false, '[$inner]'));
      }
      i = q;
    } else {
      out.add((false, ch));
    }
  }
  return out;
}

String _number(num v, String sec) {
  final tk = _tokens(sec);
  final spec = [for (final t in tk) if (!t.$1) t.$2].join();
  if (spec.contains('/') && spec.contains('?')) return _fraction(v, sec);
  var x = v.toDouble();
  final pct = '%'.allMatches(spec).length;
  for (var i = 0; i < pct; i++) {
    x *= 100;
  }
  final exp = RegExp(r'[eE][+-]').hasMatch(spec);
  // الفاصلة بعد آخر خانة = قسمة على ألف
  final lastDigit = spec.lastIndexOf(RegExp('[0#?]'));
  if (lastDigit < 0) {
    // نص فقط
    return [if (v < 0 && formatSections(sec).length == 1) '', for (final t in tk) t.$1 ? t.$2 : (t.$2 == '%' ? '%' : (t.$2 == '@' ? _general(v) : t.$2))].join();
  }
  var scale = 0;
  if (!exp) {
    for (var i = lastDigit + 1; i < spec.length && spec[i] == ','; i++) {
      scale++;
    }
  }
  x /= math.pow(1000, scale);
  final mant = exp ? spec.substring(0, spec.indexOf(RegExp('[eE][+-]'))) : spec;
  final dot = mant.indexOf('.');
  final intSpec = (dot < 0 ? mant : mant.substring(0, dot)), decSpec = dot < 0 ? '' : mant.substring(dot + 1);
  final decN = RegExp('[0#?]').allMatches(decSpec).length;
  final group = RegExp(r'[0#?],+[0#?]').hasMatch(intSpec);
  final minInt = RegExp('0').allMatches(intSpec).length;

  var e10 = 0;
  if (exp && x != 0) {
    final places = math.max(1, RegExp('[0#?]').allMatches(intSpec).length);
    e10 = (math.log(x.abs()) / math.ln10).floor();
    if (places > 1) e10 = (e10 / places).floor() * places;
    x = x / math.pow(10, e10);
    if (double.parse(x.abs().toStringAsFixed(decN)) >= math.pow(10, places)) {
      x /= math.pow(10, places == 1 ? 1 : places);
      e10 += places == 1 ? 1 : places;
    }
  }
  final neg = x < 0;
  final fixed = _fixed(x.abs(), decN);
  var ip = fixed.split('.').first, dp = fixed.contains('.') ? fixed.split('.')[1] : '';
  if (ip == '0' && minInt == 0) ip = '';
  ip = ip.padLeft(minInt, '0');
  // أصفار # الزائدة تُحذف، و? تصير فراغاً
  final decMarks = [for (final m in RegExp('[0#?]').allMatches(decSpec)) m[0]!];
  var keep = dp.length;
  while (keep > 0 && dp[keep - 1] == '0' && decMarks[keep - 1] != '0') {
    keep--;
  }
  dp = dp.substring(0, keep) + [for (var i = keep; i < decMarks.length; i++) decMarks[i] == '?' ? ' ' : ''].join();
  if (group) ip = ip.replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]},');

  final digitsBefore = RegExp('[0#?]').allMatches(intSpec).length;
  final out = StringBuffer();
  final zero = double.parse(fixed) == 0 && e10 == 0;
  if (neg && !zero) out.write('-');
  var seenInt = 0, seenDec = 0, inDec = false, i = 0;
  // نص حرفي بين الخانات (مثل 000-000): توزّع الخانات حولها من اليمين
  final hasInner = _innerLiteral(tk);
  final plain = ip.replaceAll(',', '');
  final extra = plain.length - digitsBefore;
  while (i < tk.length) {
    final (lit, s) = tk[i];
    if (lit) {
      out.write(s);
    } else if ('0#?'.contains(s)) {
      if (inDec) {
        if (seenDec == 0) out.write(dp);
        seenDec++;
      } else if (hasInner) {
        final from = seenInt == 0 ? 0 : seenInt + extra;
        final to = seenInt + extra + 1;
        if (to > 0) out.write(plain.substring(math.max(0, from), math.min(plain.length, to)));
        seenInt++;
      } else {
        if (seenInt == 0) out.write(ip);
        seenInt++;
      }
    } else if (s == '.') {
      if (!inDec) {
        if (seenInt == 0) out.write(ip == '0' ? '' : ip);
        inDec = true;
        out.write('.');
      }
    } else if (s == ',') {
      // فاصلة آلاف أو تصغير: محسوبة
    } else if ((s == 'E' || s == 'e') && i + 1 < tk.length && (tk[i + 1].$2 == '+' || tk[i + 1].$2 == '-')) {
      final plus = tk[i + 1].$2 == '+';
      var n = 0;
      i += 2;
      while (i < tk.length && !tk[i].$1 && '0#?'.contains(tk[i].$2)) {
        n++;
        i++;
      }
      out.write('$s${e10 < 0 ? '-' : (plus ? '+' : '')}${e10.abs().toString().padLeft(n, '0')}');
      continue;
    } else {
      out.write(s);
    }
    i++;
  }
  return '$out';
}

bool _innerLiteral(List<(bool, String)> tk) {
  var seen = false, gap = false;
  for (final (lit, s) in tk) {
    final d = !lit && '0#?'.contains(s);
    if (!lit && s == '.') return false;
    if (d && gap) return true;
    if (d) seen = true;
    if (seen && !d && !(s == ',' && !lit)) gap = true;
  }
  return false;
}

/// تقريب عشري مثل إكسل (حسب 15 خانة، والنصف لأعلى).
String _fixed(double v, int d) {
  if (v >= 1e21) return v.toStringAsFixed(0);
  final s = v.toStringAsPrecision(15);
  if (s.contains('e')) return v.toStringAsFixed(math.min(d, 20));
  final p = s.split('.');
  final frac = p.length > 1 ? p[1] : '';
  if (frac.length <= d) return d == 0 ? p[0] : '${p[0]}.${frac.padRight(d, '0')}';
  var n = BigInt.parse(p[0] + frac.substring(0, d));
  if (frac.codeUnitAt(d) >= 0x35) n += BigInt.one;
  final t = n.toString().padLeft(d + 1, '0');
  return d == 0 ? t : '${t.substring(0, t.length - d)}.${t.substring(t.length - d)}';
}

String _fraction(num v, String sec) {
  final m = RegExp(r'/\s*([?0#]+|\d+)').firstMatch(sec)!;
  final whole = RegExp(r'[#0?]\s+[?0#]+\s*/').hasMatch(sec);
  final a = v.abs();
  var ip = whole ? a.floor() : 0;
  final f = a - ip;
  final fixedDen = int.tryParse(m[1]!);
  int n, d;
  if (fixedDen != null && fixedDen > 0) {
    d = fixedDen;
    n = (f * d).round();
  } else {
    final max = math.pow(10, m[1]!.length).toInt() - 1;
    n = 0;
    d = 1;
    var best = f.toDouble();
    for (var k = 1; k <= max && best > 1e-12; k++) {
      final nn = (f * k).round();
      final err = (f - nn / k).abs();
      if (err < best - 1e-12) {
        best = err;
        n = nn;
        d = k;
      }
    }
  }
  if (whole && n == d) {
    ip++;
    n = 0;
  }
  final w = m[1]!.length;
  final frac = n == 0 && whole ? ' ' * (2 * w + 1) : '${'$n'.padLeft(w)}/${'$d'.padRight(w)}';
  return '${v < 0 ? '-' : ''}${whole ? '${ip == 0 && n != 0 ? '' : ip} ' : ''}$frac';
}

String _date(num v, String sec) {
  final ar = RegExp(r'\[\$-(?:[0-9A-Fa-f]*[0-9]{2})?(?:0?801|1801|2801|3801|01)\]').hasMatch(sec) && !sec.contains('409');
  final tk = _tokens(sec);
  // تجميع الحروف المتكررة
  final g = <(bool, String)>[];
  for (var i = 0; i < tk.length; i++) {
    final (lit, s) = tk[i];
    if (lit || s.startsWith('[')) {
      g.add(tk[i]);
      continue;
    }
    final rest = [for (final t in tk.skip(i).take(5)) t.$1 ? '\u0000' : t.$2].join().toUpperCase();
    if (rest.startsWith('AM/PM')) {
      g.add((false, 'AM/PM'));
      i += 4;
      continue;
    }
    if (rest.startsWith('A/P')) {
      g.add((false, 'A/P'));
      i += 2;
      continue;
    }
    final c = s.toLowerCase();
    if ('ymdhs'.contains(c) && g.isNotEmpty && !g.last.$1 && g.last.$2.startsWith(c) && !tk[i - 1].$1 && tk[i - 1].$2.toLowerCase() == c) {
      g[g.length - 1] = (false, g.last.$2 + c);
    } else {
      g.add((false, 'ymdhs'.contains(c) ? c : s));
    }
  }
  final frac = RegExp(r's\.(0+)', caseSensitive: false).firstMatch(sec)?[1]?.length ?? 0;
  // الوقت مقرّب لأصغر وحدة معروضة
  final unit = math.pow(10, frac) * 86400;
  final t = (v * unit).round() / unit;
  final dt = DateTime.utc(1899, 12, 30).add(Duration(milliseconds: (t * 86400000).round()));
  final pm = g.any((x) => !x.$1 && (x.$2 == 'AM/PM' || x.$2 == 'A/P'));
  final out = StringBuffer();
  String p2(int n) => n.toString().padLeft(2, '0');
  for (var i = 0; i < g.length; i++) {
    final (lit, s) = g[i];
    if (lit) {
      out.write(s);
      continue;
    }
    final c = s[0];
    if (s.startsWith('[')) {
      final u = s[1].toLowerCase();
      final total = u == 'h' ? (t * 24) : (u == 'm' ? t * 1440 : t * 86400);
      out.write((total + 1e-9).floor().toString().padLeft(s.length - 2, '0'));
      continue;
    }
    switch (c) {
      case 'y':
        out.write(s.length <= 2 ? p2(dt.year % 100) : dt.year.toString().padLeft(4, '0'));
      case 'm':
        // دقائق إذا جاءت بعد الساعات أو قبل الثواني
        bool near(Iterable<(bool, String)> xs, String a) {
          for (final x in xs) {
            if (x.$1 || !RegExp(r'^[\[ymdhs]').hasMatch(x.$2)) continue;
            return x.$2.replaceAll('[', '').startsWith(a);
          }
          return false;
        }

        if (s.length <= 2 && (near(g.take(i).toList().reversed, 'h') || near(g.skip(i + 1), 's'))) {
          out.write(s.length == 1 ? '${dt.minute}' : p2(dt.minute));
        } else {
          final name = (ar ? _monthsAr : _months)[dt.month - 1];
          out.write(switch (s.length) { 1 => '${dt.month}', 2 => p2(dt.month), 3 => ar ? name : name.substring(0, 3), 5 => name.substring(0, 1), _ => name });
        }
      case 'd':
        final name = (ar ? _daysAr : _days)[dt.weekday % 7];
        out.write(switch (s.length) { 1 => '${dt.day}', 2 => p2(dt.day), 3 => ar ? name : name.substring(0, 3), _ => name });
      case 'h':
        final h = pm ? (dt.hour % 12 == 0 ? 12 : dt.hour % 12) : dt.hour;
        out.write(s.length == 1 ? '$h' : p2(h));
      case 's':
        out.write(s.length == 1 ? '${dt.second}' : p2(dt.second));
      default:
        if (s == 'AM/PM') {
          out.write(ar ? (dt.hour < 12 ? 'ص' : 'م') : (dt.hour < 12 ? 'AM' : 'PM'));
        } else if (s == 'A/P') {
          out.write(dt.hour < 12 ? 'A' : 'P');
        } else if (s == '.' && frac > 0 && i + 1 < g.length && g[i + 1].$2 == '0') {
          out.write('.${(dt.millisecond / 1000).toStringAsFixed(frac).substring(2)}');
          while (i + 1 < g.length && !g[i + 1].$1 && g[i + 1].$2 == '0') {
            i++;
          }
        } else {
          out.write(s);
        }
    }
  }
  return '$out';
}
