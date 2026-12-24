import 'package:flutter/material.dart';

import '../../core/archive/archive_index.dart' show formationOf, writeIndex;
import '../../core/archive/archive_store.dart';
import '../../core/archive/archive_text.dart';
import '../../core/archive/reader.dart';
import 'archive_ctx.dart';
import 'templates_ui.dart';

/// المرجع: اسم وحدتي (للصادرة)، الوحدات ورموزها واختصاراتها (تنضاف وتتعدل)، وكل قسم واضباراته
/// وعدد الوثائق بكل وحدة (يتحدث تلقائياً).
class ReferenceScreen extends StatefulWidget {
  const ReferenceScreen({super.key, required this.ctx, this.yearId});
  final ArchiveCtx ctx;
  final String? yearId;
  @override
  State<ReferenceScreen> createState() => _ReferenceScreenState();
}

class _ReferenceScreenState extends State<ReferenceScreen> {
  ArchiveStore get s => widget.ctx.store;
  late final _own = TextEditingController(text: s.ownUnit);
  late final _formation = TextEditingController(text: formationOf(s));
  late final _codes = TextEditingController(text: s.ownCodes.join('\n'));
  late String? _year = widget.yearId ?? (s.years.isEmpty ? null : s.years.first.id);
  String _q = '';

  @override
  void dispose() {
    _own.dispose();
    _formation.dispose();
    _codes.dispose();
    super.dispose();
  }

