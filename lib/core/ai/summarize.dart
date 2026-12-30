import 'groq_client.dart';

/// طول التلخيص.
enum SummaryLength { short, medium, detailed }

extension SummaryLengthText on SummaryLength {
  String get label => const {SummaryLength.short: 'قصير', SummaryLength.medium: 'متوسط', SummaryLength.detailed: 'مفصّل'}[this]!;
  String get _ask => const {
        SummaryLength.short: 'in 5 to 8 short bullet points',
        SummaryLength.medium: 'in 2 to 4 paragraphs followed by the key points as bullets',
        SummaryLength.detailed: 'as a detailed structured summary with headings for each main part, keeping all important numbers, names and dates',
      }[this]!;
}

/// يقسم النص الطويل إلى أجزاء (على حدود الأسطر) حتى لا يتجاوز حد الطلب.
List<String> chunkText(String text, {int max = 14000}) {
  final out = <String>[];
  final cur = StringBuffer();
  for (final line in text.split('\n')) {
    if (cur.length + line.length + 1 > max && cur.isNotEmpty) {
      out.add(cur.toString());
      cur.clear();
    }
    if (line.length > max) {
      for (var i = 0; i < line.length; i += max) {
        out.add(line.substring(i, (i + max).clamp(0, line.length)));
      }
      continue;
    }
    cur.writeln(line);
  }
  if (cur.toString().trim().isNotEmpty) out.add(cur.toString());
  return out;
}

String _prompt(String body, SummaryLength len, bool arabic, {bool partial = false}) => '''
Summarize the following ${partial ? 'part of a document' : 'document'} ${len._ask}.
Write the summary ${arabic ? 'in Modern Standard Arabic (فصحى)' : 'in the same language as the document'}.
Use only what is in the text: do not add facts, opinions or introductions. Output plain text only (bullets start with «- »).

TEXT:
$body''';

/// تلخيص بالذكاء الاصطناعي. النص الطويل يُلخَّص جزءاً جزءاً ثم تُجمع الملخصات في ملخص واحد.
Future<String> summarizeText(GroqClient ai, String text,
    {SummaryLength length = SummaryLength.medium, bool arabic = true, void Function(int done, int total)? onProgress}) async {
  final t = text.trim();
  if (t.isEmpty) throw const FormatException('لا يوجد نص للتلخيص');
  final parts = chunkText(t);
  if (parts.length == 1) {
    onProgress?.call(0, 1);
    final r = await ai.ask(_prompt(parts.first, length, arabic), temperature: 0.2);
    onProgress?.call(1, 1);
    return r.trim();
  }
  final partial = <String>[];
  for (var i = 0; i < parts.length; i++) {
    onProgress?.call(i, parts.length + 1);
    partial.add((await ai.ask(_prompt(parts[i], SummaryLength.medium, arabic, partial: true), temperature: 0.2)).trim());
  }
  onProgress?.call(parts.length, parts.length + 1);
  final r = await ai.ask(_prompt(partial.join('\n\n'), length, arabic), temperature: 0.2);
  onProgress?.call(parts.length + 1, parts.length + 1);
  return r.trim();
}
