import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;

import '../../core/ai/groq_client.dart';
import '../../core/ai/summarize.dart';
import '../../core/archive/archive_text.dart' show showNumber;
import '../../core/convert/full_ocr.dart';
import '../../core/convert/fonts.dart';
import '../../core/convert/pdf_tools.dart' show pdfToText;
import '../../core/file_kind.dart';
import '../../core/file_store.dart';
import '../../core/pdf/pdf_crypt.dart';
import '../../core/pdf/pdf_edit.dart' show EmbeddedImage, PdfNote, addPdfNotes, parsePageRange, pdfEmbeddedImages, overlayPages;
import '../../core/pdf/pdf_pages.dart';
import '../../core/pdf/pdf_stamp.dart';
import '../../core/tables/docx_builder.dart' show buildDocx;
import '../archive/archive_ctx.dart' show localOcrEngine;
import '../audio_tools/audio_tools_screen.dart' show TtsScreen;
import '../common/output.dart';
import '../common/pick.dart';
import '../reader/viewers.dart' show PdfFileView;
import 'pdf_search_screen.dart';
import 'signature_pad.dart';
import 'package:pdf/pdf.dart' show PdfColor;
import 'package:pdf/widgets.dart' as pw;
import '../../core/ar_text.dart';

/// أدوات PDF الإضافية: الحماية، العلامة المائية، الترقيم، الرأس والتذييل، التوقيع والختم، الملاحظات،
/// استخراج الصور، الصور JPG/PNG، البحث، القراءة الصوتية، التلخيص، التعرف الضوئي، وتحسين الممسوح.

// العمل الثقيل بعامل منفصل: دوال عامة حتى لا يُنقل معها شيء من الواجهة.
Future<Uint8List> _encryptIso(Uint8List b, String pass, int perms) => Isolate.run(() => encryptPdf(b, pass, permissions: perms));
Future<Uint8List> _clearIso(Uint8List b) => Isolate.run(() => whiteToTransparent(b));
Future<Uint8List> _rawPngIso(EmbeddedImage r) => Isolate.run(() => img.encodePng(rawToImage(r)));
Future<Uint8List> _encodeIso(img.Image im, bool jpg) => Isolate.run(() => jpg ? img.encodeJpg(im, quality: 90) : img.encodePng(im));

void _snack(BuildContext context, String t) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(t)));

Future<List<StoredFile>> _pickPdfs(BuildContext context, {bool multiple = true, String? title}) =>
    pickStoredFiles(context, kinds: {FileKind.pdf}, multiple: multiple, title: title ?? (multiple ? 'اختر ملف PDF أو أكثر' : 'اختر ملف PDF'));

/// يطبّق [op] على كل ملف ويحفظ النواتج بأسمائها.
Future<void> _each(BuildContext context, List<StoredFile> files, String title, String suffix,
    Future<Uint8List> Function(Uint8List bytes, StoredFile f, ProgressTask task) op,
    {List<String> changes = const []}) async {
  final out = await runTask<List<(String, Uint8List)>>(context, 'جارٍ تنفيذ «$title»…', (task) async {
    final res = <(String, Uint8List)>[];
    for (var i = 0; i < files.length; i++) {
      task.check();
      final f = files[i];
      task.update(i, files.length, files.length > 1 ? '${showNumber('${i + 1}')} من ${showNumber('${files.length}')}: ${prettyName(f.name)}' : prettyName(f.name));
      final b = await File(f.path).readAsBytes();
      res.add(('${baseName(f.name)} ($suffix).pdf', await op(b, f, task)));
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
            Expanded(flex: 2, child: FilledButton.icon(key: const Key('pdftool_go'), onPressed: onGo, icon: const Icon(Icons.check_rounded), label: Text(go))),
          ]),
        ]),
      ),
    ),
  );
}

Widget _note(BuildContext context, String s) =>
    Padding(padding: const EdgeInsets.only(top: 6), child: Text(s, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 12.5, height: 1.5)));

Widget _slider(String label, double v, double min, double max, ValueChanged<double> on, String shown, {int? div}) => Row(children: [
      SizedBox(width: 86, child: Text(label)),
      Expanded(child: Slider(min: min, max: max, divisions: div, value: v.clamp(min, max), onChanged: on)),
      SizedBox(width: 56, child: Text(shown, textAlign: TextAlign.center)),
    ]);

/// اختيار الصفحات: الكل، الأولى، الأخيرة، أو أرقام محددة.
class _PagesPick extends StatelessWidget {
  const _PagesPick({required this.mode, required this.onMode, required this.range, this.allowSkipFirst = false});
  final String mode;
  final ValueChanged<String> onMode;
  final TextEditingController range;
  final bool allowSkipFirst;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('الصفحات:', style: TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final (v, l) in [('all', 'كل الصفحات'), if (allowSkipFirst) ('skip', 'الكل عدا الأولى'), ('first', 'الأولى'), ('last', 'الأخيرة'), ('some', 'صفحات محددة')])
            ChoiceChip(key: Key('pages_$v'), label: Text(l), selected: mode == v, onSelected: (_) => onMode(v)),
        ]),
        if (mode == 'some')
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: TextField(key: const Key('pages_range'), controller: range, decoration: const InputDecoration(labelText: 'أرقام الصفحات', hintText: 'مثال: 1، 3-5، 8')),
          ),
      ]);
}

