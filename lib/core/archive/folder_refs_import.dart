import 'dart:typed_data';

import '../ai/ai_features.dart';
import '../ai/groq_client.dart';
import '../convert/conversions.dart' show pdfOcrToDocx, withConversionProgress;
import '../convert/office_convert.dart' show aiTextToSections;
import '../convert/pdf_tools.dart' show pdfPageCount;
import '../translate/doc_translate.dart' show withNetRetry;
import '../file_kind.dart';
import '../tables/table_source.dart';
import 'archive_text.dart';
import 'folder_refs.dart';

/// يقرا قائمة أضابير من ملف:
/// - وورد/إكسل/CSV: الجداول نفسها (بدون إنترنت).
/// - صورة أو PDF (مصوّر أو بيه جدول): يقراها الذكاء الاصطناعي (يحتاج إنترنت ومفتاح).
/// [path] لازم للـ PDF. [progress] للصفحات.
Future<List<ParsedFolderRef>> folderRefsFromFile(String name, Uint8List bytes,
    {String? path, GroqClient? ai, void Function(double fraction, String text)? progress}) async {
  final kind = detectKind(name, bytes);
  final tables = <List<List<String>>>[];
  switch (kind) {
    case FileKind.excel || FileKind.csv || FileKind.word || FileKind.text:
      for (final t in loadTableFile(name, bytes).sheets) {
        if (!t.hidden) tables.add(t.rows);
      }
    case FileKind.image:
      final client = ai ?? GroqClient();
      if (!client.hasKey) throw Exception('قراءة الصورة تحتاج الذكاء الاصطناعي (مفتاح Gemini أو Groq)');
      progress?.call(0, 'قراءة الصورة بالذكاء');
      final text = await withNetRetry(() => readTextFromImage(client, bytes, maxSide: 2600));
      for (final s in aiTextToSections(text)) {
        if (s.table.isNotEmpty) tables.add(s.table);
      }
    case FileKind.pdf:
      if (path == null) throw ArgumentError('مسار PDF مطلوب');
      final client = ai ?? GroqClient();
      if (!client.hasKey) throw Exception('قراءة PDF تحتاج الذكاء الاصطناعي (مفتاح Gemini أو Groq)');
      final n = await pdfPageCount(path);
      final docx = progress == null ? await pdfOcrToDocx(client, path, n) : await withConversionProgress(progress, () => pdfOcrToDocx(client, path, n));
      for (final t in docxTables(docx)) {
        tables.add(t.rows);
      }
    default:
      throw FormatException('«$name»: اختر ملف وورد أو إكسل أو صورة أو PDF');
  }
  // كل الجداول (صفحات أو أوراق)، والرقم المكرر ياخذ أول مرة
  final out = <ParsedFolderRef>[];
  final seen = <String>{};
  for (final t in tables) {
    for (final r in folderRefsFromRows(t)) {
      final k = numberKey(r.ref.number);
      if (k.isNotEmpty && !seen.add(k)) continue;
      out.add(r);
    }
  }
  return out;
}
