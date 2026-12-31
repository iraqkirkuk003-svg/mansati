import 'dart:math' as math;
import 'dart:typed_data';

import 'pdf_edit.dart' show LayoutCharData;
import 'pdf_geometry.dart';
import 'pdf_layout.dart';

/// جداول صفحة PDF: المسطّرة من خطوطها المرسومة (مع الخلايا المدموجة ولون التعبئة)، وغير المسطّرة من اصطفاف الكلام
/// في أعمدة. يستعملها التحويل إلى وورد وإكسل وبوربوينت.

class PdfCell {
  PdfCell(this.r, this.c, this.rs, this.cs, this.rect);

  /// الصف والعمود بترتيب القراءة (العمود 0 أول الأعمدة: اليمين في الجدول العربي)، وعدد الصفوف والأعمدة المدموجة.
  int r, c, rs, cs;
  DRect rect;
  String text = '';
  bool bold = false, center = false, middle = false;
  double size = 0;
  int color = 0xFF000000;
  int? fill;

  /// صور داخل الخلية (شعار مثلاً).
  final images = <DRect>[];
}

class PageTable {
  PageTable(this.rect, this.colW, this.rowH, this.cells, {required this.rtl, required this.ruled});
  final DRect rect;

  /// عرض الأعمدة بترتيب القراءة، وارتفاع الصفوف (نقاط).
  final List<double> colW, rowH;
  final List<PdfCell> cells;
  final bool rtl, ruled;

  List<List<String>> get rows {
    final out = [for (var i = 0; i < rowH.length; i++) List<String>.filled(colW.length, '')];
    for (final x in cells) {
      out[x.r][x.c] = x.text;
    }
    return out;
  }

  /// (أول صف، أول عمود، آخر صف، آخر عمود) لكل دمج.
  List<(int, int, int, int)> get merges => [for (final x in cells) if (x.rs > 1 || x.cs > 1) (x.r, x.c, x.r + x.rs - 1, x.c + x.cs - 1)];
}

class _Seg {
  _Seg(this.at, this.a, this.b);
  final double at, a, b;
}

/// شبكات الخطوط في صورة الصفحة: (حدود الأعمدة، حدود الصفوف، الخطوط العمودية، الأفقية) بالنقاط.
typedef PdfGrid = ({List<double> xs, List<double> ys, List<(double, double, double)> v, List<(double, double, double)> h});

