import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/ai/groq_client.dart';
import '../../core/ai/summarize.dart';
import '../../core/archive/archive_text.dart' show showNumber;
import '../../core/ar_text.dart';
import '../../core/convert/fonts.dart' show pptxToPdfBytes;
import '../../core/convert/pdf_tools.dart' show pdfBytesToPngs;
import '../../core/file_kind.dart';
import '../../core/file_store.dart';
import '../../core/pptx/pptx_pkg.dart';
import '../../core/pptx/slide_edit.dart';
import '../../core/pptx/slide_model.dart';
import '../../core/tables/docx_builder.dart' show buildDocx;
import '../../core/word/word_tools.dart' show compressMedia;
import '../ai/ai_screen.dart';
import '../common/editor_forms.dart';
import '../common/output.dart';
import '../common/pick.dart';
import '../common/tools_page.dart';
import '../converter/converter_screen.dart';
import '../pptx_editor/pptx_editor_screen.dart' show openPptxEditor;
import '../pptx_editor/slide_canvas.dart';
import '../pptx_editor/slide_show.dart';
import '../print/print_options_screen.dart' show printFile;
import '../word_tools/word_tools_screen.dart' show parseRangesForWord;

/// قسم بوربوينت: المحرر وعرض الشرائح، والدمج والتقسيم والاستخراج، والتحويل والضغط والترجمة.

Future<void> _push(BuildContext c, Widget w) => Navigator.push(c, MaterialPageRoute<void>(builder: (_) => w));
void _snack(BuildContext context, String t) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(t)));
String _slides(int n) => showNumber(countAr(n, one: 'شريحة واحدة', two: 'شريحتان', few: 'شرائح', many: 'شريحة'));

Future<List<StoredFile>> _pick(BuildContext context, {bool multiple = false, String title = 'اختر عرضاً تقديمياً'}) => pickStoredFiles(context, kinds: {FileKind.powerpoint}, multiple: multiple, title: title);

// دوال عامة للعمل في عامل منفصل: لا يُنقل معها شيء من الواجهة
Future<Uint8List> _mergeIso(List<Uint8List> f, bool keep) => Isolate.run(() => mergeDecks(f, keepLook: keep));
Future<Uint8List> _extractIso(Uint8List b, List<int> l) => Isolate.run(() => extractSlides(b, l));
Future<(Uint8List, int)> _replaceIso(Uint8List b, String f, String r, bool mc) => Isolate.run(() {
      final p = PptxPkg(b), n = replaceInSlides(p, f, r, matchCase: mc);
      return (saveDeckAs(p, 'pptx'), n);
    });
Future<(Uint8List, int, int, int)> _compressIso(Uint8List b, int side, int q) => Isolate.run(() {
      final r = compressMedia(PptxPkg(b)..prune(), 'ppt', maxSide: side, quality: q);
      return (r.bytes, r.images, b.length, r.bytes.length);
    });

ToolItem _tool(String id, IconData icon, String title, String help, Future<void> Function(BuildContext c) run, {bool batch = false, bool online = false}) => ToolItem(key: Key('pptxtool_$id'), icon: icon, title: title, help: help, batch: batch, online: online, onTap: run);

class PptxToolsScreen extends StatelessWidget {
  const PptxToolsScreen({super.key});

