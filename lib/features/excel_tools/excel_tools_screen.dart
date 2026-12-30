import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/ai/groq_client.dart';
import '../../core/archive/archive_text.dart' show showNumber;
import '../../core/excel/excel_analyze.dart';
import '../../core/excel/excel_chart.dart';
import '../../core/excel/excel_ops.dart';
import '../../core/excel/formula_refs.dart';
import '../../core/excel/xlsx_pkg.dart';
import '../../core/file_kind.dart';
import '../../core/file_store.dart';
import '../../core/ooxml/spreadsheet.dart' show parseSpreadsheet;
import '../../core/tables/docx_builder.dart' show buildDocx;
import '../ai/ai_screen.dart';
import '../common/output.dart';
import '../common/pick.dart';
import '../print/print_options_screen.dart' show printFile;
import '../excel_editor/excel_editor_screen.dart' show openExcelEditor;
import '../common/ui.dart';
import '../converter/converter_screen.dart';
import '../video_tools/video_tools_screen.dart' show MediaToolCard;
import 'excel_new_screen.dart';

/// قسم إكسل: إنشاء وتحويل، تعديل وتنسيق، تنظيف البيانات، الملفات والأوراق، والتحليل والمقارنة.

class ExcelTool {
  const ExcelTool(this.id, this.icon, this.title, this.help, this.run, {this.batch = false});
  final String id;
  final IconData icon;
  final String title, help;
  final Future<void> Function(BuildContext) run;
  final bool batch;
}

Future<void> _push(BuildContext c, Widget w) => Navigator.push(c, MaterialPageRoute(builder: (_) => w));

final excelToolGroups = <(String, List<ExcelTool>)>[
  ('الإنشاء والتحويل', [
    ExcelTool('new', Icons.grid_on_rounded, 'إنشاء جدول جديد', 'تكتب العناوين والبيانات، ويُحفظ ملفاً منسقاً مع صف إجمالي بمعادلات إن أردت.', (c) => _push(c, const ExcelNewScreen())),
    ExcelTool('convert', Icons.transform_rounded, 'تحويل من وإلى إكسل', 'PDF ووورد إلى إكسل، وإكسل إلى PDF ووورد وCSV.', (c) => _push(c, const ConverterScreen())),
    ExcelTool('images', Icons.photo_camera_rounded, 'الجداول المصوّرة إلى إكسل', 'صورة كشف أو جدول تصير ملف إكسل قابلاً للتعديل (يحتاج إنترنت).', (c) => _push(c, const AiScreen(tools: AiScreen.tableTools, title: 'جداول الصور'))),
  ]),
  ('التعديل والتنسيق', [
    ExcelTool('edit', Icons.edit_note_rounded, 'المحرر المتكامل', 'الخطوط والأحجام والألوان وتظليل الخلايا والحدود والمحاذاة وتنسيق الأرقام، الدمج، الفرز والتصفية، تمييز المكرر، البحث والاستبدال، إدراج وحذف صفوف وأعمدة، والمعادلات.', (c) async {
      final f = await _pickExcel(c, multiple: false, title: 'اختر الجدول للتحرير');
      if (f.isNotEmpty && c.mounted) await openExcelEditor(c, file: f.first);
    }),
    ExcelTool('format', Icons.format_paint_rounded, 'تنسيق الجدول', 'عناوين عريضة بخلفية، حدود، عرض أعمدة مناسب، تثبيت العناوين، وزر تصفية.', _format, batch: true),
    ExcelTool('totals', Icons.functions_rounded, 'المعادلات التلقائية', 'صف إجمالي و/أو عمود إجمالي (مجموع، معدل، عدد، أصغر، أكبر) بمعادلات حقيقية.', _totals, batch: true),
    ExcelTool('chart', Icons.bar_chart_rounded, 'رسم بياني', 'أعمدة أو أشرطة أو خطوط أو دائرة داخل الملف، ويتحدث مع البيانات.', _chart),
    ExcelTool('merge_cells', Icons.call_merge_rounded, 'دمج الخلايا وفصلها', 'دمج نطاق، أو فك كل الدمج، أو دمج القيم المتكررة المتجاورة في عمود.', _mergeCells),
    ExcelTool('text_cols', Icons.view_column_rounded, 'تحويل النص إلى أعمدة', 'يقسم نص العمود بفاصل (مسافة، فاصلة، شرطة...) إلى أعمدة جديدة.', _textToCols),
  ]),
  ('تنظيف البيانات', [
    ExcelTool('empty', Icons.cleaning_services_rounded, 'حذف الصفوف والأعمدة الفارغة', 'يحذفها ويعدّل المعادلات والدمج تلقائياً.', _removeEmpty, batch: true),
    ExcelTool('dupes', Icons.copy_all_rounded, 'إزالة البيانات المكررة', 'الصف كله أو حسب أعمدة تختارها، ويبقى أول ظهور.', _dedupe, batch: true),
    ExcelTool('sort', Icons.sort_rounded, 'ترتيب وفرز البيانات', 'تصاعدي أو تنازلي حسب عمود أو عمودين، والعناوين تبقى بمكانها.', _sort, batch: true),
    ExcelTool('extract', Icons.filter_alt_rounded, 'تصفية واستخراج بيانات', 'الصفوف التي تطابق شروطك والأعمدة التي تختارها في ملف جديد.', _extract),
    ExcelTool('search', Icons.manage_search_rounded, 'البحث داخل الجداول', 'في كل الأوراق وعدة ملفات، مع الصف والخلية لكل نتيجة.', _search),
  ]),
  ('الملفات والأوراق', [
    ExcelTool('merge_files', Icons.merge_rounded, 'دمج عدة ملفات إكسل', 'كل الأوراق في ملف واحد بتنسيقها، أو كل الصفوف في ورقة واحدة حسب العناوين.', _mergeFiles),
    ExcelTool('stack', Icons.layers_rounded, 'دمج أوراق العمل', 'صفوف أوراق الملف تحت بعضها في ورقة جديدة، والأعمدة تُطابق بالعناوين.', _stackSheets),
    ExcelTool('batch', Icons.dynamic_feed_rounded, 'معالجة عدة ملفات دفعة واحدة', 'تختار الخطوات (حذف الفارغ، المكرر، فك الدمج، المعادلات إلى قيم، التنسيق) وتُطبَّق على كل الملفات بالترتيب.', _batchSteps, batch: true),
    ExcelTool('print', Icons.print_rounded, 'طباعة الجداول', 'أوراق محددة أو نطاق خلايا مثل A1:D20، والصفحات، وحجم الورق والاتجاه والهوامش والألوان والنسخ.', (c) async {
      final f = await _pickExcel(c, multiple: false, title: 'اختر ملف الإكسل للطباعة');
      if (f.isNotEmpty && c.mounted) await printFile(c, f.first);
    }),
    ExcelTool('split', Icons.call_split_rounded, 'تقسيم أوراق العمل', 'كل ورقة في ملف، أو ورقة لكل قيمة في عمود (مثلاً لكل قسم).', _split),
  ]),
  ('التحليل والمقارنة', [
    ExcelTool('report', Icons.summarize_rounded, 'تلخيص الجداول وإعداد التقارير', 'لكل عمود: المجموع والمعدل والأصغر والأكبر والأكثر تكراراً، في تقرير إكسل ووورد.', _report, batch: true),
    ExcelTool('ai', Icons.insights_rounded, 'تحليل البيانات بالذكاء الاصطناعي', 'ملاحظات واتجاهات وأرقام لافتة في تقرير مكتوب (يحتاج إنترنت).', _aiAnalyze),
    ExcelTool('compare', Icons.compare_rounded, 'مقارنة ملفين', 'خلية بخلية أو حسب عمود مفتاح، مع تقرير ونسخة مظللة بالفروقات.', _compare),
  ]),
];

