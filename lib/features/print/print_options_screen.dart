import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:printing/printing.dart';

import '../../core/archive/archive_text.dart' show showNumber;
import '../../core/convert/fonts.dart';
import '../../core/convert/pdf_builder.dart';
import '../../core/csv_parser.dart';
import '../../core/errors.dart';
import '../../core/file_kind.dart';
import '../../core/file_store.dart';
import '../../core/ooxml/spreadsheet.dart';
import '../../core/ooxml/xlsx_parser.dart' show XlsxSheet, XlsxWorkbook;
import '../../core/pdf/pdf_edit.dart' show parsePageRange;
import '../../core/print/print_layout.dart';
import '../../core/text_decode.dart';
import '../common/pick.dart';
import '../ids/ids_screen.dart' show PrintPreview;

/// الطباعة من أي مكان: ملف مخزّن.
/// [current] الصفحة المفتوحة الآن (من 0) إن وُجدت، [selection] النص المحدد (وورد ونص)، [sheet] الورقة المفتوحة (إكسل).
Future<void> printFile(BuildContext context, StoredFile f, {int? current, String? selection, int? sheet}) async {
  try {
    final bytes = await File(f.path).readAsBytes();
    if (!context.mounted) return;
    await printBytes(context, bytes, f.kind, f.name, current: current, selection: selection, sheet: sheet);
  } catch (e) {
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذّرت الطباعة: ${friendlyError(e)}')));
  }
}

Future<void> printBytes(BuildContext context, Uint8List bytes, FileKind kind, String name, {int? current, String? selection, int? sheet, String? cells}) {
  if (kind == FileKind.video || kind == FileKind.audio) throw 'ملفات الفيديو والصوت لا تُطبع';
  if (kind == FileKind.legacyOffice || kind == FileKind.unknown) throw 'لا يمكن طباعة هذا النوع (احفظه بصيغة حديثة أو PDF)';
  return Navigator.push(
    context,
    MaterialPageRoute(builder: (_) => PrintOptionsScreen(bytes: bytes, kind: kind, name: name, current: current, selection: selection, sheet: sheet, cells: cells)),
  );
}

Future<void> printPdfBytes(Uint8List pdf, String name) => Printing.layoutPdf(onLayout: (_) async => pdf, name: name, usePrinterSettings: true);

enum PrintPages { current, all, pick, range }

class PrintOptionsScreen extends StatefulWidget {
  const PrintOptionsScreen({super.key, required this.bytes, required this.kind, required this.name, this.current, this.selection, this.sheet, this.cells});
  final Uint8List bytes;
  final FileKind kind;
  final String name;
  final int? current;
  final String? selection;
  final int? sheet;

  /// نطاق خلايا محدد مسبقاً (من محرر إكسل).
  final String? cells;

  @override
  State<PrintOptionsScreen> createState() => _PrintOptionsScreenState();
}

class _PrintOptionsScreenState extends State<PrintOptionsScreen> {
  XlsxWorkbook? _wb;
  final _sheets = <int>{};
  late final _cellRange = TextEditingController(text: widget.cells ?? '');
  late bool _onlySelection = (widget.selection ?? '').trim().isNotEmpty;

  Uint8List? _pdf;
  int _count = 0;
  String? _err;
  bool _busy = true;
  int _gen = 0;

  late PrintPages _mode = widget.current != null ? PrintPages.current : PrintPages.all;
  final _picked = <int>{};
  final _range = TextEditingController();
  String? _rangeErr;

  PaperSize _paper = PaperSize.asIs;
  PrintOrient _orient = PrintOrient.auto;
  PrintMargin _margin = PrintMargin.none;
  bool _gray = false;
  int _copies = 1;

  /// بوربوينت: الشرائح في الصفحة، أو الشريحة وتحتها ملاحظاتها، ومعها المخفية أو لا.
  int _perPage = 1;
  bool _notes = false, _hiddenSlides = false;
  bool get _grouped => _perPage > 1 || _hiddenSlides;

  bool get _isTable => widget.kind == FileKind.excel || widget.kind == FileKind.csv;
  bool get _hasSelection => (widget.selection ?? '').trim().isNotEmpty;
  String get _base => baseName(widget.name);

