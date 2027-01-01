import 'package:flutter/material.dart';

import '../common/pick.dart' show messengerOf;
import '../../core/archive/archive_index.dart' show formationOf;
import '../../core/archive/archive_store.dart';
import '../../core/archive/archive_text.dart';
import '../../core/archive/reader.dart';
import '../../core/errors.dart';
import '../common/ui.dart';
import 'archive_ctx.dart';
import 'folder_rename_ui.dart';
import 'folder_refs_ui.dart';
import 'templates_ui.dart';
import '../common/search_box.dart';
import '../../core/ar_text.dart';
import '../common/hint.dart';
import '../../core/archive/section_keys.dart';
import 'archive_edit_ui.dart';
import '../common/selection.dart';
import 'undo_ui.dart';
import '../common/danger.dart';
import '../common/actions_ui.dart';
import 'other/other_forms_screen.dart' show OtherFormsTile;
import '../../surfaces.dart';
import '../../core/archive/folder_refs.dart' show folderRefsOf;

/// أقسام شاشة المراجع: كل واحد بطاقة في الصفحة الأولى، وشاشته وحدها (طلب عباس 1 يناير 2027).
enum RefPart {
  mine('وحدتي', Icons.shield_rounded),
  templates('النماذج', Icons.table_view_rounded),
  folders('مرجع الأضابير', Icons.playlist_add_check_rounded),
  tree('الأقسام والأضابير', Icons.folder_copy_rounded),
  keys('مفاتيح الأقسام', Icons.vpn_key_rounded),
  units('الوحدات ورموزها', Icons.account_tree_rounded),
  digits('الأرقام', Icons.pin_rounded);

  const RefPart(this.title, this.icon);
  final String title;
  final IconData icon;
}

/// المرجع: اسم وحدتي (للصادرة)، الوحدات ورموزها واختصاراتها (تنضاف وتتعدل)، وكل قسم واضباراته
/// وعدد الوثائق بكل وحدة (يتحدث تلقائياً).
class ReferenceScreen extends StatefulWidget {
  const ReferenceScreen({super.key, required this.ctx, this.yearId, this.part});
  final ArchiveCtx ctx;
  final String? yearId;

  /// يفتح على قسم من المراجع مباشرة.
  final RefPart? part;
  @override
  State<ReferenceScreen> createState() => _ReferenceScreenState();
}

class _ReferenceScreenState extends State<ReferenceScreen> {
  ArchiveStore get s => widget.ctx.store;
  late final _own = TextEditingController(text: s.ownUnit);
  late final _formation = TextEditingController(text: formationOf(s));
  late final _codes = [...s.ownCodes];
  late String? _year = widget.yearId ?? (s.years.isEmpty ? null : s.years.first.id);
  String _q = '';

  /// القسم المفتوح (null = الصفحة الأولى على الهاتف).
  late RefPart? _part = widget.part;

  @override
  void dispose() {
    _own.dispose();
    _formation.dispose();
    super.dispose();
  }

