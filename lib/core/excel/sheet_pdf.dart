import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/widgets.dart' show Matrix4;
import 'package:pdf/pdf.dart';
import 'package:xml/xml.dart';

import '../draw/chart_draw.dart';
import '../draw/pdf_text.dart';
import '../output_style.dart' show OutputStyle, outDigits;
import 'excel_ops.dart' show ensureXlsx;
import 'formula_refs.dart';
import 'number_format.dart' show formatColor;
import 'sheet_objects.dart';
import 'workbook_calc.dart';
import 'xlsx_edit.dart';
import 'xlsx_more.dart';
import 'xlsx_pkg.dart';
import 'xlsx_styles.dart';

/// إكسل ← PDF بشكل الورقة نفسه: عرض الأعمدة وارتفاع الصفوف، الخطوط والألوان والحدود والدمج، التنسيق الشرطي،
/// الصور والرسوم البيانية، وإعداد الصفحة (الورق، الهوامش، الملاءمة، الصفوف المتكررة، الرأس والتذييل، الفواصل).

const _papers = {1: (612.0, 792.0), 3: (792.0, 1224.0), 5: (612.0, 1008.0), 8: (841.89, 1190.55), 9: (595.28, 841.89), 11: (419.53, 595.28), 13: (515.91, 728.5)};

class PdfPad implements DrawPad {
  PdfPad(this.g, this.t, this.h);
  final PdfGraphics g;
  final PdfTextKit t;

  /// ارتفاع الصفحة (المحور العمودي في PDF من الأسفل).
  final double h;

  @override
  void rect(double x, double y, double w, double hh, String fill) {
    if (w <= 0 || hh <= 0) return;
    g
      ..setFillColor(pdfHex(fill))
      ..drawRect(x, h - y - hh, w, hh)
      ..fillPath();
  }

  @override
  void line(List<(double, double)> pts, String color, double width) {
    g
      ..setStrokeColor(pdfHex(color))
      ..setLineWidth(width)
      ..moveTo(pts.first.$1, h - pts.first.$2);
    for (final p in pts.skip(1)) {
      g.lineTo(p.$1, h - p.$2);
    }
    g.strokePath();
  }

  @override
  void area(List<(double, double)> pts, String fill, {double opacity = 1}) {
    g
      ..setFillColor(pdfHex(fill))
      ..moveTo(pts.first.$1, h - pts.first.$2);
    for (final p in pts.skip(1)) {
      g.lineTo(p.$1, h - p.$2);
    }
    g
      ..closePath()
      ..fillPath();
  }

  @override
  void circle(double x, double y, double r, String fill) => g
    ..setFillColor(pdfHex(fill))
    ..drawEllipse(x, h - y, r, r)
    ..fillPath();

  @override
  void slice(double x, double y, double r, double hole, double from, double sweep, String fill) {
    final n = math.max(2, (sweep / 0.05).ceil());
    (double, double) at(double a, double rr) => (x + math.sin(a) * rr, y - math.cos(a) * rr);
    area([
      for (var i = 0; i <= n; i++) at(from + sweep * i / n, r),
      if (hole <= 0) (x, y) else for (var i = n; i >= 0; i--) at(from + sweep * i / n, hole),
    ], fill);
    line([hole <= 0 ? (x, y) : at(from, hole), at(from, r)], 'FFFFFF', 0.8);
  }

  @override
  void text(String s, double x, double y, double size, {int align = 0, bool bold = false, String color = '404040', double rotate = 0}) {
    final v = t.visual(s, rtl: PdfTextKit.isRtl(s)), w = t.width(v, size, bold: bold);
    final dx = align == 0 ? -w / 2 : (align > 0 ? -w : 0.0), dy = -size * 0.33;
    if (rotate == 0) return t.draw(g, v, x + dx, h - y + dy, size, bold: bold, color: pdfHex(color));
    g
      ..saveContext()
      ..setTransform(Matrix4.translationValues(x, h - y, 0)..rotateZ(-rotate));
    t.draw(g, v, dx, dy, size, bold: bold, color: pdfHex(color));
    g.restoreContext();
  }

  @override
  double textWidth(String s, double size, {bool bold = false}) => t.width(t.visual(s, rtl: PdfTextKit.isRtl(s)), size, bold: bold);
}

typedef SheetPdfArgs = ({Uint8List bytes, PdfFontBytes fonts, List<int>? sheets, String? range, bool arabicDigits});