/// يحوّل اختيار الصفحات إلى [PageSelection] (أرقام الصفحات المحددة تُفحص مع كل ملف لاحقاً).
PageSelection _selection(String mode, String range) => switch (mode) {
      'first' => const PageSelection.first(),
      'last' => const PageSelection.last(),
      'skip' => const PageSelection.all(skipFirst: true),
      'some' => PageSelection.only(_numbers(range)),
      _ => const PageSelection.all(),
    };

/// «1، 3-5» ← [0، 2، 3، 4] (بلا حد أعلى: الصفحات غير الموجودة في الملف تُتجاهل).
List<int> _numbers(String text) => parsePageRange(text, 9999) ?? const [];

// ---------------- الحماية ----------------

Future<void> protectPdf(BuildContext context) async {
  final files = await _pickPdfs(context);
  if (files.isEmpty || !context.mounted) return;
  final opts = await showModalBottomSheet<(String, int)>(context: context, isScrollControlled: true, builder: (_) => const _ProtectSheet());
  if (opts == null || !context.mounted) return;
  final (password, perms) = opts;
  await _each(context, files, 'حماية بكلمة مرور', 'محمي', (b, f, task) async {
    if (isPdfEncrypted(b)) throw PdfCryptError('«${prettyName(f.name)}» محمي مسبقاً: أزل الحماية أولاً');
    return _encryptIso(b, password, perms);
  }, changes: ['تشفير AES-256']);
}

class _ProtectSheet extends StatefulWidget {
  const _ProtectSheet();
  @override
  State<_ProtectSheet> createState() => _ProtectSheetState();
}

class _ProtectSheetState extends State<_ProtectSheet> {
  final _a = TextEditingController(), _b = TextEditingController();
  bool _print = true, _copy = true, _modify = true, _show = false;
  String? _err;

  @override
  void dispose() {
    _a.dispose();
    _b.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _sheet(
        context,
        'حماية PDF بكلمة مرور',
        [
          TextField(
            key: const Key('pdf_pass'),
            controller: _a,
            obscureText: !_show,
            decoration: InputDecoration(
              labelText: 'كلمة المرور',
              suffixIcon: IconButton(
                tooltip: _show ? 'إخفاء كلمة المرور' : 'إظهار كلمة المرور',
                onPressed: () => setState(() => _show = !_show),
                icon: Icon(_show ? Icons.visibility_off_rounded : Icons.visibility_rounded),
              ),
            ),
          ),
          const SizedBox(height: 8),
          TextField(key: const Key('pdf_pass2'), controller: _b, obscureText: !_show, decoration: const InputDecoration(labelText: 'تأكيد كلمة المرور')),
          const SizedBox(height: 6),
          SwitchListTile(contentPadding: EdgeInsets.zero, value: _print, onChanged: (v) => setState(() => _print = v), title: const Text('السماح بالطباعة')),
          SwitchListTile(contentPadding: EdgeInsets.zero, value: _copy, onChanged: (v) => setState(() => _copy = v), title: const Text('السماح بنسخ النص')),
          SwitchListTile(contentPadding: EdgeInsets.zero, value: _modify, onChanged: (v) => setState(() => _modify = v), title: const Text('السماح بالتعديل')),
          _note(context, 'تشفير AES-256: لا يُفتح الملف إلا بكلمة المرور في أي برنامج. احفظ كلمة المرور في مكان آمن، فلا يمكن استرجاعها.'),
        ],
        error: _err,
        onGo: () {
          final a = _a.text;
          if (a.length < 4) return setState(() => _err = 'كلمة المرور 4 أحرف على الأقل');
          if (a != _b.text) return setState(() => _err = 'كلمتا المرور غير متطابقتين');
          Navigator.pop(context, (a, pdfPermissions(print: _print, copy: _copy, modify: _modify)));
        },
        go: 'حماية',
      );
}

Future<void> unlockPdf(BuildContext context) async {
  final files = await _pickPdfs(context);
  if (files.isEmpty || !context.mounted) return;
  final c = TextEditingController();
  final pass = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('إزالة كلمة المرور'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(key: const Key('pdf_unlock_pass'), controller: c, obscureText: true, autofocus: true, decoration: const InputDecoration(labelText: 'كلمة المرور الحالية')),
        const SizedBox(height: 8),
        const Text('يلزم معرفة كلمة المرور: الأداة تفتح الملف بها وتحفظ نسخة غير محمية.', style: TextStyle(fontSize: 12.5)),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
        FilledButton(key: const Key('pdf_unlock_go'), onPressed: () => Navigator.pop(ctx, c.text), child: const Text('إزالة')),
      ],
    ),
  );
  disposeSoon(c);
  if (pass == null || pass.isEmpty || !context.mounted) return;
  await _each(context, files, 'إزالة كلمة المرور', 'بدون كلمة مرور', (b, f, task) => decryptPdf(b, pass));
}

// ---------------- علامة مائية ----------------

Future<void> watermarkPdf(BuildContext context) async {
  final files = await _pickPdfs(context);
  if (files.isEmpty || !context.mounted) return;
  final spec = await showModalBottomSheet<WatermarkSpec>(context: context, isScrollControlled: true, builder: (_) => const _WatermarkSheet());
  if (spec == null || !context.mounted) return;
  final fonts = await loadPdfFonts();
  if (!context.mounted) return;
  await _each(context, files, 'علامة مائية', 'علامة مائية', (b, f, task) => addWatermark(b, spec, fonts), changes: [spec.text.isEmpty ? 'صورة' : spec.text]);
}

class _WatermarkSheet extends StatefulWidget {
  const _WatermarkSheet();
  @override
  State<_WatermarkSheet> createState() => _WatermarkSheetState();
}