class ExcelToolsScreen extends StatelessWidget {
  const ExcelToolsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('أدوات إكسل')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        for (final (group, tools) in excelToolGroups) ...[
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 4, top: 8, bottom: 10),
            child: Text(group, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800, color: cs.primary)),
          ),
          TileGrid(minWidth: 300, children: [
            for (final t in tools) MediaToolCard(key: Key('exceltool_${t.id}'), icon: t.icon, title: t.title, help: t.help, batch: t.batch, onTap: () => t.run(context)),
          ]),
          const SizedBox(height: 10),
        ],
      ]),
    );
  }
}

// ---------------- أدوات مشتركة ----------------

// العمل الثقيل بعامل منفصل: دوال عامة حتى لا يُنقل معها شيء من الواجهة.
Future<(Uint8List, int)> _sheetsIso(Uint8List b, List<int>? sheets, int Function(XSheet) op) => Isolate.run(() => onSheets(b, sheets, op));
Future<(List<String>, List<List<String>>)> _infoIso(Uint8List b) => Isolate.run(() => _sheetInfoSync(b));
Future<Uint8List> _chartIso(Uint8List b, int sheet, ChartKind k, int cat, List<int> vals, String t) => Isolate.run(() => addChart(b, sheet, k, cat, vals, title: t));
Future<(Uint8List, int)> _extractIso(Uint8List b, int sheet, List<RowCond> conds, bool all, List<int>? cols) =>
    Isolate.run(() => extractRows(b, sheet, conds, all: all, columns: cols));
Future<XlsxWorkbookLite> _parseIso(Uint8List b) => Isolate.run(() => XlsxWorkbookLite.of(b));
Future<(Uint8List, int)> _mergeIso(List<(String, Uint8List)> files, bool stack) => Isolate.run(() => mergeWorkbooks(files, stack: stack));
Future<(Uint8List, int)> _stackIso(Uint8List b, List<int> sheets) => Isolate.run(() => stackSheets(b, sheets));
Future<List<(String, Uint8List)>> _splitSheetsIso(Uint8List b) => Isolate.run(() => splitSheets(b));
Future<Uint8List> _splitColIso(Uint8List b, int sheet, int col) => Isolate.run(() => splitByColumn(b, sheet, col));
Future<(Uint8List, String)> _reportIso(Uint8List b) => Isolate.run(() {
      final st = tableStats(b);
      return (statsReportXlsx(st), statsText(st));
    });
Future<(String, String)> _statsIso(Uint8List b) => Isolate.run(() => (statsText(tableStats(b)), sampleCsv(b)));
Future<(XCompare, Uint8List, Uint8List)> _compareIso(Uint8List a, Uint8List b, int? key, String na, String nb) => Isolate.run(() {
      final c = compareWorkbooks(a, b, keyCol: key);
      final (rep, marked) = compareReports(c, b, na, nb);
      return (c, rep, marked);
    });

// عمليات الأوراق تُبنى بدوال عامة حتى لا تحمل معها شيئاً من الشاشة إلى العامل
int Function(XSheet) _totalsOp(AggFn f, bool row, bool col) => (s) => addTotals(s, f, row: row, column: col);
int Function(XSheet) _dedupeOp(List<int>? keys) => (s) => removeDuplicates(s, keys: keys);
int Function(XSheet) _sortOp(List<(int, bool)> cols) => (s) => sortRows(s, cols);
int Function(XSheet) _rangeOp(String ref) => (s) {
      mergeRange(s, ref);
      return 1;
    };
int Function(XSheet) _runsOp(int col) => (s) => mergeEqualRuns(s, col);
int Function(XSheet) _unmergeOp(bool fill) => (s) => unmergeAll(s, fill: fill);
int Function(XSheet) _ttcOp(int col, String sep) => (s) => textToColumns(s, col, sep);

/// قيم الأوراق فقط (تنتقل بين العوامل).
class XlsxWorkbookLite {
  XlsxWorkbookLite(this.sheets);
  final List<(String, List<List<String>>)> sheets;
  static XlsxWorkbookLite of(Uint8List b) => XlsxWorkbookLite([for (final s in parseSpreadsheet(b).sheets) (s.name, s.rows)]);
}

void _snack(BuildContext context, String t) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(t)));

