import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/ar_text.dart';
import '../../core/errors.dart';
import '../../core/file_kind.dart';
import '../../core/file_store.dart';
import '../../core/image/cutout.dart';
import '../../core/image/cutout_model.dart';
import '../../core/image/image_tools.dart';
import 'cutout_screen.dart';
import 'duplicates_screen.dart';
import '../ai/ai_screen.dart';
import '../common/output.dart';
import '../common/pick.dart';
import '../common/tools_page.dart';
import '../converter/converter_screen.dart';
import '../image_edit/image_edit_screen.dart';
import 'watermark.dart';

/// أداة من أدوات الصور: اسمها، شرحها، وهل تعمل على عدة صور مرة واحدة.
class ImageTool {
  const ImageTool(this.id, this.icon, this.title, this.help, {this.batch = true});
  final String id;
  final IconData icon;
  final String title;
  final String help;
  final bool batch;
}

const imageTools = <ImageTool>[
  ImageTool('convert', Icons.swap_horiz_rounded, 'تحويل الصيغة', 'من أي صورة إلى JPG أو PNG أو BMP أو TIFF أو GIF، لصورة واحدة أو عدة صور.'),
  ImageTool('ocr', Icons.text_snippet_rounded, 'الصورة إلى نص (OCR)', 'يستخرج الكتابة العربية والإنكليزية من الصورة لتنسخها أو تحفظها (يحتاج إنترنت).', batch: false),
  ImageTool('resize', Icons.photo_size_select_large_rounded, 'تغيير الحجم والأبعاد', 'بالنسبة المئوية أو بالعرض والارتفاع بالبكسل، مع الحفاظ على النسبة أو بدونه.'),
  ImageTool('compress', Icons.compress_rounded, 'ضغط الصور', 'يقلّل حجم الملف بجودة تختارها، ويعرض الحجم قبل الضغط وبعده.'),
  ImageTool('transform', Icons.rotate_90_degrees_cw_rounded, 'تدوير وقلب', 'تدوير ربع دورة، وقلب أفقي أو عمودي. للقص والتدوير الدقيق استخدم «تعديل الصور».'),
  ImageTool('adjust', Icons.tune_rounded, 'الألوان والإضاءة والوضوح', 'الإضاءة والتباين وتشبع الألوان والحدّة، مع معاينة قبل الحفظ.'),
  ImageTool('background', Icons.wallpaper_rounded, 'إزالة الخلفية واستبدالها', 'يعزل الشخص أو الشيء عن خلفيته تلقائياً بلا إنترنت، ويجعلها شفافة أو بلون تختاره، مع تصحيح باليد.'),
  ImageTool('erase', Icons.auto_fix_normal_rounded, 'إزالة العناصر من الصورة', 'لوّن على الكتابة أو الشيء غير المرغوب فيه فيُزال ويُملأ مكانه من محيطه.', batch: false),
  ImageTool('merge', Icons.collections_rounded, 'دمج عدة صور', 'يجمع الصور في صورة واحدة: جنباً إلى جنب، أو فوق بعضها، أو شبكة.'),
  ImageTool('pdf', Icons.picture_as_pdf_rounded, 'الصور إلى PDF', 'يجمع الصور في ملف PDF بحجم A4 أو بحجمها الأصلي.', batch: false),
  ImageTool('mark', Icons.branding_watermark_rounded, 'نص أو شعار أو علامة مائية', 'يكتب نصاً (بالعربية أيضاً) أو يضع شعاراً في مكان تختاره، أو علامة مائية متكررة.'),
  ImageTool('enhance', Icons.hd_rounded, 'تحسين الجودة', 'يكبّر الصورة ×2 بتنعيم عالي الجودة ثم يزيل التشويش ويزيد الحدّة. يعمل على الجهاز بدون إنترنت.'),
  ImageTool('edit', Icons.edit_rounded, 'تعديل الصور وتحريرها', 'القص الحر والتدوير الدقيق والإضاءة وإزالة الكتابة، مع التراجع خطوة خطوة.', batch: false),
  ImageTool('duplicates', Icons.difference_rounded, 'الصور المكررة', 'يجد الصور المكررة في الهاتف أو في مجلد تختاره: المتطابقة تماماً، ونفس الصورة بحجم أو جودة أخرى، وتحذف الزائد بعد مراجعتك.'),
  ImageTool('info', Icons.info_outline_rounded, 'معلومات الصورة', 'الصيغة والأبعاد والدقة (ميغابكسل) والحجم والنسبة والكاميرا وتاريخ التصوير.', batch: false),
];

