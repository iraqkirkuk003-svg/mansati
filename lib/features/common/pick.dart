import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../core/file_kind.dart';
import '../../core/file_store.dart';

/// اختيار ملفات: من الجهاز (تنضاف نسخة لمنصتي) أو من ملفات منصتي نفسها.
Future<List<StoredFile>> pickStoredFiles(
  BuildContext context, {
  Set<FileKind>? kinds,
  bool multiple = true,
  String title = 'اختار الملفات',
}) async {
  final source = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(title, style: Theme.of(ctx).textTheme.titleMedium),
          ),
          ListTile(
            leading: const Icon(Icons.folder_open_rounded),
            title: const Text('من الجهاز'),
            onTap: () => Navigator.pop(ctx, 'device'),
          ),
          ListTile(
            leading: const Icon(Icons.inventory_2_rounded),
            title: const Text('من ملفاتي بمنصتي'),
            onTap: () => Navigator.pop(ctx, 'store'),
          ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
  if (source == null || !context.mounted) return [];
  final store = await FileStore.instance();

  if (source == 'device') {
    final picked = await FilePicker.pickFiles(dialogTitle: title);
    final out = <StoredFile>[];
    for (final pf in picked) {
      out.add(await store.add(pf.name, await pf.readAsBytes()));
      if (!multiple) break;
    }
    final filtered = kinds == null ? out : out.where((f) => kinds.contains(f.kind)).toList();
    if (filtered.length < out.length && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تم تجاهل ملفات نوعها ما يناسب هذا القسم')),
      );
    }
    return filtered;
  }

  final files = store.files.where((f) => kinds == null || kinds.contains(f.kind)).toList();
  if (!context.mounted) return [];
  if (files.isEmpty) {
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('ماكو ملفات مناسبة بمنصتي بعد')));
    return [];
  }
  final selected = <StoredFile>{};
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setD) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 420,
          height: 420,
          child: ListView(
            children: [
              for (final f in files)
                CheckboxListTile(
                  value: selected.contains(f),
                  secondary: Icon(f.kind.icon, color: f.kind.color),
                  title: Text(prettyName(f.name), maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(f.kind.label),
                  onChanged: (v) => setD(() {
                    if (!multiple) selected.clear();
                    v == true ? selected.add(f) : selected.remove(f);
                  }),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(
            onPressed: selected.isEmpty ? null : () => Navigator.pop(ctx, true),
            child: Text('اختيار (${selected.length})'),
          ),
        ],
      ),
    ),
  );
  return ok == true ? [for (final f in files) if (selected.contains(f)) f] : [];
}

/// اسم الملف بدون الامتداد.
String baseName(String name) {
  final i = name.lastIndexOf('.');
  return i <= 0 ? name : name.substring(0, i);
}

/// نافذة انتظار بسيطة أثناء شغل طويل.
Future<T?> runWithProgress<T>(BuildContext context, String message, Future<T> Function() job) async {
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => PopScope(
      canPop: false,
      child: AlertDialog(
        content: Row(children: [
          const CircularProgressIndicator(),
          const SizedBox(width: 16),
          Expanded(child: Text(message)),
        ]),
      ),
    ),
  );
  try {
    return await job();
  } catch (e) {
    if (context.mounted) {
      Navigator.of(context, rootNavigator: true).pop();
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('صار خطأ'),
          content: Text('$e'),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('تمام'))],
        ),
      );
    }
    return null;
  } finally {
    // نسكر نافذة الانتظار إذا بعدها مفتوحة
    if (context.mounted && Navigator.of(context, rootNavigator: true).canPop()) {
      final route = ModalRoute.of(context);
      if (route == null || !route.isCurrent) {
        Navigator.of(context, rootNavigator: true).pop();
      }
    }
  }
}
