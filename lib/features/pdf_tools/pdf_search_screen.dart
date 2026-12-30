import 'package:flutter/material.dart';

import '../../core/archive/archive_text.dart' show showNumber;
import '../../core/convert/pdf_tools.dart' show pdfToText;
import '../../core/errors.dart';
import '../../core/pdf/pdf_pages.dart';

/// البحث داخل PDF: يقرأ نص كل الصفحات مرة واحدة، ثم يعرض كل سطر فيه الكلمة.
/// يتجاهل التشكيل والهمزات والتاء المربوطة، ويقبل الأرقام العربية والغربية.
/// الضغط على النتيجة يرجع رقم الصفحة (من 0) لمن فتح الشاشة.
class PdfSearchScreen extends StatefulWidget {
  const PdfSearchScreen({super.key, required this.path, required this.name, this.initialQuery = ''});
  final String path, name, initialQuery;

  @override
  State<PdfSearchScreen> createState() => _PdfSearchScreenState();
}

class _PdfSearchScreenState extends State<PdfSearchScreen> {
  late final _q = TextEditingController(text: widget.initialQuery);
  List<String>? _pages;
  String? _error;
  List<SearchHit> _hits = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final p = await pdfToText(widget.path);
      if (!mounted) return;
      setState(() {
        _pages = p;
        _hits = searchPages(p, _q.text);
      });
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    }
  }

  void _search(String v) {
    if (_pages != null) setState(() => _hits = searchPages(_pages!, v));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final pages = _pages;
    final noText = pages != null && pages.every((p) => p.trim().isEmpty);
    return Scaffold(
      appBar: AppBar(title: Text('البحث في ${widget.name}', maxLines: 1, overflow: TextOverflow.ellipsis)),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
          child: TextField(
            key: const Key('pdf_search_field'),
            controller: _q,
            autofocus: true,
            textInputAction: TextInputAction.search,
            onChanged: _search,
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: 'اكتب كلمة أو جملة أو رقماً'),
          ),
        ),
        if (pages != null && _q.text.trim().isNotEmpty && !noText)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: Text(
                _hits.isEmpty ? 'لا توجد نتائج' : '${showNumber('${_hits.length}')} نتيجة في ${showNumber('${_hits.map((h) => h.page).toSet().length}')} صفحة',
                key: const Key('pdf_search_count'),
                style: TextStyle(color: cs.onSurfaceVariant),
              ),
            ),
          ),
        Expanded(
          child: _error != null
              ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text('تعذّرت قراءة الملف: $_error')))
              : pages == null
                  ? const Center(child: CircularProgressIndicator())
                  : noText
                      ? const Center(
                          child: Padding(
                            padding: EdgeInsets.all(24),
                            child: Text('هذا الملف مصوَّر ولا يحتوي على نص. حوّله أولاً بأداة «التعرف الضوئي (OCR)» ثم ابحث في الناتج.',
                                textAlign: TextAlign.center, style: TextStyle(height: 1.7)),
                          ),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                          itemCount: _hits.length,
                          separatorBuilder: (_, i) => const Divider(height: 1),
                          itemBuilder: (_, i) {
                            final h = _hits[i];
                            return ListTile(
                              key: Key('pdf_hit_$i'),
                              leading: CircleAvatar(radius: 18, child: Text(showNumber('${h.page + 1}'), style: const TextStyle(fontSize: 13))),
                              title: Text(h.context, maxLines: 2, overflow: TextOverflow.ellipsis),
                              subtitle: Text('صفحة ${showNumber('${h.page + 1}')}'),
                              onTap: () => Navigator.pop(context, h.page),
                            );
                          },
                        ),
        ),
      ]),
    );
  }
}
