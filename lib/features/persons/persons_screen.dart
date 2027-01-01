import 'dart:convert';

import 'package:flutter/material.dart';
import '../common/ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/file_store.dart';
import '../../core/normalize.dart';
import '../common/pick.dart';
import '../common/recent_files.dart';
import '../reader/reader_screen.dart';
import '../common/hint.dart';
import '../common/selection.dart';
import '../common/search_box.dart';
import '../../core/ar_text.dart';
import '../common/danger.dart';
import '../../core/app_trash.dart';
import '../../core/errors.dart';

/// ملف شخص: اسمه ورقمه وكل مستمسكاته وملفاته (اختياري).
class Person {
  Person({required this.id, required this.name, this.stat = '', this.note = '', List<String>? files})
      : files = files ?? [];
  final String id;
  String name, stat, note;
  final List<String> files;

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'stat': stat, 'note': note, 'files': files};
  static Person fromJson(Map<String, dynamic> j) => Person(
        id: j['id'] as String,
        name: j['name'] as String,
        stat: j['stat'] as String? ?? '',
        note: j['note'] as String? ?? '',
        files: [for (final f in (j['files'] as List? ?? const [])) '$f'],
      );
}

const _k = 'persons_v1';

Future<List<Person>> loadPersons() async {
  final raw = (await SharedPreferences.getInstance()).getString(_k);
  if (raw == null) return [];
  try {
    return [for (final j in jsonDecode(raw) as List) Person.fromJson(j as Map<String, dynamic>)];
  } catch (_) {
    return [];
  }
}

Future<void> savePersons(List<Person> l) async =>
    (await SharedPreferences.getInstance()).setString(_k, jsonEncode([for (final p in l) p.toJson()]));

const _delNote = 'ينتقل الشخص إلى سلة المهملات 30 يوماً. وتبقى ملفاته في القارئ.';

/// false: لم تُكتب السلة (لا مساحة مثلاً)، فلا يُحذف شيء.
Future<bool> personsToTrash(List<Person> l) async {
  try {
    await (await AppTrash.instance()).put([
      for (final p in l) TrashItem(id: 'person_${p.id}', type: 'person', title: p.name, note: p.stat, at: DateTime.now(), data: p.toJson()),
    ]);
    return true;
  } catch (e) {
    messengerOf(null)?.showSnackBar(SnackBar(content: Text('لم يُحذف: ${friendlyError(e)}')));
    return false;
  }
}

/// يرجع من السلة (ما رجع، ما تعذّر). الموجود برقمه نفسه لا يتكرر.
Future<(int, int)> personsFromTrash(AppTrash t, List<TrashItem> items) async {
  final all = await loadPersons();
  final (ok, bad) = await t.takeBack(items, (i) async {
    final p = Person.fromJson(i.data);
    if (!all.any((x) => x.id == p.id)) all.add(p);
    await savePersons(all);
  });
  return (ok.length, bad);
}

class PersonsScreen extends StatefulWidget {
  const PersonsScreen({super.key});
  @override
  State<PersonsScreen> createState() => _PersonsScreenState();
}

class _PersonsScreenState extends State<PersonsScreen> {
  List<Person> _all = [];
  String _q = '';
  final _sel = Selection<String>();

  @override
  void initState() {
    super.initState();
    loadPersons().then((l) => mounted ? setState(() => _all = l) : null);
  }

