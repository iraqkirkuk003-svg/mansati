import 'package:flutter/services.dart';

import 'pdf_builder.dart';

PdfFonts? _cache;

/// خطوط PDF من ملفات التطبيق (نوتو نسخ عربي).
Future<PdfFonts> loadPdfFonts() async {
  return _cache ??= PdfFonts(
    await rootBundle.load('assets/fonts/NotoNaskhArabic-Regular.ttf'),
    await rootBundle.load('assets/fonts/NotoNaskhArabic-Bold.ttf'),
  );
}
