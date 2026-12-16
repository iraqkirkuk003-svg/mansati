import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/file_kind.dart';
import '../../core/file_store.dart';
import 'viewers.dart';
import '../../core/errors.dart';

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
        final bytes = await pf.readAsBytes();
        added.add(await store.add(pf.name, bytes));
      }
      if (!mounted) return;
      setState(() {});
      if (added.length == 1) {
        await openStoredFile(context, added.first);
        if (mounted) setState(() {});
      } else if (added.length > 1) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('أُضيفت ${added.length} ملفات')));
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
        content: Text('"${f.name}" سيُحذف من نيكسا فقط. الملف الأصلي في جهازك يبقى كما هو.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حذف')),
        ],
      ),
    );
    if (ok == true) {
      await _store!.remove(f);
      if (mounted) setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = _store;
    final all = store?.files ?? const <StoredFile>[];
    final files = _filter == null ? all : all.where((f) => f.kind == _filter).toList();
    final kindsPresent = {for (final f in all) f.kind}.toList()..sort((a, b) => a.index - b.index);

    return Scaffold(
      appBar: AppBar(title: const Text('القارئ')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: (store == null || _busy) ? null : _pick,
        icon: _busy
            ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
            : const Icon(Icons.folder_open_rounded),
        label: const Text('افتح ملف'),
      ),
      body: store == null
          ? const Center(child: CircularProgressIndicator())
          : all.isEmpty
              ? const _Empty()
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
                      child: ListView.separated(
                        padding: const EdgeInsets.only(bottom: 96),
                        itemCount: files.length,
                        separatorBuilder: (_, __) => const Divider(height: 1, indent: 72),
                        itemBuilder: (context, i) {
                          final f = files[i];
                          return ListTile(
                            leading: CircleAvatar(
                              backgroundColor: f.kind.color.withValues(alpha: 0.15),
                              child: Icon(f.kind.icon, color: f.kind.color),
                            ),
                            title: Text(prettyName(f.name), maxLines: 1, overflow: TextOverflow.ellipsis),
                            subtitle: Text('${f.kind.label} • ${formatSize(f.size)} • ${_date(f.lastOpened ?? f.added)}'),
                            onTap: () async {
                              await openStoredFile(context, f);
                              if (mounted) setState(() {});
                            },
                            trailing: PopupMenuButton<String>(
                              onSelected: (v) {
                                if (v == 'share') shareStoredFile(context, f);
                                if (v == 'delete') _delete(f);
                              },
                              itemBuilder: (_) => const [
                                PopupMenuItem(value: 'share', child: Text('مشاركة')),
                                PopupMenuItem(value: 'delete', child: Text('حذف من نيكسا')),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
    );
  }
}

String _date(DateTime d) {
  String two(int x) => x.toString().padLeft(2, '0');
  return '${d.year}/${two(d.month)}/${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
}

class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.menu_book_rounded, size: 64, color: theme.colorScheme.primary),
            const SizedBox(height: 16),
            Text('لم تفتح أي ملف بعد', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            const Text(
              'اضغط "افتح ملف" واختر PDF أو وورد أو إكسل أو بوربوينت أو صورة أو نص أو CSV.',
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> shareStoredFile(BuildContext context, StoredFile f) async {
  final box = context.findRenderObject() as RenderBox?;
  try {
    await SharePlus.instance.share(ShareParams(
      files: [XFile(f.path)],
      fileNameOverrides: [f.name],
      sharePositionOrigin: box == null ? null : box.localToGlobal(Offset.zero) & box.size,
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
class ViewerScreen extends StatelessWidget {
  const ViewerScreen({super.key, required this.file});
  final StoredFile file;

  @override
  Widget build(BuildContext context) {
    final body = switch (file.kind) {
      FileKind.pdf => PdfFileView(path: file.path, name: file.name),
      FileKind.word => WordFileView(path: file.path),
      FileKind.excel => ExcelFileView(path: file.path),
      FileKind.powerpoint => PowerPointFileView(path: file.path),
      FileKind.csv => CsvFileView(path: file.path),
      FileKind.image => ImageFileView(path: file.path),
      FileKind.text => TextFileView(path: file.path),
      FileKind.legacyOffice => const _Message(
          icon: Icons.history_rounded,
          text: 'هذا ملف وورد أو بوربوينت بالصيغة القديمة (97-2003: doc / ppt).\n'
              'يدعم القارئ: docx / pptx، وكل صيغ الإكسل (xlsx و xls القديم).\n'
              'افتح الملف في وورد أو بوربوينت واحفظه بالصيغة الحديثة.',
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
          Builder(
            builder: (ctx) => IconButton(
              tooltip: 'مشاركة',
              icon: const Icon(Icons.share_rounded),
              onPressed: () => shareStoredFile(ctx, file),
            ),
          ),
        ],
      ),
      body: File(file.path).existsSync()
          ? body
          : const _Message(icon: Icons.error_outline_rounded, text: 'الملف غير موجود بعد'),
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
