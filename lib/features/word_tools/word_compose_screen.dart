import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/convert/fonts.dart';
import '../../core/errors.dart';
import '../../core/file_kind.dart';
import '../../core/file_store.dart';
import '../../core/word/word_compose.dart';
import '../../core/word/word_tools.dart' show docxMerge;
import '../common/output.dart';
import '../common/pick.dart';
import '../reader/viewers.dart' show PdfFileView;
import '../../core/ar_text.dart';
import '../common/ui.dart' show OnBar;
import '../common/danger.dart';

/// إنشاء مستند وورد جديد قطعة قطعة (عنوان، فقرة، قائمة، جدول، صورة، خط، مربع، فاصل صفحة)،
/// أو إضافة هذه القطع إلى نهاية مستند موجود ([target]).
class WordComposeScreen extends StatefulWidget {
  const WordComposeScreen({super.key, this.target});
  final StoredFile? target;

  @override
  State<WordComposeScreen> createState() => _WordComposeScreenState();
}

const fontChoices = ['Arial', 'Times New Roman', 'Simplified Arabic', 'Traditional Arabic', 'Calibri', 'Tahoma', 'Sakkal Majalla'];

class _WordComposeScreenState extends State<WordComposeScreen> {
  final _blocks = <WBlock>[];
  final _undo = <List<WBlock>>[];
  String _font = 'Arial';
  double _size = 13;
  bool _landscape = false;
  String _paper = 'A4';
  double _margin = 2.5;
  String _name = 'مستند جديد';

  static const _papers = {'A4': (11906, 16838), 'A5': (8391, 11906), 'Letter': (12240, 15840)};

  void _change(void Function() f) {
    _undo.add(List.of(_blocks));
    if (_undo.length > 40) _undo.removeAt(0);
    setState(f);
  }

  WDocSpec get _spec => WDocSpec(
        blocks: _blocks,
        font: _font,
        sizePt: _size,
        landscape: _landscape,
        paper: _papers[_paper]!,
        marginsCm: (_margin, _margin, _margin, _margin),
      );

  Future<Uint8List> _build() async {
    final doc = buildComposedDocx(_spec);
    final t = widget.target;
    if (t == null) return doc;
    return docxMerge([await File(t.path).readAsBytes(), doc], pageBreak: false);
  }

  Future<void> _save() async {
    if (_blocks.isEmpty) return _snack('أضف قطعة واحدة على الأقل');
    try {
      final b = await _build();
      if (!mounted) return;
      final t = widget.target;
      await deliverOutputs(context, [(t == null ? '${_name.trim().isEmpty ? 'مستند جديد' : _name.trim()}.docx' : '${baseName(t.name)} (مع إضافات).docx', b)],
          op: t == null ? 'إنشاء مستند وورد' : 'إضافة إلى مستند', changes: [counted(_blocks.length, 'قطعة')]);
    } catch (e) {
      _snack('تعذّر بناء الملف: ${friendlyError(e)}');
    }
  }

  Future<void> _preview() async {
    if (_blocks.isEmpty) return _snack('أضف قطعة واحدة على الأقل');
    final pdf = await runTask<String>(context, 'جارٍ تجهيز المعاينة…', (task) async {
      final b = await _build();
      final p = await wordToPdfBytes(b);
      final f = File('${(await getTemporaryDirectory()).path}${Platform.pathSeparator}nexa_preview_${DateTime.now().millisecondsSinceEpoch}.pdf');
      await f.writeAsBytes(p);
      return f.path;
    });
    if (pdf == null || !mounted) return;
    await Navigator.push(
        context,
        MaterialPageRoute(
            builder: (_) => Scaffold(
                  appBar: AppBar(title: const Text('معاينة')),
                  body: PdfFileView(path: pdf, name: 'معاينة.pdf'),
                )));
  }

  void _snack(String t) => messengerOf(mounted ? context : null)?.showSnackBar(SnackBar(content: Text(t)));

