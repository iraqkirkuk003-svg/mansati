import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../core/archive/archive_excel.dart';
import '../../core/archive/archive_store.dart';
import '../../core/archive/archive_text.dart';
import '../../core/archive/reader.dart';
import '../../core/errors.dart';
import '../common/output.dart';
import '../ids/scan_editor.dart' show scanPagesAuto;
import 'archive_ctx.dart';
import 'doc_screen.dart';

enum _Filter { all, outgoing, incoming, pending }

/// اضبارة: إضافة وثيقة صادرة أو واردة (بنفس المجلد)، الوثائق بالتسلسل، والجديدة مميزة لحد الاعتماد.
class FolderScreen extends StatefulWidget {
  const FolderScreen({super.key, required this.ctx, required this.folder});
  final ArchiveCtx ctx;
  final ArchiveFolder folder;
  @override
  State<FolderScreen> createState() => _FolderScreenState();
}

class _FolderScreenState extends State<FolderScreen> {
  _Filter _filter = _Filter.all;
  String _query = '';
  bool _busy = false;

  ArchiveStore get s => widget.ctx.store;

  void _snack(String m) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  /// مصدر الوثيقة: ماسح الهاتف، صور أو PDF. كل ملف/مسح = وثيقة (الصفحة الأولى أساس والباقي مرفقات).
  Future<void> _add(DocKind kind) async {
    final src = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text('إضافة وثيقة ${kind.label} لاضبارة «${widget.folder.name}»', style: const TextStyle(fontWeight: FontWeight.w700)),
          ),
          if (Platform.isAndroid)
            ListTile(
              key: const Key('archive_src_scan'),
              leading: const Icon(Icons.document_scanner_rounded),
              title: const Text('ماسح الهاتف (وثيقة وحدة بكل صفحاتها)'),
              onTap: () => Navigator.pop(ctx, 'scan'),
            ),
          ListTile(
            key: const Key('archive_src_files'),
            leading: const Icon(Icons.photo_library_rounded),
            title: const Text('صور أو PDF (كل ملف وثيقة)'),
            onTap: () => Navigator.pop(ctx, 'files'),
          ),
          ListTile(
            key: const Key('archive_src_one'),
            leading: const Icon(Icons.collections_rounded),
            title: const Text('عدة صور = وثيقة وحدة (الأولى أساس والباقي مرفقات)'),
            onTap: () => Navigator.pop(ctx, 'one'),
          ),
        ]),
      ),
    );
    if (src == null || !mounted) return;
    final groups = <List<File>>[];
    if (src == 'scan') {
      final pages = await scanPagesAuto(context);
      if (pages.isEmpty) return;
      final files = <File>[];
      for (var i = 0; i < pages.length; i++) {
        final f = File('${Directory.systemTemp.path}${Platform.pathSeparator}scan_${DateTime.now().microsecondsSinceEpoch}_$i.jpg');
        await f.writeAsBytes(pages[i]);
        files.add(f);
      }
      groups.add(files);
    } else {
      final picked = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['jpg', 'jpeg', 'png', 'webp', 'bmp', 'tif', 'tiff', 'pdf'],
        dialogTitle: 'اختار الوثائق',
      );
      // نسخة مؤقتة من كل ملف (الأصل ما يتغير، وبعض الأجهزة ما تعطي مسار مباشر)
      final paths = <String>[];
      for (final pf in picked) {
        final t = File('${Directory.systemTemp.path}${Platform.pathSeparator}in_${DateTime.now().microsecondsSinceEpoch}_${safeName(pf.name)}');
        await t.writeAsBytes(await pf.readAsBytes());
        paths.add(t.path);
      }
      if (paths.isEmpty) return;
      if (src == 'one') {
        groups.add(await pagesFromFiles(paths));
      } else {
        for (final p in paths) {
          groups.add(await pagesFromFiles([p]));
        }
      }
    }
    await _ingest(kind, groups);
  }

  /// كل وثيقة لحالها: تنحفظ، تنقرى حسب الشكل المتعلّم (إذا موجود)، وتبقى «جديدة» لحد الاعتماد.
  /// فشل وحدة ما يوقف الباقي.
  Future<void> _ingest(DocKind kind, List<List<File>> groups) async {
    setState(() => _busy = true);
    final c = widget.ctx;
    var ok = 0;
    final failed = <String>[];
    final engine = await c.engine();
    final digits = c.digits;
    final layouts = layoutsOf(s).where((l) => l.kind == kind).toList()..sort((a, b) => b.uses.compareTo(a.uses));
    for (final pages in groups) {
      if (pages.isEmpty) continue;
      try {
        final d = await s.addDoc(widget.folder, kind, pages);
        if (layouts.isNotEmpty) {
          final page = await loadPage(s, d);
          if (page != null) {
            // أكثر من شكل للواردة: نختار الي يطلع بأقل شك
            ReadResult? best;
            for (final l in layouts.take(4)) {
              final r = await readDocument(s, page, l, engine, digits, kind: kind);
              if (best == null || r.doubts.length < best.doubts.length) best = r;
            }
            await applyRead(s, d, best!);
          }
        } else {
          d.doubts.addAll(['number', 'date', 'subject', if (kind == DocKind.incoming) 'unit']);
        }
        ok++;
      } catch (e) {
        failed.add(friendlyError(e));
      }
    }
    await c.commit();
    if (!mounted) return;
    setState(() => _busy = false);
    _snack('انضافت $ok وثيقة ${kind.label} (جديدة: راجعها واعتمدها)${failed.isEmpty ? '' : ' • تعذّر ${failed.length}: ${failed.first}'}');
  }

  Future<void> _template() async {
    final picked = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['xlsx', 'docx'], dialogTitle: 'نموذج الترحيل (إكسل أو وورد)');
    final p = picked.firstOrNull;
    if (p == null || !mounted) return;
    final bytes = await p.readAsBytes();
    if (!mounted) return;
    TemplateMap? m;
    try {
      m = detectTemplate(p.name, bytes);
    } catch (e) {
      _snack('تعذّر قراءة النموذج: ${friendlyError(e)}');
      return;
    }
    if (m == null) {
      _snack('ما لكينا جدول بعناوين بالنموذج');
      return;
    }
    if (!mounted) return;
    final ok = await showDialog<TemplateMap>(context: context, builder: (_) => TemplateMapDialog(name: p.name, bytes: bytes, map: m!));
    if (ok == null) return;
    await attachTemplate(s, widget.folder, p.name, bytes, ok);
    await widget.ctx.commit(registers: [widget.folder]);
    if (mounted) setState(() {});
    _snack('اعتمد النموذج «${p.name}». النموذج السابق محفوظ.');
  }

  Future<void> _exportRegister() async {
    final f = await writeRegister(s, widget.folder);
    await s.save();
    if (!mounted) return;
    await deliverOutputs(context, [(f.uri.pathSegments.last, await f.readAsBytes())], title: 'سجل الترحيل');
  }

  @override
  Widget build(BuildContext context) {
    final f = widget.folder;
    var list = [...s.pendingOf(f), ...s.approvedOf(f)];
    list = switch (_filter) {
      _Filter.all => list,
      _Filter.outgoing => list.where((d) => d.kind == DocKind.outgoing).toList(),
      _Filter.incoming => list.where((d) => d.kind == DocKind.incoming).toList(),
      _Filter.pending => list.where((d) => d.status == DocStatus.pending).toList(),
    };
    if (_query.isNotEmpty) {
      list = list
          .where((d) => numberKey(d.number).contains(numberKey(_query)) || arabicKey(d.subject).contains(_query) || arabicKey(d.unit).contains(_query))
          .toList();
    }
    return Scaffold(
      appBar: AppBar(
        title: Text('${f.name} — ${rtlNumber(f.number)}'),
        actions: [
          IconButton(key: const Key('archive_template'), tooltip: 'نموذج الترحيل', icon: const Icon(Icons.table_chart_rounded), onPressed: _template),
          IconButton(key: const Key('archive_export'), tooltip: 'سجل الترحيل', icon: const Icon(Icons.ios_share_rounded), onPressed: _exportRegister),
        ],
      ),
      body: AbsorbPointer(
        absorbing: _busy,
        child: ListView(padding: const EdgeInsets.all(12), children: [
          Text(s.describe(f), style: Theme.of(context).textTheme.bodySmall),
          Text(
              f.template.file.isEmpty
                  ? 'النموذج: مؤقت (التسلسل، القسم/الوحدة، رقم الوثيقة، التاريخ، الموضوع، النوع) — بدّله بالرسمي من زر الجدول'
                  : 'النموذج: ${f.template.file.split(Platform.pathSeparator).last}',
              style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(
              child: FilledButton.icon(
                key: const Key('archive_add_out'),
                icon: const Icon(Icons.outbox_rounded),
                label: const Text('إضافة وثيقة صادرة'),
                onPressed: () => _add(DocKind.outgoing),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FilledButton.tonalIcon(
                key: const Key('archive_add_in'),
                icon: const Icon(Icons.move_to_inbox_rounded),
                label: const Text('إضافة وثيقة واردة'),
                onPressed: () => _add(DocKind.incoming),
              ),
            ),
          ]),
          if (_busy) const Padding(padding: EdgeInsets.all(12), child: LinearProgressIndicator()),
          const SizedBox(height: 10),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final (v, l) in [(_Filter.all, 'الكل'), (_Filter.outgoing, 'صادرة'), (_Filter.incoming, 'واردة'), (_Filter.pending, 'تنتظر المراجعة')])
              ChoiceChip(key: Key('archive_filter_${v.name}'), label: Text(l), selected: _filter == v, onSelected: (_) => setState(() => _filter = v)),
          ]),
          const SizedBox(height: 8),
          TextField(
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: 'ابحث بالرقم أو الموضوع أو الجهة', isDense: true),
            onChanged: (v) => setState(() => _query = arabicKey(v)),
          ),
          const SizedBox(height: 8),
          if (list.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Text('ماكو وثائق بعد', textAlign: TextAlign.center)),
          for (final d in list) _docTile(d),
        ]),
      ),
    );
  }

  Widget _docTile(ArchiveDoc d) {
    final pending = d.status == DocStatus.pending;
    final scheme = Theme.of(context).colorScheme;
    return Card(
      color: pending ? scheme.tertiaryContainer : null,
      child: ListTile(
        key: Key('archive_doc_${d.id}'),
        leading: CircleAvatar(child: Text(pending ? 'جديدة' : '${s.seqOf(d)}', style: const TextStyle(fontSize: 11))),
        title: Text(d.subject.isEmpty ? '(بدون موضوع بعد)' : d.subject, maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: Text('${d.kind.label} • رقم ${d.number.isEmpty ? '؟' : rtlNumber(d.number)} • ${d.date.isEmpty ? 'بدون تاريخ' : d.date}'
            '${d.unit.isEmpty ? '' : ' • ${d.unit}'}'
            '${d.doubts.isEmpty ? '' : '\n⚠️ تحتاج مراجعة: ${d.doubts.map(fieldName).join('، ')}'}'),
        isThreeLine: d.doubts.isNotEmpty,
        onTap: () async {
          await Navigator.push(context, MaterialPageRoute(builder: (_) => DocScreen(ctx: widget.ctx, doc: d)));
          if (mounted) setState(() {});
        },
      ),
    );
  }
}

