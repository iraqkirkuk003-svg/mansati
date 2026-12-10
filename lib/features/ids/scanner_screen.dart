import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/convert/pdf_builder.dart';
import '../common/output.dart';
import 'scan_editor.dart';

/// الماسح: صفحة أو أكثر، إطار تلقائي، وضوح، ويطلع PDF أو صور.
class ScannerScreen extends StatefulWidget {
  const ScannerScreen({super.key});
  @override
  State<ScannerScreen> createState() => _ScannerScreenState();
}

class _ScannerScreenState extends State<ScannerScreen> {
  final _pages = <Uint8List>[];

  Future<void> _add() async {
    final got = await acquireImage(context);
    if (got == null || !mounted) return;
    final out = await Navigator.push<Uint8List>(
      context,
      MaterialPageRoute(builder: (_) => ScanEditor(bytes: got.$1, alreadyCropped: got.$2, outWidthPx: null)),
    );
    if (out != null) setState(() => _pages.add(out));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('الماسح')),
      floatingActionButton: FloatingActionButton.extended(
        icon: const Icon(Icons.document_scanner_rounded),
        label: Text(_pages.isEmpty ? 'مسح صفحة' : 'صفحة ثانية'),
        onPressed: _add,
      ),
      body: _pages.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'صور الورقة أو البطاقة: الماسح يكتشف الحواف وحده، يعدل الميلان، ويوضح الكتابة.\n'
                  'تگدر تمسح عدة صفحات وتطلعها PDF واحد.',
                  textAlign: TextAlign.center,
                  style: TextStyle(height: 1.8),
                ),
              ),
            )
          : Column(children: [
              Expanded(
                child: ReorderableListView.builder(
                  padding: const EdgeInsets.all(8),
                  itemCount: _pages.length,
                  onReorder: (a, b) => setState(() {
                    if (b > a) b--;
                    _pages.insert(b, _pages.removeAt(a));
                  }),
                  itemBuilder: (context, i) => Card(
                    key: ValueKey(_pages[i].hashCode ^ i),
                    child: ListTile(
                      leading: SizedBox(width: 56, height: 72, child: Image.memory(_pages[i], fit: BoxFit.cover)),
                      title: Text('صفحة ${i + 1}'),
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        IconButton(icon: const Icon(Icons.delete_outline_rounded), onPressed: () => setState(() => _pages.removeAt(i))),
                        ReorderableDragStartListener(index: i, child: const Icon(Icons.drag_handle_rounded)),
                      ]),
                    ),
                  ),
                ),
              ),
              SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 80),
                  child: Row(children: [
                    Expanded(
                      child: FilledButton.icon(
                        icon: const Icon(Icons.picture_as_pdf_rounded),
                        label: const Text('حفظ PDF'),
                        onPressed: () async {
                          final pdf = await imagesToPdf(_pages, fit: ImageFit.a4Contain);
                          if (context.mounted) await deliverOutputs(context, [('مسح ضوئي (${_pages.length} صفحة).pdf', pdf)]);
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton.tonalIcon(
                        icon: const Icon(Icons.image_rounded),
                        label: const Text('حفظ صور'),
                        onPressed: () => deliverOutputs(context, [
                          for (var i = 0; i < _pages.length; i++) ('مسح ضوئي ${i + 1}.jpg', _pages[i]),
                        ]),
                      ),
                    ),
                  ]),
                ),
              ),
            ]),
    );
  }
}