  Future<void> _add(String kind, {int? at, WBlock? edit}) async {
    final b = await _editBlock(context, kind, edit);
    if (b == null) return;
    _change(() {
      if (at != null) {
        _blocks[at] = b;
      } else {
        _blocks.add(b);
      }
    });
  }

  static String kindOf(WBlock b) => switch (b) {
        WHeading() => 'heading',
        WPara() => 'para',
        WList() => 'list',
        WTable() => 'table',
        WImage() => 'image',
        WPageBreak() => 'break',
        WLine() => 'line',
        WBox() => 'box',
      };

  static const kinds = [
    ('heading', Icons.title_rounded, 'عنوان'),
    ('para', Icons.notes_rounded, 'فقرة'),
    ('list', Icons.format_list_bulleted_rounded, 'قائمة'),
    ('table', Icons.table_chart_rounded, 'جدول'),
    ('image', Icons.image_rounded, 'صورة'),
    ('box', Icons.crop_square_rounded, 'مربع ملاحظة'),
    ('line', Icons.horizontal_rule_rounded, 'خط فاصل'),
    ('break', Icons.insert_page_break_rounded, 'صفحة جديدة'),
  ];

  String _summary(WBlock b) => switch (b) {
        WHeading() => 'عنوان ${b.level}: ${b.text}',
        WPara() => b.text,
        WList() => '${b.numbered ? 'قائمة مرقمة' : 'قائمة نقطية'}: ${b.items.join('، ')}',
        WTable() => 'جدول ${counted(b.rows.length, 'صف')}، ${counted(b.rows.isEmpty ? 0 : b.rows.first.length, 'عمود')}',
        WImage() => 'صورة بعرض ${b.widthPct.round()}٪',
        WPageBreak() => 'صفحة جديدة',
        WLine() => 'خط فاصل',
        WBox() => 'مربع: ${b.text}',
      };