String fieldName(String f) => switch (f) {
      'number' => 'رقم الوثيقة',
      'fileRef' => 'رقم الاضبارة',
      'date' => 'التاريخ',
      'subject' => 'الموضوع',
      'unit' => 'الوحدة',
      'folder' => 'الاضبارة',
      _ => f,
    };

/// يكتب نتيجة القراءة بالوثيقة، ورقم الاضبارة المقروء يتقارن مع الاضبارة الي اختارها المستخدم:
/// إذا مختلف ما ينقلها بصمت؛ تتعلّم «الاضبارة» مشكوك بيها مع تنبيه.
Future<void> applyRead(ArchiveStore s, ArchiveDoc d, ReadResult r) async {
  d.fileRef = r.fileRef;
  d.date = r.date;
  d.subject = r.subject;
  if (r.unit.isNotEmpty) d.unit = r.unit;
  d.doubts
    ..clear()
    ..addAll(r.doubts);
  if (r.number.isNotEmpty) await s.updateDoc(d, number: r.number);
  d.doubts.addAll(r.doubts);
  final f = s.folderOf(d);
  if (r.fileRef.isNotEmpty && !r.doubts.contains('fileRef') && numberKey(r.fileRef) != numberKey(f.number)) d.doubts.add('folder');
  if (r.layout != null) {
    final all = layoutsOf(s);
    for (final l in all) {
      if (l.id == r.layout!.id) l.uses++;
    }
    saveLayouts(s, all);
  }
}

