import 'dart:io';

import '../common/pick_files.dart';
import 'package:flutter/material.dart';

import '../../core/archive/archive_store.dart';
import '../../core/archive/archive_text.dart';
import '../../core/archive/folder_refs.dart';
import '../../core/archive/folder_refs_import.dart';
import '../../core/errors.dart';
import '../common/pick.dart';
import '../common/ui.dart';
import 'archive_ctx.dart';
import '../../core/ar_text.dart';
import 'new_folder_fields.dart' show FolderNumberFormatter;
import 'package:flutter/services.dart' show FilteringTextInputFormatter;
import '../../core/archive/section_keys.dart';
import 'archive_edit_ui.dart' show keyOwner;
import 'new_project_screen.dart' show bringRefs, openRefsCompare;
import '../../core/archive/refs_compare.dart';
import '../common/danger.dart';

/// بالمرجع: «مرجع الأضابير لكل قسم» — الأقسام الي إلها مرجع، واستيراد من ملف.
class FolderRefsPanel extends StatefulWidget {
  const FolderRefsPanel({super.key, required this.ctx, this.yearId});
  final ArchiveCtx ctx;
  final String? yearId;
  @override
  State<FolderRefsPanel> createState() => _FolderRefsPanelState();
}

class _FolderRefsPanelState extends State<FolderRefsPanel> {
  @override
  Widget build(BuildContext context) {
    final refs = folderRefsOf(widget.ctx.store);
    return FormGroup(
      title: 'مرجع الأضابير لكل قسم',
      icon: Icons.playlist_add_check_rounded,
      subtitle: 'تُحفظ قائمة أضابير كل قسم (الاسم والرقم) مرة واحدة لكل السنوات: في كل سنة جديدة تُنشأ الأقسام وأضابيرها تلقائياً، '
          'وبزر القسم تُضاف الناقصة. ولا تتغير الموجودة.',
      trailing: FilledButton.tonalIcon(
        key: const Key('refs_import'),
        icon: const Icon(Icons.upload_file_rounded),
        label: const Text('من ملف'),
        onPressed: () async {
          await importFolderRefs(context, widget.ctx, yearId: widget.yearId);
          if (mounted) setState(() {});
        },
      ),
      children: [
        Wrap(spacing: 8, runSpacing: 8, children: [
          FilledButton.tonalIcon(
            key: const Key('refs_by_hand'),
            icon: const Icon(Icons.edit_note_rounded),
            label: const Text('إضافة قسم وأضابيره بالكتابة'),
            onPressed: () async {
              await writeFolderRefs(context, widget.ctx, yearId: widget.yearId);
              if (mounted) setState(() {});
            },
          ),
          OutlinedButton.icon(
            key: const Key('refs_bring'),
            icon: const Icon(Icons.move_down_rounded),
            label: const Text('من مشروع أو جهاز آخر'),
            onPressed: () async {
              await bringRefs(context, widget.ctx, yearId: widget.yearId);
              if (mounted) setState(() {});
            },
          ),
        ]),
        if (refs.isEmpty)
          Text('لا يوجد مرجع بعد. اكتبه، أو اختر ملفاً (وورد، إكسل، صورة أو PDF) فيه جدول الأضابير: اسمها ورقمها.',
              style: Theme.of(context).textTheme.bodySmall),
        for (final e in refs.entries)
          ListTile(
            key: Key('refs_section_${e.key}'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.apartment_rounded),
            title: Text(e.key),
            subtitle: Text('${counted(e.value.length, 'إضبارة')} في المرجع'),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.edit_rounded),
              IconButton(
                key: Key('refs_delete_${e.key}'),
                tooltip: 'حذف مرجع القسم',
                icon: const DangerIcon(Icons.delete_outline_rounded),
                onPressed: () async {
                  final ok = await showDialog<bool>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      title: Text('حذف مرجع قسم «${e.key}»؟'),
                      content: const Text('تُحذف قائمة المرجع فقط: الأضابير والوثائق الموجودة لا تتغير.'),
                      actions: [
                        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
                        FilledButton(style: dangerFilled(ctx), key: const Key('refs_delete_yes'), onPressed: () => Navigator.pop(ctx, true), child: const Text('حذف')),
                      ],
                    ),
                  );
                  if (ok != true) return;
                  setFolderRefs(widget.ctx.store, e.key, const []);
                  await widget.ctx.store.save();
                  if (mounted) setState(() {});
                },
              ),
            ]),
            onTap: () async {
              await Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) => FolderRefsEditScreen(
                    ctx: widget.ctx,
                    yearId: widget.yearId,
                    replace: true,
                    groups: [(e.key, [for (final r in e.value) ParsedFolderRef(e.key, FolderRef(r.name, r.number))])],
                  ),
                ),
              );
              if (mounted) setState(() {});
            },
          ),
      ],
    );
  }
}