/// [sheets] أرقام الأوراق (null = الظاهرة كلها)، و[range] نطاق مثل A1:D20 (null = منطقة الطباعة أو كل الجدول).
Future<Uint8List> sheetsToPdf(SheetPdfArgs a) async {
  // الخيط المنفصل لا يعرف إعداد الأرقام
  OutputStyle.arabicDigits = a.arabicDigits;
  final pkg = XlsxPkg(ensureXlsx(a.bytes));
  final st = XStyles(pkg);
  final doc = PdfDocument();
  final text = PdfTextKit(doc, a.fonts);
  final want = a.range == null || a.range!.trim().isEmpty ? null : parseRange(a.range!.trim().toUpperCase().replaceAll(' ', ''));
  if (a.range != null && a.range!.trim().isNotEmpty && want == null) throw const FormatException('اكتب النطاق مثل A1:D20');
  final live = <int, XSheet>{};
  final plans = <_SheetPlan>[];
  for (final i in a.sheets ?? [for (var i = 0; i < pkg.sheets.length; i++) if (!sheetHidden(pkg, i)) i]) {
    if (i < 0 || i >= pkg.sheets.length || pkg.xml(pkg.sheets[i].path) == null) continue;
    live[i] = pkg.sheet(i);
  }
  if (pkg.uncached.isNotEmpty) {
    final calc = WorkbookCalc(pkg, live: live);
    for (final i in live.keys) {
      calc.recalc(i);
    }
  }
  for (final s in live.values) {
    final p = _SheetPlan(s, st, text, want);
    if (p.pages.isNotEmpty) plans.add(p);
  }
  if (plans.isEmpty) throw const FormatException('لا توجد بيانات في الأوراق أو النطاق المختار');
  final total = plans.fold(0, (n, p) => n + p.pages.length);
  var n = 0;
  for (final p in plans) {
    for (final pg in p.pages) {
      p.draw(doc, pg, ++n, total);
    }
  }
  return doc.save();
}

typedef _Look = ({CellLook l, String text, bool num, bool mid, String? color, CondLook? cond});

