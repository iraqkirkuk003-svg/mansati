import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../common/fill_layout.dart';

import '../../core/ai/ai_features.dart';
import '../../core/ai/groq_client.dart';
import '../../core/convert/fonts.dart';
import '../../core/convert/pdf_tools.dart';
import '../../core/file_kind.dart';
import '../../core/file_store.dart';
import '../../core/ooxml/docx_parser.dart';
import '../../core/ooxml/pptx_parser.dart';
import '../../core/ooxml/spreadsheet.dart';
import '../../core/tables/docx_builder.dart';
import '../../core/tables/xlsx_builder.dart';
import '../../core/text_decode.dart';
import '../../core/translate/doc_translate.dart';
import '../../core/translate/pdf_translate.dart';
import '../common/output.dart';
import '../common/pick.dart';
import '../common/task_hub.dart';
import '../reader/table_view.dart';
import '../../core/ar_text.dart';

/// أدوات الذكاء الاصطناعي (تحتاج نت).
class AiScreen extends StatelessWidget {
  const AiScreen({super.key, this.tools = allTools, this.title = 'الذكاء الاصطناعي'});

  /// الأدوات الي تبين: 'table' / 'copy' / 'ocr' / 'translate'
  final List<String> tools;
  final String title;

  static const allTools = ['table', 'copy', 'ocr', 'translate'];
  static const tableTools = ['table', 'copy'];
  static const textTools = ['ocr', 'translate'];

