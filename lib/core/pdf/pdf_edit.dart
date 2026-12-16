import 'dart:ffi' as ffi;
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:pdf/pdf.dart' show PdfColor, PdfColors, PdfPageFormat;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfium_dart/pdfium_dart.dart' as pb;
import 'package:pdfrx/pdfrx.dart';

import '../convert/pdf_builder.dart' show PdfFonts;
import 'arabic_forms.dart';
import 'pdf_geometry.dart';

export 'pdf_geometry.dart';

/// سطر/خلية نص موجودة بالصفحة وتنعدل كوحدة وحدة.
class PdfTextBlock {
  PdfTextBlock({
    required this.page,
    required this.rect,
    required this.text,
    required this.fontSize,
    required this.color,
    required this.rtl,
    required this.objects,
  });

  /// رقم الصفحة يبدأ من 0.
  final int page;

  /// مكانه بإحداثيات العرض.
  final DRect rect;
  final String text;
  final double fontSize;

  /// ARGB
  final int color;
  final bool rtl;

  /// أرقام كائنات النص بالصفحة الي ينرسم منها (تنحذف كلها لما يتعدل).
  final List<int> objects;
}

/// تعديل على ملف PDF.
sealed class PdfEdit {
  const PdfEdit(this.page);
  final int page;
}

/// تغيير نص موجود: الكلام القديم ينحذف فعلاً (مو بس يتغطى) وينكتب الجديد بمكانه.
class ReplaceTextEdit extends PdfEdit {
  ReplaceTextEdit(this.block, this.text, {double? fontSize, int? color})
      : fontSize = fontSize ?? block.fontSize,
        color = color ?? block.color,
        super(block.page);
  final PdfTextBlock block;
  final String text;
  final double fontSize;
  final int color;
}

/// نص جديد: [at] = الزاوية العليا (يسار للإنجليزي، يمين للعربي) بإحداثيات العرض.
class AddTextEdit extends PdfEdit {
  const AddTextEdit(super.page, this.x, this.y, this.text, {this.fontSize = 14, this.color = 0xFF000000});
  final double x, y;
  final String text;
  final double fontSize;
  final int color;
}

/// صورة جديدة بمستطيل (إحداثيات العرض).
class AddImageEdit extends PdfEdit {
  const AddImageEdit(super.page, this.rect, this.bytes);
  final DRect rect;
  final Uint8List bytes;
}

/// مسح منطقة: كل شي بالكامل داخلها ينحذف من الملف، والي جزء منه داخلها يتغطى بالأبيض.
class EraseEdit extends PdfEdit {
  const EraseEdit(super.page, this.rect);
  final DRect rect;
}

/// نتيجة الحفظ: الملف الجديد + كم كائن انحذف فعلاً وكم منطقة تغطت.
class PdfEditResult {
  PdfEditResult(this.bytes, this.removedObjects, this.coveredAreas);
  final Uint8List bytes;
  final int removedObjects;
  final int coveredAreas;
}

pb.PDFium? _pdfium;
pb.PDFium get _p => _pdfium ??= pb.getPdfium(modulePath: Pdfrx.pdfiumModulePath);

PageGeom _geom(pb.PDFium p, pb.FPDF_PAGE page) {
  final r = calloc<pb.FS_RECTF>();
  try {
    if (p.FPDF_GetPageBoundingBox(page, r) == 0) {
      return PageGeom(left: 0, bottom: 0, width: p.FPDF_GetPageWidthF(page), height: p.FPDF_GetPageHeightF(page));
    }
    final l = math.min(r.ref.left, r.ref.right), rr = math.max(r.ref.left, r.ref.right);
    final b = math.min(r.ref.top, r.ref.bottom), t = math.max(r.ref.top, r.ref.bottom);
    return PageGeom(left: l, bottom: b, width: rr - l, height: t - b, rotation: p.FPDFPage_GetRotation(page) & 3);
  } finally {
    calloc.free(r);
  }
}

DRect? _objRect(pb.PDFium p, pb.FPDF_PAGEOBJECT o, PageGeom g) {
  final l = calloc<ffi.Float>(), b = calloc<ffi.Float>(), r = calloc<ffi.Float>(), t = calloc<ffi.Float>();
  try {
    if (p.FPDFPageObj_GetBounds(o, l, b, r, t) == 0) return null;
    return g.rectToDisplay(l.value, b.value, r.value, t.value);
  } finally {
    calloc.free(l);
    calloc.free(b);
    calloc.free(r);
    calloc.free(t);
  }
}