class _WatermarkSheetState extends State<_WatermarkSheet> {
  final _text = TextEditingController(text: 'سري'), _range = TextEditingController();
  Uint8List? _image;
  String? _imageName, _err;
  bool _useImage = false, _tiled = false;
  double _opacity = 0.18, _angle = 45, _size = 12;
  int _color = 0xFF9E9E9E;
  String _pages = 'all';

  @override
  void dispose() {
    _text.dispose();
    _range.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _sheet(
        context,
        'علامة مائية',
        [
          SegmentedButton<bool>(
            segments: const [ButtonSegment(value: false, label: Text('نص')), ButtonSegment(value: true, label: Text('صورة أو شعار'))],
            selected: {_useImage},
            onSelectionChanged: (v) => setState(() => _useImage = v.first),
          ),
          const SizedBox(height: 10),
          if (!_useImage) ...[
            TextField(key: const Key('wm_text'), controller: _text, decoration: const InputDecoration(labelText: 'نص العلامة')),
            const SizedBox(height: 8),
            Wrap(spacing: 8, children: [
              for (final (c, l) in const [(0xFF9E9E9E, 'رمادي'), (0xFFC62828, 'أحمر'), (0xFF1565C0, 'أزرق'), (0xFF000000, 'أسود')])
                ChoiceChip(
                  avatar: CircleAvatar(backgroundColor: Color(c), radius: 7),
                  label: Text(l),
                  selected: _color == c,
                  onSelected: (_) => setState(() => _color = c),
                ),
            ]),
          ] else
            OutlinedButton.icon(
              key: const Key('wm_image'),
              onPressed: () async {
                final f = await pickStoredFiles(context, kinds: {FileKind.image}, multiple: false, title: 'اختر الشعار أو الصورة');
                if (f.isEmpty) return;
                final b = await File(f.first.path).readAsBytes();
                if (!mounted) return;
                setState(() {
                  _image = b;
                  _imageName = f.first.name;
                });
              },
              icon: const Icon(Icons.image_rounded),
              label: Text(_imageName ?? 'اختر صورة'),
            ),
          const SizedBox(height: 6),
          _slider('الشفافية', _opacity, 0.05, 1, (v) => setState(() => _opacity = v), '${(_opacity * 100).round()}٪'),
          _slider('الزاوية', _angle, -90, 90, (v) => setState(() => _angle = v.roundToDouble()), '${_angle.round()}°', div: 36),
          _slider('الحجم', _size, 4, 30, (v) => setState(() => _size = v.roundToDouble()), '${_size.round()}٪'),
          SwitchListTile(contentPadding: EdgeInsets.zero, value: _tiled, onChanged: (v) => setState(() => _tiled = v), title: const Text('تكرار على كامل الصفحة')),
          _PagesPick(mode: _pages, onMode: (v) => setState(() => _pages = v), range: _range, allowSkipFirst: true),
          _note(context, 'تُضاف العلامة طبقة فوق الصفحة ويبقى نص الملف قابلاً للبحث والنسخ.'),
        ],
        error: _err,
        onGo: () {
          if (_useImage && _image == null) return setState(() => _err = 'اختر الصورة أولاً');
          if (!_useImage && _text.text.trim().isEmpty) return setState(() => _err = 'اكتب نص العلامة');
          if (_pages == 'some' && _numbers(_range.text).isEmpty) return setState(() => _err = 'اكتب أرقام الصفحات مثل 1، 3-5');
          Navigator.pop(
              context,
              WatermarkSpec(
                text: _useImage ? '' : _text.text.trim(),
                image: _useImage ? _image : null,
                opacity: _opacity,
                angle: _angle,
                sizePct: _size,
                color: _color,
                tiled: _tiled,
                pages: _selection(_pages, _range.text),
              ));
        },
      );
}

// ---------------- ترقيم الصفحات ----------------

Future<void> numberPdf(BuildContext context) async {
  final files = await _pickPdfs(context);
  if (files.isEmpty || !context.mounted) return;
  final spec = await showModalBottomSheet<PageNumberSpec>(context: context, isScrollControlled: true, builder: (_) => const _NumberSheet());
  if (spec == null || !context.mounted) return;
  final fonts = await loadPdfFonts();
  if (!context.mounted) return;
  await _each(context, files, 'ترقيم الصفحات', 'مرقّم', (b, f, task) => addPageNumbers(b, spec, fonts), changes: [spec.format]);
}

const _sixAnchors = [Anchor.topRight, Anchor.topCenter, Anchor.topLeft, Anchor.bottomRight, Anchor.bottomCenter, Anchor.bottomLeft];

class _NumberSheet extends StatefulWidget {
  const _NumberSheet();
  @override
  State<_NumberSheet> createState() => _NumberSheetState();
}

class _NumberSheetState extends State<_NumberSheet> {
  String _format = 'صفحة {n} من {total}';
  Anchor _anchor = Anchor.bottomCenter;
  final _start = TextEditingController(text: '1');
  double _size = 11;
  bool _skip = false;
  String? _err;

  @override
  void dispose() {
    _start.dispose();
    super.dispose();
  }

  String _sample(String f) => fillPlaceholders(f, n: 3, total: 10);

