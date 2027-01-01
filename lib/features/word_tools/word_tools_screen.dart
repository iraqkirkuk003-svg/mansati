import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;

import '../../app_state.dart';
import '../../core/ai/groq_client.dart';
import '../../core/ai/summarize.dart';
import '../../core/archive/archive_text.dart' show showNumber;
import '../../core/convert/full_ocr.dart';
import '../../core/file_kind.dart';
import '../../core/file_store.dart';
import '../../core/word/word_ai.dart';
import '../../core/word/word_compare.dart';
import '../../core/word/word_compose.dart';
import '../../core/word/word_tools.dart';
import '../../core/tables/docx_builder.dart' show buildDocx;
import '../ai/ai_screen.dart';
import '../archive/archive_ctx.dart' show localOcrEngine;
import '../common/output.dart';
import '../common/pick.dart';
import '../common/tools_page.dart';
import '../print/print_options_screen.dart' show printFile;
import '../word_editor/word_editor_screen.dart' show openWordEditor;
import '../converter/converter_screen.dart';
import 'word_compose_screen.dart';
import '../../core/ar_text.dart';

/// قسم وورد: إنشاء، تحويل، تعديل وتنسيق، صفحات، مراجعة بالذكاء، ومقارنة.

class WordTool {
  const WordTool(this.id, this.icon, this.title, this.help, this.run, {this.batch = false});
  final String id;
  final IconData icon;
  final String title, help;
  final Future<void> Function(BuildContext) run;
  final bool batch;
}

Future<void> _push(BuildContext c, Widget w) => Navigator.push(c, MaterialPageRoute(builder: (_) => w));

final wordToolGroups = <(String, List<WordTool>)>[
  ('محرر وورد', [
    WordTool('blank', Icons.note_add_rounded, 'مستند جديد', 'صفحة فارغة بالتبويبات الكاملة: ملف، الصفحة الرئيسية، إدراج، تصميم، تخطيط، مراجع، مراسلات، مراجعة، وعرض.', (c) => openWordEditor(c)),
    WordTool('edit', Icons.edit_note_rounded, 'فتح مستند للتحرير', 'يفتح ملف وورد عندك في المحرر الكامل بكل تبويباته وأوامره.', (c) async {
      final f = await _pickWord(c, multiple: false, title: 'اختر المستند للتحرير');
      if (f.isNotEmpty && c.mounted) await openWordEditor(c, file: f.first);
    }),
    WordTool('new', Icons.dashboard_customize_rounded, 'مستند سريع من قطع جاهزة', 'للكتابة السريعة: تضيف عنواناً وفقرة وجدولاً وصورة قطعة قطعة، ثم معاينة وحفظ.', (c) => _push(c, const WordComposeScreen())),
  ]),
  ('التحويل', [
    WordTool('from_pdf', Icons.picture_as_pdf_rounded, 'PDF إلى وورد قابل للتعديل', 'بالشكل نفسه: فقرات وعناوين وجداول وصور.', (c) => _push(c, const ConverterScreen())),
    WordTool('ocr', Icons.document_scanner_rounded, 'الصور إلى وورد (OCR)', 'يقرأ الكتابة العربية من الصور بدون إنترنت، كل صورة صفحة.', _imagesToWord, batch: true),
    WordTool('convert', Icons.transform_rounded, 'النص إلى وورد ووورد إلى PDF', 'تحويل ملفات النص إلى وورد، والوورد إلى PDF أو إكسل أو بوربوينت.', (c) => _push(c, const ConverterScreen())),
  ]),
  ('التعديل والتنسيق', [
    WordTool('replace', Icons.find_replace_rounded, 'البحث والاستبدال', 'في كل المستند ورؤوسه وتذييلاته، مع بقاء تنسيق الكلمات.', _findReplace, batch: true),
    WordTool('format', Icons.format_size_rounded, 'الخط والحجم واللون والفقرات', 'نوع الخط وحجمه ولونه، تباعد الأسطر، المحاذاة، وتنسيق العناوين.', _format, batch: true),
    WordTool('page', Icons.crop_portrait_rounded, 'الهوامش واتجاه الصفحة', 'الهوامش بالسنتيمتر، عمودي أو أفقي، وحجم الورق.', _pageSetup, batch: true),
    WordTool('header', Icons.format_list_numbered_rounded, 'ترقيم الصفحات والرأس والتذييل', 'رقم الصفحة وعددها والتاريخ ونص ثابت أعلى الصفحات وأسفلها.', _headerFooter, batch: true),
    WordTool('insert', Icons.add_box_rounded, 'إضافة جداول وصور وأشكال', 'يضيف إلى نهاية مستند موجود: جداول، صوراً، خطوطاً فاصلة، ومربعات ملاحظات.', _insertInto),
  ]),
  ('الملفات والصفحات', [
    WordTool('merge', Icons.merge_rounded, 'دمج ملفات وورد', 'عدة مستندات في ملف واحد بالترتيب، مع صورها وقوائمها.', _merge),
    WordTool('split', Icons.call_split_rounded, 'تقسيم ملف وورد', 'كل صفحة أو كل عدد من الصفحات أو كل عنوان رئيسي في ملف.', _split),
    WordTool('pages', Icons.filter_none_rounded, 'استخراج صفحات محددة', 'ملف جديد فيه الصفحات التي تختارها فقط، بتنسيقها.', _extractPages),
    WordTool('print', Icons.print_rounded, 'طباعة المستند', 'الصفحة الحالية أو الكل أو صفحات تختارها، مع حجم الورق والهوامش والألوان والنسخ.', (c) async {
      final f = await _pickWord(c, multiple: false, title: 'اختر المستند للطباعة');
      if (f.isNotEmpty && c.mounted) await printFile(c, f.first);
    }),
    WordTool('compress', Icons.compress_rounded, 'ضغط الصور داخل المستند', 'يصغّر الصور الكبيرة ويعيد ضغطها، فيصغر حجم الملف.', _compress, batch: true),
  ]),
  ('المراجعة والذكاء', [
    WordTool('proof', Icons.spellcheck_rounded, 'التدقيق الإملائي والنحوي', 'يقترح التصحيحات فتراجعها وتختار ما تطبّقه (يحتاج إنترنت).', _proofread),
    WordTool('translate', Icons.translate_rounded, 'ترجمة المستند', 'عربي ↔ إنجليزي مع الحفاظ على التنسيق (يحتاج إنترنت).', (c) => _push(c, const AiScreen(tools: ['translate'], title: 'ترجمة الملفات'))),
    WordTool('summary', Icons.summarize_rounded, 'تلخيص المستند', 'ملخص قصير أو متوسط أو مفصّل بالذكاء الاصطناعي (يحتاج إنترنت).', _summarize),
    WordTool('compare', Icons.compare_rounded, 'مقارنة مستندين', 'الفقرات المضافة والمحذوفة والمعدّلة، والكلمات التي تغيرت، مع تقرير ملوّن.', _compare),
  ]),
];

