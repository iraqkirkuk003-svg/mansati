import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/ar_text.dart';
import '../../core/archive/archive_import_years.dart';
import '../../core/archive/archive_index.dart' show writeIndex;
import '../../core/archive/archive_move.dart' show safeFolderName;
import '../../core/archive/archive_store.dart';
import '../../core/archive/archive_text.dart';
import '../../core/archive/folder_refs.dart';
import '../common/pick.dart' show runWithProgress;
import '../common/pick_files.dart';
import '../common/ui.dart';
import 'archive_ctx.dart';
import 'undo_ui.dart' show runUndo;
import '../common/actions_ui.dart';

/// معاينة السنوات القديمة أو النماذج الممتلئة قبل إضافتها: كل ملف بإضبارته وقسمه وسنته وعدد كتبه، مع اختيار وتعديل ونقل،
/// ومكان الإضافة. لا يُكتب شيء قبل الزر، والملفات الأصلية لا تتغير.
class FilledFormsScreen extends StatefulWidget {
  const FilledFormsScreen({super.key, required this.ctx, required this.plan, required this.oldYears, this.left = const [], this.onNewProject});
  final ArchiveCtx ctx;
  final List<OldYear> plan;

  /// سنوات قديمة (تُعرض في قسمها)، أو نماذج ممتلئة لأضابير العمل الحالي.
  final bool oldYears;

  /// ملفات في المجلد لم تُؤخذ، وسبب كل منها.
  final List<String> left;

  /// ينشئ مشروعاً مستقلاً بهذا الاسم ويفتحه. null: لا يُعرض الخيار.
  final Future<ArchiveCtx?> Function(String name)? onNewProject;
  @override
  State<FilledFormsScreen> createState() => _FilledFormsScreenState();
}

class _FilledFormsScreenState extends State<FilledFormsScreen> {
  ArchiveStore get s => widget.ctx.store;
  late final plan = widget.plan;
  late final _other = TextEditingController(text: _otherSection());
  late final _name = TextEditingController(text: 'السنوات القديمة${plan.isEmpty ? '' : plan.length == 1 ? ' ${plan.first.year}' : ' ${plan.first.year}-${plan.last.year}'}');
  late final _own = suggestOwn(s, unitsOf(plan));
  final _open = <OldYear>{};

  // نوع الكتب الي ما مكتوب نوعها بالملاحظات: صادرة (السجلات القديمة)، واردة، أو حسب اسم الدائرة
  var _kind = 'unit';
  // كتاب تاريخه سنة ثانية (سجل منسوخ من سنة قبلها) ما ينضاف؛ والمكرر بأكثر من اضبارة بأول اضبارة بس
  late var _onlyYear = widget.oldYears, _firstFolder = widget.oldYears;
  var _apart = false;

  /// الأضابير الي مو بالمرجع: لقسم المرجع إذا قسم واحد (مثل «الإدارة»)، وإلا «الإدارة» إذا موجود
  String _otherSection() {
    final refs = folderRefsOf(s).keys.toList();
    return refs.length == 1
        ? refs.single
        : refs.firstWhere((k) => arabicKey(k) == arabicKey('الإدارة'), orElse: () => s.sections.any((x) => arabicKey(x.name) == arabicKey('الإدارة')) ? 'الإدارة' : 'أضابير أخرى');
  }

  @override
  void initState() {
    super.initState();
    if (plan.length <= 2) _open.addAll(plan);
  }

  @override
  void dispose() {
    _other.dispose();
    _name.dispose();
    super.dispose();
  }

  List<OldRegisterFile> get _on => [for (final y in plan) for (final r in y.registers) if (r.on) r];
  String _sectionOf(OldRegisterFile r) => r.section ?? _refs[numberKey(r.number)] ?? '${_other.text.trim()} (ليست في المرجع)';
  late final _refs = {for (final e in folderRefsOf(s).entries) for (final r in e.value) numberKey(r.number): e.key};
  String _home(OldRegisterFile r) => r.section ?? _refs[numberKey(r.number)] ?? _other.text.trim();

