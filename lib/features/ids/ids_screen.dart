import 'dart:typed_data';

import 'package:flutter/material.dart';
import '../common/ui.dart';
import 'package:printing/printing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/ids/id_pdf.dart';
import '../../core/ids/layout.dart';
import '../../core/ids/templates.dart';
import '../../core/output_style.dart' show westernDigits;
import '../common/output.dart';
import '../common/pick.dart' show disposeSoon;
import 'scan_editor.dart';
import '../../core/ar_text.dart';
import '../common/danger.dart';

/// دقة الصور المجهزة للطباعة (300 نقطة بالإنج = جودة طباعة).
int pxForMm(double mm) => (mm / 25.4 * 300).round();

/// قسم المستمسكات: يجمع الطباعة والماسح والصور الشخصية والقوالب.
class IdsScreen extends StatelessWidget {
  const IdsScreen({super.key, this.start = 0});
  final int start;

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 3,
      initialIndex: start,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('المستمسكات'),
          bottom: const TabBar(tabs: [
            Tab(icon: Icon(Icons.badge_rounded), text: 'طباعة'),
            Tab(icon: Icon(Icons.portrait_rounded), text: 'صور شخصية'),
            Tab(icon: Icon(Icons.straighten_rounded), text: 'القوالب'),
          ]),
        ),
        body: const TabBarView(children: [_PrintTab(), _PhotosTab(), _TemplatesTab()]),
      ),
    );
  }
}

class _Entry {
  _Entry(this.template, this.front, this.back, this.copies);
  final IdTemplate template;
  final Uint8List front;
  final Uint8List? back;
  int copies;
}

Future<List<IdTemplate>> _templates() async => TemplateStore(await SharedPreferences.getInstance()).all();

// ======================= طباعة المستمسكات =======================
class _PrintTab extends StatefulWidget {
  const _PrintTab();
  @override
  State<_PrintTab> createState() => _PrintTabState();
}

class _PrintTabState extends State<_PrintTab> with AutomaticKeepAliveClientMixin {
  final _entries = <_Entry>[];
  LayoutMode _mode = LayoutMode.sameSide;
  bool _guides = true;

  @override
  bool get wantKeepAlive => true;