  Future<void> _edit(Person? p) async {
    final name = TextEditingController(text: p?.name ?? '');
    final stat = TextEditingController(text: p?.stat ?? '');
    final note = TextEditingController(text: p?.note ?? '');
    String? error;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setD) => AlertDialog(
        scrollable: true,
        title: Text(p == null ? 'شخص جديد' : 'تعديل'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: name, decoration: InputDecoration(labelText: 'الاسم الكامل', errorText: error)),
          const SizedBox(height: 12),
          TextField(controller: stat, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'الرقم الإحصائي (اختياري)')),
          const SizedBox(height: 12),
          TextField(controller: note, decoration: const InputDecoration(labelText: 'ملاحظة (اختياري)')),
        ]),
        actions: [
          if (p != null)
            TextButton(
              style: dangerPlain(ctx),
              onPressed: () async {
                if (!await confirmDelete(ctx, 1, note: _delNote)) return;
                if (!await personsToTrash([p]) || !ctx.mounted) return;
                _all.remove(p);
                Navigator.pop(ctx, true);
              },
              child: const Text('حذف'),
            ),
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(
            onPressed: () {
              if (name.text.trim().isEmpty) return setD(() => error = 'اكتب الاسم');
              if (p == null) {
                _all.add(Person(id: '${DateTime.now().microsecondsSinceEpoch}', name: name.text.trim(), stat: stat.text.trim(), note: note.text.trim()));
              } else {
                p
                  ..name = name.text.trim()
                  ..stat = stat.text.trim()
                  ..note = note.text.trim();
              }
              Navigator.pop(ctx, true);
            },
            child: const Text('حفظ'),
          ),
        ],
      )),
    );
    for (final c in [name, stat, note]) {
      disposeSoon(c);
    }
    if (ok == true) {
      await savePersons(_all);
      if (mounted) setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final q = compareKey(_q);
    final shown = _all.where((p) => q.isEmpty || compareKey(p.name).contains(q) || compareKey(p.stat).contains(q)).toList()
      ..sort((a, b) => a.name.compareTo(b.name));
    return PopScope(
      canPop: !_sel.active,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(_sel.clear);
      },
      child: Scaffold(
      appBar: _sel.active
          ? selectionBar(
              context: context,
              count: _sel.length,
              onCancel: () => setState(_sel.clear),
              onSelectAll: () => setState(() => _sel.all(shown.map((p) => p.id))),
              actions: [
                IconButton(
                  key: const Key('sel_delete'),
                  tooltip: 'حذف',
                  icon: const DangerIcon(Icons.delete_outline_rounded),
                  onPressed: () async {
                    if (!await confirmDelete(context, _sel.length, note: _delNote)) return;
                    if (!await personsToTrash([for (final p in _all) if (_sel.has(p.id)) p])) return;
                    _all.removeWhere((p) => _sel.has(p.id));
                    await savePersons(_all);
                    if (mounted) setState(_sel.clear);
                  },
                ),
              ],
            )
          : AppBar(title: const Text('ملفات الأشخاص'), actions: [if (_all.isNotEmpty) selectButton(() => setState(_sel.start))]),
      floatingActionButton: _all.isEmpty ? null : FloatingActionButton.extended(
        icon: const Icon(Icons.person_add_rounded),
        label: const Text('شخص جديد'),
        onPressed: () => _edit(null),
      ),
      body: _all.isEmpty ? StartPanel(
        icon: Icons.people_alt_rounded,
        title: 'لا يوجد أشخاص بعد',
        text: 'أضف شخصاً لتجمع ملفاته ومستمسكاته في مكان واحد. هذا القسم اختياري.',
        action: 'شخص جديد',
        actionIcon: Icons.person_add_rounded,
        onAction: () => _edit(null),
        points: const [
          (Icons.search_rounded, 'بحث بالاسم أو الرقم الإحصائي'),
          (Icons.folder_shared_rounded, 'كل ملفات الشخص معاً'),
          (Icons.badge_rounded, 'ومستمسكاته'),
        ],
      ) : Column(children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: SearchBox(
            hint: 'ابحث بالاسم أو الرقم الإحصائي',
            onChanged: (v) => setState(() => _q = v),
          ),
        ),
        Expanded(
          child: shown.isEmpty
              ? EmptyState(
                  icon: Icons.people_alt_rounded,
                  title: 'لا نتائج لهذا البحث',
                  hint: 'جرّب جزءاً من الاسم أو الرقم الإحصائي.',
                )
              : ListView(padding: const EdgeInsets.fromLTRB(12, 0, 12, 90), children: [
                  // بالحاسبة: بطاقات بأعمدة تملي العرض
                  TileGrid(minWidth: 340, gap: 10, children: [
                  for (final p in shown)
                    Card(
                    margin: EdgeInsets.zero,
                    child: ListTile(
                      selected: _sel.has(p.id),
                      leading: _sel.has(p.id)
                          ? const CircleAvatar(child: Icon(Icons.check_rounded))
                          : CircleAvatar(child: Text(p.name.isEmpty ? '؟' : p.name.characters.first)),
                      title: Text(p.name),
                      subtitle: Text([if (p.stat.isNotEmpty) p.stat, '${counted(p.files.length, 'ملف')}', if (p.note.isNotEmpty) p.note].join(' • ')),
                      trailing: _sel.active ? null : IconButton(tooltip: 'تعديل', icon: const Icon(Icons.edit_rounded), onPressed: () => _edit(p)),
                      onTap: () async {
                        if (_sel.active) {
                          setState(() => _sel.toggle(p.id));
                          return;
                        }
                        await Navigator.push(context, MaterialPageRoute(builder: (_) => _PersonPage(person: p, all: _all)));
                        if (mounted) setState(() {});
                      },
                      // ضغطة مطوّلة تحدد (حذف عدة أشخاص)، والتعديل من زر القلم
                      onLongPress: () => setState(() => _sel.toggle(p.id)),
                    )),
                  ]),
                ]),
        ),
      ]),
      ),
    );
  }
}

