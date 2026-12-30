import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:printing/printing.dart';

import 'package:pdfrx/pdfrx.dart' show PdfDocument, pdfrxFlutterInitialize;
import '../../core/convert/pdf_builder.dart' show imagesToPdf;
import '../../core/pdf/pdf_edit.dart' show pickPages, parsePageRange;
import '../../core/file_kind.dart';
import '../../core/file_store.dart';
import '../history/history_screen.dart';
import '../reader/reader_screen.dart';
import '../../core/history/op_log.dart';
import '../../core/errors.dart';
import 'task_hub.dart';

/// يحفظ ناتج بنيكسا ويعرض خيارات: فتح، مشاركة، طباعة، حفظ بالجهاز.
Future<void> deliverOutputs(BuildContext context, List<(String, Uint8List)> outputs,
    {String title = 'تم ✅', String? op, List<String> changes = const []}) async {
  // عملية خلصت بالخلفية (وانت بقسم ثاني، أو الشاشة الي بدتها انسكرت): الملفات تنحفظ،
  // وبدل ما تنفتح نافذة فوك شغلك تطلع رسالة «عرض»
  final background = TaskHub.instance.takeBackgroundDone() || !context.mounted;
  if (outputs.isEmpty) {
    appMessengerKey.currentState?.showSnackBar(const SnackBar(content: Text('لم يَنتج أي ملف')));
    return;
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
    return;
  }
  if (!context.mounted) return;
  await _showOutputs(context, title, saved, entry);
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
            const SizedBox(height: 8),
            for (final f in saved) _OutputTile(file: f),
            if (entry != null)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  key: const Key('undo_op'),
                  icon: const Icon(Icons.undo_rounded),
                  label: const Text('تراجع عن هذه العملية'),
                  onPressed: () async {
                    if (await undoEntry(ctx, entry!) && ctx.mounted) Navigator.pop(ctx);
                  },
                ),
              ),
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
    final canPrint = file.kind == FileKind.pdf || file.kind == FileKind.image;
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

/// طباعة PDF أو صورة: نافذة الطباعة بالجهاز تخليك تختار الطابعة والصفحات وعدد النسخ والوجهين.
Future<void> printStoredFile(BuildContext context, StoredFile f) async {
  try {
    final bytes = await File(f.path).readAsBytes();
    Uint8List pdf;
    if (f.kind == FileKind.pdf) {
      pdf = bytes;
    } else {
      pdf = await imagesToPdf([bytes]);
    }
    if (!context.mounted) return;
    await printPdfWithChoice(context, pdf, f.name);
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذّرت الطباعة: ${friendlyError(e)}')));
    }
  }
}

/// طباعة PDF مع اختيار ما يُطبع: الصفحة الحالية، أو كل الصفحات، أو صفحات محددة (مثل 1-3، 5).
/// ملف من صفحة واحدة يُطبع مباشرة.
Future<void> printPdfWithChoice(BuildContext context, Uint8List pdf, String name, {int current = 0}) async {
  try {
    await pdfrxFlutterInitialize();
    final doc = await PdfDocument.openData(pdf, sourceName: 'nexa-print');
    final count = doc.pages.length;
    await doc.dispose();
    if (count <= 1) return await printPdfBytes(pdf, name);
    if (!context.mounted) return;
    final cur = current.clamp(0, count - 1);
    final pages = await showDialog<List<int>>(
      context: context,
      builder: (ctx) {
        var mode = 'current';
        final range = TextEditingController();
        String? err;
        return StatefulBuilder(
          builder: (ctx, set) => AlertDialog(
            title: const Text('ماذا تريد أن تطبع؟'),
            content: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                RadioListTile<String>(
                  key: const Key('print_current'),
                  value: 'current',
                  groupValue: mode,
                  onChanged: (v) => set(() => mode = v!),
                  title: Text('الصفحة الحالية (${cur + 1})'),
                ),
                RadioListTile<String>(
                  key: const Key('print_all'),
                  value: 'all',
                  groupValue: mode,
                  onChanged: (v) => set(() => mode = v!),
                  title: Text('كل الصفحات ($count)'),
                ),
                RadioListTile<String>(
                  key: const Key('print_range'),
                  value: 'range',
                  groupValue: mode,
                  onChanged: (v) => set(() => mode = v!),
                  title: const Text('صفحات محددة'),
                ),
                if (mode == 'range')
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: TextField(
                      key: const Key('print_range_field'),
                      controller: range,
                      autofocus: true,
                      keyboardType: TextInputType.text,
                      decoration: InputDecoration(
                        hintText: 'مثل: 1-3، 5',
                        helperText: 'من 1 إلى $count. افصل بفاصلة، واستخدم - للمدى.',
                        errorText: err,
                      ),
                    ),
                  ),
              ]),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
              FilledButton.icon(
                key: const Key('print_go'),
                icon: const Icon(Icons.print_rounded),
                label: const Text('طباعة'),
                onPressed: () {
                  switch (mode) {
                    case 'current':
                      Navigator.pop(ctx, [cur]);
                    case 'all':
                      Navigator.pop(ctx, <int>[]);
                    default:
                      final r = parsePageRange(range.text, count);
                      if (r == null) {
                        set(() => err = 'اكتب أرقام صفحات صحيحة بين 1 و$count');
                      } else {
                        Navigator.pop(ctx, r);
                      }
                  }
                },
              ),
            ],
          ),
        );
      },
    );
    if (pages == null) return;
    if (pages.isEmpty) return await printPdfBytes(pdf, name); // كل الصفحات
    final part = await pickPages(pdf, pages);
    final label = pages.length == 1 ? 'صفحة ${pages.first + 1}' : '${pages.length} صفحات';
    await printPdfBytes(part, '$name - $label');
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذّرت الطباعة: ${friendlyError(e)}')));
    }
  }
}

Future<void> printPdfBytes(Uint8List pdf, String name) =>
    Printing.layoutPdf(onLayout: (_) async => pdf, name: name, usePrinterSettings: true);