  Future<void> _settings() async {
    final nameCtl = TextEditingController(text: _name);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          void up(void Function() f) {
            setS(f);
            setState(() {});
          }

          return SafeArea(
            child: Padding(
              padding: EdgeInsets.fromLTRB(18, 0, 18, 18 + MediaQuery.viewInsetsOf(ctx).bottom),
              child: SingleChildScrollView(
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text('إعدادات المستند', style: Theme.of(ctx).textTheme.titleLarge),
                  const SizedBox(height: 10),
                  if (widget.target == null)
                    TextField(
                      controller: nameCtl,
                      decoration: const InputDecoration(labelText: 'اسم الملف'),
                      onChanged: (v) => _name = v,
                    ),
                  const SizedBox(height: 10),
                  const Text('الخط:', style: TextStyle(fontWeight: FontWeight.w700)),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final f in fontChoices) ChoiceChip(label: Text(f), selected: _font == f, onSelected: (_) => up(() => _font = f)),
                  ]),
                  Row(children: [
                    const SizedBox(width: 90, child: Text('حجم النص')),
                    Expanded(child: Slider(min: 9, max: 20, divisions: 11, value: _size, onChanged: (v) => up(() => _size = v))),
                    Text('${_size.round()}'),
                  ]),
                  if (widget.target == null) ...[
                    const Text('الورق:', style: TextStyle(fontWeight: FontWeight.w700)),
                    Wrap(spacing: 8, children: [
                      for (final p in _papers.keys) ChoiceChip(label: Text(p), selected: _paper == p, onSelected: (_) => up(() => _paper = p)),
                      ChoiceChip(label: const Text('أفقي'), selected: _landscape, onSelected: (v) => up(() => _landscape = v)),
                    ]),
                    Row(children: [
                      const SizedBox(width: 90, child: Text('الهوامش')),
                      Expanded(child: Slider(min: 1, max: 4, divisions: 12, value: _margin, onChanged: (v) => up(() => _margin = v))),
                      Text('${_margin.toStringAsFixed(2)} سم'),
                    ]),
                  ] else
                    const Text('عند الإضافة إلى مستند موجود تبقى أوراقه وهوامشه كما هي، والخط والحجم يخصّان القطع الجديدة.', style: TextStyle(fontSize: 12.5)),
                  const SizedBox(height: 8),
                  FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('تم')),
                ]),
              ),
            ),
          );
        },
      ),
    );
    disposeSoon(nameCtl);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.target == null ? 'مستند سريع' : 'إضافة إلى ${prettyName(widget.target!.name)}', maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          OnBar(child: IconButton(
            key: const Key('compose_undo'),
            tooltip: 'تراجع خطوة واحدة',
            onPressed: _undo.isEmpty ? null : () => setState(() => _blocks..clear()..addAll(_undo.removeLast())),
            icon: const Icon(Icons.undo_rounded),
          )),
          IconButton(key: const Key('compose_settings'), tooltip: 'الخط والحجم والورق والهوامش', onPressed: _settings, icon: const Icon(Icons.tune_rounded)),
          IconButton(key: const Key('compose_preview'), tooltip: 'معاينة الشكل قبل الحفظ', onPressed: _preview, icon: const Icon(Icons.visibility_rounded)),
          IconButton(key: const Key('compose_save'), tooltip: 'حفظ ملف وورد', onPressed: _save, icon: const Icon(Icons.save_rounded)),
        ],
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
          child: Wrap(spacing: 8, runSpacing: 8, children: [
            for (final (k, icon, label) in kinds)
              ActionChip(key: Key('compose_add_$k'), avatar: Icon(icon, size: 18), label: Text(label), tooltip: 'إضافة $label في النهاية', onPressed: () => _add(k)),
          ]),
        ),
        const Divider(height: 1),
        Expanded(
          child: _blocks.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(28),
                    child: Text('ابدأ بإضافة عنوان أو فقرة من الأزرار في الأعلى.\nاسحب أي قطعة من ☰ لتغيير مكانها، واضغطها لتعديلها.',
                        textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant, height: 1.8)),
                  ),
                )
              : ReorderableListView.builder(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 80),
                  itemCount: _blocks.length,
                  onReorder: (a, b) => _change(() {
                    final x = _blocks.removeAt(a);
                    _blocks.insert(b > a ? b - 1 : b, x);
                  }),
                  itemBuilder: (_, i) {
                    final b = _blocks[i];
                    final k = kinds.firstWhere((x) => x.$1 == kindOf(b));
                    return Card(
                      key: ObjectKey(b),
                      margin: const EdgeInsets.symmetric(vertical: 4),
                      child: ListTile(
                        key: Key('compose_block_$i'),
                        leading: Icon(k.$2),
                        title: Text(_summary(b), maxLines: 2, overflow: TextOverflow.ellipsis),
                        onTap: (b is WPageBreak || b is WLine) ? null : () => _add(kindOf(b), at: i, edit: b),
                        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                          IconButton(
                            tooltip: 'حذف هذه القطعة',
                            onPressed: () => askEditorDelete(context, 'هذه القطعة', () => _change(() => _blocks.removeAt(i))),
                            icon: const DangerIcon(Icons.delete_outline_rounded),
                          ),
                          ReorderableDragStartListener(index: i, child: const Icon(Icons.drag_handle_rounded)),
                        ]),
                      ),
                    );
                  },
                ),
        ),
      ]),
    );
  }
}