class WordToolsScreen extends StatelessWidget {
  const WordToolsScreen({super.key});

  @override
  Widget build(BuildContext context) => ToolsPage(
        section: 'وورد',
        title: 'أدوات وورد',
        filesTitle: 'آخر ملفات وورد',
        kinds: const {FileKind.word},
        sets: [
          for (final (name, tools) in wordToolGroups)
            ToolSet(name, [
              for (final t in tools)
                ToolItem(key: Key('wordtool_${t.id}'), icon: t.icon, title: t.title, help: t.help, batch: t.batch, online: onlineTools.contains(t.id), onTap: (c) => t.run(c)),
            ]),
        ],
      );
}

// ---------------- أدوات مشتركة ----------------

// العمل الثقيل بعامل منفصل. دوال عامة (مو داخل الشاشات) حتى لا يُنقل معها شيء من الواجهة.
Future<Uint8List> _run1(Uint8List Function(Uint8List) op, Uint8List b) => Isolate.run(() => op(b));
Future<img.Image?> _decodeIso(Uint8List b) => Isolate.run(() => img.decodeImage(b));
Future<(Uint8List, int)> _replaceIso(Uint8List b, String f, String r, bool mc, bool ww) => Isolate.run(() => docxFindReplace(b, f, r, matchCase: mc, wholeWord: ww));
Future<Uint8List> _mergeIso(List<Uint8List> files) => Isolate.run(() => docxMerge(files));
Future<List<Uint8List>> _splitIso(Uint8List b, PageMode m, int every) => Isolate.run(() => docxSplit(b, m, every: every));
Future<Uint8List> _pickIso(Uint8List b, List<int> pages, PageMode m) => Isolate.run(() => docxPickPages(b, pages, m));
Future<CompressReport> _compressIso(Uint8List b, int side, int q) => Isolate.run(() => docxCompressImages(b, maxSide: side, quality: q));
Future<CompareResult> _compareIso(Uint8List a, Uint8List b) => Isolate.run(() => compareParagraphs(docxParaTexts(a), docxParaTexts(b)));

void _snack(BuildContext context, String t) => messengerOf(context)?.showSnackBar(SnackBar(content: Text(t)));

Future<List<StoredFile>> _pickWord(BuildContext context, {bool multiple = true, String? title}) =>
    pickStoredFiles(context, kinds: {FileKind.word}, multiple: multiple, title: title ?? (multiple ? 'اختر ملف وورد أو أكثر' : 'اختر ملف وورد'));

/// يطبّق [op] على كل ملف (في عامل منفصل) ويحفظ النواتج.
Future<void> _each(BuildContext context, List<StoredFile> files, String title, String suffix, Uint8List Function(Uint8List) op,
    {List<String> changes = const []}) async {
  final out = await runTask<List<(String, Uint8List)>>(context, 'جارٍ تنفيذ «$title»…', (task) async {
    final res = <(String, Uint8List)>[];
    for (var i = 0; i < files.length; i++) {
      task.check();
      final f = files[i];
      task.update(i, files.length, prettyName(f.name));
      final b = await File(f.path).readAsBytes();
      res.add(('${baseName(f.name)} ($suffix).docx', await _run1(op, b)));
    }
    task.update(files.length, files.length);
    return res;
  });
  if (out == null || !context.mounted) return;
  await deliverOutputs(context, out, op: title, changes: ['${counted(files.length, 'ملف')}', ...changes]);
}

Widget _sheet(BuildContext context, String title, List<Widget> body, {required VoidCallback? onGo, String go = 'تطبيق', String? error}) {
  final cs = Theme.of(context).colorScheme;
  return SafeArea(
    child: Padding(
      padding: EdgeInsets.fromLTRB(18, 0, 18, 18 + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(title, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 12),
          ...body,
          if (error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(error, style: TextStyle(color: cs.error))),
          const SizedBox(height: 14),
          Row(children: [
            Expanded(child: OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء'))),
            const SizedBox(width: 10),
            Expanded(flex: 2, child: FilledButton.icon(key: const Key('wordtool_go'), onPressed: onGo, icon: const Icon(Icons.check_rounded), label: Text(go))),
          ]),
        ]),
      ),
    ),
  );
}

Widget _note(BuildContext context, String s) =>
    Padding(padding: const EdgeInsets.only(top: 6), child: Text(s, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 12.5, height: 1.5)));

double? _num(String s) => double.tryParse(s.trim().replaceAll(',', '.').replaceAllMapped(RegExp('[٠-٩]'), (m) => '${m[0]!.codeUnitAt(0) - 0x660}').replaceAll('٫', '.'));

// ---------------- الصور إلى وورد ----------------