/// مجموعات الأدوات بالترتيب الظاهر في الشاشة.
const imageToolGroups = <(String, List<String>)>[
  ('الصيغة والحجم', ['convert', 'compress', 'resize', 'pdf', 'duplicates', 'info']),
  ('التعديل والتحسين', ['edit', 'adjust', 'enhance', 'transform', 'background', 'erase']),
  ('الدمج والكتابة', ['merge', 'mark', 'ocr']),
];

/// أدوات الصور: كل أداة تعمل على صورة واحدة أو مجموعة صور دفعة واحدة، والأصل لا يتغير أبداً.
class ImageToolsScreen extends StatelessWidget {
  const ImageToolsScreen({super.key});

  @override
  Widget build(BuildContext context) => ToolsPage(
        section: 'الصور',
        title: 'أدوات الصور',
        kinds: const {FileKind.image},
        sets: [
          for (final (name, ids) in imageToolGroups)
            ToolSet(name, [
              for (final id in ids)
                if (imageTools.where((t) => t.id == id).firstOrNull case final t?)
                  ToolItem(key: Key('imgtool_${t.id}'), icon: t.icon, title: t.title, help: t.help, batch: t.batch, online: t.id == 'ocr', onTap: (c) => runImageTool(c, t)),
            ]),
        ],
      );
}

void _snack(BuildContext context, String t) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(t)));

