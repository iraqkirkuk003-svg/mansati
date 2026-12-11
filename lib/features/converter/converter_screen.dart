import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/ai/ai_features.dart';
import '../../core/ai/groq_client.dart';
import '../../core/convert/fonts.dart';
import '../../core/convert/office_convert.dart';
import '../../core/convert/pdf_builder.dart';
import '../../core/convert/pdf_tools.dart';
import '../../core/csv_parser.dart';
import '../../core/file_kind.dart';
import '../../core/file_store.dart';
import '../../core/ooxml/docx_parser.dart';
import '../../core/ooxml/pptx_parser.dart';
import '../../core/ooxml/spreadsheet.dart';
import '../../core/tables/table_writer.dart' show encodeCsv;
import '../../core/tables/xlsx_builder.dart';
import '../../core/text_decode.dart';
import '../common/output.dart';
import '../common/pick.dart';

/// قسم المحوّل: يختار ملفات ويعرض التحويلات المتاحة حسب نوعها.
class ConverterScreen extends StatefulWidget {
  const ConverterScreen({super.key});

  @override
  State<ConverterScreen> createState() => _ConverterScreenState();
}

class _Conversion {
  const _Conversion(this.label, this.icon, this.run);
  final String label;
  final IconData icon;
  final Future<List<(String, Uint8List)>> Function(BuildContext) run;
}

class _ConverterScreenState extends State<ConverterScreen> {
  List<StoredFile> _files = [];

  Future<void> _pick() async {
    final f = await pickStoredFiles(context, title: 'اختر ملفاً أو أكثر للتحويل');
    if (f.isNotEmpty) setState(() => _files = f);
  }

