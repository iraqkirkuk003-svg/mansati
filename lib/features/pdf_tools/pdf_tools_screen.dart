import 'dart:typed_data';

import 'package:flutter/material.dart';
import '../common/ui.dart';
import 'package:image/image.dart' as img;

import '../../core/convert/pdf_builder.dart';
import '../../core/convert/pdf_tools.dart';
import '../../core/file_kind.dart';
import '../../core/file_store.dart';
import '../common/output.dart';
import '../common/hint.dart';
import '../common/pick.dart';
import '../print/print_options_screen.dart' show printFile;
import '../pdf_edit/pdf_edit_screen.dart';
import '../ai/ai_screen.dart';
import '../converter/converter_screen.dart';
import '../video_tools/video_tools_screen.dart' show MediaToolCard;
import 'pdf_more_tools.dart';
import '../../core/errors.dart';

/// أداة في قسم PDF.
class PdfTool {
  const PdfTool(this.id, this.icon, this.title, this.help, this.run, {this.batch = false});
  final String id;
  final IconData icon;
  final String title, help;
  final Future<void> Function(BuildContext) run;
  final bool batch;
}

Future<void> _open(BuildContext context, Widget Function(StoredFile f) page) async {
  final f = await pickStoredFiles(context, kinds: {FileKind.pdf}, multiple: false, title: 'اختر ملف PDF');
  if (f.isNotEmpty && context.mounted) await Navigator.push(context, MaterialPageRoute(builder: (_) => page(f.first)));
}

