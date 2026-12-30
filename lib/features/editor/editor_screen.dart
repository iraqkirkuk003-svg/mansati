import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../word_editor/word_editor_screen.dart' show WordEditorScreen;
import '../excel_editor/excel_editor_screen.dart' show ExcelEditorScreen;
import '../../core/excel/excel_ops.dart' show ensureXlsx;

import '../../core/checker/checker.dart' show CellEdit;
import '../../core/file_kind.dart';
import '../../core/file_store.dart';
import '../../core/ooxml/package.dart' show startsRtl;
import '../../core/tables/table_source.dart';
import '../../core/tables/table_writer.dart';
import '../../core/text_decode.dart';
import '../common/output.dart';
import '../common/pick.dart';
import '../common/recent_files.dart';
import '../reader/table_view.dart';

/// المحرر: وورد، إكسل، CSV، نص. حفظ نسخة، تراجع، إعادة، نسخ ولصق.
class EditorScreen extends StatelessWidget {
  const EditorScreen({super.key});

  Future<void> _open(BuildContext context) async {
    final f = await pickStoredFiles(context,
        kinds: {FileKind.word, FileKind.excel, FileKind.csv, FileKind.text}, multiple: false, title: 'اختر ملفاً للتعديل');
    if (f.isEmpty || !context.mounted) return;
    openInEditor(context, f.first);
  }

  static void openInEditor(BuildContext context, StoredFile file) {
    final Widget page = switch (file.kind) {
      FileKind.word => WordEditorScreen(bytes: File(file.path).readAsBytesSync(), name: file.name),
      FileKind.excel => ExcelEditorScreen(bytes: ensureXlsx(File(file.path).readAsBytesSync()), name: file.name),
      FileKind.csv => _TableEditor(file: file),
      _ => _TextEditor(file: file),
    };
    Navigator.push(context, MaterialPageRoute(builder: (_) => page));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('المحرر')),
        body: StartPanel(
          icon: Icons.edit_note_rounded,
          title: 'عدّل ملفاتك',
          text: 'وورد وإكسل وCSV والنصوص. يُحفظ التعديل في نسخة جديدة ويبقى الأصل كما هو.',
          action: 'اختر ملفاً',
          onAction: () => _open(context),
          kinds: const {FileKind.word, FileKind.excel, FileKind.csv, FileKind.text},
          onFile: (f) => openInEditor(context, f),
          points: const [
            (Icons.undo_rounded, 'تراجع وإعادة'),
            (Icons.format_paint_rounded, 'خطوط وألوان وحدود'),
            (Icons.table_chart_rounded, 'جداول ورسم وصور'),
            (Icons.find_replace_rounded, 'بحث واستبدال'),
          ],
        ),
      );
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
    final ext = outputExtension(t, out);
    await deliverOutputs(context, [('${baseName(widget.file.name)} (معدّل).$ext', out)], title: 'حُفظت النسخة ✅');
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
        const Padding(padding: EdgeInsets.all(4), child: Text('اضغط على أي خلية لتعديلها')),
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
              title: 'حُفظت النسخة ✅',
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