class _PersonPage extends StatefulWidget {
  const _PersonPage({required this.person, required this.all});
  final Person person;
  final List<Person> all;
  @override
  State<_PersonPage> createState() => _PersonPageState();
}

class _PersonPageState extends State<_PersonPage> {
  List<StoredFile> _files = [];
  final _sel = Selection<String>();
  List<StoredFile> get _picked => [for (final f in _files) if (_sel.has(f.id)) f];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final store = await FileStore.instance();
    if (!mounted) return;
    final byId = {for (final f in store.files) f.id: f};
    setState(() => _files = [for (final id in widget.person.files) if (byId[id] != null) byId[id]!]);
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.person;
    return Scaffold(
      appBar: _sel.active
          ? selectionBar(
              context: context,
              count: _sel.length,
              onCancel: () => setState(_sel.clear),
              onSelectAll: () => setState(() => _sel.all(_files.map((f) => f.id))),
              actions: [
                IconButton(
                    key: const Key('sel_share'),
                    tooltip: 'مشاركة',
                    icon: const Icon(Icons.share_rounded),
                    onPressed: () => shareFiles(context, [for (final f in _picked) (f.name, f.path)])),
                IconButton(
                  key: const Key('sel_save'),
                  tooltip: 'حفظ بمجلد بالجهاز',
                  icon: const Icon(Icons.save_alt_rounded),
                  onPressed: () async {
                    final n = await copyToDeviceFolder(context, [for (final f in _picked) (f.name, f.path)]);
                    if (n != null && context.mounted) {
                      setState(_sel.clear);
                      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('حُفظ ${counted(n, 'ملف')} في المجلد ✅')));
                    }
                  },
                ),
                IconButton(
                  key: const Key('sel_unlink'),
                  tooltip: 'إزالة من ملف الشخص',
                  icon: const Icon(Icons.link_off_rounded),
                  onPressed: () async {
                    p.files.removeWhere(_sel.has);
                    await savePersons(widget.all);
                    _sel.clear();
                    await _load();
                  },
                ),
              ],
            )
          : AppBar(title: Text(p.name), actions: [if (_files.isNotEmpty) selectButton(() => setState(_sel.start))]),
      floatingActionButton: FloatingActionButton.extended(
        icon: const Icon(Icons.attach_file_rounded),
        label: const Text('إضافة ملفات'),
        onPressed: () async {
          final picked = await pickStoredFiles(context, title: 'مستمسكات وملفات ${p.name}');
          for (final f in picked) {
            if (!p.files.contains(f.id)) p.files.add(f.id);
          }
          await savePersons(widget.all);
          await _load();
        },
      ),
      body: _files.isEmpty
          ? const EmptyState(icon: Icons.folder_open_rounded, title: 'لا توجد ملفات لهذا الشخص بعد', hint: 'اضغط + لإضافة ملف أو مستمسك.')
          : ListView(children: [
              if (p.stat.isNotEmpty) ListTile(leading: const Icon(Icons.numbers_rounded), title: Text(p.stat)),
              for (final f in _files)
                ListTile(
                  selected: _sel.has(f.id),
                  leading: _sel.has(f.id) ? const Icon(Icons.check_circle_rounded) : Icon(f.kind.icon, color: f.kind.color),
                  title: Text(f.name),
                  onLongPress: () => setState(() => _sel.toggle(f.id)),
                  onTap: () => _sel.active ? setState(() => _sel.toggle(f.id)) : openStoredFile(context, f),
                  trailing: _sel.active ? null : IconButton(
                    icon: const Icon(Icons.link_off_rounded),
                    tooltip: 'إزالة من ملف الشخص',
                    onPressed: () async {
                      p.files.remove(f.id);
                      await savePersons(widget.all);
                      await _load();
                    },
                  ),
                ),
            ]),
    );
  }
}