/// نافذة تعديل قطعة. ترجع null عند الإلغاء.
Future<WBlock?> _editBlock(BuildContext context, String kind, WBlock? old) async {
  // كائن جديد لكل قطعة (مفتاح القائمة يعتمد عليه)
  // ignore: prefer_const_constructors
  if (kind == 'break') return WPageBreak();
  // ignore: prefer_const_constructors
  if (kind == 'line') return WLine();
  if (kind == 'image') {
    final f = await pickStoredFiles(context, kinds: {FileKind.image}, multiple: false, title: 'اختر الصورة');
    if (f.isEmpty || !context.mounted) return old;
    final bytes = await File(f.first.path).readAsBytes();
    if (!context.mounted) return null;
    var w = old is WImage ? old.widthPct : 60.0;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: const Text('عرض الصورة'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            SizedBox(height: 120, child: Image.memory(bytes, fit: BoxFit.contain)),
            Slider(min: 10, max: 100, divisions: 18, value: w, onChanged: (v) => setD(() => w = v)),
            Text('${w.round()}٪ من عرض الصفحة'),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            FilledButton(key: const Key('compose_ok'), onPressed: () => Navigator.pop(ctx, true), child: const Text('إضافة')),
          ],
        ),
      ),
    );
    return ok == true ? WImage(bytes, widthPct: w) : null;
  }
  return showModalBottomSheet<WBlock>(context: context, isScrollControlled: true, builder: (_) => _BlockSheet(kind: kind, old: old));
}

class _BlockSheet extends StatefulWidget {
  const _BlockSheet({required this.kind, this.old});
  final String kind;
  final WBlock? old;
  @override
  State<_BlockSheet> createState() => _BlockSheetState();
}

class _BlockSheetState extends State<_BlockSheet> {
  final _text = TextEditingController();
  int _level = 1;
  bool _bold = false, _italic = false, _underline = false, _numbered = false, _header = true;
  WAlign _align = WAlign.start;
  int? _color;
  int _rows = 3, _cols = 3;
  List<List<TextEditingController>> _cells = [];
  String? _err;

  @override
  void initState() {
    super.initState();
    final o = widget.old;
    switch (o) {
      case WHeading():
        _text.text = o.text;
        _level = o.level;
      case WPara():
        _text.text = o.text;
        _bold = o.bold;
        _italic = o.italic;
        _underline = o.underline;
        _align = o.align;
        _color = o.color;
      case WList():
        _text.text = o.items.join('\n');
        _numbered = o.numbered;
      case WBox():
        _text.text = o.text;
      case WTable():
        _rows = o.rows.length;
        _cols = o.rows.isEmpty ? 1 : o.rows.first.length;
        _header = o.header;
        _cells = [for (final r in o.rows) [for (var c = 0; c < _cols; c++) TextEditingController(text: c < r.length ? r[c] : '')]];
      default:
        break;
    }
    if (widget.kind == 'table' && _cells.isEmpty) _resize();
  }

  void _resize() {
    final old = _cells;
    _cells = [
      for (var r = 0; r < _rows; r++) [for (var c = 0; c < _cols; c++) r < old.length && c < old[r].length ? old[r][c] : TextEditingController()]
    ];
  }

  @override
  void dispose() {
    _text.dispose();
    for (final r in _cells) {
      for (final c in r) {
        c.dispose();
      }
    }
    super.dispose();
  }

