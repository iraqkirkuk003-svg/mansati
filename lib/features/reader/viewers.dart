import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../core/convert/fonts.dart' show wordToPdfBytes;
import '../../core/csv_parser.dart';
import '../../core/ooxml/docx_parser.dart';
import '../../core/ooxml/package.dart' show startsRtl;
import '../../core/ooxml/pptx_parser.dart';
import '../../core/ooxml/spreadsheet.dart';
import '../../core/ooxml/xlsx_parser.dart';
import '../../core/pptx/pptx_pkg.dart';
import '../../core/pptx/slide_model.dart';
import '../../core/text_decode.dart';
import '../../core/errors.dart';
import '../common/output.dart' show printPdfWithChoice;
import '../pdf_edit/pdf_edit_screen.dart';
import '../pdf_tools/pdf_search_screen.dart';
import '../pptx_editor/slide_canvas.dart';
import '../pptx_editor/slide_show.dart';
import 'table_view.dart';
import '../../core/ar_text.dart';

// ---------------- PDF ----------------
class PdfFileView extends StatefulWidget {
  const PdfFileView({super.key, required this.path, this.name, this.initialPage = 0});
  final String path;
  final String? name;

  /// الصفحة التي يفتح عليها (من 0)، مثلاً من نتيجة بحث.
  final int initialPage;

  @override
  State<PdfFileView> createState() => _PdfFileViewState();
}

class _PdfFileViewState extends State<PdfFileView> {
  final _ctrl = PdfViewerController();
  // الأزرار تبدأ كبيرة، ومن تتصفح تصغر لأيقونات بس حتى ما تغطي الصفحة
  bool _compact = false;

  int get _current => ((_ctrl.isReady ? _ctrl.pageNumber : null) ?? 1) - 1;
  String get _name => widget.name ?? widget.path.split(RegExp(r'[/\\]')).last;

  Future<void> _printCurrent() async {
    final page = _current;
    try {
      final bytes = await File(widget.path).readAsBytes();
      if (!mounted) return;
      await printPdfWithChoice(context, bytes, _name, current: page);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذّرت الطباعة: ${friendlyError(e)}')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Stack(children: [
      Positioned.fill(
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: PdfViewer.file(
            widget.path,
            controller: _ctrl,
            params: PdfViewerParams(
              backgroundColor: Theme.of(context).colorScheme.surfaceContainerLow,
              onViewerReady: (document, controller) {
                if (widget.initialPage > 0) controller.goToPage(pageNumber: widget.initialPage + 1);
              },
              onInteractionStart: (_) {
                if (!_compact) setState(() => _compact = true);
              },
              onPageChanged: (n) {
                if (!_compact && (n ?? 1) > 1) setState(() => _compact = true);
              },
            ),
          ),
        ),
      ),
      PositionedDirectional(
        bottom: 16,
        start: 16,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          FloatingActionButton.small(
            heroTag: 'pdf_search',
            key: const Key('pdf_search'),
            tooltip: 'البحث عن كلمة أو نص داخل الملف',
            onPressed: () async {
              final page = await Navigator.push<int>(context, MaterialPageRoute(builder: (_) => PdfSearchScreen(path: widget.path, name: _name)));
              if (page != null && _ctrl.isReady) await _ctrl.goToPage(pageNumber: page + 1);
            },
            child: const Icon(Icons.search_rounded),
          ),
          const SizedBox(height: 10),
          FloatingActionButton.small(
            heroTag: 'pdf_print_current',
            key: const Key('pdf_print_current'),
            tooltip: 'طباعة: الصفحة الحالية أو كل الصفحات أو صفحات محددة',
            onPressed: _printCurrent,
            child: const Icon(Icons.print_rounded),
          ),
          const SizedBox(height: 10),
          if (_compact)
            FloatingActionButton.small(
              heroTag: 'pdf_edit_open',
              key: const Key('pdf_edit_open'),
              tooltip: 'تعديل',
              onPressed: () => PdfEditScreen.open(context, widget.path, _name, page: _current),
              child: const Icon(Icons.edit_note_rounded),
            )
          else
            FloatingActionButton.extended(
              heroTag: 'pdf_edit_open',
              key: const Key('pdf_edit_open'),
              onPressed: () => PdfEditScreen.open(context, widget.path, _name, page: _current),
              icon: const Icon(Icons.edit_note_rounded),
              label: const Text('تعديل'),
            ),
        ]),
      ),
    ]);
  }
}