class _SheetPlan {
  _SheetPlan(this.s, this.st, this.t, (int, int, int, int)? want) {
    final root = s.doc.rootElement;
    setup = pageSetupOf(s);
    final explicit = root.childElements.any((e) => e.localName == 'pageSetup');
    rtl = sheetRtl(s);
    cond = condLooks(s, st);
    objects = sheetObjects(s);
    for (final m in s.merges) {
      final r = parseRange(m);
      if (r != null) merges.add(r);
    }
    // حدود ما يُطبع: خلايا فيها نص أو تعبئة أو حدود، والصور والرسوم
    var lastR = -1, lastC = -1, firstR = 1 << 30, firstC = 1 << 30;
    void grow(int r, int c) {
      if (r < 0 || c < 0 || r > 1048575 || c > 16383) return;
      lastR = math.max(lastR, r);
      lastC = math.max(lastC, c);
      firstR = math.min(firstR, r);
      firstC = math.min(firstC, c);
    }

    for (final e in s.rows.entries) {
      if (rowHidden(s, e.key)) continue;
      for (final c in e.value.cells.entries) {
        final x = c.value;
        final l = x.style == null || x.style == 0 ? null : _st(x.style!);
        if (x.text.trim().isNotEmpty || (l != null && (l.fill != null && l.fill != 'FFFFFF' || l.border))) grow(e.key, c.key);
      }
    }
    if (lastR < 0 && objects.isEmpty) return;
    for (final m in merges) {
      if (m.$1 <= lastR && m.$2 <= lastC) grow(math.min(m.$3, lastR + 200), math.min(m.$4, lastC + 60));
    }
    for (final o in objects) {
      grow(o.r1, o.c1);
      if (o.r2 != null) grow(o.r2!, o.c2!);
    }
    final hidden = hiddenCols(s);
    final fmt = root.childElements.where((e) => e.localName == 'sheetFormatPr').firstOrNull;
    final defW = double.tryParse(fmt?.getAttribute('defaultColWidth') ?? '') ?? 9.140625;
    defaultH = double.tryParse(fmt?.getAttribute('defaultRowHeight') ?? '') ?? 15;
    final widths = columnWidths(s);
    double cw(int c) => hidden.contains(c) ? 0 : (((256 * (widths[c] ?? defW) + 18) ~/ 256) * 7 + ((256 * (widths[c] ?? defW) + 18) % 256) * 7 ~/ 256) * 0.75;
    if (lastR < 0) lastR = lastC = 0;
    // الصورة بلا خلية نهاية: ما تصل إليه
    for (final o in objects) {
      if (o.r2 != null) continue;
      var c = o.c1, w = o.dx1 + (o.w ?? 0);
      while (w > cw(c) && c < o.c1 + 60) {
        w -= cw(c++);
      }
      var r = o.r1, h = o.dy1 + (o.h ?? 0);
      while (h > defaultH && r < o.r1 + 200) {
        h -= defaultH;
        r++;
      }
      grow(r, c);
    }
    final area = want ?? (setup.printArea == null ? null : parseRange(setup.printArea!.split(',').first));
    area0 = area == null ? (0, 0, lastR, lastC) : (area.$1, area.$2, math.min(area.$3, math.max(lastR, area.$1)), math.min(area.$4, math.max(lastC, area.$2)));
    if (area == null && !explicit) area0 = (firstR == 1 << 30 ? 0 : firstR, firstC == 1 << 30 ? 0 : firstC, lastR, lastC);
    if (area0.$1 < 0 || area0.$2 < 0 || area0.$3 < area0.$1 || area0.$4 < area0.$2) area0 = (0, 0, lastR, lastC);
    final (r1, c1, r2, c2) = area0;
    for (var c = 0; c <= math.max(c2, lastC) + 1; c++) {
      colW.add(cw(c));
    }
    if (!explicit) _fitColumns(widths, r1, c1, r2, c2);
    for (var r = 0; r <= math.max(r2, lastR) + 1; r++) {
      rowH.add(rowHidden(s, r) ? 0 : _height(r));
    }
    final totalW = colW.sublist(c1, c2 + 1).fold(0.0, (a, b) => a + b);
    // الورق
    final (pw0, ph0) = _papers[setup.paper] ?? _papers[9]!;
    var land = setup.landscape;
    var (ml, mr, mt, mb) = setup.margins;
    if (!explicit) {
      // ملف بلا إعداد صفحة: كل الأعمدة في عرض الصفحة، وبالعرض إذا احتاجت
      ml = mr = mt = mb = 0.4;
      land = totalW > (pw0 - 0.8 * 72) * 1.15;
    }
    pageW = land ? ph0 : pw0;
    pageH = land ? pw0 : ph0;
    left = ml * 72;
    right = mr * 72;
    top = mt * 72;
    bottom = mb * 72;
    // هوامش تبتلع الصفحة (ملف معطوب): هامش عادي
    if (left < 0 || right < 0 || left + right > pageW - 72) left = right = 28;
    if (top < 0 || bottom < 0 || top + bottom > pageH - 72) top = bottom = 28;
    final cwid = pageW - left - right, chei = pageH - top - bottom;
    final titles = setup.titleRows;
    if (titles != null) {
      for (var r = titles.$1 - 1; r < titles.$2 && r < rowH.length; r++) {
        titleRows.add(r);
      }
    }
    final totalH = rowH.sublist(r1, r2 + 1).fold(0.0, (a, b) => a + b);
    if (!explicit) {
      scale = totalW <= 0 ? 1 : math.min(1, cwid / totalW);
    } else if (setup.fitWidth > 0 || setup.fitHeight > 0) {
      var k = 1.0;
      if (setup.fitWidth > 0 && totalW > 0) k = math.min(k, cwid * setup.fitWidth / totalW);
      if (setup.fitHeight > 0 && totalH > 0) k = math.min(k, chei * setup.fitHeight / totalH);
      scale = math.max(0.1, k);
    } else {
      scale = (setup.scale / 100).clamp(0.1, 4.0);
    }
    Set<int> breaks(String n) => {
          for (final b in root.childElements.where((e) => e.localName == n).expand((e) => e.childElements)) int.tryParse(b.getAttribute('id') ?? '') ?? -1,
        };
    List<(int, int)> split(int from, int to, List<double> size, double room, double firstRoom, Set<int> at) {
      final out = <(int, int)>[];
      var a = from, used = 0.0;
      for (var i = from; i <= to; i++) {
        final max = out.isEmpty ? firstRoom : room;
        if (i > a && (used + size[i] > max + 0.6 || at.contains(i))) {
          out.add((a, i - 1));
          a = i;
          used = 0;
        }
        used += size[i];
      }
      if (from <= to) out.add((a, to));
      return out;
    }

    final cols = split(c1, c2, colW, cwid / scale, cwid / scale, breaks('colBreaks'));
    final th = titleRows.fold(0.0, (a, r) => a + rowH[r]);
    final inTitles = titleRows.isNotEmpty && titleRows.first >= r1;
    final rowsP = split(r1, r2, rowH, chei / scale - th, inTitles || titleRows.isEmpty ? chei / scale : chei / scale - th, breaks('rowBreaks'));
    for (final c in cols) {
      for (final r in rowsP) {
        // صفحة فارغة كلياً لا تُطبع
        if (rowsP.length * cols.length == 1 || _hasInk(r.$1, r.$2, c.$1, c.$2)) pages.add((r.$1, r.$2, c.$1, c.$2));
      }
    }
  }

