import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/checker/checker.dart' show CellEdit;
import '../../core/edit/docx_edit.dart';
import '../../core/file_kind.dart';
import '../../core/file_store.dart';
import '../../core/ooxml/package.dart' show startsRtl;
import '../../core/tables/table_source.dart';
import '../../core/tables/table_writer.dart';
import '../../core/text_decode.dart';
import '../common/output.dart';
import '../common/pick.dart';
import '../reader/table_view.dart';

/// المحرر: وورد، إكسل، CSV، نص. حفظ نسخة، تراجع، إعادة، نسخ ولصق.
class EditorScreen extends StatelessWidget {
  const EditorScreen({super.key});

  Future<void> _open(BuildContext context) async {
    final f = await pickStoredFiles(context,
        kinds: {FileKind.word, FileKind.excel, FileKind.csv, FileKind.text}, multiple: false, title: 'اختار ملف للتعديل');
    if (f.isEmpty || !context.mounted) return;
    final file = f.first;
    final Widget page = switch (file.kind) {
      FileKind.word => _WordEditor(file: file),
      FileKind.excel || FileKind.csv => _TableEditor(file: file),
      _ => _TextEditor(file: file),
    };
    Navigator.push(context, MaterialPageRoute(builder: (_) => page));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('المحرر')),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.edit_note_rounded, size: 64),
            const SizedBox(height: 12),
            const Text(
              'عدّل ملفات الوورد والإكسل وCSV والنصوص.\n'
              'التعديل يطلع بنسخة جديدة، والأصل يبقى. فيه تراجع وإعادة، والنسخ واللصق عادي من الكيبورد.',
              textAlign: TextAlign.center,
              style: TextStyle(height: 1.8),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(icon: const Icon(Icons.folder_open_rounded), label: const Text('اختار ملف'), onPressed: () => _open(context)),
          ]),
        ),
      ),
    );
  }
}

/// سجل تراجع/إعادة عام.
class _History<K> {
  final _undo = <(K, String?, String)>[];
  final _redo = <(K, String?, String)>[];
  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  void record(Map<K, String> state, K key, String value) {
    _undo.add((key, state[key], value));
    _redo.clear();
    state[key] = value;
  }

  void undo(Map<K, String> state) {
    final (k, old, now) = _undo.removeLast();
    _redo.add((k, old, now));
    if (old == null) {
      state.remove(k);
    } else {
      state[k] = old;
    }
  }

  void redo(Map<K, String> state) {
    final (k, old, now) = _redo.removeLast();
    _undo.add((k, old, now));
    state[k] = now;
  }
}

List<Widget> _historyActions(_History h, VoidCallback undo, VoidCallback redo, VoidCallback? save) => [
      IconButton(tooltip: 'تراجع', icon: const Icon(Icons.undo_rounded), onPressed: h.canUndo ? undo : null),
      IconButton(tooltip: 'إعادة', icon: const Icon(Icons.redo_rounded), onPressed: h.canRedo ? redo : null),
      IconButton(tooltip: 'حفظ نسخة', icon: const Icon(Icons.save_rounded), onPressed: save),
    ];

Future<String?> _editText(BuildContext context, String title, String initial) {
  final c = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: SizedBox(
        width: 520,
        child: TextField(
          controller: c,
          autofocus: true,
          maxLines: null,
          minLines: 2,
          textDirection: startsRtl(initial.isEmpty ? 'ع' : initial) ? TextDirection.rtl : TextDirection.ltr,
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
        FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('تم')),
      ],
    ),
  );
}

// ---------------- وورد ----------------
List<EditablePara> _parasIso(Uint8List b) => docxParagraphs(b);

class _WordEditor extends StatefulWidget {
  const _WordEditor({required this.file});
  final StoredFile file;
  @override
  State<_WordEditor> createState() => _WordEditorState();
}

class _WordEditorState extends State<_WordEditor> {
  Uint8List? _bytes;
  List<EditablePara>? _paras;
  final _changes = <int, String>{};
  final _h = _History<int>();
  String _q = '';

  @override
  void initState() {
    super.initState();
    () async {
      final b = await File(widget.file.path).readAsBytes();
      final p = await compute(_parasIso, b);
      if (mounted) setState(() {
        _bytes = b;
        _paras = p;
      });
    }();
  }

  Future<void> _save() async {
    final out = setDocxParagraphs(_bytes!, _changes);
    await deliverOutputs(context, [('${baseName(widget.file.name)} (معدّل).docx', out)], title: 'انحفظت النسخة ✅');
  }

  @override
  Widget build(BuildContext context) {
    final paras = _paras;
    final shown = paras?.where((p) => _q.isEmpty || (_changes[p.index] ?? p.text).contains(_q)).toList();
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.file.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: _historyActions(_h, () => setState(() => _h.undo(_changes)), () => setState(() => _h.redo(_changes)),
            _changes.isEmpty ? null : _save),
      ),
      body: paras == null
          ? const Center(child: CircularProgressIndicator())
          : Column(children: [
              Padding(
                padding: const EdgeInsets.all(8),
                child: TextField(
                  decoration: const InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: 'دور على فقرة...', isDense: true),
                  onChanged: (v) => setState(() => _q = v),
                ),
              ),
              Expanded(
                child: ListView.builder(
                  itemCount: shown!.length,
                  itemBuilder: (context, i) {
                    final p = shown[i];
                    final text = _changes[p.index] ?? p.text;
                    final changed = _changes.containsKey(p.index);
                    return ListTile(
                      dense: true,
                      tileColor: changed ? Colors.yellow.withValues(alpha: 0.2) : null,
                      leading: Icon(p.inTable ? Icons.table_rows_rounded : Icons.notes_rounded, size: 18),
                      title: Text(text.isEmpty ? '(سطر فارغ)' : text,
                          textDirection: startsRtl(text) ? TextDirection.rtl : TextDirection.ltr),
                      onTap: () async {
                        final v = await _editText(context, p.inTable ? 'خلية جدول' : 'فقرة', text);
                        if (v != null && v != text) setState(() => _h.record(_changes, p.index, v));
                      },
                    );
                  },
                ),
              ),
            ]),
    );
  }
}

