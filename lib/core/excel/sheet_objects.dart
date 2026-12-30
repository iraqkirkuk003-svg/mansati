import 'dart:math' as math;
import 'dart:typed_data';

import 'package:xml/xml.dart';

import '../draw/chart_draw.dart';
import 'formula_refs.dart';
import 'xlsx_edit.dart';
import 'xlsx_pkg.dart';
import 'xlsx_styles.dart';

/// صورة أو رسم بياني فوق خلايا الورقة، ومكانه بالخلايا (العمود/الصف وإزاحة بالنقاط).
class SheetObject {
  SheetObject(this.element, this.r1, this.c1, this.dx1, this.dy1, {this.r2, this.c2, this.dx2 = 0, this.dy2 = 0, this.w, this.h, this.image, this.chart, this.chartPath, this.name = ''});
  final XmlElement element;
  final int r1, c1;
  final double dx1, dy1, dx2, dy2;
  final int? r2, c2;

  /// الحجم بالنقاط إذا لم يكن له خلية نهاية.
  final double? w, h;
  final Uint8List? image;
  final ChartModel? chart;
  final String? chartPath;
  final String name;
}

const _emu = 12700.0;

XmlElement? _kid(XmlElement? e, String n) => e?.childElements.where((c) => c.localName == n).firstOrNull;
XmlElement? _deep(XmlElement? e, String n) => e?.descendants.whereType<XmlElement>().where((c) => c.localName == n).firstOrNull;

/// مسار رسوم الورقة، أو null.
String? drawingPath(XSheet s) {
  final d = _kid(s.doc.rootElement, 'drawing');
  final id = d?.attributes.where((a) => a.name.local == 'id').map((a) => a.value).firstOrNull;
  return id == null ? null : s.pkg.relTargets(s.pkg.sheets[s.index].path)[id];
}

List<SheetObject> sheetObjects(XSheet s) {
  final path = drawingPath(s);
  final doc = path == null ? null : s.pkg.xml(path);
  if (doc == null) return const [];
  final rels = s.pkg.relTargets(path!);
  final out = <SheetObject>[];
  for (final a in doc.rootElement.childElements) {
    if (!a.localName.endsWith('Anchor')) continue;
    double n(XmlElement? e, String k) => double.tryParse(_kid(e, k)?.innerText ?? '') ?? 0;
    final from = _kid(a, 'from'), to = _kid(a, 'to'), ext = _kid(a, 'ext'), pos = _kid(a, 'pos');
    String? rid(XmlElement? e, String attr) => e?.attributes.where((x) => x.name.local == attr && x.name.prefix != null).map((x) => x.value).firstOrNull;
    Uint8List? image;
    ChartModel? chart;
    String? chartPath;
    final pic = _kid(a, 'pic'), frame = _kid(a, 'graphicFrame');
    if (pic != null) {
      final t = rels[rid(_deep(pic, 'blip'), 'embed')];
      image = t == null ? null : s.pkg.parts[t];
    } else if (frame != null) {
      chartPath = rels[rid(_deep(frame, 'chart'), 'id')];
      if (chartPath != null) chart = readChart(s, chartPath);
    }
    if (image == null && chart == null) continue;
    double e(String k) => (double.tryParse(ext?.getAttribute(k) ?? '') ?? 0) / _emu;
    out.add(SheetObject(
      a,
      from == null ? 0 : n(from, 'row').toInt(),
      from == null ? 0 : n(from, 'col').toInt(),
      from == null ? (double.tryParse(pos?.getAttribute('x') ?? '') ?? 0) / _emu : n(from, 'colOff') / _emu,
      from == null ? (double.tryParse(pos?.getAttribute('y') ?? '') ?? 0) / _emu : n(from, 'rowOff') / _emu,
      r2: to == null ? null : n(to, 'row').toInt(),
      c2: to == null ? null : n(to, 'col').toInt(),
      dx2: n(to, 'colOff') / _emu,
      dy2: n(to, 'rowOff') / _emu,
      w: ext == null ? null : e('cx'),
      h: ext == null ? null : e('cy'),
      image: image,
      chart: chart,
      chartPath: chartPath,
      name: _deep(a, 'cNvPr')?.getAttribute('name') ?? '',
    ));
  }
  return out;
}

