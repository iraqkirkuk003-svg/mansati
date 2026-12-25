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
      final texts = [for (final p in lay.paras) if (!p.inImage && p.text.isNotEmpty) p];
      anyText |= texts.isNotEmpty;
      // صفحة عرض (عريضة) أو صفحة بيها أشياء جنب بعض: إذا انرصفت تحت بعض تطلع أطول من الصفحة وتنكسر لصفحتين،
      // فترتسم كل قطعة بمكانها بالضبط (الصور بمكانها، والكلام بمربعات نص تنعدل)
      final crops = <(DRect, Uint8List)>[];
      if (raster != null) {
        final sc = raster.width / lay.width;
        for (final r in lay.images) {
          // الكلام الي يطلع بالوورد نص ينشال من قصّة الصورة، حتى ما يبين مرتين
          final over = [for (final p in texts) for (final l in p.lines) if (l.rect.overlapArea(r) > 0) l.rect];
          crops.add((r, over.isEmpty ? cropPng(raster, sc, r) : cropPngErasing(raster, sc, r, over)));
        }
      }
      final all = [for (final p in texts) p.rect, for (final (r, _) in crops) r]..sort((a, b) => a.top.compareTo(b.top));
      var minLeft = lay.width;
      for (final r in all) {
        minLeft = math.min(minLeft, math.min(r.left, lay.width - r.right));
      }
      final margin = all.isEmpty ? 56.7 : minLeft.clamp(28.0, 90.0);
      var stacked = 0.0;
      double? prevB;
      for (final r in all) {
        stacked += r.height + (prevB == null ? 0 : math.max(0, r.top - prevB));
        prevB = math.max(prevB ?? 0, r.bottom);
      }
      final positioned = all.isNotEmpty && (lay.width > lay.height * 1.05 || stacked > (lay.height - 2 * margin) * 0.97);
      if (positioned) {
        final blocks = <RichBlock>[
          for (final (r, png) in crops) RichImage(png, r.width, r.height, box: (r.left, r.top, r.width, r.height)),
          for (final p in texts) _boxPara(p, lay.width),
        ];
        pages.add(RichPage(blocks, width: lay.width, height: lay.height, margin: margin, positioned: true));
        continue;
      }
      final items = <(DRect, RichBlock Function(double before))>[];
      for (final p in texts) {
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
      for (final (r, png) in crops) {
        items.add((
          r,
          (before) => RichImage(png, r.width, r.height, center: (r.cx - lay.width / 2).abs() < lay.width * 0.06, spaceBefore: before),
        ));
      }
      items.sort((a, b) => a.$1.top.compareTo(b.$1.top));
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

/// فقرة بمربع نص بمكانها: أعرض شوية من الأصل (خط الوورد ممكن أعرض)، وتمتد من جهة بدايتها
/// (العربي من اليمين)، وما تطلع برة الصفحة. المسافة بين الأسطر مثل الأصل.
RichPara _boxPara(LayoutPara p, double pageW) {
  final r = p.rect;
  final n = p.lines.length;
  // سطر واحد: عرض زايد هواية من جهة ما يكبر الكلام (المربع بلا خلفية ولا حدود فما يبين)، حتى ما ينكسر
  // ببرنامج ما يحترم «بلا التفاف». عدة أسطر: قريب من الأصل حتى الأسطر تنكسر بنفس الأماكن.
  var w = n == 1 ? r.width * 1.4 + p.size * 2 : r.width * 1.12 + 6;
  final double x;
  if (p.align == LayoutAlign.center) {
    w = math.min(w, 2 * math.min(r.cx, pageW - r.cx));
    x = r.cx - w / 2;
  } else if (p.rtl) {
    w = math.min(w, r.right);
    x = r.right - w;
  } else {
    w = math.min(w, pageW - r.left);
    x = r.left;
  }
  w = math.max(w, r.width);
  final gap = n > 1 ? (p.lines.last.rect.top - p.lines.first.rect.top) / (n - 1) : null;
  return RichPara(p.text,
      size: p.size,
      bold: p.bold,
      color: p.color,
      boldPrefix: p.boldPrefix,
      heading: p.heading,
      center: p.align == LayoutAlign.center,
      lineGap: gap != null && gap > p.size * 0.9 ? gap : null,
      singleLine: n == 1,
      box: (x, r.top, w, r.height));
}
