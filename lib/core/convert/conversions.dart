import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../ai/ai_features.dart';
import '../ai/groq_client.dart';
import '../csv_parser.dart';
import '../file_kind.dart';
import '../ooxml/docx_parser.dart';
import '../ooxml/pptx_parser.dart';
import '../ooxml/spreadsheet.dart';
import '../tables/table_writer.dart' show encodeCsv;
import '../tables/docx_builder.dart';
import '../tables/xlsx_builder.dart';
import '../pdf/text_quality.dart';
import '../text_decode.dart';
import '../translate/doc_translate.dart' show withNetRetry;
import 'fonts.dart';
import 'office_convert.dart';
import 'pdf_builder.dart';
import 'pdf_to_docx.dart';
import 'pdf_tools.dart';

/// ملف داخل للتحويل.
typedef ConvInput = ({String name, String path});

/// تحويل متاح: معرّف ثابت (للاختبار والواجهة)، الوصف، وهل يحتاج ذكاء اصطناعي.
class Conversion {
  const Conversion(this.id, this.label, this.run);
  final String id;
  final String label;

  /// يحتاج إنترنت (الذكاء الاصطناعي)
  bool get ai => id.endsWith('_ai');
  final Future<List<(String, Uint8List)>> Function(List<ConvInput> files) run;
}

String _base(String name) {
  final i = name.lastIndexOf('.');
  return i > 0 ? name.substring(0, i) : name;
}

Future<List<(String, Uint8List)>> _each(
    List<ConvInput> files, Future<List<(String, Uint8List)>> Function(ConvInput f) fn) async {
  final out = <(String, Uint8List)>[];
  for (final f in files) {
    out.addAll(await fn(f));
  }
  return out;
}

/// تقدّم التحويل الطويل (صفحة من كذا) — تضبطه شاشة التحويل، والإلغاء يطلع منه.
void Function(double fraction, String text)? conversionProgress;

