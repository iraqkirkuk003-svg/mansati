import 'package:flutter/material.dart';

/// أزرار الشاشات الرئيسية بشكل واحد (طلب عباس 1 يناير 2027): الحفظ أخضر في شريط مرفوع لا يضيع أسفل الشاشة،
/// والإضافة بلاطات متساوية بجانب بعضها.

const saveGreen = Color(0xFF1A7A3C);

/// زر الحفظ أو الترحيل الأخضر. المعطّل يبقى باهتاً.
ButtonStyle saveFilled(BuildContext context) => FilledButton.styleFrom(
      backgroundColor: saveGreen,
      foregroundColor: Colors.white,
      minimumSize: const Size(64, 54),
      textStyle: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
    ).copyWith(
      iconColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.disabled) ? null : Colors.white),
      iconSize: const WidgetStatePropertyAll(24),
      side: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.disabled) ? null : const BorderSide(color: Color(0xFF7FD79F), width: 1.4)),
    );

/// شريط مرفوع أسفل الشاشة: سطر توضيح (اختياري) وفوقه حد وظل يفصلانه عن الصفحة، والزر بعرضه.
/// [compact] مع لوحة المفاتيح: التوضيح والزر بسطر واحد.
class SaveBar extends StatelessWidget {
  const SaveBar({super.key, required this.button, this.info, this.compact = false, this.maxWidth = double.infinity});
  final Widget button;
  final Widget? info;
  final bool compact;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, i = info;
    final row = compact || maxWidth.isFinite;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        border: Border(top: BorderSide(color: cs.outlineVariant)),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.28), blurRadius: 12, offset: const Offset(0, -3))],
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(12, compact ? 5 : 9, 12, compact ? 5 : 11),
          child: Center(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxWidth),
              child: i == null
                  ? SizedBox(width: double.infinity, child: button)
                  : row
                      ? Row(children: [Expanded(child: i), const SizedBox(width: 12), SizedBox(width: compact ? 190 : 340, child: button)])
                      : Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [i, const SizedBox(height: 7), button]),
            ),
          ),
        ),
      ),
    );
  }
}

/// المحتوى وشريط الحفظ تحته داخل الصفحة (فوق لوحة المفاتيح، أو في لوحة الحاسوب الجانبية).
/// إذا ضاق المكان كثيراً (هاتف بالعرض مع لوحة المفاتيح) يبقى المكان كله للكتابة.
class BarredPane extends StatelessWidget {
  const BarredPane({super.key, required this.child, required this.bar});
  final Widget child;

  /// null: الشريط في أسفل الشاشة نفسها. المحتوى يبقى في مكانه بالحالتين، فلا تُغلق الخانة ولا لوحة المفاتيح.
  final Widget? bar;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) => Column(children: [Expanded(child: child), if (bar != null && box.maxHeight >= 190) bar!]),
      );
}

/// بلاطة إضافة: أيقونة وتحتها اسمها.
class ActionTile extends StatelessWidget {
  const ActionTile({super.key, required this.icon, required this.label, required this.onPressed, this.quiet = false});
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  /// خيار ثانوي: بإطار فقط.
  final bool quiet;

  @override
  Widget build(BuildContext context) {
    final body = Column(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
      Icon(icon, size: 26),
      const SizedBox(height: 5),
      Text(label, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, height: 1.3)),
    ]);
    const pad = EdgeInsets.symmetric(horizontal: 6, vertical: 10), size = Size(48, 76);
    return quiet
        ? OutlinedButton(style: OutlinedButton.styleFrom(padding: pad, minimumSize: size), onPressed: onPressed, child: body)
        : FilledButton(style: FilledButton.styleFrom(padding: pad, minimumSize: size), onPressed: onPressed, child: body);
  }
}

/// بلاطات متساوية العرض والارتفاع بسطر واحد.
class ActionTiles extends StatelessWidget {
  const ActionTiles({super.key, required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final (i, c) in children.indexed) ...[if (i > 0) const SizedBox(width: 8), Expanded(child: c)],
        ]),
      );
}
