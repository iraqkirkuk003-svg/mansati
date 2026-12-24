import 'package:flutter/services.dart';
import 'package:pdf/widgets.dart' as pw;

import 'pdf_builder.dart';

PdfFonts? _cache;

/// خطوط PDF من ملفات التطبيق (نوتو نسخ عربي).
Future<PdfFonts> loadPdfFonts() async {
  return _cache ??= PdfFonts(
    await rootBundle.load('assets/fonts/NotoNaskhArabic-Regular.ttf'),
    await rootBundle.load('assets/fonts/NotoNaskhArabic-Bold.ttf'),
  );
}

/// بايتات خطوط PDF (للشغل بخيط منفصل، هناك تنبني [PdfFonts] منها).
Future<(ByteData, ByteData)> loadPdfFontBytes() async => (
      await rootBundle.load('assets/fonts/NotoNaskhArabic-Regular.ttf'),
      await rootBundle.load('assets/fonts/NotoNaskhArabic-Bold.ttf'),
    );

pw.Font? _tajawal;

/// خط الترجمة بالـ PDF: تجوال يغطي العربي والإنجليزي سوة.
Future<pw.Font> loadTranslateFont() async =>
    _tajawal ??= pw.Font.ttf(await rootBundle.load('assets/fonts/Tajawal-Regular.ttf'));