/// [rgb] ثلاثة بايتات لكل نقطة، و[text] مستطيلات الحروف (يسار، أعلى، يمين، أسفل متتالية) حتى لا تُحسب ضربات الحروف خطوطاً. الخط: لون مختلف عن جانبيه معاً (فلا تُحسب حافة التعبئة ولا الصورة)، طويل، ومتقاطع مع غيره.
List<PdfGrid> findGrids(({Uint8List rgb, int w, int h, double scale, Float64List text}) a) {
  final w = a.w, h = a.h, s = a.scale;
  if (w < 40 || h < 40) return const [];
  final lum = Uint8List(w * h);
  for (var i = 0, j = 0; i < lum.length; i++, j += 3) {
    lum[i] = (a.rgb[j] * 77 + a.rgb[j + 1] * 150 + a.rgb[j + 2] * 29) >> 8;
  }
  const t = 16;
  final near = math.max(4, (2.4 * s).round()), far = math.max(8, (4.6 * s).round());
  bool line(int p, int step, int before, int after) {
    final x = lum[p];
    for (final k in [near, far]) {
      if (before < k || after < k) continue;
      final d1 = x - lum[p - k * step], d2 = x - lum[p + k * step];
      if ((d1 < -t && d2 < -t) || (d1 > t && d2 > t)) return true;
    }
    return false;
  }

  final gap = (2 * s).round();
  // يجمع نقاط الخط في كل سطر إلى قطع، ثم القطع المتلاصقة (سمك الخط) إلى خط واحد
  List<_Seg> scan({required bool horizontal, required double minLen}) {
    final n = horizontal ? h : w, m = horizontal ? w : h, step = horizontal ? w : 1, along = horizontal ? 1 : w;
    final need = (minLen * s).round();
    var open = <(int, int, int, int)>[]; // (من، إلى، أول سطر، آخر سطر)
    final out = <_Seg>[];
    void close((int, int, int, int) g) {
      if (g.$4 - g.$3 + 1 <= 4.5 * s) out.add(_Seg((g.$3 + g.$4 + 1) / 2 / s, g.$1 / s, (g.$2 + 1) / s));
    }

    for (var i = 0; i < n; i++) {
      final runs = <(int, int)>[];
      var from = -1, last = -1, ink = 0;
      void end() {
        if (from >= 0 && last - from + 1 >= need && ink >= (last - from + 1) * 0.7) runs.add((from, last));
        from = -1;
        ink = 0;
      }

      for (var j = 0; j < m; j++) {
        if (line(i * step + j * along, step, i, n - 1 - i)) {
          if (from >= 0 && j - last > gap) end();
          if (from < 0) from = j;
          last = j;
          ink++;
        }
      }
      end();
      final next = <(int, int, int, int)>[];
      for (final (x1, x2) in runs) {
        final k = open.indexWhere((g) => math.min(g.$2, x2) - math.max(g.$1, x1) > 0.5 * math.min(g.$2 - g.$1, x2 - x1));
        if (k >= 0) {
          final g = open.removeAt(k);
          next.add((math.min(g.$1, x1), math.max(g.$2, x2), g.$3, i));
        } else {
          next.add((x1, x2, i, i));
        }
      }
      open.forEach(close);
      open = next;
    }
    open.forEach(close);
    return out;
  }

  final tx = a.text;
  // قطعة أغلبها داخل حروف = ضربة حرف لا خط جدول
  bool rule(_Seg g, bool horizontal) {
    var c = 0.0;
    for (var i = 0; i + 3 < tx.length; i += 4) {
      if (horizontal) {
        if (tx[i + 1] < g.at && g.at < tx[i + 3]) c += math.max(0, math.min(g.b, tx[i + 2]) - math.max(g.a, tx[i]));
      } else if (tx[i] - 1.5 < g.at && g.at < tx[i + 2] + 1.5) {
        c += math.max(0, math.min(g.b, tx[i + 3]) - math.max(g.a, tx[i + 1]));
      }
    }
    return c < (g.b - g.a) * (horizontal ? 0.45 : 0.6);
  }

  final hs = [for (final g in scan(horizontal: true, minLen: 14)) if (rule(g, true)) g], vs = [for (final g in scan(horizontal: false, minLen: 7)) if (rule(g, false)) g];
  if (hs.length < 2 || vs.length < 2 || hs.length + vs.length > 4000) return const [];
  const tol = 3.0;
  // الخطوط المتلامسة شبكة واحدة
  final group = List<int>.generate(hs.length + vs.length, (i) => i);
  int root(int i) {
    while (group[i] != i) {
      i = group[i] = group[group[i]];
    }
    return i;
  }

  for (var i = 0; i < hs.length; i++) {
    for (var j = 0; j < vs.length; j++) {
      final x = hs[i], y = vs[j];
      if (y.at >= x.a - tol && y.at <= x.b + tol && x.at >= y.a - tol && x.at <= y.b + tol) group[root(i)] = root(hs.length + j);
    }
  }
  List<double> cluster(Iterable<double> v, double least) {
    final l = v.toList()..sort(), out = <double>[], sum = <(double, int)>[];
    for (final x in l) {
      if (sum.isNotEmpty && x - sum.last.$1 / sum.last.$2 < least) {
        sum.last = (sum.last.$1 + x, sum.last.$2 + 1);
      } else {
        sum.add((x, 1));
      }
    }
    out.addAll([for (final (t, n) in sum) t / n]);
    return out;
  }

  final byRoot = <int, (List<_Seg>, List<_Seg>)>{};
  for (var i = 0; i < group.length; i++) {
    final g = byRoot.putIfAbsent(root(i), () => ([], []));
    i < hs.length ? g.$1.add(hs[i]) : g.$2.add(vs[i - hs.length]);
  }
  final out = <PdfGrid>[];
  for (final (gh, gv) in byRoot.values) {
    if (gh.length < 2 || gv.length < 2) continue;
    var xs = cluster(gv.map((x) => x.at), 5), ys = cluster(gh.map((x) => x.at), 5);
    final v = [for (final x in gv) (x.at, x.a, x.b)], h = [for (final x in gh) (x.at, x.a, x.b)];
    // حدّ لا يفصل بين خليتين في أي صف (أو عمود) ليس حداً
    while (xs.length > 1 && ys.length > 1) {
      final bx = [for (final x in xs) if ([for (var r = 0; r + 1 < ys.length; r++) r].any((r) => _cover(v, x, ys[r], ys[r + 1]) >= 0.8)) x];
      final by = [for (final y in ys) if ([for (var c = 0; c + 1 < bx.length; c++) c].any((c) => _cover(h, y, bx[c], bx[c + 1]) >= 0.8)) y];
      final same = bx.length == xs.length && by.length == ys.length;
      xs = bx;
      ys = by;
      if (same) break;
    }
    if (xs.length < 2 || ys.length < 2 || (xs.length - 1) * (ys.length - 1) < 2) continue;
    out.add((xs: xs, ys: ys, v: v, h: h));
  }
  out.sort((a, b) => a.ys.first.compareTo(b.ys.first));
  // جدول داخل خلية جدول: يبقى الخارجي
  return [
    for (final g in out)
      if (!out.any((o) => o != g && o.xs.first < g.xs.first - 1 && o.xs.last > g.xs.last + 1 && o.ys.first < g.ys.first - 1 && o.ys.last > g.ys.last + 1)) g
  ];
}