Future<void> _imagesToWord(BuildContext context) async {
  final files = await pickStoredFiles(context, kinds: {FileKind.image}, title: 'اختر الصور (كل صورة صفحة)');
  if (files.isEmpty || !context.mounted) return;
  final engine = await localOcrEngine();
  if (!context.mounted) return;
  if (engine == null) {
    if (!(AppScope.maybeRead(context)?.shows('ai') ?? true)) return _snack(context, 'قارئ العربي غير متوفر على هذا الجهاز');
    _snack(context, 'قارئ العربي غير متوفر على هذا الجهاز. استخدم «الصورة إلى نص» بالذكاء الاصطناعي.');
    return _push(context, const AiScreen(tools: ['ocr'], title: 'الصورة إلى نص'));
  }
  final pages = await runTask<List<String>>(context, 'جارٍ قراءة الصور…', (task) async {
    final out = <String>[];
    for (var i = 0; i < files.length; i++) {
      task.check();
      task.update(i, files.length, prettyName(files[i].name));
      final b = await File(files[i].path).readAsBytes();
      final im = await _decodeIso(b);
      if (im == null) {
        out.add('');
        continue;
      }
      out.add(await readWholePage(engine, img.bakeOrientation(im)));
    }
    return out;
  });
  if (pages == null || !context.mounted) return;
  if (pages.every((p) => p.isEmpty)) return _snack(context, 'لم يُعثر على كتابة مقروءة في الصور');
  final blocks = <WBlock>[
    for (var i = 0; i < pages.length; i++) ...[
      // ignore: prefer_const_constructors
      if (i > 0) WPageBreak(),
      for (final line in pages[i].split('\n')) WPara(line),
    ],
  ];
  final name = files.length == 1 ? baseName(files.first.name) : 'صور (${files.length})';
  await deliverOutputs(context, [('$name - نص.docx', buildComposedDocx(WDocSpec(blocks: blocks)))], op: 'الصور إلى وورد', changes: ['${counted(files.length, 'صورة')}']);
}

// ---------------- البحث والاستبدال ----------------

Future<void> _findReplace(BuildContext context) async {
  final files = await _pickWord(context);
  if (files.isEmpty || !context.mounted) return;
  final first = await File(files.first.path).readAsBytes();
  if (!context.mounted) return;
  final r = await showModalBottomSheet<(String, String, bool, bool)>(context: context, isScrollControlled: true, builder: (_) => _ReplaceSheet(sample: first, files: files.length));
  if (r == null || !context.mounted) return;
  final (find, repl, matchCase, whole) = r;
  var total = 0;
  final out = await runTask<List<(String, Uint8List)>>(context, 'جارٍ الاستبدال…', (task) async {
    final res = <(String, Uint8List)>[];
    for (var i = 0; i < files.length; i++) {
      task.check();
      task.update(i, files.length, prettyName(files[i].name));
      final b = await File(files[i].path).readAsBytes();
      final (bytes, n) = await _replaceIso(b, find, repl, matchCase, whole);
      if (n > 0) res.add(('${editedName(files[i].name)}.docx', bytes));
      total += n;
    }
    return res;
  });
  if (out == null || !context.mounted) return;
  if (out.isEmpty) return _snack(context, 'لم يُعثر على «$find» في الملفات');
  await deliverOutputs(context, out, op: 'البحث والاستبدال', changes: ['«$find» ← «$repl»', '${showNumber('$total')} مرة']);
}

class _ReplaceSheet extends StatefulWidget {
  const _ReplaceSheet({required this.sample, required this.files});
  final Uint8List sample;
  final int files;
  @override
  State<_ReplaceSheet> createState() => _ReplaceSheetState();
}

class _ReplaceSheetState extends State<_ReplaceSheet> {
  final _find = TextEditingController(), _repl = TextEditingController();
  bool _case = true, _whole = false;
  int? _count;
  String? _err;

  @override
  void dispose() {
    _find.dispose();
    _repl.dispose();
    super.dispose();
  }

  void _recount() {
    final f = _find.text;
    setState(() => _count = f.isEmpty ? null : docxCount(widget.sample, f, matchCase: _case, wholeWord: _whole));
  }

  @override
  Widget build(BuildContext context) => _sheet(
        context,
        'البحث والاستبدال',
        [
          TextField(key: const Key('rep_find'), controller: _find, autofocus: true, onChanged: (_) => _recount(), decoration: const InputDecoration(labelText: 'ابحث عن')),
          const SizedBox(height: 8),
          TextField(key: const Key('rep_with'), controller: _repl, decoration: const InputDecoration(labelText: 'استبدل بـ', hintText: 'فارغ = حذف النص')),
          SwitchListTile(contentPadding: EdgeInsets.zero, value: _whole, onChanged: (v) {
            _whole = v;
            _recount();
          }, title: const Text('كلمة كاملة فقط')),
          SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _case,
              onChanged: (v) {
                _case = v;
                _recount();
              },
              title: const Text('مطابقة الأحرف الكبيرة والصغيرة'),
              subtitle: const Text('للإنجليزية')),
          if (_count != null)
            Text(widget.files > 1 ? 'في الملف الأول: ${showNumber('$_count')} مرة' : 'موجود ${showNumber('$_count')} مرة', key: const Key('rep_count')),
        ],
        error: _err,
        onGo: () {
          if (_find.text.isEmpty) return setState(() => _err = 'اكتب النص المراد البحث عنه');
          Navigator.pop(context, (_find.text, _repl.text, _case, _whole));
        },
        go: 'استبدال',
      );
}

// ---------------- التنسيق ----------------

Future<void> _format(BuildContext context) async {
  final files = await _pickWord(context);
  if (files.isEmpty || !context.mounted) return;
  final f = await showModalBottomSheet<DocxFormat>(context: context, isScrollControlled: true, builder: (_) => const _FormatSheet());
  if (f == null || !context.mounted) return;
  await _each(context, files, 'تنسيق المستند', 'منسّق', (b) => docxApplyFormat(b, f));
}