/// يشغّل الأداة: يختار الصور، يسأل عن الخيارات، يعالج كل صورة بخيط منفصل، ويحفظ النتائج.
Future<void> runImageTool(BuildContext context, ImageTool t) async {
  switch (t.id) {
    case 'ocr':
      await Navigator.push(context, MaterialPageRoute(builder: (_) => const AiScreen(tools: AiScreen.textTools, title: 'الصورة إلى نص')));
      return;
    case 'erase' || 'edit':
      await Navigator.push(context, MaterialPageRoute(builder: (_) => const ImageEditScreen()));
      return;
    case 'duplicates':
      await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const DuplicatesScreen()));
      return;
    case 'pdf':
      await Navigator.push(context, MaterialPageRoute(builder: (_) => const ConverterScreen()));
      return;
  }
  final files = await pickStoredFiles(context,
      kinds: {FileKind.image}, multiple: t.batch, title: t.id == 'merge' ? 'اختر الصور المراد دمجها (بالترتيب)' : 'اختر الصور');
  if (files.isEmpty || !context.mounted) return;
  if (t.id == 'merge' && files.length < 2) return _snack(context, 'اختر صورتين أو أكثر للدمج');
  if (t.id == 'info') return _showInfo(context, files.first);

  final first = await File(files.first.path).readAsBytes();
  if (!context.mounted) return;
  if (t.id == 'background' && files.length == 1) {
    await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => CutoutScreen(bytes: first, name: files.first.name)));
    return;
  }
  final opts = await showModalBottomSheet<Map<String, Object?>>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => _Options(tool: t, sample: first, count: files.length),
  );
  if (opts == null || !context.mounted) return;

  final outs = await runTask<List<(String, Uint8List)>>(context, 'جارٍ تنفيذ «${t.title}»…', (task) async {
    final res = <(String, Uint8List)>[];
    if (t.id == 'merge') {
      final all = [for (final f in files) await File(f.path).readAsBytes()];
      task.update(1, 2, 'جارٍ الدمج…');
      final out = await compute(mergeImages, (images: all, layout: opts['layout'] as MergeLayout, gap: opts['gap'] as int, background: opts['bg'] as int));
      res.add(('صور مدموجة (${files.length}).jpg', out));
      return res;
    }
    var lowBg = 0;
    for (var i = 0; i < files.length; i++) {
      if (task.cancelled) break;
      task.update(i, files.length, '${i + 1} من ${files.length}: ${files[i].name}');
      final f = files[i];
      final b = i == 0 ? first : await File(f.path).readAsBytes();
      switch (t.id) {
        case 'convert':
          final to = opts['to'] as ImgFormat;
          res.add((outName(f.name, to), await compute(convertImage, (bytes: b, to: to, quality: opts['quality'] as int))));
        case 'resize':
          final out = await compute(resizeImage, (
            bytes: b,
            width: opts['w'] as int?,
            height: opts['h'] as int?,
            percent: opts['pct'] as double?,
            keepRatio: opts['keep'] as bool,
          ));
          res.add((outName(f.name, keepFormat(b, alpha: formatOf(b) == ImgFormat.png), 'بحجم جديد'), out));
        case 'compress':
          res.add((outName(f.name, ImgFormat.jpg, 'مضغوطة'), await compute(compressImage, (bytes: b, quality: opts['quality'] as int, maxSide: opts['max'] as int))));
        case 'transform':
          res.add((outName(f.name, keepFormat(b, alpha: formatOf(b) == ImgFormat.png), 'مدوّرة'),
              await compute(transformImage, (bytes: b, quarters: opts['q'] as int, flipH: opts['fh'] as bool, flipV: opts['fv'] as bool))));
        case 'adjust':
          res.add((outName(f.name, keepFormat(b, alpha: formatOf(b) == ImgFormat.png), 'معدّلة'),
              await compute(adjustImage, (bytes: b, brightness: opts['b'] as double, contrast: opts['c'] as double, saturation: opts['s'] as double, sharpness: opts['sh'] as double))));
        case 'background':
          final rep = opts['rep'] as int?;
          final Uint8List out;
          if (opts['smart'] as bool) {
            final m = await CutoutModel.find(b);
            if (m.share < 0.01 || m.share > 0.985) lowBg++;
            out = await compute(composeCutout, (bytes: b, mask: m, replace: rep, maxSide: 0));
          } else {
            final (o, share) = await compute(removeBackground, (bytes: b, tolerance: opts['tol'] as int, replace: rep));
            if (share < 0.03) lowBg++;
            out = o;
          }
          res.add((outName(f.name, rep == null ? ImgFormat.png : ImgFormat.jpg, 'بدون خلفية'), out));
        case 'mark':
          final logoPath = opts['logo'] as String?;
          final out = await addMark(b,
              text: opts['text'] as String,
              logo: logoPath == null ? null : await File(logoPath).readAsBytes(),
              place: opts['place'] as MarkPlace,
              opacity: opts['op'] as double,
              sizePct: opts['size'] as double,
              color: opts['color'] as int);
          res.add((outName(f.name, keepFormat(b), 'بعلامة'), out));
        case 'enhance':
          res.add((outName(f.name, keepFormat(b, alpha: formatOf(b) == ImgFormat.png), 'محسّنة'), await compute(enhanceImage, (bytes: b, scale: 2.0))));
      }
    }
    task.update(files.length, files.length);
    if (lowBg > 0 && context.mounted) {
      _snack(context, '${counted(lowBg, 'صورة')} لم يتضح فيها شخص أو شيء. افتحها وحدها لتصحيحها بالفرشاة');
    }
    return res;
  });
  if (outs == null || !context.mounted) return;
  if (t.id == 'compress') {
    var before = 0, after = 0;
    for (final f in files) {
      before += f.size;
    }
    for (final o in outs) {
      after += o.$2.length;
    }
    _snack(context, 'الحجم قبل الضغط ${formatSize(before)} ← بعده ${formatSize(after)}');
  }
  await deliverOutputs(context, outs, op: t.title, changes: ['${counted(files.length, 'صورة')}']);
}