  /// رقم الإضبارة ← ملفاتها المحددة في سنتها (يُحسب مرة لكل رسم).
  var _same = <String, List<OldRegisterFile>>{};
  void _index() {
    _same = {};
    for (final r in _on) {
      if (r.problem == null && numberKey(r.number).isNotEmpty) (_same['${r.year}|${numberKey(r.number)}'] ??= []).add(r);
    }
  }

  /// ما سيحدث ولا يتوقعه المستخدم: رقم واحد لإضبارتين، أو رقم مستخدم في قسم آخر. null = لا شيء.
  String? _warn(OldRegisterFile r) {
    final k = numberKey(r.number), home = arabicKey(_home(r));
    if (!r.on || r.problem != null || k.isEmpty) return null;
    final y = _apart ? null : s.years.where((x) => x.year == r.year).firstOrNull, there = y == null ? null : s.folderByNumber(y.id, r.number);
    if (there != null && r.section != null && arabicKey(s.sectionOf(there).name) != home) return 'لن تُضاف: رقمها في سنة ${r.year} لـ «${there.name}» في قسم «${s.sectionOf(there).name}». عدّل الرقم أو القسم';
    for (final o in _same['${r.year}|$k'] ?? const <OldRegisterFile>[]) {
      if (identical(o, r)) continue;
      if (arabicKey(_home(o)) != home) return 'الرقم نفسه لـ «${o.name}» في قسم «${_home(o)}»: تُضاف الأولى فقط. عدّل الرقم أو القسم';
      if (arabicKey(o.name) != arabicKey(r.name)) return 'الرقم نفسه لـ «${o.name}»: كتبهما في إضبارة واحدة. عدّل الرقم إذا كانتا إضبارتين';
    }
    if (there != null && arabicKey(there.name) != arabicKey(r.name)) return 'موجودة باسم «${there.name}»: تُضاف كتبها إليها';
    return null;
  }

  String? _bad(OldRegisterFile r) => r.problem != null
      ? null
      : r.name.trim().isEmpty || numberKey(r.number).isEmpty
          ? 'اكتب اسم الإضبارة ورقمها'
          : null;