class _FormatSheet extends StatefulWidget {
  const _FormatSheet();
  @override
  State<_FormatSheet> createState() => _FormatSheetState();
}

class _FormatSheetState extends State<_FormatSheet> {
  String? _font;
  double? _size, _line, _hSize;
  int? _color, _hColor;
  bool? _hBold;
  ParaAlign _align = ParaAlign.keep;
  String? _err;

  Widget _label(String t) => Padding(padding: const EdgeInsets.only(top: 10, bottom: 6), child: Text(t, style: const TextStyle(fontWeight: FontWeight.w700)));

  Wrap _chips<T>(List<(T, String)> items, T value, ValueChanged<T> on, String key) => Wrap(spacing: 8, runSpacing: 8, children: [
        for (final (v, l) in items) ChoiceChip(key: Key('${key}_$l'), label: Text(l), selected: value == v, onSelected: (_) => setState(() => on(v))),
      ]);

  @override
  Widget build(BuildContext context) => _sheet(
        context,
        'تنسيق المستند كله',
        [
          _note(context, 'ما تتركه «بدون تغيير» يبقى كما هو في الملف.'),
          _label('نوع الخط'),
          _chips<String?>([(null, 'بدون تغيير'), for (final f in fontChoices) (f, f)], _font, (v) => _font = v, 'fmt_font'),
          _label('حجم النص'),
          _chips<double?>([(null, 'بدون تغيير'), for (final s in [11.0, 12.0, 13.0, 14.0, 16.0]) (s, '${s.round()}')], _size, (v) => _size = v, 'fmt_size'),
          _label('لون النص'),
          _chips<int?>([(null, 'بدون تغيير'), (0xFF000000, 'أسود'), (0xFF1F3864, 'كحلي'), (0xFF444444, 'رمادي غامق')], _color, (v) => _color = v, 'fmt_color'),
          _label('تباعد الأسطر'),
          _chips<double?>([(null, 'بدون تغيير'), (1.0, 'مفرد'), (1.15, '1.15'), (1.5, '1.5'), (2.0, 'مزدوج')], _line, (v) => _line = v, 'fmt_line'),
          _label('محاذاة الفقرات'),
          _chips<ParaAlign>([(ParaAlign.keep, 'بدون تغيير'), (ParaAlign.start, 'بداية السطر'), (ParaAlign.center, 'الوسط'), (ParaAlign.justify, 'ضبط')], _align, (v) => _align = v, 'fmt_align'),
          _label('العناوين'),
          _chips<double?>([(null, 'الحجم بدون تغيير'), for (final s in [14.0, 16.0, 18.0, 20.0]) (s, '${s.round()}')], _hSize, (v) => _hSize = v, 'fmt_hsize'),
          const SizedBox(height: 6),
          _chips<int?>([(null, 'اللون بدون تغيير'), (0xFF1F3864, 'كحلي'), (0xFF000000, 'أسود'), (0xFFC00000, 'أحمر غامق')], _hColor, (v) => _hColor = v, 'fmt_hcolor'),
          const SizedBox(height: 6),
          _chips<bool?>([(null, 'السماكة بدون تغيير'), (true, 'غامق'), (false, 'عادي')], _hBold, (v) => _hBold = v, 'fmt_hbold'),
        ],
        error: _err,
        onGo: () {
          final f = DocxFormat(font: _font, sizePt: _size, color: _color, lineSpacing: _line, align: _align, headingSizePt: _hSize, headingColor: _hColor, headingBold: _hBold);
          if (f.isEmpty) return setState(() => _err = 'اختر تغييراً واحداً على الأقل');
          Navigator.pop(context, f);
        },
      );
}

// ---------------- الهوامش والاتجاه ----------------

Future<void> _pageSetup(BuildContext context) async {
  final files = await _pickWord(context);
  if (files.isEmpty || !context.mounted) return;
  final r = await showModalBottomSheet<((double, double, double, double)?, bool?, Paper)>(context: context, isScrollControlled: true, builder: (_) => const _PageSheet());
  if (r == null || !context.mounted) return;
  final (m, land, paper) = r;
  await _each(context, files, 'الهوامش واتجاه الصفحة', 'إعداد الصفحة', (b) => docxPageSetup(b, margins: m, landscape: land, paper: paper));
}

class _PageSheet extends StatefulWidget {
  const _PageSheet();
  @override
  State<_PageSheet> createState() => _PageSheetState();
}

class _PageSheetState extends State<_PageSheet> {
  bool? _land;
  Paper _paper = Paper.keep;
  bool _margins = true;
  final _c = [for (var i = 0; i < 4; i++) TextEditingController(text: '2.5')];
  String? _err;

  @override
  void dispose() {
    for (final c in _c) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _sheet(
        context,
        'الهوامش واتجاه الصفحة',
        [
          const Text('الاتجاه:', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Wrap(spacing: 8, children: [
            for (final (v, l) in const [(null, 'بدون تغيير'), (false, 'عمودي'), (true, 'أفقي')])
              ChoiceChip(key: Key('page_orient_$l'), label: Text(l), selected: _land == v, onSelected: (_) => setState(() => _land = v)),
          ]),
          const SizedBox(height: 10),
          const Text('حجم الورق:', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Wrap(spacing: 8, children: [
            for (final (v, l) in const [(Paper.keep, 'بدون تغيير'), (Paper.a4, 'A4'), (Paper.a5, 'A5'), (Paper.letter, 'Letter'), (Paper.legal, 'Legal')])
              ChoiceChip(label: Text(l), selected: _paper == v, onSelected: (_) => setState(() => _paper = v)),
          ]),
          SwitchListTile(contentPadding: EdgeInsets.zero, value: _margins, onChanged: (v) => setState(() => _margins = v), title: const Text('تغيير الهوامش (سم)')),
          if (_margins)
            Row(children: [
              for (final (i, l) in const [(0, 'أعلى'), (1, 'يمين'), (2, 'أسفل'), (3, 'يسار')])
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: TextField(key: Key('page_m$i'), controller: _c[i], keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: l)),
                  ),
                ),
            ]),
        ],
        error: _err,
        onGo: () {
          (double, double, double, double)? m;
          if (_margins) {
            final v = [for (final c in _c) _num(c.text)];
            if (v.any((x) => x == null || x < 0 || x > 10)) return setState(() => _err = 'اكتب الهوامش بالسنتيمتر بين 0 و10');
            m = (v[0]!, v[1]!, v[2]!, v[3]!);
          }
          if (m == null && _land == null && _paper == Paper.keep) return setState(() => _err = 'اختر تغييراً واحداً على الأقل');
          Navigator.pop(context, (m, _land, _paper));
        },
      );
}