  Future<void> _editUnit([RefUnit? u]) async {
    final name = TextEditingController(text: u?.name ?? '');
    final codes = TextEditingController(text: u?.codes.join('، ') ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(u == null ? 'وحدة جديدة في المرجع' : 'تعديل وحدة'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(key: const Key('archive_unit_name'), controller: name, decoration: const InputDecoration(labelText: 'الاسم الرسمي الكامل')),
          const SizedBox(height: 12),
          TextField(
            key: const Key('archive_unit_codes'),
            controller: codes,
            decoration: const InputDecoration(labelText: 'الرموز والاختصارات', helperText: 'افصل بينها بفاصلة'),
          ),
        ]),
        actions: [
          if (u != null)
            TextButton(
              key: const Key('archive_unit_delete'),
              style: dangerPlain(ctx),
              onPressed: () async {
                final sure = await showDialog<bool>(
                  context: ctx,
                  builder: (c2) => AlertDialog(
                    title: Text('حذف «${u.name}» من المرجع؟'),
                    content: const Text('لن تتأثر الوثائق، لكن البرنامج لن يتعرّف على هذه الجهة تلقائياً في المرة القادمة.'),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(c2, false), child: const Text('إلغاء')),
                      FilledButton(style: dangerFilled(c2), onPressed: () => Navigator.pop(c2, true), child: const Text('حذف')),
                    ],
                  ),
                );
                if (sure != true || !ctx.mounted) return;
                s.units.remove(u);
                Navigator.pop(ctx, true);
              },
              child: const Text('حذف'),
            ),
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(key: const Key('archive_unit_ok'), onPressed: () => Navigator.pop(ctx, true), child: const Text('حفظ')),
        ],
      ),
    );
    if (ok != true) return;
    // «حذف» خرج من المرجع؛ وغيره: الاسم لازم
    if (name.text.trim().isEmpty && (u == null || s.units.contains(u))) return _snack('لم يُحفظ: اكتب اسم الوحدة');
    final list = codes.text.split(RegExp('[،,]')).map((c) => c.trim()).where((c) => c.isNotEmpty).toList();
    if (u == null) {
      if (name.text.trim().isNotEmpty) s.addUnit(name.text, list);
    } else if (s.units.contains(u)) {
      u.name = name.text.trim();
      u.codes
        ..clear()
        ..addAll(list);
    }
    await s.save();
    if (mounted) setState(() {});
  }

  void _snack(String m) {
    // الرسالة الجديدة تبدّل ما قبلها فوراً (لا تنتظر دورها)
    messengerOf(mounted ? context : null)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(m)));
  }

  /// اسم وحدتي والتشكيل وأشكال الكتابة: ينحفظ، والصادرة بالاسم القديم تتحدّث، وكل السجلات والفهارس تنكتب من جديد.
  Future<void> _saveOwn() async {
    final n = s.changeOwnUnit(_own.text);
    s.extra['formation'] = _formation.text.replaceAll(RegExp(r'\s+'), ' ').trim();
    s.ownCodes = _codes;
    for (final y in s.years) {
      widget.ctx.rewriteYear(y.id);
    }
    await widget.ctx.commit(registers: s.folders);
    _snack(n > 0 ? 'حُفظ • حُدّثت ${counted(n, 'وثيقة', adj: 'صادر')} وكل السجلات والفهارس' : 'حُفظ • أُعيدت كتابة السجلات والفهارس');
  }

  /// أسماء وحدتي الثانية تنحفظ فوراً (إضافة، تعديل، حذف).
  Future<void> _keepCodes() async {
    s.ownCodes = _codes;
    await s.save();
    _snack('حُفظت أسماء وحدتي');
  }

  Future<String?> _ask(String title, String label, String initial) async {
    final c = TextEditingController(text: initial);
    final r = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(key: const Key('ref_ask_field'), controller: c, autofocus: true, decoration: InputDecoration(labelText: label)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
          FilledButton(key: const Key('ref_ask_ok'), onPressed: () => Navigator.pop(ctx, c.text), child: const Text('حفظ')),
        ],
      ),
    );
    return r?.trim();
  }

  /// نفس «تعديل الاضبارة بكل النماذج» (المجلد، رقمها بالوثائق، السجلات، الفهرس، ومرجع الأضابير).
  Future<void> _editFolder(ArchiveFolder f) async {
    await renameFolderEverywhere(context, widget.ctx, f);
    if (mounted) setState(() {});
  }

  Future<void> _editSection(ArchiveSection sec) async {
    await editSectionEverywhere(context, widget.ctx, sec);
    if (mounted) setState(() {});
  }

  /// مفتاح كل قسم (أول رقم من يمين رقم الإضبارة): متعلَّم أو مكتوب، ويُعدَّل بالضغط.
  Widget _keysGroup() {
    final keys = SectionKeys.of(s);
    Future<void> edit(String name) async {
      final v = await _ask('مفتاح قسم «$name»', 'أول رقم من يمين رقم الإضبارة (فارغ = يتعلمه البرنامج)', keys.keyOf(name) ?? '');
      if (v == null || !mounted) return;
      final k = westernDigits(v), owner = keyOwner(s, k, name);
      if (owner != null) return _snack('المفتاح $k لقسم «$owner»: لكل قسم مفتاح واحد');
      setSectionKey(s, name, k);
      await s.save();
      if (mounted) setState(() {});
    }

    return FormGroup(
      title: 'مفاتيح الأقسام',
      icon: Icons.vpn_key_rounded,
      subtitle: 'أول رقم من يمين رقم الإضبارة يدل على قسمها، فتذهب الوثيقة إلى قسمها وحدها. يتعلمها البرنامج من أضابيرك، ويمكنك تعديلها.',
      children: [
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final (n, k) in keys.all)
            InputChip(
              key: Key('section_key_$n'),
              avatar: CircleAvatar(child: Text(k, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800))),
              label: Text(n),
              onPressed: () => edit(n),
            ),
          ActionChip(
            key: const Key('section_key_add'),
            avatar: const Icon(Icons.add_rounded, size: 18),
            label: const Text('قسم آخر'),
            onPressed: () async {
              final n = await _ask('قسم آخر', 'اسم القسم', '');
              if (n != null && n.isNotEmpty && mounted) await edit(n);
            },
          ),
        ]),
      ],
    );
  }

  /// سطر البطاقة: ما فيه الآن، وهل ينقصه شيء.
  (String, bool) _state(RefPart p) {
    final sections = _year == null ? 0 : s.sectionsOf(_year!).length, folders = _year == null ? 0 : s.foldersOfYear(_year!).length;
    final refs = folderRefsOf(s);
    return switch (p) {
      RefPart.mine => s.ownUnit.trim().isEmpty ? ('لم يُكتب اسم وحدتك بعد', true) : (s.ownUnit, false),
      RefPart.templates => ('نموذج الترحيل، واجهة الترحيل، السجلات والفهرس', false),
      RefPart.folders => refs.isEmpty ? ('لا يوجد مرجع بعد: اكتبه أو اختر ملفاً', true) : ('${counted(refs.length, 'قسم')} • ${counted(refs.values.fold(0, (n, l) => n + l.length), 'إضبارة')}', false),
      RefPart.tree => ('${counted(sections, 'قسم')} • ${counted(folders, 'إضبارة')}${_yearNo == null ? '' : ' في ${screenDigits('$_yearNo')}'}', false),
      RefPart.keys => ('${counted(SectionKeys.of(s).all.length, 'قسم')} لها مفتاح', false),
      RefPart.units => s.units.isEmpty ? ('لا توجد جهات بعد', false) : ('${counted(s.units.length, 'جهة')} يعرفها البرنامج', false),
      RefPart.digits => (screenIndic ? 'تظهر هكذا: ١٢٣' : 'تظهر هكذا: 123', false),
    };
  }

  int? get _yearNo => s.years.where((y) => y.id == _year).firstOrNull?.year;

  Widget _tile(RefPart p, {bool selected = false}) {
    final sf = Surfaces.of(context);
    final (text, missing) = _state(p);
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: Semantics(
        button: true,
        selected: selected,
        child: SurfaceRow(
          key: Key('ref_part_${p.name}'),
          panel: selected,
          radius: 22,
          padding: const EdgeInsetsDirectional.fromSTEB(12, 11, 10, 11),
          onTap: () => setState(() => _part = p),
          child: Row(children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(gradient: Surfaces.vertical(sf.badge), borderRadius: BorderRadius.circular(15)),
              child: Icon(p.icon, size: 25, color: sf.onBadge),
            ),
            const SizedBox(width: 13),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(p.title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                const SizedBox(height: 2),
                Row(children: [
                  if (missing) ...[Icon(Icons.error_outline_rounded, size: 16, color: selected ? dangerOn(context, sf.onPanel) : Theme.of(context).colorScheme.error), const SizedBox(width: 4)],
                  Expanded(child: Text(text, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, height: 1.4, color: selected ? sf.onPanelSoft : sf.onRowSoft))),
                ]),
              ]),
            ),
            const SizedBox(width: 6),
            const Icon(Icons.chevron_right_rounded, size: 26),
          ]),
        ),
      ),
    );
  }

  Widget _hub({RefPart? selected}) {
    final sf = Surfaces.of(context), missing = RefPart.values.where((p) => _state(p).$2).length;
    return DecoratedBox(
      decoration: sf.page == null ? const BoxDecoration() : BoxDecoration(gradient: Surfaces.vertical(sf.page!)),
      child: ListView(key: const Key('ref_hub'), padding: const EdgeInsets.fromLTRB(12, 12, 12, 24), children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(6, 0, 6, 12),
        child: Row(children: [
          Icon(missing == 0 ? Icons.verified_rounded : Icons.info_rounded, color: sf.gold ? goldLine : Theme.of(context).colorScheme.primary),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              missing == 0 ? 'كل ما تحتاجه الأرشفة مكتمل' : 'أكمل المؤشَّر بعلامة حتى تُكتب نماذجك كاملة',
              style: TextStyle(fontWeight: FontWeight.w700, height: 1.4, color: sf.onPage),
            ),
          ),
        ]),
      ),
      for (final p in RefPart.values) _tile(p, selected: p == selected),
      OtherFormsTile(ctx: widget.ctx),
    ]),
    );
  }

  /// محتوى القسم المفتوح.
  Widget _body(RefPart p) => ListView(key: PageStorageKey('ref_${p.name}'), padding: const EdgeInsets.fromLTRB(12, 6, 12, 96), children: switch (p) {
        RefPart.mine => [_mineGroup()],
        RefPart.templates => [TemplatesPanel(ctx: widget.ctx)],
        RefPart.folders => [FolderRefsPanel(ctx: widget.ctx, yearId: _year)],
        RefPart.tree => [_treeGroup()],
        RefPart.keys => [_keysGroup()],
        RefPart.units => [_unitsGroup()],
        RefPart.digits => _digitGroups(),
      });

  @override
  Widget build(BuildContext context) {
    final sf = Surfaces.of(context), wide = MediaQuery.sizeOf(context).width >= wideLayoutWidth, part = _part;
    final shown = wide ? part ?? RefPart.values.first : part;
    return PopScope(
      canPop: wide || part == null || part == widget.part,
      onPopInvokedWithResult: (done, _) {
        if (!done) setState(() => _part = null);
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(wide || part == null ? 'المراجع' : part.title),
          flexibleSpace: sf.bar == null ? null : DecoratedBox(decoration: BoxDecoration(gradient: Surfaces.vertical(sf.bar!)), child: const SizedBox.expand()),
          actions: [
            UndoButton(
              ctx: widget.ctx,
              onDone: () => setState(() {
                _own.text = s.ownUnit;
                if (!s.years.any((y) => y.id == _year)) _year = s.years.firstOrNull?.id;
              }),
            ),
          ],
        ),
        body: shown == null
            ? _hub()
            : wide
                ? Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    SizedBox(width: 350, child: _hub(selected: shown)),
                    Expanded(child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 980), child: _body(shown)))),
                  ])
                : _body(shown),
      ),
    );
  }

  Widget _mineGroup() => FormGroup(
          title: 'وحدتي',
          icon: Icons.shield_rounded,
          subtitle: 'تُكتب في الوثائق الصادرة وفي عنوان الفهرس، ويمكن تغييرها في أي وقت.',
          children: [
            LabeledField(
              fieldKey: const Key('archive_own_unit'),
              label: 'اسم وحدتي الكامل',
              controller: _own,
              minLines: 1,
              maxLines: 3,
              hint: 'مثل: الفوج … اللواء … قيادة الفرقة …',
            ),
            LabeledField(
              fieldKey: const Key('archive_formation'),
              label: 'التشكيل',
              help: 'يظهر في عنوان فهرس الأضابير.',
              controller: _formation,
              minLines: 1,
              maxLines: 3,
            ),
            Text('أسماء أخرى لوحدتي (مختصرة أو قديمة)', style: Theme.of(context).textTheme.titleSmall),
            Text('مثل «ف مش٢ ل مش٣٧». يتعرّف البرنامج منها على الصادرة والكتاب الأصلي من «إلى/»، ويتعلم أشكالاً جديدة تلقائياً. اضغط على الاسم لتعديله.',
                style: Theme.of(context).textTheme.bodySmall),
            Wrap(key: const Key('archive_own_codes'), spacing: 6, runSpacing: 6, children: [
              for (var i = 0; i < _codes.length; i++)
                InputChip(
                  key: Key('archive_own_code_$i'),
                  label: Text(_codes[i]),
                  onPressed: () async {
                    final v = await _ask('تعديل اسم الوحدة', 'الاسم', _codes[i]);
                    if (v == null || v.isEmpty || !mounted) return;
                    setState(() => _codes[i] = v);
                    await _keepCodes();
                  },
                  deleteButtonTooltipMessage: 'حذف',
                  deleteIconColor: Theme.of(context).colorScheme.error,
                  onDeleted: () async {
                    if (!await confirmDanger(context, title: 'حذف الاسم «${_codes[i]}»؟', note: 'لن يتعرّف البرنامج على وحدتك بهذا الاسم بعد حذفه.') || !mounted) return;
                    setState(() => _codes.removeAt(i));
                    await _keepCodes();
                  },
                ),
              ActionChip(
                key: const Key('archive_own_code_add'),
                avatar: const Icon(Icons.add_rounded, size: 18),
                label: const Text('إضافة اسم'),
                onPressed: () async {
                  final v = await _ask('اسم آخر لوحدتي', 'الاسم', '');
                  if (v == null || v.isEmpty || !mounted) return;
                  if (_codes.any((c) => arabicKey(c) == arabicKey(v))) return;
                  setState(() => _codes.add(v));
                  await _keepCodes();
                },
              ),
            ]),
            if (s.yearUnits.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text('اسم الوحدة لكل سنة', style: Theme.of(context).textTheme.titleSmall),
              Text('للسنوات القديمة اسم وحدتها الثابت (من سجلاتها)، ويُعتمد في الصادر الجديد فيها. اضغط لتعديله.',
                  style: Theme.of(context).textTheme.bodySmall),
              for (final e in (s.yearUnits.entries.toList()..sort((a, b) => a.key.compareTo(b.key))))
                ListTile(
                  key: Key('archive_year_unit_${e.key}'),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Text(e.key, style: const TextStyle(fontWeight: FontWeight.w700)),
                  title: Text(e.value),
                  trailing: const Icon(Icons.edit_rounded, size: 18),
                  onTap: () async {
                    final v = await _ask('اسم الوحدة لسنة ${e.key}', 'الاسم', e.value);
                    if (v == null || v.isEmpty || !mounted) return;
                    final n = s.setYearUnit(int.parse(e.key), v);
                    final y = s.years.where((y) => '${y.year}' == e.key).firstOrNull;
                    // الصادرة تغيّر اسم وحدتها: سجلاتها وفهرس سنتها تُكتب من جديد
                    if (y != null) widget.ctx.rewriteYear(y.id);
                    await widget.ctx.commit(registers: y == null ? const [] : s.foldersOfYear(y.id));
                    if (!mounted) return;
                    setState(() {});
                    (ScaffoldMessenger.of(context)..hideCurrentSnackBar()).showSnackBar(SnackBar(content: Text('سنة ${e.key}: $v${n > 0 ? ' (تحدّث $n صادر)' : ''}')));
                  },
                ),
            ],
            const SizedBox(height: 4),
            FilledButton.icon(
              key: const Key('archive_own_save'),
              style: saveFilled(context),
              icon: const Icon(Icons.save_rounded),
              label: const Text('حفظ معلومات وحدتي'),
              onPressed: _saveOwn,
            ),
          ],
        );

  List<Widget> _digitGroups() {
    final digits = widget.ctx.digits;
    return [
        FormGroup(
          title: 'شكل الأرقام',
          icon: Icons.format_list_numbered_rtl_rounded,
          subtitle: 'في شاشات الأرشفة وعند الكتابة. النماذج الرسمية تبقى أرقامها كما هي.',
          children: [
            SegmentedButton<bool>(
              key: const Key('ref_numerals'),
              segments: const [ButtonSegment(value: false, label: Text('123')), ButtonSegment(value: true, label: Text('١٢٣'))],
              selected: {screenIndic},
              onSelectionChanged: (v) async {
                await widget.ctx.setNumerals(v.first);
                if (mounted) setState(() {});
              },
            ),
          ],
        ),
        FormGroup(
          title: 'رقم الإضبارة في العدد',
          icon: Icons.pin_rounded,
          children: [
            SettingRow(
              title: 'عدد أجزاء رقم الإضبارة',
              subtitle: 'مثل ٤٥/٢ = جزآن',
              control: DropdownButton<int>(
                value: s.fileRefParts,
                items: [for (final n in [1, 2, 3]) DropdownMenuItem(value: n, child: Text('$n'))],
                onChanged: (v) async {
                  s.fileRefParts = v ?? 2;
                  await s.save();
                  if (mounted) setState(() {});
                },
              ),
            ),
            Text('القارئ تعلّم ${digits.learnedCount} شكل رقم • ${layoutsOf(s).length} شكل وثيقة', style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
    ];
  }

  Widget _unitsGroup() {
    final units = _q.isEmpty ? s.units : s.units.where((u) => arabicKey(u.name).contains(_q) || u.codes.any((c) => arabicKey(c).contains(_q))).toList();
    return FormGroup(
          title: 'الوحدات ورموزها',
          icon: Icons.account_tree_rounded,
          subtitle: 'الجهات التي تصلك منها الكتب، واختصاراتها. لا تُضاف وحدتك هنا (مكانها في الأعلى).',
          trailing: FilledButton.tonalIcon(key: const Key('archive_add_unit'), icon: const Icon(Icons.add_rounded), label: const Text('إضافة'), onPressed: _editUnit),
          children: [
            SearchBox(hint: 'ابحث باسم أو رمز', onChanged: (v) => setState(() => _q = arabicKey(v))),
            if (units.isEmpty)
              Text(s.units.isEmpty ? 'لا توجد وحدات بعد.' : 'لا توجد نتائج لهذا البحث.', style: Theme.of(context).textTheme.bodySmall),
            for (final u in units)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(u.name),
                subtitle: u.codes.isEmpty ? null : Text(u.codes.join(' • ')),
                trailing: const Icon(Icons.edit_rounded),
                onTap: () => _editUnit(u),
              ),
          ],
        );
  }

  Widget _treeGroup() => FormGroup(
          title: 'الأقسام والأضابير',
          icon: Icons.folder_copy_rounded,
          subtitle: 'اضغط على اسم القسم أو الإضبارة لتعديله. يُحدَّث العدد تلقائياً.',
          children: [
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final y in s.years) ChoiceChip(label: Text('${y.year}'), selected: y.id == _year, onSelected: (_) => setState(() => _year = y.id)),
            ]),
            if (_year != null)
              for (final sec in s.sectionsOf(_year!))
                Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(children: [
                    Icon(Icons.apartment_rounded, size: 20, color: Theme.of(context).colorScheme.primary),
                    const SizedBox(width: 8),
                    Expanded(child: Text(sec.name, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
                    IconButton(key: Key('ref_section_${sec.id}'), tooltip: 'تعديل القسم أو حذفه', icon: const Icon(Icons.edit_rounded, size: 20), onPressed: () => _editSection(sec)),
                  ]),
                  for (final f in s.foldersOf(sec.id))
                    ListTile(
                      key: Key('ref_folder_${f.id}'),
                      dense: true,
                      contentPadding: const EdgeInsetsDirectional.only(start: 8),
                      leading: const Icon(Icons.folder_rounded, size: 20),
                      title: Text(f.name),
                      subtitle: Text('رقم ${showNumber(f.number)}'),
                      trailing: Text('${counted(s.approvedOf(f).length, 'وثيقة')}'),
                      onTap: () => _editFolder(f),
                    ),
                ]),
          ],
        );
}

