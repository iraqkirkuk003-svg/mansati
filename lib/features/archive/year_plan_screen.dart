import 'package:flutter/material.dart';

import '../../core/ar_text.dart';
import '../../core/archive/archive_excel.dart' show yearGradeTemplates;
import '../../core/archive/archive_index.dart' show writeIndex;
import '../../core/archive/archive_store.dart';
import '../../core/archive/archive_text.dart';
import '../../core/archive/section_keys.dart';
import '../../core/archive/year_plan.dart';
import '../common/pick.dart' show runWithProgress;
import '../common/ui.dart';
import 'archive_ctx.dart';
import '../common/danger.dart';
import '../common/actions_ui.dart';

/// معاينة إنشاء سنة (أو إكمال سنة موجودة): ما ينتقل وما لا ينتقل، مع اختيار وتعديل وإضافة وتراجع، ولا يُكتب شيء قبل الزر.
/// يرجع نص النتيجة، أو null إذا رجع بلا إنشاء.
class YearPlanScreen extends StatefulWidget {
  const YearPlanScreen({super.key, required this.ctx, required this.year});
  final ArchiveCtx ctx;
  final int year;
  @override
  State<YearPlanScreen> createState() => _YearPlanScreenState();
}

class _YearPlanScreenState extends State<YearPlanScreen> {
  ArchiveStore get s => widget.ctx.store;
  late final List<ArchiveYear> _sources = planSources(s, widget.year);
  late YearPlan p = buildYearPlan(s, widget.year, from: _sources.firstOrNull);
  late final bool _into = s.years.any((y) => y.year == widget.year);
  final _undo = <List<PlanSection>>[];
  final _open = <String>{};

  void _change(void Function() f) => setState(() {
        _undo.add(p.snapshot());
        f();
      });

  void _source(ArchiveYear? y) => setState(() {
        p = buildYearPlan(s, widget.year, from: y);
        _undo.clear();
      });

  void _all(bool on) => _change(() {
        for (final x in p.sections) {
          if (!x.exists) x.on = on;
          for (final f in x.folders) {
            if (!f.exists) f.on = on;
          }
        }
      });