Future<void> _showInfo(BuildContext context, StoredFile f) async {
  try {
    final b = await File(f.path).readAsBytes();
    final i = await compute(imageInfo, b);
    if (!context.mounted) return;
    String two(double v) => v.toStringAsFixed(v >= 10 ? 1 : 2);
    final rows = <(String, String)>[
      ('الاسم', f.name),
      ('الصيغة', i.format),
      ('الأبعاد', '${ltr('${i.width} × ${i.height}')} بكسل'),
      ('الدقة', '${two(i.megapixels)} ميغابكسل'),
      ('النسبة', i.ratio),
      ('حجم الملف', formatSize(i.bytes)),
      ('الشفافية', i.hasAlpha ? 'نعم' : 'لا'),
      if (i.camera != null) ('الكاميرا', i.camera!),
      if (i.taken != null) ('تاريخ التصوير', i.taken!),
      ('للطباعة بدقة 300 نقطة/إنش', '${ltr('${(i.width / 300 * 2.54).toStringAsFixed(1)} × ${(i.height / 300 * 2.54).toStringAsFixed(1)}')} سم'),
    ];
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('معلومات الصورة'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            for (final (k, v) in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  SizedBox(width: 120, child: Text(k, style: const TextStyle(fontWeight: FontWeight.w700))),
                  Expanded(child: SelectableText(v, key: Key('imginfo_$k'))),
                ]),
              ),
          ]),
        ),
        actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('حسناً'))],
      ),
    );
  } catch (e) {
    if (context.mounted) _snack(context, friendlyError(e));
  }
}

/// خيارات الأداة (ورقة سفلية) مع معاينة للألوان.
class _Options extends StatefulWidget {
  const _Options({required this.tool, required this.sample, required this.count});
  final ImageTool tool;
  final Uint8List sample;
  final int count;
  @override
  State<_Options> createState() => _OptionsState();
}

class _OptionsState extends State<_Options> {
  // تحويل
  ImgFormat _to = ImgFormat.png;
  int _quality = 90;
  // الحجم
  bool _byPct = true, _keep = true;
  double _pct = 50;
  final _w = TextEditingController(), _h = TextEditingController();
  // الضغط
  int _maxSide = 0;
  // التدوير
  int _q = 1;
  bool _fh = false, _fv = false;
  // الألوان
  double _b = 1, _c = 1, _s = 1, _sh = 0;
  Uint8List? _preview, _small;
  bool _busy = false;
  // الخلفية
  int _tol = 25;
  bool _smart = true;
  CutMask? _mask;
  int? _rep;
  // الدمج
  MergeLayout _layout = MergeLayout.horizontal;
  int _gap = 0, _bg = 0xFFFFFF;
  // العلامة
  final _text = TextEditingController();
  String? _logo, _logoName;
  MarkPlace _place = MarkPlace.bottomRight;
  double _op = 0.6, _size = 6;
  int _color = 0xFFFFFFFF;
  String? _err;

  @override
  void initState() {
    super.initState();
    if (widget.tool.id == 'adjust' || widget.tool.id == 'background') _prepare();
  }

