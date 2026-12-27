import 'package:flutter/material.dart';

import '../../core/errors.dart';
import 'archive_ctx.dart';

/// تنبيه: نماذج ما انكتبت (ملف مفتوح ببرنامج ثاني…). البيانات محفوظة؛ «إعادة» تكتبها من جديد،
/// وهي تنعاد وحدها هم بكل حفظ جاي.
class FormsIssueBanner extends StatefulWidget {
  const FormsIssueBanner({super.key, required this.ctx});
  final ArchiveCtx ctx;

  @override
  State<FormsIssueBanner> createState() => _FormsIssueBannerState();
}

class _FormsIssueBannerState extends State<FormsIssueBanner> {
  bool _busy = false;

  Future<void> _retry() async {
    if (_busy) return;
    setState(() => _busy = true);
    final m = ScaffoldMessenger.of(context);
    try {
      await widget.ctx.commit();
      m.showSnackBar(SnackBar(content: Text(widget.ctx.unwritten.isEmpty ? 'انكتبت كل النماذج' : 'لساته بعض النماذج ما انكتبت')));
    } catch (e) {
      m.showSnackBar(SnackBar(content: Text('تعذّر: ${friendlyError(e)}')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: widget.ctx.formsIssue,
      builder: (context, _, __) {
        final u = widget.ctx.unwritten;
        if (u.isEmpty) return const SizedBox.shrink();
        final cs = Theme.of(context).colorScheme;
        return Card(
          key: const Key('archive_forms_issue'),
          color: cs.errorContainer,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('بعض النماذج ما انكتبت (البيانات محفوظة)', style: TextStyle(fontWeight: FontWeight.w700, color: cs.onErrorContainer)),
              const SizedBox(height: 4),
              Text([...u.values.take(3), if (u.length > 3) '… و${u.length - 3} ثانية'].join('\n'), style: TextStyle(color: cs.onErrorContainer)),
              const SizedBox(height: 8),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: FilledButton.icon(
                  key: const Key('archive_forms_retry'),
                  onPressed: _busy ? null : _retry,
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('إعادة'),
                ),
              ),
            ]),
          ),
        );
      },
    );
  }
}