  Future<void> _editUnit([RefUnit? u]) async {
    final name = TextEditingController(text: u?.name ?? '');
    final codes = TextEditingController(text: u?.codes.join('، ') ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(u == null ? 'وحدة جديدة بالمرجع' : 'تعديل وحدة'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(key: const Key('archive_unit_name'), controller: name, decoration: const InputDecoration(labelText: 'الاسم الرسمي الكامل')),
          TextField(
            key: const Key('archive_unit_codes'),
            controller: codes,
            decoration: const InputDecoration(labelText: 'الرموز والاختصارات (افصل بفارزة)'),
          ),
        ]),
        actions: [
          if (u != null)
            TextButton(
              onPressed: () async {
                final sure = await showDialog<bool>(
                  context: ctx,
                  builder: (c2) => AlertDialog(
                    title: Text('حذف «${u.name}» من المرجع؟'),
                    content: const Text('الوثائق ما تتأثر، بس المرة الجاية ما يعرف هذي الجهة تلقائياً.'),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(c2, false), child: const Text('إلغاء')),
                      FilledButton(onPressed: () => Navigator.pop(c2, true), child: const Text('حذف')),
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
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  /// اسم وحدتي والتشكيل وأشكال الكتابة: ينحفظ، والصادرة بالاسم القديم تتحدّث، وكل السجلات والفهارس تنكتب من جديد.
  Future<void> _saveOwn() async {
    final n = s.changeOwnUnit(_own.text);
    s.extra['formation'] = _formation.text.trim();
    s.ownCodes = _codes.text.split('\n');
    await widget.ctx.commit(registers: s.folders);
    for (final y in s.years) {
      try {
        await writeIndex(s, y);
      } catch (_) {}
    }
    _snack(n > 0 ? 'انحفظ • تحدّثت $n وثيقة صادرة وكل السجلات والفهارس' : 'انحفظ • انكتبت السجلات والفهارس من جديد');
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

  Future<void> _editFolder(ArchiveFolder f) async {
    final name = await _ask('اسم الاضبارة', 'الاسم', f.name);
    if (name == null || name.isEmpty || !mounted) return;
    final num = await _ask('رقم الاضبارة', 'الرقم', f.number);
    if (num == null || num.isEmpty) return;
    try {
      await s.renameFolder(f, name, num);
      await widget.ctx.commit(registers: [f]);
      _snack('تعدّلت: مجلدها وسجلها والفهرس');
    } on StateError catch (e) {
      _snack(e.message);
    }
    if (mounted) setState(() {});
  }

  Future<void> _editSection(ArchiveSection sec) async {
    final name = await _ask('اسم القسم', 'الاسم', sec.name);
    if (name == null || name.isEmpty) return;
    try {
      final fs = await s.renameSection(sec, name);
      await widget.ctx.commit(registers: fs);
      _snack('تعدّل القسم ومجلده');
    } on StateError catch (e) {
      _snack(e.message);
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final units = _q.isEmpty ? s.units : s.units.where((u) => arabicKey(u.name).contains(_q) || u.codes.any((c) => arabicKey(c).contains(_q))).toList();
    final digits = widget.ctx.digits;
    return Scaffold(
      appBar: AppBar(title: const Text('المرجع')),
      body: ListView(padding: const EdgeInsets.all(12), children: [
        const Text('اسم وحدتي (ينكتب بالوثائق الصادرة، ويتغير بأي وقت)', style: TextStyle(fontWeight: FontWeight.w700)),
        Row(children: [
          Expanded(child: TextField(key: const Key('archive_own_unit'), controller: _own)),
          IconButton(
            key: const Key('archive_own_save'),
            icon: const Icon(Icons.save_rounded),
            onPressed: _saveOwn,
          ),
        ]),
        TextField(
            key: const Key('archive_formation'),
            controller: _formation,
            decoration: const InputDecoration(labelText: 'التشكيل (يطلع بعنوان فهرس الأضابير)'),
            onSubmitted: (_) => _saveOwn()),
        TextField(
            key: const Key('archive_own_codes'),
            controller: _codes,
            minLines: 1,
            maxLines: 4,
            decoration: const InputDecoration(
                labelText: 'شلون تنكتب وحدتي بالكتب (اختصارات، سطر لكل وحدة)',
                helperText: 'مثل «ف مش٢ ل مش٣٧». منها يعرف الكتاب الأصلي من «إلى/» و«نسخة إلى»، ويتعلمها وحده من تحدد الأصل'),
            onSubmitted: (_) => _saveOwn()),
        const SizedBox(height: 8),
        TemplatesPanel(ctx: widget.ctx),
        const Divider(),
        Row(children: [
          const Expanded(child: Text('عدد أجزاء رقم الاضبارة بالعدد (مثل ٤٥/٢ = 2)')),
          DropdownButton<int>(
            value: s.fileRefParts,
            items: [for (final n in [1, 2, 3]) DropdownMenuItem(value: n, child: Text('$n'))],
            onChanged: (v) async {
              s.fileRefParts = v ?? 2;
              await s.save();
              setState(() {});
            },
          ),
        ]),
        Text('القارئ تعلّم ${digits.learnedCount} شكل رقم • ${layoutsOf(s).length} شكل وثيقة', style: Theme.of(context).textTheme.bodySmall),
        const Divider(height: 24),
        Row(children: [
          const Expanded(child: Text('الوحدات ورموزها', style: TextStyle(fontWeight: FontWeight.w700))),
          FilledButton.tonalIcon(key: const Key('archive_add_unit'), icon: const Icon(Icons.add_rounded), label: const Text('إضافة'), onPressed: _editUnit),
        ]),
        TextField(decoration: const InputDecoration(prefixIcon: Icon(Icons.search_rounded), isDense: true, hintText: 'ابحث'), onChanged: (v) => setState(() => _q = arabicKey(v))),
        for (final u in units)
          ListTile(
            title: Text(u.name),
            subtitle: u.codes.isEmpty ? null : Text(u.codes.join(' • ')),
            trailing: const Icon(Icons.edit_rounded),
            onTap: () => _editUnit(u),
          ),
        const Divider(height: 24),
        const Text('الأقسام والاضبارات وعدد الوثائق', style: TextStyle(fontWeight: FontWeight.w700)),
        Wrap(spacing: 6, children: [
          for (final y in s.years) ChoiceChip(label: Text('${y.year}'), selected: y.id == _year, onSelected: (_) => setState(() => _year = y.id)),
        ]),
        if (_year != null)
          for (final sec in s.sectionsOf(_year!)) ...[
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Row(children: [
                Expanded(child: Text(sec.name, style: const TextStyle(fontWeight: FontWeight.w700))),
                IconButton(key: Key('ref_section_${sec.id}'), tooltip: 'تعديل اسم القسم', icon: const Icon(Icons.edit_rounded, size: 18), onPressed: () => _editSection(sec)),
              ]),
            ),
            for (final f in s.foldersOf(sec.id))
              ListTile(
                key: Key('ref_folder_${f.id}'),
                dense: true,
                title: Text(f.name),
                subtitle: Text('رقم ${rtlNumber(f.number)} • اضغط للتعديل'),
                trailing: Text('${s.approvedOf(f).length} وثيقة'),
                onTap: () => _editFolder(f),
              ),
          ],
      ]),
    );
  }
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

  @override
  Widget build(BuildContext context) {
    final list = s.trashed;
    return Scaffold(
      appBar: AppBar(title: const Text('سلة المحذوفات')),
      body: list.isEmpty
          ? const Center(child: Text('السلة فارغة'))
          : ListView(children: [
              for (final d in list)
                ListTile(
                  title: Text('${d.kind.label} رقم ${d.number.isEmpty ? '؟' : rtlNumber(d.number)} — ${d.subject}', maxLines: 2, overflow: TextOverflow.ellipsis),
                  subtitle: Text('${s.describe(s.folderOf(d))}\nينحذف نهائياً بعد ${ArchiveStore.trashDays - DateTime.now().difference(d.deletedAt!).inDays} يوم'),
                  isThreeLine: true,
                  trailing: Wrap(children: [
                    IconButton(
                      tooltip: 'استرجاع',
                      icon: const Icon(Icons.restore_rounded),
                      onPressed: () async {
                        s.restore(d);
                        await widget.ctx.commit(registers: [s.folderOf(d)]);
                        setState(() {});
                      },
                    ),
                    IconButton(
                      tooltip: 'حذف نهائي',
                      icon: const Icon(Icons.delete_forever_rounded),
                      onPressed: () async {
                        final ok = await showDialog<bool>(
                          context: context,
                          builder: (ctx) => AlertDialog(
                            title: const Text('حذف نهائي؟'),
                            content: const Text('الوثيقة وصورها تنحذف ولا ترجع.'),
                            actions: [
                              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
                              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حذف نهائي')),
                            ],
                          ),
                        );
                        if (ok != true) return;
                        await s.purge(only: d);
                        await s.save();
                        setState(() {});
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