/// مجموعات أدوات PDF بالترتيب الظاهر.
final pdfToolGroups = <(String, List<PdfTool>)>[
  ('التحويل', [
    PdfTool('to_pdf', Icons.picture_as_pdf_rounded, 'تحويل إلى PDF', 'من وورد وإكسل وبوربوينت والصور والنصوص، بالشكل نفسه.',
        (c) => Navigator.push(c, MaterialPageRoute(builder: (_) => const ConverterScreen()))),
    PdfTool('from_pdf', Icons.transform_rounded, 'تحويل PDF إلى وورد وإكسل', 'إلى وورد قابل للتعديل، أو إكسل، أو بوربوينت، أو نص.',
        (c) => Navigator.push(c, MaterialPageRoute(builder: (_) => const ConverterScreen()))),
    PdfTool('images', Icons.image_rounded, 'PDF إلى صور JPG وPNG', 'كل صفحة صورة بدقة تختارها، لكل الصفحات أو بعضها.', pdfToImages, batch: true),
  ]),
  ('الصفحات', [
    PdfTool('merge', Icons.merge_rounded, 'دمج', 'عدة ملفات PDF في ملف واحد بالترتيب الذي تريده.', (c) => Navigator.push(c, MaterialPageRoute(builder: (_) => const _MergeScreen()))),
    PdfTool('split', Icons.call_split_rounded, 'تقسيم', 'كل صفحة في ملف، أو نطاقات مثل 1-3، 5.', (c) async {
      final f = await pickStoredFiles(c, kinds: {FileKind.pdf}, multiple: false, title: 'اختر ملف PDF');
      if (f.isNotEmpty && c.mounted) await _split(c, f.first);
    }),
    PdfTool('pages', Icons.view_carousel_rounded, 'ترتيب وحذف وتدوير واستخراج', 'تعرض الصفحات فتختار، وترتّب، وتدوّر، وتحذف، أو تستخرج صفحات محددة.',
        (c) => _open(c, (f) => _PagesScreen(file: f))),
    PdfTool('print', Icons.print_rounded, 'طباعة', 'كل الصفحات أو التحديد من المصغّرات أو صفحات بالأرقام، وحجم الورق والاتجاه والهوامش والألوان والنسخ.', (c) async {
      final f = await pickStoredFiles(c, kinds: {FileKind.pdf}, multiple: false, title: 'اختر ملف PDF للطباعة');
      if (f.isNotEmpty && c.mounted) await printFile(c, f.first);
    }),
    PdfTool('compress', Icons.compress_rounded, 'ضغط (تصغير الحجم)', 'يحوّل الصفحات إلى صور بجودة أقل. يصغّر الحجم كثيراً، لكن النص لا يبقى قابلاً للنسخ.', (c) async {
      final f = await pickStoredFiles(c, kinds: {FileKind.pdf}, multiple: false, title: 'اختر ملف PDF');
      if (f.isNotEmpty && c.mounted) await _compress(c, f.first);
    }),
  ]),
  ('التعديل والإضافات', [
    PdfTool('edit', Icons.edit_note_rounded, 'تعديل وطباعة', 'عدّل أي نص بالملف، أضف نصاً أو صورة، امسح جزءاً، واطبع ما تختار من الصفحات.', (c) async {
      final f = await pickStoredFiles(c, kinds: {FileKind.pdf}, multiple: false, title: 'اختر ملف PDF');
      if (f.isNotEmpty && c.mounted) await PdfEditScreen.open(c, f.first.path, f.first.name);
    }),
    PdfTool('watermark', Icons.branding_watermark_rounded, 'علامة مائية', 'نص أو شعار شفاف على الصفحات، بالزاوية والحجم اللذين تختارهما.', watermarkPdf, batch: true),
    PdfTool('numbers', Icons.format_list_numbered_rounded, 'ترقيم الصفحات', 'رقم كل صفحة في الموضع والشكل الذي تريده، مع خيار ترك الغلاف.', numberPdf, batch: true),
    PdfTool('header', Icons.view_day_rounded, 'رأس وتذييل', 'نص أعلى وأسفل كل صفحة: عنوان، تاريخ، اسم الملف، ورقم الصفحة.', headerFooterPdf, batch: true),
    PdfTool('sign', Icons.draw_rounded, 'توقيع وختم', 'ارسم توقيعك أو اختر صورة الختم، وضعه في الصفحات التي تريدها.', signPdf, batch: true),
    PdfTool('note', Icons.sticky_note_2_rounded, 'ملاحظات وتعليقات', 'تعليق PDF حقيقي على صفحة، مع مربع ظاهر عند الطباعة إن أردت.', notePdf),
  ]),
  ('الحماية', [
    PdfTool('protect', Icons.lock_rounded, 'حماية بكلمة مرور', 'تشفير AES-256: لا يُفتح الملف إلا بكلمة المرور، مع التحكم في الطباعة والنسخ.', protectPdf, batch: true),
    PdfTool('unlock', Icons.lock_open_rounded, 'إزالة كلمة المرور', 'نسخة غير محمية من ملف تعرف كلمة مروره.', unlockPdf, batch: true),
  ]),
  ('الاستخراج والبحث', [
    PdfTool('search', Icons.manage_search_rounded, 'البحث داخل PDF', 'كل سطر فيه الكلمة مع رقم صفحته، ويفتح الصفحة بضغطة.', searchPdf),
    PdfTool('text', Icons.text_snippet_rounded, 'استخراج النص', 'نص الصفحات كما هو، إلى ملف نصي أو وورد.', (c) => Navigator.push(c, MaterialPageRoute(builder: (_) => const ConverterScreen()))),
    PdfTool('extract_images', Icons.collections_rounded, 'استخراج الصور', 'الصور المضمّنة في الملف بدقتها الأصلية، والمكرر يُحفظ مرة واحدة.', extractPdfImages, batch: true),
  ]),
  ('الممسوح ضوئياً والذكاء', [
    PdfTool('ocr', Icons.document_scanner_rounded, 'التعرف الضوئي (OCR)', 'يقرأ الكتابة العربية من الصفحات المصوّرة بدون إنترنت، إلى وورد ونص.', ocrPdfOffline),
    PdfTool('enhance', Icons.auto_fix_high_rounded, 'تحسين الممسوح وتصحيح الميلان', 'يعدّل الصفحات المائلة ويرفع وضوح الكتابة ويبيّض الخلفية.', enhanceScannedPdf, batch: true),
    PdfTool('translate', Icons.translate_rounded, 'ترجمة PDF', 'عربي ↔ إنجليزي مع الحفاظ على شكل الصفحات (يحتاج إنترنت).',
        (c) => Navigator.push(c, MaterialPageRoute(builder: (_) => const AiScreen(tools: ['translate'], title: 'ترجمة الملفات')))),
    PdfTool('summary', Icons.summarize_rounded, 'تلخيص PDF', 'ملخص قصير أو متوسط أو مفصّل بالذكاء الاصطناعي (يحتاج إنترنت).', summarizePdf),
    PdfTool('aloud', Icons.record_voice_over_rounded, 'قراءة PDF صوتياً', 'يحوّل نص الملف إلى ملف صوتي بصوت طبيعي (يحتاج إنترنت).', readPdfAloud),
  ]),
];