/// نسبة ما تغطيه الخطوط عند [at] من المدى [a]–[b].
double _cover(List<(double, double, double)> segs, double at, double a, double b) {
  var sum = 0.0;
  for (final (p, s, e) in segs) {
    if ((p - at).abs() < 4) sum += math.max(0, math.min(e, b) - math.max(s, a));
  }
  return sum / (b - a);
}

/// خلايا الشبكة: خليتان بلا خط بينهما = خلية مدموجة.
List<PdfCell> gridCells(PdfGrid g) {
  final nr = g.ys.length - 1, nc = g.xs.length - 1;
  // خط يمين الخلية، وخط أسفلها
  final right = [for (var r = 0; r < nr; r++) [for (var c = 0; c < nc; c++) c == nc - 1 || _cover(g.v, g.xs[c + 1], g.ys[r], g.ys[r + 1]) >= 0.8]];
  final below = [for (var r = 0; r < nr; r++) [for (var c = 0; c < nc; c++) r == nr - 1 || _cover(g.h, g.ys[r + 1], g.xs[c], g.xs[c + 1]) >= 0.8]];
  final used = [for (var r = 0; r < nr; r++) List.filled(nc, false)], out = <PdfCell>[];
  for (var r = 0; r < nr; r++) {
    for (var c = 0; c < nc; c++) {
      if (used[r][c]) continue;
      var cs = 1, rs = 1;
      while (c + cs < nc && !right[r][c + cs - 1] && !used[r][c + cs]) {
        cs++;
      }
      while (r + rs < nr && [for (var k = c; k < c + cs; k++) k].every((k) => !below[r + rs - 1][k] && !used[r + rs][k])) {
        rs++;
      }
      for (var y = r; y < r + rs; y++) {
        for (var x = c; x < c + cs; x++) {
          used[y][x] = true;
        }
      }
      out.add(PdfCell(r, c, rs, cs, DRect(g.xs[c], g.ys[r], g.xs[c + cs], g.ys[r + rs])));
    }
  }
  return out;
}

bool _ar(int c) => (c >= 0x0600 && c <= 0x06FF) || (c >= 0xFB50 && c <= 0xFDFF) || (c >= 0xFE70 && c <= 0xFEFF);
bool _la(int c) => (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A);