Future<List<StoredFile>> _pickExcel(BuildContext context, {bool multiple = true, String? title}) =>
    pickStoredFiles(context, kinds: {FileKind.excel}, multiple: multiple, title: title ?? (multiple ? 'اختر ملف إكسل أو أكثر' : 'اختر ملف إكسل'));

/// يطبّق عملية على أوراق كل ملف ويحفظ النواتج. [allSheets] = كل الأوراق، وإلا الورقة الأولى.
Future<void> _batch(BuildContext context, List<StoredFile> files, String title, String suffix, int Function(XSheet) op, {bool allSheets = true, String unit = ''}) async {
  var total = 0;
  final out = await runTask<List<(String, Uint8List)>>(context, 'جارٍ تنفيذ «$title»…', (task) async {
    final res = <(String, Uint8List)>[];
    for (var i = 0; i < files.length; i++) {
      task.check();
      task.update(i, files.length, prettyName(files[i].name));
      final b = await File(files[i].path).readAsBytes();
      final (bytes, n) = await _sheetsIso(b, allSheets ? null : const [0], op);
      total += n;
      res.add(('${baseName(files[i].name)} ($suffix).xlsx', bytes));
    }
    return res;
  });
  if (out == null || !context.mounted) return;
  await deliverOutputs(context, out, op: title, changes: ['${showNumber('${files.length}')} ملف', if (unit.isNotEmpty) '${showNumber('$total')} $unit']);
}

/// عناوين أعمدة ورقة (لاختيار الأعمدة).
Future<(List<String>, List<List<String>>)> _sheetInfo(Uint8List b) => _infoIso(b);

(List<String>, List<List<String>>) _sheetInfoSync(Uint8List b) {
      final wb = parseSpreadsheet(b);
      final names = [for (final s in wb.sheets) s.name];
      final heads = <List<String>>[];
      for (final s in wb.sheets) {
        var h = 0;
        while (h < s.rows.length && s.rows[h].every((c) => c.trim().isEmpty)) {
          h++;
        }
        heads.add(h < s.rows.length ? [for (var c = 0; c < s.maxCols; c++) s.rows[h][c].trim().isEmpty ? 'العمود ${colLetters(c)}' : s.rows[h][c].trim()] : const []);
      }
      return (names, heads);
}

/// نافذة اختيار الورقة والأعمدة.
class _ColumnsPick extends StatefulWidget {
  const _ColumnsPick({required this.title, required this.sheets, required this.heads, this.multi = false, this.minCols = 1, this.extra, this.note});
  final String title;
  final List<String> sheets;
  final List<List<String>> heads;
  final bool multi;
  final int minCols;
  final Widget Function(void Function(void Function()) setS)? extra;
  final String? note;
  @override
  State<_ColumnsPick> createState() => _ColumnsPickState();
}

class _ColumnsPickState extends State<_ColumnsPick> {
  int _sheet = 0;
  final _cols = <int>[];

  @override
  Widget build(BuildContext context) {
    final heads = widget.heads.isEmpty ? const <String>[] : widget.heads[_sheet];
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(18, 0, 18, 18 + MediaQuery.viewInsetsOf(context).bottom),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(widget.title, style: Theme.of(context).textTheme.titleLarge),
            if (widget.note != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(widget.note!, style: const TextStyle(fontSize: 12.5))),
            if (widget.sheets.length > 1) ...[
              const SizedBox(height: 10),
              const Text('الورقة:', style: TextStyle(fontWeight: FontWeight.w700)),
              Wrap(spacing: 8, runSpacing: 6, children: [
                for (var i = 0; i < widget.sheets.length; i++)
                  ChoiceChip(label: Text(widget.sheets[i]), selected: _sheet == i, onSelected: (_) => setState(() {
                        _sheet = i;
                        _cols.clear();
                      })),
              ]),
            ],
            const SizedBox(height: 10),
            Text(widget.multi ? 'الأعمدة (بالترتيب الذي تضغطه):' : 'العمود:', style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            if (heads.isEmpty) const Text('الورقة فارغة'),
            Wrap(spacing: 8, runSpacing: 6, children: [
              for (var c = 0; c < heads.length; c++)
                FilterChip(
                  key: Key('col_$c'),
                  label: Text(widget.multi && _cols.contains(c) ? '${showNumber('${_cols.indexOf(c) + 1}')}. ${heads[c]}' : heads[c]),
                  selected: _cols.contains(c),
                  onSelected: (v) => setState(() {
                    if (!widget.multi) _cols.clear();
                    v ? _cols.add(c) : _cols.remove(c);
                  }),
                ),
            ]),
            if (widget.extra != null) widget.extra!(setState),
            const SizedBox(height: 14),
            FilledButton.icon(
              key: const Key('cols_go'),
              onPressed: _cols.length < widget.minCols ? null : () => Navigator.pop(context, (_sheet, List.of(_cols))),
              icon: const Icon(Icons.check_rounded),
              label: const Text('تطبيق'),
            ),
          ]),
        ),
      ),
    );
  }
}

Future<(int, List<int>)?> _pickColumns(BuildContext context, Uint8List b, String title,
    {bool multi = false, int minCols = 1, Widget Function(void Function(void Function()))? extra, String? note}) async {
  final (sheets, heads) = await _sheetInfo(b);
  if (!context.mounted) return null;
  return showModalBottomSheet<(int, List<int>)>(
      context: context, isScrollControlled: true, builder: (_) => _ColumnsPick(title: title, sheets: sheets, heads: heads, multi: multi, minCols: minCols, extra: extra, note: note));
}

// ---------------- التنسيق والمعادلات والرسم ----------------

Future<void> _format(BuildContext context) async {
  final files = await _pickExcel(context);
  if (files.isEmpty || !context.mounted) return;
  await _batch(context, files, 'تنسيق الجدول', 'منسّق', _formatOp);
}

int _formatOp(XSheet s) => formatTable(s);

