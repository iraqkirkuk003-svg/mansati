import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../word_editor/word_editor_screen.dart' show WordEditorScreen, openWordEditor;
import '../excel_editor/excel_editor_screen.dart' show ExcelEditorScreen, openExcelEditor;
import '../pptx_editor/pptx_editor_screen.dart' show openPptxEditor;
import '../../core/excel/excel_ops.dart' show ensureXlsx;

import '../../core/checker/checker.dart' show CellEdit;
import '../../core/errors.dart';
import '../../core/file_kind.dart';
import '../../core/file_store.dart';
import '../../core/ooxml/package.dart' show startsRtl;
import '../../core/ooxml/spreadsheet.dart' show isLegacyXls;
import '../../core/tables/table_source.dart';
import '../../core/tables/table_writer.dart';
import '../../core/text_decode.dart';
import '../common/output.dart';
import '../common/pick.dart';
import '../common/recent_files.dart';
import '../reader/table_view.dart';
import '../common/ui.dart' show OnBar;

/// المحرر: وورد، إكسل، CSV، نص. حفظ نسخة، تراجع، إعادة، نسخ ولصق.
class EditorScreen extends StatelessWidget {
  const EditorScreen({super.key});

  Future<void> _open(BuildContext context) async {
    final f = await pickStoredFiles(context,
        kinds: {FileKind.word, FileKind.excel, FileKind.powerpoint, FileKind.csv, FileKind.text}, multiple: false, title: 'اختر ملفاً للتعديل');
    if (f.isEmpty || !context.mounted) return;
    openInEditor(context, f.first);
  }

  /// القراءة (وتحويل إكسل القديم) بخيط منفصل مع نافذة انتظار، والملف التالف أو المحذوف يطلع برسالة واضحة.
  static Future<void> openInEditor(BuildContext context, StoredFile file) async {
    if (file.kind == FileKind.powerpoint) return openPptxEditor(context, file: file);
    Uint8List? bytes;
    if (file.kind == FileKind.word || file.kind == FileKind.excel) {
      bytes = await runWithProgress(context, 'جارٍ فتح الملف...', () async {
        final b = await File(file.path).readAsBytes();
        return file.kind == FileKind.excel && isLegacyXls(b) ? compute(ensureXlsx, b) : b;
      });
      if (bytes == null || !context.mounted) return;
    }
    final Widget page = switch (file.kind) {
      FileKind.word => WordEditorScreen(bytes: bytes!, name: file.name),
      FileKind.excel => ExcelEditorScreen(bytes: bytes!, name: file.name),
      FileKind.csv => _TableEditor(file: file),
      _ => _TextEditor(file: file),
    };
    await Navigator.push(context, MaterialPageRoute(builder: (_) => page));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('المحرر')),
        body: StartPanel(
          icon: Icons.edit_note_rounded,
          title: 'عدّل ملفاتك',
          text: 'وورد وإكسل وبوربوينت بتبويباتها وأوامرها، وCSV والنصوص. يبقى ملفك الأصلي كما هو.',
          action: 'افتح ملفاً',
          more: [
            Wrap(alignment: WrapAlignment.center, spacing: 8, runSpacing: 8, children: [
              for (final (key, kind, label, open) in <(String, FileKind, String, Future<void> Function(BuildContext))>[
                ('new_word', FileKind.word, 'وورد جديد', openWordEditor),
                ('new_excel', FileKind.excel, 'إكسل جديد', openExcelEditor),
                ('new_pptx', FileKind.powerpoint, 'بوربوينت جديد', openPptxEditor),
              ])
                OutlinedButton.icon(key: Key(key), icon: Icon(kind.icon, size: 20, color: kind.color), label: Text(label), onPressed: () => open(context)),
            ]),
          ],
          onAction: () => _open(context),
          kinds: const {FileKind.word, FileKind.excel, FileKind.powerpoint, FileKind.csv, FileKind.text},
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
      OnBar(child: IconButton(tooltip: 'تراجع', icon: const Icon(Icons.undo_rounded), onPressed: h.canUndo ? undo : null)),
      OnBar(child: IconButton(tooltip: 'إعادة', icon: const Icon(Icons.redo_rounded), onPressed: h.canRedo ? redo : null)),
      OnBar(child: IconButton(tooltip: 'حفظ نسخة', icon: const Icon(Icons.save_rounded), onPressed: save)),
    ];

/// يسأل قبل الخروج إذا في الشاشة تعديل لم يُحفظ.
class _LeaveGuard extends StatelessWidget {
  const _LeaveGuard({required this.dirty, required this.child});
  final bool dirty;
  final Widget child;

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !dirty,
        onPopInvokedWithResult: (didPop, _) async {
          if (didPop) return;
          final leave = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('تغييرات غير محفوظة'),
              content: const Text('هل تريد الخروج بدون حفظ؟'),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('البقاء')),
                FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('خروج بدون حفظ')),
              ],
            ),
          );
          if (leave == true && context.mounted) Navigator.pop(context);
        },
        child: child,
      );
}