// ---------------- الرأس والتذييل ----------------

Future<void> _headerFooter(BuildContext context) async {
  final files = await _pickWord(context);
  if (files.isEmpty || !context.mounted) return;
  final s = await showModalBottomSheet<DocxHeaderFooter>(context: context, isScrollControlled: true, builder: (_) => const _HeaderSheet());
  if (s == null || !context.mounted) return;
  await _each(context, files, 'الرأس والتذييل وترقيم الصفحات', 'مرقّم', (b) => docxHeaderFooter(b, s));
}

class _HeaderSheet extends StatefulWidget {
  const _HeaderSheet();
  @override
  State<_HeaderSheet> createState() => _HeaderSheetState();
}

class _HeaderSheetState extends State<_HeaderSheet> {
  final _h = TextEditingController(), _f = TextEditingController(text: 'صفحة {n} من {total}');
  String _align = 'center';
  bool _skip = false;
  String? _err;

  @override
  void dispose() {
    _h.dispose();
    _f.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _sheet(
        context,
        'ترقيم الصفحات والرأس والتذييل',
        [
          TextField(key: const Key('hf_header'), controller: _h, decoration: const InputDecoration(labelText: 'الرأس (أعلى كل صفحة)')),
          const SizedBox(height: 8),
          TextField(key: const Key('hf_footer'), controller: _f, decoration: const InputDecoration(labelText: 'التذييل (أسفل كل صفحة)')),
          _note(context, 'اكتب {n} لرقم الصفحة، و{total} لعدد الصفحات، و{date} لتاريخ اليوم. أمثلة: «صفحة {n} من {total}»، «{n}».'),
          const SizedBox(height: 8),
          Wrap(spacing: 8, children: [
            for (final (v, l) in const [('center', 'في الوسط'), ('start', 'بداية السطر')])
              ChoiceChip(label: Text(l), selected: _align == v, onSelected: (_) => setState(() => _align = v)),
          ]),
          SwitchListTile(contentPadding: EdgeInsets.zero, value: _skip, onChanged: (v) => setState(() => _skip = v), title: const Text('بدون رأس وتذييل في الصفحة الأولى')),
          _note(context, 'يحل محل الرأس والتذييل الموجودين في الملف.'),
        ],
        error: _err,
        onGo: () {
          final s = DocxHeaderFooter(header: _h.text, footer: _f.text, align: _align, skipFirst: _skip);
          if (s.isEmpty) return setState(() => _err = 'اكتب نص الرأس أو التذييل');
          Navigator.pop(context, s);
        },
      );
}

// ---------------- الإضافة إلى مستند ----------------

Future<void> _insertInto(BuildContext context) async {
  final files = await _pickWord(context, multiple: false, title: 'اختر المستند الذي تضيف إليه');
  if (files.isEmpty || !context.mounted) return;
  await _push(context, WordComposeScreen(target: files.first));
}

// ---------------- الدمج والتقسيم والصفحات ----------------

Future<void> _merge(BuildContext context) async {
  final files = await _pickWord(context, title: 'اختر الملفات بالترتيب (اثنان أو أكثر)');
  if (files.isEmpty || !context.mounted) return;
  if (files.length < 2) return _snack(context, 'اختر ملفين أو أكثر للدمج');
  final ordered = await Navigator.push<List<StoredFile>>(context, MaterialPageRoute(builder: (_) => _OrderScreen(files: files)));
  if (ordered == null || !context.mounted) return;
  final out = await runTask<Uint8List>(context, 'جارٍ الدمج…', (task) async {
    final bytes = [for (final f in ordered) await File(f.path).readAsBytes()];
    return _mergeIso(bytes);
  });
  if (out == null || !context.mounted) return;
  await deliverOutputs(context, [('مدموج (${counted(ordered.length, 'ملف')}).docx', out)], op: 'دمج ملفات وورد', changes: [for (final f in ordered) prettyName(f.name)]);
}

class _OrderScreen extends StatefulWidget {
  const _OrderScreen({required this.files});
  final List<StoredFile> files;
  @override
  State<_OrderScreen> createState() => _OrderScreenState();
}

class _OrderScreenState extends State<_OrderScreen> {
  late final _f = List.of(widget.files);
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('ترتيب الملفات')),
        floatingActionButton: FloatingActionButton.extended(
          key: const Key('merge_go'),
          onPressed: () => Navigator.pop(context, _f),
          icon: const Icon(Icons.merge_rounded),
          label: Text('دمج ${counted(_f.length, 'ملف', gen: true)}'),
        ),
        body: Column(children: [
          const Padding(padding: EdgeInsets.all(12), child: Text('اسحب الملف من ☰ لتغيير ترتيبه. الملف الأول يحدد شكل الصفحات والهوامش.')),
          Expanded(
            child: ReorderableListView.builder(
              itemCount: _f.length,
              onReorder: (a, b) => setState(() {
                final x = _f.removeAt(a);
                _f.insert(b > a ? b - 1 : b, x);
              }),
              itemBuilder: (_, i) => ListTile(
                key: ObjectKey(_f[i]),
                leading: CircleAvatar(child: Text(showNumber('${i + 1}'))),
                title: Text(prettyName(_f[i].name)),
                trailing: ReorderableDragStartListener(index: i, child: const Icon(Icons.drag_handle_rounded)),
              ),
            ),
          ),
        ]),
      );
}