/// سلة المحذوفات: 30 يوم مع الاسترجاع، والحذف النهائي بتأكيد.
class TrashScreen extends StatefulWidget {
  const TrashScreen({super.key, required this.ctx});
  final ArchiveCtx ctx;
  @override
  State<TrashScreen> createState() => _TrashScreenState();
}

class _TrashScreenState extends State<TrashScreen> {
  ArchiveStore get s => widget.ctx.store;
  bool _busy = false;
  final _sel = Selection<String>();
  List<ArchiveDoc> get _picked => [for (final d in s.trashed) if (_sel.has(d.id)) d];

  void _say(String m) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(m)));

  /// رقمها أُعطي لكتاب آخر بعد حذفها: لا يدخل السجل رقمان، ترجع للمراجعة. يرجع الكتاب الآخر.
  ArchiveDoc? _back(ArchiveDoc d) {
    s.restore(d);
    final twin = d.status == DocStatus.approved ? s.blockingDuplicatesOf(d).firstOrNull?.doc : null;
    if (twin != null) s.unapprove(d);
    return twin;
  }

  Future<void> _restoreSelected() => _do(() async {
        final list = _picked;
        var review = 0;
        await widget.ctx.undo.group('استرجاع ${counted(list.length, 'وثيقة', gen: true)}', () async {
          for (final d in list) {
            if (_back(d) != null) review++;
          }
          await widget.ctx.commit(registers: {for (final d in list) s.folderOf(d)});
        });
        _sel.clear();
        if (mounted) _say('رجعت ${counted(list.length, 'وثيقة')} إلى أضابيرها${review > 0 ? '، منها $review للمراجعة لأن رقمها مستخدم الآن' : ''}');
      });

  Future<void> _purgeSelected() async {
    final list = _picked;
    if (!await confirmDelete(context, list.length, what: 'نهائياً', note: 'تُحذف الوثائق وصورها من السلة. يمكنك التراجع خلال أسبوعين من زر «تراجع».')) return;
    await _do(() async {
      await widget.ctx.undo.group('حذف نهائي لـ${counted(list.length, 'وثيقة', gen: true)}', () async {
        for (final d in list) {
          await s.purge(only: d);
        }
      });
      _sel.clear();
      if (mounted) _say('حُذفت ${counted(list.length, 'وثيقة')} نهائياً');
    });
  }

  /// عملية وحدة بوقتها (الضغط مرتين ما يسترجع/يحذف مرتين)، والخطأ يبين.
  Future<void> _do(Future<void> Function() f) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await f();
    } catch (e) {
      if (mounted) (ScaffoldMessenger.of(context)..hideCurrentSnackBar()).showSnackBar(SnackBar(content: Text('تعذّر: ${friendlyError(e)}')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = s.trashed;
    return Scaffold(
      appBar: _sel.active
          ? selectionBar(
              context: context,
              count: _picked.length,
              onCancel: () => setState(_sel.clear),
              onSelectAll: () => setState(() => _sel.all(list.map((d) => d.id))),
              actions: [
                IconButton(key: const Key('sel_restore'), tooltip: 'استرجاع المحدد', icon: const Icon(Icons.restore_rounded), onPressed: _busy ? null : _restoreSelected),
                IconButton(key: const Key('sel_delete'), tooltip: 'حذف نهائي للمحدد', icon: const DangerIcon(Icons.delete_forever_rounded), onPressed: _busy ? null : _purgeSelected),
              ],
            )
          : AppBar(
        title: const Text('سلة المحذوفات'),
        actions: [
          UndoButton(ctx: widget.ctx, onDone: () => setState(() {})),
          if (list.isNotEmpty) selectButton(() => setState(_sel.start)),
        ],
        bottom: _busy ? const PreferredSize(preferredSize: Size.fromHeight(4), child: LinearProgressIndicator()) : null,
      ),
      body: list.isEmpty
          ? const EmptyState(icon: Icons.delete_outline_rounded, title: 'السلة فارغة', hint: 'الوثائق المحذوفة تبقى هنا 30 يوماً ويمكن استعادتها.')
          : ListView(children: [
              for (final d in list)
                ListTile(
                  title: Text('${d.kind.label} رقم ${d.number.isEmpty ? '؟' : showNumber(d.number)} — ${d.subject}', maxLines: 2, overflow: TextOverflow.ellipsis),
                  subtitle: Text('${s.describe(s.folderOf(d))}\nيُحذف نهائياً بعد ${counted(ArchiveStore.trashDays - DateTime.now().difference(d.deletedAt!).inDays, 'يوم', gen: true)}'),
                  isThreeLine: true,
                  selected: _sel.has(d.id),
                  leading: _sel.active ? Checkbox(key: Key('trash_pick_${d.id}'), value: _sel.has(d.id), onChanged: (_) => setState(() => _sel.toggle(d.id))) : null,
                  onLongPress: () => setState(() => _sel.toggle(d.id)),
                  onTap: _sel.active ? () => setState(() => _sel.toggle(d.id)) : null,
                  trailing: _sel.active ? null : Wrap(children: [
                    IconButton(
                      key: Key('trash_restore_${d.id}'),
                      tooltip: 'استرجاع',
                      icon: const Icon(Icons.restore_rounded),
                      onPressed: _busy
                          ? null
                          : () => _do(() async {
                                if (!d.isDeleted) return;
                                final twin = _back(d);
                                await widget.ctx.commit(registers: [s.folderOf(d)]);
                                if (!context.mounted) return;
                                (ScaffoldMessenger.of(context)..hideCurrentSnackBar()).showSnackBar(SnackBar(
                                    content: Text(twin == null
                                        ? 'رجعت الوثيقة ${showNumber(d.number)} إلى إضبارة «${s.folderOf(d).name}»'
                                        : 'رجعت ${showNumber(d.number)} للمراجعة: رقمها مستخدم الآن في إضبارة «${s.folderOf(twin).name}»')));
                              }),
                    ),
                    IconButton(
                      key: Key('trash_purge_${d.id}'),
                      tooltip: 'حذف نهائي',
                      icon: const DangerIcon(Icons.delete_forever_rounded),
                      onPressed: _busy ? null : () async {
                        final ok = await showDialog<bool>(
                          context: context,
                          builder: (ctx) => AlertDialog(
                            title: const Text('حذف نهائي؟'),
                            content: const Text('ستُحذف الوثيقة وصورها من السلة. يمكنك التراجع خلال أسبوعين من زر «تراجع».'),
                            actions: [
                              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
                              FilledButton(style: dangerFilled(ctx), key: const Key('trash_purge_ok'), onPressed: () => Navigator.pop(ctx, true), child: const Text('حذف نهائي')),
                            ],
                          ),
                        );
                        if (ok != true) return;
                        await _do(() async {
                          if (!s.docs.contains(d)) return;
                          await s.purge(only: d);
                        });
                      },
                    ),
                  ]),
                ),
            ]),
    );
  }
}

/// سجل العمليات: الإضافة والتعديل والاعتماد والحذف بالتاريخ والوقت.
class LogScreen extends StatelessWidget {
  const LogScreen({super.key, required this.ctx});
  final ArchiveCtx ctx;
  @override
  Widget build(BuildContext context) {
    final log = ctx.store.log.reversed.toList();
    return Scaffold(
      appBar: AppBar(title: const Text('سجل العمليات')),
      body: ListView.builder(
        itemCount: log.length,
        itemBuilder: (_, i) {
          final e = log[i];
          final t = e.at;
          return ListTile(
            dense: true,
            title: Text(e.action),
            subtitle: Text(e.details),
            trailing: Text('${t.year}/${t.month.toString().padLeft(2, '0')}/${t.day.toString().padLeft(2, '0')}\n'
                '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}'),
          );
        },
      ),
    );
  }
}
