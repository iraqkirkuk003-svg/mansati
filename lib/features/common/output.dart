import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../print/print_options_screen.dart' show printBytes, printFile;
import '../../core/file_kind.dart';
import '../../core/file_store.dart';
import '../history/history_screen.dart';
import '../reader/reader_screen.dart';
import '../../core/history/op_log.dart';
import '../../core/errors.dart';
import 'task_hub.dart';

/// يحفظ ناتج بنيكسا ويعرض خيارات: فتح، مشاركة، طباعة، حفظ بالجهاز. يرجع الملفات المحفوظة.
Future<List<StoredFile>> deliverOutputs(BuildContext context, List<(String, Uint8List)> outputs,
    {String title = 'تم ✅', String? op, List<String> changes = const []}) async {
  // عملية خلصت بالخلفية (وانت بقسم ثاني، أو الشاشة الي بدتها انسكرت): الملفات تنحفظ،
  // وبدل ما تنفتح نافذة فوك شغلك تطلع رسالة «عرض»
  final background = TaskHub.instance.takeBackgroundDone() || !context.mounted;
  if (outputs.isEmpty) {
    appMessengerKey.currentState?.showSnackBar(const SnackBar(content: Text('لم يَنتج أي ملف')));
    return const [];
  }
  final store = await FileStore.instance();
  final saved = <StoredFile>[];
  for (final (name, bytes) in outputs) {
    saved.add(await store.add(name, bytes));
  }
  // كل عملية تنسجل بالسجل (مع شنو تغيّر) حتى نگدر نتراجع عنها
  OpEntry? entry;
  try {
    final opName = op ?? title.replaceAll('✅', '').trim();
    entry = await (await OpLog.instance()).add(
      opName == 'تم' ? 'حفظ ${saved.map((f) => f.name).join('، ')}' : opName,
      [for (final f in saved) (f.id, f.name)],
      changes: changes,
    );
  } catch (_) {
    // السجل إضافة: إذا فشل ما يوقف الحفظ
  }
  if (background) {
    appMessengerKey.currentState?.showSnackBar(SnackBar(
      duration: const Duration(seconds: 12),
      content: Text('$title (${saved.length == 1 ? saved.first.name : '${saved.length} ملفات'}) — محفوظ بالقارئ'),
      action: SnackBarAction(
        label: 'عرض',
        onPressed: () {
          final c = appNavigatorKey.currentContext;
          if (c != null) unawaited(_showOutputs(c, title, saved, entry));
        },
      ),
    ));
    return saved;
  }
  if (!context.mounted) return saved;
  await _showOutputs(context, title, saved, entry);
  return saved;
}

/// مثل [deliverOutputs] لكن للملفات الكبيرة (فيديو، صوت) الموجودة على القرص: تُنقل إلى نيكسا بدون تحميلها بالذاكرة.
Future<void> deliverOutputFiles(BuildContext context, List<(String name, String path)> outputs,
    {String title = 'تم ✅', String? op, List<String> changes = const []}) async {
  final background = TaskHub.instance.takeBackgroundDone() || !context.mounted;
  if (outputs.isEmpty) {
    appMessengerKey.currentState?.showSnackBar(const SnackBar(content: Text('لم يَنتج أي ملف')));
    return;
  }
  final store = await FileStore.instance();
  final saved = <StoredFile>[for (final (name, path) in outputs) await store.addFile(name, path, move: true)];
  OpEntry? entry;
  try {
    entry = await (await OpLog.instance()).add(op ?? title.replaceAll('✅', '').trim(), [for (final f in saved) (f.id, f.name)], changes: changes);
  } catch (_) {}
  if (background || !context.mounted) {
    appMessengerKey.currentState?.showSnackBar(SnackBar(
      duration: const Duration(seconds: 12),
      content: Text('$title (${saved.length == 1 ? saved.first.name : '${saved.length} ملفات'}) — محفوظ بالقارئ'),
      action: SnackBarAction(
        label: 'عرض',
        onPressed: () {
          final c = appNavigatorKey.currentContext;
          if (c != null) unawaited(_showOutputs(c, title, saved, entry));
        },
      ),
    ));
    return;
  }
  await _showOutputs(context, title, saved, entry);
}

Future<void> _showOutputs(BuildContext context, String title, List<StoredFile> saved, OpEntry? entry) async {
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.75),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          children: [
            Text(title, style: Theme.of(ctx).textTheme.titleLarge),
            const SizedBox(height: 4),
            Text('حُفظت ${saved.length == 1 ? 'النسخة' : '${saved.length} ملفات'} في نيكسا (في القارئ).'),
            if (entry != null)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  key: const Key('undo_op'),
                  icon: const Icon(Icons.undo_rounded),
                  label: const Text('تراجع عن هذه العملية'),
                  onPressed: () async {
                    if (await undoEntry(ctx, entry) && ctx.mounted) Navigator.pop(ctx);
                  },
                ),
              ),
            const SizedBox(height: 4),
            for (final f in saved) _OutputTile(file: f),
          ],
        ),
      ),
    ),
  );
}

class _OutputTile extends StatelessWidget {
  const _OutputTile({required this.file});
  final StoredFile file;

  @override
  Widget build(BuildContext context) {
    final canPrint = file.kind.printable;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(file.kind.icon, color: file.kind.color),
              title: Text(prettyName(file.name), maxLines: 2, overflow: TextOverflow.ellipsis),
              subtitle: Text(formatSize(file.size)),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.visibility_rounded),
                  label: const Text('فتح'),
                  onPressed: () => openStoredFile(context, file),
                ),
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.share_rounded),
                  label: const Text('مشاركة'),
                  onPressed: () => shareStoredFile(context, file),
                ),
                if (canPrint)
                  FilledButton.tonalIcon(
                    icon: const Icon(Icons.print_rounded),
                    label: const Text('طباعة'),
                    onPressed: () => printStoredFile(context, file),
                  ),
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.save_alt_rounded),
                  label: const Text('حفظ في الجهاز'),
                  onPressed: () => saveToDevice(context, file.name, file.path),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// يحفظ نسخة بمكان تختاره (مجلد بالهاتف أو اللابتوب، أو مجلد MEGA/Drive باللابتوب).
Future<void> saveToDevice(BuildContext context, String name, String path) async {
  try {
    final bytes = await File(path).readAsBytes();
    final uri = await FilePicker.saveFile(fileName: name, bytes: bytes, dialogTitle: 'حفظ باسم');
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(uri == null ? 'أُلغي الحفظ' : 'حُفظ ✅'),
    ));
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذّر الحفظ: ${friendlyError(e)}')));
    }
  }
}

/// طباعة أي ملف: شاشة الطباعة (الصفحات، الورق، الهوامش، الألوان، النسخ).
Future<void> printStoredFile(BuildContext context, StoredFile f) => printFile(context, f);

/// طباعة PDF مفتوح مع الصفحة الحالية.
Future<void> printPdfWithChoice(BuildContext context, Uint8List pdf, String name, {int current = 0}) async {
  try {
    await printBytes(context, pdf, FileKind.pdf, name, current: current);
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذّرت الطباعة: ${friendlyError(e)}')));
    }
  }
}
