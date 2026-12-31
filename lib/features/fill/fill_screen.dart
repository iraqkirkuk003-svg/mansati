import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../common/ui.dart';

import '../../core/convert/fonts.dart';
import '../../core/convert/pdf_tools.dart';
import '../../core/draw/pdf_text.dart' show PdfFontBytes;
import '../../core/file_kind.dart';
import '../../core/file_store.dart';
import '../../core/fill/mail_merge.dart';
import '../../core/output_style.dart';
import '../../core/tables/table_source.dart';
import '../../core/word/word_pdf.dart';
import '../common/output.dart';
import '../common/hint.dart';
import '../common/pick.dart';
import '../../core/ar_text.dart';

TableFile _loadIso((String, Uint8List) a) => loadTableFile(a.$1, a.$2);

/// التعبئة: قالب وورد فيه {{الاسم}} {{الرقم الإحصائي}}... + جدول بيانات = ملف لكل شخص.
class FillScreen extends StatefulWidget {
  const FillScreen({super.key, this.template});

  /// قالب جاهز (من محرر وورد).
  final StoredFile? template;
  @override
  State<FillScreen> createState() => _FillScreenState();
}

class _FillScreenState extends State<FillScreen> {
  StoredFile? _tplFile;
  Uint8List? _tpl;
  List<String> _fields = [];
  TableFile? _data;
  int _sheet = 0;
  bool _allSheets = true;
  bool _word = true, _pdf = true;

  /// عدد الملفات التي ستُنشأ (يُحسب مرة عند تغيّر القالب أو البيانات أو الورقة).
  int? _count;

  @override
  void initState() {
    super.initState();
    final t = widget.template;
    if (t != null) WidgetsBinding.instance.addPostFrameCallback((_) => _loadTemplate([t]));
  }

  Future<void> _pickTemplate() async {
    final f = await pickStoredFiles(context, kinds: {FileKind.word}, multiple: false, title: 'القالب (وورد يحتوي على {{الحقل}})');
    if (f.isEmpty || !mounted) return;
    await _loadTemplate(f);
  }

  Future<void> _loadTemplate(List<StoredFile> f) async {
    final got = await runWithProgress(context, 'جارٍ قراءة القالب...', () async {
      final b = await File(f.first.path).readAsBytes();
      return (b, await compute(docxPlaceholders, b));
    });
    if (got == null || !mounted) return;
    setState(() {
      _tplFile = f.first;
      _tpl = got.$1;
      _fields = got.$2;
      _count = null;
    });
  }