class PdfToolsScreen extends StatelessWidget {
  const PdfToolsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('أدوات PDF')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          for (final (group, tools) in pdfToolGroups) ...[
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 4, top: 8, bottom: 10),
              child: Text(group, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800, color: cs.primary)),
            ),
            TileGrid(minWidth: 300, children: [
              for (final t in tools)
                MediaToolCard(key: Key('pdftool_${t.id}'), icon: t.icon, title: t.title, help: t.help, batch: t.batch, onTap: () => t.run(context)),
            ]),
            const SizedBox(height: 10),
          ],
        ],
      ),
    );
  }
}

/// يفك نص مثل "1-3, 5, 8-9" إلى أرقام صفحات (من 0).
List<List<int>> parseRanges(String text, int pageCount) {
  final out = <List<int>>[];
  for (final part in text.split(RegExp(r'[,،;]'))) {
    final p = part.trim();
    if (p.isEmpty) continue;
    final m = RegExp(r'^(\d+)\s*-\s*(\d+)$').firstMatch(p);
    if (m != null) {
      var a = int.parse(m.group(1)!), b = int.parse(m.group(2)!);
      if (a > b) (a, b) = (b, a);
      final r = [for (var i = a; i <= b; i++) if (i >= 1 && i <= pageCount) i - 1];
      if (r.isNotEmpty) out.add(r);
    } else {
      final n = int.tryParse(p);
      if (n != null && n >= 1 && n <= pageCount) out.add([n - 1]);
    }
  }
  return out;
}

Future<void> _split(BuildContext context, StoredFile f) async {
  final n = await pdfPageCount(f.path);
  if (!context.mounted) return;
  final c = TextEditingController();
  final mode = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('تقسيم ($n صفحة)'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(
          controller: c,
          decoration: const InputDecoration(
            labelText: 'النطاقات (اختياري)',
            hintText: 'مثال: 1-3, 5, 7-9',
            helperText: 'كل نطاق في ملف. اتركه فارغاً = كل صفحة في ملف',
          ),
        ),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
        FilledButton(onPressed: () => Navigator.pop(ctx, 'ok'), child: const Text('تقسيم')),
      ],
    ),
  );
  if (mode == null || !context.mounted) return;
  final ranges = c.text.trim().isEmpty ? [for (var i = 0; i < n; i++) [i]] : parseRanges(c.text, n);
  if (ranges.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('النطاقات غير صحيحة')));
    return;
  }
  final res = await runWithProgress(context, 'جارٍ التقسيم...', () async {
    final out = <(String, Uint8List)>[];
    for (final r in ranges) {
      final label = r.length == 1 ? '${r.first + 1}' : '${r.first + 1}-${r.last + 1}';
      out.add(('${baseName(f.name)} - $label.pdf', await assemblePdf([f.path], [for (final p in r) PageRef(0, p)])));
    }
    return out;
  });
  if (res != null && context.mounted) await deliverOutputs(context, res);
}

