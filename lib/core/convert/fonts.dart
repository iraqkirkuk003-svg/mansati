import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:pdf/widgets.dart' as pw;

import '../draw/pdf_text.dart' show PdfFontBytes;
import '../excel/sheet_pdf.dart';
import '../output_style.dart';
import '../pptx/slide_pdf.dart';
import '../word/word_pdf.dart';
import 'pdf_builder.dart';

PdfFonts? _cache;

/// خطوط PDF من ملفات التطبيق (نوتو نسخ عربي).
Future<PdfFonts> loadPdfFonts() async {
  return _cache ??= PdfFonts(
    await rootBundle.load('assets/fonts/NotoNaskhArabic-Regular.ttf'),
    await rootBundle.load('assets/fonts/NotoNaskhArabic-Bold.ttf'),
  );
}

PdfFontBytes? _sheetFonts;

/// خطوط الرسم الدقيق على PDF (إكسل والوورد): خط واضح للجداول، ونوتو نسخ للحروف الناقصة.
Future<PdfFontBytes> loadDrawFonts() async => _sheetFonts ??= (
      regular: await rootBundle.load('assets/fonts/NexaSheet-Regular.ttf'),
      bold: await rootBundle.load('assets/fonts/NexaSheet-Bold.ttf'),
      fallback: await rootBundle.load('assets/fonts/NotoNaskhArabic-Regular.ttf'),
      fallbackBold: await rootBundle.load('assets/fonts/NotoNaskhArabic-Bold.ttf'),
    );

/// إكسل (xlsx أو xls) إلى PDF بشكله، بخيط منفصل.
Future<Uint8List> excelToPdf(Uint8List bytes, {List<int>? sheets, String? range}) async =>
    compute(sheetsToPdf, (bytes: bytes, fonts: await loadDrawFonts(), sheets: sheets, range: range, arabicDigits: OutputStyle.arabicDigits));

/// وورد إلى PDF بصفحاته كما هي، بخيط منفصل. [wordLayout] ترجع أيضاً عدد الصفحات ومكان كل فقرة.
Future<Uint8List> wordToPdfBytes(Uint8List bytes) async => (await wordLayout(bytes)).pdf;

Future<WordPdfResult> wordLayout(Uint8List bytes) async => compute(wordToPdf, (bytes: bytes, fonts: await loadDrawFonts(), arabicDigits: OutputStyle.arabicDigits));

/// بوربوينت إلى PDF: كل شريحة صفحة، أو نشرة فيها [perPage] شرائح، أو الشريحة وتحتها ملاحظاتها.
Future<Uint8List> pptxToPdfBytes(Uint8List bytes, {List<int>? only, int perPage = 1, bool notes = false, bool hidden = false}) async =>
    compute(slidesToPdf, (bytes: bytes, fonts: await loadDrawFonts(), arabicDigits: OutputStyle.arabicDigits, only: only, perPage: perPage, notes: notes, hidden: hidden));

pw.Font? _tajawal;

/// خط الترجمة بالـ PDF: تجوال يغطي العربي والإنجليزي سوة.
Future<pw.Font> loadTranslateFont() async =>
    _tajawal ??= pw.Font.ttf(await rootBundle.load('assets/fonts/Tajawal-Regular.ttf'));
