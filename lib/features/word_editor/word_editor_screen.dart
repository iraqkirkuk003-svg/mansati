import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/archive/archive_text.dart' show showNumber;
import '../../core/errors.dart';
import '../../core/file_kind.dart';
import '../../core/file_store.dart';
import '../../core/word/docx_model.dart';
import '../../core/word/docx_pkg.dart' show isRtlText;
import '../../core/word/word_compose.dart' show WDocSpec, WPara, buildComposedDocx;
import '../common/output.dart';
import '../common/pick.dart';
import 'drawing_screen.dart';
import 'rich_para_controller.dart';

/// أنواع الخطوط المعروضة (يُكتب الاسم في الملف كما هو).
const editorFonts = ['Arial', 'Times New Roman', 'Calibri', 'Simplified Arabic', 'Traditional Arabic', 'Sakkal Majalla', 'Tahoma', 'Noto Naskh Arabic', 'Amiri', 'Courier New'];
const editorSizes = [8.0, 9, 10, 11, 12, 14, 16, 18, 20, 24, 28, 32, 36, 48, 72];

/// لوحة الألوان (مثل وورد).
const paletteHex = [
  '000000', '404040', '808080', 'BFBFBF', 'FFFFFF', 'C00000', 'FF0000', 'FFC000', 'FFFF00', '92D050', //
  '00B050', '00B0F0', '0070C0', '002060', '7030A0', 'F4B183', 'FFE699', 'C5E0B4', 'BDD7EE', 'D9D2E9', //
];

const twPerCm = 567.0;

/// فتح محرر وورد لملف مخزّن، أو مستند جديد فارغ.
Future<void> openWordEditor(BuildContext context, {StoredFile? file}) async {
  final Uint8List bytes;
  final String name;
  if (file == null) {
    bytes = buildComposedDocx(const WDocSpec(blocks: [WPara('')]));
    name = 'مستند جديد.docx';
  } else {
    bytes = await File(file.path).readAsBytes();
    name = file.name;
  }
  if (!context.mounted) return;
  await Navigator.push(context, MaterialPageRoute(builder: (_) => WordEditorScreen(bytes: bytes, name: name)));
}

/// موقع المؤشر: الكتلة، والخلية (للجداول، بالترتيب)، والفقرة داخل الخلية.
class EdPos {
  const EdPos(this.block, {this.cell = -1, this.para = 0});
  final int block, cell, para;
}

class WordEditorScreen extends StatefulWidget {
  const WordEditorScreen({super.key, required this.bytes, required this.name});
  final Uint8List bytes;
  final String name;

  @override
  State<WordEditorScreen> createState() => WordEditorScreenState();
}

class WordEditorScreenState extends State<WordEditorScreen> {
  WordDoc? doc;
  String? _err;
  List<EBlock> get blocks => doc!.blocks;

  final _ctrls = LinkedHashMap<EPara, RichParaController>.identity();
  final _focus = LinkedHashMap<EPara, FocusNode>.identity();
  final _keys = LinkedHashMap<EBlock, GlobalKey>.identity();
  final _scroll = ScrollController();
  EdPos _pos = const EdPos(0);
  bool _ruler = true;
  bool _search = false;
  bool _changed = false;

  // التراجع: نسخ كاملة من الكتل
  final _undo = <(List<EBlock>, PageBorder?)>[];
  final _redo = <(List<EBlock>, PageBorder?)>[];
  Timer? _typingSnap;
  bool _typingOpen = false;

  final _find = TextEditingController();
  final _repl = TextEditingController();
  List<(int, int, int, int)> _hits = const [];
  int _hit = -1;

  @override
  void initState() {
    super.initState();
    try {
      doc = WordDoc.parse(widget.bytes);
    } catch (e) {
      _err = friendlyError(e);
    }
  }

  @override
  void dispose() {
    _typingSnap?.cancel();
    for (final c in _ctrls.values) {
      c.dispose();
    }
    for (final f in _focus.values) {
      f.dispose();
    }
    _scroll.dispose();
    _find.dispose();
    _repl.dispose();
    super.dispose();
  }

  // ---------------- التراجع ----------------

  (List<EBlock>, PageBorder?) _state() => ([for (final b in blocks) b.copy()], doc!.pageBorder);

  void snapshot() {
    _typingSnap?.cancel();
    _typingOpen = false;
    _undo.add(_state());
    if (_undo.length > 80) _undo.removeAt(0);
    _redo.clear();
    _changed = true;
  }

  void _typingSnapshot() {
    if (!_typingOpen) {
      snapshot();
      _typingOpen = true;
    }
    _typingSnap?.cancel();
    _typingSnap = Timer(const Duration(milliseconds: 900), () => _typingOpen = false);
  }

  void _restore((List<EBlock>, PageBorder?) s) {
    for (final c in _ctrls.values) {
      c.dispose();
    }
    _ctrls.clear();
    for (final f in _focus.values) {
      f.dispose();
    }
    _focus.clear();
    _keys.clear();
    setState(() {
      doc!.blocks = s.$1;
      doc!.pageBorder = s.$2;
      doc!.pageBorderChanged = true;
      _pos = EdPos(_pos.block.clamp(0, blocks.length - 1));
    });
  }

  void undo() {
    if (_undo.isEmpty) return;
    _redo.add(_state());
    _restore(_undo.removeLast());
  }

  void redo() {
    if (_redo.isEmpty) return;
    _undo.add(_state());
    _restore(_redo.removeLast());
  }

  // ---------------- الفقرة الحالية ----------------

  EPara? paraAt(EdPos p) {
    if (p.block < 0 || p.block >= blocks.length) return null;
    final b = blocks[p.block];
    return switch (b) {
      EPara() => b,
      ETextBox() => b.para,
      ETable() => () {
          final cells = [for (final r in b.rows) ...r];
          if (p.cell < 0 || p.cell >= cells.length) return null;
          final ps = cells[p.cell].paras;
          return p.para < ps.length ? ps[p.para] : null;
        }(),
      _ => null,
    };
  }

  EPara? get current => paraAt(_pos);
  RichParaController? get currentCtrl => current == null ? null : _ctrls[current!];

