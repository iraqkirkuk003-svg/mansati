import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/ai/ai_features.dart';
import '../../core/ai/groq_client.dart';
import '../../core/file_kind.dart';
import '../../core/ooxml/docx_parser.dart';
import '../../core/tables/docx_builder.dart';
import '../../core/tables/xlsx_builder.dart';
import '../../core/text_decode.dart';
import '../common/output.dart';
import '../common/pick.dart';
import '../reader/table_view.dart';

/// أدوات الذكاء الاصطناعي (تحتاج نت).
class AiScreen extends StatelessWidget {
  const AiScreen({super.key, this.focus});

  /// 'table' / 'copy' / 'ocr' / 'translate'
  final String? focus;

  @override
  Widget build(BuildContext context) {
    final ai = GroqClient();
    Widget tile(String id, IconData i, String t, String s, Future<void> Function(BuildContext) f) => Card(
          color: focus == id ? Theme.of(context).colorScheme.primaryContainer : null,
          child: ListTile(
            leading: Icon(i, size: 30),
            title: Text(t, style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text(s),
            onTap: ai.hasKey ? () => f(context) : null,
          ),
        );
    return Scaffold(
      appBar: AppBar(title: const Text('الذكاء الاصطناعي')),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          if (!ai.hasKey)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(12),
                child: Text('مفتاح Groq مو موجود بهذي النسخة، فأدوات الذكاء مطفية.'),
              ),
            ),
          tile('table', Icons.table_chart_rounded, 'جدول من صورة', 'صور كشف أو جدول، ويطلعلك إكسل ووورد قابل للتعديل', _table),
          tile('copy', Icons.auto_awesome_rounded, 'يسوي مثله', 'صورة نموذج أو جدول، ويسوي ملف بنفس الشكل والأعمدة', _copy),
          tile('ocr', Icons.text_snippet_rounded, 'نص من صورة', 'يقرا كل الكتابة بالصورة (عربي وإنگليزي)', _ocr),
          tile('translate', Icons.translate_rounded, 'ترجمة', 'نص أو ملف وورد/نص: عربي ↔ إنگليزي', _translate),
          const Padding(
            padding: EdgeInsets.all(8),
            child: Text('⚠️ هذي الأدوات ترسل الصورة/النص لخدمة Groq حتى تقراه. لا تستخدمها للمستمسكات.\n'
                'بدون نت: استخدم الماسح والمحوّل، يشتغلون على الجهاز.',
                style: TextStyle(height: 1.7)),
          ),
        ],
      ),
    );
  }
}

Future<Uint8List?> _pickImage(BuildContext context) async {
  final f = await pickStoredFiles(context, kinds: {FileKind.image}, multiple: false, title: 'اختار صورة');
  if (f.isEmpty) return null;
  return File(f.first.path).readAsBytes();
}

Future<void> _table(BuildContext context) async {
  final img = await _pickImage(context);
  if (img == null || !context.mounted) return;
  final rows = await runWithProgress(context, 'يقرا الجدول...', () => extractTableFromImage(GroqClient(), img));
  if (rows == null || !context.mounted) return;
  await _confirmAndSave(context, rows, 'جدول من صورة', '');
}

Future<void> _copy(BuildContext context) async {
  final img = await _pickImage(context);
  if (img == null || !context.mounted) return;
  final r = await runWithProgress(context, 'يفهم الشكل...', () => replicateFromImage(GroqClient(), img));
  if (r == null || !context.mounted) return;
  await _confirmAndSave(context, r.rows, r.title.isEmpty ? 'نموذج' : r.title, r.title);
}

Future<void> _confirmAndSave(BuildContext context, List<List<String>> rows, String name, String title) async {
  final ok = await Navigator.push<bool>(
    context,
    MaterialPageRoute(
      builder: (ctx) => Scaffold(
        appBar: AppBar(title: const Text('راجع النتيجة')),
        body: Column(children: [
          const Padding(
            padding: EdgeInsets.all(10),
            child: Text('قارنها ويه الصورة. القراءة بالذكاء ممكن تغلط بحرف أو رقم.'),
          ),
          Expanded(child: DataTableView(rows: rows)),
        ]),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حفظ كإكسل ووورد')),
          ),
        ),
      ),
    ),
  );
  if (ok != true || !context.mounted) return;
  await deliverOutputs(context, [
    ('$name.xlsx', buildXlsx([(name, rows)])),
    ('$name.docx', buildDocx(title: title, table: rows)),
  ]);
}

Future<void> _ocr(BuildContext context) async {
  final img = await _pickImage(context);
  if (img == null || !context.mounted) return;
  final text = await runWithProgress(context, 'يقرا النص...', () => readTextFromImage(GroqClient(), img));
  if (text == null || !context.mounted) return;
  await deliverOutputs(context, [
    ('نص من صورة.txt', Uint8List.fromList(utf8.encode(text))),
    ('نص من صورة.docx', buildDocx(paragraphs: text.split('\n'))),
  ]);
}

String _docxText(Uint8List b) => parseDocx(b).plainText;

Future<void> _translate(BuildContext context) async {
  final c = TextEditingController();
  bool? toArabic;
  final source = await showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setD) => AlertDialog(
        title: const Text('ترجمة'),
        content: SizedBox(
          width: 460,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: c, maxLines: 6, decoration: const InputDecoration(hintText: 'الصق النص هنا، أو اختار ملف')),
            const SizedBox(height: 8),
            SegmentedButton<bool?>(
              segments: const [
                ButtonSegment(value: null, label: Text('تلقائي')),
                ButtonSegment(value: true, label: Text('← عربي')),
                ButtonSegment(value: false, label: Text('← إنگليزي')),
              ],
              selected: {toArabic},
              onSelectionChanged: (s) => setD(() => toArabic = s.first),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, 'file'), child: const Text('ملف')),
          FilledButton(onPressed: () => Navigator.pop(ctx, 'text'), child: const Text('ترجم')),
        ],
      ),
    ),
  );
  if (source == null || !context.mounted) return;
  var text = c.text;
  var name = 'ترجمة';
  if (source == 'file') {
    final f = await pickStoredFiles(context, kinds: {FileKind.word, FileKind.text}, multiple: false, title: 'ملف وورد أو نص');
    if (f.isEmpty || !context.mounted) return;
    final b = await File(f.first.path).readAsBytes();
    text = f.first.kind == FileKind.word ? await compute(_docxText, b) : decodeText(b);
    name = '${baseName(f.first.name)} (مترجم)';
  }
  if (text.trim().isEmpty || !context.mounted) return;
  // نقسم النصوص الطويلة لقطع حتى ما تتجاوز حد الخدمة
  final chunks = <String>[];
  final buf = StringBuffer();
  for (final line in text.split('\n')) {
    if (buf.length + line.length > 6000) {
      chunks.add(buf.toString());
      buf.clear();
    }
    buf.writeln(line);
  }
  if (buf.isNotEmpty) chunks.add(buf.toString());
  final out = await runWithProgress(context, 'جاري الترجمة...', () async {
    final parts = <String>[];
    for (final ch in chunks) {
      parts.add(await translateText(GroqClient(), ch, toArabic: toArabic));
    }
    return parts.join('\n');
  });
  if (out == null || !context.mounted) return;
  await deliverOutputs(context, [
    ('$name.docx', buildDocx(paragraphs: out.split('\n'))),
    ('$name.txt', Uint8List.fromList(utf8.encode(out))),
  ]);
}