  @override
  void initState() {
    super.initState();
    _rebuild();
  }

  @override
  void dispose() {
    _cellRange.dispose();
    _range.dispose();
    super.dispose();
  }

  Future<Uint8List> _source() async {
    final b = widget.bytes;
    final fonts = await loadPdfFonts();
    if (_onlySelection && _hasSelection) return selectionPrintPdf(widget.selection!, fonts);
    switch (widget.kind) {
      case FileKind.pdf:
        return b;
      case FileKind.image:
        return imagesToPdf([b], fit: ImageFit.original);
      case FileKind.word:
        return wordToPdfBytes(b);
      case FileKind.excel || FileKind.csv:
        final XlsxWorkbook wb;
        if (_wb != null) {
          wb = _wb!;
        } else {
          wb = widget.kind == FileKind.excel ? await compute(parseSpreadsheet, b) : XlsxWorkbook([XlsxSheet(name: _base, rows: parseCsv(decodeText(b)))]);
          _wb = wb;
        }
        if (_sheets.isEmpty) {
          final s = widget.sheet;
          if (s != null && s >= 0 && s < wb.sheets.length) {
            _sheets.add(s);
          } else {
            _sheets.addAll([for (var i = 0; i < wb.sheets.length; i++) if (!wb.sheets[i].hidden) i]);
          }
        }
        if (widget.kind == FileKind.excel) return excelToPdf(b, sheets: _sheets.toList()..sort(), range: _cellRange.text);
        return excelPrintPdf(wb, fonts, sheets: _sheets.toList()..sort(), range: _cellRange.text);
      case FileKind.powerpoint:
        return pptxToPdfBytes(b, perPage: _notes ? 1 : _perPage, notes: _notes, hidden: _hiddenSlides);
      case FileKind.text:
        return textToPdf(decodeText(b), fonts);
      case FileKind.video || FileKind.audio || FileKind.legacyOffice || FileKind.unknown:
        throw 'هذا النوع لا يُطبع';
    }
  }

  void _slides(VoidCallback f) {
    setState(f);
    _picked.clear();
    _rebuild();
  }

  Future<void> _rebuild() async {
    final gen = ++_gen;
    setState(() {
      _busy = true;
      _err = null;
    });
    try {
      await pdfrxFlutterInitialize();
      final pdf = await _source();
      final doc = await PdfDocument.openData(pdf, sourceName: 'nexa-print-count');
      final n = doc.pages.length;
      await doc.dispose();
      if (!mounted || gen != _gen) return;
      setState(() {
        _pdf = pdf;
        _count = n;
        _busy = false;
        _picked.removeWhere((p) => p >= n);
        if (n < 2 || (_mode == PrintPages.current && (widget.current == null || _onlySelection || _isTable || _grouped))) _mode = PrintPages.all;
      });
    } catch (e) {
      if (!mounted || gen != _gen) return;
      setState(() {
        _pdf = null;
        _count = 0;
        _busy = false;
        _err = friendlyError(e);
      });
    }
  }

  /// الصفحات المختارة (من 0)، null = الكل، أو يرمي رسالة.
  List<int>? _pages() {
    switch (_mode) {
      case PrintPages.all:
        return null;
      case PrintPages.current:
        return [widget.current!.clamp(0, _count - 1)];
      case PrintPages.pick:
        if (_picked.isEmpty) throw 'اختر صفحة واحدة على الأقل من المصغّرات';
        return _picked.toList()..sort();
      case PrintPages.range:
        final r = parsePageRange(_range.text, _count);
        if (r == null) {
          setState(() => _rangeErr = 'اكتب أرقام صفحات صحيحة بين 1 و$_count');
          throw 'أرقام الصفحات غير صحيحة';
        }
        return r;
    }
  }

  PrintSpec _spec(List<int>? pages) => PrintSpec(pages: pages, paper: _paper, orient: _orient, margin: _margin, gray: _gray, copies: _copies);

