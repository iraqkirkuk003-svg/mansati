import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/file_kind.dart';
import '../../core/file_store.dart';
import '../common/fill_layout.dart';
import '../common/recent_files.dart';
import '../common/selection.dart';
import '../excel_editor/excel_editor_screen.dart' show openExcelEditor;
import '../pptx_editor/pptx_editor_screen.dart' show openPptxEditor;
import '../word_editor/word_editor_screen.dart' show openWordEditor;
import 'viewers.dart';
import '../print/print_options_screen.dart' show printFile;
import '../../core/errors.dart';
import '../../core/ar_text.dart';
import '../common/danger.dart';
import '../trash/app_trash_screen.dart';

/// قسم القارئ: فتح الملفات + قائمة الملفات الأخيرة.
class ReaderScreen extends StatefulWidget {
  const ReaderScreen({super.key});

  @override
  State<ReaderScreen> createState() => _ReaderScreenState();
}

class _ReaderScreenState extends State<ReaderScreen> {
  FileStore? _store;
  bool _busy = false;
  FileKind? _filter;
  final _sel = Selection<String>();

  List<StoredFile> get _selected => [for (final f in _store?.files ?? const <StoredFile>[]) if (_sel.has(f.id)) f];

  Future<void> _deleteSelected() async {
    final list = _selected;
    if (!await confirmDelete(context, list.length, note: 'تنتقل إلى سلة المهملات 30 يوماً. وتبقى الملفات الأصلية في جهازك كما هي.')) return;
    await _removeWithUndo(list);
  }

