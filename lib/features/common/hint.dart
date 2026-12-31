import 'package:flutter/material.dart';

/// سطر أحمر يوضح ليش الزر مطفي (null = ما يطلع شي).
class BlockedReason extends StatelessWidget {
  const BlockedReason(this.reason, {super.key});
  final String? reason;

  @override
  Widget build(BuildContext context) {
    if (reason == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Text(
        reason!,
        textAlign: TextAlign.center,
        style: TextStyle(color: Theme.of(context).colorScheme.error, fontWeight: FontWeight.w700, height: 1.5),
      ),
    );
  }
}

/// شاشة فارغة واضحة: أيقونة + عنوان + شرح قصير + زر اختياري.
class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, this.hint, this.action, this.onAction});
  final IconData icon;
  final String title;
  final String? hint;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(color: cs.primaryContainer, shape: BoxShape.circle),
            child: Icon(icon, size: 40, color: cs.onPrimaryContainer),
          ),
          const SizedBox(height: 14),
          Text(title, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium),
          if (hint != null) ...[
            const SizedBox(height: 6),
            Text(hint!,
                textAlign: TextAlign.center,
                style: TextStyle(color: cs.onSurfaceVariant, height: 1.6)),
          ],
          if (action != null && onAction != null) ...[
            const SizedBox(height: 14),
            FilledButton.tonal(onPressed: onAction, child: Text(action!)),
          ],
        ]),
      ),
    );
  }
}

/// بريد إلكتروني في سطر واحد دائماً: الطويل يصغر حتى يسع، ولا ينكسر حرف منه إلى سطر ثانٍ.
class EmailText extends StatelessWidget {
  const EmailText(this.email, {super.key, this.style, this.center = false});
  final String email;
  final TextStyle? style;
  final bool center;

  @override
  Widget build(BuildContext context) => FittedBox(
        fit: BoxFit.scaleDown,
        alignment: center ? Alignment.center : AlignmentDirectional.centerStart,
        child: Text(email, textDirection: TextDirection.ltr, maxLines: 1, softWrap: false, style: style),
      );
}