Future<void> _compress(BuildContext context, StoredFile f) async {
  final level = await showDialog<int>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: const Text('مستوى الضغط'),
      children: [
        SimpleDialogOption(onPressed: () => Navigator.pop(ctx, 0), child: const Text('خفيف (جودة عالية)')),
        SimpleDialogOption(onPressed: () => Navigator.pop(ctx, 1), child: const Text('متوسط (مناسب للواتساب)')),
        SimpleDialogOption(onPressed: () => Navigator.pop(ctx, 2), child: const Text('قوي (أصغر حجم)')),
      ],
    ),
  );
  if (level == null || !context.mounted) return;
  final dpi = [150.0, 110.0, 80.0][level];
  final quality = [80, 65, 50][level];
  final res = await runWithProgress(context, 'جارٍ الضغط...', () async {
    final pngs = await pdfToPngs(f.path, dpi: dpi);
    final jpgs = [
      for (final p in pngs) Uint8List.fromList(img.encodeJpg(img.decodePng(p)!, quality: quality)),
    ];
    final pdf = await imagesToPdf(jpgs, fit: ImageFit.a4Full);
    return [('${baseName(f.name)} (مضغوط).pdf', pdf)];
  });
  if (res != null && context.mounted) {
    final before = f.size, after = res.first.$2.length;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('الحجم: ${formatSize(before)} ← ${formatSize(after)}'),
    ));
    await deliverOutputs(context, res);
  }
}

// ---------------- الدمج ----------------
class _MergeScreen extends StatefulWidget {
  const _MergeScreen();
  @override
  State<_MergeScreen> createState() => _MergeScreenState();
}