  final XSheet s;
  final XStyles st;
  final PdfTextKit t;
  late final XPageSetup setup;
  late final bool rtl;
  late final Map<(int, int), CondLook> cond;
  late final List<SheetObject> objects;
  final merges = <(int, int, int, int)>[];
  var defaultH = 15.0;
  var area0 = (0, 0, -1, -1);
  final colW = <double>[], rowH = <double>[];
  double pageW = 595, pageH = 842, left = 0, right = 0, top = 0, bottom = 0, scale = 1;
  final titleRows = <int>[];
  final pages = <(int, int, int, int)>[];
  final _styles = <int, CellLook>{};
  CellLook _st(int i) => _styles[i] ??= st.look(i);

  bool _hasInk(int r1, int r2, int c1, int c2) {
    for (var r = r1; r <= r2; r++) {
      final row = s.rows[r];
      if (row == null || rowH[r] == 0) continue;
      for (final c in row.cells.entries) {
        if (c.key < c1 || c.key > c2) continue;
        if (c.value.text.trim().isNotEmpty) return true;
        final l = c.value.style == null ? null : _st(c.value.style!);
        if (l != null && (l.fill != null || l.border)) return true;
      }
    }
    return objects.any((o) => o.r1 <= r2 && (o.r2 ?? o.r1) >= r1 && o.c1 <= c2 && (o.c2 ?? o.c1) >= c1) || merges.any((m) => m.$1 <= r2 && m.$3 >= r1 && m.$2 <= c2 && m.$4 >= c1);
  }

  /// عمود لم يحدد أحد عرضه (ملف من برنامج أو تصدير): يتسع لنصه إذا كان سيُقطع، فلا تضيع أسماء من الـPDF.
  /// ما حدده المستخدم يبقى كما هو.
  void _fitColumns(Map<int, double> widths, int r1, int c1, int r2, int c2) {
    final need = <int, double>{};
    for (final e in s.rows.entries) {
      if (e.key < r1 || e.key > r2 || rowHidden(s, e.key)) continue;
      for (final c in e.value.cells.entries) {
        final x = c.value, k = c.key;
        if (k < c1 || k > c2 || widths[k] != null || colW[k] == 0 || x.text.trim().isEmpty) continue;
        final l = _st(x.style ?? 0), size = l.size ?? 11, now = need[k] ?? colW[k];
        // قصير يسع مؤكداً: بلا قياس (جداول بمئات آلاف الخلايا)
        if ((x.text.length + (x.kind == XKind.num ? 8 : 0)) * size * 0.75 + 6 <= now || l.wrap || l.shrink || l.rotation != 0 || merges.any((m) => e.key >= m.$1 && e.key <= m.$3 && k >= m.$2 && k <= m.$4)) continue;
        final text = _shown(x, l).replaceAll('\n', ' ');
        // الجار الفارغ يستقبل بقية النص، فلا حاجة للتوسيع
        final base = PdfTextKit.isRtl(text), side = base == rtl ? k + 1 : k - 1;
        if (x.kind != XKind.num && side >= c1 && side <= c2 && (s.cell(e.key, side)?.text ?? '').isEmpty) continue;
        final w = t.width(t.visual(text, rtl: base), size, bold: l.bold) + 6;
        if (w > now) need[k] = w;
      }
    }
    need.forEach((k, w) => colW[k] = math.min(w, math.max(colW[k], 260)));
  }

  double _height(int r) {
    final row = s.rows[r];
    if (row == null) return defaultH;
    double? ht;
    var custom = false;
    for (final a in row.attrs) {
      if (a.name.local == 'ht') ht = double.tryParse(a.value);
      if (a.name.local == 'customHeight') custom = a.value == '1' || a.value == 'true';
    }
    if (custom && ht != null) return ht;
    // تلقائي: أكبر من حجم الخط والأسطر الملتفة (برامج كثيرة لا تكتب الارتفاع)
    var h = ht ?? defaultH;
    for (final e in row.cells.entries) {
      final x = e.value;
      if (x.text.isEmpty) continue;
      final l = _st(x.style ?? 0), size = l.size ?? 11;
      if (l.rotation != 0 || merges.any((m) => r >= m.$1 && r <= m.$3 && e.key >= m.$2 && e.key <= m.$4)) continue;
      var lines = 1;
      if (l.wrap && e.key < colW.length) lines = t.wrap(_shown(x, l), math.max(6, colW[e.key] - 5), size, bold: l.bold).length;
      h = math.max(h, size * 1.27 * lines + 1.5);
    }
    return h;
  }

