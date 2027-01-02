import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/archive/page_upright.dart';
import '../../core/errors.dart';

/// الصورة كبيرة على الشاشة كلها (تُكبَّر بإصبعين)، للتأكد أي ورقة هي قبل اختيارها.
/// [onTurn]: يظهر التدوير، ويُنادى بالصورة الجديدة بعد كل ضغطة.
Future<void> showPageZoom(BuildContext context, File page, String title, {ValueChanged<File>? onTurn}) =>
    showDialog<void>(context: context, builder: (_) => Dialog.fullscreen(child: _PageZoom(page: page, title: title, onTurn: onTurn)));

class _PageZoom extends StatefulWidget {
  const _PageZoom({required this.page, required this.title, this.onTurn});
  final File page;
  final String title;
  final ValueChanged<File>? onTurn;
  @override
  State<_PageZoom> createState() => _PageZoomState();
}

class _PageZoomState extends State<_PageZoom> {
  late File _page = widget.page;
  bool _busy = false;

  Future<void> _turn(int q) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final f = await turnPage(_page, q);
      widget.onTurn!(f);
      _page = f;
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذّر التدوير: ${friendlyError(e)}')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        key: const Key('page_zoom'),
        appBar: AppBar(title: Text(widget.title)),
        bottomNavigationBar: widget.onTurn == null
            ? null
            : SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                  child: TurnButtons(onTurn: _busy ? null : _turn),
                ),
              ),
        body: Stack(fit: StackFit.expand, children: [
          InteractiveViewer(
            maxScale: 8,
            child: Center(
              child: Image.file(_page, gaplessPlayback: true, fit: BoxFit.contain, errorBuilder: (_, __, ___) => Text('لا معاينة لهذا الملف: ${_page.path.split(RegExp(r'[\\/]')).last}')),
            ),
          ),
          if (_busy) const Align(alignment: Alignment.topCenter, child: LinearProgressIndicator()),
        ]),
      );
}

/// «تدوير لليمين» و«تدوير لليسار»: كل ضغطة ربع دورة.
class TurnButtons extends StatelessWidget {
  const TurnButtons({super.key, required this.onTurn});
  final ValueChanged<int>? onTurn;

  @override
  Widget build(BuildContext context) {
    Widget one(String key, int q, IconData icon, String label) => Expanded(
          child: OutlinedButton.icon(
            key: Key(key),
            style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48), padding: const EdgeInsets.symmetric(horizontal: 8)),
            onPressed: onTurn == null ? null : () => onTurn!(q),
            icon: Icon(icon),
            label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        );
    return Row(children: [
      one('turn_right', 1, Icons.rotate_right_rounded, 'تدوير لليمين'),
      const SizedBox(width: 8),
      one('turn_left', 3, Icons.rotate_left_rounded, 'تدوير لليسار'),
    ]);
  }
}

/// زر تكبير صغير على زاوية الصورة.
class PageZoomButton extends StatelessWidget {
  const PageZoomButton({super.key, required this.page, required this.title, this.onTurn});
  final File page;
  final String title;
  final ValueChanged<File>? onTurn;
  @override
  Widget build(BuildContext context) => IconButton.filledTonal(
        tooltip: onTurn == null ? 'تكبير' : 'تكبير وتدوير',
        visualDensity: VisualDensity.compact,
        iconSize: 18,
        icon: const Icon(Icons.zoom_in_rounded),
        onPressed: () => showPageZoom(context, page, title, onTurn: onTurn),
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