  @override
  Widget build(BuildContext context) => _sheet(
        context,
        'ترقيم الصفحات',
        [
          const Text('الشكل:', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (var i = 0; i < pageNumberFormats.length; i++)
              ChoiceChip(key: Key('num_fmt_$i'), label: Text(_sample(pageNumberFormats[i])), selected: _format == pageNumberFormats[i], onSelected: (_) => setState(() => _format = pageNumberFormats[i])),
          ]),
          const SizedBox(height: 10),
          const Text('الموضع:', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final a in _sixAnchors) ChoiceChip(key: Key('num_pos_${a.name}'), label: Text(a.label), selected: _anchor == a, onSelected: (_) => setState(() => _anchor = a)),
          ]),
          const SizedBox(height: 10),
          TextField(key: const Key('num_start'), controller: _start, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'يبدأ الترقيم من')),
          _slider('حجم الخط', _size, 7, 20, (v) => setState(() => _size = v.roundToDouble()), '${_size.round()}', div: 13),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _skip,
            onChanged: (v) => setState(() => _skip = v),
            title: const Text('عدم ترقيم الصفحة الأولى (الغلاف)'),
          ),
        ],
        error: _err,
        onGo: () {
          final s = int.tryParse(_start.text.trim().replaceAllMapped(RegExp('[٠-٩]'), (m) => '${m[0]!.codeUnitAt(0) - 0x660}'));
          if (s == null || s < 0) return setState(() => _err = 'اكتب رقم البداية');
          Navigator.pop(context, PageNumberSpec(format: _format, anchor: _anchor, start: s, fontSize: _size, skipFirst: _skip));
        },
      );
}

// ---------------- رأس وتذييل ----------------

Future<void> headerFooterPdf(BuildContext context) async {
  final files = await _pickPdfs(context);
  if (files.isEmpty || !context.mounted) return;
  final spec = await showModalBottomSheet<HeaderFooterSpec>(context: context, isScrollControlled: true, builder: (_) => const _HeaderSheet());
  if (spec == null || !context.mounted) return;
  final fonts = await loadPdfFonts();
  if (!context.mounted) return;
  await _each(context, files, 'رأس وتذييل', 'رأس وتذييل', (b, f, task) {
    final s = HeaderFooterSpec(
      headerRight: spec.headerRight,
      headerCenter: spec.headerCenter,
      headerLeft: spec.headerLeft,
      footerRight: spec.footerRight,
      footerCenter: spec.footerCenter,
      footerLeft: spec.footerLeft,
      fontSize: spec.fontSize,
      line: spec.line,
      skipFirst: spec.skipFirst,
      fileName: baseName(f.name),
    );
    return addHeaderFooter(b, s, fonts);
  });
}

class _HeaderSheet extends StatefulWidget {
  const _HeaderSheet();
  @override
  State<_HeaderSheet> createState() => _HeaderSheetState();
}

class _HeaderSheetState extends State<_HeaderSheet> {
  final _c = {for (final k in ['hr', 'hc', 'hl', 'fr', 'fc', 'fl']) k: TextEditingController()};
  double _size = 10;
  bool _line = true, _skip = false;
  String? _err;

  @override
  void initState() {
    super.initState();
    _c['fc']!.text = 'صفحة {n} من {total}';
  }

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  Widget _three(String title, String p) => LayoutBuilder(builder: (context, box) {
        final cells = [
          for (final (k, label) in const [('r', 'يمين'), ('c', 'وسط'), ('l', 'يسار')]) TextField(key: Key('hf_$p$k'), controller: _c['$p$k'], decoration: InputDecoration(labelText: label, isDense: true)),
        ];
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          // الهاتف: كل خانة بسطر حتى يظهر نصها كاملاً
          if (box.maxWidth < 480)
            for (final c in cells) Padding(padding: const EdgeInsets.only(bottom: 6), child: c)
          else
            Row(children: [for (final (i, c) in cells.indexed) ...[if (i > 0) const SizedBox(width: 6), Expanded(child: c)]]),
        ]);
      });

  @override
  Widget build(BuildContext context) => _sheet(
        context,
        'رأس وتذييل الصفحات',
        [
          _three('الرأس (أعلى الصفحة)', 'h'),
          const SizedBox(height: 12),
          _three('التذييل (أسفل الصفحة)', 'f'),
          _note(context, 'يمكن كتابة: {n} رقم الصفحة، {total} عدد الصفحات، {date} تاريخ اليوم، {name} اسم الملف.'),
          _slider('حجم الخط', _size, 7, 18, (v) => setState(() => _size = v.roundToDouble()), '${_size.round()}', div: 11),
          SwitchListTile(contentPadding: EdgeInsets.zero, value: _line, onChanged: (v) => setState(() => _line = v), title: const Text('خط فاصل')),
          SwitchListTile(contentPadding: EdgeInsets.zero, value: _skip, onChanged: (v) => setState(() => _skip = v), title: const Text('بدون رأس وتذييل في الصفحة الأولى')),
        ],
        error: _err,
        onGo: () {
          final s = HeaderFooterSpec(
            headerRight: _c['hr']!.text,
            headerCenter: _c['hc']!.text,
            headerLeft: _c['hl']!.text,
            footerRight: _c['fr']!.text,
            footerCenter: _c['fc']!.text,
            footerLeft: _c['fl']!.text,
            fontSize: _size,
            line: _line,
            skipFirst: _skip,
          );
          if (s.isEmpty) return setState(() => _err = 'اكتب نصاً واحداً على الأقل');
          Navigator.pop(context, s);
        },
      );
}

// ---------------- توقيع وختم ----------------