/// جدول من شبكة وحروف الصفحة. يرجع الجدول وفقرات خلاياه. [fillAt] لون الصفحة عند نقطة (null = أبيض).
(PageTable, List<LayoutPara>)? tableOfGrid(PdfGrid g, List<LayoutCharData> chars, int? Function(double x, double y) fillAt) {
  final cells = gridCells(g), nc = g.xs.length - 1;
  if (cells.length < 2) return null;
  final box = DRect(g.xs.first, g.ys.first, g.xs.last, g.ys.last);
  var arabic = 0, latin = 0;
  final own = <PdfCell, List<LayoutCharData>>{};
  PdfCell? last;
  for (final c in chars) {
    if (c.code == 0x0A) {
      if (last != null) own[last]!.add(c);
      continue;
    }
    final x = (c.l + c.r) / 2, y = (c.t + c.b) / 2;
    if (!box.containsPoint(x, y)) {
      last = null;
      continue;
    }
    if (last == null || !last.rect.containsPoint(x, y)) last = cells.where((e) => e.rect.containsPoint(x, y)).firstOrNull;
    if (last == null) continue;
    (own[last] ??= []).add(c);
    if (_ar(c.code)) arabic++;
    if (_la(c.code)) latin++;
  }
  if (own.isEmpty) return null;
  final rtl = arabic > 0 && arabic * 2 >= latin, paras = <LayoutPara>[];
  for (final e in cells) {
    final r = e.rect;
    e.fill = fillAt(r.left + math.min(3.0, r.width / 4), r.top + math.min(3.0, r.height / 4));
    final ls = own[e] == null ? const <LayoutLine>[] : buildLines(own[e]!);
    if (ls.isEmpty) continue;
    fillCell(e, ls);
    final p = LayoutPara(ls)
      ..text = e.text.replaceAll('\n', ' ')
      ..rect = ls.map((l) => l.rect).reduce((a, b) => a.union(b))
      ..size = e.size
      ..bold = e.bold
      ..color = e.color
      ..rtl = ls.first.rtl
      ..align = e.center ? LayoutAlign.center : LayoutAlign.start
      ..cell = r;
    paras.add(p);
  }
  if (rtl) {
    for (final e in cells) {
      e.c = nc - e.c - e.cs;
    }
  }
  cells.sort((a, b) => a.r != b.r ? a.r.compareTo(b.r) : a.c.compareTo(b.c));
  final colW = [for (var i = 0; i < nc; i++) g.xs[i + 1] - g.xs[i]];
  return (PageTable(box, rtl ? colW.reversed.toList() : colW, [for (var i = 0; i + 1 < g.ys.length; i++) g.ys[i + 1] - g.ys[i]], cells, rtl: rtl, ruled: true), paras);
}

/// [join] كل الأسطر جملة واحدة (جدول بلا خطوط: عرض العمود هو عرض كلامه، فلا يُعرف منه نهاية سطر مقصودة).
/// نص الخلية من أسطرها: السطر الذي ملأ العرض يكمل في الذي بعده، والقصير نهاية سطر مقصودة.
void fillCell(PdfCell e, List<LayoutLine> ls, {bool join = false}) {
  final b = StringBuffer();
  final lines = [...ls]..sort((a, b) {
      final d = a.rect.cy - b.rect.cy;
      return d.abs() > math.min(a.size, b.size) * 0.6 ? d.sign.toInt() : (a.rtl ? b.rect.right.compareTo(a.rect.right) : a.rect.left.compareTo(b.rect.left));
    });
  for (var i = 0; i < lines.length; i++) {
    if (i > 0) {
      final p = lines[i - 1];
      final sameRow = (p.rect.cy - lines[i].rect.cy).abs() < p.size * 0.6;
      // هل كان في السطر السابق متسع لأول كلمة من هذا؟
      final word = lines[i].text.split(' ').first.length / math.max(1, lines[i].text.length) * lines[i].rect.width;
      b.write(join || sameRow || p.rect.width + word + p.size * 0.35 > e.rect.width - 16 ? ' ' : '\n');
    }
    b.write(lines[i].text);
  }
  e.text = '$b';
  final r = ls.map((l) => l.rect).reduce((a, b) => a.union(b)), sizes = [for (final l in ls) l.size]..sort();
  e
    ..size = sizes[sizes.length ~/ 2]
    ..bold = ls.every((l) => l.bold)
    ..color = ls.first.color;
  final gl = r.left - e.rect.left, gr = e.rect.right - r.right, slack = gl + gr;
  e.center = slack > e.rect.width * 0.12 && (gl - gr).abs() < math.max(3.0, slack * 0.25);
  final gt = r.top - e.rect.top, gb = e.rect.bottom - r.bottom;
  e.middle = gt + gb > 6 && (gt - gb).abs() < math.max(3.0, (gt + gb) * 0.35);
}

