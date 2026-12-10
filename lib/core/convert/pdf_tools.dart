import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:pdfrx/pdfrx.dart';

/// أدوات PDF (تشتغل على الجهاز بمحرك PDFium، بالهاتف واللابتوب).

Future<T> _withDocs<T>(List<String> paths, Future<T> Function(List<PdfDocument>) body) async {
  await pdfrxFlutterInitialize();
  final docs = <PdfDocument>[];
  try {
    for (final p in paths) {
      docs.add(await PdfDocument.openFile(p));
    }
    return await body(docs);
  } finally {
    for (final d in docs) {
      await d.dispose();
    }
  }
}

Future<int> pdfPageCount(String path) => _withDocs([path], (d) async => d.first.pages.length);

/// صفحة من ملف مع تدوير اختياري.
class PageRef {
  const PageRef(this.doc, this.page, {this.rotate = 0});

  /// رقم الملف بقائمة الملفات.
  final int doc;

  /// رقم الصفحة (يبدأ من 0).
  final int page;

  /// تدوير إضافي: 0، 1 (90°)، 2 (180°)، 3 (270°).
  final int rotate;
}

/// يبني PDF جديد من صفحات مختارة (دمج، تقسيم، حذف، ترتيب، تدوير).
Future<Uint8List> assemblePdf(List<String> paths, List<PageRef> pages) {
  return _withDocs(paths, (docs) async {
    final out = await PdfDocument.createNew(sourceName: 'mansati');
    try {
      out.pages = [
        for (final r in pages)
          r.rotate % 4 == 0
              ? docs[r.doc].pages[r.page]
              : docs[r.doc].pages[r.page].rotatedBy(PdfPageRotation.values[r.rotate % 4]),
      ];
      return await out.encodePdf();
    } finally {
      await out.dispose();
    }
  });
}

/// دمج ملفات كاملة بالترتيب.
Future<Uint8List> mergePdfs(List<String> paths) async {
  final refs = <PageRef>[];
  for (var i = 0; i < paths.length; i++) {
    final n = await pdfPageCount(paths[i]);
    for (var p = 0; p < n; p++) {
      refs.add(PageRef(i, p));
    }
  }
  return assemblePdf(paths, refs);
}

/// يحول صفحات PDF إلى صور PNG. [dpi] = الدقة (150 جيدة للطباعة والقراءة).
Future<List<Uint8List>> pdfToPngs(String path, {List<int>? pages, double dpi = 150}) {
  return _withDocs([path], (docs) async {
    final d = docs.first;
    final idx = pages ?? List.generate(d.pages.length, (i) => i);
    final out = <Uint8List>[];
    for (final i in idx) {
      final page = d.pages[i];
      final scale = dpi / 72.0;
      final w = (page.width * scale).round();
      final h = (page.height * scale).round();
      final image = await page.render(fullWidth: w.toDouble(), fullHeight: h.toDouble(), width: w, height: h, backgroundColor: 0xFFFFFFFF);
      if (image == null) continue;
      try {
        final im = img.Image.fromBytes(
          width: image.width,
          height: image.height,
          bytes: image.pixels.buffer,
          bytesOffset: image.pixels.offsetInBytes,
          order: img.ChannelOrder.bgra,
        );
        out.add(img.encodePng(im));
      } finally {
        image.dispose();
      }
    }
    return out;
  });
}

/// نص كل الصفحات (صفحة بصفحة).
Future<List<String>> pdfToText(String path) {
  return _withDocs([path], (docs) async {
    final out = <String>[];
    for (final p in docs.first.pages) {
      out.add((await p.loadStructuredText(ensureLoaded: true)).fullText);
    }
    return out;
  });
}
