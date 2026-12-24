import 'package:flutter/material.dart';

/// قطع الواجهة الموحّدة بكل التطبيق: مجموعة خانات بعنوان، وخانة عنوانها فوكها وشرحها تحتها
/// (النص الطويل ينزل لسطر ثاني وما ينكص)، ومسافات ثابتة.

/// المسافة بين الخانات.
const fieldGap = SizedBox(height: 14);

/// مجموعة بعنوان وأيقونة وشرح، وتحتها خاناتها بمسافات ثابتة.
class FormGroup extends StatelessWidget {
  const FormGroup({super.key, required this.title, this.icon, this.subtitle, required this.children, this.trailing});
  final String title;
  final IconData? icon;
  final String? subtitle;
  final Widget? trailing;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 7),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            if (icon != null) ...[
              Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(color: cs.primaryContainer, borderRadius: BorderRadius.circular(11)),
                child: Icon(icon, size: 20, color: cs.onPrimaryContainer),
              ),
              const SizedBox(width: 10),
            ],
            Expanded(child: Text(title, style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w800))),
            if (trailing != null) trailing!,
          ]),
          if (subtitle != null) ...[
            const SizedBox(height: 6),
            Text(subtitle!, style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.55)),
          ],
          const SizedBox(height: 12),
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) fieldGap,
            children[i],
          ],
        ]),
      ),
    );
  }
}

/// خانة: عنوانها فوكها (كامل، ينزل لسطرين إذا طويل)، وشرحها تحتها كامل.
class LabeledField extends StatelessWidget {
  const LabeledField({
    super.key,
    required this.label,
    required this.controller,
    this.fieldKey,
    this.help,
    this.hint,
    this.minLines = 1,
    this.maxLines = 1,
    this.onSubmitted,
    this.onChanged,
    this.keyboardType,
  });
  final String label;
  final TextEditingController controller;
  final Key? fieldKey;
  final String? help;
  final String? hint;
  final int minLines;
  final int? maxLines;
  final ValueChanged<String>? onSubmitted;
  final ValueChanged<String>? onChanged;
  final TextInputType? keyboardType;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(label, style: tt.labelLarge?.copyWith(fontWeight: FontWeight.w700, color: cs.onSurface)),
      const SizedBox(height: 6),
      TextField(
        key: fieldKey,
        controller: controller,
        minLines: minLines,
        maxLines: maxLines,
        keyboardType: keyboardType ?? (maxLines == 1 ? null : TextInputType.multiline),
        onSubmitted: onSubmitted,
        onChanged: onChanged,
        decoration: InputDecoration(hintText: hint),
      ),
      if (help != null) ...[
        const SizedBox(height: 6),
        Text(help!, style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.55)),
      ],
    ]);
  }
}

/// صف إعداد: عنوان وشرح بجهة، والتحكم (قائمة، مفتاح…) بالجهة الثانية.
class SettingRow extends StatelessWidget {
  const SettingRow({super.key, required this.title, this.subtitle, required this.control});
  final String title;
  final String? subtitle;
  final Widget control;

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    return Row(children: [
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: tt.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
          if (subtitle != null)
            Text(subtitle!, style: tt.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant, height: 1.5)),
        ]),
      ),
      const SizedBox(width: 12),
      control,
    ]);
  }
}

/// عنوان قسم داخل صفحة طويلة.
class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.trailing});
  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
        child: Row(children: [
          Expanded(
            child: Text(text,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800, color: Theme.of(context).colorScheme.primary)),
          ),
          if (trailing != null) trailing!,
        ]),
      );
}
