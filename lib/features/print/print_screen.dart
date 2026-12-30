import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/convert/fonts.dart';
import '../../core/convert/pdf_builder.dart';
import '../../core/csv_parser.dart';
import '../../core/file_kind.dart';
import '../../core/ooxml/docx_parser.dart';
import '../../core/ooxml/pptx_parser.dart';
import '../../core/ooxml/spreadsheet.dart';
import '../../core/text_decode.dart';
import '../common/pick.dart';
import '../ids/ids_screen.dart' show PrintPreview;

/// الطباعة: أي ملف يتحول لـPDF ويفتح بالمعاينة، ومن نافذة الطابعة تختار
/// كل الصفحات أو صفحة معينة أو نطاق (مثل 1-3، 5)، وعدد النسخ، والوجهين.
class PrintScreen extends StatelessWidget {
  const PrintScreen({super.key});

  Future<void> _go(BuildContext context) async {
    final f = await pickStoredFiles(context, multiple: false, title: 'اختر الملف للطباعة');
    if (f.isEmpty || !context.mounted) return;
    final file = f.first;
    final bytes = await runWithProgress(context, 'جارٍ التجهيز...', () async {
      final b = await File(file.path).readAsBytes();
      switch (file.kind) {
        case FileKind.pdf:
          return b;
        case FileKind.image:
          return imagesToPdf([b]);
        case FileKind.word:
          return docxToPdf(await compute(parseDocx, b), await loadPdfFonts());
        case FileKind.excel:
          final wb = await compute(parseSpreadsheet, b);
          return tablesToPdf([for (final s in wb.sheets) if (!s.hidden) (s.name, s.rows)], await loadPdfFonts());
        case FileKind.csv:
          return tablesToPdf([(file.name, parseCsv(decodeText(b)))], await loadPdfFonts());
        case FileKind.powerpoint:
          return pptxToPdf(await compute(parsePptx, b), await loadPdfFonts());
        case FileKind.text:
          return textToPdf(decodeText(b), await loadPdfFonts());
        case FileKind.video || FileKind.audio:
          throw 'ملفات الفيديو والصوت لا تُطبع';
        case FileKind.legacyOffice || FileKind.unknown:
          throw 'لا يمكن طباعة هذا النوع من هنا (احفظه بصيغة حديثة أو PDF)';
      }
    });
    if (bytes == null || !context.mounted) return;
    Navigator.push(context, MaterialPageRoute(builder: (_) => PrintPreview(bytes: bytes, name: '${baseName(file.name)}.pdf')));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('الطباعة')),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.print_rounded, size: 64),
            const SizedBox(height: 12),
            const Text(
              'اختر أي ملف (PDF، وورد، إكسل، بوربوينت، صورة، نص).\n'
              'في نافذة الطباعة تختار: كل الصفحات أو صفحات محددة (مثل 1-3، 5)، وعدد النسخ، وحجم الورق، والطباعة على الوجهين.',
              textAlign: TextAlign.center,
              style: TextStyle(height: 1.8),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(icon: const Icon(Icons.folder_open_rounded), label: const Text('اختر ملفاً'), onPressed: () => _go(context)),
          ]),
        ),
      ),
    );
  }
}