/// الطريقة المناسبة لحدود الصفحات، وعددها.
Future<(PageMode, int)?> _pagesInfo(BuildContext context, Uint8List b) async {
  final rendered = docxHasRenderedPages(b);
  final mode = rendered ? PageMode.rendered : PageMode.manual;
  final n = docxPageCount(b, mode);
  if (n < 2) {
    final heads = docxPageCount(b, PageMode.headings);
    if (heads >= 2) return (PageMode.headings, heads);
    _snack(context, 'لا توجد في الملف فواصل صفحات أو عناوين رئيسية يُقسم عندها');
    return null;
  }
  return (mode, n);
}

String _modeNote(PageMode m) => switch (m) {
      PageMode.rendered => 'الصفحات كما حفظها برنامج وورد آخر مرة.',
      PageMode.manual => 'الصفحات حسب فواصل الصفحات في الملف (الملف لم يُحفظ ببرنامج وورد فلا تُعرف صفحاته المرسومة).',
      PageMode.headings => 'لا توجد فواصل صفحات، فالأجزاء حسب العناوين الرئيسية.',
    };

Future<void> _split(BuildContext context) async {
  final files = await _pickWord(context, multiple: false);
  if (files.isEmpty || !context.mounted) return;
  final f = files.first;
  final b = await File(f.path).readAsBytes();
  if (!context.mounted) return;
  final info = await _pagesInfo(context, b);
  if (info == null || !context.mounted) return;
  final (mode0, n) = info;
  final ctl = TextEditingController(text: '1');
  var mode = mode0;
  final every = await showDialog<int>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setD) => AlertDialog(
        title: Text(mode == PageMode.headings ? 'تقسيم (${showNumber('$n')} جزء)' : 'تقسيم (${counted(n, 'صفحة', gen: true)})'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(_modeNote(mode), style: const TextStyle(fontSize: 12.5)),
          if (mode != PageMode.headings && docxPageCount(b, PageMode.headings) >= 2)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: false,
              onChanged: (_) => setD(() => mode = PageMode.headings),
              title: const Text('التقسيم عند العناوين الرئيسية بدلاً من ذلك'),
            ),
          TextField(key: const Key('split_every'), controller: ctl, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: mode == PageMode.headings ? 'كل كم جزء في ملف' : 'كل كم صفحة في ملف')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
          FilledButton(key: const Key('split_go'), onPressed: () => Navigator.pop(ctx, (_num(ctl.text) ?? 1).round()), child: const Text('تقسيم')),
        ],
      ),
    ),
  );
  disposeSoon(ctl);
  if (every == null || !context.mounted) return;
  final m = mode;
  final out = await runTask<List<Uint8List>>(context, 'جارٍ التقسيم…', (_) => _splitIso(b, m, every));
  if (out == null || !context.mounted) return;
  await deliverOutputs(context, [for (var i = 0; i < out.length; i++) ('${baseName(f.name)} - جزء ${i + 1}.docx', out[i])], op: 'تقسيم ملف وورد', changes: ['${counted(out.length, 'ملف')}']);
}

Future<void> _extractPages(BuildContext context) async {
  final files = await _pickWord(context, multiple: false);
  if (files.isEmpty || !context.mounted) return;
  final f = files.first;
  final b = await File(f.path).readAsBytes();
  if (!context.mounted) return;
  final info = await _pagesInfo(context, b);
  if (info == null || !context.mounted) return;
  final (mode, n) = info;
  final ctl = TextEditingController();
  final pages = await showDialog<List<int>>(
    context: context,
    builder: (ctx) {
      String? err;
      return StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text('استخراج صفحات (من ${showNumber('$n')})'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(_modeNote(mode), style: const TextStyle(fontSize: 12.5)),
            TextField(key: const Key('pages_pick'), controller: ctl, autofocus: true, decoration: InputDecoration(labelText: 'الصفحات', hintText: 'مثال: 1، 3-5', errorText: err)),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            FilledButton(
              key: const Key('pages_go'),
              onPressed: () {
                final p = parseRangesForWord(ctl.text, n);
                if (p == null) return setD(() => err = 'اكتب أرقاماً من 1 إلى ${showNumber('$n')}');
                Navigator.pop(ctx, p);
              },
              child: const Text('استخراج'),
            ),
          ],
        ),
      );
    },
  );
  disposeSoon(ctl);
  if (pages == null || !context.mounted) return;
  final out = await runTask<Uint8List>(context, 'جارٍ الاستخراج…', (_) => _pickIso(b, pages, mode));
  if (out == null || !context.mounted) return;
  await deliverOutputs(context, [('${baseName(f.name)} - صفحات مختارة.docx', out)], op: 'استخراج صفحات', changes: ['${counted(pages.length, 'صفحة')}']);
}

/// «1، 3-5» ← [0، 2، 3، 4]. null إذا غير صالح.
List<int>? parseRangesForWord(String text, int count) {
  final t = text.replaceAllMapped(RegExp('[٠-٩]'), (m) => '${m[0]!.codeUnitAt(0) - 0x660}').replaceAll(RegExp(r'\s*[-–—]\s*'), '-');
  final parts = t.split(RegExp(r'[,،;؛\s]+')).where((x) => x.isNotEmpty).toList();
  if (parts.isEmpty) return null;
  final out = <int>[];
  for (final p in parts) {
    final m = RegExp(r'^(\d+)(?:-(\d+))?$').firstMatch(p);
    if (m == null) return null;
    final a = int.parse(m[1]!), z = int.parse(m[2] ?? m[1]!);
    if (a < 1 || z < 1 || a > count || z > count) return null;
    for (var k = a; a <= z ? k <= z : k >= z; k += a <= z ? 1 : -1) {
      if (!out.contains(k - 1)) out.add(k - 1);
    }
  }
  return out;
}