/// خطوات المعالجة الجماعية بالترتيب الثابت.
const batchStepLabels = {
  'empty': 'حذف الصفوف والأعمدة الفارغة',
  'dupes': 'إزالة الصفوف المكررة',
  'unmerge': 'فك دمج الخلايا (تعبئة القيمة)',
  'values': 'تحويل المعادلات إلى قيم',
  'format': 'تنسيق الجدول',
};

int Function(XSheet) batchStepsOp(List<String> steps) => (s) {
      var n = 0;
      for (final k in batchStepLabels.keys) {
        if (!steps.contains(k)) continue;
        n += switch (k) {
          'empty' => removeEmpty(s),
          'dupes' => removeDuplicates(s),
          'unmerge' => unmergeAll(s, fill: true),
          'values' => formulasToValues(s),
          _ => formatTable(s),
        };
      }
      return n;
    };

Future<void> _batchSteps(BuildContext context) async {
  final files = await _pickExcel(context, title: 'اختر ملفات الإكسل للمعالجة');
  if (files.isEmpty || !context.mounted) return;
  final chosen = <String>{'empty', 'dupes'};
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => AlertDialog(
        title: Text('خطوات المعالجة (${showNumber('${files.length}')} ملف)'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final e in batchStepLabels.entries)
            CheckboxListTile(
              key: Key('bstep_${e.key}'),
              value: chosen.contains(e.key),
              title: Text(e.value),
              onChanged: (v) => set(() => v! ? chosen.add(e.key) : chosen.remove(e.key)),
            ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
          FilledButton(key: const Key('bstep_go'), onPressed: chosen.isEmpty ? null : () => Navigator.pop(ctx, true), child: const Text('تنفيذ')),
        ],
      ),
    ),
  );
  if (ok != true || !context.mounted) return;
  await _batch(context, files, 'معالجة دفعة واحدة', 'معالج', batchStepsOp(chosen.toList()), unit: 'تعديل');
}

Future<void> _totals(BuildContext context) async {
  final files = await _pickExcel(context);
  if (files.isEmpty || !context.mounted) return;
  final r = await showModalBottomSheet<(AggFn, bool, bool)>(context: context, isScrollControlled: true, builder: (_) => const _TotalsSheet());
  if (r == null || !context.mounted) return;
  final (f, row, col) = r;
  await _batch(context, files, 'المعادلات التلقائية', 'بالمجاميع', _totalsOp(f, row, col), allSheets: false, unit: 'معادلة');
}

class _TotalsSheet extends StatefulWidget {
  const _TotalsSheet();
  @override
  State<_TotalsSheet> createState() => _TotalsSheetState();
}

class _TotalsSheetState extends State<_TotalsSheet> {
  AggFn _f = AggFn.sum;
  bool _row = true, _col = false;
  @override
  Widget build(BuildContext context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('المعادلات التلقائية', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final f in AggFn.values) ChoiceChip(key: Key('agg_${f.name}'), label: Text(f.label), selected: _f == f, onSelected: (_) => setState(() => _f = f)),
            ]),
            SwitchListTile(contentPadding: EdgeInsets.zero, value: _row, onChanged: (v) => setState(() => _row = v), title: const Text('صف إجمالي أسفل الجدول')),
            SwitchListTile(contentPadding: EdgeInsets.zero, value: _col, onChanged: (v) => setState(() => _col = v), title: const Text('عمود إجمالي لكل صف')),
            const Text('تُضاف للورقة الأولى، للأعمدة التي أغلب قيمها أرقام. المعادلات حقيقية فتتحدث إذا عدّلت الأرقام.', style: TextStyle(fontSize: 12.5)),
            const SizedBox(height: 12),
            FilledButton(key: const Key('totals_go'), onPressed: !_row && !_col ? null : () => Navigator.pop(context, (_f, _row, _col)), child: const Text('إضافة')),
          ]),
        ),
      );
}

Future<void> _chart(BuildContext context) async {
  final files = await _pickExcel(context, multiple: false);
  if (files.isEmpty || !context.mounted) return;
  final f = files.first;
  final b = await File(f.path).readAsBytes();
  if (!context.mounted) return;
  var kind = ChartKind.column;
  final title = TextEditingController();
  final cat = await _pickColumns(context, b, 'عمود التسميات (مثل الأسماء أو الأشهر)');
  if (cat == null || !context.mounted) return;
  final vals = await _pickColumns(context, b, 'أعمدة الأرقام', multi: true, note: 'الدائرة تأخذ العمود الأول فقط.', extra: (setS) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const SizedBox(height: 10),
        const Text('نوع الرسم:', style: TextStyle(fontWeight: FontWeight.w700)),
        Wrap(spacing: 8, children: [
          for (final k in ChartKind.values) ChoiceChip(key: Key('chart_${k.name}'), label: Text(k.label), selected: kind == k, onSelected: (_) => setS(() => kind = k)),
        ]),
        TextField(controller: title, decoration: const InputDecoration(labelText: 'عنوان الرسم (اختياري)')),
      ]));
  final t = title.text;
  title.dispose();
  if (vals == null || !context.mounted) return;
  final k = kind, sheet = cat.$1, c0 = cat.$2.first, vs = vals.$2;
  final out = await runTask<Uint8List>(context, 'جارٍ إضافة الرسم…', (_) => _chartIso(b, sheet, k, c0, vs, t));
  if (out == null || !context.mounted) return;
  await deliverOutputs(context, [('${baseName(f.name)} (رسم بياني).xlsx', out)], op: 'رسم بياني', changes: [k.label]);
}