  String _shown(XCell x, CellLook l) {
    if (x.kind == XKind.bool) return x.text == '1' ? 'TRUE' : 'FALSE';
    if (x.kind != XKind.num) return x.text;
    return outDigits(formatValue(x.text, l.numFmt));
  }

  _Look? _cell(int r, int c) {
    final x = s.cell(r, c);
    if (x == null) return null;
    final l = _st(x.style ?? 0);
    final v = x.number;
    return (l: l, text: _shown(x, l), num: x.kind == XKind.num, mid: x.kind == XKind.bool || x.kind == XKind.err, color: v == null ? null : formatColor(v, l.numFmt), cond: cond[(r, c)]);
  }

  void draw(PdfDocument doc, (int, int, int, int) pg, int number, int total) {
    final (r1, r2, c1, c2) = pg;
    final page = PdfPage(doc, pageFormat: PdfPageFormat(pageW, pageH));
    final g = page.getGraphics();
    final pad = PdfPad(g, t, pageH);
    final rows = [...titleRows.where((r) => r < r1), for (var r = r1; r <= r2; r++) r];
    final w = colW.sublist(c1, c2 + 1).fold(0.0, (a, b) => a + b) * scale, h = rows.fold(0.0, (a, r) => a + rowH[r]) * scale;
    final x0 = setup.centerH ? left + (pageW - left - right - w) / 2 : (rtl ? pageW - right - w : left);
    final y0 = setup.centerV ? top + (pageH - top - bottom - h) / 2 : top;
    // موقع كل عمود وصف على الصفحة
    final colX = <int, double>{}, rowY = <int, double>{};
    var acc = 0.0;
    for (var c = c1; c <= c2; c++) {
      colX[c] = rtl ? x0 + w - (acc + colW[c]) * scale : x0 + acc * scale;
      acc += colW[c];
    }
    acc = 0;
    for (final r in rows) {
      rowY[r] = y0 + acc * scale;
      acc += rowH[r];
    }
    (double, double, double, double)? box(int ra, int ca, int rb, int cb) {
      double? l, tt, rr, bb;
      for (final r in rows) {
        if (r < ra || r > rb) continue;
        tt ??= rowY[r];
        bb = rowY[r]! + rowH[r] * scale;
      }
      for (var c = math.max(ca, c1); c <= math.min(cb, c2); c++) {
        final x = colX[c]!;
        l = l == null ? x : math.min(l, x);
        rr = rr == null ? x + colW[c] * scale : math.max(rr, x + colW[c] * scale);
      }
      return l == null || tt == null ? null : (l, tt, rr! - l, bb! - tt);
    }

    final hidden = <(int, int)>{}, mergeAt = <(int, int), (int, int, int, int)>{};
    for (final m in merges) {
      if (m.$1 > r2 && !rows.contains(m.$1) || m.$2 > c2 || m.$4 < c1) continue;
      var first = true;
      for (final r in rows) {
        if (r < m.$1 || r > m.$3) continue;
        for (var c = math.max(m.$2, c1); c <= math.min(m.$4, c2); c++) {
          first ? mergeAt[(r, c)] = m : hidden.add((r, c));
          first = false;
        }
      }
    }
    // التعبئة أولاً ثم خطوط الشبكة ثم الحدود ثم النص
    for (final r in rows) {
      for (var c = c1; c <= c2; c++) {
        if (hidden.contains((r, c))) continue;
        final m = mergeAt[(r, c)];
        final x = m == null ? _cell(r, c) : _cell(m.$1, m.$2);
        if (x == null) continue;
        final b = m == null ? (colX[c]!, rowY[r]!, colW[c] * scale, rowH[r] * scale) : box(m.$1, m.$2, m.$3, m.$4)!;
        final fill = x.cond?.fill ?? x.l.fill;
        if (fill != null) pad.rect(b.$1, b.$2, b.$3, b.$4, fill);
        final bar = x.cond?.bar;
        if (bar != null && bar > 0) {
          final bw = (b.$3 - 2 * scale) * bar;
          pad.rect(rtl ? b.$1 + b.$3 - scale - bw : b.$1 + scale, b.$2 + scale, bw, b.$4 - 2 * scale, '9DC3F0');
        }
      }
    }
    if (setup.gridLines) {
      for (final r in rows) {
        for (var c = c1; c <= c2; c++) {
          if (hidden.contains((r, c))) continue;
          final m = mergeAt[(r, c)];
          final b = m == null ? (colX[c]!, rowY[r]!, colW[c] * scale, rowH[r] * scale) : box(m.$1, m.$2, m.$3, m.$4)!;
          pad.line([(b.$1, b.$2), (b.$1 + b.$3, b.$2), (b.$1 + b.$3, b.$2 + b.$4), (b.$1, b.$2 + b.$4), (b.$1, b.$2)], 'BFBFBF', 0.4);
        }
      }
    }
    g.setLineCap(PdfLineCap.square);
    for (final r in rows) {
      for (var c = c1; c <= c2; c++) {
        final x = s.cell(r, c);
        if (x?.style == null || x!.style == 0) continue;
        final l = _st(x.style!);
        if (!l.border) continue;
        final bx = colX[c]!, by = rowY[r]!, bw = colW[c] * scale, bh = rowH[r] * scale;
        if (bw == 0 || bh == 0) continue;
        // حدود الدمج: الأضلاع الخارجية فقط
        final m = merges.where((m) => r >= m.$1 && r <= m.$3 && c >= m.$2 && c <= m.$4).firstOrNull;
        final sx = rtl ? bx + bw : bx, ex = rtl ? bx : bx + bw;
        if (l.start != null && (m == null || c == m.$2)) _border(g, sx, by, sx, by + bh, l.start!);
        if (l.end != null && (m == null || c == m.$4)) _border(g, ex, by, ex, by + bh, l.end!);
        if (l.top != null && (m == null || r == m.$1)) _border(g, bx, by, bx + bw, by, l.top!);
        if (l.bottom != null && (m == null || r == m.$3)) _border(g, bx, by + bh, bx + bw, by + bh, l.bottom!);
      }
    }
    g
      ..setLineCap(PdfLineCap.butt)
      ..setLineDashPattern();
    for (final r in rows) {
      if (rowH[r] == 0) continue;
      for (var c = c1; c <= c2; c++) {
        if (hidden.contains((r, c)) || colW[c] == 0) continue;
        final m = mergeAt[(r, c)];
        final x = m == null ? _cell(r, c) : _cell(m.$1, m.$2);
        if (x == null || x.text.trim().isEmpty) continue;
        final b = m == null ? (colX[c]!, rowY[r]!, colW[c] * scale, rowH[r] * scale) : box(m.$1, m.$2, m.$3, m.$4)!;
        _text(g, x, b, m == null ? (r, c) : null, colX, c1, c2);
      }
    }
    for (final o in objects) {
      _object(doc, g, pad, o, pg, rows, colX, rowY, (x0, y0, w, h));
    }
    _headerFooter(g, number, total);
  }

