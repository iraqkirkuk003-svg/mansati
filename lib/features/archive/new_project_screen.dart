import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../core/ar_text.dart';
import '../../core/archive/archive_import_years.dart' show carryFromPackage, carrySettings;
import '../../core/archive/archive_move.dart' show archiveCounts, dirHasFiles, findExistingArchives, safeFolderName;
import '../../core/archive/archive_store.dart';
import '../../core/archive/folder_refs.dart' show folderRefsOf;
import '../../core/errors.dart';
import '../common/pick.dart' show runWithProgress;
import '../common/ui.dart';
import 'archive_ctx.dart';
import 'folder_refs_ui.dart' show importFolderRefs;
import 'project_place.dart';

/// من أين يأخذ المشروع الجديد مرجعه.
enum RefsFrom { project, package, file, none }

/// ما اختاره المستخدم: مكان المشروع، ومن أين مرجعه.
class NewProject {
  NewProject(this.path, this.refs, [this.source]);
  final String path;
  final RefsFrom refs;

  /// مسار المشروع أو الحزمة.
  final String? source;
}

/// إنشاء مشروع جديد: اسمه ومكانه، ومراجعه (من مشروع على الجهاز، أو حزمة من جهاز آخر، أو ملف، أو تُكتب لاحقاً).
class NewProjectScreen extends StatefulWidget {
  const NewProjectScreen({super.key, required this.base, required this.others, this.current, this.name = ''});

  /// المجلد الذي يُنشأ فيه (المستندات).
  final String base;

  /// مشاريع الجهاز: المسار، وعدد أضابيره.
  final List<(String, int)> others;
  final String? current;
  final String name;
  @override
  State<NewProjectScreen> createState() => _NewProjectScreenState();
}

class _NewProjectScreenState extends State<NewProjectScreen> {
  late final _name = TextEditingController(text: widget.name);
  late var _base = widget.base;
  late var _refs = widget.others.isEmpty ? RefsFrom.file : RefsFrom.project;
  late var _project = widget.current ?? widget.others.firstOrNull?.$1;
  String? _package, _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  String get _path => '${_base.endsWith(Platform.pathSeparator) ? _base : '$_base${Platform.pathSeparator}'}${safeFolderName(_name.text)}';

  Future<void> _go() async {
    if (safeFolderName(_name.text).isEmpty) return setState(() => _error = 'اكتب اسم المشروع');
    if (_refs == RefsFrom.package && _package == null) return setState(() => _error = 'اختر ملف الحزمة، أو غيّر مصدر المراجع');
    if (await dirHasFiles(Directory(_path))) {
      if (mounted) setState(() => _error = 'يوجد مجلد «${safeFolderName(_name.text)}» فيه ملفات: اختر اسماً آخر');
      return;
    }
    if (mounted) Navigator.pop(context, NewProject(_path, _refs, _refs == RefsFrom.project ? _project : _package));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, soft = Theme.of(context).textTheme.bodySmall;
    return Scaffold(
      appBar: AppBar(title: const Text('إنشاء مشروع جديد')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 24), children: [
            FormGroup(title: 'الاسم والمكان', icon: Icons.create_new_folder_rounded, children: [
              TextField(
                key: const Key('project_name'),
                controller: _name,
                onChanged: (_) => setState(() => _error = null),
                decoration: const InputDecoration(labelText: 'اسم المشروع (مثل: أرشيف 2027)'),
              ),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(child: Text('المكان: $_path', style: soft)),
                OutlinedButton.icon(
                  key: const Key('project_place'),
                  icon: const Icon(Icons.drive_folder_upload_rounded, size: 18),
                  label: const Text('مكان آخر'),
                  onPressed: () async {
                    final p = await pickProjectPlace(context, parent: true, title: 'المجلد الذي يُنشأ فيه المشروع');
                    if (p != null && mounted) setState(() => _base = p);
                  },
                ),
              ]),
              if (placeNote(_path) case final note?) Text(note, style: TextStyle(color: cs.error, height: 1.5)),
            ]),
            FormGroup(
              title: 'المراجع',
              icon: Icons.menu_book_rounded,
              subtitle: 'الأقسام ومفاتيحها، وأضابيرها وأرقامها، وأسماء الوحدات، والنماذج. لا تُنقل السنوات ولا الوثائق.',
              children: [
                RadioGroup<RefsFrom>(
                  groupValue: _refs,
                  onChanged: (v) => setState(() => _refs = v ?? _refs),
                  child: Column(children: [
                    if (widget.others.isNotEmpty)
                      const RadioListTile(key: Key('refs_from_project'), contentPadding: EdgeInsets.zero, value: RefsFrom.project, title: Text('من مشروع على هذا الجهاز'), subtitle: Text('مرجعه ونماذجه وما تعلّمه')),
                    const RadioListTile(key: Key('refs_from_package'), contentPadding: EdgeInsets.zero, value: RefsFrom.package, title: Text('من مشروعي على جهاز آخر'), subtitle: Text('ملف حزمة نيكسا: من الجهاز الآخر «النسخ والمزامنة» ← حفظ نسخة')),
                    const RadioListTile(key: Key('refs_from_file'), contentPadding: EdgeInsets.zero, value: RefsFrom.file, title: Text('من ملف فيه جدول الأضابير'), subtitle: Text('إكسل أو وورد أو PDF أو صورة: تختاره بعد الإنشاء مباشرة')),
                    const RadioListTile(key: Key('refs_from_none'), contentPadding: EdgeInsets.zero, value: RefsFrom.none, title: Text('أكتبها لاحقاً')),
                  ]),
                ),
                if (_refs == RefsFrom.project && widget.others.length > 1)
                  DropdownButton<String>(
                    key: const Key('refs_project'),
                    isExpanded: true,
                    value: _project,
                    items: [for (final (p, n) in widget.others) DropdownMenuItem(value: p, child: Text('${_last(p)} (${counted(n, 'إضبارة')})', overflow: TextOverflow.ellipsis))],
                    onChanged: (v) => setState(() => _project = v),
                  ),
                if (_refs == RefsFrom.project && widget.others.length == 1) Text('«${_last(widget.others.single.$1)}»: ${counted(widget.others.single.$2, 'إضبارة')}', style: soft),
                if (_refs == RefsFrom.package)
                  OutlinedButton.icon(
                    key: const Key('refs_package'),
                    icon: const Icon(Icons.folder_zip_rounded),
                    label: Text(_package == null ? 'اختيار ملف الحزمة' : _last(_package!)),
                    onPressed: () async {
                      final r = await FilePicker.pickFiles(dialogTitle: 'حزمة أرشيف نيكسا (zip)');
                      final p = r.firstOrNull?.path;
                      if (p != null && mounted) {
                        setState(() {
                          _package = p;
                          _error = null;
                        });
                      }
                    },
                  ),
              ],
            ),
            if (_error != null) Padding(padding: const EdgeInsets.all(8), child: Text(_error!, key: const Key('project_error'), style: TextStyle(color: cs.error, fontWeight: FontWeight.w700))),
            const SizedBox(height: 8),
            FilledButton.icon(key: const Key('project_create'), icon: const Icon(Icons.check_rounded), label: const Text('إنشاء المشروع'), onPressed: _go),
          ]),
        ),
      ),
    );
  }
}