  RichParaController ctrl(EPara p) => _ctrls[p] ??= RichParaController(p, onEnter: _onEnter, onJoinPrev: _onJoinPrev, onEdited: _onEdited, onSelect: (_) {
        if (mounted) setState(() {});
      });
  FocusNode node(EPara p) => _focus[p] ??= FocusNode();

  EdPos? _posOf(EPara p) {
    for (var i = 0; i < blocks.length; i++) {
      final b = blocks[i];
      if (b is EPara && identical(b, p)) return EdPos(i);
      if (b is ETextBox && identical(b.para, p)) return EdPos(i);
      if (b is ETable) {
        var k = 0;
        for (final r in b.rows) {
          for (final c in r) {
            final j = c.paras.indexWhere((x) => identical(x, p));
            if (j >= 0) return EdPos(i, cell: k, para: j);
            k++;
          }
        }
      }
    }
    return null;
  }

  void _markContainer(EdPos p) {
    if (p.block < blocks.length) blocks[p.block].dirty = true;
  }

  void _onEdited(RichParaController c) {
    final p = _posOf(c.para);
    if (p != null) _markContainer(p);
    _typingSnapshot();
    setState(() {});
  }

  void _focusPara(EPara p, int offset) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final c = ctrl(p);
      c.selection = TextSelection.collapsed(offset: (offset + 1).clamp(1, c.text.length));
      node(p).requestFocus();
      final pos = _posOf(p);
      if (pos != null) setState(() => _pos = pos);
    });
  }

  void _onEnter(RichParaController c, int offset) {
    final pos = _posOf(c.para);
    if (pos == null) return;
    snapshot();
    final (a, b) = splitPara(c.para, offset);
    c.para.segs = a.segs;
    c.para.dirty = true;
    c.sync(sel: const TextSelection.collapsed(offset: 1));
    final blk = blocks[pos.block];
    setState(() {
      if (blk is ETable) {
        final cell = [for (final r in blk.rows) ...r][pos.cell];
        cell.paras.insert(pos.para + 1, b);
        blk.dirty = true;
      } else if (blk is ETextBox) {
        // مربع النص فقرة واحدة: السطر الجديد داخل نفس الفقرة
        c.para.segs = mergeSegs([...c.para.segs, RSeg('\u2028', styleAt(c.para, offset)), ...b.segs]);
        c.sync();
        blk.dirty = true;
        return;
      } else {
        blocks.insert(pos.block + 1, b);
      }
    });
    if (blk is! ETextBox) _focusPara(b, 0);
  }

  void _onJoinPrev(RichParaController c) {
    final pos = _posOf(c.para);
    if (pos == null) return;
    final blk = blocks[pos.block];
    if (blk is ETable) {
      if (pos.para == 0) return;
      final cell = [for (final r in blk.rows) ...r][pos.cell];
      final prev = cell.paras[pos.para - 1];
      snapshot();
      final at = prev.text.length;
      final j = joinParas(prev, c.para);
      prev.segs = j.segs;
      prev.dirty = true;
      setState(() {
        cell.paras.removeAt(pos.para);
        blk.dirty = true;
      });
      ctrl(prev).sync();
      _focusPara(prev, at);
      return;
    }
    if (blk is! EPara || pos.block == 0) return;
    final prevB = blocks[pos.block - 1];
    if (prevB is EPara) {
      snapshot();
      final at = prevB.text.length;
      final j = joinParas(prevB, c.para);
      prevB.segs = j.segs;
      prevB.dirty = true;
      setState(() => blocks.removeAt(pos.block));
      ctrl(prevB).sync();
      _focusPara(prevB, at);
    } else if (c.para.text.isEmpty) {
      snapshot();
      setState(() {
        blocks.removeAt(pos.block);
        _pos = EdPos(pos.block - 1);
      });
    }
  }

  // ---------------- التنسيق ----------------

  /// يطبق [f] على التحديد، أو على الكتابة القادمة إذا لا تحديد.
  void styleSel(RStyle Function(RStyle) f) {
    final p = current, c = currentCtrl;
    if (p == null || c == null) return;
    final (a, b) = c.range;
    if (a == b) {
      c.typing = f(c.typing ?? styleAt(p, a));
      setState(() {});
      return;
    }
    snapshot();
    final sel = c.selection;
    styleRange(p, a, b, f);
    _markContainer(_pos);
    c.sync(sel: sel);
    setState(() {});
  }

  RStyle get curStyle {
    final p = current, c = currentCtrl;
    if (p == null || c == null) return const RStyle();
    final (a, b) = c.range;
    if (a == b) return c.typing ?? styleAt(p, a);
    return styleAt(p, a + 1);
  }

  void paraStyle(PStyle Function(PStyle) f) {
    final p = current;
    if (p == null) return;
    snapshot();
    setState(() {
      p.p = f(p.p);
      p.dirty = true;
      _markContainer(_pos);
    });
  }

  Future<String?> pickColor(String title, {bool allowNone = true}) => showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: SizedBox(
            width: 300,
            child: Wrap(spacing: 8, runSpacing: 8, children: [
              for (final h in paletteHex)
                InkWell(
                  key: Key('color_$h'),
                  onTap: () => Navigator.pop(ctx, h),
                  child: Container(width: 34, height: 34, decoration: BoxDecoration(color: hexColor(h), border: Border.all(color: Colors.black26), borderRadius: BorderRadius.circular(4))),
                ),
            ]),
          ),
          actions: [
            if (allowNone) TextButton(key: const Key('color_none'), onPressed: () => Navigator.pop(ctx, ''), child: const Text('بدون / تلقائي')),
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
          ],
        ),
      );

  // ---------------- الإدراج ----------------

  int get _insertAt => (_pos.block + 1).clamp(0, blocks.length);

  void insertBlock(EBlock b) {
    snapshot();
    setState(() {
      final at = _insertAt;
      blocks.insert(at, b);
      // فقرة فارغة بعد الكائن حتى يكمل الكتابة
      if (b is! EPara && (at + 1 >= blocks.length || blocks[at + 1] is! EPara)) blocks.insert(at + 1, EPara.empty(p: PStyle(rtl: doc!.rtlDefault)));
      _pos = EdPos(at);
    });
    if (b is EPara) _focusPara(b, 0);
    if (b is ETextBox) _focusPara(b.para, 0);
  }

  Future<void> insertTable() async {
    var rows = 3, cols = 3;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: const Text('إدراج جدول'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            for (final (label, get, put) in [('الصفوف', () => rows, (int v) => rows = v), ('الأعمدة', () => cols, (int v) => cols = v)])
              Row(children: [
                Expanded(child: Text(label)),
                IconButton(onPressed: get() > 1 ? () => set(() => put(get() - 1)) : null, icon: const Icon(Icons.remove_rounded)),
                Text(showNumber('${get()}'), key: Key('tbl_$label')),
                IconButton(key: Key('tbl_${label}_add'), onPressed: get() < 30 ? () => set(() => put(get() + 1)) : null, icon: const Icon(Icons.add_rounded)),
              ]),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            FilledButton(key: const Key('tbl_ok'), onPressed: () => Navigator.pop(ctx, true), child: const Text('إدراج')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final rtl = doc!.rtlDefault;
    insertBlock(ETable([
      for (var r = 0; r < rows; r++) [for (var c = 0; c < cols; c++) ECell([EPara.empty(p: PStyle(rtl: rtl), st: RStyle(bold: r == 0))], shade: r == 0 ? 'D9E2F3' : null)],
    ], rtl: rtl)
      ..dirty = true);
  }

  void insertTextBox() => insertBlock(ETextBox(EPara.empty(p: PStyle(rtl: doc!.rtlDefault, align: PAlign.center)))..dirty = true);

  Future<void> insertDrawing({EImage? edit}) async {
    final r = await Navigator.push<DrawingResult>(context, MaterialPageRoute(builder: (_) => DrawingScreen(initial: edit?.strokes as List<InkStroke>?)));
    if (r == null || !mounted) return;
    if (edit != null) {
      snapshot();
      setState(() => blocks[_pos.block] = EImage(r.png, widthCm: edit.widthCm, align: edit.align, strokes: r.strokes));
      return;
    }
    insertBlock(EImage(r.png, widthCm: 8, strokes: r.strokes));
  }

  Future<void> insertPicture() async {
    try {
      final x = await ImagePicker().pickImage(source: ImageSource.gallery);
      if (x == null || !mounted) return;
      insertBlock(EImage(await x.readAsBytes(), widthCm: 12));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذّر إدراج الصورة: ${friendlyError(e)}')));
    }
  }

  void insertPageBreak() {
    final br = EPara([RSeg(objChar, const RStyle(), obj: WordDoc.parseEl('<w:r><w:br w:type="page"/></w:r>'))], const PStyle())..dirty = true;
    insertBlock(br);
  }

  void deleteCurrentBlock() {
    if (blocks.length <= 1) return;
    snapshot();
    setState(() {
      blocks.removeAt(_pos.block);
      _pos = EdPos((_pos.block - 1).clamp(0, blocks.length - 1));
    });
  }

  // ---------------- الجداول ----------------

  (ETable, int, int)? get _cell {
    final b = _pos.block < blocks.length ? blocks[_pos.block] : null;
    if (b is! ETable || _pos.cell < 0) return null;
    var k = 0;
    for (var r = 0; r < b.rows.length; r++) {
      for (var c = 0; c < b.rows[r].length; c++) {
        if (k++ == _pos.cell) return (b, r, c);
      }
    }
    return null;
  }

  void tableOp(void Function(ETable t, int r, int c) f) {
    final x = _cell;
    if (x == null) return;
    snapshot();
    setState(() {
      f(x.$1, x.$2, x.$3);
      final cols = x.$1.cols;
      for (final row in x.$1.rows) {
        while (row.length < cols) {
          row.add(ECell([EPara.empty(p: PStyle(rtl: x.$1.rtl))]));
        }
      }
      x.$1.dirty = true;
      _pos = EdPos(_pos.block, cell: 0);
    });
  }

  ECell _newCell(ETable t) => ECell([EPara.empty(p: PStyle(rtl: t.rtl))]);

  void addRow(bool below) => tableOp((t, r, c) => t.rows.insert(below ? r + 1 : r, [for (var i = 0; i < t.cols; i++) _newCell(t)]));
  void addCol(bool after) => tableOp((t, r, c) {
        for (final row in t.rows) {
          row.insert((after ? c + 1 : c).clamp(0, row.length), _newCell(t));
        }
      });
  void delRow() => tableOp((t, r, c) {
        if (t.rows.length > 1) t.rows.removeAt(r);
      });
  void delCol() => tableOp((t, r, c) {
        if (t.cols <= 1) return;
        for (final row in t.rows) {
          if (c < row.length) row.removeAt(c);
        }
      });

  Future<void> shadeCell() async {
    final x = _cell;
    if (x == null) return;
    final h = await pickColor('تظليل الخلية');
    if (h == null) return;
    snapshot();
    setState(() {
      x.$1.rows[x.$2][x.$3].shade = h.isEmpty ? null : h;
      x.$1.dirty = true;
    });
  }

  // ---------------- الحفظ ----------------

  Uint8List buildBytes() {
    for (final b in blocks) {
      if (b is ETable && tableParas(b).any((p) => p.dirty)) b.dirty = true;
      if (b is ETextBox && b.para.dirty) b.dirty = true;
    }
    return doc!.save();
  }

  Future<void> save() async {
    final Uint8List bytes;
    try {
      bytes = buildBytes();
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذّر الحفظ: ${friendlyError(e)}')));
      return;
    }
    final base = baseName(widget.name);
    await deliverOutputs(context, [('$base (معدّل).docx', bytes)], op: 'تحرير مستند وورد', changes: ['${showNumber('${blocks.length}')} عنصر']);
    _changed = false;
  }

  Future<void> pageBorders() async {
    final cur = doc!.pageBorder;
    var style = cur?.style ?? 'single';
    var width = cur?.widthPt ?? 1.5;
    var color = cur?.color ?? '000000';
    var on = cur != null;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: const Text('حدود الصفحة'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SwitchListTile(key: const Key('border_on'), contentPadding: EdgeInsets.zero, value: on, title: const Text('إطار حول كل صفحة'), onChanged: (v) => set(() => on = v)),
              if (on) ...[
                Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final (v, l) in const [('single', 'خط'), ('double', 'مزدوج'), ('dashed', 'متقطع'), ('dotted', 'منقّط'), ('thick', 'سميك'), ('thinThickSmallGap', 'مزخرف')])
                    ChoiceChip(key: Key('border_$v'), label: Text(l), selected: style == v, onSelected: (_) => set(() => style = v)),
                ]),
                const SizedBox(height: 8),
                Text('السُمك: ${width.toStringAsFixed(1)} نقطة'),
                Slider(value: width, min: 0.5, max: 6, divisions: 11, onChanged: (v) => set(() => width = v)),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final h in const ['000000', '1F3864', 'C00000', '00B050', '0070C0', 'FFC000', '7030A0', '808080'])
                    InkWell(
                      onTap: () => set(() => color = h),
                      child: Container(width: 30, height: 30, decoration: BoxDecoration(color: hexColor(h), shape: BoxShape.circle, border: Border.all(width: color == h ? 3 : 1, color: color == h ? Theme.of(ctx).colorScheme.primary : Colors.black26))),
                    ),
                ]),
              ],
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            FilledButton(key: const Key('border_ok'), onPressed: () => Navigator.pop(ctx, true), child: const Text('تطبيق')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    snapshot();
    setState(() {
      doc!.pageBorder = on ? PageBorder(style: style, widthPt: width, color: color) : null;
      doc!.pageBorderChanged = true;
    });
  }

  // ---------------- البحث ----------------

  void runFind() {
    setState(() {
      _hits = findInDoc(blocks, _find.text);
      _hit = _hits.isEmpty ? -1 : 0;
    });
    _goHit();
  }

  void nextHit(int d) {
    if (_hits.isEmpty) return;
    setState(() => _hit = (_hit + d) % _hits.length);
    _goHit();
  }

  void _goHit() {
    if (_hit < 0 || _hit >= _hits.length) return;
    final (bi, sub, a, b) = _hits[_hit];
    final blk = blocks[bi];
    final EPara? p = switch (blk) {
      EPara() => blk,
      ETextBox() => blk.para,
      ETable() => sub >= 0 && sub < tableParas(blk).length ? tableParas(blk)[sub] : null,
      _ => null,
    };
    if (p == null) return;
    _scrollTo(bi);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final c = ctrl(p);
      node(p).requestFocus();
      c.selectRange(a, b);
      final pos = _posOf(p);
      if (pos != null) setState(() => _pos = pos);
    });
  }

  void _scrollTo(int i) {
    final k = _keys[blocks[i]];
    final ctx = k?.currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(ctx, duration: const Duration(milliseconds: 250), alignment: 0.3);
      return;
    }
    if (_scroll.hasClients) {
      final max = _scroll.position.maxScrollExtent;
      _scroll.jumpTo((max * i / blocks.length.clamp(1, 1 << 30)).clamp(0, max));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final c2 = _keys[blocks[i]]?.currentContext;
        if (c2 != null) Scrollable.ensureVisible(c2, alignment: 0.3);
      });
    }
  }

  void replaceOne() {
    if (_hit < 0 || _hit >= _hits.length) return;
    final (bi, sub, a, b) = _hits[_hit];
    final blk = blocks[bi];
    final EPara? p = switch (blk) {
      EPara() => blk,
      ETextBox() => blk.para,
      ETable() => tableParas(blk)[sub],
      _ => null,
    };
    if (p == null) return;
    snapshot();
    final t = p.text;
    final st = styleAt(p, a + 1);
    final removed = t.replaceRange(a, b, '');
    applyTextChange(p, t, removed);
    applyTextChange(p, removed, removed.replaceRange(a, a, _repl.text), typing: st);
    blk.dirty = true;
    ctrl(p).sync();
    runFind();
  }

  void replaceAll() {
    snapshot();
    final n = replaceAllInDoc(blocks, _find.text, _repl.text);
    for (final c in _ctrls.values) {
      c.sync();
    }
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('استُبدل ${showNumber('$n')} موضع')));
    runFind();
  }

  // ---------------- الواجهة ----------------

  @override
  Widget build(BuildContext context) {
    if (doc == null) {
      return Scaffold(appBar: AppBar(title: const Text('محرر وورد')), body: Center(child: Text(_err ?? 'تعذّر فتح الملف')));
    }
    return PopScope(
      canPop: !_changed,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final leave = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('تغييرات غير محفوظة'),
            content: const Text('تخرج بدون حفظ؟'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('البقاء')),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('خروج بدون حفظ')),
            ],
          ),
        );
        if (leave == true && context.mounted) {
          _changed = false;
          Navigator.pop(context);
        }
      },
      child: DefaultTabController(
        length: 5,
        child: Scaffold(
          appBar: AppBar(
            title: Text(prettyName(widget.name), maxLines: 1, overflow: TextOverflow.ellipsis),
            actions: [
              IconButton(key: const Key('wed_undo'), tooltip: 'تراجع', onPressed: _undo.isEmpty ? null : undo, icon: const Icon(Icons.undo_rounded)),
              IconButton(key: const Key('wed_redo'), tooltip: 'إعادة', onPressed: _redo.isEmpty ? null : redo, icon: const Icon(Icons.redo_rounded)),
              IconButton(key: const Key('wed_search'), tooltip: 'بحث واستبدال', onPressed: () => setState(() => _search = !_search), icon: const Icon(Icons.search_rounded)),
              IconButton(key: const Key('wed_save'), tooltip: 'حفظ', onPressed: save, icon: const Icon(Icons.save_rounded)),
            ],
            bottom: const TabBar(isScrollable: true, tabs: [Tab(text: 'الرئيسية'), Tab(text: 'الفقرة'), Tab(text: 'إدراج'), Tab(text: 'التصميم'), Tab(text: 'التحديد')]),
          ),
          body: Column(children: [
            // الضغط على الأدوات لا يُخرج المؤشر من الفقرة (حتى يبقى التحديد)
            TextFieldTapRegion(child: SizedBox(height: 52, child: TabBarView(physics: const NeverScrollableScrollPhysics(), children: [_homeBar(), _paraBar(), _insertBar(), _designBar(), _selBar()]))),
            const Divider(height: 1),
            if (_search) _searchBar(),
            if (_ruler) _rulerBar(),
            Expanded(child: _page()),
          ]),
        ),
      ),
    );
  }

  Widget _bar(List<Widget> items) => ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        children: [for (final w in items) Center(child: w)],
      );

  Widget _toggle(String key, IconData icon, String tip, bool on, VoidCallback f) => IconButton(
        key: Key(key),
        tooltip: tip,
        isSelected: on,
        style: IconButton.styleFrom(backgroundColor: on ? Theme.of(context).colorScheme.primaryContainer : null),
        onPressed: f,
        icon: Icon(icon),
      );

  Widget _homeBar() {
    final s = curStyle;
    final p = current;
    return _bar([
      PopupMenuButton<String>(
        key: const Key('wed_style'),
        tooltip: 'الأنماط',
        onSelected: (id) => paraStyle((x) => x.copyWith(styleId: id.isEmpty ? null : id, clearStyle: id.isEmpty)),
        itemBuilder: (_) => [for (final st in builtinStyles) PopupMenuItem(value: st.$1 ?? '', child: Text(st.$2, style: TextStyle(fontWeight: st.$4 ? FontWeight.w700 : null, fontSize: 12 + (st.$3 - 12) / 2)))],
        child: Chip(label: Text(builtinStyles.where((x) => x.$1 == p?.p.styleId).firstOrNull?.$2 ?? (p?.p.styleId ?? 'عادي'))),
      ),
      PopupMenuButton<String>(
        key: const Key('wed_font'),
        tooltip: 'نوع الخط',
        onSelected: (f) => styleSel((x) => x.copyWith(font: f)),
        itemBuilder: (_) => [for (final f in editorFonts) PopupMenuItem(value: f, child: Text(f, style: TextStyle(fontFamily: f)))],
        child: Chip(label: Text(s.font ?? 'الخط')),
      ),
      PopupMenuButton<double>(
        key: const Key('wed_size'),
        tooltip: 'حجم الخط',
        onSelected: (v) => styleSel((x) => x.copyWith(size: v)),
        itemBuilder: (_) => [for (final v in editorSizes) PopupMenuItem(value: v.toDouble(), child: Text(showNumber(v.toDouble() == v.roundToDouble() ? '${v.round()}' : '$v')))],
        child: Chip(label: Text(s.size == null ? 'الحجم' : showNumber('${s.size!.toStringAsFixed(s.size! % 1 == 0 ? 0 : 1)}'))),
      ),
      _toggle('wed_bold', Icons.format_bold_rounded, 'عريض', s.bold, () => styleSel((x) => x.copyWith(bold: !s.bold))),
      _toggle('wed_italic', Icons.format_italic_rounded, 'مائل', s.italic, () => styleSel((x) => x.copyWith(italic: !s.italic))),
      _toggle('wed_underline', Icons.format_underline_rounded, 'تسطير', s.underline, () => styleSel((x) => x.copyWith(underline: !s.underline))),
      _toggle('wed_strike', Icons.format_strikethrough_rounded, 'يتوسطه خط', s.strike, () => styleSel((x) => x.copyWith(strike: !s.strike))),
      IconButton(
        key: const Key('wed_color'),
        tooltip: 'لون الكتابة',
        onPressed: () async {
          final h = await pickColor('لون الكتابة');
          if (h != null) styleSel((x) => h.isEmpty ? x.copyWith(clearColor: true) : x.copyWith(color: h));
        },
        icon: Icon(Icons.format_color_text_rounded, color: s.color == null ? null : hexColor(s.color!)),
      ),
      IconButton(
        key: const Key('wed_highlight'),
        tooltip: 'تظليل النص',
        onPressed: () async {
          final h = await pickColor('لون التظليل');
          if (h != null) styleSel((x) => h.isEmpty ? x.copyWith(clearHighlight: true) : x.copyWith(highlight: h));
        },
        icon: Icon(Icons.border_color_rounded, color: s.highlight == null ? null : hexColor(s.highlight!)),
      ),
      IconButton(
        key: const Key('wed_clear'),
        tooltip: 'مسح التنسيق',
        onPressed: () => styleSel((x) => RStyle(base: x.base)),
        icon: const Icon(Icons.format_clear_rounded),
      ),
    ]);
  }

  Widget _paraBar() {
    final p = current?.p ?? const PStyle();
    return _bar([
      for (final (a, icon, tip) in const [
        (PAlign.start, Icons.format_align_right_rounded, 'محاذاة لبداية السطر'),
        (PAlign.center, Icons.format_align_center_rounded, 'توسيط'),
        (PAlign.end, Icons.format_align_left_rounded, 'محاذاة لنهاية السطر'),
        (PAlign.justify, Icons.format_align_justify_rounded, 'ضبط'),
      ])
        _toggle('wed_align_${a.name}', icon, tip, p.align == a, () => paraStyle((x) => x.copyWith(align: a))),
      _toggle('wed_bullets', Icons.format_list_bulleted_rounded, 'تعداد نقطي', p.list == PList.bullet, () => paraStyle((x) => x.copyWith(list: x.list == PList.bullet ? PList.none : PList.bullet))),
      _toggle('wed_numbers', Icons.format_list_numbered_rtl_rounded, 'ترقيم', p.list == PList.number, () => paraStyle((x) => x.copyWith(list: x.list == PList.number ? PList.none : PList.number))),
      IconButton(key: const Key('wed_indent_more'), tooltip: 'زيادة المسافة البادئة', onPressed: () => paraStyle((x) => x.copyWith(indStart: x.indStart + 567)), icon: const Icon(Icons.format_indent_increase_rounded)),
      IconButton(key: const Key('wed_indent_less'), tooltip: 'إنقاص المسافة البادئة', onPressed: () => paraStyle((x) => x.copyWith(indStart: (x.indStart - 567).clamp(0, 20000))), icon: const Icon(Icons.format_indent_decrease_rounded)),
      PopupMenuButton<double>(
        key: const Key('wed_line'),
        tooltip: 'تباعد الأسطر',
        onSelected: (v) => paraStyle((x) => x.copyWith(line: v)),
        itemBuilder: (_) => [for (final v in const [1.0, 1.15, 1.5, 2.0, 2.5, 3.0]) PopupMenuItem(value: v, child: Text(showNumber('$v')))],
        child: const Chip(avatar: Icon(Icons.format_line_spacing_rounded, size: 18), label: Text('الأسطر')),
      ),
      PopupMenuButton<(double, double)>(
        key: const Key('wed_spacing'),
        tooltip: 'المسافة قبل الفقرة وبعدها',
        onSelected: (v) => paraStyle((x) => x.copyWith(before: v.$1, after: v.$2)),
        itemBuilder: (_) => [
          for (final v in const [(0.0, 0.0), (0.0, 6.0), (6.0, 6.0), (0.0, 12.0), (12.0, 12.0)]) PopupMenuItem(value: v, child: Text('قبل ${showNumber('${v.$1.round()}')} — بعد ${showNumber('${v.$2.round()}')}')),
        ],
        child: const Chip(avatar: Icon(Icons.height_rounded, size: 18), label: Text('المسافات')),
      ),
      _toggle('wed_rtl', Icons.format_textdirection_r_to_l_rounded, 'من اليمين لليسار', (p.rtl ?? isRtlText(current?.text ?? '')), () => paraStyle((x) => x.copyWith(rtl: true))),
      _toggle('wed_ltr', Icons.format_textdirection_l_to_r_rounded, 'من اليسار لليمين', p.rtl == false, () => paraStyle((x) => x.copyWith(rtl: false))),
    ]);
  }

  Widget _insertBar() => _bar([
        TextButton.icon(key: const Key('wed_ins_table'), onPressed: insertTable, icon: const Icon(Icons.table_chart_rounded), label: const Text('جدول')),
        TextButton.icon(key: const Key('wed_ins_textbox'), onPressed: insertTextBox, icon: const Icon(Icons.crop_square_rounded), label: const Text('مربع نص')),
        TextButton.icon(key: const Key('wed_ins_draw'), onPressed: insertDrawing, icon: const Icon(Icons.draw_rounded), label: const Text('رسم')),
        TextButton.icon(key: const Key('wed_ins_picture'), onPressed: insertPicture, icon: const Icon(Icons.image_rounded), label: const Text('صورة')),
        TextButton.icon(key: const Key('wed_ins_para'), onPressed: () => insertBlock(EPara.empty(p: PStyle(rtl: doc!.rtlDefault))), icon: const Icon(Icons.short_text_rounded), label: const Text('فقرة')),
        TextButton.icon(key: const Key('wed_ins_break'), onPressed: insertPageBreak, icon: const Icon(Icons.insert_page_break_rounded), label: const Text('صفحة جديدة')),
      ]);

  Widget _designBar() => _bar([
        TextButton.icon(key: const Key('wed_borders'), onPressed: pageBorders, icon: const Icon(Icons.border_outer_rounded), label: Text(doc!.pageBorder == null ? 'حدود الصفحة' : 'حدود الصفحة ✓')),
        TextButton.icon(key: const Key('wed_ruler'), onPressed: () => setState(() => _ruler = !_ruler), icon: const Icon(Icons.straighten_rounded), label: Text(_ruler ? 'إخفاء المسطرة' : 'إظهار المسطرة')),
      ]);

  Widget _selBar() {
    final b = _pos.block < blocks.length ? blocks[_pos.block] : null;
    final items = <Widget>[];
    if (b is ETable && _cell != null) {
      items.addAll([
        IconButton(key: const Key('tbl_row_above'), tooltip: 'صف فوق', onPressed: () => addRow(false), icon: const Icon(Icons.vertical_align_top_rounded)),
        IconButton(key: const Key('tbl_row_below'), tooltip: 'صف تحت', onPressed: () => addRow(true), icon: const Icon(Icons.vertical_align_bottom_rounded)),
        IconButton(key: const Key('tbl_col_before'), tooltip: 'عمود قبل', onPressed: () => addCol(false), icon: const Icon(Icons.keyboard_double_arrow_right_rounded)),
        IconButton(key: const Key('tbl_col_after'), tooltip: 'عمود بعد', onPressed: () => addCol(true), icon: const Icon(Icons.keyboard_double_arrow_left_rounded)),
        IconButton(key: const Key('tbl_del_row'), tooltip: 'حذف الصف', onPressed: delRow, icon: const Icon(Icons.table_rows_outlined)),
        IconButton(key: const Key('tbl_del_col'), tooltip: 'حذف العمود', onPressed: delCol, icon: const Icon(Icons.view_column_outlined)),
        IconButton(key: const Key('tbl_shade'), tooltip: 'تظليل الخلية', onPressed: shadeCell, icon: const Icon(Icons.format_color_fill_rounded)),
      ]);
    } else if (b is ETextBox) {
      items.addAll([
        TextButton.icon(
          key: const Key('box_border'),
          onPressed: () async {
            final h = await pickColor('لون الإطار', allowNone: false);
            if (h == null) return;
            snapshot();
            setState(() => b
              ..border = h
              ..dirty = true);
          },
          icon: Icon(Icons.border_style_rounded, color: hexColor(b.border)),
          label: const Text('الإطار'),
        ),
        TextButton.icon(
          key: const Key('box_fill'),
          onPressed: () async {
            final h = await pickColor('لون التعبئة', allowNone: false);
            if (h == null) return;
            snapshot();
            setState(() => b
              ..fill = h
              ..dirty = true);
          },
          icon: Icon(Icons.format_color_fill_rounded, color: hexColor(b.fill)),
          label: const Text('التعبئة'),
        ),
        _sizeSlider('العرض', b.widthCm, 2, 16, (v) => b.widthCm = v),
        _sizeSlider('الارتفاع', b.heightCm, 1, 20, (v) => b.heightCm = v),
      ]);
    } else if (b is EImage) {
      items.addAll([
        _sizeSlider('العرض', b.widthCm, 1, 16, (v) => b.widthCm = v),
        for (final (a, icon) in const [(PAlign.start, Icons.format_align_right_rounded), (PAlign.center, Icons.format_align_center_rounded), (PAlign.end, Icons.format_align_left_rounded)])
          _toggle('img_align_${a.name}', icon, 'محاذاة', b.align == a, () {
            snapshot();
            setState(() => b.align = a);
          }),
        if (b.strokes != null) TextButton.icon(key: const Key('img_edit_draw'), onPressed: () => insertDrawing(edit: b), icon: const Icon(Icons.draw_rounded), label: const Text('تعديل الرسم')),
      ]);
    }
    items.add(TextButton.icon(key: const Key('wed_delete_block'), onPressed: blocks.length > 1 ? deleteCurrentBlock : null, icon: const Icon(Icons.delete_outline_rounded), label: Text(b is ETable ? 'حذف الجدول' : (b is EPara ? 'حذف الفقرة' : 'حذف'))));
    return _bar(items);
  }

  Widget _sizeSlider(String label, double v, double min, double max, void Function(double) set) => SizedBox(
        width: 190,
        child: Row(children: [
          Text('$label ${showNumber(v.toStringAsFixed(1))} سم', style: const TextStyle(fontSize: 12)),
          Expanded(
            child: Slider(
              value: v.clamp(min, max),
              min: min,
              max: max,
              onChangeStart: (_) => snapshot(),
              onChanged: (x) => setState(() {
                set(x);
                blocks[_pos.block].dirty = true;
              }),
            ),
          ),
        ]),
      );

  Widget _searchBar() => Padding(
        padding: const EdgeInsets.fromLTRB(10, 6, 10, 4),
        child: Column(children: [
          Row(children: [
            Expanded(
              child: TextField(key: const Key('find_field'), controller: _find, decoration: const InputDecoration(isDense: true, hintText: 'ابحث عن…', prefixIcon: Icon(Icons.search_rounded)), onSubmitted: (_) => runFind()),
            ),
            Text(_hits.isEmpty ? '' : '${showNumber('${_hit + 1}')}/${showNumber('${_hits.length}')}', key: const Key('find_count')),
            IconButton(key: const Key('find_prev'), onPressed: _hits.isEmpty ? null : () => nextHit(-1), icon: const Icon(Icons.keyboard_arrow_up_rounded)),
            IconButton(key: const Key('find_next'), onPressed: _hits.isEmpty ? () => runFind() : () => nextHit(1), icon: const Icon(Icons.keyboard_arrow_down_rounded)),
          ]),
          Row(children: [
            Expanded(child: TextField(key: const Key('repl_field'), controller: _repl, decoration: const InputDecoration(isDense: true, hintText: 'استبدل بـ…'))),
            TextButton(key: const Key('repl_one'), onPressed: _hits.isEmpty ? null : replaceOne, child: const Text('استبدال')),
            TextButton(key: const Key('repl_all'), onPressed: _find.text.isEmpty ? null : replaceAll, child: const Text('الكل')),
          ]),
        ]),
      );

  // ---------------- المسطرة ----------------

  Widget _rulerBar() {
    final p = current;
    final textTw = (doc!.pageWidthTw - doc!.marginsTw.$1 - doc!.marginsTw.$2).clamp(2000, 30000);
    final rtl = p == null ? doc!.rtlDefault : (p.p.rtl ?? isRtlText(p.text));
    return SizedBox(
      height: 34,
      child: LayoutBuilder(builder: (context, box) {
        final k = (box.maxWidth - 24) / textTw;
        double x(int tw) => rtl ? box.maxWidth - 12 - tw * k : 12 + tw * k;
        int twAt(double px) => ((rtl ? (box.maxWidth - 12 - px) : (px - 12)) / k).round().clamp(0, textTw);
        int snap(int tw) => ((tw / (twPerCm / 4)).round() * (twPerCm / 4)).round();
        final ps = p?.p ?? const PStyle();
        Widget marker(String key, double left, IconData icon, void Function(int tw) onDrag) => Positioned(
              left: left - 9,
              top: key == 'first' ? 0 : 16,
              child: GestureDetector(
                key: Key('ruler_$key'),
                onHorizontalDragStart: p == null ? null : (_) => snapshot(),
                onHorizontalDragUpdate: p == null
                    ? null
                    : (d) {
                        final box2 = context.findRenderObject() as RenderBox?;
                        if (box2 == null) return;
                        final local = box2.globalToLocal(d.globalPosition);
                        setState(() {
                          onDrag(snap(twAt(local.dx)));
                          p.dirty = true;
                          _markContainer(_pos);
                        });
                      },
                child: Icon(icon, size: 18, color: Theme.of(context).colorScheme.primary),
              ),
            );
        return Stack(children: [
          Positioned.fill(child: CustomPaint(painter: _RulerPainter(textTw, k, rtl, Theme.of(context).colorScheme.outline))),
          marker('first', x(ps.indStart + ps.firstLine), Icons.arrow_drop_down_rounded, (tw) => p!.p = p.p.copyWith(firstLine: tw - p.p.indStart)),
          marker('start', x(ps.indStart), Icons.arrow_drop_up_rounded, (tw) => p!.p = p.p.copyWith(indStart: tw.clamp(0, textTw - p.p.indEnd - 567))),
          marker('end', x(textTw - ps.indEnd), Icons.arrow_drop_up_rounded, (tw) => p!.p = p.p.copyWith(indEnd: (textTw - tw).clamp(0, textTw - p.p.indStart - 567))),
        ]);
      }),
    );
  }

  // ---------------- الصفحة ----------------

  double get _twPx => 1 / 15; // 1440 توِب = 96 بكسل

  Widget _page() {
    final border = doc!.pageBorder;
    var number = 0;
    return Container(
      color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
      child: ListView.builder(
        controller: _scroll,
        padding: const EdgeInsets.all(10),
        itemCount: blocks.length,
        itemBuilder: (context, i) {
          final b = blocks[i];
          if (b is EPara && b.p.list == PList.number) {
            number = i > 0 && blocks[i - 1] is EPara && (blocks[i - 1] as EPara).p.list == PList.number ? number + 1 : 1;
          }
          final key = _keys[b] ??= GlobalKey();
          final selected = _pos.block == i;
          return Container(
            key: key,
            decoration: BoxDecoration(
              color: Colors.white,
              border: border == null
                  ? null
                  : Border(
                      left: BorderSide(color: hexColor(border.color), width: border.widthPt),
                      right: BorderSide(color: hexColor(border.color), width: border.widthPt),
                      top: i == 0 ? BorderSide(color: hexColor(border.color), width: border.widthPt) : BorderSide.none,
                      bottom: i == blocks.length - 1 ? BorderSide(color: hexColor(border.color), width: border.widthPt) : BorderSide.none,
                    ),
            ),
            padding: EdgeInsets.fromLTRB(18, i == 0 ? 18 : 0, 18, i == blocks.length - 1 ? 40 : 0),
            child: Container(
              decoration: BoxDecoration(border: selected && b is! EPara ? Border.all(color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.5)) : null),
              child: _blockView(i, b, number),
            ),
          );
        },
      ),
    );
  }

  Widget _blockView(int i, EBlock b, int number) => switch (b) {
        EPara() => _paraField(b, EdPos(i), number: number),
        ETable() => _tableView(i, b),
        ETextBox() => Align(
            child: GestureDetector(
              onTap: () => setState(() => _pos = EdPos(i)),
              child: Container(
                key: Key('textbox_$i'),
                width: (b.widthCm * 37.8).clamp(60, 2000),
                constraints: BoxConstraints(minHeight: (b.heightCm * 37.8).clamp(30, 3000)),
                margin: const EdgeInsets.symmetric(vertical: 6),
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(color: hexColor(b.fill), border: Border.all(color: hexColor(b.border), width: 1.5)),
                child: _paraField(b.para, EdPos(i)),
              ),
            ),
          ),
        EImage() => GestureDetector(
            onTap: () => setState(() => _pos = EdPos(i)),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Align(
                alignment: switch (b.align) { PAlign.start => AlignmentDirectional.centerStart, PAlign.end => AlignmentDirectional.centerEnd, _ => Alignment.center },
                child: Image.memory(b.png, key: Key('image_$i'), width: (b.widthCm * 37.8).clamp(20, 2000)),
              ),
            ),
          ),
        EOpaque() => GestureDetector(
            onTap: () => setState(() => _pos = EdPos(i)),
            child: Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Chip(avatar: const Icon(Icons.lock_outline_rounded, size: 16), label: Text('${b.label} (محفوظ كما هو)'))),
          ),
      };

  Widget _paraField(EPara p, EdPos pos, {int number = 0}) {
    final c = ctrl(p);
    final rtl = p.p.rtl ?? (p.text.isEmpty ? doc!.rtlDefault : isRtlText(p.text));
    final align = switch (p.p.align) {
      PAlign.center => TextAlign.center,
      PAlign.end => TextAlign.end,
      PAlign.justify => TextAlign.justify,
      _ => TextAlign.start,
    };
    final pageBreak = p.segs.length == 1 && p.segs.first.obj != null && p.segs.first.obj!.toXmlString().contains('w:type="page"');
    if (pageBreak) {
      return GestureDetector(
        onTap: () => setState(() => _pos = pos),
        child: const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Row(children: [Expanded(child: Divider()), Text('  صفحة جديدة  ', style: TextStyle(color: Colors.grey)), Expanded(child: Divider())])),
      );
    }
    final field = TextField(
      key: ValueKey(p),
      controller: c,
      focusNode: node(p),
      maxLines: null,
      textAlign: align,
      textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
      style: TextStyle(fontSize: 12 * ptScale, color: Colors.black, height: p.p.line ?? 1.25),
      decoration: const InputDecoration.collapsed(hintText: ''),
      onTap: () => setState(() => _pos = pos),
      onChanged: (_) {},
    );
    final marker = switch (p.p.list) {
      PList.bullet => '•',
      PList.number => '${showNumber('$number')}.',
      PList.none => null,
    };
    return Focus(
      onFocusChange: (f) {
        if (f) setState(() => _pos = pos);
      },
      child: Padding(
        padding: EdgeInsetsDirectional.only(
          start: p.p.indStart * _twPx,
          end: p.p.indEnd * _twPx,
          top: (p.p.before ?? 0) * ptScale,
          bottom: (p.p.after ?? 4) * ptScale,
        ),
        child: Directionality(
          textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (marker != null) Padding(padding: const EdgeInsetsDirectional.only(end: 6), child: Text(marker, style: const TextStyle(fontSize: 12 * ptScale, color: Colors.black))),
            if (p.p.firstLine > 0) SizedBox(width: p.p.firstLine * _twPx),
            Expanded(child: field),
          ]),
        ),
      ),
    );
  }

  Widget _tableView(int i, ETable t) {
    var k = 0;
    final cols = t.cols;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Directionality(
        textDirection: t.rtl ? TextDirection.rtl : TextDirection.ltr,
        child: Table(
          key: Key('table_$i'),
          border: TableBorder.all(color: hexColor(t.borderColor)),
          children: [
            for (final row in t.rows)
              TableRow(children: [
                for (var c = 0; c < cols; c++)
                  () {
                    if (c >= row.length) return const SizedBox();
                    final cell = row[c];
                    final idx = k++;
                    return Container(
                      key: Key('cell_${i}_$idx'),
                      color: cell.shade == null ? null : hexColor(cell.shade!),
                      padding: const EdgeInsets.all(4),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        for (var j = 0; j < cell.paras.length; j++) _paraField(cell.paras[j], EdPos(i, cell: idx, para: j)),
                      ]),
                    );
                  }(),
              ]),
          ],
        ),
      ),
    );
  }
}

