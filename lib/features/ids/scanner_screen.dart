import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../common/ui.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/convert/pdf_builder.dart';
import '../../core/file_store.dart';
import '../common/output.dart';
import 'scan_editor.dart';
import '../../core/errors.dart';

/// الماسح: صفحة أو أكثر، إطار تلقائي، وضوح، ويطلع PDF أو صور، ومشاركة مباشرة.
class ScannerScreen extends StatefulWidget {
  const ScannerScreen({super.key, this.initialPages = const []});

  /// صفحات جاهزة (للتجارب أو لما تنفتح من مكان ثاني).
  final List<Uint8List> initialPages;
  @override
  State<ScannerScreen> createState() => _ScannerScreenState();
}

/// صفحة بمعرّف ثابت (حتى لو نفس الصورة انضافت مرتين ما يصير تعارض بالترتيب).
class _Page {
  _Page(this.bytes) : id = _next++;
  static int _next = 0;
  Uint8List bytes;
  final int id;
}

class _ScannerScreenState extends State<ScannerScreen> {
  late final _pages = <_Page>[for (final b in widget.initialPages) _Page(b)];
  bool _busy = false;

  /// شكل الناتج للمشاركة والحفظ: PDF واحد، أو صور عادية (صورة لكل صفحة).
  bool _asPdf = true;

  bool get _android => !kIsWeb && Platform.isAndroid;

  /// مسح جديد: بالهاتف يفتح ماسح Google لعدة صفحات مباشرة، باللابتوب يختار صور ويضبط إطارها.
  Future<void> _scan() async {
    if (_android) {
      final pages = await scanPagesAuto(context);
      if (pages.isNotEmpty && mounted) setState(() => _pages.addAll(pages.map(_Page.new)));
      return;
    }
    await _addImages();
  }

  /// إضافة صورة أو أكثر من المعرض/الملفات، وكل وحدة تنضبط (إطار تلقائي + وضوح).
  Future<void> _addImages() async {
    final imgs = await pickImagesMulti(context);
    for (var i = 0; i < imgs.length; i++) {
      if (!mounted) return;
      final out = await Navigator.push<Uint8List>(
        context,
        MaterialPageRoute(
          builder: (_) => ScanEditor(
            bytes: imgs[i],
            outWidthPx: null,
            title: imgs.length > 1 ? 'صورة ${i + 1} من ${imgs.length}' : 'ضبط الإطار والوضوح',
          ),
        ),
      );
      if (out != null && mounted) setState(() => _pages.add(_Page(out)));
    }
  }

  /// تعديل صفحة موجودة (الوضوح، التدوير، الإطار).
  Future<void> _edit(int i) async {
    final out = await Navigator.push<Uint8List>(
      context,
      MaterialPageRoute(builder: (_) => ScanEditor(bytes: _pages[i].bytes, alreadyCropped: true, outWidthPx: null)),
    );
    if (out != null && mounted) setState(() => _pages[i].bytes = out);
  }

  String get _pdfName => 'مسح ضوئي (${_pages.length} صفحة).pdf';

  Future<Uint8List> _pdf() => imagesToPdf([for (final p in _pages) p.bytes], fit: ImageFit.a4Contain);

  List<(String, Uint8List)> get _images => [
        for (var i = 0; i < _pages.length; i++) ('مسح ضوئي ${i + 1}.jpg', _pages[i].bytes),
      ];