class _MergeScreenState extends State<_MergeScreen> {
  final _files = <StoredFile>[];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('دمج ملفات PDF')),
      floatingActionButton: _files.length < 2
          ? null
          : FloatingActionButton.extended(
              icon: const Icon(Icons.merge_rounded),
              label: Text('دمج ${_files.length} ملفات'),
              onPressed: () async {
                final res = await runWithProgress(context, 'جارٍ الدمج...',
                    () async => [('مدموج (${_files.length} ملفات).pdf', await mergePdfs([for (final f in _files) f.path]))]);
                if (res != null && context.mounted) await deliverOutputs(context, res);
              },
            ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: FilledButton.icon(
              icon: const Icon(Icons.add_rounded),
              label: const Text('إضافة ملفات'),
              onPressed: () async {
                final f = await pickStoredFiles(context, kinds: {FileKind.pdf}, title: 'اختر ملفات PDF');
                setState(() => _files.addAll(f));
              },
            ),
          ),
          BlockedReason(_files.length < 2 ? 'اختر ملفَّي PDF أو أكثر ليظهر زر الدمج' : null),
          const Text('اسحب الملف من ☰ لتغيير ترتيبه'),
          Expanded(
            child: ReorderableListView.builder(
              itemCount: _files.length,
              onReorder: (a, b) => setState(() {
                if (b > a) b--;
                _files.insert(b, _files.removeAt(a));
              }),
              itemBuilder: (context, i) => ListTile(
                key: ValueKey('${_files[i].id}#$i'),
                leading: CircleAvatar(child: Text('${i + 1}')),
                title: Text(_files[i].name, maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  IconButton(tooltip: 'إزالة الملف من القائمة', 
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => removeWithUndo(context, _files, i, () => setState(() {}), message: 'أُزيل الملف من القائمة'),
                  ),
                  ReorderableDragStartListener(index: i, child: const Icon(Icons.drag_handle_rounded)),
                ]),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------- الصفحات ----------------
class _Page {
  _Page(this.index, this.thumb);
  final int index;
  final Uint8List? thumb;
  int rotate = 0;
  bool selected = false;
}

class _PagesScreen extends StatefulWidget {
  const _PagesScreen({required this.file});
  final StoredFile file;
  @override
  State<_PagesScreen> createState() => _PagesScreenState();
}

class _PagesScreenState extends State<_PagesScreen> {
  List<_Page>? _pages;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final n = await pdfPageCount(widget.file.path);
      // مصغرات للملفات الي صفحاتها قليلة، والكبيرة بدون مصغرات حتى ما يثقل
      final thumbs = n <= 80 ? await pdfToPngs(widget.file.path, dpi: 28) : <Uint8List>[];
      setState(() => _pages = [for (var i = 0; i < n; i++) _Page(i, i < thumbs.length ? thumbs[i] : null)]);
    } catch (e) {
      setState(() => _error = friendlyError(e));
    }
  }

  Future<void> _save({required bool onlySelected}) async {
    final pages = _pages!.where((p) => !onlySelected || p.selected).toList();
    if (pages.isEmpty) return;
    final res = await runWithProgress(context, 'جارٍ الحفظ...', () async {
      final pdf = await assemblePdf([widget.file.path], [for (final p in pages) PageRef(0, p.index, rotate: p.rotate)]);
      final suffix = onlySelected ? 'صفحات مختارة' : 'معدّل';
      return [('${baseName(widget.file.name)} ($suffix).pdf', pdf)];
    });
    if (res != null && mounted) await deliverOutputs(context, res);
  }

  @override
  Widget build(BuildContext context) {
    final pages = _pages;
    final sel = pages?.where((p) => p.selected).length ?? 0;
    return Scaffold(
      appBar: AppBar(
        title: Text(sel == 0 ? 'الصفحات' : 'محدد $sel'),
        actions: [
          if (pages != null)
            IconButton(
              tooltip: 'تحديد الكل',
              icon: const Icon(Icons.select_all_rounded),
              onPressed: () => setState(() {
                final all = pages.every((p) => p.selected);
                for (final p in pages) {
                  p.selected = !all;
                }
              }),
            ),
        ],
      ),
      bottomNavigationBar: pages == null
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    FilledButton.tonalIcon(
                      icon: const Icon(Icons.rotate_right_rounded),
                      label: const Text('تدوير المحدد'),
                      onPressed: sel == 0 ? null : () => setState(() {
                        for (final p in pages.where((p) => p.selected)) {
                          p.rotate = (p.rotate + 1) % 4;
                        }
                      }),
                    ),
                    FilledButton.tonalIcon(
                      icon: const Icon(Icons.delete_outline_rounded),
                      label: const Text('حذف المحدد'),
                      onPressed: sel == 0 || sel == pages.length
                          ? null
                          : () => setState(() => pages.removeWhere((p) => p.selected)),
                    ),
                    FilledButton.tonalIcon(
                      icon: const Icon(Icons.file_copy_rounded),
                      label: const Text('استخراج المحدد'),
                      onPressed: sel == 0 ? null : () => _save(onlySelected: true),
                    ),
                    FilledButton.icon(
                      icon: const Icon(Icons.save_rounded),
                      label: const Text('حفظ نسخة معدلة'),
                      onPressed: () => _save(onlySelected: false),
                    ),
                  ],
                ),
              ),
            ),
      body: _error != null
          ? Center(child: Text('تعذّر فتح الملف: $_error'))
          : pages == null
              ? const Center(child: CircularProgressIndicator())
              : Column(children: [
                  const Padding(
                    padding: EdgeInsets.all(8),
                    child: Text('اضغط على الصفحة لتحديدها، واسحبها من ☰ لتغيير الترتيب'),
                  ),
                  Expanded(
                    child: ReorderableListView.builder(
                      itemCount: pages.length,
                      onReorder: (a, b) => setState(() {
                        if (b > a) b--;
                        pages.insert(b, pages.removeAt(a));
                      }),
                      itemBuilder: (context, i) {
                        final p = pages[i];
                        return ListTile(
                          key: ValueKey(p.index),
                          selected: p.selected,
                          onTap: () => setState(() => p.selected = !p.selected),
                          leading: SizedBox(
                            width: 48,
                            height: 64,
                            child: p.thumb == null
                                ? const Icon(Icons.description_outlined)
                                : RotatedBox(quarterTurns: p.rotate, child: Image.memory(p.thumb!)),
                          ),
                          title: Text('صفحة ${p.index + 1}'),
                          subtitle: Text(p.rotate == 0 ? 'الموقع الحالي: ${i + 1}' : 'الموقع: ${i + 1} • مدوّرة ${p.rotate * 90}°'),
                          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                            Checkbox(value: p.selected, onChanged: (v) => setState(() => p.selected = v ?? false)),
                            ReorderableDragStartListener(index: i, child: const Icon(Icons.drag_handle_rounded)),
                          ]),
                        );
                      },
                    ),
                  ),
                ]),
    );
  }
}