Future<void> _mergeCells(BuildContext context) async {
  final files = await _pickExcel(context, multiple: false);
  if (files.isEmpty || !context.mounted) return;
  final f = files.first;
  final b = await File(f.path).readAsBytes();
  if (!context.mounted) return;
  final mode = await showDialog<String>(
    context: context,
    builder: (ctx) => SimpleDialog(title: const Text('دمج الخلايا وفصلها'), children: [
      SimpleDialogOption(key: const Key('mc_range'), onPressed: () => Navigator.pop(ctx, 'range'), child: const Text('دمج نطاق (مثل A1:D1)')),
      SimpleDialogOption(key: const Key('mc_runs'), onPressed: () => Navigator.pop(ctx, 'runs'), child: const Text('دمج القيم المتكررة المتجاورة في عمود')),
      SimpleDialogOption(key: const Key('mc_unmerge'), onPressed: () => Navigator.pop(ctx, 'unmerge'), child: const Text('فك كل الدمج في الورقة الأولى')),
      SimpleDialogOption(key: const Key('mc_unmerge_fill'), onPressed: () => Navigator.pop(ctx, 'fill'), child: const Text('فك الدمج وتعبئة القيمة في كل الخلايا')),
    ]),
  );
  if (mode == null || !context.mounted) return;
  int Function(XSheet)? op;
  var sheets = const [0];
  if (mode == 'range') {
    final c = TextEditingController();
    final ref = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('النطاق'),
        content: TextField(key: const Key('mc_ref'), controller: c, autofocus: true, textDirection: TextDirection.ltr, decoration: const InputDecoration(hintText: 'A1:D1')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
          FilledButton(key: const Key('mc_go'), onPressed: () => Navigator.pop(ctx, c.text.trim().toUpperCase()), child: const Text('دمج')),
        ],
      ),
    );
    c.dispose();
    if (ref == null || ref.isEmpty) return;
    op = _rangeOp(ref);
  } else if (mode == 'runs') {
    final p = await _pickColumns(context, b, 'العمود الذي تُدمج قيمه المتكررة');
    if (p == null) return;
    final col = p.$2.first;
    sheets = [p.$1];
    op = _runsOp(col);
  } else {
    final fill = mode == 'fill';
    op = _unmergeOp(fill);
  }
  if (!context.mounted) return;
  final o = op, sh = sheets;
  final out = await runTask<(Uint8List, int)>(context, 'جارٍ التنفيذ…', (_) => _sheetsIso(b, sh, o));
  if (out == null || !context.mounted) return;
  if (out.$2 == 0) return _snack(context, 'لا يوجد ما يُدمج أو يُفك');
  await deliverOutputs(context, [('${baseName(f.name)} (دمج الخلايا).xlsx', out.$1)], op: 'دمج الخلايا وفصلها', changes: ['${showNumber('${out.$2}')} نطاق']);
}

Future<void> _textToCols(BuildContext context) async {
  final files = await _pickExcel(context, multiple: false);
  if (files.isEmpty || !context.mounted) return;
  final f = files.first;
  final b = await File(f.path).readAsBytes();
  if (!context.mounted) return;
  var sep = ' ';
  final p = await _pickColumns(context, b, 'العمود الذي يُقسم نصه', extra: (setS) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const SizedBox(height: 10),
        const Text('الفاصل:', style: TextStyle(fontWeight: FontWeight.w700)),
        Wrap(spacing: 8, children: [
          for (final (v, l) in const [(' ', 'مسافة'), ('،', 'فاصلة عربية'), (',', 'فاصلة'), ('-', 'شرطة'), ('/', 'شرطة مائلة'), (':', 'نقطتان')])
            ChoiceChip(label: Text(l), selected: sep == v, onSelected: (_) => setS(() => sep = v)),
        ]),
        const Text('الأجزاء تُكتب في أعمدة جديدة بآخر الجدول، ويبقى العمود الأصلي.', style: TextStyle(fontSize: 12.5)),
      ]));
  if (p == null || !context.mounted) return;
  final col = p.$2.first, sp = sep;
  final out = await runTask<(Uint8List, int)>(context, 'جارٍ التقسيم…', (_) => _sheetsIso(b, [p.$1], _ttcOp(col, sp)));
  if (out == null || !context.mounted) return;
  if (out.$2 == 0) return _snack(context, 'لم يُعثر على الفاصل في العمود');
  await deliverOutputs(context, [('${baseName(f.name)} (أعمدة).xlsx', out.$1)], op: 'النص إلى أعمدة', changes: ['${showNumber('${out.$2}')} عمود جديد']);
}

// ---------------- التنظيف ----------------

int _emptyOp(XSheet s) => removeEmpty(s);

Future<void> _removeEmpty(BuildContext context) async {
  final files = await _pickExcel(context);
  if (files.isEmpty || !context.mounted) return;
  await _batch(context, files, 'حذف الفارغ', 'بدون فراغات', _emptyOp, unit: 'صف وعمود فارغ');
}

Future<void> _dedupe(BuildContext context) async {
  final files = await _pickExcel(context);
  if (files.isEmpty || !context.mounted) return;
  final b = await File(files.first.path).readAsBytes();
  if (!context.mounted) return;
  final p = await _pickColumns(context, b, 'أعمدة المقارنة', multi: true, minCols: 0, note: 'بدون اختيار = الصف كله متطابق. مثال: اختر «الرقم الإحصائي» فقط ليُحذف كل صف رقمه مكرر.');
  if (p == null || !context.mounted) return;
  final keys = p.$2.isEmpty ? null : p.$2;
  await _batch(context, files, 'إزالة المكررات', 'بدون تكرار', _dedupeOp(keys), allSheets: false, unit: 'صف مكرر');
}

Future<void> _sort(BuildContext context) async {
  final files = await _pickExcel(context);
  if (files.isEmpty || !context.mounted) return;
  final b = await File(files.first.path).readAsBytes();
  if (!context.mounted) return;
  var asc = true;
  final p = await _pickColumns(context, b, 'الفرز حسب', multi: true, note: 'اختر عموداً، أو عمودين للفرز داخل الأول.', extra: (setS) => Padding(
        padding: const EdgeInsets.only(top: 10),
        child: SegmentedButton<bool>(
          segments: const [ButtonSegment(value: true, label: Text('تصاعدي (أ ← ي، 1 ← 9)')), ButtonSegment(value: false, label: Text('تنازلي'))],
          selected: {asc},
          onSelectionChanged: (v) => setS(() => asc = v.first),
        ),
      ));
  if (p == null || !context.mounted) return;
  final cols = [for (final c in p.$2.take(2)) (c, asc)];
  await _batch(context, files, 'الفرز', 'مرتب', _sortOp(cols), allSheets: false, unit: 'صف');
}