/// يجعل الخلفية البيضاء شفافة (لصورة ختم أو توقيع ممسوح).
Uint8List whiteToTransparent(Uint8List bytes, {int threshold = 225}) {
  final src = img.decodeImage(bytes);
  if (src == null) throw const FormatException('تعذّرت قراءة الصورة');
  final out = img.Image(width: src.width, height: src.height, numChannels: 4);
  for (final p in src) {
    final light = p.r >= threshold && p.g >= threshold && p.b >= threshold;
    out.setPixelRgba(p.x, p.y, p.r, p.g, p.b, light ? 0 : p.a);
  }
  return img.encodePng(out);
}

Future<void> signPdf(BuildContext context) async {
  final files = await _pickPdfs(context);
  if (files.isEmpty || !context.mounted) return;
  final spec = await showModalBottomSheet<StampSpec>(context: context, isScrollControlled: true, builder: (_) => const _StampSheet());
  if (spec == null || !context.mounted) return;
  final fonts = await loadPdfFonts();
  if (!context.mounted) return;
  await _each(context, files, 'توقيع وختم', 'موقّع', (b, f, task) => addStamp(b, spec, fonts));
}

class _StampSheet extends StatefulWidget {
  const _StampSheet();
  @override
  State<_StampSheet> createState() => _StampSheetState();
}

class _StampSheetState extends State<_StampSheet> {
  Uint8List? _image;
  String _pages = 'last';
  final _range = TextEditingController();
  Anchor _anchor = Anchor.bottomLeft;
  double _width = 22, _opacity = 1;
  bool _clearWhite = true;
  Uint8List? _raw;
  String? _err;

  @override
  void dispose() {
    _range.dispose();
    super.dispose();
  }

  Future<void> _fromImage() async {
    final f = await pickStoredFiles(context, kinds: {FileKind.image}, multiple: false, title: 'اختر صورة الختم أو التوقيع');
    if (f.isEmpty) return;
    final b = await File(f.first.path).readAsBytes();
    if (!mounted) return;
    _raw = b;
    await _apply();
  }

  Future<void> _apply() async {
    final raw = _raw;
    if (raw == null) return;
    try {
      final clear = _clearWhite;
      final out = clear ? await _clearIso(raw) : raw;
      if (mounted) setState(() => _image = out);
    } catch (e) {
      if (mounted) setState(() => _err = 'تعذّرت قراءة الصورة');
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return _sheet(
      context,
      'توقيع وختم',
      [
        Row(children: [
          Expanded(
            child: OutlinedButton.icon(
              key: const Key('stamp_draw'),
              onPressed: () async {
                final png = await Navigator.push<Uint8List>(context, MaterialPageRoute(builder: (_) => const SignaturePadScreen()));
                if (png != null && mounted) {
                  setState(() {
                    _raw = null;
                    _image = png;
                  });
                }
              },
              icon: const Icon(Icons.draw_rounded),
              label: const Text('ارسم توقيعاً'),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: OutlinedButton.icon(
              key: const Key('stamp_image'),
              onPressed: _fromImage,
              icon: const Icon(Icons.approval_rounded),
              label: const Text('صورة ختم'),
            ),
          ),
        ]),
        if (_image != null)
          Container(
            margin: const EdgeInsets.only(top: 10),
            height: 110,
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: cs.outlineVariant)),
            child: Image.memory(_image!, key: const Key('stamp_preview'), fit: BoxFit.contain),
          ),
        if (_raw != null)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _clearWhite,
            onChanged: (v) {
              setState(() => _clearWhite = v);
              _apply();
            },
            title: const Text('إزالة الخلفية البيضاء'),
          ),
        const SizedBox(height: 10),
        const Text('الموضع:', style: TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final a in Anchor.values) ChoiceChip(key: Key('stamp_pos_${a.name}'), label: Text(a.label), selected: _anchor == a, onSelected: (_) => setState(() => _anchor = a)),
        ]),
        _slider('العرض', _width, 8, 60, (v) => setState(() => _width = v.roundToDouble()), '${_width.round()}٪'),
        _slider('الشفافية', _opacity, 0.2, 1, (v) => setState(() => _opacity = v), '${(_opacity * 100).round()}٪'),
        _PagesPick(mode: _pages, onMode: (v) => setState(() => _pages = v), range: _range),
      ],
      error: _err,
      onGo: () {
        if (_image == null) return setState(() => _err = 'ارسم التوقيع أو اختر صورة الختم');
        if (_pages == 'some' && _numbers(_range.text).isEmpty) return setState(() => _err = 'اكتب أرقام الصفحات مثل 1، 3-5');
        Navigator.pop(context, StampSpec(image: _image!, anchor: _anchor, widthPct: _width, opacity: _opacity, pages: _selection(_pages, _range.text)));
      },
    );
  }
}

// ---------------- ملاحظات ----------------

