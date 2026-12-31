import 'package:flutter/material.dart';

import '../../glass.dart';
import 'fill_layout.dart';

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

// ───────── تخطيط الحاسبة (الشاشات العريضة) ─────────

/// من هذا العرض وفوك (لابتوب، تابلت بالعرض): الشاشة تنقسم ولوحاتها تتوزع حتى ما تبقى مساحات فارغة.
const wideLayoutWidth = 1000.0;

/// شاشة أداة: بالهاتف قائمة وحدة (الأزرار وبعدها النتائج)، وبالحاسبة لوحة جانبية للأزرار والخيارات
/// وباقي الشاشة للملفات والنتائج (أو [empty] إذا ماكو شي بعد).
class WideSplit extends StatelessWidget {
  const WideSplit({super.key, required this.side, required this.main, this.empty, this.sideWidth = 400});
  final List<Widget> side;
  final List<Widget> main;
  final Widget? empty;
  final double sideWidth;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        if (box.maxWidth < wideLayoutWidth) {
          return ListView(padding: const EdgeInsets.all(16), children: [...side, ...main, if (main.isEmpty && empty != null) empty!]);
        }
        final cs = Theme.of(context).colorScheme;
        return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(
            width: sideWidth,
            // Material (مو ColoredBox): خلفية الأسطر وتموّج الضغط يبين
            child: Material(
              color: glassColor(context, cs.surfaceContainerLow),
              child: ListView(padding: const EdgeInsets.all(16), children: side),
            ),
          ),
          VerticalDivider(width: 1, color: cs.outlineVariant.withValues(alpha: 0.5)),
          Expanded(
            child: main.isEmpty && empty != null
                ? empty!
                : ListView(padding: const EdgeInsets.fromLTRB(20, 16, 20, 24), children: main),
          ),
        ]);
      });
}

/// بطاقات بعرض متساوي تملي السطر (عدد الأعمدة حسب العرض)؛ بالشاشة الضيقة وحدة تحت الثانية.
class TileGrid extends StatelessWidget {
  const TileGrid({super.key, required this.children, this.minWidth = 300, this.gap = 12, this.even = false});
  final List<Widget> children;
  final double minWidth;
  final double gap;

  /// بطاقات السطر بارتفاع واحد، والأسطر كلها ممتلئة (لبطاقات الشرح والأدوات البسيطة).
  final bool even;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        // بطاقات أقل من الأعمدة: تتوسع وتملي السطر (ما يبقى فراغ بطرف السطر)
        final cols = ((box.maxWidth + gap) / (minWidth + gap)).floor().clamp(1, children.isEmpty ? 1 : children.length.clamp(1, 6));
        if (cols == 1) {
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (var i = 0; i < children.length; i++) ...[if (i > 0) SizedBox(height: gap / 2), children[i]],
          ]);
        }
        if (even) {
          final rows = balancedRows(children.length, cols);
          var i = 0;
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (var r = 0; r < rows.length; r++) ...[
              if (r > 0) SizedBox(height: gap),
              IntrinsicHeight(
                child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  for (var k = 0; k < rows[r]; k++) ...[if (k > 0) SizedBox(width: gap), Expanded(child: children[i++])],
                ]),
              ),
            ],
          ]);
        }
        final w = (box.maxWidth - gap * (cols - 1)) / cols;
        return Wrap(spacing: gap, runSpacing: gap, children: [for (final c in children) SizedBox(width: w, child: c)]);
      });
}

/// لوحة شرح بالمساحة الرئيسية لما ماكو ملفات بعد: أيقونة كبيرة وعنوان، وتحتها بطاقات الشرح شبكة.
class EmptyPanel extends StatelessWidget {
  const EmptyPanel({super.key, required this.icon, required this.title, this.subtitle, this.cards = const [], this.action});
  final IconData icon;
  final String title;
  final String? subtitle;
  final List<Widget> cards;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final items = <Widget>[
      Center(
        child: Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(color: cs.primaryContainer, shape: BoxShape.circle),
          child: Icon(icon, size: 40, color: cs.onPrimaryContainer),
        ),
      ),
      const SizedBox(height: 12),
      Text(title, textAlign: TextAlign.center, style: tt.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
      if (subtitle != null) ...[
        const SizedBox(height: 6),
        Text(subtitle!, textAlign: TextAlign.center, style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant, height: 1.6)),
      ],
      if (action != null) ...[const SizedBox(height: 14), Center(child: action!)],
      if (cards.isNotEmpty) ...[const SizedBox(height: 22), TileGrid(minWidth: 230, even: true, children: cards)],
    ];
    // داخل قائمة (الهاتف) عمود عادي؛ بمساحة محدودة (الحاسبة) قائمة تنزل لحالها
    return LayoutBuilder(
      builder: (context, box) => box.hasBoundedHeight
          // لوحة واحدة بحافة تملأ المساحة، ومحتواها في الوسط
          ? Padding(
              padding: const EdgeInsets.all(16),
              child: Container(
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: cs.primary.withValues(alpha: 0.28)),
                  gradient: LinearGradient(
                      begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [cs.primary.withValues(alpha: 0.08), cs.primary.withValues(alpha: 0.015)]),
                ),
                child: LayoutBuilder(
                  builder: (context, b) => SingleChildScrollView(
                    padding: const EdgeInsets.all(24),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(minHeight: b.maxHeight > 48 ? b.maxHeight - 48 : 0),
                      child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.stretch, children: items),
                    ),
                  ),
                ),
              ),
            )
          : Padding(padding: const EdgeInsets.symmetric(vertical: 12), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: items)),
    );
  }
}

