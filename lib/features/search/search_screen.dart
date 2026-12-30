import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../common/ui.dart';

import '../../core/convert/pdf_tools.dart';
import '../../core/csv_parser.dart';
import '../../core/file_kind.dart';
import '../../core/file_store.dart';
import '../../core/normalize.dart';
import '../../core/ooxml/docx_parser.dart';
import '../../core/ooxml/pptx_parser.dart';
import '../../core/ooxml/spreadsheet.dart';
import '../../core/text_decode.dart';
import '../reader/reader_screen.dart';
import '../common/hint.dart';

String _extract((FileKind, Uint8List) a) {
  final (k, b) = a;
  try {
    switch (k) {
      case FileKind.word:
        return parseDocx(b).plainText;
      case FileKind.excel:
        return parseSpreadsheet(b).sheets.expand((s) => s.rows).map((r) => r.join(' | ')).join('\n');
      case FileKind.powerpoint:
        return parsePptx(b).slides.map((s) => s.plainText).join('\n');
      case FileKind.csv:
        return parseCsv(decodeText(b)).map((r) => r.join(' | ')).join('\n');
      case FileKind.text:
        return decodeText(b);
      default:
        return '';
    }
  } catch (_) {
    return '';
  }
}

/// نص الملفات بالذاكرة حتى البحث يكون سريع.
final _cache = <String, List<String>>{};

Future<List<String>> _lines(StoredFile f) async {
  final c = _cache[f.id];
  if (c != null) return c;
  String text;
  if (f.kind == FileKind.pdf) {
    try {
      text = (await pdfToText(f.path)).join('\n');
    } catch (_) {
      text = '';
    }
  } else {
    try {
      text = await compute(_extract, (f.kind, await File(f.path).readAsBytes()));
    } catch (_) {
      return const []; // حُذف الملف أو تعذّرت قراءته الآن: لا يوقف البحث ولا يُحفظ فارغاً
    }
  }
  final lines = text.split('\n').where((l) => l.trim().isNotEmpty).toList();
  return _cache[f.id] = lines;
}

class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});
  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _Hit {
  _Hit(this.file, this.lines);
  final StoredFile file;
  final List<String> lines;
}

class _SearchScreenState extends State<SearchScreen> {
  final _c = TextEditingController();
  List<_Hit>? _hits;
  bool _busy = false;
  int _scanned = 0;

  /// رقم البحث الجاري: بحث جديد يوقف السابق، فلا تختلط نتائجهما.
  int _run = 0;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final q = compareKey(_c.text);
    if (q.isEmpty) return;
    final run = ++_run;
    final found = <_Hit>[];
    setState(() {
      _busy = true;
      _hits = found;
      _scanned = 0;
    });
    final store = await FileStore.instance();
    for (final f in store.files) {
      if (!mounted || run != _run) return;
      final hit = <String>[];
      if (compareKey(f.name).contains(q)) hit.add('(اسم الملف)');
      for (final l in await _lines(f)) {
        if (compareKey(l).contains(q)) hit.add(l.length > 160 ? '${l.substring(0, 160)}…' : l);
        if (hit.length >= 8) break;
      }
      if (!mounted || run != _run) return;
      setState(() {
        _scanned++;
        if (hit.isNotEmpty) found.add(_Hit(f, hit));
      });
    }
    if (mounted && run == _run) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final hits = _hits;
    return Scaffold(
      appBar: AppBar(title: const Text('البحث الشامل')),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: TextField(
            controller: _c,
            autofocus: true,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _search(),
            decoration: InputDecoration(
              hintText: 'اسم، رقم إحصائي، رقم هيكل، أي كلمة...',
              prefixIcon: const Icon(Icons.search_rounded),
              helperText: _busy ? 'فُحص $_scanned ملف...' : null,
              suffixIcon: IconButton(key: const Key('search_go'), tooltip: 'ابحث', icon: const Icon(Icons.arrow_forward_rounded), onPressed: _search),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
            ),
          ),
        ),
        if (_busy) LinearProgressIndicator(value: null, semanticsLabel: 'فُحص $_scanned'),
        Expanded(
          child: hits == null
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text('يبحث في كل ملفاتك في نيكسا (وورد، إكسل، PDF، بوربوينت، CSV، نصوص).\n'
                        'يتجاهل اختلاف الكتابة: حمزة = حمزه، ١٢٣ = 123.\n'
                        'للبحث داخل الصور: حوّل الصورة إلى نص أولاً من "الذكاء الاصطناعي".',
                        textAlign: TextAlign.center, style: TextStyle(height: 1.8)),
                  ),
                )
              : hits.isEmpty && !_busy
                  ? const EmptyState(
                      icon: Icons.search_off_rounded,
                      title: 'لم نجد شيئاً',
                      hint: 'جرّب كلمة أقصر أو جزءاً من الاسم أو الرقم. البحث يتجاهل اختلاف الكتابة (حمزة = حمزه).',
                    )
                  : ListView(padding: const EdgeInsets.fromLTRB(12, 0, 12, 24), children: [
                     // بالحاسبة: النتائج بطاقات بأعمدة
                     TileGrid(minWidth: 420, gap: 8, children: [
                      for (final h in hits)
                        Card(
                          margin: EdgeInsets.zero,
                          child: ListTile(
                            leading: Icon(h.file.kind.icon, color: h.file.kind.color),
                            title: Text(prettyName(h.file.name), maxLines: 1, overflow: TextOverflow.ellipsis),
                            subtitle: Text(h.lines.join('\n'), maxLines: 6, overflow: TextOverflow.ellipsis),
                            onTap: () => openStoredFile(context, h.file),
                          ),
                        ),
                     ]),
                    ]),
        ),
      ]),
    );
  }
}
