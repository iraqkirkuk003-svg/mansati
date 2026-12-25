import 'package:flutter/material.dart';

import '../../core/convert/conversions.dart';
import '../../core/file_kind.dart';
import '../../core/file_store.dart';
import '../common/output.dart';
import '../common/pick.dart';

/// قسم المحوّل: يختار ملفات ويعرض التحويلات المتاحة حسب نوعها.
class ConverterScreen extends StatefulWidget {
  const ConverterScreen({super.key});

  @override
  State<ConverterScreen> createState() => _ConverterScreenState();
}

IconData _iconFor(String id) {
  final to = id.split('_')[1];
  switch (to) {
    case 'pdf':
      return Icons.picture_as_pdf_rounded;
    case 'docx':
      return Icons.description_rounded;
    case 'xlsx':
      return Icons.grid_on_rounded;
    case 'pptx':
      return Icons.slideshow_rounded;
    case 'csv':
      return Icons.table_rows_rounded;
    case 'png':
      return Icons.image_rounded;
    default:
      return Icons.notes_rounded;
  }
}

class _ConverterScreenState extends State<ConverterScreen> {
  List<StoredFile> _files = [];

  Future<void> _pick() async {
    final f = await pickStoredFiles(context, title: 'اختر ملفاً أو أكثر للتحويل');
    if (f.isNotEmpty) setState(() => _files = f);
  }

  // نفس التحويلات الي تنفحص بالاختبارات (lib/core/convert/conversions.dart)
  List<Conversion> _options() => conversionsFor({for (final f in _files) f.kind});

  Future<void> _run(Conversion c) async {
    final files = [for (final f in _files) (name: f.name, path: f.path)];
    // بالنسبة (صفحة من كذا) والإلغاء، ويكمل بالخلفية
    final res = await runTask(context, 'جارٍ التحويل...', (task) async {
      conversionProgress = (f, t) {
        task.check();
        task.fraction(f, t);
      };
      try {
        return await c.run(files);
      } finally {
        conversionProgress = null;
      }
    });
    if (res != null && mounted) {
      await deliverOutputs(context, res, title: 'اكتمل التحويل ✅', op: 'تحويل: ${c.label}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final options = _options();
    final kinds = {for (final f in _files) f.kind};
    final mixed = kinds.length > 1 && !(kinds.length == 1 && kinds.first == FileKind.image);
    final legacy = kinds.contains(FileKind.legacyOffice);
    return Scaffold(
      appBar: AppBar(title: const Text('المحوّل')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          FilledButton.icon(
            onPressed: _pick,
            icon: const Icon(Icons.add_rounded),
            label: Text(_files.isEmpty ? 'اختر ملفات' : 'تغيير الملفات'),
          ),
          const SizedBox(height: 12),
          for (final f in _files)
            ListTile(
              dense: true,
              leading: Icon(f.kind.icon, color: f.kind.color),
              title: Text(prettyName(f.name), maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(f.kind.label),
            ),
          if (_files.isNotEmpty) const Divider(),
          if (legacy)
            const _Note('صيغ وورد وبوربوينت القديمة (doc / ppt) لا تُحوَّل على الهاتف أو اللابتوب دون أوفيس. '
                'افتحها في وورد أو بوربوينت واحفظها بالصيغة الحديثة (docx / pptx) ثم حوّلها هنا. (الإكسل القديم xls مدعوم)'),
          if (mixed && !legacy)
            const _Note('اخترت أنواعاً مختلفة. اختر ملفات من نوع واحد لتظهر التحويلات المناسبة.'),
          if (_files.isNotEmpty && options.isEmpty && !mixed && !legacy)
            const _Note('لا يوجد تحويل متاح لهذا النوع حالياً.'),
          for (final o in options)
            Card(
              child: ListTile(
                leading: Icon(_iconFor(o.id)),
                title: Text(o.label),
                trailing: const Icon(Icons.chevron_left_rounded, textDirection: TextDirection.ltr),
                onTap: () => _run(o),
              ),
            ),
          if (_files.isEmpty)
            const _Note('التحويلات المتاحة:\n'
                '• وورد ← إكسل، بوربوينت، PDF، نص\n'
                '• إكسل (xlsx و xls) ← وورد، بوربوينت، PDF، CSV\n'
                '• بوربوينت ← وورد، إكسل، PDF، نص\n'
                '• PDF ← وورد، إكسل، بوربوينت، صور، نص (والـ PDF المصوّر ← إكسل أو وورد بالذكاء)\n'
                '• صورة فيها كتابة أو جدول ← وورد، إكسل، بوربوينت (يحتاج إنترنت)\n'
                '• صور ← PDF\n• CSV ← إكسل، وورد، بوربوينت، PDF\n• نص ← وورد، إكسل، بوربوينت، PDF\n\n'
                'وأدوات PDF (دمج، تقسيم، تدوير، ترتيب) في قسم "أدوات PDF".'),
        ],
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Text(text, style: const TextStyle(height: 1.7)),
      );
}