Widget _loadError(String name, Object e) => Scaffold(
      appBar: AppBar(title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis)),
      body: Center(child: Padding(padding: const EdgeInsets.all(24), child: Text('تعذّر فتح الملف:\n${friendlyError(e)}', textAlign: TextAlign.center))),
    );

Future<String?> _editText(BuildContext context, String title, String initial) async {
  final c = TextEditingController(text: initial);
  final v = await showDialog<String>(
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
  disposeSoon(c);
  return v;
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
  Object? _error;

  /// يوجد تعديل بعد آخر حفظ.
  bool _dirty = false;

  @override
  void initState() {
    super.initState();
    () async {
      try {
        final t = await compute(_loadIso, (widget.file.name, await File(widget.file.path).readAsBytes()));
        if (t.sheets.isEmpty) throw const FormatException('الملف فارغ ولا يحتوي على جدول');
        if (mounted) setState(() => _t = t);
      } catch (e) {
        if (mounted) setState(() => _error = e);
      }
    }();
  }

  Future<void> _save() async {
    final t = _t!;
    final edits = [
      for (final e in _changes.entries) CellEdit(sheetIndex: e.key.$1, row: e.key.$2, col: e.key.$3, value: e.value),
    ];
    try {
      final out = applyEdits(t, edits, highlight: false);
      final ext = outputExtension(t, out);
      // محفوظ من هنا: ما يُكتب أثناء نافذة الحفظ يُحسب تعديلاً جديداً
      _dirty = false;
      await deliverOutputs(context, [('${editedName(widget.file.name)}.$ext', out)], title: 'حُفظت النسخة ✅');
      if (mounted) setState(() {});
    } catch (e) {
      _dirty = true;
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذّر الحفظ: ${friendlyError(e)}')));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) return _loadError(widget.file.name, _error!);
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
    void step(void Function(Map<(int, int, int), String>) f) => setState(() {
          f(_changes);
          _dirty = _changes.isNotEmpty;
        });
    return _LeaveGuard(dirty: _dirty, child: Scaffold(
      appBar: AppBar(
        title: Text(widget.file.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: _historyActions(_h, () => step(_h.undo), () => step(_h.redo), _changes.isEmpty ? null : _save),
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
            key: ValueKey(_sheet), // يبقى المكان والبحث كما هما بعد كل تعديل
            rows: rows,
            edited: marks,
            onEdit: (r, c) async {
              final v = await _editText(context, 'تعديل الخلية', rows[r][c]);
              if (v != null && v != rows[r][c] && mounted) step((m) => _h.record(m, (s.index, r, c), v));
            },
          ),
        ),
      ]),
    ));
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
  Object? _error;

  /// آخر نص محفوظ: الاختلاف عنه = تعديل لم يُحفظ (والتراجع إليه يلغي السؤال).
  String _saved = '';
  bool _dirty = false;

  void _check() {
    final d = _loaded && _text.text != _saved;
    if (d != _dirty) setState(() => _dirty = d);
  }

  @override
  void dispose() {
    _c.dispose();
    _text.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final now = _text.text;
    _saved = now;
    _check();
    await deliverOutputs(
      context,
      [('${editedName(widget.file.name)}.txt', Uint8List.fromList(utf8.encode(now)))],
      title: 'حُفظت النسخة ✅',
    );
  }

  @override
  void initState() {
    super.initState();
    () async {
      try {
        final s = decodeText(await File(widget.file.path).readAsBytes());
        if (!mounted) return;
        _text.text = _saved = s;
        _text.addListener(_check);
        setState(() => _loaded = true);
      } catch (e) {
        if (mounted) setState(() => _error = e);
      }
    }();
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) return _loadError(widget.file.name, _error!);
    return _LeaveGuard(dirty: _dirty, child: Scaffold(
      appBar: AppBar(
        title: Text(widget.file.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          ValueListenableBuilder<UndoHistoryValue>(
            valueListenable: _c,
            builder: (context, v, _) => Row(children: [
              OnBar(child: IconButton(tooltip: 'تراجع', icon: const Icon(Icons.undo_rounded), onPressed: v.canUndo ? _c.undo : null)),
              OnBar(child: IconButton(tooltip: 'إعادة', icon: const Icon(Icons.redo_rounded), onPressed: v.canRedo ? _c.redo : null)),
            ]),
          ),
          OnBar(child: IconButton(
            tooltip: 'حفظ نسخة',
            icon: const Icon(Icons.save_rounded),
            onPressed: _loaded ? _save : null,
          )),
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
    ));
  }
}