  void _border(PdfGraphics g, double x1, double y1, double x2, double y2, XSide b) {
    final wd = switch (b.$1) { 'hair' => 0.25, 'medium' || 'mediumDashed' || 'mediumDashDot' || 'mediumDashDotDot' || 'slantDashDot' => 1.25, 'thick' => 2.0, _ => 0.6 } * math.max(0.5, scale);
    g
      ..setStrokeColor(pdfHex(b.$2))
      ..setLineWidth(wd)
      ..setLineDashPattern(switch (b.$1) {
        'dashed' || 'mediumDashed' => [3, 2],
        'dotted' || 'hair' => [0.8, 1.2],
        'dashDot' || 'mediumDashDot' || 'slantDashDot' => [4, 1.5, 1, 1.5],
        'dashDotDot' || 'mediumDashDotDot' => [4, 1.5, 1, 1.5, 1, 1.5],
        _ => const [],
      });
    if (b.$1 == 'double') {
      final d = 0.8 * scale, dx = y1 == y2 ? 0.0 : d, dy = y1 == y2 ? d : 0.0;
      for (final k in [-1, 1]) {
        g
          ..setLineWidth(0.45 * scale)
          ..drawLine(x1 + dx * k, pageH - y1 - dy * k, x2 + dx * k, pageH - y2 - dy * k)
          ..strokePath();
      }
      return;
    }
    g
      ..drawLine(x1, pageH - y1, x2, pageH - y2)
      ..strokePath();
  }