  Future<void> _removeWithUndo(List<StoredFile> list) async {
    try {
      await _store!.removeAll(list);
    } catch (e) {
      if (!mounted) return;
      setState(() {});
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('لم يكتمل الحذف: ${friendlyError(e)}')));
      return;
    }
    if (!mounted) return;
    setState(_sel.clear);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        duration: const Duration(seconds: 8),
        content: Text('انتقل ${counted(list.length, 'ملف')} إلى سلة المهملات'),
        action: SnackBarAction(
            label: 'تراجع',
            onPressed: () async {
              await _store!.putBack(list);
              if (mounted) setState(() {});
            }),
      ));
  }

  /// حفظ المحدد بمجلد بالجهاز؛ [move] = وبعدها تنشال من نيكسا.
  Future<void> _saveSelected({bool move = false, StoredFile? only}) async {
    final list = only == null ? _selected : [only];
    try {
      final n = await copyToDeviceFolder(context, [for (final f in list) (f.name, f.path)]);
      if (n == null || !mounted) return;
      if (move && n == list.length) {
        await _store!.removeAll(list);
      }
      setState(_sel.clear);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(move ? 'نُقل ${counted(n, 'ملف')} إلى المجلد ✅' : 'حُفظ ${counted(n, 'ملف')} في المجلد ✅')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذّر الحفظ: ${friendlyError(e)}')));
    }
  }

  @override
  void initState() {
    super.initState();
    FileStore.instance().then((s) {
      if (mounted) setState(() => _store = s);
    });
  }

  Future<void> _pick() async {
    final store = _store;
    if (store == null) return;
    setState(() => _busy = true);
    try {
      final picked = await FilePicker.pickFiles(dialogTitle: 'اختر ملفاً أو أكثر');
      final added = <StoredFile>[];
      for (final pf in picked) {
        // الفيديو والصوت كبيرة: تُنسخ من مسارها دون تحميلها في الذاكرة
        final ext = pf.name.contains('.') ? pf.name.split('.').last.toLowerCase() : '';
        final path = pf.path ?? '';
        added.add((videoExts.contains(ext) || audioExts.contains(ext)) && path.isNotEmpty
            ? await store.addFile(pf.name, path)
            : await store.add(pf.name, await pf.readAsBytes()));
      }
      if (!mounted) return;
      setState(() {});
      if (added.length == 1) {
        await openStoredFile(context, added.first);
        if (mounted) setState(() {});
      } else if (added.length > 1) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('أُضيف ${counted(added.length, 'ملف')}')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('تعذّر فتح الملف: ${friendlyError(e)}')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete(StoredFile f) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('حذف من نيكسا؟'),
        content: Text('"${f.name}" ينتقل إلى سلة المهملات 30 يوماً. الملف الأصلي في جهازك يبقى كما هو.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(style: dangerFilled(ctx), onPressed: () => Navigator.pop(ctx, true), child: const Text('حذف')),
        ],
      ),
    );
    if (ok == true && mounted) await _removeWithUndo([f]);
  }

  @override
  Widget build(BuildContext context) {
    final store = _store;
    final all = store?.files ?? const <StoredFile>[];
    final files = _filter == null ? all : all.where((f) => f.kind == _filter).toList();
    final kindsPresent = {for (final f in all) f.kind}.toList()..sort((a, b) => a.index - b.index);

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
              onSelectAll: () => setState(() => _sel.all(files.map((f) => f.id))),
              actions: [
                IconButton(
                    key: const Key('sel_share'),
                    tooltip: 'مشاركة',
                    icon: const Icon(Icons.share_rounded),
                    onPressed: () => shareFiles(context, [for (final f in _selected) (f.name, f.path)])),
                IconButton(key: const Key('sel_delete'), tooltip: 'حذف', icon: const DangerIcon(Icons.delete_outline_rounded), onPressed: _deleteSelected),
                PopupMenuButton<String>(tooltip: 'خيارات الملف', 
                  key: const Key('sel_more'),
                  onSelected: (v) => _saveSelected(move: v == 'move'),
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'save', child: ListTile(leading: Icon(Icons.save_alt_rounded), title: Text('حفظ في مجلد في الجهاز'))),
                    PopupMenuItem(
                        value: 'move', child: ListTile(leading: Icon(Icons.drive_file_move_rounded), title: Text('نقل إلى مجلد في الجهاز (وتُزال من نيكسا)'))),
                  ],
                ),
              ],
            )
          : AppBar(title: const Text('القارئ'), actions: [
              if (all.isNotEmpty) selectButton(() => setState(_sel.start)),
              IconButton(
                key: const Key('reader_trash'),
                tooltip: 'سلة المهملات',
                icon: const Icon(Icons.restore_from_trash_rounded),
                onPressed: () async {
                  await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const AppTrashScreen()));
                  if (mounted) setState(() {});
                },
              ),
            ]),
      floatingActionButton: all.isEmpty ? null : FloatingActionButton.extended(
        onPressed: (store == null || _busy) ? null : _pick,
        icon: _busy
            ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
            : const Icon(Icons.folder_open_rounded),
        label: const Text('افتح ملف'),
      ),
      body: store == null
          ? const Center(child: CircularProgressIndicator())
          : all.isEmpty
              ? StartPanel(
                  icon: Icons.menu_book_rounded,
                  title: 'لم تفتح أي ملف بعد',
                  text: 'افتح أي ملف فيُحفظ هنا، وترجع إليه متى شئت حتى بدون إنترنت.',
                  action: 'افتح ملف',
                  onAction: _busy ? null : _pick,
                  points: const [
                    (Icons.picture_as_pdf_rounded, 'PDF'),
                    (Icons.description_rounded, 'وورد'),
                    (Icons.grid_on_rounded, 'إكسل وCSV'),
                    (Icons.slideshow_rounded, 'بوربوينت'),
                    (Icons.image_rounded, 'صور ونصوص'),
                  ],
                )
              : Column(
                  children: [
                    if (kindsPresent.length > 1)
                      SizedBox(
                        height: 52,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          children: [
                            Padding(
                              padding: const EdgeInsets.all(4),
                              child: ChoiceChip(
                                label: Text('الكل (${all.length})'),
                                selected: _filter == null,
                                onSelected: (_) => setState(() => _filter = null),
                              ),
                            ),
                            for (final k in kindsPresent)
                              Padding(
                                padding: const EdgeInsets.all(4),
                                child: ChoiceChip(
                                  avatar: Icon(k.icon, size: 18, color: k.color),
                                  label: Text(k.label),
                                  selected: _filter == k,
                                  onSelected: (_) => setState(() => _filter = k),
                                ),
                              ),
                          ],
                        ),
                      ),
                    Expanded(
                      child: LayoutBuilder(builder: (context, box) {
                        Widget item(BuildContext context, int i) {
                          final f = files[i];
                          final picked = _sel.has(f.id);
                          return ListTile(
                            key: Key('reader_file_${f.id}'),
                            selected: picked,
                            onLongPress: () => setState(() => _sel.toggle(f.id)),
                            leading: _sel.active
                                ? CircleAvatar(backgroundColor: picked ? null : Colors.transparent, child: Icon(picked ? Icons.check_rounded : Icons.radio_button_unchecked_rounded))
                                : CircleAvatar(
                                    backgroundColor: f.kind.color.withValues(alpha: 0.15),
                                    child: Icon(f.kind.icon, color: f.kind.color),
                                  ),
                            title: Text(prettyName(f.name), maxLines: 1, overflow: TextOverflow.ellipsis),
                            subtitle: Text('\u200F${f.kind.label}\u200F • ${formatSize(f.size)} • ${ltr(_date(f.lastOpened ?? f.added))}'),
                            onTap: () async {
                              if (_sel.active) {
                                setState(() => _sel.toggle(f.id));
                                return;
                              }
                              await openStoredFile(context, f);
                              if (mounted) setState(() {});
                            },
                            trailing: _sel.active ? null : PopupMenuButton<String>(tooltip: 'خيارات', 
                              onSelected: (v) {
                                if (v == 'share') shareStoredFile(context, f);
                                if (v == 'delete') _delete(f);
                                if (v == 'select') setState(() => _sel.toggle(f.id));
                                if (v == 'save' || v == 'move') _saveSelected(move: v == 'move', only: f);
                              },
                              itemBuilder: (_) => const [
                                PopupMenuItem(value: 'select', child: Text('تحديد')),
                                PopupMenuItem(value: 'share', child: Text('مشاركة')),
                                PopupMenuItem(value: 'save', child: Text('حفظ في مجلد في الجهاز')),
                                PopupMenuItem(value: 'move', child: Text('نقل إلى مجلد في الجهاز')),
                                PopupMenuItem(value: 'delete', child: DangerText('حذف من نيكسا')),
                              ],
                            ),
                          );
                        }
                        // الحاسبة: عمودان أو أكثر يملآن العرض
                        if (box.maxWidth >= 900) {
                          return GridView.builder(
                            padding: const EdgeInsets.fromLTRB(16, 6, 16, 96),
                            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: columnsFor(box.maxWidth, 400), mainAxisExtent: 46 + 30 * MediaQuery.textScalerOf(context).scale(1), crossAxisSpacing: 12, mainAxisSpacing: 10),
                            itemCount: files.length,
                            itemBuilder: (context, i) => Card(margin: EdgeInsets.zero, clipBehavior: Clip.antiAlias, child: Center(child: item(context, i))),
                          );
                        }
                        return ListView.separated(
                          padding: const EdgeInsets.only(bottom: 96),
                          itemCount: files.length,
                          separatorBuilder: (_, __) => const Divider(height: 1, indent: 72),
                          itemBuilder: item,
                        );
                      }),
                    ),
                  ],
                ),
      ),
    );
  }
}