  Future<(String, String)?> _ask(String title, {required String name, String? number}) async {
    final n = TextEditingController(text: name), no = TextEditingController(text: number ?? '');
    return showDialog<(String, String)>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(key: const Key('plan_name'), controller: n, autofocus: true, decoration: InputDecoration(labelText: number == null ? 'اسم القسم' : 'اسم الإضبارة')),
            if (number != null) ...[
              const SizedBox(height: 10),
              TextField(key: const Key('plan_number'), controller: no, keyboardType: TextInputType.datetime, decoration: const InputDecoration(labelText: 'رقم الإضبارة')),
            ],
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
          FilledButton(key: const Key('plan_ask_ok'), onPressed: () => Navigator.pop(ctx, (n.text.trim(), no.text.trim())), child: const Text('حفظ')),
        ],
      ),
    );
  }

  Future<void> _editSection(PlanSection x) async {
    final r = await _ask('تعديل القسم في سنة ${widget.year}', name: x.name);
    if (r != null && mounted) _change(() => x.name = r.$1);
  }

  Future<void> _editFolder(PlanFolder f) async {
    final r = await _ask('تعديل الإضبارة في سنة ${widget.year}', name: f.name, number: showNumber(f.number));
    if (r == null || !mounted) return;
    _change(() {
      f
        ..name = r.$1
        ..number = _number(r.$2)
        ..edited = true;
    });
  }

  static String _number(String s) => indicDigits(folderNumberOnly(plainNumber(s)));

  Future<void> _addSection() async {
    final r = await _ask('قسم جديد', name: '');
    if (r == null || !mounted) return;
    // مفتاح القسم (مثل 4 للميرة) يكفي
    final name = RegExp(r'^\d+$').hasMatch(westernDigits(r.$1)) ? SectionKeys.of(s).resolve(r.$1) ?? r.$1 : r.$1;
    _change(() => p.sections.add(PlanSection(name, [], from: PlanFrom.typed)));
  }

  Future<void> _addFolder(PlanSection x) async {
    final r = await _ask('إضبارة جديدة في «${x.name}»', name: '', number: '');
    if (r != null && mounted) _change(() => x.folders.add(PlanFolder(r.$1, _number(r.$2), from: PlanFrom.typed)));
  }

  Future<void> _go() async {
    final c = widget.ctx, made = !_into;
    final res = await runWithProgress(context, made ? 'جارٍ إنشاء سنة ${widget.year}…' : 'جارٍ إكمال سنة ${widget.year}…', () async {
      final res = await applyYearPlan(s, p);
      await s.ensureFolders();
      final y = s.years.firstWhere((y) => y.year == widget.year);
      c.rewriteYear(y.id);
      await c.commit(registers: res.added);
      await writeIndex(s, y);
      return res;
    });
    if (res == null || !mounted) return;
    Navigator.pop(
        context,
        '${made ? 'أُنشئت' : 'أُكملت'} سنة ${widget.year}: ${counted(res.addedSections.length, 'قسم')} و${counted(res.added.length, 'إضبارة')}'
        '${res.skipped.isEmpty ? '' : '. لم يُنقل ${res.skipped.length}: ${res.skipped.join('، ')}'}');
  }

  Widget _fact(IconData i, String t, Color c) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(i, size: 20, color: c),
          const SizedBox(width: 8),
          Expanded(child: Text(t, style: const TextStyle(height: 1.5))),
        ]),
      );

  Widget _folder(PlanSection x, PlanFolder f, String? bad) {
    final cs = Theme.of(context).colorScheme, on = f.exists || x.on && f.on, k = numberKey(f.number);
    final tags = [
      if (f.exists) 'موجودة في سنة ${widget.year}، لا تتغير',
      if (!f.exists && f.from == PlanFrom.ref) 'من المرجع',
      if (!f.exists && f.from == PlanFrom.typed) 'جديدة',
      if (f.customForm && !f.exists) 'معها نموذجها الخاص',
      if (f.note.isNotEmpty) f.note,
    ];
    return Row(children: [
      Checkbox(key: Key('plan_folder_$k'), value: on, onChanged: f.exists || !x.on && !x.exists ? null : (v) => _change(() => f.on = v ?? false)),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${f.name}  ${showNumber(f.number)}', style: TextStyle(fontWeight: FontWeight.w600, color: on ? null : cs.outline, decoration: on ? null : TextDecoration.lineThrough)),
          if (tags.isNotEmpty) Text(tags.join(' • '), style: Theme.of(context).textTheme.bodySmall),
          if (bad != null) Text(bad, style: TextStyle(color: cs.error, fontWeight: FontWeight.w700)),
        ]),
      ),
      if (!f.exists) IconButton(key: Key('plan_folder_edit_$k'), tooltip: 'تعديل الاسم والرقم', icon: const Icon(Icons.edit_rounded, size: 20), onPressed: () => _editFolder(f)),
      if (!f.exists && f.from == PlanFrom.typed)
        IconButton(key: Key('plan_folder_drop_$k'), tooltip: 'حذف', icon: const DangerIcon(Icons.delete_outline_rounded, size: 20), onPressed: () async {
          if (await confirmDanger(context, title: 'إزالة «${f.name}» من القائمة؟', yes: 'إزالة') && mounted) _change(() => x.folders.remove(f));
        }),
    ]);
  }

  Widget _section(PlanSection x, Map<Object, String> bad) {
    final cs = Theme.of(context).colorScheme, k = arabicKey(x.name), on = x.on || x.exists;
    final taken = on ? x.folders.where((f) => f.on || f.exists).length : 0;
    final wrong = bad[x] != null || x.folders.any((f) => bad[f] != null), open = _open.contains(k) || wrong;
    return Card(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        InkWell(
          key: Key('plan_section_open_$k'),
          onTap: () => setState(() => _open.contains(k) ? _open.remove(k) : _open.add(k)),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
            child: Row(children: [
              Checkbox(key: Key('plan_section_$k'), value: on, onChanged: x.exists ? null : (v) => _change(() => x.on = v ?? false)),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(x.name, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: on ? null : cs.outline, decoration: on ? null : TextDecoration.lineThrough)),
                  Text(
                    [
                      if (x.exists) 'موجود في سنة ${widget.year}',
                      if (!on) 'لا ينتقل' else if (x.folders.isEmpty) 'بلا أضابير' else taken == x.folders.length ? counted(taken, 'إضبارة') : '$taken من ${counted(x.folders.length, 'إضبارة', gen: true)}',
                      if (x.from == PlanFrom.ref && !x.exists) 'من المرجع',
                    ].join(' • '),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  if (bad[x] != null) Text(bad[x]!, style: TextStyle(color: cs.error, fontWeight: FontWeight.w700)),
                ]),
              ),
              if (!x.exists) IconButton(key: Key('plan_section_edit_$k'), tooltip: 'تعديل اسم القسم', icon: const Icon(Icons.edit_rounded, size: 20), onPressed: () => _editSection(x)),
              if (x.from == PlanFrom.typed)
                IconButton(key: Key('plan_section_drop_$k'), tooltip: 'حذف', icon: const DangerIcon(Icons.delete_outline_rounded, size: 20), onPressed: () async {
                  if (await confirmDanger(context, title: 'إزالة قسم «${x.name}» من القائمة؟', yes: 'إزالة') && mounted) _change(() => p.sections.remove(x));
                }),
              Icon(open ? Icons.expand_less_rounded : Icons.expand_more_rounded),
              const SizedBox(width: 6),
            ]),
          ),
        ),
        if (open)
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 18, end: 6, bottom: 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final f in x.folders) _folder(x, f, bad[f]),
              if (on)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(key: Key('plan_add_folder_$k'), icon: const Icon(Icons.add_rounded, size: 18), label: const Text('إضافة إضبارة'), onPressed: () => _addFolder(x)),
                ),
            ]),
          ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, bad = planProblems(s, p), from = p.from;
    final ids = from == null ? const <String>{} : {for (final f in s.foldersOfYear(from.id)) f.id};
    final docs = s.docs.where((d) => !d.isDeleted && ids.contains(d.folderId)).length;
    final own = from == null ? const <String, TemplateMap>{} : yearGradeTemplates(s)['${from.year}'] ?? const <String, TemplateMap>{};
    final unit = from != null && s.ownUnitOfYear(from.year) != s.ownUnitOfYear(widget.year);
    return Scaffold(
      appBar: AppBar(
        title: Text(_into ? 'إكمال سنة ${widget.year}' : 'إنشاء سنة ${widget.year}'),
        actions: [
          if (_undo.isNotEmpty) IconButton(
            key: const Key('plan_undo'),
            tooltip: 'تراجع عن آخر تغيير',
            icon: const Icon(Icons.undo_rounded),
            onPressed: () => setState(() => p.sections = _undo.removeLast()),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 24), children: [
            FormGroup(title: 'معاينة قبل الإنشاء', icon: Icons.visibility_rounded, subtitle: 'لا يُكتب شيء قبل أن تضغط الزر في الأسفل.', children: [
              if (_sources.isNotEmpty)
                Row(children: [
                  const Text('انقل من: ', style: TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: DropdownButton<String>(
                      key: const Key('plan_from'),
                      isExpanded: true,
                      value: from?.id ?? '',
                      items: [
                        for (final y in _sources) DropdownMenuItem(value: y.id, child: Text('سنة ${y.year}')),
                        const DropdownMenuItem(value: '', child: Text('المرجع فقط')),
                      ],
                      onChanged: (v) => _source(_sources.where((y) => y.id == v).firstOrNull),
                    ),
                  ),
                ]),
              Column(key: const Key('plan_facts'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                _fact(Icons.check_circle_rounded,
                    'ينتقل: ${counted(p.newSections, 'قسم')} و${counted(p.newFolders, 'إضبارة')} بالاسم والرقم${p.customForms > 0 ? '، و${counted(p.customForms, 'نموذج')} خاص بإضبارته' : ''}.', cs.primary),
                _fact(Icons.all_inclusive_rounded, 'مشترك لكل السنوات: المرجع، والنماذج العامة، ومفاتيح الأقسام، وما تعلّمه البرنامج.', cs.primary),
                if (from != null) _fact(Icons.block_rounded, 'لا ينتقل: ${docs == 0 ? 'الوثائق' : '${counted(docs, 'وثيقة')} وصورها'} (تبقى في سنة ${from.year})، فتبدأ سجلات ${widget.year} فارغة.', cs.error),
                if (own.isNotEmpty) _fact(Icons.block_rounded, 'لا ينتقل: نموذج صنف ${own.keys.join(' و')} الذي اخترته لسنة ${from!.year} وحدها.', cs.error),
                if (unit) _fact(Icons.block_rounded, 'لا ينتقل: اسم الوحدة الخاص بسنة ${from.year}. سنة ${widget.year} باسم «${s.ownUnitOfYear(widget.year)}».', cs.error),
                if (p.leftSections + p.leftFolders > 0)
                  _fact(
                      Icons.remove_circle_outline_rounded,
                      'لا ينتقل لأنه غير محدد في القائمة: ${[if (p.leftSections > 0) counted(p.leftSections, 'قسم'), if (p.leftFolders > 0) counted(p.leftFolders, 'إضبارة')].join(' و')}.',
                      cs.error),
              ]),
            ]),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Wrap(spacing: 8, children: [
                TextButton.icon(key: const Key('plan_all'), icon: const Icon(Icons.done_all_rounded, size: 18), label: const Text('تحديد الكل'), onPressed: () => _all(true)),
                TextButton.icon(key: const Key('plan_none'), icon: const Icon(Icons.remove_done_rounded, size: 18), label: const Text('إلغاء الكل'), onPressed: () => _all(false)),
                TextButton.icon(key: const Key('plan_add_section'), icon: const Icon(Icons.add_business_rounded, size: 18), label: const Text('إضافة قسم'), onPressed: _addSection),
              ]),
            ),
            for (final x in p.sections) _section(x, bad),
          ]),
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 900),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (bad.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 6), child: Text('صحّح ${bad.length} قبل المتابعة: ${bad.values.first}', key: const Key('plan_bad'), style: TextStyle(color: cs.error, fontWeight: FontWeight.w700))),
                FilledButton.icon(
                  key: const Key('plan_go'),
                  style: saveFilled(context),
                  icon: const Icon(Icons.event_available_rounded),
                  label: Text(_into
                      ? 'أضف إلى ${widget.year}: ${counted(p.newSections, 'قسم')} و${counted(p.newFolders, 'إضبارة')}'
                      : p.newSections == 0
                          ? 'أنشئ سنة ${widget.year} فارغة'
                          : 'أنشئ سنة ${widget.year}: ${counted(p.newSections, 'قسم')} و${counted(p.newFolders, 'إضبارة')}'),
                  onPressed: bad.isNotEmpty || _into && p.newSections + p.newFolders == 0 ? null : _go,
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// بعد الإنشاء: ما أُنشئ، مع تراجع ما دامت الأضابير بلا وثائق.
class YearMadeCard extends StatelessWidget {
  const YearMadeCard({super.key, required this.ctx, required this.yearId, required this.onDone, required this.onMore});
  final ArchiveCtx ctx;
  final String yearId;

  /// بعد التراجع أو الإخفاء. رسالة أو null.
  final void Function(String? message) onDone;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    final s = ctx.store, m = yearMadeOf(s, yearId);
    if (m == null) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme, y = m.year.year;
    return Card(
      key: const Key('year_made'),
      color: cs.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('${m.isNew ? 'أُنشئت' : 'أُكملت'} سنة $y${m.from == null ? '' : ' من ${m.from}'}: ${counted(m.sections.length, 'قسم')} و${counted(m.folders.length, 'إضبارة')}',
              style: TextStyle(fontWeight: FontWeight.w800, color: cs.onPrimaryContainer)),
          Wrap(spacing: 4, children: [
            TextButton.icon(key: const Key('year_made_undo'), icon: const Icon(Icons.undo_rounded, size: 18), label: const Text('تراجع'), onPressed: () => _undo(context, m)),
            TextButton.icon(key: const Key('year_made_more'), icon: const Icon(Icons.playlist_add_rounded, size: 18), label: const Text('نقل المزيد'), onPressed: onMore),
            TextButton.icon(
              key: const Key('year_made_hide'),
              icon: const Icon(Icons.check_rounded, size: 18),
              label: const Text('تمام'),
              onPressed: () async {
                forgetYearMade(s, m);
                await ctx.commit();
                onDone(null);
              },
            ),
          ]),
        ]),
      ),
    );
  }

  Future<void> _undo(BuildContext context, YearMade shown) async {
    final m = yearMadeOf(ctx.store, yearId) ?? shown; // كما هي الآن: قد تكون دخلتها وثيقة
    final y = m.year.year, free = m.folders.length - m.used.length;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('التراجع عن ${m.isNew ? 'إنشاء' : 'إكمال'} سنة $y؟'),
        content: SingleChildScrollView(
          child: Text(
            'يُحذف ما أُنشئ: ${counted(free, 'إضبارة')} بلا وثائق، وأقسامها الفارغة.'
            '${m.used.isEmpty ? '' : '\n\nتبقى ${counted(m.used.length, 'إضبارة')} فيها وثائق: ${m.used.map((f) => f.name).join('، ')}.'}'
            '${m.from == null ? '' : '\n\nسنة ${m.from} لا تتغير.'}',
            style: const TextStyle(height: 1.6),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('إلغاء')),
          FilledButton(key: const Key('year_undo_yes'), onPressed: () => Navigator.pop(c, true), child: const Text('تراجع')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    final s = ctx.store;
    final r = await runWithProgress(context, 'جارٍ التراجع…', () async {
      final r = await undoYearMade(s, m);
      if (!r.year) ctx.rewriteYear(m.year.id);
      await ctx.commit();
      return r;
    });
    if (r != null) onDone('تم التراجع: حُذفت ${counted(r.folders, 'إضبارة')} و${counted(r.sections, 'قسم')}${r.year ? ' وسنة $y' : ''}');
  }
}