// ---------------- صورة ----------------
class ImageFileView extends StatelessWidget {
  const ImageFileView({super.key, required this.path});
  final String path;

  @override
  Widget build(BuildContext context) {
    return InteractiveViewer(
      maxScale: 10,
      child: Center(
        child: Image.file(
          File(path),
          errorBuilder: (_, __, ___) => const Padding(
            padding: EdgeInsets.all(24),
            child: Text('تعذّر عرض الصورة (الصيغة غير مدعومة على هذا الجهاز)'),
          ),
        ),
      ),
    );
  }
}

// ---------------- تحميل غير متزامن مشترك ----------------
class _Loader<T> extends StatefulWidget {
  const _Loader({required this.load, required this.builder});
  final Future<T> Function() load;
  final Widget Function(BuildContext, T) builder;

  @override
  State<_Loader<T>> createState() => _LoaderState<T>();
}

class _LoaderState<T> extends State<_Loader<T>> {
  late final Future<T> _f = widget.load();

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<T>(
      future: _f,
      builder: (context, snap) {
        if (snap.hasError) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text('تعذّرت قراءة الملف:\n${friendlyError(snap.error!)}', textAlign: TextAlign.center),
            ),
          );
        }
        if (!snap.hasData) return const Center(child: CircularProgressIndicator());
        return widget.builder(context, snap.data as T);
      },
    );
  }
}

// ---------------- نص ----------------
/// ما يحتاجه زر الطباعة من العارض: الصفحة أو الشريحة الحالية، النص المحدد، والورقة المفتوحة.
class ViewerPrintState {
  final current = ValueNotifier<int?>(null);
  final selection = ValueNotifier<String>('');
  final sheet = ValueNotifier<int>(0);
  void dispose() {
    current.dispose();
    selection.dispose();
    sheet.dispose();
  }
}

class TextFileView extends StatelessWidget {
  const TextFileView({super.key, required this.path, this.print});
  final String path;
  final ViewerPrintState? print;

  @override
  Widget build(BuildContext context) {
    return _Loader<String>(
      load: () async => decodeText(await File(path).readAsBytes()),
      builder: (context, text) => SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: SelectableText(
          text,
          onSelectionChanged: (sel, _) => print?.selection.value = sel.isValid && !sel.isCollapsed ? sel.textInside(text) : '',
          textDirection: startsRtl(text) ? TextDirection.rtl : TextDirection.ltr,
          style: const TextStyle(fontSize: 15, height: 1.6),
        ),
      ),
    );
  }
}

// ---------------- CSV ----------------
List<List<String>> _csvFromBytes(Uint8List b) => parseCsv(decodeText(b));

class CsvFileView extends StatelessWidget {
  const CsvFileView({super.key, required this.path});
  final String path;

  @override
  Widget build(BuildContext context) {
    return _Loader<List<List<String>>>(
      load: () async => compute(_csvFromBytes, await File(path).readAsBytes()),
      builder: (context, rows) => DataTableView(rows: rows),
    );
  }
}

// ---------------- إكسل ----------------
class ExcelFileView extends StatefulWidget {
  const ExcelFileView({super.key, required this.path, this.print});
  final String path;
  final ViewerPrintState? print;

  @override
  State<ExcelFileView> createState() => _ExcelFileViewState();
}

class _ExcelFileViewState extends State<ExcelFileView> {
  int _sheet = 0;

  @override
  Widget build(BuildContext context) {
    return _Loader<XlsxWorkbook>(
      load: () async => compute(parseSpreadsheet, await File(widget.path).readAsBytes()),
      builder: (context, wb) {
        if (wb.sheets.isEmpty) return const Center(child: Text('لا توجد أوراق'));
        final s = wb.sheets[_sheet.clamp(0, wb.sheets.length - 1)];
        return Column(
          children: [
            if (wb.sheets.length > 1)
              SizedBox(
                height: 48,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  children: [
                    for (var i = 0; i < wb.sheets.length; i++)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                        child: ChoiceChip(
                          label: Text(wb.sheets[i].hidden
                              ? '${wb.sheets[i].name} (مخفية)'
                              : wb.sheets[i].name),
                          selected: i == _sheet,
                          onSelected: (_) {
                            setState(() => _sheet = i);
                            widget.print?.sheet.value = i;
                          },
                        ),
                      ),
                  ],
                ),
              ),
            if (s.merged.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text('ملاحظة: في الورقة ${counted(s.merged.length, 'خلية', adj: 'مدموج')}، تُعرض قيمتها في أول خلية.',
                    style: Theme.of(context).textTheme.bodySmall),
              ),
            Expanded(child: DataTableView(key: ValueKey(_sheet), rows: s.rows)),
          ],
        );
      },
    );
  }
}

