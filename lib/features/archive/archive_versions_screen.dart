import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/archive/archive_diff.dart';
import '../../core/archive/archive_index.dart';
import '../../core/archive/archive_mirror.dart';
import '../../core/archive/archive_store.dart';
import '../../core/archive/archive_sync.dart';
import '../../core/archive/archive_text.dart';
import '../../core/archive/zip_box.dart';
import '../../core/errors.dart';
import 'archive_ctx.dart';

/// ملف من الأرشيف الحالي، وإذا مو موجود من نسخة نيكسا (أو المحذوف بآخر 30 يوم).
/// الصورة داخل zip: الـ zip من نفس المكانين.
Uint8List? versionEntry(ArchiveStore s, ArchiveMirror m, String rel) {
  final sep = Platform.pathSeparator;
  File? find(String r) {
    final f = File('${s.root.path}$sep${r.replaceAll(RegExp(r'[\\/]+'), sep)}');
    return f.existsSync() ? f : m.findAny(r);
  }

  if (ArchiveStore.isZipRef(rel)) {
    final (z, e) = ArchiveStore.splitZipRef(rel);
    final here = File('${s.root.path}$sep${z.replaceAll(RegExp(r'[\\/]+'), sep)}');
    final got = here.existsSync() ? ZipBox.readSync(here, e) : null;
    if (got != null) return got;
    final mz = m.findAny(z);
    final fromCopy = mz == null ? null : ZipBox.readSync(mz, e);
    if (fromCopy != null) return fromCopy;
    // الصورة طلعت من الـ zip (حذف نهائي، أو الكتاب تغيّر): الي انحفظ منها بآخر 30 يوم
    return m.findZipEntry(z, e)?.readAsBytesSync();
  }
  final f = find(rel);
  return f?.readAsBytesSync();
}

/// الي بالنسخة اليومية وماكو هسه (للعرض قبل الاسترجاع).
({int sections, int folders, int docs, int units}) missingIn(ArchiveStore s, Map<String, dynamic> j) {
  final d = planMerge(s, j);
  final unitKeys = {for (final u in s.units) arabicKey(u.name)};
  var units = 0;
  for (final x in (j['units'] as List? ?? const [])) {
    final u = RefUnit.fromJson(Map<String, dynamic>.from(x));
    if (!s.units.any((l) => l.id == u.id) && !unitKeys.contains(arabicKey(u.name))) units++;
  }
  return (
    sections: d.count('section', DiffStatus.add),
    folders: d.count('folder', DiffStatus.add),
    docs: d.count('doc', DiffStatus.add),
    units: units,
  );
}

/// النسخ اليومية لبيانات الأرشيف (آخر 30 يوم داخل نيكسا): المرجع، الأقسام، الاضابير، الوثائق، ربط النماذج.
/// الاسترجاع يرجّع الناقص بس (ما يمسح ولا يرجّع شي أقدم فوق الأحدث).
class ArchiveVersionsScreen extends StatefulWidget {
  const ArchiveVersionsScreen({super.key, required this.ctx});
  final ArchiveCtx ctx;

  @override
  State<ArchiveVersionsScreen> createState() => _ArchiveVersionsScreenState();
}

class _ArchiveVersionsScreenState extends State<ArchiveVersionsScreen> {
  List<(DateTime, File)> _list = const [];
  bool _busy = false;

  ArchiveStore get s => widget.ctx.store;

  @override
  void initState() {
    super.initState();
    _list = widget.ctx.mirror.listVersions();
  }

  String _day(DateTime d) => '${d.year}/${d.month.toString().padLeft(2, '0')}/${d.day.toString().padLeft(2, '0')}';

  Future<void> _open(DateTime day, File f) async {
    Map<String, dynamic> j;
    try {
      j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
    } catch (e) {
      _snack('النسخة ما تنقرا: ${friendlyError(e)}');
      return;
    }
    final miss = missingIn(s, j);
    final none = miss.sections + miss.folders + miss.docs + miss.units == 0;
    if (!mounted) return;
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('نسخة ${_day(day)}'),
        content: Text(none
            ? 'ماكو شي ناقص: كل الي بهالنسخة موجود هسه بالأرشيف.'
            : 'بهالنسخة وماكو هسه:\n'
                '${miss.units > 0 ? '• ${miss.units} وحدة بالمرجع\n' : ''}'
                '${miss.sections > 0 ? '• ${miss.sections} قسم\n' : ''}'
                '${miss.folders > 0 ? '• ${miss.folders} اضبارة\n' : ''}'
                '${miss.docs > 0 ? '• ${miss.docs} وثيقة (ويه صورها إذا موجودة)\n' : ''}'
                '\nالاسترجاع يرجّع الناقص بس، وما يغيّر ولا يمسح أي شي موجود.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          if (!none) FilledButton(key: const Key('version_restore'), onPressed: () => Navigator.pop(ctx, true), child: const Text('رجّع الناقص')),
        ],
      ),
    );
    if (go != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final rep = await mergeArchiveData(s, j, (rel) => versionEntry(s, widget.ctx.mirror, rel));
      await widget.ctx.commit(registers: {...rep.changedFolders, ...s.folders});
      for (final y in s.years) {
        try {
          await writeIndex(s, y);
        } catch (_) {}
      }
      await s.save();
      _snack('رجع من نسخة ${_day(day)}: $rep');
    } catch (e) {
      _snack('تعذّر الاسترجاع: ${friendlyError(e)}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _snack(String m) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('النسخ اليومية (آخر 30 يوم)')),
      body: AbsorbPointer(
        absorbing: _busy,
        child: _list.isEmpty
            ? const Center(child: Padding(padding: EdgeInsets.all(24), child: Text('ماكو نسخ بعد. تنسوي نسخة كل يوم تشتغل بيه.', textAlign: TextAlign.center)))
            : ListView(padding: const EdgeInsets.all(12), children: [
                const Text('كل يوم تشتغل بيه تنحفظ نسخة من بيانات الأرشيف داخل نيكسا (المرجع، الأقسام، الاضابير، الوثائق، ربط النماذج). '
                    'اختار يوم حتى تشوف شنو بيه وماكو هسه، وترجّعه.'),
                const SizedBox(height: 8),
                for (final (day, f) in _list)
                  Card(
                    child: ListTile(
                      key: Key('version_${day.toIso8601String().substring(0, 10)}'),
                      leading: const Icon(Icons.history_rounded),
                      title: Text(_day(day)),
                      subtitle: Text('${(f.lengthSync() / 1024).toStringAsFixed(0)} KB'),
                      trailing: const Icon(Icons.chevron_left_rounded),
                      onTap: () => _open(day, f),
                    ),
                  ),
              ]),
      ),
    );
  }
}
