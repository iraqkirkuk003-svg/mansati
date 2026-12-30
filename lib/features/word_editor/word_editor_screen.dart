import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';

import '../../core/archive/archive_text.dart' show showNumber;
import '../../core/errors.dart';
import '../../core/file_kind.dart';
import '../../core/file_store.dart';
import '../../core/word/docx_model.dart';
import '../../core/word/docx_pkg.dart' show elems, isRtlText, paraText;
import '../../core/word/word_compose.dart' show WDocSpec, WPara, buildComposedDocx;
import '../../theme.dart' show uiFont;
import '../common/output.dart';
import '../common/pick.dart';
import '../common/ribbon.dart';
import '../print/print_options_screen.dart' show printBytes;
import 'drawing_screen.dart';
import 'rich_para_controller.dart';

/// أنواع الخطوط المعروضة (يُكتب الاسم في الملف كما هو).
const editorFonts = ['Arial', 'Times New Roman', 'Calibri', 'Simplified Arabic', 'Traditional Arabic', 'Sakkal Majalla', 'Tahoma', 'Noto Naskh Arabic', 'Amiri', 'Courier New'];
const editorSizes = <double>[8, 9, 10, 11, 12, 14, 16, 18, 20, 24, 28, 32, 36, 48, 72];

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

typedef _Snap = (List<EBlock>, PageBorder?, bool, EdPos);