  List<_Conversion> _options() {
    if (_files.isEmpty) return [];
    final kinds = {for (final f in _files) f.kind};
    final out = <_Conversion>[];

    if (kinds.length == 1 && kinds.first == FileKind.image) {
      out.add(_Conversion('صور ← PDF (بحجم A4 مع هامش)', Icons.picture_as_pdf_rounded,
          (c) => _imagesToPdf(ImageFit.a4Contain)));
      out.add(_Conversion('صور ← PDF (تملأ صفحة A4 كاملة)', Icons.fit_screen_rounded,
          (c) => _imagesToPdf(ImageFit.a4Full)));
      out.add(_Conversion('صور ← PDF (بحجمها الأصلي)', Icons.photo_size_select_actual_rounded,
          (c) => _imagesToPdf(ImageFit.original)));
      out.add(_Conversion('صورة فيها كتابة ← وورد قابل للتعديل (يحتاج إنترنت)', Icons.description_rounded,
          (c) => _eachAi((ai, f, b) async => [('${baseName(f.name)}.docx', linesToDocx('', (await readTextFromImage(ai, b)).split('\n')))])));
      out.add(_Conversion('صورة جدول ← إكسل قابل للتعديل (يحتاج إنترنت)', Icons.grid_on_rounded,
          (c) => _eachAi((ai, f, b) async => [('${baseName(f.name)}.xlsx', tablesToXlsx([(baseName(f.name), await extractTableFromImage(ai, b))]))])));
      out.add(_Conversion('صورة جدول ← وورد بجدول (يحتاج إنترنت)', Icons.table_view_rounded,
          (c) => _eachAi((ai, f, b) async => [('${baseName(f.name)}.docx', tablesToDocx('', [('', await extractTableFromImage(ai, b))]))])));
      out.add(_Conversion('صورة فيها كتابة ← بوربوينت (يحتاج إنترنت)', Icons.slideshow_rounded,
          (c) => _eachAi((ai, f, b) async => [('${baseName(f.name)}.pptx', linesToPptx(baseName(f.name), (await readTextFromImage(ai, b)).split('\n')))])));
      return out;
    }

    bool all(FileKind k) => kinds.length == 1 && kinds.first == k;
    if (all(FileKind.pdf)) {
      out.add(_Conversion('PDF ← صور PNG (كل صفحة صورة)', Icons.image_rounded, (c) => _each((f) async {
            final pngs = await pdfToPngs(f.path);
            return [
              for (var i = 0; i < pngs.length; i++) ('${baseName(f.name)} - صفحة ${i + 1}.png', pngs[i]),
            ];
          })));
      out.add(_Conversion('PDF ← نص', Icons.notes_rounded, (c) => _each((f) async {
            final pages = await pdfToText(f.path);
            final text = [for (var i = 0; i < pages.length; i++) '— صفحة ${i + 1} —\n${pages[i]}'].join('\n\n');
            return [('${baseName(f.name)}.txt', Uint8List.fromList(utf8.encode(text)))];
          })));
      out.add(_Conversion('PDF ← وورد (النص قابل للتعديل)', Icons.description_rounded, (c) => _each((f) async {
            final pages = await pdfToText(f.path);
            _needText(pages);
            return [('${baseName(f.name)}.docx', pagesToDocx('', pages))];
          })));
      out.add(_Conversion('PDF ← إكسل (كل سطر صف)', Icons.grid_on_rounded, (c) => _each((f) async {
            final pages = await pdfToText(f.path);
            _needText(pages);
            return [
              ('${baseName(f.name)}.xlsx',
                  tablesToXlsx([for (var i = 0; i < pages.length; i++) ('صفحة ${i + 1}', linesToRows(pages[i].split('\n')))]))
            ];
          })));
      out.add(_Conversion('PDF ← بوربوينت', Icons.slideshow_rounded, (c) => _each((f) async {
            final pages = await pdfToText(f.path);
            _needText(pages);
            return [('${baseName(f.name)}.pptx', pagesToPptx(baseName(f.name), pages))];
          })));
    }
    if (all(FileKind.word)) {
      out.add(_Conversion('وورد ← PDF', Icons.picture_as_pdf_rounded, (c) => _each((f) async {
            final d = await compute(parseDocx, await File(f.path).readAsBytes());
            return [('${baseName(f.name)}.pdf', await docxToPdf(d, await loadPdfFonts()))];
          })));
      out.add(_Conversion('وورد ← نص', Icons.notes_rounded, (c) => _each((f) async {
            final d = await compute(parseDocx, await File(f.path).readAsBytes());
            return [('${baseName(f.name)}.txt', Uint8List.fromList(utf8.encode(d.plainText)))];
          })));
      out.add(_Conversion('وورد ← إكسل (الجداول، وإن لم توجد: الفقرات)', Icons.grid_on_rounded, (c) => _each((f) async {
            final b = await File(f.path).readAsBytes();
            return [('${baseName(f.name)}.xlsx', tablesToXlsx(await compute(docxToTables, b)))];
          })));
      out.add(_Conversion('وورد ← بوربوينت', Icons.slideshow_rounded, (c) => _each((f) async {
            final b = await File(f.path).readAsBytes();
            return [('${baseName(f.name)}.pptx', docxToPptx(baseName(f.name), b))];
          })));
    }
    if (all(FileKind.excel)) {
      out.add(_Conversion('إكسل ← PDF', Icons.picture_as_pdf_rounded, (c) => _each((f) async {
            final wb = await compute(parseSpreadsheet, await File(f.path).readAsBytes());
            final sheets = [for (final s in wb.sheets) if (!s.hidden) (s.name, s.rows)];
            return [('${baseName(f.name)}.pdf', await tablesToPdf(sheets, await loadPdfFonts()))];
          })));
      out.add(_Conversion('إكسل ← CSV (ملف لكل ورقة)', Icons.table_rows_rounded, (c) => _each((f) async {
            final wb = await compute(parseSpreadsheet, await File(f.path).readAsBytes());
            return [
              for (final s in wb.sheets)
                if (s.rows.isNotEmpty) ('${baseName(f.name)} - ${s.name}.csv', encodeCsv(s.rows)),
            ];
          })));
      out.add(_Conversion('إكسل ← وورد (جدول لكل ورقة)', Icons.description_rounded, (c) => _each((f) async {
            final t = await compute(spreadsheetTables, await File(f.path).readAsBytes());
            return [('${baseName(f.name)}.docx', tablesToDocx(baseName(f.name), t))];
          })));
      out.add(_Conversion('إكسل ← بوربوينت (الجداول بشرائح)', Icons.slideshow_rounded, (c) => _each((f) async {
            final t = await compute(spreadsheetTables, await File(f.path).readAsBytes());
            return [('${baseName(f.name)}.pptx', tablesToPptx(baseName(f.name), t))];
          })));
    }
    if (all(FileKind.csv)) {
      out.add(_Conversion('CSV ← إكسل', Icons.grid_on_rounded, (c) => _each((f) async {
            final rows = parseCsv(decodeText(await File(f.path).readAsBytes()));
            return [('${baseName(f.name)}.xlsx', buildXlsx([(baseName(f.name), rows)]))];
          })));
      out.add(_Conversion('CSV ← PDF', Icons.picture_as_pdf_rounded, (c) => _each((f) async {
            final rows = parseCsv(decodeText(await File(f.path).readAsBytes()));
            return [('${baseName(f.name)}.pdf', await tablesToPdf([(baseName(f.name), rows)], await loadPdfFonts()))];
          })));
      out.add(_Conversion('CSV ← وورد', Icons.description_rounded, (c) => _each((f) async {
            final rows = parseCsv(decodeText(await File(f.path).readAsBytes()));
            return [('${baseName(f.name)}.docx', tablesToDocx(baseName(f.name), [(baseName(f.name), rows)]))];
          })));
      out.add(_Conversion('CSV ← بوربوينت', Icons.slideshow_rounded, (c) => _each((f) async {
            final rows = parseCsv(decodeText(await File(f.path).readAsBytes()));
            return [('${baseName(f.name)}.pptx', tablesToPptx(baseName(f.name), [(baseName(f.name), rows)]))];
          })));
    }
    if (all(FileKind.powerpoint)) {
      out.add(_Conversion('بوربوينت ← PDF (النصوص والصور)', Icons.picture_as_pdf_rounded, (c) => _each((f) async {
            final p = await compute(parsePptx, await File(f.path).readAsBytes());
            return [('${baseName(f.name)}.pdf', await pptxToPdf(p, await loadPdfFonts()))];
          })));
      out.add(_Conversion('بوربوينت ← نص', Icons.notes_rounded, (c) => _each((f) async {
            final p = await compute(parsePptx, await File(f.path).readAsBytes());
            final t = [for (var i = 0; i < p.slides.length; i++) '— شريحة ${i + 1} —\n${p.slides[i].plainText}'].join('\n\n');
            return [('${baseName(f.name)}.txt', Uint8List.fromList(utf8.encode(t)))];
          })));
      out.add(_Conversion('بوربوينت ← وورد', Icons.description_rounded, (c) => _each((f) async {
            final p = await compute(parsePptx, await File(f.path).readAsBytes());
            return [('${baseName(f.name)}.docx', pptxToDocx(baseName(f.name), p))];
          })));
      out.add(_Conversion('بوربوينت ← إكسل (نصوص الشرائح وجداولها)', Icons.grid_on_rounded, (c) => _each((f) async {
            final p = await compute(parsePptx, await File(f.path).readAsBytes());
            return [('${baseName(f.name)}.xlsx', tablesToXlsx(pptxToTables(p)))];
          })));
    }
    if (all(FileKind.text)) {
      out.add(_Conversion('نص ← PDF', Icons.picture_as_pdf_rounded, (c) => _each((f) async {
            final t = decodeText(await File(f.path).readAsBytes());
            return [('${baseName(f.name)}.pdf', await textToPdf(t, await loadPdfFonts()))];
          })));
      out.add(_Conversion('نص ← وورد', Icons.description_rounded, (c) => _each((f) async {
            final t = decodeText(await File(f.path).readAsBytes());
            return [('${baseName(f.name)}.docx', linesToDocx('', t.split('\n')))];
          })));
      out.add(_Conversion('نص ← إكسل (كل سطر صف)', Icons.grid_on_rounded, (c) => _each((f) async {
            final t = decodeText(await File(f.path).readAsBytes());
            return [('${baseName(f.name)}.xlsx', tablesToXlsx([(baseName(f.name), linesToRows(t.split('\n')))]))];
          })));
      out.add(_Conversion('نص ← بوربوينت', Icons.slideshow_rounded, (c) => _each((f) async {
            final t = decodeText(await File(f.path).readAsBytes());
            return [('${baseName(f.name)}.pptx', linesToPptx(baseName(f.name), t.split('\n')))];
          })));
    }
    return out;
  }