/// شاشة ربط أعمدة النموذج: كل حقل بأي عمود (أو بدون).
class TemplateMapDialog extends StatefulWidget {
  const TemplateMapDialog({super.key, required this.name, required this.bytes, required this.map});
  final String name;
  final Uint8List bytes;
  final TemplateMap map;
  @override
  State<TemplateMapDialog> createState() => _TemplateMapDialogState();
}

class _TemplateMapDialogState extends State<TemplateMapDialog> {
  late final Map<String, int> cols = {...widget.map.cols};
  late final List<String> heads = templateHeaders(widget.name, widget.bytes, widget.map);

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('أعمدة النموذج «${widget.name}»'),
      content: SizedBox(
        width: 460,
        child: ListView(shrinkWrap: true, children: [
          const Text('تأكد كل معلومة بأي عمود تنكتب. اللي ما تريده خليه «بدون».'),
          const SizedBox(height: 8),
          for (final e in templateFields.entries)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(children: [
                Expanded(child: Text(e.value)),
                DropdownButton<int>(
                  key: Key('archive_map_${e.key}'),
                  value: cols[e.key] ?? -1,
                  items: [
                    const DropdownMenuItem(value: -1, child: Text('بدون')),
                    for (var i = 0; i < heads.length; i++)
                      if (heads[i].trim().isNotEmpty) DropdownMenuItem(value: i, child: Text(heads[i], overflow: TextOverflow.ellipsis)),
                  ],
                  onChanged: (v) => setState(() => cols[e.key] = v ?? -1),
                ),
              ]),
            ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء')),
        FilledButton(
          key: const Key('archive_map_ok'),
          onPressed: () => Navigator.pop(
              context, TemplateMap(sheet: widget.map.sheet, headerRow: widget.map.headerRow, cols: {for (final e in cols.entries) if (e.value >= 0) e.key: e.value})),
          child: const Text('اعتمد النموذج'),
        ),
      ],
    );
  }
}