/// صورة جاهزة للمستند: اتجاهها صحيح، وأكبر بُعد 1800 بكسل (يبقى الملف صغيراً). null إذا الصيغة غير مدعومة.
Uint8List? preparePicture(Uint8List raw) {
  var im = img.decodeImage(raw);
  if (im == null) return null;
  im = img.bakeOrientation(im);
  const max = 1800;
  if (im.width > max || im.height > max) {
    im = im.width >= im.height ? img.copyResize(im, width: max, interpolation: img.Interpolation.average) : img.copyResize(im, height: max, interpolation: img.Interpolation.average);
  }
  return im.hasAlpha ? img.encodePng(im) : img.encodeJpg(im, quality: 88);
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

class WordEditorScreenState extends State<WordEditorScreen> with SingleTickerProviderStateMixin {
  late final _tabs = TabController(length: 5, vsync: this);
  WordDoc? doc;
  String? _err;
  List<EBlock> get blocks => doc!.blocks;

  final _ctrls = LinkedHashMap<EPara, RichParaController>.identity();
  final _focus = LinkedHashMap<EPara, FocusNode>.identity();
  final _keys = LinkedHashMap<Object, GlobalKey>.identity();
  final _scroll = ScrollController();
  EdPos _pos = const EdPos(0);
  bool _ruler = true;
  bool _search = false;
  bool _changed = false;

  // التراجع: نسخ كاملة من الكتل
  final _undo = <_Snap>[];
  final _redo = <_Snap>[];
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
    _tabs.dispose();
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

  _Snap _state() => ([for (final b in blocks) b.copy()], doc!.pageBorder, doc!.pageBorderChanged, _pos);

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

  void _restore(_Snap s) {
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
      doc!.pageBorderChanged = s.$3;
      _pos = s.$4.block < blocks.length ? s.$4 : EdPos(blocks.length - 1);
      _typingOpen = false;
      _hits = const [];
      _hit = -1;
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

  RichParaController ctrl(EPara p) => _ctrls[p] ??= RichParaController(p, doc: doc!, lead: () => _lead(p), onBefore: (_) => _typingSnapshot(), onEnter: _onEnter, onJoinPrev: _onJoinPrev, onEdited: _onEdited, onSelect: (_) {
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
    _changed = true;
    setState(() {});
  }

  void _focusPara(EPara p, int offset, {int? end}) {
    final pos = _posOf(p);
    if (pos == null) return;
    // الفقرة تصير نشطة أولاً (خلايا الجدول غير النشطة نص ثابت)، وبعد بنائها يدخل المؤشر
    setState(() => _pos = pos);
    // نافذة أُغلقت للتو ترجّع المؤشر للفقرة القديمة: نتجاهلها حتى لا يخرج المؤشر من المكان الجديد
    _want = p;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final c = ctrl(p);
      c.selectRange(offset.clamp(0, p.text.length), (end ?? offset).clamp(0, p.text.length));
      node(p).requestFocus();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (identical(_want, p)) _want = null;
      });
      WidgetsBinding.instance.scheduleFrame();
    });
  }

  EPara? _want;

  void _onEnter(RichParaController c, List<int> cuts) {
    final pos = _posOf(c.para);
    if (pos == null) return;
    // الحالة قبل Enter محفوظة (onBefore)، والكتابة بعده خطوة تراجع مستقلة
    _typingSnap?.cancel();
    _typingOpen = false;
    final blk = blocks[pos.block];
    if (blk is ETextBox) {
      // مربع النص فقرة واحدة: السطر الجديد داخل نفس الفقرة
      for (final cut in cuts.reversed) {
        final t = c.para.text;
        applyTextChange(c.para, t, t.replaceRange(cut, cut, '\u2028'));
      }
      blk.dirty = true;
      c.sync(sel: TextSelection.collapsed(offset: cuts.last + cuts.length + 1));
      setState(() {});
      return;
    }
    EPara? last;
    for (final cut in cuts.reversed) {
      final (a, b) = splitPara(c.para, cut);
      c.para
        ..segs = a.segs
        ..basePr = a.basePr
        ..dirty = true;
      last ??= b;
      if (blk is ETable) {
        [for (final r in blk.rows) ...r][pos.cell].paras.insert(pos.para + 1, b);
        blk.dirty = true;
      } else {
        blocks.insert(pos.block + 1, b);
      }
    }
    c.sync(sel: TextSelection.collapsed(offset: c.para.text.length + 1));
    setState(() {});
    _focusPara(last!, 0);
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
      prev
        ..segs = j.segs
        ..dirty = true;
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
      prevB
        ..segs = j.segs
        ..basePr = j.basePr
        ..dirty = true;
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

  Future<String?> pickColor(String title, {bool allowNone = true, String? now}) => pickHexColor(context, title, paletteHex, allowNone: allowNone, current: now);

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
    if (b is ETable) _focusPara(b.rows.first.first.paras.first, 0);
    if (b is EImage) _tabs.animateTo(4);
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
      final raw = await x.readAsBytes();
      final data = await compute(preparePicture, raw);
      if (!mounted) return;
      if (data == null) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('صيغة الصورة غير مدعومة. استخدم JPG أو PNG.')));
        return;
      }
      insertBlock(EImage(data, widthCm: 12));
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
    if (current case final p?) _focusPara(p, p.text.length);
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

  /// عملية على بنية الجدول، والمؤشر يبقى في خلية قريبة.
  void tableOp(void Function(ETable t, int r, int g) f) {
    final x = _cell;
    if (x == null) return;
    snapshot();
    final (t, r, c) = x;
    final g = gridStart(t.rows[r], c);
    setState(() {
      f(t, r, g);
      final nr = r.clamp(0, t.rows.length - 1);
      final at = cellAtGrid(t.rows[nr], g.clamp(0, t.cols - 1));
      _pos = EdPos(_pos.block, cell: t.rows.take(nr).fold(0, (a, e) => a + e.length) + (at?.$1 ?? 0));
    });
    // الخلية القديمة لم تعد حقل كتابة: بلا هذا يرجع المؤشر لفقرة خارج الجدول وتختفي أدواته
    if (current case final p?) _focusPara(p, p.text.length);
  }

  void addRow(bool below) => tableOp((t, r, g) => tableInsertRow(t, below ? r + 1 : r, r));
  void addCol(bool after) => tableOp((t, r, g) {
        final cell = t.rows[r][cellAtGrid(t.rows[r], g)!.$1];
        tableInsertCol(t, after ? g + cell.span : g, g);
      });
  void delRow() => tableOp((t, r, g) => tableDeleteRow(t, r));
  void delCol() => tableOp((t, r, g) => tableDeleteCol(t, g));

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
    // إعادة البناء ضرورية: وإلا يبقى سؤال «تغييرات غير محفوظة» عند الخروج بعد الحفظ
    if (mounted) setState(() => _changed = false);
  }

  /// طباعة المستند بحالته الحالية، أو النص المحدد.
  Future<void> printDoc() async {
    final p = current, c = currentCtrl;
    final (a, b) = c?.range ?? (0, 0);
    try {
      await printBytes(context, buildBytes(), FileKind.word, widget.name, selection: p != null && b > a ? p.text.substring(a, b).replaceAll(objChar, '') : null);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذّرت الطباعة: ${friendlyError(e)}')));
    }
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

  void find(String q) {
    _find.text = q;
    runFind();
  }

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

  Future<void> _goHit() async {
    if (_hit < 0 || _hit >= _hits.length) return;
    final (bi, sub, a, b) = _hits[_hit];
    final blk = blocks[bi];
    EPara? p;
    Object target = blk;
    switch (blk) {
      case EPara():
        p = blk;
      case ETextBox():
        p = blk.para;
      case ETable():
        final all = tableParas(blk);
        if (sub >= 0 && sub < all.length) {
          p = all[sub];
          target = blk.rows.firstWhere((r) => r.any((c) => c.paras.any((x) => identical(x, p))));
        }
      default:
    }
    if (p == null) return;
    await _scrollTo(target);
    if (mounted) _focusPara(p, a, end: b);
  }

  /// يمرّر الصفحة إلى عنصر حتى لو كان بعيداً ولم يُبنَ بعد (المستندات الطويلة).
  Future<void> _scrollTo(Object target) async {
    final items = _items;
    final ti = items.indexWhere((x) => identical(x.key, target));
    if (ti < 0) return;
    for (var k = 0; k < 30 && mounted && _scroll.hasClients; k++) {
      final ctx = _keys[target]?.currentContext;
      if (ctx != null && ctx.mounted) {
        await Scrollable.ensureVisible(ctx, duration: k == 0 ? const Duration(milliseconds: 200) : Duration.zero, alignment: 0.3);
        return;
      }
      final built = [for (var i = 0; i < items.length; i++) if (_keys[items[i].key]?.currentContext != null) i];
      final pos = _scroll.position;
      if (built.isEmpty) return;
      final avg = pos.viewportDimension / built.length;
      final near = ti < built.first ? built.first : built.last;
      final to = (pos.pixels + (ti - near) * avg + (ti < near ? -1 : 1) * avg).clamp(0.0, pos.maxScrollExtent);
      if (to == pos.pixels) return;
      pos.jumpTo(to);
      await WidgetsBinding.instance.endOfFrame;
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
    final narrow = MediaQuery.sizeOf(context).width < 480;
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
      child: CallbackShortcuts(
        bindings: {
          for (final (k, f) in <(LogicalKeyboardKey, VoidCallback)>[
            (LogicalKeyboardKey.keyZ, undo),
            (LogicalKeyboardKey.keyY, redo),
            (LogicalKeyboardKey.keyS, save),
            (LogicalKeyboardKey.keyF, () => setState(() => _search = !_search)),
            (LogicalKeyboardKey.keyB, () => styleSel((x) => x.copyWith(bold: !curStyle.bold))),
            (LogicalKeyboardKey.keyI, () => styleSel((x) => x.copyWith(italic: !curStyle.italic))),
            (LogicalKeyboardKey.keyU, () => styleSel((x) => x.copyWith(underline: !curStyle.underline))),
          ])
            SingleActivator(k, control: true): f,
        },
        child: Scaffold(
          appBar: AppBar(
            title: Text(prettyName(widget.name), maxLines: 1, overflow: TextOverflow.ellipsis),
            actions: [
              IconButton(key: const Key('wed_undo'), tooltip: 'تراجع', onPressed: _undo.isEmpty ? null : undo, icon: const Icon(Icons.undo_rounded)),
              if (!narrow) IconButton(key: const Key('wed_redo'), tooltip: 'إعادة', onPressed: _redo.isEmpty ? null : redo, icon: const Icon(Icons.redo_rounded)),
              IconButton(key: const Key('wed_search'), tooltip: 'بحث واستبدال', onPressed: () => setState(() => _search = !_search), icon: const Icon(Icons.search_rounded)),
              if (!narrow) IconButton(key: const Key('wed_print'), tooltip: 'طباعة (المستند أو النص المحدد)', onPressed: printDoc, icon: const Icon(Icons.print_rounded)),
              IconButton(key: const Key('wed_save'), tooltip: 'حفظ', onPressed: save, icon: const Icon(Icons.save_rounded)),
              if (narrow) EditorMore([(Icons.redo_rounded, 'إعادة', _redo.isEmpty ? null : redo), (Icons.print_rounded, 'طباعة', printDoc)]),
            ],
            bottom: TabBar(controller: _tabs, isScrollable: true, tabAlignment: TabAlignment.start, tabs: [for (final t in ['الرئيسية', 'الفقرة', 'إدراج', 'التصميم', _selTitle]) Tab(text: t, height: 40)]),
          ),
          body: Column(children: [
            // الضغط على الأدوات لا يُخرج المؤشر من الفقرة (حتى يبقى التحديد)
            TextFieldTapRegion(child: SizedBox(height: 52, child: TabBarView(controller: _tabs, physics: const NeverScrollableScrollPhysics(), children: [_homeBar(), _paraBar(), _insertBar(), _designBar(), _selBar()]))),
            const Divider(height: 1),
            if (_search) _searchBar(),
            Expanded(
              child: LayoutBuilder(builder: (context, box) {
                _measure(box.maxWidth);
                return Column(children: [if (_ruler) _rulerBar(), Expanded(child: _page())]);
              }),
            ),
          ]),
        ),
      ),
    );
  }

  String get _selTitle => switch (_pos.block < blocks.length ? blocks[_pos.block] : null) {
        ETable() => 'الجدول',
        ETextBox() => 'مربع النص',
        EImage() => 'الصورة',
        _ => 'العنصر',
      };

  Widget _bar(List<Widget> items) => RibbonBar(items);
  Widget _toggle(String key, IconData icon, String tip, bool on, VoidCallback f) => RibbonIcon(key: Key(key), icon, tip, f, on: on);

  Widget _homeBar() {
    final s = curStyle;
    final p = current;
    final look = doc!.styleLook(p?.p.styleId);
    final size = s.size ?? look.size;
    return _bar([
      RibbonMenu<String>(
        key: const Key('wed_style'),
        tip: 'الأنماط',
        text: builtinStyles.where((x) => x.$1 == p?.p.styleId).firstOrNull?.$2 ?? (p?.p.styleId ?? 'عادي'),
        onPick: (id) => paraStyle((x) => x.copyWith(styleId: id.isEmpty ? null : id, clearStyle: id.isEmpty)),
        items: [for (final st in builtinStyles) (st.$1 ?? '', Text(st.$2, style: TextStyle(fontWeight: st.$4 ? FontWeight.w700 : null, fontStyle: st.$1 == 'Quote' ? FontStyle.italic : null, fontSize: 13 + (st.$3 - 12) / 2)))],
      ),
      RibbonMenu<String>(key: const Key('wed_font'), tip: 'نوع الخط', text: s.font ?? look.font ?? 'الخط', onPick: (f) => styleSel((x) => x.copyWith(font: f)), items: [for (final f in editorFonts) (f, Text(f, style: TextStyle(fontFamily: f)))]),
      RibbonMenu<double>(
        key: const Key('wed_size'),
        tip: 'حجم الخط',
        text: size == null ? 'الحجم' : size.toStringAsFixed(size % 1 == 0 ? 0 : 1),
        onPick: (v) => styleSel((x) => x.copyWith(size: v)),
        items: [for (final v in editorSizes) (v, Text('${v.round()}'))],
      ),
      const RibbonSep(),
      _toggle('wed_bold', Icons.format_bold_rounded, 'عريض', s.bold, () => styleSel((x) => x.copyWith(bold: !s.bold))),
      _toggle('wed_italic', Icons.format_italic_rounded, 'مائل', s.italic, () => styleSel((x) => x.copyWith(italic: !s.italic))),
      _toggle('wed_underline', Icons.format_underline_rounded, 'تسطير', s.underline, () => styleSel((x) => x.copyWith(underline: !s.underline))),
      _toggle('wed_strike', Icons.format_strikethrough_rounded, 'يتوسطه خط', s.strike, () => styleSel((x) => x.copyWith(strike: !s.strike))),
      const RibbonSep(),
      RibbonIcon(key: const Key('wed_color'), Icons.format_color_text_rounded, 'لون الكتابة', () async {
        final h = await pickColor('لون الكتابة', now: s.color);
        if (h != null) styleSel((x) => h.isEmpty ? x.copyWith(clearColor: true) : x.copyWith(color: h));
      }, color: hexColor(s.color ?? look.color ?? '000000')),
      RibbonIcon(key: const Key('wed_highlight'), Icons.border_color_rounded, 'تظليل النص', () async {
        final h = await pickColor('لون التظليل', now: s.highlight);
        if (h != null) styleSel((x) => h.isEmpty ? x.copyWith(clearHighlight: true) : x.copyWith(highlight: h));
      }, color: hexColor(s.highlight ?? 'FFFFFF')),
      RibbonIcon(key: const Key('wed_clear'), Icons.format_clear_rounded, 'مسح التنسيق', () => styleSel((x) => RStyle(base: x.base))),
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
      const RibbonSep(),
      _toggle('wed_bullets', Icons.format_list_bulleted_rounded, 'تعداد نقطي', p.list == PList.bullet, () => paraStyle((x) => x.copyWith(list: x.list == PList.bullet ? PList.none : PList.bullet))),
      _toggle('wed_numbers', Icons.format_list_numbered_rtl_rounded, 'ترقيم', p.list == PList.number, () => paraStyle((x) => x.copyWith(list: x.list == PList.number ? PList.none : PList.number))),
      const RibbonSep(),
      RibbonIcon(key: const Key('wed_indent_more'), Icons.format_indent_increase_rounded, 'زيادة المسافة البادئة', () => paraStyle((x) => x.copyWith(indStart: x.indStart + 567))),
      RibbonIcon(key: const Key('wed_indent_less'), Icons.format_indent_decrease_rounded, 'إنقاص المسافة البادئة', () => paraStyle((x) => x.copyWith(indStart: (x.indStart - 567).clamp(0, 20000)))),
      RibbonMenu<double>(key: const Key('wed_line'), tip: 'تباعد الأسطر', text: p.line == null ? 'الأسطر' : '${p.line}', icon: Icons.format_line_spacing_rounded, onPick: (v) => paraStyle((x) => x.copyWith(line: v)), items: [for (final v in const [1.0, 1.15, 1.5, 2.0, 2.5, 3.0]) (v, Text('$v'))]),
      RibbonMenu<(double, double)>(
        key: const Key('wed_spacing'),
        tip: 'المسافة قبل الفقرة وبعدها',
        text: 'المسافات',
        icon: Icons.height_rounded,
        onPick: (v) => paraStyle((x) => x.copyWith(before: v.$1, after: v.$2)),
        items: [for (final v in const [(0.0, 0.0), (0.0, 6.0), (6.0, 6.0), (0.0, 12.0), (12.0, 12.0)]) (v, Text('قبل ${v.$1.round()}، بعد ${v.$2.round()}'))],
      ),
      const RibbonSep(),
      _toggle('wed_rtl', Icons.format_textdirection_r_to_l_rounded, 'من اليمين لليسار', (p.rtl ?? isRtlText(current?.text ?? '')), () => paraStyle((x) => x.copyWith(rtl: true))),
      _toggle('wed_ltr', Icons.format_textdirection_l_to_r_rounded, 'من اليسار لليمين', p.rtl == false, () => paraStyle((x) => x.copyWith(rtl: false))),
    ]);
  }

  Widget _insertBar() => _bar([
        RibbonAction(key: const Key('wed_ins_table'), Icons.table_chart_rounded, 'جدول', insertTable),
        RibbonAction(key: const Key('wed_ins_textbox'), Icons.crop_square_rounded, 'مربع نص', insertTextBox),
        RibbonAction(key: const Key('wed_ins_draw'), Icons.draw_rounded, 'رسم', insertDrawing),
        RibbonAction(key: const Key('wed_ins_picture'), Icons.image_rounded, 'صورة', insertPicture),
        RibbonAction(key: const Key('wed_ins_para'), Icons.short_text_rounded, 'فقرة', () => insertBlock(EPara.empty(p: PStyle(rtl: doc!.rtlDefault)))),
        RibbonAction(key: const Key('wed_ins_break'), Icons.insert_page_break_rounded, 'صفحة جديدة', insertPageBreak),
      ]);

  Widget _designBar() => _bar([
        RibbonAction(key: const Key('wed_borders'), Icons.border_outer_rounded, doc!.pageBorder == null ? 'حدود الصفحة' : 'حدود الصفحة ✓', pageBorders),
        RibbonAction(key: const Key('wed_ruler'), Icons.straighten_rounded, _ruler ? 'إخفاء المسطرة' : 'إظهار المسطرة', () => setState(() => _ruler = !_ruler)),
      ]);

  Widget _selBar() {
    final b = _pos.block < blocks.length ? blocks[_pos.block] : null;
    final items = <Widget>[];
    if (b is ETable && _cell != null) {
      items.addAll([
        RibbonAction(key: const Key('tbl_row_above'), Icons.vertical_align_top_rounded, 'صف فوق', () => addRow(false)),
        RibbonAction(key: const Key('tbl_row_below'), Icons.vertical_align_bottom_rounded, 'صف تحت', () => addRow(true)),
        RibbonAction(key: const Key('tbl_col_before'), Icons.keyboard_double_arrow_right_rounded, 'عمود قبل', () => addCol(false)),
        RibbonAction(key: const Key('tbl_col_after'), Icons.keyboard_double_arrow_left_rounded, 'عمود بعد', () => addCol(true)),
        RibbonAction(key: const Key('tbl_del_row'), Icons.table_rows_outlined, 'حذف الصف', delRow),
        RibbonAction(key: const Key('tbl_del_col'), Icons.view_column_outlined, 'حذف العمود', delCol),
        RibbonAction(key: const Key('tbl_shade'), Icons.format_color_fill_rounded, 'تظليل الخلية', shadeCell),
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

  Widget _searchBar() => EditorSearchBar(
        find: [
          Expanded(child: TextField(key: const Key('find_field'), controller: _find, decoration: const InputDecoration(isDense: true, hintText: 'ابحث في المستند…', prefixIcon: Icon(Icons.search_rounded)), onChanged: (_) => setState(() {}), onSubmitted: (_) => runFind())),
          const SizedBox(width: 6),
          Text(_hits.isEmpty ? '' : '${_hit + 1}/${_hits.length}', key: const Key('find_count')),
          IconButton(key: const Key('find_prev'), tooltip: 'السابق', onPressed: _hits.isEmpty ? null : () => nextHit(-1), icon: const Icon(Icons.keyboard_arrow_up_rounded)),
          IconButton(key: const Key('find_next'), tooltip: 'التالي', onPressed: _hits.isEmpty ? () => runFind() : () => nextHit(1), icon: const Icon(Icons.keyboard_arrow_down_rounded)),
        ],
        replace: [
          Expanded(child: TextField(key: const Key('repl_field'), controller: _repl, decoration: const InputDecoration(isDense: true, hintText: 'استبدل بـ…'))),
          TextButton(key: const Key('repl_one'), onPressed: _hits.isEmpty ? null : replaceOne, child: const Text('استبدال')),
          TextButton(key: const Key('repl_all'), onPressed: _find.text.isEmpty ? null : replaceAll, child: const Text('الكل')),
        ],
      );

  // ---------------- المسطرة ----------------

  /// بكسل لكل توِب على الورقة المعروضة، وهامشها الجانبي.
  double _k = 1 / 15, _pad = 18, _paper = 0;

  int get _textTw => (doc!.pageWidthTw - doc!.marginsTw.$1 - doc!.marginsTw.$2).clamp(2000, 30000);

  void _measure(double width) {
    _paper = math.min(width, doc!.pageWidthTw / 15);
    // على الهاتف هامش صغير حتى تبقى الكتابة بعرض مريح
    _pad = _paper < 600 ? 16 : doc!.marginsTw.$1 / 15 * _paper / (doc!.pageWidthTw / 15);
    _k = (_paper - 2 * _pad) / _textTw;
  }

  Widget _rulerBar() {
    final p = current;
    final textTw = _textTw;
    final rtl = p == null ? doc!.rtlDefault : (p.p.rtl ?? isRtlText(p.text));
    final cs = Theme.of(context).colorScheme;
    final ps = p?.p ?? const PStyle();
    final w = _paper;
    double x(int tw) => rtl ? w - _pad - tw * _k : _pad + tw * _k;
    int snap(int tw) => ((tw / (twPerCm / 4)).round() * (twPerCm / 4)).round();
    Widget marker(String key, String tip, double at, IconData icon, void Function(int tw) onDrag) => Positioned(
          left: at - 16,
          top: key == 'first' ? 0 : 12,
          child: GestureDetector(
            key: Key('ruler_$key'),
            behavior: HitTestBehavior.opaque,
            onHorizontalDragStart: p == null ? null : (_) => snapshot(),
            onHorizontalDragUpdate: p == null
                ? null
                : (d) {
                    final box = _rulerKey.currentContext?.findRenderObject() as RenderBox?;
                    if (box == null) return;
                    final dx = box.globalToLocal(d.globalPosition).dx;
                    final tw = ((rtl ? w - _pad - dx : dx - _pad) / _k).round().clamp(0, textTw);
                    setState(() {
                      onDrag(snap(tw));
                      p.dirty = true;
                      _markContainer(_pos);
                    });
                  },
            child: Tooltip(message: tip, child: SizedBox(width: 32, height: key == 'first' ? 16 : 20, child: Icon(icon, size: 18, color: cs.primary))),
          ),
        );
    return Container(
      color: cs.surfaceContainerHigh,
      alignment: Alignment.center,
      child: SizedBox(
        key: _rulerKey,
        width: w,
        height: 32,
        child: Stack(clipBehavior: Clip.none, children: [
          Positioned.fill(child: CustomPaint(painter: _RulerPainter(textTw, _k, _pad, rtl, cs.onSurfaceVariant, cs.surface))),
          marker('end', 'المسافة البادئة من نهاية السطر', x(textTw - ps.indEnd), Icons.arrow_drop_up_rounded, (tw) => p!.p = p.p.copyWith(indEnd: (textTw - tw).clamp(0, math.max(0, textTw - p.p.indStart - 567)))),
          marker('start', 'المسافة البادئة', x(ps.indStart), Icons.arrow_drop_up_rounded, (tw) => p!.p = p.p.copyWith(indStart: tw.clamp(0, math.max(0, textTw - p.p.indEnd - 567)))),
          marker('first', 'بداية السطر الأول', x(ps.indStart + ps.firstLine), Icons.arrow_drop_down_rounded, (tw) => p!.p = p.p.copyWith(firstLine: tw - p.p.indStart)),
        ]),
      ),
    );
  }

  final _rulerKey = GlobalKey();

  // ---------------- الصفحة ----------------

  /// عناصر الصفحة بالترتيب: كل كتلة عنصر، وكل صف جدول عنصر مستقل (الجداول الطويلة تُبنى على قدر الشاشة).
  List<({int block, int row, Object key})> get _items => [
        for (var i = 0; i < blocks.length; i++)
          if (blocks[i] case final ETable t)
            for (var r = 0; r < t.rows.length; r++) (block: i, row: r, key: t.rows[r])
          else
            (block: i, row: -1, key: blocks[i]),
      ];

  Widget _page() {
    final border = doc!.pageBorder;
    final side = border == null ? BorderSide.none : BorderSide(color: hexColor(border.color), width: border.widthPt.clamp(1, 6));
    final items = _items;
    final numbers = doc!.listNumbers();
    final cs = Theme.of(context).colorScheme;
    return ColoredBox(
      color: cs.surfaceContainerHigh,
      child: Scrollbar(
        controller: _scroll,
        child: ListView.builder(
          controller: _scroll,
          padding: const EdgeInsets.symmetric(vertical: 10),
          itemCount: items.length,
          itemBuilder: (context, n) {
            final it = items[n];
            final b = blocks[it.block];
            final first = n == 0, last = n == items.length - 1;
            return Center(
              key: _keys[it.key] ??= GlobalKey(),
              child: Container(
                width: _paper,
                // الظل الأبيض يسد الخيط الرفيع بين عناصر الصفحة
                decoration: const BoxDecoration(color: Colors.white, boxShadow: [BoxShadow(color: Colors.white, spreadRadius: 0.7)]),
                padding: EdgeInsets.symmetric(horizontal: border == null ? 0 : 5),
                child: Container(
                  margin: EdgeInsets.only(top: border != null && first ? 5 : 0, bottom: border != null && last ? 5 : 0),
                  decoration: border == null ? null : BoxDecoration(border: Border(left: side, right: side, top: first ? side : BorderSide.none, bottom: last ? side : BorderSide.none)),
                  padding: EdgeInsets.fromLTRB(math.max(0, _pad - (border == null ? 0 : 5)), first ? 22 : 0, math.max(0, _pad - (border == null ? 0 : 5)), last ? 60 : 0),
                  child: b is ETable ? _tableRow(it.block, b, it.row) : _blockView(it.block, b, numbers[it.block] ?? 0),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _objFrame(int i, Widget child) {
    final on = _pos.block == i;
    return GestureDetector(
      onTap: () => _selectBlock(i),
      child: Container(
        foregroundDecoration: BoxDecoration(border: Border.all(color: on ? Theme.of(context).colorScheme.primary : Colors.transparent, width: 2), borderRadius: BorderRadius.circular(3)),
        child: child,
      ),
    );
  }

  void _selectBlock(int i) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _pos = EdPos(i));
    // أدوات العنصر المحدد (حجم الصورة، ألوان المربع…) تظهر مباشرة
    _tabs.animateTo(4);
  }

  Widget _blockView(int i, EBlock b, int number) => switch (b) {
        EPara() => _paraView(b, EdPos(i), number: number),
        ETable() => const SizedBox(),
        ETextBox() => Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Align(
              child: _objFrame(
                i,
                Container(
                  key: Key('textbox_$i'),
                  width: b.widthCm * twPerCm * _k,
                  constraints: BoxConstraints(minHeight: b.heightCm * twPerCm * _k),
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(color: hexColor(b.fill), border: Border.all(color: hexColor(b.border), width: 1.3)),
                  child: _paraView(b.para, EdPos(i)),
                ),
              ),
            ),
          ),
        EImage() => Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Align(
              alignment: switch (b.align) { PAlign.start => AlignmentDirectional.centerStart, PAlign.end => AlignmentDirectional.centerEnd, _ => Alignment.center },
              child: _objFrame(i, Image.memory(b.png, key: Key('image_$i'), width: b.widthCm * twPerCm * _k, gaplessPlayback: true)),
            ),
          ),
        EOpaque() => Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: _objFrame(
              i,
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(color: const Color(0x0A000000), borderRadius: BorderRadius.circular(4)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(children: [
                    const Icon(Icons.lock_outline_rounded, size: 14, color: Colors.black54),
                    const SizedBox(width: 4),
                    Text('${b.label}، يبقى كما هو', style: const TextStyle(fontSize: 11.5, color: Colors.black54)),
                  ]),
                  for (final t in elems(b.xml, 'p').map(paraText).where((t) => t.trim().isNotEmpty).take(40)) Text(t, style: const TextStyle(color: Colors.black87, fontSize: 14)),
                ]),
              ),
            ),
          ),
      };

  bool _isPageBreak(EPara p) => p.segs.length == 1 && p.segs.first.obj != null && WordDoc.objLabel(p.segs.first.obj!) == 'فاصل صفحة';

  /// مسافة بداية السطر الأول بالبكسل (للفقرات العادية، القوائم لها مسافتها).
  double _lead(EPara p) => p.p.list == PList.none && p.p.firstLine > 0 ? p.p.firstLine * _k : 0;

  Widget _paraView(EPara p, EdPos pos, {int number = 0}) {
    if (_isPageBreak(p)) {
      return _objFrame(
        pos.block,
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 8),
          child: Row(children: [
            Expanded(child: Divider(color: Colors.black26)),
            Text('  صفحة جديدة  ', style: TextStyle(color: Colors.black54, fontSize: 12)),
            Expanded(child: Divider(color: Colors.black26)),
          ]),
        ),
      );
    }
    final rtl = p.p.rtl ?? (p.text.isEmpty ? doc!.rtlDefault : isRtlText(p.text));
    final dir = rtl ? TextDirection.rtl : TextDirection.ltr;
    final align = switch (p.p.align) {
      PAlign.center => TextAlign.center,
      PAlign.end => TextAlign.end,
      PAlign.justify => TextAlign.justify,
      _ => TextAlign.start,
    };
    final look = doc!.styleLook(p.p.styleId);
    final base = TextStyle(fontSize: (look.size ?? 12) * ptScale, color: Colors.black, height: (p.p.line ?? 1.0).clamp(0.8, 5) * 1.25, fontWeight: FontWeight.w400, fontFamily: look.font, fontFamilyFallback: docFontFallback);
    final Widget text;
    // خلايا الجدول غير النشطة نص ثابت خفيف: جدول بمئات الخلايا يبقى سلساً
    final editable = pos.cell < 0 || (_pos.block == pos.block && _pos.cell == pos.cell && _pos.para == pos.para);
    if (editable) {
      text = TextField(
        key: ObjectKey(p),
        controller: ctrl(p),
        focusNode: node(p),
        maxLines: null,
        textAlign: align,
        textDirection: dir,
        style: base,
        // ارتفاع السطر حسب أكبر خط فيه (الافتراضي يقص الخطوط الكبيرة)
        strutStyle: StrutStyle.disabled,
        cursorColor: const Color(0xFF1565C0),
        decoration: null, // بلا إطار ولا حشو: الكتابة على الورقة مباشرة
        onTap: () {
          if (_pos.block != pos.block || _pos.cell != pos.cell || _pos.para != pos.para) setState(() => _pos = pos);
        },
      );
    } else {
      text = _StaticPara(spans: [leadSpan(_lead(p)), ...paraSpans(p, doc!, base)], style: base, align: align, dir: dir, onTap: (o) => _focusPara(p, o));
    }
    final list = p.p.list != PList.none;
    final marker = switch (p.p.list) { PList.bullet => '•', PList.number => '$number.', PList.none => null };
    final start = list ? math.max(p.p.indStart, 720) : p.p.indStart;
    final hang = list ? 360 : 0;
    return Directionality(
      textDirection: dir,
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: (f) {
          if (_want != null && !identical(_want, p)) return;
          if (f && (_pos.block != pos.block || _pos.cell != pos.cell || _pos.para != pos.para)) setState(() => _pos = pos);
        },
        child: Padding(
          padding: EdgeInsetsDirectional.only(
            start: (list ? start - hang : start) * _k,
            end: p.p.indEnd * _k,
            top: (p.p.before ?? 0) * ptScale,
            bottom: (p.p.after ?? (pos.cell >= 0 ? 0 : 4)) * ptScale,
          ),
          child: marker == null
              ? text
              : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  SizedBox(width: math.max(hang * _k, 18), child: Text(marker, style: base, softWrap: false, overflow: TextOverflow.visible)),
                  Expanded(child: text),
                ]),
        ),
      ),
    );
  }

  Widget _tableRow(int i, ETable t, int r) {
    final row = t.rows[r];
    var idx = t.rows.take(r).fold(0, (a, e) => a + e.length);
    final cols = t.cols;
    final widths = t.widths.length == cols ? t.widths : List.filled(cols, 1000);
    const line = BorderSide(color: Color(0xFF8A8A8A), width: 0.8);
    var g = 0;
    final cells = <Widget>[];
    for (var c = 0; c < row.length; c++) {
      final cell = row[c];
      final k = idx++;
      var w = 0;
      for (var x = g; x < g + cell.span && x < cols; x++) {
        w += widths[x];
      }
      g += cell.span;
      final on = _pos.block == i && _pos.cell == k;
      cells.add(Expanded(
        flex: math.max(1, w),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _focusPara(cell.paras.last, cell.paras.last.text.length),
          child: Container(
            key: Key('cell_${i}_$k'),
            decoration: BoxDecoration(
              color: cell.shade == null ? null : hexColor(cell.shade!),
              border: BorderDirectional(
                start: line,
                top: cell.vMerge == 'continue' ? BorderSide.none : line,
                end: c == row.length - 1 ? line : BorderSide.none,
                bottom: r == t.rows.length - 1 ? line : BorderSide.none,
              ),
            ),
            foregroundDecoration: on ? BoxDecoration(border: Border.all(color: Theme.of(context).colorScheme.primary, width: 1.6)) : null,
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (var j = 0; j < cell.paras.length; j++) _paraView(cell.paras[j], EdPos(i, cell: k, para: j)),
            ]),
          ),
        ),
      ));
    }
    return Padding(
      padding: EdgeInsets.only(top: r == 0 ? 6 : 0, bottom: r == t.rows.length - 1 ? 6 : 0),
      child: Directionality(
        textDirection: t.rtl ? TextDirection.rtl : TextDirection.ltr,
        child: IntrinsicHeight(child: Row(key: r == 0 ? Key('table_$i') : null, crossAxisAlignment: CrossAxisAlignment.stretch, children: cells)),
      ),
    );
  }
}