// ---------------- إكسل / CSV ----------------
TableFile _loadIso((String, Uint8List) a) => loadTableFile(a.$1, a.$2);

class _TableEditor extends StatefulWidget {
  const _TableEditor({required this.file});
  final StoredFile file;
  @override
  State<_TableEditor> createState() => _TableEditorState();
}

class _TableEditorState extends State<_TableEditor> {
  TableFile? _t;
  int _sheet = 0;
  final _changes = <(int, int, int), String>{};
  final _h = _History<(int, int, int)>();

  @override
  void initState() {
    super.initState();
    () async {
      final t = await compute(_loadIso, (widget.file.name, await File(widget.file.path).readAsBytes()));
      if (mounted) setState(() => _t = t);
    }();
  }

  Future<void> _save() async {
    final t = _t!;
    final edits = [
      for (final e in _changes.entries) CellEdit(sheetIndex: e.key.$1, row: e.key.$2, col: e.key.$3, value: e.value),
    ];
    final out = applyEdits(t, edits, highlight: false);
    final ext = t.kind == SourceKind.xlsx ? 'xlsx' : 'csv';
    await deliverOutputs(context, [('${baseName(widget.file.name)} (معدّل).$ext', out)], title: 'انحفظت النسخة ✅');
  }

  @override
  Widget build(BuildContext context) {
    final t = _t;
    if (t == null) return Scaffold(appBar: AppBar(), body: const Center(child: CircularProgressIndicator()));
    final s = t.sheets[_sheet];
    final rows = [for (final r in s.rows) [...r]];
    final marks = <int>{};
    for (final e in _changes.entries) {
      if (e.key.$1 != s.index) continue;
      if (e.key.$2 < rows.length && e.key.$3 < rows[e.key.$2].length) {
        rows[e.key.$2][e.key.$3] = e.value;
        marks.add(e.key.$2 * 100000 + e.key.$3);
      }
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.file.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: _historyActions(_h, () => setState(() => _h.undo(_changes)), () => setState(() => _h.redo(_changes)),
            _changes.isEmpty ? null : _save),
      ),
      body: Column(children: [
        if (t.sheets.length > 1)
          SizedBox(
            height: 48,
            child: ListView(scrollDirection: Axis.horizontal, children: [
              for (var i = 0; i < t.sheets.length; i++)
                Padding(
                  padding: const EdgeInsets.all(4),
                  child: ChoiceChip(label: Text(t.sheets[i].name), selected: i == _sheet, onSelected: (_) => setState(() => _sheet = i)),
                ),
            ]),
          ),
        const Padding(padding: EdgeInsets.all(4), child: Text('اضغط على أي خلية حتى تعدلها')),
        Expanded(
          child: DataTableView(
            key: ValueKey('$_sheet-${_changes.length}-${_h.canRedo}'),
            rows: rows,
            edited: marks,
            onEdit: (r, c) async {
              final v = await _editText(context, 'تعديل الخلية', rows[r][c]);
              if (v != null && v != rows[r][c]) setState(() => _h.record(_changes, (s.index, r, c), v));
            },
          ),
        ),
      ]),
    );
  }
}

// ---------------- نص ----------------
class _TextEditor extends StatefulWidget {
  const _TextEditor({required this.file});
  final StoredFile file;
  @override
  State<_TextEditor> createState() => _TextEditorState();
}

class _TextEditorState extends State<_TextEditor> {
  final _c = UndoHistoryController();
  final _text = TextEditingController();
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    () async {
      _text.text = decodeText(await File(widget.file.path).readAsBytes());
      if (mounted) setState(() => _loaded = true);
    }();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.file.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          ValueListenableBuilder<UndoHistoryValue>(
            valueListenable: _c,
            builder: (context, v, _) => Row(children: [
              IconButton(tooltip: 'تراجع', icon: const Icon(Icons.undo_rounded), onPressed: v.canUndo ? _c.undo : null),
              IconButton(tooltip: 'إعادة', icon: const Icon(Icons.redo_rounded), onPressed: v.canRedo ? _c.redo : null),
            ]),
          ),
          IconButton(
            tooltip: 'حفظ نسخة',
            icon: const Icon(Icons.save_rounded),
            onPressed: () => deliverOutputs(
              context,
              [('${baseName(widget.file.name)} (معدّل).txt', Uint8List.fromList(utf8.encode(_text.text)))],
              title: 'انحفظت النسخة ✅',
            ),
          ),
        ],
      ),
      body: !_loaded
          ? const Center(child: CircularProgressIndicator())
          : Padding(
              padding: const EdgeInsets.all(12),
              child: TextField(
                controller: _text,
                undoController: _c,
                maxLines: null,
                expands: true,
                textAlignVertical: TextAlignVertical.top,
                decoration: const InputDecoration(border: OutlineInputBorder()),
              ),
            ),
    );
  }
}