  Future<Uint8List?> _final() async {
    final pdf = _pdf;
    if (pdf == null) return null;
    final List<int>? pages;
    try {
      pages = _pages();
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(friendlyError(e))));
      return null;
    }
    return runWithProgress(context, 'جارٍ تجهيز الطباعة...', () => layoutForPrint(pdf, _spec(pages)));
  }

  Future<void> _print() async {
    final out = await _final();
    if (out == null || !mounted) return;
    try {
      await printPdfBytes(out, _base);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذّرت الطباعة: ${friendlyError(e)}')));
    }
  }

  Future<void> _preview() async {
    final out = await _final();
    if (out == null || !mounted) return;
    await Navigator.push(context, MaterialPageRoute(builder: (_) => PrintPreview(bytes: out, name: '$_base - للطباعة.pdf')));
  }

  Widget _card(String title, List<Widget> children) => Card(
        margin: const EdgeInsets.only(bottom: 12),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15.5)),
            const SizedBox(height: 6),
            ...children,
          ]),
        ),
      );

  Widget _radio(PrintPages v, String title, {Key? key}) => RadioListTile<PrintPages>(
        key: key,
        dense: true,
        contentPadding: EdgeInsets.zero,
        value: v,
        groupValue: _mode,
        title: Text(title),
        onChanged: (x) => setState(() => _mode = x!),
      );

  @override
  Widget build(BuildContext context) {
    final wb = _wb;
    final canCurrent = widget.current != null && !_onlySelection && !_isTable && _count > 1 && !_grouped;
    return Scaffold(
      appBar: AppBar(title: Text('طباعة «${prettyName(widget.name)}»', maxLines: 1, overflow: TextOverflow.ellipsis)),
      body: ListView(padding: const EdgeInsets.fromLTRB(14, 12, 14, 24), children: [
        if (_hasSelection)
          _card('ما يُطبع', [
            SwitchListTile(
              key: const Key('print_selection'),
              contentPadding: EdgeInsets.zero,
              value: _onlySelection,
              title: const Text('النص المحدد فقط'),
              subtitle: Text(widget.selection!.trim().length > 80 ? '${widget.selection!.trim().substring(0, 80)}…' : widget.selection!.trim(), maxLines: 2, overflow: TextOverflow.ellipsis),
              onChanged: (v) {
                setState(() => _onlySelection = v);
                _rebuild();
              },
            ),
          ]),
        if (_isTable && wb != null)
          _card('الأوراق والخلايا', [
            if (wb.sheets.length > 1)
              Wrap(spacing: 8, runSpacing: 6, children: [
                for (var i = 0; i < wb.sheets.length; i++)
                  FilterChip(
                    key: Key('print_sheet_$i'),
                    label: Text(wb.sheets[i].hidden ? '${wb.sheets[i].name} (مخفية)' : wb.sheets[i].name),
                    selected: _sheets.contains(i),
                    onSelected: (v) {
                      // ورقة واحدة على الأقل
                      if (!v && _sheets.length <= 1) return;
                      setState(() {
                        if (v) {
                          _sheets.add(i);
                        } else {
                          _sheets.remove(i);
                        }
                      });
                      _rebuild();
                    },
                  ),
              ]),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                child: TextField(
                  key: const Key('print_cells'),
                  controller: _cellRange,
                  textDirection: TextDirection.ltr,
                  decoration: const InputDecoration(isDense: true, labelText: 'نطاق الخلايا (اختياري)', hintText: 'مثل A1:D20', helperText: 'فارغ = كل الجدول'),
                  onSubmitted: (_) => _rebuild(),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.tonal(key: const Key('print_cells_apply'), onPressed: _rebuild, child: const Text('تطبيق')),
            ]),
          ]),
        if (widget.kind == FileKind.powerpoint)
          _card('الشرائح', [
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final (n, t) in const [(1, 'شريحة في الصفحة'), (2, 'شريحتان'), (3, '3 شرائح'), (4, '4 شرائح'), (6, '6 شرائح'), (9, '9 شرائح')])
                ChoiceChip(key: Key('print_per_$n'), label: Text(showNumber(t)), selected: !_notes && _perPage == n, onSelected: (_) => _slides(() {
                      _notes = false;
                      _perPage = n;
                    })),
              ChoiceChip(key: const Key('print_notes'), label: const Text('شريحة مع ملاحظاتها'), selected: _notes, onSelected: (_) => _slides(() => _notes = true)),
            ]),
            SwitchListTile(key: const Key('print_hidden'), dense: true, contentPadding: EdgeInsets.zero, value: _hiddenSlides, title: const Text('طباعة الشرائح المخفية أيضاً'), onChanged: (v) => _slides(() => _hiddenSlides = v)),
          ]),
        if (_busy)
          const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
        else if (_err != null)
          Padding(padding: const EdgeInsets.all(16), child: Text(_err!, style: TextStyle(color: Theme.of(context).colorScheme.error)))
        else
          _card('الصفحات (${showNumber('$_count')})', [
            if (canCurrent && _count > 1) _radio(PrintPages.current, 'الصفحة الحالية (${showNumber('${widget.current! + 1}')})', key: const Key('print_current')),
            _radio(PrintPages.all, 'كل الصفحات', key: const Key('print_all')),
            if (_count > 1) _radio(PrintPages.pick, 'التحديد: اختر الصفحات من المصغّرات', key: const Key('print_pick')),
            if (_count > 1) _radio(PrintPages.range, 'صفحات محددة بالأرقام', key: const Key('print_range')),
            if (_mode == PrintPages.range)
              TextField(
                key: const Key('print_range_field'),
                controller: _range,
                textDirection: TextDirection.ltr,
                decoration: InputDecoration(isDense: true, hintText: 'مثل: 1-3، 5', helperText: 'من 1 إلى $_count. افصل بفاصلة، و - للمدى.', errorText: _rangeErr),
                onChanged: (_) => _rangeErr == null ? null : setState(() => _rangeErr = null),
              ),
            if (_mode == PrintPages.pick && _pdf != null) ...[
              Row(children: [
                Expanded(child: Text('المختار: ${showNumber('${_picked.length}')} من ${showNumber('$_count')}')),
                TextButton(key: const Key('print_pick_all'), onPressed: () => setState(() => _picked.addAll(List.generate(_count, (i) => i))), child: const Text('الكل')),
                TextButton(onPressed: () => setState(_picked.clear), child: const Text('إلغاء التحديد')),
              ]),
              _ThumbGrid(pdf: _pdf!, count: _count, picked: _picked, onToggle: (i) => setState(() => _picked.contains(i) ? _picked.remove(i) : _picked.add(i))),
            ],
          ]),
        _card('الورق', [
          const Text('الحجم'),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final p in PaperSize.values) ChoiceChip(key: Key('paper_${p.name}'), label: Text(p.label), selected: _paper == p, onSelected: (_) => setState(() => _paper = p)),
          ]),
          const SizedBox(height: 8),
          const Text('الاتجاه'),
          Wrap(spacing: 6, children: [
            for (final o in PrintOrient.values) ChoiceChip(key: Key('orient_${o.name}'), label: Text(o.label), selected: _orient == o, onSelected: (_) => setState(() => _orient = o)),
          ]),
          const SizedBox(height: 8),
          const Text('الهوامش'),
          Wrap(spacing: 6, children: [
            for (final m in PrintMargin.values) ChoiceChip(key: Key('margin_${m.name}'), label: Text(m.label), selected: _margin == m, onSelected: (_) => setState(() => _margin = m)),
          ]),
          const SizedBox(height: 8),
          Wrap(spacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
            ChoiceChip(key: const Key('print_color'), label: const Text('ملوّن'), selected: !_gray, onSelected: (_) => setState(() => _gray = false)),
            ChoiceChip(key: const Key('print_gray'), label: const Text('أبيض وأسود'), selected: _gray, onSelected: (_) => setState(() => _gray = true)),
          ]),
          const SizedBox(height: 4),
          Row(children: [
            const Text('عدد النسخ'),
            IconButton(tooltip: 'أقل', onPressed: _copies > 1 ? () => setState(() => _copies--) : null, icon: const Icon(Icons.remove_rounded)),
            Text(showNumber('$_copies'), key: const Key('print_copies')),
            IconButton(key: const Key('print_copies_add'), tooltip: 'أكثر', onPressed: _copies < 99 ? () => setState(() => _copies++) : null, icon: const Icon(Icons.add_rounded)),
          ]),
          if (_gray) Text('الأبيض والأسود يحوّل الصفحات لصور رمادية.', style: Theme.of(context).textTheme.bodySmall),
        ]),
      ]),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 6, 14, 10),
          child: Row(children: [
            Expanded(
              child: OutlinedButton.icon(key: const Key('print_preview'), onPressed: _busy || _pdf == null ? null : _preview, icon: const Icon(Icons.visibility_rounded), label: const Text('معاينة')),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton.icon(key: const Key('print_go'), onPressed: _busy || _pdf == null ? null : _print, icon: const Icon(Icons.print_rounded), label: const Text('طباعة')),
            ),
          ]),
        ),
      ),
    );
  }
}