  @override
  Widget build(BuildContext context) {
    final ai = GroqClient();
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final all = <(String, IconData, Color, String, String, List<String>, Future<void> Function(BuildContext))>[
      ('table', Icons.table_chart_rounded, const Color(0xFF16A34A), 'جدول من صورة', 'صوّر كشفاً أو جدولاً، فتحصل على ملف إكسل ووورد قابل للتعديل.',
          ['صورة أو كشف ورقي', 'مراجعة قبل الحفظ', 'إكسل ووورد'], _table),
      ('copy', Icons.auto_awesome_rounded, const Color(0xFFD946EF), 'إنشاء مماثل', 'صورة نموذج أو جدول، فينشئ ملفاً بالشكل والأعمدة نفسها.',
          ['العنوان والأعمدة نفسها', 'مراجعة قبل الحفظ', 'إكسل ووورد'], _copy),
      ('ocr', Icons.text_snippet_rounded, const Color(0xFF0891B2), 'نص من صورة', 'يقرأ كل الكتابة في الصورة لتنسخها أو تحفظها.',
          ['عربي وإنجليزي', 'نسخ بضغطة', 'حفظ وورد أو نص'], _ocr),
      ('translate', Icons.translate_rounded, const Color(0xFF4F46E5), 'ترجمة', 'ملفات وورد وإكسل وبوربوينت وPDF وصور، بالشكل نفسه.',
          ['عربي ↔ إنجليزي', 'التنسيق كما هو', 'كل الصفحات'], _translate),
    ];
    final shown = [for (final id in tools) all.firstWhere((t) => t.$1 == id)];
    Widget tile((String, IconData, Color, String, String, List<String>, Future<void> Function(BuildContext)) t) => Card(
          key: Key('ai_tool_${t.$1}'),
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: ai.hasKey ? () => t.$7(context) : null,
            hoverColor: t.$3.withValues(alpha: 0.07),
            child: Ink(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                    begin: AlignmentDirectional.topStart, end: AlignmentDirectional.bottomEnd, colors: [t.$3.withValues(alpha: 0.13), Colors.transparent], stops: const [0, 0.8]),
              ),
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  const Spacer(),
                  Center(child: AccentIcon(t.$2, t.$3, size: 38, solid: true)),
                  const SizedBox(height: 14),
                  Text(t.$4, textAlign: TextAlign.center, style: tt.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 4),
                  Text(t.$5, textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant, height: 1.6)),
                  const SizedBox(height: 12),
                  Wrap(alignment: WrapAlignment.center, spacing: 14, runSpacing: 6, children: [
                    for (final p in t.$6)
                      Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.check_circle_rounded, size: 16, color: accentOn(context, t.$3)),
                        const SizedBox(width: 5),
                        Text(p, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                      ]),
                  ]),
                  const Spacer(),
                ]),
              ),
            ),
          ),
        );
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: LayoutBuilder(
        builder: (context, box) => FillPage(children: [
          if (!ai.hasKey) ...[
            const Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: EdgeInsets.all(12),
                child: Text('مفتاح الذكاء (Gemini أو Groq) غير موجود في هذه النسخة، لذا أدوات الذكاء معطّلة.'),
              ),
            ),
            const SizedBox(height: 12),
          ],
          ...fillRows(count: shown.length, cols: box.maxWidth >= 700 ? 2 : 1, builder: (i, _) => tile(shown[i])),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: cs.surfaceContainerHigh, borderRadius: BorderRadius.circular(14)),
            child: Row(children: [
              Icon(Icons.privacy_tip_rounded, size: 20, color: cs.primary),
              const SizedBox(width: 10),
              const Expanded(
                child: Text('تُرسل الصورة أو النص إلى خدمة الذكاء الاصطناعي (Gemini أو Groq) لقراءتها، فلا تستخدمها للمستمسكات. بدون إنترنت: استخدم الماسح والمحوّل.',
                    style: TextStyle(height: 1.6, fontSize: 13)),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}

Future<Uint8List?> _pickImage(BuildContext context) async {
  final f = await pickStoredFiles(context, kinds: {FileKind.image}, multiple: false, title: 'اختر صورة');
  if (f.isEmpty) return null;
  return File(f.first.path).readAsBytes();
}

Future<void> _table(BuildContext context) async {
  final img = await _pickImage(context);
  if (img == null || !context.mounted) return;
  final rows = await runWithProgress(context, 'جارٍ قراءة الجدول...', () => extractTableFromImage(GroqClient(), img));
  if (rows == null || !context.mounted) return;
  await _confirmAndSave(context, rows, 'جدول من صورة', '');
}

Future<void> _copy(BuildContext context) async {
  final img = await _pickImage(context);
  if (img == null || !context.mounted) return;
  final r = await runWithProgress(context, 'جارٍ فهم الشكل...', () => replicateFromImage(GroqClient(), img));
  if (r == null || !context.mounted) return;
  await _confirmAndSave(context, r.rows, r.title.isEmpty ? 'نموذج' : r.title, r.title);
}

Future<void> _confirmAndSave(BuildContext context, List<List<String>> rows, String name, String title) async {
  final ok = await Navigator.push<bool>(
    context,
    MaterialPageRoute(
      builder: (ctx) => Scaffold(
        appBar: AppBar(title: const Text('راجع النتيجة')),
        body: Column(children: [
          const Padding(
            padding: EdgeInsets.all(10),
            child: Text('قارنها مع الصورة. القراءة بالذكاء قد تخطئ في حرف أو رقم.'),
          ),
          Expanded(child: DataTableView(rows: rows)),
        ]),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حفظ بصيغة إكسل ووورد')),
          ),
        ),
      ),
    ),
  );
  if (ok != true || !context.mounted) return;
  await deliverOutputs(context, [
    ('$name.xlsx', buildXlsx([(name, rows)], grid: true)),
    ('$name.docx', buildDocx(title: title, table: rows)),
  ]);
}

Future<void> _ocr(BuildContext context) async {
  final img = await _pickImage(context);
  if (img == null || !context.mounted) return;
  final text = await runWithProgress(context, 'جارٍ قراءة النص...', () => readTextFromImage(GroqClient(), img));
  if (text == null || !context.mounted) return;
  await deliverOutputs(context, [
    ('نص من صورة.txt', Uint8List.fromList(utf8.encode(text))),
    ('نص من صورة.docx', buildDocx(paragraphs: text.split('\n'))),
  ]);
}