/// يحذف الصورة أو الرسم من الورقة.
void removeSheetObject(XSheet s, SheetObject o) {
  o.element.parentElement?.children.remove(o.element);
}

/// ينقل الصورة أو الرسم إلى خلية بحجم جديد بالنقاط.
void placeSheetObject(SheetObject o, int r, int c, double dx, double dy, double w, double h) {
  final e = o.element, xdr = e.name.prefix ?? 'xdr';
  String emu(double v) => '${(math.max(0, v) * _emu).round()}';
  XmlElement el(String n, [List<XmlNode> kids = const [], List<XmlAttribute> a = const []]) => XmlElement(XmlName.fromString('$xdr:$n'), a, kids);
  final keep = [for (final k in e.childElements) if (!const {'from', 'to', 'ext', 'pos'}.contains(k.localName)) k.copy()];
  final n = el('oneCellAnchor', [
    el('from', [el('col', [XmlText('$c')]), el('colOff', [XmlText(emu(dx))]), el('row', [XmlText('$r')]), el('rowOff', [XmlText(emu(dy))])]),
    el('ext', [], [XmlAttribute(XmlName('cx'), emu(math.max(6, w))), XmlAttribute(XmlName('cy'), emu(math.max(6, h)))]),
    ...keep,
  ], [for (final a in e.attributes) if (a.name.local != 'editAs') a.copy()]);
  final p = e.parentElement!;
  p.children[p.children.indexOf(e)] = n;
}

/// يقرأ الرسم البياني. القيم من خلايا الملف الحالية (فيتحدث الرسم مع التعديل)، وإلا من نسختها المحفوظة داخل الرسم.
ChartModel? readChart(XSheet s, String path) {
  final st = XStyles(s.pkg);
  final root = s.pkg.xml(path)?.rootElement;
  List<XCell?>? cells(String? f) {
    if (f == null || f.isEmpty) return null;
    final bang = f.lastIndexOf('!');
    var sheet = s;
    if (bang > 0) {
      var name = f.substring(0, bang);
      if (name.startsWith("'") && name.endsWith("'")) name = name.substring(1, name.length - 1).replaceAll("''", "'");
      final i = s.pkg.sheets.indexWhere((x) => x.name.toLowerCase() == name.toLowerCase());
      if (i < 0) return null;
      if (i != s.index) sheet = s.pkg.sheet(i);
    }
    final r = parseRange(f.substring(bang + 1).replaceAll(r'$', ''));
    if (r == null || (r.$3 - r.$1 + 1) * (r.$4 - r.$2 + 1) > 20000) return null;
    return [for (var y = r.$1; y <= r.$3; y++) for (var x = r.$2; x <= r.$4; x++) sheet.cell(y, x)];
  }

  return root == null ? null : chartOf(root, theme: st.theme, cells: cells, shown: (x) => formatValue(x.text, st.look(x.style ?? 0).numFmt));
}

