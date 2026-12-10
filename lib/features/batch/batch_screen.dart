import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/batch/batch_edit.dart';
import '../../core/file_kind.dart';
import '../../core/file_store.dart';
import '../../core/normalize.dart';
import '../../core/tables/table_source.dart';
import '../../core/tables/table_writer.dart';
import '../common/output.dart';
import '../common/hint.dart';
import '../common/pick.dart';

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
        kinds: {FileKind.excel, FileKind.csv, FileKind.word}, title: 'اختار الملفات (إكسل، وورد، CSV)');
    if (picked.isEmpty || !mounted) return;
    final loaded = await runWithProgress(context, 'جاري القراءة...', () async {
      return [for (final StoredFile f in picked) await compute(_loadIso, (f.name, await File(f.path).readAsBytes()))];
    });
    if (loaded != null) setState(() => _files.addAll(loaded));
  }

  Map<TableFile, List<BatchHit>> _preview() {
    final out = <TableFile, List<BatchHit>>{};
    for (final f in _files) {
      final hits = <BatchHit>[];
      for (final c in _changes) {
        if (c.find.trim().isEmpty) continue;
        hits.addAll(findReplace(f, c.find, c.replace, wholeCell: _whole, normalized: _normalized, field: _field));
      }
      if (hits.isNotEmpty) out[f] = hits;
    }
    return out;
  }

  Future<void> _apply() async {
    final prev = _preview();
    final total = prev.values.fold<int>(0, (a, l) => a + l.length);
    if (total == 0) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('ما لگينا أي تطابق')));
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('راح يتغير $total خلية'),
        content: SizedBox(
          width: 420,
          height: 360,
          child: ListView(children: [
            for (final e in prev.entries) ...[
              Text(e.key.name, style: const TextStyle(fontWeight: FontWeight.w700)),
              for (final h in e.value.take(50))
                Text('• ${h.sheet.name} صف ${h.row + 1}: ${h.before} ← ${h.after}'),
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
    final out = await runWithProgress(context, 'جاري التعديل...', () async {
      return [
        for (final e in prev.entries)
          (
            '${baseName(e.key.name)} (معدّل).${outputExtension(e.key)}',
            applyEdits(e.key, hitsToEdits(e.value))
          ),
      ];
    });
    if (out != null && mounted) await deliverOutputs(context, out, title: 'خلص التعديل ✅');
  }

  @override
  Widget build(BuildContext context) {
    final fields = <String>{
      for (final f in _files)
        for (final s in f.sheets) ...s.frame.fields.where((x) => x.isNotEmpty && !x.startsWith('h:') && x != 'seq'),
    };
    final prev = _files.isEmpty ? const <TableFile, List<BatchHit>>{} : _preview();
    final total = prev.values.fold<int>(0, (a, l) => a + l.length);
    return Scaffold(
      appBar: AppBar(title: const Text('التعديل الجماعي')),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          FilledButton.tonalIcon(icon: const Icon(Icons.add_rounded), label: const Text('إضافة ملفات'), onPressed: _add),
          for (final f in _files)
            ListTile(
              dense: true,
              leading: const Icon(Icons.table_chart_rounded),
              title: Text(prettyName(f.name), maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text('${prev[f]?.length ?? 0} تطابق'),
              trailing: IconButton(icon: const Icon(Icons.close_rounded), onPressed: () => setState(() => _files.remove(f))),
            ),
          const Divider(),
          for (var i = 0; i < _changes.length; i++)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Row(children: [
                  Expanded(
                    child: TextField(
                      decoration: const InputDecoration(labelText: 'القيمة الحالية'),
                      onChanged: (v) => setState(() => _changes[i].find = v),
                    ),
                  ),
                  const Padding(padding: EdgeInsets.symmetric(horizontal: 6), child: Icon(Icons.arrow_back_rounded)),
                  Expanded(
                    child: TextField(
                      decoration: const InputDecoration(labelText: 'القيمة الجديدة'),
                      onChanged: (v) => setState(() => _changes[i].replace = v),
                    ),
                  ),
                  if (_changes.length > 1)
                    IconButton(icon: const Icon(Icons.close_rounded), onPressed: () => setState(() => _changes.removeAt(i))),
                ]),
              ),
            ),
          TextButton.icon(
            icon: const Icon(Icons.add_rounded),
            label: const Text('تغيير ثاني بنفس الوقت'),
            onPressed: () => setState(() => _changes.add(_Change('', ''))),
          ),
          SwitchListTile(
            value: _whole,
            onChanged: (v) => setState(() => _whole = v),
            title: const Text('الخلية كاملة'),
            subtitle: Text(_whole ? 'يغير الخلية إذا قيمتها نفس القيمة بالضبط' : 'يغير الكلمة وين ما تكون داخل النص'),
          ),
          if (_whole)
            SwitchListTile(
              value: _normalized,
              onChanged: (v) => setState(() => _normalized = v),
              title: const Text('تجاهل اختلاف الكتابة'),
              subtitle: const Text('حمزة = حمزه، عبد الأمير = عبدالامير، ١٢٣ = 123'),
            ),
          if (fields.isNotEmpty)
            Row(children: [
              const Text('بعمود: '),
              Expanded(
                child: DropdownButton<String?>(
                  isExpanded: true,
                  value: fields.contains(_field) ? _field : null,
                  items: [
                    const DropdownMenuItem(value: null, child: Text('كل الأعمدة')),
                    for (final f in fields) DropdownMenuItem(value: f, child: Text(fieldLabel(f))),
                  ],
                  onChanged: (v) => setState(() => _field = v),
                ),
              ),
            ]),
          const SizedBox(height: 12),
          BlockedReason(total > 0
              ? null
              : _files.isEmpty
                  ? 'اضغط "إضافة ملفات" واختار الملفات الي تريد تعدلها'
                  : 'ماكو خلايا تطابق الي كتبته بالملفات المختارة. تأكد من النص أو اختار "كل الأعمدة"'),
          FilledButton.icon(
            icon: const Icon(Icons.auto_fix_high_rounded),
            label: Text('تعديل ($total)'),
            onPressed: total == 0 ? null : _apply,
          ),
          const Padding(
            padding: EdgeInsets.all(8),
            child: Text('يشتغل على جداول الإكسل والوورد وملفات CSV. تطلع نسخ جديدة والخلايا المعدلة مظللة بالأصفر.',
                style: TextStyle(height: 1.6)),
          ),
        ],
      ),
    );
  }
}
