import 'dart:typed_data';

import 'package:xml/xml.dart';

import 'excel_ops.dart' show dataRows, ensureXlsx, headerRow;
import 'formula_refs.dart';
import 'xlsx_pkg.dart';

/// رسم بياني حقيقي داخل ملف إكسل (يتحدث مع البيانات): أعمدة، أشرطة، خطوط، أو دائرة.
enum ChartKind { column, bar, line, pie }

extension ChartKindText on ChartKind {
  String get label => const {ChartKind.column: 'أعمدة', ChartKind.bar: 'أشرطة', ChartKind.line: 'خطوط', ChartKind.pie: 'دائرة'}[this]!;
}

String _x(String s) => xesc(s);

String _sheetRef(String name) => "'${name.replaceAll("'", "''")}'";

/// يضيف الرسم إلى الورقة [sheet]: [catCol] عمود التسميات، و[valCols] أعمدة الأرقام (الدائرة تأخذ الأول فقط).
Uint8List addChart(Uint8List bytes, int sheet, ChartKind kind, int catCol, List<int> valCols, {String title = ''}) {
  if (valCols.isEmpty) throw const FormatException('اختر عمود أرقام واحداً على الأقل');
  final pkg = XlsxPkg(ensureXlsx(bytes));
  final s = pkg.sheet(sheet);
  final h = headerRow(s);
  // صفوف البيانات المتتالية تحت العناوين
  // صفوف البيانات (بدون صف الإجمالي في الآخر)
  final data = dataRows(s);
  final last = data.isEmpty ? h : data.last;
  if (last == h) throw const FormatException('لا توجد بيانات تحت العناوين');
  final n = last - h;
  if (n > 500) throw const FormatException('البيانات أكثر من 500 صف: الرسم لن يكون مقروءاً. استخرج جزءاً منها أولاً');
  final sn = _sheetRef(s.name);
  String abs(int r, int c) => '\$${colLetters(c)}\$${r + 1}';
  final cats = [for (var r = h + 1; r <= last; r++) s.text(r, catCol)];
  final series = kind == ChartKind.pie ? [valCols.first] : valCols;
  final ser = StringBuffer();
  for (var i = 0; i < series.length; i++) {
    final c = series[i];
    final vals = [for (var r = h + 1; r <= last; r++) s.cell(r, c)?.number];
    ser.write('<c:ser><c:idx val="$i"/><c:order val="$i"/>'
        '<c:tx><c:strRef><c:f>$sn!${abs(h, c)}</c:f><c:strCache><c:ptCount val="1"/><c:pt idx="0"><c:v>${_x(s.text(h, c))}</c:v></c:pt></c:strCache></c:strRef></c:tx>'
        '${kind == ChartKind.line ? '<c:marker><c:symbol val="circle"/><c:size val="6"/></c:marker>' : ''}'
        '<c:cat><c:strRef><c:f>$sn!${abs(h + 1, catCol)}:${abs(last, catCol)}</c:f><c:strCache><c:ptCount val="$n"/>'
        '${[for (var k = 0; k < n; k++) '<c:pt idx="$k"><c:v>${_x(cats[k])}</c:v></c:pt>'].join()}</c:strCache></c:strRef></c:cat>'
        '<c:val><c:numRef><c:f>$sn!${abs(h + 1, c)}:${abs(last, c)}</c:f><c:numCache><c:formatCode>General</c:formatCode><c:ptCount val="$n"/>'
        '${[for (var k = 0; k < n; k++) if (vals[k] != null) '<c:pt idx="$k"><c:v>${vals[k]}</c:v></c:pt>'].join()}</c:numCache></c:numRef></c:val>'
        '${kind == ChartKind.line ? '<c:smooth val="0"/>' : ''}</c:ser>');
  }
  const ax1 = 50010, ax2 = 50020;
  final axes = '<c:catAx><c:axId val="$ax1"/><c:scaling><c:orientation val="minMax"/></c:scaling><c:delete val="0"/><c:axPos val="${kind == ChartKind.bar ? 'l' : 'b'}"/>'
      '<c:numFmt formatCode="General" sourceLinked="1"/><c:majorTickMark val="out"/><c:minorTickMark val="none"/><c:tickLblPos val="nextTo"/><c:crossAx val="$ax2"/><c:crosses val="autoZero"/><c:auto val="1"/><c:lblAlgn val="ctr"/><c:lblOffset val="100"/><c:noMultiLvlLbl val="0"/></c:catAx>'
      '<c:valAx><c:axId val="$ax2"/><c:scaling><c:orientation val="minMax"/></c:scaling><c:delete val="0"/><c:axPos val="${kind == ChartKind.bar ? 'b' : 'l'}"/><c:majorGridlines/>'
      '<c:numFmt formatCode="General" sourceLinked="1"/><c:majorTickMark val="out"/><c:minorTickMark val="none"/><c:tickLblPos val="nextTo"/><c:crossAx val="$ax1"/><c:crosses val="autoZero"/><c:crossBetween val="between"/></c:valAx>';
  final plot = switch (kind) {
    ChartKind.column || ChartKind.bar => '<c:barChart><c:barDir val="${kind == ChartKind.bar ? 'bar' : 'col'}"/><c:grouping val="clustered"/><c:varyColors val="0"/>$ser'
        '<c:gapWidth val="150"/><c:axId val="$ax1"/><c:axId val="$ax2"/></c:barChart>$axes',
    ChartKind.line => '<c:lineChart><c:grouping val="standard"/><c:varyColors val="0"/>$ser<c:marker val="1"/><c:axId val="$ax1"/><c:axId val="$ax2"/></c:lineChart>$axes',
    ChartKind.pie => '<c:pieChart><c:varyColors val="1"/>$ser<c:firstSliceAng val="0"/></c:pieChart>',
  };
  final t = title.trim().isEmpty ? (series.length == 1 ? s.text(h, series.first) : s.name) : title.trim();
  final chartXml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<c:chartSpace xmlns:c="http://schemas.openxmlformats.org/drawingml/2006/chart" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
      'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><c:roundedCorners val="0"/><c:chart>'
      '<c:title><c:tx><c:rich><a:bodyPr/><a:lstStyle/><a:p><a:pPr><a:defRPr sz="1400" b="1"/></a:pPr><a:r><a:rPr lang="ar-IQ" sz="1400" b="1"/><a:t>${_x(t)}</a:t></a:r></a:p></c:rich></c:tx><c:overlay val="0"/></c:title>'
      '<c:autoTitleDeleted val="0"/><c:plotArea><c:layout/>$plot</c:plotArea>'
      '<c:legend><c:legendPos val="${kind == ChartKind.pie ? 'r' : 'b'}"/><c:overlay val="0"/></c:legend><c:plotVisOnly val="1"/><c:dispBlanksAs val="gap"/></c:chart></c:chartSpace>';
  final chartPath = pkg.freeName('xl/charts', 'chart', 'xml');
  pkg.setXml(chartPath, XmlDocument.parse(chartXml));
  pkg.ensureOverride(chartPath, 'application/vnd.openxmlformats-officedocument.drawingml.chart+xml');

  // الرسم بجانب البيانات
  final fromCol = s.maxCol + 2, fromRow = h;
  final anchorXml = '<xdr:twoCellAnchor xmlns:xdr="http://schemas.openxmlformats.org/drawingml/2006/spreadsheetDrawing" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">'
      '<xdr:from><xdr:col>$fromCol</xdr:col><xdr:colOff>0</xdr:colOff><xdr:row>$fromRow</xdr:row><xdr:rowOff>0</xdr:rowOff></xdr:from>'
      '<xdr:to><xdr:col>${fromCol + 8}</xdr:col><xdr:colOff>0</xdr:colOff><xdr:row>${fromRow + 18}</xdr:row><xdr:rowOff>0</xdr:rowOff></xdr:to>'
      '<xdr:graphicFrame macro=""><xdr:nvGraphicFramePr><xdr:cNvPr id="__ID__" name="رسم بياني __ID__"/><xdr:cNvGraphicFramePr/></xdr:nvGraphicFramePr>'
      '<xdr:xfrm><a:off x="0" y="0"/><a:ext cx="0" cy="0"/></xdr:xfrm><a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/chart">'
      '<c:chart xmlns:c="http://schemas.openxmlformats.org/drawingml/2006/chart" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" r:id="__RID__"/>'
      '</a:graphicData></a:graphic></xdr:graphicFrame><xdr:clientData/></xdr:twoCellAnchor>';
  final sheetPath = pkg.sheets[sheet].path;
  final drawingEl = s.doc.rootElement.childElements.where((e) => e.localName == 'drawing').firstOrNull;
  String drawingPath;
  XmlDocument drawing;
  if (drawingEl != null) {
    final rid = drawingEl.attributes.firstWhere((a) => a.name.local == 'id').value;
    drawingPath = pkg.relTargets(sheetPath)[rid]!;
    drawing = pkg.xml(drawingPath)!;
  } else {
    drawingPath = pkg.freeName('xl/drawings', 'drawing', 'xml');
    drawing = XmlDocument.parse('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<xdr:wsDr xmlns:xdr="http://schemas.openxmlformats.org/drawingml/2006/spreadsheetDrawing" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"/>');
    pkg.setXml(drawingPath, drawing);
    pkg.ensureOverride(drawingPath, 'application/vnd.openxmlformats-officedocument.drawing+xml');
    final rid = pkg.addRel(sheetPath, XlsxPkg.relDrawing, '../drawings/${drawingPath.split('/').last}');
    final root = s.doc.rootElement;
    if (!root.attributes.any((a) => a.name.qualified == 'xmlns:r')) root.attributes.add(XmlAttribute(XmlName.fromString('xmlns:r'), XlsxPkg.nsR));
    s.element('drawing').attributes.add(XmlAttribute(XmlName.fromString('r:id'), rid));
  }
  final chartRid = pkg.addRel(drawingPath, XlsxPkg.relChart, '../charts/${chartPath.split('/').last}');
  var maxId = 1;
  for (final e in drawing.descendants.whereType<XmlElement>().where((e) => e.localName == 'cNvPr')) {
    final v = int.tryParse(e.getAttribute('id') ?? '') ?? 0;
    if (v >= maxId) maxId = v + 1;
  }
  final anchor = XmlDocument.parse(anchorXml.replaceAll('__ID__', '$maxId').replaceAll('__RID__', chartRid)).rootElement.copy();
  drawing.rootElement.children.add(anchor);
  return pkg.save();
}