// ---------------- ضغط الصور ----------------

Future<void> _compress(BuildContext context) async {
  final files = await _pickWord(context);
  if (files.isEmpty || !context.mounted) return;
  final level = await showDialog<int>(
    context: context,
    builder: (ctx) => SimpleDialog(title: const Text('مستوى الضغط'), children: [
      SimpleDialogOption(key: const Key('wc_1'), onPressed: () => Navigator.pop(ctx, 1), child: const Text('خفيف: صور حتى 2000 نقطة وجودة عالية')),
      SimpleDialogOption(key: const Key('wc_2'), onPressed: () => Navigator.pop(ctx, 2), child: const Text('متوسط: مناسب للإرسال والطباعة')),
      SimpleDialogOption(key: const Key('wc_3'), onPressed: () => Navigator.pop(ctx, 3), child: const Text('قوي: أصغر حجم')),
    ]),
  );
  if (level == null || !context.mounted) return;
  final (side, q) = switch (level) { 1 => (2000, 85), 2 => (1600, 72), _ => (1100, 60) };
  var before = 0, after = 0, imgs = 0;
  final out = await runTask<List<(String, Uint8List)>>(context, 'جارٍ ضغط الصور…', (task) async {
    final res = <(String, Uint8List)>[];
    for (var i = 0; i < files.length; i++) {
      task.check();
      task.update(i, files.length, prettyName(files[i].name));
      final b = await File(files[i].path).readAsBytes();
      final r = await _compressIso(b, side, q);
      before += b.length;
      after += r.bytes.length;
      imgs += r.images;
      res.add(('${baseName(files[i].name)} (مضغوط).docx', r.bytes));
    }
    return res;
  });
  if (out == null || !context.mounted) return;
  if (imgs == 0) return _snack(context, 'لا توجد صور كبيرة يمكن تصغيرها في الملف');
  await deliverOutputs(context, out, op: 'ضغط صور وورد', changes: ['${counted(imgs, 'صورة')}', '${formatSize(before)} ← ${formatSize(after)}']);
}

// ---------------- التدقيق والتلخيص والمقارنة ----------------

Future<void> _proofread(BuildContext context) async {
  final ai = GroqClient();
  if (!ai.hasKey) return _snack(context, 'التدقيق يحتاج مفتاح الذكاء الاصطناعي، وهو غير موجود في هذه النسخة');
  final files = await _pickWord(context, multiple: false);
  if (files.isEmpty || !context.mounted) return;
  final f = files.first;
  final r = await proofreadDocx(context, await File(f.path).readAsBytes());
  if (r == null || !context.mounted) return;
  await deliverOutputs(context, [('${baseName(f.name)} (مدقّق).docx', r.$1)], op: 'التدقيق الإملائي', changes: ['${showNumber('${r.$2}')} تصحيح']);
}

/// تدقيق مستند: يعرض التصحيحات للمراجعة ويرجع المستند بعد تطبيق ما اختاره المستخدم وعددها، أو null.
Future<(Uint8List, int)?> proofreadDocx(BuildContext context, Uint8List b) async {
  final chosen = await proofreadTexts(context, docxParaTexts(b));
  return chosen == null ? null : (docxReplaceParas(b, {for (final x in chosen) x.index: x.after}), chosen.length);
}

/// تدقيق فقرات: يقترح التصحيحات ويعيد ما وافق عليه المستخدم، أو null.
Future<List<Proofread>?> proofreadTexts(BuildContext context, List<String> paras) async {
  final ai = GroqClient();
  if (!context.mounted) return null;
  if (!ai.hasKey) {
    _snack(context, 'التدقيق يحتاج مفتاح الذكاء الاصطناعي، وهو غير موجود في هذه النسخة');
    return null;
  }
  final fixes = await runTask<List<Proofread>>(context, 'جارٍ التدقيق…', (task) => proofreadParagraphs(ai, paras, onProgress: (d, t) {
        task.check();
        task.update(d, t);
      }));
  if (fixes == null || !context.mounted) return null;
  if (fixes.isEmpty) {
    _snack(context, 'لم تُكتشف أخطاء إملائية أو نحوية');
    return null;
  }
  final chosen = await Navigator.push<List<Proofread>>(context, MaterialPageRoute(builder: (_) => _ProofScreen(fixes: fixes)));
  return chosen == null || chosen.isEmpty ? null : chosen;
}

class _ProofScreen extends StatefulWidget {
  const _ProofScreen({required this.fixes});
  final List<Proofread> fixes;
  @override
  State<_ProofScreen> createState() => _ProofScreenState();
}

class _ProofScreenState extends State<_ProofScreen> {
  late final _on = List<bool>.filled(widget.fixes.length, true);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final n = _on.where((x) => x).length;
    return Scaffold(
      appBar: AppBar(title: Text('التصحيحات المقترحة (${showNumber('${widget.fixes.length}')})')),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('proof_apply'),
        onPressed: n == 0 ? null : () => Navigator.pop(context, [for (var i = 0; i < _on.length; i++) if (_on[i]) widget.fixes[i]]),
        icon: const Icon(Icons.check_rounded),
        label: Text('تطبيق ${showNumber('$n')}'),
      ),
      body: ListView.builder(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 90),
        itemCount: widget.fixes.length,
        itemBuilder: (_, i) {
          final x = widget.fixes[i];
          final ops = diffWords(x.before, x.after);
          return Card(
            child: CheckboxListTile(
              key: Key('proof_$i'),
              value: _on[i],
              onChanged: (v) => setState(() => _on[i] = v ?? false),
              title: Text.rich(TextSpan(children: [
                for (final o in ops)
                  TextSpan(
                    text: '${o.text} ',
                    style: switch (o.kind) {
                      DiffKind.removed => TextStyle(color: cs.error, decoration: TextDecoration.lineThrough),
                      DiffKind.added => const TextStyle(color: Color(0xFF2E7D32), fontWeight: FontWeight.w700),
                      _ => null,
                    },
                  ),
              ])),
              subtitle: Text('الفقرة ${showNumber('${x.index + 1}')}'),
            ),
          );
        },
      ),
    );
  }
}