  Future<void> _add() async {
    final all = (await _templates()).where((t) => t.kind != TemplateKind.photo).toList();
    if (!mounted) return;
    final t = await showDialog<IdTemplate>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('نوع المستمسك'),
        children: [
          for (final t in all)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, t),
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(t.name),
                subtitle: Text('${t.sizeLabel}${t.twoSided ? ' • وجهين' : ''}${t.note != null ? '\n${t.note}' : ''}'),
              ),
            ),
        ],
      ),
    );
    if (t == null || !mounted) return;
    final front = await _capture(t, 'الوجه');
    if (front == null || !mounted) return;
    Uint8List? back;
    if (t.twoSided) {
      back = await _capture(t, 'الظهر');
      if (!mounted) return;
    }
    setState(() => _entries.add(_Entry(t, front, back, 1)));
  }

  Future<Uint8List?> _capture(IdTemplate t, String side) async {
    final got = await acquireImage(context);
    if (got == null || !mounted) return null;
    return Navigator.push<Uint8List>(
      context,
      MaterialPageRoute(
        builder: (_) => ScanEditor(
          bytes: got.$1,
          alreadyCropped: got.$2,
          aspect: t.aspect,
          outWidthPx: pxForMm(t.widthMm),
          title: '${t.name} - $side',
        ),
      ),
    );
  }

  Future<Uint8List> _buildPdf() {
    final items = [for (final e in _entries) LayoutItem(w: e.template.widthMm, h: e.template.heightMm, twoSided: e.back != null, copies: e.copies)];
    final layout = layoutItems(items, mode: _mode);
    return buildSheetPdf(layout, [for (final e in _entries) (e.front, e.back)], cutGuides: _guides);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final cards = [
        for (final e in _entries)
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Row(children: [
                SizedBox(width: 90, child: AspectRatio(aspectRatio: e.template.aspect, child: Image.memory(e.front, fit: BoxFit.cover))),
                const SizedBox(width: 6),
                if (e.back != null)
                  SizedBox(width: 90, child: AspectRatio(aspectRatio: e.template.aspect, child: Image.memory(e.back!, fit: BoxFit.cover))),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(e.template.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                    Text(e.template.sizeLabel, style: Theme.of(context).textTheme.bodySmall),
                    Row(children: [
                      IconButton(tooltip: 'إنقاص عدد النسخ', 
                        icon: const Icon(Icons.remove_circle_outline_rounded),
                        onPressed: e.copies > 1 ? () => setState(() => e.copies--) : null,
                      ),
                      Text('${counted(e.copies, 'نسخة')}'),
                      IconButton(tooltip: 'زيادة عدد النسخ', 
                        icon: const Icon(Icons.add_circle_outline_rounded),
                        onPressed: e.copies < 20 ? () => setState(() => e.copies++) : null,
                      ),
                    ]),
                  ]),
                ),
                IconButton(tooltip: 'حذف المستمسك من القائمة', icon: const DangerIcon(Icons.delete_outline_rounded), onPressed: () async {
                  if (await confirmDanger(context, title: 'حذف المستمسك من القائمة؟', note: 'يمكنك إرجاعه بزر «تراجع» بعد الحذف.') && context.mounted) removeWithUndo(context, _entries, _entries.indexOf(e), () => setState(() {}), message: 'حُذف المستمسك من القائمة');
                }),
              ]),
            ),
          ),
    ];
    return WideSplit(
      side: [
        FilledButton.icon(icon: const Icon(Icons.add_a_photo_rounded), label: const Text('إضافة مستمسك'), onPressed: _add),
        const SizedBox(height: 8),
        if (_entries.isNotEmpty) ...[
          const SizedBox(height: 8),
          SegmentedButton<LayoutMode>(
            segments: const [
              ButtonSegment(value: LayoutMode.sameSide, label: Text('الوجه والظهر في صفحة واحدة')),
              ButtonSegment(value: LayoutMode.duplex, label: Text('على وجهي الورقة')),
            ],
            selected: {_mode},
            onSelectionChanged: (s) => setState(() => _mode = s.first),
          ),
          if (_mode == LayoutMode.duplex)
            const Padding(
              padding: EdgeInsets.all(8),
              child: Text('اطبع على الوجهين واختر "قلب من الحافة الطويلة". يُطبع الظهر في مكان الوجه نفسه تماماً، فيتطابقان عند القص.',
                  style: TextStyle(height: 1.6)),
            ),
          SwitchListTile(
            value: _guides,
            onChanged: (v) => setState(() => _guides = v),
            title: const Text('خطوط قص خفيفة'),
          ),
          const Text('⚠️ في نافذة الطباعة اجعل الحجم "100%" أو "الحجم الفعلي" (وليس ملاءمة للصفحة) ليكون القياس حقيقياً.',
              style: TextStyle(height: 1.6)),
          const SizedBox(height: 8),
          FilledButton.icon(
            icon: const Icon(Icons.print_rounded),
            label: const Text('معاينة وطباعة'),
            onPressed: () async {
              final bytes = await _buildPdf();
              if (!context.mounted) return;
              Navigator.push(context, MaterialPageRoute(builder: (_) => PrintPreview(bytes: bytes, name: 'مستمسكات.pdf')));
            },
          ),
        ],
      ],
      main: [if (cards.isNotEmpty) TileGrid(minWidth: 380, children: cards)],
      empty: const EmptyPanel(
        icon: Icons.badge_rounded,
        title: 'طباعة المستمسكات بقياسها الحقيقي',
        subtitle: 'البطاقة الوطنية، السكن، التموينية، تأييد السكن، الهوية العسكرية...',
        cards: [
          InfoTile(icon: Icons.crop_free_rounded, title: 'الحواف تلقائياً', text: 'على الهاتف يكتشف الماسح حواف البطاقة ويصحح الميلان'),
          InfoTile(icon: Icons.straighten_rounded, title: 'القياس الحقيقي', text: 'تختار الوضوح، وتُطبع بقياسها على A4'),
          InfoTile(icon: Icons.lock_rounded, title: 'على جهازك', text: 'كل المعالجة على جهازك، ولا يُرسل شيء إلى أي مكان'),
        ],
      ),
    );
  }
}

/// معاينة PDF مع طباعة ومشاركة وحفظ.
class PrintPreview extends StatelessWidget {
  const PrintPreview({super.key, required this.bytes, required this.name});
  final Uint8List bytes;
  final String name;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('معاينة'),
        actions: [
          IconButton(
            tooltip: 'حفظ في نيكسا',
            icon: const Icon(Icons.save_rounded),
            onPressed: () => deliverOutputs(context, [(name, bytes)], title: 'حُفظ ✅'),
          ),
        ],
      ),
      body: Directionality(
        textDirection: TextDirection.ltr,
        child: PdfPreview(
          build: (_) async => bytes,
          pdfFileName: name,
          canChangePageFormat: false,
          canChangeOrientation: false,
          canDebug: false,
          allowPrinting: true,
          allowSharing: true,
        ),
      ),
    );
  }
}