/// كلام مصطف في أعمدة بلا خطوط: صفوف متتالية فيها قطعتان فأكثر، وقطعها تقع تحت بعضها. الأسطر الملتفة داخل الخلية
/// تلتحق بصفها. يرجع الجداول والأسطر الباقية خارجها.
(List<PageTable>, List<LayoutLine>) openTables(List<LayoutLine> lines, double pageW) {
  final rows = <List<LayoutLine>>[];
  for (final l in [...lines]..sort((a, b) => a.rect.cy.compareTo(b.rect.cy))) {
    if (rows.isNotEmpty && (rows.last.map((x) => x.rect.cy).reduce((a, b) => a + b) / rows.last.length - l.rect.cy).abs() < l.size * 0.45) {
      rows.last.add(l);
    } else {
      rows.add([l]);
    }
  }
  double top(List<LayoutLine> r) => r.map((x) => x.rect.top).reduce(math.min);
  double bottom(List<LayoutLine> r) => r.map((x) => x.rect.bottom).reduce(math.max);
  final out = <PageTable>[], taken = <LayoutLine>{};

  List<(double, double)> columns(List<List<LayoutLine>> part) {
    final iv = [for (final r in part) if (r.length > 1) for (final l in r) (l.rect.left, l.rect.right)]..sort((a, b) => a.$1.compareTo(b.$1));
    final m = <(double, double)>[];
    for (final (a, b) in iv) {
      if (m.isNotEmpty && a < m.last.$2 - 1) {
        m.last = (m.last.$1, math.max(m.last.$2, b));
      } else {
        m.add((a, b));
      }
    }
    return m;
  }

  final marker = RegExp(r'^\s*([•●▪◦■\-–]|[\d٠-٩]{1,3}[.)\-]|[.)\-][\d٠-٩]{1,3})\s*$');
  for (var i = 0; i < rows.length; i++) {
    if (rows[i].length < 2) continue;
    final part = [rows[i]];
    var end = i;
    for (var k = i + 1; k < rows.length; k++) {
      final size = rows[k].first.size, space = top(rows[k]) - bottom(rows[k - 1]);
      if (space > size * 2.6) break;
      if (rows[k].length < 2) {
        // تكملة خلية: داخل عمود واحد وقريبة من السطر الذي فوقها
        final l = rows[k].first.rect, cols = columns(part);
        final under = cols.where((c) => math.min(c.$2, l.right) - math.max(c.$1, l.left) > 0).toList();
        if (space > size * 0.9 || under.length != 1 || l.left < under.first.$1 - size * 3 || l.right > under.first.$2 + size * 3) break;
        // سطر أعرض من كل الأعمدة = فقرة
        if (l.width > pageW * 0.5) break;
      } else {
        final joined = columns([...part, rows[k]]);
        if (joined.length < 2 || joined.length < columns(part).length - 1) break;
        end = k;
      }
      part.add(rows[k]);
      if (rows[k].length < 2 && (k + 1 >= rows.length || rows[k + 1].length < 2)) continue;
    }
    // أسطر مفردة في الآخر ليست تكملة إلا إن كانت ملاصقة لآخر صف
    while (part.length > 1 && part.last.length < 2 && top(part.last) - bottom(part[part.length - 2]) > part.last.first.size * 0.7) {
      part.removeLast();
    }
    end = i + part.length - 1;
    final cols = columns(part), multi = part.where((r) => r.length > 1).toList();
    if (cols.length < 2 || !(multi.length >= 3 || (multi.length == 2 && cols.length >= 3))) continue;
    // مقال بعمودين: أسطر طويلة تملأ العمودين
    final wide = [for (final r in multi) for (final l in r) l.rect.width];
    if (cols.length == 2 && wide.reduce((a, b) => a + b) / wide.length > pageW * 0.3) {
      i = end;
      continue;
    }
    // قائمة مرقمة: العمود الثاني أرقام ونقاط فقط
    int at(LayoutLine l) => cols.indexWhere((c) => l.rect.cx >= c.$1 - 1 && l.rect.cx <= c.$2 + 1);
    if (cols.length == 2 && [0, 1].any((c) => multi.every((r) => r.where((l) => at(l) == c).every((l) => marker.hasMatch(l.text))))) {
      i = end;
      continue;
    }
    // صفوف منطقية: السطر الملاصق لما فوقه، والمسافات بين بقية الصفوف أوسع = تكملة خلايا
    final gaps = [for (var k = 1; k < part.length; k++) top(part[k]) - bottom(part[k - 1])];
    final widest = gaps.isEmpty ? 0.0 : gaps.reduce(math.max);
    final logical = <List<LayoutLine>>[];
    for (var k = 0; k < part.length; k++) {
      final size = part[k].first.size;
      final cont = k > 0 && (part[k].length < 2 || part[k].length < part[k - 1].length) && gaps[k - 1] < widest - size * 0.25;
      if (k > 0 && (cont || (part[k].length < 2 && gaps[k - 1] < size * 0.45))) {
        logical.last.addAll(part[k]);
      } else {
        logical.add([...part[k]]);
      }
    }
    if (logical.length < 2) continue;
    final all = [for (final r in part) ...r], ar = all.where((l) => l.rtl).length, rtl = ar * 2 >= all.length;
    final x0 = cols.first.$1 - 4, x1 = cols.last.$2 + 4;
    final xs = [x0, for (var c = 1; c < cols.length; c++) (cols[c - 1].$2 + cols[c].$1) / 2, x1];
    final ys = [top(logical.first) - 2, for (var k = 1; k < logical.length; k++) (bottom(logical[k - 1]) + top(logical[k])) / 2, bottom(logical.last) + 2];
    final cells = <PdfCell>[];
    for (var r = 0; r < logical.length; r++) {
      for (var c = 0; c < cols.length; c++) {
        final e = PdfCell(r, rtl ? cols.length - 1 - c : c, 1, 1, DRect(xs[c], ys[r], xs[c + 1], ys[r + 1]));
        final ls = [for (final l in logical[r]) if (at(l) == c) l];
        if (ls.isNotEmpty) fillCell(e, ls, join: true);
        cells.add(e);
      }
    }
    // محاذاة العمود من كل صفوفه: أقل انحراف بين اليمين واليسار والوسط
    for (var c = 0; c < cols.length; c++) {
      final ls = [for (final l in all) if (at(l) == c) l.rect];
      double dev(double Function(DRect) f) {
        final m = ls.map(f).reduce((a, b) => a + b) / ls.length;
        return ls.map((r) => (f(r) - m).abs()).reduce((a, b) => a + b);
      }

      final mid = ls.length > 1 && dev((r) => r.cx) < math.min(dev((r) => r.left), dev((r) => r.right)) * 0.8;
      for (final e in cells) {
        if (e.c == (rtl ? cols.length - 1 - c : c)) e.center = mid;
      }
    }
    cells.sort((a, b) => a.r != b.r ? a.r.compareTo(b.r) : a.c.compareTo(b.c));
    final colW = [for (var c = 0; c < cols.length; c++) xs[c + 1] - xs[c]];
    out.add(PageTable(DRect(x0, ys.first, x1, ys.last), rtl ? colW.reversed.toList() : colW, [for (var r = 0; r < logical.length; r++) ys[r + 1] - ys[r]], cells, rtl: rtl, ruled: false));
    taken.addAll(all);
    i = end;
  }
  return (out, [for (final l in lines) if (!taken.contains(l)) l]);
}