  Future<List<(String, Uint8List)>> _each(Future<List<(String, Uint8List)>> Function(StoredFile) fn) async {
    final out = <(String, Uint8List)>[];
    for (final f in _files) {
      out.addAll(await fn(f));
    }
    return out;
  }

  /// PDF مصور (سكانر) ما بيه نص: نوجه للذكاء الاصطناعي.
  void _needText(List<String> pages) {
    if (pages.every((p) => p.trim().isEmpty)) {
      throw Exception('هذا PDF مصوَّر لا يحتوي على نص. حوّله إلى صور (PDF ← صور) ثم صورة ← وورد/إكسل بالذكاء الاصطناعي');
    }
  }

  Future<List<(String, Uint8List)>> _eachAi(
      Future<List<(String, Uint8List)>> Function(GroqClient ai, StoredFile f, Uint8List bytes) fn) async {
    final ai = GroqClient();
    if (!ai.hasKey) throw Exception('هذا التحويل يحتاج الذكاء الاصطناعي (مفتاح Groq)');
    return _each((f) async => fn(ai, f, await File(f.path).readAsBytes()));
  }

  Future<List<(String, Uint8List)>> _imagesToPdf(ImageFit fit) async {
    final imgs = [for (final f in _files) await File(f.path).readAsBytes()];
    final name = _files.length == 1 ? baseName(_files.first.name) : 'صور (${_files.length})';
    return [('$name.pdf', await imagesToPdf(imgs, fit: fit))];
  }

