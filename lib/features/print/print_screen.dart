import 'package:flutter/material.dart';

import '../common/pick.dart';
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
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('الطباعة')),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.print_rounded, size: 64),
            const SizedBox(height: 12),
            const Text(
              'اختر أي ملف (PDF، وورد، إكسل، بوربوينت، صورة، نص).\n'
              'تختار: الصفحة الحالية أو كل الصفحات أو التحديد من المصغّرات أو صفحات بالأرقام، '
              'والنص المحدد في وورد، والأوراق ونطاق الخلايا في إكسل، وحجم الورق والاتجاه والهوامش، '
              'والألوان أو الأبيض والأسود، وعدد النسخ.',
              textAlign: TextAlign.center,
              style: TextStyle(height: 1.8),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(key: const Key('print_pick_file'), icon: const Icon(Icons.folder_open_rounded), label: const Text('اختر ملفاً'), onPressed: () => _go(context)),
          ]),
        ),
      ),
    );
  }
}
