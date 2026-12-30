import 'package:flutter/material.dart';

import '../../core/file_kind.dart';
import '../common/pick.dart';
import '../common/recent_files.dart';
import 'print_options_screen.dart';

/// الطباعة: أي ملف (PDF، وورد، إكسل، بوربوينت، صورة، نص) مع اختيار الصفحات والورق والهوامش والألوان والنسخ.
class PrintScreen extends StatelessWidget {
  const PrintScreen({super.key});

  Future<void> _go(BuildContext context) async {
    final f = await pickStoredFiles(context, multiple: false, title: 'اختر الملف للطباعة');
    if (f.isEmpty || !context.mounted) return;
    await printFile(context, f.first);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('الطباعة')),
        body: StartPanel(
          icon: Icons.print_rounded,
          title: 'اطبع أي ملف',
          text: 'PDF، وورد، إكسل، بوربوينت، صورة، أو نص، ومعاينة قبل الطباعة.',
          action: 'اختر ملفاً',
          actionKey: const Key('print_pick_file'),
          onAction: () => _go(context),
          kinds: {for (final k in FileKind.values) if (k.printable) k},
          onFile: (f) => printFile(context, f),
          points: const [
            (Icons.checklist_rounded, 'صفحات تختارها أو كلها'),
            (Icons.table_view_rounded, 'أوراق ونطاق خلايا من إكسل'),
            (Icons.straighten_rounded, 'حجم الورق والهوامش والاتجاه'),
            (Icons.contrast_rounded, 'ألوان أو أبيض وأسود'),
          ],
        ),
      );
}