class _RulerPainter extends CustomPainter {
  _RulerPainter(this.textTw, this.k, this.rtl, this.color);
  final int textTw;
  final double k;
  final bool rtl;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..color = color;
    final bg = Paint()..color = const Color(0xFFF7F7F7);
    canvas.drawRect(Rect.fromLTWH(12, 10, textTw * k, 12), bg);
    final cm = (textTw / twPerCm).floor();
    for (var i = 0; i <= cm * 4; i++) {
      final tw = i * twPerCm / 4;
      if (tw > textTw) break;
      final x = rtl ? size.width - 12 - tw * k : 12 + tw * k;
      final h = i % 4 == 0 ? 8.0 : (i % 2 == 0 ? 5.0 : 3.0);
      canvas.drawLine(Offset(x, 22 - h), Offset(x, 22), p);
      if (i % 4 == 0 && i > 0) {
        final tp = TextPainter(text: TextSpan(text: showNumber('${i ~/ 4}'), style: TextStyle(fontSize: 8, color: color)), textDirection: TextDirection.ltr)..layout();
        tp.paint(canvas, Offset(x - tp.width / 2, 23));
      }
    }
  }

  @override
  bool shouldRepaint(_RulerPainter o) => o.textTw != textTw || o.k != k || o.rtl != rtl;
}
