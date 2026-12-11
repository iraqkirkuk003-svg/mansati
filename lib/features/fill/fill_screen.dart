import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/convert/fonts.dart';
import '../../core/convert/pdf_builder.dart';
import '../../core/convert/pdf_tools.dart';
import '../../core/file_kind.dart';
import '../../core/file_store.dart';
import '../../core/fill/mail_merge.dart';
import '../../core/ooxml/docx_parser.dart';
import '../../core/tables/table_source.dart';
import '../common/output.dart';
import '../common/hint.dart';
import '../common/pick.dart';

TableFile _loadIso((String, Uint8List) a) => loadTableFile(a.$1, a.$2);

/// التعبئة: قالب وورد فيه {{الاسم}} {{الرقم الإحصائي}}... + جدول بيانات = ملف لكل شخص.
class FillScreen extends StatefulWidget {
  const FillScreen({super.key});
  @override
  State<FillScreen> createState() => _FillScreenState();
}

class _FillScreenState extends State<FillScreen> {
  StoredFile? _tplFile;
  Uint8List? _tpl;
  List<String> _fields = [];
  TableFile? _data;
  int _sheet = 0;
  bool _word = true, _pdf = true;

  Future<void> _pickTemplate() async {
    final f = await pickStoredFiles(context, kinds: {FileKind.word}, multiple: false, title: 'القالب (وورد يحتوي على {{الحقل}})');
    if (f.isEmpty) return;
    final b = await File(f.first.path).readAsBytes();
    setState(() {
      _tplFile = f.first;
      _tpl = b;
      _fields = docxPlaceholders(b);
    });
  }

  Future<void> _pickData() async {
    final f = await pickStoredFiles(context, kinds: {FileKind.excel, FileKind.csv, FileKind.word}, multiple: false, title: 'البيانات (إكسل أو CSV أو جدول وورد)');
    if (f.isEmpty) return;
    final t = await compute(_loadIso, (f.first.name, await File(f.first.path).readAsBytes()));
    setState(() {
      _data = t;
      _sheet = t.sheets.indexWhere((s) => s.frame.headerRow >= 0).clamp(0, t.sheets.length - 1);
    });
  }

  Future<void> _run() async {
    final tpl = _tpl!, data = _data!;
    final s = data.sheets[_sheet];
    final fr = s.frame;
    final map = {for (final f in _fields) f: matchColumn(f, fr.headers)};
    final nameCol = fr.col('name');
    final rows = [
      for (var r = fr.headerRow + 1; r < s.rows.length; r++)
        if (s.rows[r].any((c) => c.trim().isNotEmpty)) s.rows[r],
    ];
    final out = await runTask(context, 'جارٍ تعبئة ${rows.length} ملف', (task) async {
      final files = <(String, Uint8List)>[];
      final pdfPaths = <String>[];
      final tmp = Directory.systemTemp.createTempSync('fill');
      final fonts = _pdf ? await loadPdfFonts() : null;
      for (var i = 0; i < rows.length; i++) {
        task.check();
        task.update(i, rows.length, 'ملف ${i + 1} من ${rows.length}');
        final row = rows[i];
        final values = {
          for (final e in map.entries) e.key: e.value >= 0 && e.value < row.length ? row[e.value] : '',
        };
        final filled = fillDocx(tpl, values);
        final label = nameCol >= 0 && row[nameCol].trim().isNotEmpty ? row[nameCol].trim() : '${i + 1}';
        final safe = label.replaceAll(RegExp(r'[\\/:*?"<>|]'), ' ');
        if (_word) files.add(('${baseName(_tplFile!.name)} - $safe.docx', filled));
        if (fonts != null) {
          final pdf = await docxToPdf(parseDocx(filled), fonts);
          final p = '${tmp.path}${Platform.pathSeparator}$i.pdf';
          await File(p).writeAsBytes(pdf);
          pdfPaths.add(p);
        }
      }
      if (pdfPaths.isNotEmpty) {
        task.fraction(1, 'جارٍ دمج ملفات PDF...');
        files.add(('${baseName(_tplFile!.name)} - الكل (${rows.length}).pdf', await mergePdfs(pdfPaths)));
      }
      return files;
    });
    if (out != null && mounted) await deliverOutputs(context, out, title: 'اكتملت التعبئة ✅');
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final fr = data?.sheets[_sheet].frame;
    return Scaffold(
      appBar: AppBar(title: const Text('التعبئة')),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          const Text('١. أنشئ قالب وورد واكتب مكان كل معلومة اسم عمودها بين قوسين: {{الاسم}}  {{الرقم الإحصائي}}  {{الرتبة}}',
              style: TextStyle(height: 1.7)),
          const SizedBox(height: 8),
          FilledButton.tonalIcon(
            icon: const Icon(Icons.description_rounded),
            label: Text(_tplFile == null ? 'اختر القالب' : _tplFile!.name),
            onPressed: _pickTemplate,
          ),
          if (_tpl != null)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(_fields.isEmpty ? '⚠️ لم نجد أي {{حقل}} في القالب' : 'الحقول: ${_fields.join('، ')}'),
            ),
          const SizedBox(height: 8),
          FilledButton.tonalIcon(
            icon: const Icon(Icons.grid_on_rounded),
            label: Text(data == null ? '٢. اختر ملف البيانات' : data.name),
            onPressed: _pickData,
          ),
          if (data != null && data.sheets.length > 1)
            DropdownButton<int>(
              value: _sheet,
              isExpanded: true,
              items: [for (var i = 0; i < data.sheets.length; i++) DropdownMenuItem(value: i, child: Text(data.sheets[i].name))],
              onChanged: (v) => setState(() => _sheet = v ?? 0),
            ),
          if (fr != null && _fields.isNotEmpty)
            Card(
              child: Column(children: [
                for (final f in _fields)
                  ListTile(
                    dense: true,
                    title: Text('{{$f}}'),
                    trailing: Text(
                      matchColumn(f, fr.headers) >= 0 ? '← ${fr.headers[matchColumn(f, fr.headers)]}' : '⚠️ لم أجد عمود',
                      style: TextStyle(color: matchColumn(f, fr.headers) >= 0 ? null : Theme.of(context).colorScheme.error),
                    ),
                  ),
              ]),
            ),
          if (fr != null && fr.headerRow < 0)
            const Text('⚠️ لم نجد صف عناوين في البيانات'),
          CheckboxListTile(value: _word, onChanged: (v) => setState(() => _word = v ?? true), title: const Text('ملف وورد لكل صف')),
          CheckboxListTile(value: _pdf, onChanged: (v) => setState(() => _pdf = v ?? true), title: const Text('PDF واحد بكل الصفوف (للطباعة)')),
          BlockedReason(_tpl == null
              ? 'اختر قالب الوورد أولاً (الخطوة ١)'
              : _fields.isEmpty
                  ? 'القالب لا يحتوي على حقول مثل {{الاسم}}، اكتبها في الوورد بين قوسين مزدوجين'
                  : data == null
                      ? 'اختر ملف البيانات (الخطوة ٢)'
                      : (fr?.headerRow ?? -1) < 0
                          ? 'ملف البيانات لا يحتوي على صف عناوين'
                          : (!_word && !_pdf)
                              ? 'أشّر على وورد أو PDF أو كليهما'
                              : null),
          FilledButton.icon(
            icon: const Icon(Icons.dynamic_feed_rounded),
            label: const Text('املأ'),
            onPressed: (_tpl == null || data == null || _fields.isEmpty || (fr?.headerRow ?? -1) < 0 || (!_word && !_pdf)) ? null : _run,
          ),
        ],
      ),
    );
  }
}