  @override
  Widget build(BuildContext context) => ToolsPage(
        section: 'بوربوينت',
        title: 'أدوات بوربوينت',
        filesTitle: 'آخر ملفات بوربوينت',
        kinds: const {FileKind.powerpoint},
        sets: [
          ToolSet('التحرير والعرض', [
            _tool('edit', Icons.edit_note_rounded, 'المحرر المتكامل', 'النصوص والأشكال والجداول والصور والرسوم، السمات والانتقالات والحركات.', (c) async {
              final f = await _pick(c, title: 'اختر العرض للتحرير');
              if (f.isNotEmpty && c.mounted) await openPptxEditor(c, file: f.first);
            }),
            _tool('blank', Icons.note_add_rounded, 'عرض جديد', 'قالب جاهز بالعربي وتسعة تخطيطات.', openPptxEditor),
            _tool('show', Icons.slideshow_rounded, 'عرض الشرائح', 'ملء الشاشة بالانتقالات والحركات، مع قلم ومؤشر ضوئي.', _show),
            _tool('replace', Icons.find_replace_rounded, 'البحث والاستبدال', 'في كل الشرائح والجداول، مع بقاء التنسيق.', _replace, batch: true),
          ]),
          ToolSet('الملفات والشرائح', [
            _tool('merge', Icons.merge_rounded, 'دمج عروض', 'عدة عروض في ملف واحد بتصميم كل عرض أو بتصميم الأول.', _merge),
            _tool('split', Icons.call_split_rounded, 'تقسيم عرض', 'كل شريحة أو كل عدد من الشرائح في ملف.', _split),
            _tool('extract', Icons.filter_none_rounded, 'استخراج شرائح محددة', 'ملف جديد فيه الشرائح التي تختارها فقط.', _extract),
            _tool('print', Icons.print_rounded, 'طباعة العرض', 'شريحة في الصفحة أو نشرات من 2 إلى 9، أو مع الملاحظات.', (c) async {
              final f = await _pick(c, title: 'اختر العرض للطباعة');
              if (f.isNotEmpty && c.mounted) await printFile(c, f.first);
            }),
            _tool('compress', Icons.compress_rounded, 'ضغط صور العرض', 'يصغّر الصور الكبيرة ويعيد ضغطها، فيصغر حجم الملف.', _compress, batch: true),
          ]),
          ToolSet('التحويل', [
            _tool('pdf', Icons.picture_as_pdf_rounded, 'بوربوينت إلى PDF', 'كل شريحة صفحة بشكلها نفسه.', _toPdf, batch: true),
            _tool('images', Icons.image_rounded, 'الشرائح إلى صور', 'كل شريحة صورة PNG عالية الدقة.', _toImages),
            _tool('convert', Icons.transform_rounded, 'من وإلى الصيغ الأخرى', 'وورد وإكسل وPDF والنص إلى بوربوينت، وبالعكس.', (c) => _push(c, const ConverterScreen())),
          ]),
          ToolSet('الذكاء', [
            _tool('translate', Icons.translate_rounded, 'ترجمة العرض', 'عربي ↔ إنجليزي مع الحفاظ على الشكل (يحتاج إنترنت).', (c) => _push(c, const AiScreen(tools: ['translate'], title: 'ترجمة عرض')), online: true),
            _tool('summary', Icons.summarize_rounded, 'تلخيص العرض', 'ملخص قصير أو متوسط أو مفصّل (يحتاج إنترنت).', _summary, online: true),
          ]),
        ],
      );
}

Future<void> _show(BuildContext context) async {
  final f = await _pick(context, title: 'اختر العرض');
  if (f.isEmpty || !context.mounted) return;
  await showDeckFile(context, f.first);
}

/// عرض ملف مباشرة ملء الشاشة.
Future<void> showDeckFile(BuildContext context, StoredFile f, {int start = 0}) async {
  final images = SlideImages();
  try {
    final pkg = PptxPkg(await File(f.path).readAsBytes());
    if (!context.mounted) return;
    if (pkg.slides.isEmpty) return _snack(context, 'العرض بلا شرائح');
    await Navigator.push<int>(context, MaterialPageRoute(builder: (_) => SlideShowScreen(pkg: pkg, images: images, start: start)));
  } on FormatException catch (e) {
    if (context.mounted) _snack(context, e.message);
  } finally {
    images.dispose();
  }
}

/// يطبّق [op] على كل ملف ويحفظ النواتج.
Future<List<(String, Uint8List)>?> _each(BuildContext context, List<StoredFile> files, String message, Future<List<(String, Uint8List)>> Function(StoredFile f, Uint8List b) op) => runTask<List<(String, Uint8List)>>(context, message, (task) async {
      final res = <(String, Uint8List)>[];
      for (var i = 0; i < files.length; i++) {
        task.check();
        task.update(i, files.length, prettyName(files[i].name));
        res.addAll(await op(files[i], await File(files[i].path).readAsBytes()));
      }
      task.update(files.length, files.length);
      return res;
    });