String _date(DateTime d) {
  String two(int x) => x.toString().padLeft(2, '0');
  return '${d.year}/${two(d.month)}/${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
}

Future<void> shareStoredFile(BuildContext context, StoredFile f) async {
  final box = shareOrigin(context);
  try {
    await SharePlus.instance.share(ShareParams(
      files: [XFile(f.path)],
      fileNameOverrides: [f.name],
      sharePositionOrigin: box,
    ));
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذّرت المشاركة: ${friendlyError(e)}')));
    }
  }
}

Future<void> openStoredFile(BuildContext context, StoredFile f) async {
  final store = await FileStore.instance();
  await store.markOpened(f);
  if (!context.mounted) return;
  await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ViewerScreen(file: f)));
}

/// شاشة عرض ملف واحد حسب نوعه.
class ViewerScreen extends StatefulWidget {
  const ViewerScreen({super.key, required this.file});
  final StoredFile file;

  @override
  State<ViewerScreen> createState() => _ViewerScreenState();
}

class _ViewerScreenState extends State<ViewerScreen> {
  final _print = ViewerPrintState();

  @override
  void dispose() {
    _print.dispose();
    super.dispose();
  }

  // حُذف الملف وهو مفتوح (تراجع عن عمليته مثلاً): يظهر ذلك فوراً، وتختفي أوامره
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(valueListenable: FileStore.changes, builder: (context, _, __) => _page(context, File(widget.file.path).existsSync()));