// ---------------- وورد ----------------
/// المستند بصفحاته كما يُطبع، أو نصه وحده للقراءة المريحة على الهاتف وللنسخ.
class WordFileView extends StatefulWidget {
  const WordFileView({super.key, required this.path, this.print});
  final String path;
  final ViewerPrintState? print;

  @override
  State<WordFileView> createState() => _WordFileViewState();
}

class _WordFileViewState extends State<WordFileView> {
  bool _text = false;
  final _ctrl = PdfViewerController();
  late final Future<Uint8List> _pdf = File(widget.path).readAsBytes().then(wordToPdfBytes);

  @override
  Widget build(BuildContext context) => Stack(children: [
        Positioned.fill(
          child: _text
              ? _WordText(path: widget.path, print: widget.print)
              : FutureBuilder<Uint8List>(
                  future: _pdf,
                  builder: (context, s) {
                    // تعذّر ترتيب الصفحات: النص يبقى مقروءاً
                    if (s.hasError) return _WordText(path: widget.path, print: widget.print);
                    if (!s.hasData) return const Center(child: CircularProgressIndicator());
                    return Directionality(
                      textDirection: TextDirection.ltr,
                      child: PdfViewer.data(
                        s.data!,
                        sourceName: 'word-${widget.path}',
                        controller: _ctrl,
                        params: PdfViewerParams(
                          backgroundColor: Theme.of(context).colorScheme.surfaceContainerLow,
                          onPageChanged: (n) => widget.print?.current.value = (n ?? 1) - 1,
                        ),
                      ),
                    );
                  },
                ),
        ),
        PositionedDirectional(
          bottom: 14,
          end: 14,
          child: FloatingActionButton.extended(
            heroTag: 'word_view',
            key: const Key('word_view_mode'),
            onPressed: () => setState(() {
              _text = !_text;
              if (_text) widget.print?.current.value = null;
            }),
            icon: Icon(_text ? Icons.article_outlined : Icons.text_snippet_outlined),
            label: Text(_text ? 'الصفحات' : 'النص'),
          ),
        ),
      ]);
}

class _WordText extends StatelessWidget {
  const _WordText({required this.path, this.print});
  final String path;
  final ViewerPrintState? print;

  @override
  Widget build(BuildContext context) {
    return _Loader<DocxDocument>(
      load: () async => compute(parseDocx, await File(path).readAsBytes()),
      builder: (context, doc) {
        if (doc.blocks.isEmpty) return const Center(child: Text('المستند فارغ'));
        return SelectionArea(
          onSelectionChanged: (c) => print?.selection.value = c?.plainText ?? '',
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 84),
            itemCount: doc.blocks.length,
            itemBuilder: (context, i) => _block(context, doc.blocks[i]),
          ),
        );
      },
    );
  }
}

Widget _block(BuildContext context, DocBlock b) {
  return switch (b) {
    DocParagraph p => _paragraph(context, p),
    DocTable t => _table(context, t),
  };
}

Widget _paragraph(BuildContext context, DocParagraph p) {
  final theme = Theme.of(context);
  final dark = theme.brightness == Brightness.dark;
  final text = p.plainText;
  final rtl = p.rtl ?? startsRtl(text);
  final headingSize = switch (p.headingLevel) { 1 => 24.0, 2 => 21.0, 3 => 19.0, 4 || 5 || 6 => 17.0, _ => null };

  final spans = <InlineSpan>[];
  if (p.listItem) spans.add(TextSpan(text: '${p.label}  '));
  for (final r in p.runs) {
    if (r.image != null) {
      spans.add(WidgetSpan(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Image.memory(r.image!, errorBuilder: (_, __, ___) => const SizedBox.shrink()),
        ),
      ));
      continue;
    }
    Color? color;
    if (r.color != null) {
      final c = Color(r.color!);
      final lum = c.computeLuminance();
      // نتجاهل الألوان الي ما تبين على الخلفية
      if (!(dark && lum < 0.15) && !(!dark && lum > 0.85)) color = c;
    }
    spans.add(TextSpan(
      text: r.text,
      style: TextStyle(
        fontWeight: (r.bold || p.headingLevel > 0) ? FontWeight.w700 : null,
        fontStyle: r.italic ? FontStyle.italic : null,
        decoration: TextDecoration.combine([
          if (r.underline) TextDecoration.underline,
          if (r.strike) TextDecoration.lineThrough,
        ]),
        fontSize: r.sizePt != null ? (r.sizePt! * 1.3).clamp(9.0, 48.0) : headingSize,
        color: color,
      ),
    ));
  }
  if (spans.isEmpty) return const SizedBox(height: 12);
  return Padding(
    padding: EdgeInsetsDirectional.only(bottom: 8, top: p.headingLevel > 0 ? 8 : 0, start: p.level * 18),
    child: Text.rich(
      TextSpan(children: spans, style: const TextStyle(fontSize: 15, height: 1.6)),
      textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
      textAlign: switch (p.align) {
        DocAlign.start => TextAlign.start,
        DocAlign.center => TextAlign.center,
        DocAlign.end => TextAlign.end,
        DocAlign.justify => TextAlign.justify,
      },
    ),
  );
}