Future<void> _extract(BuildContext context) async {
  final files = await _pickExcel(context, multiple: false);
  if (files.isEmpty || !context.mounted) return;
  final f = files.first;
  final b = await File(f.path).readAsBytes();
  final (sheets, heads) = await _sheetInfo(b);
  if (!context.mounted) return;
  final r = await Navigator.push<(int, List<RowCond>, bool, List<int>?)>(context, MaterialPageRoute(builder: (_) => _ExtractScreen(sheets: sheets, heads: heads)));
  if (r == null || !context.mounted) return;
  final (sheet, conds, all, cols) = r;
  final out = await runTask<(Uint8List, int)>(context, 'جارٍ الاستخراج…', (_) => _extractIso(b, sheet, conds, all, cols));
  if (out == null || !context.mounted) return;
  if (out.$2 == 0) return _snack(context, 'لا توجد صفوف تطابق الشروط');
  await deliverOutputs(context, [('${baseName(f.name)} (مستخرج).xlsx', out.$1)], op: 'استخراج بيانات', changes: ['${showNumber('${out.$2}')} صف']);
}

class _ExtractScreen extends StatefulWidget {
  const _ExtractScreen({required this.sheets, required this.heads});
  final List<String> sheets;
  final List<List<String>> heads;
  @override
  State<_ExtractScreen> createState() => _ExtractScreenState();
}

class _ExtractScreenState extends State<_ExtractScreen> {
  int _sheet = 0;
  final _conds = <(int, CondOp, TextEditingController)>[];
  bool _all = true;
  final _cols = <int>{};

  static const _ops = [
    (CondOp.contains, 'يحتوي'),
    (CondOp.equals, 'يساوي'),
    (CondOp.notEquals, 'لا يساوي'),
    (CondOp.greater, 'أكبر من'),
    (CondOp.less, 'أصغر من'),
    (CondOp.notEmpty, 'غير فارغ'),
    (CondOp.empty, 'فارغ'),
  ];

  @override
  void dispose() {
    for (final c in _conds) {
      c.$3.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final heads = widget.heads.isEmpty ? const <String>[] : widget.heads[_sheet];
    return Scaffold(
      appBar: AppBar(title: const Text('تصفية واستخراج')),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('extract_go'),
        onPressed: heads.isEmpty
            ? null
            : () => Navigator.pop(context, (_sheet, [for (final (c, op, t) in _conds) RowCond(c, op, t.text)], _all, _cols.isEmpty ? null : (_cols.toList()..sort()))),
        icon: const Icon(Icons.filter_alt_rounded),
        label: const Text('استخراج'),
      ),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 90), children: [
        if (widget.sheets.length > 1)
          Wrap(spacing: 8, children: [
            for (var i = 0; i < widget.sheets.length; i++)
              ChoiceChip(label: Text(widget.sheets[i]), selected: _sheet == i, onSelected: (_) => setState(() {
                    _sheet = i;
                    _conds.clear();
                    _cols.clear();
                  })),
          ]),
        const SizedBox(height: 8),
        const Text('الشروط:', style: TextStyle(fontWeight: FontWeight.w700)),
        for (var i = 0; i < _conds.length; i++)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Row(children: [
                Expanded(
                  child: DropdownButton<int>(
                    isExpanded: true,
                    value: _conds[i].$1,
                    items: [for (var c = 0; c < heads.length; c++) DropdownMenuItem(value: c, child: Text(heads[c], overflow: TextOverflow.ellipsis))],
                    onChanged: (v) => setState(() => _conds[i] = (v!, _conds[i].$2, _conds[i].$3)),
                  ),
                ),
                const SizedBox(width: 6),
                DropdownButton<CondOp>(
                  value: _conds[i].$2,
                  items: [for (final (o, l) in _ops) DropdownMenuItem(value: o, child: Text(l))],
                  onChanged: (v) => setState(() => _conds[i] = (_conds[i].$1, v!, _conds[i].$3)),
                ),
                const SizedBox(width: 6),
                if (_conds[i].$2 != CondOp.empty && _conds[i].$2 != CondOp.notEmpty)
                  Expanded(child: TextField(key: Key('cond_val_$i'), controller: _conds[i].$3, decoration: const InputDecoration(isDense: true, hintText: 'القيمة'))),
                IconButton(tooltip: 'حذف الشرط', onPressed: () => setState(() => _conds.removeAt(i).$3.dispose()), icon: const Icon(Icons.close_rounded)),
              ]),
            ),
          ),
        TextButton.icon(
          key: const Key('cond_add'),
          onPressed: heads.isEmpty ? null : () => setState(() => _conds.add((0, CondOp.contains, TextEditingController()))),
          icon: const Icon(Icons.add_rounded),
          label: const Text('إضافة شرط'),
        ),
        if (_conds.length > 1)
          SegmentedButton<bool>(
            segments: const [ButtonSegment(value: true, label: Text('كل الشروط')), ButtonSegment(value: false, label: Text('أي شرط'))],
            selected: {_all},
            onSelectionChanged: (v) => setState(() => _all = v.first),
          ),
        const SizedBox(height: 12),
        const Text('الأعمدة في الناتج (بدون اختيار = كلها):', style: TextStyle(fontWeight: FontWeight.w700)),
        Wrap(spacing: 8, runSpacing: 6, children: [
          for (var c = 0; c < heads.length; c++) FilterChip(label: Text(heads[c]), selected: _cols.contains(c), onSelected: (v) => setState(() => v ? _cols.add(c) : _cols.remove(c))),
        ]),
      ]),
    );
  }
}

Future<void> _search(BuildContext context) async {
  final files = await _pickExcel(context, title: 'اختر الملفات التي تبحث فيها');
  if (files.isEmpty || !context.mounted) return;
  final data = await runTask<List<(String, String, List<List<String>>)>>(context, 'جارٍ قراءة الملفات…', (_) async {
    final out = <(String, String, List<List<String>>)>[];
    for (final f in files) {
      final b = await File(f.path).readAsBytes();
      final wb = await _parseIso(b);
      for (final (name, rows) in wb.sheets) {
        out.add((prettyName(f.name), name, rows));
      }
    }
    return out;
  });
  if (data == null || !context.mounted) return;
  await _push(context, _SearchScreen(data: data));
}