  /// مشاركة مباشرة (واتساب، تلغرام...) بدون خطوات، بالشكل المختار، وتنحفظ نسخة بنيكسا.
  Future<void> _share() async {
    setState(() => _busy = true);
    try {
      final store = await FileStore.instance();
      final box = context.findRenderObject() as RenderBox?;
      final files = _asPdf
          ? [await store.add(_pdfName, await _pdf())]
          : [for (final (n, b) in _images) await store.add(n, b)];
      await SharePlus.instance.share(ShareParams(
        files: [for (final f in files) XFile(f.path)],
        fileNameOverrides: [for (final f in files) f.name],
        sharePositionOrigin: box == null ? null : box.localToGlobal(Offset.zero) & box.size,
      ));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذّرت المشاركة: ${friendlyError(e)}')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    try {
      final out = _asPdf ? [(_pdfName, await _pdf())] : _images;
      if (mounted) await deliverOutputs(context, out);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذّر الحفظ: ${friendlyError(e)}')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final has = _pages.isNotEmpty;
    return Scaffold(
      appBar: AppBar(
        title: const Text('الماسح'),
        actions: [
          if (has)
            IconButton(
              tooltip: 'مشاركة',
              icon: const Icon(Icons.share_rounded),
              onPressed: _busy ? null : _share,
            ),
        ],
      ),
      body: LayoutBuilder(builder: (context, box) {
        final wide = box.maxWidth >= wideLayoutWidth;
        final content = !has
              ? (wide
                  ? const EmptyPanel(
                      icon: Icons.document_scanner_rounded,
                      title: 'الماسح',
                      subtitle: 'صوّر الورقة أو البطاقة، أو ضيف صور من الجهاز.',
                      cards: [
                        InfoTile(icon: Icons.crop_free_rounded, title: 'الحواف والميلان', text: 'يكتشف الحواف ويصحح الميلان تلقائياً'),
                        InfoTile(icon: Icons.contrast_rounded, title: 'وضوح الكتابة', text: 'يوضح الكتابة، وتعدّل الوضوح والإطار لكل صفحة'),
                        InfoTile(icon: Icons.picture_as_pdf_rounded, title: 'PDF أو صور', text: 'عدة صفحات بـ PDF واحد، أو مشاركتها مباشرة'),
                      ],
                    )
                  : const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      'صوّر الورقة أو البطاقة: يكتشف الماسح الحواف تلقائياً، ويصحح الميلان، ويوضح الكتابة.\n'
                      'يمكنك مسح عدة صفحات أو إضافة صور من المعرض، وإخراجها PDF واحداً أو مشاركتها مباشرة.',
                      textAlign: TextAlign.center,
                      style: TextStyle(height: 1.8),
                    ),
                  ),
                ))
              : ReorderableListView.builder(
                  padding: const EdgeInsets.all(8),
                  itemCount: _pages.length,
                  onReorder: (a, b) => setState(() {
                    if (b > a) b--;
                    _pages.insert(b, _pages.removeAt(a));
                  }),
                  itemBuilder: (context, i) => Card(
                    key: ValueKey(_pages[i].id),
                    child: ListTile(
                      onTap: () => _edit(i),
                      leading: SizedBox(width: 56, height: 72, child: Image.memory(_pages[i].bytes, fit: BoxFit.cover)),
                      title: Text('صفحة ${i + 1}'),
                      subtitle: const Text('اضغط لتعديل الوضوح أو الإطار'),
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        IconButton(
                          tooltip: 'حذف',
                          icon: const Icon(Icons.delete_outline_rounded),
                          onPressed: () => removeWithUndo(context, _pages, i, () => setState(() {}), message: 'حُذفت الصفحة'),
                        ),
                        ReorderableDragStartListener(index: i, child: const Icon(Icons.drag_handle_rounded)),
                      ]),
                    ),
                  ),
                );
        final controls = SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Row(children: [
                Expanded(
                  child: FilledButton.icon(
                    icon: const Icon(Icons.document_scanner_rounded),
                    label: Text(has ? 'مسح جديد' : 'مسح صفحة'),
                    onPressed: _busy ? null : _scan,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.tonalIcon(
                    icon: const Icon(Icons.add_photo_alternate_rounded),
                    label: const Text('إضافة صورة'),
                    onPressed: _busy ? null : _addImages,
                  ),
                ),
              ]),
              if (has) ...[
                const SizedBox(height: 8),
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: true, icon: Icon(Icons.picture_as_pdf_rounded), label: Text('PDF')),
                    ButtonSegment(value: false, icon: Icon(Icons.image_rounded), label: Text('صورة عادية')),
                  ],
                  selected: {_asPdf},
                  onSelectionChanged: (v) => setState(() => _asPdf = v.first),
                ),
                const SizedBox(height: 8),
                Row(children: [
                  Expanded(
                    child: FilledButton.icon(
                      key: const Key('scan_share'),
                      icon: const Icon(Icons.share_rounded),
                      label: Text(_asPdf ? 'مشاركة PDF' : 'مشاركة الصور'),
                      onPressed: _busy ? null : _share,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.tonalIcon(
                      key: const Key('scan_save'),
                      icon: Icon(_asPdf ? Icons.picture_as_pdf_rounded : Icons.image_rounded),
                      label: Text(_asPdf ? 'حفظ PDF' : 'حفظ الصور'),
                      onPressed: _busy ? null : _save,
                    ),
                  ),
                ]),
              ],
            ]),
          ),
        );
        if (!wide) {
          return Column(children: [
            if (_busy) const LinearProgressIndicator(),
            Expanded(child: content),
            controls,
          ]);
        }
        // الحاسبة: الأزرار بلوحة جانبية، والصفحات بباقي الشاشة
        final cs = Theme.of(context).colorScheme;
        return Column(children: [
          if (_busy) const LinearProgressIndicator(),
          Expanded(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SizedBox(
                width: 380,
                child: Material(
                  color: cs.surfaceContainerLow,
                  child: SingleChildScrollView(padding: const EdgeInsets.only(top: 12), child: controls),
                ),
              ),
              VerticalDivider(width: 1, color: cs.outlineVariant.withValues(alpha: 0.5)),
              Expanded(child: content),
            ]),
          ),
        ]);
      }),
    );
  }
}