Future<void> _translate(BuildContext context) async {
  final c = TextEditingController();
  bool? toArabic;
  final source = await showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setD) => AlertDialog(
        title: const Text('ترجمة'),
        content: SizedBox(
          width: 480,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: c, maxLines: 6, decoration: const InputDecoration(hintText: 'الصق النص هنا، أو اختر ملفات')),
            const SizedBox(height: 8),
            SegmentedButton<bool?>(
              segments: const [
                ButtonSegment(value: null, label: Text('تلقائي')),
                ButtonSegment(value: true, label: Text('← عربي')),
                ButtonSegment(value: false, label: Text('← إنجليزي')),
              ],
              selected: {toArabic},
              onSelectionChanged: (s) => setD(() => toArabic = s.first),
            ),
            const SizedBox(height: 8),
            const Text(
              'تُترجم الملفات نفسها مع الحفاظ على شكلها: وورد، إكسل (xlsx و xls)، بوربوينت، PDF، صور، CSV ونص.',
              style: TextStyle(fontSize: 12),
            ),
          ]),
        ),
        actions: [
          TextButton.icon(
            key: const Key('tr_files'),
            onPressed: () => Navigator.pop(ctx, 'file'),
            icon: const Icon(Icons.attach_file_rounded),
            label: const Text('ملفات'),
          ),
          FilledButton(onPressed: () => Navigator.pop(ctx, 'text'), child: const Text('ترجم النص')),
        ],
      ),
    ),
  );
  if (source == null || !context.mounted) return;
  if (source == 'text') {
    final text = c.text;
    if (text.trim().isEmpty) return;
    final dir = toArabic ?? guessToArabic([text]);
    final out = await runTask(context, 'جارٍ الترجمة', (task) async {
      return translatePlain(text, groqTranslator(GroqClient(), toArabic: dir, onProgress: (d, t) {
        task.check();
        task.update(d, t);
      }));
    });
    if (out == null) return;
    await deliverOutputs(context, [
      ('ترجمة.docx', buildDocx(paragraphs: out.split('\n'))),
      ('ترجمة.txt', Uint8List.fromList(utf8.encode(out))),
    ]);
    return;
  }
  final files = await pickStoredFiles(
    context,
    kinds: {FileKind.word, FileKind.excel, FileKind.powerpoint, FileKind.pdf, FileKind.image, FileKind.csv, FileKind.text},
    title: 'الملفات التي تريد ترجمتها',
  );
  if (files.isEmpty || !context.mounted) return;
  final font = await loadTranslateFont();
  if (!context.mounted) return;
  final notes = <String>[];
  final out = await runTask(context, 'جارٍ ترجمة ${counted(files.length, 'ملف', gen: true)}', (task) async {
    final results = <(String, Uint8List)>[];
    for (var fi = 0; fi < files.length; fi++) {
      final f = files[fi];
      task.check();
      final label = 'ملف ${fi + 1} من ${files.length}: ${prettyName(f.name)}';
      task.fraction(fi / files.length, label);
      final b = await File(f.path).readAsBytes();
      final name = '${baseName(f.name)} (مترجم)';
      final ext = f.name.contains('.') ? f.name.substring(f.name.lastIndexOf('.') + 1).toLowerCase() : '';
      final dir = toArabic ?? guessToArabic([await _sampleText(f, b)]);
      final tr = groqTranslator(GroqClient(), toArabic: dir, onProgress: (done, total) {
        task.check();
        task.fraction((fi + (total == 0 ? 1 : done / total)) / files.length, label);
      });
      switch (f.kind) {
        case FileKind.word:
          results.add(('$name.docx', await translateDocx(b, tr, toArabic: dir)));
        case FileKind.excel:
          if (isLegacyXls(b)) {
            results.add(('$name.xls', await translateXls(b, tr, toArabic: dir)));
          } else {
            results.add(('$name.xlsx', await translateXlsx(b, tr, toArabic: dir)));
          }
        case FileKind.powerpoint:
          results.add(('$name.pptx', await translatePptx(b, tr, toArabic: dir)));
        case FileKind.pdf:
          final pf = await loadPdfFonts();
          final r = await translatePdf(f.path, tr, toArabic: dir, font: font, arabicFont: pf.regular, arabicBold: pf.bold);
          results.add(('$name.pdf', r.pdf));
          if (r.scannedPages.isNotEmpty) {
            // صفحات مصورة: نقراها ونترجمها بالذكاء بملف وورد
            // الصفحات المصوّرة: كل صفحة لحالها بالنسبة، وإذا وحدة فشلت الباقي يكمل (والـPDF المترجم ما يضيع)
            task.fraction(0, 'قراءة الصفحات المصوّرة…');
            final pages = await pdfToPngs(f.path, pages: r.scannedPages, dpi: 130);
            final paras = <String>[];
            final failed = <int>[];
            for (var i = 0; i < pages.length; i++) {
              task.check();
              task.fraction(i / pages.length, 'صفحة مصوّرة ${i + 1} من ${pages.length}: ${f.name}');
              paras.add('— صفحة ${r.scannedPages[i] + 1} —');
              try {
                paras.addAll((await withNetRetry(() => translateImageText(GroqClient(), pages[i], toArabic: toArabic))).split('\n'));
              } on TaskCancelled {
                rethrow;
              } catch (_) {
                failed.add(r.scannedPages[i] + 1);
                paras.add('(تعذّرت ترجمة هذه الصفحة)');
              }
            }
            task.fraction(1, 'صفحة مصوّرة ${pages.length} من ${pages.length}');
            results.add(('$name - الصفحات المصورة.docx', buildDocx(paragraphs: paras)));
            notes.add('${f.name}: ${counted(r.scannedPages.length, 'صفحة', adj: 'مصوّر')} تُرجمت في ملف وورد بجانب الـ PDF'
                '${failed.isEmpty ? '' : ' (لم تُترجم: ${failed.join('، ')} — جرّبها مرة أخرى)'}');
          }
        case FileKind.image:
          task.fraction(fi / files.length, '$label (قراءة الصورة وترجمتها)');
          final t = await withNetRetry(() => translateImageText(GroqClient(), b, toArabic: toArabic));
          results.add(('$name.docx', buildDocx(paragraphs: t.split('\n'))));
        default:
          final t = await translatePlain(decodeText(b), tr);
          results.add(('$name.${ext.isEmpty ? 'txt' : ext}', Uint8List.fromList([0xEF, 0xBB, 0xBF, ...utf8.encode(t)])));
      }
    }
    return results;
  });
  if (out == null) return;
  if (notes.isNotEmpty) {
    appMessengerKey.currentState?.showSnackBar(SnackBar(content: Text(notes.join('\n'))));
  }
  await deliverOutputs(context, out, title: 'اكتملت الترجمة ✅');
}

/// عينة نص من الملف حتى نعرف لغته (للاتجاه التلقائي).
Future<String> _sampleText(StoredFile f, Uint8List b) async {
  try {
    switch (f.kind) {
      case FileKind.word:
        return parseDocx(b).labeledText;
      case FileKind.excel:
        return parseSpreadsheet(b).sheets.expand((s) => s.rows.take(60)).expand((r) => r).join(' ');
      case FileKind.powerpoint:
        return parsePptx(b).slides.map((s) => s.plainText).join(' ');
      case FileKind.pdf:
        return (await pdfToText(f.path)).take(3).join(' ');
      case FileKind.csv || FileKind.text:
        return decodeText(b);
      default:
        return '';
    }
  } catch (_) {
    return '';
  }
}
