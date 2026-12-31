import 'dart:io';

import 'package:flutter/material.dart';

/// الصورة كبيرة على الشاشة كلها (تُكبَّر بإصبعين)، للتأكد أي ورقة هي قبل اختيارها.
Future<void> showPageZoom(BuildContext context, File page, String title) => showDialog<void>(
      context: context,
      builder: (ctx) => Dialog.fullscreen(
        child: Scaffold(
          key: const Key('page_zoom'),
          appBar: AppBar(title: Text(title)),
          body: InteractiveViewer(
            maxScale: 8,
            child: Center(
              child: Image.file(page, fit: BoxFit.contain, errorBuilder: (_, __, ___) => Text('لا معاينة لهذا الملف: ${page.path.split(RegExp(r'[\\/]')).last}')),
            ),
          ),
        ),
      ),
    );

/// زر تكبير صغير على زاوية الصورة.
class PageZoomButton extends StatelessWidget {
  const PageZoomButton({super.key, required this.page, required this.title});
  final File page;
  final String title;
  @override
  Widget build(BuildContext context) => IconButton.filledTonal(
        tooltip: 'تكبير',
        visualDensity: VisualDensity.compact,
        iconSize: 18,
        icon: const Icon(Icons.zoom_in_rounded),
        onPressed: () => showPageZoom(context, page, title),
      );
}

/// علامة الاختيار على الصورة: ⭐ الأصل، ورقم المرفق، ودائرة فارغة لغير المختار.
class PageMark extends StatelessWidget {
  const PageMark({super.key, required this.index});

  /// null = غير مختارة، 0 = الأصل، وإلا رقم المرفق.
  final int? index;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, i = index;
    return Container(
      width: 34,
      height: 34,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: i == null ? Colors.black.withValues(alpha: 0.35) : (i == 0 ? const Color(0xFFE8B23F) : cs.primary),
        border: Border.all(color: Colors.white, width: 2),
      ),
      child: i == null
          ? null
          : i == 0
              ? const Icon(Icons.star_rounded, size: 22, color: Color(0xFF1B1C1E))
              : Text('$i', style: TextStyle(color: cs.onPrimary, fontWeight: FontWeight.w800, fontSize: 15)),
    );
  }
}
