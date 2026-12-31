import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:pdfrx/pdfrx.dart';

import '../pdf/pdf_geometry.dart';
import '../pdf/pdf_layout.dart';
import '../pdf/pdf_tables.dart';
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
      var texts = [for (final p in lay.paras) if (!p.inImage && p.cell == null && p.text.isNotEmpty) p];
      anyText |= texts.isNotEmpty || lay.tables.isNotEmpty;
      final tables = [...lay.tables];
      // كلام مصطف في أعمدة بلا خطوط يصير جدولاً (إلا شرائح العرض، فكل شيء فيها بمكانه)
      if (lay.width <= lay.height * 1.05 || tables.isNotEmpty) {
        final hidden = {for (final p in lay.paras) if (p.inImage) ...p.lines};
        final (open, rest) = openTables([for (final l in lay.lines) if (!hidden.contains(l)) l], lay.width);
        if (open.isNotEmpty) {
          tables.addAll(open);
          texts = [for (final p in buildParagraphs(rest, lay.width)) if (p.text.isNotEmpty) p];
        }
      }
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
      final all = [for (final p in texts) p.rect, for (final (r, _) in crops) r, for (final t in tables) t.rect]..sort((a, b) => a.top.compareTo(b.top));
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
      final positioned = tables.isEmpty && all.isNotEmpty && (lay.width > lay.height * 1.05 || stacked > (lay.height - 2 * margin) * 0.97);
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
      for (final t in tables) {
        items.add((t.rect, (before) => _table(t, raster, lay.width, before)));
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

RichTable _table(PageTable t, img.Image? raster, double pageW, double before) => RichTable(
      t.colW,
      t.rowH,
      [
        for (final c in t.cells)
          RichCell(c.r, c.c, c.rs, c.cs, c.text, size: c.size == 0 ? 11 : c.size, bold: c.bold, center: c.center, middle: c.middle, color: c.color, fill: c.fill, images: [
            if (raster != null)
              for (final r in c.images.map((r) => DRect(math.max(c.rect.left + 1, r.left - 2), math.max(c.rect.top + 1, r.top - 2), math.min(c.rect.right - 1, r.right + 2), math.min(c.rect.bottom - 1, r.bottom + 2)))) (cropPng(raster, raster.width / pageW, r), r.width, r.height),
          ]),
      ],
      rtl: t.rtl,
      borders: t.ruled,
      center: (t.rect.cx - pageW / 2).abs() < pageW * 0.03,
      spaceBefore: before,
    );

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

/// قطع كل صفحة بترتيبها من الأعلى: نص (سطر) أو جدول. للتحويل إلى إكسل وبوربوينت.
Future<List<List<Object>>> pdfPageParts(String path, {double scale = 2.0}) async {
  await pdfrxFlutterInitialize();
  final doc = await PdfDocument.openFile(path);
  try {
    final out = <List<Object>>[];
    for (var i = 0; i < doc.pages.length; i++) {
      final lay = await analyzePage(doc, i, raster: await renderPage(doc.pages[i], scale));
      final (open, rest) = openTables(lay.lines, lay.width);
      final items = <(double, Object)>[
        for (final t in [...lay.tables, ...open]) (t.rect.top, t),
        for (final p in buildParagraphs(rest, lay.width)) if (p.text.trim().isNotEmpty) (p.rect.top, p),
      ]..sort((a, b) => a.$1.compareTo(b.$1));
      out.add([for (final (_, x) in items) x]);
    }
    return out;
  } finally {
    await doc.dispose();
  }
}