Future<void> _replace(BuildContext context) async {
  final files = await _pick(context, multiple: true, title: 'اختر عرضاً أو أكثر');
  if (files.isEmpty || !context.mounted) return;
  final a = TextEditingController(), b = TextEditingController();
  var mc = false;
  final ok = await editorForm(
    context,
    'البحث والاستبدال',
    okText: 'استبدال',
    body: (set) => [formField(a, 'ابحث عن', key: 'pr_find', autofocus: true), formField(b, 'استبدل بـ', key: 'pr_repl'), formSwitch('pr_case', 'مطابقة حالة الحروف الإنجليزية', mc, (v) => set(() => mc = v))],
    ok: () => a.text.isEmpty ? 'اكتب ما تبحث عنه' : null,
  );
  final f = a.text, r = b.text;
  formDrop([a, b]);
  if (!ok || !context.mounted) return;
  var total = 0;
  final out = await _each(context, files, 'جارٍ الاستبدال…', (x, bytes) async {
    final (o, n) = await _replaceIso(bytes, f, r, mc);
    total += n;
    return [if (n > 0) ('${editedName(x.name)}.pptx', o)];
  });
  if (out == null || !context.mounted) return;
  if (out.isEmpty) return _snack(context, 'لم يُعثر على «$f» في الشرائح');
  await deliverOutputs(context, out, op: 'البحث والاستبدال', changes: ['«$f» ← «$r»', '${showNumber('$total')} مرة']);
}

Future<void> _merge(BuildContext context) async {
  final files = await _pick(context, multiple: true, title: 'اختر عرضين أو أكثر');
  if (files.isEmpty || !context.mounted) return;
  if (files.length < 2) return _snack(context, 'اختر عرضين أو أكثر للدمج');
  final order = [...files];
  var keep = true;
  final ok = await editorForm(
    context,
    'دمج ${counted(files.length, 'عرض', gen: true)}',
    okText: 'دمج',
    body: (set) => [
      const Text('الترتيب (الأول في الأعلى)', style: TextStyle(fontSize: 12.5)),
      for (final (i, f) in order.indexed)
        ListTile(
          key: Key('pm_$i'),
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: Text(showNumber('${i + 1}')),
          title: Text(prettyName(f.name), maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            IconButton(key: Key('pm_up_$i'), tooltip: 'أعلى', onPressed: i == 0 ? null : () => set(() => order.insert(i - 1, order.removeAt(i))), icon: const Icon(Icons.arrow_upward_rounded, size: 20)),
            IconButton(tooltip: 'أسفل', onPressed: i == order.length - 1 ? null : () => set(() => order.insert(i + 1, order.removeAt(i))), icon: const Icon(Icons.arrow_downward_rounded, size: 20)),
          ]),
        ),
      formSwitch('pm_keep', 'كل عرض يحتفظ بتصميمه', keep, (v) => set(() => keep = v)),
    ],
  );
  if (!ok || !context.mounted) return;
  final out = await runTask<Uint8List>(context, 'جارٍ الدمج…', (_) async => _mergeIso([for (final f in order) await File(f.path).readAsBytes()], keep));
  if (out == null || !context.mounted) return;
  await deliverOutputs(context, [('مدموج (${counted(files.length, 'عرض')}).pptx', out)], op: 'دمج عروض', changes: [for (final f in order) prettyName(f.name)]);
}