  Future<void> _run(_Conversion c) async {
    final res = await runWithProgress(context, 'جارٍ التحويل...', () => c.run(context));
    if (res != null && mounted) await deliverOutputs(context, res, title: 'اكتمل التحويل ✅');
  }

  @override
  Widget build(BuildContext context) {
    final options = _options();
    final kinds = {for (final f in _files) f.kind};
    final mixed = kinds.length > 1 && !(kinds.length == 1 && kinds.first == FileKind.image);
    final legacy = kinds.contains(FileKind.legacyOffice);
    return Scaffold(
      appBar: AppBar(title: const Text('المحوّل')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          FilledButton.icon(
            onPressed: _pick,
            icon: const Icon(Icons.add_rounded),
            label: Text(_files.isEmpty ? 'اختر ملفات' : 'تغيير الملفات'),
          ),
          const SizedBox(height: 12),
          for (final f in _files)
            ListTile(
              dense: true,
              leading: Icon(f.kind.icon, color: f.kind.color),
              title: Text(prettyName(f.name), maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(f.kind.label),
            ),
          if (_files.isNotEmpty) const Divider(),
          if (legacy)
            const _Note('صيغ وورد وبوربوينت القديمة (doc / ppt) لا تُحوَّل على الهاتف أو اللابتوب دون أوفيس. '
                'افتحها في وورد أو بوربوينت واحفظها بالصيغة الحديثة (docx / pptx) ثم حوّلها هنا. (الإكسل القديم xls مدعوم)'),
          if (mixed && !legacy)
            const _Note('اخترت أنواعاً مختلفة. اختر ملفات من نوع واحد لتظهر التحويلات المناسبة.'),
          if (_files.isNotEmpty && options.isEmpty && !mixed && !legacy)
            const _Note('لا يوجد تحويل متاح لهذا النوع حالياً.'),
          for (final o in options)
            Card(
              child: ListTile(
                leading: Icon(o.icon),
                title: Text(o.label),
                trailing: const Icon(Icons.chevron_left_rounded, textDirection: TextDirection.ltr),
                onTap: () => _run(o),
              ),
            ),
          if (_files.isEmpty)
            const _Note('التحويلات المتاحة:\n'
                '• وورد ← إكسل، بوربوينت، PDF، نص\n'
                '• إكسل (xlsx و xls) ← وورد، بوربوينت، PDF، CSV\n'
                '• بوربوينت ← وورد، إكسل، PDF، نص\n'
                '• PDF ← وورد، إكسل، بوربوينت، صور، نص\n'
                '• صورة فيها كتابة أو جدول ← وورد، إكسل، بوربوينت (يحتاج إنترنت)\n'
                '• صور ← PDF\n• CSV ← إكسل، وورد، بوربوينت، PDF\n• نص ← وورد، إكسل، بوربوينت، PDF\n\n'
                'وأدوات PDF (دمج، تقسيم، تدوير، ترتيب) في قسم "أدوات PDF".'),
        ],
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Text(text, style: const TextStyle(height: 1.7)),
      );
}
