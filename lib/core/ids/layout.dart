/// ترتيب المستمسكات على الورقة بالمليمتر (بالقياس الحقيقي).
class MmRect {
  const MmRect(this.x, this.y, this.w, this.h);
  final double x, y, w, h;
  double get right => x + w;
  double get bottom => y + h;
  bool overlaps(MmRect o) => x < o.right - 1e-6 && o.x < right - 1e-6 && y < o.bottom - 1e-6 && o.y < bottom - 1e-6;
  @override
  String toString() => 'MmRect($x, $y, $w, $h)';
}

enum LayoutMode {
  /// الوجه والظهر جنب بعض على نفس الصفحة.
  sameSide,

  /// الوجه على وجه الورقة، والظهر على ظهرها بنفس المكان (طباعة على الوجهين، قلب من الحافة الطويلة).
  duplex,
}

class LayoutItem {
  const LayoutItem({required this.w, required this.h, this.twoSided = false, this.copies = 1});
  final double w, h;
  final bool twoSided;
  final int copies;
}

class Placed {
  const Placed({required this.item, required this.back, required this.rect, this.scale = 1});

  /// رقم العنصر بالقائمة.
  final int item;

  /// هذا ظهر البطاقة.
  final bool back;
  final MmRect rect;

  /// إذا العنصر أكبر من الورقة نصغّره (1 = قياس حقيقي).
  final double scale;
}

class SheetLayout {
  SheetLayout(this.pages, {required this.pageW, required this.pageH});
  final List<List<Placed>> pages;
  final double pageW, pageH;
}

class _Unit {
  _Unit(this.item, this.w, this.h, this.parts);
  final int item;
  final double w, h;

  /// (ظهر؟، إزاحة x، إزاحة y، عرض، ارتفاع)
  final List<(bool, double, double, double, double)> parts;
}

/// يرتب العناصر بصفوف على الورقة (من اليمين لليسار)، ويفتح صفحة جديدة إذا ما بقى مكان.
SheetLayout layoutItems(
  List<LayoutItem> items, {
  LayoutMode mode = LayoutMode.sameSide,
  double pageW = 210,
  double pageH = 297,
  double margin = 10,
  double gap = 6,
}) {
  final availW = pageW - 2 * margin;
  final availH = pageH - 2 * margin;

  // كل نسخة تصير "وحدة" (بالوضع العادي: الوجه + الظهر سوة)
  final units = <_Unit>[];
  for (var i = 0; i < items.length; i++) {
    final it = items[i];
    var w = it.w, h = it.h;
    // تصغير إذا أكبر من المساحة
    final s = [1.0, availW / w, availH / h].reduce((a, b) => a < b ? a : b);
    w *= s;
    h *= s;
    for (var c = 0; c < it.copies; c++) {
      if (mode == LayoutMode.sameSide && it.twoSided) {
        if (2 * w + gap <= availW + 1e-6) {
          units.add(_Unit(i, 2 * w + gap, h, [(false, 0, 0, w, h), (true, w + gap, 0, w, h)]));
        } else if (2 * h + gap <= availH + 1e-6) {
          units.add(_Unit(i, w, 2 * h + gap, [(false, 0, 0, w, h), (true, 0, h + gap, w, h)]));
        } else {
          units.add(_Unit(i, w, h, [(false, 0, 0, w, h)]));
          units.add(_Unit(i, w, h, [(true, 0, 0, w, h)]));
        }
      } else {
        units.add(_Unit(i, w, h, [(false, 0, 0, w, h)]));
      }
    }
  }

  // ترتيب رفوف: من أعلى لأسفل، وكل رف من اليمين لليسار
  final frontPages = <List<(int, double, double, _Unit)>>[[]];
  double rowY = margin, rowH = 0, cursorRight = pageW - margin;
  for (final u in units) {
    if (cursorRight - u.w < margin - 1e-6) {
      rowY += rowH + gap;
      rowH = 0;
      cursorRight = pageW - margin;
    }
    if (rowY + u.h > pageH - margin + 1e-6) {
      frontPages.add([]);
      rowY = margin;
      rowH = 0;
      cursorRight = pageW - margin;
    }
    final x = cursorRight - u.w;
    frontPages.last.add((u.item, x, rowY, u));
    cursorRight = x - gap;
    if (u.h > rowH) rowH = u.h;
  }

  final scaleOf = <int, double>{};
  for (var i = 0; i < items.length; i++) {
    final it = items[i];
    scaleOf[i] = [1.0, availW / it.w, availH / it.h].reduce((a, b) => a < b ? a : b);
  }

  final hasBacks = items.any((i) => i.twoSided);
  final pages = <List<Placed>>[];
  for (final fp in frontPages) {
    if (fp.isEmpty) continue;
    final front = <Placed>[];
    final back = <Placed>[];
    for (final (item, x, y, u) in fp) {
      for (final (isBack, dx, dy, w, h) in u.parts) {
        // من اليمين: الوجه على اليمين والظهر على يساره
        final placedX = x + u.w - dx - w;
        front.add(Placed(item: item, back: isBack, rect: MmRect(placedX, y + dy, w, h), scale: scaleOf[item]!));
      }
      if (mode == LayoutMode.duplex && items[item].twoSided) {
        final f = front.last.rect;
        // انعكاس أفقي: الظهر يطابق الوجه بعد قلب الورقة من الحافة الطويلة
        back.add(Placed(
          item: item,
          back: true,
          rect: MmRect(pageW - f.x - f.w, f.y, f.w, f.h),
          scale: scaleOf[item]!,
        ));
      }
    }
    pages.add(front);
    // ظهر الورقة: يلزم بس إذا أكو بطاقة بوجهين (حتى صفحات الوجه الي بعدها تبقى على وجه ورقة)
    if (mode == LayoutMode.duplex && hasBacks) pages.add(back);
  }
  if (pages.isEmpty) pages.add([]);
  return SheetLayout(pages, pageW: pageW, pageH: pageH);
}