class _SearchScreen extends StatefulWidget {
  const _SearchScreen({required this.data});
  final List<(String, String, List<List<String>>)> data;
  @override
  State<_SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<_SearchScreen> {
  String _q = '';
  @override
  Widget build(BuildContext context) {
    final q = normCell(_q);
    final hits = <(String, String, int, int, List<String>)>[];
    if (q.isNotEmpty) {
      for (final (file, sheet, rows) in widget.data) {
        for (var r = 0; r < rows.length && hits.length < 500; r++) {
          for (var c = 0; c < rows[r].length; c++) {
            if (normCell(rows[r][c]).contains(q)) {
              hits.add((file, sheet, r, c, rows[r]));
              break;
            }
          }
        }
      }
    }
    return Scaffold(
      appBar: AppBar(title: const Text('البحث داخل الجداول')),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: TextField(
            key: const Key('xsearch'),
            autofocus: true,
            onChanged: (v) => setState(() => _q = v),
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: 'اسم أو رقم أو أي نص'),
          ),
        ),
        if (q.isNotEmpty) Text(hits.isEmpty ? 'لا توجد نتائج' : '${showNumber('${hits.length}')} صف', key: const Key('xsearch_count')),
        Expanded(
          child: ListView.builder(
            itemCount: hits.length,
            itemBuilder: (_, i) {
              final (file, sheet, r, c, row) = hits[i];
              return ListTile(
                title: Text(row.where((x) => x.trim().isNotEmpty).join(' • '), maxLines: 2, overflow: TextOverflow.ellipsis),
                subtitle: Text('$file • $sheet • الخلية ${a1(r, c)}'),
              );
            },
          ),
        ),
      ]),
    );
  }
}

// ---------------- الملفات والأوراق ----------------

Future<void> _mergeFiles(BuildContext context) async {
  final files = await _pickExcel(context, title: 'اختر الملفات بالترتيب (اثنان أو أكثر)');
  if (files.isEmpty || !context.mounted) return;
  if (files.length < 2) return _snack(context, 'اختر ملفين أو أكثر للدمج');
  final stack = await showDialog<bool>(
    context: context,
    builder: (ctx) => SimpleDialog(title: const Text('طريقة الدمج'), children: [
      SimpleDialogOption(key: const Key('mf_sheets'), onPressed: () => Navigator.pop(ctx, false), child: const Text('كل ورقة من كل ملف في ملف واحد (بتنسيقها)')),
      SimpleDialogOption(key: const Key('mf_stack'), onPressed: () => Navigator.pop(ctx, true), child: const Text('كل الصفوف في ورقة واحدة حسب العناوين (مثل جمع الكشوف)')),
    ]),
  );
  if (stack == null || !context.mounted) return;
  final out = await runTask<(Uint8List, int)>(context, 'جارٍ الدمج…', (_) async {
    final list = [for (final f in files) (baseName(f.name), await File(f.path).readAsBytes())];
    return _mergeIso(list, stack);
  });
  if (out == null || !context.mounted) return;
  await deliverOutputs(context, [('مدموج (${showNumber('${files.length}')} ملفات).xlsx', out.$1)],
      op: 'دمج ملفات إكسل', changes: [stack ? '${showNumber('${out.$2}')} صف' : '${showNumber('${out.$2}')} ورقة']);
}

Future<void> _stackSheets(BuildContext context) async {
  final files = await _pickExcel(context, multiple: false);
  if (files.isEmpty || !context.mounted) return;
  final f = files.first;
  final b = await File(f.path).readAsBytes();
  final (sheets, _) = await _sheetInfo(b);
  if (!context.mounted) return;
  if (sheets.length < 2) return _snack(context, 'الملف فيه ورقة واحدة');
  final picked = await showDialog<List<int>>(
    context: context,
    builder: (ctx) {
      final on = List<bool>.filled(sheets.length, true);
      return StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: const Text('الأوراق التي تُدمج'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              for (var i = 0; i < sheets.length; i++) CheckboxListTile(value: on[i], onChanged: (v) => setD(() => on[i] = v ?? false), title: Text(sheets[i])),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            FilledButton(key: const Key('stack_go'), onPressed: () => Navigator.pop(ctx, [for (var i = 0; i < on.length; i++) if (on[i]) i]), child: const Text('دمج')),
          ],
        ),
      );
    },
  );
  if (picked == null || picked.length < 2 || !context.mounted) return;
  final out = await runTask<(Uint8List, int)>(context, 'جارٍ الدمج…', (_) => _stackIso(b, picked));
  if (out == null || !context.mounted) return;
  await deliverOutputs(context, [('${baseName(f.name)} (أوراق مدموجة).xlsx', out.$1)], op: 'دمج أوراق العمل', changes: ['${showNumber('${out.$2}')} صف']);
}