  @override
  void dispose() {
    for (final c in [_w, _h, _text]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _prepare() async {
    _small = await compute(previewOf, (bytes: widget.sample, side: 700));
    await _refresh();
  }

  Future<void> _refresh() async {
    final s = _small;
    if (s == null) return;
    setState(() => _busy = true);
    try {
      final out = widget.tool.id == 'adjust'
          ? await compute(adjustImage, (bytes: s, brightness: _b, contrast: _c, saturation: _s, sharpness: _sh))
          : _smart
              ? await compute(composeCutout, (bytes: s, mask: _mask ??= await CutoutModel.find(s), replace: _rep, maxSide: 0))
              : (await compute(removeBackground, (bytes: s, tolerance: _tol, replace: _rep))).$1;
      if (mounted) setState(() => _preview = out);
    } catch (e) {
      if (mounted) setState(() => _err = friendlyError(e));
    }
    if (mounted) setState(() => _busy = false);
  }

  Widget _slider(String label, double v, double min, double max, ValueChanged<double> on, {String Function(double)? fmt, VoidCallback? end}) =>
      Row(children: [
        SizedBox(width: 92, child: Text(label)),
        Expanded(child: Slider(min: min, max: max, value: v.clamp(min, max), onChanged: on, onChangeEnd: end == null ? null : (_) => end())),
        SizedBox(width: 52, child: Text(fmt?.call(v) ?? '${(v * 100).round()}٪', textAlign: TextAlign.center)),
      ]);

  Map<String, Object?>? _collect() {
    switch (widget.tool.id) {
      case 'convert':
        return {'to': _to, 'quality': _quality};
      case 'resize':
        if (_byPct) return {'pct': _pct, 'w': null, 'h': null, 'keep': true};
        final w = int.tryParse(_w.text.trim()), h = int.tryParse(_h.text.trim());
        if (w == null && h == null) {
          setState(() => _err = 'اكتب العرض أو الارتفاع بالبكسل');
          return null;
        }
        if (!_keep && (w == null || h == null)) {
          setState(() => _err = 'بدون الحفاظ على النسبة اكتب العرض والارتفاع معاً');
          return null;
        }
        return {'pct': null, 'w': w, 'h': h, 'keep': _keep};
      case 'compress':
        return {'quality': _quality, 'max': _maxSide};
      case 'transform':
        if (_q == 0 && !_fh && !_fv) {
          setState(() => _err = 'اختر تدويراً أو قلباً');
          return null;
        }
        return {'q': _q, 'fh': _fh, 'fv': _fv};
      case 'adjust':
        return {'b': _b, 'c': _c, 's': _s, 'sh': _sh};
      case 'background':
        return {'tol': _tol, 'rep': _rep, 'smart': _smart};
      case 'merge':
        return {'layout': _layout, 'gap': _gap, 'bg': _bg};
      case 'mark':
        if (_text.text.trim().isEmpty && _logo == null) {
          setState(() => _err = 'اكتب نصاً أو اختر شعاراً');
          return null;
        }
        return {'text': _text.text, 'logo': _logo, 'place': _place, 'op': _op, 'size': _size, 'color': _color};
      case 'enhance':
        return {};
    }
    return {};
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.tool;
    final cs = Theme.of(context).colorScheme;
    final colors = <(int, String)>[(0xFFFFFF, 'أبيض'), (0x1E66D0, 'أزرق'), (0xD32F2F, 'أحمر'), (0x000000, 'أسود'), (0xEEEEEE, 'رمادي فاتح')];
    final body = <Widget>[
      Text(t.title, style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 4),
      Text('${t.help}${widget.count > 1 ? '\nستُطبَّق الخيارات على ${counted(widget.count, 'صورة', gen: true)}.' : ''}', style: TextStyle(color: cs.onSurfaceVariant, height: 1.5)),
      const SizedBox(height: 12),
      ...switch (t.id) {
        'convert' => [
            const Text('الصيغة الجديدة:', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final f in ImgFormat.values)
                ChoiceChip(key: Key('imgfmt_${f.ext}'), label: Text(f.label), selected: _to == f, onSelected: (_) => setState(() => _to = f)),
            ]),
            if (_to == ImgFormat.jpg) _slider('الجودة', _quality / 100, 0.3, 1, (v) => setState(() => _quality = (v * 100).round())),
            Text('JPG للصور العادية بحجم صغير، PNG للشفافية والوضوح التام، TIFF للطباعة والأرشفة. صيغة WEBP تُقرأ فقط.',
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12.5)),
          ],
        'resize' => [
            SegmentedButton<bool>(
              segments: const [ButtonSegment(value: true, label: Text('بالنسبة المئوية')), ButtonSegment(value: false, label: Text('بالبكسل'))],
              selected: {_byPct},
              onSelectionChanged: (v) => setState(() => _byPct = v.first),
            ),
            const SizedBox(height: 10),
            if (_byPct)
              _slider('النسبة', _pct, 5, 300, (v) => setState(() => _pct = v.roundToDouble()), fmt: (v) => '${v.round()}٪')
            else ...[
              Row(children: [
                Expanded(child: TextField(key: const Key('img_w'), controller: _w, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'العرض (بكسل)'))),
                const SizedBox(width: 10),
                Expanded(child: TextField(key: const Key('img_h'), controller: _h, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'الارتفاع (بكسل)'))),
              ]),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('الحفاظ على النسبة'),
                subtitle: const Text('يكفي بُعد واحد، أو تُصغَّر الصورة لتدخل في العرض والارتفاع دون تمطيط'),
                value: _keep,
                onChanged: (v) => setState(() => _keep = v),
              ),
            ],
          ],
        'compress' => [
            _slider('الجودة', _quality / 100, 0.1, 1, (v) => setState(() => _quality = (v * 100).round())),
            const SizedBox(height: 6),
            const Text('أطول ضلع:', style: TextStyle(fontWeight: FontWeight.w700)),
            Wrap(spacing: 8, children: [
              for (final (v, l) in const [(0, 'كما هو'), (3000, '3000'), (2000, '2000'), (1280, '1280'), (800, '800')])
                ChoiceChip(label: Text(l), selected: _maxSide == v, onSelected: (_) => setState(() => _maxSide = v)),
            ]),
            Text('كلما قلّت الجودة صغر الحجم. 70٪ مناسبة للإرسال عبر الهاتف دون فرق واضح.', style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12.5)),
          ],
        'transform' => [
            const Text('التدوير:', style: TextStyle(fontWeight: FontWeight.w700)),
            Wrap(spacing: 8, children: [
              for (final (v, l) in const [(0, 'بدون'), (1, '90° يميناً'), (2, '180°'), (3, '90° يساراً')])
                ChoiceChip(label: Text(l), selected: _q == v, onSelected: (_) => setState(() => _q = v)),
            ]),
            CheckboxListTile(contentPadding: EdgeInsets.zero, value: _fh, onChanged: (v) => setState(() => _fh = v!), title: const Text('قلب أفقي (مرآة)')),
            CheckboxListTile(contentPadding: EdgeInsets.zero, value: _fv, onChanged: (v) => setState(() => _fv = v!), title: const Text('قلب عمودي')),
          ],
        'adjust' => [
            _previewBox(),
            _slider('الإضاءة', _b, 0.4, 1.8, (v) => setState(() => _b = v), end: _refresh),
            _slider('التباين', _c, 0.4, 1.8, (v) => setState(() => _c = v), end: _refresh),
            _slider('الألوان', _s, 0, 2, (v) => setState(() => _s = v), end: _refresh),
            _slider('الحدّة', _sh, 0, 1, (v) => setState(() => _sh = v), end: _refresh),
            TextButton.icon(
              onPressed: () {
                setState(() {
                  _b = 1;
                  _c = 1;
                  _s = 1;
                  _sh = 0;
                });
                _refresh();
              },
              icon: const Icon(Icons.restart_alt_rounded),
              label: const Text('إعادة الضبط'),
            ),
          ],
        'background' => [
            _previewBox(checker: _rep == null),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final (v, l) in const [(true, 'الشخص أو الشيء (تلقائي)'), (false, 'خلفية بلون واحد')])
                ChoiceChip(key: Key('bg_mode_$v'), label: Text(l), selected: _smart == v, onSelected: (_) {
                  setState(() => _smart = v);
                  _refresh();
                }),
            ]),
            if (!_smart) _slider('السماحية', _tol / 100, 0, 1, (v) => setState(() => _tol = (v * 100).round()), end: _refresh),
            const Text('الخلفية الجديدة:', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Wrap(spacing: 8, runSpacing: 8, children: [
              ChoiceChip(label: const Text('شفافة (PNG)'), selected: _rep == null, onSelected: (_) {
                setState(() => _rep = null);
                _refresh();
              }),
              for (final (c, l) in colors)
                ChoiceChip(
                  avatar: CircleAvatar(backgroundColor: Color(0xFF000000 | c), radius: 8),
                  label: Text(l),
                  selected: _rep == c,
                  onSelected: (_) {
                    setState(() => _rep = c);
                    _refresh();
                  },
                ),
            ]),
            const SizedBox(height: 6),
            Text(_smart ? 'يعزل الشخص أو الشيء الرئيسي في كل صورة، على جهازك وبلا إنترنت.' : 'تعمل على الخلفية ذات اللون الواحد المتصلة بحواف الصورة. إذا أزالت جزءاً من الشخص أو الشيء فخفّض السماحية.',
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12.5)),
          ],
        'merge' => [
            SegmentedButton<MergeLayout>(
              segments: const [
                ButtonSegment(value: MergeLayout.horizontal, icon: Icon(Icons.view_column_rounded), label: Text('جنباً إلى جنب')),
                ButtonSegment(value: MergeLayout.vertical, icon: Icon(Icons.view_agenda_rounded), label: Text('فوق بعض')),
                ButtonSegment(value: MergeLayout.grid, icon: Icon(Icons.grid_view_rounded), label: Text('شبكة')),
              ],
              selected: {_layout},
              onSelectionChanged: (v) => setState(() => _layout = v.first),
            ),
            _slider('المسافة', _gap.toDouble(), 0, 60, (v) => setState(() => _gap = v.round()), fmt: (v) => '${v.round()}'),
            Wrap(spacing: 8, children: [
              for (final (c, l) in colors)
                ChoiceChip(avatar: CircleAvatar(backgroundColor: Color(0xFF000000 | c), radius: 8), label: Text(l), selected: _bg == c, onSelected: (_) => setState(() => _bg = c)),
            ]),
            Text('ترتيب الصور حسب اختيارك لها.', style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12.5)),
          ],
        'mark' => [
            TextField(key: const Key('img_mark_text'), controller: _text, decoration: const InputDecoration(labelText: 'النص (اختياري)', hintText: 'مثل: نسخة طبق الأصل')),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () async {
                final f = await pickStoredFiles(context, kinds: {FileKind.image}, multiple: false, title: 'اختر الشعار');
                if (f.isNotEmpty) {
                  setState(() {
                    _logo = f.first.path;
                    _logoName = f.first.name;
                  });
                }
              },
              icon: const Icon(Icons.image_rounded),
              label: Text(_logoName == null ? 'إضافة شعار (اختياري)' : 'الشعار: $_logoName'),
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<MarkPlace>(
              initialValue: _place,
              decoration: const InputDecoration(labelText: 'المكان'),
              items: [for (final p in MarkPlace.values) DropdownMenuItem(value: p, child: Text(p.label))],
              onChanged: (v) => setState(() => _place = v!),
            ),
            _slider('الشفافية', _op, 0.1, 1, (v) => setState(() => _op = v)),
            _slider('الحجم', _size, 2, 20, (v) => setState(() => _size = v), fmt: (v) => v.toStringAsFixed(0)),
            Wrap(spacing: 8, children: [
              for (final (c, l) in colors)
                ChoiceChip(avatar: CircleAvatar(backgroundColor: Color(0xFF000000 | c), radius: 8), label: Text(l), selected: _color == (0xFF000000 | c), onSelected: (_) => setState(() => _color = 0xFF000000 | c)),
            ]),
          ],
        'enhance' => [
            Text('تصبح الصورة أكبر بمرتين وأوضح. مناسبة للصور الصغيرة والمستندات المصورة قبل الطباعة. الحد 8000 بكسل لأطول ضلع.',
                style: TextStyle(color: cs.onSurfaceVariant, height: 1.5)),
          ],
        _ => const <Widget>[],
      },
      if (_err != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_err!, style: TextStyle(color: cs.error))),
      const SizedBox(height: 14),
      Row(children: [
        Expanded(child: OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء'))),
        const SizedBox(width: 10),
        Expanded(
          flex: 2,
          child: FilledButton.icon(
            key: const Key('imgtool_go'),
            icon: const Icon(Icons.check_rounded),
            label: Text(widget.count > 1 ? 'تطبيق على ${counted(widget.count, 'صورة', gen: true)}' : 'تطبيق'),
            onPressed: () {
              final o = _collect();
              if (o != null) Navigator.pop(context, o);
            },
          ),
        ),
      ]),
    ];
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(18, 0, 18, 18 + MediaQuery.viewInsetsOf(context).bottom),
        child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: body)),
      ),
    );
  }

  Widget _previewBox({bool checker = false}) => Container(
        height: 220,
        margin: const EdgeInsets.only(bottom: 8),
        decoration: BoxDecoration(
          color: checker ? const Color(0xFFBDBDBD) : Theme.of(context).colorScheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(14),
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(alignment: Alignment.center, children: [
          if (_preview != null) Image.memory(_preview!, fit: BoxFit.contain, gaplessPlayback: true),
          if (_busy || (_preview == null && _err == null))
            const CircularProgressIndicator()
          else if (_preview == null)
            Icon(Icons.broken_image_outlined, size: 44, color: Theme.of(context).colorScheme.outline),
        ]),
      );
}