/// تقدّم التحويل الحالي: كل تحويل إله تقدّمه (تحويلين بنفس الوقت ما يتداخلون)، وإلا العام.
void _progress(double f, String text) =>
    ((Zone.current[#nexaConversionProgress] as void Function(double, String)?) ?? conversionProgress)?.call(f, text);

/// يشغّل [job] ويوصل تقدّمه لـ [onProgress] بس (مو لتحويل ثاني شغال بنفس الوقت).
Future<T> withConversionProgress<T>(void Function(double fraction, String text) onProgress, Future<T> Function() job) =>
    runZoned(job, zoneValues: {#nexaConversionProgress: onProgress});

/// PDF مصوّر (أو نصه مخربط) ← وورد قابل للتعديل: كل صفحة تنقرا بالذكاء (Gemini أولاً) صفحة صفحة،
/// النص فقرات والجداول جداول وورد حقيقية، وكل صفحة بصفحة. الصفحة الي تفشل تنعاد، وإذا ما نفعت
/// تنكتب ملاحظة بمكانها والباقي يكمل.
Future<Uint8List> pdfOcrToDocx(GroqClient ai, String path, int pageCount) async {
  final sections = <DocxSection>[];
  final failed = <int>[];
  final reviewPages = <int>[];
  Object? lastError;
  for (var i = 0; i < pageCount; i++) {
    _progress(i / pageCount, 'قراءة الصفحة ${i + 1} من $pageCount بالذكاء');
    try {
      // صفحة كثيفة (جداول بخط صغير): دقة أعلى (٢٥٠ نقطة، لحد ٢٦٠٠ بكسل) حتى الذكاء يقرا الأعمدة صح
      final png = (await pdfToPngs(path, pages: [i], dpi: 250)).first;
      var text = await withNetRetry(() => readTextFromImage(ai, png, maxSide: 2600));
      // صفحة بيها جدول: تدقيق ثاني (الدرجة ويه بندها، والأعمدة). إذا غيّر درجات، الصفحة تنعلّم للمراجعة
      var verifyChanged = false;
      if (RegExp(r'^\s*\|.*\|\s*$', multiLine: true).allMatches(text).length >= 3) {
        try {
          final checked = await withNetRetry(() => verifyTextFromImage(ai, png, text, maxSide: 2600));
          if (RegExp(r'^\s*\|.*\|\s*$', multiLine: true).hasMatch(checked)) {
            verifyChanged = _tableNumbers(checked) != _tableNumbers(text);
            text = checked;
          }
        } catch (_) {
          // التدقيق الثاني فشل: تبقى القراءة الأولى
        }
      }
      var fixes = verifyChanged ? 1 : 0;
      final secs = aiTextToSections(text, newPage: i > 0, onTableFixes: (n) => fixes += n);
      // جدول درجات: قراءة مركّزة ثانية (كل بند ودرجته بس) تصلّح الدرجة الي انزاحت لبند ثاني
      if (secs.any((s) => s.table.take(2).any((r) => r.any((c) => RegExp('درج|المخصص').hasMatch(c))))) {
        try {
          fixes += applyItemGrades(secs, await withNetRetry(() => readItemGrades(ai, png)));
        } catch (_) {
          // القراءة المركّزة فشلت: الجدول يبقى من القراءة الأولى
        }
      }
      if (fixes > 0) {
        // الجدول انقرى بصفوف مزاحة وانصلح وحده: ينطلب تدقيق بالعين
        secs.insert(0, DocxSection(paragraphs: ['⚠ راجع درجات جدول هذه الصفحة (${i + 1}) مع الأصل${verifyChanged ? ' (التدقيق الثاني صحّح درجات)' : ''}'], newPage: i > 0));
        if (secs.length > 1) {
          final s1 = secs[1];
          secs[1] = DocxSection(heading: s1.heading, paragraphs: s1.paragraphs, table: s1.table);
        }
        reviewPages.add(i + 1);
      }
      sections.addAll(secs);
    } catch (e) {
      if (e.runtimeType.toString() == 'TaskCancelled') rethrow;
      lastError = e;
      failed.add(i + 1);
      sections.add(DocxSection(paragraphs: ['(تعذّرت قراءة الصفحة ${i + 1} — حوّلها مرة ثانية)'], newPage: i > 0));
    }
  }
  _progress(1, 'تجهيز ملف الوورد');
  if (failed.length == pageCount && lastError != null) throw lastError;
  if (failed.isNotEmpty) {
    sections.insert(0, DocxSection(paragraphs: ['ملاحظة: الصفحات ${failed.join('، ')} لم تُقرأ (بسبب الإنترنت أو الخدمة). حوّل الملف مرة أخرى لقراءتها.']));
  }
  if (reviewPages.isNotEmpty) {
    sections.insert(0, DocxSection(paragraphs: ['⚠ راجع جداول الصفحات ${reviewPages.join('، ')} مع الأصل (قرأ الذكاء الاصطناعي بعض الصفوف مزاحة وصُحّحت تلقائياً).']));
  }
  return buildDocx(sections: sections);
}

/// أرقام خلايا الجداول بالترتيب (لمقارنة قراءتين).
String _tableNumbers(String text) => [
      for (final l in text.split('\n'))
        if (l.trim().startsWith('|'))
          for (final c in l.split('|'))
            if (RegExp(r'^\s*[0-9٠-٩۰-۹]+\s*$').hasMatch(c)) c.trim().replaceAllMapped(RegExp('[۰-۹]'), (m) => String.fromCharCode(m[0]!.codeUnitAt(0) - 0x06F0 + 0x0660)),
    ].join(',');

/// PDF مصوّر (سكانر) ما بيه نص: نوجه للذكاء الاصطناعي.
void _needText(List<String> pages) {
  if (pages.every((p) => p.trim().isEmpty)) {
    throw Exception('هذا PDF مصوَّر لا يحتوي على نص. اختر «PDF مصوّر ← إكسل/وورد بالذكاء الاصطناعي»');
  }
}

Future<List<(String, Uint8List)>> _eachAi(
    List<ConvInput> files, Future<List<(String, Uint8List)>> Function(GroqClient ai, ConvInput f, Uint8List bytes) fn) {
  final ai = GroqClient();
  if (!ai.hasKey) throw Exception('هذا التحويل يحتاج الذكاء الاصطناعي (مفتاح Gemini أو Groq)');
  return _each(files, (f) async => fn(ai, f, await File(f.path).readAsBytes()));
}

Future<List<(String, Uint8List)>> _imagesToPdf(List<ConvInput> files, ImageFit fit) async {
  final imgs = [for (final f in files) await File(f.path).readAsBytes()];
  final name = files.length == 1 ? _base(files.first.name) : 'صور (${files.length})';
  return [('$name.pdf', await imagesToPdf(imgs, fit: fit))];
}

Future<Uint8List> _read(ConvInput f) => File(f.path).readAsBytes();

/// كل التحويلات المتاحة لأنواع الملفات المختارة (نوع واحد بس، أو صور).
List<Conversion> conversionsFor(Set<FileKind> kinds) {
  final out = <Conversion>[];
  if (kinds.isEmpty) return out;
  if (kinds.length == 1 && kinds.first == FileKind.image) {
      out.add(Conversion('img_pdf_a4', 'صور ← PDF (بحجم A4 مع هامش)', (files) => _imagesToPdf(files, ImageFit.a4Contain)));
      out.add(Conversion('img_pdf_full', 'صور ← PDF (تملأ صفحة A4 كاملة)', (files) => _imagesToPdf(files, ImageFit.a4Full)));
      out.add(Conversion('img_pdf_orig', 'صور ← PDF (بحجمها الأصلي)', (files) => _imagesToPdf(files, ImageFit.original)));
      out.add(Conversion('img_docx_ai', 'صورة فيها كتابة ← وورد قابل للتعديل (يحتاج إنترنت)', (files) => _eachAi(files, (ai, f, b) async => [('${_base(f.name)}.docx', buildDocx(sections: aiTextToSections(await readTextFromImage(ai, b))))])));
      out.add(Conversion('img_xlsx_ai', 'صورة جدول ← إكسل قابل للتعديل (يحتاج إنترنت)', (files) => _eachAi(files, (ai, f, b) async => [('${_base(f.name)}.xlsx', tablesToXlsx([(_base(f.name), await extractTableFromImage(ai, b))]))])));
      out.add(Conversion('img_docx_table_ai', 'صورة جدول ← وورد بجدول (يحتاج إنترنت)', (files) => _eachAi(files, (ai, f, b) async => [('${_base(f.name)}.docx', tablesToDocx('', [('', await extractTableFromImage(ai, b))]))])));
      out.add(Conversion('img_pptx_ai', 'صورة فيها كتابة ← بوربوينت (يحتاج إنترنت)', (files) => _eachAi(files, (ai, f, b) async => [('${_base(f.name)}.pptx', linesToPptx(_base(f.name), (await readTextFromImage(ai, b)).split('\n')))])));
      return out;
    }

    bool all(FileKind k) => kinds.length == 1 && kinds.first == k;
    if (all(FileKind.pdf)) {
      out.add(Conversion('pdf_png', 'PDF ← صور PNG (كل صفحة صورة)', (files) => _each(files, (f) async {
            final pngs = await pdfToPngs(f.path);
            return [
              for (var i = 0; i < pngs.length; i++) ('${_base(f.name)} - صفحة ${i + 1}.png', pngs[i]),
            ];
          })));
      out.add(Conversion('pdf_txt', 'PDF ← نص', (files) => _each(files, (f) async {
            final pages = await pdfToText(f.path);
            final text = [for (var i = 0; i < pages.length; i++) '— صفحة ${i + 1} —\n${pages[i]}'].join('\n\n');
            return [('${_base(f.name)}.txt', Uint8List.fromList(utf8.encode(text)))];
          })));
      out.add(Conversion('pdf_docx', 'PDF ← وورد (بنفس الشكل: فقرات وعناوين وصور)', (files) => _each(files, (f) async {
            // PDF مصوّر أو نصه مخربط (ترميز خط قديم): ينقرا بالذكاء حتى يطلع وورد قابل للتعديل، مو صور
            final pages = await pdfToText(f.path);
            final bad = [for (var i = 0; i < pages.length; i++) if (pages[i].trim().isEmpty || looksGarbled(pages[i])) i];
            if (pages.isNotEmpty && bad.length * 2 >= pages.length) {
              final ai = GroqClient();
              if (!ai.hasKey) {
                throw Exception('هذا PDF مصوّر (أو نصه غير مقروء)، وتحويله لوورد قابل للتعديل يحتاج الذكاء الاصطناعي والإنترنت');
              }
              return [('${_base(f.name)}.docx', await pdfOcrToDocx(ai, f.path, pages.length))];
            }
            final docx = await pdfToRichDocx(f.path);
            if (docx == null) _needText(const ['']);
            return [('${_base(f.name)}.docx', docx!)];
          })));
      out.add(Conversion('pdf_xlsx', 'PDF ← إكسل (كل سطر صف)', (files) => _each(files, (f) async {
            final pages = await pdfToText(f.path);
            _needText(pages);
            return [
              ('${_base(f.name)}.xlsx',
                  tablesToXlsx([for (var i = 0; i < pages.length; i++) ('صفحة ${i + 1}', linesToRows(pages[i].split('\n')))]))
            ];
          })));
      out.add(Conversion('pdf_pptx', 'PDF ← بوربوينت', (files) => _each(files, (f) async {
            final pages = await pdfToText(f.path);
            _needText(pages);
            return [('${_base(f.name)}.pptx', pagesToPptx(_base(f.name), pages))];
          })));
      // PDF مصوّر (سكانر) أو جداول معقدة: كل صفحة تنقرا بالذكاء (Gemini أولاً)
      out.add(Conversion('pdf_xlsx_ai', 'PDF مصوّر ← إكسل بالذكاء الاصطناعي (ورقة لكل صفحة، يحتاج إنترنت)',
          (files) => _eachAi(files, (ai, f, b) async {
                final pngs = await pdfToPngs(f.path, dpi: 200);
                final sheets = <(String, List<List<String>>)>[];
                for (var i = 0; i < pngs.length; i++) {
                  sheets.add(('صفحة ${i + 1}', await extractTableFromImage(ai, pngs[i])));
                }
                return [('${_base(f.name)}.xlsx', tablesToXlsx(sheets))];
              })));
      out.add(Conversion('pdf_docx_ai', 'PDF مصوّر ← وورد بالذكاء الاصطناعي (يحتاج إنترنت)',
          (files) => _eachAi(files, (ai, f, b) async {
                final n = (await pdfToText(f.path)).length;
                return [('${_base(f.name)}.docx', await pdfOcrToDocx(ai, f.path, n))];
              })));
    }
    if (all(FileKind.word)) {
      out.add(Conversion('docx_pdf', 'وورد ← PDF', (files) => _each(files, (f) async {
            final d = await compute(parseDocx, await _read(f));
            return [('${_base(f.name)}.pdf', await docxToPdf(d, await loadPdfFonts()))];
          })));
      out.add(Conversion('docx_txt', 'وورد ← نص', (files) => _each(files, (f) async {
            final d = await compute(parseDocx, await _read(f));
            return [('${_base(f.name)}.txt', Uint8List.fromList(utf8.encode(d.plainText)))];
          })));
      out.add(Conversion('docx_xlsx', 'وورد ← إكسل (ورقة لكل جدول + ورقة للنص)', (files) => _each(files, (f) async {
            final b = await _read(f);
            return [('${_base(f.name)}.xlsx', tablesToXlsx(await compute(docxToTables, b)))];
          })));
      out.add(Conversion('docx_pptx', 'وورد ← بوربوينت', (files) => _each(files, (f) async {
            final b = await _read(f);
            return [('${_base(f.name)}.pptx', docxToPptx(_base(f.name), b))];
          })));
    }
    if (all(FileKind.excel)) {
      out.add(Conversion('xlsx_pdf', 'إكسل ← PDF', (files) => _each(files, (f) async {
            final wb = await compute(parseSpreadsheet, await _read(f));
            final sheets = [for (final s in wb.sheets) if (!s.hidden) (s.name, s.rows)];
            return [('${_base(f.name)}.pdf', await tablesToPdf(sheets, await loadPdfFonts()))];
          })));
      out.add(Conversion('xlsx_csv', 'إكسل ← CSV (ملف لكل ورقة)', (files) => _each(files, (f) async {
            final wb = await compute(parseSpreadsheet, await _read(f));
            return [
              for (final s in wb.sheets)
                if (s.rows.isNotEmpty) ('${_base(f.name)} - ${s.name}.csv', encodeCsv(s.rows)),
            ];
          })));
      out.add(Conversion('xlsx_docx', 'إكسل ← وورد (جدول لكل ورقة)', (files) => _each(files, (f) async {
            final t = await compute(spreadsheetTables, await _read(f));
            return [('${_base(f.name)}.docx', tablesToDocx(_base(f.name), t))];
          })));
      out.add(Conversion('xlsx_pptx', 'إكسل ← بوربوينت (الجداول بشرائح)', (files) => _each(files, (f) async {
            final t = await compute(spreadsheetTables, await _read(f));
            return [('${_base(f.name)}.pptx', tablesToPptx(_base(f.name), t))];
          })));
    }
    if (all(FileKind.csv)) {
      out.add(Conversion('csv_xlsx', 'CSV ← إكسل', (files) => _each(files, (f) async {
            final rows = parseCsv(decodeText(await _read(f)));
            return [('${_base(f.name)}.xlsx', buildXlsx([(_base(f.name), rows)]))];
          })));
      out.add(Conversion('csv_pdf', 'CSV ← PDF', (files) => _each(files, (f) async {
            final rows = parseCsv(decodeText(await _read(f)));
            return [('${_base(f.name)}.pdf', await tablesToPdf([(_base(f.name), rows)], await loadPdfFonts()))];
          })));
      out.add(Conversion('csv_docx', 'CSV ← وورد', (files) => _each(files, (f) async {
            final rows = parseCsv(decodeText(await _read(f)));
            return [('${_base(f.name)}.docx', tablesToDocx(_base(f.name), [(_base(f.name), rows)]))];
          })));
      out.add(Conversion('csv_pptx', 'CSV ← بوربوينت', (files) => _each(files, (f) async {
            final rows = parseCsv(decodeText(await _read(f)));
            return [('${_base(f.name)}.pptx', tablesToPptx(_base(f.name), [(_base(f.name), rows)]))];
          })));
    }
    if (all(FileKind.powerpoint)) {
      out.add(Conversion('pptx_pdf', 'بوربوينت ← PDF (النصوص والصور)', (files) => _each(files, (f) async {
            final p = await compute(parsePptx, await _read(f));
            return [('${_base(f.name)}.pdf', await pptxToPdf(p, await loadPdfFonts()))];
          })));
      out.add(Conversion('pptx_txt', 'بوربوينت ← نص', (files) => _each(files, (f) async {
            final p = await compute(parsePptx, await _read(f));
            final t = [for (var i = 0; i < p.slides.length; i++) '— شريحة ${i + 1} —\n${p.slides[i].plainText}'].join('\n\n');
            return [('${_base(f.name)}.txt', Uint8List.fromList(utf8.encode(t)))];
          })));
      out.add(Conversion('pptx_docx', 'بوربوينت ← وورد', (files) => _each(files, (f) async {
            final p = await compute(parsePptx, await _read(f));
            return [('${_base(f.name)}.docx', pptxToDocx(_base(f.name), p))];
          })));
      out.add(Conversion('pptx_xlsx', 'بوربوينت ← إكسل (نصوص الشرائح وجداولها)', (files) => _each(files, (f) async {
            final p = await compute(parsePptx, await _read(f));
            return [('${_base(f.name)}.xlsx', tablesToXlsx(pptxToTables(p)))];
          })));
    }
    if (all(FileKind.text)) {
      out.add(Conversion('txt_pdf', 'نص ← PDF', (files) => _each(files, (f) async {
            final t = decodeText(await _read(f));
            return [('${_base(f.name)}.pdf', await textToPdf(t, await loadPdfFonts()))];
          })));
      out.add(Conversion('txt_docx', 'نص ← وورد', (files) => _each(files, (f) async {
            final t = decodeText(await _read(f));
            return [('${_base(f.name)}.docx', linesToDocx('', t.split('\n')))];
          })));
      out.add(Conversion('txt_xlsx', 'نص ← إكسل (كل سطر صف)', (files) => _each(files, (f) async {
            final t = decodeText(await _read(f));
            return [('${_base(f.name)}.xlsx', tablesToXlsx([(_base(f.name), linesToRows(t.split('\n')))]))];
          })));
      out.add(Conversion('txt_pptx', 'نص ← بوربوينت', (files) => _each(files, (f) async {
            final t = decodeText(await _read(f));
            return [('${_base(f.name)}.pptx', linesToPptx(_base(f.name), t.split('\n')))];
          })));
    }
    return out;
  }

/// يشغّل تحويل بمعرّفه على ملفات من نفس النوع.
Future<List<(String, Uint8List)>> runConversion(String id, FileKind kind, List<ConvInput> files) {
  final c = conversionsFor({kind}).firstWhere((c) => c.id == id, orElse: () => throw ArgumentError('تحويل غير معروف: $id'));
  return c.run(files);
}
