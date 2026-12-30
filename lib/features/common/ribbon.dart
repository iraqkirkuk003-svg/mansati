import 'package:flutter/material.dart';

/// شريط أدوات المحررات (وورد، إكسل، بوربوينت) بشكل واحد: مجموعات بفواصل، أزرار تفعيل، وقوائم.
class RibbonBar extends StatelessWidget {
  const RibbonBar(this.items, {super.key});
  final List<Widget> items;

  @override
  Widget build(BuildContext context) => ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        children: [for (final w in items) Center(child: w)],
      );
}

class RibbonSep extends StatelessWidget {
  const RibbonSep({super.key});

  @override
  Widget build(BuildContext context) => Container(width: 1, height: 26, margin: const EdgeInsets.symmetric(horizontal: 6), color: Theme.of(context).colorScheme.outlineVariant);
}

/// زر أيقونة، ومظلل إذا مفعّل.
class RibbonIcon extends StatelessWidget {
  const RibbonIcon(this.icon, this.tip, this.onTap, {super.key, this.on = false, this.color});
  final IconData icon;
  final String tip;
  final VoidCallback? onTap;
  final bool on;

  /// خط بلون الاختيار الحالي تحت الأيقونة (لون الكتابة، التظليل).
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return IconButton(
      tooltip: tip,
      onPressed: onTap,
      style: IconButton.styleFrom(
        backgroundColor: on ? cs.primaryContainer : null,
        foregroundColor: on ? cs.onPrimaryContainer : null,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        minimumSize: const Size(42, 42),
        padding: EdgeInsets.zero,
      ),
      icon: color == null
          ? Icon(icon, size: 22)
          : Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, size: 20),
              Container(width: 20, height: 4, decoration: BoxDecoration(color: color, border: Border.all(color: cs.outlineVariant, width: 0.5), borderRadius: BorderRadius.circular(1))),
            ]),
    );
  }
}

/// زر بأيقونة واسم.
class RibbonAction extends StatelessWidget {
  const RibbonAction(this.icon, this.label, this.onTap, {super.key, this.on = false});
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool on;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: TextButton.icon(
          onPressed: onTap,
          style: TextButton.styleFrom(
            backgroundColor: on ? Theme.of(context).colorScheme.primaryContainer : null,
            minimumSize: const Size(48, 42),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          ),
          icon: Icon(icon, size: 20),
          label: Text(label, style: const TextStyle(fontSize: 13.5)),
        ),
      );
}

/// قائمة اختيار تعرض القيمة الحالية.
class RibbonMenu<T> extends StatelessWidget {
  const RibbonMenu({super.key, required this.tip, required this.text, required this.items, required this.onPick, this.icon});
  final String tip, text;
  final IconData? icon;
  final List<(T, Widget)> items;
  final void Function(T) onPick;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return PopupMenuButton<T>(
      tooltip: tip,
      onSelected: onPick,
      itemBuilder: (_) => [for (final (v, w) in items) PopupMenuItem<T>(value: v, height: 42, child: w)],
      child: Container(
        height: 36,
        margin: const EdgeInsets.symmetric(horizontal: 3),
        padding: const EdgeInsetsDirectional.only(start: 10, end: 4),
        decoration: BoxDecoration(border: Border.all(color: cs.outlineVariant), borderRadius: BorderRadius.circular(8)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon != null) Padding(padding: const EdgeInsetsDirectional.only(end: 6), child: Icon(icon, size: 18)),
          ConstrainedBox(constraints: const BoxConstraints(maxWidth: 120), child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5))),
          const Icon(Icons.arrow_drop_down_rounded, size: 20),
        ]),
      ),
    );
  }
}

/// نافذة اختيار لون. ترجع RRGGBB، أو '' لـ«بدون»، أو null للإلغاء.
Future<String?> pickHexColor(BuildContext context, String title, List<String> palette, {bool allowNone = true, String keyPrefix = 'color', String? current}) => showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 300,
          child: Wrap(spacing: 10, runSpacing: 10, children: [
            for (final h in palette)
              Tooltip(
                message: '#$h',
                child: InkWell(
                  key: Key('${keyPrefix}_$h'),
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => Navigator.pop(ctx, h),
                  child: Container(
                    width: 48,
                    height: 40,
                    decoration: BoxDecoration(
                      color: Color(0xFF000000 | int.parse(h, radix: 16)),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: h == current ? Theme.of(ctx).colorScheme.primary : Colors.black26, width: h == current ? 3 : 1),
                    ),
                  ),
                ),
              ),
          ]),
        ),
        actions: [
          if (allowNone) TextButton(key: Key('${keyPrefix}_none'), onPressed: () => Navigator.pop(ctx, ''), child: const Text('بدون / تلقائي')),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
        ],
      ),
    );

/// قائمة «المزيد» في الشاشات الضيقة (حتى يبقى اسم الملف ظاهراً).
class EditorMore extends StatelessWidget {
  const EditorMore(this.items, {super.key});
  final List<(IconData, String, VoidCallback?)> items;

  @override
  Widget build(BuildContext context) => PopupMenuButton<int>(
        key: const Key('editor_more'),
        tooltip: 'المزيد',
        icon: const Icon(Icons.more_vert_rounded),
        onSelected: (i) => items[i].$3?.call(),
        itemBuilder: (_) => [
          for (final (i, (icon, label, f)) in items.indexed)
            PopupMenuItem(value: i, enabled: f != null, child: Row(children: [Icon(icon, size: 20), const SizedBox(width: 12), Text(label)])),
        ],
      );
}

/// شريط البحث والاستبدال: سطر واحد في الشاشة العريضة، وسطران على الهاتف.
class EditorSearchBar extends StatelessWidget {
  const EditorSearchBar({super.key, required this.find, required this.replace});
  final List<Widget> find, replace;

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 760;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      child: wide
          ? Row(children: [Expanded(child: Row(children: find)), const SizedBox(width: 16), Expanded(child: Row(children: replace))])
          : Column(children: [Row(children: find), const SizedBox(height: 6), Row(children: replace)]),
    );
  }
}