Future<void> _split(BuildContext context) async {
  final files = await _pick(context, title: 'اختر العرض للتقسيم');
  if (files.isEmpty || !context.mounted) return;
  final f = files.first, b = await File(f.path).readAsBytes();
  if (!context.mounted) return;
  final n = PptxPkg(b).slides.length;
  if (n < 2) return _snack(context, 'العرض فيه شريحة واحدة');
  final c = TextEditingController(text: '1');
  final ok = await editorForm(context, 'تقسيم عرض من ${_slides(n)}', okText: 'تقسيم', body: (_) => [formField(c, 'عدد الشرائح في كل ملف', key: 'ps_every', number: true, ltr: true)], ok: () => switch (formNum(c)?.round()) { final v? when v >= 1 && v < n => null, _ => 'اكتب رقماً من 1 إلى ${showNumber('${n - 1}')}' });
  final every = formNum(c)?.round() ?? 1;
  formDrop([c]);
  if (!ok || !context.mounted) return;
  final out = await runTask<List<(String, Uint8List)>>(context, 'جارٍ التقسيم…', (task) async {
    final res = <(String, Uint8List)>[], parts = (n / every).ceil();
    for (var i = 0; i < parts; i++) {
      task.check();
      task.update(i, parts);
      res.add(('${baseName(f.name)} - جزء ${i + 1}.pptx', await _extractIso(b, [for (var k = i * every; k < n && k < (i + 1) * every; k++) k])));
    }
    return res;
  });
  if (out == null || !context.mounted) return;
  await deliverOutputs(context, out, op: 'تقسيم عرض', changes: ['${counted(out.length, 'ملف')}']);
}

Future<void> _extract(BuildContext context) async {
  final files = await _pick(context, title: 'اختر العرض');
  if (files.isEmpty || !context.mounted) return;
  final f = files.first, b = await File(f.path).readAsBytes();
  if (!context.mounted) return;
  final pkg = PptxPkg(b), rd = SlideReader(pkg), images = SlideImages(), n = pkg.slides.length;
  final (w, h) = pkg.size;
  if (n == 0) return _snack(context, 'العرض بلا شرائح');
  final on = <int>{}, c = TextEditingController();
  final cs = Theme.of(context).colorScheme;
  final ok = await editorForm(
    context,
    'استخراج شرائح (من ${showNumber('$n')})',
    okText: 'استخراج',
    width: 560,
    body: (set) => [
      TextField(
        key: const Key('pe_pick'),
        controller: c,
        decoration: const InputDecoration(isDense: true, labelText: 'الشرائح', hintText: 'مثال: 1، 3-5، أو المس المصغّرات'),
        onChanged: (t) => set(() {
          on
            ..clear()
            ..addAll(parseRangesForWord(t, n) ?? const []);
        }),
      ),
      const SizedBox(height: 10),
      Wrap(spacing: 10, runSpacing: 10, children: [
        for (var i = 0; i < n; i++)
          GestureDetector(
            key: Key('pe_$i'),
            onTap: () => set(() {
              on.contains(i) ? on.remove(i) : on.add(i);
              c.text = ([...on]..sort()).map((x) => '${x + 1}').join('، ');
            }),
            child: Column(children: [
              Container(
                width: 150,
                height: 150 * h / w,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(border: Border.all(color: on.contains(i) ? cs.primary : cs.outlineVariant, width: on.contains(i) ? 3 : 1), borderRadius: BorderRadius.circular(6)),
                child: SlideView(slide: rd.read(i), size: Size(w, h), images: images),
              ),
              Text(showNumber('${i + 1}'), style: const TextStyle(fontSize: 12)),
            ]),
          ),
      ]),
    ],
    ok: () => on.isEmpty ? 'اختر شريحة واحدة على الأقل' : null,
  );
  formDrop([c]);
  images.dispose();
  if (!ok || !context.mounted) return;
  final l = [...on]..sort();
  final out = await runTask<Uint8List>(context, 'جارٍ الاستخراج…', (_) => _extractIso(b, l));
  if (out == null || !context.mounted) return;
  await deliverOutputs(context, [('${baseName(f.name)} - شرائح مختارة.pptx', out)], op: 'استخراج شرائح', changes: [_slides(l.length)]);
}