/// فقرة معروضة بلا تحرير، واللمسة ترجع مكان الحرف الملموس حتى يدخل المؤشر بمكانه من أول لمسة.
class _StaticPara extends StatefulWidget {
  const _StaticPara({required this.spans, required this.style, required this.align, required this.dir, required this.onTap});
  final List<InlineSpan> spans;
  final TextStyle style;
  final TextAlign align;
  final TextDirection dir;
  final void Function(int offset) onTap;

  @override
  State<_StaticPara> createState() => _StaticParaState();
}

class _StaticParaState extends State<_StaticPara> {
  final _k = GlobalKey();

  @override
  Widget build(BuildContext context) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (d) {
          final o = _k.currentContext?.findRenderObject();
          var at = 0;
          if (o is RenderParagraph) at = o.getPositionForOffset(o.globalToLocal(d.globalPosition)).offset - 1;
          widget.onTap(at < 0 ? 0 : at);
        },
        child: RichText(
          key: _k,
          textAlign: widget.align,
          textDirection: widget.dir,
          textScaler: MediaQuery.textScalerOf(context),
          strutStyle: StrutStyle.disabled,
          text: TextSpan(style: widget.style, children: widget.spans),
        ),
      );
}

class _RulerPainter extends CustomPainter {
  _RulerPainter(this.textTw, this.k, this.pad, this.rtl, this.color, this.bg);
  final int textTw;
  final double k, pad;
  final bool rtl;
  final Color color, bg;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..strokeWidth = 0.8;
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(pad, 9, textTw * k, 14), const Radius.circular(3)), Paint()..color = bg);
    final cm = (textTw / twPerCm).floor();
    // على الشاشات الضيقة: رقم لكل سنتيمترين
    final step = twPerCm * k < 14 ? 2 : 1;
    for (var i = 1; i < cm * 2 + 2; i++) {
      final tw = i * twPerCm / 2;
      if (tw > textTw) break;
      final x = rtl ? size.width - pad - tw * k : pad + tw * k;
      if (i.isEven && (i ~/ 2) % step == 0) {
        final tp = TextPainter(text: TextSpan(text: '${i ~/ 2}', style: TextStyle(fontSize: 9, color: color, fontFamily: uiFont)), textDirection: TextDirection.ltr)..layout();
        tp.paint(canvas, Offset(x - tp.width / 2, 16 - tp.height / 2));
        tp.dispose();
      } else {
        canvas.drawLine(Offset(x, 14), Offset(x, 18), p);
      }
    }
  }

  @override
  bool shouldRepaint(_RulerPainter o) => o.textTw != textTw || o.k != k || o.pad != pad || o.rtl != rtl || o.color != color || o.bg != bg;
}
