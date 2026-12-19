import 'dart:math' as math;
import 'dart:typed_data';

import 'package:pdfrx/pdfrx.dart';

import '../pdf/pdf_geometry.dart';
import '../pdf/pdf_layout.dart';
import '../tables/docx_builder.dart';

/// PDF ← وورد بنفس الشكل: كل فقرة كاملة (مو سطر سطر) بحجمها وعرضها ولونها ومحاذاتها،
/// العناوين عناوين، والرسوم والصور تنقص من الصفحة وتنحط بمكانها.
/// يرجع null إذا الملف ما بيه نص (مصوّر).
Future<Uint8List?> pdfToRichDocx(String path, {double scale = 2.0}) async {
  await pdfrxFlutterInitialize();
  final doc = await PdfDocument.openFile(path);
  try {
    final pages = <RichPage>[];
    var anyText = false;
    for (var i = 0; i < doc.pages.length; i++) {
      final raster = await renderPage(doc.pages[i], scale);
      final lay = await analyzePage(doc, i, raster: raster);
      final items = <(DRect, RichBlock Function(double before))>[];
      for (final p in lay.paras) {
        if (p.inImage || p.text.isEmpty) continue;
        anyText = true;
        items.add((
          p.rect,
          (before) => RichPara(p.text,
              size: p.size,
              bold: p.bold,
              color: p.color,
              boldPrefix: p.boldPrefix,
              heading: p.heading,
              center: p.align == LayoutAlign.center,
              spaceBefore: before),
        ));
      }
      if (raster != null) {
        for (final r in lay.images) {
          final png = cropPng(raster, raster.width / lay.width, r);
          items.add((
            r,
            (before) => RichImage(png, r.width, r.height,
                center: (r.cx - lay.width / 2).abs() < lay.width * 0.06, spaceBefore: before),
          ));
        }
      }
      items.sort((a, b) => a.$1.top.compareTo(b.$1.top));
      // الهامش من أقرب شي للحافة (بين 0.4 و 1.25 إنج)
      var minLeft = lay.width;
      for (final (r, _) in items) {
        minLeft = math.min(minLeft, math.min(r.left, lay.width - r.right));
      }
      final margin = items.isEmpty ? 56.7 : minLeft.clamp(28.0, 90.0);
      final blocks = <RichBlock>[];
      double? prevBottom;
      for (final (r, make) in items) {
        final gap = prevBottom == null ? 0.0 : math.max(0.0, r.top - prevBottom - 4);
        blocks.add(make(gap));
        prevBottom = math.max(prevBottom ?? 0, r.bottom);
      }
      pages.add(RichPage(blocks, width: lay.width, height: lay.height, margin: margin));
    }
    if (!anyText) return null;
    return buildRichDocx(pages);
  } finally {
    await doc.dispose();
  }
}