/// مصغّرات الصفحات: لمسة تختار الصفحة أو تلغيها.
class _ThumbGrid extends StatefulWidget {
  const _ThumbGrid({required this.pdf, required this.count, required this.picked, required this.onToggle});
  final Uint8List pdf;
  final int count;
  final Set<int> picked;
  final void Function(int) onToggle;

  @override
  State<_ThumbGrid> createState() => _ThumbGridState();
}

class _ThumbGridState extends State<_ThumbGrid> {
  late Future<PdfDocument> _doc = PdfDocument.openData(widget.pdf, sourceName: 'nexa-print-thumbs');
  final _cache = <int, Future<ui.Image?>>{};

  @override
  void didUpdateWidget(_ThumbGrid old) {
    super.didUpdateWidget(old);
    if (!identical(old.pdf, widget.pdf)) {
      _close();
      _cache.clear();
      _doc = PdfDocument.openData(widget.pdf, sourceName: 'nexa-print-thumbs');
    }
  }

  void _close() {
    final d = _doc;
    d.then((x) => x.dispose()).ignore();
  }

  @override
  void dispose() {
    _close();
    for (final f in _cache.values) {
      f.then((im) => im?.dispose()).ignore();
    }
    super.dispose();
  }

  Future<ui.Image?> _thumb(int i) => _cache[i] ??= () async {
        final doc = await _doc;
        if (i >= doc.pages.length) return null;
        final page = doc.pages[i];
        final k = 220 / (page.width > page.height ? page.width : page.height);
        final w = (page.width * k).round(), h = (page.height * k).round();
        final r = await page.render(fullWidth: w.toDouble(), fullHeight: h.toDouble(), width: w, height: h, backgroundColor: 0xFFFFFFFF);
        if (r == null) return null;
        try {
          final c = Completer<ui.Image>();
          ui.decodeImageFromPixels(Uint8List.fromList(r.pixels), r.width, r.height, ui.PixelFormat.bgra8888, c.complete);
          return await c.future;
        } finally {
          r.dispose();
        }
      }();

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      height: 420,
      child: GridView.builder(
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 130, childAspectRatio: 0.72, mainAxisSpacing: 8, crossAxisSpacing: 8),
        itemCount: widget.count,
        itemBuilder: (context, i) {
          final on = widget.picked.contains(i);
          return InkWell(
            key: Key('print_thumb_$i'),
            onTap: () => widget.onToggle(i),
            child: Container(
              decoration: BoxDecoration(border: Border.all(color: on ? cs.primary : cs.outlineVariant, width: on ? 3 : 1), borderRadius: BorderRadius.circular(6)),
              child: Stack(children: [
                Positioned.fill(
                  child: Padding(
                    padding: const EdgeInsets.all(3),
                    child: FutureBuilder<ui.Image?>(
                      future: _thumb(i),
                      builder: (context, snap) => snap.data == null ? const Center(child: Icon(Icons.description_outlined)) : RawImage(image: snap.data, fit: BoxFit.contain),
                    ),
                  ),
                ),
                Positioned(
                  left: 4,
                  top: 4,
                  child: CircleAvatar(
                    radius: 12,
                    backgroundColor: on ? cs.primary : cs.surfaceContainerHighest,
                    child: on ? Icon(Icons.check_rounded, size: 16, color: cs.onPrimary) : Text(showNumber('${i + 1}'), style: const TextStyle(fontSize: 11)),
                  ),
                ),
              ]),
            ),
          );
        },
      ),
    );
  }
}