/// بطاقة شرح صغيرة (أيقونة، عنوان، سطر).
class InfoTile extends StatelessWidget {
  const InfoTile({super.key, required this.icon, required this.title, this.text});
  final IconData icon;
  final String title;
  final String? text;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, color: cs.primary),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
              if (text != null) ...[
                const SizedBox(height: 3),
                Text(text!, style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.5)),
              ],
            ]),
          ),
        ]),
      ),
    );
  }
}

/// بطاقة أداة (أيقونة، عنوان، شرح): بالهاتف سطر، وبالحاسبة بطاقة بشبكة [TileGrid].
class ToolCard extends StatelessWidget {
  const ToolCard({super.key, required this.icon, required this.title, this.subtitle, this.onTap, this.trailing});
  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback? onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 76),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: cs.primaryContainer, borderRadius: BorderRadius.circular(14)),
                child: Icon(icon, size: 26, color: cs.onPrimaryContainer),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
                  if (subtitle != null) ...[
                    const SizedBox(height: 3),
                    Text(subtitle!, style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.5)),
                  ],
                ]),
              ),
              trailing ?? Icon(Icons.chevron_left_rounded, color: cs.onSurfaceVariant, textDirection: TextDirection.ltr),
            ]),
          ),
        ),
      ),
    );
  }
}

/// صفحة مجموعات (إعدادات، مرجع): بالحاسبة عمودين جنب بعض (المجموعات تتوزع بالتناوب)، وبالهاتف قائمة وحدة.
class WideColumns extends StatelessWidget {
  const WideColumns({super.key, required this.children, this.minColWidth = 560, this.padding = const EdgeInsets.fromLTRB(12, 4, 12, 28)});
  final List<Widget> children;
  final double minColWidth;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final n = box.maxWidth < wideLayoutWidth ? 1 : (box.maxWidth / minColWidth).floor().clamp(1, 2);
        if (n == 1) return ListView(padding: padding, children: children);
        final cols = [for (var c = 0; c < n; c++) [for (var i = c; i < children.length; i += n) children[i]]];
        return ListView(padding: padding, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (var c = 0; c < n; c++) ...[
              if (c > 0) const SizedBox(width: 14),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: cols[c])),
            ],
          ]),
        ]);
      });
}

/// يحذف عنصراً من قائمة ويعرض «تراجع» يعيده إلى مكانه نفسه (التراجع خطوة خطوة في كل الشاشات).
void removeWithUndo<T>(BuildContext context, List<T> list, int index, VoidCallback refresh, {String message = 'أُزيل من القائمة'}) {
  if (index < 0 || index >= list.length) return;
  final item = list.removeAt(index);
  refresh();
  final m = ScaffoldMessenger.maybeOf(context);
  m?.hideCurrentSnackBar();
  m?.showSnackBar(SnackBar(
    content: Text(message),
    action: SnackBarAction(
      label: 'تراجع',
      onPressed: () {
        list.insert(index.clamp(0, list.length), item);
        refresh();
      },
    ),
  ));
}

/// زر داخل الشريط العلوي: وهو معطّل يبقى مرئياً فوق الشريط الأسود في الشكل الفحمي (لونه يُؤخذ من كتابة الشريط لا من لون الصفحة).
class OnBar extends StatelessWidget {
  const OnBar({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context), bar = t.appBarTheme;
    if (bar.foregroundColor == null) return child;
    return Theme(
      data: t.copyWith(colorScheme: t.colorScheme.copyWith(onSurface: bar.foregroundColor, primary: bar.actionsIconTheme?.color)),
      // Theme يعيد لون الأيقونات إلى لون الصفحة: يبقى لون الشريط
      child: IconTheme(data: IconTheme.of(context), child: child),
    );
  }
}
