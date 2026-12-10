import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'layout.dart';

/// يبني PDF الطباعة بالقياس الحقيقي (1 ملم = 1 ملم على الورق إذا طبعت بحجم 100%).
Future<Uint8List> buildSheetPdf(
  SheetLayout layout,
  List<(Uint8List front, Uint8List? back)> images, {
  bool cutGuides = true,
}) async {
  const mm = PdfPageFormat.mm;
  final doc = pw.Document();
  final cache = <Uint8List, pw.MemoryImage>{};
  pw.MemoryImage mem(Uint8List b) => cache.putIfAbsent(b, () => pw.MemoryImage(b));

  for (final page in layout.pages) {
    doc.addPage(pw.Page(
      pageFormat: PdfPageFormat(layout.pageW * mm, layout.pageH * mm, marginAll: 0),
      build: (ctx) => pw.Stack(children: [
        pw.SizedBox(width: layout.pageW * mm, height: layout.pageH * mm),
        for (final p in page)
          if (!p.back || images[p.item].$2 != null)
            pw.Positioned(
              left: p.rect.x * mm,
              top: p.rect.y * mm,
              child: pw.Container(
                width: p.rect.w * mm,
                height: p.rect.h * mm,
                decoration: cutGuides
                    ? pw.BoxDecoration(border: pw.Border.all(color: PdfColors.grey400, width: 0.25))
                    : null,
                child: pw.Image(mem(p.back ? images[p.item].$2! : images[p.item].$1), fit: pw.BoxFit.cover),
              ),
            ),
      ]),
    ));
  }
  return doc.save();
}