  Future<void> _pickData() async {
    final f = await pickStoredFiles(context, kinds: {FileKind.excel, FileKind.csv, FileKind.word}, multiple: false, title: 'البيانات (إكسل أو CSV أو جدول وورد)');
    if (f.isEmpty || !mounted) return;
    final t = await runWithProgress(
        context, 'جارٍ قراءة البيانات...', () async => compute(_loadIso, (f.first.name, await File(f.first.path).readAsBytes())));
    if (t == null || !mounted) return;
    if (t.sheets.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('الملف لا يحتوي على أي جدول')));
      return;
    }
    setState(() {
      _data = t;
      _count = null;
      _sheet = t.sheets.indexWhere((s) => s.frame.headerRow >= 0).clamp(0, t.sheets.length - 1);
    });
  }

  /// الأوراق المستخدمة: كل الأوراق الي بيها عناوين، أو الورقة المختارة.
  List<TableSheet> _sheets() {
    final d = _data!;
    return _allSheets ? [for (final s in d.sheets) if (s.frame.headerRow >= 0) s] : [d.sheets[_sheet]];
  }

  Future<void> _run() async {
    final tpl = _tpl!;
    // كل جدول بالورقة لحاله (الوجبة الأولى والثانية)، والصفوف الفارغة/التواقيع ما تطلع ملفات
    final records = mergeRecords(_sheets(), _fields);
    if (records.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('لم يُعثر على صفوف بيانات للحقول')));
      return;
    }
    final rows = records;
    final out = await runTask(context, 'جارٍ تعبئة ${counted(rows.length, 'ملف', gen: true)}', (task) async {
      final files = <(String, Uint8List)>[];
      final pdfPaths = <String>[];
      final tmp = Directory.systemTemp.createTempSync('fill');
      try {
      final fonts = _pdf ? await loadDrawFonts() : null;
      // التعبئة (والتحويل لـPDF) بخيط منفصل، كل مرة دفعة: الشاشة والعداد يبقون يتحركون، والإلغاء يشتغل
      const chunk = 20;
      for (var start = 0; start < rows.length; start += chunk) {
        task.check();
        final end = start + chunk < rows.length ? start + chunk : rows.length;
        task.update(start, rows.length, 'ملف ${start + 1} من ${rows.length}');
        final done = await compute(fillChunk, (tpl, [for (var i = start; i < end; i++) rows[i].values], fonts, OutputStyle.arabicDigits));
        for (var k = 0; k < done.length; k++) {
          final i = start + k;
          final rec = rows[i];
          // رقم السجل أول الاسم: الملفات تترتب، وما يتكرر اسم ملف لو تشابهت الأسماء
          final label = '${i + 1} - ${rec.label.isEmpty ? 'سجل' : rec.label}';
          final safe = label.replaceAll(RegExp(r'[\\/:*?"<>|]'), ' ');
          if (_word) files.add(('${baseName(_tplFile!.name)} - $safe.docx', done[k].$1));
          if (done[k].$2 case final pdf?) {
            final p = '${tmp.path}${Platform.pathSeparator}$i.pdf';
            await File(p).writeAsBytes(pdf);
            pdfPaths.add(p);
          }
        }
      }
      if (pdfPaths.isNotEmpty) {
        task.fraction(1, 'جارٍ دمج ملفات PDF...');
        files.add(('${baseName(_tplFile!.name)} - الكل (${rows.length}).pdf', await mergePdfs(pdfPaths)));
      }
      return files;
      } finally {
        // ملفات PDF المؤقتة فيها بيانات الناس: لا تبقى على الجهاز، حتى لو أُلغيت العملية
        try {
          await tmp.delete(recursive: true);
        } catch (_) {}
      }
    });
    if (out != null && mounted) await deliverOutputs(context, out, title: 'اكتملت التعبئة ✅');
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final fr = data?.sheets[_sheet].frame;
    return Scaffold(
      appBar: AppBar(title: const Text('التعبئة')),
      body: WideSplit(
        side: [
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
          if (data != null && data.sheets.where((s) => s.frame.headerRow >= 0).length > 1)
            CheckboxListTile(
              key: const Key('fill_all_sheets'),
              value: _allSheets,
              onChanged: (v) => setState(() {
                _allSheets = v ?? true;
                _count = null;
              }),
              title: Text('كل الأوراق (${data.sheets.where((s) => s.frame.headerRow >= 0).length})'),
              subtitle: const Text('أزل العلامة لاختيار ورقة واحدة'),
            ),
          if (data != null && data.sheets.length > 1 && !_allSheets)
            DropdownButton<int>(
              value: _sheet,
              isExpanded: true,
              items: [for (var i = 0; i < data.sheets.length; i++) DropdownMenuItem(value: i, child: Text(data.sheets[i].name))],
              onChanged: (v) => setState(() {
                _sheet = v ?? 0;
                _count = null;
              }),
            ),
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
        main: [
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
          if (data != null && _fields.isNotEmpty && (fr?.headerRow ?? -1) >= 0)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text('سيُنشأ ${counted(_count ??= mergeRecords(_sheets(), _fields).length, 'ملف')} (كل جدول على حدة، ولا تُحتسب الصفوف الفارغة)',
                  key: const Key('fill_count'), style: const TextStyle(fontWeight: FontWeight.w700)),
            ),
          if (fr != null && fr.headerRow < 0)
            const Text('⚠️ لم نجد صف عناوين في البيانات'),
        ],
        empty: const EmptyPanel(
          icon: Icons.dynamic_feed_rounded,
          title: 'تعبئة قالب وورد من جدول',
          subtitle: 'ملف وورد لكل صف في الجدول، أو PDF واحد فيه كل الصفوف للطباعة.',
          cards: [
            InfoTile(icon: Icons.description_rounded, title: '١. القالب', text: 'اكتب في الوورد مكان كل معلومة اسم عمودها بين قوسين: {{الاسم}}'),
            InfoTile(icon: Icons.grid_on_rounded, title: '٢. البيانات', text: 'إكسل أو CSV بصف عناوين، وكل الأوراق أو ورقة واحدة'),
            InfoTile(icon: Icons.task_alt_rounded, title: '٣. املأ', text: 'تعرض ربط كل حقل بعموده وعدد الملفات قبل التعبئة'),
          ],
        ),
      ),
    );
  }
}

/// دفعة سجلات: كل سجل وورد معبّى (و PDF منه إذا انطلبت الخطوط). تشتغل بخيط منفصل.
Future<List<(Uint8List, Uint8List?)>> fillChunk((Uint8List, List<Map<String, String>>, PdfFontBytes?, bool) a) async {
  final fonts = a.$3;
  return [
    for (final v in a.$2)
      if (fillDocx(a.$1, v) case final filled) (filled, fonts == null ? null : (await wordToPdf((bytes: filled, fonts: fonts, arabicDigits: a.$4))).pdf),
  ];
}