  Widget _page(BuildContext context, bool here) {
    final file = widget.file;
    final body = switch (file.kind) {
      FileKind.pdf => PdfFileView(path: file.path, name: file.name),
      FileKind.word => WordFileView(path: file.path, print: _print),
      FileKind.excel => ExcelFileView(path: file.path, print: _print),
      FileKind.powerpoint => PowerPointFileView(path: file.path, print: _print),
      FileKind.csv => CsvFileView(path: file.path),
      FileKind.image => ImageFileView(path: file.path),
      FileKind.text => TextFileView(path: file.path, print: _print),
      FileKind.legacyOffice => const _Message(
          icon: Icons.history_rounded,
          text: 'هذا ملف وورد أو بوربوينت بالصيغة القديمة (97-2003: doc / ppt).\n'
              'يدعم القارئ: docx / pptx، وكل صيغ الإكسل (xlsx و xls القديم).\n'
              'افتح الملف في وورد أو بوربوينت واحفظه بالصيغة الحديثة.',
        ),
      FileKind.video || FileKind.audio => _Message(
          icon: file.kind.icon,
          text: '${file.kind == FileKind.video ? 'مقطع فيديو' : 'ملف صوتي'} (${formatSize(file.size)}).\n'
              'لمعالجته افتح «${file.kind == FileKind.video ? 'أدوات الفيديو' : 'أدوات الصوت'}»، ولتشغيله شاركه إلى مشغّل الوسائط في جهازك.',
        ),
      FileKind.unknown => const _Message(
          icon: Icons.help_outline_rounded,
          text: 'نوع هذا الملف غير مدعوم في القارئ حالياً.\nيمكنك مشاركته أو فتحه بتطبيق آخر.',
        ),
    };
    return Scaffold(
      appBar: AppBar(
        title: Text(prettyName(file.name), maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          if (here && const {FileKind.word, FileKind.excel, FileKind.powerpoint}.contains(file.kind))
            IconButton(
              key: const Key('viewer_edit'),
              tooltip: 'تعديل في المحرر',
              icon: const Icon(Icons.edit_note_rounded),
              onPressed: () => switch (file.kind) {
                FileKind.word => openWordEditor(context, file: file),
                FileKind.excel => openExcelEditor(context, file: file),
                _ => openPptxEditor(context, file: file),
              },
            ),
          // ملف PDF له زر طباعة بالصفحة الحالية داخل العارض
          if (here && file.kind.printable && file.kind != FileKind.pdf)
            IconButton(
              key: const Key('viewer_print'),
              tooltip: 'طباعة',
              icon: const Icon(Icons.print_rounded),
              onPressed: () => printFile(context, file, current: _print.current.value, selection: _print.selection.value, sheet: _print.sheet.value),
            ),
          if (here) Builder(
            builder: (ctx) => IconButton(
              tooltip: 'مشاركة',
              icon: const Icon(Icons.share_rounded),
              onPressed: () => shareStoredFile(ctx, file),
            ),
          ),
        ],
      ),
      body: here
          ? body
          : const _Message(icon: Icons.error_outline_rounded, text: 'لم يعد الملف موجوداً على الجهاز'),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 56, color: Theme.of(context).colorScheme.primary),
              const SizedBox(height: 16),
              Text(text, textAlign: TextAlign.center, style: const TextStyle(height: 1.7)),
            ],
          ),
        ),
      );
}