/// مرجع قسم بالكتابة: اسم القسم ومفتاحه، وأضابيره (اسم ورقم). [section] = القسم إذا فُتحت منه.
Future<void> writeFolderRefs(BuildContext context, ArchiveCtx c, {String? section, String? yearId}) => Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => FolderRefsEditScreen(ctx: c, yearId: yearId, byHand: true, groups: [(section ?? '', [for (var i = 0; i < 3; i++) ParsedFolderRef(section ?? '', FolderRef('', ''))])]),
      ),
    );

/// يختار ملف ويقراه، ويفتح شاشة المراجعة. [section] = القسم إذا فتحتها من القسم نفسه.
Future<void> importFolderRefs(BuildContext context, ArchiveCtx c, {String? section, String? yearId}) async {
  final picked = await pickFilesOf(
    ext: ['xlsx', 'xls', 'docx', 'csv', 'pdf', 'jpg', 'jpeg', 'png', 'webp', 'heic'],
    title: 'ملف فيه قائمة الأضابير (اسم ورقم)',
  );
  final p = picked.firstOrNull;
  if (p == null || !context.mounted) return;
  final bytes = await p.readAsBytes();
  // نسخة مؤقتة (بعض الأجهزة ما تعطي مسار، والـ PDF يحتاج مسار)
  final tmp = File('${Directory.systemTemp.path}${Platform.pathSeparator}refs_${DateTime.now().microsecondsSinceEpoch}_${safeName(p.name)}');
  await tmp.writeAsBytes(bytes);
  if (!context.mounted) return;
  final rows = await runTask(context, 'قراءة الأضابير من «${p.name}»', allowBackground: false, (task) async {
    return folderRefsFromFile(p.name, bytes, path: tmp.path, progress: (f, t) {
      task.check();
      task.fraction(f, t);
    });
  });
  if (rows == null || !context.mounted) return;
  if (rows.isEmpty) {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('لم يُعثر على أضابير في الملف'),
        content: const Text('يجب أن يحتوي على جدول: عمود لاسم الإضبارة وعمود لرقمها (مثل «رقم الاضبارة» و«اسم الاضبارة»).'),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('حسناً'))],
      ),
    );
    return;
  }
  // مجموعات حسب عمود القسم بالملف (إذا ماكو: قسم وحد، اسمه من القسم الي فتحت منه أو تكتبه)
  final groups = <(String, List<ParsedFolderRef>)>[];
  for (final r in rows) {
    final name = r.section.isNotEmpty ? r.section : (section ?? '');
    final g = groups.where((x) => arabicKey(x.$1) == arabicKey(name)).firstOrNull;
    if (g == null) {
      groups.add((name, [r]));
    } else {
      g.$2.add(r);
    }
  }
  await Navigator.push(
    context,
    MaterialPageRoute<void>(builder: (_) => FolderRefsEditScreen(ctx: c, groups: groups, yearId: yearId, source: p.name)),
  );
}

class _Row {
  _Row(String name, String number, this.note)
      : name = TextEditingController(text: name),
        number = TextEditingController(text: showNumber(number));
  final TextEditingController name, number;
  String note;
  bool on = true;
}

class _Group {
  _Group(String section, this.rows, String key) : section = TextEditingController(text: section), sectionKey = TextEditingController(text: key);
  final TextEditingController section, sectionKey;
  final List<_Row> rows;
}

/// مراجعة قبل الحفظ: كل اضبارة باسمها ورقمها (تنعدل أو تنشال)، واسم قسمها.
/// [replace]: تعديل مرجع موجود (القائمة تبدّله)؛ وإلا استيراد (يندمج: الجديد ينضاف، ونفس الرقم ياخذ الاسم الجديد).
class FolderRefsEditScreen extends StatefulWidget {
  const FolderRefsEditScreen({super.key, required this.ctx, required this.groups, this.yearId, this.replace = false, this.byHand = false, this.source});
  final ArchiveCtx ctx;
  final List<(String, List<ParsedFolderRef>)> groups;
  final String? yearId;
  final bool replace;