Widget _table(BuildContext context, DocTable t) {
  final n = t.gridCount;
  if (n == 0 || t.rows.isEmpty) return const SizedBox.shrink();
  final scheme = Theme.of(context).colorScheme;
  final side = BorderSide(color: scheme.outline.withValues(alpha: 0.6));

  // عرض الأعمدة: من الملف نفسه (twip ÷ 15 ≈ بكسل)، وإلا متساوية
  const minCol = 56.0;
  final natural = t.gridWidths.isNotEmpty
      ? [for (final w in t.gridWidths) (w / 15.0) < minCol ? minCol : w / 15.0]
      : List<double>.filled(n, 120);
  final naturalTotal = natural.fold<double>(0, (a, b) => a + b);

  return LayoutBuilder(builder: (context, c) {
    // الإطار الخارجي بكسل من كل جهة
    final avail = c.maxWidth.isFinite ? c.maxWidth - 2 : naturalTotal;
    // إذا الجدول أصغر من الشاشة نكبّره ليملأها، وإذا أكبر نخليه يتمرر أفقياً
    final scale = naturalTotal < avail ? avail / naturalTotal : 1.0;
    final widths = [for (final w in natural) w * scale];
    final total = widths.fold<double>(0, (a, b) => a + b);

    double spanWidth(DocTableCell cell) {
      var w = 0.0;
      for (var i = cell.gridStart; i < cell.gridStart + cell.span && i < widths.length; i++) {
        w += widths[i];
      }
      return w <= 0 ? minCol : w;
    }

    final table = Directionality(
      textDirection: t.rtl ? TextDirection.rtl : TextDirection.ltr,
      child: Container(
        width: total + 2,
        decoration: BoxDecoration(border: Border(top: side, left: side, right: side)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final row in t.rows)
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < row.length; i++)
                      Container(
                        width: spanWidth(row[i]),
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          border: Border(
                            bottom: side,
                            // خط فاصل بين الخلايا (مو بعد آخر خلية)
                            right: (t.rtl || i == row.length - 1) ? BorderSide.none : side,
                            left: (t.rtl && i != row.length - 1) ? side : BorderSide.none,
                          ),
                        ),
                        child: Directionality(
                          textDirection: TextDirection.rtl,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [for (final b in row[i].blocks) _block(context, b)],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: total > avail + 0.5
          ? SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              reverse: t.rtl,
              child: table,
            )
          : table,
    );
  });
}

// ---------------- بوربوينت ----------------
class PowerPointFileView extends StatefulWidget {
  const PowerPointFileView({super.key, required this.path, this.print});
  final String path;
  final ViewerPrintState? print;

  @override
  State<PowerPointFileView> createState() => _PowerPointFileViewState();
}

class _PowerPointFileViewState extends State<PowerPointFileView> {
  final _pages = PageController();
  final _images = SlideImages();
  int _index = 0;

  /// النص وحده: للتحديد والنسخ.
  bool _text = false;

  @override
  void initState() {
    super.initState();
    widget.print?.current.value = 0;
  }

  @override
  void dispose() {
    _pages.dispose();
    _images.dispose();
    super.dispose();
  }

  void _by(int d) => _pages.animateToPage(_index + d, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);