Future<void> notePdf(BuildContext context) async {
  final files = await _pickPdfs(context, multiple: false);
  if (files.isEmpty || !context.mounted) return;
  final f = files.first;
  final sizes = await pdfPageSizes(await File(f.path).readAsBytes());
  if (!context.mounted) return;
  final r = await showModalBottomSheet<(int, Anchor, String, bool)>(context: context, isScrollControlled: true, builder: (_) => _NoteSheet(pages: sizes.length));
  if (r == null || !context.mounted) return;
  final (page, anchor, text, visible) = r;
  final fonts = await loadPdfFonts();
  if (!context.mounted) return;
  await _each(context, [f], 'إضافة ملاحظة', 'ملاحظة', (b, f0, t0) async {
    final (w, h) = sizes[page];
    const box = 170.0, m = 30.0;
    final al = anchor.alignment;
    // موضع الملاحظة بإحداثيات العرض (الزاوية العليا)
    final x = m + (w - 2 * m - box) * (al.x + 1) / 2, y = m + (h - 2 * m - 60) * (al.y + 1) / 2;
    var out = await addPdfNotes(b, [PdfNote(page, x, y, text)]);
    if (visible) {
      out = await overlayPages(out, (i, count, pw0, ph0) {
        if (i != page) return null;
        return pw.Padding(
          padding: const pw.EdgeInsets.all(m),
          child: pw.Align(
            alignment: al,
            child: pw.Container(
              width: box,
              padding: const pw.EdgeInsets.all(7),
              decoration: pw.BoxDecoration(color: PdfColor.fromInt(0xFFFFF59D), border: pw.Border.all(color: PdfColor.fromInt(0xFFF9A825), width: 0.8)),
              child: pw.Text(text,
                  style: pw.TextStyle(font: fonts.regular, fontSize: 9, wordSpacing: 1.7),
                  textDirection: text.runes.any((c) => c >= 0x0600 && c <= 0x06FF) ? pw.TextDirection.rtl : pw.TextDirection.ltr),
            ),
          ),
        );
      }, theme: fonts.theme);
    }
    return out;
  });
}

class _NoteSheet extends StatefulWidget {
  const _NoteSheet({required this.pages});
  final int pages;
  @override
  State<_NoteSheet> createState() => _NoteSheetState();
}

class _NoteSheetState extends State<_NoteSheet> {
  final _text = TextEditingController(), _page = TextEditingController(text: '1');
  Anchor _anchor = Anchor.topLeft;
  bool _visible = true;
  String? _err;

  @override
  void dispose() {
    _text.dispose();
    _page.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _sheet(
        context,
        'إضافة ملاحظة أو تعليق',
        [
          TextField(key: const Key('note_text'), controller: _text, minLines: 2, maxLines: 5, decoration: const InputDecoration(labelText: 'نص الملاحظة')),
          const SizedBox(height: 8),
          TextField(
            key: const Key('note_page'),
            controller: _page,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(labelText: 'رقم الصفحة', helperText: 'من 1 إلى ${showNumber('${widget.pages}')}'),
          ),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final a in Anchor.values) ChoiceChip(key: Key('note_pos_${a.name}'), label: Text(a.label), selected: _anchor == a, onSelected: (_) => setState(() => _anchor = a)),
          ]),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _visible,
            onChanged: (v) => setState(() => _visible = v),
            title: const Text('إظهار الملاحظة على الصفحة'),
            subtitle: const Text('مربع أصفر يظهر عند الطباعة، إضافة إلى التعليق الذي يظهر في برامج القراءة'),
          ),
        ],
        error: _err,
        onGo: () {
          final p = parsePageRange(_page.text, widget.pages);
          if (_text.text.trim().isEmpty) return setState(() => _err = 'اكتب نص الملاحظة');
          if (p == null || p.length != 1) return setState(() => _err = 'اكتب رقم صفحة واحدة من 1 إلى ${showNumber('${widget.pages}')}');
          Navigator.pop(context, (p.first, _anchor, _text.text.trim(), _visible));
        },
      );
}

// ---------------- استخراج الصور / صور الصفحات ----------------

Future<void> extractPdfImages(BuildContext context) async {
  final files = await _pickPdfs(context);
  if (files.isEmpty || !context.mounted) return;
  final out = await runTask<List<(String, Uint8List)>>(context, 'جارٍ استخراج الصور…', (task) async {
    final res = <(String, Uint8List)>[];
    for (var i = 0; i < files.length; i++) {
      task.check();
      final f = files[i];
      task.update(i, files.length, prettyName(f.name));
      final raws = uniqueImages(await pdfEmbeddedImages(await File(f.path).readAsBytes()));
      for (var k = 0; k < raws.length; k++) {
        final r = raws[k];
        final png = await _rawPngIso(r);
        res.add(('${baseName(f.name)} - صورة ${k + 1} (صفحة ${r.page + 1}).png', png));
      }
    }
    return res;
  });
  if (out == null || !context.mounted) return;
  if (out.isEmpty) return _snack(context, 'لا توجد صور مضمّنة في الملف');
  await deliverOutputs(context, out, op: 'استخراج الصور', changes: ['${counted(out.length, 'صورة')}']);
}

Future<void> pdfToImages(BuildContext context) async {
  final files = await _pickPdfs(context);
  if (files.isEmpty || !context.mounted) return;
  final opts = await showModalBottomSheet<(bool, double, String)>(context: context, isScrollControlled: true, builder: (_) => const _ImagesSheet());
  if (opts == null || !context.mounted) return;
  final (jpg, dpi, range) = opts;
  final out = await runTask<List<(String, Uint8List)>>(context, 'جارٍ تحويل الصفحات إلى صور…', (task) async {
    final res = <(String, Uint8List)>[];
    for (var i = 0; i < files.length; i++) {
      final f = files[i];
      final bytes = await File(f.path).readAsBytes();
      final n = (await pdfPageSizes(bytes)).length;
      final pages = range.trim().isEmpty ? List.generate(n, (k) => k) : (parsePageRange(range, n) ?? const <int>[]);
      for (var k = 0; k < pages.length; k++) {
        task.check();
        task.update(k, pages.length, '${prettyName(f.name)}: صفحة ${showNumber('${pages[k] + 1}')}');
        final im = (await renderPdfPages(bytes, pages: [pages[k]], dpi: dpi)).first;
        final enc = await _encodeIso(im, jpg);
        res.add(('${baseName(f.name)} - صفحة ${pages[k] + 1}.${jpg ? 'jpg' : 'png'}', enc));
      }
    }
    return res;
  });
  if (out == null || !context.mounted) return;
  if (out.isEmpty) return _snack(context, 'لا توجد صفحات بهذه الأرقام');
  await deliverOutputs(context, out, op: 'PDF إلى صور', changes: ['${counted(out.length, 'صورة')}']);
}

