import 'package:flutter/material.dart';

import '../../../core/archive/other/other_analyze.dart';
import '../../../core/archive/other/other_forms.dart';
import '../../../core/ar_text.dart';
import '../../../surfaces.dart';
import '../../common/recent_files.dart';
import '../../common/pick.dart';
import '../archive_ctx.dart';
import '../filled_forms_screen.dart' show pickForms;
import 'other_entries_screen.dart';
import 'other_setup_screen.dart';
import 'other_trash_screen.dart';
import 'other_ui.dart';

/// «نماذج أخرى»: كل نموذج مختلف أضافه المستخدم، وإضافة غيره. منعزلة عن كتب الأرشفة وسجلاتها.
class OtherFormsScreen extends StatefulWidget {
  const OtherFormsScreen({super.key, required this.ctx});
  final ArchiveCtx ctx;
  @override
  State<OtherFormsScreen> createState() => _OtherFormsScreenState();
}

/// يختار ملفاً ويفهمه ويعرضه للمراجعة ثم يضيفه. يرجع النموذج المضاف، أو null.
Future<OtherForm?> addOtherForm(BuildContext context, ArchiveCtx c, OtherStore s) async {
  final files = await pickForms('النموذج الفارغ أو الممتلئ (إكسل أو وورد)');
  if (files.isEmpty || !context.mounted) return null;
  final f = files.first, name = f.path.split(RegExp(r'[\\/]')).last;
  final d = await runWithProgress(context, 'جارٍ فهم النموذج…', () async => analyzeOther(name, await f.readAsBytes()));
  if (d == null || !context.mounted) return null;
  final r = await Navigator.push<(OtherDraft, bool)>(context, MaterialPageRoute(builder: (_) => OtherSetupScreen(draft: d, fileName: name)));
  if (r == null || !context.mounted) return null;
  OtherForm? made;
  await otherDo(context, c, () async {
    final (x, why) = await s.add(r.$1, take: r.$2);
    made = x;
    return why;
  }, said: 'أُضيف النموذج «${r.$1.name}»');
  return made;
}

class _OtherFormsScreenState extends State<OtherFormsScreen> {
  OtherStore? _s;

  @override
  void initState() {
    super.initState();
    OtherStore.of(widget.ctx.store.root).then((s) => mounted ? setState(() => _s = s) : null);
  }

  Future<void> _open(OtherForm f) async {
    await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => OtherEntriesScreen(ctx: widget.ctx, store: _s!, form: f)));
    if (mounted) setState(() {});
  }

  Future<void> _add() async {
    final f = await addOtherForm(context, widget.ctx, _s!);
    if (!mounted) return;
    setState(() {});
    if (f != null) await _open(f);
  }

  @override
  Widget build(BuildContext context) {
    final s = _s, sf = Surfaces.of(context), l = s?.live ?? const <OtherForm>[];
    final trash = s == null ? 0 : s.forms.where((f) => f.deleted).length + s.live.fold(0, (a, f) => a + f.entries.where((e) => e.deleted).length);
    return Scaffold(
      appBar: AppBar(
        title: const Text('نماذج أخرى'),
        flexibleSpace: sf.bar == null ? null : DecoratedBox(decoration: BoxDecoration(gradient: Surfaces.vertical(sf.bar!)), child: const SizedBox.expand()),
        actions: [
          if (s != null) OtherUndoButton(ctx: widget.ctx, store: s, onDone: () => setState(() {})),
          IconButton(
            key: const Key('other_trash'),
            tooltip: 'سلة النماذج الأخرى',
            icon: Badge(isLabelVisible: trash > 0, label: Text('$trash'), child: const Icon(Icons.restore_from_trash_rounded)),
            onPressed: s == null
                ? null
                : () async {
                    await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => OtherTrashScreen(ctx: widget.ctx, store: s)));
                    if (mounted) setState(() {});
                  },
          ),
        ],
      ),
      body: s == null
          ? const Center(child: CircularProgressIndicator())
          : l.isEmpty
              ? StartPanel(
                  icon: Icons.dynamic_form_rounded,
                  title: 'أي نموذج مختلف يصير شاشة إملاء',
                  text: 'اختر جدولاً أو استمارة (إكسل أو وورد): يقرأ البرنامج عناوينها ويصنع خانة لكل واحد، وتملؤها فتُكتب في النموذج نفسه بشكله. لا علاقة لها بكتب الأرشفة ولا سجلاتها.',
                  action: 'إضافة نموذج',
                  actionKey: const Key('other_add'),
                  onAction: _add,
                  points: const [
                    (Icons.table_rows_rounded, 'جدول: كل إدخال صف'),
                    (Icons.description_rounded, 'استمارة: كل إدخال ورقة'),
                    (Icons.undo_rounded, 'تراجع وتعديل وسلة'),
                  ],
                )
              : DecoratedBox(
                  decoration: sf.page == null ? const BoxDecoration() : BoxDecoration(gradient: Surfaces.vertical(sf.page!)),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 900),
                      child: ListView(padding: const EdgeInsets.all(12), children: [
                        FilledButton.icon(key: const Key('other_add'), style: FilledButton.styleFrom(minimumSize: const Size(64, 52)), icon: const Icon(Icons.add_rounded), label: const Text('إضافة نموذج'), onPressed: _add),
                        const SizedBox(height: 10),
                        for (final f in l)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: SurfaceRow(
                              key: Key('other_form_${f.name}'),
                              radius: 22,
                              onTap: () => _open(f),
                              child: Row(children: [
                                Container(
                                  width: 46,
                                  height: 46,
                                  decoration: BoxDecoration(gradient: Surfaces.vertical(sf.badge), borderRadius: BorderRadius.circular(15)),
                                  child: Icon(f.table ? Icons.table_rows_rounded : Icons.description_rounded, color: sf.onBadge),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                    Text(f.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                                    Text('${otherAbout(f)} • ${f.word ? 'وورد' : 'إكسل'}', style: TextStyle(fontSize: 12.5, color: sf.onRowSoft)),
                                  ]),
                                ),
                                const Icon(Icons.chevron_right_rounded),
                              ]),
                            ),
                          ),
                      ]),
                    ),
                  ),
                ),
    );
  }
}