  @override
  Widget build(BuildContext context) {
    return _Loader<(PptxPkg, PptxPresentation)>(
      load: () async {
        final b = await File(widget.path).readAsBytes();
        return (PptxPkg(b), await compute(parsePptx, b));
      },
      builder: (context, both) {
        final (pkg, pres) = both;
        final (w, h) = pkg.size;
        final rd = SlideReader(pkg), slides = <int, PSlide>{};
        final n = pkg.slides.length;
        if (n == 0) return const Center(child: Text('لا توجد شرائح'));
        return StatefulBuilder(
          builder: (context, set) => Column(children: [
            Expanded(
              child: PageView.builder(
                controller: _pages,
                itemCount: n,
                onPageChanged: (i) {
                  set(() => _index = i);
                  widget.print?.current.value = i;
                },
                itemBuilder: (context, i) => _text && i < pres.slides.length
                    ? _SlideCard(slide: pres.slides[i], number: i + 1)
                    : InteractiveViewer(
                        maxScale: 6,
                        child: Center(
                          child: Padding(
                            padding: const EdgeInsets.all(10),
                            child: AspectRatio(
                              aspectRatio: w / h,
                              child: DecoratedBox(
                                decoration: const BoxDecoration(boxShadow: [BoxShadow(color: Color(0x33000000), blurRadius: 12, offset: Offset(0, 3))]),
                                child: SlideView(key: Key('read_slide_$i'), slide: slides[i] ??= rd.read(i), size: Size(w, h), images: _images),
                              ),
                            ),
                          ),
                        ),
                      ),
              ),
            ),
            if (!_text && pkg.notesText(_index).trim().isNotEmpty)
              Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Text('ملاحظات: ${pkg.notesText(_index)}', maxLines: 2, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodySmall)),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                IconButton(key: const Key('read_text'), tooltip: _text ? 'الشرائح بشكلها' : 'النص للنسخ', isSelected: _text, onPressed: () => set(() => _text = !_text), icon: const Icon(Icons.text_snippet_outlined)),
                // الأيقونات تنرسم مثل ما هي (بدون قلب تلقائي): السابق على اليمين ←، والتالي على اليسار
                IconButton(tooltip: 'الشريحة السابقة', icon: const Icon(Icons.chevron_right_rounded, textDirection: TextDirection.ltr), onPressed: _index > 0 ? () => _by(-1) : null),
                Text('${_index + 1} / $n'),
                IconButton(tooltip: 'الشريحة التالية', icon: const Icon(Icons.chevron_left_rounded, textDirection: TextDirection.ltr), onPressed: _index < n - 1 ? () => _by(1) : null),
                IconButton(
                  key: const Key('read_show'),
                  tooltip: 'عرض ملء الشاشة',
                  icon: const Icon(Icons.slideshow_rounded),
                  onPressed: () async {
                    final at = await Navigator.push<int>(context, MaterialPageRoute(builder: (_) => SlideShowScreen(pkg: pkg, images: _images, start: _index)));
                    if (at != null && _pages.hasClients) _pages.jumpToPage(at);
                  },
                ),
              ]),
            ),
          ]),
        );
      },
    );
  }
}

class _SlideCard extends StatelessWidget {
  const _SlideCard({required this.slide, required this.number});
  final PptxSlide slide;
  final int number;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.all(12),
      child: SelectionArea(
        child: ListView(
          padding: const EdgeInsets.all(18),
          children: [
            Text('شريحة $number', style: theme.textTheme.labelMedium),
            const SizedBox(height: 8),
            if (slide.items.isEmpty) const Text('(شريحة فارغة)'),
            for (final item in slide.items)
              switch (item) {
                SlideText t => Padding(
                    padding: EdgeInsetsDirectional.only(start: t.isTitle ? 0 : 12.0 + t.level * 16, bottom: 6),
                    child: Text(
                      t.isTitle ? t.text : '•  ${t.text}',
                      textDirection: startsRtl(t.text) ? TextDirection.rtl : TextDirection.ltr,
                      style: t.isTitle
                          ? theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)
                          : theme.textTheme.bodyLarge?.copyWith(
                              fontWeight: t.bold ? FontWeight.w700 : null),
                    ),
                  ),
                SlideImage img => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Image.memory(img.bytes, errorBuilder: (_, __, ___) => const SizedBox.shrink()),
                  ),
                SlideTable tb when tb.rows.isNotEmpty && tb.rows.first.isNotEmpty => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Table(
                      border: TableBorder.all(color: theme.colorScheme.outlineVariant),
                      children: [
                        for (final r in tb.rows)
                          TableRow(children: [
                            for (final c in r)
                              Padding(padding: const EdgeInsets.all(6), child: Text(c)),
                          ]),
                      ],
                    ),
                  ),
                SlideTable _ => const SizedBox.shrink(),
              },
          ],
        ),
      ),
    );
  }
}