// ======================= الصور الشخصية =======================
class _PhotosTab extends StatefulWidget {
  const _PhotosTab();
  @override
  State<_PhotosTab> createState() => _PhotosTabState();
}

class _PhotosTabState extends State<_PhotosTab> with AutomaticKeepAliveClientMixin {
  IdTemplate? _t;
  Uint8List? _photo;
  int _copies = 8;
  String _paper = 'a4';

  @override
  bool get wantKeepAlive => true;

  Future<void> _pick() async {
    final all = (await _templates()).where((t) => t.kind == TemplateKind.photo).toList();
    if (!mounted) return;
    final t = await showDialog<IdTemplate>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('قياس الصورة'),
        children: [
          for (final t in all)
            SimpleDialogOption(onPressed: () => Navigator.pop(ctx, t), child: Text('${t.name}  (${t.sizeLabel})')),
        ],
      ),
    );
    if (t == null || !mounted) return;
    final got = await acquireImage(context, allowScanner: false);
    if (got == null || !mounted) return;
    final out = await Navigator.push<Uint8List>(
      context,
      MaterialPageRoute(
        builder: (_) => ScanEditor(
          bytes: got.$1,
          aspect: t.aspect,
          outWidthPx: pxForMm(t.widthMm),
          photoMode: true,
          title: t.name,
        ),
      ),
    );
    if (out != null && mounted) setState(() {
      _t = t;
      _photo = out;
    });
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final t = _t, photo = _photo;
    return WideSplit(
      side: [
        FilledButton.icon(icon: const Icon(Icons.portrait_rounded), label: Text(photo == null ? 'اختر صورة' : 'تغيير الصورة'), onPressed: _pick),
        if (photo != null && t != null) ...[
          const SizedBox(height: 12),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            IconButton(tooltip: 'إنقاص عدد النسخ', icon: const Icon(Icons.remove_circle_outline_rounded), onPressed: _copies > 1 ? () => setState(() => _copies--) : null),
            Text('${counted(_copies, 'نسخة')}', style: const TextStyle(fontSize: 18)),
            IconButton(tooltip: 'زيادة عدد النسخ', icon: const Icon(Icons.add_circle_outline_rounded), onPressed: _copies < 60 ? () => setState(() => _copies++) : null),
          ]),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'a4', label: Text('ورقة A4')),
              ButtonSegment(value: '4x6', label: Text('ورق صور 10\u200E×\u200E15')),
            ],
            selected: {_paper},
            onSelectionChanged: (s) => setState(() => _paper = s.first),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            icon: const Icon(Icons.print_rounded),
            label: const Text('معاينة وطباعة'),
            onPressed: () async {
              final small = _paper == '4x6';
              final layout = layoutItems(
                [LayoutItem(w: t.widthMm, h: t.heightMm, copies: _copies)],
                pageW: small ? 102 : 210,
                pageH: small ? 152 : 297,
                margin: small ? 4 : 10,
                gap: 3,
              );
              final bytes = await buildSheetPdf(layout, [(photo, null)]);
              if (!context.mounted) return;
              Navigator.push(context, MaterialPageRoute(builder: (_) => PrintPreview(bytes: bytes, name: 'صور شخصية.pdf')));
            },
          ),
          const Padding(
            padding: EdgeInsets.all(8),
            child: Text('لإزالة الخلفية أو تغيير لونها استخدم «إزالة الخلفية واستبدالها» في قسم الصور، ثم اختر الصورة الناتجة هنا.', style: TextStyle(height: 1.6)),
          ),
        ],
      ],
      main: [
        if (photo != null && t != null) ...[
          const SizedBox(height: 12),
          Center(child: SizedBox(width: 220, child: AspectRatio(aspectRatio: t.aspect, child: Image.memory(photo, fit: BoxFit.cover)))),
          const SizedBox(height: 8),
          Center(child: Text('${t.name} • ${t.sizeLabel}')),
        ],
      ],
      empty: const EmptyPanel(
        icon: Icons.portrait_rounded,
        title: 'الصور الشخصية',
        subtitle: 'اختر صورة، وحدد عدد النسخ والورق، وتُطبع بالقياس الحقيقي.',
        cards: [
          InfoTile(icon: Icons.description_rounded, title: 'ورقة A4', text: 'عدة نسخ مرتبة على الورقة'),
          InfoTile(icon: Icons.photo_size_select_actual_rounded, title: 'ورق صور 10\u200E×\u200E15', text: 'لطابعات الصور'),
        ],
      ),
    );
  }
}

// ======================= القوالب =======================
class _TemplatesTab extends StatefulWidget {
  const _TemplatesTab();
  @override
  State<_TemplatesTab> createState() => _TemplatesTabState();
}