Future<void> _summarize(BuildContext context) async {
  final ai = GroqClient();
  if (!ai.hasKey) return _snack(context, 'التلخيص يحتاج مفتاح الذكاء الاصطناعي، وهو غير موجود في هذه النسخة');
  final files = await _pickWord(context, multiple: false);
  if (files.isEmpty || !context.mounted) return;
  final f = files.first;
  final text = docxParaTexts(await File(f.path).readAsBytes()).join('\n').trim();
  if (!context.mounted) return;
  if (text.isEmpty) return _snack(context, 'المستند لا يحتوي على نص');
  final len = await showDialog<SummaryLength>(
    context: context,
    builder: (ctx) => SimpleDialog(title: const Text('طول الملخص'), children: [
      for (final l in SummaryLength.values) SimpleDialogOption(key: Key('sum_${l.name}'), onPressed: () => Navigator.pop(ctx, l), child: Text(l.label)),
    ]),
  );
  if (len == null || !context.mounted) return;
  final s = await runTask<String>(context, 'جارٍ التلخيص…', (task) => summarizeText(ai, text, length: len, onProgress: (d, t) => task.update(d, t)));
  if (s == null || !context.mounted) return;
  await deliverOutputs(context, [
    ('${baseName(f.name)} - ملخص.docx', buildDocx(title: 'ملخص: ${baseName(f.name)}', paragraphs: s.split('\n'))),
    ('${baseName(f.name)} - ملخص.txt', Uint8List.fromList(utf8.encode(s))),
  ], op: 'تلخيص مستند', changes: [len.label]);
}

Future<void> _compare(BuildContext context) async {
  final a = await _pickWord(context, multiple: false, title: 'اختر الملف الأول (الأصل)');
  if (a.isEmpty || !context.mounted) return;
  final b = await _pickWord(context, multiple: false, title: 'اختر الملف الثاني (المعدّل)');
  if (b.isEmpty || !context.mounted) return;
  final ba = await File(a.first.path).readAsBytes(), bb = await File(b.first.path).readAsBytes();
  final r = await runTask<CompareResult>(context, 'جارٍ المقارنة…', (_) => _compareIso(ba, bb));
  if (r == null || !context.mounted) return;
  await _push(context, _CompareScreen(result: r, a: a.first, b: b.first));
}

class _CompareScreen extends StatefulWidget {
  const _CompareScreen({required this.result, required this.a, required this.b});
  final CompareResult result;
  final StoredFile a, b;
  @override
  State<_CompareScreen> createState() => _CompareScreenState();
}

class _CompareScreenState extends State<_CompareScreen> {
  bool _only = true;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final r = widget.result;
    final shown = r.diffs.where((d) => !_only || d.kind != DiffKind.same).toList();
    const green = Color(0xFF2E7D32);
    return Scaffold(
      appBar: AppBar(title: const Text('نتيجة المقارنة'), actions: [
        IconButton(
          key: const Key('compare_save'),
          tooltip: 'حفظ تقرير وورد ملوّن',
          onPressed: () => deliverOutputs(
              context, [('مقارنة ${baseName(widget.a.name)} و${baseName(widget.b.name)}.docx', compareReportDocx(r, prettyName(widget.a.name), prettyName(widget.b.name), onlyChanges: _only))],
              op: 'مقارنة مستندين'),
          icon: const Icon(Icons.save_rounded),
        ),
      ]),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Wrap(spacing: 8, runSpacing: 8, children: [
            Chip(label: Text('مضافة ${showNumber('${r.count(DiffKind.added)}')}'), avatar: const Icon(Icons.add_rounded, color: green, size: 18)),
            Chip(label: Text('محذوفة ${showNumber('${r.count(DiffKind.removed)}')}'), avatar: Icon(Icons.remove_rounded, color: cs.error, size: 18)),
            Chip(label: Text('معدّلة ${showNumber('${r.count(DiffKind.changed)}')}'), avatar: const Icon(Icons.edit_rounded, size: 18)),
            Chip(label: Text('متطابقة ${showNumber('${r.count(DiffKind.same)}')}')),
          ]),
        ),
        SwitchListTile(value: _only, onChanged: (v) => setState(() => _only = v), title: const Text('الاختلافات فقط')),
        Expanded(
          child: r.identical
              ? const Center(child: Text('الملفان متطابقان في النص', key: Key('compare_same')))
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
                  itemCount: shown.length,
                  separatorBuilder: (_, i) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final d = shown[i];
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: switch (d.kind) {
                        DiffKind.same => Text(d.a, style: TextStyle(color: cs.onSurfaceVariant)),
                        DiffKind.removed => Text('− ${d.a}', style: TextStyle(color: cs.error, decoration: TextDecoration.lineThrough)),
                        DiffKind.added => Text('+ ${d.b}', style: const TextStyle(color: green, fontWeight: FontWeight.w600)),
                        DiffKind.changed => Text.rich(TextSpan(children: [
                            for (final o in d.words)
                              TextSpan(
                                text: '${o.text} ',
                                style: switch (o.kind) {
                                  DiffKind.removed => TextStyle(color: cs.error, decoration: TextDecoration.lineThrough),
                                  DiffKind.added => const TextStyle(color: green, fontWeight: FontWeight.w700),
                                  _ => null,
                                },
                              ),
                          ])),
                      },
                    );
                  },
                ),
        ),
      ]),
    );
  }
}