int _fillColor(pb.PDFium p, pb.FPDF_PAGEOBJECT o) {
  final r = calloc<ffi.UnsignedInt>(), g = calloc<ffi.UnsignedInt>(), b = calloc<ffi.UnsignedInt>(), a = calloc<ffi.UnsignedInt>();
  try {
    if (p.FPDFPageObj_GetFillColor(o, r, g, b, a) == 0) return 0xFF000000;
    return 0xFF000000 | (r.value & 255) << 16 | (g.value & 255) << 8 | (b.value & 255);
  } finally {
    calloc.free(r);
    calloc.free(g);
    calloc.free(b);
    calloc.free(a);
  }
}

bool _isArabic(int c) =>
    (c >= 0x0600 && c <= 0x06FF) || (c >= 0x0750 && c <= 0x077F) || (c >= 0xFB50 && c <= 0xFDFF) || (c >= 0xFE70 && c <= 0xFEFF);
bool _isLtrStrong(int c) =>
    (c >= 0x30 && c <= 0x39) || (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || (c >= 0x660 && c <= 0x669) || (c >= 0xC0 && c <= 0x24F);

class _Ch {
  _Ch(this.code, this.rect, this.obj, this.size);
  final int code;
  final DRect rect;
  final int obj;
  final double size;
}

/// يرتب حروف سطر واحد (مرسومة بأي ترتيب) لنص منطقي يُقرأ ويتعدل.
/// [chars] مرتبة من اليسار لليمين حسب مكانها.
String lineText(List<({int code, double left, double right, double size})> chars, bool rtl) {
  if (chars.isEmpty) return '';
  final sorted = [...chars]..sort((a, b) => (a.left + a.right).compareTo(b.left + b.right));
  // كلمات حسب الفراغ المرسوم
  final tokens = <List<int>>[[]];
  for (var i = 0; i < sorted.length; i++) {
    if (sorted[i].code == 0x20 || sorted[i].code == 0xA0) {
      // مسافة حقيقية مكتوبة بالملف
      if (tokens.last.isNotEmpty) tokens.add([]);
      continue;
    }
    if (i > 0 && tokens.last.isNotEmpty) {
      final gap = sorted[i].left - sorted[i - 1].right;
      final em = math.max(sorted[i].size, sorted[i - 1].size);
      if (gap > em * 0.18) tokens.add([]);
    }
    tokens.last.add(sorted[i].code);
  }
  tokens.removeWhere((t) => t.isEmpty);
  if (tokens.isEmpty) return '';
  if (!rtl) return tokens.map(String.fromCharCodes).join(' ');
  // عربي: من اليمين لليسار، والأرقام والإنجليزي جوه السطر تبقى من اليسار لليمين
  final rev = <int>[];
  final visual = <int>[];
  for (var i = 0; i < tokens.length; i++) {
    if (i > 0) visual.add(0x20);
    visual.addAll(tokens[i]);
  }
  final r = visual.reversed.toList();
  var i = 0;
  while (i < r.length) {
    if (!_isLtrStrong(r[i])) {
      rev.add(r[i]);
      i++;
      continue;
    }
    // نطاق إنجليزي/أرقام: من أول حرف لاتيني/رقم لآخر واحد قبل أول حرف عربي
    // (الرموز والمسافات بيناتهم جزء منه: 1,234 أو 6/1 أو English line)
    var j = i;
    for (var k = i + 1; k < r.length && !_isArabic(r[k]); k++) {
      if (_isLtrStrong(r[k])) j = k;
    }
    rev.addAll(r.sublist(i, j + 1).reversed);
    i = j + 1;
  }
  return unshapeArabic(String.fromCharCodes(rev));
}

/// يقرا كل النصوص القابلة للتعديل بصفحة.
Future<({PageGeom geom, List<PdfTextBlock> blocks})> loadTextBlocks(PdfDocument doc, int pageIndex) {
  return doc.useNativeDocumentHandle((h) {
    final p = _p;
    final page = p.FPDF_LoadPage(pb.FPDF_DOCUMENT.fromAddress(h), pageIndex);
    if (page == ffi.nullptr) throw StateError('ما انفتحت الصفحة ${pageIndex + 1}');
    final tp = p.FPDFText_LoadPage(page);
    try {
      final g = _geom(p, page);
      final objIndex = <int, int>{};
      final n = p.FPDFPage_CountObjects(page);
      for (var i = 0; i < n; i++) {
        objIndex[p.FPDFPage_GetObject(page, i).address] = i;
      }
      final l = calloc<ffi.Double>(), r = calloc<ffi.Double>(), b = calloc<ffi.Double>(), t = calloc<ffi.Double>();
      final chars = <_Ch>[];
      try {
        final count = p.FPDFText_CountChars(tp);
        for (var i = 0; i < count; i++) {
          if (p.FPDFText_IsGenerated(tp, i) == 1) continue;
          final c = p.FPDFText_GetUnicode(tp, i);
          if (c < 0x20 || c == 0xFFFE || c == 0xFFFF) continue;
          if (p.FPDFText_GetCharBox(tp, i, l, r, b, t) == 0) continue;
          final o = p.FPDFText_GetTextObject(tp, i);
          final oi = objIndex[o.address];
          if (oi == null) continue; // جوه كائن مجموعة (Form): ما ينعدل منفرد
          final rect = g.rectToDisplay(l.value, b.value, r.value, t.value);
          if (rect.width <= 0 && rect.height <= 0) continue;
          chars.add(_Ch(c, rect, oi, p.FPDFText_GetFontSize(tp, i)));
        }
      } finally {
        calloc.free(l);
        calloc.free(r);
        calloc.free(b);
        calloc.free(t);
      }

      // سطور: حروف متداخلة عمودياً
      chars.sort((a, b) => a.rect.cy.compareTo(b.rect.cy));
      final lines = <List<_Ch>>[];
      for (final c in chars) {
        final h = math.max(c.rect.height, c.size * 0.5);
        final hit = lines.lastWhere(
          (ln) => (ln.first.rect.cy - c.rect.cy).abs() < math.max(h, ln.first.rect.height) * 0.5,
          orElse: () => const [],
        );
        if (hit.isEmpty) {
          lines.add([c]);
        } else {
          hit.add(c);
        }
      }
      // كل سطر يتقسم لمقاطع (خلايا) حسب الفراغ الكبير
      final runs = <List<_Ch>>[];
      for (final ln in lines) {
        ln.sort((a, b) => a.rect.left.compareTo(b.rect.left));
        var cur = <_Ch>[ln.first];
        for (var i = 1; i < ln.length; i++) {
          final em = math.max(ln[i].size, ln[i - 1].size);
          if (ln[i].rect.left - ln[i - 1].rect.right > em * 1.2) {
            runs.add(cur);
            cur = [];
          }
          cur.add(ln[i]);
        }
        runs.add(cur);
      }
      // مقاطع تشترك بنفس كائن النص لازم تنعدل سوة (حذف الكائن يمسحها كلها)
      final parent = List<int>.generate(runs.length, (i) => i);
      int find(int x) => parent[x] == x ? x : parent[x] = find(parent[x]);
      final byObj = <int, int>{};
      for (var i = 0; i < runs.length; i++) {
        for (final c in runs[i]) {
          final prev = byObj[c.obj];
          if (prev == null) {
            byObj[c.obj] = i;
          } else {
            parent[find(i)] = find(prev);
          }
        }
      }
      final groups = <int, List<int>>{};
      for (var i = 0; i < runs.length; i++) {
        (groups[find(i)] ??= []).add(i);
      }
      final blocks = <PdfTextBlock>[];
      for (final idx in groups.values) {
        bool ink(_Ch c) => c.code != 0x20 && c.code != 0xA0;
        final parts = [for (final i in idx) if (runs[i].any(ink)) runs[i]]
          ..sort((a, b) => a.firstWhere(ink).rect.cy.compareTo(b.firstWhere(ink).rect.cy));
        if (parts.isEmpty) continue;
        final all = [for (final r in parts) ...r.where(ink)];
        final arabic = all.where((c) => _isArabic(c.code)).length;
        final latin = all.where((c) => _isLtrStrong(c.code) && !(c.code >= 0x30 && c.code <= 0x39)).length;
        final rtl = arabic >= latin && arabic > 0;
        final text = [
          for (final r in parts)
            lineText([for (final c in r) (code: c.code, left: c.rect.left, right: c.rect.right, size: c.size)], rtl),
        ].join('\n');
        var rect = all.first.rect;
        for (final c in all.skip(1)) {
          rect = rect.union(c.rect);
        }
        final sizes = [for (final c in all) c.size]..sort();
        final objs = {for (final r in parts) for (final c in r) c.obj}.toList()..sort();
        blocks.add(PdfTextBlock(
          page: pageIndex,
          rect: rect,
          text: text,
          fontSize: sizes[sizes.length ~/ 2],
          color: _fillColor(p, p.FPDFPage_GetObject(page, objs.first)),
          rtl: rtl,
          objects: objs,
        ));
      }
      blocks.sort((a, b) => a.rect.top != b.rect.top ? a.rect.top.compareTo(b.rect.top) : b.rect.right.compareTo(a.rect.right));
      return (geom: g, blocks: blocks);
    } finally {
      p.FPDFText_ClosePage(tp);
      p.FPDF_ClosePage(page);
    }
  });
}

bool _rtlText(String s) => s.runes.any(_isArabic);

/// الطبقة الجديدة لصفحة (نصوص، صور، تغطية) مرسومة بإحداثيات العرض.
Future<Uint8List> _overlay(PageGeom g, List<PdfEdit> edits, List<DRect> covers, PdfFonts fonts) async {
  final doc = pw.Document();
  final w = g.displayWidth, h = g.displayHeight;
  final children = <pw.Widget>[
    for (final c in covers)
      pw.Positioned(left: c.left, top: c.top, child: pw.Container(width: c.width, height: c.height, color: PdfColors.white)),
  ];
  pw.Widget text(String s, double size, int color) => pw.Text(
        s,
        style: pw.TextStyle(font: fonts.regular, fontSize: size, color: PdfColor.fromInt(color), lineSpacing: 0),
        textDirection: _rtlText(s) ? pw.TextDirection.rtl : pw.TextDirection.ltr,
        textAlign: _rtlText(s) ? pw.TextAlign.right : pw.TextAlign.left,
      );
  for (final e in edits) {
    switch (e) {
      case ReplaceTextEdit():
        final r = e.block.rect;
        final lines = '\n'.allMatches(e.text).length + 1;
        final lineH = e.fontSize * 1.75;
        final boxH = math.max(r.height, lineH * lines);
        final top = r.cy - boxH / 2;
        final rtl = _rtlText(e.text);
        // العربي يبدأ من نفس الحافة اليمنى للقديم، والإنجليزي من نفس الحافة اليسرى
        children.add(rtl
            ? pw.Positioned(
                right: w - r.right,
                top: top,
                child: pw.Container(height: boxH, alignment: pw.Alignment.centerRight, child: text(e.text, e.fontSize, e.color)))
            : pw.Positioned(
                left: r.left,
                top: top,
                child: pw.Container(height: boxH, alignment: pw.Alignment.centerLeft, child: text(e.text, e.fontSize, e.color))));
      case AddTextEdit():
        final rtl = _rtlText(e.text);
        children.add(rtl
            ? pw.Positioned(right: w - e.x, top: e.y, child: text(e.text, e.fontSize, e.color))
            : pw.Positioned(left: e.x, top: e.y, child: text(e.text, e.fontSize, e.color)));
      case AddImageEdit():
        children.add(pw.Positioned(
          left: e.rect.left,
          top: e.rect.top,
          child: pw.SizedBox(
            width: e.rect.width,
            height: e.rect.height,
            child: pw.Image(pw.MemoryImage(e.bytes), fit: pw.BoxFit.fill),
          ),
        ));
      case EraseEdit():
        break;
    }
  }
  doc.addPage(pw.Page(
    pageFormat: PdfPageFormat(w, h, marginAll: 0),
    margin: pw.EdgeInsets.zero,
    build: (_) => pw.SizedBox(width: w, height: h, child: pw.Stack(overflow: pw.Overflow.visible, children: children)),
  ));
  return doc.save();
}

/// يطبق التعديلات على الملف ويرجع ملف PDF جديد. الأصل ما يتغير.
/// المحتوى الأصلي يبقى مثل ما هو (نص حقيقي قابل للبحث والنسخ)، والي ينحذف ينحذف فعلاً من الملف.
Future<PdfEditResult> applyPdfEdits(Uint8List source, List<PdfEdit> edits, PdfFonts fonts) async {
  final doc = await PdfDocument.openData(source, sourceName: 'nexa-edit');
  try {
    final pages = <int, List<PdfEdit>>{};
    for (final e in edits) {
      (pages[e.page] ??= []).add(e);
    }
    var removed = 0, covered = 0;
    final keep = <({ffi.Pointer<ffi.Uint8> buf, int doc})>[];
    try {
      for (final entry in pages.entries) {
        final pageIndex = entry.key;
        final list = entry.value;
        // 1) نحسب شنو ينحذف وشنو يتغطى
        final plan = await doc.useNativeDocumentHandle<({PageGeom geom, Set<int> remove, List<DRect> covers})>((h) {
          final p = _p;
          final page = p.FPDF_LoadPage(pb.FPDF_DOCUMENT.fromAddress(h), pageIndex);
          if (page == ffi.nullptr) throw StateError('ما انفتحت الصفحة ${pageIndex + 1}');
          try {
            final g = _geom(p, page);
            final n = p.FPDFPage_CountObjects(page);
            final remove = <int>{};
            final covers = <DRect>[];
            for (final e in list) {
              if (e is ReplaceTextEdit) remove.addAll(e.block.objects.where((i) => i < n));
              if (e is EraseEdit) {
                final er = e.rect.normalized();
                var partial = false;
                for (var i = 0; i < n; i++) {
                  final o = p.FPDFPage_GetObject(page, i);
                  final rr = _objRect(p, o, g);
                  if (rr == null || rr.overlapArea(er) <= 0) continue;
                  if (er.containsRect(rr)) {
                    remove.add(i);
                  } else {
                    final type = p.FPDFPageObj_GetType(o);
                    // خلفية كاملة الصفحة ما تحتاج تغطية، بس الكتابة والصور والخطوط الي طالعة من المنطقة
                    final big = rr.area > g.displayWidth * g.displayHeight * 0.5;
                    if (type == pb.FPDF_PAGEOBJ_TEXT || type == pb.FPDF_PAGEOBJ_IMAGE || !big) partial = true;
                  }
                }
                if (partial) covers.add(er);
              }
            }
            return (geom: g, remove: remove, covers: covers);
          } finally {
            p.FPDF_ClosePage(page);
          }
        });

        // 2) الطبقة الجديدة
        final needsOverlay = plan.covers.isNotEmpty || list.any((e) => e is! EraseEdit);
        final overlay = needsOverlay ? await _overlay(plan.geom, list, plan.covers, fonts) : null;

        // 3) الحذف والإضافة بالملف نفسه
        await doc.useNativeDocumentHandle((h) {
          final p = _p;
          final dest = pb.FPDF_DOCUMENT.fromAddress(h);
          final page = p.FPDF_LoadPage(dest, pageIndex);
          try {
            final objs = [for (final i in plan.remove) p.FPDFPage_GetObject(page, i)];
            for (final o in objs) {
              if (p.FPDFPage_RemoveObject(page, o) != 0) {
                p.FPDFPageObj_Destroy(o);
                removed++;
              }
            }
            if (overlay != null) {
              final buf = malloc<ffi.Uint8>(overlay.length);
              buf.asTypedList(overlay.length).setAll(0, overlay);
              final src = p.FPDF_LoadMemDocument64(buf.cast(), overlay.length, ffi.nullptr);
              if (src == ffi.nullptr) {
                malloc.free(buf);
                throw StateError('ما انبنت طبقة التعديل');
              }
              keep.add((buf: buf, doc: src.address));
              final xo = p.FPDF_NewXObjectFromPage(dest, src, 0);
              if (xo == ffi.nullptr) throw StateError('ما انضافت طبقة التعديل');
              final form = p.FPDF_NewFormObjectFromXObject(xo);
              final m = plan.geom.overlayMatrix();
              p.FPDFPageObj_Transform(form, m[0], m[1], m[2], m[3], m[4], m[5]);
              p.FPDFPage_InsertObject(page, form);
              p.FPDF_CloseXObject(xo);
            }
            if (p.FPDFPage_GenerateContent(page) == 0) throw StateError('ما انحفظت الصفحة ${pageIndex + 1}');
          } finally {
            p.FPDF_ClosePage(page);
          }
        });
        covered += plan.covers.length;
      }
      await doc.reloadPages(pageNumbersToReload: [for (final i in pages.keys) i + 1]);
      final bytes = await doc.encodePdf();
      return PdfEditResult(bytes, removed, covered);
    } finally {
      if (keep.isNotEmpty) {
        await doc.useNativeDocumentHandle((_) {
          for (final k in keep) {
            _p.FPDF_CloseDocument(pb.FPDF_DOCUMENT.fromAddress(k.doc));
            malloc.free(k.buf);
          }
        });
      }
    }
  } finally {
    await doc.dispose();
  }
}

/// صفحة وحدة كملف PDF مستقل (لطباعة الصفحة الحالية).
Future<Uint8List> singlePage(Uint8List source, int pageIndex) async {
  final doc = await PdfDocument.openData(source, sourceName: 'nexa-page');
  try {
    doc.pages = [doc.pages[pageIndex]];
    return await doc.encodePdf();
  } finally {
    await doc.dispose();
  }
}