  /// كتابة جديدة: السطور الفارغة تُتجاهل.
  final bool byHand;
  final String? source;
  @override
  State<FolderRefsEditScreen> createState() => _FolderRefsEditScreenState();
}

class _FolderRefsEditScreenState extends State<FolderRefsEditScreen> {
  ArchiveStore get s => widget.ctx.store;
  late final List<_Group> _groups = [
    for (final (sec, rows) in widget.groups) _Group(sec, [for (final r in rows) _Row(r.ref.name, r.ref.number, r.note)], SectionKeys.of(s).keyOf(sec) ?? ''),
  ];
  late final _oldNames = [for (final g in widget.groups) g.$1];
  bool _saving = false;

  @override
  void dispose() {
    for (final g in _groups) {
      g.section.dispose();
      g.sectionKey.dispose();
      for (final r in g.rows) {
        r.name.dispose();
        r.number.dispose();
      }
    }
    super.dispose();
  }

  List<String> get _knownSections {
    final names = <String>{};
    for (final x in s.sections) {
      names.add(x.name);
    }
    names.addAll(folderRefsOf(s).keys);
    return names.toList();
  }

  // تنبيه جديد يبدّل الي قبله فوراً (ما ينتظر دوره)
  void _snack(String m) => messengerOf(mounted ? context : null)
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(m)));

  Future<void> _save() async {
    // تدقيق: كل اضبارة مأشرة إلها اسم ورقم، وكل مجموعة إلها قسم، وماكو رقم مكرر
    final seen = <String, String>{};
    if (widget.byHand) {
      for (final g in _groups) {
        for (final r in g.rows) {
          if (r.name.text.trim().isEmpty && numberKey(r.number.text).isEmpty) r.on = false;
        }
      }
      if (_groups.every((g) => g.rows.every((r) => !r.on))) {
        for (final g in _groups) {
          for (final r in g.rows) {
            r.on = true;
          }
        }
        setState(() {});
        return _snack('اكتب إضبارة واحدة على الأقل: اسمها ورقمها');
      }
    }
    for (final g in _groups) {
      final on = g.rows.where((r) => r.on).toList();
      if (on.isEmpty) continue;
      if (g.section.text.trim().isEmpty) {
        _snack('اكتب اسم القسم');
        return;
      }
      final key = westernDigits(g.sectionKey.text.trim()), owner = keyOwner(s, key, g.section.text.trim());
      if (owner != null) {
        _snack('المفتاح $key لقسم «$owner»: لكل قسم مفتاح واحد');
        return;
      }
      for (final r in on) {
        final k = numberKey(r.number.text);
        if (r.name.text.trim().isEmpty || k.isEmpty) {
          _snack('إضبارة بلا ${r.name.text.trim().isEmpty ? 'اسم' : 'رقم'}: أكملها أو ألغِ تحديدها');
          return;
        }
        if (seen.containsKey(k)) {
          _snack('الرقم ${showNumber(r.number.text)} مكرر («${seen[k]}» و«${r.name.text.trim()}»)');
          return;
        }
        seen[k] = r.name.text.trim();
      }
    }
    // المرجع فيه نفس الأرقام بأسماء أو أقسام أخرى: يرى الفرق ويختار، ولا يُبدَّل شيء بصمت
    if (!widget.replace) {
      final there = <String, List<FolderRef>>{};
      for (final g in _groups) {
        final list = [for (final r in g.rows) if (r.on) FolderRef(r.name.text.trim(), westernDigits(r.number.text.trim()))];
        if (list.isNotEmpty) (there[g.section.text.trim()] ??= []).addAll(list);
      }
      if (compareRefs(folderRefsOf(s), there).any((r) => const {RefDiff.name, RefDiff.number, RefDiff.section}.contains(r.status))) {
        final did = await openRefsCompare(context, widget.ctx, RefSource(widget.source ?? 'ما كتبته الآن', there), takeNames: true);
        if (!did || !mounted) return;
        for (final g in _groups) {
          final name = g.section.text.trim(), key = westernDigits(g.sectionKey.text.trim());
          if (name.isNotEmpty && key != (SectionKeys.of(s).keyOf(name) ?? '')) setSectionKey(s, name, key);
        }
        await s.save();
        if (mounted) Navigator.pop(context);
        return;
      }
    }
    setState(() => _saving = true);
    try {
      final saved = <String>[];
      for (var gi = 0; gi < _groups.length; gi++) {
        final g = _groups[gi];
        final name = g.section.text.trim();
        final list = [for (final r in g.rows) if (r.on) FolderRef(r.name.text.trim(), westernDigits(r.number.text.trim()))];
        if (widget.replace) {
          // القسم انعاد تسميته بالمرجع: القديم ينشال
          final old = gi < _oldNames.length ? _oldNames[gi] : '';
          if (old.isNotEmpty && arabicKey(old) != arabicKey(name)) setFolderRefs(s, old, []);
          setFolderRefs(s, name, list);
        } else {
          if (list.isEmpty) continue;
          final merged = [for (final r in folderRefsFor(s, name)) FolderRef(r.name, r.number)];
          for (final r in list) {
            final i = merged.indexWhere((m) => numberKey(m.number) == numberKey(r.number));
            if (i >= 0) {
              merged[i].name = r.name;
            } else {
              merged.add(r);
            }
          }
          setFolderRefs(s, name, merged);
        }
        // المفتاح يُحفظ إذا كتبه المستخدم مختلفاً عمّا يعرفه البرنامج
        final key = westernDigits(g.sectionKey.text.trim());
        if (key != (SectionKeys.of(s).keyOf(name) ?? '')) setSectionKey(s, name, key);
        if (list.isNotEmpty) saved.add(name);
      }
      await s.save();
      if (!mounted) return;
      if (saved.isNotEmpty && s.years.isNotEmpty) await _offerApply(saved);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      _snack(friendlyError(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// بعد الحفظ: يضيف الأضابير الناقصة لسنة (الأقسام الناقصة تنعمل).
  Future<void> _offerApply(List<String> sections) async {
    var yearId = widget.yearId ?? s.years.first.id;
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: const Text('حُفظ المرجع ✅'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('هل أُضيف الأضابير الناقصة الآن إلى ${sections.length == 1 ? 'قسم «${sections.first}»' : '${counted(sections.length, 'قسم')}'} في سنة:'),
            const SizedBox(height: 8),
            Wrap(spacing: 6, children: [
              for (final y in s.years)
                ChoiceChip(label: Text('${y.year}'), selected: y.id == yearId, onSelected: (_) => set(() => yearId = y.id)),
            ]),
            const SizedBox(height: 8),
            Text('لا تتغير الموجودة. وكل سنة جديدة تضيفها تأخذ المرجع تلقائياً.', style: Theme.of(ctx).textTheme.bodySmall),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('لاحقاً')),
            FilledButton(key: const Key('refs_apply'), onPressed: () => Navigator.pop(ctx, true), child: const Text('أضف')),
          ],
        ),
      ),
    );
    if (go != true || !mounted) return;
    final res = RefApplyResult();
    for (final name in sections) {
      var sec = s.sectionsOf(yearId).where((x) => arabicKey(x.name) == arabicKey(name)).firstOrNull;
      if (sec == null) {
        sec = s.addSection(yearId, name);
        res.addedSections.add(sec);
      }
      applyFolderRefs(s, sec, res);
    }
    if (!mounted) return;
    await commitRefResult(context, widget.ctx, res);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final total = _groups.fold<int>(0, (n, g) => n + g.rows.where((r) => r.on).length);
    final known = _knownSections;
    return Scaffold(
      appBar: AppBar(title: Text(widget.replace || widget.byHand ? 'مرجع الأضابير' : 'مراجعة الأضابير المقروءة')),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
          child: FilledButton.icon(
            key: const Key('refs_save'),
            icon: const Icon(Icons.save_rounded),
            label: Text('حفظ المرجع (${counted(total, 'إضبارة')})'),
            onPressed: _saving ? null : _save,
          ),
        ),
      ),
      body: ListView(padding: const EdgeInsets.fromLTRB(12, 4, 12, 24), children: [
        if (widget.source != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text('من «${widget.source}». راجعها: ما عليه ⚠ يحتاج إلى تصحيح، وألغِ تحديد ما لا تريده.',
                style: Theme.of(context).textTheme.bodySmall),
          ),
        for (var gi = 0; gi < _groups.length; gi++)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                TextField(
                  key: Key('refs_group_section_$gi'),
                  controller: _groups[gi].section,
                  decoration: const InputDecoration(labelText: 'القسم', prefixIcon: Icon(Icons.apartment_rounded)),
                  onChanged: (v) => setState(() => _groups[gi].sectionKey.text = SectionKeys.of(s).keyOf(v) ?? ''),
                ),
                const SizedBox(height: 8),
                TextField(
                  key: Key('refs_group_key_$gi'),
                  controller: _groups[gi].sectionKey,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9\u0660-\u0669\u06F0-\u06F9]'))],
                  decoration: const InputDecoration(labelText: 'مفتاح القسم (أول رقم من يمين رقم الإضبارة)', prefixIcon: Icon(Icons.vpn_key_rounded)),
                ),
                if (known.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Wrap(spacing: 6, runSpacing: 4, children: [
                      for (final k in known)
                        ActionChip(
                          label: Text(k),
                          onPressed: () => setState(() {
                            _groups[gi].section.text = k;
                            _groups[gi].sectionKey.text = SectionKeys.of(s).keyOf(k) ?? '';
                          }),
                        ),
                    ]),
                  ),
                const SizedBox(height: 8),
                for (var ri = 0; ri < _groups[gi].rows.length; ri++) _rowTile(gi, ri, cs),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(
                    key: Key('refs_add_row_$gi'),
                    icon: const Icon(Icons.add_rounded),
                    label: const Text('إضبارة'),
                    onPressed: () => setState(() => _groups[gi].rows.add(_Row('', '', ''))),
                  ),
                ),
              ]),
            ),
          ),
      ]),
    );
  }

  Widget _rowTile(int gi, int ri, ColorScheme cs) {
    final r = _groups[gi].rows[ri];
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Checkbox(key: Key('refs_on_${gi}_$ri'), value: r.on, onChanged: (v) => setState(() => r.on = v ?? true)),
          Expanded(
            child: TextField(
              key: Key('refs_name_${gi}_$ri'),
              controller: r.name,
              enabled: r.on,
              decoration: const InputDecoration(labelText: 'اسم الإضبارة', isDense: true),
              onChanged: (_) => setState(() => r.note = ''),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 104,
            child: TextField(
              key: Key('refs_number_${gi}_$ri'),
              controller: r.number,
              enabled: r.on,
              textAlign: TextAlign.center,
              inputFormatters: [FolderNumberFormatter()],
              decoration: const InputDecoration(labelText: 'الرقم', isDense: true),
              onChanged: (_) => setState(() => r.note = ''),
            ),
          ),
        ]),
        if (r.note.isNotEmpty && r.on)
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 48, top: 2),
            child: Text('⚠ ${r.note}', style: TextStyle(color: cs.error, fontSize: 12)),
          ),
      ]),
    );
  }
}

