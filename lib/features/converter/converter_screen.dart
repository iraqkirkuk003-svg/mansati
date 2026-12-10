import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/convert/fonts.dart';
import '../../core/convert/pdf_builder.dart';
import '../../core/convert/pdf_tools.dart';
import '../../core/csv_parser.dart';
import '../../core/file_kind.dart';
import '../../core/file_store.dart';
import '../../core/ooxml/docx_parser.dart';
import '../../core/ooxml/pptx_parser.dart';
import '../../core/ooxml/spreadsheet.dart';\nimport '../../core/ooxml/xlsx_parser.dart';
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
    final f = await pickStoredFiles(context, title: 'اختار ملف أو أكثر للتحويل');
    if (f.isNotEmpty) setState(() => _files = f);
  }

  List<_Conversion> _options() {
    if (_files.isEmpty) return [];
    final kinds = {for (final f in _files) f.kind};
    final out = <_Conversion>[];

    if (kinds.length == 1 && kinds.first == FileKind.image) {
      out.add(_Conversion('صور ← PDF (بحجم A4 مع هامش)', Icons.picture_as_pdf_rounded,
          (c) => _imagesToPdf(ImageFit.a4Contain)));
      out.add(_Conversion('صور ← PDF (تملي صفحة A4 كاملة)', Icons.fit_screen_rounded,
          (c) => _imagesToPdf(ImageFit.a4Full)));
      out.add(_Conversion('صور ← PDF (بحجمها الأصلي)', Icons.photo_size_select_actual_rounded,
          (c) => _imagesToPdf(ImageFit.original)));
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
    }
    if (all(FileKind.text)) {
      out.add(_Conversion('نص ← PDF', Icons.picture_as_pdf_rounded, (c) => _each((f) async {
            final t = decodeText(await File(f.path).readAsBytes());
            return [('${baseName(f.name)}.pdf', await textToPdf(t, await loadPdfFonts()))];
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

  Future<List<(String, Uint8List)>> _imagesToPdf(ImageFit fit) async {
    final imgs = [for (final f in _files) await File(f.path).readAsBytes()];
    final name = _files.length == 1 ? baseName(_files.first.name) : 'صور (${_files.length})';
    return [('$name.pdf', await imagesToPdf(imgs, fit: fit))];
  }

  Future<void> _run(_Conversion c) async {
    final res = await runWithProgress(context, 'جاري التحويل...', () => c.run(context));
    if (res != null && mounted) await deliverOutputs(context, res, title: 'خلص التحويل ✅');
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
            label: Text(_files.isEmpty ? 'اختار ملفات' : 'تغيير الملفات'),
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
            const _Note('صيغ وورد وبوربوينت القديمة (doc / ppt) ما تتحول على الهاتف أو اللابتوب بدون أوفيس. '
                'افتحها بوورد أو بوربوينت واحفظها بالصيغة الحديثة (docx / pptx) وبعدها حولها هنا. (الإكسل القديم xls مدعوم)'),
          if (mixed && !legacy)
            const _Note('اخترت أنواع مختلفة. اختار ملفات من نوع واحد حتى تطلع التحويلات المناسبة.'),
          if (_files.isNotEmpty && options.isEmpty && !mixed && !legacy)
            const _Note('ماكو تحويل متاح لهذا النوع حالياً.'),
          for (final o in options)
            Card(
              child: ListTile(
                leading: Icon(o.icon),
                title: Text(o.label),
                trailing: const Icon(Icons.chevron_left_rounded),
                onTap: () => _run(o),
              ),
            ),
          if (_files.isEmpty)
            const _Note('التحويلات المتاحة:\n'
                '• صور ← PDF\n• PDF ← صور أو نص\n• وورد ← PDF أو نص\n• إكسل ← PDF أو CSV\n'
                '• CSV ← إكسل أو PDF\n• بوربوينت ← PDF أو نص\n• نص ← PDF\n\n'
                'وأدوات PDF (دمج، تقسيم، تدوير، ترتيب) بقسم "أدوات PDF".'),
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