  Future<void> _edit(OldYear y, OldRegisterFile r) async {
    final name = TextEditingController(text: r.name), number = TextEditingController(text: showNumber(r.number)), year = TextEditingController(text: '${r.year}');
    final sec = TextEditingController(text: r.section ?? refFor(s, r.number)?.$1 ?? _other.text);
    var keep = r.keepForm;
    final names = {for (final x in s.sections) x.name, ...folderRefsOf(s).keys, for (final y in plan) for (final x in y.registers) if (x.section != null) x.section!}.toList();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: const Text('إلى أين تُضاف؟'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(r.fileName, style: Theme.of(ctx).textTheme.bodySmall),
                const SizedBox(height: 10),
                TextField(key: const Key('filled_name'), controller: name, decoration: const InputDecoration(labelText: 'اسم الإضبارة')),
                const SizedBox(height: 10),
                TextField(key: const Key('filled_number'), controller: number, decoration: const InputDecoration(labelText: 'رقم الإضبارة')),
                const SizedBox(height: 10),
                TextField(key: const Key('filled_section'), controller: sec, decoration: const InputDecoration(labelText: 'القسم')),
                const SizedBox(height: 6),
                Wrap(spacing: 6, children: [
                  for (final n in names.take(10)) ActionChip(label: Text(n), onPressed: () => setD(() => sec.text = n)),
                ]),
                const SizedBox(height: 10),
                TextField(key: const Key('filled_year'), controller: year, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'السنة')),
                if (r.canKeep)
                  CheckboxListTile(
                    key: const Key('filled_keep'),
                    contentPadding: EdgeInsets.zero,
                    value: keep,
                    onChanged: (v) => setD(() => keep = v ?? true),
                    title: const Text('يبقى النموذج بشكله القديم'),
                    subtitle: const Text('تُكتب فيه الإضافات والتعديلات. وإلا يُكتب بنموذجك الحالي'),
                  ),
              ]),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
            FilledButton(key: const Key('filled_edit_ok'), onPressed: () => Navigator.pop(ctx, true), child: const Text('حفظ')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final ny = int.tryParse(westernDigits(year.text.trim()));
    setState(() {
      r
        ..name = name.text.trim()
        ..number = folderNumberOnly(plainNumber(number.text))
        ..section = sec.text.trim().isEmpty ? null : sec.text.trim()
        ..keepForm = keep;
      if (ny != null && ny >= 1900 && ny <= 2200 && ny != r.year) {
        y.registers.remove(r);
        r.year = ny;
        final to = plan.where((x) => x.year == ny).firstOrNull ?? OldYear(ny, y.dir);
        if (!plan.contains(to)) plan.add(to);
        to.registers.add(r);
        _open.add(to);
        plan
          ..removeWhere((x) => x.registers.isEmpty && x.index == null && x.skipped.isEmpty)
          ..sort((a, b) => a.year.compareTo(b.year));
      }
    });
  }

  Future<void> _go() async {
    var c = widget.ctx;
    if (_apart) {
      if (safeFolderName(_name.text).isEmpty) return;
      final n = await widget.onNewProject!(safeFolderName(_name.text));
      if (n == null || !mounted) return;
      c = n;
    }
    final st = c.store;
    // بقفل الأرشيف: المزامنة التلقائية أو أي حفظ ثاني ما يتداخل ويّه الإضافة
    final res = await runWithProgress(
      context,
      'جارٍ إضافة ${counted(_on.length, 'إضبارة')} وكتابة سجلاتها وفهارسها…\nلا تُغلق البرنامج.',
      () => st.exclusive(() => c.undo.group(widget.oldYears ? 'إضافة سنوات قديمة' : 'إضافة نماذج ممتلئة', () async {
            final (rep, touched) = await importOldYears(st, plan,
                otherSection: _other.text.trim().isEmpty ? 'أضابير أخرى' : _other.text.trim(),
                ownUnits: _own,
                onlyOwnYear: _onlyYear,
                firstFolderOnly: _firstFolder,
                oldYears: widget.oldYears,
                kind: switch (_kind) {
                  'out' => DocKind.outgoing,
                  'in' => DocKind.incoming,
                  _ => null,
                });
            await c.commit(registers: touched);
            for (final y in st.years.where((y) => plan.any((p) => p.year == y.year)).toList()) {
              await writeIndex(st, y);
            }
            return rep;
          }, detail: plan.map((y) => '${y.year}').join('، '))),
    );
    if (res == null || !mounted) return;
    final step = c.undo.steps.lastOrNull;
    final undo = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        key: const Key('import_years_done'),
        icon: const Icon(Icons.check_circle_rounded),
        title: Text(widget.oldYears ? 'أُضيفت السنوات' : 'أُضيفت النماذج'),
        content: SingleChildScrollView(
          child: Text('$res${_apart ? '\n\nالمشروع المفتوح الآن: «${safeFolderName(_name.text)}». للرجوع إلى مشروعك: القائمة ← المشاريع.' : ''}', style: const TextStyle(height: 1.7)),
        ),
        actions: [
          if (step != null && res.docs + res.folders > 0) TextButton(key: const Key('import_years_undo'), onPressed: () => Navigator.pop(ctx, true), child: const Text('تراجع')),
          FilledButton(key: const Key('import_years_ok'), onPressed: () => Navigator.pop(ctx), child: const Text('حسناً')),
        ],
      ),
    );
    if (!mounted) return;
    if (undo == true) await runUndo(context, c, step!);
    if (!mounted) return;
    final last = undo == true ? null : st.years.where((y) => plan.any((p) => p.year == y.year && (p.registers.any((r) => r.on) || p.index != null))).firstOrNull;
    Navigator.pop(context, last?.id ?? '');
  }

  Widget _file(OldYear y, OldRegisterFile r) {
    final cs = Theme.of(context).colorScheme, bad = _bad(r), warn = bad == null ? _warn(r) : null;
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Checkbox(key: Key('filled_on_${r.fileName}'), value: r.on, onChanged: (v) => setState(() => r.on = v ?? false)),
      Expanded(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(r.name.isEmpty ? r.fileName : '${r.name}  ${showNumber(r.number)}', style: TextStyle(fontWeight: FontWeight.w700, color: r.on ? null : cs.outline)),
            Text(
              [
                if (r.problem == null) counted(r.rows, 'كتاب'),
                'القسم: ${_sectionOf(r)}',
                if (r.problem == null) r.canKeep && r.keepForm ? 'بشكله القديم' : 'بنموذجك الحالي${r.canKeep ? '' : ' (صيغة xls قديمة، والأصل يُحفظ معها)'}',
              ].join(' • '),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (r.problem != null) Text('لا يُقرأ: ${r.problem}', style: TextStyle(color: cs.error, fontWeight: FontWeight.w600)),
            if (r.on && bad != null) Text(bad, style: TextStyle(color: cs.error, fontWeight: FontWeight.w700)),
            if (warn != null) Text('⚠ $warn', key: Key('filled_warn_${r.fileName}'), style: TextStyle(color: cs.error, fontWeight: FontWeight.w600)),
          ]),
        ),
      ),
      IconButton(key: Key('filled_edit_${r.fileName}'), tooltip: 'تعديل الاسم والرقم والقسم والسنة', icon: const Icon(Icons.edit_rounded, size: 20), onPressed: () => _edit(y, r)),
    ]);
  }

  Widget _year(OldYear y) {
    final there = s.years.any((x) => x.year == y.year), open = _open.contains(y), on = y.registers.where((r) => r.on).length;
    return Card(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ListTile(
          key: Key('filled_open_${y.year}'),
          onTap: () => setState(() => open ? _open.remove(y) : _open.add(y)),
          leading: Checkbox(
            key: Key('filled_year_${y.year}'),
            tristate: true,
            value: on == 0 ? false : on == y.registers.length ? true : null,
            onChanged: y.registers.isEmpty
                ? null
                : (v) => setState(() {
                      for (final r in y.registers) {
                        r.on = on == 0 || on < y.registers.length;
                      }
                    }),
          ),
          title: Text('سنة ${y.year}', style: const TextStyle(fontWeight: FontWeight.w800)),
          subtitle: Text([
            '$on من ${counted(y.registers.length, 'إضبارة', gen: true)} • ${counted(y.rows, 'كتاب')}',
            if (y.otherYearRows > 0) '${counted(y.otherYearRows, 'كتاب')} تاريخه في سنة أخرى',
            if (y.index != null) 'الفهرس: ${cleanName(y.index!.uri.pathSegments.last)}',
            if (there && !_apart) 'السنة موجودة: يُضاف الناقص فقط',
            if (y.index == null && y.legacyIndex != null) 'الفهرس ${y.legacyIndex} بصيغة وورد قديمة (.doc): احفظه بصيغة .docx ليصبح نموذج السنة',
            if (y.skipped.isNotEmpty) 'ملفات ليست أضابير: ${y.skipped.take(3).join('، ')}${y.skipped.length > 3 ? '…' : ''}',
          ].join('\n')),
          trailing: Icon(open ? Icons.expand_less_rounded : Icons.expand_more_rounded),
        ),
        if (open)
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 12, end: 4, bottom: 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final r in y.registers) _file(y, r)]),
          ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, units = unitsOf(plan), on = _on;
    final bad = on.where((r) => _bad(r) != null).length, docs = plan.fold(0, (a, y) => a + y.rows), off = plan.fold(0, (a, y) => a + y.otherYearRows);
    final here = s.root.path.split(RegExp(r'[\\/]')).last, left = widget.left;
    _index();
    final warns = on.where((r) => _warn(r) != null).length;
    return Scaffold(
      key: const Key('import_years_preview'),
      appBar: AppBar(title: Text(widget.oldYears ? 'إضافة السنوات القديمة' : 'إضافة نماذج ممتلئة')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 24), children: [
            if (widget.onNewProject != null)
              FormGroup(title: 'مكان الإضافة', icon: Icons.folder_special_rounded, children: [
                RadioGroup<bool>(
                  groupValue: _apart,
                  onChanged: (v) => setState(() => _apart = v ?? false),
                  child: Column(children: [
                    RadioListTile(key: const Key('filled_here'), contentPadding: EdgeInsets.zero, value: false, title: const Text('مع مشروعي الحالي'), subtitle: Text('«$here»، في قسم «السنوات القديمة» وحدها')),
                    const RadioListTile(key: Key('filled_apart'), contentPadding: EdgeInsets.zero, value: true, title: Text('مشروع مستقل بمجلد وحده'), subtitle: Text('يأخذ مرجعك ونماذجك، ولا يختلط بعملك الحالي')),
                  ]),
                ),
                if (_apart) TextField(key: const Key('filled_project_name'), controller: _name, decoration: const InputDecoration(labelText: 'اسم المشروع')),
              ]),
            if (warns > 0)
              Padding(
                padding: const EdgeInsets.all(8),
                child: Text('⚠ ${counted(warns, 'ملف')} فيه تنبيه: افتح سنته واقرأه قبل الإضافة.', key: const Key('filled_warns'), style: TextStyle(color: cs.error, fontWeight: FontWeight.w700)),
              ),
            for (final y in plan) _year(y),
            if (left.isNotEmpty)
              Card(
                child: ExpansionTile(
                  key: const Key('filled_left'),
                  leading: Icon(Icons.report_gmailerrorred_rounded, color: cs.error),
                  title: Text('لم يُؤخذ من المجلد: ${left.length}', style: const TextStyle(fontWeight: FontWeight.w800)),
                  subtitle: const Text('اضغط لترى كل ملف وسببه'),
                  childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final x in left.take(200)) Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: Text(x)),
                    if (left.length > 200) Text('و${left.length - 200} غيرها'),
                  ],
                ),
              ),
            FormGroup(title: 'كيف تُفهم الكتب', icon: Icons.psychology_rounded, children: [
              const Text('الكتب التي لم يُكتب نوعها في الملاحظات تُحسب:', style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final (k, l) in [('out', 'كلها صادرة'), ('in', 'كلها واردة'), ('unit', 'حسب اسم الدائرة')])
                  ChoiceChip(key: Key('import_years_kind_$k'), label: Text(l), selected: _kind == k, onSelected: (_) => setState(() => _kind = k)),
              ]),
              if (units.isNotEmpty && _kind == 'unit') ...[
                const SizedBox(height: 8),
                const Text('حدّد اسم وحدتك (الكتب الصادرة منها = صادرة، والباقي = واردة):', style: TextStyle(fontWeight: FontWeight.w700)),
                for (final (i, e) in units.take(12).indexed)
                  CheckboxListTile(
                    key: Key('import_years_own_$i'),
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    value: _own.contains(e.key),
                    onChanged: (v) => setState(() => v == true ? _own.add(e.key) : _own.remove(e.key)),
                    title: Text(e.key, maxLines: 2, overflow: TextOverflow.ellipsis),
                    subtitle: Text(counted(e.value, 'كتاب')),
                  ),
              ],
              CheckboxListTile(
                key: const Key('import_years_only_year'),
                dense: true,
                contentPadding: EdgeInsets.zero,
                value: _onlyYear,
                onChanged: (v) => setState(() => _onlyYear = v ?? true),
                title: Text('الكتاب الذي تاريخه في سنة أخرى لا يُضاف${off > 0 ? ' (${counted(off, 'كتاب')})' : ''}'),
              ),
              CheckboxListTile(
                key: const Key('import_years_first_folder'),
                dense: true,
                contentPadding: EdgeInsets.zero,
                value: _firstFolder,
                onChanged: (v) => setState(() => _firstFolder = v ?? true),
                title: const Text('الكتاب المكرر في أكثر من إضبارة في السنة نفسها يُضاف إلى أول إضبارة فقط'),
              ),
              if (plan.any((y) => y.registers.any((r) => r.section == null))) ...[
                const SizedBox(height: 8),
                const Text('كل إضبارة تذهب إلى قسمها حسب مرجع الأضابير (برقمها). والتي ليست في المرجع تذهب إلى قسم:'),
                TextField(key: const Key('import_years_other'), controller: _other, onChanged: (_) => setState(() {})),
              ],
            ]),
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(
                'كل صف يصبح كتاباً مرحّلاً (بلا صورة) بترتيبه نفسه، وما كُتب في الملاحظات والأعمدة الأخرى يبقى. الملفات الأصلية لا تتغير، وتُحفظ نسخة منها مع كل إضبارة. الإعادة لا تكرر شيئاً، ويمكنك التراجع بعد الإضافة.',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(height: 1.6),
              ),
            ),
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
                if (bad > 0) Padding(padding: const EdgeInsets.only(bottom: 6), child: Text('${counted(bad, 'ملف')} يحتاج اسم الإضبارة ورقمها: اضغط القلم، أو ألغِ تحديده', style: TextStyle(color: cs.error, fontWeight: FontWeight.w700))),
                FilledButton.icon(
                  key: const Key('import_years_go'), style: saveFilled(context),
                  icon: const Icon(Icons.library_add_check_rounded),
                  label: Text('إضافة ${counted(on.length, 'إضبارة', gen: true)} فيها ${counted(docs, 'كتاب')}'),
                  onPressed: bad > 0 || (on.isEmpty && plan.every((y) => y.index == null)) ? null : _go,
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// سجلات يختارها المستخدم (إكسل أو وورد)، نسخ مؤقتة بأسمائها نفسها.
Future<List<File>> pickForms(String title) async {
  final picked = await pickFilesOf(ext: const ['xlsx', 'xls', 'docx'], title: title);
  if (picked.isEmpty) return const [];
  final at = await Directory('${(await getTemporaryDirectory()).path}${Platform.pathSeparator}filled_${DateTime.now().microsecondsSinceEpoch}').create(recursive: true);
  final out = <File>[];
  for (final (i, p) in picked.indexed) {
    // ملفان بالاسم نفسه من مجلدين: لكل واحد مجلده
    final d = await Directory('${at.path}${Platform.pathSeparator}$i').create();
    out.add(await File('${d.path}${Platform.pathSeparator}${safeName(p.name)}').writeAsBytes(await p.readAsBytes()));
  }
  return out;
}

/// اختيار ملفات نماذج ممتلئة وفتح معاينتها. [into]: من داخل إضبارة. يرجع معرّف السنة المضافة، أو null.
Future<String?> addFilledForms(BuildContext context, ArchiveCtx c, {ArchiveFolder? into}) async {
  final files = await pickForms('نماذج ترحيل ممتلئة');
  if (files.isEmpty || !context.mounted) return null;
  final plan = await runWithProgress(context, 'جارٍ قراءة النماذج…', () => scanFilledForms(files, c.store, into: into));
  if (plan == null || !context.mounted) return null;
  if (plan.every((y) => y.registers.isEmpty)) {
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('لم يُعثر في هذه الملفات على سجل ترحيل فيه جدول بعناوين')));
    return null;
  }
  return Navigator.push<String>(context, MaterialPageRoute(builder: (_) => FilledFormsScreen(ctx: c, plan: plan, oldYears: false)));
}