  WBlock? _result() {
    final t = _text.text.trim();
    switch (widget.kind) {
      case 'heading':
        return t.isEmpty ? null : WHeading(t, level: _level);
      case 'para':
        return t.isEmpty ? null : WPara(_text.text.trimRight(), bold: _bold, italic: _italic, underline: _underline, align: _align, color: _color);
      case 'list':
        final items = t.split('\n').map((x) => x.trim()).where((x) => x.isNotEmpty).toList();
        return items.isEmpty ? null : WList(items, numbered: _numbered);
      case 'box':
        return t.isEmpty ? null : WBox(t);
      case 'table':
        return WTable([for (final r in _cells) [for (final c in r) c.text.trim()]], header: _header);
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final k = widget.kind;
    final title = const {'heading': 'عنوان', 'para': 'فقرة', 'list': 'قائمة', 'box': 'مربع ملاحظة', 'table': 'جدول'}[k]!;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(18, 0, 18, 18 + MediaQuery.viewInsetsOf(context).bottom),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(title, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 10),
            if (k != 'table')
              TextField(
                key: const Key('block_text'),
                controller: _text,
                autofocus: true,
                minLines: k == 'heading' ? 1 : 3,
                maxLines: k == 'heading' ? 2 : 10,
                decoration: InputDecoration(labelText: k == 'list' ? 'العناصر (كل عنصر في سطر)' : 'النص'),
              ),
            if (k == 'heading')
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: SegmentedButton<int>(
                  segments: const [ButtonSegment(value: 1, label: Text('رئيسي')), ButtonSegment(value: 2, label: Text('فرعي')), ButtonSegment(value: 3, label: Text('صغير'))],
                  selected: {_level},
                  onSelectionChanged: (v) => setState(() => _level = v.first),
                ),
              ),
            if (k == 'para') ...[
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                FilterChip(label: const Text('غامق'), selected: _bold, onSelected: (v) => setState(() => _bold = v)),
                FilterChip(label: const Text('مائل'), selected: _italic, onSelected: (v) => setState(() => _italic = v)),
                FilterChip(label: const Text('تحته خط'), selected: _underline, onSelected: (v) => setState(() => _underline = v)),
              ]),
              const SizedBox(height: 8),
              SegmentedButton<WAlign>(
                segments: const [
                  ButtonSegment(value: WAlign.start, label: Text('بداية السطر')),
                  ButtonSegment(value: WAlign.center, label: Text('الوسط')),
                  ButtonSegment(value: WAlign.justify, label: Text('ضبط')),
                ],
                selected: {_align},
                onSelectionChanged: (v) => setState(() => _align = v.first),
              ),
              const SizedBox(height: 8),
              Wrap(spacing: 8, children: [
                for (final (c, l) in const [(null, 'تلقائي'), (0xFFC62828, 'أحمر'), (0xFF1565C0, 'أزرق'), (0xFF2E7D32, 'أخضر')])
                  ChoiceChip(label: Text(l), selected: _color == c, onSelected: (_) => setState(() => _color = c)),
              ]),
            ],
            if (k == 'list')
              SwitchListTile(contentPadding: EdgeInsets.zero, value: _numbered, onChanged: (v) => setState(() => _numbered = v), title: const Text('مرقمة 1، 2، 3')),
            if (k == 'table') ...[
              Row(children: [
                const Text('الصفوف'),
                IconButton(tooltip: 'صف أقل', onPressed: _rows > 1 ? () => setState(() { _rows--; _resize(); }) : null, icon: const Icon(Icons.remove_rounded)),
                Text('$_rows'),
                IconButton(tooltip: 'صف أكثر', onPressed: _rows < 40 ? () => setState(() { _rows++; _resize(); }) : null, icon: const Icon(Icons.add_rounded)),
                const SizedBox(width: 12),
                const Text('الأعمدة'),
                IconButton(tooltip: 'عمود أقل', onPressed: _cols > 1 ? () => setState(() { _cols--; _resize(); }) : null, icon: const Icon(Icons.remove_rounded)),
                Text('$_cols'),
                IconButton(tooltip: 'عمود أكثر', onPressed: _cols < 10 ? () => setState(() { _cols++; _resize(); }) : null, icon: const Icon(Icons.add_rounded)),
              ]),
              SwitchListTile(contentPadding: EdgeInsets.zero, value: _header, onChanged: (v) => setState(() => _header = v), title: const Text('الصف الأول عناوين')),
              for (var r = 0; r < _rows; r++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(children: [
                    for (var c = 0; c < _cols; c++)
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 2),
                          child: TextField(
                            key: Key('cell_${r}_$c'),
                            controller: _cells[r][c],
                            decoration: InputDecoration(isDense: true, hintText: r == 0 && _header ? 'عنوان' : ''),
                          ),
                        ),
                      ),
                  ]),
                ),
            ],
            if (_err != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(_err!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
            const SizedBox(height: 12),
            FilledButton.icon(
              key: const Key('compose_ok'),
              onPressed: () {
                final r = _result();
                if (r == null) return setState(() => _err = 'اكتب النص أولاً');
                Navigator.pop(context, r);
              },
              icon: const Icon(Icons.check_rounded),
              label: Text(widget.old == null ? 'إضافة' : 'حفظ التعديل'),
            ),
          ]),
        ),
      ),
    );
  }
}