Future<void> _compress(BuildContext context) async {
  final files = await _pick(context, multiple: true, title: 'اختر عرضاً أو أكثر');
  if (files.isEmpty || !context.mounted) return;
  final level = await showDialog<int>(
    context: context,
    builder: (ctx) => SimpleDialog(title: const Text('مستوى الضغط'), children: [
      SimpleDialogOption(key: const Key('pc_1'), onPressed: () => Navigator.pop(ctx, 1), child: const Text('خفيف: صور حتى 2000 نقطة وجودة عالية')),
      SimpleDialogOption(key: const Key('pc_2'), onPressed: () => Navigator.pop(ctx, 2), child: const Text('متوسط: مناسب للعرض والإرسال')),
      SimpleDialogOption(key: const Key('pc_3'), onPressed: () => Navigator.pop(ctx, 3), child: const Text('قوي: أصغر حجم')),
    ]),
  );
  if (level == null || !context.mounted) return;
  final (side, q) = switch (level) { 1 => (2000, 85), 2 => (1600, 75), _ => (1100, 60) };
  var imgs = 0, before = 0, after = 0;
  final out = await _each(context, files, 'جارٍ ضغط الصور…', (f, b) async {
    final (o, n, x, y) = await _compressIso(b, side, q);
    if (n == 0 || y >= x) return const [];
    imgs += n;
    before += x;
    after += y;
    return [('${baseName(f.name)} (مضغوط).pptx', o)];
  });
  if (out == null || !context.mounted) return;
  if (out.isEmpty) return _snack(context, 'لا توجد صور يمكن تصغيرها أكثر');
  await deliverOutputs(context, out, op: 'ضغط صور العرض', changes: ['${counted(imgs, 'صورة')}', '${formatSize(before)} ← ${formatSize(after)}']);
}

Future<void> _toPdf(BuildContext context) async {
  final files = await _pick(context, multiple: true, title: 'اختر عرضاً أو أكثر');
  if (files.isEmpty || !context.mounted) return;
  final out = await _each(context, files, 'جارٍ التحويل…', (f, b) async => [('${baseName(f.name)}.pdf', await pptxToPdfBytes(b))]);
  if (out != null && context.mounted) await deliverOutputs(context, out, op: 'بوربوينت إلى PDF');
}

Future<void> _toImages(BuildContext context) async {
  final files = await _pick(context);
  if (files.isEmpty || !context.mounted) return;
  final out = await _each(context, files, 'جارٍ التحويل…', (f, b) async {
    final l = await pdfBytesToPngs(await pptxToPdfBytes(b));
    return [for (final (i, x) in l.indexed) ('${baseName(f.name)} - شريحة ${i + 1}.png', x)];
  });
  if (out != null && context.mounted) await deliverOutputs(context, out, op: 'الشرائح إلى صور', changes: [_slides(out.length)]);
}

Future<void> _summary(BuildContext context) async {
  final ai = GroqClient();
  if (!ai.hasKey) return _snack(context, 'التلخيص يحتاج مفتاح الذكاء الاصطناعي، وهو غير موجود في هذه النسخة');
  final files = await _pick(context);
  if (files.isEmpty || !context.mounted) return;
  final f = files.first, text = slidesOutline(PptxPkg(await File(f.path).readAsBytes())).trim();
  if (!context.mounted) return;
  if (text.isEmpty) return _snack(context, 'العرض لا يحتوي على نص');
  final len = await showDialog<SummaryLength>(context: context, builder: (ctx) => SimpleDialog(title: const Text('طول الملخص'), children: [for (final l in SummaryLength.values) SimpleDialogOption(key: Key('sum_${l.name}'), onPressed: () => Navigator.pop(ctx, l), child: Text(l.label))]));
  if (len == null || !context.mounted) return;
  final s = await runTask<String>(context, 'جارٍ التلخيص…', (task) => summarizeText(ai, text, length: len, onProgress: (d, t) => task.update(d, t)));
  if (s == null || !context.mounted) return;
  await deliverOutputs(context, [
    ('${baseName(f.name)} - ملخص.docx', buildDocx(title: 'ملخص: ${baseName(f.name)}', paragraphs: s.split('\n'))),
    ('${baseName(f.name)} - ملخص.txt', Uint8List.fromList(utf8.encode(s))),
  ], op: 'تلخيص عرض', changes: [len.label]);
}