  void _text(PdfGraphics g, _Look x, (double, double, double, double) b, (int, int)? at, Map<int, double> colX, int c1, int c2) {
    final l = x.l, k = scale;
    var size = (l.size ?? 11) * k;
    final base = PdfTextKit.isRtl(x.text) && !x.num;
    final color = x.cond?.font ?? x.color ?? l.color ?? '000000';
    final pad = 2.2 * k;
    final indent = l.indent * 6.8 * k;
    // «عام» في إكسل: العربي يمين والإنجليزي يسار والأرقام يمين (مهما كان اتجاه الورقة)، والمنطقي والخطأ في الوسط
    final h = switch (l.hAlign) { 'left' => -1, 'right' => 1, 'center' || 'centerContinuous' || 'distributed' => 0, _ => x.mid ? 0 : (x.num || base ? 1 : -1) };
    void put(String v, double x0, double y0, double sz) => t.draw(g, v, x0, y0, sz, bold: l.bold, italic: l.italic, underline: l.underline && !l.doubleUnderline, doubleUnderline: l.doubleUnderline, strike: l.strike, color: pdfHex(color));
    if (l.rotation != 0) {
      // 1..90 عكس عقرب الساعة، و91..180 معه، و255 حروف فوق بعضها
      final lines = x.text.split('\n');
      final a = l.rotation == 255 ? math.pi / 2 : (l.rotation <= 90 ? l.rotation : 90 - l.rotation) * math.pi / 180;
      final lh = size * 1.25;
      g
        ..saveContext()
        ..setTransform(Matrix4.translationValues(b.$1 + b.$3 / 2, pageH - b.$2 - b.$4 / 2, 0)..rotateZ(a));
      for (final (i, s) in lines.indexed) {
        final v = t.visual(s, rtl: base);
        put(v, -t.width(v, size, bold: l.bold) / 2, (lines.length / 2 - i - 1) * lh + size * 0.28, size);
      }
      g.restoreContext();
      return;
    }
    final room = math.max(2.0, b.$3 - pad * 2 - indent);
    List<String> lines;
    if (l.wrap) {
      lines = t.wrap(x.text, room + 0.5, size, bold: l.bold);
    } else {
      lines = [x.text.replaceAll('\n', ' ')];
    }
    final lh = size * 1.27;
    var vis = [for (final s in lines) t.visual(s, rtl: base)];
    var ws = [for (final v in vis) t.width(v, size, bold: l.bold)];
    var over = 0.0;
    if (!l.wrap && ws.first > room) {
      // النص الطويل يمتد فوق الخلايا الفارغة المجاورة مثل إكسل، والرقم لا يُقطع بل يصغر حتى يسع
      if (!x.num && !l.shrink && at != null) {
        final step = (h == 1) == rtl ? 1 : -1;
        var free = room;
        for (var c = at.$2 + step; c >= c1 && c <= c2 && free < ws.first; c += step) {
          final n = s.cell(at.$1, c);
          if (n != null && n.text.isNotEmpty || merges.any((m) => at.$1 >= m.$1 && at.$1 <= m.$3 && c >= m.$2 && c <= m.$4)) break;
          free += colW[c] * k;
        }
        over = h == 0 ? 0 : math.min(free, ws.first) - room;
        if (free < ws.first) {
          // لا يسع: يُقص عند آخر خلية فارغة
          var s1 = lines.first;
          while (s1.length > 1 && t.width(t.visual(s1, rtl: base), size, bold: l.bold) > free) {
            s1 = s1.substring(0, s1.length - 1);
          }
          vis = [t.visual(s1, rtl: base)];
          ws = [t.width(vis.first, size, bold: l.bold)];
        }
      } else {
        size *= math.max(0.25, room / ws.first);
        ws = [for (final v in vis) t.width(v, size, bold: l.bold)];
      }
    }
    final th = lines.length * lh;
    // المحاذاة العمودية (الافتراضي أسفل). النص الأطول من الصف يبدأ من أعلاه.
    final y = b.$2 + (th > b.$4 || l.vAlign == 'top' ? 0.5 * k : (l.vAlign == 'center' || l.vAlign == 'distributed' || l.vAlign == 'justify' ? (b.$4 - th) / 2 : b.$4 - th - 0.5 * k));
    final clip = l.wrap && th > b.$4 + lh * 0.4;
    if (clip) {
      g
        ..saveContext()
        ..drawRect(b.$1 - over, pageH - b.$2 - b.$4, b.$3 + over * 2, b.$4)
        ..clipPath();
    }
    for (var i = 0; i < vis.length; i++) {
      final x0 = h < 0 ? b.$1 + pad + indent : (h > 0 ? b.$1 + b.$3 - pad - indent - ws[i] : b.$1 + (b.$3 - ws[i]) / 2);
      final shift = l.script == null ? 0.0 : (l.script == 'superscript' ? size * 0.3 : -size * 0.12);
      put(vis[i], x0, pageH - (y + i * lh + lh * 0.76) + shift, l.script == null ? size : size * 0.66);
    }
    if (clip) g.restoreContext();
  }