class _ImagesSheet extends StatefulWidget {
  const _ImagesSheet();
  @override
  State<_ImagesSheet> createState() => _ImagesSheetState();
}

class _ImagesSheetState extends State<_ImagesSheet> {
  bool _jpg = true;
  double _dpi = 150;
  final _range = TextEditingController();

  @override
  void dispose() {
    _range.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _sheet(
        context,
        'تحويل صفحات PDF إلى صور',
        [
          SegmentedButton<bool>(
            segments: const [ButtonSegment(value: true, label: Text('JPG')), ButtonSegment(value: false, label: Text('PNG'))],
            selected: {_jpg},
            onSelectionChanged: (v) => setState(() => _jpg = v.first),
          ),
          const SizedBox(height: 8),
          Wrap(spacing: 8, children: [
            for (final (d, l) in const [(100.0, 'للعرض 100'), (150.0, 'عادية 150'), (300.0, 'للطباعة 300')])
              ChoiceChip(key: Key('dpi_${d.round()}'), label: Text('$l نقطة/إنش'), selected: _dpi == d, onSelected: (_) => setState(() => _dpi = d)),
          ]),
          const SizedBox(height: 8),
          TextField(key: const Key('img_range'), controller: _range, decoration: const InputDecoration(labelText: 'الصفحات (اختياري)', hintText: 'فارغ = كل الصفحات، أو مثل 1، 3-5')),
          _note(context, 'JPG أصغر حجماً ومناسب للصور، وPNG أوضح للنصوص والجداول.'),
        ],
        onGo: () => Navigator.pop(context, (_jpg, _dpi, _range.text)),
        go: 'تحويل',
      );
}

// ---------------- البحث، القراءة الصوتية، التلخيص ----------------

Future<void> searchPdf(BuildContext context) async {
  final files = await _pickPdfs(context, multiple: false);
  if (files.isEmpty || !context.mounted) return;
  final f = files.first;
  final page = await Navigator.push<int>(context, MaterialPageRoute(builder: (_) => PdfSearchScreen(path: f.path, name: prettyName(f.name))));
  if (page == null || !context.mounted) return;
  await Navigator.push(
      context,
      MaterialPageRoute(
          builder: (_) => Scaffold(appBar: AppBar(title: Text(prettyName(f.name))), body: PdfFileView(path: f.path, name: f.name, initialPage: page))));
}

/// نص الصفحات المطلوبة. فارغ = الملف مصوّر.
Future<(String, StoredFile)?> _textOf(BuildContext context, String what) async {
  final files = await _pickPdfs(context, multiple: false);
  if (files.isEmpty || !context.mounted) return null;
  final f = files.first;
  final pages = await runTask<List<String>>(context, 'جارٍ قراءة نص الملف…', (_) => pdfToText(f.path));
  if (pages == null || !context.mounted) return null;
  final text = pages.join('\n\n').trim();
  if (text.isEmpty) {
    _snack(context, 'هذا الملف مصوَّر ولا يحتوي على نص. حوّله أولاً بأداة «التعرف الضوئي (OCR)» ثم $what الناتج.');
    return null;
  }
  return (text, f);
}

Future<void> readPdfAloud(BuildContext context) async {
  final r = await _textOf(context, 'اقرأ');
  if (r == null || !context.mounted) return;
  final (text, f) = r;
  await Navigator.push(context, MaterialPageRoute(builder: (_) => TtsScreen(initialText: text, title: 'قراءة «${prettyName(f.name)}» صوتياً', fileBase: baseName(f.name))));
}

Future<void> summarizePdf(BuildContext context) async {
  final ai = GroqClient();
  if (!ai.hasKey) return _snack(context, 'التلخيص يحتاج مفتاح الذكاء الاصطناعي، وهو غير موجود في هذه النسخة');
  final r = await _textOf(context, 'لخّص');
  if (r == null || !context.mounted) return;
  final (text, f) = r;
  final opts = await showModalBottomSheet<(SummaryLength, bool)>(context: context, builder: (_) => const _SummarySheet());
  if (opts == null || !context.mounted) return;
  final summary = await runTask<String>(context, 'جارٍ التلخيص…', (task) => summarizeText(ai, text, length: opts.$1, arabic: opts.$2, onProgress: (d, t) {
        task.check();
        task.update(d, t, t > 1 ? 'الجزء ${showNumber('$d')} من ${showNumber('$t')}' : null);
      }));
  if (summary == null || !context.mounted) return;
  final name = '${baseName(f.name)} - ملخص';
  await deliverOutputs(context, [
    ('$name.docx', buildDocx(title: 'ملخص: ${baseName(f.name)}', paragraphs: summary.split('\n'))),
    ('$name.txt', Uint8List.fromList(utf8.encode(summary))),
  ], op: 'تلخيص PDF', changes: [opts.$1.label]);
}

class _SummarySheet extends StatefulWidget {
  const _SummarySheet();
  @override
  State<_SummarySheet> createState() => _SummarySheetState();
}

class _SummarySheetState extends State<_SummarySheet> {
  SummaryLength _len = SummaryLength.medium;
  bool _arabic = true;
  @override
  Widget build(BuildContext context) => _sheet(
        context,
        'تلخيص PDF',
        [
          SegmentedButton<SummaryLength>(
            segments: [for (final l in SummaryLength.values) ButtonSegment(value: l, label: Text(l.label))],
            selected: {_len},
            onSelectionChanged: (v) => setState(() => _len = v.first),
          ),
          SwitchListTile(contentPadding: EdgeInsets.zero, value: _arabic, onChanged: (v) => setState(() => _arabic = v), title: const Text('الملخص بالعربية دائماً'), subtitle: const Text('عند الإيقاف: بلغة الملف نفسه')),
          _note(context, 'يُرسل نص الملف إلى خدمة الذكاء الاصطناعي. لا تستخدمه للوثائق السرية.'),
        ],
        onGo: () => Navigator.pop(context, (_len, _arabic)),
        go: 'تلخيص',
      );
}

// ---------------- التعرف الضوئي وتحسين الممسوح ----------------

/// يقرأ صفحات PDF المصوّرة بقارئ العربي على الجهاز (بدون إنترنت) ويحفظ النص وورد ونصاً.
Future<void> ocrPdfOffline(BuildContext context) async {
  final files = await _pickPdfs(context, multiple: false);
  if (files.isEmpty || !context.mounted) return;
  final engine = await localOcrEngine();
  if (!context.mounted) return;
  if (engine == null) return _snack(context, 'قارئ العربي غير متوفر على هذا الجهاز. استخدم القراءة بالذكاء الاصطناعي.');
  final f = files.first;
  final pages = await runTask<List<String>>(context, 'جارٍ قراءة الصفحات…', (task) async {
    final bytes = await File(f.path).readAsBytes();
    final n = (await pdfPageSizes(bytes)).length;
    final out = <String>[];
    for (var i = 0; i < n; i++) {
      task.check();
      task.update(i, n, 'صفحة ${showNumber('${i + 1}')} من ${showNumber('$n')}');
      final im = (await renderPdfPages(bytes, pages: [i], dpi: 300)).first;
      out.add(await readWholePage(engine, im));
    }
    task.update(n, n);
    return out;
  });
  if (pages == null || !context.mounted) return;
  if (pages.every((p) => p.isEmpty)) return _snack(context, 'لم يُعثر على كتابة مقروءة في الصفحات');
  final name = '${baseName(f.name)} - نص';
  final text = [for (var i = 0; i < pages.length; i++) '— صفحة ${i + 1} —\n${pages[i]}'].join('\n\n');
  await deliverOutputs(context, [
    ('$name.docx', buildDocx(paragraphs: text.split('\n'))),
    ('$name.txt', Uint8List.fromList(utf8.encode(text))),
  ], op: 'التعرف الضوئي', changes: ['${counted(pages.length, 'صفحة')}']);
}

Future<void> enhanceScannedPdf(BuildContext context) async {
  final files = await _pickPdfs(context);
  if (files.isEmpty || !context.mounted) return;
  final opts = await showModalBottomSheet<(ScanLook, bool)>(context: context, isScrollControlled: true, builder: (_) => const _EnhanceSheet());
  if (opts == null || !context.mounted) return;
  final (look, deskew) = opts;
  await _each(context, files, 'تحسين الصفحات الممسوحة', 'محسّن', (b, f, task) async {
    final sizes = await pdfPageSizes(b);
    final imgs = <Uint8List>[];
    for (var i = 0; i < sizes.length; i++) {
      task.check();
      task.update(i, sizes.length, '${prettyName(f.name)}: صفحة ${showNumber('${i + 1}')} من ${showNumber('${sizes.length}')}');
      final page = (await renderPdfPages(b, pages: [i], dpi: 200)).first;
      final (bytes, _) = await enhanceScanPage(page, look: look, deskew: deskew);
      imgs.add(bytes);
    }
    return pagesFromImages(imgs, sizes);
  }, changes: [if (deskew) 'تصحيح الميلان', switch (look) { ScanLook.color => 'ملوّن', ScanLook.gray => 'رمادي', ScanLook.bw => 'أبيض وأسود' }]);
}

class _EnhanceSheet extends StatefulWidget {
  const _EnhanceSheet();
  @override
  State<_EnhanceSheet> createState() => _EnhanceSheetState();
}

class _EnhanceSheetState extends State<_EnhanceSheet> {
  ScanLook _look = ScanLook.gray;
  bool _deskew = true;
  @override
  Widget build(BuildContext context) => _sheet(
        context,
        'تحسين الصفحات الممسوحة',
        [
          SegmentedButton<ScanLook>(
            segments: const [
              ButtonSegment(value: ScanLook.color, label: Text('ملوّن')),
              ButtonSegment(value: ScanLook.gray, label: Text('رمادي')),
              ButtonSegment(value: ScanLook.bw, label: Text('أبيض وأسود')),
            ],
            selected: {_look},
            onSelectionChanged: (v) => setState(() => _look = v.first),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _deskew,
            onChanged: (v) => setState(() => _deskew = v),
            title: const Text('تصحيح ميلان الصفحات'),
            subtitle: const Text('يعدّل الأسطر المائلة حتى 6 درجات'),
          ),
          _note(context, 'يرفع وضوح الكتابة ويبيّض الخلفية الرمادية. الناتج صور صفحات، فاستخدم «التعرف الضوئي» بعده إن أردت نصاً. لتدوير صفحة مقلوبة استخدم «ترتيب وحذف وتدوير».'),
        ],
        onGo: () => Navigator.pop(context, (_look, _deskew)),
        go: 'تحسين',
      );
}
