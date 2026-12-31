import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../common/pick.dart' show messengerOf;
import '../../core/archive/archive_diff.dart';
import '../../core/archive/archive_mirror.dart';
import '../../core/archive/archive_store.dart';
import '../../core/archive/archive_sync.dart';
import '../../core/archive/archive_text.dart';
import '../../core/archive/zip_box.dart';
import '../../core/errors.dart';
import 'archive_ctx.dart';
import '../../core/ar_text.dart';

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
/// الاسترجاع ياسترجع الناقص بس (ما يمسح ولا يرجّع شي أقدم فوق الأحدث).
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
      _snack('تعذّرت قراءة النسخة: ${friendlyError(e)}');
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
            ? 'لا يوجد شيء ناقص: كل ما في هذه النسخة موجود الآن في الأرشيف.'
            : 'موجود في هذه النسخة وغير موجود الآن:\n'
                '${miss.units > 0 ? '• ${miss.units} وحدة في المرجع\n' : ''}'
                '${miss.sections > 0 ? '• ${counted(miss.sections, 'قسم')}\n' : ''}'
                '${miss.folders > 0 ? '• ${counted(miss.folders, 'إضبارة')}\n' : ''}'
                '${miss.docs > 0 ? '• ${counted(miss.docs, 'وثيقة')} (مع صورها إن وُجدت)\n' : ''}'
                '\nالاسترجاع يعيد الناقص فقط، ولا يغيّر أو يحذف أي شيء موجود.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          if (!none) FilledButton(key: const Key('version_restore'), onPressed: () => Navigator.pop(ctx, true), child: const Text('استرجع الناقص')),
        ],
      ),
    );
    if (go != true || !mounted) return;
    setState(() => _busy = true);
    try {
      // بقفل الأرشيف: المزامنة التلقائية لا تتداخل مع الاسترجاع
      final rep = await s.exclusive(() async {
        final rep = await mergeArchiveData(s, j, (rel) => versionEntry(s, widget.ctx.mirror, rel));
        for (final y in s.years) {
          widget.ctx.rewriteYear(y.id);
        }
        await widget.ctx.commit(registers: {...rep.changedFolders, ...s.folders});
        return rep;
      });
      _snack('استُرجع من نسخة ${_day(day)}: $rep');
    } catch (e) {
      _snack('تعذّر الاسترجاع: ${friendlyError(e)}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _snack(String m) {
    messengerOf(mounted ? context : null)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(m)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('النسخ اليومية (آخر 30 يوماً)')),
      body: AbsorbPointer(
        absorbing: _busy,
        child: _list.isEmpty
            ? const Center(child: Padding(padding: EdgeInsets.all(24), child: Text('لا توجد نسخ بعد. تُنشأ نسخة في كل يوم تعمل فيه.', textAlign: TextAlign.center)))
            : ListView(padding: const EdgeInsets.all(12), children: [
                const Text('في كل يوم تعمل فيه تُحفظ نسخة من بيانات الأرشيف داخل نيكسا (المرجع، الأقسام، الأضابير، الوثائق، ربط النماذج). '
                    'اختر يوماً لترى ما فيه وغير موجود الآن، واسترجعه.'),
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