  void _object(PdfDocument doc, PdfGraphics g, PdfPad pad, SheetObject o, (int, int, int, int) pg, List<int> rows, Map<int, double> colX, Map<int, double> rowY, (double, double, double, double) area) {
    // المكان بالنقاط من بداية الورقة
    double sum(List<double> l, int n) {
      var v = 0.0;
      for (var i = 0; i < n; i++) {
        v += i < l.length ? l[i] : (identical(l, colW) ? 48.0 : defaultH);
      }
      return v;
    }

    final x1 = sum(colW, o.c1) + o.dx1, y1 = sum(rowH, o.r1) + o.dy1;
    final w = (o.c2 != null ? sum(colW, o.c2!) + o.dx2 - x1 : o.w ?? 0) * scale, h = (o.r2 != null ? sum(rowH, o.r2!) + o.dy2 - y1 : o.h ?? 0) * scale;
    if (w <= 1 || h <= 1) return;
    final (r1, r2, c1, c2) = pg;
    final px = (x1 - sum(colW, c1)) * scale, py = (y1 - sum(rowH, r1)) * scale + rows.where((r) => r < r1).fold(0.0, (a, r) => a + rowH[r]) * scale;
    final pageWd = sum(colW, c2 + 1) - sum(colW, c1), pageHt = sum(rowH, r2 + 1) - sum(rowH, r1);
    if (px + w <= 0 || py + h <= 0 || px >= pageWd * scale || py >= pageHt * scale) return;
    final x = rtl ? area.$1 + area.$3 - px - w : area.$1 + px, y = area.$2 + py;
    g.saveContext();
    g
      ..drawRect(area.$1 - 2, pageH - area.$2 - area.$4 - 2, area.$3 + 4, area.$4 + 4)
      ..clipPath();
    if (o.chart != null) {
      drawChart(pad, o.chart!, x, y, w, h);
    } else {
      try {
        g.drawImage(PdfImage.file(doc, bytes: o.image!), x, pageH - y - h, w, h);
      } catch (_) {
        // صيغة صورة لا يدعمها PDF (EMF مثلاً): تُترك مكانها فارغاً
      }
    }
    g.restoreContext();
  }

  void _headerFooter(PdfGraphics g, int number, int total) {
    final hf = s.doc.rootElement.childElements.where((e) => e.localName == 'headerFooter').firstOrNull;
    if (hf == null) return;
    for (final (name, head) in [('oddHeader', true), ('oddFooter', false)]) {
      final raw = hf.childElements.where((e) => e.localName == name).map((e) => e.innerText).firstOrNull;
      if (raw == null || raw.isEmpty) continue;
      for (final (align, part) in headerParts(raw)) {
        final now = DateTime.now();
        var v = part.replaceAll('&&', '\u0001').replaceAll(RegExp(r'&"[^"]*"'), '').replaceAll(RegExp(r'&K[0-9A-Fa-f]{6}'), '');
        final sz = double.tryParse(RegExp(r'&(\d+)').firstMatch(v)?[1] ?? '') ?? 10;
        final bold = v.contains('&B');
        v = v.replaceAll(RegExp(r'&\d+'), '').replaceAll(RegExp('&[BIUESXYHO]'), '');
        v = v
            .replaceAll('&P', '$number')
            .replaceAll('&N', '$total')
            .replaceAll('&D', '${now.year}/${'${now.month}'.padLeft(2, '0')}/${'${now.day}'.padLeft(2, '0')}')
            .replaceAll('&T', '${'${now.hour}'.padLeft(2, '0')}:${'${now.minute}'.padLeft(2, '0')}')
            .replaceAll('&A', s.name)
            .replaceAll(RegExp('&[FZG]'), '')
            .replaceAll('\u0001', '&');
        final lines = outDigits(v).split('\n');
        for (final (i, line) in lines.indexed) {
          if (line.trim().isEmpty) continue;
          final vis = t.visual(line.trim(), rtl: PdfTextKit.isRtl(line)), w = t.width(vis, sz, bold: bold);
          final x = align < 0 ? left : (align > 0 ? pageW - right - w : (pageW - w) / 2);
          final edge = 0.3 * 72;
          final y = head ? pageH - math.min(edge, top * 0.6) - sz - i * sz * 1.3 : math.min(edge, bottom * 0.45) + (lines.length - 1 - i) * sz * 1.3;
          t.draw(g, vis, x, y, sz, bold: bold);
        }
      }
    }
  }
}

/// أقسام الرأس أو التذييل: (-1 يسار، 0 وسط، 1 يمين) ونصها.
List<(int, String)> headerParts(String raw) {
  final out = <(int, String)>[];
  final m = RegExp('&([LCR])').allMatches(raw.replaceAll('&&', '\u0002\u0002')).toList();
  if (m.isEmpty) return [(0, raw)];
  if (m.first.start > 0) out.add((0, raw.substring(0, m.first.start)));
  for (var i = 0; i < m.length; i++) {
    final text = raw.substring(m[i].end, i + 1 < m.length ? m[i + 1].start : raw.length);
    if (text.isNotEmpty) out.add((switch (m[i][1]) { 'L' => -1, 'R' => 1, _ => 0 }, text));
  }
  return out;
}