/// بطاقة «نماذج أخرى» في صفحة المراجع.
class OtherFormsTile extends StatefulWidget {
  const OtherFormsTile({super.key, required this.ctx});
  final ArchiveCtx ctx;
  @override
  State<OtherFormsTile> createState() => _OtherFormsTileState();
}

class _OtherFormsTileState extends State<OtherFormsTile> {
  OtherStore? _s;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    // بلا ملف بيانات لا يُفتح شيء
    if (!await OtherStore.has(widget.ctx.store.root)) return;
    final s = await OtherStore.of(widget.ctx.store.root);
    if (mounted) setState(() => _s = s);
  }

  @override
  Widget build(BuildContext context) {
    final sf = Surfaces.of(context), n = _s?.live.length ?? 0;
    return SurfaceRow(
      key: const Key('ref_other_forms'),
      radius: 22,
      padding: const EdgeInsetsDirectional.fromSTEB(12, 11, 10, 11),
      onTap: () async {
        await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => OtherFormsScreen(ctx: widget.ctx)));
        await _load();
      },
      child: Row(children: [
        Container(
          width: 46,
          height: 46,
          decoration: BoxDecoration(gradient: Surfaces.vertical(sf.badge), borderRadius: BorderRadius.circular(15)),
          child: Icon(Icons.dynamic_form_rounded, size: 25, color: sf.onBadge),
        ),
        const SizedBox(width: 13),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('نماذج أخرى', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
            const SizedBox(height: 2),
            Text(n == 0 ? 'أي جدول أو استمارة: يصنع البرنامج خانات إملائها' : counted(n, 'نموذج'), style: TextStyle(fontSize: 12.5, height: 1.4, color: sf.onRowSoft)),
          ]),
        ),
        const SizedBox(width: 6),
        const Icon(Icons.chevron_right_rounded, size: 26),
      ]),
    );
  }
}

/// في الشاشة الرئيسية: نماذجك الأخرى بضغطة واحدة. لا يظهر شيء إلى أن يُضاف أول نموذج.
class OtherFormsBar extends StatefulWidget {
  const OtherFormsBar({super.key, required this.ctx});
  final ArchiveCtx ctx;
  @override
  State<OtherFormsBar> createState() => _OtherFormsBarState();
}

class _OtherFormsBarState extends State<OtherFormsBar> {
  OtherStore? _s;
  ArchiveCtx? _of;
  Future<void> _load() async {
    final c = _of = widget.ctx;
    if (!await OtherStore.has(c.store.root)) return;
    final s = await OtherStore.of(c.store.root);
    if (mounted && _of == c) setState(() => _s = s);
  }

  @override
  Widget build(BuildContext context) {
    if (_of != widget.ctx) {
      _s = null;
      _load();
    }
    // أُضيف أول نموذج أو دُمج مشروع: يُقرأ عند أول رسم بعده
    if (_s == null) OtherStore.has(widget.ctx.store.root).then((x) => x && mounted && _s == null ? _load() : null);
    final l = _s?.live ?? const <OtherForm>[];
    if (l.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: SizedBox(
        height: 44,
        child: ListView.separated(
          key: const Key('other_bar'),
          scrollDirection: Axis.horizontal,
          itemCount: l.length,
          separatorBuilder: (_, __) => const SizedBox(width: 7),
          itemBuilder: (_, i) => SurfaceRow(
            key: Key('other_quick_${l[i].name}'),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            onTap: () async {
              await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => OtherEntriesScreen(ctx: widget.ctx, store: _s!, form: l[i])));
              if (mounted) setState(() {});
            },
            child: Row(children: [
              Icon(l[i].table ? Icons.table_rows_rounded : Icons.description_rounded, size: 19),
              const SizedBox(width: 7),
              ConstrainedBox(constraints: const BoxConstraints(maxWidth: 190), child: Text(l[i].name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700))),
            ]),
          ),
        ),
      ),
    );
  }
}