/// يحفظ الأضابير الي انضافت من المرجع (سجلاتها والفهرس) ويبين النتيجة.
Future<void> commitRefResult(BuildContext context, ArchiveCtx c, RefApplyResult res) async {
  if (res.added.isNotEmpty || res.addedSections.isNotEmpty) {
    await runWithProgress(context, 'جارٍ إضافة ${counted(res.added.length, 'إضبارة', gen: true)}…', () async {
      await c.store.ensureFolders();
      await c.commit(registers: res.added);
    });
  }
  if (!context.mounted) return;
  final lines = [
    if (res.addedSections.isNotEmpty) 'أُضيف ${counted(res.addedSections.length, 'قسم')}: ${res.addedSections.map((x) => x.name).join('، ')}',
    'أُضيفت ${counted(res.added.length, 'إضبارة')}',
    if (res.existing > 0) '${res.existing} موجودة مسبقاً (لم تتغير)',
    if (res.skipped.isNotEmpty) 'لم تُضف ${res.skipped.length}:\n${res.skipped.join('\n')}',
  ];
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('الأضابير من المرجع'),
      content: SingleChildScrollView(child: Text(lines.join('\n'))),
      actions: [TextButton(key: const Key('refs_result_ok'), onPressed: () => Navigator.pop(ctx), child: const Text('حسناً'))],
    ),
  );
}
