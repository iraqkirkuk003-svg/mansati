import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../common/ui.dart';

import '../../core/batch/batch_edit.dart';
import '../../core/file_kind.dart';
import '../../core/file_store.dart';
import '../../core/normalize.dart';
import '../../core/tables/table_source.dart';
import '../checker/checker_screen.dart' show applyInBackground;
import '../common/output.dart';
import '../common/hint.dart';
import '../common/pick.dart';
import '../../core/history/op_log.dart';
import '../../core/ar_text.dart';

TableFile _loadIso((String, Uint8List) a) => loadTableFile(a.$1, a.$2);

/// التعديل الجماعي: تغيير قيمة بكل الملفات سوة (اسم، رقم إحصائي، محافظة، شهادة...).
class BatchScreen extends StatefulWidget {
  const BatchScreen({super.key});
  @override
  State<BatchScreen> createState() => _BatchScreenState();
}

class _Change {
  _Change(this.find, this.replace);
  String find, replace;
}

class _BatchScreenState extends State<BatchScreen> {
  final _files = <TableFile>[];
  final _changes = <_Change>[_Change('', '')];
  bool _whole = true;
  bool _normalized = true;
  String? _field;

  Future<void> _add() async {
    final picked = await pickStoredFiles(context,
        kinds: {FileKind.excel, FileKind.csv, FileKind.word}, title: 'اختر الملفات (إكسل، وورد، CSV)');
    if (picked.isEmpty || !mounted) return;
    final loaded = await runWithProgress(context, 'جارٍ القراءة...', () async {
      return [for (final StoredFile f in picked) await compute(_loadIso, (f.name, await File(f.path).readAsBytes()))];
    });
    if (loaded == null || !mounted) return;
    _files.addAll(loaded);
    _recount(now: true);
  }

  /// آخر عدّ للتطابق. يُحسب بعد توقف الكتابة بلحظة، لا مع كل حرف: الملفات الكبيرة لا تُبطئ الكتابة.
  Map<TableFile, List<BatchHit>> _prev = const {};
  Timer? _timer;