/// رسم بياني من XML (إكسل أو وورد أو بوربوينت). بلا [cells] تُستعمل القيم المحفوظة داخله.
ChartModel? chartOf(XmlElement root, {required List<String> theme, bool framed = true, List<XCell?>? Function(String? f)? cells, String Function(XCell x)? shown}) {
  final chart = _kid(root, 'chart'), area = _kid(chart, 'plotArea');
  if (area == null) return null;
  final plot = area.childElements.where((e) => e.localName.endsWith('Chart')).firstOrNull;
  if (plot == null) return null;
  String? val(XmlElement? e, String n) => _kid(e, n)?.getAttribute('val');
  final grouping = val(plot, 'grouping') ?? '';
  final stacked = grouping.contains('tacked'), bar = val(plot, 'barDir') == 'bar';
  final type = switch (plot.localName) {
    'barChart' || 'bar3DChart' => bar ? (stacked ? ChartType.stackedBar : ChartType.bar) : (stacked ? ChartType.stacked : ChartType.column),
    'lineChart' || 'line3DChart' => ChartType.line,
    'areaChart' || 'area3DChart' => ChartType.area,
    'pieChart' || 'pie3DChart' || 'ofPieChart' => ChartType.pie,
    'doughnutChart' => ChartType.doughnut,
    'scatterChart' => ChartType.scatter,
    _ => null,
  };
  if (type == null) return null;
  String? color(XmlElement? sp) {
    final f = _kid(sp, 'solidFill') ?? _kid(_kid(sp, 'ln'), 'solidFill');
    final c = f?.childElements.firstOrNull;
    if (c?.localName == 'srgbClr') return c!.getAttribute('val')?.toUpperCase();
    if (c?.localName == 'schemeClr') {
      const names = ['lt1', 'dk1', 'lt2', 'dk2', 'accent1', 'accent2', 'accent3', 'accent4', 'accent5', 'accent6'];
      final i = names.indexOf(c!.getAttribute('val') ?? '');
      return i < 0 ? null : theme[i];
    }
    return null;
  }

  List<String> cached(XmlElement? e) {
    final pts = [for (final p in e?.descendants.whereType<XmlElement>() ?? const <XmlElement>[]) if (p.localName == 'pt') p];
    final n = int.tryParse(_deep(e, 'ptCount')?.getAttribute('val') ?? '') ?? pts.length;
    final out = List.filled(n.clamp(0, 20000), '');
    for (final p in pts) {
      final i = int.tryParse(p.getAttribute('idx') ?? '') ?? -1;
      if (i >= 0 && i < out.length) out[i] = _kid(p, 'v')?.innerText ?? '';
    }
    return out;
  }

  List<String> texts(XmlElement? e) {
    final c = cells?.call(_deep(e, 'f')?.innerText);
    return c == null ? cached(e) : [for (final x in c) x == null ? '' : shown?.call(x) ?? x.text];
  }

  List<double?> nums(XmlElement? e) {
    final c = cells?.call(_deep(e, 'f')?.innerText);
    return c == null ? [for (final v in cached(e)) double.tryParse(v)] : [for (final x in c) x?.number?.toDouble()];
  }

  final sers = plot.childElements.where((e) => e.localName == 'ser').toList();
  final series = [
    for (final q in sers)
      ChartSeries(
        texts(_kid(q, 'tx')).join(' ').trim().isEmpty ? (_deep(_kid(q, 'tx'), 'v')?.innerText ?? '') : texts(_kid(q, 'tx')).join(' ').trim(),
        nums(_kid(q, 'val') ?? _kid(q, 'yVal')),
        xs: type == ChartType.scatter ? nums(_kid(q, 'xVal')) : const [],
        color: color(_kid(q, 'spPr')),
      ),
  ];
  final titleEl = _kid(chart, 'title');
  var title = [for (final t in titleEl?.descendants.whereType<XmlElement>() ?? const <XmlElement>[]) if (t.localName == 't') t.innerText].join();
  if (title.isEmpty && titleEl != null) title = texts(_kid(titleEl, 'tx')).join(' ');
  if (title.isEmpty && val(chart, 'autoTitleDeleted') != '1' && series.length == 1) title = series.first.name;
  final legend = _kid(chart, 'legend');
  final space = root.localName == 'chartSpace' ? root : root.childElements.firstOrNull;
  final labels = [plot, ...sers].map((e) => _kid(e, 'dLbls')).whereType<XmlElement>();
  final size = double.tryParse(_deep(_kid(space, 'txPr'), 'defRPr')?.getAttribute('sz') ?? '');
  return ChartModel(
    type: type,
    title: title,
    cats: sers.isEmpty ? const [] : texts(_kid(sers.first, 'cat')),
    series: series,
    legend: legend == null ? null : (val(legend, 'legendPos') ?? 'r').replaceFirst('tr', 'r'),
    pointColors: {
      if (sers.isNotEmpty)
        for (final d in sers.first.childElements.where((e) => e.localName == 'dPt'))
          if (color(_kid(d, 'spPr')) case final c?) int.tryParse(val(d, 'idx') ?? '') ?? 0: c,
    },
    percent: grouping == 'percentStacked',
    labels: labels.any((e) => val(e, 'showVal') == '1'),
    shares: labels.any((e) => val(e, 'showPercent') == '1'),
    palette: theme.length < 10 ? chartPalette : [...theme.sublist(4, 10), ...chartPalette.skip(6)],
    frame: _kid(_kid(space, 'spPr'), 'ln') == null ? framed : _kid(_kid(_kid(space, 'spPr'), 'ln'), 'noFill') == null,
    fill: _kid(space, 'spPr') == null ? framed : _kid(_kid(space, 'spPr'), 'noFill') == null,
    size: size == null ? null : size / 100,
  );
}