class _TemplatesTabState extends State<_TemplatesTab> {
  List<IdTemplate> _all = [];

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final a = await _templates();
    if (mounted) setState(() => _all = a);
  }

  static String _mm(double v) => v == v.roundToDouble() ? '${v.round()}' : '$v';

  Future<void> _edit(IdTemplate? t) async {
    final name = TextEditingController(text: t?.name ?? '');
    final w = TextEditingController(text: t == null ? '' : _mm(t.widthMm));
    final h = TextEditingController(text: t == null ? '' : _mm(t.heightMm));
    String? eName, eW, eH;
    var two = t?.twoSided ?? false;
    var kind = t?.kind ?? TemplateKind.card;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text(t == null ? 'قالب جديد' : 'تعديل ${t.name}'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(controller: name, decoration: InputDecoration(labelText: 'الاسم', errorText: eName)),
              const SizedBox(height: 12),
              TextField(controller: w, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: 'العرض (ملم)', errorText: eW)),
              const SizedBox(height: 12),
              TextField(controller: h, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: 'الارتفاع (ملم)', errorText: eH)),
              if (t == null)
                DropdownButton<TemplateKind>(
                  value: kind,
                  isExpanded: true,
                  items: const [
                    DropdownMenuItem(value: TemplateKind.card, child: Text('بطاقة / مستمسك')),
                    DropdownMenuItem(value: TemplateKind.document, child: Text('ورقة / مستند')),
                    DropdownMenuItem(value: TemplateKind.photo, child: Text('صورة شخصية')),
                  ],
                  onChanged: (v) => setD(() => kind = v!),
                ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: two,
                onChanged: (v) => setD(() => two = v ?? false),
                title: const Text('له وجه وظهر'),
              ),
            ]),
          ),
          actions: [
            if (t != null && !t.builtIn)
              TextButton(
                onPressed: () async {
                  await TemplateStore(await SharedPreferences.getInstance()).remove(t.id);
                  if (ctx.mounted) Navigator.pop(ctx, true);
                },
                child: Text(builtInTemplates.any((b) => b.id == t.id) ? 'استعادة القياس الأصلي' : 'حذف'),
              ),
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
            FilledButton(
              onPressed: () async {
                double? mm(String s) => double.tryParse(westernDigits(s.trim()).replaceAll(',', '.').replaceAll('،', '.'));
                final ww = mm(w.text), hh = mm(h.text);
                final badW = ww == null || ww < 5 || ww > 420, badH = hh == null || hh < 5 || hh > 600;
                if (name.text.trim().isEmpty || badW || badH) {
                  return setD(() {
                    eName = name.text.trim().isEmpty ? 'اكتب اسم القالب' : null;
                    eW = badW ? 'اكتب رقماً من 5 إلى 420' : null;
                    eH = badH ? 'اكتب رقماً من 5 إلى 600' : null;
                  });
                }
                final store = TemplateStore(await SharedPreferences.getInstance());
                await store.save(IdTemplate(
                  id: t?.id ?? 'custom_${DateTime.now().millisecondsSinceEpoch}',
                  name: name.text.trim(),
                  widthMm: ww,
                  heightMm: hh,
                  twoSided: two,
                  kind: t?.kind ?? kind,
                  builtIn: false,
                ));
                if (ctx.mounted) Navigator.pop(ctx, true);
              },
              child: const Text('حفظ'),
            ),
          ],
        ),
      ),
    );
    for (final c in [name, w, h]) {
      disposeSoon(c);
    }
    if (ok == true) _reload();
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        FilledButton.icon(icon: const Icon(Icons.add_rounded), label: const Text('قالب جديد'), onPressed: () => _edit(null)),
        const SizedBox(height: 8),
        const Text('قِس مستمسكك بالمسطرة مرة واحدة وعدّل القالب إذا اختلف. يُحفظ القياس للمرات القادمة.',
            style: TextStyle(height: 1.6)),
        const SizedBox(height: 10),
        TileGrid(minWidth: 340, children: [
        for (final t in _all)
          Card(
           margin: EdgeInsets.zero,
           child: ListTile(
            leading: Icon(switch (t.kind) {
              TemplateKind.card => Icons.badge_rounded,
              TemplateKind.document => Icons.description_rounded,
              TemplateKind.photo => Icons.portrait_rounded,
            }),
            title: Text(t.name),
            subtitle: Text('${t.sizeLabel}${t.twoSided ? ' • وجهين' : ''}${t.builtIn ? '' : ' • معدّل/مضاف'}${t.note != null ? '\n${t.note}' : ''}'),
            trailing: const Icon(Icons.edit_rounded),
            onTap: () => _edit(t),
          )),
        ]),
      ],
    );
  }
}