  void _recount({bool now = false}) {
    _timer?.cancel();
    void run() {
      if (mounted) setState(() => _prev = _preview());
    }

    if (now) {
      run();
    } else {
      _timer = Timer(const Duration(milliseconds: 250), run);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Set<String> _fields() => {
        for (final f in _files)
          for (final s in f.sheets) ...s.frame.fields.where((x) => x.isNotEmpty && !x.startsWith('h:') && x != 'seq'),
      };

  Map<TableFile, List<BatchHit>> _preview() {
    // أُزيل الملف الذي فيه العمود المختار: يرجع الاختيار إلى كل الأعمدة
    if (_field != null && !_fields().contains(_field)) _field = null;
    final changes = [for (final c in _changes) (c.find, c.replace)];
    final out = <TableFile, List<BatchHit>>{};
    for (final f in _files) {
      final hits = findReplaceAll(f, changes, wholeCell: _whole, normalized: _normalized, field: _field);
      if (hits.isNotEmpty) out[f] = hits;
    }
    return out;
  }

  Future<void> _apply() async {
    final prev = _preview();
    final total = prev.values.fold<int>(0, (a, l) => a + l.length);
    if (total == 0) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('لم نجد أي تطابق')));
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('ستتغير ${counted(total, 'خلية')}'),
        content: SizedBox(
          width: 420,
          height: 360,
          child: ListView(children: [
            for (final e in prev.entries) ...[
              Text(e.key.name, style: const TextStyle(fontWeight: FontWeight.w700)),
              for (final h in e.value.take(50))
                Text('• ${counted(h.sheet.name, 'صف')} ${h.row + 1}: ${h.before} ← ${h.after}'),
              if (e.value.length > 50) Text('... و ${e.value.length - 50} غيرها'),
              const Divider(),
            ],
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('طبّق')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final out = await runTask(context, 'جارٍ التعديل', (task) async {
      final res = <(String, Uint8List)>[];
      var i = 0;
      for (final e in prev.entries) {
        task.check();
        task.update(i++, prev.length, e.key.name);
        // نعطي الواجهة فرصة ترسم التقدّم بين الملفات
        await Future<void>.delayed(Duration.zero);
        final bytes = await applyInBackground(e.key, hitsToEdits(e.value), true); // بخيط منفصل
        res.add(('${editedName(e.key.name)}.${outputExtension(e.key, bytes)}', bytes));
      }
      return res;
    });
    if (out != null) {
      await deliverOutputs(
        context,
        out,
        title: 'اكتمل التعديل ✅',
        op: 'تعديل جماعي على ${counted(prev.length, 'ملف', gen: true)}',
        changes: [for (final e in prev.entries) ...describeEdits(e.key, hitsToEdits(e.value))],
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final fields = _fields();
    final prev = _prev;
    final total = prev.values.fold<int>(0, (a, l) => a + l.length);
    return Scaffold(
      appBar: AppBar(title: const Text('التعديل الجماعي')),
      body: WideSplit(
        side: [
          FilledButton.tonalIcon(icon: const Icon(Icons.add_rounded), label: const Text('إضافة ملفات'), onPressed: _add),
          const SizedBox(height: 8),
          for (var i = 0; i < _changes.length; i++)
            Card(
              key: ObjectKey(_changes[i]),
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Row(children: [
                  Expanded(
                    child: TextFormField(
                      initialValue: _changes[i].find,
                      decoration: const InputDecoration(labelText: 'القيمة الحالية'),
                      onChanged: (v) {
                        _changes[i].find = v;
                        _recount();
                      },
                    ),
                  ),
                  const Padding(padding: EdgeInsets.symmetric(horizontal: 6), child: Icon(Icons.arrow_back_rounded)),
                  Expanded(
                    child: TextFormField(
                      initialValue: _changes[i].replace,
                      decoration: const InputDecoration(labelText: 'القيمة الجديدة'),
                      onChanged: (v) {
                        _changes[i].replace = v;
                        _recount();
                      },
                    ),
                  ),
                  if (_changes.length > 1)
                    IconButton(tooltip: 'حذف هذا التعديل', icon: const Icon(Icons.close_rounded), onPressed: () => removeWithUndo(context, _changes, i, () => _recount(now: true), message: 'حُذف التعديل')),
                ]),
              ),
            ),
          TextButton.icon(
            icon: const Icon(Icons.add_rounded),
            label: const Text('تغيير آخر في الوقت نفسه'),
            onPressed: () => setState(() => _changes.add(_Change('', ''))),
          ),
          SwitchListTile(
            value: _whole,
            onChanged: (v) {
              _whole = v;
              _recount(now: true);
            },
            title: const Text('الخلية كاملة'),
            subtitle: Text(_whole ? 'يغيّر الخلية إذا كانت قيمتها مطابقة تماماً' : 'يغيّر الكلمة أينما كانت داخل النص'),
          ),
          SwitchListTile(
            value: _normalized,
            onChanged: (v) {
              _normalized = v;
              _recount(now: true);
            },
            title: const Text('تجاهل اختلاف الكتابة'),
            subtitle: const Text('حمزة = حمزه، عبد الأمير = عبدالامير، ١٢٣ = 123'),
          ),
          if (fields.isNotEmpty)
            Row(children: [
              const Text('في العمود: '),
              Expanded(
                child: DropdownButton<String?>(
                  isExpanded: true,
                  value: _field,
                  items: [
                    const DropdownMenuItem(value: null, child: Text('كل الأعمدة')),
                    for (final f in fields) DropdownMenuItem(value: f, child: Text(fieldLabel(f))),
                  ],
                  onChanged: (v) {
                    _field = v;
                    _recount(now: true);
                  },
                ),
              ),
            ]),
          const SizedBox(height: 12),
          BlockedReason(total > 0
              ? null
              : _files.isEmpty
                  ? 'اضغط "إضافة ملفات" واختر الملفات التي تريد تعديلها'
                  : 'لا توجد خلايا تطابق ما كتبته في الملفات المختارة. تأكد من النص أو اختر "كل الأعمدة"'),
          FilledButton.icon(
            icon: const Icon(Icons.auto_fix_high_rounded),
            label: Text('تعديل ($total)'),
            onPressed: total == 0 ? null : _apply,
          ),
        ],
        main: [
          if (_files.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text('الملفات (${_files.length}) • ${counted(total, 'خلية')} تتغير', style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
            ),
          if (_files.isNotEmpty)
            TileGrid(minWidth: 320, children: [
              for (final f in _files)
                Card(
                  margin: EdgeInsets.zero,
                  child: ListTile(
                    dense: true,
                    leading: const Icon(Icons.table_chart_rounded),
                    title: Text(prettyName(f.name), maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text('${prev[f]?.length ?? 0} تطابق'),
                    trailing: IconButton(tooltip: 'إزالة الملف من القائمة', icon: const Icon(Icons.close_rounded), onPressed: () => removeWithUndo(context, _files, _files.indexOf(f), () => _recount(now: true), message: 'أُزيل الملف من القائمة')),
                  ),
                ),
            ]),
        ],
        empty: const EmptyPanel(
          icon: Icons.auto_fix_high_rounded,
          title: 'تعديل القيمة نفسها في كل الملفات معاً',
          subtitle: 'يعمل على جداول الإكسل والوورد وملفات CSV.',
          cards: [
            InfoTile(icon: Icons.find_replace_rounded, title: 'قيمة ← قيمة', text: 'وأكثر من تغيير في الوقت نفسه'),
            InfoTile(icon: Icons.view_column_rounded, title: 'عمود أو كل الأعمدة', text: 'الخلية كاملة أو الكلمة داخل النص'),
            InfoTile(icon: Icons.content_copy_rounded, title: 'لا يتغير الأصل', text: 'نسخ جديدة والخلايا المعدّلة مظللة بالأصفر'),
          ],
        ),
      ),
    );
  }
}