/// جلب المراجع إلى المشروع المفتوح (الناقص فقط): من مشروع على الجهاز، أو حزمة من جهاز آخر، أو ملف. true = أُضيف شيء.
Future<bool> bringRefs(BuildContext context, ArchiveCtx c, {String? yearId}) async {
  final bases = {c.store.root.parent.path, Directory(await ArchiveCtx.defaultRoot()).parent.path}, others = <(String, int)>[];
  for (final f in await findExistingArchives(bases.map(Directory.new))) {
    if (f == c.store.root.absolute.path || others.any((x) => x.$1 == f) || !await ArchiveCtx.mineOrFree(f)) continue;
    others.add((f, (await archiveCounts(f)).$1));
  }
  if (!context.mounted) return false;
  final from = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Padding(padding: EdgeInsets.fromLTRB(16, 0, 16, 4), child: Text('جلب المراجع', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17))),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text('أسماء الأضابير وأرقامها، والأقسام والوحدات والنماذج. يُضاف الناقص فقط، وما في مشروعك لا يتغير.', textAlign: TextAlign.center),
          ),
          for (final (p, n) in others)
            ListTile(
              key: Key('bring_from_${_last(p)}'),
              leading: const Icon(Icons.inventory_2_rounded),
              title: Text('من مشروع «${_last(p)}»'),
              subtitle: Text(counted(n, 'إضبارة')),
              onTap: () => Navigator.pop(ctx, p),
            ),
          ListTile(key: const Key('bring_package'), leading: const Icon(Icons.folder_zip_rounded), title: const Text('من حزمة وصلت من جهاز آخر'), subtitle: const Text('ملف «نيكسا - أرشيف …» (zip)'), onTap: () => Navigator.pop(ctx, '__zip__')),
          ListTile(key: const Key('bring_file'), leading: const Icon(Icons.table_view_rounded), title: const Text('من ملف فيه جدول الأضابير'), subtitle: const Text('إكسل أو وورد أو PDF أو صورة'), onTap: () => Navigator.pop(ctx, '__file__')),
        ]),
      ),
    ),
  );
  if (from == null || !context.mounted) return false;
  int count() => folderRefsOf(c.store).values.fold(0, (a, l) => a + l.length);
  final was = count();
  if (from == '__file__') {
    await importFolderRefs(context, c, yearId: yearId);
  } else {
    var path = from;
    if (from == '__zip__') {
      final p = (await FilePicker.pickFiles(dialogTitle: 'حزمة أرشيف نيكسا (zip)')).firstOrNull?.path;
      if (p == null || !context.mounted) return false;
      path = p;
    }
    final done = await runWithProgress(context, 'جارٍ جلب المراجع…', () => c.undo.group('جلب المراجع', () async {
          from == '__zip__' ? await carryFromPackage(File(path), c.store, missing: true) : await carrySettings(await ArchiveStore.open(Directory(path)), c.store, missing: true);
          await c.commit();
          return true;
        }));
    if (done != true) return false;
  }
  if (!context.mounted) return true;
  final n = count() - was;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(n == 0 ? 'لا جديد: كل ما فيه موجود في مرجعك' : 'أُضيفت ${counted(n, 'إضبارة')} إلى المرجع: أسماؤها تُكتب وحدها الآن')));
  return true;
}

String _last(String p) => p.split(RegExp(r'[\\/]')).where((x) => x.isNotEmpty).last;

/// بعد فتح المشروع الجديد: مراجعه من المصدر المختار. يرجع null، أو سبب التعذّر (والمشروع يبقى).
Future<String?> applyProjectRefs(ArchiveCtx c, NewProject p, {ArchiveStore? from}) async {
  try {
    switch (p.refs) {
      case RefsFrom.project:
        if (p.source == null) return null;
        await carrySettings(from ?? await ArchiveStore.open(Directory(p.source!)), c.store);
      case RefsFrom.package:
        await carryFromPackage(File(p.source!), c.store);
      case RefsFrom.file || RefsFrom.none:
        return null;
    }
    await c.commit();
    return null;
  } catch (e) {
    return 'أُنشئ المشروع، ولم تُجلب المراجع: ${friendlyError(e)}';
  }
}