Future<void> _split(BuildContext context) async {
  final files = await _pickExcel(context, multiple: false);
  if (files.isEmpty || !context.mounted) return;
  final f = files.first;
  final b = await File(f.path).readAsBytes();
  if (!context.mounted) return;
  final mode = await showDialog<String>(
    context: context,
    builder: (ctx) => SimpleDialog(title: const Text('التقسيم'), children: [
      SimpleDialogOption(key: const Key('split_sheets'), onPressed: () => Navigator.pop(ctx, 'sheets'), child: const Text('كل ورقة في ملف مستقل')),
      SimpleDialogOption(key: const Key('split_col'), onPressed: () => Navigator.pop(ctx, 'col'), child: const Text('ورقة لكل قيمة في عمود (مثلاً لكل قسم)')),
    ]),
  );
  if (mode == null || !context.mounted) return;
  if (mode == 'sheets') {
    final out = await runTask<List<(String, Uint8List)>>(context, 'جارٍ التقسيم…', (_) => _splitSheetsIso(b));
    if (out == null || !context.mounted) return;
    if (out.length < 2) return _snack(context, 'الملف فيه ورقة واحدة');
    await deliverOutputs(context, [for (final (n, x) in out) ('${baseName(f.name)} - $n.xlsx', x)], op: 'تقسيم أوراق العمل', changes: ['${showNumber('${out.length}')} ملف']);
    return;
  }
  final p = await _pickColumns(context, b, 'العمود الذي تُقسم حسب قيمه');
  if (p == null || !context.mounted) return;
  final sheet = p.$1, col = p.$2.first;
  final out = await runTask<Uint8List>(context, 'جارٍ التقسيم…', (_) => _splitColIso(b, sheet, col));
  if (out == null || !context.mounted) return;
  await deliverOutputs(context, [('${baseName(f.name)} (مقسم).xlsx', out)], op: 'تقسيم حسب عمود');
}

// ---------------- التحليل والمقارنة ----------------

Future<void> _report(BuildContext context) async {
  final files = await _pickExcel(context);
  if (files.isEmpty || !context.mounted) return;
  final out = await runTask<List<(String, Uint8List)>>(context, 'جارٍ إعداد التقرير…', (task) async {
    final res = <(String, Uint8List)>[];
    for (var i = 0; i < files.length; i++) {
      task.update(i, files.length, prettyName(files[i].name));
      final b = await File(files[i].path).readAsBytes();
      final (x, t) = await _reportIso(b);
      final base = baseName(files[i].name);
      res.add(('$base - تقرير.xlsx', x));
      res.add(('$base - تقرير.docx', buildDocx(title: 'تقرير: $base', paragraphs: t.split('\n'))));
    }
    return res;
  });
  if (out == null || !context.mounted) return;
  await deliverOutputs(context, out, op: 'تقرير الجداول');
}

Future<void> _aiAnalyze(BuildContext context) async {
  final ai = GroqClient();
  if (!ai.hasKey) return _snack(context, 'التحليل يحتاج مفتاح الذكاء الاصطناعي، وهو غير موجود في هذه النسخة');
  final files = await _pickExcel(context, multiple: false);
  if (files.isEmpty || !context.mounted) return;
  final f = files.first;
  final b = await File(f.path).readAsBytes();
  if (!context.mounted) return;
  final text = await runTask<String>(context, 'جارٍ التحليل…', (_) async {
    final (stats, sample) = await _statsIso(b);
    final r = await ai.ask('''
You are a data analyst. Analyze the spreadsheet below and write a clear report in Modern Standard Arabic (فصحى):
1) ما يحتويه الجدول باختصار. 2) أهم الأرقام والملاحظات (المجاميع، الأكبر والأصغر، التكرار). 3) اتجاهات أو قيم شاذة أو أخطاء محتملة في البيانات (مكررات، خلايا فارغة، أرقام غير منطقية). 4) توصيات عملية قصيرة.
Use only the data given; do not invent numbers. Use short headings and bullet points starting with «- ».

STATISTICS (computed exactly):
$stats

FIRST ROWS (CSV):
$sample''', temperature: 0.2);
    return r.trim();
  });
  if (text == null || !context.mounted) return;
  await deliverOutputs(context, [
    ('${baseName(f.name)} - تحليل.docx', buildDocx(title: 'تحليل: ${baseName(f.name)}', paragraphs: text.split('\n'))),
    ('${baseName(f.name)} - تحليل.txt', Uint8List.fromList(utf8.encode(text))),
  ], op: 'تحليل بالذكاء الاصطناعي');
}

Future<void> _compare(BuildContext context) async {
  final a = await _pickExcel(context, multiple: false, title: 'اختر الملف الأول (الأصل)');
  if (a.isEmpty || !context.mounted) return;
  final b = await _pickExcel(context, multiple: false, title: 'اختر الملف الثاني (المعدّل)');
  if (b.isEmpty || !context.mounted) return;
  final ba = await File(a.first.path).readAsBytes(), bb = await File(b.first.path).readAsBytes();
  if (!context.mounted) return;
  final byKey = await showDialog<bool>(
    context: context,
    builder: (ctx) => SimpleDialog(title: const Text('طريقة المقارنة'), children: [
      SimpleDialogOption(key: const Key('cmp_cells'), onPressed: () => Navigator.pop(ctx, false), child: const Text('خلية بخلية (الصفوف بالترتيب نفسه)')),
      SimpleDialogOption(key: const Key('cmp_key'), onPressed: () => Navigator.pop(ctx, true), child: const Text('حسب عمود مفتاح (مثل الرقم الإحصائي) حتى لو تغيّر ترتيب الصفوف')),
    ]),
  );
  if (byKey == null || !context.mounted) return;
  int? key;
  if (byKey) {
    final p = await _pickColumns(context, bb, 'العمود المفتاح في الملف الثاني');
    if (p == null) return;
    key = p.$2.first;
  }
  if (!context.mounted) return;
  final k = key, na = prettyName(a.first.name), nb = prettyName(b.first.name);
  final r = await runTask<(XCompare, Uint8List, Uint8List)>(context, 'جارٍ المقارنة…', (_) => _compareIso(ba, bb, k, na, nb));
  if (r == null || !context.mounted) return;
  final (c, rep, marked) = r;
  if (c.diffs.isEmpty) return _snack(context, 'الملفان متطابقان في القيم');
  await deliverOutputs(context, [
    ('مقارنة ${baseName(a.first.name)} و${baseName(b.first.name)}.xlsx', rep),
    ('${baseName(b.first.name)} (الفروقات مظللة).xlsx', marked),
  ], op: 'مقارنة ملفين', changes: [
    'تغيّرت ${showNumber('${c.count(XDiffKind.changed)}')}',
    'في الأول فقط ${showNumber('${c.count(XDiffKind.onlyA)}')}',
    'في الثاني فقط ${showNumber('${c.count(XDiffKind.onlyB)}')}',
  ]);
}
